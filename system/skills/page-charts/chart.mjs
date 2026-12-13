#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
// chart.mjs: one JSON spec in, one themed inline SVG out. 30 chart and diagram types,
// after the cheat sheet at theunspokenpitch.com/charts. No dependencies.
//
//   node chart.mjs spec.json [--out chart.svg]   render one chart (or an array of specs)
//   node chart.mjs --list                        types, the job each does, the data shape
//   node chart.mjs --gallery out.html            every example on one page, light and dark
//   import { render } from './chart.mjs'         use it from another script
//
// Colours come from the page the SVG sits in: --chart-accent, else the page's --accent;
// --ink; --muted or --soft; --line, --rule or --edge. Without a page (an <img>, a file
// opened on its own) the SVG falls back to its own light and dark palette.

import { readFileSync, writeFileSync, realpathSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const TAU = Math.PI * 2;
const r1 = (v) => Math.round(v * 10) / 10;
const sum = (a) => a.reduce((s, v) => s + (Number(v) || 0), 0);
const esc = (s) => String(s ?? '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const tw = (s, size = 12) => String(s ?? '').length * size * 0.56;
// Data hooks for the browser runtime: data-key is what a click highlights, data-tip what
// hover shows. Static pages ignore them.
const tip = (key, label, value, spec) => ` data-key="${esc(key)}" data-tip="${esc(value == null || value === '' ? label : `${label}: ${typeof value === 'number' ? fmt(value, spec) : value}`)}"`;
const pt = (cx, cy, r, a) => [r1(cx + r * Math.cos(a)), r1(cy + r * Math.sin(a))];

function wrap(s, max) {
	const words = String(s ?? '').split(/\s+/).filter(Boolean);
	const lines = [];
	let cur = '';
	for (const w of words) {
		if (!cur) cur = w;
		else if ((cur + ' ' + w).length <= Math.max(4, max)) cur += ' ' + w;
		else { lines.push(cur); cur = w; }
	}
	if (cur) lines.push(cur);
	return lines.length ? lines : [''];
}

// One text line, or several stacked around y (valign 'mid') or downward from y ('top').
function T(x, y, str, cls = 'l', anchor = 'start', { max = 0, lh = 14, valign = 'top' } = {}) {
	const lines = max ? wrap(str, max) : [String(str ?? '')];
	const y0 = valign === 'mid' ? y - ((lines.length - 1) * lh) / 2 : valign === 'bottom' ? y - (lines.length - 1) * lh : y;
	if (lines.length === 1) return `<text x="${r1(x)}" y="${r1(y0)}" class="${cls}" text-anchor="${anchor}">${esc(lines[0])}</text>`;
	return `<text x="${r1(x)}" y="${r1(y0)}" class="${cls}" text-anchor="${anchor}">${lines
		.map((l, i) => `<tspan x="${r1(x)}" dy="${i ? lh : 0}">${esc(l)}</tspan>`).join('')}</text>`;
}

function fmt(v, spec) {
	if (v == null || Number.isNaN(Number(v))) return '';
	const n = new Intl.NumberFormat(spec.lang || 'nl', { maximumFractionDigits: Math.abs(v) < 10 ? 1 : 0 }).format(v);
	return (spec.prefix || '') + n + (spec.unit || '');
}

function ticks(min, max, n = 4) {
	if (min === max) max = min + 1;
	const raw = (max - min) / n;
	const mag = 10 ** Math.floor(Math.log10(raw));
	const e = raw / mag;
	const step = (e >= 7.5 ? 10 : e >= 3.5 ? 5 : e >= 1.5 ? 2 : 1) * mag;
	const out = [];
	for (let v = Math.floor(min / step) * step; v <= Math.ceil(max / step) * step + step * 1e-9; v += step) out.push(+v.toFixed(10));
	return out;
}
const lin = (d0, d1, a, b) => (v) => (d1 === d0 ? (a + b) / 2 : a + ((v - d0) / (d1 - d0)) * (b - a));

// The one-colour rule: with `highlight` set, only those labels carry the accent and the
// rest goes grey. Without it everything carries the accent, as on the cheat sheet.
const hiSet = (spec) => (spec.highlight == null ? null : new Set([].concat(spec.highlight).map(String)));
const isHi = (spec, label) => { const h = hiSet(spec); return !h || h.has(String(label)); };
const k = (spec, label, kind = '') => (isHi(spec, label) ? 'k' : 'g') + kind; // k, kf, kF / g, gf, gF

function arc(cx, cy, r, a0, a1) {
	const [x0, y0] = pt(cx, cy, r, a0), [x1, y1] = pt(cx, cy, r, a1);
	return `M${x0} ${y0}A${r} ${r} 0 ${a1 - a0 > Math.PI ? 1 : 0} 1 ${x1} ${y1}`;
}
function wedge(cx, cy, r0, r, a0, a1) {
	if (a1 - a0 >= TAU - 1e-6) a1 = a0 + TAU - 1e-4;
	const L = a1 - a0 > Math.PI ? 1 : 0;
	const [x0, y0] = pt(cx, cy, r, a0), [x1, y1] = pt(cx, cy, r, a1);
	if (r0 <= 0) return `M${r1(cx)} ${r1(cy)}L${x0} ${y0}A${r} ${r} 0 ${L} 1 ${x1} ${y1}Z`;
	const [x2, y2] = pt(cx, cy, r0, a1), [x3, y3] = pt(cx, cy, r0, a0);
	return `M${x0} ${y0}A${r} ${r} 0 ${L} 1 ${x1} ${y1}L${x2} ${y2}A${r0} ${r0} 0 ${L} 0 ${x3} ${y3}Z`;
}
// A wedge as attributes: the path plus its geometry, so a transition can turn the
// angles instead of sliding the corner points in straight lines (which dents the circle).
const wedgeAt = (cx, cy, r0, r, a0, a1) => ` data-arc="${[cx, cy, r0, r, a0, a1].map((v) => Math.round(v * 1e4) / 1e4).join(' ')}" d="${wedge(cx, cy, r0, r, a0, a1)}"`;
// Label just outside a circle at angle a, anchored away from the centre.
function rimLabel(cx, cy, r, a, str, cls = 'l', max = 16) {
	const [x, y] = pt(cx, cy, r, a);
	const c = Math.cos(a);
	const anchor = Math.abs(c) < 0.25 ? 'middle' : c > 0 ? 'start' : 'end';
	const s = Math.sin(a);
	const dy = Math.abs(c) < 0.25 ? (s < 0 ? -4 : 12) : 4;
	return T(x, y + dy, str, cls, anchor, { max, valign: s < -0.25 ? 'bottom' : Math.abs(c) < 0.25 ? 'top' : 'mid' });
}

// Cartesian frame: y gridlines with values, an x baseline, optional axis titles.
function cartesian(spec, { W, H, L = 52, R = 24, Tp = 8, B = 34, ymin, ymax, xmin, xmax, xcats, zero = true }) {
	// Bars and areas start at zero; point charts get room around the data instead, so no
	// point (or its label) sits on the edge of the plot.
	const pad = (a, b) => { const d = (b - a || Math.abs(a) || 1) * 0.08; return [a - d, b + d]; };
	if (!zero) { [ymin, ymax] = pad(ymin, ymax); if (!xcats) [xmin, xmax] = pad(xmin, xmax); }
	if (spec.y) Tp += 16;
	const yt = ticks(zero ? Math.min(0, ymin) : ymin, ymax);
	const sy = lin(yt[0], yt.at(-1), H - B, Tp);
	let sx, xt = [];
	if (xcats) {
		const n = xcats.length;
		sx = (i) => L + (n === 1 ? (W - L - R) / 2 : (i * (W - L - R)) / (n - 1));
	} else {
		xt = ticks(xmin, xmax);
		sx = lin(xt[0], xt.at(-1), L, W - R);
	}
	let s = yt.map((t) => `<line class="gr" x1="${L}" x2="${W - R}" y1="${r1(sy(t))}" y2="${r1(sy(t))}"/>` + T(L - 8, sy(t) + 4, fmt(t, spec), 's', 'end')).join('');
	s += `<line class="ax" x1="${L}" x2="${W - R}" y1="${r1(sy(yt[0]))}" y2="${r1(sy(yt[0]))}"/>`;
	if (xcats) {
		const every = Math.ceil(xcats.length / Math.max(1, Math.floor((W - L - R) / 56)));
		s += xcats.map((c, i) => (i % every ? '' : T(sx(i), H - B + 18, c, 's', 'middle'))).join('');
	} else {
		s += xt.map((t) => T(sx(t), H - B + 18, fmt(t, spec), 's', 'middle')).join('');
	}
	if (spec.y) s += T(L - 8, Tp - 12, spec.y, 's m', 'start');
	if (spec.x) s += T(W - R, H - 2, spec.x, 's m', 'end');
	return { s, sx, sy, yt, xt, L, R, B, Tp };
}

// Tidy tree: leaves get consecutive slots, a parent sits halfway between its first and
// last child. Returns flat nodes with depth and slot.
function tidy(root) {
	const out = [];
	let slot = 0;
	(function walk(n, depth, parent) {
		const node = { n, depth, parent, kids: [] };
		out.push(node);
		if (parent) parent.kids.push(node);
		const ch = n.children || [];
		if (!ch.length) node.slot = slot++;
		else { ch.forEach((c) => walk(c, depth + 1, node)); node.slot = (node.kids[0].slot + node.kids.at(-1).slot) / 2; }
	})(root, 0, null);
	return out;
}

// Layered graph layout (flow chart, block scheme): rank by longest path over forward
// edges, order each rank by its predecessors, place ranks along `dir`.
function layered(spec, nodesIn, edgesIn, dir, shapeOf, minGap = 64) {
	const nodes = nodesIn.map((n, i) => ({ ...n, i, label: n.label ?? n.id }));
	const by = new Map(nodes.map((n) => [n.id, n]));
	for (const e of edgesIn) if (!by.has(e.from) || !by.has(e.to)) throw new Error(`edge ${e.from} -> ${e.to}: unknown node`);
	const out = new Map(nodes.map((n) => [n.id, []]));
	edgesIn.forEach((e) => out.get(e.from).push(e));
	const state = new Map(), back = new Set();
	const dfs = (id) => { state.set(id, 1); for (const e of out.get(id)) { const s = state.get(e.to); if (s === 1) back.add(e); else if (!s) dfs(e.to); } state.set(id, 2); };
	nodes.forEach((n) => state.get(n.id) || dfs(n.id));
	const rank = new Map(nodes.map((n) => [n.id, 0]));
	for (let i = 0; i < nodes.length; i++) for (const e of edgesIn) if (!back.has(e)) rank.set(e.to, Math.max(rank.get(e.to), rank.get(e.from) + 1));
	const R = Math.max(...rank.values()) + 1;
	const layers = Array.from({ length: R }, () => []);
	nodes.forEach((n) => layers[rank.get(n.id)].push(n));
	const pos = new Map();
	layers.forEach((l) => l.forEach((n, j) => pos.set(n.id, j)));
	for (let r = 1; r < R; r++) {
		const bc = (n) => { const p = edgesIn.filter((e) => e.to === n.id && !back.has(e)).map((e) => pos.get(e.from)); return p.length ? sum(p) / p.length : pos.get(n.id); };
		layers[r].sort((a, b) => bc(a) - bc(b) || a.i - b.i).forEach((n, j) => pos.set(n.id, j));
	}
	nodes.forEach((n) => Object.assign(n, shapeOf(n)));
	const across = dir === 'down' ? 'w' : 'h', along = dir === 'down' ? 'h' : 'w';
	// The gap between ranks must hold the longest label on an edge between neighbours.
	const gapAlong = dir === 'down' ? 64 : Math.max(minGap, ...edgesIn.filter((e) => e.label && !back.has(e) && rank.get(e.to) - rank.get(e.from) === 1).map((e) => tw(e.label, 11) + 32)), gapAcross = 22;
	// Swimlanes: with groups, every group owns a band on the cross axis, so a group's box can
	// never enclose a node from another group. Without groups there is one lane.
	const laneOf = (n) => n.group ?? '';
	const lanes = [...new Set(nodes.map(laneOf))];
	const grouped = lanes.some(Boolean), laneGap = grouped ? 40 : 0;
	const stack = (r, g) => layers[r].filter((n) => laneOf(n) === g);
	const laneSize = lanes.map((g) => Math.max(...layers.map((_, r) => { const l = stack(r, g); return l.length ? sum(l.map((n) => n[across])) + gapAcross * (l.length - 1) : 0; })));
	const laneStart = [];
	lanes.reduce((acc, _, i) => ((laneStart[i] = acc), acc + laneSize[i] + laneGap), 8 + (grouped ? 22 : 0));
	let cursor = 8;
	layers.forEach((l, r) => {
		const thick = Math.max(...l.map((n) => n[along]));
		lanes.forEach((g, li) => {
			const st = stack(r, g), size = sum(st.map((n) => n[across])) + gapAcross * (st.length - 1);
			let c = laneStart[li] + (laneSize[li] - size) / 2;
			st.forEach((n) => {
				const a = cursor + thick / 2, b = c + n[across] / 2;
				if (dir === 'down') { n.x = b; n.y = a; } else { n.x = a; n.y = b; }
				c += n[across] + gapAcross;
			});
		});
		cursor += thick + gapAlong;
	});
	const crossEnd = laneStart.at(-1) + laneSize.at(-1) + 8;
	const W = dir === 'down' ? crossEnd : cursor - gapAlong + 8;
	const H = dir === 'down' ? cursor - gapAlong + 8 : crossEnd;
	// An edge that jumps over a rank would run straight through the nodes in between.
	const skip = new Set(edgesIn.filter((e) => !back.has(e) && rank.get(e.to) - rank.get(e.from) > 1));
	return { nodes, by, edges: edgesIn, back, skip, W, H };
}

// Forward edges join neighbouring ranks; back edges run below (right) or beside (down) the
// graph; skip edges run above (right) or beside on the other side (down).
function edgePath(a, b, dir, kind, g) {
	if (kind === 'back' || kind === 'skip') {
		const nodes = g.nodes;
		if (dir === 'down') {
			const x = kind === 'back' ? Math.max(...nodes.map((n) => n.x + n.w / 2)) + 30 : Math.min(...nodes.map((n) => n.x - n.w / 2)) - 30;
			const ax = kind === 'back' ? a.x + a.w / 2 : a.x - a.w / 2, bx = kind === 'back' ? b.x + b.w / 2 : b.x - b.w / 2;
			return `M${r1(ax)} ${r1(a.y)}C${r1(x)} ${r1(a.y)} ${r1(x)} ${r1(b.y)} ${r1(bx)} ${r1(b.y)}`;
		}
		const below = kind === 'back', y = below ? Math.max(...nodes.map((n) => n.y + n.h / 2)) + 34 : Math.min(...nodes.map((n) => n.y - n.h / 2)) - 34;
		const ay = below ? a.y + a.h / 2 : a.y - a.h / 2, by = below ? b.y + b.h / 2 : b.y - b.h / 2;
		return `M${r1(a.x)} ${r1(ay)}C${r1(a.x)} ${r1(y)} ${r1(b.x)} ${r1(y)} ${r1(b.x)} ${r1(by)}`;
	}
	if (dir === 'down') { const y0 = a.y + a.h / 2, y1 = b.y - b.h / 2, m = (y0 + y1) / 2; return `M${r1(a.x)} ${r1(y0)}C${r1(a.x)} ${r1(m)} ${r1(b.x)} ${r1(m)} ${r1(b.x)} ${r1(y1)}`; }
	const x0 = a.x + a.w / 2, x1 = b.x - b.w / 2, m = (x0 + x1) / 2;
	return `M${r1(x0)} ${r1(a.y)}C${r1(m)} ${r1(a.y)} ${r1(m)} ${r1(b.y)} ${r1(x1)} ${r1(b.y)}`;
}
// Edges with their labels, the label on the curve's midpoint (t = 0.5).
function edgesSvg(g, dir, uid) {
	let s = '';
	for (const e of g.edges) {
		const d = edgePath(g.by.get(e.from), g.by.get(e.to), dir, g.back.has(e) ? 'back' : g.skip.has(e) ? 'skip' : 'fwd', g);
		s += `<path class="e" marker-end="url(#${uid}-a)" d="${d}"/>`;
		if (!e.label) continue;
		const [x0, y0, c1x, c1y, c2x, c2y, x1, y1] = d.match(/-?[\d.]+/g).map(Number);
		const x = (x0 + 3 * c1x + 3 * c2x + x1) / 8, y = (y0 + 3 * c1y + 3 * c2y + y1) / 8, w = tw(e.label, 11) + 8;
		s += `<rect class="bg" x="${r1(x - w / 2)}" y="${r1(y - 9)}" width="${r1(w)}" height="16" rx="3"/>` + T(x, y + 3, e.label, 's', 'middle');
	}
	return s;
}
// Graph content can reach above or left of 0 (skip edges, group labels); shift it into view.
function fitGraph(g, body, dir) {
	const top = g.skip.size && dir !== 'down' ? 44 : 0, left = g.skip.size && dir === 'down' ? 44 : 0;
	const bottom = g.back.size && dir !== 'down' ? 44 : 0, right = g.back.size && dir === 'down' ? 44 : 0;
	return { w: g.W + left + right, h: g.H + top + bottom, body: `<g transform="translate(${left},${top})">${body}</g>` };
}

function boxShape(label, maxChars = 18) {
	const lines = wrap(label, maxChars);
	return { lines, w: Math.max(64, Math.max(...lines.map((l) => tw(l, 12))) + 24), h: lines.length * 14 + 16 };
}
// A node: rect (step), pill (start/end), diamond (decision), with its wrapped label centred.
function nodeShape(n, cls, kind = 'step') {
	const { x, y, w, h } = n;
	let shape;
	if (kind === 'decision') shape = `<path class="${cls}" d="M${r1(x)} ${r1(y - h / 2)}L${r1(x + w / 2)} ${r1(y)}L${r1(x)} ${r1(y + h / 2)}L${r1(x - w / 2)} ${r1(y)}Z"/>`;
	else shape = `<rect class="${cls}" x="${r1(x - w / 2)}" y="${r1(y - h / 2)}" width="${r1(w)}" height="${r1(h)}" rx="${kind === 'start' || kind === 'end' ? r1(h / 2) : 3}"/>`;
	const lh = 14, y0 = y + 4 - ((n.lines.length - 1) * lh) / 2, label = n.lines.join(' ');
	return shape.replace(/^<(\w+) /, `<$1${tip(label, label, null, {})} `) + `<text x="${r1(x)}" y="${r1(y0)}" class="l" text-anchor="middle">${n.lines.map((l, i) => `<tspan x="${r1(x)}" dy="${i ? lh : 0}">${esc(l)}</tspan>`).join('')}</text>`;
}

// ---------------------------------------------------------------------------------
// The 30 types. Each: job (the sentence it answers), tags, shape (data), render.
// render(spec, ctx) returns { w, h, body } in its own coordinates; the title goes above.
// ---------------------------------------------------------------------------------
const TYPES = {};
const def = (name, job, tags, shape, render) => (TYPES[name] = { name, job, tags, shape, render });

def('pie', 'Parts of one whole, few slices (max 5).', ['parts'], '{items:[{label,value}]}', (spec) => {
	const W = spec.width || 560, H = spec.height || 320, cx = W / 2, cy = H / 2, r = Math.min(H / 2 - 22, W / 2 - 150);
	const total = sum(spec.items.map((i) => i.value));
	let a = -Math.PI / 2, s = '';
	for (const it of spec.items) {
		const a1 = a + (it.value / total) * TAU, m = (a + a1) / 2;
		s += `<path class="${k(spec, it.label, 'f')}"${tip(it.label, it.label, `${fmt(it.value, spec)} (${fmt((it.value / total) * 100, { ...spec, prefix: '', unit: '%' })})`, spec)} ${wedgeAt(cx, cy, 0, r, a, a1)}/>`;
		s += rimLabel(cx, cy, r + 12, m, `${it.label} ${fmt((it.value / total) * 100, { ...spec, prefix: '', unit: '%' })}`, isHi(spec, it.label) ? 'l b' : 'l m', 18);
		a = a1;
	}
	return { w: W, h: H, body: s };
});

def('venn', 'Overlap between two or three sets.', ['relationship'], '{sets:[{label,note?}] (2-3), overlap?:"what they share"}', (spec) => {
	const sets = spec.sets, n = sets.length;
	if (n < 2 || n > 3) throw new Error('venn takes 2 or 3 sets');
	const W = spec.width || 560, H = spec.height || (n === 2 ? 300 : 380), cx = W / 2, cy = n === 2 ? H / 2 : H / 2 + 14;
	const r = n === 2 ? Math.min(120, H / 2 - 16) : Math.min(108, H / 3.1), d = r * (n === 2 ? 0.62 : 0.66);
	const ang = n === 2 ? [Math.PI, 0] : [(-150 * Math.PI) / 180, (-30 * Math.PI) / 180, Math.PI / 2];
	let s = '';
	sets.forEach((st, i) => { const [x, y] = pt(cx, cy, d, ang[i]); s += `<circle class="${k(spec, st.label, 'f')}"${tip(st.label, st.label, st.note, spec)} cx="${x}" cy="${y}" r="${r1(r)}"/>`; });
	sets.forEach((st, i) => {
		const [x, y] = pt(cx, cy, d + r * 0.5, ang[i]);
		s += T(x, y + (st.note ? -4 : 4), st.label, 'l b', 'middle', { max: 14, valign: 'bottom' });
		if (st.note) s += T(x, y + 12, st.note, 's', 'middle', { max: 16 });
	});
	if (spec.overlap) s += T(cx, cy + 4, spec.overlap, 'l b', 'middle', { max: n === 2 ? 9 : 10, valign: 'mid' });
	return { w: W, h: H, body: s };
});

def('concentric', 'Nested layers building out from a core (market size, scope rings).', ['structure'], '{layers:[{label,note?}] inner first}', (spec) => {
	const L = spec.layers, n = L.length, W = spec.width || 600, H = spec.height || 340, R = H / 2 - 12, cx = R + 16, cy = H / 2;
	let s = '';
	for (let i = n - 1; i >= 0; i--) s += `<circle class="${k(spec, L[i].label, 'f')}"${tip(L[i].label, L[i].label, L[i].note, spec)} cx="${cx}" cy="${cy}" r="${r1((R * (i + 1)) / n)}"/>`;
	L.forEach((ly, i) => {
		const rin = (R * i) / n, rout = (R * (i + 1)) / n, m = i ? (rin + rout) / 2 : rout * 0.35;
		const off = i === 0 ? 0 : (i % 2 ? -1 : 1) * m * 0.72;
		const y = cy + off, x = cx + Math.sqrt(Math.max(0, m * m - off * off));
		const lx = cx + R + 28;
		s += `<line class="e" x1="${r1(x)}" y1="${r1(y)}" x2="${r1(lx - 6)}" y2="${r1(y)}"/><circle class="kF" cx="${r1(x)}" cy="${r1(y)}" r="2.5"/>`;
		s += T(lx, y + (ly.note ? -2 : 4), ly.label, isHi(spec, ly.label) ? 'l b' : 'l', 'start');
		if (ly.note) s += T(lx, y + 13, ly.note, 's', 'start', { max: Math.floor((W - lx) / 6.4) });
	});
	return { w: W, h: H, body: s };
});

def('circular', 'A cycle or loop of stages with no clear start or end.', ['flow'], '{steps:[{label}|string]}', (spec, ctx) => {
	const st = spec.steps.map((x) => (typeof x === 'string' ? { label: x } : x)), n = st.length;
	const W = spec.width || 560, H = spec.height || 360, cx = W / 2, cy = H / 2, R = H / 2 - 44, gap = Math.min(0.24, Math.PI / n / 2);
	let s = '';
	st.forEach((x, i) => {
		const a = -Math.PI / 2 + (TAU * i) / n, b = a + TAU / n;
		s += `<path class="e" marker-end="url(#${ctx.uid}-a)" d="${arc(cx, cy, R, a + gap, b - gap)}"/>`;
	});
	st.forEach((x, i) => {
		const a = -Math.PI / 2 + (TAU * i) / n, [px, py] = pt(cx, cy, R, a);
		s += `<circle class="${k(spec, x.label, 'F')}"${tip(x.label, `${i + 1}. ${x.label}`, null, spec)} cx="${px}" cy="${py}" r="7"/>`;
		s += rimLabel(cx, cy, R + 16, a, x.label, isHi(spec, x.label) ? 'l b' : 'l', 16);
	});
	if (spec.center) s += T(cx, cy + 4, spec.center, 'l m', 'middle', { max: 14, valign: 'mid' });
	return { w: W, h: H, body: s };
});

def('bubble', 'Three measures at once: x, y and size.', ['relationship', 'compare'], '{points:[{label,x,y,size}], x?:"axis title", y?:"axis title"}', (spec) => {
	const P = spec.points, W = spec.width || 620, H = spec.height || 380;
	const c = cartesian(spec, { W, H, R: 90, zero: false, ymin: Math.min(...P.map((p) => p.y)), ymax: Math.max(...P.map((p) => p.y)), xmin: Math.min(...P.map((p) => p.x)), xmax: Math.max(...P.map((p) => p.x)) });
	const mx = Math.max(...P.map((p) => p.size));
	let s = c.s;
	for (const p of [...P].sort((a, b) => b.size - a.size)) {
		const rr = 4 + 26 * Math.sqrt(p.size / mx), x = c.sx(p.x), y = c.sy(p.y);
		s += `<circle class="${k(spec, p.label, 'f')}"${tip(p.label, p.label, `${spec.x || 'x'} ${fmt(p.x, spec)}, ${spec.y || 'y'} ${fmt(p.y, spec)}, size ${fmt(p.size, spec)}`, spec)} cx="${r1(x)}" cy="${r1(y)}" r="${r1(rr)}"/>`;
		s += T(x + rr + 4, y + 4, p.label, isHi(spec, p.label) ? 'l b' : 'l m');
	}
	return { w: W, h: H, body: s };
});

def('bubble-race', 'Ranked values changing and overtaking over time (static: from first to last period).', ['time', 'compare'], '{periods:[first,..,last], series:[{label,values:[..]}]}', (spec) => {
	const S = [...spec.series].sort((a, b) => b.values.at(-1) - a.values.at(-1));
	const first = [...spec.series].sort((a, b) => b.values[0] - a.values[0]).map((x) => x.label);
	const W = spec.width || 620, L = 130, R = 70, rowH = 34, H = S.length * rowH + 40;
	const all = S.flatMap((x) => [x.values[0], x.values.at(-1)]);
	const sx = lin(0, Math.max(...all), L, W - R);
	let s = T(L, 12, `${spec.periods[0]}`, 's', 'start') + T(W - R, 12, `${spec.periods.at(-1)}`, 's', 'end');
	const mx = Math.max(...all);
	S.forEach((x, i) => {
		const y = 34 + i * rowH, a = sx(x.values[0]), b = sx(x.values.at(-1)), c = k(spec, x.label);
		const moved = first.indexOf(x.label) - i;
		s += `<line class="gr" x1="${L}" x2="${W - R}" y1="${y}" y2="${y}"/>`;
		s += `<line class="${c}" x1="${r1(a)}" x2="${r1(b)}" y1="${y}" y2="${y}"/>`;
		s += `<circle class="${c}" cx="${r1(a)}" cy="${y}" r="${r1(3 + 7 * Math.sqrt(x.values[0] / mx))}"/>`;
		s += `<circle class="${c}F"${tip(x.label, x.label, `${fmt(x.values[0], spec)} → ${fmt(x.values.at(-1), spec)}`, spec)} cx="${r1(b)}" cy="${y}" r="${r1(3 + 9 * Math.sqrt(x.values.at(-1) / mx))}"/>`;
		s += T(L - 12, y + 4, x.label, isHi(spec, x.label) ? 'l b' : 'l', 'end');
		s += T(W - R + 14, y + 4, moved > 0 ? `+${moved}` : moved < 0 ? `${moved}` : '=', moved > 0 ? 's b' : 's', 'start');
	});
	return { w: W, h: H, body: s };
});

function seriesChart(spec, stacked) {
	const X = spec.x_labels || spec.labels, S = spec.series, W = spec.width || 640, H = spec.height || 340;
	const n = X.length;
	const cum = stacked ? S.map((_, si) => X.map((__, i) => sum(S.slice(0, si + 1).map((x) => x.values[i])))) : S.map((x) => x.values);
	const ymax = Math.max(...cum.flat()), ymin = Math.min(0, ...cum.flat());
	const right = Math.min(150, 20 + Math.max(...S.map((x) => tw(x.label, 12))));
	const c = cartesian({ ...spec, x: undefined }, { W, H, R: right, ymin, ymax, xcats: X });
	let s = c.s;
	const ordered = S.map((x, i) => ({ x, i })).sort((a, b) => isHi(spec, a.x.label) - isHi(spec, b.x.label));
	const labels = [];
	for (const { x, i } of stacked ? S.map((x, i) => ({ x, i })).reverse() : ordered) {
		const top = cum[i].map((v, j) => `${r1(c.sx(j))} ${r1(c.sy(v))}`);
		const hi = isHi(spec, x.label);
		if (stacked) {
			const base = i ? cum[i - 1] : X.map(() => 0);
			const bot = base.map((v, j) => `${r1(c.sx(j))} ${r1(c.sy(v))}`).reverse();
			s += `<path class="${hi ? 'kf' : 'gf'}"${tip(x.label, x.label, x.values.at(-1), spec)} style="fill-opacity:${hi ? 0.12 + 0.1 * (S.length - i) : 0.1}" d="M${top.join('L')}L${bot.join('L')}Z"/>`;
			labels.push({ y: c.sy((cum[i][n - 1] + (i ? cum[i - 1][n - 1] : 0)) / 2), x, hi });
		} else {
			s += `<path class="${hi ? 'k' : 'g'} line" pathLength="1"${tip(x.label, x.label, null, spec)} d="M${top.join('L')}"/>`;
			if (n <= 24) s += x.values.map((v, j) => `<circle class="${hi ? 'kF' : 'gF'} pin"${tip(x.label, `${x.label}, ${X[j]}`, v, spec)} cx="${r1(c.sx(j))}" cy="${r1(c.sy(v))}" r="${hi ? 3 : 2.5}"/>`).join('');
			labels.push({ y: c.sy(x.values[n - 1]), x, hi });
		}
	}
	labels.sort((a, b) => a.y - b.y);
	for (let i = 1; i < labels.length; i++) if (labels[i].y - labels[i - 1].y < 15) labels[i].y = labels[i - 1].y + 15;
	for (const l of labels) s += T(W - right + 8, l.y + 4, `${l.x.label}`, l.hi ? 'l b' : 'l m');
	return { w: W, h: H, body: s };
}
def('line', 'A trend over time.', ['time'], '{labels:[x..], series:[{label,values:[..]}]}', (spec) => seriesChart(spec, false));
def('area', 'A trend plus volume; stacked parts that add up over time.', ['time', 'parts'], '{labels:[x..], series:[{label,values:[..]}] bottom first}', (spec) => seriesChart(spec, true));

def('scatter', 'Correlation and clusters; with quadrants it is a 2x2 positioning map.', ['relationship'], '{points:[{x,y,label?}], x?, y?, trend?:true, quadrants?:{x,y,labels:[TL,TR,BL,BR]}}', (spec) => {
	const P = spec.points, W = spec.width || 600, H = spec.height || 380, Q = spec.quadrants;
	const xs = P.map((p) => p.x), ys = P.map((p) => p.y);
	const c = cartesian(spec, { W, H, R: 80, zero: false, ymin: Math.min(...ys), ymax: Math.max(...ys), xmin: Math.min(...xs), xmax: Math.max(...xs) });
	let s = c.s;
	if (Q) {
		const qx = c.sx(Q.x), qy = c.sy(Q.y), x0 = c.L, x1 = W - c.R, y0 = c.Tp, y1 = H - c.B;
		s += `<line class="ax" x1="${r1(qx)}" x2="${r1(qx)}" y1="${y0}" y2="${y1}"/><line class="ax" x1="${x0}" x2="${x1}" y1="${r1(qy)}" y2="${r1(qy)}"/>`;
		const [tl, tr, bl, br] = Q.labels || [];
		if (tl) s += T(x0 + 8, y0 + 16, tl, 's b', 'start'); if (tr) s += T(x1 - 8, y0 + 16, tr, 's b', 'end');
		if (bl) s += T(x0 + 8, y1 - 8, bl, 's b', 'start'); if (br) s += T(x1 - 8, y1 - 8, br, 's b', 'end');
	}
	if (spec.trend) {
		const n = P.length, mx = sum(xs) / n, my = sum(ys) / n;
		const b = sum(P.map((p) => (p.x - mx) * (p.y - my))) / (sum(P.map((p) => (p.x - mx) ** 2)) || 1), a = my - b * mx;
		const xa = Math.min(...xs), xb = Math.max(...xs);
		s += `<line class="k dash" x1="${r1(c.sx(xa))}" x2="${r1(c.sx(xb))}" y1="${r1(c.sy(a + b * xa))}" y2="${r1(c.sy(a + b * xb))}"/>`;
	}
	for (const p of P) {
		const x = c.sx(p.x), y = c.sy(p.y), hi = p.label ? isHi(spec, p.label) : !hiSet(spec);
		s += `<circle class="${hi ? 'kF' : 'gF'}"${tip(p.label ?? `${p.x},${p.y}`, p.label ?? '', `${spec.x || 'x'} ${fmt(p.x, spec)}, ${spec.y || 'y'} ${fmt(p.y, spec)}`, spec)} cx="${r1(x)}" cy="${r1(y)}" r="4.5"/>`;
		if (p.label) s += T(x + 8, y + 4, p.label, hi ? 'l b' : 'l m');
	}
	return { w: W, h: H, body: s };
});

def('sunburst', 'A hierarchy shown as rings: share at every level.', ['parts', 'structure'], '{root:{label, children:[{label, value} | {label, children}]}}', (spec) => {
	const W = spec.width || 520, H = spec.height || 420, cx = W / 2, cy = H / 2, R = Math.min(W, H) / 2 - 10;
	const val = (n) => (n.children?.length ? (n.v = sum(n.children.map(val))) : (n.v = n.value || 0));
	val(spec.root);
	const depth = (n) => 1 + Math.max(0, ...(n.children || []).map(depth));
	const D = depth(spec.root) - 1, core = R * 0.28, ring = (R - core) / D;
	let s = `<circle class="kf" cx="${cx}" cy="${cy}" r="${r1(core)}"/>` + T(cx, cy + 4, spec.root.label, 'l b', 'middle', { max: 12, valign: 'mid' });
	const walk = (n, d, a0, a1, top) => {
		let a = a0;
		for (const ch of n.children || []) {
			const b = a + ((a1 - a0) * ch.v) / n.v, r0 = core + (d - 1) * ring, rr = r0 + ring - 1.5, t = top || ch.label;
			s += `<path class="${k(spec, t, 'f')}"${tip(t, ch.label, ch.v, spec)} style="fill-opacity:${r1(0.34 - d * 0.07)}" ${wedgeAt(cx, cy, r0 + 1.5, rr, a + 0.004, b - 0.004)}/>`;
			const mid = (a + b) / 2, rm = (r0 + rr) / 2;
			if ((b - a) * rm > tw(ch.label, 11) + 8 && ring > 18) { const [x, y] = pt(cx, cy, rm, mid); s += T(x, y + 4, ch.label, d === 1 ? 's b' : 's', 'middle'); }
			walk(ch, d + 1, a, b, t);
			a = b;
		}
	};
	walk(spec.root, 1, -Math.PI / 2, Math.PI * 1.5, null);
	return { w: W, h: H, body: s };
});

def('fan', 'A forecast whose uncertainty widens with time.', ['time'], '{labels:[x..], actual:[..], forecast:[{mid,low,high}]}', (spec) => {
	const A = spec.actual, F = spec.forecast, X = spec.labels, W = spec.width || 640, H = spec.height || 340;
	const all = [...A, ...F.flatMap((f) => [f.low, f.high])];
	const c = cartesian(spec, { W, H, R: 80, ymin: Math.min(...all), ymax: Math.max(...all), xcats: X });
	const m = A.length - 1, last = A[m];
	const up = [[m, last], ...F.map((f, i) => [m + 1 + i, f.high])], lo = [[m, last], ...F.map((f, i) => [m + 1 + i, f.low])];
	const P = (a) => a.map(([i, v]) => `${r1(c.sx(i))} ${r1(c.sy(v))}`);
	let s = c.s + `<path class="kf" style="fill-opacity:.14;stroke:none" d="M${P(up).join('L')}L${P(lo).reverse().join('L')}Z"/>`;
	s += `<path class="k line" pathLength="1"${tip('actual', 'actual', A.at(-1), spec)} d="M${P(A.map((v, i) => [i, v])).join('L')}"/>`;
	s += `<path class="k line dash"${tip('forecast', 'forecast', `${fmt(F.at(-1).low, spec)} – ${fmt(F.at(-1).high, spec)}`, spec)} d="M${P([[m, last], ...F.map((f, i) => [m + 1 + i, f.mid])]).join('L')}"/>`;
	s += `<line class="gr" x1="${r1(c.sx(m))}" x2="${r1(c.sx(m))}" y1="${c.Tp}" y2="${H - c.B}"/>`;
	const fe = F.at(-1), xe = c.sx(X.length - 1) + 8;
	s += T(xe, c.sy(fe.high) + 4, fmt(fe.high, spec), 's', 'start') + T(xe, c.sy(fe.mid) + 4, fmt(fe.mid, spec), 'l b', 'start') + T(xe, c.sy(fe.low) + 4, fmt(fe.low, spec), 's', 'start');
	return { w: W, h: H, body: s };
});

def('windrose', 'Frequency or size by direction or by sector around a circle.', ['compare'], '{directions:[{label,value}]}', (spec) => {
	const D = spec.directions, n = D.length, W = spec.width || 480, H = spec.height || 400, cx = W / 2, cy = H / 2, R = Math.min(W, H) / 2 - 36;
	const mx = Math.max(...D.map((d) => d.value)), half = Math.PI / n;
	let s = [0.25, 0.5, 0.75, 1].map((f) => `<circle class="gr" cx="${cx}" cy="${cy}" r="${r1(R * f)}"/>`).join('');
	D.forEach((d, i) => {
		const a = -Math.PI / 2 + (TAU * i) / n;
		s += `<path class="${k(spec, d.label, 'f')}"${tip(d.label, d.label, d.value, spec)} ${wedgeAt(cx, cy, 0, (R * d.value) / mx, a - half * 0.82, a + half * 0.82)}/>`;
		s += rimLabel(cx, cy, R + 12, a, d.label, isHi(spec, d.label) ? 'l b' : 'l', 12);
	});
	return { w: W, h: H, body: s };
});

def('bar', 'Values across categories: which is biggest, by how much.', ['compare'], '{items:[{label,value}], horizontal?:bool}', (spec) => {
	const I = spec.items, W = spec.width || 620;
	const horiz = spec.horizontal ?? (I.length > 7 || I.some((i) => String(i.label).length > 10));
	const mx = Math.max(0, ...I.map((i) => i.value));
	let s = '';
	if (horiz) {
		const L = Math.min(220, 16 + Math.max(...I.map((i) => tw(i.label, 12)))), rowH = 30, H = I.length * rowH + 8, sx = lin(0, mx, L, W - 70);
		I.forEach((it, j) => {
			const y = 4 + j * rowH, hi = isHi(spec, it.label);
			s += `<rect class="${hi ? 'kF' : 'gF'} bar hbar"${tip(it.label, it.label, it.value, spec)} x="${L}" y="${y + 5}" width="${r1(Math.max(1, sx(it.value) - L))}" height="${rowH - 10}" rx="2"/>`;
			s += T(L - 10, y + rowH / 2 + 4, it.label, hi ? 'l b' : 'l', 'end') + T(sx(it.value) + 8, y + rowH / 2 + 4, fmt(it.value, spec), hi ? 'l b' : 'l m', 'start');
		});
		return { w: W, h: H, body: s };
	}
	const H = spec.height || 320, B = 40, Tp = 22, slot = (W - 16) / I.length, bw = Math.min(56, slot * 0.6), sy = lin(0, mx, H - B, Tp);
	s += `<line class="ax" x1="8" x2="${W - 8}" y1="${H - B}" y2="${H - B}"/>`;
	I.forEach((it, j) => {
		const x = 8 + slot * j + slot / 2, hi = isHi(spec, it.label);
		s += `<rect class="${hi ? 'kF' : 'gF'} bar"${tip(it.label, it.label, it.value, spec)} x="${r1(x - bw / 2)}" y="${r1(sy(it.value))}" width="${r1(bw)}" height="${r1(H - B - sy(it.value))}" rx="2"/>`;
		s += T(x, sy(it.value) - 7, fmt(it.value, spec), hi ? 'l b' : 'l m', 'middle') + T(x, H - B + 17, it.label, hi ? 's b' : 's', 'middle', { max: Math.floor(slot / 6.2) });
	});
	return { w: W, h: H, body: s };
});

def('tape', 'Ratios and part-to-part comparisons on one shared scale.', ['compare', 'parts'], '{tapes:[{label, parts:[{label,value}]}]}', (spec) => {
	const Tp = spec.tapes, W = spec.width || 620, L = Math.min(180, 18 + Math.max(...Tp.map((t) => tw(t.label, 12)))), R = 64, rowH = 54;
	const mx = Math.max(...Tp.map((t) => sum(t.parts.map((p) => p.value)))), sx = lin(0, mx, 0, W - L - R);
	let s = '';
	Tp.forEach((t, j) => {
		const y = 6 + j * rowH;
		let x = L;
		for (const p of t.parts) {
			const w = sx(p.value), hi = isHi(spec, p.label) && isHi(spec, t.label) || (hiSet(spec) && (hiSet(spec).has(p.label) || hiSet(spec).has(t.label)));
			s += `<rect class="${hi ? 'kf' : 'gf'}"${tip(p.label, `${t.label}, ${p.label}`, p.value, spec)} x="${r1(x)}" y="${y}" width="${r1(w)}" height="32"/>`;
			const txt = tw(`${p.label} ${fmt(p.value, spec)}`, 11) < w - 10 ? `${p.label} ${fmt(p.value, spec)}` : tw(fmt(p.value, spec), 11) < w - 6 ? fmt(p.value, spec) : '';
			if (txt) s += T(x + w / 2, y + 20, txt, 's', 'middle');
			x += w;
		}
		s += T(L - 10, y + 20, t.label, 'l', 'end') + T(x + 8, y + 20, fmt(sum(t.parts.map((p) => p.value)), spec), 'l b', 'start');
	});
	return { w: W, h: Tp.length * rowH - 10, body: s };
});

def('gantt', 'Tasks on a timeline with their duration and dependencies.', ['time', 'flow'], '{tasks:[{label,start,end,after?:"label",milestone?}]} (numbers or ISO dates)', (spec, ctx) => {
	const tasks = spec.tasks, isDate = tasks.some((t) => typeof t.start === 'string');
	const v = (x) => (isDate ? Date.parse(x) : Number(x));
	const W = spec.width || 660, L = Math.min(200, 18 + Math.max(...tasks.map((t) => tw(t.label, 12)))), R = 20, rowH = 28, top = 24;
	const lo = Math.min(...tasks.map((t) => v(t.start))), hi = Math.max(...tasks.map((t) => v(t.end ?? t.start)));
	const sx = lin(lo, hi, L, W - R), H = top + tasks.length * rowH + 4;
	const df = new Intl.DateTimeFormat(spec.lang || 'nl', { day: 'numeric', month: 'short' });
	let s = '';
	for (let i = 0; i <= 4; i++) {
		const t = lo + ((hi - lo) * i) / 4, x = sx(t);
		s += `<line class="gr" x1="${r1(x)}" x2="${r1(x)}" y1="${top - 6}" y2="${H}"/>` + T(x, 12, isDate ? df.format(new Date(t)) : fmt(t, spec), 's', i === 0 ? 'start' : i === 4 ? 'end' : 'middle');
	}
	const at = new Map();
	tasks.forEach((t, j) => {
		const y = top + j * rowH, x0 = sx(v(t.start)), x1 = sx(v(t.end ?? t.start)), hiT = isHi(spec, t.label);
		at.set(t.label, { x1, y: y + rowH / 2 });
		const tt = tip(t.label, t.label, t.end && t.end !== t.start ? `${t.start} – ${t.end}` : t.start, {});
		if (t.milestone || x1 - x0 < 1) s += `<path class="${hiT ? 'kF' : 'gF'}"${tt} d="M${r1(x0)} ${y + 6}L${r1(x0 + 8)} ${y + rowH / 2}L${r1(x0)} ${y + rowH - 6}L${r1(x0 - 8)} ${y + rowH / 2}Z"/>`;
		else s += `<rect class="${hiT ? 'kF' : 'gF'} bar hbar"${tt} x="${r1(x0)}" y="${y + 7}" width="${r1(x1 - x0)}" height="${rowH - 14}" rx="2"/>`;
		s += T(L - 10, y + rowH / 2 + 4, t.label, hiT ? 'l b' : 'l', 'end');
		if (t.after && at.has(t.after)) { const p = at.get(t.after); s += `<path class="e" marker-end="url(#${ctx.uid}-a)" d="M${r1(p.x1)} ${r1(p.y)}H${r1(Math.max(p.x1 + 6, x0 - 10))}V${r1(y + rowH / 2)}H${r1(x0 - 2)}"/>`; }
	});
	return { w: W, h: H, body: s };
});

def('treemap', 'Proportions inside a whole, many items: what is big, what is small.', ['parts', 'structure'], '{items:[{label,value}]}', (spec) => {
	const W = spec.width || 620, H = spec.height || 360;
	const items = [...spec.items].sort((a, b) => b.value - a.value), total = sum(items.map((i) => i.value));
	const rects = [];
	// Squarify: lay rows along the short side while the worst aspect ratio improves.
	let x = 0, y = 0, w = W, h = H, rest = items.map((i) => ({ ...i, a: (i.value / total) * W * H }));
	const worst = (row, side) => { const s = sum(row.map((r) => r.a)); return Math.max(...row.map((r) => Math.max((side * side * r.a) / (s * s), (s * s) / (side * side * r.a)))); };
	while (rest.length) {
		const side = Math.min(w, h);
		let row = [rest[0]], i = 1;
		while (i < rest.length && worst([...row, rest[i]], side) <= worst(row, side)) row.push(rest[i++]);
		rest = rest.slice(i);
		const s = sum(row.map((r) => r.a)), thick = s / side;
		let o = 0;
		for (const r of row) {
			const len = r.a / thick;
			rects.push(w >= h ? { ...r, x, y: y + o, w: thick, h: len } : { ...r, x: x + o, y, w: len, h: thick });
			o += len;
		}
		if (w >= h) { x += thick; w -= thick; } else { y += thick; h -= thick; }
	}
	let s = '';
	for (const r of rects) {
		const hi = isHi(spec, r.label);
		s += `<rect class="${hi ? 'kf' : 'gf'}"${tip(r.label, r.label, r.value, spec)} style="fill-opacity:${hi ? 0.1 + 0.25 * (r.value / items[0].value) : 0.08}" x="${r1(r.x + 1.5)}" y="${r1(r.y + 1.5)}" width="${r1(Math.max(0, r.w - 3))}" height="${r1(Math.max(0, r.h - 3))}"/>`;
		if (r.w > tw(r.label, 12) + 14 && r.h > 34) s += T(r.x + 9, r.y + 20, r.label, hi ? 'l b' : 'l') + T(r.x + 9, r.y + 35, fmt(r.value, spec), 's');
		else if (r.w > 30 && r.h > 18) s += T(r.x + 6, r.y + 15, fmt(r.value, spec), 's');
	}
	return { w: W, h: H, body: s };
});

def('grid', 'Items mapped across two dimensions: a comparison matrix (options x criteria).', ['compare', 'structure'], '{rows:[..], cols:[..], cells:[[true|false|"text"|number, ..], ..]}', (spec) => {
	const { rows, cols, cells } = spec, W = spec.width || 640;
	const L = Math.min(220, 20 + Math.max(...rows.map((r) => tw(r, 12)))), cw = (W - L) / cols.length;
	const headLines = Math.max(...cols.map((c) => wrap(c, Math.floor(cw / 6.6)).length)), top = headLines * 14 + 12, rowH = 34, H = top + rows.length * rowH;
	const hs = hiSet(spec);
	let s = '';
	cols.forEach((c, j) => {
		const x = L + cw * j;
		if (hs?.has(c)) s += `<rect class="kf" style="stroke:none" x="${r1(x + 2)}" y="0" width="${r1(cw - 4)}" height="${H}" rx="3"/>`;
		s += `<rect class="hit"${tip(c, c, null, spec)} x="${r1(x)}" y="0" width="${r1(cw)}" height="${top}"/>` + T(x + cw / 2, top - 10, c, hs?.has(c) ? 's b' : 's', 'middle', { max: Math.floor(cw / 6.6), valign: 'bottom' });
	});
	rows.forEach((r, i) => {
		const y = top + i * rowH;
		if (hs?.has(r)) s += `<rect class="kf" style="stroke:none" x="0" y="${y + 2}" width="${W}" height="${rowH - 4}" rx="3"/>`;
		s += `<line class="gr" x1="0" x2="${W}" y1="${y}" y2="${y}"/><rect class="hit"${tip(r, r, null, spec)} x="0" y="${y}" width="${r1(L)}" height="${rowH}"/>` + T(8, y + rowH / 2 + 4, r, hs?.has(r) ? 'l b' : 'l');
		cols.forEach((_, j) => {
			const v = cells[i]?.[j], cx = L + cw * j + cw / 2, cy = y + rowH / 2;
			if (v === true) s += `<circle class="kF" cx="${r1(cx)}" cy="${cy}" r="5.5"/>`;
			else if (v === false) s += `<line class="g" x1="${r1(cx - 5)}" x2="${r1(cx + 5)}" y1="${cy}" y2="${cy}"/>`;
			else if (v != null && v !== '') s += T(cx, cy + 4, typeof v === 'number' ? fmt(v, spec) : v, 'l', 'middle');
		});
	});
	return { w: W, h: H, body: s };
});

def('periodic-table', 'A catalogue of categorised items, each a tile.', ['structure'], '{items:[{symbol,label,group?}], columns?:8}', (spec) => {
	const I = spec.items, C = spec.columns || Math.min(8, I.length), size = 66, gap = 6;
	const groups = [...new Set(I.map((i) => i.group).filter(Boolean))];
	const rows = Math.ceil(I.length / C), W = C * (size + gap) - gap, legendY = rows * (size + gap) + 10;
	let s = '';
	I.forEach((it, j) => {
		const x = (j % C) * (size + gap), y = Math.floor(j / C) * (size + gap), gi = groups.indexOf(it.group);
		const hi = hiSet(spec) ? hiSet(spec).has(it.group) || hiSet(spec).has(it.symbol) : true;
		const op = hiSet(spec) ? 0.22 : 0.06 + (0.3 * Math.max(0, gi)) / Math.max(1, groups.length - 1);
		s += `<rect class="${hi ? 'kf' : 'gf'}"${tip(it.group ?? it.symbol, it.label, it.group, spec)} style="fill-opacity:${r1(hi ? op : 0.05)}" x="${x}" y="${y}" width="${size}" height="${size}" rx="3"/>`;
		s += T(x + 6, y + 13, String(j + 1), 'xs m') + T(x + size / 2, y + 36, it.symbol, 'sym', 'middle') + T(x + size / 2, y + 53, it.label, 'xs', 'middle', { max: 11 });
	});
	let lx = 0;
	groups.forEach((g, gi) => {
		const hi = hiSet(spec) ? hiSet(spec).has(g) : true, op = hiSet(spec) ? 0.22 : 0.06 + (0.3 * gi) / Math.max(1, groups.length - 1);
		s += `<rect class="${hi ? 'kf' : 'gf'}" style="fill-opacity:${r1(hi ? op : 0.05)}" x="${lx}" y="${legendY}" width="12" height="12" rx="2"/>` + T(lx + 18, legendY + 10, g, 's');
		lx += 32 + tw(g, 11.5);
	});
	return { w: Math.max(W, lx), h: legendY + (groups.length ? 18 : 0), body: s };
});

def('arc', 'Connections between items laid out on one line.', ['relationship'], '{nodes:[..], links:[{from,to,value?}]}', (spec) => {
	const N = spec.nodes, W = spec.width || 640, step = (W - 60) / Math.max(1, N.length - 1);
	const X = new Map(N.map((n, i) => [n, 30 + i * step]));
	const span = Math.max(...spec.links.map((l) => Math.abs(X.get(l.to) - X.get(l.from)))), base = span / 2 + 16, H = base + 40;
	const mv = Math.max(1, ...spec.links.map((l) => l.value || 1)), hs = hiSet(spec);
	let s = `<line class="ax" x1="20" x2="${W - 20}" y1="${r1(base)}" y2="${r1(base)}"/>`;
	for (const l of spec.links) {
		const a = X.get(l.from), b = X.get(l.to);
		if (a == null || b == null) throw new Error(`arc link ${l.from} -> ${l.to}: unknown node`);
		const rr = Math.abs(b - a) / 2, hi = !hs || hs.has(l.from) || hs.has(l.to);
		s += `<path class="${hi ? 'k' : 'g'}" style="stroke-width:${r1(1 + (3 * (l.value || 1)) / mv)};stroke-opacity:${hi ? 0.9 : 0.45}" d="M${r1(Math.min(a, b))} ${r1(base)}A${r1(rr)} ${r1(rr)} 0 0 1 ${r1(Math.max(a, b))} ${r1(base)}"/>`;
	}
	N.forEach((n) => { s += `<circle class="${k(spec, n, 'F')}"${tip(n, n, `${spec.links.filter((l) => l.from === n || l.to === n).length} links`, spec)} cx="${r1(X.get(n))}" cy="${r1(base)}" r="5"/>` + T(X.get(n), base + 22, n, isHi(spec, n) && hs ? 'l b' : 'l', 'middle', { max: Math.floor(step / 6.5) }); });
	return { w: W, h: H + 14, body: s };
});

def('sankey', 'Volume that moves, splits or gets lost between stages.', ['flow', 'parts'], '{links:[{from,to,value}]}', (spec) => {
	const Lk = spec.links, names = [...new Set(Lk.flatMap((l) => [l.from, l.to]))];
	const rank = new Map(names.map((n) => [n, 0]));
	for (let i = 0; i < names.length; i++) for (const l of Lk) rank.set(l.to, Math.max(rank.get(l.to), rank.get(l.from) + 1));
	const C = Math.max(...rank.values()) + 1, W = spec.width || 680, H = spec.height || 340, nw = 10, pad = 14, ML = 120, MR = 120;
	const valOf = (n) => Math.max(sum(Lk.filter((l) => l.to === n).map((l) => l.value)), sum(Lk.filter((l) => l.from === n).map((l) => l.value)));
	const cols = Array.from({ length: C }, (_, c) => names.filter((n) => rank.get(n) === c));
	const kk = Math.min(...cols.map((c) => (H - pad * (c.length - 1)) / sum(c.map(valOf))));
	const node = new Map();
	cols.forEach((col, c) => {
		const tot = sum(col.map(valOf)) * kk + pad * (col.length - 1);
		let y = (H - tot) / 2;
		const x = ML + (c * (W - ML - MR - nw)) / Math.max(1, C - 1);
		col.forEach((n) => { const h = valOf(n) * kk; node.set(n, { x, y, h, so: 0, to: 0, c }); y += h + pad; });
	});
	const hs = hiSet(spec);
	let s = '';
	for (const l of Lk) {
		const a = node.get(l.from), b = node.get(l.to), w = l.value * kk, y0 = a.y + a.so, y1 = b.y + b.to;
		a.so += w; b.to += w;
		const x0 = a.x + nw, x1 = b.x, m = (x0 + x1) / 2, hi = !hs || hs.has(l.from) || hs.has(l.to);
		s += `<path class="${hi ? 'kf' : 'gf'}"${tip(l.to, `${l.from} → ${l.to}`, l.value, spec)} style="stroke:none;fill-opacity:${hi ? 0.28 : 0.14}" d="M${r1(x0)} ${r1(y0)}C${r1(m)} ${r1(y0)} ${r1(m)} ${r1(y1)} ${r1(x1)} ${r1(y1)}L${r1(x1)} ${r1(y1 + w)}C${r1(m)} ${r1(y1 + w)} ${r1(m)} ${r1(y0 + w)} ${r1(x0)} ${r1(y0 + w)}Z"/>`;
	}
	for (const [n, v] of node) {
		s += `<rect class="${k(spec, n, 'F')}"${tip(n, n, valOf(n), spec)} x="${r1(v.x)}" y="${r1(v.y)}" width="${nw}" height="${r1(Math.max(1, v.h))}"/>`;
		const left = v.c === 0, tx = left ? v.x - 8 : v.x + nw + 8, ty = v.y + v.h / 2;
		s += T(tx, ty - 1, n, isHi(spec, n) && hs ? 'l b' : 'l', left ? 'end' : 'start') + T(tx, ty + 13, fmt(valOf(n), spec), 's', left ? 'end' : 'start');
	}
	return { w: W, h: H, body: s };
});

def('chord', 'Flows between many entities in both directions.', ['relationship', 'flow'], '{links:[{from,to,value}]}', (spec) => {
	const Lk = spec.links, names = [...new Set(Lk.flatMap((l) => [l.from, l.to]))];
	const W = spec.width || 520, H = spec.height || 460, cx = W / 2, cy = H / 2, R = Math.min(W, H) / 2 - 64, gap = 0.05;
	const tot = new Map(names.map((n) => [n, sum(Lk.filter((l) => l.from === n || l.to === n).map((l) => l.value))]));
	const all = sum([...tot.values()]), per = (TAU - gap * names.length) / all;
	const span = new Map();
	let a = -Math.PI / 2;
	for (const n of names) { span.set(n, { a0: a, cur: a }); a += tot.get(n) * per + gap; }
	const hs = hiSet(spec);
	let s = '';
	for (const l of Lk) {
		const A = span.get(l.from), B = span.get(l.to), s0 = A.cur, s1 = (A.cur += l.value * per), t0 = B.cur, t1 = (B.cur += l.value * per);
		const [p0x, p0y] = pt(cx, cy, R, s0), [p1x, p1y] = pt(cx, cy, R, s1), [q0x, q0y] = pt(cx, cy, R, t0), [q1x, q1y] = pt(cx, cy, R, t1);
		const hi = !hs || hs.has(l.from) || hs.has(l.to);
		s += `<path class="${hi ? 'kf' : 'gf'}"${tip(l.from, `${l.from} → ${l.to}`, l.value, spec)} style="fill-opacity:${hi ? 0.26 : 0.1};stroke-opacity:.5" d="M${p0x} ${p0y}A${R} ${R} 0 0 1 ${p1x} ${p1y}Q${cx} ${cy} ${q0x} ${q0y}A${R} ${R} 0 0 1 ${q1x} ${q1y}Q${cx} ${cy} ${p0x} ${p0y}Z"/>`;
	}
	for (const n of names) {
		const { a0 } = span.get(n), a1 = a0 + tot.get(n) * per;
		s += `<path class="${k(spec, n, 'F')}"${tip(n, n, tot.get(n), spec)} ${wedgeAt(cx, cy, R + 2, R + 12, a0, a1)}/>` + rimLabel(cx, cy, R + 20, (a0 + a1) / 2, n, isHi(spec, n) && hs ? 'l b' : 'l', 14);
	}
	return { w: W, h: H, body: s };
});

def('radar', 'One subject (or two) scored across several attributes.', ['compare'], '{axes:[..], series:[{label,values:[..]}], max?}', (spec) => {
	const A = spec.axes, n = A.length, S = spec.series, W = spec.width || 520, H = spec.height || 420, cx = W / 2, cy = H / 2 + 4, R = Math.min(W, H) / 2 - 56;
	const mx = spec.max ?? Math.max(...S.flatMap((x) => x.values)), ang = (i) => -Math.PI / 2 + (TAU * i) / n;
	let s = [0.25, 0.5, 0.75, 1].map((f) => `<path class="gr" d="M${A.map((_, i) => pt(cx, cy, R * f, ang(i)).join(' ')).join('L')}Z"/>`).join('');
	s += A.map((a, i) => { const [x, y] = pt(cx, cy, R, ang(i)); return `<line class="gr" x1="${cx}" y1="${cy}" x2="${x}" y2="${y}"/>` + rimLabel(cx, cy, R + 12, ang(i), a, 'l', 14); }).join('');
	const order = S.map((x) => x).sort((a, b) => isHi(spec, a.label) - isHi(spec, b.label));
	for (const x of order) {
		const P = x.values.map((v, i) => pt(cx, cy, (R * v) / mx, ang(i))), hi = isHi(spec, x.label);
		s += `<path class="${hi ? 'kf' : 'gf'}" d="M${P.map((p) => p.join(' ')).join('L')}Z"/>` + P.map(([px, py], i) => `<circle class="${hi ? 'kF' : 'gF'} pin"${tip(x.label, `${x.label}, ${A[i]}`, x.values[i], spec)} cx="${px}" cy="${py}" r="3.5"/>`).join('');
		if (S.length > 1) { const i = x.values.indexOf(Math.max(...x.values)), [px, py] = pt(cx, cy, (R * x.values[i]) / mx - 16, ang(i)); s += T(px, py + 4, x.label, hi ? 's b' : 's', 'middle'); }
	}
	return { w: W, h: H, body: s };
});

def('polar-grid', 'Values by angle and distance from a centre (position, reach, risk).', ['compare'], '{items:[{label,value,angle?}], max?}', (spec) => {
	const I = spec.items, W = spec.width || 520, H = spec.height || 440, cx = W / 2, cy = H / 2, R = Math.min(W, H) / 2 - 30;
	const mx = spec.max ?? Math.max(...I.map((i) => i.value));
	let s = [0.25, 0.5, 0.75, 1].map((f) => `<circle class="gr" cx="${cx}" cy="${cy}" r="${r1(R * f)}"/>`).join('');
	for (let i = 0; i < 8; i++) { const [x, y] = pt(cx, cy, R, (TAU * i) / 8); s += `<line class="gr" x1="${cx}" y1="${cy}" x2="${x}" y2="${y}"/>`; }
	I.forEach((it, i) => {
		const a = -Math.PI / 2 + ((it.angle ?? (360 * i) / I.length) * Math.PI) / 180, [x, y] = pt(cx, cy, (R * it.value) / mx, a), hi = isHi(spec, it.label);
		s += `<circle class="${hi ? 'kF' : 'gF'}"${tip(it.label, it.label, it.value, spec)} cx="${x}" cy="${y}" r="5"/>` + T(x + (Math.cos(a) >= 0 ? 9 : -9), y + 4, it.label, hi && hiSet(spec) ? 'l b' : 'l', Math.cos(a) >= 0 ? 'start' : 'end');
	});
	return { w: W, h: H, body: s };
});

def('spiral', 'A long time series wound into turns, so seasons line up.', ['time'], '{values:[..], period?:12, periodLabels?:[..], turnLabels?:[..]}', (spec) => {
	const V = spec.values, p = spec.period || 12, n = V.length, W = spec.width || 480, H = spec.height || 460, cx = W / 2, cy = H / 2, R = Math.min(W, H) / 2 - 36, r0 = R * 0.18;
	const pos = (i) => { const t = i / Math.max(1, n - 1); return pt(cx, cy, r0 + (R - r0) * t, -Math.PI / 2 + (TAU * i) / p); };
	const path = [];
	for (let i = 0; i <= (n - 1) * 6; i++) path.push(pos(i / 6).join(' '));
	let s = `<path class="ax" d="M${path.join('L')}"/>`;
	const mx = Math.max(...V), labels = spec.labels || [];
	V.forEach((v, i) => { const [x, y] = pos(i), hi = labels[i] != null ? isHi(spec, labels[i]) : !hiSet(spec); s += `<circle class="${hi ? 'kF' : 'gF'}"${tip(labels[i] ?? String(i), [spec.turnLabels?.[Math.floor(i / p)], spec.periodLabels?.[i % p]].filter(Boolean).join(' ') || labels[i] || `#${i + 1}`, v, spec)} style="fill-opacity:${hi ? 0.85 : 0.4}" cx="${x}" cy="${y}" r="${r1(1.5 + 7 * Math.sqrt(v / mx))}"/>`; });
	(spec.periodLabels || []).forEach((l, i) => { s += rimLabel(cx, cy, R + 14, -Math.PI / 2 + (TAU * i) / p, l, 's', 8); });
	(spec.turnLabels || []).forEach((l, t) => { const i = t * p; if (i < n) { const [x, y] = pos(i); s += T(x + 6, y - 8, l, 's b', 'start'); } });
	return { w: W, h: H, body: s };
});

def('timeline', 'Events in sequence: what happened when.', ['time'], '{events:[{date,label}]}', (spec) => {
	const E = spec.events, n = E.length, W = spec.width || Math.max(640, n * 120), step = (W - 80) / Math.max(1, n - 1), mid = 96, H = 200;
	let s = `<line class="ax" x1="20" x2="${W - 20}" y1="${mid}" y2="${mid}"/>`;
	E.forEach((e, i) => {
		const x = 40 + i * step, up = i % 2 === 0, hi = isHi(spec, e.label) || isHi(spec, e.date), stem = up ? mid - 30 : mid + 30;
		s += `<line class="e" x1="${r1(x)}" x2="${r1(x)}" y1="${mid}" y2="${stem}"/><circle class="${hi ? 'kF' : 'gF'}"${tip(e.label, e.date, e.label, spec)} cx="${r1(x)}" cy="${mid}" r="5"/>`;
		const max = Math.floor(Math.min(step * 1.8, 200) / 6.6), cls = hi && hiSet(spec) ? 'l b' : 'l';
		// Above the axis the label wraps upward from the stem, so the date sits above its last line.
		if (up) s += T(x, stem - 8, e.label, cls, 'middle', { max, valign: 'bottom' }) + T(x, stem - 12 - wrap(e.label, max).length * 14, e.date, 's b', 'middle');
		else s += T(x, stem + 16, e.date, 's b', 'middle') + T(x, stem + 31, e.label, cls, 'middle', { max });
	});
	return { w: W, h: H, body: s };
});

def('flow', 'A process with steps, branches and decisions.', ['flow'], '{nodes:[{id,label,kind?:start|step|decision|end}], edges:[{from,to,label?}], direction?:right|down}', (spec, ctx) => {
	const dir = spec.direction || 'right';
	const g = layered(spec, spec.nodes, spec.edges, dir, (n) => {
		const b = boxShape(n.label, n.kind === 'decision' ? 12 : 18);
		return n.kind === 'decision' ? { ...b, w: b.w * 1.3 + 10, h: b.h * 1.5 + 8 } : b;
	});
	let s = edgesSvg(g, dir, ctx.uid);
	for (const n of g.nodes) s += nodeShape(n, k(spec, n.label, 'f'), n.kind || 'step');
	return fitGraph(g, s, dir);
});

def('binary-tree', 'Hierarchical two-way splits (each node splits in two).', ['structure'], '{root:{label, children:[left,right]}}', (spec) => {
	const N = tidy(spec.root), maxW = Math.max(...N.map((x) => boxShape(x.n.label, 14).w)), colW = maxW + 14, rowH = 74;
	const D = Math.max(...N.map((x) => x.depth)), leaves = Math.max(...N.map((x) => x.slot)) + 1, W = leaves * colW, H = D * rowH + 40;
	N.forEach((x) => Object.assign(x, boxShape(x.n.label, 14), { x: colW / 2 + x.slot * colW, y: 20 + x.depth * rowH }));
	let s = N.filter((x) => x.parent).map((x) => `<line class="e" x1="${r1(x.parent.x)}" y1="${r1(x.parent.y + x.parent.h / 2)}" x2="${r1(x.x)}" y2="${r1(x.y - x.h / 2)}"/>`).join('');
	for (const x of N) s += nodeShape(x, k(spec, x.n.label, 'f'), 'start');
	return { w: W, h: H, body: s };
});

def('mindmap', 'Ideas radiating from one central theme.', ['structure', 'relationship'], '{center:"..", branches:[{label, children?:[..]}]}', (spec) => {
	const B = spec.branches, n = B.length, W = spec.width || 640, H = spec.height || 440, cx = W / 2, cy = H / 2, R1 = Math.min(150, H / 2 - 90), R2 = R1 + 70;
	let s = '';
	B.forEach((b, i) => {
		const a = -Math.PI / 2 + (TAU * i) / n + (n % 2 ? 0 : Math.PI / n), [bx, by] = pt(cx, cy, R1, a), hi = isHi(spec, b.label);
		const [qx, qy] = pt(cx, cy, R1 * 0.5, a - 0.25);
		s += `<path class="${hi ? 'k' : 'g'}" d="M${cx} ${cy}Q${qx} ${qy} ${bx} ${by}"/>`;
		const ch = b.children || [], spread = Math.min(TAU / n * 0.75, 0.32 * ch.length);
		ch.forEach((c, j) => {
			const ca = a + (ch.length > 1 ? -spread / 2 + (spread * j) / (ch.length - 1) : 0), [x, y] = pt(cx, cy, R2, ca), right = Math.cos(ca) >= -0.05;
			s += `<path class="${hi ? 'k' : 'g'} thin" d="M${bx} ${by}L${x} ${y}"/><circle class="${hi ? 'kF' : 'gF'}" cx="${x}" cy="${y}" r="3"/>` + T(x + (right ? 7 : -7), y + 4, c, 'l', right ? 'start' : 'end', { max: 20, valign: 'mid' });
		});
		const bs = boxShape(b.label, 14);
		s += nodeShape({ ...bs, x: bx, y: by }, hi ? 'kf bgf' : 'gf bgf', 'start');
	});
	const cs = boxShape(spec.center, 14);
	s += nodeShape({ ...cs, w: cs.w + 10, h: cs.h + 8, x: cx, y: cy }, 'kF2', 'start');
	return { w: W, h: H, body: s };
});

def('decision-tree', 'Choices along yes/no paths to an outcome.', ['flow', 'structure'], '{root:{label, children:[{edge:"yes", label, children?}]}}', (spec) => {
	const N = tidy(spec.root), D = Math.max(...N.map((x) => x.depth));
	N.forEach((x) => Object.assign(x, boxShape(x.n.label, 16)));
	const colW = [];
	N.forEach((x) => (colW[x.depth] = Math.max(colW[x.depth] || 0, x.w)));
	const edgeW = Math.max(40, ...N.map((x) => tw(x.n.edge || '', 11) + 30)), rowH = Math.max(48, ...N.map((x) => x.h + 12));
	const colX = [];
	colW.reduce((acc, w, d) => ((colX[d] = acc + w / 2), acc + w + edgeW), 8);
	N.forEach((x) => { x.x = colX[x.depth]; x.y = 10 + x.slot * rowH + rowH / 2; });
	let s = '';
	for (const x of N.filter((q) => q.parent)) {
		const p = x.parent, x0 = p.x + p.w / 2, x1 = x.x - x.w / 2, xm = x0 + 14;
		s += `<path class="e" d="M${r1(x0)} ${r1(p.y)}H${r1(xm)}V${r1(x.y)}H${r1(x1)}"/>`;
		if (x.n.edge) s += T(xm + 6, x.y - 6, x.n.edge, 's', 'start');
	}
	for (const x of N) { const leaf = !x.kids.length; s += nodeShape(x, leaf ? k(spec, x.n.label, 'f') : 'kf', x.depth === 0 ? 'step' : leaf ? 'step' : 'start'); }
	const leaves = Math.max(...N.map((x) => x.slot)) + 1;
	return { w: colX[D] + colW[D] / 2 + 8, h: leaves * rowH + 20, body: s };
});

def('block', 'A system as connected functional blocks (architecture, org units).', ['structure', 'flow'], '{blocks:[{id,label,group?}], links:[{from,to,label?}], direction?:right|down}', (spec, ctx) => {
	const dir = spec.direction || 'right';
	const g = layered(spec, spec.blocks, spec.links, dir, (n) => { const b = boxShape(n.label, 16); return { ...b, w: Math.max(b.w, 110), h: Math.max(b.h, 40) }; });
	let s = '';
	const groups = [...new Set(g.nodes.map((n) => n.group).filter(Boolean))];
	for (const gr of groups) {
		const m = g.nodes.filter((n) => n.group === gr), x0 = Math.min(...m.map((n) => n.x - n.w / 2)) - 10, x1 = Math.max(...m.map((n) => n.x + n.w / 2)) + 10;
		const y0 = Math.min(...m.map((n) => n.y - n.h / 2)) - 26, y1 = Math.max(...m.map((n) => n.y + n.h / 2)) + 10;
		s += `<rect class="grp" x="${r1(x0)}" y="${r1(y0)}" width="${r1(x1 - x0)}" height="${r1(y1 - y0)}" rx="4"/>` + T(x0 + 8, y0 + 14, gr, 's b');
	}
	s += edgesSvg(g, dir, ctx.uid);
	for (const n of g.nodes) s += nodeShape(n, k(spec, n.label, 'f'), 'step');
	return fitGraph(g, s, dir);
});

// ---------------------------------------------------------------------------------
const CHART_CSS = `.pc{--pc-ink-f:#1c1c21;--pc-muted-f:#7d7d87;--pc-line-f:#dedee3;--pc-accent-f:#6d4fd8;--pc-bg-f:#fff;--pc-ink:var(--chart-ink,var(--ink,var(--pc-ink-f)));--pc-muted:var(--chart-muted,var(--muted,var(--soft,var(--pc-muted-f))));--pc-line:var(--chart-line,var(--line,var(--rule,var(--pc-line-f))));--pc-accent:var(--chart-accent,var(--accent,var(--pc-accent-f)));--pc-bg:var(--chart-bg,var(--card,var(--bg,var(--paper,var(--pc-bg-f)))));display:block;font-family:var(--chart-font,var(--sans,inherit))}
@media (prefers-color-scheme:dark){.pc{--pc-ink-f:#ececf1;--pc-muted-f:#9a9aa5;--pc-line-f:#34343c;--pc-accent-f:#a48bff;--pc-bg-f:#17171a}}
.pc text{fill:var(--pc-ink);font-size:12px}.pc .t{font-size:17px;font-weight:600}.pc .sub{font-size:12.5px;fill:var(--pc-muted)}
.pc .s{font-size:11px}.pc .xs{font-size:9.5px}.pc .sym{font-size:20px;font-weight:600}.pc .b{font-weight:600}.pc text.m,.pc .m{fill:var(--pc-muted)}
.pc .gr{stroke:var(--pc-line);stroke-width:1;fill:none}.pc .ax{stroke:var(--pc-muted);stroke-opacity:.6;stroke-width:1;fill:none}
.pc .e{stroke:var(--pc-muted);stroke-width:1.25;fill:none}.pc .grp{fill:none;stroke:var(--pc-line);stroke-width:1;stroke-dasharray:4 3}
.pc .k{stroke:var(--pc-accent);stroke-width:1.75;fill:none}.pc .g{stroke:var(--pc-muted);stroke-opacity:.55;stroke-width:1.5;fill:none}
.pc .kf{fill:var(--pc-accent);fill-opacity:.14;stroke:var(--pc-accent);stroke-width:1.5}.pc .gf{fill:var(--pc-muted);fill-opacity:.1;stroke:var(--pc-muted);stroke-opacity:.5;stroke-width:1.25}
.pc .kF{fill:var(--pc-accent)}.pc .gF{fill:var(--pc-muted);fill-opacity:.45}.pc .kF2{fill:var(--pc-bg);stroke:var(--pc-accent);stroke-width:2.5}
.pc .bgf{fill:var(--pc-bg);fill-opacity:1}.pc .bg{fill:var(--pc-bg)}.pc .hit{fill:transparent}.pc .line{stroke-width:2.25;stroke-linejoin:round}.pc .thin{stroke-width:1}.pc .dash{stroke-dasharray:5 4}.pc .mk{fill:var(--pc-muted)}`;

function uidOf(spec) {
	let h = 2166136261;
	for (const ch of JSON.stringify(spec)) h = Math.imul(h ^ ch.charCodeAt(0), 16777619);
	return 'pc' + (h >>> 0).toString(36);
}

export function render(spec) {
	const t = TYPES[spec.type];
	if (!t) throw new Error(`unknown chart type "${spec.type}"; run: node chart.mjs --list`);
	const uid = uidOf(spec);
	const { w, h, body } = t.render(spec, { uid });
	const W = Math.ceil(w);
	const tl = spec.title ? wrap(spec.title, Math.floor(W / 9.4)) : [], sl = spec.subtitle ? wrap(spec.subtitle, Math.floor(W / 6.9)) : [];
	let head = '', y = 0;
	tl.forEach((l, i) => { head += `<text x="0" y="${(y = 18 + i * 22)}" class="t">${esc(l)}</text>`; });
	sl.forEach((l) => { head += `<text x="0" y="${(y += tl.length || head ? 19 : 14)}" class="sub">${esc(l)}</text>`; });
	const top = head ? y + 18 : 4, H = Math.ceil(top + h + (spec.source ? 26 : 6));
	const foot = spec.source ? `<text x="0" y="${H - 6}" class="s m">${esc(spec.source)}</text>` : '';
	const desc = spec.desc || `${t.name}: ${t.job}`;
	return `<svg xmlns="http://www.w3.org/2000/svg" class="pc pc-${t.name}" viewBox="-8 -4 ${W + 16} ${H + 8}" width="${W + 16}" style="width:100%;max-width:${W + 16}px;height:auto" role="img" aria-labelledby="${uid}-t ${uid}-d">`
		+ `<title id="${uid}-t">${esc(spec.title || t.name)}</title><desc id="${uid}-d">${esc(desc)}</desc><style>${CHART_CSS}</style>`
		+ `<defs><marker id="${uid}-a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path class="mk" d="M0 1L10 5L0 9z"/></marker></defs>`
		+ head + `<g transform="translate(0,${r1(top)})">${body}</g>` + foot + `</svg>`;
}

export const types = () => Object.values(TYPES).map(({ name, job, tags, shape }) => ({ name, job, tags, shape }));


// ---------------------------------------------------------------------------------
// Browser runtime: the same render(), made live. `--runtime` inlines everything above
// the cli marker as a classic script (ES modules do not load from file://).
//   mount(el, spec, { interactive, animate, transition, editable, src, poll, onChange }) -> { update, spec }
//   autoMount() mounts every [data-chart] element; attributes: data-chart-src,
//   data-chart-poll (ms), data-chart-edit, data-chart-animate="false",
//   data-chart-transition ("false" or ms), data-chart-static.
// ---------------------------------------------------------------------------------
const RUNTIME_CSS = `.pc-host{position:relative}.pc-host .pc-tip{position:absolute;z-index:5;pointer-events:none;transform:translate(-50%,calc(-100% - 10px));white-space:nowrap;padding:4px 8px;border-radius:4px;font-size:12px;line-height:1.3;background:var(--card,var(--bg,Canvas));color:var(--ink,CanvasText);border:1px solid var(--line,var(--rule,#ccc))}
.pc .pc-hot{cursor:pointer}.pc .pc-hot:focus{outline:none}.pc .pc-hot:focus-visible{outline:2px solid var(--pc-accent);outline-offset:2px}.pc .pc-hot:hover{stroke-width:2.5}
.pc-anim g>*{animation:pc-in .45s ease-out both;animation-delay:calc(var(--i,0)*35ms)}.pc-anim .bar{transform-box:fill-box;transform-origin:50% 100%;animation-name:pc-grow;animation-duration:.7s}.pc-anim .hbar{transform-origin:0 50%;animation-name:pc-grow-x}
.pc-anim .line{stroke-dasharray:1;animation:pc-draw 1.1s ease-out both}@keyframes pc-in{from{opacity:0}}@keyframes pc-grow{from{transform:scaleY(0)}}@keyframes pc-grow-x{from{transform:scaleX(0)}}@keyframes pc-draw{from{stroke-dashoffset:1}}
.pc .pc-enter{animation:pc-in .35s ease-out both}@media (prefers-reduced-motion:reduce){.pc-anim *,.pc .pc-enter{animation:none!important}}
.pc-edit{margin-top:10px;font-size:12px}.pc-edit summary{cursor:pointer;color:var(--muted,var(--soft,GrayText))}.pc-edit .rows{display:grid;grid-template-columns:minmax(0,1fr) minmax(4rem,9rem) 4.5rem;gap:4px 10px;max-height:16rem;overflow:auto;margin:8px 0;align-items:center}
.pc-edit label{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;color:var(--muted,var(--soft,GrayText))}.pc-edit .wide{grid-column:span 2}.pc-edit input[type=range]{min-height:28px;padding:0;border:0;background:none;accent-color:var(--pc-accent,var(--accent,auto))}.pc-edit input{font:inherit;width:100%;box-sizing:border-box;min-height:28px;padding:2px 6px;border:1px solid var(--line,var(--rule,#ccc));border-radius:3px;background:var(--card,Canvas);color:var(--ink,CanvasText)}
.pc-edit button{font:inherit;min-height:32px;padding:4px 10px;border:1px solid var(--line,var(--rule,#ccc));border-radius:4px;background:var(--card,Canvas);color:var(--ink,CanvasText);cursor:pointer}.pc-status{font-size:11px;color:var(--muted,var(--soft,GrayText));margin-top:4px}`;

const EDIT_TEXT = new Set(['title', 'subtitle', 'label', 'note', 'date', 'edge', 'overlap', 'center', 'source']);
const EDIT_SKIP = new Set(['width', 'height', 'columns', 'period', 'angle']);

// Every editable leaf with a readable name: numbers, plus the text fields that are not ids.
function editableLeaves(spec) {
	const out = [];
	(function walk(v, path, ctx) {
		if (Array.isArray(v)) v.forEach((x, i) => walk(x, [...path, i], typeof x === 'object' && x ? x.label ?? x.symbol ?? ctx : `${ctx} ${i + 1}`));
		else if (v && typeof v === 'object') for (const [key, x] of Object.entries(v)) {
			const name = `${v.label ?? ctx} · ${key}`;
			if (typeof x === 'number' && !EDIT_SKIP.has(key)) out.push({ path: [...path, key], name, kind: 'number' });
			else if (typeof x === 'string' && EDIT_TEXT.has(key)) out.push({ path: [...path, key], name: path.length ? name : key, kind: 'text' });
			else if (typeof x === 'object' && x) walk(x, [...path, key], v.label ?? (path.length ? ctx : key));
		}
		else if (typeof v === 'number') out.push({ path, name: ctx, kind: 'number' });
	})(spec, [], '');
	return out;
}
// Transition between two renders of the same chart: every element of the new SVG with a
// partner in the old one glides from the old geometry to the new; an element without a
// partner fades in. Partners, first match wins:
//   - the same data-key (the marks themselves);
//   - for a text, the same owner: the keyed mark it sits in or right next to, so a
//     value label travels with its bar or tile instead of with whichever label had
//     its place in the DOM;
//   - for a text, the same words on the same axis (x or y unchanged), so the tick "60"
//     slides to where 60 now is, and a "10" on the x axis never flies to the y axis;
//   - the same place among siblings of its kind, while their number stays the same.
// Wedges turn their angles (data-arc); other attributes only interpolate when both sides
// hold the same text around the numbers, so a path whose commands change simply snaps.
// Starting from the old DOM means an update that lands mid-transition continues from
// where the marks are, not from where they were.
const MORPH_ATTRS = ['x', 'y', 'x1', 'y1', 'x2', 'y2', 'cx', 'cy', 'r', 'rx', 'ry', 'width', 'height', 'd', 'points', 'transform'];
const NUM = /-?(?:\d+\.?\d*|\.\d+)(?:e[-+]?\d+)?/gi;
// Which keyed mark each text belongs to, measured on screen: the mark it touches (the
// smallest, when several do) or the nearest within 3% of the chart width.
function owners(svg) {
	// A mark is its key plus its turn among marks with that key (two tapes both have a
	// "Review" part), the same way the marks themselves pair up.
	const turn = new Map(), marks = [...svg.querySelectorAll('[data-key]')].filter((n) => n.nodeName !== 'text').map((n) => {
		const key = n.getAttribute('data-key'), j = turn.get(key) ?? 0;
		turn.set(key, j + 1);
		return [`${key}#${j}`, n.getBoundingClientRect()];
	});
	const near = svg.getBoundingClientRect().width * 0.03, out = new Map();
	for (const t of svg.querySelectorAll('text')) {
		const r = t.getBoundingClientRect();
		let best = null, bd = near, ba = Infinity;
		for (const [key, m] of marks) {
			// The gap between the two boxes: a label that starts right next to a bubble is
			// its label, however long it is.
			const d = Math.hypot(Math.max(m.left - r.right, 0, r.left - m.right), Math.max(m.top - r.bottom, 0, r.top - m.bottom)), area = m.width * m.height;
			if (d < bd || (d === 0 && bd === 0 && area < ba)) { best = key; bd = d; ba = area; }
		}
		if (best != null) out.set(t, best);
	}
	return out;
}
function partners(from, to, ownFrom, ownTo) {
	const out = [], keyed = new Map(), owned = new Map(), used = new Set(), seen = new Map();
	from.querySelectorAll('[data-key]').forEach((n) => { const id = `${n.getAttribute('data-key')}|${n.nodeName}`; keyed.has(id) ? keyed.get(id).push(n) : keyed.set(id, [n]); });
	for (const [t, key] of ownFrom) owned.has(key) ? owned.get(key).push(t) : owned.set(key, [t]);
	// A text's partner among the old texts of the same mark: the same words, else the
	// same turn (the n-th label of that mark), else the first one left.
	const byOwner = (n) => {
		const key = ownTo.get(n), list = (owned.get(key) ?? []).filter((o) => !used.has(o));
		if (key == null || !list.length) return null;
		const j = seen.get(key) ?? 0;
		seen.set(key, j + 1);
		return list.find((o) => o.textContent === n.textContent) ?? owned.get(key)[j] ?? list[0];
	};
	const kinds = (list) => { const m = new Map(); for (const n of list) if (!n.hasAttribute('data-key')) m.has(n.nodeName) ? m.get(n.nodeName).push(n) : m.set(n.nodeName, [n]); return m; };
	const sameAxis = (o, n) => o.getAttribute('x') === n.getAttribute('x') || o.getAttribute('y') === n.getAttribute('y');
	(function walk(a, b) {
		const olds = kinds(a.children), news = kinds(b.children);
		for (const n of b.children) {
			let m = null;
			if (n.hasAttribute('data-key')) m = keyed.get(`${n.getAttribute('data-key')}|${n.nodeName}`)?.shift() ?? null;
			else {
				const same = olds.get(n.nodeName) ?? [], mine = news.get(n.nodeName), at = same[mine.indexOf(n)];
				if (n.nodeName === 'text') {
					m = byOwner(n);
					if (!m || used.has(m)) m = same.find((o) => !used.has(o) && o.textContent === n.textContent && sameAxis(o, n)) ?? null;
				}
				// By place, unless both texts belong to different marks: then the label fades
				// in rather than borrowing another mark's label.
				const strangers = n.nodeName === 'text' && ownFrom.has(at) && ownTo.has(n) && ownFrom.get(at) !== ownTo.get(n);
				if (!m && same.length === mine.length && at && !used.has(at) && !strangers) m = at;
			}
			if (m && used.has(m)) m = null;
			out.push([m, n]);
			if (m) { used.add(m); walk(m, n); }
		}
	})(from, to);
	return out;
}
function morph(from, to, ms, ownFrom = new Map()) {
	const tweens = [], ownTo = owners(to);
	for (const [prev, el] of partners(from, to, ownFrom, ownTo)) {
		if (!prev) { el.classList.add('pc-enter'); continue; }
		const ga = prev.getAttribute('data-arc'), gb = el.getAttribute('data-arc');
		if (ga && gb && ga !== gb) {
			const s = ga.split(' ').map(Number), e = gb.split(' ').map(Number);
			tweens.push([el, 'd', s, e, null]);
			el.setAttribute('d', wedge(...s));
		}
		for (const a of MORPH_ATTRS) {
			if (a === 'd' && ga && gb) continue;
			const s = prev.getAttribute(a), e = el.getAttribute(a);
			if (s == null || e == null || s === e || s.replace(NUM, '#') !== e.replace(NUM, '#')) continue;
			tweens.push([el, a, s.match(NUM).map(Number), e.match(NUM).map(Number), e.split(NUM)]);
			el.setAttribute(a, s);
		}
	}
	let raf = 0;
	const t0 = performance.now();
	const step = (now) => {
		const p = Math.min(1, (now - t0) / ms), q = 1 - (1 - p) ** 3;
		for (const [el, a, s, e, parts] of tweens) {
			if (!parts) { el.setAttribute(a, wedge(...s.map((x, i) => x + (e[i] - x) * q))); continue; }
			// Arc flags are 0 or 1 and must stay so: they switch halfway instead of blending.
			const v = s.map((x, i) => ((x === 0 || x === 1) && (e[i] === 0 || e[i] === 1) ? (q < 0.5 ? x : e[i]) : Math.round((x + (e[i] - x) * q) * 100) / 100));
			el.setAttribute(a, parts.reduce((acc, txt, i) => acc + txt + (i < v.length ? v[i] : ''), ''));
		}
		if (p < 1) raf = requestAnimationFrame(step);
	};
	if (tweens.length) raf = requestAnimationFrame(step);
	return () => cancelAnimationFrame(raf);
}

const getAt = (o, p) => p.reduce((a, k) => a?.[k], o);
const setAt = (o, p, v) => { getAt(o, p.slice(0, -1))[p.at(-1)] = v; };

export function mount(el, spec, opts = {}) {
	const o = { interactive: true, animate: true, transition: 450, editable: false, src: null, poll: 3000, ...opts };
	if (o.transition === true) o.transition = 450;
	if (!document.getElementById('pc-runtime-css')) document.head.insertAdjacentHTML('beforeend', `<style id="pc-runtime-css">${RUNTIME_CSS}</style>`);
	el.classList.add('pc-host');
	el.dataset.pcMounted = '1';
	let cur = JSON.parse(JSON.stringify(spec)), first = true;
	const box = document.createElement('div'), tipEl = document.createElement('div'), status = document.createElement('div');
	tipEl.className = 'pc-tip'; tipEl.hidden = true; tipEl.setAttribute('role', 'status');
	status.className = 'pc-status';
	el.replaceChildren(box, tipEl);
	let editor = null, stopMorph = () => {};

	function draw() {
		const prev = box.firstElementChild, still = matchMedia('(prefers-reduced-motion: reduce)').matches;
		stopMorph();
		const glide = !first && prev && o.transition > 0 && !still, ownPrev = glide ? owners(prev) : null;
		box.innerHTML = render(cur);
		const svg = box.firstElementChild;
		if (first && o.animate && !still) svg.classList.add('pc-anim');
		if (glide) stopMorph = morph(prev, svg, o.transition, ownPrev);
		first = false;
		svg.querySelectorAll('g > *').forEach((n, i) => n.style.setProperty('--i', Math.min(i, 24)));
		if (o.interactive) svg.querySelectorAll('[data-tip]').forEach((n) => { n.classList.add('pc-hot'); n.setAttribute('tabindex', '0'); });
	}
	function changed() { draw(); o.onChange?.(cur); }
	function showTip(t, ev) {
		const host = el.getBoundingClientRect(), r = t.getBoundingClientRect();
		tipEl.textContent = t.dataset.tip;
		tipEl.hidden = false;
		const x = ev?.clientX ?? r.left + r.width / 2, y = ev?.clientY ?? r.top;
		tipEl.style.left = `${Math.max(60, Math.min(host.width - 60, x - host.left))}px`;
		tipEl.style.top = `${y - host.top}px`;
	}
	if (o.interactive) {
		box.addEventListener('pointermove', (e) => { const t = e.target.closest('[data-tip]'); t ? showTip(t, e) : (tipEl.hidden = true); });
		box.addEventListener('pointerleave', () => (tipEl.hidden = true));
		box.addEventListener('focusin', (e) => { const t = e.target.closest('[data-tip]'); if (t) showTip(t); });
		box.addEventListener('focusout', () => (tipEl.hidden = true));
		// Click or Enter: that key carries the accent, the rest goes grey; again clears it.
		const pick = (t) => {
			const key = t.dataset.key, same = [].concat(cur.highlight ?? []).length === 1 && String([].concat(cur.highlight)[0]) === key;
			if (same) delete cur.highlight; else cur.highlight = key;
			changed();
			box.querySelector(`[data-key="${CSS.escape(key)}"]`)?.focus();
		};
		box.addEventListener('click', (e) => { const t = e.target.closest('[data-key]'); if (t) pick(t); });
		box.addEventListener('keydown', (e) => { const t = e.target.closest('[data-key]'); if (t && (e.key === 'Enter' || e.key === ' ')) { e.preventDefault(); pick(t); } });
	}
	function buildEditor() {
		editor?.remove();
		if (!o.editable) return;
		editor = document.createElement('details');
		editor.className = 'pc-edit';
		editor.open = true;
		const rows = editableLeaves(cur).map((f, i) => {
			const id = `${el.id || 'pc'}-${i}-${Math.random().toString(36).slice(2, 7)}`, v = getAt(cur, f.path);
			if (f.kind !== 'number') return `<label for="${id}" title="${esc(f.name)}">${esc(f.name)}</label><input id="${id}" data-i="${i}" class="wide" type="text" value="${esc(v)}">`;
			// The slider spans zero to twice the starting value (or the mirror of that for a
			// negative one), so it can halve or double the number; the field takes anything.
			const span = Math.abs(v) ? Math.ceil(Math.abs(v) * 2) : 10, step = Number.isInteger(v) && span > 4 ? 1 : 'any';
			return `<label for="${id}" title="${esc(f.name)}">${esc(f.name)}</label><input data-i="${i}" type="range" min="${v < 0 ? -span : 0}" max="${v < 0 ? 0 : span}" step="${step}" value="${v}" aria-label="${esc(f.name)}"><input id="${id}" data-i="${i}" type="number" step="any" value="${v}">`;
		}).join('');
		editor.innerHTML = `<summary>Data</summary><div class="rows">${rows}</div><button type="button">Copy JSON</button>`;
		const leaves = editableLeaves(cur);
		editor.addEventListener('input', (e) => {
			const f = leaves[e.target.dataset.i];
			if (!f) return;
			const v = f.kind === 'number' ? Number(e.target.value) : e.target.value;
			if (f.kind === 'number' && (e.target.value === '' || Number.isNaN(v))) return;
			// Keep the slider and the field of one number in step.
			const twin = editor.querySelector(`input[data-i="${e.target.dataset.i}"]:not([type="${e.target.type}"])`);
			if (twin) twin.value = String(v);
			setAt(cur, f.path, v);
			changed();
		});
		const btn = editor.querySelector('button');
		btn.addEventListener('click', async () => {
			const json = JSON.stringify(cur, null, 1);
			try { await navigator.clipboard.writeText(json); btn.textContent = 'Copied'; }
			catch { const ta = Object.assign(document.createElement('textarea'), { value: json }); editor.append(ta); ta.select(); btn.textContent = 'Select and copy'; }
			setTimeout(() => (btn.textContent = 'Copy JSON'), 1600);
		});
		el.append(editor);
	}
	draw();
	buildEditor();
	if (o.src) {
		el.append(status);
		let last = JSON.stringify(cur);
		const tick = async () => {
			try {
				const next = await (await fetch(o.src, { cache: 'no-store' })).json(), txt = JSON.stringify(next);
				if (txt !== last) { last = txt; cur = next; draw(); buildEditor(); o.onChange?.(cur); }
				status.textContent = '';
			} catch { status.textContent = `live source unreachable: ${o.src}`; }
		};
		setInterval(tick, o.poll);
	}
	return {
		update(next) { cur = JSON.parse(JSON.stringify(next)); draw(); if (o.editable && editor && !editor.contains(document.activeElement)) buildEditor(); },
		get spec() { return cur; },
	};
}

export function autoMount(root = document) {
	return [...root.querySelectorAll('[data-chart]:not([data-pc-mounted])')].map((el) => mount(el, JSON.parse(el.dataset.chart), {
		interactive: !el.hasAttribute('data-chart-static'),
		animate: el.dataset.chartAnimate !== 'false',
		transition: el.dataset.chartTransition === 'false' ? 0 : Number(el.dataset.chartTransition) || 450,
		editable: el.hasAttribute('data-chart-edit'),
		src: el.dataset.chartSrc || null,
		poll: Number(el.dataset.chartPoll) || 3000,
	}));
}

// ---- cli ---- (everything below runs in Node only and is left out of --runtime)
const SELF = fileURLToPath(import.meta.url);

export function runtimeSource() {
	const src = readFileSync(SELF, 'utf8');
	const core = src.slice(0, src.indexOf('// ---- cli ----')).replace(/^#!.*$/m, '').replace(/^import .*$/gm, '').replace(/^export /gm, '');
	return `(()=>{${core}\nwindow.PageCharts={render,mount,autoMount,types};document.readyState==='loading'?document.addEventListener('DOMContentLoaded',()=>autoMount()):autoMount();})();`;
}

export function dynamicHtml(spec, { edit = false, src = '', animate = true, transition = true } = {}) {
	return `<div data-chart="${esc(JSON.stringify(spec))}"${edit ? ' data-chart-edit' : ''}${src ? ` data-chart-src="${esc(src)}"` : ''}${animate ? '' : ' data-chart-animate="false"'}${transition ? '' : ' data-chart-transition="false"'}>${render(spec)}</div>`;
}

// JSON for people: indented, but a small object that fits on one line stays on one line.
const prettyJson = (v) => JSON.stringify(v, null, 2).replace(/\{\n\s+([^{}[\]\n]*(?:\n\s+[^{}[\]\n]*)*)\n\s*\}/g, (m, body) => {
	const one = `{ ${body.split(/\n\s+/).join(' ')} }`;
	return one.length <= 72 ? one : m;
});

function gallery() {
	const ex = JSON.parse(readFileSync(join(dirname(SELF), 'examples.json'), 'utf8'));
	const modes = [
		['static', 'Static', 'Plain inline SVG. No script: what a page gets from `node chart.mjs spec.json`.'],
		['interactive', 'Interactive', 'Hover, tap or tab to a mark for its value. Click or Enter highlights it; again clears it.'],
		['animated', 'Animated', 'Builds in once on load: bars grow, lines draw, the rest fades. Off under reduced motion.'],
		['editable', 'Editable', 'Change any number or label below a chart; it redraws. Copy JSON takes the result back to the chat.'],
		['live', 'Live', 'Simulated feed: values drift every 2 s. On a served page, data-chart-src polls a JSON URL instead.'],
	];
	const cards = ex.map((s, i) => `<article data-i="${i}"><p class="n">${String(i + 1).padStart(2, '0')} · ${esc(s.type)}</p><div class="slot">${render(s)}</div>
<details class="code"><summary>Code</summary><p class="cmd">node chart.mjs spec.json</p><pre><code>${esc(prettyJson(s))}</code></pre><button type="button">Copy JSON</button></details></article>`).join('\n');
	return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>page-charts gallery</title>
<style>:root{color-scheme:light dark;--ink:#222;--muted:#6b6b6b;--line:#e2e2e2;--bg:#f7f7f5;--card:#fff;--accent:#6b4fa0}
@media (prefers-color-scheme:dark){:root:not([data-theme=light]){--ink:#ece9f0;--muted:#a7a1ae;--line:#34303a;--bg:#141316;--card:#1d1b21;--accent:#b796dc}}
:root[data-theme=dark]{color-scheme:dark;--ink:#ece9f0;--muted:#a7a1ae;--line:#34303a;--bg:#141316;--card:#1d1b21;--accent:#b796dc}
:root[data-theme=light]{color-scheme:light}
:root[data-accent=orange]{--accent:#dd4b12}:root[data-accent=lime]{--accent:#4d7c0f}:root[data-theme=dark][data-accent=lime]{--accent:#bef264}
body{margin:0;background:var(--bg);color:var(--ink);font:14px/1.5 system-ui,sans-serif;padding:24px 16px}
header{max-width:1280px;margin:0 auto 20px}.bar{display:flex;flex-wrap:wrap;gap:8px;align-items:center}h1{font-size:20px;margin:0 auto 0 0}
button[aria-pressed=false]{color:var(--muted)}button{font:inherit;min-height:36px;background:var(--card);color:var(--ink);border:1px solid var(--line);border-radius:4px;padding:4px 12px;cursor:pointer}
[role=tablist]{display:flex;flex-wrap:wrap;gap:4px;margin:16px 0 8px}[role=tab][aria-selected=true]{border-color:var(--ink);font-weight:600}
.hint{color:var(--muted);margin:0}
main{display:grid;grid-template-columns:repeat(auto-fill,minmax(min(100%,520px),1fr));gap:16px;max-width:1280px;margin:0 auto}
article{background:var(--card);border:1px solid var(--line);border-radius:6px;padding:16px;min-width:0}
.code{margin-top:12px;border-top:1px solid var(--line);padding-top:8px}.code summary{cursor:pointer;color:var(--muted);font-size:13px;min-height:28px;line-height:28px}
.code .cmd,.code pre{font:12px/1.5 ui-monospace,monospace;margin:8px 0}.code .cmd{color:var(--muted)}.code .cmd span{white-space:nowrap}
.code pre{max-height:18rem;overflow:auto;padding:8px 10px;background:var(--bg);border:1px solid var(--line);border-radius:4px}.n{margin:0 0 10px;color:var(--muted);font:12px ui-monospace,monospace}</style></head>
<body><header><div class="bar"><h1>page-charts: ${ex.length} types</h1>
<button id="theme">Light / dark</button><button id="accent">Accent colour</button><button id="transition" aria-pressed="true">Transitions: on</button></div>
<div role="tablist" aria-label="Mode">${modes.map(([id, label], i) => `<button role="tab" id="tab-${id}" data-mode="${id}" aria-selected="${i === 0}">${label}</button>`).join('')}</div>
<p class="hint" id="hint">${esc(modes[0][2])}</p></header><main>${cards}</main>
<script>${runtimeSource()}</script>
<script>
const EX=${JSON.stringify(ex).replace(/</g, '\\u003c')}, MODES=${JSON.stringify(Object.fromEntries(modes.map(([id, , hint]) => [id, hint])))};
const root=document.documentElement;
document.getElementById('theme').onclick=()=>{const dark=root.dataset.theme?root.dataset.theme==='dark':matchMedia('(prefers-color-scheme: dark)').matches;root.dataset.theme=dark?'light':'dark';};
document.getElementById('accent').onclick=()=>{root.dataset.accent={'':'orange',orange:'lime',lime:''}[root.dataset.accent||''];};
let timer=null,mode='static',glide=true;
// The code under each card: the spec as it is now, and the command that renders it the way this tab shows it.
const FLAGS={static:'',interactive:' --dynamic --no-animate',animated:' --dynamic',editable:' --dynamic --edit --no-animate',live:' --dynamic --src data.json --no-animate'};
const prettyJson=${prettyJson.toString()};
function code(a,s){a.querySelector('.code code').textContent=prettyJson(s);
 // Each word in its own nowrap span: browsers otherwise break a flag after its hyphen.
 const lines=['node chart.mjs spec.json'+FLAGS[mode]+(mode!=='static'&&!glide?' --no-transition':'')].concat(mode==='static'?[]:['+ node chart.mjs --runtime, once per page']);
 a.querySelector('.code .cmd').replaceChildren(...lines.flatMap((l,i)=>[...(i?[document.createElement('br')]:[]),...l.split(' ').flatMap((w,j)=>[...(j?[' ']:[]),Object.assign(document.createElement('span'),{textContent:w})])]));}
document.addEventListener('click',async(e)=>{const btn=e.target.closest('.code button');if(!btn)return;
 const json=btn.parentElement.querySelector('code').textContent;
 try{await navigator.clipboard.writeText(json);btn.textContent='Copied';}
 catch{const r=document.createRange();r.selectNodeContents(btn.parentElement.querySelector('code'));getSelection().removeAllRanges();getSelection().addRange(r);btn.textContent='Selected: press Cmd/Ctrl+C';}
 setTimeout(()=>btn.textContent='Copy JSON',1600);});
document.getElementById('transition').onclick=(e)=>{glide=!glide;e.currentTarget.setAttribute('aria-pressed',glide);e.currentTarget.textContent='Transitions: '+(glide?'on':'off');show(mode);};
// Live demo feed: nudge every number that is data (not layout) by up to 12 percent.
const DATA_KEYS=new Set(['value','values','x','y','size','low','high','mid','actual']);
function drift(v,key){if(typeof v==='number')return DATA_KEYS.has(key)?Math.max(0,Math.round(v*(0.88+Math.random()*0.24)*10)/10):v;
 if(Array.isArray(v))return v.map(x=>drift(x,key));if(v&&typeof v==='object')return Object.fromEntries(Object.entries(v).map(([k,x])=>[k,drift(x,k)]));return v;}
function show(m){
 mode=m;clearInterval(timer);
 document.querySelectorAll('[role=tab]').forEach(t=>t.setAttribute('aria-selected',t.dataset.mode===mode));
 document.getElementById('hint').textContent=MODES[mode];
 const handles=[];
 document.querySelectorAll('article').forEach(a=>{const s=EX[a.dataset.i],slot=document.createElement('div');slot.className='slot';a.querySelector('.slot').replaceWith(slot);
  code(a,s);
  if(mode==='static'){slot.innerHTML=PageCharts.render(s);return;}
  handles.push([PageCharts.mount(slot,s,{interactive:true,animate:mode==='animated',transition:glide&&450,editable:mode==='editable',onChange:(next)=>code(a,next)}),s,a]);});
 if(mode==='live')timer=setInterval(()=>handles.forEach(([h,s,a])=>{const next={...drift(s),highlight:h.spec.highlight};h.update(next);code(a,next);}),2000);
}
document.querySelectorAll('[role=tab]').forEach(t=>t.onclick=()=>show(t.dataset.mode));
const start=new URLSearchParams(location.search).get('mode');if(start&&MODES[start])show(start);
</script></body></html>`;
}

// Skills are installed as symlinks, so argv[1] is often a link while import.meta.url is
// already resolved: compare real paths, or the CLI stays silent.
const invokedPath = (() => { try { return process.argv[1] && realpathSync(process.argv[1]); } catch { return null; } })();
if (invokedPath === SELF) {
	const a = process.argv.slice(2), opt = (f) => { const i = a.indexOf(f); return i >= 0 ? a[i + 1] : null; };
	const valued = new Set([opt('--out'), opt('--src'), opt('--gallery')]);
	try {
		if (a.includes('--list')) {
			for (const t of types()) console.log(`${t.name.padEnd(15)} ${t.job}\n${''.padEnd(15)} [${t.tags.join(', ')}] ${t.shape}`);
		} else if (a.includes('--gallery')) {
			writeFileSync(opt('--gallery'), gallery()); console.log(opt('--gallery'));
		} else if (a.includes('--runtime')) {
			process.stdout.write(`<script>${runtimeSource()}</script>\n`);
		} else {
			const file = a.find((x) => !x.startsWith('--') && !valued.has(x));
			if (!file) throw new Error('usage: node chart.mjs <spec.json|-> [--out f] [--dynamic [--edit] [--src url] [--no-animate] [--no-transition]] | --runtime | --list | --gallery out.html');
			const specs = [].concat(JSON.parse(readFileSync(file === '-' ? 0 : file, 'utf8')));
			const out = specs.map((s) => (a.includes('--dynamic') ? dynamicHtml(s, { edit: a.includes('--edit'), src: opt('--src') || '', animate: !a.includes('--no-animate'), transition: !a.includes('--no-transition') }) : render(s))).join('\n');
			if (opt('--out')) { writeFileSync(opt('--out'), out); console.log(opt('--out')); } else process.stdout.write(out + '\n');
		}
	} catch (e) { console.error(`chart.mjs: ${e.message}`); process.exit(1); }
}
