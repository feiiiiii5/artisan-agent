# shellcheck shell=bash
# Shared reading of `plan` issues (resolve-scope.sh, plan-done.sh,
# chats.sh). Sourced, never run. Needs gh and jq; the caller defines die(). Bash 3.2-safe.

# plan_members repo plan: the plan's tickets as a JSON array of
# {number, title, state, found_in} (state lower-case), each once: its sub-issues, then
# the `- [ ] #<n>` items only its body lists, each read in turn. The body's list
# is its "## Tickets" section, or, with no such heading, the whole body. A
# ticket has one parent, so one under its spec is only in the body (#818).
# `found_in` says where: sub_issues, body or both. An empty array when there is
# neither. Dies when a read fails.
plan_members() {
  local repo=$1 n=$2 subs= members= body= t= m=
  # Every page: GitHub answers 30 sub-issues at a time.
  subs=$(gh api --paginate "repos/$repo/issues/$n/sub_issues") || die "cannot read the sub-issues of plan #$n"
  members=$(jq -cs '[(add // [])[] | {number, title, state: (.state | ascii_downcase), found_in: "sub_issues"}]' <<<"$subs")
  body=$(gh issue view "$n" -R "$repo" --json body --jq '.body // ""') || die "cannot read plan #$n"
  for t in $(printf '%s\n' "$body" | awk '
      /^##[[:space:]]+Tickets[[:space:]]*$/ { found = 1; inside = 1; next }
      /^##?[[:space:]]/ { inside = 0 }
      inside { section = section $0 "\n" }
      { all = all $0 "\n" }
      END { printf "%s", found ? section : all }' \
      | sed -n 's/^[[:space:]]*[-*][[:space:]]*\[[ xX]\][[:space:]]*#\([0-9][0-9]*\).*/\1/p'); do
    if jq -e --argjson t "$t" 'any(.[]; .number == $t)' <<<"$members" >/dev/null; then
      members=$(jq -c --argjson t "$t" 'map(if .number == $t and .found_in == "sub_issues" then .found_in = "both" else . end)' <<<"$members")
    else
      m=$(gh issue view "$t" -R "$repo" --json number,title,state) || die "cannot read #$t (listed in plan #$n)"
      members=$(jq -c --argjson m "$m" '. + [$m | {number, title, state: (.state | ascii_downcase), found_in: "body"}]' <<<"$members")
    fi
  done
  printf '%s\n' "$members"
}
