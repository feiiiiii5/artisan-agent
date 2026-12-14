# end-gate.sh (#913): 'approve, merge and release' first commits the version bump
# and the changelog entry to the run's PR, so the release step has a version to
# tag. Fake `gh`; nothing reaches GitHub.

. "$TESTS_DIR/helpers/run-state.sh"

E="$PLUGIN_ROOT/scripts/end-gate.sh"

. "$TESTS_DIR/helpers/end-gate-run.sh"

export ARTISAN_CHECK_POLL_SECONDS=0 ARTISAN_CHECK_GRACE_SECONDS=0

project_files() {
  printf '{\n  "name": "sample",\n  "version": "1.2.0",\n  "dependencies": ["a"]\n}\n' >"$PROJECT/plugin.json"
  printf '# Changelog\n\n## 1.2.0 (2026-01-01)\n\n- Old.\n' >"$PROJECT/CHANGELOG.md"
  git_quiet -C "$PROJECT" add plugin.json CHANGELOG.md
  git_quiet -C "$PROJECT" commit -m "version files"
}

# The release command tags plugin.json's version, and fails when the tag exists.
release_config() {
  cat >>"$PROJECT/.artisan-agent/config.yml" <<'YML'
end_gate:
  release_command: v=v$(jq -r .version plugin.json); git tag "$v"
  release_version_file: plugin.json
  release_changelog: CHANGELOG.md
YML
}

ready() { # [gates-json]
  # The default sits in a variable: bash 3.2 keeps the backslash of an escaped
  # brace inside "${1:-...}", which made the gates JSON invalid on macOS.
  local gates='[{"kind": "end"}]'
  setup_end "${1:-$gates}"
  release_config
  "$E" open "$RUN_DIR" >/dev/null
}

at() { git -C "$PROJECT" show "$1"; } # rev:path
tip() { git -C "$PROJECT" rev-parse run/r1; }

test_the_packet_proposes_the_next_minor_version_and_its_changelog_entry() {
  setup_end '[{"kind": "end"}]'
  release_config
  local body=
  body=$("$E" packet "$RUN_DIR")
  assert_contains "$body" "## Release"
  assert_contains "$body" "1.2.0 → **1.3.0**"
  assert_contains "$body" "## 1.3.0 ($(date -u +%Y-%m-%d))"
  assert_contains "$body" "- Ticket 2 (#2)"
  assert_contains "$body" "--version"
}

test_approve_release_commits_the_bump_and_entry_before_cut() {
  ready
  local before=
  before=$(tip)
  "$E" approve "$RUN_DIR" --release >/dev/null
  assert_eq "$before" "$(git -C "$PROJECT" rev-parse run/r1^)"
  assert_eq 1.3.0 "$(at run/r1:plugin.json | jq -r .version)"
  assert_contains "$(at run/r1:plugin.json)" '"dependencies": ["a"]'
  assert_eq "## 1.3.0 ($(date -u +%Y-%m-%d))" "$(at run/r1:CHANGELOG.md | grep '^## ' | head -1)"
  assert_contains "$(at run/r1:CHANGELOG.md)" "- Ticket 3 (#3)"
  assert_contains "$(at run/r1:CHANGELOG.md)" "- Old."
  cut_all
}

test_the_artisan_can_change_the_version_when_approving() {
  ready
  assert_status 6 "$E" approve "$RUN_DIR" --release --version 1.2.0
  assert_status 6 "$E" approve "$RUN_DIR" --release --version next
  assert_eq open "$("$E" status "$RUN_DIR")"
  "$E" approve "$RUN_DIR" --release --version 2.0.0 >/dev/null
  assert_eq 2.0.0 "$(at run/r1:plugin.json | jq -r .version)"
}

test_one_pr_per_slice_carries_the_release_commit_on_the_last_pr() {
  setup_end
  product_boundary slice
  release_config
  "$E" open "$RUN_DIR" >/dev/null
  "$E" approve "$RUN_DIR" --release >/dev/null
  cut_all
  assert_eq 1.2.0 "$(at pr/r1/1:plugin.json | jq -r .version)"
  assert_eq 1.3.0 "$(at pr/r1/2:plugin.json | jq -r .version)"
}

test_a_suite_green_before_the_release_commit_still_stands() {
  ready
  "$SCRIPTS/state.sh" update "$RUN_DIR" '.plan.suite_command = "true" | .end_gate.suite = {tip: $t, command: "true", passed: true}' --arg t "$(tip)"
  "$E" approve "$RUN_DIR" --release >/dev/null
  cut_all
}

test_the_release_step_tags_the_bumped_version_after_the_merge() {
  ready
  git -C "$PROJECT" tag v1.2.0
  "$E" approve "$RUN_DIR" --release >/dev/null
  cut_all
  git_quiet -C "$PROJECT" merge --no-ff -m "PR 1" run/r1
  printf '[{"name":"linux","bucket":"pass"}]\n' >"$FAKE_GH_DIR/pr-checks-1"
  "$E" finish "$RUN_DIR" >/dev/null
  git -C "$PROJECT" rev-parse -q --verify v1.3.0 >/dev/null || fail "v1.3.0 was not tagged"
}

test_without_a_release_command_the_end_gate_adds_no_commit() {
  setup_end '[{"kind": "end"}]'
  printf 'end_gate:\n  release_version_file: plugin.json\n  release_changelog: CHANGELOG.md\n' >>"$PROJECT/.artisan-agent/config.yml"
  "$E" open "$RUN_DIR" >/dev/null
  assert_not_contains "$("$E" packet "$RUN_DIR")" "## Release"
  local before=
  before=$(tip)
  "$E" approve "$RUN_DIR" --merge >/dev/null
  assert_eq "$before" "$(tip)"
}

commit_on() { # dir version: a release made outside the run
  sed -i.bak "s/\"version\": \"[^\"]*\"/\"version\": \"$2\"/" "$1/plugin.json"
  rm "$1/plugin.json.bak"
  git_quiet -C "$1" commit -qam "outside $2"
}

test_an_unreadable_version_is_said_and_refused() {
  setup_end '[{"kind": "end"}]'
  release_config
  sed -i.bak 's/release_version_file: .*/release_version_file: missing.json/' "$PROJECT/.artisan-agent/config.yml"
  assert_contains "$("$E" packet "$RUN_DIR")" "No version could be read"
  "$E" open "$RUN_DIR" >/dev/null
  assert_status 6 "$E" approve "$RUN_DIR" --release
}

test_a_release_on_main_since_the_run_branched_is_refused() {
  ready
  commit_on "$PROJECT" 1.3.0
  local before=
  before=$(tip)
  assert_status 6 "$E" approve "$RUN_DIR" --release
  assert_eq "$before" "$(tip)"
}

test_work_already_on_main_is_refused_for_release() {
  ready
  git_quiet -C "$PROJECT" merge --no-ff -m "PR by hand" run/r1
  assert_status 6 "$E" approve "$RUN_DIR" --release
  assert_eq open "$("$E" status "$RUN_DIR")"
}

test_a_version_is_refused_when_the_end_gate_writes_no_bump() {
  setup_end '[{"kind": "end"}]'
  printf 'end_gate:\n  release_command: true\n' >>"$PROJECT/.artisan-agent/config.yml"
  "$E" open "$RUN_DIR" >/dev/null
  assert_status 6 "$E" approve "$RUN_DIR" --release --version 2.0.0
}

test_the_packet_says_the_suite_ran_on_the_release_commits_parent() {
  ready
  local parent=
  parent=$(tip)
  "$SCRIPTS/state.sh" update "$RUN_DIR" '.plan.suite_command = "true" | .end_gate.suite = {tip: $t, command: "true", passed: true, log: "l"}' --arg t "$parent"
  "$E" approve "$RUN_DIR" --release >/dev/null
  assert_contains "$("$E" packet "$RUN_DIR")" "**Green** on \`${parent:0:7}\`, the release commit's parent"
}
