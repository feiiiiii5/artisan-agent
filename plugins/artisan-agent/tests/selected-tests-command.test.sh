# This repo's recorded selected_tests_command runs the selected files in parallel (#875)
# whole-tree rule: the selected_tests_command in .artisan-agent/config.yml

# Each file passes its barrier only while the other is running, so a serial run
# times out in the first. b then fails.
test_the_recorded_command_runs_the_selected_files_in_parallel_and_fails_with_one() {
  local repo= cmd= files= rc=0 out=
  repo=$(cd "$PLUGIN_ROOT/../.." && pwd)
  cmd=$("$PLUGIN_ROOT/scripts/config.sh" show --project-only --file "$repo/.artisan-agent/config.yml" |
    jq -r '.selected_tests_command')
  mkdir suite
  cat >suite/barrier.sh <<'BARRIER'
meet() { # own other: up to 60s for the other file's mark
  local n=0
  : >"$MEET/$1"
  while [ ! -e "$MEET/$2" ]; do n=$((n + 1)); [ "$n" -le 600 ] || return 1; sleep 0.1; done
}
BARRIER
  printf '. "%s/suite/barrier.sh"\ntest_a() { meet a b; }\n' "$PWD" >suite/a.test.sh
  printf '. "%s/suite/barrier.sh"\ntest_b() { meet b a && false; }\n' "$PWD" >suite/b.test.sh
  files=$(printf '%q %q' "$PWD/suite/a.test.sh" "$PWD/suite/b.test.sh")
  out=$(cd "$repo" && MEET="$OLDPWD" bash -c "${cmd//\{tests\}/$files}" 2>&1) || rc=$?
  assert_eq 1 "$rc" "exit status of: $cmd"
  assert_contains "$out" "ok   a: test_a"
  assert_contains "$out" "FAIL b: test_b"
}
