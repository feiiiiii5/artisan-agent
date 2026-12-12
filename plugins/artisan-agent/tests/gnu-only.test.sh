# Static check: no shell file in the plugin, tests included, uses a sed or awk
# form that GNU accepts and macOS's BSD tools reject or read differently. Gates
# run on Linux, so without this they first fail on the PR to main (#864).
# A line opts out with a trailing "# portable: <why>". Bash 3.2-safe.

LINT="$TESTS_DIR/helpers/gnu-only.awk"
. "$TESTS_DIR/helpers/shell-files.sh"

test_no_shell_file_in_the_plugin_uses_a_gnu_only_sed_or_awk_form() {
  local files= hits=
  files=$(shell_files "$PLUGIN_ROOT")
  [ -n "$files" ] || fail "found no shell files under $PLUGIN_ROOT"
  hits=$(printf '%s\n' "$files" | tr '\n' '\0' | xargs -0 awk -f "$LINT")
  [ -z "$hits" ] || fail "GNU-only sed or awk form (fix it, or end the line with # portable: <why>):
$hits"
}

# seed line…: writes the lines to $SEEDED. The fixtures spell the two tools
# se@d and aw@k, so the whole-tree test above does not read them as commands.
seed() {
  SEEDED="$TEST_TMPDIR/seeded.sh"
  printf '%s\n' "$@" | tr -d '@' > "$SEEDED"
}

# flagged: the line numbers the lint names in $SEEDED, space separated.
flagged() {
  awk -f "$LINT" "$SEEDED" | awk -F: '{ printf "%s%s", sep, $2; sep = " " }'
}

test_a_bare_in_place_sed_is_flagged_with_file_line_and_form() {
  seed '#!/bin/bash' "se@d -i 's/a/b/' file"
  assert_eq "$SEEDED:2: sed -i with no suffix (use -i.bak, then rm the .bak)" "$(awk -f "$LINT" "$SEEDED")" # portable: expected message, not a command
}

test_every_spelling_of_a_bare_in_place_sed_is_flagged() {
  seed "se@d -n -i 's/a/b/p' f" "se@d -Ei 's/a/b/' f" "se@d -e 's/a/b/' -i f" \
    "x=\$(se@d -i 's/a/b/' f)" "true && se@d --in-place 's/a/b/' f" 'se@d -i \' "  's/a/b/' f"
  assert_eq "1 2 3 4 5 6" "$(flagged)"
}

test_an_empty_suffix_attached_to_i_and_a_full_path_are_flagged() {
  seed "se@d -i'' 's/a/b/' f" 'se@d -i"" s/a/b/ f' "/usr/bin/se@d -i s/a/b/ f" "/bin/aw@k -v x=\"\$y\" 'BEGIN {}'"
  assert_eq "1 2 3 4" "$(flagged)"
}

test_a_gnu_operator_on_a_later_line_of_a_quoted_sed_script_is_flagged() {
  seed "se@d -e '" "  s/a\\|b/x/" "' f" "se@d -E '" "  s/a|b/x/" "' f" \
    "se@d -n '" "  /a\\+/p' f # portable: runs on Linux only"
  assert_eq "1" "$(flagged)"
}

test_in_place_sed_with_a_suffix_passes() {
  seed "se@d -i.bak 's/a/b/' f && rm f.bak" "se@d -i '' 's/a/b/' f" 'se@d -i "" -e s/a/b/ f' \
    "se@d -n '/-i/p' f | grep -i x" "# se@d -i edits in place"
  assert_eq "" "$(flagged)"
}

test_gnu_operators_in_a_basic_sed_expression_are_flagged() {
  seed "se@d 's/a\\|b/x/' f" "se@d -n '/a\\+/p' f" "y=\"\$(se@d -e 's/a\\?//' <<<\"\$x\")\""
  assert_eq "1 2 3" "$(flagged)"
}

test_extended_sed_and_other_commands_on_the_line_pass() {
  seed "se@d -E 's/a|b/x/' f" "se@d -nE '/a\\|b/p' f" "se@d -r 's/a\\+/x/' f" \
    "se@d 's/a/b/' f | grep 'a\\|b'" "grep 'a\\+' f; se@d -n 1p f"
  assert_eq "" "$(flagged)"
}

test_awk_v_from_a_substitution_or_variable_is_flagged() {
  seed "aw@k -v x=\"\$(cmd)\" 'BEGIN { print x }'" "aw@k -F'\\t' -v n=\"\$name\" '\$1 == n' f" \
    "aw@k -v a=1 -vb=\${b} 'BEGIN {}'" 'n=$(aw@k -v x=`cmd` -f p.awk)' 'aw@k -v id="$id" \' "  -v t=1 'BEGIN {}'"
  assert_eq "1 2 3 4 5" "$(flagged)"
  assert_contains "$(awk -f "$LINT" "$SEEDED")" "ENVIRON"
}

test_awk_v_with_a_literal_value_passes() {
  seed "aw@k -v max=10 '{ print }' f" "aw@k -v q=\"'\" -v s='\$x' 'BEGIN {}'" "aw@k '{ print \$1 }' \"\$f\""
  assert_eq "" "$(flagged)"
}

test_a_portable_comment_with_a_reason_opts_a_line_out() {
  seed "aw@k -v x=\"\$(cmd)\" 'BEGIN {}' # portable: value has no newline" \
    "se@d -i s/a/b/ f # portable: runs on Linux only" \
    'aw@k -v id="$id" \' "  -v t=1 'BEGIN {}' # portable: a ticket number" \
    "aw@k -v x=\"\$y\" ' # portable: a number" "  { print }' f"
  assert_eq "" "$(flagged)"
}

test_a_portable_comment_without_a_reason_does_not_opt_out() {
  seed "se@d -i s/a/b/ f # portable:"
  assert_eq "1" "$(flagged)"
}
