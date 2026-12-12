#!/usr/bin/env bash
# templates/ci/quarantine-check.sh (#551): the check a project copies to run
# its known-flaky tests without letting them fail it, until they expire.

CHECK="$PLUGIN_ROOT/templates/ci/quarantine-check.sh"

# Tests see a fixed day.
export QUARANTINE_TODAY=2026-06-15

# A test command: writes each argument as a failed test to $QUARANTINE_FAILED
# and exits 1, or exits 0 with no argument.
suite() {
  cat >suite.sh <<'SUITE'
[ $# -gt 0 ] || { echo ran; exit 0; }
printf '%s\n' "$@" >"$QUARANTINE_FAILED"
exit 1
SUITE
}

test_an_expired_entry_fails_the_check_and_a_live_one_does_not() {
  local out=
  printf '# known flaky\n\nlogin times out #12 expires 2026-06-15 slow runner\n' >quarantine.txt
  assert_status 0 "$CHECK" check
  printf 'cart total PROJ-7 expires 2026-06-14 race\n' >>quarantine.txt
  assert_status 1 "$CHECK" check
  out=$("$CHECK" check 2>&1) || true
  assert_contains "$out" "line 4: cart total (PROJ-7) expired on 2026-06-14"
  assert_not_contains "$out" "login times out"
}

test_an_entry_without_an_owner_ticket_or_a_date_fails() {
  local entry=
  for entry in 'a flaky one' 'a expires 2027-01-01' 'a #3' 'a #3 expires soon' 'a #3 expires 2027-13-01'; do
    echo "$entry" >quarantine.txt
    assert_status 1 "$CHECK" check
  done
}

test_a_quarantined_test_runs_but_cannot_fail_the_check() {
  local out=
  suite
  echo 'login times out #12 expires 2026-07-01 slow runner' >quarantine.txt
  out=$("$CHECK" run -- bash suite.sh "login times out") || fail "a live entry failed the check: $out"
  assert_contains "$out" "QUARANTINED login times out #12: failed"
  assert_status 1 "$CHECK" run -- bash suite.sh "login times out" "checkout"
  assert_status 1 "$CHECK" run -- bash suite.sh "login times"
}

test_an_expired_entry_fails_a_green_run_and_excuses_nothing() {
  local out=
  suite
  echo 'cart total #7 expires 2026-01-01' >quarantine.txt
  out=$("$CHECK" run -- bash suite.sh 2>&1) && fail "an expired entry passed"
  assert_contains "$out" "ran"
  assert_status 1 "$CHECK" run -- bash suite.sh "cart total"
}

# Only a named, quarantined failure is excused: a crash names no test.
test_a_failing_command_that_names_no_test_keeps_its_status() {
  echo 'x #1 expires 2027-01-01' >quarantine.txt
  assert_status 3 "$CHECK" run -- sh -c 'exit 3'
  echo x >stale
  assert_status 3 "$CHECK" run --failed stale -- sh -c 'exit 3'
}

test_no_list_quarantines_nothing() {
  suite
  assert_status 0 "$CHECK" check
  assert_status 1 "$CHECK" run -- bash suite.sh x
  assert_status 2 "$CHECK" --list nowhere.txt check
}

# A runner killed part way has tests it never ran, whatever it had named.
test_a_killed_run_is_never_excused() {
  echo 'x #1 expires 2027-01-01' >quarantine.txt
  assert_status 137 "$CHECK" run -- sh -c 'echo x >"$QUARANTINE_FAILED"; kill -9 $$'
}

test_a_day_its_month_does_not_have_is_not_a_date() {
  local day=
  for day in 2099-02-30 2099-04-31; do
    echo "x #1 expires $day" >quarantine.txt
    assert_status 1 "$CHECK" check
  done
}

# #820: the merge gate writes an entry as the CI log names a test; the command
# may name it in another of Playwright's forms.
CI_NAME='tests/save.spec.ts:48 Save v3 › loads a v2 save'

test_an_entry_from_a_playwright_log_line_excuses_the_test_in_any_of_its_name_forms() {
  local name=
  suite
  echo "$CI_NAME #12 expires 2026-07-01 flaky" >quarantine.txt
  for name in "$CI_NAME" \
    'tests/save.spec.ts Save v3 › loads a v2 save' \
    'tests/save.spec.ts › Save v3 › loads a v2 save' \
    'tests/save.spec.ts:51:3 › Save v3 › loads a v2 save' \
    '[chromium] › tests/save.spec.ts:48:3 › Save v3 › loads a v2 save'; do
    assert_status 0 "$CHECK" run -- bash suite.sh "$name"
  done
  assert_status 1 "$CHECK" run -- bash suite.sh 'tests/save.spec.ts:48 Save v3 › loads a v1 save'
  assert_status 1 "$CHECK" run -- bash suite.sh 'tests/load.spec.ts:48 Save v3 › loads a v2 save'
}

# The merge gate cuts a name at 200 bytes and ends it "...".
test_an_entry_cut_short_by_the_merge_gate_excuses_the_full_name() {
  local long= cut=
  suite
  long=$(printf 'x%.0s' {1..250})
  cut="${long:0:197}..."
  echo "a.spec.ts:1 $cut #12 expires 2026-07-01 flaky" >quarantine.txt
  assert_status 0 "$CHECK" run -- bash suite.sh "a.spec.ts:1 $long"
  echo 'loads... #12 expires 2026-07-01 flaky' >quarantine.txt
  assert_status 1 "$CHECK" run -- bash suite.sh 'loads a save'
}

test_check_with_the_commands_names_reports_an_entry_that_matches_none() {
  local out=
  printf 'Listing tests:\n  [chromium] › tests/save.spec.ts:48:3 › Save v3 › loads a v2 save\nTotal: 1 test in 1 file\n' >names.txt
  echo "$CI_NAME #12 expires 2026-07-01 flaky" >quarantine.txt
  assert_status 0 "$CHECK" check --names names.txt
  echo 'tests/save.spec.ts:48 Save v3 › renamed #13 expires 2026-07-01 flaky' >>quarantine.txt
  assert_status 0 "$CHECK" check
  out=$("$CHECK" check --names names.txt 2>&1) && fail "an entry that matches nothing passed"
  assert_contains "$out" "line 2: tests/save.spec.ts:48 Save v3 › renamed (#13) matches no test name in names.txt"
  assert_not_contains "$out" "line 1:"
  assert_status 2 "$CHECK" check --names nowhere.txt
  assert_status 2 "$CHECK" check --names
}

# The cut can fall inside a character, which reaches the list as U+FFFD.
test_an_entry_cut_inside_a_character_excuses_the_full_name() {
  local head=
  suite
  head=$(printf 'x%.0s' {1..196})
  echo "a.spec.ts:1 $head"$'\xef\xbf\xbd'"... #12 expires 2026-07-01 flaky" >quarantine.txt
  assert_status 0 "$CHECK" run -- bash suite.sh "a.spec.ts:1 $head › loads a save"
  assert_status 1 "$CHECK" run -- bash suite.sh "a.spec.ts:1 y$head › loads a save"
}
