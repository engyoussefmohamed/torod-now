import { Config } from './config';
import { Db } from './db';
import { phone } from './http';

async function main() {
  const number = phone.parse(process.argv[2] ?? '');
  const db = await Db.open(Config.fromEnv().databaseUrl);
  await db.run(`INSERT INTO users (phone, role) VALUES (?, 'admin') ON DUPLICATE KEY UPDATE role = 'admin'`, [number]);
  await db.close();
  console.log(`${number} is now an admin`);
}

main().catch((e) => { console.error(String(e)); process.exit(1); });
