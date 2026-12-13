---
name: brief
description: Explain a decision the owner has to make in plain language, like an engineer briefing a manager - what it is, what was found, the options in a plain-language table, what each costs, an honest caveat about what the evidence does not prove, and one line of advice followed by the choice. Use automatically whenever you put a real choice to the owner, and on request - "leg uit als manager", "explain it like I'm a manager", "brief", "in gewone taal", "plain language". Hands off to brain-explain for a page and to decision-page for clickable options.
---

# brief: a decision the owner can take without translating

Agents report in their own language: hashes, flags, scores, file paths. The owner
then has to translate before deciding, and the honest caveats get lost on the
way. A brief puts the decision first and keeps the evidence honest, in the
language of the conversation.

## When to use

- **Automatically**, whenever you put a real choice to the owner: something the
  owner must decide, not something you may decide yourself under the project's
  conventions.
- **On request**: "leg uit als manager", "explain it like I'm a manager",
  "brief", "in gewone taal", "plain language".
- **Not** for progress reports without a decision, and not as a replacement for
  the technical report: the brief comes after it, or instead of it when the
  owner asks.

## The six parts

Per decision, in this order. Each part is a short paragraph or a table, never a
wall of text.

### 1. What it is
Two or three sentences without jargon. A technical term is allowed only with a
plain explanation in the same sentence.

### 2. What we found
The cause, not the symptom. What went wrong or what the measurement showed.

### 3. The options
A table with plain-language columns ("how good", "what it costs", "risk"). When
a number in it needs explaining, add one legend line under the table. Put your
recommended option first.

### 4. What it costs
Time, storage, money, functions that are lost, and whether it can be undone
(and how fast).

### 5. Honest caveat
What the numbers do not prove: a small test, an option tuned on the same
questions it is judged on, something not measured, a source you did not check.
Bad news stands as high as good news.

### 6. Advice and decision
One sentence of advice with the reason. Then the choice as a question (in
Claude Code: AskUserQuestion, recommended option first and marked as such).

## Writing rules

- Every claim was measured or read in this session; otherwise write "not
  measured".
- Unverified sources (video transcripts, marketing numbers, names from automatic
  transcription) carry a warning.
- A term from the raw input that the input itself does not explain is not
  translated by feel: say it is unclear, or ask. A plausible guess reads like a
  fact. And never drop an option because its label is unclear: keep it in the
  table, mark the term, and ask about it.
- No reassurance without evidence.
- One screen per decision. Hashes, test counts and paths stay in the technical
  report unless the owner needs them to act.
- Write in the language of the conversation. No emoji.

## Hand-offs

- **"Make it a page"**: write the brief as a note with frontmatter
  (`scripts/new-note.sh`) and render it with `brain-explain`.
- **"Let me click"**, or more than about three related decisions with visual
  consequences: hand off to `decision-page`; the six parts become the content
  per decision.
- **"Go deeper"**: hand off to `deep-dive`.

## Example

A shortened brief about choosing a search model (generic, numbers illustrative):

> **What it is.** Note search should find a note even when you use other words
> than the note does. That depends on the "meaning model" we use.
>
> **What we found.** Half of the misses came from bulk auto-generated notes that
> crowd out your own; the other half from the model.
>
> | Option | How good (new questions in top 3) | Cost | Risk |
> |---|---|---|---|
> | Model B, auto-notes out (advised) | 14 of 18 | 20 min once, 115 MB | low, one config file |
> | Model A, auto-notes out | 12 of 18 | 2 min once | low |
>
> **What it costs.** Auto-generated notes are no longer found by meaning (word
> search still finds them). Undo: one file, three minutes.
>
> **Honest caveat.** Model A wins on the three questions it was tuned on; on
> questions it never saw, Model B is better. 18 questions is a small test.
>
> **Advice.** Model B: best on unseen questions, cheap to undo.
