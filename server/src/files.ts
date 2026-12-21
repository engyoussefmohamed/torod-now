import { Controller, Get, Param, Post, Res, UploadedFile, UseInterceptors } from '@nestjs/common';
import { FileInterceptor } from '@nestjs/platform-express';
import type { Response } from 'express';
import { randomUUID } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { Config } from './config';
import { Db, Sql } from './db';
import { AppError } from './errors';
import { fileId, isStaff, Me, Parse, User } from './http';

/** Trusts the file's first bytes, never the name or type the phone claims. */
function imageType(b: Buffer): string | null {
  if (b.subarray(0, 3).equals(Buffer.from([0xff, 0xd8, 0xff]))) return 'image/jpeg';
  if (b.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
  if (b.toString('latin1', 0, 4) === 'RIFF' && b.toString('latin1', 8, 12) === 'WEBP') return 'image/webp';
  return null;
}

export async function mustOwnFiles(sql: Sql, userId: number, ids: string[]) {
  const unique = [...new Set(ids)];
  const row = await sql.one('SELECT COUNT(*) AS n FROM files WHERE owner_id = ? AND id IN (?)', [userId, unique]);
  if (row!.n !== unique.length) throw new AppError('bad_input', [{ field: 'file', problem: 'unknown file' }]);
}

@Controller('files')
export class FilesController {
  constructor(private readonly db: Db, private readonly config: Config) {}

  @Post()
  @UseInterceptors(FileInterceptor('file', { limits: { fileSize: 8 * 1024 * 1024, files: 1 } }))
  async upload(@Me() me: User, @UploadedFile() file?: Express.Multer.File) {
    const mime = file && imageType(file.buffer);
    if (!mime) throw new AppError('bad_input', [{ field: 'file', problem: 'jpeg, png or webp image' }]);
    const id = randomUUID();
    await mkdir(this.config.uploadDir, { recursive: true });
    await writeFile(join(this.config.uploadDir, id), file.buffer);
    await this.db.run('INSERT INTO files (id, owner_id, mime) VALUES (?, ?, ?)', [id, me.id, mime]);
    return { id };
  }

  /**
   * Identity papers: owner and staff only. Goods photos: also the people on the
   * shipment, and approved carriers while it is open.
   */
  @Get(':id')
  async read(@Me() me: User, @Param('id', new Parse(fileId)) id: string, @Res() res: Response) {
    const file = await this.db.one('SELECT owner_id, mime FROM files WHERE id = ?', [id]);
    if (!file) throw new AppError('not_found');
    if (file.owner_id !== me.id && !isStaff(me)) {
      const allowed = await this.db.one(
        `SELECT 1 FROM shipments s LEFT JOIN shipment_photos p ON p.shipment_id = s.id AND p.file_id = ?
         WHERE (p.file_id IS NOT NULL OR s.pickup_photo = ?) AND (
           ? IN (s.buyer_id, s.seller_id, s.carrier_id)
           OR (s.status = 'awaiting_approval' AND s.counterparty_phone = ?)
           OR (s.status = 'open' AND p.file_id IS NOT NULL AND EXISTS (
             SELECT 1 FROM carrier_profiles c WHERE c.user_id = ? AND c.status = 'approved'))
         ) LIMIT 1`, [id, id, me.id, me.phone, me.id]);
      if (!allowed) throw new AppError('not_found');
    }
    const bytes = await readFile(join(this.config.uploadDir, id));
    res.set({ 'Content-Type': file.mime, 'X-Content-Type-Options': 'nosniff', 'Cache-Control': 'private, max-age=3600' });
    res.send(bytes);
  }
}
