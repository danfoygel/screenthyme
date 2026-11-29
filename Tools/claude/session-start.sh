#!/bin/sh
# Claude Code's SessionStart hook (.claude/settings.json); what it prints goes into the session's context.
# - Links the main checkout's CLAUDE.local.md (git-ignored, so worktrees don't get it) into a worktree, so edits to it
#   from a worktree session reach the real file.
# - Warns when Simulators are left booted: each runs hundreds of processes, and a dozen hit the Mac's process limit.
root=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
main=$(dirname "$(cd "$root" && cd "$(git rev-parse --git-common-dir)" && pwd)")
if [ "$root" != "$main" ] && [ -f "$main/CLAUDE.local.md" ] && [ ! -e "$root/CLAUDE.local.md" ]; then
  ln -s "$main/CLAUDE.local.md" "$root/CLAUDE.local.md"
fi
booted=$(xcrun simctl list devices booted 2>/dev/null | grep -c '(Booted)')
if [ "$booted" -gt 2 ]; then
  echo "Note: $booted Simulators are booted (xcrun simctl list devices booted). Before booting another, shut down the"
  echo "ones no session is using (xcrun simctl shutdown <udid>): too many exhaust the Mac's process limit."
fi
exit 0
