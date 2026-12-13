---
profile: design
summary: Visual design expressed as files (SVG, CSS, layouts, tokens). Evidence is format and token checks plus a rubric scored on rendered output.
artifacts: DESIGN_TOKENS.json, ASSETS.md
commit_type: design
checks: links
---

# Profile: design

Design work here is what can be written as files: SVG, CSS, layout code, design tokens, asset
specifications. Two shared files keep it consistent:

- `DESIGN_TOKENS.json`: colours, typography, spacing, radii — the only values designs may use.
- `ASSETS.md`: every asset with its id, path, size, format and where it is used.

Raster illustrations need an image generation agent. Until the project has one, a task that needs
a raster image is a `checkpoint:human-verify` task: the user provides the file, and the agents
check it against `ASSETS.md`.

## researcher

- Collect references (style, comparable products) and constraints: platforms, sizes,
  accessibility (contrast, minimum text size), brand rules.
- Propose the first `DESIGN_TOKENS.json` values with their rationale.

## planner

- The first design plan creates `DESIGN_TOKENS.json` and `ASSETS.md` when missing.
- Must-haves are checkable: sizes and formats from `ASSETS.md`, "only colours from
  DESIGN_TOKENS.json", contrast ratios, plus rubric criteria with thresholds for the look.

## executor

- Use token values only; never hard-code a colour, font or spacing that is not a token.
- Add every new asset to `ASSETS.md` in the same task.
- Render what you made (e.g. a screenshot or a PNG export by command) when a rubric criterion
  needs to be judged by eye, and save it where the plan says.
- One commit per task: `design(phase-N): <task>`.

## verifier

- Check formats and sizes with commands (e.g. parse each SVG, read image dimensions) against
  `ASSETS.md`; search the files for colour, font and size values that are not tokens.
- Check contrast ratios for text colours.
- Score rubric criteria from 1 to 5 by looking at the rendered output; cite the file for each
  score. A criterion under its threshold fails the phase.

## debugger

- A "bug" is a failed format, size, token or contrast check, or a rubric score under threshold.
  Fix the source file, re-render, re-check.

## escalation

- When the tokens or the brand rules cannot satisfy a must-have (e.g. contrast), propose token
  changes with their impact on existing assets; return `status: escalate`.

## acceptance

- Scripts check formats, sizes and file names against `ASSETS.md`, and that colours and fonts
  come from `DESIGN_TOKENS.json`; contrast ratios have a threshold.
- The look itself is a `rubric:` line with a 1-5 threshold per criterion.

## reviewer

- Check consistency across screens or assets: spacing, alignment, type scale, colour use,
  states (hover, empty, error), and accessibility (contrast, text size, alt text).
- Every finding names the file and the token or value that should be used instead.
