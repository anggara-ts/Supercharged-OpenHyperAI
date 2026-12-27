---
name: merge-pr
description: Merge an OpenHyperAI PR whose in-game checks all passed - tick the checks, mute proven logs, squash-merge, clean up the tracker, lineup and branch. Use when tools/verify.js shows a PR as READY TO MERGE.
---

# Merge a verified PR

Rules: `AGENTS.md` (workflow step 9). The agent decides and merges without asking (maintainer approval,
2026-11-17), then reports what it merged. Checklist:

1. **Ready?** `node tools/verify.js show <pr>` says READY TO MERGE (every item pass or skip) and the PR's CI is
   green (`gh_personal pr checks <pr>`), and no PR it contains (stacked base) is still unready. Otherwise stop and say why.
   A pass from a game reviewer (a parallel agent) counts only after its final report: while it still runs it may
   withdraw one (#553 went in on a pass that was withdrawn a minute later, game 252).
   A ready but blocked PR keeps the **Ready to merge** label and the "blocked by #N" line that
   `node tools/verify.js sync <pr>` writes; run it after any status change.
   **The PR's base must be `main`** (`gh_personal pr view <pr> --json baseRefName`). A PR opened on another PR's
   branch squash-merges into that branch, not into `main` (#550, 2026-12-27: READY, merged, and it landed on #327's
   branch). Merge the base PR first, or change the base to `main` (`gh_personal pr edit <pr> --base main`) when its
   branch holds no unmerged PR.
   **Nor may the PR's branch hold another open PR's branch.** `git log --merges --oneline origin/main..origin/<branch>`
   lists the merges: a line "Merge ... 'origin/<other branch>' into ..." for a branch with an open PR means its squash
   brings that PR's code onto `main` too. #304 (2026-12-27) had merged #87's branch twice and landed an older #87 on
   `main` while #87 was still testing. `verify.js` does not see this (it reads only the base). Such a PR waits for the
   other PR, or is rebuilt from `origin/main` with its own commits only.
2. **Mute proven noise** (only lines whose effect a game proved, and only noisy ones; AGENTS.md, Logging): `node tools/verify.js mute-suggest <pr>` lists the passed `[SHy-*]` tags; add the
   noisy ones to `OHA_MUTED` in `bots/lib/systems/global_overrides.lua` in this PR (keep logs that report
   errors or rare decisions). Commit, push, wait for CI.
3. **Tick the checks** in the PR description ("Tested in a local game (game NNN)" and the verify items) with
   `gh_personal pr edit <pr> --body-file ...`; mark ready if it is a draft (`gh_personal pr ready <pr>`).
4. **Merge:** `gh_personal pr merge <pr> --squash --delete-branch`. Squash is the only method into `main`.
   Stacked PRs: merge the base first.
5. **Issues:** for every issue the PR refers to (`Refs #N`), tick the task items this PR fixed and verified,
   and comment on the issue: which items, the PR link and the game that proved them. **Close the issue only
   when every task item in it is ticked**; otherwise leave it open (the PR never uses `Closes #N`).
6. **Clean up:** `node tools/verify.js done <pr>`; set its lineup slots back to `"Random"` (`verify.js lineup`
   shows them as "can free"); for any later PR built on this one, `git merge origin/main` into it and push.
7. Tell the user what was merged, which issue items were ticked or closed, and what is still testing.

**Branch cleanup** (every merge, without asking): delete local branches whose upstream is gone (`git fetch --prune`,
`git branch -vv` shows `[gone]`, then `git branch -D`) and remote branches with no open PR whose content is in `main`
or identical to another branch. Keep `main`, `plugin-fretbots`, `release-*`, branches with an open PR and local `test/next`.
