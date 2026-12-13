---
profile: research
summary: Reports and analyses. Evidence is a verifiable source for every claim.
artifacts: SOURCES.md
commit_type: docs
checks: headings, links, words
---

# Profile: research

The product is a document whose claims must hold up. Every factual claim points to a source in
`SOURCES.md`; facts, inferences and opinions are kept apart.

`SOURCES.md` lists each source once: id, title, author or publisher, date, URL or location, date
accessed, and a one-line note on reliability.

## researcher

- Prefer primary sources (data, papers, official documents) over summaries; record the date of
  every source and of your access.
- When sources disagree, report both and what would settle the question.
- Add every source you use to `SOURCES.md`.

## planner

- One plan per question or section. Must-haves name the questions the section must answer.
- Must-haves include: "every factual claim cites a source in SOURCES.md" and "no source older
  than <limit>" when freshness matters.
- A final plan of the milestone checks the whole document for contradictions between sections.

## executor

- Cite inline with the source id, e.g. `[S3]`, next to the claim it supports.
- Mark inferences and opinions explicitly ("this suggests", "we estimate"). Never present an
  inference as a sourced fact.
- Copy numbers exactly as the source gives them, with units and dates.
- One commit per task: `docs(phase-N): <task>`.

## verifier

- Sample at least five claims per section (all of them if fewer): each must cite an id present
  in `SOURCES.md`, and the source must support it. Check reachable sources with a command (e.g.
  fetch the URL) and quote the supporting passage.
- Every number is checked against its source.
- An unsupported or miscited claim is FAIL.

## debugger

- A "bug" is an unsupported claim, a miscitation, a wrong number or a contradiction between
  sections. Trace it to the source, correct the claim or the citation, and re-check the section.

## escalation

- When the evidence does not support the conclusion the plan expects, say so: propose the
  conclusion the sources do support, and return `status: escalate` if it changes a must-have.

## acceptance

- Scripts check that each question named in the phase's must-haves has a section, that every
  claim marker cites an entry of `SOURCES.md`, and that source dates respect any freshness limit.
- Whether a conclusion follows from its sources is a `rubric:` line.

## reviewer

- Check that each conclusion follows from the cited sources, that counter-evidence is
  mentioned, and that numbers match their sources. Open two or three sources to spot-check.
- Flag claims without a source and sources that do not say what is claimed (must-fix).
