// Ouvre la vraie page Viewer et vérifie qu'elle se connecte à l'app lancée dans le simulateur.
import { chromium } from 'playwright';
import http from 'http'; import fs from 'fs';
const [page_, code, out] = process.argv.slice(2);
http.createServer((q, r) => { r.setHeader('content-type', 'text/html'); r.end(fs.readFileSync(page_)); }).listen(8123);
const b = await chromium.launch({ args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', '--autoplay-policy=no-user-gesture-required'] });
const p = await b.newPage();
await p.goto('http://localhost:8123/');
await p.fill('#code', code); await p.click('#bvw');
let ok = false, t = '', i = '';
for (let n = 0; n < 90; n++) {
  await p.waitForTimeout(1000);
  t = await p.textContent('#vtxt'); i = await p.textContent('#vinfo');
  if (n % 5 === 0) console.log(n + 's', t, '|', i);
  if (t.includes('Connecté') && i.includes('prêtes')) { ok = true; break; }
}
if (ok) { await p.click('.i-bell'); await p.waitForTimeout(8000); await p.screenshot({ path: out.replace('5-', '4-') }); await p.waitForTimeout(180000); console.log('après 3 min en arrière-plan :', await p.textContent('#vtxt'), '|', await p.textContent('#vinfo'), '|', await p.textContent('#vmsg')); }
await p.screenshot({ path: out });
await b.close(); console.log(ok ? 'VIEWER CONNECTÉ' : 'ÉCHEC'); process.exit(ok ? 0 : 1);
