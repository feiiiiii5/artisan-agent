# shellcheck shell=bash
# end-gate.sh's release commit (#913): with end_gate.release_command and the two
# files it releases from (release_version_file, release_changelog) recorded,
# 'approve, merge and release' first commits the version bump and the changelog
# entry to the integration branch, so the run's last PR carries them. Sourced by
# end-gate.sh, whose get, apply, die, refuse and integration helpers it uses.

release_setting() { # key under end_gate
  local f="$MAIN/.artisan-agent/config.yml"
  [ -f "$f" ] || return 0
  "$SCRIPT_DIR/config.sh" get "end_gate.$1" --file "$f" | jq -r '. // empty' \
    || die "could not read end_gate.$1 from $f"
}

release_command() { release_setting release_command; }

# Whether the end gate writes the bump: all three settings are recorded.
release_bumps() {
  [ -n "$(release_command)" ] && [ -n "$(release_setting release_version_file)" ] \
    && [ -n "$(release_setting release_changelog)" ]
}

release_version_at() { # rev: the version file's version there, or nothing
  git -C "$MAIN" show "$1:$(release_setting release_version_file)" 2>/dev/null | jq -r '.version // empty' 2>/dev/null || true
}

# The newest version released or on the run's branch: main may have released
# since the run branched.
release_current() {
  { release_version_at "$(main_ref)"; release_version_at "$(integration_branch)"; } | sort -V | sed '/^$/d' | tail -1
}

release_next() { # version: the next minor
  local v=${1%%[-+]*} major= minor=
  IFS=. read -r major minor _ <<<"$v"
  echo "$major.$((minor + 1)).0"
}

release_newer() { # new current
  [[ "$1" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || return 1
  [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ]
}

release_entry() { # version: the changelog entry, a line per merged ticket
  printf '## %s (%s)\n\n' "$1" "$(date -u +%Y-%m-%d)"
  get -r '. as $s | .plan.scope[] | tostring | select($s.tickets[.].status? == "merged")
    | "- \($s.plan.tickets[.].title // "Ticket") (#\(.))"'
}

# The packet's section: nothing without a release command.
release_section() {
  local cur= next=
  [ -n "$(release_command)" ] || return 0
  echo "## Release"
  echo
  if ! release_bumps; then
    echo "The project records no \`end_gate.release_version_file\` and \`end_gate.release_changelog\`, so the end gate adds no version bump: the release command needs one already on the run's branch."
    echo
    return 0
  fi
  cur=$(release_current)
  if [ -z "$cur" ]; then
    echo "No version could be read from \`$(release_setting release_version_file)\`: \`approve --release\` is refused until it holds one."
    echo
    return 0
  fi
  next=$(release_next "$cur")
  echo "Version: $cur → **$next** (another: \`approve --release --version X.Y.Z\`). On release this entry is committed to \`$(release_setting release_changelog)\` in the run's PR:"
  echo
  release_entry "$next" | sed 's/^/    /'
  echo
}

# release_wanted [version]: the version to release, refusing a bad one.
release_wanted() {
  local cur= v=${1:-}
  cur=$(release_current)
  [ -n "$cur" ] || refuse "no version could be read from $(release_setting release_version_file)"
  # The bump would conflict with main's in the run's PR.
  [ "$cur" = "$(release_version_at "$(integration_branch)")" ] \
    || refuse "$(main_branch) is at $cur, newer than the run's branch: merge it into $(integration_branch) first, then approve again"
  ! git -C "$MAIN" merge-base --is-ancestor "$(suite_tip)" "$(main_ref)" 2>/dev/null \
    || refuse "the run's work is already on $(main_branch), so no PR can carry the version bump: approve --merge, then release by hand"
  [ -n "$v" ] || v=$(release_next "$cur")
  release_newer "$v" "$cur" || refuse "version $v is not an X.Y.Z newer than $cur"
  printf '%s\n' "$v"
}

# release_commit version: the bump and the entry on the integration branch,
# recorded as end_gate.release {version, parent, commit}.
release_commit() {
  local v=$1 wt= tip= vf= log= entry= ident=
  tip=$(suite_tip)
  vf=$(release_setting release_version_file); log=$(release_setting release_changelog)
  wt=$(integration_worktree)
  [ -z "$(git -C "$wt" status --porcelain)" ] || die "the integration worktree $wt has uncommitted changes"
  integration_at "$wt" "$tip"
  entry=$(release_entry "$v")
  # Only the version's own text changes, so the file keeps its layout.
  V="$v" awk '!done && sub(/"version"[ \t]*:[ \t]*"[^"]*"/, "\"version\": \"" ENVIRON["V"] "\"") { done = 1 } { print }' \
    "$wt/$vf" >"$RUN_DIR/release.tmp" && cat "$RUN_DIR/release.tmp" >"$wt/$vf" || die "could not write $vf"
  [ "$(jq -r .version "$wt/$vf")" = "$v" ] || die "could not set the version in $vf"
  [ -f "$wt/$log" ] || printf '# Changelog\n' >"$wt/$log"
  # Above the newest entry, else at the end.
  E="$entry" awk '!done && /^## / { print ENVIRON["E"] "\n"; done = 1 } { print }
    END { if (!done) print "\n" ENVIRON["E"] }' "$wt/$log" >"$RUN_DIR/release.tmp" \
    && cat "$RUN_DIR/release.tmp" >"$wt/$log" || die "could not write $log"
  rm -f "$RUN_DIR/release.tmp"
  ident=$(git_id)
  git -C "$wt" add -- "$vf" "$log" >&2 || die "could not stage the release files"
  # shellcheck disable=SC2086
  git -C "$wt" $ident commit -q -m "Release $v" >&2 || die "could not commit the release"
  apply '.end_gate.release = {version: $v, parent: $p, commit: $c} | event({event: "release-committed", version: $v, commit: $c}; $now)' \
    --arg v "$v" --arg p "$tip" --arg c "$(git -C "$wt" rev-parse HEAD)"
}

# release_carry branch: the run's last PR branch gets the release commit.
release_carry() {
  local branch=$1 c= p= tmp= ident=
  c=$(get -r '.end_gate.release.commit // empty')
  [ -n "$c" ] || return 0
  ! git -C "$MAIN" merge-base --is-ancestor "$c" "$branch" || return 0
  p=$(get -r '.end_gate.release.parent')
  if [ "$(git -C "$MAIN" rev-parse "$branch")" = "$p" ]; then
    git -C "$MAIN" branch -f "$branch" "$c" >/dev/null || die "could not add the release commit to $branch"
    return 0
  fi
  tmp="$WT_ROOT/$RUN_ID-release"
  rm -rf "$tmp"; git -C "$MAIN" worktree prune
  git -C "$MAIN" worktree add -q --detach "$tmp" "$branch" || die "could not make a worktree for $branch"
  ident=$(git_id)
  # shellcheck disable=SC2086
  if ! git -C "$tmp" $ident cherry-pick "$c" >/dev/null 2>&1; then
    git -C "$MAIN" worktree remove --force "$tmp"
    refuse "$branch: the release commit ${c:0:7} does not apply to it; cut one PR per run, or add the bump by hand"
  fi
  git -C "$MAIN" branch -f "$branch" "$(git -C "$tmp" rev-parse HEAD)" >/dev/null || die "could not add the release commit to $branch"
  git -C "$MAIN" worktree remove --force "$tmp"
}
