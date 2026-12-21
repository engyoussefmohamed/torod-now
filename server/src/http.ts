import {
  CanActivate, createParamDecorator, ExecutionContext, Injectable, PipeTransform, SetMetadata,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { createHash } from 'node:crypto';
import { z } from 'zod';
import { Db } from './db';
import { AppError } from './errors';

export class User {
  id!: number;
  phone!: string;
  name!: string;
  role!: 'user' | 'staff' | 'admin';
}

export const sha256 = (text: string) => createHash('sha256').update(text).digest('hex');

export class Parse<T> implements PipeTransform<unknown, T> {
  constructor(private readonly schema: z.ZodType<T>) {}
  transform(value: unknown): T {
    const result = this.schema.safeParse(value);
    if (!result.success) {
      throw new AppError('bad_input', result.error.issues.map((i) => ({ field: i.path.join('.'), problem: i.message })));
    }
    return result.data;
  }
}

export const Public = () => SetMetadata('public', true);
/** 'staff' lets admins in too. */
export const Needs = (role: 'staff' | 'admin') => SetMetadata('role', role);
export const Me = createParamDecorator((_: unknown, c: ExecutionContext): User => c.switchToHttp().getRequest().user);

@Injectable()
export class AuthGuard implements CanActivate {
  constructor(private readonly db: Db, private readonly reflector: Reflector) {}

  async canActivate(c: ExecutionContext): Promise<boolean> {
    const at = [c.getHandler(), c.getClass()];
    if (this.reflector.getAllAndOverride<boolean>('public', at)) return true;
    const req = c.switchToHttp().getRequest();
    const token = /^Bearer (\S+)$/.exec(req.headers.authorization ?? '')?.[1];
    const row = token && await this.db.one(
      `SELECT u.id, u.phone, u.name, u.role, u.blocked FROM sessions s JOIN users u ON u.id = s.user_id
       WHERE s.token_hash = ? AND s.expires_at > NOW(3)`, [sha256(token)]);
    if (!row) throw new AppError('login_required');
    if (row.blocked) throw new AppError('blocked');
    const needs = this.reflector.getAllAndOverride<string>('role', at);
    if (needs && row.role !== 'admin' && row.role !== needs) throw new AppError('forbidden');
    req.user = { id: row.id, phone: row.phone, name: row.name, role: row.role };
    return true;
  }
}

export const isStaff = (u: User) => u.role !== 'user';

export const phone = z.string().transform((raw, ctx) => {
  const digits = raw
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x660))
    .replace(/[\s-]/g, '');
  const m = /^(?:\+?20|0)?(1[0125]\d{8})$/.exec(digits);
  if (!m) {
    ctx.addIssue({ code: 'custom', message: 'Egyptian mobile number' });
    return z.NEVER;
  }
  return `+20${m[1]}`;
});
export const piastres = z.number().int().min(0).max(10_000_000_000);
export const fileId = z.uuid();
export const id = new Parse<number>(z.coerce.number().int().positive());
