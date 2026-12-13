#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
// Headless render check for a review page. Usage:
//   node check.mjs <page.html> [--out <dir>]
// Opens the page from file:// at 390 and 1280 wide, light and dark, and fails (exit 1) on: no page
// id (<html data-page-id="rl-YYYY-MM-DD-slug">), no items, an item without one pill per verdict, a
// missing three-state theme switch, horizontal scroll, a console error (a CSP refusal shows up
// there), or any request that leaves the file (the page must make none). Writes a screenshot per
// viewport and theme into --out (default: next to the page under .check/).
//
// Puppeteer comes from PUPPETEER_MODULE (a path, loaded with createRequire), else from the current
// directory's node_modules. Neither: it says so and exits 77 (skipped), never 0.
import { resolve, dirname, join } from 'node:path';
import { mkdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';

const PAGE_ID = /^rl-\d{4}-\d{2}-\d{2}-[a-z0-9]+(?:-[a-z0-9]+)*$/;

export function loadPuppeteer() {
  if (process.env.PUPPETEER_MODULE) return createRequire(import.meta.url)(process.env.PUPPETEER_MODULE);
  try { return createRequire(join(process.cwd(), 'package.json'))('puppeteer'); } catch { return null; }
}

async function main() {
  const args = process.argv.slice(2);
  const page = args.find((a, i) => !a.startsWith('--') && args[i - 1] !== '--out');
  if (!page) { console.error('usage: node check.mjs <page.html> [--out <dir>]'); process.exit(2); }
  const outIdx = args.indexOf('--out');
  const out = outIdx >= 0 ? resolve(args[outIdx + 1]) : join(dirname(resolve(page)), '.check');
  const puppeteer = loadPuppeteer();
  if (!puppeteer) {
    console.error('check.mjs: skipped, Puppeteer not found. Set PUPPETEER_MODULE=/path/to/node_modules/puppeteer');
    process.exit(77);
  }
  mkdirSync(out, { recursive: true });
  const url = pathToFileURL(resolve(page)).href;
  const browser = await puppeteer.launch({ headless: true, args: ['--no-sandbox'] });
  const failures = [];
  try {
    for (const width of [390, 1280]) {
      for (const theme of ['light', 'dark']) {
        const p = await browser.newPage();
        const errors = [];
        const away = [];
        p.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()); });
        p.on('pageerror', (e) => errors.push(String(e)));
        p.on('request', (r) => { if (!/^(file|data|blob):/.test(r.url())) away.push(r.url()); });
        await p.setViewport({ width, height: 900 });
        await p.emulateMediaFeatures([{ name: 'prefers-color-scheme', value: theme }]);
        await p.goto(url, { waitUntil: 'load' });
        const info = await p.evaluate(() => {
          const config = JSON.parse(document.querySelector('script[data-rl-config]')?.textContent || '{}');
          const items = [...document.querySelectorAll('li[data-rl-item]')];
          return {
            pageId: document.documentElement.dataset.pageId || '',
            items: items.length,
            verdicts: (config.verdicts || []).length,
            short: items.filter((li) => li.querySelectorAll('.rl-pill[data-verdict]').length !== (config.verdicts || []).length).length,
            notes: document.querySelectorAll('li[data-rl-item] textarea').length,
            themeSwitch: [...document.querySelectorAll('button[data-theme-choice]')].map((b) => b.dataset.themeChoice).sort().join(','),
            wide: document.documentElement.scrollWidth - document.documentElement.clientWidth,
            bg: getComputedStyle(document.body).backgroundColor,
          };
        });
        const tag = `${width} ${theme}`;
        if (width === 390 && theme === 'light') {
          console.log(`page id: ${info.pageId || 'MISSING'}`);
          console.log(`items: ${info.items}, verdicts per item: ${info.verdicts}, note fields: ${info.notes}`);
        }
        console.log(`${tag}: horizontal overflow ${info.wide}px, ground ${info.bg}`);
        if (!PAGE_ID.test(info.pageId)) failures.push(`${tag}: no page id (<html data-page-id="rl-YYYY-MM-DD-slug">), got "${info.pageId}"`);
        if (!info.items) failures.push(`${tag}: no items found; is this a review-list page?`);
        if (info.short) failures.push(`${tag}: ${info.short} item(s) without one pill per verdict`);
        if (info.notes !== info.items) failures.push(`${tag}: ${info.items - info.notes} item(s) without a note field`);
        if (info.themeSwitch !== 'auto,dark,light') failures.push(`${tag}: no three-state theme switch (button[data-theme-choice] auto/light/dark)`);
        if (info.wide > 0) failures.push(`${tag}: horizontal scroll (${info.wide}px)`);
        if (errors.length) failures.push(`${tag}: console errors: ${errors.join(' | ')}`);
        if (away.length) failures.push(`${tag}: requests outside the file: ${away.join(', ')}`);
        await p.screenshot({ path: join(out, `page-${width}-${theme}.png`) });
        await p.close();
      }
    }
  } finally { await browser.close(); }
  console.log(`screenshots: ${out}`);
  if (failures.length) { for (const f of failures) console.error(`FAIL: ${f}`); process.exit(1); }
  console.log('check: ok');
}

main().catch((e) => { console.error(e); process.exit(1); });
