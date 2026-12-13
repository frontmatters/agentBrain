---
name: brain-explain
description: >-
  Render an agentBrain markdown note into a themed, self-contained HTML explainer (one source, swappable theme, enforced norms). Use to explain something visually, like a whiteboard sketch or a magazine article, or to build/regenerate an explainer page or a new theme. Triggers: "leg X visueel uit", "maak een explainer", "render explainer", "explain X visually", "brain-explain", "nieuw theme", "theme new".
---

# brain-explain — themed HTML explainers from markdown

Turns a markdown note (frontmatter + shortcodes + wikilinks) into a readable,
self-contained HTML page. Three layers: **content** (the markdown source, the
source of truth), **theme** (a CSS skin, free to choose), **page** (generated HTML, sugar
that is always regenerable). Quality norms (OKLCH, readable body, no banned patterns)
are enforced for every theme by `scripts/checks/check-explainers.sh`.

This is an **addon** with a CLI; this skill is the discoverable command surface.

## When to use

- You want to explain a concept visually as a standalone, shareable page.
- You want to (re)generate an explainer's HTML after editing its markdown source.
- You want a new personal theme described in one sentence (LLM-generated, norm-checked).

## Invocation

The addon ships at `system/addons/brain-explain/bin/brain-explain`:

```bash
# render a note to stdout, or to <path> with --out (theme: --theme > frontmatter > config > clean-flat)
bash system/addons/brain-explain/bin/brain-explain render <note.md> [--theme <name>] [--out <path>]

# choose the backend explicitly; the prompt is sent to that backend
BRAIN_EXPLAIN_LLM=ollama:<local-model> bash system/addons/brain-explain/bin/brain-explain theme new <name> --prompt "<style>"

# first-run theme setup (LLM check, falls back to copy-clean-flat)
bash system/addons/brain-explain/bin/brain-explain onboard
```

Explainers live in `vault/explainers/<slug>/` (source `index.md` + rendered HTML),
grouped by the MOC at `vault/explainers/index.md`. Themes: `clean-flat` (default),
`editorial`, `whiteboard` in `system/explainers/themes/`, plus your own under
`vault/explainers/themes/`.

## Authoring a note

Frontmatter needs `type: explainer`, a `category` from `system/explainers/categories.txt`,
and a `theme`; an optional `lang:` (or `language:`/`locale:`) sets the page language,
default `en`. Visual structure uses semantic shortcodes (not MDX): `:::layers`,
`:::cards`, `:::flow`, `:::callout`. Unknown shortcodes degrade to a blockquote, so
the source never breaks. Every explainer must be linked in the MOC.

**Language variants.** Put a translation next to the note as `<name>.<lang>.md`
(`index.nl.md` next to `index.md`), with its own frontmatter and `lang: nl`.
`render index.md` then writes one page with one `<article lang>` per language and a
CSS-only language switch next to the light/dark toggle; the rendered note's language
shows first. A sibling only counts when its `lang:` equals the tag in its file name.
Heading ids and `#anchor` links of the second language get a prefix (`#nl-glossary`),
so write in-page links per variant with that variant's own slugs. The explainer
index lists the base note once. Deep-dive loop labels render the same in Dutch:
`**Wat.**`, `**Waarom.**`, `**Waar.**`, `**Hoe.**`, `**Wanneer.**`.

READ `system/explainers/copy-norms.md` BEFORE writing any visible copy and apply it
while drafting, not as a fix-up. It is the single source of truth (STE-derived,
ten mechanical self-check rules: active voice, max 25-word sentences, one term per
concept, no filler). The norm gate enforces rule 6 (punctuation) and warns on
rule 2 (sentence length); the rest are author self-checks per sentence.

## Related

- Norm gate: `scripts/checks/check-explainers.sh`
