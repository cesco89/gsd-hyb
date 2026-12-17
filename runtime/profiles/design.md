---
profile: design
summary: Visual design expressed as files (SVG, CSS, layouts, tokens). Evidence is format and token checks plus a rubric scored on rendered output.
artifacts: DESIGN_TOKENS.json, ASSETS.md, ART_BIBLE.md
commit_type: design
checks: links, assets
---

# Profile: design

Design work here is what can be written as files: SVG, CSS, layout code, design tokens, asset
specifications. Two shared files keep it consistent:

- `DESIGN_TOKENS.json`: colours, typography, spacing, radii — the only values designs may use.
- `ASSETS.md` (project root): a Markdown table with the columns `Id | Path | Size | Format |
  Status | Reference | Used in`. `Size` is `WIDTHxHEIGHT` in pixels, `Format` is `png`, `jpg`,
  `webp`, `gif` or `svg`; `Reference` names the approved images a new asset must match. `Status`
  is `planned` (no file yet), `draft` (a file that still needs work or a decision), `ready` (its
  maker checked it and found it good) or `approved` (the user said so). The `assets` check of
  precheck verifies every row that is not `planned` (file present, size, format).

**Raster images.** With `artist=on` in `.agents/gsd-hyb/config`, the native subagent
`gsd-hyb-artist` generates them (`generate_image`). Without it, a task that needs a raster image is
a `checkpoint:human-verify` task: the user provides the file, and the agents check it against
`ASSETS.md`. Projects with generated images also keep `ART_BIBLE.md` at the root: style in words,
palette (token names), each recurring character or object with its distinguishing features and its
approved reference images, a prompt prefix used for every generation, and a do/don't list.

## researcher

- Collect references (style, comparable products) and constraints: platforms, sizes,
  accessibility (contrast, minimum text size), brand rules.
- Propose the first `DESIGN_TOKENS.json` values with their rationale.

## planner

- The first design plan creates `DESIGN_TOKENS.json` and `ASSETS.md` when missing.
- With `artist=on`, a plan whose tasks produce raster images gets `agent: artist` in its
  frontmatter (one plan = images only; code or layout work goes in another plan). Without it, those
  tasks are `checkpoint:human-verify` tasks for the user.
- Images need references first: the first image plan writes `ART_BIBLE.md`, generates the
  reference sheets (each character, key style frames) and ends with a `checkpoint:human-verify`
  task where the user approves them (status `approved` in `ASSETS.md`). Later image plans depend on
  it and list those references in each asset's `Reference` column; their images end as `ready`.
- An image task's `<verify>` is the precheck command for assets, e.g.
  `python .agents/gsd-hyb/tools/asset.py check ASSETS.md .`, plus `rubric:` lines for the look.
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
- Generated images: open each new asset next to the references its `ASSETS.md` row names and
  score consistency with `ART_BIBLE.md` (features, palette, style) from 1 to 5; under 4 fails the
  asset. An asset still `draft` after the artist's retries needs the user's decision: report it.
  A `ready` one needs none.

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

## artist

- Every prompt starts with the art bible's prompt prefix; name the distinguishing features of
  the character or object again in each prompt, even with references.
- Pass the approved references of the asset (its `Reference` column) as `ImagePaths`; never use
  an image that is not `approved` as a reference.
- Place every image with the gsd-hyb `asset` command at the size and format of its row; keep
  text out of generated images (add text in layout files instead).
- At most 2 regenerations per asset; record each attempt's prompt in the summary.
