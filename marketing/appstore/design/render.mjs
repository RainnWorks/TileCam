// Renders the pages listed in <dir>/jobs.json to exact-size PNGs with headless
// Chromium. Run inside the browserless/chromium image (see render.sh).
import fs from 'fs';
import path from 'path';
import { createRequire } from 'module';
const require = createRequire('/usr/src/app/');
const puppeteer = require('puppeteer-core');

const dir = path.resolve(process.argv[2]);
const jobs = JSON.parse(fs.readFileSync(path.join(dir, 'jobs.json'), 'utf8'));
const browser = await puppeteer.launch({
  executablePath: '/usr/local/bin/playwright-browsers/chromium-1248/chrome-linux64/chrome',
  args: ['--no-sandbox', '--allow-file-access-from-files', '--force-color-profile=srgb', '--hide-scrollbars'],
});
const page = await browser.newPage();
for (const j of jobs) {
  await page.setViewport({ width: j.w, height: j.h, deviceScaleFactor: 1 });
  await page.goto('file://' + path.join(dir, j.html), { waitUntil: 'networkidle0' });
  await page.evaluate(() => document.fonts.ready);
  await page.screenshot({ path: path.join(dir, j.png), omitBackground: !!j.transparent,
    clip: { x: 0, y: 0, width: j.w, height: j.h } });
  console.log('rendered', j.png);
}
await browser.close();
