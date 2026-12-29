// Opens a web build in Chromium, starts a duel with real key presses and saves screenshots.
// usage: node smoke.js <dir or url> <out dir> [--touch]
const http = require('http'), fs = require('fs'), path = require('path');
const { chromium } = require('playwright');

const [target, out, mode] = process.argv.slice(2);
const types = { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm', '.png': 'image/png' };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

(async () => {
  let url = target, server;
  if (!/^https?:/.test(target)) {
    server = http.createServer((q, r) => {
      const file = path.join(target, q.url === '/' ? 'index.html' : path.basename(q.url.split('?')[0]));
      if (!fs.existsSync(file)) { r.writeHead(404); return r.end(); }
      r.writeHead(200, { 'content-type': types[path.extname(file)] || 'application/octet-stream' });
      fs.createReadStream(file).pipe(r);
    }).listen(0);
    url = `http://127.0.0.1:${server.address().port}/`;
  }
  fs.mkdirSync(out, { recursive: true });
  const browser = await chromium.launch({ args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'] });
  const touch = mode === '--touch';
  const page = await browser.newPage(touch ? { viewport: { width: 844, height: 390 }, hasTouch: true, isMobile: true } : { viewport: { width: 960, height: 540 } });
  const errors = [];
  page.on('console', (m) => { if (m.type() === 'error' || /ERROR/.test(m.text())) errors.push(m.text().slice(0, 400)); });
  page.on('pageerror', (e) => errors.push('PAGE ' + String(e).slice(0, 400)));
  const t0 = Date.now();
  await page.goto(url);
  await page.waitForFunction(() => document.getElementById('status').style.display === 'none' || /Não foi/.test(document.getElementById('note').textContent), null, { timeout: 100000 });
  console.log('loaded in', Date.now() - t0, 'ms');
  await wait(2500);
  await page.screenshot({ path: `${out}/1_title.png` });
  const press = async (k) => { await page.keyboard.down(k); await wait(180); await page.keyboard.up(k); await wait(700); };
  if (touch) {
    // A finger stays down for a moment, unlike touchscreen.tap().
    const cdp = await page.context().newCDPSession(page);
    const tap = async (x, y, after = 2500) => {
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
      await wait(200);
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
      await wait(after);
    };
    await tap(422, 200);
    await page.screenshot({ path: `${out}/2_menu.png` });
    await tap(77, 135, 4000);
    await page.screenshot({ path: `${out}/3_select.png` });
    await tap(260, 180);
  } else {
    await press('Enter');
    await page.screenshot({ path: `${out}/2_menu.png` });
    await press('Enter');
    await page.screenshot({ path: `${out}/3_select.png` });
    await press('Enter');
  }
  await wait(5000);
  // The engine draws once per animation frame on the page's only thread, so this is the game's frame rate.
  const fps = await page.evaluate(() => new Promise((done) => {
    let n = 0; const t = performance.now();
    const tick = () => { n++; const d = performance.now() - t; d < 8000 ? requestAnimationFrame(tick) : done(n * 1000 / d); };
    requestAnimationFrame(tick);
  }));
  console.log('fight:', fps.toFixed(1), 'frames per second');
  await page.screenshot({ path: `${out}/4_fight.png` });
  if (!touch) {
    await page.keyboard.down('w'); await wait(2500); await page.keyboard.up('w');
    for (const k of ['j', 'j', 'j', 'k', 'j']) await press(k);
    await page.screenshot({ path: `${out}/5_fight.png` });
    await press('Escape');
    await page.screenshot({ path: `${out}/6_pause.png` });
  } else {
    const cdp = await page.context().newCDPSession(page);
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: 130, y: 300 }] });
    await wait(200);
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: 130, y: 240 }] });
    await wait(1500);
    await page.screenshot({ path: `${out}/5_fight.png` });
  }
  console.log(errors.length ? 'ERRORS\n' + [...new Set(errors)].join('\n') : 'no console errors');
  await browser.close();
  if (server) server.close();
  process.exit(errors.length ? 1 : 0);
})();
