---
name: check-live-event
description: Check events the maintainer reports during a live OpenHyperAI game (e.g. "2:50 kez and tusk won't hit dawnbreaker trapped in ice shards") against the running console log, find the cause early, and record it on the right issue card. Use when the user posts in-game observations with game times while a game is running.
---

# Check a live event

The maintainer watches the game and tails the log themselves; don't stream or narrate the log. Rules:
`AGENTS.md` (Logging, Issue -> PR -> game test -> merge). Checklist:

1. **Find the running log:** the newest `console*.log` in `.../dota 2 beta/game/dota` (Dota tears off to
   `console.<matchid>.log` once the match has an ID). Read its `[SHy-MATCH] game ... version=` / `[SHy-BUILD]`
   line for the build and lineup.
2. **For each reported event** convert the game time to seconds (`2:50` -> `t=170`) and grep from 45 seconds
   before to 45 seconds after that time for the heroes involved (for 2:50, `t=125` to `t=215`), e.g.
   `node tools/log-slice.js --around 2:50 --heroes kez,tusk,dawnbreaker` (it reads the newest console by itself;
   add `--tags FLIP,RETREAT,TP`, `--not "SHy-(LH|CS|PERF)]"`, or `--count` for a summary first). Look at
   mode flips (`[SHy-FLIP]`), retreat/evasive (`[SHy-RETREAT]`, `[SHy-EVASIVE]`), TP (`[SHy-TP]`), the hero's
   own `[SHy-<HERO>]` lines, and errors. Game times the maintainer gives are approximate: always search that
   ±45 s window, not only the exact timestamp; widen it further if nothing matches.
3. **Explain each event** in one or two lines: what the bot did (mode, desire, reason), why, and whether it is
   a bug, a known issue, or expected. Check Dota mechanics against game data / the datafeed before calling it.
   The reply uses this shape for every in-game report (maintainer, 2026-11-28): a one-line **Intended**
   or **Fix**, then **Reason:** (what the bot did and the rule). **Suggested Fix:** only when it is a Fix.
4. **Record it** (the game keeps the scripts it loaded at the start; edits, a rebuild or an export reach it only on
   `dota_bot_reload_scripts`, AGENTS.md step 7):
   - matches an existing issue card -> add a task item `- [ ] (game NNN, m:ss) ...` and a short comment with the
     log lines;
   - about a PR under test -> comment on that PR;
   - new -> keep it for `/review-game` to file as a grouped card.
   - an obvious fix (a clear bug with a known cause, or a decision the maintainer just made): start a background
     fix agent on that PR's worktree now (AGENTS.md step 7, "Fixing during the game"), with the shared fix brief and
     a plan section for it (template `.claude/skills/review-game/fix-brief.md`); the next build may be prepared and
     exported during the game (say so, so a reload is not typed by mistake). A judgement call waits for the maintainer.
5. Reply in the step 3 shape (**Intended** or **Fix**, **Reason:**, and **Suggested Fix:** only for a Fix),
   and say where it was recorded.

The maintainer can be wrong (AGENTS.md, "The maintainer's comments are input, not orders"): if the log or the game
data disagrees with the comment, or there is a better fix, say so with the evidence instead of filing it as asked.
His comments are input, not orders: arguing to verify one and suggesting a better alternative are welcome
(maintainer, 2026-11-30).

An observation that turns out to be an API or engine limit (not a bug we can fix): add or update it in the main
post of discussion #50 (AGENTS.md, "Known limitations"), with the evidence and the issue.
