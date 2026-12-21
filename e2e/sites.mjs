// Serves the built web apps on this computer. Run directly to try the system by
// hand: each port keeps its own login, so one browser can play every person.
import { existsSync, readFileSync } from 'node:fs';
import { createServer } from 'node:http';
import { dirname, extname, join, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const types = {
  '.html': 'text/html', '.js': 'text/javascript', '.json': 'application/json', '.wasm': 'application/wasm',
  '.png': 'image/png', '.ttf': 'font/ttf',
};

const site = (dir, port) => new Promise((ok, no) => {
  const s = createServer((req, res) => {
    const path = join(dir, decodeURIComponent(new URL(req.url, 'http://x').pathname));
    const file = path.startsWith(dir + sep) && existsSync(path) && extname(path) ? path : join(dir, 'index.html');
    res.writeHead(200, { 'content-type': types[extname(file)] ?? 'application/octet-stream', 'cache-control': 'no-cache' })
      .end(readFileSync(file));
  });
  s.once('error', no);
  s.listen(port, 'localhost', () => ok(s));
});

/** Ports that show the phone app, then the admin site, from each project's build/web unless told otherwise. */
export const openSites = (appPorts, adminPort, dirs = {}) => Promise.all([
  ...appPorts.map((p) => site(dirs.app ?? join(root, 'app/build/web'), p)),
  site(dirs.admin ?? join(root, 'admin/build/web'), adminPort),
]);

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  await openSites([5001, 5003, 5004], 5002);
  console.log('sites are running');
}
