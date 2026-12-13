---
date: 2026-11-19
type: system
tags: [skill, review-list]
id: 2cb8bbdb-33f1-57b6-96ec-695ab011f12c
---

# review-list

Turns a markdown checklist of statements into one tickable review page. A counterpart (a client,
a colleague) marks every item Klopt / Klopt niet / Weet ik niet (or Yes / No / Unsure), adds a
note where needed, sees a counter and a filter, and hands the answers back as text or as a file.
Nothing leaves the browser.

- `SKILL.md`: when to use it, the hard rules, the procedure.
- `build.mjs`: checklist to page. One self-contained HTML file, or `--embed` for a site.
- `read.mjs`: the answers file back to markdown; `--apply` writes an answered copy.
- `check.mjs`: headless render check at 390 and 1280, light and dark.
- `review.js`, `review.css`, `lib/`: the page and the pure modules behind it.
- `test.sh`: unit, command line and browser tests (`node --test test/`).

## Three flows

```bash
# 1. a standalone page to mail
node build.mjs checklist.md --out review.html --lang nl --id rl-2026-11-19-claims --send-to info@example.org
node check.mjs review.html

# 2. a section of a site
node build.mjs checklist.md --out site/claims --embed --lang nl --id rl-2026-11-19-claims

# 3. the answers back
node read.mjs rl-2026-11-19-claims.answers-2026-11-21.json
node read.mjs rl-2026-11-19-claims.answers-2026-11-21.json --apply checklist.md   # checklist.answered.md
```

## Mapping a host's tokens

The page reads twelve variables, each with a sober fallback: `--rl-bg`, `--rl-surface`,
`--rl-text`, `--rl-muted`, `--rl-line`, `--rl-accent`, `--rl-on-accent`, `--rl-focus`,
`--rl-font`, `--rl-font-heading`, `--rl-radius`, `--rl-measure`. A host sets them once, to
its own tokens, after `claims.css`:

```css
/* Example: a host site with its own design tokens. Map, do not copy values: the host's
   tokens already switch between light and dark, so this one block covers both. */
.rl {
  --rl-surface: var(--color-surface);
  --rl-text: var(--color-text);
  --rl-muted: var(--color-text-muted);
  --rl-line: var(--color-border);
  --rl-accent: var(--color-primary);
  --rl-on-accent: var(--color-on-primary);
  --rl-focus: var(--color-focus);
  --rl-font: var(--font-body);
  --rl-font-heading: var(--font-heading);
  --rl-radius: var(--radius-md);
}
```

Embedded, the page paints no ground of its own (`--rl-bg` is for the standalone file) and shows
no theme switch: the host owns light and dark.

Local file or embedded, never published to a hosted artifact: the lists carry client content.
