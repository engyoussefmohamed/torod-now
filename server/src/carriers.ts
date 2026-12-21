import { Body, Controller, Get, Post } from '@nestjs/common';
import { z } from 'zod';
import { Db } from './db';
import { AppError } from './errors';
import { mustOwnFiles } from './files';
import { fileId, Me, Parse, User } from './http';

export const vehicleKinds = ['motorcycle', 'car', 'suzuki', 'pickup', 'jumbo', 'truck', 'trailer'] as const;

const apply = z.object({ idFront: fileId, idBack: fileId, selfie: fileId });
const vehicle = z.object({
  kind: z.enum(vehicleKinds), plate: z.string().trim().min(2).max(30), licence: fileId,
});

@Controller('carrier')
export class CarriersController {
  constructor(private readonly db: Db) {}

  @Get()
  async mine(@Me() me: User) {
    const profile = await this.db.one('SELECT status, note FROM carrier_profiles WHERE user_id = ?', [me.id]);
    const vehicles = await this.db.all('SELECT id, kind, plate, status FROM vehicles WHERE user_id = ?', [me.id]);
    return { status: profile?.status ?? 'none', note: profile?.note ?? null, vehicles };
  }

  @Post()
  async apply(@Me() me: User, @Body(new Parse(apply)) b: z.infer<typeof apply>) {
    await this.db.tx(async (sql) => {
      await mustOwnFiles(sql, me.id, [b.idFront, b.idBack, b.selfie]);
      const old = await sql.one('SELECT status FROM carrier_profiles WHERE user_id = ? FOR UPDATE', [me.id]);
      // An approved or suspended carrier can't swap papers without staff.
      if (old && !['pending', 'rejected'].includes(old.status)) throw new AppError('wrong_status');
      await sql.run(
        'REPLACE INTO carrier_profiles (user_id, id_front_file, id_back_file, selfie_file) VALUES (?, ?, ?, ?)',
        [me.id, b.idFront, b.idBack, b.selfie]);
    });
    return this.mine(me);
  }

  @Post('vehicles')
  async addVehicle(@Me() me: User, @Body(new Parse(vehicle)) b: z.infer<typeof vehicle>) {
    await mustOwnFiles(this.db, me.id, [b.licence]);
    await this.db.run('INSERT INTO vehicles (user_id, kind, plate, licence_file) VALUES (?, ?, ?, ?)',
      [me.id, b.kind, b.plate, b.licence]);
    return this.mine(me);
  }
}
