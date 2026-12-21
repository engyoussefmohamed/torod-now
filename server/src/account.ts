import { Controller, Delete, Get, Header, Headers, HttpCode, Post } from '@nestjs/common';
import { unlink } from 'node:fs/promises';
import { join } from 'node:path';
import { Config } from './config';
import { Db } from './db';
import { AppError } from './errors';
import { Me, Public, sha256, User } from './http';
import { balance } from './ledger';

const FINISHED = ['delivered', 'returned', 'resolved', 'cancelled', 'expired'];

@Controller()
export class AccountController {
  constructor(private readonly db: Db, private readonly config: Config) {}

  @Public() @Get('health')
  async health() {
    await this.db.one('SELECT 1');
    return { ok: true };
  }

  @Post('auth/logout') @HttpCode(204)
  async logout(@Headers('authorization') header: string) {
    await this.db.run('DELETE FROM sessions WHERE token_hash = ?', [sha256(header.slice('Bearer '.length))]);
  }

  /**
   * Removes everything that identifies the person. Finished shipments and the
   * ledger stay, without a name or phone, because other people's accounts depend on them.
   */
  @Delete('me') @HttpCode(204)
  async remove(@Me() me: User) {
    const files = await this.db.tx(async (sql) => {
      await sql.one('SELECT id FROM users WHERE id = ? FOR UPDATE', [me.id]);
      const open = await sql.one(
        `SELECT 1 FROM shipments WHERE (buyer_id = ? OR seller_id = ? OR carrier_id = ?) AND status NOT IN (?) LIMIT 1`,
        [me.id, me.id, me.id, FINISHED]);
      const moving = await sql.one(
        `SELECT 1 FROM transfers WHERE user_id = ? AND status <> 'done' AND NOT (kind = 'payout' AND status = 'failed') LIMIT 1`,
        [me.id]);
      if (open || moving || await balance(sql, me.id) !== 0) throw new AppError('account_in_use');
      const papers = await sql.all<{ id: string }>(
        `SELECT id FROM files WHERE owner_id = ? AND id IN (
           SELECT id_front_file FROM carrier_profiles WHERE user_id = ?
           UNION SELECT id_back_file FROM carrier_profiles WHERE user_id = ?
           UNION SELECT selfie_file FROM carrier_profiles WHERE user_id = ?
           UNION SELECT licence_file FROM vehicles WHERE user_id = ?)`, [me.id, me.id, me.id, me.id, me.id]);
      await sql.run('DELETE FROM carrier_profiles WHERE user_id = ?', [me.id]);
      await sql.run('DELETE FROM vehicles WHERE user_id = ?', [me.id]);
      await sql.run(`UPDATE offers SET status = 'withdrawn' WHERE carrier_id = ? AND status = 'active'`, [me.id]);
      await sql.run('DELETE FROM notifications WHERE user_id = ?', [me.id]);
      await sql.run('DELETE FROM sessions WHERE user_id = ?', [me.id]);
      await sql.run('DELETE FROM otps WHERE phone = ?', [me.phone]);
      await sql.run('UPDATE shipments SET counterparty_phone = NULL WHERE counterparty_phone = ? AND status IN (?)',
        [me.phone, FINISHED]);
      await sql.run(`UPDATE users SET phone = ?, name = '', role = 'user', blocked = TRUE WHERE id = ?`,
        [`deleted-${me.id}`, me.id]);
      return papers.map((p) => p.id);
    });
    for (const id of files) {
      await unlink(join(this.config.uploadDir, id)).catch((e) => console.error(`could not delete file ${id}`, e));
    }
  }

  @Public() @Get('privacy') @Header('Content-Type', 'text/html; charset=utf-8')
  privacy() {
    return page('سياسة الخصوصية', `
      <h2>البيانات اللي بنجمعها</h2>
      <ul>
        <li>رقم الموبايل والاسم، عشان الدخول والتواصل بين أطراف الشحنة.</li>
        <li>عناوين الشحنة وصورها ووصفها، عشان تنفيذ النقل.</li>
        <li>للناقلين: صورة البطاقة وصورة شخصية ورخصة العربية، للتوثيق بس.</li>
        <li>مكان الناقل وقت تنفيذ الشحنة والتطبيق مفتوح، ويظهر للبايع والمشتري.</li>
        <li>عمليات الدفع والسحب. بيانات الكارت عند شركة الدفع، ومابتوصلناش.</li>
      </ul>
      <h2>مين يشوفها</h2>
      <p>رقمك يظهر لأطراف الشحنة بعد الدفع بس. أوراق التوثيق يشوفها فريق المراجعة بس. مابنبيعش بياناتك.</p>
      <h2>حذف بياناتك</h2>
      <p>من التطبيق: حسابي، وبعدها "حذف الحساب". <a href="/delete-account">التفاصيل هنا</a>.</p>`);
  }

  @Public() @Get('terms') @Header('Content-Type', 'text/html; charset=utf-8')
  terms() {
    return page('شروط الاستخدام', `
      <ul>
        <li>المشتري بيدفع المبلغ مقدم، ويتحجز لحد ما يستلم.</li>
        <li>المشتري لازم يعاين قبل ما يدي كود الاستلام. بعد الكود الفلوس بتتحول فورًا.</li>
        <li>الإلغاء مجاني قبل ما الناقل يتحرك، وبعدها فيه تعويض للناقل على اللي لغى.</li>
        <li>لو المشتري رفض بضاعة سليمة، أجرة النقل عليه والبضاعة ترجع للبايع.</li>
        <li>لو فيه خلاف، الفلوس تفضل محجوزة لحد قرار فريق المراجعة.</li>
        <li>ممنوع نقل أي حاجة مخالفة للقانون.</li>
      </ul>`);
  }

  @Public() @Get('delete-account') @Header('Content-Type', 'text/html; charset=utf-8')
  deleteAccount() {
    return page('حذف حساب Torod Now', `
      <ol>
        <li>افتح تطبيق Torod Now وسجل دخولك.</li>
        <li>خلص أي شحنة شغالة، واسحب رصيدك.</li>
        <li>افتح "حسابي" واختار "حذف الحساب".</li>
      </ol>
      <p>بنمسح فورًا: الاسم، رقم الموبايل، أوراق التوثيق، والإشعارات.</p>
      <p>بنحتفظ بـ: سجل الشحنات المنتهية وحركات الفلوس من غير اسم أو رقم، لأنها جزء من حسابات الأطراف التانية.</p>`);
  }
}

/** Draft texts. A lawyer must review them, and the company's contact details added, before launch. */
const page = (title: string, body: string) => `<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title}</title><style>
body{font:17px/1.8 system-ui,sans-serif;max-width:42rem;margin:0 auto;padding:2rem 1.25rem;color:#14284b;background:#fff}
h1{font-size:1.6rem}h2{font-size:1.15rem;margin-top:2rem}a{color:#14284b}</style></head>
<body><h1>${title}</h1>${body}</body></html>`;
