# Each job's queue and run seconds on a CI record (#954), so a slow suite can
# be traced to runner contention or to the tests. Sourced by merge-gate.sh and
# worker-ci.sh, which define ci(), the provider dispatcher.

# with_job_times run-json: the run with queued_seconds and run_seconds on each
# job its provider timed. A provider without job times (exit 64), or a failed
# read, leaves the run as it is: the times are never worth a verdict.
with_job_times() {
  local run="$1" id="" times=""
  id=$(jq -r 'if (.jobs // []) == [] then empty else .id // empty end' <<<"$run" 2>/dev/null) || id=""
  if [ -n "$id" ] && times=$(ci job-times "$id" 2>/dev/null) && [ -n "$times" ]; then
    jq -c --argjson t "$times" '.jobs |= map(. as $j
      | . + ([$t[] | select(.id == $j.id) | {queued_seconds, run_seconds}][0] // {}))' <<<"$run" 2>/dev/null && return 0
  fi
  printf '%s\n' "$run"
}
