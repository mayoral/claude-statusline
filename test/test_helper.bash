#!/usr/bin/env bash
# Shared helpers for statusline.bats — loaded via `load test_helper`.

shopt -s extglob

SCRIPT="$BATS_TEST_DIRNAME/../statusline-command.sh"

# Strip ANSI color codes, same technique pad_col() uses in the script itself.
strip_ansi() {
  local s=$1
  printf '%s' "${s//$'\e'\[*([0-9;])m/}"
}

# run_statusline <json> — feed a JSON payload to the script, colors stripped
run_statusline() {
  strip_ansi "$(printf '%s' "$1" | "$SCRIPT")"
}

# json_cwd <dir> — minimal payload pointing the script at a given directory
json_cwd() { printf '{"workspace":{"current_dir":"%s"}}' "$1"; }

# git_repo <dir> — init a repo with one commit
git_repo() {
  git init -q -b main "$1"
  git -C "$1" -c user.email=test@example.com -c user.name=Test commit -q --allow-empty -m init
}

# assert_contains <haystack> <needle>
assert_contains() {
  [[ $1 == *"$2"* ]] && return 0
  printf 'expected to contain: %s\ngot: %s\n' "$2" "$1"
  return 1
}

# assert_not_contains <haystack> <needle>
assert_not_contains() {
  [[ $1 != *"$2"* ]] && return 0
  printf 'expected NOT to contain: %s\ngot: %s\n' "$2" "$1"
  return 1
}

# assert_match <haystack> <regex>
assert_match() {
  [[ $1 =~ $2 ]] && return 0
  printf 'expected to match: %s\ngot: %s\n' "$2" "$1"
  return 1
}
