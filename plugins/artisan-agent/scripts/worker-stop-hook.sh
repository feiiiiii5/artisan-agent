#!/usr/bin/env bash
# The Stop hook of a headless worker (#902): it keeps the session from ending
# while the ticket's result file is missing. run-ticket.sh installs it through
# --settings for the worker role only.
#
# Usage: worker-stop-hook.sh RESULT_FILE WORKER_DIR   (the hook's JSON on stdin)
#
# With RESULT_FILE written it prints nothing, so the session stops. Without it,
# it prints a "block" decision naming the file, and counts the refusal in
# WORKER_DIR/stop-hook.refusals. After 5 refusals it lets the session end and
# writes that count to WORKER_DIR/stop-hook.gave-up, which sweep.sh names in
# the failed attempt's reason. The limit stays under the 8 consecutive blocks
# after which Claude Code overrides a Stop hook by itself. A count it can't
# write lets the session end, so it never refuses without bound.
#
# Exit status: 0 (also when it refuses), 2 on bad usage.
# Needs jq.

set -euo pipefail

LIMIT=5

[ $# -eq 2 ] || { echo "usage: worker-stop-hook.sh RESULT_FILE WORKER_DIR" >&2; exit 2; }
result=$1 dir=$2
cat >/dev/null # the hook's input: nothing in it changes the answer

[ ! -s "$result" ] || exit 0

count=$(cat "$dir/stop-hook.refusals" 2>/dev/null) || count=0
case "$count" in ''|*[!0-9]*) count=0 ;; esac
if [ "$count" -ge "$LIMIT" ]; then
  echo "$count" >"$dir/stop-hook.gave-up"
  exit 0
fi
count=$((count + 1))
echo "$count" >"$dir/stop-hook.refusals" || exit 0

jq -nc --arg reason "Your result file $result is not written. Ending this turn would end this headless session, and the attempt would be lost. If background work is still running (such as the full suite), wait for it now with a foreground command that returns when it finishes. Then write your result file to $result; if you can't finish, write it with status failed or blocked. (Refusal $count of $LIMIT; after the last one the session ends and the attempt is recorded failed.)" \
  '{decision: "block", reason: $reason}'
