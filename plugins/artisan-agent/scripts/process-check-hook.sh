#!/usr/bin/env bash
# The plugin's PostToolUse hook on Bash (hooks/hooks.json, #834): a worker whose
# `git commit` comes before any mattpocock-skills:tdd call is told at once, in
# time to call it before hand-in; the verifier would otherwise fail the attempt.
# It reads the hook input on stdin and only ever advises: anything it can't
# read, it passes over. code-review is not checked here: it follows the commit.
[ "${ARTISAN_ROLE:-}" = worker ] || exit 0
input=$(cat)
command=$(jq -r '.tool_input.command // ""' <<<"$input" 2>/dev/null) || exit 0
# One shell word, quoted parts and all, then `git [options] commit` as a command,
# after any environment assignments.
word='([^[:space:]"'"'"']|"[^"]*"|'"'"'[^'"'"']*'"'"')+'
commit="(^|[;&|({])[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=($word)?[[:space:]]+)*git([[:space:]]+(-[Cc][[:space:]]+$word|-$word))*[[:space:]]+commit([[:space:];&|)]|\$)"
grep -Eq "$commit" <<<"$command" || exit 0
transcript=$(jq -r '.transcript_path // ""' <<<"$input" 2>/dev/null) || exit 0
[ -r "$transcript" ] || exit 0
called=$(jq -R 'fromjson? | .message.content? | arrays | .[] | select(.type? == "tool_use" and .name == "Skill")
  | select(.input.skill == "mattpocock-skills:tdd") | 1' "$transcript" 2>/dev/null) || exit 0
[ -z "$called" ] || exit 0
jq -nc '{hookSpecificOutput: {hookEventName: "PostToolUse", additionalContext:
  "Process check: you committed without calling mattpocock-skills:tdd. The verifier fails an attempt whose record shows no such call. Call it through the Skill tool now, follow it for the rest of the ticket, and list it in the record'"'"'s skills."}}'
