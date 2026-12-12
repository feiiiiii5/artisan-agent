#!/usr/bin/env bash
# UserPromptExpansion hook for upstream to-tickets, which the pipeline keeps
# (#815): a measured criterion names the command that proves it. to-plan.sh
# check refuses one that doesn't; this says so while the tickets are drafted.
set -euo pipefail
printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"UserPromptExpansion","additionalContext":"While you draft tickets: flag every acceptance criterion that sets a time limit, a repeat count or a load condition and names no command that proves it. Ask the Artisan for the proof command, written in backticks in the criterion (such as `time tests/run.sh <file>`, or a loop over the suite), or to relax the criterion. to-plan.sh check refuses a plan while one is unanswered."}}'
