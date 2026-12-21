import { Body, Controller, Get, Headers, HttpCode, Injectable, Param, Post, Req } from '@nestjs/common';
import type { Request } from 'express';
import { createHmac, randomUUID, timingSafeEqual } from 'node:crypto';
import { z } from 'zod';
import { Config } from './config';
import { Db } from './db';
import { AppError } from './errors';
import { id, Me, Parse, piastres, Public, User } from './http';
import { balance, post } from './ledger';
import { ShipmentsService } from './shipments.service';

export interface PaymentNews { paymentId: string; amount: number; ok: boolean; ref: string }

/**
 * `ok: false` is a final no. Anything uncertain, like a timeout, must be
 * thrown: it is then tried again with the same key.
 */
export type TransferResult = { ok: true } | { ok: false; error: string };

/** Everything the system asks of the licensed payment company. */
export abstract class PaymentProvider {
  abstract checkout(payment: { id: string; amount: number }): Promise<{ url: string }>;
  /** Checks the signature; null if it isn't genuine. */
  abstract readWebhook(raw: Buffer, signature: string): PaymentNews | null;
  abstract refund(key: string, paymentRef: string, amount: number): Promise<TransferResult>;
  abstract payout(key: string, destination: string, amount: number): Promise<TransferResult>;
}

export class FakePaymentProvider extends PaymentProvider {
  /** What "left" through the company, by key. Tests read it. */
  readonly sent = new Map<string, number>();
  failNext: TransferResult | Error | null = null;

  constructor(private readonly secret: string) { super(); }

  async checkout(p: { id: string }) { return { url: `/dev/pay/${p.id}` }; }

  sign(raw: string | Buffer) { return createHmac('sha256', `webhook:${this.secret}`).update(raw).digest('hex'); }

  readWebhook(raw: Buffer, signature: string) {
    const good = Buffer.from(this.sign(raw)), given = Buffer.from(signature);
    if (good.length !== given.length || !timingSafeEqual(good, given)) return null;
    return JSON.parse(raw.toString()) as PaymentNews;
  }

  private async transfer(key: string, amount: number): Promise<TransferResult> {
    const fail = this.failNext;
    this.failNext = null;
    if (fail instanceof Error) throw fail;
    if (fail) return fail;
    this.sent.set(key, amount);
    return { ok: true };
  }

  refund(key: string, _ref: string, amount: number) { return this.transfer(key, amount); }
  payout(key: string, _to: string, amount: number) { return this.transfer(key, amount); }
}

@Injectable()
export class PaymentsService {
  constructor(private readonly db: Db, private readonly shipments: ShipmentsService,
    private readonly provider: PaymentProvider) {}

  async pay(me: User, shipmentId: number) {
    const payment = await this.db.tx(async (sql) => {
      const s = await this.shipments.lock(sql, shipmentId);
      if (s.buyer_id !== me.id) throw new AppError('not_found');
      if (s.status !== 'awaiting_payment') throw new AppError('wrong_status', { status: s.status });
      const open = await sql.one(
        `SELECT id, amount FROM payments WHERE shipment_id = ? AND offer_id = ? AND amount = ? AND status = 'pending'`,
        [s.id, s.offer_id, s.buyer_total]);
      if (open) return { id: open.id as string, amount: open.amount as number };
      const fresh = { id: randomUUID() as string, amount: s.buyer_total as number };
      await sql.run('INSERT INTO payments (id, shipment_id, offer_id, amount) VALUES (?, ?, ?, ?)',
        [fresh.id, s.id, s.offer_id, fresh.amount]);
      return fresh;
    });
    return { paymentId: payment.id, amount: payment.amount, ...(await this.provider.checkout(payment)) };
  }

  async webhook(raw: Buffer, signature: string) {
    const news = this.provider.readWebhook(raw, signature);
    if (!news) throw new AppError('bad_signature');
    const known = await this.db.one('SELECT shipment_id FROM payments WHERE id = ?', [news.paymentId]);
    if (!known) throw new AppError('not_found');
    await this.db.tx(async (sql) => {
      const s = await this.shipments.lock(sql, known.shipment_id);
      const p = (await sql.one('SELECT * FROM payments WHERE id = ? FOR UPDATE', [news.paymentId]))!;
      if (p.status === 'succeeded') return; // the same news again
      if (!news.ok) {
        await sql.run(`UPDATE payments SET status = 'failed', provider_ref = ? WHERE id = ?`, [news.ref, p.id]);
        return;
      }
      if (!Number.isSafeInteger(news.amount) || news.amount <= 0) throw new AppError('bad_input');
      await sql.run(`UPDATE payments SET status = 'succeeded', provider_ref = ? WHERE id = ?`, [news.ref, p.id]);
      await post(sql, `payment:${p.id}:in`, s.id, [
        { account: 'provider', owner: null, amount: -news.amount },
        { account: 'escrow', owner: s.id, amount: news.amount },
      ]);
      if (s.status === 'awaiting_payment' && s.offer_id === p.offer_id
        && news.amount === p.amount && news.amount === s.buyer_total) {
        await this.shipments.funded(sql, s, p.id);
        return;
      }
      // Paid too late, twice, or the wrong amount: it goes straight back.
      await post(sql, `payment:${p.id}:back`, s.id, [
        { account: 'escrow', owner: s.id, amount: -news.amount },
        { account: 'provider', owner: null, amount: news.amount },
      ]);
      await sql.run(`INSERT INTO transfers (id, kind, user_id, payment_id, amount) VALUES (?, 'refund', ?, ?, ?)`,
        [randomUUID(), s.buyer_id, p.id, news.amount]);
    });
  }

  async wallet(me: User) {
    const history = await this.db.all(
      `SELECT t.ref, t.shipment_id AS shipmentId, e.amount, t.created_at AS at FROM ledger_entries e
       JOIN ledger_txns t ON t.id = e.txn_id
       WHERE e.account = 'user' AND e.owner_id = ? ORDER BY e.id DESC LIMIT 100`, [me.id]);
    const transfers = await this.db.all(
      `SELECT id, kind, amount, status, created_at AS at FROM transfers
       WHERE user_id = ? ORDER BY created_at DESC LIMIT 50`, [me.id]);
    return { balance: await balance(this.db, me.id), history, transfers };
  }

  /** [key] comes from the app, so pressing twice or retrying on a bad network withdraws once. */
  async withdraw(me: User, key: string, amount: number, destination: string) {
    await this.db.tx(async (sql) => {
      await sql.one('SELECT id FROM users WHERE id = ? FOR UPDATE', [me.id]);
      const before = await sql.one('SELECT user_id, amount, destination FROM transfers WHERE id = ?', [key]);
      if (before) {
        const same = before.user_id === me.id && before.amount === amount && before.destination === destination;
        if (!same) throw new AppError('bad_input');
        return;
      }
      if (await balance(sql, me.id) < amount) throw new AppError('low_balance');
      await post(sql, `transfer:${key}:out`, null, [
        { account: 'user', owner: me.id, amount: -amount },
        { account: 'provider', owner: null, amount },
      ]);
      await sql.run(`INSERT INTO transfers (id, kind, user_id, destination, amount) VALUES (?, 'payout', ?, ?, ?)`,
        [key, me.id, destination, amount]);
    });
    return this.wallet(me);
  }

  /** Sends refunds and withdrawals. A row stuck for 5 minutes is sent again with the same key. */
  async sendTransfers() {
    const due = `(status = 'pending' OR (status = 'processing' AND claimed_at < NOW(3) - INTERVAL 5 MINUTE))`;
    for (const { id } of await this.db.all<{ id: string }>(`SELECT id FROM transfers WHERE ${due} LIMIT 50`)) {
      const claim = await this.db.run(
        `UPDATE transfers SET status = 'processing', claimed_at = NOW(3) WHERE id = ? AND ${due}`, [id]);
      if (!claim.affectedRows) continue;
      const t = (await this.db.one(
        'SELECT t.*, p.provider_ref FROM transfers t LEFT JOIN payments p ON p.id = t.payment_id WHERE t.id = ?', [id]))!;
      let result: TransferResult;
      try {
        result = t.kind === 'refund'
          ? await this.provider.refund(id, t.provider_ref, t.amount)
          : await this.provider.payout(id, t.destination, t.amount);
      } catch (e) {
        await this.db.run('UPDATE transfers SET error = ? WHERE id = ?', [String(e).slice(0, 300), id]);
        continue;
      }
      await this.db.tx(async (sql) => {
        const now = await sql.one('SELECT status FROM transfers WHERE id = ? FOR UPDATE', [id]);
        if (now!.status !== 'processing') return;
        if (result.ok) {
          await sql.run(`UPDATE transfers SET status = 'done', error = NULL WHERE id = ?`, [id]);
          return;
        }
        await sql.run(`UPDATE transfers SET status = 'failed', error = ? WHERE id = ?`, [result.error.slice(0, 300), id]);
        // A refused withdrawal returns to the balance. A refused refund waits for staff.
        if (t.kind === 'payout') {
          await post(sql, `transfer:${id}:back`, null, [
            { account: 'provider', owner: null, amount: -t.amount },
            { account: 'user', owner: t.user_id, amount: t.amount },
          ]);
        }
      });
    }
  }
}

const withdraw = z.object({
  key: z.uuid(), amount: piastres.min(1000), destination: z.string().trim().min(8).max(120),
});

@Controller()
export class PaymentsController {
  constructor(private readonly payments: PaymentsService) {}

  @Post('shipments/:id/pay') @HttpCode(200)
  pay(@Me() me: User, @Param('id', id) i: number) { return this.payments.pay(me, i); }

  @Public() @Post('webhooks/payment') @HttpCode(204)
  webhook(@Req() req: any, @Headers('x-signature') signature = '') {
    return this.payments.webhook((req as Request & { rawBody?: Buffer }).rawBody ?? Buffer.alloc(0), signature);
  }

  @Get('wallet')
  wallet(@Me() me: User) { return this.payments.wallet(me); }

  @Post('wallet/withdraw') @HttpCode(200)
  withdraw(@Me() me: User, @Body(new Parse(withdraw)) b: z.infer<typeof withdraw>) {
    return this.payments.withdraw(me, b.key, b.amount, b.destination);
  }
}

/** Stands in for the payment company's page while in DEV_MODE. */
@Controller('dev')
export class DevPayController {
  constructor(private readonly payments: PaymentsService, private readonly provider: PaymentProvider,
    private readonly db: Db, private readonly config: Config) {}

  @Post('pay/:id') @HttpCode(204)
  async pay(@Me() me: User, @Param('id', new Parse(z.uuid())) paymentId: string) {
    if (!this.config.devMode || !(this.provider instanceof FakePaymentProvider)) throw new AppError('not_found');
    const p = await this.db.one(
      'SELECT p.amount FROM payments p JOIN shipments s ON s.id = p.shipment_id WHERE p.id = ? AND s.buyer_id = ?',
      [paymentId, me.id]);
    if (!p) throw new AppError('not_found');
    const raw = JSON.stringify({ paymentId, amount: p.amount, ok: true, ref: `fake-${paymentId}` });
    await this.payments.webhook(Buffer.from(raw), this.provider.sign(raw));
  }
}
