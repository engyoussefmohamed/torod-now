import { Injectable } from '@nestjs/common';
import { createHmac, randomUUID, timingSafeEqual } from 'node:crypto';
import { z } from 'zod';
import { vehicleKinds } from './carriers';
import { Config } from './config';
import { Db, Row, Sql } from './db';
import { AppError } from './errors';
import { mustOwnFiles } from './files';
import { fileId, isStaff, phone, piastres, User } from './http';
import { post } from './ledger';
import * as money from './money';
import { readSettings } from './settings';
import { canMove, Status } from './status';

const place = z.object({
  lat: z.number().min(-90).max(90), lng: z.number().min(-180).max(180),
  address: z.string().trim().min(3).max(300),
});

export const newShipment = z.object({
  /** Which side the creator is on. Ignored when nothing is being sold. */
  role: z.enum(['buyer', 'seller']),
  /** The other side. Left out when the creator is only moving their own things. */
  otherPhone: phone.optional(),
  pickup: place, dropoff: place,
  description: z.string().trim().min(3).max(1000),
  category: z.enum(['parcel', 'furniture', 'goods', 'building', 'food', 'other']),
  weightKg: z.number().int().min(1).max(60_000),
  vehicleKind: z.enum(vehicleKinds),
  goodsPrice: piastres,
  askedFee: piastres.min(100),
  feePayer: z.enum(['buyer', 'seller', 'split']).default('buyer'),
  photos: z.array(fileId).min(1).max(8),
}).refine((s) => (s.goodsPrice > 0) === (s.otherPhone !== undefined), {
  path: ['otherPhone'], message: 'needed when goods are sold, and only then',
}).refine((s) => s.goodsPrice > 0 || s.feePayer === 'buyer', {
  path: ['feePayer'], message: 'nothing is sold, so the creator pays the fee',
});
export type NewShipment = z.infer<typeof newShipment>;

export type Outcome = 'deliver' | 'return_buyer_fault' | 'return_seller_fault' | 'refund';
type CodeFor = 'pickup' | 'delivery' | 'return';

const COLUMNS = `s.*, ST_Latitude(s.pickup) AS pickup_lat, ST_Longitude(s.pickup) AS pickup_lng,
  ST_Latitude(s.dropoff) AS dropoff_lat, ST_Longitude(s.dropoff) AS dropoff_lng`;
const CODE_TRIES = 5;
const ON_THE_JOB: Status[] = ['funded', 'heading_to_pickup', 'in_transit', 'at_receiver', 'returning'];

@Injectable()
export class ShipmentsService {
  constructor(private readonly db: Db, private readonly config: Config) {}

  // ---- shared steps ----

  /** Every change starts here: the row lock makes changes to one shipment happen one at a time. */
  async lock(sql: Sql, id: number): Promise<Row> {
    const s = await sql.one(`SELECT ${COLUMNS} FROM shipments s WHERE s.id = ? FOR UPDATE`, [id]);
    if (!s) throw new AppError('not_found');
    return s;
  }

  async move(sql: Sql, s: Row, to: Status, actor: number | null, set: Row = {}, note: string | null = null) {
    if (!canMove(s.status, to)) throw new AppError('wrong_status', { status: s.status });
    await sql.run('UPDATE shipments SET ? WHERE id = ?', [{ ...set, status: to }, s.id]);
    await sql.run(
      'INSERT INTO shipment_events (shipment_id, from_status, to_status, actor_id, note) VALUES (?, ?, ?, ?, ?)',
      [s.id, s.status, to, actor, note]);
    Object.assign(s, set, { status: to });
  }

  private async tell(sql: Sql, s: Row, users: (number | null)[], text: string) {
    const to = [...new Set(users)].filter((u): u is number => u !== null);
    if (to.length) {
      await sql.run('INSERT INTO notifications (user_id, shipment_id, text) VALUES ?', [to.map((u) => [u, s.id, text])]);
    }
  }

  private everyone = (s: Row): (number | null)[] => [s.buyer_id, s.seller_id, s.carrier_id];

  private terms(s: Row): money.Terms {
    return {
      goods: s.goods_price, fee: s.fee, buyerTotal: s.buyer_total,
      sellerFee: money.sellerShare(s.fee, s.fee_payer), commission: s.commission, cancelFee: s.cancel_fee,
    };
  }

  private parties = (s: Row) =>
    ({ shipment: s.id, buyer: s.buyer_id, seller: s.seller_id, carrier: s.carrier_id });

  /** The ref is the same for every ending, so held money can only leave once. */
  private async settle(sql: Sql, s: Row, how: money.Settlement) {
    await post(sql, `shipment:${s.id}:settled`, s.id, how.posts);
    if (how.refund > 0) {
      await sql.run(`INSERT INTO transfers (id, kind, user_id, payment_id, amount) VALUES (?, 'refund', ?, ?, ?)`,
        [randomUUID(), s.buyer_id, s.payment_id, how.refund]);
    }
  }

  private async isCarrier(sql: Sql, userId: number, vehicleKind?: string): Promise<boolean> {
    return !!(await sql.one(
      `SELECT 1 FROM carrier_profiles c WHERE c.user_id = ? AND c.status = 'approved' AND EXISTS (
         SELECT 1 FROM vehicles v WHERE v.user_id = c.user_id AND v.status = 'approved' AND (? IS NULL OR v.kind = ?))`,
      [userId, vehicleKind ?? null, vehicleKind ?? null]));
  }

  // ---- codes ----

  private code(s: Row, use: CodeFor): string {
    const mac = createHmac('sha256', this.config.secret).update(`${use}:${s.id}:${s.code_version}`).digest();
    return String(mac.readUInt32BE(0) % 1_000_000).padStart(6, '0');
  }

  private codeHolder(s: Row): { use: CodeFor; holder: number } | null {
    switch (s.status as Status) {
      case 'heading_to_pickup': return { use: 'pickup', holder: s.seller_id };
      case 'in_transit': case 'at_receiver': return { use: 'delivery', holder: s.buyer_id };
      case 'returning': return { use: 'return', holder: s.seller_id };
      default: return null;
    }
  }

  /** The code this person should hold now. Never given to the carrier. */
  async myCode(me: User, id: number, renew: boolean) {
    return this.db.tx(async (sql) => {
      const s = await this.lock(sql, id);
      const now = this.codeHolder(s);
      if (!now || now.holder !== me.id) throw new AppError('not_found');
      if (renew) {
        s.code_version++;
        await sql.run('UPDATE shipments SET code_version = ?, code_attempts = 0 WHERE id = ?', [s.code_version, s.id]);
      }
      return { use: now.use, code: this.code(s, now.use) };
    });
  }

  /** Runs [then] if the code is right. A wrong try is counted even though the step fails. */
  private async withCode(me: User, id: number, use: CodeFor, from: Status, given: string,
    then: (sql: Sql, s: Row) => Promise<void>) {
    const failure = await this.db.tx(async (sql) => {
      const s = await this.lock(sql, id);
      if (s.carrier_id !== me.id) throw new AppError('not_found');
      if (s.status !== from) throw new AppError('wrong_status', { status: s.status });
      if (s.code_attempts >= CODE_TRIES) return 'code_locked' as const;
      if (!timingSafeEqual(Buffer.from(given), Buffer.from(this.code(s, use)))) {
        await sql.run('UPDATE shipments SET code_attempts = code_attempts + 1 WHERE id = ?', [s.id]);
        return 'wrong_code' as const;
      }
      await sql.run('UPDATE shipments SET code_attempts = 0 WHERE id = ?', [s.id]);
      await then(sql, s);
      return null;
    });
    if (failure) throw new AppError(failure);
    return this.view(me, id);
  }

  // ---- before the trip ----

  async create(me: User, b: NewShipment) {
    if (b.otherPhone === me.phone) throw new AppError('bad_input', [{ field: 'otherPhone', problem: 'your own number' }]);
    const id = await this.db.tx(async (sql) => {
      await mustOwnFiles(sql, me.id, b.photos);
      const settings = await readSettings(sql);
      const own = b.goodsPrice === 0;
      const status: Status = own ? 'open' : 'awaiting_approval';
      const { insertId } = await sql.run(
        `INSERT INTO shipments (status, creator_id, counterparty_phone, buyer_id, seller_id, pickup, pickup_address,
           dropoff, dropoff_address, description, category, weight_kg, vehicle_kind, goods_price, asked_fee, fee_payer, open_before)
         VALUES (?, ?, ?, ?, ?, ST_SRID(POINT(?, ?), 4326), ?, ST_SRID(POINT(?, ?), 4326), ?, ?, ?, ?, ?, ?, ?, ?,
           NOW(3) + INTERVAL ? HOUR)`,
        [status, me.id, b.otherPhone ?? null, own || b.role === 'buyer' ? me.id : null,
          own || b.role === 'seller' ? me.id : null, b.pickup.lng, b.pickup.lat, b.pickup.address,
          b.dropoff.lng, b.dropoff.lat, b.dropoff.address, b.description, b.category, b.weightKg, b.vehicleKind,
          b.goodsPrice, b.askedFee, b.feePayer, settings.open_hours]);
      await sql.run('INSERT INTO shipment_photos (shipment_id, file_id) VALUES ?',
        [[...new Set(b.photos)].map((f) => [insertId, f])]);
      await sql.run('INSERT INTO shipment_events (shipment_id, to_status, actor_id) VALUES (?, ?, ?)',
        [insertId, status, me.id]);
      const other = b.otherPhone && await sql.one('SELECT id FROM users WHERE phone = ?', [b.otherPhone]);
      if (other) await this.tell(sql, { id: insertId }, [other.id], 'فيه شحنة مستنية موافقتك.');
      return insertId;
    });
    return this.view(me, id);
  }

  async answer(me: User, id: number, accept: boolean) {
    await this.db.tx(async (sql) => {
      const s = await this.lock(sql, id);
      if (s.counterparty_phone !== me.phone) throw new AppError('not_found');
      if (s.status !== 'awaiting_approval') throw new AppError('wrong_status', { status: s.status });
      const side = s.buyer_id === null ? { buyer_id: me.id } : { seller_id: me.id };
      await this.move(sql, s, accept ? 'open' : 'cancelled', me.id, side);
      await this.tell(sql, s, [s.creator_id],
        accept ? 'الطرف التاني وافق، وبنستقبل عروض دلوقتي.' : 'الطرف التاني رفض الشحنة.');
    });
    return this.view(me, id);
  }

  async nearby(me: User, at: { lat: number; lng: number; km: number }) {
    if (!await this.isCarrier(this.db, me.id)) throw new AppError('not_carrier');
    // A box first so the spatial index can be used, then the true distance.
    const dLat = at.km / 110;
    const dLng = at.km / (110 * Math.max(0.1, Math.cos((at.lat * Math.PI) / 180)));
    const rows = await this.db.all(
      `SELECT ${COLUMNS}, ST_Distance_Sphere(s.pickup, ST_SRID(POINT(?, ?), 4326)) AS metres, o.price AS my_price
       FROM shipments s LEFT JOIN offers o ON o.shipment_id = s.id AND o.carrier_id = ? AND o.status = 'active'
       WHERE s.status = 'open' AND s.open_before > NOW(3)
         AND MBRContains(ST_SRID(LINESTRING(POINT(?, ?), POINT(?, ?)), 4326), s.pickup)
         AND s.buyer_id <> ? AND s.seller_id <> ?
         AND s.vehicle_kind IN (SELECT kind FROM vehicles WHERE user_id = ? AND status = 'approved')
       HAVING metres <= ? ORDER BY metres LIMIT 100`,
      [at.lng, at.lat, me.id,
        Math.max(-180, at.lng - dLng), Math.max(-90, at.lat - dLat),
        Math.min(180, at.lng + dLng), Math.min(90, at.lat + dLat),
        me.id, me.id, me.id, at.km * 1000]);
    return rows.map((s) => ({ ...this.summary(s), metres: Math.round(s.metres), myPrice: s.my_price }));
  }

  async offer(me: User, id: number, price: number, etaMinutes: number) {
    await this.db.tx(async (sql) => {
      const s = await this.lock(sql, id);
      if (s.status !== 'open') throw new AppError('wrong_status', { status: s.status });
      if (me.id === s.buyer_id || me.id === s.seller_id) throw new AppError('conflict_of_interest');
      if (!await this.isCarrier(sql, me.id, s.vehicle_kind)) throw new AppError('not_carrier');
      if (money.sellerShare(price, s.fee_payer) > s.goods_price) throw new AppError('fee_over_goods');
      const settings = await readSettings(sql);
      const trips = await sql.one(
        `SELECT COUNT(*) AS n FROM shipments WHERE carrier_id = ? AND status = 'delivered'`, [me.id]);
      const cap = trips!.n >= settings.trusted_after_trips
        ? settings.trusted_carrier_goods_cap : settings.new_carrier_goods_cap;
      if (s.goods_price > cap) throw new AppError('over_cap', { cap });
      await sql.run(
        `INSERT INTO offers (shipment_id, carrier_id, price, eta_minutes) VALUES (?, ?, ?, ?) AS n
         ON DUPLICATE KEY UPDATE price = n.price, eta_minutes = n.eta_minutes, status = 'active'`,
        [id, me.id, price, etaMinutes]);
      await this.tell(sql, s, [this.chooser(s)], 'وصلك عرض سعر جديد.');
    });
  }

  async withdrawOffer(me: User, id: number) {
    await this.db.tx(async (sql) => {
      await this.lock(sql, id);
      const r = await sql.run(
        `UPDATE offers SET status = 'withdrawn' WHERE shipment_id = ? AND carrier_id = ? AND status = 'active'`,
        [id, me.id]);
      if (!r.affectedRows) throw new AppError('offer_gone');
    });
  }

  /** Whoever pays the fee picks the offer; when it is split, the buyer does. */
  private chooser = (s: Row): number => (s.fee_payer === 'seller' ? s.seller_id : s.buyer_id);

  async offers(me: User, id: number) {
    const s = await this.db.one('SELECT buyer_id, seller_id FROM shipments WHERE id = ?', [id]);
    if (!s || (me.id !== s.buyer_id && me.id !== s.seller_id && !isStaff(me))) throw new AppError('not_found');
    return this.db.all(
      `SELECT o.id, o.price, o.eta_minutes AS etaMinutes, o.status, u.id AS carrierId, u.name AS carrierName,
         (SELECT CAST(AVG(stars) AS DOUBLE) FROM ratings r WHERE r.to_id = u.id) AS rating,
         (SELECT COUNT(*) FROM shipments d WHERE d.carrier_id = u.id AND d.status = 'delivered') AS trips
       FROM offers o JOIN users u ON u.id = o.carrier_id
       WHERE o.shipment_id = ? AND o.status <> 'withdrawn' ORDER BY o.price, o.id`, [id]);
  }

  /** [price] is what the chooser saw, so an offer raised a moment ago isn't accepted by mistake. */
  async choose(me: User, id: number, offerId: number, price: number) {
    await this.db.tx(async (sql) => {
      const s = await this.lock(sql, id);
      if (me.id !== s.buyer_id && me.id !== s.seller_id) throw new AppError('not_found');
      if (me.id !== this.chooser(s)) throw new AppError('forbidden');
      if (s.status !== 'open') throw new AppError('wrong_status', { status: s.status });
      const o = await sql.one(
        `SELECT * FROM offers WHERE id = ? AND shipment_id = ? AND status = 'active' FOR UPDATE`, [offerId, id]);
      if (!o || o.price !== price || !await this.isCarrier(sql, o.carrier_id, s.vehicle_kind)) {
        throw new AppError('offer_gone');
      }
      const settings = await readSettings(sql);
      const t = money.makeTerms(s.goods_price, o.price, s.fee_payer,
        { commissionBps: settings.commission_bps, cancelBps: settings.cancel_fee_bps });
      await sql.run(`UPDATE offers SET status = 'chosen' WHERE id = ?`, [o.id]);
      await this.move(sql, s, 'awaiting_payment', me.id, {
        offer_id: o.id, carrier_id: o.carrier_id, fee: t.fee, buyer_total: t.buyerTotal,
        commission: t.commission, cancel_fee: t.cancelFee,
      });
      await sql.run('UPDATE shipments SET pay_before = NOW(3) + INTERVAL ? MINUTE WHERE id = ?', [settings.pay_minutes, id]);
      await this.tell(sql, s, [s.buyer_id], 'العرض اتحدد. ادفع عشان الناقل يتحرك.');
      await this.tell(sql, s, [s.carrier_id], 'عرضك اتقبل. استنى الدفع قبل ما تتحرك.');
    });
    return this.view(me, id);
  }

  /** Called once the payment company confirms the money arrived. */
  async funded(sql: Sql, s: Row, paymentId: string) {
    const { delivery_hours } = await readSettings(sql);
    await this.move(sql, s, 'funded', s.buyer_id, { pay_before: null, payment_id: paymentId });
    await this.setDeadline(sql, s, delivery_hours);
    await this.tell(sql, s, [s.carrier_id, s.seller_id], 'الفلوس اتحجزت. الناقل يقدر يتحرك.');
  }

  private setDeadline = (sql: Sql, s: Row, hours: number) =>
    sql.run('UPDATE shipments SET deliver_before = NOW(3) + INTERVAL ? HOUR WHERE id = ?', [hours, s.id]);

  // ---- the trip ----

  private async carrierStep(me: User, id: number, to: Status, text: string) {
    await this.db.tx(async (sql) => {
      const s = await this.lock(sql, id);
      if (s.carrier_id !== me.id) throw new AppError('not_found');
      await this.move(sql, s, to, me.id);
      await this.tell(sql, s, [s.buyer_id, s.seller_id], text);
    });
    return this.view(me, id);
  }

  head(me: User, id: number) {
    return this.carrierStep(me, id, 'heading_to_pickup', 'الناقل في الطريق للاستلام.');
  }

  arrive(me: User, id: number) {
    return this.carrierStep(me, id, 'at_receiver', 'الناقل وصل. عاين الشحنة قبل ما تدي الكود.');
  }

  pickUp(me: User, id: number, code: string, photo: string) {
    return this.withCode(me, id, 'pickup', 'heading_to_pickup', code, async (sql, s) => {
      await mustOwnFiles(sql, me.id, [photo]);
      await this.move(sql, s, 'in_transit', me.id, { pickup_photo: photo });
      await this.tell(sql, s, [s.buyer_id, s.seller_id], 'الناقل استلم الشحنة وهي في الطريق.');
    });
  }

  deliver(me: User, id: number, code: string) {
    return this.withCode(me, id, 'delivery', 'at_receiver', code, (sql, s) => this.finishDelivered(sql, s, me.id));
  }

  confirmReturn(me: User, id: number, code: string) {
    return this.withCode(me, id, 'return', 'returning', code, async (sql, s) => {
      await this.move(sql, s, 'returned', me.id);
      await this.settle(sql, s, money.returned(this.terms(s), this.parties(s), s.return_fault));
      await this.tell(sql, s, [s.buyer_id, s.seller_id], 'البضاعة رجعت للبايع والحساب اتقفل.');
    });
  }

  private async finishDelivered(sql: Sql, s: Row, actor: number) {
    await this.move(sql, s, 'delivered', actor);
    await this.settle(sql, s, money.delivered(this.terms(s), this.parties(s)));
    await this.tell(sql, s, this.everyone(s), 'الشحنة اتسلمت والفلوس اتحولت.');
  }

  async locate(me: User, id: number, lat: number, lng: number) {
    const r = await this.db.run(
      `UPDATE shipments SET carrier_lat = ?, carrier_lng = ?, carrier_seen_at = NOW(3)
       WHERE id = ? AND carrier_id = ? AND status IN ('heading_to_pickup', 'in_transit', 'at_receiver', 'returning')`,
      [lat, lng, id, me.id]);
    if (!r.affectedRows) throw new AppError('not_found');
  }

  // ---- when it goes wrong ----

  async cancel(me: User, id: number) {
    await this.db.tx(async (sql) => {
      const s = await this.lock(sql, id);
      if (!this.everyone(s).includes(me.id)) throw new AppError('not_found');
      const from = s.status as Status;
      const byCarrier = me.id === s.carrier_id;
      if (from === 'awaiting_payment' && byCarrier) {
        // Nothing is paid yet, so the shipment goes back to taking offers.
        await this.reopen(sql, s, me.id, 'withdrawn');
        return;
      }
      await this.move(sql, s, 'cancelled', me.id);
      const t = this.terms(s), p = this.parties(s);
      if (from === 'funded' || (from === 'heading_to_pickup' && byCarrier)) {
        await this.settle(sql, s, money.refundedInFull(t, p));
      } else if (from === 'heading_to_pickup') {
        await this.settle(sql, s, money.cancelledOnTheWay(t, p, me.id === s.buyer_id ? 'buyer' : 'seller'));
      }
      await this.tell(sql, s, this.everyone(s).filter((u) => u !== me.id), 'الشحنة اتلغت.');
    });
    // A carrier who pulled out is no longer part of the shipment.
    return { id };
  }

  private async reopen(sql: Sql, s: Row, actor: number | null, offerStatus: 'active' | 'withdrawn') {
    await sql.run('UPDATE offers SET status = ? WHERE id = ?', [offerStatus, s.offer_id]);
    const people = this.everyone(s);
    await this.move(sql, s, 'open', actor, {
      offer_id: null, carrier_id: null, fee: null, buyer_total: null, commission: null, cancel_fee: null, pay_before: null,
    });
    await sql.run('UPDATE shipments SET open_before = GREATEST(open_before, NOW(3) + INTERVAL 1 HOUR) WHERE id = ?', [s.id]);
    await this.tell(sql, s, people, 'الاختيار اتلغى والشحنة رجعت تستقبل عروض.');
  }

  /** The buyer inspects and says no. Sound goods go back; anything else waits for staff. */
  async refuse(me: User, id: number, goodsAreFine: boolean, reason: string) {
    await this.db.tx(async (sql) => {
      const s = await this.lock(sql, id);
      if (s.buyer_id !== me.id) throw new AppError('not_found');
      if (s.status !== 'at_receiver') throw new AppError('wrong_status', { status: s.status });
      if (goodsAreFine) await this.startReturn(sql, s, me.id, 'buyer', reason);
      else await this.openDispute(sql, s, me.id, reason);
    });
    return this.view(me, id);
  }

  private async startReturn(sql: Sql, s: Row, actor: number, fault: 'buyer' | 'seller', note: string) {
    const { delivery_hours } = await readSettings(sql);
    await this.move(sql, s, 'returning', actor, { return_fault: fault, code_attempts: 0 }, note.slice(0, 500));
    await this.setDeadline(sql, s, delivery_hours);
    await this.tell(sql, s, this.everyone(s), 'البضاعة راجعة للبايع.');
  }

  private async openDispute(sql: Sql, s: Row, by: number | null, reason: string) {
    await this.move(sql, s, 'disputed', by);
    await sql.run('INSERT INTO disputes (shipment_id, opened_by, reason) VALUES (?, ?, ?)', [s.id, by, reason]);
    await this.tell(sql, s, this.everyone(s), 'فيه بلاغ على الشحنة. الفلوس محجوزة لحد ما نراجعه.');
  }

  async dispute(me: User, id: number, reason: string) {
    await this.db.tx(async (sql) => {
      const s = await this.lock(sql, id);
      if (!this.everyone(s).includes(me.id)) throw new AppError('not_found');
      await this.openDispute(sql, s, me.id, reason);
    });
    return this.view(me, id);
  }

  async resolve(staff: User, id: number, outcome: Outcome, note: string) {
    await this.db.tx(async (sql) => {
      const s = await this.lock(sql, id);
      if (this.everyone(s).includes(staff.id)) throw new AppError('conflict_of_interest');
      if (s.status !== 'disputed') throw new AppError('wrong_status', { status: s.status });
      if (outcome === 'deliver') {
        await this.finishDelivered(sql, s, staff.id);
      } else if (outcome === 'refund') {
        await this.move(sql, s, 'resolved', staff.id);
        await this.settle(sql, s, money.refundedInFull(this.terms(s), this.parties(s)));
        await this.tell(sql, s, this.everyone(s), 'البلاغ اتقفل والمبلغ راجع للمشتري.');
      } else {
        await this.startReturn(sql, s, staff.id, outcome === 'return_buyer_fault' ? 'buyer' : 'seller', note);
      }
      await sql.run(
        `UPDATE disputes SET status = 'resolved', outcome = ?, resolved_by = ?, note = ?
         WHERE shipment_id = ? AND status = 'open'`, [outcome, staff.id, note, id]);
      await audit(sql, staff, 'dispute.resolve', `shipment:${id}`, { outcome, note });
    });
    return this.view(staff, id);
  }

  async rate(me: User, id: number, to: number, stars: number, comment: string | null) {
    const s = await this.db.one('SELECT status, buyer_id, seller_id, carrier_id FROM shipments WHERE id = ?', [id]);
    if (!s || !this.everyone(s).includes(me.id)) throw new AppError('not_found');
    if (!['delivered', 'returned'].includes(s.status)) throw new AppError('wrong_status', { status: s.status });
    if (to === me.id || !this.everyone(s).includes(to)) throw new AppError('bad_input');
    await this.db.run(
      `INSERT INTO ratings (shipment_id, from_id, to_id, stars, comment) VALUES (?, ?, ?, ?, ?) AS n
       ON DUPLICATE KEY UPDATE stars = n.stars, comment = n.comment`, [id, me.id, to, stars, comment]);
  }

  /** Acts on deadlines that passed. Safe to run often, and from more than one server. */
  async sweep() {
    const due = await this.db.all<{ id: number }>(
      `SELECT id FROM shipments WHERE status = 'awaiting_payment' AND pay_before < NOW(3)
       UNION ALL SELECT id FROM shipments WHERE status IN ('awaiting_approval', 'open') AND open_before < NOW(3)
       UNION ALL SELECT id FROM shipments WHERE status IN (?) AND deliver_before < NOW(3)`, [ON_THE_JOB]);
    for (const { id } of due) {
      // One shipment that fails must not hold up the others.
      await this.db.tx((sql) => this.sweepOne(sql, id)).catch((e) => console.error(`sweep of shipment ${id}`, e));
    }
  }

  private async sweepOne(sql: Sql, id: number) {
    const s = await this.lock(sql, id);
    // Checked again under the lock: it may have moved on since the list was made.
    const late = (await sql.one(
      `SELECT pay_before < NOW(3) AS pay, open_before < NOW(3) AS offers, deliver_before < NOW(3) AS delivery
       FROM shipments WHERE id = ?`, [id]))!;
    if (s.status === 'awaiting_payment' && late.pay) {
      await this.reopen(sql, s, null, 'active');
    } else if (['awaiting_approval', 'open'].includes(s.status) && late.offers) {
      await this.move(sql, s, 'expired', null);
      await this.tell(sql, s, [s.creator_id], 'الشحنة انتهت مدتها.');
    } else if (ON_THE_JOB.includes(s.status) && late.delivery) {
      await this.openDispute(sql, s, null, 'الميعاد عدى من غير تسليم.');
    }
  }

  // ---- reading ----

  async list(me: User) {
    const rows = await this.db.all(
      `SELECT ${COLUMNS} FROM shipments s WHERE s.buyer_id = ? OR s.seller_id = ? OR s.carrier_id = ?
         OR (s.counterparty_phone = ? AND s.status = 'awaiting_approval') ORDER BY s.id DESC LIMIT 100`,
      [me.id, me.id, me.id, me.phone]);
    return rows.map((s) => ({ ...this.summary(s), myRoles: this.roles(me, s) }));
  }

  private roles(me: User, s: Row) {
    return (['buyer', 'seller', 'carrier'] as const).filter((r) => s[`${r}_id`] === me.id);
  }

  /** Safe for any carrier to see: no names, phones or money terms. */
  private summary(s: Row) {
    return {
      id: s.id, status: s.status as Status, description: s.description, category: s.category,
      weightKg: s.weight_kg, vehicleKind: s.vehicle_kind, goodsPrice: s.goods_price, askedFee: s.asked_fee,
      feePayer: s.fee_payer, createdAt: s.created_at, openBefore: s.open_before,
      pickup: { lat: s.pickup_lat, lng: s.pickup_lng, address: s.pickup_address },
      dropoff: { lat: s.dropoff_lat, lng: s.dropoff_lng, address: s.dropoff_address },
    };
  }

  async view(me: User, id: number) {
    const s = await this.db.one(`SELECT ${COLUMNS} FROM shipments s WHERE s.id = ?`, [id]);
    if (!s) throw new AppError('not_found');
    const photos = (await this.db.all('SELECT file_id FROM shipment_photos WHERE shipment_id = ?', [id])).map((p) => p.file_id);
    const myRoles = this.roles(me, s);
    const asked = s.status === 'awaiting_approval' && s.counterparty_phone === me.phone;
    if (!myRoles.length && !asked && !isStaff(me)) {
      if (s.status !== 'open' || !await this.isCarrier(this.db, me.id)) throw new AppError('not_found');
      return { ...this.summary(s), photos, myRoles };
    }
    const ids = this.everyone(s).filter((x) => x !== null);
    const users = ids.length ? await this.db.all('SELECT id, name, phone FROM users WHERE id IN (?)', [ids]) : [];
    // Phones are shared once the money is held, so nobody is called about a deal that isn't on.
    const person = (userId: number | null) => {
      const u = users.find((x) => x.id === userId);
      return u ? { id: u.id, name: u.name, phone: s.payment_id || u.id === me.id || isStaff(me) ? u.phone : null } : null;
    };
    const events = await this.db.all(
      `SELECT from_status AS \`from\`, to_status AS \`to\`, note, created_at AS at
       FROM shipment_events WHERE shipment_id = ? ORDER BY id`, [id]);
    const rated = (await this.db.all('SELECT to_id FROM ratings WHERE shipment_id = ? AND from_id = ?', [id, me.id])).map((r) => r.to_id);
    return {
      ...this.summary(s), photos, myRoles, needsMyApproval: asked, ratedByMe: rated,
      buyer: person(s.buyer_id), seller: person(s.seller_id), carrier: person(s.carrier_id),
      money: s.fee === null ? null : {
        fee: s.fee, buyerTotal: s.buyer_total,
        sellerGets: s.goods_price - money.sellerShare(s.fee, s.fee_payer),
        carrierGets: s.fee - s.commission, commission: s.commission, cancelFee: s.cancel_fee,
      },
      payBefore: s.pay_before, deliverBefore: s.deliver_before, pickupPhoto: s.pickup_photo,
      carrierAt: s.carrier_seen_at && { lat: s.carrier_lat, lng: s.carrier_lng, at: s.carrier_seen_at },
      events,
    };
  }
}

export const audit = (sql: Sql, who: User, action: string, target: string, detail: unknown) =>
  sql.run('INSERT INTO audit_log (actor_id, action, target, detail) VALUES (?, ?, ?, ?)',
    [who.id, action, target, JSON.stringify(detail)]);
