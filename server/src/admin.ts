import { Body, Controller, Get, HttpCode, Param, Patch, Post } from '@nestjs/common';
import { z } from 'zod';
import { Db } from './db';
import { AppError } from './errors';
import { id, Me, Needs, Parse, User } from './http';
import { defaults, readSettings } from './settings';
import { audit, ShipmentsService } from './shipments.service';

const carrier = z.object({
  status: z.enum(['approved', 'rejected', 'suspended']),
  note: z.string().trim().max(300).nullable().default(null),
});
const vehicle = z.object({ status: z.enum(['approved', 'rejected']) });
const resolve = z.object({
  outcome: z.enum(['deliver', 'return_buyer_fault', 'return_seller_fault', 'refund']),
  note: z.string().trim().min(3).max(1000),
});
const bps = z.number().int().min(0).max(5000);
const hours = z.number().int().min(1).max(720);
const cap = z.number().int().min(0).max(10_000_000_000);
const settings = z.strictObject({
  commission_bps: bps, cancel_fee_bps: bps,
  pay_minutes: z.number().int().min(5).max(1440), open_hours: hours, delivery_hours: hours,
  new_carrier_goods_cap: cap, trusted_carrier_goods_cap: cap,
  trusted_after_trips: z.number().int().min(0).max(1000),
} satisfies Record<keyof typeof defaults, z.ZodType>).partial();
const account = z.object({ role: z.enum(['user', 'staff', 'admin']).optional(), blocked: z.boolean().optional() })
  .refine((a) => a.role !== undefined || a.blocked !== undefined);

@Needs('staff')
@Controller('admin')
export class AdminController {
  constructor(private readonly db: Db, private readonly shipments: ShipmentsService) {}

  @Get('carriers')
  async carriers() {
    const people = await this.db.all(
      `SELECT c.user_id AS userId, u.name, u.phone, c.status, c.note, c.id_front_file AS idFront,
         c.id_back_file AS idBack, c.selfie_file AS selfie
       FROM carrier_profiles c JOIN users u ON u.id = c.user_id
       ORDER BY c.status = 'pending' DESC, c.updated_at DESC LIMIT 200`);
    const vehicles = people.length ? await this.db.all(
      'SELECT id, user_id AS userId, kind, plate, status, licence_file AS licence FROM vehicles WHERE user_id IN (?)',
      [people.map((p) => p.userId)]) : [];
    return people.map((p) => ({ ...p, vehicles: vehicles.filter((v) => v.userId === p.userId) }));
  }

  @Patch('carriers/:id') @HttpCode(204)
  async setCarrier(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(carrier)) b: z.infer<typeof carrier>) {
    if (i === me.id) throw new AppError('conflict_of_interest');
    await this.db.tx(async (sql) => {
      const r = await sql.run('UPDATE carrier_profiles SET status = ?, note = ? WHERE user_id = ?', [b.status, b.note, i]);
      if (!r.affectedRows) throw new AppError('not_found');
      await audit(sql, me, 'carrier.status', `user:${i}`, b);
    });
  }

  @Patch('vehicles/:id') @HttpCode(204)
  async setVehicle(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(vehicle)) b: z.infer<typeof vehicle>) {
    await this.db.tx(async (sql) => {
      const v = await sql.one('SELECT user_id FROM vehicles WHERE id = ? FOR UPDATE', [i]);
      if (!v) throw new AppError('not_found');
      if (v.user_id === me.id) throw new AppError('conflict_of_interest');
      await sql.run('UPDATE vehicles SET status = ? WHERE id = ?', [b.status, i]);
      await audit(sql, me, 'vehicle.status', `vehicle:${i}`, b);
    });
  }

  @Get('disputes')
  disputes() {
    return this.db.all(
      `SELECT d.id, d.shipment_id AS shipmentId, d.reason, d.status, d.outcome, d.note, d.opened_by AS openedBy,
         d.created_at AS at FROM disputes d ORDER BY d.status = 'open' DESC, d.id DESC LIMIT 200`);
  }

  @Post('shipments/:id/resolve') @HttpCode(200)
  resolve(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(resolve)) b: z.infer<typeof resolve>) {
    return this.shipments.resolve(me, i, b.outcome, b.note);
  }

  @Get('shipments')
  listShipments() {
    return this.db.all(
      `SELECT id, status, description, goods_price AS goodsPrice, fee, created_at AS createdAt
       FROM shipments ORDER BY id DESC LIMIT 200`);
  }

  /** Totals to compare with the payment company's statement. */
  @Needs('admin') @Get('accounts')
  async accounts() {
    const rows = await this.db.all('SELECT account, SUM(amount) AS total FROM ledger_entries GROUP BY account');
    const total = (a: string) => Number(rows.find((r) => r.account === a)?.total ?? 0);
    const unfinishedTransfers = await this.db.all(
      `SELECT id, kind, user_id AS userId, amount, status, error FROM transfers
       WHERE status <> 'done' ORDER BY created_at LIMIT 200`);
    const debts = await this.db.all(
      `SELECT owner_id AS userId, CAST(SUM(amount) AS SIGNED) AS balance FROM ledger_entries
       WHERE account = 'user' GROUP BY owner_id HAVING balance < 0`);
    return {
      atProvider: 0 - total('provider'), held: total('escrow'), owedToUsers: total('user'), revenue: total('revenue'),
      unfinishedTransfers, debts,
    };
  }

  @Get('settings')
  settings() { return readSettings(this.db); }

  @Needs('admin') @Patch('settings')
  async setSettings(@Me() me: User, @Body(new Parse(settings)) b: z.infer<typeof settings>) {
    await this.db.tx(async (sql) => {
      for (const [name, value] of Object.entries(b)) {
        await sql.run('REPLACE INTO settings (name, value) VALUES (?, ?)', [name, value]);
      }
      await audit(sql, me, 'settings', 'settings', b);
    });
    return readSettings(this.db);
  }

  @Needs('admin') @Patch('users/:id') @HttpCode(204)
  async setUser(@Me() me: User, @Param('id', id) i: number, @Body(new Parse(account)) b: z.infer<typeof account>) {
    if (i === me.id) throw new AppError('forbidden'); // so the last admin can't lock everyone out
    await this.db.tx(async (sql) => {
      const r = await sql.run('UPDATE users SET ? WHERE id = ?', [b, i]);
      if (!r.affectedRows) throw new AppError('not_found');
      await audit(sql, me, 'user', `user:${i}`, b);
    });
  }

  @Needs('admin') @Get('audit')
  auditLog() { return this.db.all('SELECT * FROM audit_log ORDER BY id DESC LIMIT 200'); }
}
