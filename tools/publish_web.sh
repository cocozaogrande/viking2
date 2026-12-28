#!/usr/bin/env bash
# Puts out/web on the web-dist branch, which Vercel serves. The branch keeps only the latest build.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
sha="$(git -C "$root" rev-parse --short HEAD)"
work="$(mktemp -d)"
trap 'git -C "$root" worktree remove --force "$work" 2>/dev/null || true' EXIT
git -C "$root" fetch -q origin web-dist 2>/dev/null || true
if git -C "$root" rev-parse -q --verify origin/web-dist >/dev/null; then
  git -C "$root" worktree add -q --detach "$work" origin/web-dist
else
  git -C "$root" worktree add -q --detach "$work" HEAD
  git -C "$work" checkout -q --orphan web-dist-new
fi
git -C "$work" rm -rfq . 2>/dev/null || true
cp "$root"/out/web/* "$work"/
cp "$root"/tools/web/vercel.json "$work"/
git -C "$work" add -A
git -C "$work" commit -q --allow-empty -m "Web build of $sha" -m "${COMMIT_TRAILER:-}"
git -C "$work" push -q origin HEAD:refs/heads/web-dist
