// SPDX-License-Identifier: Apache-2.0
// Transitions in a real browser, frozen halfway: a pie stays round, an axis label
// never travels to the other axis, a label stays with its own mark. Each case
// mounts a spec, updates it with a slow transition and reads the SVG mid-way.
// Needs Playwright (PLAYWRIGHT_DIR or resolvable).
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { runtimeSource } from '../chart.mjs';

const pw = process.env.PLAYWRIGHT_DIR ? await import(pathToFileURL(join(process.env.PLAYWRIGHT_DIR, 'index.mjs')).href) : await import('playwright');
const dir = mkdtempSync(join(tmpdir(), 'page-charts-tr-')), file = join(dir, 't.html');
writeFileSync(file, `<!doctype html><meta charset="utf-8"><body><div id="c" style="width:600px"></div><script>${runtimeSource()}</script>`);
let pass = 0, fail = 0;
const check = (ok, what) => { ok ? pass++ : (fail++, console.log(`  FAIL ${what}`)); };

// Mount `a`, update to `b` over 1 s, return [texts and paths] at 0.4 s and at the end.
async function halfway(p, a, b) {
	return p.evaluate(async ([a, b]) => {
		const el = document.getElementById('c');
		el.removeAttribute('data-pc-mounted');
		const h = PageCharts.mount(el, a, { animate: false, transition: 1000 });
		const snap = () => ({
			texts: [...el.querySelectorAll('svg text')].map((t) => ({ s: t.textContent, x: +t.getAttribute('x'), y: +t.getAttribute('y') })),
			arcs: [...el.querySelectorAll('svg path[data-key]')].map((n) => n.getAttribute('d')),
		});
		h.update(b);
		await new Promise((r) => setTimeout(r, 400));
		const mid = snap();
		await new Promise((r) => setTimeout(r, 900));
		return [mid, snap()];
	}, [a, b]);
}
const b = await pw.chromium.launch();
try {
	const p = await b.newPage();
	await p.goto(pathToFileURL(file).href);

	const pie = (v) => ({ type: 'pie', title: 'Pie', items: [{ label: 'A', value: v[0] }, { label: 'B', value: v[1] }, { label: 'C', value: v[2] }] });
	const [pm] = await halfway(p, pie([64, 18, 18]), pie([20, 60, 20]));
	const offCircle = pm.arcs.filter((d) => {
		const n = d.match(/-?[\d.]+/g).map(Number), [cx, cy, x0, y0, r] = n, [x1, y1] = n.slice(-2);
		return Math.abs(Math.hypot(x0 - cx, y0 - cy) - r) > 1.5 || Math.abs(Math.hypot(x1 - cx, y1 - cy) - r) > 1.5;
	});
	check(pm.arcs.length === 3 && offCircle.length === 0, `pie: halfway every slice ends on the circle (${offCircle.length} off)`);

	const bub = (dx, dy) => ({ type: 'bubble', title: 'Bubble', points: [{ label: 'P', x: 2, y: 3, size: 10 }, { label: 'Q', x: 4 + dx, y: 8 + dy, size: 30 }] });
	const [bm, be] = await halfway(p, bub(0, 0), bub(12, 6));
	const strays = bm.texts.filter((t, i) => /^[\d.,]+$/.test(t.s) && Math.abs(be.texts[i].x - t.x) > 0.5 && Math.abs(be.texts[i].y - t.y) > 0.5);
	check(strays.length === 0, `bubble: halfway no axis label leaves its axis (${strays.map((t) => t.s).join(' ')})`);

	const tape = (r1, r2) => ({ type: 'tape', title: 'Tape', unit: ' min', tapes: [{ label: 'One', parts: [{ label: 'In', value: 12 }, { label: 'Review', value: r1 }] }, { label: 'Two', parts: [{ label: 'In', value: 5 }, { label: 'Review', value: r2 }] }] });
	const [tm, te] = await halfway(p, tape(6, 7), tape(7, 11));
	const jumped = tm.texts.filter((t, i) => te.texts[i] && Math.abs(te.texts[i].y - t.y) > 0.5);
	check(jumped.length === 0, `tape: halfway every label stays in its own row (${jumped.map((t) => t.s).join(' | ')})`);
} finally { await b.close(); rmSync(dir, { recursive: true, force: true }); }
console.log(`transition.render: ${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
