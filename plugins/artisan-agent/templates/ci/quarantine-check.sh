#!/usr/bin/env bash
# The quarantine check (artisan-agent #551): known-flaky tests run but can't
# fail it, until their entry expires. Self-contained, so CI runs it without
# the plugin.
#
# Usage: quarantine-check.sh [--list L] check [--names N]
#        quarantine-check.sh [--list L] run [--failed F] -- <test command>
#   check  fail on an expired or unreadable entry. Runs no test. N holds
#          every name the command can write, one per line (playwright test
#          --list output will do): an entry matching none of them fails too.
#   run    run the test command, then check the list. The command writes each
#          failed test's name, one per line, to $QUARANTINE_FAILED (F, or a
#          temporary file; emptied first). Its failure passes only when every
#          name there has a live entry. A failure that names no test, or a
#          command ended by a signal, is never excused. A name with no live entry fails, whatever the
#          command's status.
#
# L (default quarantine.txt; absent means empty) has one entry per line:
#   <test> <owner ticket> expires <YYYY-MM-DD> <why>
# where <test> is the name as the command writes it, and the ticket is
# #123 or ABC-123. A Playwright name matches in any of its forms (#820): with
# or without "[project] › ", a :line or :line:column after the file, and
# " › " or a space between file and title, so one entry covers every project.
# An entry of 200 bytes or more ending "..." (the merge gate cuts a long name)
# matches a name it begins. An entry is live up to and including its date.
# Blank lines and # comments are skipped.
#
# Exit status: 0 passes; 1 an expired or unreadable entry, or a failure that
# isn't quarantined; 2 usage. run keeps the status of a command that failed
# naming no test or was ended by a signal. QUARANTINE_TODAY=YYYY-MM-DD replaces today (UTC).

set -euo pipefail

die() { echo "quarantine-check: $*" >&2; exit 2; }

entry_re='^(.*[^[:space:]])[[:space:]]+(#[0-9]+|[A-Z][A-Z0-9]*-[0-9]+)[[:space:]]+expires[[:space:]]+([0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01]))([[:space:]].*)?$'

# matches(entry, written): awk functions saying whether a list entry names the
# test the command wrote.
MATCH_AWK='
function canon(s,   i, r, f) {
  sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s)
  if (substr(s, 1, 1) == "[" && (i = index(s, "] › ")) > 0) {
    r = substr(s, i + length("] › "))
    if (r ~ file_re) s = r
  }
  if (!match(s, file_re)) return s
  f = substr(s, 1, RLENGTH); r = substr(s, RLENGTH + 1)
  sub(/( › | )$/, "", f); sub(/(:[0-9]+)+$/, "", f)
  return f " " r
}
function matches(entry, written,   e, p) {
  e = canon(entry)
  if (e == canon(written)) return 1
  if (length(entry) < 200 || substr(entry, length(entry) - 2) != "...") return 0
  p = substr(e, 1, length(e) - 3)
  # A cut inside a character leaves U+FFFD behind.
  while (sub(/\357\277\275$/, "", p)) continue
  return index(canon(written), p) == 1
}
BEGIN { file_re = "^[^ ]+[.][cm]?[jt]sx?(:[0-9]+(:[0-9]+)?)?( › | )" }
'

# read_list: fill live (name<TAB>ticket lines) and set bad=1 for each entry
# that is expired or unreadable, saying which.
read_list() {
  local line= n=0 name= ticket= until=
  live=
  bad=0
  [ -f "$list" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line%$'\r'}
    case "$line" in ''|'#'*) continue ;; esac
    if [[ ! $line =~ $entry_re ]] || [[ ${BASH_REMATCH[3]} =~ -(02-3|(04|06|09|11)-31) ]]; then
      echo "quarantine-check: $list line $n is not '<test> <ticket> expires <YYYY-MM-DD> <why>': $line" >&2
      bad=1
      continue
    fi
    [[ $line =~ $entry_re ]]
    name=${BASH_REMATCH[1]} ticket=${BASH_REMATCH[2]} until=${BASH_REMATCH[3]}
    if [[ $today > $until ]]; then
      echo "quarantine-check: $list line $n: $name ($ticket) expired on $until: fix the test or renew the entry" >&2
      bad=1
    elif [ -n "$names" ] && ! N="$name" LC_ALL=C awk "$MATCH_AWK"'
        matches(ENVIRON["N"], $0) { found = 1; exit }
        END { exit !found }' <"$names"; then
      echo "quarantine-check: $list line $n: $name ($ticket) matches no test name in $names: name the test as the command writes it" >&2
      bad=1
    else
      live="$live$name"$'\t'"$ticket"$'\n'
    fi
  done <"$list"
}

list=quarantine.txt
names=
if [ "${1:-}" = --list ]; then
  [ $# -ge 2 ] || die "--list wants a path"
  list=$2
  [ -f "$list" ] || die "no list at $list"
  shift 2
fi
today=${QUARANTINE_TODAY:-$(date -u +%Y-%m-%d)}
command=${1:-}
[ $# -eq 0 ] || shift

case "$command" in
  check)
    if [ "${1:-}" = --names ]; then
      [ $# -ge 2 ] || die "--names wants a path"
      names=$2
      [ -f "$names" ] || die "no names at $names"
      shift 2
    fi
    [ $# -eq 0 ] || die "check takes only --names <file>"
    read_list
    exit "$bad"
    ;;
  run)
    failed=
    if [ "${1:-}" = --failed ]; then
      [ $# -ge 2 ] || die "--failed wants a path"
      failed=$2
      shift 2
    fi
    [ "${1:-}" = -- ] && [ $# -ge 2 ] || die "run wants -- <test command>"
    shift
    if [ -z "$failed" ]; then
      failed=$(mktemp "${TMPDIR:-/tmp}/quarantine-failed.XXXXXX")
      trap 'rm -f "$failed"' EXIT
    fi
    : >"$failed"
    status=0
    QUARANTINE_FAILED="$failed" "$@" || status=$?
    read_list
    named=0
    excused=1
    while IFS= read -r name || [ -n "$name" ]; do
      name=${name%$'\r'}
      [ -n "$name" ] || continue
      named=1
      ticket=$(printf '%s' "$live" | N="$name" LC_ALL=C awk -F '\t' "$MATCH_AWK"'
        matches($1, ENVIRON["N"]) { print $2; exit }')
      if [ -n "$ticket" ]; then
        echo "QUARANTINED $name $ticket: failed"
      else
        echo "quarantine-check: failed and not quarantined: $name" >&2
        excused=0
      fi
    done <"$failed"
    # Over 128 is a signal: tests after it never ran.
    if [ "$status" -gt 128 ] || { [ "$status" -ne 0 ] && [ "$named" -eq 0 ]; }; then
      exit "$status"
    fi
    [ "$excused" -eq 1 ] || exit 1
    exit "$bad"
    ;;
  *) die "usage: quarantine-check.sh [--list L] check | run [--failed F] -- <command>" ;;
esac
