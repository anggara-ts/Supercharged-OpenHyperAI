---
name: goodnight
description: Overnight batch for OpenHyperAI - tick and close what merged PRs already fixed, merge ready PRs, then work through every open, unresolved issue in priority order, leave one ready PR per issue with in-game checks, and build the next test game, so the morning only needs test games. Use when the maintainer says /goodnight or leaves the session to work alone.
---

# Goodnight: fix the open issues while the maintainer is away

Rules: `AGENTS.md` (all of it applies; the maintainer cannot answer questions tonight). Goal: by morning every
open, unresolved issue that can be fixed from code, logs and game data has a **ready PR** with a tracked
"How to verify in game" list, and `test/next` is built with a lineup that tests them.

## 0. Before starting
- Is a game running? (the newest `console*.log` in `dota 2 beta/game/dota/` was written in the last few
  minutes). A running game keeps the scripts it loaded (AGENTS.md step 7), so work may go on; say when a new copy is exported.
- `git status`: only `bots/customize/general.lua` may be modified. `git fetch --prune origin`.
- Note the start time; keep a running log of what you did per issue for the morning report.

## 1. Housekeeping first (before the queue)
Open cards and PRs drift: a merged PR fixes items nobody ticked, and finished PRs wait. Walk them before new work:
- **Open PRs:** `node tools/verify.js show <pr>` for each. READY TO MERGE with green CI: merge it (skill `merge-pr`; the
  game that proved it already happened). A PR that is superseded (another PR or `main` already does it) or obsolete:
  comment why, close it and delete its branch.
- **Open issues:** for every unticked item, check whether a **merged** PR (`git log origin/main`, the PR's change log)
  or `main`'s code already does it, and whether a game or a test proves it. If so, tick it with a comment naming the PR
  and the evidence (game + log line, or the test). An item fixed only in an **open** PR stays open until that PR
  merges. Close an issue only when every item is ticked (AGENTS.md step 9).
- Put what you ticked, closed and merged at the top of the morning report.

## 2. Queue
- `gh_personal issue list --state open --json number,title,labels,body`. Skip `icebox` issues. Keep issues with at least one unticked
  task item (`- [ ]`). Skip `no-pr`, and skip items that need the maintainer: label `design`, or an item that
  asks for a decision. Put a question for each skipped item in the morning report,
  with your default answer and the reason (AGENTS.md, Reporting); the maintainer decides.
- Order: `P1 critical`, `P2 high`, `P3 medium`, `P4 low`, then oldest first. Untriaged issues: triage them
  first (AGENTS.md step 1) and say so in the report.

## 3. Each issue, one at a time
With many issues, run them as parallel background agents (one issue per agent and worktree, one shared brief;
AGENTS.md "Working notes for AI agents"). Secure the morning deliverable first (step 5's build and lineup, the report
file) and rebuild after each wave, so a usage limit mid-night still leaves a playable game.
1. **Read** the card, its comments and the PR that refers to it (if any). Pull the evidence: the logs named in
   the items (`local/match-logs/`), the code, game data or datafeed for any mechanic. Per task item decide:
   - **fixed earlier**: a merged PR or `main` already does it; tick it with the evidence (as in step 1);
   - **fix**: the cause is clear from code + logs + game data;
   - **diagnose**: the cause isn't clear. Add a throttled `[SHy-*]` log that will name it in the next game,
     and leave the item open;
   - **disagree**: the evidence says the item is wrong or a better fix exists. Comment on the card with the
     evidence (AGENTS.md "The maintainer's comments are input, not orders");
   - **skip**: needs a decision or a game first. Say why in the report.
2. **Branch**: reuse the issue's PR branch (merge `origin/main` into it first; a branch from before #221:
   `node tools/restructure.js --migrate-branch`, AGENTS.md), or start it with
   `node tools/issue-prs.js <N>`. Edit in that issue's worktree (`git worktree add .worktree/oha-issue-<N> <branch>`,
   AGENTS.md step 3), not in the main clone and not on another issue's checkout. One issue per PR. Several small issues in one area
   may share a PR only if they share the cause.
3. **Code** by the AGENTS.md rules: readable names, no globals, slots not player IDs, nil guards, facts from
   game data with a source comment. Pure logic gets a test in `tests/`. Every new behaviour gets a throttled
   log with its own keyword, not one that `OHA_MUTED` mutes.
4. **Do not run CI locally** (AGENTS.md, Checks). No `luajit`, no test run, no `luacheck`, no syntax compile.
   The commit hook formats the staged Lua. GitHub Actions is the check.
5. **Commit** (signed, conventional message with `Refs #N`), push, then fill the PR description in the
   change-log format, with "How to verify in game" checkboxes that a game can fail: `<!-- expect: seen>=1 -->`.
   Use `heroes:` when an item needs a hero, and pair an `absent` rule with a `seen>=1` line. Then
   `node tools/verify.js add <pr>` and `gh_personal pr ready <pr>`.
6. **CI**: wait for the GitHub Actions run and read the result. If it goes red, fix it before the next issue.
   After two failed attempts, convert the PR back to draft with a comment and move on.
7. **Issue comment**: which items this PR addresses, which got a diagnostic, which were skipped and why.
8. **Merge** only PRs with no game-visible change (tooling, docs, tests), after green CI (skill `merge-pr`).
   Never merge a game-visible PR overnight before a game (lobby or headless) has passed its items; one whose items
   all passed from the logs merges (AGENTS.md, Testing in a game, item 4).

## 4. Limits
- Don't stack PRs on each other; every branch comes from `origin/main`. Fix overlaps when `test-build.js`
  reports a conflict.
- Don't force-push, don't commit `bots/customize/general.lua` or logs, don't print `.env`.
- Don't sink the night into one item: after ~2 approaches that don't work, make it a diagnostic and move on.
- Stop early if the same tool or CI failure repeats across issues. Explain it in the report.

## 4b. Headless games while the maintainer is away
Between fix rounds, test the build with headless all-bot games (AGENTS.md, Testing in a game, item 4;
`docs/HEADLESS_GAME.md`):
- Rebuild and export first (`test-build.js`, `build-info.js`, `export-bots.js --test-game`), then
  `node tools/headless-game.js --instance 2` (two games side by side, about 12 min each), then
  `node tools/after-game.js` for each game (`--game NNN`) and the tracker verdicts.
- A script error or a dead lineup hero is a fix for this night. A tracker item the logs settle gets its verdict like
  after a lobby game; items that need a human, the lobby difficulty or the client FPS stay pending.
- A strategy decision or an open question is never settled from a headless game: write it into the morning report's
  questions with the default answer and the evidence (log lines, numbers), and leave the code as it is.

## 5. Before finishing: build the morning game
- `node tools/test-build.js --dry-run`, fix any conflicts in the PRs, then `node tools/test-build.js` and
  `node tools/build-info.js`.
- `node tools/verify.js lineup --suggest --write` (free slots only). Put P1/P2 heroes first when slots are short.
- Parse-check `bots/customize/general.lua`.
- Copy the build into Dota last: `node tools/export-bots.js --test-game` (skill `prepare-game` step 4). Without it the
  morning game runs the previous copy.

## 6. Morning report
Write `local/verify/goodnight-YYYY-MM-DD.md` (git-ignored) and post the same summary:
- what step 1 ticked, closed and merged;
- the build (`test/next` commit) and the lineup (pos / hero / what it tests);
- per issue, in priority order: PR link, what changed (one line per item), what is left (diagnostic, skipped,
  disagreed) and why;
- questions for the maintainer;
- anything that failed (CI, conflicts, tools).
