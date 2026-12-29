# Fix brief template (shared by every fix agent of one round)

Copy this file to the session's scratch folder for each round. Replace `NNN` with the game number and fill the
evidence lines, then give every fix agent the copy's path and name only its PR(s) in the prompt. The rules come from
`AGENTS.md`; this file only collects what a fix agent needs at once. Used by `/review-game` (fixes after a game),
`/check-live-event` (obvious fixes during a game, AGENTS.md step 7) and `/goodnight`.

---

# Fix brief, game NNN (shared by every fix agent)

Repo: `C:\Users\ANGGARA\Documents\OpenHyperAI`. Read `AGENTS.md` first and follow it. You own only the worktree(s) and
branch(es) named in your prompt. Other agents edit other branches at the same time.

## Rules

- **Where to work:** edit only in your worktree(s) under `.worktree/`.
  - Never edit the main clone. It stays on `test/next` with the uncommitted lineup.
  - Never touch another branch, `test/next` or `vscripts/bots`.
  - A test game may be running from the exported copy; that is fine, because your worktree is not that copy.
- **Start:** `git fetch origin && git merge origin/main` in your worktree. Resolve conflicts keeping both sides'
  intent. A detached worktree: check out its branch first.
- **Commits:**
  - Signed, as anggara-ts. Check `git config user.name` / `user.email`
    (`10489830+anggara-ts@users.noreply.github.com`).
  - Conventional messages. The body says what was wrong, what changed, and which `[SHy-*]` line shows it.
  - End with the `Co-Authored-By` line your session gives you, if any.
  - Run `git commit -F - <<'EOF'` as its own command. The commit hook runs StyLua: if it changes files, `git add`
    them and commit again.
- **CI:**
  - No local CI: do not run luajit, `tests/run.lua`, luacheck or a syntax compile, and do not install them.
  - Push, then `gh_personal pr checks <pr> --watch`. If the GitHub CLI is not on PATH: `export PATH="$PATH:/c/Program Files/GitHub CLI"`.
  - Fix a red check with a new commit. Never force-push.
- **Locals limit:** no new top-level `local` in the root scripts:
  - `ability_item_usage_generic.lua`
  - `bot_generic.lua`
  - `hero_selection.lua`
  - `item_purchase_generic.lua`
  - every `mode_*_generic.lua`

  Put a new helper on an existing table, or in a rules module under `bots/lib/systems/`. Keep pure rules in
  `*_rules.lua`, with a test in `tests/`.
- **Game data:**
  - Dota facts come from the Valve datafeed (`https://www.dota2.com/datafeed/herodata?language=english&hero_id=N`,
    `.../itemdata?language=english&item_id=N`). Otherwise say "unverified" in a comment.
  - The bot API differs from online docs: `docs/BOT_API_RUNTIME.md`.
- **Logs:**
  - Every new or changed decision gets a throttled `[SHy-*]` line with `t=` and the hero name: once per few seconds
    per bot, or on change. Never a line per think.
  - Read logs with `node tools/log-slice.js --log <file> --around <m:ss> --heroes <a,b>` instead of grepping whole
    files.
- **PR description:**
  - Update the PR body (`gh_personal pr view <pr> --json body`, edit, `gh_personal pr edit <pr> --body-file`) in the change-log format:
    one entry per change, with what / type (crash, mechanic, behaviour, cleanup) / Before / Now, in plain words.
  - Add one "How to verify in game" checkbox per change, marked `(game NNN fix)`. Make it machine-checkable where
    possible (`<!-- expect: seen>=1 -->`, `<!-- heroes: a,b -->`).
  - Keep the existing items. List what you skipped and why.
- **A new PR:**
  1. Create the branch from `origin/main`: `git worktree add .worktree/<name> -b <branch> origin/main`.
  2. Make a signed commit, push, and open a draft PR with `gh_personal pr create --draft`, using
     `.github/pull_request_template.md`.
  3. The body says `Refs #N` (never `Closes`) and ends with
     `🤖 Generated with [Claude Code](https://claude.com/claude-code)`.
  4. Copy the issue's priority label to the PR.
  5. Mark it ready when the code is done and CI is green.
- **Maintainer decisions** are quoted on the PR or issue. Follow them. If the code shows one can't work as stated,
  say so in your final message instead of guessing.
- **Do not:**
  - run `tools/verify.js set|add|done|check|sync`, `tools/test-build.js` or `tools/export-bots.js`;
  - merge, edit issue cards, or push `test/next`;
  - paste log lines with long digit runs (the Steam ID) into GitHub.

## Evidence

- The game log: `local/match-logs/game-NNN_*.log`, or the running console named in the plan.
- The review `local/match-logs/game-NNN_review.md` and/or the live notes `local/verify/game-NNN-live-notes.md`.
- **Your task list:** `local/verify/fix-plan-<round>.md`, the section for your PR.
- The tracker notes: `node tools/verify.js show <pr>` (read-only).
- The issue cards and PR comments named in your prompt (`gh_personal issue view N`, `gh_personal pr view N --comments`).

The maintainer's priority is team gameplay. Bots should play as a team that:
- spreads over the map;
- takes fights it wins;
- closes won games;
- does not feed one at a time.

## Final message

For each PR, give:
- the commit SHAs;
- the CI result (green, or red with the reason);
- the new verify items (text).

Also list:
- what you did not do, and why;
- anything another agent's branch must know (shared functions you changed).
