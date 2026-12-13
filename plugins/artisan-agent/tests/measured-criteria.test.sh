# A measured criterion (a time limit, a repeat count or a load condition) names
# the command that proves it (#815): to-plan.sh check refuses one that names
# none, the worker records the command's output, and the verifier's evidence
# shows it. Built on verify.test.sh's run (fake `claude`, fake `gh`).

. "$TESTS_DIR/verify.test.sh"
# Only this file's tests run here; verify.test.sh's run in their own file.
for _f in $(declare -F | awk '$3 ~ /^test_/ && $3 !~ /^test_mc_/ {print $3}'); do unset -f "$_f"; done
unset _f

CRITERIA_PY="$PLUGIN_ROOT/scripts/lib/criteria.py"

plan_with() { # criterion
  jq -n --arg c "$1" '{tickets: {"1": {title: "T", acceptance: [$c], blocked_by: [], estimate_usd: 1}}}' >graph.json
  "$SCRIPTS/to-plan.sh" propose --graph graph.json --budget 6 >plans.json
}
check_plan() { "$SCRIPTS/to-plan.sh" check plans.json --graph graph.json "$@" 2>check.err; }

test_mc_check_flags_a_measured_criterion_with_no_command_and_passes_it_with_one() {
  plan_with "It runs in under a second"
  local out=
  out=$(check_plan) && fail "check approved a time limit with no proof command"
  assert_contains "$out" "It runs in under a second"
  assert_contains "$out" "a time limit"
  assert_contains "$out" "names no command"
  assert_contains "$(cat check.err)" "proof command"
  assert_contains "$("$SCRIPTS/to-plan.sh" render plans.json --graph graph.json)" "--override-proof 1"
  plan_with 'It runs in under a second (`time tests/run.sh tests/a.test.sh`)'
  check_plan >/dev/null || fail "check refused a time limit that names its command"
}

test_mc_check_takes_an_override_with_a_reason() {
  plan_with "The upload passes 10 times in a row"
  check_plan >/dev/null && fail "check approved a repeat count with no proof command"
  check_plan --override-proof 1 "passes 10 times" --why "the worker has no device" >/dev/null \
    || fail "check refused an overridden criterion"
  assert_eq "the worker has no device" "$(jq -r '.proof_overrides[0].why' plans.json)"
}

test_mc_what_counts_as_measured() {
  local c=
  for c in "It runs in under a second" "A sweep takes less than 5 seconds" "The check finishes within 2 minutes" \
    "It passes 10 times in a row" 'It passes 10 times in a row in the full `-j 8` suite with two other suites running' \
    "The test stays green under load" "It finishes in under six minutes" "It finishes in under half an hour" \
    "A sweep takes 30 seconds or less" "It passes while another suite runs"; do
    printf -- '- [ ] %s\n' "$c" >b.md
    assert_eq 1 "$(python3 -I "$CRITERIA_PY" unproven <b.md | jq length)" "$c"
  done
  for c in "A failed upload retries three times" "A file changed less than 5 minutes ago is kept" \
    "The command times out after 30 seconds" "The arm keeps under 2 m of clearance" 'It passes 3 times in a row: `tests/run.sh tests/a.test.sh`' \
    'It runs in under a second (`./bench.sh`)'; do
    printf -- '- [ ] %s\n' "$c" >b.md
    assert_eq 0 "$(python3 -I "$CRITERIA_PY" unproven <b.md | jq length)" "$c"
  done
}

measured='hello.txt prints in under a second (`time cat hello.txt`)'

# Ticket 1 gets a third, measured criterion; the worker's record holds $1 as
# that criterion's checks.
measured_ticket() { # checks-json
  setup_wave
  jq --arg c "$measured" '.body = "## Acceptance criteria\n- [ ] hello.txt exists\n- [ ] It says hi\n- [ ] \($c)\n"' \
    "$FAKE_GH_DIR/issue-1.json" >"$FAKE_GH_DIR/issue-1.tmp"
  mv "$FAKE_GH_DIR/issue-1.tmp" "$FAKE_GH_DIR/issue-1.json"
  returned_ticket
  jq --arg c "$measured" --argjson k "$1" '.acceptance = [{criterion: "hello.txt exists", met: true},
    {criterion: "It says hi", met: true}, {criterion: $c, met: true, evidence: {checks: $k}}]' \
    "$RUN_DIR/results/1.1.result.json" >record.tmp && mv record.tmp "$RUN_DIR/results/1.1.result.json"
  "$SCRIPTS/verify.sh" start "$RUN_DIR" 1 >/dev/null
  judge_verifier 1
}

test_mc_the_verifiers_evidence_shows_the_recorded_output() {
  measured_ticket '[{"command": "time cat hello.txt", "result": "hi real 0.002s"}]'
  assert_eq 0 "$JUDGE_STATUS"
  assert_contains "$(state_get '.tickets["1"].evidence.acceptance[2].evidence.checks | tojson')" "hi real 0.002s"
  assert_contains "$("$SCRIPTS/evidence.sh" comment "$RUN_DIR" 1)" "time cat hello.txt: hi real 0.002s"
  assert_contains "$(cat "$RUN_DIR/prompts/verify-1.1.md")" "names a proof command"
}

test_mc_a_record_without_the_output_leaves_the_criterion_unmet() {
  measured_ticket '[{"command": "cat hello.txt", "result": "hi"}]'
  assert_eq "false" "$(state_get '.tickets["1"].evidence.acceptance[2].met | tostring')"
  assert_contains "$(state_get '.tickets["1"].evidence.acceptance[2].evidence.why')" 'no output of `time cat hello.txt`'
}

test_mc_any_command_the_criterion_names_can_be_the_one_recorded_and_the_verifiers_why_is_kept() {
  local c='`wave.sh merge` runs in under a second (`time ./merge.sh`)' out=
  jq -n --arg c "$c" '{acceptance: [{criterion: $c, met: true, evidence: {checks: [{command: "time ./merge.sh", result: "0.2s"}]}}]}' >record.json
  out=$(jq -n --arg c "$c" '[{criterion: $c, met: true, evidence: {}}]' | python3 -I "$CRITERIA_PY" proof record.json)
  assert_eq true "$(jq '.[0].met' <<<"$out")"
  out=$(jq -n --arg c "$c" '[{criterion: $c, met: false, evidence: {why: "it took 3s"}}]' | python3 -I "$CRITERIA_PY" proof missing.json)
  assert_contains "$(jq -r '.[0].evidence.why' <<<"$out")" "it took 3s"
  assert_contains "$(jq -r '.[0].evidence.why' <<<"$out")" "holds no output"
}

# plan.sh build flags the same criteria (#886): a run planned from tickets
# skips to-plan. Each call overwrites the draft with ticket 10's criteria.
build_plan() { # criteria-json [build options]
  local ac="$1"
  shift
  jq -n --argjson ac "$ac" '{run_id: "r1", repo: "owner/repo", integration_branch: "run/r1",
    scope: ["10"], waves: [["10"]], gates: [{kind: "end"}],
    tickets: {"10": {title: "Ticket 10", model: "claude-sonnet-5-5", blocked_by: [], acceptance: $ac,
      expected_output: "t.txt", expected_files: ["t.txt"],
      expected: {input_tokens: 100000, output_tokens: 10000, minutes: 10}}}}' >"$TEST_TMPDIR/draft.json"
  (cd "$PROJECT" && "$SCRIPTS/plan.sh" build --draft "$TEST_TMPDIR/draft.json" "$@") >"$TEST_TMPDIR/plan.json"
}

test_mc_build_flags_an_unproven_criterion_and_init_refuses_the_plan() {
  make_project
  build_plan '["It runs in under a second"]' || fail "build refused the draft"
  assert_eq '[{"ticket":"10","criterion":"It runs in under a second","measures":"a time limit"}]' \
    "$(jq -c .proof_flags "$TEST_TMPDIR/plan.json")"
  local out=
  out=$("$SCRIPTS/plan.sh" render "$TEST_TMPDIR/plan.json")
  assert_contains "$out" "### Needs your attention"
  assert_contains "$out" "| #10 (Ticket 10) | It runs in under a second | a time limit |"
  assert_contains "$out" "--override-proof <ticket>"
  assert_contains "$out" "Not approvable yet: 1 measured criteria name no proof command"
  out=$(cd "$PROJECT" && "$SCRIPTS/state.sh" init "$PROJECT/.artisan-agent/runs/r1" "$TEST_TMPDIR/plan.json" 2>&1) \
    && fail "init took a plan with an unproven criterion"
  assert_contains "$out" "name no proof command"
}

test_mc_build_takes_a_proof_override_with_a_reason_and_records_it() {
  make_project
  local out=
  out=$(build_plan '["It runs in under a second"]' --override-proof 10 "under a second" 2>&1) \
    && fail "build took an override with no reason"
  build_plan '["It runs in under a second"]' --override-proof "#10" "under a second" --why "no device here" \
    || fail "build refused the override"
  assert_eq '[]' "$(jq -c .proof_flags "$TEST_TMPDIR/plan.json")"
  assert_eq '[{"ticket":"10","criterion":"It runs in under a second","why":"no device here"}]' \
    "$(jq -c .proof_overrides "$TEST_TMPDIR/plan.json")"
  out=$("$SCRIPTS/plan.sh" render "$TEST_TMPDIR/plan.json")
  assert_contains "$out" "### Proof-command overrides"
  assert_contains "$out" "| #10 (Ticket 10) | It runs in under a second | no device here |"
  (cd "$PROJECT" && "$SCRIPTS/state.sh" init "$PROJECT/.artisan-agent/runs/r1" "$TEST_TMPDIR/plan.json" >/dev/null) \
    || fail "init refused an overridden criterion"
}

test_mc_to_plan_check_and_plan_build_flag_the_same_criteria() {
  make_project
  local ac='["It runs in under a second", "It passes 10 times in a row", "The test stays green under load",
    "It runs in under a second (`./bench.sh`)", "A failed upload retries three times"]'
  local flagged='["It passes 10 times in a row","It runs in under a second","The test stays green under load"]'
  build_plan "$ac" || fail "build refused the draft"
  assert_eq "$flagged" "$(jq -c '[.proof_flags[].criterion] | sort' "$TEST_TMPDIR/plan.json")"
  jq -n --argjson ac "$ac" '{tickets: {"10": {title: "T", acceptance: $ac, blocked_by: [], estimate_usd: 1}}}' >graph.json
  "$SCRIPTS/to-plan.sh" propose --graph graph.json --budget 6 >plans.json
  local out=
  out=$(check_plan) && fail "check approved unproven criteria"
  assert_eq "$flagged" "$(sed -n 's/.*criterion "\(.*\)" sets .*/\1/p' <<<"$out" | jq -R . | jq -sc sort)"
}
