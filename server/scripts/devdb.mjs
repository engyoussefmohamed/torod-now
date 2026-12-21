// Private MySQL for development: own data folder, own port, this machine only.
// It never touches the MySQL service already installed on port 3306.
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, openSync } from 'node:fs';
import { connect } from 'node:net';
import { homedir } from 'node:os';
import { join } from 'node:path';

// Outside the project: OneDrive syncing a running database can corrupt it.
const root = join(process.env.LOCALAPPDATA ?? homedir(), 'torod-now-devdb');
const data = join(root, 'data');
const bin = process.env.MYSQL_BIN ?? 'C:/Program Files/MySQL/MySQL Server 8.0/bin';
const port = 3307;

const isUp = () => new Promise((done) => {
  const s = connect(port, '127.0.0.1');
  s.once('connect', () => { s.destroy(); done(true); });
  s.once('error', () => done(false));
});

if (process.argv[2] === 'stop') {
  const r = spawnSync(join(bin, 'mysqladmin'), ['-uroot', '-h127.0.0.1', `-P${port}`, 'shutdown'], { stdio: 'inherit' });
  process.exit(r.status ?? 1);
}
if (await isUp()) { console.log(`dev MySQL already running on ${port}`); process.exit(0); }
mkdirSync(root, { recursive: true });
if (!existsSync(data)) {
  console.log('creating dev database folder...');
  const r = spawnSync(join(bin, 'mysqld'), ['--no-defaults', '--initialize-insecure', `--datadir=${data}`], { stdio: 'inherit' });
  if (r.status !== 0) process.exit(r.status ?? 1);
}
const log = openSync(join(root, 'mysqld.log'), 'a');
spawn(join(bin, 'mysqld'), ['--no-defaults', `--datadir=${data}`, `--port=${port}`, '--bind-address=127.0.0.1', '--mysqlx=OFF',
  '--character-set-server=utf8mb4', '--console'], { detached: true, stdio: ['ignore', log, log], windowsHide: true }).unref();
for (let i = 0; i < 300; i++) {
  if (await isUp()) { console.log(`dev MySQL running on ${port}`); process.exit(0); }
  await new Promise((r) => setTimeout(r, 200));
}
console.error('dev MySQL did not start, see ' + join(root, 'mysqld.log'));
process.exit(1);
