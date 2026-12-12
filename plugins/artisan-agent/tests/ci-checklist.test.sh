# The CI checklist (#196), as /artisan-agent:ci shows it (ci.sh checklist) and
# files the items the Artisan names (ci.sh checklist-file), through the
# provider adapter's checklist setup operations (#826, ADR 0007). Fixtures: a
# riley-like repo (unsharded e2e, retries 0, no caching) and a claudia-like one
# (every item in place). Read-only, bash 3.2-safe.

CI="$PLUGIN_ROOT/skills/ci/scripts/ci.sh"
CL() { "$CI" checklist --repo "$1"; }
FIX="$TESTS_DIR/fixtures/ci-checklist"
. "$TESTS_DIR/helpers/run-state.sh"

ITEMS="Shard the slow suite
Cache dependencies and browsers
Cheap checks first, fail fast
Cancel superseded runs
Skip a tree that already passed
Retry in the job, with a quarantine list
One gate command
No second run on main
Docs-only changes run nothing
Per-test timings kept
The merge-gate time limit is recorded"

# status of one item in a table
status_of() { # table item
  printf '%s\n' "$1" | awk -F'|' -v item="$2" '{ n=$2; gsub(/^ +| +$/, "", n); if (n == item) { s=$3; gsub(/ /, "", s); print s } }' # portable: a single-line name
}

all_are() { # table status
  local item=
  while IFS= read -r item; do
    assert_eq "$2" "$(status_of "$1" "$item")" "$item"
  done <<EOF2
$ITEMS
EOF2
}

test_riley_like_workflow_has_every_item_missing() {
  all_are "$(CL "$FIX/riley")" missing
}

test_claudia_like_workflow_has_every_item_present() {
  all_are "$(CL "$FIX/claudia")" present
}

test_a_repo_with_no_workflow_has_every_item_na() {
  all_are "$(CL "$FIX/none")" n/a
}

test_each_row_has_a_how_to_and_a_reference_link() {
  local out= line=
  out=$(CL "$FIX/riley")
  assert_eq 13 "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" "header, rule and 11 items"
  while IFS= read -r line; do
    assert_contains "$line" '`${CLAUDE_PLUGIN_ROOT}/references/ci.md#'
  done <<EOF2
$(printf '%s\n' "$out" | tail -n +3)
EOF2
  assert_contains "$out" "retries: 0 today"
}

test_every_reference_link_has_an_entry_in_the_reference() {
  local a= out=
  out=$(CL "$FIX/riley")
  for a in $(printf '%s\n' "$out" | grep -o 'ci.md#[a-z-]*' | sed 's/ci.md#//'); do
    grep -q "^## $a\$" "$PLUGIN_ROOT/references/ci.md" || fail "no entry ## $a in references/ci.md"
  done
}

test_it_never_changes_the_repo() {
  local d="$TEST_TMPDIR/copy" before= after=
  mkdir -p "$d" && cp -R "$FIX/claudia/." "$d/"
  before=$(cd "$d" && find . -type f | sort | xargs cksum; find . -type f -newer "$CI" | wc -l)
  CL "$d" >/dev/null
  after=$(cd "$d" && find . -type f | sort | xargs cksum; find . -type f -newer "$CI" | wc -l)
  assert_eq "$before" "$after"
}

test_a_retry_without_a_quarantine_list_is_missing() {
  local d="$TEST_TMPDIR/r" out=
  mkdir -p "$d" && cp -R "$FIX/riley/." "$d/"
  printf 'export default defineConfig({ retries: 2 });\n' >"$d/playwright.config.ts"
  out=$(CL "$d")
  assert_eq missing "$(status_of "$out" "Retry in the job, with a quarantine list")"
  assert_contains "$out" "retries are set but no quarantine list"
  printf 'a.spec.ts: x #1 flaky\n' >"$d/quarantine.txt"
  assert_eq present "$(status_of "$(CL "$d")" "Retry in the job, with a quarantine list")"
}

test_a_workflow_filter_without_skip_paths_is_missing() {
  local d="$TEST_TMPDIR/c" out=
  mkdir -p "$d" && cp -R "$FIX/claudia/." "$d/"
  printf 'merge_gate_skip_paths: []\n' >"$d/.artisan-agent/config.yml"
  out=$(CL "$d")
  assert_eq missing "$(status_of "$out" "Docs-only changes run nothing")"
  assert_contains "$out" "merge_gate_skip_paths is empty"
  assert_eq missing "$(status_of "$out" "The merge-gate time limit is recorded")"
}

test_no_push_trigger_makes_no_second_run_on_main_na() {
  local d="$TEST_TMPDIR/p" out=
  mkdir -p "$d" && cp -R "$FIX/riley/." "$d/"
  printf 'name: CI\non:\n  pull_request:\njobs:\n  t:\n    runs-on: ubuntu-latest\n    steps:\n      - run: npm test\n' >"$d/.github/workflows/ci.yml"
  assert_eq n/a "$(status_of "$(CL "$d")" "No second run on main")"
}

test_a_cache_used_as_the_record_is_flagged() {
  local d="$TEST_TMPDIR/k" out=
  mkdir -p "$d/.github/workflows"
  printf 'on:\n  push:\njobs:\n  t:\n    steps:\n      - uses: actions/cache@v4\n        with:\n          key: passed-${{ github.sha }}-tree\n          path: .passed\n' >"$d/.github/workflows/ci.yml"
  out=$(CL "$d")
  assert_eq missing "$(status_of "$out" "Skip a tree that already passed")"
  assert_contains "$out" "a cache is used as the record"
}

test_the_reference_says_why_actions_cache_cannot_hold_the_record() {
  local r="$PLUGIN_ROOT/references/ci.md"
  grep -q 'cannot be restored by the base branch' "$r" || fail "missing the GitHub quote"
  grep -q 'actions/artifacts?name=' "$r" || fail "missing the artifact lookup"
  grep -q 'merge commit' "$r" || fail "missing the merge-commit rule"
  grep -q 'names the run it relied on' "$r" || fail "missing the named run"
  grep -q 'run in full' "$r" || fail "missing the failed-lookup rule"
  grep -q 'retries hide real flakes' "$r" || fail "missing the retries trade-off"
}

test_a_directory_that_does_not_exist_is_an_error() {
  assert_status 1 CL "$TEST_TMPDIR/does-not-exist"
}

test_the_checklist_comes_from_the_projects_provider_adapter() {
  local d="$TEST_TMPDIR/o" out="" status=0
  mkdir -p "$d" && cp -R "$FIX/riley/." "$d/"
  mkdir -p "$d/.artisan-agent"
  printf 'ci_gate:\n  provider: jenkins\n' >"$d/.artisan-agent/config.yml"
  out=$(CL "$d" 2>&1) || status=$?
  assert_eq 2 "$status" "a provider with no adapter"
  assert_contains "$out" 'no adapter for CI provider "jenkins"'
  assert_not_contains "$out" "| Item | Status |"
}

test_realistic_spellings_are_read_the_way_a_person_reads_them() {
  local d="$TEST_TMPDIR/s" out=
  mkdir -p "$d/.github/workflows"
  printf 'on: [push, pull_request]\nconcurrency:\n  group: g\n  cancel-in-progress: ${{ github.ref != '"'"'refs/heads/main'"'"' }}\njobs:\n  t:\n    steps:\n      - uses: actions/setup-node@v4\n        with:\n          cache: false\n' >"$d/.github/workflows/ci.yml"
  printf 'export default defineConfig({ retries: process.env.CI ? 2 : 0 });\n' >"$d/playwright.config.ts"
  out=$(CL "$d")
  assert_eq missing "$(status_of "$out" "No second run on main")" "an inline push trigger is a push trigger"
  assert_eq present "$(status_of "$out" "Cancel superseded runs")" "an expression is not false"
  assert_eq missing "$(status_of "$out" "Cache dependencies and browsers")" "cache: false is no cache"
  assert_contains "$out" "retries are set but no quarantine list"
}

test_skip_paths_from_the_agent_standards_repo_count_as_set() {
  local d="$TEST_TMPDIR/c" src="$TEST_TMPDIR/teamsrc/acme/standards" out=
  export ARTISAN_TEAM_CACHE="$TEST_TMPDIR/teamcache" ARTISAN_TEAM_URL_BASE="$TEST_TMPDIR/teamsrc/"
  mkdir -p "$d" "$src/.artisan-agent" && cp -R "$FIX/claudia/." "$d/"
  printf 'merge_gate_skip_paths: [docs/*]\n' >"$src/.artisan-agent/config.yml"
  git_quiet -C "$src" init
  git_quiet -C "$src" add -A
  git_quiet -C "$src" commit -m standards
  printf 'agent_standards_repo: acme/standards\n' >"$d/.artisan-agent/config.yml"
  out=$(CL "$d")
  assert_eq present "$(status_of "$out" "Docs-only changes run nothing")"
}

# ci.sh checklist-file files the missing items the Artisan names, by their
# anchor, as needs-triage tickets through tracker.sh; nothing else is filed.
tracker() {
  export FAKE_GH_DIR="$TEST_TMPDIR/tracker" FAKE_GH_REPO=owner/repo
  mkdir -p "$FAKE_GH_DIR"
  PATH="$TESTS_DIR/fixtures/fake-gh:$PATH"
}
filed() { ls "$FAKE_GH_DIR"/issue-*.json 2>/dev/null | wc -l | tr -d ' '; }

test_the_named_missing_items_are_filed_as_needs_triage_tickets() {
  local d="$TEST_TMPDIR/f" out=""
  mkdir -p "$d" && cp -R "$FIX/riley/." "$d/"
  tracker
  out=$("$CI" checklist-file shard cache --repo "$d" --tracker-repo owner/repo)
  assert_eq 2 "$(filed)"
  assert_eq '["shard","cache"]' "$(jq -c 'map(.anchor)' <<<"$out")"
  assert_eq "#1" "$(jq -r '.[0].ticket' <<<"$out")"
  assert_eq "CI checklist: Shard the slow suite" "$(jq -r .title "$FAKE_GH_DIR/issue-1.json")"
  assert_eq "needs-triage" "$(jq -r '.labels[].name' "$FAKE_GH_DIR/issue-1.json")"
  assert_contains "$(jq -r .body "$FAKE_GH_DIR/issue-1.json")" 'the `shard` entry of `references/ci.md`'
  assert_not_contains "$(jq -r .body "$FAKE_GH_DIR/issue-1.json")" 'CLAUDE_PLUGIN_ROOT' "a tracker reader can't expand it"
  assert_contains "$(jq -r .body "$FAKE_GH_DIR/issue-2.json")" "turn on the setup action's cache:"
}

test_nothing_is_filed_without_a_named_item() {
  tracker
  assert_status 2 "$CI" checklist-file --repo "$FIX/riley" --tracker-repo owner/repo
  assert_status 2 "$CI" checklist-file SHARD --repo "$FIX/riley" --tracker-repo owner/repo
  assert_eq 0 "$(filed)"
}

test_an_item_that_is_not_missing_or_unknown_files_nothing() {
  tracker
  assert_status 1 "$CI" checklist-file shard cache --repo "$FIX/claudia" --tracker-repo owner/repo
  assert_status 1 "$CI" checklist-file shard sharding --repo "$FIX/riley" --tracker-repo owner/repo
  assert_eq 0 "$(filed)"
}

test_setup_no_longer_prints_the_checklist_and_the_ci_skill_does() {
  local setup="$PLUGIN_ROOT/skills/setup/PROJECT.md" ci="$PLUGIN_ROOT/skills/ci/SKILL.md"
  assert_not_contains "$(cat "$setup")" "ci-checklist.sh"
  [ ! -e "$PLUGIN_ROOT/skills/setup/scripts/ci-checklist.sh" ] || fail "setup still has its checklist script"
  assert_contains "$(cat "$ci")" "ci.sh checklist"
  assert_contains "$(cat "$ci")" "ci.sh checklist-file"
}
