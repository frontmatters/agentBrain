---
name: page-charts
description: Put a chart or diagram into a page the agent is making (decision-page, deep-dive, brain-explain, explainer, uat or any hand-built HTML). 30 types after the theunspokenpitch.com cheat sheet, from pie, bar, line and scatter / 2x2 map to sankey, gantt, timeline, flow chart, mind map and decision tree. Starts from the sentence the chart must say, picks the shape for that job, and renders themed inline SVG from a small JSON spec with one script, static or dynamic (hover values, click to highlight, sliders and editable data, live JSON, smooth transitions). Use whenever the user asks for a chart, graph, diagram, visual, matrix, timeline, flow or funnel, says "make this visual" or "can you draw this", or a page section carries numbers or a structure that one picture would say faster.
related:
  - decision-page
  - deep-dive
experimental:
  since: 2026-11-26
  uses: []
  promote_when: used in two real pages (a decision page and a deep-dive)
---

# page-charts: one sentence, one shape, one script

A chart in a page is an argument, not decoration. This skill turns the point a
section makes into the shape that says it fastest, and renders that shape as
inline SVG that takes the page's own colours. One script does all 30 types, so
every chart in every page looks like it belongs to the same system.

The method comes from the cheat sheet at theunspokenpitch.com/charts. The
rendering is ours: flat, thin lines, one accent colour, labels on the chart.

## The method (do this before touching JSON)

1. **Write the sentence first.** What must the reader take away? "Option B
   costs the user the fewest steps", not "steps per option". That sentence
   becomes the chart's `title`. If you cannot write it, the section does not
   need a chart yet.
2. **Name the job the sentence does**, then pick from that row:

   | Job | The sentence sounds like | Reach for |
   |---|---|---|
   | Compare | "B beats A on…", "only B meets…" | `bar`, `grid` (options x criteria), `radar`, `tape`, `bubble` |
   | Change over time | "…halved since…", "…by March" | `line`, `area`, `fan` (forecast), `timeline`, `gantt`, `bubble-race`, `spiral` |
   | Parts of a whole | "two thirds of…", "most of it is…" | `pie` (max 5 slices), `treemap`, `sunburst`, `tape`, `sankey` |
   | Relationship | "the more X, the more Y", "both need…" | `scatter` (with `quadrants` = 2x2 map), `venn`, `bubble`, `arc`, `chord` |
   | Flow or process | "there is one road to…", "a quarter drops out" | `flow`, `sankey`, `circular`, `decision-tree`, `gantt` |
   | Structure | "it is built from…", "it splits into…" | `block`, `concentric`, `mindmap`, `binary-tree`, `periodic-table`, `grid` |

   `node chart.mjs --list` prints every type with its job and its data shape.
   Charts show numbers, diagrams show ideas: a decision page usually wants a
   `grid` or `scatter` with quadrants, a deep-dive often a `flow` or `block`.
3. **One chart, one point.** Put the point in `highlight` (a label or a list
   of labels): those marks carry the accent, everything else goes grey. With no
   `highlight` every mark carries the accent, which suits diagrams.
4. **Use real data only.** Numbers come from the evidence you have (a query, a
   log, a file, the user). Say where in `source`. A chart with made-up numbers
   is worse than no chart; if the data does not exist, draw a diagram (ideas)
   or ask.

## Rendering

```bash
CH=~/agentBrain/system/skills/page-charts/chart.mjs
node $CH spec.json                      # static inline SVG on stdout (spec may be an array)
node $CH spec.json --out chart.svg      # same, to a file (works as <img> / markdown image)
node $CH spec.json --dynamic [--edit] [--src answers.json] [--no-animate] [--no-transition]
                                        # <div data-chart=...> with the static SVG inside
node $CH --runtime                      # <script> to inline ONCE per dynamic page
node $CH --list                         # types, jobs, data shapes
node $CH --gallery /tmp/charts.html     # all 30 examples, tabs: static / interactive /
                                        # animated / editable / live, light/dark, accent;
                                        # under each card its spec, command and Copy JSON
```

A spec is `{ "type", "title", "subtitle"?, "source"?, "highlight"?, "unit"?,
"prefix"?, "lang"? ("nl" default, number format), "width"?, "height"?, ...data }`.
`examples.json` holds one working spec per type: copy the closest one and
change the data rather than writing a spec from the shape line alone.

### Static or dynamic

| | Static | Dynamic |
|---|---|---|
| Output | `<svg>` | `<div data-chart>` with the same `<svg>` inside + the runtime once |
| Without JS | is the chart | still shows the static SVG |
| Interactive | no | hover / tap / Tab shows the value; click or Enter highlights, again clears |
| Animated | no | builds in once (bars grow, lines draw); never under reduced motion |
| Editable (`--edit`) | no | numbers (each with a slider, zero to twice its value) and labels under the chart, redraws on input, "Copy JSON" brings the edit back to the chat |
| Live (`--src url`) | no | polls the JSON every 3 s (`data-chart-poll`), redraws when it changes |
| Transition | no | on by default: when values change (edit, live, `update`) marks glide to their new place in 450 ms; `--no-transition` or `data-chart-transition="false"` jumps, a number sets the duration; never under reduced motion |

Default to **static**. Go dynamic when the reader will explore (many marks,
exact values matter), when the owner should tweak numbers and hand them back,
or when the data changes while the page is open. Live needs http: it works on
a page served by decision-page's `serve.mjs` or any local server, not from
`file://` (the chart then says the source is unreachable and keeps its last data).
From a script: `PageCharts.mount(el, spec, opts).update(nextSpec)`; `opts.transition` takes ms or `false`.

## Putting it in each kind of page

- **decision-page**: paste the static SVG into the option card or under the
  comparison table. A `grid` with the options as columns and the requirements
  as rows, `highlight` on the advised option, is the usual one. `--edit` when
  the owner should be able to argue with the numbers.
- **deep-dive / brain-explain**: the renderer escapes raw HTML, so inline SVG
  does not survive markdown. Write the chart to a file next to the note
  (`--out figures/<name>.svg`) and reference it as `![caption](figures/<name>.svg)`.
  As an image it cannot read the theme's variables; it uses its own light and
  dark palette. Static only there.
- **Any hand-built HTML** (explainer, uat, landing): inline the SVG directly;
  for dynamic, add `--runtime` once before `</body>`.

## Theme

The SVG reads the page's variables, in this order:

| Role | First match wins |
|---|---|
| accent | `--chart-accent`, `--accent` |
| text | `--chart-ink`, `--ink` |
| muted | `--chart-muted`, `--muted`, `--soft` |
| lines | `--chart-line`, `--line`, `--rule` |
| background | `--chart-bg`, `--card`, `--bg`, `--paper` |

That covers decision-page and the brain-explain themes as they are. For a
client page whose brand lives elsewhere, map it once on the page:
`:root { --chart-accent: var(--primary-700); }`. Without any page variables
the chart falls back to its own palette with a `prefers-color-scheme` switch.
Dark mode therefore follows the page for free.

## Check before you show it

- Render it, then look: screenshot desktop and 390 px, light and dark (the
  gallery's `?mode=interactive` etc. opens a tab directly). Labels must not
  collide or be clipped; if they do, shorten the label, wrap via a shorter
  word, or set `width`/`height`.
- On narrow screens the SVG scales as a whole, so 12 px text shrinks to about
  8 px at 390 px for a 560 px chart. Keep labels short and charts with many
  labels wide in a single column; say so if a chart is only legible on desktop.
- After changing a type's layout or the transition, film it:
  `node film.mjs --only pie,bar --out /tmp/film` (or `node film.mjs from.json to.json`)
  writes contact sheets of the frames after a data jump. A dented pie, a label
  flying to the wrong axis or a mark that jumps shows there, not in a unit test.
- `bash test.sh` runs the renderer tests and, with Playwright, the gallery in
  all five modes and the transitions frozen halfway.

## Record each real use

When a chart lands in a real page (one the owner reads or decides on, not a
test render, a gallery or a film), add one line under `experimental.uses` in
this file's frontmatter, in the agentBrain checkout, and commit it with the page:

```yaml
  uses:
    - 2026-11-27 decision-page export-options (grid, scatter)
```

Date, kind of page, which page, and the types in brackets. No colon in the line:
YAML would read it as a key. Two uses are what `promote_when` asks for, and the
doctor warns after 60 days with fewer; the types show which of the 30 earn their
upkeep. Nothing records this automatically on purpose: renders while building,
testing and filming would drown the uses that count.

## Gotchas

- Graph types (`flow`, `block`, `arc`, `sankey`, `chord`) link by `id` or name;
  edit labels, not ids. The editor only offers labels and numbers for that reason.
- `block` and `flow` lay groups out as swimlanes: give nodes a `group` and each
  group gets its own band, so a group box never encloses a stranger.
- `highlight` matches labels exactly (and for sankey/chord/arc either end of a link).
- Diagrams take their natural size; data charts default to about 560-660 px wide.
