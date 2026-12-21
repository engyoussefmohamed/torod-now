import { createApp } from './app';
import { Config } from './config';
import { Db } from './db';
import { PaymentsService } from './payments';
import { ShipmentsService } from './shipments.service';

async function main() {
  const config = Config.fromEnv();
  const db = await Db.open(config.databaseUrl);
  const app = await createApp(config, db);
  const port = Number(process.env.PORT ?? 3000);
  // This machine only by default: DEV_MODE gives out login codes to whoever can reach it.
  await app.listen(port, process.env.HOST ?? '127.0.0.1');
  console.log(`naql server on port ${port}${config.devMode ? ' (DEV_MODE: fake payments)' : ''}`);

  const every = (ms: number, job: () => Promise<void>) => {
    const run = async () => {
      try { await job(); } catch (e) { console.error(e); }
      setTimeout(run, ms);
    };
    void run();
  };
  every(15_000, () => app.get(ShipmentsService).sweep());
  every(5_000, () => app.get(PaymentsService).sendTransfers());
}

main().catch((e) => { console.error(e); process.exit(1); });
