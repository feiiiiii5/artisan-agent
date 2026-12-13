# This repo's release step, scripts/release.sh (#890): what the end gate's
# 'approve, merge and release' runs here, recorded in .artisan-agent/config.yml
# as end_gate.release_command. It releases this repo, not a user's, so it and
# its tests live at repo level and don't ship in the plugin. A fake `gh` and
# `claude` and a local bare remote; nothing reaches GitHub.

REPO_ROOT=$(cd "$PLUGIN_ROOT/../.." && pwd)
RELEASE="$REPO_ROOT/scripts/release.sh"

g() { git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c tag.gpgsign=false "$@" >/dev/null 2>&1; }

# A clone of a bare origin with version 1.2.0 and its entry merged on main,
# and a detached worktree of it, as the end gate releases from.
fixture() {
  local bin="$TEST_TMPDIR/bin"
  mkdir -p "$bin" main/plugins/artisan-agent/.claude-plugin
  g init --bare -b main origin.git
  g init -b main main
  printf '{\n  "name": "artisan-agent",\n  "version": "1.2.0"\n}\n' >main/plugins/artisan-agent/.claude-plugin/plugin.json
  printf '# Changelog\n\nIntro.\n\n## 1.2.0 (2026-01-02)\n\nThe summary.\n\n- **A:** one (#1).\n\n## 1.1.0 (2026-01-01)\n\n- Older.\n' >main/plugins/artisan-agent/CHANGELOG.md
  g -C main add -A
  g -C main commit -m release
  g -C main remote add origin "$TEST_TMPDIR/origin.git"
  g -C main push origin main
  g -C main worktree add --detach "$TEST_TMPDIR/wt" origin/main
  cat >"$bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
  "release create")
    [ ! -e "$TEST_TMPDIR/gh-fails" ] || exit 1
    printf '%s\n' "$*" >"$TEST_TMPDIR/release-args"
    while [ $# -gt 1 ]; do
      [ "$1" != --notes-file ] || cat "$2" >"$TEST_TMPDIR/notes"
      shift
    done
    [ ! -e "$TEST_TMPDIR/gh-response-lost" ] || exit 1 ;;
  "release view")
    [ ! -e "$TEST_TMPDIR/gh-view-down" ] || { echo "HTTP 502" >&2; exit 1; }
    [ -e "$TEST_TMPDIR/release-args" ] || { echo "release not found" >&2; exit 1; } ;;
  *) exit 1 ;;
esac
GH
  cat >"$bin/claude" <<'CLAUDE'
#!/usr/bin/env bash
printf '%s in %s\n' "$*" "$(pwd -P)" >>"$TEST_TMPDIR/claude-calls"
[ ! -e "$TEST_TMPDIR/claude-fails" ]
CLAUDE
  chmod +x "$bin/gh" "$bin/claude"
  export PATH="$bin:$PATH"
  cd wt
}

remote_tag() { git -C "$TEST_TMPDIR/origin.git" rev-parse -q --verify "refs/tags/$1" || true; }

# refused message: release.sh fails saying it, with nothing published.
refused() {
  local out= rc=0
  out=$(bash "$RELEASE" 2>&1) || rc=$?
  [ "$rc" -ne 0 ] || fail "release.sh did not refuse: $out"
  assert_contains "$out" "$1"
  [ ! -e "$TEST_TMPDIR/release-args" ] || fail "a release was created"
  [ ! -e "$TEST_TMPDIR/claude-calls" ] || fail "the plugin was updated"
}

test_it_tags_the_version_and_releases_it_with_the_changelog_entry_as_notes() {
  fixture
  bash "$RELEASE"
  assert_eq "$(git rev-parse HEAD)" "$(remote_tag v1.2.0)"
  assert_contains "$(cat "$TEST_TMPDIR/release-args")" "release create v1.2.0 --verify-tag --title 1.2.0"
  assert_eq "$(printf 'The summary.\n\n- **A:** one (#1).')" "$(cat "$TEST_TMPDIR/notes")"
}

test_it_updates_the_installed_plugin_at_user_scope_and_in_the_main_checkout() {
  fixture
  bash "$RELEASE"
  local main=
  main=$(cd "$TEST_TMPDIR/main" && pwd -P)
  assert_contains "$(cat "$TEST_TMPDIR/claude-calls")" "plugin marketplace update artisan-agent in "
  assert_contains "$(cat "$TEST_TMPDIR/claude-calls")" "plugin update artisan-agent@artisan-agent --scope user in "
  assert_contains "$(cat "$TEST_TMPDIR/claude-calls")" "plugin update artisan-agent@artisan-agent --scope project in $main"
}

test_a_failed_plugin_update_does_not_fail_a_published_release() {
  fixture
  touch "$TEST_TMPDIR/claude-fails"
  local out=
  out=$(bash "$RELEASE" 2>&1) || fail "release.sh failed after publishing: $out"
  assert_contains "$out" "claude plugin update artisan-agent@artisan-agent"
}

test_it_refuses_when_the_tag_is_already_on_the_remote() {
  fixture
  g push origin HEAD:refs/tags/v1.2.0
  refused "tag v1.2.0 already exists"
}

test_it_refuses_when_the_tag_exists_only_locally() {
  fixture
  g tag v1.2.0
  refused "tag v1.2.0 already exists"
}

test_it_refuses_a_version_with_no_changelog_entry() {
  fixture
  sed -i.bak 's/1\.2\.0/1.2/' plugins/artisan-agent/.claude-plugin/plugin.json
  rm plugins/artisan-agent/.claude-plugin/plugin.json.bak
  g commit -am 'version 1.2'
  g push origin HEAD:main
  refused "no entry for 1.2"
  assert_eq "" "$(remote_tag v1.2)"
}

test_it_refuses_a_commit_that_is_not_the_merged_default_branch() {
  fixture
  g commit --allow-empty -m unmerged
  refused "not origin's default branch"
  assert_eq "" "$(remote_tag v1.2.0)"
}

test_a_release_gh_refuses_leaves_no_tag_so_it_can_be_run_again() {
  fixture
  touch "$TEST_TMPDIR/gh-fails"
  assert_status 1 bash "$RELEASE"
  assert_eq "" "$(remote_tag v1.2.0)"
  rm "$TEST_TMPDIR/gh-fails"
  bash "$RELEASE"
  assert_eq "$(git rev-parse HEAD)" "$(remote_tag v1.2.0)"
}

test_it_refuses_an_edit_the_tagged_commit_would_not_hold() {
  fixture
  echo "- **B:** not merged." >>plugins/artisan-agent/CHANGELOG.md
  refused "uncommitted"
}

test_a_release_that_was_published_though_gh_failed_keeps_its_tag_and_updates() {
  fixture
  touch "$TEST_TMPDIR/gh-response-lost"
  bash "$RELEASE"
  assert_eq "$(git rev-parse HEAD)" "$(remote_tag v1.2.0)"
  [ -e "$TEST_TMPDIR/claude-calls" ] || fail "the plugin was not updated"
}

test_the_tag_stays_when_gh_cannot_say_whether_the_release_exists() {
  fixture
  touch "$TEST_TMPDIR/gh-fails" "$TEST_TMPDIR/gh-view-down"
  assert_status 1 bash "$RELEASE"
  assert_eq "$(git rev-parse HEAD)" "$(remote_tag v1.2.0)"
}
