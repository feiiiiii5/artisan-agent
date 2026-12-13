# The mark of a worker's suite run going on now (#907), for worker-suite.sh (a
# run on a suite host) and worker-ci.sh (a run of the gate workflow). stages.sh
# reads it: suite-running/<ticket>.<attempt> in the run folder holds the run's
# start (epoch seconds) and its process.
#
# Portable to bash 3.2 (macOS) and Linux.

# suite_mark [resume]: mark this run until the script exits. resume takes up a
# run still going (worker-ci.sh --wait-run): the mark an earlier call left
# keeps its start. A caller that gives up on a run still going sets
# SUITE_MARK="" to leave the mark for that next call.
# Only a run's worker has a ticket and attempt to name (its result file,
# <ticket>.<attempt>.result.json); anyone else marks nothing. A mark that
# cannot be written stops no suite run.
SUITE_MARK=""
suite_mark() {
  local name="" started=""
  [ "${ARTISAN_ROLE:-}" = worker ] && [ -d "${ARTISAN_RUN_DIR:-}" ] || return 0
  name=${ARTISAN_RESULT_FILE##*/}
  name=${name%.result.json}
  [ -n "$name" ] && mkdir -p "$ARTISAN_RUN_DIR/suite-running" || return 0
  SUITE_MARK="$ARTISAN_RUN_DIR/suite-running/$name"
  [ "${1:-}" != resume ] || [ ! -f "$SUITE_MARK" ] || read -r started _ <"$SUITE_MARK" || started=""
  echo "${started:-${ARTISAN_NOW:-$(date +%s)}} $$" >"$SUITE_MARK" || return 0
  trap 'rm -f "$SUITE_MARK"' EXIT
}
