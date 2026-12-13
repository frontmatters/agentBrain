---
date: 2026-11-26
type: system
tags: [skill, page-charts, charts, diagrams]
id: 86736bb9-b5dd-5580-92ab-4379a43fe7e6
---

# page-charts

Charts and diagrams for pages an agent makes. Start from the sentence the chart
must say, pick the shape for that job (30 types, after the "30 types of charts &
diagrams" cheat sheet at theunspokenpitch.com/charts), and render it as inline
SVG that takes the page's theme. Static by default; dynamic adds hover values,
click-to-highlight, a build-in animation, editable data and live JSON.

- `SKILL.md`: when to use it, the method, rendering, embedding per page kind, theme.
- `chart.mjs`: the renderer and CLI, no dependencies. Everything above the
  `---- cli ----` marker also runs in the browser (`--runtime` inlines it).
- `examples.json`: one working spec per type; the gallery and the tests use it.
- `test.sh`: `test/chart.test.mjs` (renderer) and `test/gallery.render.mjs`
  (all five modes in a browser; needs Playwright, otherwise reported skipped).

```bash
node chart.mjs --gallery /tmp/charts.html && open /tmp/charts.html
```
