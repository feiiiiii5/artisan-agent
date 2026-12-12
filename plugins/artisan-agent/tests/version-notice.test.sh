# version-notice.sh: implement-plan and craft say first when the loaded plugin
# is behind the latest release, and nothing when it is current (#862).

# A plugin loaded at version $1, in the cache layout of one folder per version,
# and a gh that answers `release view` with tag $2 (empty: it fails).
loaded_plugin() {
  local v= tag=
  v=$1
  tag=$2
  CACHE="$TEST_TMPDIR/cache"
  mkdir -p "$CACHE/$v/scripts/lib" "$CACHE/$v/.claude-plugin" "$TEST_TMPDIR/bin"
  cp "$PLUGIN_ROOT/scripts/version-notice.sh" "$CACHE/$v/scripts/"
  cp "$PLUGIN_ROOT/scripts/lib/version-lib.sh" "$CACHE/$v/scripts/lib/"
  jq -n --arg v "$v" '{name:"artisan-agent",version:$v,repository:"https://github.com/acme/plugin"}' \
    >"$CACHE/$v/.claude-plugin/plugin.json"
  cat >"$TEST_TMPDIR/bin/gh" <<STUB
#!/usr/bin/env bash
[ "\$1 \$2" = "release view" ] && [ -n "$tag" ] || exit 1
echo "$tag"
STUB
  chmod +x "$TEST_TMPDIR/bin/gh"
  PATH="$TEST_TMPDIR/bin:$PATH"
}

notice() { "$CACHE/$1/scripts/version-notice.sh"; }

test_a_newer_release_names_both_versions_reload_and_the_update_command() {
  loaded_plugin 0.9.0 v0.10.0
  out=$(notice 0.9.0)
  assert_contains "$out" "0.9.0"
  assert_contains "$out" "0.10.0"
  assert_contains "$out" "/reload-plugins"
  assert_contains "$out" "claude plugin update artisan-agent@artisan-agent"
}

test_an_update_already_installed_needs_only_a_reload() {
  loaded_plugin 0.9.0 v0.10.0
  mkdir -p "$CACHE/0.10.0"
  out=$(notice 0.9.0)
  assert_contains "$out" "0.10.0"
  assert_contains "$out" "/reload-plugins"
  assert_not_contains "$out" "claude plugin update"
}

test_the_current_plugin_prints_nothing() {
  loaded_plugin 0.10.0 v0.10.0
  assert_eq "" "$(notice 0.10.0 2>&1)"
}

test_a_plugin_ahead_of_the_release_prints_nothing() {
  loaded_plugin 0.11.0 v0.10.0
  assert_eq "" "$(notice 0.11.0 2>&1)"
}

test_a_release_that_cannot_be_read_stops_nothing_and_says_so_on_stderr() {
  loaded_plugin 0.9.0 ""
  assert_eq "" "$(notice 0.9.0 2>err)"
  assert_contains "$(cat err)" "latest release"
}

# whole-tree rule: both front-door skills say the version notice first
test_implement_plan_and_craft_run_the_notice_before_their_first_step() {
  local f= first= step=
  for f in implement-plan craft; do
    f="$PLUGIN_ROOT/skills/$f/SKILL.md"
    first=$(grep -n 'scripts/version-notice.sh' "$f" | head -n 1 | cut -d: -f1)
    step=$(grep -n '^## ' "$f" | sed -n 2p | cut -d: -f1)
    [ -n "$first" ] && [ "$first" -lt "$step" ] || fail "$f: the notice is not its first section"
    # stdout only: an unreadable release must not be said by a current plugin.
    assert_contains "$(cat "$f")" 'scripts/version-notice.sh 2>/dev/null`' "$f"
    assert_contains "$(cat "$f")" "say it as printed, first" "$f"
  done
}

test_the_run_digest_opens_after_the_version_notice() {
  assert_contains "$(grep '^\*\*An open run first' "$PLUGIN_ROOT/skills/implement-plan/SKILL.md")" \
    "after the version notice"
}
