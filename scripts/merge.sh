#!/usr/bin/env bash
# Squash-merges a PR into main only when an agent review said "Ready" for its exact head and CI is green on it.
# Usage: scripts/merge.sh <pr-number>
# Refuses unless: base is main; head isn't main; no `needs-human` label; every CI check on the head
# passed; and the newest verdict on the head from the repo's owner is `Verdict: Ready @ <40-char head sha>`
# (the first line of a PR comment or review), so a later "Not ready" or "Ready with fixes" takes a Ready back.
set -euo pipefail

pr="${1:-}"
if ! [[ "$pr" =~ ^[0-9]+$ ]]; then
  echo "usage: scripts/merge.sh <pr-number>" >&2
  exit 2
fi

refuse() {
  echo "merge.sh: refusing PR #$pr: $1" >&2
  exit 1
}

info="$(gh pr view "$pr" --json baseRefName,headRefName,headRefOid,labels,isCrossRepository,comments,reviews,statusCheckRollup)"
base="$(jq -r '.baseRefName' <<<"$info")"
head_ref="$(jq -r '.headRefName' <<<"$info")"
head_sha="$(jq -r '.headRefOid' <<<"$info")"

[ "$base" = "main" ] || refuse "base is '$base', not main"
[ "$head_ref" != "main" ] || refuse "head is main"
[[ "$head_sha" =~ ^[0-9a-f]{40}$ ]] || refuse "couldn't read the head sha"
if jq -e '.labels[] | select(.name == "needs-human")' <<<"$info" >/dev/null; then
  refuse "labelled needs-human"
fi

# The newest verdict on this head. Only the owner's count: the repo is public, so anyone can comment.
# First lines only, CRLF and trailing whitespace stripped.
verdict="$(jq -r --arg sha "$head_sha" '
  [(.comments[] | {at: .createdAt, by: .authorAssociation, body}),
   (.reviews[] | {at: .submittedAt, by: .authorAssociation, body})]
  | map(select(.by == "OWNER") | .line = ((.body // "") | split("\n")[0] // "" | sub("[[:space:]]+$"; "")))
  | map(select((.line | startswith("Verdict: ")) and (.line | endswith(" @ " + $sha))))
  | sort_by(.at) | last | .line // ""' <<<"$info")"
[ -n "$verdict" ] || refuse "no verdict for $head_sha"
[ "$verdict" = "Verdict: Ready @ $head_sha" ] || refuse "the newest verdict is '$verdict'"

# CI on this head: at least one check, and every one finished green (a commit status has .state instead).
red="$(jq -r '
  if (.statusCheckRollup | length) == 0 then "no CI check has reported"
  else [.statusCheckRollup[]
    | {name: (.name // .context), result: (if .status and .status != "COMPLETED" then .status else (.conclusion // .state) end)}
    | select(.result | IN("SUCCESS", "SKIPPED", "NEUTRAL") | not) | "\(.name) is \(.result)"] | join(", ")
  end' <<<"$info")"
[ -z "$red" ] || refuse "CI isn't green: $red"

# No --delete-branch: gh then tries to check out main locally, which fails in a
# worktree when main is checked out elsewhere. Delete the remote branch directly. A fork's
# branch isn't on origin, so leave a same-named one there alone.
gh pr merge "$pr" --squash --match-head-commit "$head_sha"
[ "$(jq -r '.isCrossRepository' <<<"$info")" = "false" ] || exit 0
git push origin --delete "$head_ref" || echo "merge.sh: merged, but couldn't delete remote branch $head_ref" >&2
