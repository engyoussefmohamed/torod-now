// Plays the seller, buyer, carrier and staff in real browsers against the real
// server, on a database and ports of its own, so it can run beside start.cmd.
// Build first (see README): the server, and both web apps into e2e/build.
// Pictures go to e2e/shots.
import { spawn } from 'node:child_process';
import { mkdirSync, readFileSync, rmSync, existsSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import mysql from 'mysql2/promise';
import puppeteer from 'puppeteer-core';
import { openSites } from './sites.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, '..');
const shots = join(here, 'shots');
rmSync(shots, { recursive: true, force: true });
mkdirSync(shots, { recursive: true });

const sql = await mysql.createConnection({ host: '127.0.0.1', port: 3307, user: 'root' });
await sql.query('DROP DATABASE IF EXISTS torod_e2e');

const sites = await openSites([5101], 5102, { app: join(here, 'build/app'), admin: join(here, 'build/admin') });

const server = spawn('dotnet', [join(here, 'build/server/Torod.Api.dll')], {
  stdio: ['ignore', 'pipe', 'inherit'],
  env: {
    ...process.env, ASPNETCORE_ENVIRONMENT: 'Testing', ASPNETCORE_URLS: 'http://localhost:3100',
    ConnectionStrings__Db: 'Server=127.0.0.1;Port=3307;User ID=root;Database=torod_e2e',
    App__DevMode: 'true', App__Secret: 'e2e-secret-e2e-secret-e2e-secret-00', App__UploadDir: join(here, 'uploads'),
    App__SupportPhone: '01000000099',
  },
});
await new Promise((ok, no) => {
  server.stdout.on('data', (text) => String(text).includes('Now listening') && ok());
  server.once('exit', () => no(new Error('server stopped')));
});

const picture = join(here, 'box.png');
if (!existsSync(picture)) writeFileSync(picture, readFileSync(join(root, 'app/web/icons/Icon-192.png')));

const chrome = process.env.CHROME ?? 'C:/Program Files/Google/Chrome/Application/chrome.exe';
const browser = await puppeteer.launch({ executablePath: chrome, headless: true, args: ['--force-device-scale-factor=1', '--lang=ar'] });
const pause = (ms) => new Promise((r) => setTimeout(r, ms));

class Person {
  static async open(name, url, size) {
    const p = new Person();
    p.name = name;
    everyone.push(p);
    const context = await browser.createBrowserContext();
    await context.overridePermissions(url, ['geolocation']);
    p.page = await context.newPage();
    await p.page.setGeolocation({ latitude: 30.05, longitude: 31.24 });
    await p.page.setViewport(size);
    p.errors = [];
    p.page.on('pageerror', (e) => p.errors.push(`after ${p.last}: ${e}`));
    p.page.on('console', (m) => m.type() === 'error' && !/tile|Failed to load resource/.test(m.text()) && p.errors.push(`after ${p.last}: ${m.text()}`));
    await p.page.goto(url);
    return p;
  }

  /** The middle of the smallest thing on screen whose words include [text]. */
  find(text, kind) {
    return this.page.evaluate((text, kind) => {
      const all = [...document.querySelectorAll('flt-semantics, flt-semantics input, flt-semantics textarea, flt-semantics span')];
      const hits = [];
      for (const e of all) {
        const field = e.matches('input, textarea');
        if (kind === 'field' && !field) continue;
        if (kind === 'button' && !e.matches('[role=button], [role=tab], [role=radio], [role=checkbox], [role=menuitem], [flt-tappable]')) continue;
        const words = `${e.getAttribute('aria-label') ?? ''} ${field ? e.placeholder ?? '' : e.textContent ?? ''}`.replaceAll('\u200E', '');
        if (!words.includes(text)) continue;
        const r = e.getBoundingClientRect();
        if (r.width < 2 || r.height < 2 || r.bottom < 0 || r.top > innerHeight) continue;
        const x = r.left + r.width / 2, y = (Math.max(r.top, 0) + Math.min(r.bottom, innerHeight)) / 2;
        // Under a pinned bar it can't be pressed, so it doesn't count until scrolled out.
        if (kind) {
          const top = document.elementFromPoint(x, y);
          if (!top || !(e === top || e.contains(top))) continue;
        }
        hits.push({ x, y, area: r.width * r.height, off: e.getAttribute('aria-disabled') === 'true' });
      }
      return hits.sort((a, b) => a.area - b.area)[0] ?? null;
    }, text, kind);
  }

  async see(text, kind, ms = 20000) {
    const end = Date.now() + ms;
    for (let turn = 0; Date.now() < end; turn++) {
      const hit = await this.find(text, kind);
      if (hit && !hit.off) return hit;
      // Looks further down, then back up: lists only build what is on screen.
      if (turn > 4) {
        const { width, height } = this.page.viewport();
        await this.page.mouse.move(width / 2, height * 0.75); // below any map at the top
        await this.page.mouse.wheel({ deltaY: turn % 12 < 8 ? 250 : -700 });
      }
      await pause(250);
    }
    const fields = await this.page.evaluate(() => [...document.querySelectorAll('input, textarea')].map((e) => {
      const r = e.getBoundingClientRect();
      const top = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
      return `${e.outerHTML.slice(0, 300)} at ${Math.round(r.left)},${Math.round(r.top)} ${Math.round(r.width)}x${Math.round(r.height)} under ${top?.outerHTML.slice(0, 200)}`;
    }));
    console.log('fields:', fields);
    const words = await this.page.evaluate(() => document.querySelector('flt-semantics-host')?.textContent?.slice(0, 1500));
    throw new Error(`${this.name} does not see "${text}" (${kind ?? 'any'}). On screen: ${words}\nerrors: ${this.errors.join('\n')}`);
  }

  /** Waits until the thing stops moving: pages and sheets slide in. */
  async steady(text, kind) {
    let last = await this.see(text, kind);
    for (let same = 0; same < 3;) {
      await pause(50);
      const now = await this.see(text, kind);
      same = Math.abs(now.x - last.x) < 1 && Math.abs(now.y - last.y) < 1 ? same + 1 : 0;
      last = now;
    }
    return last;
  }

  async tap(text, kind = 'button') {
    const { x, y } = await this.steady(text, kind);
    this.last = `tap ${text}`;
    await this.page.mouse.click(x, y);
    await pause(200);
  }

  /** Taps [button] until [field] shows: says so when one tap was not enough. */
  async open(button, field) {
    for (let turn = 1; ; turn++) {
      // From the top, so the button isn't half under the app bar.
      const { width, height } = this.page.viewport();
      await this.page.mouse.move(width / 2, height * 0.75);
      await this.page.mouse.wheel({ deltaY: -5000 });
      await pause(400);
      await this.tap(button);
      try { return await this.see(field, 'field', 5000); } catch (e) { if (turn === 3) throw e; }
      console.log(`  ${this.name}: tapped "${button}" again`);
    }
  }

  async type(label, text) {
    const { x, y } = await this.steady(label, 'field');
    this.last = `type ${label}`;
    await this.page.mouse.click(x, y, { count: 3 });
    await pause(250);
    await this.page.keyboard.type(text, { delay: 15 });
    await pause(150);
  }

  async photo(button) {
    const hit = await this.steady(button, 'button');
    const [chooser] = await Promise.all([this.page.waitForFileChooser({ timeout: 15000 }), this.page.mouse.click(hit.x, hit.y)]);
    const saved = this.page.waitForResponse((r) => r.url().endsWith('/files') && r.request().method() === 'POST');
    await chooser.accept([picture]);
    if (!(await saved).ok()) throw new Error(`${this.name}: photo refused`);
  }

  async shot(name) {
    let last = null;
    for (let i = 0; i < 12; i++) { // until two pictures in a row are the same
      const now = Buffer.from(await this.page.screenshot());
      if (last?.equals(now)) break;
      last = now;
      await pause(80);
    }
    writeFileSync(join(shots, `${name}-${this.name}.png`), last);
  }

  /** The code a real server would send by SMS. */
  async sentCode() {
    await this.see('الكود التجريبي');
    return this.page.evaluate(() => /الكود التجريبي: (\d{6})/.exec(document.querySelector('flt-semantics-host').textContent
      + [...document.querySelectorAll('[aria-label]')].map((e) => e.getAttribute('aria-label')).join(' '))[1]);
  }

  async logIn(phone, name) {
    await this.type('رقم الموبايل', phone);
    await this.tap('ابعت الكود');
    await this.type('كود الدخول', await this.sentCode());
    await this.tap('دخول');
    if (name) {
      await this.type('الاسم', name);
      await this.tap('يلا نبدأ');
    }
  }

  async place(title, address) {
    await this.tap(title);
    await this.see('العنوان بالتفصيل');
    const { width, height } = this.page.viewport();
    await this.page.mouse.click(width / 2 + (title.includes('تسليم') ? 60 : -30), height * 0.3);
    await pause(600);
    await this.type('العنوان بالتفصيل', address);
    await this.tap('تأكيد المكان');
  }

  /** The six digits shown to whoever holds the code. */
  async code() {
    await this.see('قوله للناقل');
    return this.page.evaluate(() => {
      const words = [...document.querySelectorAll('[aria-label], flt-semantics')].map((e) => `${e.getAttribute('aria-label') ?? ''} ${e.textContent}`).join(' ');
      return /الكود ((?:\d ){5}\d)/.exec(words)[1].replaceAll(' ', '');
    });
  }
}

const phone = { width: 390, height: 844 };
const everyone = [];
const step = (text) => console.log(`- ${text}`);
let failed = false;
try {
  const [seller, buyer, carrier, staff] = await Promise.all([
    Person.open('seller', 'http://localhost:5101/', phone), Person.open('buyer', 'http://localhost:5101/', phone),
    Person.open('carrier', 'http://localhost:5101/', phone), Person.open('staff', 'http://localhost:5102/', { width: 1200, height: 850 }),
  ]);

  step('the intro, then everyone logs in');
  await seller.see('ابعت أي حاجة لأي مكان');
  await seller.shot('00-intro-1');
  await seller.tap('التالي');
  await seller.see('فلوسك محجوزة لحد ما تستلم');
  await seller.shot('00-intro-2');
  await seller.tap('التالي');
  await seller.tap('ابدأ');
  for (const p of [buyer, carrier]) await p.tap('تخطي');
  await seller.see('رقم الموبايل');
  await seller.shot('01-login');
  await sql.query(`INSERT INTO torod_e2e.users (phone, name, role) VALUES ('+201000000009', 'Staff', 'admin')`);
  await seller.logIn('01000000001', 'Ahmed');
  await seller.see('عايز تعمل إيه؟');
  await seller.shot('02-home');
  await buyer.logIn('01000000002', 'Mona');
  await carrier.logIn('01000000003', 'Karim');
  await staff.logIn('01000000009');

  step('the carrier sends papers, staff approve');
  await carrier.tap('أنقل');
  await carrier.tap('وثّق حسابي');
  for (const paper of ['وش البطاقة', 'ضهر البطاقة', 'صورتك الشخصية']) await carrier.photo(`${paper} من الصور`);
  await carrier.shot('03-papers');
  await carrier.tap('التالي');
  await carrier.tap('سوزوكي');
  await carrier.type('رقم اللوحة', 'ABC 123');
  await carrier.photo('رخصة العربية من الصور');
  await carrier.tap('ابعت للمراجعة');
  await carrier.see('بنراجع أوراقك');
  await carrier.shot('04-waiting');
  await staff.tap('البلاغات');
  await staff.tap('التوثيق');
  await staff.shot('05-review');
  await staff.tap('وثّق الشخص');
  await staff.tap('وثّق العربية');
  await carrier.see('شحنات قريبة');
  await carrier.tap('جديد'); // the bell
  await carrier.see('حسابك اتوثق');
  await carrier.tap('رجوع');

  // 2% and 3 pounds on paying online: 25.40 for a deal of 1,120.
  await sql.query("REPLACE INTO torod_e2e.settings (name, value) VALUES ('service_fee_bps', 200), ('service_fee_fixed', 300)");

  const newDeal = async (what, fromWallet = false) => {
    await seller.tap('أرسل طرد');
    await seller.place('مكان الاستلام', 'Downtown Cairo');
    await seller.place('مكان التسليم', 'Nasr City');
    await seller.shot('06-where');
    await seller.tap('التالي');
    await seller.type('وصف الشحنة', what);
    await seller.type('الوزن التقريبي', '60');
    await seller.tap('سوزوكي');
    await seller.photo('من الصور');
    await seller.shot('07-goods');
    await seller.tap('التالي');
    await seller.type('تمن البضاعة', '1000');
    await seller.type('موبايل المشتري', '01000000002');
    await seller.type('سعر النقل المقترح', '100');
    await seller.see('المشتري هيدفع');
    await seller.shot('08-money');
    await seller.tap('ابعت للطرف التاني يوافق');
    await seller.see('مستنيين الطرف التاني');

    await buyer.tap(what);
    await buyer.see('موافق على الشحنة دي؟');
    await buyer.shot('09-approve');
    await buyer.tap('موافق');
    await buyer.see('بندور على ناقلين');

    if (!fromWallet) { // the buyer pays the transport, so can offer more for it
      await buyer.tap('زوّد سعر النقل');
      await buyer.tap('+20');
      await buyer.shot('10-raise');
      await buyer.tap('ارفع السعر');
      await buyer.see('120 جنيه');
      await carrier.see('المقترح 120');
    }
    await carrier.see(what);
    await carrier.shot('10-map');
    await carrier.tap(what);
    await carrier.tap('ابعت عرض سعر');
    await carrier.type('سعرك', '120');
    await carrier.shot('11-offer');
    await carrier.tap('ابعت العرض');
    await carrier.see('عرضك 120');
    if (!fromWallet) { // once is enough: take the offer back and send it again
      await carrier.shot('11-my-offer');
      await carrier.tap('اسحب العرض');
      await carrier.see('العميل مش هيشوفه');
      await carrier.tap('اسحب العرض');
      await carrier.tap('ابعت عرض سعر');
      await carrier.type('سعرك', '120');
      await carrier.tap('ابعت العرض');
      await carrier.see('عرضك 120');
    }
    await buyer.see('وصلك 1 عرض');
    await buyer.shot('12-offers');
    await buyer.tap('أختار العرض ده');
    await buyer.tap('أختار العرض');
    await buyer.see('ادفع عشان الناقل يتحرك');
    await buyer.shot('13-pay');
    if (fromWallet) {
      await buyer.tap('ادفع 1,120 جنيه من رصيدك');
      await buyer.see('هيتخصم 1,120 جنيه من محفظتك');
      await buyer.tap('ادفع من الرصيد');
    } else {
      await buyer.see('رسوم خدمة الدفع الأونلاين');
      await buyer.tap('ادفع 1,145.40');
      await buyer.see('دفع تجريبي');
      await buyer.tap('ادفع');
    }
    await buyer.see('الفلوس محجوزة في أمان');
    if (!fromWallet) { // they talk before the carrier sets off
      await buyer.open('الرسايل', 'اكتب رسالة');
      await buyer.type('اكتب رسالة', 'I am at home');
      await buyer.tap('ابعت');
      await buyer.see('I am at home');
      await carrier.open('الرسايل، 1 جديدة', 'اكتب رسالة');
      await carrier.see('I am at home');
      await carrier.type('اكتب رسالة', 'Coming in 10');
      await carrier.tap('ابعت');
      await buyer.see('Coming in 10'); // reaches the open page by itself
      await buyer.shot('13-chat');
      await back(buyer);
      await back(carrier);
    }
    if (!fromWallet) { // the promised hour passes and the carrier hasn't moved
      await sql.query('UPDATE torod_e2e.shipments SET carrier_due_at = carrier_due_at - INTERVAL 2 HOUR');
      await buyer.see('الناقل اتأخر');
      await buyer.tap('إلغاء الشحنة');
      await buyer.see('ومعاه رسوم الخدمة 25.40');
      await buyer.shot('13-late');
      await buyer.tap('رجوع');
    }

    await carrier.tap('أنا في الطريق للاستلام');
    await carrier.see('شايفين مكانك');
    await buyer.see('مكان الناقل');
    if (!fromWallet) { await carrier.shot('14-sharing'); await buyer.shot('14-tracked'); }
    await seller.tap('اعرض كود تسليم الناقل');
    const code = await seller.code();
    await seller.shot('14-pickup-code');
    await carrier.tap('استلمت الشحنة');
    await carrier.photo('صوّر الشحنة');
    await carrier.type('الكود اللي مع البايع', code);
    await carrier.shot('15-pickup');
    await carrier.tap('تأكيد');
    await carrier.tap('وصلت عند المستلم');
    await buyer.see('عاين الشحنة الأول');
  };
  const back = async (p) => { await p.tap('رجوع'); };

  step('a whole delivery: create, approve, offer, pay, pick up, deliver');
  await carrier.see('شحنات قريبة');
  await carrier.see('مفيش شحنات قريبة');
  await carrier.shot('10-nearby');
  await carrier.tap('شغال دلوقتي'); // going offline hides nearby shipments
  await carrier.see('إنت مش شغال دلوقتي');
  await carrier.shot('10-offline');
  await carrier.tap('مش شغال');
  await carrier.see('مفيش شحنات قريبة');
  await newDeal('Fridge 12 ft');
  await buyer.shot('16-inspect');
  await buyer.tap('عاينت، اعرض كود الاستلام');
  const code = await buyer.code();
  await buyer.shot('17-code');
  await carrier.tap('أدخل كود التسليم');
  await carrier.type('الكود اللي مع المستلم', code === '111111' ? '222222' : '111111');
  await carrier.tap('تأكيد');
  await carrier.see('الكود غلط');
  await carrier.type('الكود اللي مع المستلم', code);
  await carrier.tap('تأكيد');
  await carrier.see('الشحنة اتسلمت');
  await carrier.see('108');
  await buyer.see('الشحنة اتسلمت');
  await buyer.see('قيّم الناقل');
  await buyer.shot('18-done');
  await buyer.tap('5 من 5');

  step('the seller withdraws');
  await seller.see('الشحنة اتسلمت');
  await back(seller);
  await seller.tap('محفظتي');
  await seller.see('1,000');
  await seller.shot('19-wallet');
  await seller.tap('اسحب رصيدي');
  await seller.tap('حساب بنكي');
  await seller.see('IBAN');
  await seller.shot('20-withdraw-bank');
  await seller.tap('فودافون كاش');
  await seller.type('رقم المحفظة', '01000000001');
  await seller.shot('20-withdraw');
  await seller.tap('التالي');
  await seller.see('راجع وأكد السحب');
  const sent = await seller.sentCode();
  await seller.type('الكود اللي وصلك', sent === '111111' ? '222222' : '111111');
  await seller.tap('أكد السحب');
  await seller.see('الكود غلط');
  await seller.type('الكود اللي وصلك', sent);
  await seller.shot('20-withdraw-confirm');
  await seller.tap('أكد السحب');
  await seller.see('سحب على فودافون كاش');

  step('a second delivery is paid from the wallet, refused, and staff decide');
  // The buyer earned this somewhere else.
  await sql.query('USE torod_e2e');
  const [txn] = await sql.query("INSERT INTO ledger_txns (ref) VALUES ('test:earned')");
  await sql.query(`INSERT INTO ledger_entries (txn_id, account, owner_id, amount)
    SELECT ?, 'user', id, 112000 FROM users WHERE phone = '+201000000002' UNION ALL SELECT ?, 'provider', NULL, -112000`, [txn.insertId, txn.insertId]);
  await back(buyer);
  await back(carrier);
  await seller.tap('أشحن');
  await newDeal('Wooden desk', true);
  await buyer.tap('مش هستلم');
  await buyer.tap('البضاعة غلط أو تالفة');
  await buyer.type('السبب', 'Broken door');
  await buyer.photo('من الصور');
  await buyer.see('شيل الصورة');
  await buyer.shot('21-report');
  await buyer.tap('أكد الرفض');
  await buyer.see('بنراجع البلاغ');
  await buyer.shot('21-dispute');
  await staff.tap('البلاغات');
  await staff.tap('Broken door');
  await staff.see('القرار');
  await staff.see('بلاغ من المشتري');
  await staff.see('صورة البلاغ');
  await staff.shot('22-decide');
  await staff.tap('رجّع الفلوس للمشتري وبس');
  await staff.type('سبب القرار', 'Photos are clear');
  await staff.tap('نفّذ القرار');
  await staff.see('البلاغ اتقفل');
  await buyer.see('المبلغ راجع كامل للمشتري');

  step('accounts, settings, account deletion');
  await back(staff);
  await staff.tap('المستخدمين');
  await staff.type('دوّر بالاسم', 'Karim');
  await staff.see('+201000000003');
  await staff.shot('23-users');
  await staff.tap('وقّفه');
  await staff.see('هيتمنع من التطبيق');
  await staff.tap('وقّفه');
  await staff.see('موقوف');
  await carrier.see('الحساب موقوف'); // at once, whatever page was open
  await carrier.see('تواصل مع الدعم');
  await carrier.shot('23-blocked');
  await staff.tap('رجّعه');
  await staff.see('هيقدر يدخل');
  await staff.tap('رجّعه');
  await staff.see('وقّفه');
  await carrier.tap('جرب تاني');
  await carrier.see('أنقل'); // back in without a new code
  await staff.tap('الحسابات');
  await staff.see('دخل التطبيق');
  await staff.shot('23-accounts');
  await staff.tap('الإعدادات');
  await staff.see('استقبال الدفع');
  await staff.shot('24-settings');
  await back(buyer);
  await buyer.tap('محفظتي');
  await buyer.see('1,120');
  await buyer.see('دفعت شحنة رقم');
  await buyer.shot('25-buyer-wallet');
  // The seller owes for something, and pays it.
  const [debt] = await sql.query("INSERT INTO ledger_txns (ref) VALUES ('test:debt')");
  await sql.query(`INSERT INTO ledger_entries (txn_id, account, owner_id, amount)
    SELECT ?, 'user', id, -3000 FROM users WHERE phone = '+201000000001' UNION ALL SELECT ?, 'provider', NULL, 3000`, [debt.insertId, debt.insertId]);
  await back(seller);
  await seller.tap('محفظتي');
  await seller.see('سدده أونلاين');
  await seller.shot('26-debt');
  await seller.tap('سدد 30 جنيه');
  await seller.see('دفع تجريبي');
  await seller.tap('ادفع');
  await seller.see('سددت اللي عليك');
  await seller.shot('26-debt-paid');
  // An account with money can't be deleted, so it is spent first.
  const [out] = await sql.query("INSERT INTO ledger_txns (ref) VALUES ('test:spent')");
  await sql.query(`INSERT INTO ledger_entries (txn_id, account, owner_id, amount)
    SELECT ?, 'user', id, -112000 FROM users WHERE phone = '+201000000002' UNION ALL SELECT ?, 'provider', NULL, 112000`, [out.insertId, out.insertId]);
  await buyer.tap('حسابي');
  await buyer.see('تواصل مع الدعم');
  await buyer.shot('25-account');
  await buyer.tap('حذف الحساب');
  await buyer.tap('احذف حسابي');
  await buyer.see('رقم الموبايل');

  for (const p of [seller, buyer, carrier, staff]) {
    if (p.errors.length) { failed = true; console.log(p.name, 'errors:', p.errors); }
  }
  console.log(failed ? 'finished with errors' : 'ALL PASSED');
} catch (e) {
  failed = true;
  console.error(e.message);
  await Promise.all(everyone.map((p) => p.shot('FAILED')));
} finally {
  await browser.close();
  server.kill();
  sites.forEach((s) => s.close());
  await sql.end();
}
process.exit(failed ? 1 : 0);
