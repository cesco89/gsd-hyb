# Changelog

All notable changes to gsd-hyb. Versions follow [Semantic Versioning](https://semver.org/).
The plan for upcoming versions is in [docs/ROADMAP.md](docs/ROADMAP.md).

## [Unreleased]

### Added
- `docs/ROADMAP.md`: plan for profiles, quality levels, new roles and benchmarks (v1.1 → v1.2).
- `check-anchors [--dir <path>]`: checks that every anchor in `patches.txt` exists exactly once in a
  GSD tree. `detect --remote` runs it against the upstream repository (`gsd.upstream_anchors`).
- `tests/parity.sh`: runs the PowerShell and bash scripts on two copies of a GSD tree and checks
  that they write identical files and print the same output.

### Fixed
Differences between the two scripts found by the new parity test:
- bash `detect --remote` printed an empty `gsd.upstream_version` when upstream could not be read;
  it now prints `unreachable`, like PowerShell.
- `apply` and `verify` list files in the same order in both scripts (sorted by path, then deletions).
- PowerShell wrote a newline into an empty backup `created.txt`; bash wrote an empty file.
- PowerShell error lines for patches that cannot be applied now use the bash format
  (`block|file|anchor: reason`), and a missing agent file reports `missing file` instead of a
  localized .NET exception.
- `init-config` reports the existing config as `.agents/gsd-hyb/config`, not as an absolute path.

Other fixes:
- A refused `apply` (patch errors) no longer copies the runtime into `.agents/gsd-hyb/`: it now
  writes nothing, as its message says.

## [1.0.0] - 2026-12-12

Initial release: GSD install, per-role routing (Gemini native subagents / Claude via `claude -p`),
presets A/B/C (C default), billing setup without handling keys, backups and restore, worktree
sync and cleanup, GSD-style automatic commits, PowerShell and bash runtimes with identical output.
