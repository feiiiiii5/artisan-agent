# Static check: no tracked file holds a merge-conflict marker. A merge
# committed them into scripts/README.md and the verifier, the merge gate and
# every later merge passed (#981). Bash 3.2-safe.

# Files that hold marker lines on purpose (a fixture, a doc quoting one), one
# path from the repo root per line. Add one only with a comment above it saying
# why; lines starting with # are skipped.
CONFLICT_MARKER_ALLOW='
'

# conflict_markers <repo> [allow list]: prints file:line:text for each marker
# line in a tracked file; fails when git can't search.
conflict_markers() {
  local repo="$1" allow="${2:-}" path= rc=0
  set --
  while IFS= read -r path; do
    case "$path" in ''|'#'*) continue ;; esac
    set -- "$@" ":(exclude,literal)$path"
  done <<< "$allow"
  git -C "$repo" grep -nIE '^(<<<<<<< |>>>>>>> |=======$)' -- . "$@" || rc=$?
  [ "$rc" -le 1 ]
}

test_no_tracked_file_holds_a_conflict_marker() {
  local root= hits=
  root=$(git -C "$PLUGIN_ROOT" rev-parse --show-toplevel)
  hits=$(conflict_markers "$root" "$CONFLICT_MARKER_ALLOW") || fail "git grep could not search $root"
  [ -z "$hits" ] || fail "committed merge-conflict markers (resolve them, or add the file to CONFLICT_MARKER_ALLOW):
$hits"
}

# A scratch commit holding $2 as the file $1.
scratch_commit() {
  [ -d repo ] || git init -q -b main repo
  mkdir -p "repo/$(dirname "$1")"
  printf "$2" > "repo/$1"
  git -C repo add -A
  git -C repo commit -qm "$1"
}

test_each_committed_marker_is_named_with_its_file_and_line() {
  scratch_commit docs/README.md 'a\n<<<<<<< HEAD\nb\n=======\nc\n>>>>>>> run/p1\n'
  assert_eq "docs/README.md:2:<<<<<<< HEAD
docs/README.md:4:=======
docs/README.md:6:>>>>>>> run/p1" "$(conflict_markers repo)"
}

test_lines_that_only_resemble_a_marker_pass() {
  scratch_commit a.md '========\n======= x\n  <<<<<<< HEAD\n<<<<<<<x\nsay >>>>>>> y\n'
  assert_eq "" "$(conflict_markers repo)"
}

test_an_untracked_file_is_not_scanned() {
  scratch_commit a.md 'a\n'
  printf '<<<<<<< HEAD\n' > repo/untracked.md
  assert_eq "" "$(conflict_markers repo)"
}

test_an_allow_listed_file_is_skipped() {
  scratch_commit fixtures/quoted.txt '<<<<<<< HEAD\n'
  scratch_commit other.txt '>>>>>>> x\n'
  assert_eq "other.txt:1:>>>>>>> x" "$(conflict_markers repo '
# a fixture
fixtures/quoted.txt
')"
}

test_a_search_that_fails_does_not_pass() {
  mkdir plain
  ! GIT_CEILING_DIRECTORIES="$TEST_TMPDIR" conflict_markers plain 2>/dev/null ||
    fail "passed on a folder git can't search"
}
