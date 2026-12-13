#!/usr/bin/env bash
# This repo's release step (#890), run at the merged default branch: by the end
# gate after 'approve, merge and release' (end_gate.release_command), or by hand.
#
# Usage: scripts/release.sh
#
# Tags v<version> (plugin.json's version), publishes the GitHub release with
# that version's CHANGELOG.md entry as its notes, then updates the installed
# plugin at user scope and at project scope in the main checkout. It refuses,
# publishing nothing, when HEAD is not origin's default branch, the tag exists,
# the changelog has no entry, or either file has
# uncommitted edits. The version bump and the entry are merged
# before it runs.
set -euo pipefail

PLUGIN=artisan-agent@artisan-agent

die() { echo "release.sh: $*" >&2; exit 1; }

# The first worktree listed is the main checkout. Read before the cd below.
main_checkout=$(git worktree list --porcelain | sed -n '1s/^worktree //p')
cd "$(git rev-parse --show-toplevel)"

# What is published is read from the files, so they must be the tagged commit's.
git diff --quiet HEAD -- plugins/artisan-agent/.claude-plugin/plugin.json plugins/artisan-agent/CHANGELOG.md \
  || die "plugin.json or CHANGELOG.md has uncommitted edits"

version=$(jq -r '.version // empty' plugins/artisan-agent/.claude-plugin/plugin.json)
[ -n "$version" ] || die "plugin.json has no version"
tag="v$version"

head=$(git rev-parse HEAD)
main_head=$(git ls-remote origin HEAD | cut -f1)
[ "$head" = "$main_head" ] || die "HEAD (${head:0:7}) is not origin's default branch (${main_head:0:7}); release the merged branch"

remote_tag=$(git ls-remote --tags origin "refs/tags/$tag") || die "could not list origin's tags"
if [ -n "$remote_tag" ] || git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
  die "tag $tag already exists: bump the version in plugin.json, or remove a tag left without a release"
fi

# The entry's body: everything under '## <version>' up to the next '## ',
# without the blank lines around it.
notes=$(V="$version" awk '
  /^## / { on = ($2 == ENVIRON["V"]); next }
  on && (NF || seen) { seen = 1; print }
' plugins/artisan-agent/CHANGELOG.md)
[ -n "$notes" ] || die "CHANGELOG.md has no entry for $version"

git tag "$tag" "$head"
git push -q origin "refs/tags/$tag" || { git tag -d "$tag" >/dev/null; die "could not push $tag"; }
if ! gh release create "$tag" --verify-tag --title "$version" --notes-file - <<<"$notes"; then
  # gh can fail after publishing. Take the tag back, so this can be run again,
  # only when gh says there is no release.
  if view=$(gh release view "$tag" 2>&1); then
    echo "release.sh: gh reported a failure, but the release $tag exists" >&2
  else
    case "$view" in
      *"release not found"*)
        git push -q origin ":refs/tags/$tag" || echo "release.sh: remove the tag $tag from origin by hand" >&2
        git tag -d "$tag" >/dev/null
        die "could not create the release $tag" ;;
      *) die "could not create the release $tag, nor tell whether it exists; the tag is kept: $view" ;;
    esac
  fi
fi
echo "Released $tag."

# The release is out, so a failed update only says what to run: failing here
# would make the end gate run this again, and the tag now exists.
update() { # directory claude-argument...
  local dir=
  dir=$1
  shift
  (cd "$dir" && claude "$@") || echo "release.sh: $tag is released, but this failed in $dir; run it by hand: claude $*" >&2
}

command -v claude >/dev/null || { echo "release.sh: no claude on PATH; the installed plugin is not updated" >&2; exit 0; }
update "$main_checkout" plugin marketplace update "${PLUGIN#*@}"
update "$main_checkout" plugin update "$PLUGIN" --scope user
update "$main_checkout" plugin update "$PLUGIN" --scope project
