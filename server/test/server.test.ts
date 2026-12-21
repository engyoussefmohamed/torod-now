import { INestApplication } from '@nestjs/common';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { existsSync } from 'node:fs';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, afterEach, before, test } from 'node:test';
import { createConnection } from 'mysql2/promise';
import { createApp } from '../src/app';
import { Config } from '../src/config';
import { Db } from '../src/db';
import { FakePaymentProvider, PaymentProvider, PaymentsService } from '../src/payments';
import { ShipmentsService } from '../src/shipments.service';

// Always the project's own database on port 3307, and a name only tests use.
const server = 'mysql://root@127.0.0.1:3307';
const name = 'naql_test';

let app: INestApplication, db: Db, base: string, uploads: string, provider: FakePaymentProvider;

interface Person { id: number; phone: string; token: string }
interface Reply { status: number; body: any }

async function call(who: Person | null, method: string, path: string, body?: unknown): Promise<Reply> {
  const res = await fetch(base + path, {
    method,
    headers: { ...(who && { authorization: `Bearer ${who.token}` }), ...(body !== undefined && { 'content-type': 'application/json' }) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  return { status: res.status, body: text ? JSON.parse(text) : null };
}

async function ok(who: Person | null, method: string, path: string, body?: unknown): Promise<any> {
  const r = await call(who, method, path, body);
  assert.ok(r.status < 300, `${method} ${path} -> ${r.status} ${JSON.stringify(r.body)}`);
  return r.body;
}

async function fails(code: string, who: Person | null, method: string, path: string, body?: unknown) {
  const r = await call(who, method, path, body);
  assert.equal(r.body?.code, code, `${method} ${path} -> ${r.status} ${JSON.stringify(r.body)}`);
}

let nextPhone = 10_000_000;
async function person(): Promise<Person> {
  const phone = `010${nextPhone++}`;
  const { devCode } = await ok(null, 'POST', '/auth/start', { phone });
  const { token } = await ok(null, 'POST', '/auth/verify', { phone, code: devCode });
  const me = { id: 0, phone, token };
  me.id = (await ok(me, 'GET', '/me')).id;
  return me;
}

async function withRole(role: 'staff' | 'admin') {
  const p = await person();
  await db.run('UPDATE users SET role = ? WHERE id = ?', [role, p.id]);
  return p;
}

const png = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3]);
async function upload(who: Person, bytes = png) {
  const form = new FormData();
  form.append('file', new Blob([new Uint8Array(bytes)]), 'x.png');
  const res = await fetch(`${base}/files`, { method: 'POST', headers: { authorization: `Bearer ${who.token}` }, body: form });
  return { status: res.status, body: await res.json() as any };
}
const photo = async (who: Person) => (await upload(who)).body.id as string;

async function carrier(staff: Person): Promise<Person> {
  const c = await person();
  const file = await photo(c);
  await ok(c, 'POST', '/carrier', { idFront: file, idBack: file, selfie: file });
  const { vehicles } = await ok(c, 'POST', '/carrier/vehicles', { kind: 'suzuki', plate: 'س ص ع 123', licence: file });
  await ok(staff, 'PATCH', `/admin/carriers/${c.id}`, { status: 'approved' });
  await ok(staff, 'PATCH', `/admin/vehicles/${vehicles[0].id}`, { status: 'approved' });
  return c;
}

type Payer = 'buyer' | 'seller' | 'split';
const GOODS = 100_000, FEE = 10_000;

const draft = async (seller: Person, buyer: Person, payer: Payer, extra: object = {}) => ({
  role: 'seller', otherPhone: buyer.phone, feePayer: payer, goodsPrice: GOODS, askedFee: FEE,
  pickup: { lat: 30.0444, lng: 31.2357, address: 'وسط البلد، القاهرة' },
  dropoff: { lat: 30.0131, lng: 31.2089, address: 'الجيزة' },
  description: 'تلاجة مستعملة', category: 'goods', weightKg: 60, vehicleKind: 'suzuki',
  photos: [await photo(seller)], ...extra,
});

interface Deal { id: number; seller: Person; buyer: Person; carrier: Person; staff: Person }
let staff: Person;

async function openDeal(payer: Payer = 'buyer'): Promise<Deal> {
  const [seller, buyer, c] = await Promise.all([person(), person(), carrier(staff)]);
  const { id } = await ok(seller, 'POST', '/shipments', await draft(seller, buyer, payer));
  await ok(buyer, 'POST', `/shipments/${id}/answer`, { accept: true });
  return { id, seller, buyer, carrier: c, staff };
}

async function chosenDeal(payer: Payer = 'buyer') {
  const d = await openDeal(payer);
  await ok(d.carrier, 'POST', `/shipments/${d.id}/offers`, { price: FEE, etaMinutes: 30 });
  const chooser = payer === 'seller' ? d.seller : d.buyer;
  const [offer] = await ok(chooser, 'GET', `/shipments/${d.id}/offers`);
  await ok(chooser, 'POST', `/shipments/${d.id}/choose`, { offerId: offer.id, price: FEE });
  return d;
}

async function pay(d: Deal) {
  const { url, amount, paymentId } = await ok(d.buyer, 'POST', `/shipments/${d.id}/pay`);
  await ok(d.buyer, 'POST', url);
  return { amount: amount as number, paymentId: paymentId as string };
}

type Stage = 'funded' | 'heading' | 'transit' | 'arrived';
async function dealAt(stage: Stage, payer: Payer = 'buyer') {
  const d = await chosenDeal(payer);
  const paid = await pay(d);
  if (stage !== 'funded') await ok(d.carrier, 'POST', `/shipments/${d.id}/head`);
  if (stage === 'transit' || stage === 'arrived') {
    const { code } = await ok(d.seller, 'GET', `/shipments/${d.id}/code`);
    await ok(d.carrier, 'POST', `/shipments/${d.id}/pickup`, { code, photo: await photo(d.carrier) });
  }
  if (stage === 'arrived') await ok(d.carrier, 'POST', `/shipments/${d.id}/arrive`);
  return { ...d, ...paid };
}

const statusOf = async (d: Deal) => (await ok(d.seller, 'GET', `/shipments/${d.id}`)).status;
const balanceOf = async (p: Person) => (await ok(p, 'GET', '/wallet')).balance;

/** Where every piastre of one deal ended up. */
async function ending(d: Deal) {
  const revenue = await db.one(
    `SELECT COALESCE(SUM(e.amount), 0) AS n FROM ledger_entries e JOIN ledger_txns t ON t.id = e.txn_id
     WHERE e.account = 'revenue' AND t.shipment_id = ?`, [d.id]);
  const held = await db.one(
    `SELECT COALESCE(SUM(amount), 0) AS n FROM ledger_entries WHERE account = 'escrow' AND owner_id = ?`, [d.id]);
  const refund = await db.one(
    `SELECT COALESCE(SUM(amount), 0) AS n FROM transfers WHERE kind = 'refund' AND user_id = ?`, [d.buyer.id]);
  return {
    refund: Number(refund!.n), seller: await balanceOf(d.seller), carrier: await balanceOf(d.carrier),
    platform: Number(revenue!.n), held: Number(held!.n),
  };
}

before(async () => {
  const c = await createConnection(`${server}/`);
  await c.query(`DROP DATABASE IF EXISTS ${name}`);
  await c.end();
  uploads = await mkdtemp(join(tmpdir(), 'naql-'));
  const config = new Config(`${server}/${name}`, 'test-secret-test-secret-test-secret', uploads, true);
  db = await Db.open(config.databaseUrl);
  app = await createApp(config, db);
  await app.listen(0, '127.0.0.1');
  base = await app.getUrl();
  provider = app.get(PaymentProvider);
  staff = await withRole('staff');
});

after(async () => {
  await app?.close();
  await db?.close();
  if (uploads) await rm(uploads, { recursive: true, force: true });
});

afterEach(async () => {
  const bad = await db.all('SELECT txn_id FROM ledger_entries GROUP BY txn_id HAVING SUM(amount) <> 0');
  assert.deepEqual(bad, [], 'every ledger transaction adds up to zero');
});

// ---- money rules: every row of the plan's table, for each fee payer ----

const buyerPays = { buyer: 110_000, seller: 100_000, split: 105_000 };
const sellerGets = { buyer: 100_000, seller: 90_000, split: 95_000 };

for (const payer of ['buyer', 'seller', 'split'] as const) {
  test(`fee on ${payer}: delivered`, async () => {
    const d = await dealAt('arrived', payer);
    assert.equal(d.amount, buyerPays[payer]);
    const { code } = await ok(d.buyer, 'GET', `/shipments/${d.id}/code`);
    const done = await ok(d.carrier, 'POST', `/shipments/${d.id}/deliver`, { code });
    assert.equal(done.status, 'delivered');
    assert.deepEqual(await ending(d), { refund: 0, seller: sellerGets[payer], carrier: 9_000, platform: 1_000, held: 0 });
  });

  test(`fee on ${payer}: cancelled before the carrier moves`, async () => {
    const d = await dealAt('funded', payer);
    await ok(d.buyer, 'POST', `/shipments/${d.id}/cancel`);
    assert.deepEqual(await ending(d), { refund: buyerPays[payer], seller: 0, carrier: 0, platform: 0, held: 0 });
  });

  test(`fee on ${payer}: buyer cancels on the way`, async () => {
    const d = await dealAt('heading', payer);
    await ok(d.buyer, 'POST', `/shipments/${d.id}/cancel`);
    assert.deepEqual(await ending(d), { refund: buyerPays[payer] - 2_500, seller: 0, carrier: 2_500, platform: 0, held: 0 });
  });

  test(`fee on ${payer}: seller cancels on the way and owes the fee`, async () => {
    const d = await dealAt('heading', payer);
    await ok(d.seller, 'POST', `/shipments/${d.id}/cancel`);
    assert.deepEqual(await ending(d), { refund: buyerPays[payer], seller: -2_500, carrier: 2_500, platform: 0, held: 0 });
  });

  test(`fee on ${payer}: carrier cancels on the way`, async () => {
    const d = await dealAt('heading', payer);
    await ok(d.carrier, 'POST', `/shipments/${d.id}/cancel`);
    assert.deepEqual(await ending(d), { refund: buyerPays[payer], seller: 0, carrier: 0, platform: 0, held: 0 });
  });

  test(`fee on ${payer}: buyer refuses sound goods`, async () => {
    const d = await dealAt('arrived', payer);
    await ok(d.buyer, 'POST', `/shipments/${d.id}/refuse`, { goodsAreFine: true, reason: 'غيرت رأيي' });
    const { code } = await ok(d.seller, 'GET', `/shipments/${d.id}/code`);
    await ok(d.carrier, 'POST', `/shipments/${d.id}/returned`, { code });
    assert.deepEqual(await ending(d), { refund: buyerPays[payer] - FEE, seller: 0, carrier: 9_000, platform: 1_000, held: 0 });
  });

  test(`fee on ${payer}: wrong goods, staff sends them back at the seller's cost`, async () => {
    const d = await dealAt('arrived', payer);
    await ok(d.buyer, 'POST', `/shipments/${d.id}/refuse`, { goodsAreFine: false, reason: 'البضاعة مكسورة' });
    assert.equal((await ending(d)).held, buyerPays[payer]);
    await ok(staff, 'POST', `/admin/shipments/${d.id}/resolve`, { outcome: 'return_seller_fault', note: 'الصور واضحة' });
    const { code } = await ok(d.seller, 'GET', `/shipments/${d.id}/code`);
    await ok(d.carrier, 'POST', `/shipments/${d.id}/returned`, { code });
    assert.deepEqual(await ending(d), { refund: buyerPays[payer], seller: -FEE, carrier: 9_000, platform: 1_000, held: 0 });
  });

  test(`fee on ${payer}: staff refunds the buyer or releases the money`, async () => {
    const lost = await dealAt('transit', payer);
    await ok(lost.buyer, 'POST', `/shipments/${lost.id}/dispute`, { reason: 'الناقل اختفى' });
    await ok(staff, 'POST', `/admin/shipments/${lost.id}/resolve`, { outcome: 'refund', note: 'مفيش رد' });
    assert.deepEqual(await ending(lost), { refund: buyerPays[payer], seller: 0, carrier: 0, platform: 0, held: 0 });

    const fine = await dealAt('arrived', payer);
    await ok(fine.carrier, 'POST', `/shipments/${fine.id}/dispute`, { reason: 'مش عايز يدي الكود' });
    await ok(staff, 'POST', `/admin/shipments/${fine.id}/resolve`, { outcome: 'deliver', note: 'استلم فعلا' });
    assert.deepEqual(await ending(fine), { refund: 0, seller: sellerGets[payer], carrier: 9_000, platform: 1_000, held: 0 });
  });
}

test('moving your own things: only the fee is held', async () => {
  const [me, c] = await Promise.all([person(), carrier(staff)]);
  const body = { ...(await draft(me, me, 'buyer')), goodsPrice: 0, otherPhone: undefined };
  const { id, status } = await ok(me, 'POST', '/shipments', body);
  assert.equal(status, 'open');
  await ok(c, 'POST', `/shipments/${id}/offers`, { price: FEE, etaMinutes: 10 });
  const [offer] = await ok(me, 'GET', `/shipments/${id}/offers`);
  await ok(me, 'POST', `/shipments/${id}/choose`, { offerId: offer.id, price: FEE });
  const { url, amount } = await ok(me, 'POST', `/shipments/${id}/pay`);
  assert.equal(amount, FEE);
  await ok(me, 'POST', url);
  await ok(c, 'POST', `/shipments/${id}/head`);
  const pickup = await ok(me, 'GET', `/shipments/${id}/code`);
  await ok(c, 'POST', `/shipments/${id}/pickup`, { code: pickup.code, photo: await photo(c) });
  await ok(c, 'POST', `/shipments/${id}/arrive`);
  const delivery = await ok(me, 'GET', `/shipments/${id}/code`);
  assert.deepEqual([pickup.use, delivery.use], ['pickup', 'delivery']);
  await ok(c, 'POST', `/shipments/${id}/deliver`, { code: delivery.code });
  assert.equal(await balanceOf(c), 9_000);
  assert.equal(await balanceOf(me), 0);
});

// ---- things happening at the same moment ----

test('two offers chosen at once: one wins', async () => {
  const d = await openDeal();
  const second = await carrier(staff);
  for (const c of [d.carrier, second]) await ok(c, 'POST', `/shipments/${d.id}/offers`, { price: FEE, etaMinutes: 30 });
  const offers = await ok(d.buyer, 'GET', `/shipments/${d.id}/offers`);
  const replies = await Promise.all(offers.map((o: any) =>
    call(d.buyer, 'POST', `/shipments/${d.id}/choose`, { offerId: o.id, price: FEE })));
  assert.deepEqual(replies.map((r) => r.status).sort(), [200, 409]);
});

test('the delivery code entered many times at once pays once', async () => {
  const d = await dealAt('arrived');
  const { code } = await ok(d.buyer, 'GET', `/shipments/${d.id}/code`);
  const replies = await Promise.all(Array.from({ length: 6 }, () =>
    call(d.carrier, 'POST', `/shipments/${d.id}/deliver`, { code })));
  assert.equal(replies.filter((r) => r.status === 200).length, 1);
  assert.equal(await balanceOf(d.seller), GOODS);
});

async function webhook(news: object, signature?: string) {
  const raw = JSON.stringify(news);
  const res = await fetch(`${base}/webhooks/payment`, {
    method: 'POST', body: raw,
    headers: { 'content-type': 'application/json', 'x-signature': signature ?? provider.sign(raw) },
  });
  return res.status;
}

test('repeated payment news holds the money once', async () => {
  const d = await chosenDeal();
  const { paymentId, amount } = await ok(d.buyer, 'POST', `/shipments/${d.id}/pay`);
  const news = { paymentId, amount, ok: true, ref: 'r1' };
  const replies = await Promise.all(Array.from({ length: 5 }, () => webhook(news)));
  assert.deepEqual(replies, [204, 204, 204, 204, 204]);
  assert.deepEqual(await ending(d), { refund: 0, seller: 0, carrier: 0, platform: 0, held: 110_000 });
});

test('payment news with a false signature changes nothing', async () => {
  const d = await chosenDeal();
  const { paymentId, amount } = await ok(d.buyer, 'POST', `/shipments/${d.id}/pay`);
  assert.equal(await webhook({ paymentId, amount, ok: true, ref: 'x' }, 'a'.repeat(64)), 401);
  assert.equal(await webhook({ paymentId, amount, ok: true, ref: 'x' }, ''), 401);
  assert.equal(await statusOf(d), 'awaiting_payment');
});

test('a wrong amount is sent back and the shipment is not funded', async () => {
  const d = await chosenDeal();
  const { paymentId } = await ok(d.buyer, 'POST', `/shipments/${d.id}/pay`);
  assert.equal(await webhook({ paymentId, amount: 500, ok: true, ref: 'x' }), 204);
  assert.equal(await statusOf(d), 'awaiting_payment');
  assert.deepEqual(await ending(d), { refund: 500, seller: 0, carrier: 0, platform: 0, held: 0 });
});

test('paying after the time ran out: offers reopen and the money goes back', async () => {
  const d = await chosenDeal();
  const { paymentId, amount } = await ok(d.buyer, 'POST', `/shipments/${d.id}/pay`);
  await db.run('UPDATE shipments SET pay_before = NOW(3) - INTERVAL 1 SECOND WHERE id = ?', [d.id]);
  await app.get(ShipmentsService).sweep();
  assert.equal(await statusOf(d), 'open');
  assert.equal(await webhook({ paymentId, amount, ok: true, ref: 'late' }), 204);
  assert.equal(await statusOf(d), 'open');
  assert.deepEqual(await ending(d), { refund: 110_000, seller: 0, carrier: 0, platform: 0, held: 0 });
  const [offer] = await ok(d.buyer, 'GET', `/shipments/${d.id}/offers`);
  assert.equal(offer.status, 'active');
});

test('a missed delivery deadline opens a dispute and keeps the money held', async () => {
  const d = await dealAt('transit');
  await db.run('UPDATE shipments SET deliver_before = NOW(3) - INTERVAL 1 SECOND WHERE id = ?', [d.id]);
  await Promise.all([app.get(ShipmentsService).sweep(), app.get(ShipmentsService).sweep()]);
  assert.equal(await statusOf(d), 'disputed');
  assert.equal((await ending(d)).held, 110_000);
  const n = await db.one('SELECT COUNT(*) AS n FROM disputes WHERE shipment_id = ?', [d.id]);
  assert.equal(n!.n, 1);
});

// ---- who may do what ----

test('the carrier never gets a code, and five wrong tries lock it', async () => {
  const d = await dealAt('arrived');
  await fails('not_found', d.carrier, 'GET', `/shipments/${d.id}/code`);
  await fails('not_found', d.seller, 'GET', `/shipments/${d.id}/code`);
  const { code } = await ok(d.buyer, 'GET', `/shipments/${d.id}/code`);
  assert.ok(!JSON.stringify(await ok(d.carrier, 'GET', `/shipments/${d.id}`)).includes(code));
  const wrong = code === '000000' ? '000001' : '000000';
  for (let i = 0; i < 5; i++) await fails('wrong_code', d.carrier, 'POST', `/shipments/${d.id}/deliver`, { code: wrong });
  await fails('code_locked', d.carrier, 'POST', `/shipments/${d.id}/deliver`, { code });
  const fresh = await ok(d.buyer, 'POST', `/shipments/${d.id}/code`);
  await ok(d.carrier, 'POST', `/shipments/${d.id}/deliver`, { code: fresh.code });
});

test('staff cannot judge a shipment they are part of', async () => {
  const d = await dealAt('arrived');
  await db.run(`UPDATE users SET role = 'staff' WHERE id = ?`, [d.carrier.id]);
  await ok(d.carrier, 'POST', `/shipments/${d.id}/dispute`, { reason: 'مشكلة في التسليم' });
  await fails('conflict_of_interest', d.carrier, 'POST', `/admin/shipments/${d.id}/resolve`, { outcome: 'deliver', note: 'لصالحي' });
});

test('strangers see nothing, and steps cannot be skipped', async () => {
  const d = await dealAt('funded');
  const [stranger, other] = await Promise.all([person(), carrier(staff)]);
  for (const p of [stranger, other]) {
    await fails('not_found', p, 'GET', `/shipments/${d.id}`);
    await fails('not_found', p, 'GET', `/shipments/${d.id}/offers`);
    await fails('not_found', p, 'POST', `/shipments/${d.id}/cancel`);
    await fails('not_found', p, 'POST', `/shipments/${d.id}/head`);
  }
  await fails('login_required', null, 'GET', `/shipments/${d.id}`);
  await fails('forbidden', stranger, 'GET', '/admin/carriers');
  await fails('forbidden', staff, 'PATCH', '/admin/settings', { commission_bps: 1 });
  await fails('wrong_status', d.carrier, 'POST', `/shipments/${d.id}/arrive`);
  await fails('wrong_status', d.carrier, 'POST', `/shipments/${d.id}/deliver`, { code: '123456' });
  await ok(d.carrier, 'POST', `/shipments/${d.id}/head`);
  const { code } = await ok(d.seller, 'GET', `/shipments/${d.id}/code`);
  await ok(d.carrier, 'POST', `/shipments/${d.id}/pickup`, { code, photo: await photo(d.carrier) });
  for (const p of [d.buyer, d.seller, d.carrier]) await fails('wrong_status', p, 'POST', `/shipments/${d.id}/cancel`);
});

test('offers: only verified carriers, within the goods cap, at the price the buyer saw', async () => {
  const d = await openDeal();
  await fails('not_carrier', await person(), 'POST', `/shipments/${d.id}/offers`, { price: FEE, etaMinutes: 5 });
  await fails('conflict_of_interest', d.buyer, 'POST', `/shipments/${d.id}/offers`, { price: FEE, etaMinutes: 5 });
  await ok(d.carrier, 'POST', `/shipments/${d.id}/offers`, { price: FEE, etaMinutes: 5 });
  const [offer] = await ok(d.buyer, 'GET', `/shipments/${d.id}/offers`);
  await ok(d.carrier, 'POST', `/shipments/${d.id}/offers`, { price: FEE * 2, etaMinutes: 5 });
  await fails('offer_gone', d.buyer, 'POST', `/shipments/${d.id}/choose`, { offerId: offer.id, price: FEE });
  await fails('forbidden', d.seller, 'POST', `/shipments/${d.id}/choose`, { offerId: offer.id, price: FEE * 2 });

  const { id } = await ok(d.seller, 'POST', '/shipments', await draft(d.seller, d.buyer, 'seller', { goodsPrice: 300_000 }));
  await fails('wrong_status', d.carrier, 'POST', `/shipments/${id}/offers`, { price: FEE, etaMinutes: 5 });
  await ok(d.buyer, 'POST', `/shipments/${id}/answer`, { accept: true });
  await fails('over_cap', d.carrier, 'POST', `/shipments/${id}/offers`, { price: FEE, etaMinutes: 5 });
  await fails('fee_over_goods', d.carrier, 'POST', `/shipments/${id}/offers`, { price: 300_001, etaMinutes: 5 });
});

test('nearby finds close shipments only, without private details', async () => {
  const d = await openDeal();
  const here = await ok(d.carrier, 'GET', '/shipments/nearby?lat=30.05&lng=31.24&km=5');
  const found = here.find((s: any) => s.id === d.id);
  assert.ok(found && found.metres > 500 && found.metres < 1000, `metres: ${found?.metres}`);
  assert.deepEqual([found.pickup.lat, found.pickup.lng], [30.0444, 31.2357]);
  assert.ok(!JSON.stringify(here).includes(d.seller.phone.slice(1)));
  const alex = await ok(d.carrier, 'GET', '/shipments/nearby?lat=31.2&lng=29.92&km=50');
  assert.ok(!alex.some((s: any) => s.id === d.id));
});

test('identity papers stay private, and only images are accepted', async () => {
  const [a, b] = await Promise.all([person(), person()]);
  const id = await photo(a);
  const read = (p: Person) => fetch(`${base}/files/${id}`, { headers: { authorization: `Bearer ${p.token}` } });
  assert.deepEqual([(await read(a)).status, (await read(staff)).status, (await read(b)).status], [200, 200, 404]);
  assert.equal((await upload(a, Buffer.from('<script>alert(1)</script>'))).status, 400);
  await fails('bad_input', b, 'POST', '/carrier', { idFront: id, idBack: id, selfie: id });
});

// ---- wallet ----

test('withdrawing: once per key, never more than the balance', async () => {
  const d = await dealAt('arrived');
  const { code } = await ok(d.buyer, 'GET', `/shipments/${d.id}/code`);
  await ok(d.carrier, 'POST', `/shipments/${d.id}/deliver`, { code });
  const take = { key: randomUUID(), amount: 60_000, destination: '01012345678' };
  const same = await Promise.all([1, 2, 3].map(() => call(d.seller, 'POST', '/wallet/withdraw', take)));
  assert.deepEqual(same.map((r) => r.status), [200, 200, 200]);
  assert.equal(await balanceOf(d.seller), 40_000);
  const race = await Promise.all([1, 2].map(() => call(d.seller, 'POST', '/wallet/withdraw', { ...take, key: randomUUID(), amount: 40_000 })));
  assert.deepEqual(race.map((r) => r.status).sort(), [200, 409]);
  assert.equal(await balanceOf(d.seller), 0);
});

test('transfers: sent once, retried when unsure, returned to the balance when refused', async () => {
  const payments = app.get(PaymentsService);
  const row = (key: string) => db.one('SELECT status FROM transfers WHERE id = ?', [key]).then((r) => r!.status);
  await payments.sendTransfers();

  const d = await dealAt('arrived');
  const { code } = await ok(d.buyer, 'GET', `/shipments/${d.id}/code`);
  await ok(d.carrier, 'POST', `/shipments/${d.id}/deliver`, { code });
  const key = randomUUID();
  await ok(d.seller, 'POST', '/wallet/withdraw', { key, amount: 50_000, destination: '01012345678' });

  provider.failNext = new Error('timeout');
  await payments.sendTransfers();
  assert.equal(await row(key), 'processing');
  await payments.sendTransfers();
  assert.equal(provider.sent.has(key), false, 'not retried straight away');
  await db.run('UPDATE transfers SET claimed_at = NOW(3) - INTERVAL 6 MINUTE WHERE id = ?', [key]);
  await Promise.all([payments.sendTransfers(), payments.sendTransfers()]);
  assert.equal(await row(key), 'done');
  assert.equal(provider.sent.get(key), 50_000);

  const refused = randomUUID();
  await ok(d.seller, 'POST', '/wallet/withdraw', { key: refused, amount: 50_000, destination: '01012345678' });
  provider.failNext = { ok: false, error: 'wrong wallet' };
  await payments.sendTransfers();
  assert.equal(await row(refused), 'failed');
  assert.equal(await balanceOf(d.seller), 50_000);
});

// ---- accounts and settings ----

test('the ledger cannot be edited, even straight in the database', async () => {
  await assert.rejects(db.run('UPDATE ledger_entries SET amount = 1 LIMIT 1'), /append-only/);
  await assert.rejects(db.run('DELETE FROM ledger_txns LIMIT 1'), /append-only/);
});

test('a new commission applies to new deals only', async () => {
  const admin = await withRole('admin');
  const old = await dealAt('arrived');
  await ok(admin, 'PATCH', '/admin/settings', { commission_bps: 2000 });
  try {
    const { code } = await ok(old.buyer, 'GET', `/shipments/${old.id}/code`);
    await ok(old.carrier, 'POST', `/shipments/${old.id}/deliver`, { code });
    assert.equal(await balanceOf(old.carrier), 9_000);
    const fresh = await chosenDeal();
    assert.equal((await ok(fresh.buyer, 'GET', `/shipments/${fresh.id}`)).money.commission, 2_000);
  } finally {
    await ok(admin, 'PATCH', '/admin/settings', { commission_bps: 1000 });
  }
  await fails('bad_input', admin, 'PATCH', '/admin/settings', { commission_bps: 9999 });
  await fails('bad_input', admin, 'PATCH', '/admin/settings', { nonsense: 1 });
  const a = await ok(admin, 'GET', '/admin/accounts');
  assert.equal(a.atProvider, a.held + a.owedToUsers + a.revenue);
});

test('login codes: five tries, one a minute, used once', async () => {
  const phone = `012${nextPhone++}`;
  const { devCode } = await ok(null, 'POST', '/auth/start', { phone });
  await fails('too_soon', null, 'POST', '/auth/start', { phone });
  const wrong = devCode === '000000' ? '000001' : '000000';
  for (let i = 0; i < 5; i++) await fails('wrong_code', null, 'POST', '/auth/verify', { phone, code: wrong });
  await fails('code_locked', null, 'POST', '/auth/verify', { phone, code: devCode });
  await fails('bad_input', null, 'POST', '/auth/start', { phone: '12345' });
});

test('ratings: only people on a finished shipment', async () => {
  const d = await dealAt('arrived');
  await fails('wrong_status', d.buyer, 'POST', `/shipments/${d.id}/ratings`, { to: d.carrier.id, stars: 5 });
  const { code } = await ok(d.buyer, 'GET', `/shipments/${d.id}/code`);
  await ok(d.carrier, 'POST', `/shipments/${d.id}/deliver`, { code });
  await ok(d.buyer, 'POST', `/shipments/${d.id}/ratings`, { to: d.carrier.id, stars: 4 });
  assert.deepEqual((await ok(d.buyer, 'GET', `/shipments/${d.id}`)).ratedByMe, [d.carrier.id]);
  await fails('not_found', await person(), 'POST', `/shipments/${d.id}/ratings`, { to: d.carrier.id, stars: 1 });
  await fails('bad_input', d.buyer, 'POST', `/shipments/${d.id}/ratings`, { to: d.buyer.id, stars: 5 });
});

test('deleting an account: not while in use, then nothing personal is left', async () => {
  const d = await dealAt('arrived');
  await fails('account_in_use', d.carrier, 'DELETE', '/me');
  const { code } = await ok(d.buyer, 'GET', `/shipments/${d.id}/code`);
  await ok(d.carrier, 'POST', `/shipments/${d.id}/deliver`, { code });
  await fails('account_in_use', d.carrier, 'DELETE', '/me'); // still has money
  await ok(d.carrier, 'POST', '/wallet/withdraw', { key: randomUUID(), amount: 9_000, destination: '01012345678' });
  await fails('account_in_use', d.carrier, 'DELETE', '/me'); // the transfer is not done yet
  await app.get(PaymentsService).sendTransfers();
  const paper = await db.one('SELECT id_front_file AS id FROM carrier_profiles WHERE user_id = ?', [d.carrier.id]);
  await ok(d.carrier, 'DELETE', '/me');
  await fails('login_required', d.carrier, 'GET', '/me');
  const u = await db.one('SELECT phone, name FROM users WHERE id = ?', [d.carrier.id]);
  assert.deepEqual({ ...u }, { phone: `deleted-${d.carrier.id}`, name: '' });
  assert.equal(existsSync(join(uploads, paper!.id)), false);
  assert.equal(await statusOf(d), 'delivered');
});

test('logging out ends the login, and the store pages are public', async () => {
  const p = await person();
  await ok(p, 'POST', '/auth/logout');
  await fails('login_required', p, 'GET', '/me');
  for (const page of ['privacy', 'terms', 'delete-account']) {
    const res = await fetch(`${base}/${page}`);
    assert.equal(res.status, 200);
    assert.match(res.headers.get('content-type')!, /text\/html/);
  }
});
