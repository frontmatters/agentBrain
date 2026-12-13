---
date: 2026-06-25
type: system
tags: [addon, brain-explain, explainers, themes, renderer]
id: dcd28c16-d870-5b05-950a-ca4040a24385
---

# brain-explain

Turns a markdown note (frontmatter + shortcodes + wikilinks) into a readable,
themed HTML page. Three layers: **content** (markdown source), **theme** (CSS skin,
free), **page** (generated HTML, sugar). Norms (OKLCH, readable body, no banned
patterns) are enforced by `scripts/checks/check-explainers.sh` for every theme.

## Use
- `brain-explain render <note.md> [--theme <name>] [--out <path>]` — render to stdout,
  or to `<path>` with `--out`.
- `BRAIN_EXPLAIN_LLM=ollama:<local-model> brain-explain theme new <name> --prompt "..."` — generate a norm-compliant theme. Choose the backend explicitly; no prompt is sent when it is unset. Only use a cloud model when you intend to send the prompt there.
- `brain-explain onboard` — first-run theme setup.

Personal theme setup and generation honour `AGENTBRAIN_VAULT` when the vault is external.

Themes: `clean-flat` (default), `editorial`, `whiteboard`, plus your own under
`vault/explainers/themes/`. The theme resolves as `--theme`, then the note's `theme:`
frontmatter, then `default_theme` in `vault/explainers/config.json`, then `clean-flat`.
The page's `lang` comes from the note's `lang:`, `language:` or `locale:` frontmatter,
else `en`.

**Language variants.** Put a translation next to the note as `<name>.<lang>.md`
(`index.nl.md` next to `index.md`), with its own frontmatter and `lang: nl`.
`render index.md` then writes one page with one `<article lang>` per language and a
CSS-only language switch next to the light/dark toggle; the rendered note's language
shows first. A sibling only counts when its `lang:` equals the tag in its file name.
Heading ids and `#anchor` links of the second language get a prefix (`#nl-glossary`),
so write in-page links per variant with that variant's own slugs. The explainer
index lists the base note once. Deep-dive loop labels render the same in Dutch:
`**Wat.**`, `**Waarom.**`, `**Waar.**`, `**Hoe.**`, `**Wanneer.**`.
