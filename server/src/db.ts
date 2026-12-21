import { createConnection, createPool, Pool, PoolConnection, ResultSetHeader, RowDataPacket } from 'mysql2/promise';
import { ledgerTriggers, schema } from './schema';

export type Row = Record<string, any>;

/** One open transaction, or the pool for plain reads. */
export class Sql {
  constructor(private readonly on: Pool | PoolConnection) {}

  async all<T = Row>(sql: string, args: unknown[] = []): Promise<T[]> {
    const [rows] = await this.on.query<RowDataPacket[]>(sql, args);
    return rows as T[];
  }

  async one<T = Row>(sql: string, args: unknown[] = []): Promise<T | undefined> {
    return (await this.all<T>(sql, args))[0];
  }

  async run(sql: string, args: unknown[] = []): Promise<ResultSetHeader> {
    const [result] = await this.on.query<ResultSetHeader>(sql, args);
    return result;
  }
}

export class Db extends Sql {
  private constructor(private readonly pool: Pool) { super(pool); }

  static async open(url: string): Promise<Db> {
    const u = new URL(url);
    const name = u.pathname.slice(1);
    if (!/^\w+$/.test(name)) throw new Error('DATABASE_URL needs a plain database name');
    const login = {
      host: u.hostname, port: Number(u.port || 3306),
      user: decodeURIComponent(u.username), password: decodeURIComponent(u.password),
    };
    const first = await createConnection(login);
    await first.query(`CREATE DATABASE IF NOT EXISTS \`${name}\` CHARACTER SET utf8mb4`);
    await first.end();

    const pool = createPool({ ...login, database: name, connectionLimit: 20, timezone: 'Z' });
    // Queued on the connection before anything else can use it.
    pool.pool.on('connection', (c) => {
      c.query(`SET time_zone = '+00:00', SESSION transaction_isolation = 'READ-COMMITTED'`);
    });
    const db = new Db(pool);
    for (const sql of schema) await db.run(sql);
    const existing = new Set((await db.all('SHOW TRIGGERS')).map((t) => t.Trigger));
    for (const t of ledgerTriggers) if (!existing.has(t.name)) await db.run(t.sql);
    return db;
  }

  /** Runs [work] atomically, and again if MySQL picked it as a deadlock victim. */
  async tx<T>(work: (sql: Sql) => Promise<T>): Promise<T> {
    for (let attempt = 1; ; attempt++) {
      const c = await this.pool.getConnection();
      try {
        await c.beginTransaction();
        const result = await work(new Sql(c));
        await c.commit();
        return result;
      } catch (e) {
        await c.rollback().catch(() => undefined);
        if ((e as { code?: string }).code !== 'ER_LOCK_DEADLOCK' || attempt === 5) throw e;
      } finally {
        c.release();
      }
    }
  }

  close() { return this.pool.end(); }
}
