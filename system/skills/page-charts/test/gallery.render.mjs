// SPDX-License-Identifier: Apache-2.0
// The gallery in a real browser: all five modes at desktop and 390 px, light
// and dark. No page errors, no horizontal scroll, hover shows a value, a click
// highlights, an edit redraws and glides (or jumps with transitions off), the live
// feed redraws, the build-in animation is applied, every card shows its spec as code
// with a copy button and that code follows an edit. Needs Playwright (PLAYWRIGHT_DIR or resolvable).
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFileSync } from 'node:child_process';

const here = dirname(fileURLToPath(import.meta.url));
const pw = process.env.PLAYWRIGHT_DIR ? await import(pathToFileURL(join(process.env.PLAYWRIGHT_DIR, 'index.mjs')).href) : await import('playwright');
const dir = mkdtempSync(join(tmpdir(), 'page-charts-')), file = join(dir, 'gallery.html');
execFileSync('node', [join(here, '..', 'chart.mjs'), '--gallery', file]);
let pass = 0, fail = 0;
const check = (ok, what) => { ok ? pass++ : (fail++, console.log(`  FAIL ${what}`)); };
const b = await pw.chromium.launch();
try {
	for (const [scheme, width] of [['light', 1280], ['dark', 1280], ['light', 390], ['dark', 390]]) {
		const p = await b.newPage({ viewport: { width, height: 900 }, colorScheme: scheme });
		const errs = [];
		p.on('pageerror', (e) => errs.push(e.message));
		for (const mode of ['static', 'interactive', 'animated', 'editable', 'live']) {
			await p.goto(`${pathToFileURL(file).href}?mode=${mode}`);
			const tag = `${mode} ${scheme} ${width}`;
			check(await p.locator('article svg.pc').count() === 30, `${tag}: 30 charts`);
			check(!(await p.evaluate(() => document.documentElement.scrollWidth > innerWidth)), `${tag}: no horizontal scroll`);
			if (width !== 1280 || scheme !== 'light') continue;
			const card = p.locator('article[data-i="12"]');
			// Every card shows its own spec as code, with a copy button.
			check(await p.evaluate(() => [...document.querySelectorAll('article')].every((a, i) => JSON.parse(a.querySelector('.code code').textContent).type === EX[i].type)), `${tag}: every card shows its spec`);
			check(await p.locator('article .code button').count() === 30, `${tag}: every card has a copy button`);
			if (mode === 'interactive') {
				const bar = card.locator('[data-key="C"]').first();
				await bar.hover();
				check((await card.locator('.pc-tip').innerText()).startsWith('C:'), `${tag}: hover shows the value`);
				await bar.click();
				check((await card.locator('[data-key="C"]').first().getAttribute('class')).startsWith('kF'), `${tag}: click highlights`);
			}
			if (mode === 'animated') check(await p.locator('svg.pc-anim').count() === 30, `${tag}: animation applied`);
			if (mode === 'editable') {
				const before = await card.locator('svg').innerHTML();
				await card.locator('input[type=number]').nth(1).fill('1');
				check(before !== await card.locator('svg').innerHTML(), `${tag}: edit redraws`);
				check(JSON.parse(await card.locator('.code code').textContent()).items[1].value === 1, `${tag}: the code follows the edit`);
				// Every number has a slider; sliding moves the number, the chart and the code.
				check(await card.locator('.pc-edit input[type=range]').count() === await card.locator('.pc-edit input[type=number]').count(), `${tag}: every number has a slider`);
				const slid = await card.evaluate((a) => {
					const r = a.querySelectorAll('.pc-edit input[type=range]')[0], svg = a.querySelector('svg').innerHTML;
					r.value = String(Number(r.max) * 0.9);
					r.dispatchEvent(new Event('input', { bubbles: true }));
					return { num: a.querySelectorAll('.pc-edit input[type=number]')[0].value, want: r.value, changed: svg !== a.querySelector('svg').innerHTML };
				});
				check(slid.num === slid.want && slid.changed, `${tag}: a slider moves the number and the chart`);
				await card.locator('.pc-edit input[type=number]').first().fill('3');
				check(await card.locator('.pc-edit input[type=range]').first().inputValue() === '3', `${tag}: typing a number moves its slider`);
				// A changed value glides to its new place: 120 ms in, the chart is not yet
				// where it ends. With transitions off it is there at once.
				const glides = () => card.evaluate(async (a) => {
					const wait = (ms) => new Promise((r) => setTimeout(r, ms)), inp = a.querySelectorAll('input[type=number]')[1];
					inp.value = String(Number(inp.value) + 40);
					inp.dispatchEvent(new Event('input', { bubbles: true }));
					await wait(120);
					const mid = a.querySelector('svg').innerHTML;
					await wait(900);
					return mid !== a.querySelector('svg').innerHTML;
				});
				check(await glides(), `${tag}: edit transitions`);
				await p.click('#transition');
				check(!(await glides()), `${tag}: transition off jumps`);
			}
			if (mode === 'live') {
				const before = await card.locator('svg').innerHTML();
				await p.waitForTimeout(2300);
				check(before !== await card.locator('svg').innerHTML(), `${tag}: live redraws`);
			}
		}
		check(errs.length === 0, `${scheme} ${width}: no page errors ${errs.join('; ')}`);
		await p.close();
	}
} finally { await b.close(); rmSync(dir, { recursive: true, force: true }); }
console.log(`gallery.render: ${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
