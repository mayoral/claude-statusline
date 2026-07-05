# claude-statusline

A custom status line for [Claude Code](https://claude.com/claude-code), rendered by a single bash script from the JSON payload Claude Code feeds it on stdin.

It packs everything you'd want at a glance into four compact rows:

```
Context bar      | Model    | 5h rate limit
Project dir      | Version  | 7d rate limit
Lines changed    | Worktree | Git branch
Session duration | Tokens   | Cost
```

- **Context bar** — a colored progress bar for context-window usage (green/yellow/red).
- **Rate limits** — 5-hour and 7-day usage bars, each with a `(2d 3h)`-style countdown to reset.
- **Git info** — current branch (or `@sha` when detached), dirty marker (`*`), ahead/behind arrows (`↑`/`↓`), and a `wt:` cell when you're in a linked worktree.
- **Session stats** — lines added/removed, input/output tokens, wall-clock and API duration, running cost in USD.

Everything is optional: any field missing from the input JSON simply omits its cell instead of printing blank or erroring.

## Requirements

- `bash` (uses `local`, arrays, process substitution and `extglob` — not POSIX sh)
- [`jq`](https://jqlang.org/) — **required**; without it the status line is replaced by a one-line error telling you to install it
- `git` (optional — git cells just disappear outside a repo)

## Installation

Point Claude Code's `statusLine.command` at the script in your `~/.claude/settings.json`:

```json
{
  "statusLine": {
    "command": "bash /path/to/claude-statusline/statusline-command.sh"
  }
}
```

Restart Claude Code (or start a new session) and the status line will appear at the bottom of the terminal.

## Configuration

A handful of constants at the top of `statusline-command.sh` control layout:

| Variable     | Meaning                              | Default |
|--------------|---------------------------------------|---------|
| `COL1_W`     | Width of the first column             | `40`    |
| `COL2_W`     | Width of the second column            | `40`    |
| `CTX_BAR_W`  | Width of the context-window bar       | `25`    |
| `RATE_BAR_W` | Width of each rate-limit bar          | `20`    |

Colors are plain ANSI escape variables (`WHITE`, `CYAN`, `BLUE`, `YELLOW`, `GREEN`, `RED`, `RST`) declared just below the configuration block — edit them directly to retheme.

## Preview it locally

You don't need a live Claude Code session to see the status line — pipe a synthetic payload straight into the script:

```bash
echo '{"model":{"display_name":"Fable 5"},"context_window":{"used_percentage":42.7,"total_input_tokens":1234567,"total_output_tokens":45678},"workspace":{"current_dir":"'$PWD'","project_dir":"'$PWD'"},"rate_limits":{"five_hour":{"used_percentage":63.5,"resets_at":"2099-01-01T00:00:00Z"}},"cost":{"total_lines_added":120,"total_lines_removed":34,"total_cost_usd":3.456,"total_duration_ms":5400000,"total_api_duration_ms":840000},"version":"2.0.14"}' \
  | bash statusline-command.sh
```

Tweak the JSON to try other scenarios (a `seven_day` rate limit, a detached `HEAD`, missing fields, etc.).

## Running the test suite

Requires [bats-core](https://github.com/bats-core/bats-core) (`brew install bats-core`):

```bash
bats test/
```

It covers clean/dirty repos, linked worktrees, ahead/behind counts, non-git directories, rate-limit reset parsing, missing fields, and the `jq`-required error message.

## License

[MIT](./LICENSE)

## Contributing

See [`CLAUDE.md`](./CLAUDE.md) for the architecture notes and design principles.
