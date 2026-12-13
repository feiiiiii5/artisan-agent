#!/usr/bin/env bash
# The verifier's wall-clock deadline (#347): the measured time of the recorded
# checks it will run, plus an allowance for its criteria. A fixed deadline
# can't fit a project whose recorded check is the full suite: ten verifiers
# ended on it before judging anything.
#
# Usage:
#   verifier-deadline.sh [--file F | --dir D] [--history RUNS_DIR]
#                        [--leave SUITE_CMD] [--suite CMD [--suite-seconds N]]
#                        --criteria N
#       Prints one JSON object:
#         {deadline_seconds, measured_seconds, allowance_seconds, criteria,
#          suite_seconds, suite_recorded, source, runs, note}
#       source is "measured" (every check the verifier will run has a
#       measured time) or "default" (the fixed 30 minutes: some such check
#       has none, so the deadline is the fixed value, not a guess).
#
# The checks the verifier will run are the recorded ones (checks.sh json),
# less those in SUITE_CMD (--leave: the run's suite command, which a verifier
# on a CI machine leaves to the merge gate; checks.sh in-suite) and the checks
# checks.sh ci-only lists. Their measured time is the slowest `seconds` each
# command took in any earlier verifier's checks output,
# RUNS_DIR/*/verify/checks/*.json (checks.sh run records it), summed.
#
# allowance = max(15 minutes, 3 minutes x criteria); deadline = measured +
# allowance. A plan sets its own with plan.verifier.minutes (verify.sh).
#
# --suite (#933): CMD is the run's full suite and the verifier may run it (a
# high change risk, or a local merge gate), so the deadline holds it too.
# Its duration (suite_seconds) is the slowest of: what CMD took in the 10
# newest runs' verify/checks/*.json and ledger/*.json under RUNS_DIR; where CMD
# joins recorded checks, their times summed; and --suite-seconds (the merge
# gate's slowest recent run). With none of these, 10 minutes, as wave.sh
# allows a gate with no history. It is added to the checks' time unless CMD
# is made of checks the verifier runs anyway; the deadline is never under
# suite_seconds + allowance. suite_seconds is null without --suite.
#
# Exit status: 0 ok, 1 error, 2 usage.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)

FIXED_SECONDS=1800
ALLOWANCE_FLOOR_SECONDS=900
PER_CRITERION_SECONDS=180
SUITE_DEFAULT_SECONDS=600 # wave.sh's DEFAULT_GATE_MINUTES
SUITE_RUNS=10             # as many as merge-gate.sh minutes reads

usage() { sed -n '2,/^set /p' "$0" | sed '$d;s/^# \{0,1\}//' >&2; exit 2; }
die() { printf 'verifier-deadline.sh: %s\n' "$*" >&2; exit 1; }
command -v jq >/dev/null 2>&1 || die "jq is required but was not found on PATH"

where=() history="" leave="" criteria="" suite="" suite_seconds=0
while [ $# -gt 0 ]; do
  case "$1" in
    --file|--dir) [ $# -ge 2 ] || usage; where=("$1" "$2"); shift 2 ;;
    --history) [ $# -ge 2 ] || usage; history=$2; shift 2 ;;
    --leave) [ $# -ge 2 ] || usage; leave=$2; shift 2 ;;
    --suite) [ $# -ge 2 ] || usage; suite=$2; shift 2 ;;
    --suite-seconds) [ $# -ge 2 ] || usage; suite_seconds=$2; shift 2 ;;
    --criteria) [ $# -ge 2 ] || usage; criteria=$2; shift 2 ;;
    *) usage ;;
  esac
done
case "$criteria" in ''|*[!0-9]*) usage ;; esac
case "$suite_seconds" in ''|*[!0-9]*) usage ;; esac

json=$("$SCRIPT_DIR/checks.sh" json ${where[@]+"${where[@]}"}) || exit 1
ci=$("$SCRIPT_DIR/checks.sh" ci-only ${where[@]+"${where[@]}"} | jq -Rsc 'split("\n") | map(select(. != ""))') || exit 1

# Every earlier verifier's measured results, one {command, seconds} per line.
left='[]'
if [ -n "$leave" ]; then
  left=$("$SCRIPT_DIR/checks.sh" in-suite --suite "$leave" ${where[@]+"${where[@]}"} | jq -Rsc 'split("\n") | map(select(. != ""))') || exit 1
fi
hist='[]'
files=()
if [ -n "$history" ] && [ -d "$history" ]; then
  for f in "$history"/*/verify/checks/*.json; do [ -f "$f" ] && files+=("$f"); done
fi
if [ ${#files[@]} -gt 0 ]; then
  hist=$(jq -sc '[.[] | objects | (.results // [])[] | select((.seconds // null) != null) | {command, seconds}]' "${files[@]}" 2>/dev/null) || hist='[]'
fi
runs=${#files[@]}
# And, for the suite, what it took in the last SUITE_RUNS runs (newest run
# folder first): their verifiers' checks output and their results ledgers,
# which hold a worker's or a gate's run.
recent='[]'
if [ -n "$suite" ] && [ -n "$history" ] && [ -d "$history" ]; then
  entries=() n=0
  while IFS= read -r d; do
    [ "$n" -lt "$SUITE_RUNS" ] || break
    n=$((n + 1))
    for f in "$d"verify/checks/*.json "$d"ledger/*.json; do [ -f "$f" ] && entries+=("$f"); done
  done < <(ls -td "$history"/*/ 2>/dev/null)
  if [ ${#entries[@]} -gt 0 ]; then
    # Through cat: ten runs' files can outgrow an argument list.
    recent=$(printf '%s\0' "${entries[@]}" | xargs -0 cat \
      | jq -sc '[.[] | objects | if .results then .results[] else . end
          | select((.seconds // null) != null) | {command, seconds}]' 2>/dev/null) || recent='[]'
  fi
fi
# The histories grow with the runs, so they reach jq on stdin (jq-args).
printf '%s\n%s\n' "$hist" "$recent" | jq -s --argjson j "$json" --argjson ci "$ci" --argjson leave "$left" \
  --arg suite "$suite" --argjson gate "$suite_seconds" --argjson sdef "$SUITE_DEFAULT_SECONDS" \
  --argjson crit "$criteria" --argjson runs "$runs" --argjson fixed "$FIXED_SECONDS" \
  --argjson floor "$ALLOWANCE_FLOOR_SECONDS" --argjson per "$PER_CRITERION_SECONDS" '
  .[0] as $hist | .[1] as $recent
  | ([$crit * $per, $floor] | max) as $allow
  | (if $j.recorded then [$j.checks[].command | select(. as $c | ($leave + $ci) | index($c) | not)] else [] end) as $run
  | ($run | map(. as $c | [$hist[] | select(.command == $c) | .seconds] | if length == 0 then null else max end)) as $times
  | (if ($j.recorded | not) then
      {deadline_seconds: $fixed, measured_seconds: 0, allowance_seconds: $allow, criteria: $crit, source: "default", runs: $runs,
       note: "no recorded checks: the fixed deadline"}
    elif ($run | length) == 0 then
      {deadline_seconds: ([$fixed, $allow] | max), measured_seconds: 0, allowance_seconds: $allow, criteria: $crit, source: "measured", runs: $runs,
       note: "no recorded check to run: the criteria allowance alone (the fixed deadline at least)"}
    elif ($times | index(null)) != null then
      {deadline_seconds: $fixed, measured_seconds: null, allowance_seconds: $allow, criteria: $crit, source: "default", runs: $runs,
       note: "no measured time for \($run[$times | index(null)]): the fixed deadline"}
    else
      ($times | add) as $m
      | {deadline_seconds: ($m + $allow), measured_seconds: $m, allowance_seconds: $allow, criteria: $crit, source: "measured", runs: $runs,
         note: "measured checks \($m) s + criteria allowance \($allow) s"}
    end) as $base
  | if $suite == "" then $base + {suite_seconds: null, suite_recorded: false}
    else
      (if $j.recorded then [$j.checks[].command] else [] end) as $cmds
      # The recorded checks CMD is made of: one of them, or all of them joined.
      | (if $cmds | index($suite) then [$suite]
         elif ($cmds | length) > 1 and ($cmds | map("( " + . + " )") | join(" && ")) == $suite then $cmds
         else [] end) as $parts
      | def slowest($c): [$recent[] | select(.command == $c) | .seconds] | max;
        [$parts[] | slowest(.)] as $pt
      | ([slowest($suite), (if $parts != [] and ($pt | index(null)) == null then $pt | add else null end),
          (if $gate > 0 then $gate else null end)] | max) as $known
      | ($known // $sdef) as $s
      | ($parts != [] and ($parts - $run) == []) as $counted
      | $base + {suite_seconds: $s, suite_recorded: ($known != null),
          deadline_seconds: ([$base.deadline_seconds, $s + $allow]
            + (if $counted then [] else [($base.measured_seconds // 0) + $s + $allow] end) | max),
          note: "\($base.note); the full suite the verifier may run \($s) s\(if $known then "" else " (no recorded duration)" end)"}
    end'
