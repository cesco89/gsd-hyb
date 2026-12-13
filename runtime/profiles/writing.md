---
profile: writing
summary: Prose (fiction, documentation, scripts, game text). Evidence is objective checks plus a rubric scored with quotations.
artifacts: STYLE.md, GLOSSARY.md, CONTINUITY.md
commit_type: content
checks: words, headings, links, banned
---

# Profile: writing

Text cannot be "run", so quality is made checkable in two ways: **objective checks** (structure,
length, required elements, terms, links) and a **rubric** whose every score cites the passage
that justifies it. Three shared files keep the work consistent across plans, agents and models:

- `STYLE.md`: audience, voice, tense, person, tone, formatting rules, words to avoid.
- `GLOSSARY.md`: names, terms and their exact spelling and meaning.
- `CONTINUITY.md` (narrative work): facts established so far — characters, places, timeline,
  states and flags — with the file where each was established.

## researcher

- Establish the audience, purpose and register; find comparable works or reference documents and
  note what to borrow and what to avoid.
- Collect the terminology the text must use, with sources. Propose the first version of
  `STYLE.md` and `GLOSSARY.md` content in your research report.

## planner

- If `STYLE.md` or `GLOSSARY.md` is missing, the first plan of the first writing phase creates
  them (and `CONTINUITY.md` for narrative work).
- Must-haves are checkable. Write them as:
  - objective criteria: length range, required sections or scenes, required terms, forbidden
    terms, links or references that must resolve;
  - rubric criteria with a threshold, e.g. "voice matches STYLE.md: score >= 4/5". Never
    "well written" or "engaging" without a rubric and a threshold.
- One plan covers one coherent unit (a chapter, a section, a set of scenes) and names its files.
- Each task's `<verify>` is a command when the check is objective (e.g. a word count) or
  `rubric: <criterion>` when it is a judgement (precheck leaves those to the verifier).

## executor

- Read `STYLE.md`, `GLOSSARY.md` and `CONTINUITY.md` before writing.
- When you introduce a name, term or fact, add it to `GLOSSARY.md` or `CONTINUITY.md` in the same
  task. Never contradict them; if the plan requires it, stop and report a checkpoint.
- Self-check every task against its must-haves before committing: run the objective checks and
  re-read the rubric criteria.
- One commit per task: `content(phase-N): <task>`.
- The summary lists the objective checks with their output, and for each rubric criterion one
  quotation that shows it is met.

## verifier

- Run every objective check yourself (e.g. word counts with a command, a search for forbidden
  terms, a check that every link or reference resolves).
- Score each rubric criterion from 1 to 5. Every score cites a short quotation (with file and
  line) as evidence. A score without a quotation does not count.
- Check consistency: search the new text for every name and term in `GLOSSARY.md` and
  `CONTINUITY.md` and report any contradiction as FAIL.
- A criterion under its threshold, or any contradiction, fails the phase.

## debugger

- A "bug" is a failed objective check, a rubric score under its threshold, or a contradiction
  with `GLOSSARY.md` or `CONTINUITY.md`.
- Find where it comes from (often an earlier plan or an outdated `CONTINUITY.md` entry), fix the
  smallest amount of text, then re-run every check of the affected files.

## escalation

- Typical blocking problems: contradictory requirements in the plans, a plot or structure that
  cannot satisfy every must-have, a style guide that conflicts with the audience.
- Propose two or three concrete options with what each changes, then return `status: escalate`
  unless one option is clearly within the existing plan.

## acceptance

- Scripts for the objective criteria: word or length ranges, required sections or headings,
  required and forbidden terms, links and references that must resolve.
- Judgement criteria (voice, clarity, pacing) become `rubric:` lines with a 1-5 threshold.

## reviewer

- Read as the intended reader: unclear passages, jumps in logic, terms used before they are
  explained, tone that breaks `STYLE.md`, contradictions with `GLOSSARY.md` or `CONTINUITY.md`.
- Every finding quotes the passage (file and line) and proposes the rewritten sentence.
