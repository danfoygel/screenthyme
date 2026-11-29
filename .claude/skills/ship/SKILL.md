---
name: ship
description: Finish a ScreenThyme change - merge the latest main, test, commit, push, open or update its PR, and install on the family's phones. Use when Dan says ship it, or any mix of "merge from main", "open/update PR", "commit", "install on all/mine/the kids'".
---

# Ship

Dan's words pick the steps: "ship" (or "ship it") is all of them; "open PR and install" or "merge from main and
install on all three" is just those, in this order. Phones: "all", "all three" or nothing said → `all`; "mine" →
`parent`; a name → that phone; "the kids'" → `kids`. Don't stop between steps to ask; report once at the end.

1. **The PR's state.** `gh pr view --json number,state,url 2>/dev/null`. If it's `MERGED`, this branch's work is in
   main: don't push to it. For new changes, branch from the latest main (`git switch -c claude/<slug> origin/main`,
   carrying uncommitted work along) and open a new PR. If there's nothing new, skip to step 6.
2. **Merge the latest main.** `git fetch -q origin && git merge origin/main`. On conflicts, resolve them
   (never take a side wholesale); in `FamilyData.Snapshot.currentVersion` keep main's value + 1 if this branch bumped
   it; renumber a PLAN.md section that collides.
3. **Check.** `xcodegen generate` if files were added or removed or `project.yml` changed; `(cd ThymeKit && swift
   test)`; a Simulator build (`-destination 'generic/platform=iOS Simulator'`, CLAUDE.md). Fix what fails; if you
   can't, stop and say so: never install or push a broken build.
4. **Commit.** Stage only this change's files (`git status --short` first: no stray scratch files, no `build/`). A
   message that says what changed and why. The hooks refuse family names, UDIDs and conflict markers: fix the text,
   don't `--no-verify`.
5. **Push and PR.** `git push -u origin HEAD`. No PR yet: `gh pr create --base main` with a title and a body (what
   changed, why, how it was tested, what needs a phone to confirm). An open PR: the push updates it; say what the new
   commits add in a PR comment only if review would miss it. Claude's review runs two minutes after the push. Enable
   auto-merge (`gh pr merge --auto --merge`) only when Dan said so ("ship and merge", "auto-merge"): it then merges
   once the review's verdict is "looks good to merge".
6. **Install.** `Tools/phones.sh install <phones>` (it refuses a branch behind main, builds once, retries phones that
   are asleep). Add `--launch` only if Dan asked to open the app or the change needs a launch to take effect, and
   never on a kid's phone without saying so. For phones it couldn't reach, ask Dan once to unlock them (or plug in)
   and run `Tools/phones.sh install <those> --no-build` after his reply.

## Report

One short message: the PR link and whether it's new or updated; what merged in from main (and any conflicts you
resolved); the test and build results; the install table from `phones.sh`; what's left for Dan (phones to unlock,
something to try on a phone, review findings to answer).
