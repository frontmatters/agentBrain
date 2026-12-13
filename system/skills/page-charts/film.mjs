#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
// film.mjs: look at a transition the way a reader sees it, frame by frame.
//
//   node film.mjs [--only pie,bar] [--out dir]          every example, each jumped to drifted data
//   node film.mjs from.json to.json [--out dir]         one chart, from one spec to another
//   options: --frames 0,150,300,1000 (ms after the update)  --ms 600 (transition length)
//            --width 620  --dark
//
// Writes one contact sheet per group of four charts (<out>/sheet-NN.png, one row per
// chart, one column per frame) and prints the paths. Use it after touching a type's
// layout or the runtime's transition: a dented pie, a label flying to the wrong axis
// or a mark that jumps is obvious on the sheet and invisible in a unit test.
// Needs Playwright (PLAYWRIGHT_DIR, resolvable, or the global npm install).
import { readFileSync, writeFileSync, mkdirSync, mkdtempSync, rmSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFileSync } from 'node:child_process';
import { runtimeSource } from './chart.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const a = process.argv.slice(2), opt = (f, d) => { const i = a.indexOf(f); return i >= 0 ? a[i + 1] : d; };
const valued = new Set(['--only', '--out', '--frames', '--ms', '--width'].map((f) => opt(f)));
const files = a.filter((x) => !x.startsWith('--') && !valued.has(x));
const out = resolve(opt('--out', 'film')), frames = opt('--frames', '0,150,300,1000').split(',').map(Number);
const ms = Number(opt('--ms', 600)), width = Number(opt('--width', 620)), dark = a.includes('--dark');

async function playwright() {
	if (process.env.PLAYWRIGHT_DIR) return import(pathToFileURL(join(process.env.PLAYWRIGHT_DIR, 'index.mjs')).href);
	try { return await import('playwright'); } catch {}
	const g = join(execFileSync('npm', ['root', '-g'], { encoding: 'utf8' }).trim(), 'playwright', 'index.mjs');
	if (existsSync(g)) return import(pathToFileURL(g).href);
	throw new Error('Playwright not found: set PLAYWRIGHT_DIR or npm i -g playwright');
}

// Data drift for the examples: every number that is data (not layout) moves by
// -55..+65 percent, with a fixed seed so two runs film the same jump.
let seed = 7;
const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;
const DATA = new Set(['value', 'values', 'x', 'y', 'size', 'low', 'high', 'mid', 'actual', 'weight']);
const drift = (v, key) => (typeof v === 'number' ? (DATA.has(key) ? Math.max(0, Math.round(v * (0.45 + rnd() * 1.2) * 10) / 10) : v)
	: Array.isArray(v) ? v.map((x) => drift(x, key)) : v && typeof v === 'object' ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, drift(x, k)])) : v);

let pairs;
if (files.length === 2) pairs = [files.map((f) => JSON.parse(readFileSync(f, 'utf8')))];
else if (files.length === 0) {
	const only = opt('--only') ? new Set(opt('--only').split(',')) : null;
	pairs = JSON.parse(readFileSync(join(HERE, 'examples.json'), 'utf8')).filter((s) => !only || only.has(s.type)).map((s) => [s, drift(s)]);
} else throw new Error('usage: node film.mjs [from.json to.json] [--only types] [--out dir] [--frames ms,..] [--ms n] [--width px] [--dark]');

const ink = dark ? ['#ece9f0', '#a7a1ae', '#34303a', '#1d1b21', '#b796dc'] : ['#222', '#6b6b6b', '#e2e2e2', '#fff', '#6b4fa0'];
const vars = `--ink:${ink[0]};--muted:${ink[1]};--line:${ink[2]};--card:${ink[3]};--accent:${ink[4]}`;
const tmp = mkdtempSync(join(tmpdir(), 'page-charts-film-'));
mkdirSync(out, { recursive: true });
writeFileSync(join(tmp, 'stage.html'), `<!doctype html><meta charset="utf-8"><style>:root{${vars}}body{margin:0;background:var(--card);color:var(--ink);font:14px system-ui}#c{width:${width}px;padding:10px}</style><body><div id="c"></div><script>${runtimeSource()}</script>`);
const pw = await playwright(), b = await pw.chromium.launch(), shots = [];
try {
	const p = await b.newPage({ viewport: { width: width + 20, height: 1000 }, colorScheme: dark ? 'dark' : 'light' });
	await p.goto(pathToFileURL(join(tmp, 'stage.html')).href);
	const el = p.locator('#c');
	for (const [i, [from, to]] of pairs.entries()) {
		await p.evaluate(([from, ms]) => { const c = document.getElementById('c'); c.removeAttribute('data-pc-mounted'); window.h = PageCharts.mount(c, from, { animate: false, transition: ms }); }, [from, ms]);
		const row = [];
		await p.evaluate((to) => { window.t0 = performance.now(); h.update(to); }, to);
		for (const t of frames) {
			await p.waitForFunction((t) => performance.now() - window.t0 >= t, t);
			const f = join(tmp, `${i}-${t}.png`);
			await el.screenshot({ path: f });
			row.push(f);
		}
		shots.push([from.type, row]);
	}
	// One sheet per four charts: an HTML page of the frames, photographed whole.
	const sheets = [];
	for (let s = 0; s < shots.length; s += 4) {
		const rows = shots.slice(s, s + 4).map(([type, row]) => `<div class="r"><b>${type}</b>${row.map((f) => `<img src="${pathToFileURL(f).href}">`).join('')}</div>`).join('');
		const html = join(tmp, `sheet-${s}.html`);
		writeFileSync(html, `<!doctype html><style>body{margin:0;background:#555;font:13px system-ui;color:#fff}.r{display:flex;gap:6px;padding:6px;align-items:flex-start}.r b{writing-mode:vertical-rl;width:16px}.h{display:flex;gap:6px;padding:6px 6px 0 28px}.h span{width:${width + 20}px}</style><div class="h">${frames.map((t) => `<span>${t} ms</span>`).join('')}</div>${rows}`);
		const sp = await b.newPage({ viewport: { width: 40 + frames.length * (width + 26), height: 400 } });
		await sp.goto(pathToFileURL(html).href);
		const png = join(out, `sheet-${String(s / 4 + 1).padStart(2, '0')}.png`);
		await sp.screenshot({ path: png, fullPage: true });
		await sp.close();
		sheets.push(png);
	}
	console.log(sheets.join('\n'));
} finally { await b.close(); rmSync(tmp, { recursive: true, force: true }); }
