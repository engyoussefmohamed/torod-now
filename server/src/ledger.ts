import { Sql } from './db';
import { Post } from './money';

/** Writes one balanced transaction. [ref] is unique, so the same event can't post twice. */
export async function post(sql: Sql, ref: string, shipmentId: number | null, posts: Post[]) {
  if (posts.some((p) => !Number.isSafeInteger(p.amount)) || posts.reduce((s, p) => s + p.amount, 0) !== 0) {
    throw new Error(`unbalanced ledger transaction ${ref}`);
  }
  const { insertId } = await sql.run('INSERT INTO ledger_txns (ref, shipment_id) VALUES (?, ?)', [ref, shipmentId]);
  await sql.run('INSERT INTO ledger_entries (txn_id, account, owner_id, amount) VALUES ?', [
    posts.map((p) => [insertId, p.account, p.owner, p.amount]),
  ]);
}

/** Negative means the user owes the platform; the next earnings pay it off. */
export async function balance(sql: Sql, userId: number): Promise<number> {
  const row = await sql.one(
    `SELECT COALESCE(SUM(amount), 0) AS total FROM ledger_entries WHERE account = 'user' AND owner_id = ?`, [userId]);
  return Number(row!.total);
}
