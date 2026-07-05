#!/usr/bin/env bats
# Test suite for statusline-command.sh.
#
# Plain bats-core — no companion libraries (bats-assert, bats-file, ...)
# required. Assertion helpers and payload builders live in test_helper.bash.
#
# Run with: bats test/statusline.bats  (or just `bats test/`)

load test_helper

setup() {
  FULL_PAYLOAD='{"model":{"display_name":"Fable 5"},"context_window":{"used_percentage":42.7,"total_input_tokens":1234567,"total_output_tokens":45678},"workspace":{"current_dir":"/tmp","project_dir":"/tmp"},"rate_limits":{"five_hour":{"used_percentage":63.5,"resets_at":"2099-01-01T00:00:00Z"}},"cost":{"total_lines_added":120,"total_lines_removed":34,"total_cost_usd":3.456,"total_duration_ms":5400000,"total_api_duration_ms":840000},"version":"2.0.14"}'
}

@test "syntax: bash -n succeeds" {
  run bash -n "$SCRIPT"
  [ "$status" -eq 0 ]
}

@test "missing fields: empty payload produces empty output" {
  out=$(run_statusline '{}')
  [ -z "$out" ]
}

@test "full payload: shows model and version" {
  out=$(run_statusline "$FULL_PAYLOAD")
  assert_contains "$out" "Model: Fable 5"
  assert_contains "$out" "Version: 2.0.14"
}

@test "full payload: shows context percentage" {
  out=$(run_statusline "$FULL_PAYLOAD")
  assert_match "$out" 'Context.*43%'
}

@test "full payload: shows 5h rate percentage" {
  out=$(run_statusline "$FULL_PAYLOAD")
  assert_match "$out" '5h:.*64%'
}

@test "full payload: shows token counts" {
  out=$(run_statusline "$FULL_PAYLOAD")
  assert_contains "$out" "in: 1.2M"
  assert_contains "$out" "out: 45.6k tokens"
}

@test "full payload: shows added/removed lines" {
  out=$(run_statusline "$FULL_PAYLOAD")
  assert_contains "$out" "+120"
  assert_contains "$out" "-34 lines"
}

@test "full payload: shows cost" {
  out=$(run_statusline "$FULL_PAYLOAD")
  assert_contains "$out" "cost: \$3.46"
}

@test "full payload: shows session duration" {
  out=$(run_statusline "$FULL_PAYLOAD")
  assert_contains "$out" "session: 1h 30m (api: 14m 0s)"
}

@test "clean repo: shows branch, no dirty marker" {
  dir="$BATS_TEST_TMPDIR/clean"
  git_repo "$dir" >/dev/null
  out=$(run_statusline "$(json_cwd "$dir")")
  assert_contains "$out" "branch: main"
  assert_not_contains "$out" "main*"
}

@test "dirty repo: shows dirty marker" {
  dir="$BATS_TEST_TMPDIR/dirty"
  git_repo "$dir" >/dev/null
  echo change > "$dir/file.txt"
  out=$(run_statusline "$(json_cwd "$dir")")
  assert_contains "$out" "branch: main*"
}

@test "ahead repo: shows ahead arrow" {
  remote="$BATS_TEST_TMPDIR/remote.git"
  clone="$BATS_TEST_TMPDIR/clone"
  git init -q --bare -b main "$remote" >/dev/null
  git clone -q "$remote" "$clone" >/dev/null 2>&1
  git -C "$clone" -c user.email=test@example.com -c user.name=Test commit -q --allow-empty -m first
  git -C "$clone" push -q origin main
  git -C "$clone" -c user.email=test@example.com -c user.name=Test commit -q --allow-empty -m second
  out=$(run_statusline "$(json_cwd "$clone")")
  assert_contains "$out" "↑1"
}

@test "worktree: shows wt cell and detached-HEAD sha" {
  main="$BATS_TEST_TMPDIR/wtmain"
  wt="$BATS_TEST_TMPDIR/wt-linked"
  git_repo "$main" >/dev/null
  git -C "$main" worktree add -q --detach "$wt"
  out=$(run_statusline "$(json_cwd "$wt")")
  assert_contains "$out" "wt: wt-linked"
  assert_match "$out" 'branch: @[0-9a-f]{7}'
}

@test "non-git dir: no branch or worktree cell" {
  dir="$BATS_TEST_TMPDIR/nogit"
  mkdir -p "$dir"
  out=$(run_statusline "$(json_cwd "$dir")")
  assert_not_contains "$out" "branch:"
  assert_not_contains "$out" "wt:"
}

@test "resets_at ISO with fractional seconds: shows countdown" {
  out=$(run_statusline '{"rate_limits":{"five_hour":{"used_percentage":10,"resets_at":"2099-01-01T00:00:00.123Z"}}}')
  assert_match "$out" '5h:.*\([0-9]+d [0-9]+h\)'
}

@test "resets_at as epoch ms: shows countdown" {
  out=$(run_statusline '{"rate_limits":{"seven_day":{"used_percentage":20,"resets_at":9999999999999}}}')
  assert_match "$out" '7d:.*\([0-9]+d [0-9]+h\)'
}

@test "resets_at in the past: no countdown" {
  out=$(run_statusline '{"rate_limits":{"five_hour":{"used_percentage":10,"resets_at":"2000-01-01T00:00:00Z"}}}')
  assert_contains "$out" "5h:"
  assert_not_contains "$out" "("
}

@test "jq missing: shows an install error instead of a status line" {
  bindir="$BATS_TEST_TMPDIR/bin-no-jq"
  mkdir -p "$bindir"
  for c in cat git awk head basename bash; do
    ln -s "$(command -v "$c")" "$bindir/$c"
  done
  out=$(printf '%s' '{}' | PATH="$bindir" "$SCRIPT")
  assert_contains "$out" "jq is required"
  assert_contains "$out" "brew install jq"
}

@test "locale es_ES: percentage rounds without crashing" {
  if ! locale -a 2>/dev/null | grep -qi '^es_ES'; then
    skip "es_ES.UTF-8 locale not installed on this machine"
  fi
  out=$(strip_ansi "$(printf '%s' '{"context_window":{"used_percentage":63.5}}' | LC_ALL=es_ES.UTF-8 "$SCRIPT")")
  assert_match "$out" 'Context.*64%'
}
