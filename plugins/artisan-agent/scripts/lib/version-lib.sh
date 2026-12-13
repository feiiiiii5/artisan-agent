# The plugin's versions, for version-notice.sh and chats.sh. Sourced.

# plugin_versions PLUGIN_DIR: "<own> <installed>". Own is the version loaded
# from PLUGIN_DIR; installed is the highest version beside it (the cache keeps
# one folder per version), else own.
plugin_versions() {
  local root= own= dir=
  root=$1
  own=$(jq -r '.version // "0"' "$root/.claude-plugin/plugin.json" 2>/dev/null || echo 0)
  dir=${ARTISAN_PLUGIN_VERSIONS_DIR:-$(dirname "$root")}
  python3 -I - "$own" "$dir" <<'PY'
import os, re, sys
own, d = sys.argv[1], sys.argv[2]
def key(v):
    return tuple(int(x) if x.isdigit() else 0 for x in re.split(r"[.+-]", v))
vs = [own]
try:
    vs += [n for n in os.listdir(d) if re.match(r"^\d+\.\d+", n)]
except OSError:
    pass
print(own, max(vs, key=key))
PY
}
