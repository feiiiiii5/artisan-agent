# Durations that survive the wall clock stepping back (#872): WSL2's steps back
# about 2 s now and then, and bash's SECONDS follows it. Portable to bash 3.2.

# clock_now: whole seconds on a clock for durations. /proc/uptime (Linux) never
# steps back; elsewhere (macOS) it is the wall clock. ARTISAN_UPTIME_FILE (tests)
# stands in for /proc/uptime.
clock_now() {
  local f="${ARTISAN_UPTIME_FILE:-/proc/uptime}" up=""
  if [ -r "$f" ]; then
    read -r up _ <"$f" || true
    printf '%s\n' "${up%%.*}"
  else
    date +%s
  fi
}

# clock_since t0: seconds since clock_now printed t0, never negative.
clock_since() {
  local s=$(($(clock_now) - $1))
  [ "$s" -ge 0 ] || s=0
  printf '%s\n' "$s"
}
