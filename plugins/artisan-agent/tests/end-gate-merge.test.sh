# end-gate.sh (#861): a run with no slice gate goes to main as one PR with no
# boundary question, and the end gate's 'approve, merge and release' answer
# merges it once every check passes, then runs the project's release command.
# Fake `gh`; nothing reaches GitHub.

. "$TESTS_DIR/helpers/run-state.sh"

E="$PLUGIN_ROOT/scripts/end-gate.sh"

. "$TESTS_DIR/helpers/end-gate-run.sh"

export ARTISAN_CHECK_POLL_SECONDS=0 ARTISAN_CHECK_GRACE_SECONDS=0

test_a_run_with_no_slice_gate_is_one_pr_with_no_boundary_question() {
  setup_end '[{"kind": "end"}]'
  product_boundary slice
  assert_eq '{"value":"run","source":"no-slice-gate"}' "$("$E" boundary "$RUN_DIR")"
  local num=
  num=$("$E" open "$RUN_DIR")
  assert_contains "$(jq -r .body "$FAKE_GH_DIR/issue-$num.json")" "One PR per **run**: the run has no slice gate"
  "$E" approve "$RUN_DIR" >/dev/null
  assert_eq 0 "$(state_get '[.decisions[] | select(.kind == "pr-boundary")] | length')"
  cut_all
  assert_eq "run/r1 main" "$(jq -r '"\(.head) \(.base)"' "$FAKE_GH_DIR"/pr-*.json)"
}

release_step() { # the project's release command: it says what it released from
  printf 'end_gate:\n  release_command: git log -1 --format=%%s >>"%s/released"\n' "$TEST_TMPDIR" >>"$PROJECT/.artisan-agent/config.yml"
}

checks() { # pr-number line...: each line is what one `gh pr checks` call reads
  local n=$1
  shift
  printf '%s\n' "$@" >"$FAKE_GH_DIR/pr-checks-$n"
}

GREEN='[{"name":"linux","bucket":"pass"},{"name":"macos","bucket":"pass"},{"name":"extra","bucket":"skipping"}]'
PENDING='[{"name":"linux","bucket":"pass"},{"name":"macos","bucket":"pending"}]'
RED='[{"name":"linux","bucket":"pass"},{"name":"macos","bucket":"fail"}]'

approved_with() { # --merge|--release
  setup_end '[{"kind": "end"}]'
  [ "$1" != --release ] || release_step
  "$E" open "$RUN_DIR" >/dev/null
  "$E" approve "$RUN_DIR" "$1" >/dev/null
  cut_all
}

merges() { grep -c '^pr merge' "$FAKE_GH_DIR/calls" || true; }

test_the_packet_offers_merge_and_release_only_with_a_release_command() {
  setup_end '[{"kind": "end"}]'
  local body=
  body=$("$E" packet "$RUN_DIR")
  assert_contains "$body" "- **approve and merge**"
  assert_not_contains "$body" "merge and release"
  release_step
  body=$("$E" packet "$RUN_DIR")
  assert_contains "$body" "- **approve, merge and release**"
  assert_not_contains "$body" "- **approve and merge**"
}

test_release_is_refused_when_the_project_has_no_release_command() {
  setup_end '[{"kind": "end"}]'
  "$E" open "$RUN_DIR" >/dev/null
  assert_status 6 "$E" approve "$RUN_DIR" --release
  assert_eq open "$("$E" status "$RUN_DIR")"
}

test_approve_merge_and_release_waits_for_every_check_then_merges_and_releases() {
  approved_with --release
  checks 1 "$PENDING" "$PENDING" "$GREEN"
  local out=
  out=$("$E" finish "$RUN_DIR")
  assert_eq 1 "$(merges)"
  assert_eq MERGED "$(jq -r .state "$FAKE_GH_DIR/pr-1.json")"
  [ "$(grep -c '^pr checks' "$FAKE_GH_DIR/calls")" -ge 3 ] || fail "did not wait for the pending check"
  [ -s "$TEST_TMPDIR/released" ] || fail "the release command did not run"
  assert_contains "$out" "Released"
  assert_eq ended "$("$E" status "$RUN_DIR")"
}

test_a_failed_check_merges_and_releases_nothing() {
  approved_with --release
  checks 1 "$RED"
  local out=
  out=$("$E" finish "$RUN_DIR" 2>&1) && fail "finish succeeded over a failed check"
  assert_contains "$out" "macos"
  assert_eq 0 "$(merges)"
  [ ! -f "$TEST_TMPDIR/released" ] || fail "released over a failed check"
  assert_eq approved "$("$E" status "$RUN_DIR")"
}

test_checks_still_running_at_the_limit_merge_nothing() {
  approved_with --merge
  checks 1 "$PENDING"
  local out= rc=0
  out=$("$E" finish "$RUN_DIR" --timeout-minutes 0 2>&1) || rc=$?
  assert_eq 19 "$rc"
  assert_eq 0 "$(merges)"
}

test_a_workflow_run_still_going_on_the_head_holds_the_merge() {
  approved_with --merge
  checks 1 "$GREEN"
  jq -n '{databaseId: 1, status: "in_progress", headSha: "headsha-1"}' >"$FAKE_GH_DIR/run-1.json"
  assert_status 19 "$E" finish "$RUN_DIR" --timeout-minutes 0
  assert_eq 0 "$(merges)"
}

test_a_project_with_workflows_and_no_checks_reported_is_not_merged() {
  approved_with --merge
  mkdir -p "$PROJECT/.github/workflows"
  : >"$PROJECT/.github/workflows/ci.yml"
  local out=
  out=$("$E" finish "$RUN_DIR" 2>&1) && fail "merged with no check reported"
  assert_contains "$out" "no check"
  assert_eq 0 "$(merges)"
}

test_a_failed_release_leaves_the_run_open_and_a_rerun_releases_without_merging_again() {
  approved_with --release
  checks 1 "$GREEN"
  sed -i.bak "s|release_command:.*|release_command: test -f \"$TEST_TMPDIR/fixed\"|" "$PROJECT/.artisan-agent/config.yml"
  local out=
  out=$("$E" finish "$RUN_DIR" 2>&1) && fail "finish succeeded over a failed release"
  assert_contains "$out" "release"
  assert_eq approved "$("$E" status "$RUN_DIR")"
  : >"$TEST_TMPDIR/fixed"
  "$E" finish "$RUN_DIR" >/dev/null
  assert_eq 1 "$(merges)"
  assert_eq ended "$("$E" status "$RUN_DIR")"
}

test_an_early_green_reading_does_not_merge_before_the_grace_period_ends() {
  approved_with --merge
  checks 1 '[{"name":"quick","bucket":"pass"}]' "$RED"
  local out=
  out=$(ARTISAN_CHECK_GRACE_SECONDS=30 "$E" finish "$RUN_DIR" 2>&1) && fail "merged on the first green reading"
  assert_contains "$out" "macos"
  assert_eq 0 "$(merges)"
}

test_checks_that_cannot_be_read_are_not_taken_for_none() {
  approved_with --merge
  checks 1 ERROR
  assert_status 19 "$E" finish "$RUN_DIR" --timeout-minutes 0
  assert_eq 0 "$(merges)"
}
