#!/usr/bin/env bash
# Claude Code status line — four rows, three fixed-width columns:
#
#   Context bar      | Model    | 5h rate limit
#   Project dir      | Version  | 7d rate limit
#   Lines changed    | Worktree | Git branch
#   Session duration | Tokens   | Cost
#
# Principles: readability first, DRY. Each cell is a small function that
# renders nothing when its data is absent; the layout lives at the bottom.

shopt -s extglob

input=$(cat)

# =====================
# Configuration
# =====================
COL1_W=40
COL2_W=40
CTX_BAR_W=25
RATE_BAR_W=20

# =====================
# ANSI colors
# =====================
RST="\033[0m"
WHITE="\033[37m"
CYAN="\033[36m"
BLUE="\033[34m"
YELLOW="\033[33m"
GREEN="\033[32m"
RED="\033[31m"

# =====================
# Input parsing (single jq call)
# =====================
# pct: percentage rounded to an integer ("" when absent). Rounding happens in
#      jq because bash's printf '%.0f' rejects "." under the es_ES locale.
# remaining: seconds until a reset timestamp ("" when absent/unparseable).
#      Accepts ISO 8601 (fractional seconds and +00:00 normalised) or epoch
#      seconds/milliseconds.
command -v jq >/dev/null || { printf 'jq is required for this status line — install it (brew install jq) and restart Claude Code'; exit 0; }

eval "$(echo "$input" | jq -r '
  def pct: if . == null then "" else round end;
  def remaining:
    ( if type == "number" then (if . > 32503680000 then . / 1000 else . end)
      elif type == "string" then (sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | try fromdateiso8601 catch null)
      else null
      end ) as $epoch
    | if $epoch == null then "" else ($epoch - now | floor) end;

  @sh "model=\(.model.display_name // "")",
  @sh "used_pct=\(.context_window.used_percentage | pct)",
  @sh "cwd=\(.workspace.current_dir // .cwd)",
  @sh "project_dir=\(.workspace.project_dir // "")",
  @sh "rate_5h_pct=\(.rate_limits.five_hour.used_percentage | pct)",
  @sh "rate_5h_rem=\(.rate_limits.five_hour.resets_at | remaining)",
  @sh "rate_7d_pct=\(.rate_limits.seven_day.used_percentage | pct)",
  @sh "rate_7d_rem=\(.rate_limits.seven_day.resets_at | remaining)",
  @sh "lines_added=\(.cost.total_lines_added // "")",
  @sh "lines_removed=\(.cost.total_lines_removed // "")",
  @sh "input_tokens=\(.context_window.total_input_tokens // "")",
  @sh "output_tokens=\(.context_window.total_output_tokens // "")",
  @sh "total_cost=\(.cost.total_cost_usd // "")",
  @sh "total_duration=\(.cost.total_duration_ms // "")",
  @sh "api_duration=\(.cost.total_api_duration_ms // "")",
  @sh "version=\(.version // "")"
' 2>/dev/null)"

# =====================
# Render primitives
# =====================

# Colored text: clr <color> <text>
clr() { printf '%b%s%b' "$1" "$2" "$RST"; }

# "name: value" pair: label <name> <value> [value_color]
label() { printf '%b%s:%b %s' "$WHITE" "$1" "$RST" "$(clr "${3:-$RST}" "$2")"; }

# repeat <string> <count> — like Ruby's `str * count`
repeat() {
  local out="" i
  for (( i = 0; i < $2; i++ )); do out+=$1; done
  printf '%s' "$out"
}

# Pad content to a fixed width, ignoring ANSI codes; overflowing content gets
# a single separating space instead of gluing to the next column.
pad_col() {
  local content=$1 target_w=$2
  local visible=${content//$'\e'\[*([0-9;])m/}
  local pad=$(( target_w - ${#visible} ))
  if (( pad > 0 )); then
    printf '%b%*s' "$content" "$pad" ""
  else
    printf '%b ' "$content"
  fi
}

# Progress bar colored by threshold: green < 50 <= yellow < 80 <= red
progress_bar() {
  local pct=${1:-0} width=${2:-12}
  local filled=$(( pct * width / 100 ))
  (( filled > width )) && filled=$width
  local color=$GREEN
  (( pct >= 50 )) && color=$YELLOW
  (( pct >= 80 )) && color=$RED
  printf '%b%s%s%b' "$color" "$(repeat '━' "$filled")" "$(repeat '─' $(( width - filled )))" "$RST"
}

# Labeled progress bar: labeled_bar <label> <pct> <bar_width>
labeled_bar() { printf '%s %s %3s%%' "$(clr "$WHITE" "$1:")" "$(progress_bar "$2" "$3")" "$2"; }

# 1234567 → "1.2M", 12345 → "12.3k"
fmt_num() {
  local n=$1
  [ -z "$n" ] && return 0
  if (( n >= 1000000 )); then printf '%d.%dM' $(( n / 1000000 )) $(( n % 1000000 / 100000 ))
  elif (( n >= 1000 )); then printf '%d.%dk' $(( n / 1000 )) $(( n % 1000 / 100 ))
  else printf '%d' "$n"; fi
}

# 5400000 (ms) → "1h 30m"
fmt_duration() {
  local ms=$1
  [ -z "$ms" ] && return 0
  local secs=$(( ms / 1000 ))
  if (( secs >= 3600 )); then printf '%dh %dm' $(( secs / 3600 )) $(( secs % 3600 / 60 ))
  elif (( secs >= 60 )); then printf '%dm %ds' $(( secs / 60 )) $(( secs % 60 ))
  else printf '%ds' "$secs"; fi
}

# Seconds until a reset → "(2d 3h)" / "(7h 56m)"; nothing when absent or past
fmt_remaining() {
  local secs=${1:-0}
  (( secs > 0 )) || return 0
  local days=$(( secs / 86400 )) hours=$(( secs % 86400 / 3600 )) mins=$(( secs % 3600 / 60 ))
  if (( days > 0 )); then printf '(%dd %dh)' "$days" "$hours"
  else printf '(%dh %dm)' "$hours" "$mins"; fi
}

# =====================
# Git info
# =====================
# One rev-parse for the repo shape, one status for everything else. In a
# linked worktree --git-dir points inside .git/worktrees/, while
# --git-common-dir keeps pointing to the main .git.

git_worktree="" git_branch="" git_dirty="" git_ahead=0 git_behind=0

read_git_info() {
  local gitdir commondir toplevel sha
  local tag key a b rest

  { read -r gitdir; read -r commondir; read -r toplevel; } < <(
    git -C "$cwd" --no-optional-locks rev-parse \
      --path-format=absolute --git-dir --git-common-dir --show-toplevel 2>/dev/null
  )
  [ -z "$gitdir" ] && return 0
  [ "$gitdir" != "$commondir" ] && git_worktree=$(basename "$toplevel")

  # Headers come first, so the first non-header line means a dirty tree
  while read -r tag key a b rest; do
    case "$tag $key" in
      '# branch.oid')  sha=${a:0:7} ;;
      '# branch.head') git_branch=$a ;;      # "(detached)" when not on a branch
      '# branch.ab')   git_ahead=${a#+}; git_behind=${b#-} ;;
      '# '*)           ;;                    # other headers
      *)               git_dirty=1; break ;;
    esac
  done < <(git -C "$cwd" --no-optional-locks status --porcelain=v2 --branch 2>/dev/null | head -10)

  [ "$git_branch" = "(detached)" ] && git_branch="@$sha"
}

[ -n "$cwd" ] && command -v git >/dev/null && read_git_info

# =====================
# Cells — each renders its fragment, or nothing when the data is absent
# =====================

context_cell() { [ -n "$used_pct" ] && labeled_bar "Context" "$used_pct" "$CTX_BAR_W"; }
model_cell()   { [ -n "$model" ] && label "Model" "$model" "$CYAN"; }
version_cell() { [ -n "$version" ] && label "Version" "$version" "$CYAN"; }
project_cell() { [ -n "$project_dir" ] && clr "$BLUE" "${project_dir/#$HOME/~}"; }

# Rate-limit cell: rate_cell <label> <pct> <remaining_secs>
rate_cell() {
  [ -z "$2" ] && return 0
  printf '%s %s' "$(labeled_bar "$1" "$2" "$RATE_BAR_W")" "$(fmt_remaining "$3")"
}

lines_cell() {
  [ -n "$lines_added$lines_removed" ] || return 0
  printf '%s %s lines' "$(clr "$GREEN" "+${lines_added:-0}")" "$(clr "$RED" "-${lines_removed:-0}")"
}

worktree_cell() { [ -n "$git_worktree" ] && label "wt" "$git_worktree" "$YELLOW"; }

branch_cell() {
  [ -n "$git_branch" ] || return 0
  local cell arrows=""
  cell=$(label "branch" "$git_branch" "$CYAN")
  [ -n "$git_dirty" ] && cell+=$(clr "$RED" "*")
  (( git_ahead > 0 )) && arrows="↑$git_ahead"
  (( git_behind > 0 )) && arrows+="${arrows:+ }↓$git_behind"
  [ -n "$arrows" ] && cell+=" $(clr "$YELLOW" "$arrows")"
  printf '%s' "$cell"
}

session_cell() {
  [ -n "$total_duration" ] || return 0
  local cell
  cell=$(label "session" "$(fmt_duration "$total_duration")")
  [ -n "$api_duration" ] && cell+=" (api: $(fmt_duration "$api_duration"))"
  printf '%s' "$cell"
}

tokens_cell() {
  [ -n "$input_tokens$output_tokens" ] || return 0
  printf '%s %s tokens' "$(label "in" "$(fmt_num "${input_tokens:-0}")")" "$(label "out" "$(fmt_num "${output_tokens:-0}")")"
}

cost_cell() {
  [ -n "$total_cost" ] || return 0
  clr "$YELLOW" "cost: \$$(LC_ALL=C awk -v c="$total_cost" 'BEGIN { printf "%.2f", c }')"
}

# =====================
# Layout — one row() call per status line row; blank rows are dropped
# =====================

rows=()

row() {
  local composed
  composed="$(pad_col "$1" "$COL1_W")$(pad_col "$2" "$COL2_W")$3"
  [ -n "${composed//[[:space:]]/}" ] && rows+=("$composed")
}

print_rows() {
  local IFS=$'\n'
  printf '%s' "${rows[*]}"
}

row "$(context_cell)" "$(model_cell)"    "$(rate_cell "5h" "$rate_5h_pct" "$rate_5h_rem")"
row "$(project_cell)" "$(version_cell)"  "$(rate_cell "7d" "$rate_7d_pct" "$rate_7d_rem")"
row "$(lines_cell)"   "$(worktree_cell)" "$(branch_cell)"
row "$(session_cell)" "$(tokens_cell)"   "$(cost_cell)"
print_rows
