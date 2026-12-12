# The worker's commit check (#834): a worker that commits without having called
# the tdd skill is told at once, not only by the verifier.

HOOK="$PLUGIN_ROOT/scripts/process-check-hook.sh"

# transcript [skill]...: a session transcript with those Skill calls.
transcript() {
  local s=
  : >"$TEST_TMPDIR/transcript.jsonl"
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"Invoke mattpocock-skills:tdd first"}}' >>"$TEST_TMPDIR/transcript.jsonl"
  for s in "$@"; do
    jq -nc --arg s "$s" '{type: "assistant", message: {role: "assistant", content: [{type: "tool_use", name: "Skill", input: {skill: $s}}]}}' \
      >>"$TEST_TMPDIR/transcript.jsonl"
  done
}

# hook role command: what the hook prints after that Bash command.
hook() {
  jq -nc --arg c "$2" --arg f "$TEST_TMPDIR/transcript.jsonl" \
    '{hook_event_name: "PostToolUse", tool_name: "Bash", transcript_path: $f, tool_input: {command: $c}}' \
    | ARTISAN_ROLE=$1 "$HOOK"
}

test_a_worker_committing_without_tdd_is_told() {
  transcript mattpocock-skills:code-review
  local out=
  out=$(hook worker 'git add -A && git commit -qm "add x"')
  assert_eq PostToolUse "$(jq -r .hookSpecificOutput.hookEventName <<<"$out")"
  assert_contains "$(jq -r .hookSpecificOutput.additionalContext <<<"$out")" "mattpocock-skills:tdd"
}

test_git_options_before_commit_still_count() {
  transcript
  assert_contains "$(hook worker 'git -C /tmp/wt -c user.name=a commit -m x')" "mattpocock-skills:tdd"
}

test_a_worker_that_called_tdd_hears_nothing() {
  transcript mattpocock-skills:tdd
  assert_eq "" "$(hook worker 'git commit -m x')"
}

test_a_command_that_is_not_a_commit_says_nothing() {
  transcript
  assert_eq "" "$(hook worker 'git log --grep commit')"
  assert_eq "" "$(hook worker 'echo commit')"
}

test_only_a_worker_is_told() {
  transcript
  assert_eq "" "$(hook orchestrator 'git commit -m x')"
  assert_eq "" "$(hook '' 'git commit -m x')"
}

test_an_unreadable_transcript_says_nothing() {
  rm -f "$TEST_TMPDIR/transcript.jsonl"
  assert_eq "" "$(hook worker 'git commit -m x')"
}

test_hooks_json_runs_the_check_after_bash() {
  assert_contains "$(jq -r '.hooks.PostToolUse[] | select(.matcher == "Bash") | .hooks[].command' "$PLUGIN_ROOT/hooks/hooks.json")" \
    "scripts/process-check-hook.sh"
}

test_quoted_option_values_and_an_environment_prefix_still_count() {
  transcript
  assert_contains "$(hook worker 'git -C "/a b" commit -m x')" "mattpocock-skills:tdd"
  assert_contains "$(hook worker 'git -c user.name="A B" commit -m x')" "mattpocock-skills:tdd"
  assert_contains "$(hook worker 'GIT_EDITOR=true git commit')" "mattpocock-skills:tdd"
}
