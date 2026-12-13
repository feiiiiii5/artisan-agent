# This repo records its release step (#890), so its end gate offers 'approve,
# merge and release'. Runs the real packet over a fixture run with this repo's
# own config.

. "$TESTS_DIR/helpers/run-state.sh"
. "$TESTS_DIR/helpers/end-gate-run.sh"

REPO_ROOT=$(cd "$PLUGIN_ROOT/../.." && pwd)

test_this_repos_config_records_the_release_script() {
  assert_eq '"bash scripts/release.sh"' \
    "$("$PLUGIN_ROOT/scripts/config.sh" get end_gate.release_command --file "$REPO_ROOT/.artisan-agent/config.yml")"
  [ -f "$REPO_ROOT/scripts/release.sh" ] || fail "no scripts/release.sh"
  # The end gate bumps the two files the script releases from (#913).
  local key= file=
  for key in release_version_file release_changelog; do
    file=$("$PLUGIN_ROOT/scripts/config.sh" get "end_gate.$key" --file "$REPO_ROOT/.artisan-agent/config.yml" | jq -r .)
    [ -f "$REPO_ROOT/$file" ] || fail "end_gate.$key names no file: $file"
    grep -q "$file" "$REPO_ROOT/scripts/release.sh" || fail "release.sh does not read $file"
  done
}

test_the_end_gate_offers_merge_and_release_with_this_repos_config() {
  setup_end '[{"kind": "end"}]'
  cp "$REPO_ROOT/.artisan-agent/config.yml" "$PROJECT/.artisan-agent/config.yml"
  assert_contains "$("$PLUGIN_ROOT/scripts/end-gate.sh" packet "$RUN_DIR")" "- **approve, merge and release**"
}
