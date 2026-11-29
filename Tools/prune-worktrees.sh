#!/bin/sh
# Lists the session worktrees under .claude/worktrees that are safe to remove, and with --delete removes them and
# their local branches. Safe means all of:
#   - its branch is merged: HEAD is in origin/main, or its PR merged at exactly HEAD (checked with gh)
#   - no uncommitted or untracked changes (ignored files, such as build/, don't count)
#   - untouched for --days days (default 2): no commit, checkout or Claude session message, so no session is in it
# Each holds a full build (about 1 GB). Remote branches are never touched.
#
#   Tools/prune-worktrees.sh [--days N] [--delete]
set -u
days=2
delete=0
while [ $# -gt 0 ]; do
  case "$1" in
    --days) days=${2:?}; shift ;;
    --delete) delete=1 ;;
    *) echo "usage: prune-worktrees.sh [--days N] [--delete]" >&2; exit 2 ;;
  esac
  shift
done
common=$(cd "$(git rev-parse --git-common-dir)" && pwd)
main=$(dirname "$common")
here=$(git rev-parse --show-toplevel)
git -C "$main" fetch -q origin main 2>/dev/null
now=$(date +%s)
kept=0
removable=0
git -C "$main" worktree list --porcelain | awk '/^worktree /{w=substr($0,10)} /^branch /{print w "\t" substr($0,8)} /^detached/{print w "\t-"}' |
while IFS="$(printf '\t')" read -r path ref; do
  case "$path" in "$main"/.claude/worktrees/*) ;; *) continue ;; esac
  name=$(basename "$path")
  branch=${ref#refs/heads/}
  why=""
  if [ "$path" = "$here" ]; then why="this session"
  elif [ ! -d "$path" ]; then why=""  # gone already: prune below
  elif [ -n "$(git -C "$path" status --porcelain 2>/dev/null | head -1)" ]; then why="uncommitted changes"
  else
    # Last used: its last checkout or commit, or its Claude session's last message, whichever is later.
    sessions="$HOME/.claude/projects/$(printf '%s' "$path" | sed 's|[/.]|-|g')"
    touched=$( { stat -f %m "$common/worktrees/$name/logs/HEAD" 2>/dev/null
                 ls -t "$sessions"/*.jsonl 2>/dev/null | head -1 | xargs -I{} stat -f %m {}
                 echo 0; } | sort -n | tail -1)
    if [ $((now - touched)) -lt $((days * 86400)) ]; then why="used in the last $days days"
    elif ! git -C "$path" merge-base --is-ancestor HEAD origin/main 2>/dev/null; then
      # A merged PR counts only if it merged this very commit: commits made after the merge were never pushed.
      pr=$( [ "$branch" != - ] && gh pr view "$branch" --repo danfoygel/screenthyme --json state,headRefOid \
        -q '.state + " " + .headRefOid' 2>/dev/null)
      state=${pr%% *}
      if [ "$state" != MERGED ]; then why="not merged (${state:-no PR})"
      elif [ "${pr#* }" != "$(git -C "$path" rev-parse HEAD)" ]; then why="commits after its PR merged"
      fi
    fi
  fi
  if [ -n "$why" ]; then
    printf 'keep    %-50s %s\n' "$name" "$why"
  elif [ $delete = 1 ]; then
    git -C "$main" worktree remove --force "$path" 2>/dev/null || rm -rf "$path"
    [ "$branch" != - ] && git -C "$main" branch -D -q "$branch" 2>/dev/null
    printf 'removed %s\n' "$name"
  else
    printf 'remove  %-50s %s\n' "$name" "$(du -sh "$path" 2>/dev/null | cut -f1)"
  fi
done
git -C "$main" worktree prune
[ $delete = 1 ] || echo "(dry run: --delete removes the ones marked remove)"
