# shellcheck shell=bash
# The floor a worker's hand-in runs (ADR 0008; #838, #952), for worker-suite.sh
# (a run on a suite host) and worker-ci.sh (a run of the gate workflow).
# Needs SCRIPT_DIR.

# floor_selection dir base [head]: whether dir's hand-in is a selection. Sets
# SEL_STATE: "run" (there are floor test files), "empty" (there are none) or ""
# (the full suite runs: test_selection not on, no selected_tests_command, no
# base, or a floor that can't be read). With a selection it also sets
# SEL_COMMAND (selected_tests_command), SEL_BASE, SEL_LIST (the files, one per
# line) and SEL_FILES (them as a JSON array). base defaults to the run state's
# integration.branch (under ARTISAN_RUN_DIR).
SEL_STATE="" SEL_COMMAND="" SEL_BASE="" SEL_LIST="" SEL_FILES='[]'
floor_selection() {
  local dir=$1 base=$2 head=${3:-HEAD} mode=""
  SEL_STATE="" SEL_COMMAND="" SEL_BASE="" SEL_LIST="" SEL_FILES='[]'
  mode=$(cd "$dir" && "$SCRIPT_DIR/config.sh" get test_selection 2>/dev/null | jq -r '. // "on"') || mode=on
  [ "$mode" = on ] || return 0
  SEL_COMMAND=$(cd "$dir" && "$SCRIPT_DIR/config.sh" get selected_tests_command 2>/dev/null | jq -r '. // ""') || SEL_COMMAND=
  [ -n "${SEL_COMMAND//[[:space:]]/}" ] || return 0
  if [ -z "$base" ] && [ -n "${ARTISAN_RUN_DIR:-}" ] && [ -f "$ARTISAN_RUN_DIR/state.json" ]; then
    base=$(jq -r '.integration.branch // ""' "$ARTISAN_RUN_DIR/state.json" 2>/dev/null) || base=
  fi
  [ -n "$base" ] || return 0
  if ! SEL_LIST=$(cd "$dir" && "$SCRIPT_DIR/selection.sh" floor --base "$base" --head "$head" 2>/dev/null); then
    echo "${0##*/}: could not read the floor against $base; running the full suite" >&2
    return 0
  fi
  SEL_BASE=$base
  SEL_FILES=$(printf '%s' "$SEL_LIST" | jq -Rsc 'split("\n") | map(select(. != ""))')
  if [ -z "$SEL_LIST" ]; then SEL_STATE=empty; else SEL_STATE=run; fi
}
