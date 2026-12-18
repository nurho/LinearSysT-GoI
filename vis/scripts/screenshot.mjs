// Screenshots of the built page (dist/linsyst-vis.html, opened from disk),
// with the installed Google Chrome, headless.
//   node scripts/screenshot.mjs OUTDIR [name:query ...]
// Each shot opens linsyst-vis.html?QUERY and saves OUTDIR/NAME.png. With no
// shots given, it takes the talk examples (see SHOTS below).
import puppeteer from 'puppeteer-core';
import { mkdirSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const CHROME = process.env.CHROME ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
const SHOTS = [
  'succ3:example=succ3&mode=side&at=6',
  'iter2:example=iter2&mode=side&at=21',
  'twotwo:example=twotwo&mode=side&at=260',
  'mult23:example=mult23&mode=side&at=15',
  'ack23:example=ack23&mode=side&at=1100',
  'ack23-back-across-leap:example=ack23&mode=leap&at=169&back=1',
];
const [out = 'screenshots', ...args] = process.argv.slice(2);
const shots = args.length ? args : SHOTS;
mkdirSync(out, { recursive: true });
const page0 = pathToFileURL(resolve('dist/linsyst-vis.html')).href;
const browser = await puppeteer.launch({ executablePath: CHROME, headless: true, args: ['--no-first-run'] });
try {
  for (const s of shots) {
    const [name, query] = s.split(/:(.*)/s);
    const page = await browser.newPage();
    const errors = [];
    page.on('pageerror', (e) => errors.push(String(e)));
    page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
    await page.setViewport({ width: 1680, height: 1000, deviceScaleFactor: 1 });
    await page.goto(`${page0}?${query}`);
    await page.waitForSelector('body[data-ready]', { timeout: 20000 });
    await new Promise((r) => setTimeout(r, 400));
    const state = await page.evaluate(() => document.body.dataset.ready);
    await page.screenshot({ path: `${out}/${name}.png` });
    console.log(`${name}: ${state}${errors.length ? ' ERRORS ' + errors.join(' | ') : ''}`);
    await page.close();
  }
} finally {
  await browser.close();
}
