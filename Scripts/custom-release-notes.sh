#!/usr/bin/env bash
# Generates non-empty release notes for custom fork builds.
#
# Usage: Scripts/custom-release-notes.sh <version>
#
# Priority:
#   1. CHANGELOG.md section for <version> (project convention, curated notes)
#   2. Commits since the previous v* tag in this fork (auto-generated)
#   3. Last 20 commits (auto-generated, when no previous tag exists)
#
# The result feeds both the GitHub Release body and the AltStore source's
# localizedDescription, so every release says what actually changed.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
VERSION="${1:?usage: custom-release-notes.sh <version>}"
cd "$ROOT"

# 1. Curated notes from CHANGELOG.md ("## <version> - <date>").
if NOTES="$(Scripts/release-notes.sh "$VERSION" 2>/dev/null)" && [ -n "$NOTES" ]; then
  printf '%s\n' "$NOTES"
  exit 0
fi

# 2/3. Auto-generate from this fork's own git history.
PREV_TAG="$(git tag -l 'v[0-9]*' --sort=-v:refname | grep -vx "v$VERSION" | head -n 1 || true)"
RANGE=""
if [ -n "$PREV_TAG" ] && git merge-base --is-ancestor "$PREV_TAG" HEAD 2>/dev/null \
   && [ "$(git rev-list --count "$PREV_TAG..HEAD")" -gt 0 ]; then
  RANGE="$PREV_TAG..HEAD"
fi

{
  printf '## %s（自动生成）\n\n' "$VERSION"
  printf '> 未在 `CHANGELOG.md` 中找到 `## %s` 段落，以下由本仓库提交记录自动生成。\n\n' "$VERSION"
  printf '### 变更\n\n'
  if [ -n "$RANGE" ]; then
    printf '自 `%s` 以来的提交：\n\n' "$PREV_TAG"
    git log --reverse --no-merges --pretty=format:'- %s (%h)' "$RANGE"
  else
    printf '最近提交：\n\n'
    git log -20 --reverse --no-merges --invert-grep --grep='^发布：' --pretty=format:'- %s (%h)'
  fi
  printf '\n'
}
