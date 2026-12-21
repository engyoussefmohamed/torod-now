import { Body, Controller, Get, HttpCode, Patch, Post } from '@nestjs/common';
import { createHmac, randomBytes, randomInt, timingSafeEqual } from 'node:crypto';
import { z } from 'zod';
import { Config } from './config';
import { Db } from './db';
import { AppError } from './errors';
import { Me, Parse, phone, Public, sha256, User } from './http';

/** Sends login codes. Replace with a real SMS company before launch. */
export abstract class OtpSender {
  abstract send(phone: string, code: string): Promise<void>;
}

/** Sends nothing: in DEV_MODE the code is in the API reply. */
export class DevOtpSender extends OtpSender {
  async send() {}
}

const start = z.object({ phone });
const verify = z.object({ phone, code: z.string().regex(/^\d{6}$/) });
const profile = z.object({ name: z.string().trim().min(2).max(80) });

@Controller()
export class AuthController {
  constructor(private readonly db: Db, private readonly config: Config, private readonly otp: OtpSender) {}

  private hash(phone: string, code: string) {
    return createHmac('sha256', this.config.secret).update(`login:${phone}:${code}`).digest('hex');
  }

  @Public() @Post('auth/start') @HttpCode(200)
  async start(@Body(new Parse(start)) body: z.infer<typeof start>) {
    const code = String(randomInt(1_000_000)).padStart(6, '0');
    await this.db.tx(async (sql) => {
      const last = await sql.one(
        'SELECT created_at > NOW(3) - INTERVAL 1 MINUTE AS fresh FROM otps WHERE phone = ? FOR UPDATE', [body.phone]);
      if (last?.fresh) throw new AppError('too_soon');
      await sql.run(
        `REPLACE INTO otps (phone, code_hash, attempts, created_at, expires_at)
         VALUES (?, ?, 0, NOW(3), NOW(3) + INTERVAL 5 MINUTE)`, [body.phone, this.hash(body.phone, code)]);
    });
    await this.otp.send(body.phone, code);
    return this.config.devMode ? { sent: true, devCode: code } : { sent: true };
  }

  @Public() @Post('auth/verify') @HttpCode(200)
  async verify(@Body(new Parse(verify)) body: z.infer<typeof verify>) {
    const token = randomBytes(32).toString('base64url');
    // A wrong try must be saved, so failure is returned and thrown after the commit.
    const failure = await this.db.tx(async (sql) => {
      const otp = await sql.one(
        'SELECT code_hash, attempts FROM otps WHERE phone = ? AND expires_at > NOW(3) FOR UPDATE', [body.phone]);
      if (!otp) return 'wrong_code' as const;
      if (otp.attempts >= 5) return 'code_locked' as const;
      if (!timingSafeEqual(Buffer.from(otp.code_hash), Buffer.from(this.hash(body.phone, body.code)))) {
        await sql.run('UPDATE otps SET attempts = attempts + 1 WHERE phone = ?', [body.phone]);
        return 'wrong_code' as const;
      }
      await sql.run('DELETE FROM otps WHERE phone = ?', [body.phone]);
      await sql.run('INSERT INTO users (phone) VALUES (?) ON DUPLICATE KEY UPDATE phone = phone', [body.phone]);
      await sql.run(
        `INSERT INTO sessions (token_hash, user_id, expires_at)
         SELECT ?, id, NOW(3) + INTERVAL 60 DAY FROM users WHERE phone = ?`, [sha256(token), body.phone]);
      return null;
    });
    if (failure) throw new AppError(failure);
    return { token };
  }

  @Get('me')
  me(@Me() me: User) { return me; }

  @Patch('me')
  async rename(@Me() me: User, @Body(new Parse(profile)) body: z.infer<typeof profile>) {
    await this.db.run('UPDATE users SET name = ? WHERE id = ?', [body.name, me.id]);
    return { ...me, name: body.name };
  }

  @Get('notifications')
  notifications(@Me() me: User) {
    return this.db.all(
      `SELECT id, shipment_id AS shipmentId, text, created_at AS at FROM notifications
       WHERE user_id = ? ORDER BY id DESC LIMIT 50`, [me.id]);
  }
}
