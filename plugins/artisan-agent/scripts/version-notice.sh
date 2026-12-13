#!/usr/bin/env bash
# Says when the loaded plugin is behind the latest release, for implement-plan
# and craft to say first (#862). Prints nothing when it is current or ahead,
# and never updates anything.
#
# Usage: version-notice.sh
# The latest release is the one `gh release view` gives for plugin.json's
# repository. When it can't be read, stderr says so. Always exits 0.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
# shellcheck source=lib/version-lib.sh
. "$HERE/lib/version-lib.sh"

repo=$(jq -r '.repository // empty' "$ROOT/.claude-plugin/plugin.json" 2>/dev/null) || repo=
latest=
[ -z "$repo" ] || latest=$(gh release view -R "$repo" --json tagName -q .tagName 2>/dev/null) || latest=
latest=${latest#v}
if [ -z "$latest" ]; then
  echo "version-notice.sh: couldn't read the latest release; not checking" >&2
  exit 0
fi

read -r own installed <<<"$(plugin_versions "$ROOT")"
# behind A B: A is an older version than B.
behind() {
  [ "$1" != "$2" ] &&
    [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | head -n 1)" = "$1" ]
}
behind "$own" "$latest" || exit 0

echo "The loaded artisan-agent plugin is $own; the latest release is $latest."
if behind "$installed" "$latest"; then
  echo "The install is behind too ($installed): run \`claude plugin marketplace update artisan-agent && claude plugin update artisan-agent@artisan-agent\`, then type /reload-plugins."
else
  echo "Version $installed is installed: type /reload-plugins to load it."
fi
