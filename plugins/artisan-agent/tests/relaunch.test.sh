# wave.sh relaunch (#910): the Run chat stops the wave's orchestrator at its
# next safe point (no wave.sh merge or local merge gate in progress) and
# launches the wave again from the calling session's plugin. The exit is
# clean: no restart is counted and no decision queued. Built on wave.test.sh's
# run (fake `claude`, fake `gh` over a folder tracker).

. "$TESTS_DIR/wave.test.sh"
# Only this file's tests run here.
for _f in $(declare -F | awk '$3 ~ /^test_/ && $3 !~ /^test_rl_/ {print $3}'); do unset -f "$_f"; done
unset _f

# An orchestrator that holds the wave until it is stopped.
launch_held_orchestrator() {
  export ORCH_BEFORE="$TEST_TMPDIR/hold.sh"
  echo 'sleep 120' >"$ORCH_BEFORE"
  start_and_launch
  wait_for "$RUN_DIR/workers/orchestrator-w1.1/runner.pid" 30
}

# A second plugin root, as when the chat has loaded a newer plugin version.
second_plugin_root() {
  PLUGIN_B="$TEST_TMPDIR/plugin-b"
  mkdir -p "$PLUGIN_B"
  local f=""
  for f in "$PLUGIN_ROOT"/* "$PLUGIN_ROOT"/.[!.]*; do
    [ -e "$f" ] && [ "$(basename "$f")" != tests ] || continue
    cp -R "$f" "$PLUGIN_B/"
  done
}

test_rl_a_relaunch_counts_no_restart_and_launches_from_the_callers_plugin_root() {
  setup_wave
  launch_held_orchestrator
  second_plugin_root
  local out="" status=""
  out=$("$PLUGIN_B/scripts/wave.sh" relaunch "$RUN_DIR" --why "move onto 0.24.0" 2>"$TEST_TMPDIR/relaunch.err") \
    || fail "relaunch failed: $(cat "$TEST_TMPDIR/relaunch.err")"
  assert_contains "$out" "orchestrator-w1 2 "
  # The first orchestrator's exit is clean, names the relaunch, and counts nothing.
  assert_eq "true move onto 0.24.0" "$(state_get '.orchestrators[0] | "\(.exit.clean) \(.exit.relaunch.why)"')"
  assert_eq 1 "$(state_get '[.events[] | select(.event == "relaunch" and .id == "orchestrator-w1" and .attempt == 1)] | length')"
  assert_eq 0 "$(state_get '[.events[] | select(.event == "orchestrator-restart")] | length')"
  assert_eq 0 "$(state_get '[.decisions[] | select(.kind == "orchestrator-exit")] | length')"
  assert_eq null "$(state_get '.restart_pending')"
  status=$("$SCRIPTS/wave.sh" status "$RUN_DIR")
  assert_not_contains "$status" "orchestrator-restart:"
  assert_not_contains "$status" "orchestrator-exit:"
  # The new orchestrator runs on the caller's plugin, and dispatches urgent tickets first.
  local prompt="$RUN_DIR/prompts/orchestrator-w1.2.md"
  assert_contains "$(cat "$prompt")" "Scripts: $PLUGIN_B/scripts"
  assert_contains "$(cat "$prompt")" "$PLUGIN_B/skills/implement-plan/references/orchestrator.md"
  assert_contains "$(cat "$prompt")" "lever.sh pending"
  assert_eq "sample · Wave 1 · run r1 (relaunched)" "$(state_get '.orchestrators[1].name')"
}

test_rl_a_relaunch_waits_for_a_merge_in_progress_before_stopping_the_orchestrator() {
  setup_wave
  launch_held_orchestrator
  # A wave.sh merge holds the merge hold while it runs.
  local merger="" rl="" runner=""
  merger=$(start_worker)
  mkdir "$RUN_DIR/merge.hold"
  echo "$merger" >"$RUN_DIR/merge.hold/pid"
  "$SCRIPTS/wave.sh" relaunch "$RUN_DIR" >"$TEST_TMPDIR/relaunch.out" 2>&1 &
  rl=$!
  # Waiting on the hold: give it time it could misuse to stop the orchestrator.
  local i=0
  until grep -q "waiting for the orchestrator's safe point" "$TEST_TMPDIR/relaunch.out"; do
    i=$((i + 1)); [ "$i" -le 300 ] || fail "relaunch never reached its wait"; sleep 0.1
  done
  sleep 1
  runner=$(cat "$RUN_DIR/workers/orchestrator-w1.1/runner.pid")
  state_pid_alive "$runner" || fail "the orchestrator was stopped while a merge was in progress"
  [ ! -e "$RUN_DIR/results/orchestrator-w1.1.exit.json" ] || fail "the orchestrator ended during the merge"
  rm -rf "$RUN_DIR/merge.hold"
  wait "$rl" || fail "relaunch failed: $(cat "$TEST_TMPDIR/relaunch.out")"
  assert_eq true "$(state_get '.orchestrators[0].exit.clean')"
  assert_eq 2 "$(state_get '.orchestrators | length')"
}

# seed_pending_resolution at-expr: ticket 1's conflict left in progress
# for /artisan-agent:resolve-conflicts, as wave.sh merge leaves it on exit 11,
# recorded at the time the jq expression gives.
seed_pending_resolution() {
  jq --arg pre "$(git -C "$PROJECT" rev-parse HEAD)" \
    '.tickets["1"].resolve = {attempt: 1, paths: ["greeting.txt"], pre: $pre, outcome: "pending", at: ('"$1"')}' \
    "$RUN_DIR/state.json" >"$TEST_TMPDIR/state.json" && mv "$TEST_TMPDIR/state.json" "$RUN_DIR/state.json"
}

test_rl_a_relaunch_waits_for_a_pending_conflict_resolution_and_lets_resolved_finish_it() {
  setup_wave
  launch_held_orchestrator
  # wave.sh merge exited 11: the conflict is left in progress for
  # /artisan-agent:resolve-conflicts, with no merge hold and no gate running.
  local runner="" rl="" i=0 rc=0
  runner=$(cat "$RUN_DIR/workers/orchestrator-w1.1/runner.pid")
  seed_pending_resolution '.orchestrators[0].launched_at'
  "$SCRIPTS/wave.sh" relaunch "$RUN_DIR" >"$TEST_TMPDIR/relaunch.out" 2>&1 &
  rl=$!
  until grep -q "waiting for the orchestrator's safe point" "$TEST_TMPDIR/relaunch.out"; do
    i=$((i + 1)); [ "$i" -le 300 ] || fail "relaunch never reached its wait"; sleep 0.1
  done
  sleep 1
  state_pid_alive "$runner" || fail "the orchestrator was stopped while a conflict resolution was pending"
  [ ! -e "$RUN_DIR/results/orchestrator-w1.1.exit.json" ] || fail "the orchestrator ended mid-resolution"
  # The orchestrator's wave.sh resolved still gets the merge hold and ends the resolution.
  ARTISAN_WRITER_PID=$runner ARTISAN_MERGE_HOLD_WAIT=5 "$SCRIPTS/wave.sh" resolved "$RUN_DIR" 1 \
    >"$TEST_TMPDIR/resolved.out" 2>&1 || rc=$?
  [ "$rc" -ne 3 ] || fail "resolved was kept from the merge hold: $(cat "$TEST_TMPDIR/resolved.out")"
  assert_not_contains "$(cat "$TEST_TMPDIR/resolved.out")" "merge.hold"
  assert_not_contains "$(state_get '.tickets["1"].resolve.outcome')" pending
  wait "$rl" || fail "relaunch failed: $(cat "$TEST_TMPDIR/relaunch.out")"
  assert_eq true "$(state_get '.orchestrators[0].exit.clean')"
  assert_eq 2 "$(state_get '.orchestrators | length')"
}

test_rl_a_resolution_an_earlier_orchestrator_left_pending_does_not_hold_the_relaunch() {
  setup_wave
  launch_held_orchestrator
  # Left by an orchestrator that ended mid-try: no live session will run
  # resolved on it, and the next merge abandons it.
  seed_pending_resolution '.orchestrators[0].launched_at - 60'
  ARTISAN_RELAUNCH_WAIT=5 "$SCRIPTS/wave.sh" relaunch "$RUN_DIR" >"$TEST_TMPDIR/relaunch.out" 2>&1 \
    || fail "relaunch failed: $(cat "$TEST_TMPDIR/relaunch.out")"
  assert_eq true "$(state_get '.orchestrators[0].exit.clean')"
  assert_eq pending "$(state_get '.tickets["1"].resolve.outcome')"
}

test_rl_a_relaunch_with_no_orchestrator_running_is_refused() {
  setup_wave
  "$SCRIPTS/wave.sh" start "$RUN_DIR" >/dev/null
  assert_status 6 "$SCRIPTS/wave.sh" relaunch "$RUN_DIR"
}

test_rl_wave_merge_takes_the_merge_hold_while_it_runs() {
  setup_wave
  "$SCRIPTS/wave.sh" start "$RUN_DIR" >/dev/null
  local merger=""
  merger=$(start_worker)
  mkdir "$RUN_DIR/merge.hold"
  echo "$merger" >"$RUN_DIR/merge.hold/pid"
  # A merge waits for the hold; a relaunch holding it means the merge never starts.
  ARTISAN_MERGE_HOLD_WAIT=1 assert_status 3 "$SCRIPTS/wave.sh" merge "$RUN_DIR" 1
  rm -rf "$RUN_DIR/merge.hold"
  # Released, the merge runs (and refuses the unbuilt ticket) and frees the hold after.
  local out=""
  out=$("$SCRIPTS/wave.sh" merge "$RUN_DIR" 1 2>&1) && fail "merged an unbuilt ticket"
  assert_not_contains "$out" "merge.hold"
  [ ! -e "$RUN_DIR/merge.hold" ] || fail "merge left its hold behind"
}

test_rl_a_relaunch_that_never_reaches_its_safe_point_leaves_no_request_behind() {
  setup_wave
  launch_held_orchestrator
  local merger="" runner=""
  merger=$(start_worker)
  mkdir "$RUN_DIR/merge.hold"
  echo "$merger" >"$RUN_DIR/merge.hold/pid"
  ARTISAN_RELAUNCH_WAIT=1 assert_status 3 "$SCRIPTS/wave.sh" relaunch "$RUN_DIR"
  rm -rf "$RUN_DIR/merge.hold"
  # The orchestrator then crashes: that is a crash, counted as a restart.
  runner=$(cat "$RUN_DIR/workers/orchestrator-w1.1/runner.pid")
  kill -TERM "$runner"
  wait_for_runner_gone orchestrator-w1.1
  assert_eq false "$(state_get '.orchestrators[0].exit.clean')"
  assert_eq 0 "$(state_get '[.events[] | select(.event == "relaunch")] | length')"
}
