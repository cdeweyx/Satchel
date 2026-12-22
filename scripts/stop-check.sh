#!/usr/bin/env bash
# Claude Code Stop hook (.claude/settings.json): runs `tsc --noEmit` from this repo's
# root and blocks the session (exit 2) with the tail of the output when it fails.
# The tests run in `npm run check` before a PR and in CI, not at every turn's end.
set -uo pipefail

input="$(cat)"
# Already continuing because of this hook: let the session stop, no loops.
if printf '%s' "$input" | grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true'; then
  exit 0
fi

root="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$root" || exit 0

if [ ! -d node_modules ]; then
  echo "stop-check: node_modules missing, run npm ci" >&2
  exit 0
fi

if output="$(npx --no-install tsc --noEmit 2>&1)"; then
  exit 0
fi

{
  echo "stop-check: tsc --noEmit failed. Last lines:"
  printf '%s\n' "$output" | tail -n 40
} >&2
exit 2
