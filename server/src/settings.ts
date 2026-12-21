import { Sql } from './db';

/** Starting values only. The admin changes them while the system runs. */
export const defaults = {
  commission_bps: 1000,
  cancel_fee_bps: 2500,
  pay_minutes: 15,
  open_hours: 72,
  delivery_hours: 72,
  new_carrier_goods_cap: 200_000,
  trusted_carrier_goods_cap: 2_000_000,
  trusted_after_trips: 10,
};
export type Settings = typeof defaults;

export async function readSettings(sql: Sql): Promise<Settings> {
  const rows = await sql.all<{ name: string; value: number }>('SELECT name, value FROM settings');
  return { ...defaults, ...Object.fromEntries(rows.map((r) => [r.name, Number(r.value)])) };
}
