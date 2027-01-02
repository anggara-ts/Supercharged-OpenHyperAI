# Measuring a performance change in a game

For a change that is meant to save script time (#52): a cache, fewer engine calls, a cheaper check. The rule is in
`AGENTS.md` (Code conventions, "A performance change is measured in a game"). This is how to do it.

## Why a game, and why one game

- **Fewer engine calls are not less time.** A cache adds Lua work of its own. Maintainer, 2026-11-25: "the lua may
  call fewer API but overall CPU usage (API engine vs Lua) should be measured".
- **The tests' stub cannot weigh the two.** Its "engine" is Lua code with made-up costs. For #251 its two runs gave
  opposite answers (table below): interpreted, reusing the lists saved the most; compiled, it cost time. The game
  runs the interpreter (a CPU trace of a lobby game, `docs/TICK_AND_PERFORMANCE.md`, "What a CPU trace shows"), but
  the stub's engine calls are still made up, so its interpreted run is no measure either.
- **Two games, one before and one after, cannot show it.** Two games of one build differ by 7% to 12% in script time
  (#153). The effects looked for are 1% to 4%.

So the change runs against the old code on neighbouring frames of the same game. `bots/dev/perf_ab.lua` does that:
every frame runs one variant ("arm") for the whole team, a block of frames runs every arm once in a shuffled order,
and `[SHy-AB]` prints each arm's script time per frame with its difference from the old code.

## When it runs

- **Off by default.** Nothing on `main` requires the harness, so an ordinary test game does not load it and prints
  no `[SHy-AB]` line. Every game already has `[SHy-PERF]` and `[SHy-PERFSUM]` for the script time as a whole.
- **Never in the Workshop.** The file is in `bots/dev/`. `tools/export-bots.js` copies that folder for a test game
  and leaves it out of a Workshop copy. A build whose scripts still require it cannot be exported for the Workshop.
- **On in the games that test a measurement PR, and only there.** There is no flag: the PR's `PerfAb.Define` is the
  switch. The PR goes into the tracker like any other (`node tools/verify.js add <pr>`), `tools/test-build.js`
  merges it into `test/next`, and `/prepare-game` says that the build holds an experiment.
- **The other PRs in that game are tested as usual.** Every variant decides the same things as the old code, so the
  game plays as if nothing was switched.

| #251, script time per frame against the old code | stub, interpreted | stub, compiled | games 083 and 084 |
|---|---|---|---|
| Turbo check once per frame | no difference | 1.7% less | 3.1% to 3.7% less: kept |
| hero checks once per frame | 3.5% less | no clear difference | 0.9% to 2.6% less: kept |
| nearby-hero lists once per frame | 10.2% less | 3.7% more | 0.9% to 2.5% more: dropped |

## Steps

1. **Put the change behind a switch.** The old code stays as it is, with one test in front of it.
   ```lua
   local PerfAb = require(GetScriptDirectory() .. "/dev/perf_ab")
   local switch = PerfAb.Define({
       name = "lotus",
       variants = {
           { name = "scan", on = { "scan" } },
           { name = "both", on = { "scan", "count" } },
       },
   })

   if switch.scan then
       -- the new code
   else
       -- the old code, unchanged
   end
   ```
   - One variant per piece alone, and one with all of them when there are several. `off` and `off2` (the old code
     twice) are added by the harness. At most 10 variants at a time.
   - Another file reads the same switches from the module that defined them (`Module.switch`).
   - Define it in a shared module (`bots/lib/...`), which loads once per team at the start. A definition that
     arrives later starts the totals again.
   - A change with its own self-check calls `PerfAb.Stop("<why>")` when the check fails: every switch goes off.
2. **List the file** in `MEASURING` in `tests/test_perf_ab.lua` (the test that no bot script requires the harness),
   with the issue number.
3. **Check outside the game that no decision changes** (LuaJIT, from the repo root, about 20 seconds per run):
   ```
   luajit tests/decision_trace.lua run local/perf/off  --arm off
   luajit tests/decision_trace.lua run local/perf/scan --arm lotus.scan
   luajit tests/decision_trace.lua compare local/perf/off local/perf/scan
   ```
   - Every arm must say "decisions: the same". The engine-call counts below that line say how many calls the variant
     saves; they are not a time.
   - `off` must be the old code: run the tool in a checkout of `origin/main` too (`git worktree add ../main
     origin/main`) and compare. Only `GameTime` may differ, by the harness's one call per timed entry point.
   - Put the numbers in the PR.
4. **Open the PR as a draft** with "Measurement build: do not merge as it is" as its first line. Its "How to verify in
   game" list (the arm names are the PR's own):
   ```
   - [ ] `[SHy-AB] defined exp=lotus` prints once per bot team <!-- expect: seen>=1 -->
   - [ ] `[SHy-AB] arm=lotus.both` prints about every 5 minutes for both teams <!-- expect: seen>=6 -->
   - [ ] Manual: `[SHy-AB] arm=off2` on the last line of each team has z and sign between -3 and 3
   - [ ] `[SHy-AB] stopped` does not print <!-- expect: absent -->
   - [ ] Manual: no `[SHy-ERROR]` line that names perf_ab or the changed files
   - [ ] Manual: the last `[SHy-AB]` line of every arm and team is posted on the issue
   - [ ] Manual, maintainer only: the keep or drop decision is recorded on the issue
   ```
5. **Play two games** with different heroes (`/prepare-game`; the test build takes drafts too).
6. **Read the last line of every arm and team** and post them on the issue card:
   - `off2` first. It is the old code against itself: z and sign must be between -3 and 3. If not, nothing else is
     read before that is explained.
   - z or sign under -3: faster than the old code. Over 3: slower. In between: no difference that can be told.
   - `over8=`, `over16=` and `max=` must be no worse: the long frames are what a player sees.
   - A piece stays when it is faster for both teams in both games.
7. **The maintainer decides** which pieces stay. Record it on the issue card, quoted.
8. **Take the experiment out**: the `PerfAb.Define`, every switch test, the code path that lost, and the `MEASURING`
   entry. What stays is plain code, always on. One more game confirms it, then the PR merges. A build that still has
   an experiment is not merged.

## The line

```
[SHy-AB] t=3810 weaver arm=turbo frames=19500 ms/frame=2.3019 d=-0.0791 se=0.0165 z=-4.8 pct=-3.3 faster=9187
slower=8746 sign=-3.3 blocks=19500 over2=8137 over4=2425 over8=200 over16=3 max=26.5 calls=773293 slow=98
kb/frame=95.7 gc=17116 jit=na tick=0.0153
```

(game 084, one line in the log; the version of #252 also printed `on=`.) The fields are explained at the top of
`bots/dev/perf_ab.lua`. In short: `ms/frame=` is the team's script time per frame in this arm, `d=` its mean
difference from the `off` frame of the same block, `se=` the standard error of `d`, `z=` their ratio, `pct=` `d` as a
share of `off`, and `faster=` / `slower=` / `sign=` the same comparison by count.

## What it cannot tell

- **Each team has its own Lua state**, so each team measures by itself and prints its own lines. They are two
  samples of one game, not two games.
- **Whether the game compiles the scripts.** `jit=` was `na` in games 083 and 084: the scripts cannot see it. A CPU
  trace answered it on 2026-12-31: the game interprets them.
- **What switching costs.** A variant runs one frame at a time. A change that only pays off after several frames in a
  row (a cache that lives longer than a frame) is not measured fairly this way.
- **A frame nobody timed.** Only the entry points wrapped by `Perf.Wrap` count.

## A change the harness cannot split: one team per arm

The arms of the harness share one Lua state. A change that acts on the whole state is the same for every arm: a
setting of the Lua collector, memory that is kept (the leak of `GetIncomingTrackingProjectiles()`), a cache that
lives longer than a frame. Two builds in two games do not tell it either (7 to 12% apart by themselves).

- Each team has its own Lua state, so one game holds both arms: the changed team and the stock team.
- Swap the sides for a second run and take the change with the side taken out. Three headless games a run on the
  performance cores gave the same answer in both runs for every collector setting of 2027-01-02
  (`docs/TICK_AND_PERFORMANCE.md`, "The Lua collector's settings").
- Write the pass line and what you expect before the games, and read the far end (the dearest tick in a thousand,
  the ticks at 15 ms and more) as well as the share at 8 ms: pause 400 passed its line on the share and made the
  worst ticks worse.
- The switch is test-only: a line in the exported copy in `vscripts/bots`, not a setting that ships.

## Where the script time goes: the five-minute lines

Every bot prints its timed script time every 5 game minutes (`bots/lib/systems/perf.lua`), in every build whose
`[SHy-*]` console lines are on:

- `[SHy-PERFSUM]`: the total (`ms/s`), the six biggest entry points (`top=`), every part of `ItemUsageThink`
  (`parts=`, they add up to it) and the ten biggest named helpers (`detail=`).
- `Perf.Step(name)` (#543): back-to-back steps of one timed call, listed with the named helpers. The desires of
  team roam (`roam.*`), retreat (`retreat.*`), defend (`defend.*`, the three lanes together) and push (`push.*`)
  are cut into 11 to 17 steps each, at the top-level blocks of the function; a step ends where the next begins or
  where the call returns. They change no decision: one clock read per boundary.
- `[SHy-PERFALL]` (#543): the same 5 minutes in full. `kind=fn` lists every timed entry point as
  `<name>=<ms>ms/<calls>`, `kind=detail` every named helper; a list is cut into lines (`line=1/2`) because the
  console cuts a line at about 1024 characters. `top=6` named only 74 to 75% of a bot's script time.
- `[SHy-PERFALLOC]` (#543): which code allocates. `kind=fn` lists every timed entry point as
  `<name>=<kb>kb/<n>`: the Lua memory its calls ended higher by in those 5 minutes, and how many of its calls
  ended with less memory than they started with (a collection freed inside them; what they allocated is not known
  and not in the sum, so the figures are a lower bound, by 2 to 3% of the calls). It costs no memory read: the timer
  reads the memory around every timed call anyway. `Perf.AllocParts(true)` adds `kind=part` (the parts of
  `ItemUsageThink`) and `kind=detail` (the `Perf.Step` steps of the desires) with one memory read per boundary.
  It is off: switch it on for a measurement game with a last line `Perf.AllocParts(true) -- TEST-ONLY #<pr>`
  before `return Perf` in the exported copy of `bots/lib/systems/perf.lua`, never in the clone.
  What it is for: the collector starts a new cycle when the memory has doubled, so half the garbage is half the
  cycles. It does not say what stays alive, which is what the long step of a cycle walks.

`node tools/perf-split.js <log> [<log> ...]` adds the bots up and prints each name in ms per server tick and as a
share of the timed script, with calls per second and the time of one call for the entry points. With several logs
it prints the mean and the lowest and highest game: one game's ranking moves with its heroes and its length.
With `[SHy-PERFALLOC]` lines in the log it adds the same tables for memory: kb per game second with all bots added
up, by entry point (with the share of its calls a collection freed in), by part of `ItemUsageThink` and by step.

`node tools/perf-split.js <log> --windows` prints the timed script as a timeline, with one column per 5 game
minutes (the game minute the window ends at). For the entry points it prints four tables, all bots added up: ms
per tick, the total ms of the window, the calls in it, and the time of one call in us. For the parts of
`ItemUsageThink` it prints ms per tick (the parts have no call count). A name whose row climbs grows with the game,
and the calls and us-per-call tables say whether that is more calls or slower ones. In the lobby game of 2026-12-30
(nine bots, 60 minutes) the whole script stayed between 4.2 and 4.75 ms a tick while the tick frame grew from 15.5
to 21.8 ms; `ItemUsageThink` went from 81,000 calls of 223 us to 66,000 to 70,000 calls of 250 to 280 us (dead bots
do not think, and a late-game bot has more items and spells to look at).

What the split looked like before any cut (eleven games of 2026-12-28 and 29, ten bots): `ItemUsageThink` is half
of the timed script, because it runs on every frame (about 30 calls a second per bot, against about 3 for a mode's
`GetDesire`); no named helper is above 2%; and the ten heroes of a game each take 9 to 13%. So the time is in the
shared code that runs every frame, not in one hero or one item rule.

## Where the time goes inside a game: the per-second line

The A/B harness compares two versions of our code. It does not say which seconds of a game are dear, or whether the
extra time of a fight is ours. `[SHy-PERFSEC]` (#543, `bots/lib/systems/perf_second.lua`) does: every 10 game seconds
each team prints one line with one value per game second, in every build whose `[SHy-*]` console lines are on.

| Field | Per game second |
|---|---|
| `wallMs` | Wall time (`RealTime`) per game second. In a headless game `wallMs / 30` is the cost of one server tick: engine and both teams' scripts. In a lobby it is about 1000 and says nothing. |
| `ms`, `calls`, `peakMs`, `gc` | The team's timed script time (every `Perf.Wrap` call, none left out), the number of calls, the longest call, and how many calls ended in a collection. |
| `probeMs` | What reading the state below cost. It runs after the timed call has ended, so it is in `wallMs` and not in `ms`, `[SHy-PERF]` or `[SHy-PERFSUM]`. |
| `alive` | Own heroes alive. |
| `atk`, `ret` | Own bots in attack or defend-ally mode, and in retreat mode. |
| `push`, `def`, `lane`, `farm` | Own bots in a push-tower mode, a defend-tower mode, laning mode and farm mode. |
| `hit` | Own heroes an enemy hero damaged within the last second. |
| `near` | Own heroes with an enemy hero within 1600: the fight marker. |
| `eHeroes`, `eUnits` | Enemy heroes alive in the team's unit list, and all enemy units in it (buildings included). |

`from=` is the first game second of the line, `wall=` the clock at its start, and `-1` means the state could not be
read in that second.

`node tools/perf-seconds.js <log>` adds the two teams up per game second and prints the tick, script and remaining
time per 5 game minutes, and how seconds with many heroes near each other, many enemies in sight or many heroes hit
differ from the median of their own 5 minutes. `--json <file>` writes the seconds, to join a frame capture.

What it can and cannot say:

- **Headless game**: the server's tick cost per second, split into our scripts and the rest (the engine), against
  what was on the map. No client runs, so nothing here is about drawing.
- **Lobby game**: only the script time and the state. The frame time comes from a frame capture (CapFrameX);
  `node tools/capture-read.js` reads one without any line of ours, so a game with Valve's bots is read the same way,
  and `--curve` prints the FPS by the tick frame's CPU time.
- **It names no engine or client work.** It gives markers (fight, enemies in sight, heroes alive) to hold against a
  time. Which module spends the time comes from a CPU recording of a lobby game (`tools/cpu-trace.bat`,
  `tools/cpu-trace-read.js`; `docs/TICK_AND_PERFORMANCE.md`, "What a CPU trace shows"). Function names need the
  engine's own profiler, which is open.

## How evenly the time falls over the ticks: the per-tick line

A mean per second hides a dear tick. A bot's modes are asked for their desires about 3.2 times a second, and the
item think runs its heavy part on one tick in three while a bot is calm: when several bots' lumps land on one tick,
that tick is long and its neighbours are short. (That the engine asks all modes of a bot on one tick is the reading
so far; the probe checks it: five bots give about 16 rounds a second per team, and far more means the modes are
spread over several ticks.) `[SHy-PERFTICK]` (#543,
`bots/lib/systems/perf_tick.lua`) keeps, for every tick and per team, the timed script time (`ms`), the bots whose
modes were asked for a desire (`rounds`), the bots whose item think ran its heavy part (`heavy`) and whether a
collection ran inside a timed call (`gc`), in every build whose `[SHy-*]` console lines are on.

| Line | What it holds |
|---|---|
| `window`, every 300 game seconds | `frames=` ticks, `ms=` mean and `sd=` standard deviation of a tick, `desireMs=` the part inside `GetDesire` calls, `gc=<ticks>/<mean ms>`, `over4=` and `over8=` as `<ticks>/<mean ms>/<mean rounds>/<mean heavy>/<with a collection>`, and `cells=<rounds>.<heavy>:<ticks>:<mean ms>,...` for every pair that occurred. |
| `sample`, every 15th game second | One value per tick of that second: `at=` (ms into the second), `ms=`, `rounds=`, `heavy=`, `gc=`. Both teams print the same seconds with the same `at=` values. |

`node tools/perf-ticks.js <log>` prints per team the spread, how much of the variance lies between ticks with
different numbers of rounds or heavy thinks, the count tables, and what the ticks of 4 and 8 ms and more hold; from
the samples it adds the two teams up tick by tick. For the desire rounds the table has an "if independent" column:
the shares five bots would show if each one's round fell on a tick without regard to the others, worked out per
window line (the rate changes over a game) and added up. There is none for the heavy item thinks: a bot in danger
runs its heavy part on every tick and a calm one on every third, so no single rate describes them; their clumping
is read from the sample lines instead (a `heavy=` list that repeats N,0,0 means calm bots run it on the same tick).

What it can and cannot say:

- It shows whether our script time comes in lumps and what the lumps are. Both are our own code's doing, in a lobby
  game and in a headless one.
- It does not show a frame: a tick's script time is one part of a tick frame. Whether evening the lumps out makes the
  frames even needs a frame capture of a lobby game, before and after.
- A team sees only its own calls. The two teams are added up only for the sampled seconds.
