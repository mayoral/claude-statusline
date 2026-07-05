# claude-statusline — Development Guide

See [`README.md`](./README.md) for what this project is, installation, and configuration. This file is dev-facing guidance for Claude Code when working on the script itself.

## Overview

`statusline-command.sh` reads the status-line JSON payload on stdin and renders four rows of three fixed-width columns (see README for the layout diagram).

It is wired from `~/.claude/settings.json` via `statusLine.command: "bash /path/to/claude-statusline/statusline-command.sh"` (see README's Installation section). Beware: `~/.claude/settings.json` (and other files under `~/.claude/`) may be symlinks into a dotfiles repo — resolve with `readlink -f` before editing them.

## Design principles

1. **Readability first.** The script should read like well-written Ruby: small named helper functions (cells work like Rails partials/helpers), a declarative layout block at the bottom, no positional variable soup, no clever-but-cryptic tricks.
2. **DRY.** Every repeated pattern gets a named function. One source of truth per concern.

Performance improvements are welcome only when they maintain or improve readability (current full render: ~55 ms; it runs async with ~300 ms throttling, so this is never the priority).

## Architecture

- **Input parsing** — one `jq` call `eval`'d into shell variables via `@sh`. Two jq defs do the math that shell does badly:
  - `pct` rounds percentages to integers there because bash's builtin `printf '%.0f'` rejects `.`-decimals under the `es_ES` locale (macOS bash 3.2 fixes the locale at startup, so `LC_ALL=C printf` does not help).
  - `remaining` converts `resets_at` (ISO 8601 with optional fractional seconds / `+00:00`, or epoch seconds/milliseconds) into seconds-until-reset using `fromdateiso8601`/`now`, avoiding BSD `date -jf` quirks (parsing UTC as local time was a real bug).
- **Git info** — exactly two git invocations, both with `--no-optional-locks`:
  - `rev-parse --path-format=absolute --git-dir --git-common-dir --show-toplevel`: a linked worktree is detected because `--git-dir` points inside `.git/worktrees/` while `--git-common-dir` points to the main `.git` (works even when the session starts inside the worktree).
  - `status --porcelain=v2 --branch | head -10`: branch name (`(detached)` → short SHA fallback), ahead/behind (`# branch.ab`), and dirtiness (first non-`#` line). Headers always come first, so `head -10` is enough.
- **Cells** — each `*_cell()` function renders one fragment and returns nothing when its data is absent; guards live inside the cell, never at the call site.
- **Layout** — the `row` calls at the bottom of the script declare the whole grid; `row` composes three padded columns and drops blank rows; `print_rows` joins with newlines. Reordering the status line means editing four self-explanatory lines.
- **Rendering primitives** — `clr`, `label`, `repeat` (Ruby's `str * n`), `pad_col` (ANSI-aware padding via an extglob substitution — requires `shopt -s extglob`; overflowing content gets one separating space), `progress_bar`, `fmt_num`, `fmt_duration`, `fmt_remaining`.
- The script is **bash** (`#!/usr/bin/env bash`), not POSIX sh: it relies on `local`, arrays, process substitution and extglob. Every function declares its variables `local`.

## Testing

Run the suite with `bats test/` (requires [bats-core](https://github.com/bats-core/bats-core); no companion libraries like bats-assert are used). `test/statusline.bats` holds one `@test` per scenario; `test/test_helper.bash` holds the shared assertion helpers (`assert_contains`, `assert_match`, ...) and payload builders (`run_statusline`, `json_cwd`, `git_repo`), loaded via `load test_helper`. Each git-related test builds its own throwaway repo under `$BATS_TEST_TMPDIR`, which bats creates and cleans up per test automatically. Add new scenarios by adding another `@test` block.

Scenarios covered: main checkout (clean and dirty), linked worktree (`wt:` cell and `@sha` branch), a clone with a local commit (`↑1`), a non-git directory, `resets_at` as ISO with fractional seconds and as epoch ms, a past `resets_at` (countdown disappears), missing JSON fields (cells vanish without errors), the `jq`-required error message, and `bash -n` syntax. The decimal-comma locale test (`es_ES.UTF-8`) uses bats' `skip` when that locale isn't installed on the machine — it's what originally exposed the `printf` bug, so don't delete it just because it's often skipped elsewhere.
