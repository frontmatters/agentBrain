// SPDX-License-Identifier: Apache-2.0
// chart.mjs as a renderer: every example renders to well-formed SVG with no
// NaN/undefined, every type has an example, highlight greys the rest, a bad
// spec fails loudly, and the browser runtime carries no Node code.
// Run: node --test test/chart.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { render, types, runtimeSource, dynamicHtml } from '../chart.mjs';

const examples = JSON.parse(readFileSync(new URL('../examples.json', import.meta.url), 'utf8'));

// Tag balance: enough to catch a broken template without an XML parser.
function wellFormed(svg) {
	const stack = [];
	for (const m of svg.matchAll(/<(\/?)([a-zA-Z][\w-]*)[^>]*?(\/?)>/g)) {
		const [, close, name, self] = m;
		if (self) continue;
		if (close) { if (stack.pop() !== name) return false; } else stack.push(name);
	}
	return stack.length === 0;
}

test('every type has an example, and every example names a known type', () => {
	const names = types().map((t) => t.name), used = new Set(examples.map((e) => e.type));
	assert.equal(names.length, 30);
	assert.deepEqual(names.filter((n) => !used.has(n)), []);
	assert.deepEqual([...used].filter((n) => !names.includes(n)), []);
});

for (const spec of examples) {
	test(`${spec.type} renders clean SVG`, () => {
		const svg = render(spec);
		assert.match(svg, /^<svg xmlns="http:\/\/www\.w3\.org\/2000\/svg" class="pc pc-/);
		assert.doesNotMatch(svg, /NaN|undefined|Infinity|\[object/);
		assert.ok(wellFormed(svg), 'tags balance');
		assert.ok(svg.includes(spec.title.split(' ')[0]), 'title is in the chart');
		assert.match(svg, /data-tip="/, 'marks carry hover data for the runtime');
	});
}

test('highlight: the named mark keeps the accent, the others go grey', () => {
	const spec = { type: 'bar', items: [{ label: 'A', value: 1 }, { label: 'B', value: 2 }] };
	const on = render({ ...spec, highlight: 'B' });
	assert.match(on, /class="gF bar"[^>]*data-key="A"/);
	assert.match(on, /class="kF bar"[^>]*data-key="B"/);
	assert.doesNotMatch(render(spec), /gF bar/);
});

test('text is escaped', () => {
	const svg = render({ type: 'bar', title: 'a < b & "c"', items: [{ label: '<x>', value: 1 }] });
	assert.ok(svg.includes('a &lt; b &amp; &quot;c&quot;'));
	assert.ok(!svg.includes('<x>'));
});

test('a bad spec fails with a message, not a broken chart', () => {
	assert.throws(() => render({ type: 'nope' }), /unknown chart type "nope"/);
	assert.throws(() => render({ type: 'venn', sets: [{ label: 'one' }] }), /2 or 3 sets/);
	assert.throws(() => render({ type: 'flow', nodes: [{ id: 'a' }], edges: [{ from: 'a', to: 'b' }] }), /unknown node/);
});

test('the browser runtime has no Node code and parses', () => {
	const src = runtimeSource();
	assert.doesNotMatch(src, /from 'node:|readFileSync|process\.argv|import\.meta/);
	assert.doesNotThrow(() => new Function(src));
	assert.doesNotMatch(src, /<\/script/i);
});

test('dynamic output carries the spec and the static fallback', () => {
	const html = dynamicHtml(examples[0], { edit: true, src: 'a.json' });
	assert.match(html, /^<div data-chart="\{&quot;type&quot;:&quot;pie&quot;/);
	assert.match(html, /data-chart-edit data-chart-src="a\.json"><svg /);
});

test('transitions are on by default and can be switched off per chart', () => {
	assert.doesNotMatch(dynamicHtml(examples[0]), /data-chart-transition/);
	assert.match(dynamicHtml(examples[0], { transition: false }), /data-chart-transition="false"><svg /);
});

test('the CLI also answers when it is called through a symlink (how skills are installed)', async () => {
	const { execFileSync } = await import('node:child_process');
	const { mkdtempSync, symlinkSync, rmSync } = await import('node:fs');
	const { tmpdir } = await import('node:os');
	const { join } = await import('node:path');
	const { fileURLToPath } = await import('node:url');
	const dir = mkdtempSync(join(tmpdir(), 'pc-link-'));
	try {
		symlinkSync(join(fileURLToPath(new URL('..', import.meta.url))), join(dir, 'page-charts'));
		const out = execFileSync('node', [join(dir, 'page-charts', 'chart.mjs'), '--list'], { encoding: 'utf8' });
		assert.match(out, /^pie /m);
	} finally { rmSync(dir, { recursive: true, force: true }); }
});

// Geometry from the SVG: node boxes, edge-label boxes and sampled edge curves.
function flowGeometry(svg) {
	const num = (s, a) => Number((s.match(new RegExp(`${a}="(-?[\\d.]+)"`)) || [])[1]);
	const nodes = [...svg.matchAll(/<rect\b(?=[^>]*class="[kg]f")[^>]*>/g)].map(([r]) => ({ x: num(r, 'x'), y: num(r, 'y'), w: num(r, 'width'), h: num(r, 'height') }));
	for (const [p] of svg.matchAll(/<path\b(?=[^>]*class="[kg]f")[^>]*d="M([\d.]+) ([\d.]+)L([\d.]+) ([\d.]+)L([\d.]+) ([\d.]+)L([\d.]+) ([\d.]+)Z"/g)) {
		const n = p.match(/M([\d.]+) ([\d.]+)L([\d.]+) ([\d.]+)L([\d.]+) ([\d.]+)L([\d.]+) ([\d.]+)Z/).slice(1).map(Number);
		nodes.push({ x: n[6], y: n[1], w: n[2] - n[6], h: n[5] - n[1] });
	}
	const labels = [...svg.matchAll(/<rect class="bg"[^>]*>/g)].map(([r]) => ({ x: num(r, 'x'), y: num(r, 'y'), w: num(r, 'width'), h: num(r, 'height') }));
	const curves = [...svg.matchAll(/<path class="e"[^>]*d="M([\d. -]+)C([\d. -]+)"/g)].map((m) => [...m[1].trim().split(/\s+/), ...m[2].trim().split(/\s+/)].map(Number));
	return { nodes, labels, curves };
}
const overlaps = (a, b, pad = 0) => a.x < b.x + b.w - pad && b.x < a.x + a.w - pad && a.y < b.y + b.h - pad && b.y < a.y + a.h - pad;

test('flow: long edge labels and skipping edges stay clear of the nodes', () => {
	const spec = { type: 'flow', nodes: ['draft', 'in_review', 'staff_review', 'approved', 'published'].map((id) => ({ id })), edges: [
		{ from: 'draft', to: 'in_review', label: 'send_for_review' }, { from: 'in_review', to: 'staff_review', label: 'submit' },
		{ from: 'staff_review', to: 'approved', label: 'approve' }, { from: 'approved', to: 'published', label: 'publish' },
		{ from: 'draft', to: 'approved', label: 'approve_direct' }, { from: 'staff_review', to: 'in_review', label: 'request_changes' }] };
	const { nodes, labels, curves } = flowGeometry(render(spec));
	assert.equal(nodes.length, 5);
	for (const l of labels) for (const n of nodes) assert.ok(!overlaps(l, n), `label at ${l.x},${l.y} overlaps node at ${n.x},${n.y}`);
	// Sample every cubic edge; no sample may fall inside a node other than near its ends.
	for (const [x0, y0, c1x, c1y, c2x, c2y, x1, y1] of curves) {
		for (let t = 0.1; t < 0.9; t += 0.05) {
			const u = 1 - t, x = u ** 3 * x0 + 3 * u * u * t * c1x + 3 * u * t * t * c2x + t ** 3 * x1, y = u ** 3 * y0 + 3 * u * u * t * c1y + 3 * u * t * t * c2y + t ** 3 * y1;
			for (const n of nodes) assert.ok(!(x > n.x + 2 && x < n.x + n.w - 2 && y > n.y + 2 && y < n.y + n.h - 2), `edge ${x0},${y0} -> ${x1},${y1} crosses node at ${n.x},${n.y}`);
		}
	}
});

test('the skill description fits the 1024-character limit agents enforce (Pi warns above it)', () => {
	const md = readFileSync(new URL('../SKILL.md', import.meta.url), 'utf8');
	const desc = md.match(/^description: (.*)$/m)[1];
	assert.ok(desc.length <= 1024, `description is ${desc.length} characters`);
});
