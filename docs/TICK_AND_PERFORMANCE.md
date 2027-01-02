# A server tick, the calls into our scripts, and what we know about FPS

Two parts. Part 1 is a reference: the order in which the engine calls our functions on one tick, what each one gives
back, and what happens after they return. Part 2 is the state of the performance work on issue #543 on 2027-01-02:
what was measured, what was changed, what was ruled out and what is open.

- The proof for part 1 is section 3 of `docs/frame_tick_report_game244.html` ("How the engine runs the bots every
  tick"). This file repeats its result and keeps its marks: **inferred** means it follows from other facts and was
  not seen directly.
- The numbers of part 2 come from the task items and comments of issue #543. A number here names its game or run, so
  it can be looked up there.
- How to measure a change is in `docs/MEASURING_PERFORMANCE.md`, the headless server in `docs/HEADLESS_GAME.md`.

## Part 1: one server tick

### Short version

- **The engine owns the loop.** The game runs 30 ticks a second. On each tick the engine takes the bots one after the
  other and calls functions with fixed names in our files. It waits for each to return. Nothing runs side by side.
- **`ItemUsageThink()` runs before the active mode's `Think()`**, not after it. The item think runs on every tick.
  The mode's `Think()` runs on only 5 to 6 ticks a second, and on those ticks it comes after the item think.
- **Only `GetDesire()` gives the engine a value**: a number that says how much this mode wants to run. The think
  functions give back nothing. They act by giving orders (`bot:Action_...`) while they run.
- **An order is stored in the engine and carried out after our function has returned**: the path, the turn, the
  attack or cast animation. That work is the engine's and is in none of our script timers.

### The order of one tick, for one bot

| Step | Our function | Runs | While the bot is dead | Gives back |
|---|---|---|---|---|
| 1 | `ItemPurchaseThink()` | every tick | yes | nothing; it buys and sells at once |
| 2 | `AbilityLevelUpThink()` | every tick | yes | nothing; it spends a skill point at once |
| 3 | `GetDesire()` of every mode, in one go | about 3.2 times a second | yes | a number for each mode |
| 4 | `OnEnd()` of the old mode, `OnStart()` of the new one | only when the winner changed | - | nothing |
| 5 | `AbilityUsageThink()` | every tick | no | nothing |
| 6 | `ItemUsageThink()` | every tick | no | nothing; it gives orders |
| 7 | `Think()` of the active mode | 5 to 6 times a second | no | nothing; it gives orders |
| 8 | `CourierUsageThink()` | every tick | yes | nothing |
| 9 | `BuybackUsageThink()` | every tick | yes | nothing |
| 10 | `MinionThink(unit)`, once for each illusion or summon | only with such a unit | - | nothing; orders for that unit |

Then the next bot, from step 1. The orders that stand are carried out by the engine at some point after our function
has returned (see "After our functions return").

- Steps 5 and 6: in our code `AbilityUsageThink()` only wakes an idle bot. The hero's spells are cast from inside
  `ItemUsageThink()` (the hero file's `SkillsComplement`), together with last hits, dodges, kiting and the items.
- Step 7 is Valve's code when we have no `Think()` for the active mode (table below).
- Files: steps 2, 5, 6, 8 and 9 are in `bots/ability_item_usage_generic.lua`, step 1 in
  `bots/item_purchase_generic.lua`, steps 3, 4 and 7 in `bots/mode_<name>_generic.lua`, step 10 in
  `bots/bot_generic.lua`.

**How sure this is.**

- The order of steps 1 to 7 comes from the engine's own warnings. It prints `Script function '...' on bot ... took
  ...ms` when a call takes over 2 ms, and in a slow tick several calls of one bot are printed in a row. The report
  counts each pair both ways round over the logs of 252 games, for example item think then mode think 88 against 24,
  and 4 against 0 for calls of 15 ms or more.
- Step 1 has a second proof: `ItemPurchaseThink` has exactly one call more than the other thinks in 1,571 of 1,616
  ten-second windows, which happens only when it is the first call of a tick.
- Whether step 2 comes before or after step 3 is not settled. The place of step 4 is **inferred**. The places of
  steps 8 to 10 were each seen in one very slow tick only.
- That steps 8 and 9 run while the bot is dead is measured: in game 335 `CourierUsageThink` and `BuybackUsageThink`
  read 30.0 calls a second over the whole game, `ItemUsageThink` 26.7.
- Not yet done: a call trace that prints every call with its start and end. One game with such a trace gives the
  exact order.

### The three clocks

| Clock | What runs on it | Calls a second per bot, game 244 | Game 335 (lobby, 2026-12-30) |
|---|---|---|---|
| Every tick | `ItemPurchaseThink`, `AbilityLevelUpThink`, `CourierUsageThink`, `BuybackUsageThink` | 30.0 | 30.0 |
| Every tick, alive only | `ItemUsageThink`, `AbilityUsageThink` | 30.0 while alive | 26.7 over the game (dead time included) |
| Desires | `GetDesire()` of every mode | 3.2 (2.9 to 3.5) | 3.2 |
| Active mode | `Think()` of the one active mode | 5 to 6 (most 6.3) | not read again |

- A change of mode can take up to a third of a second, because the modes are asked only about 3 times a second.
- The same code costs about nine times more inside a think function than inside a `GetDesire()`.
- The bots of a team are not all asked for their desires on the same tick (**inferred**: the tick frames in a
  capture are even, there is no heavy tick three times a second). So an answer kept "for this frame" is almost never
  reused by a teammate.
- A dead bot is still asked for its desires and still runs steps 1, 2, 8 and 9. A `GetDesire()` that does not leave
  early for a dead hero is paid for nothing.

### What each call gives back, and what the engine does with it

**`GetDesire()` returns a number.** The engine compares the numbers of all modes, ours and Valve's, and makes the
highest one the active mode.

| Name | Value in this project |
|---|---|
| `BOT_MODE_DESIRE_NONE` | 0 |
| `BOT_MODE_DESIRE_VERYLOW` | 0.05 |
| `BOT_MODE_DESIRE_LOW` | 0.175 |
| `BOT_MODE_DESIRE_MODERATE` | 0.35 |
| `BOT_MODE_DESIRE_HIGH` | 0.525 |
| `BOT_MODE_DESIRE_VERYHIGH` | 0.6 |
| `BOT_MODE_DESIRE_ABSOLUTE` | 0.7 |

The values are set in `bots/lib/systems/global_overrides.lua`. Numbers above 1 are accepted (retreat returns up to
1.10). Valve's own modes bid on their own scale: its item mode bids 0.90 for a rune and 1.00 for a Roshan drop.

**The think functions return nothing.** They tell the bot what to do with orders:

- `bot:Action_...` replaces what the bot is doing now (`Action_MoveToLocation`, `Action_AttackUnit`,
  `Action_UseAbilityOnEntity`).
- `bot:ActionPush_...` and `bot:ActionQueue_...` add an order in front of, or behind, what the bot is doing.
- `bot:ActionImmediate_...` happens at once and interrupts nothing: buy an item, level a skill, glyph, chat, send the
  courier.

**Other calls.** In `hero_selection.lua`: `Think()` during the pick (it picks with `SelectHero`),
`UpdateLaneAssignments()` returns the lane for each team slot, `GetBotNames()` returns the player names. A callback we
install ourselves (`InstallChatCallback`, `InstallCastCallback`) runs when the event happens, not on a clock.

### Whose order stands

A plain order (`Action_...`) replaces the one before it. The last step that gives one decides what the bot does on
that tick.

- **A walk from the item think wins when it is ordered again on every tick.** The mode's order then lasts one tick,
  about 33 ms (game 206: such a walk held against the push mode's moves).
- **A single attack or cast from the item think can lose.** It needs several ticks to land, and the next mode
  `Think()` replaces it (game 064: the attack was gone before the swing landed). Code that needs a few ticks asks our
  own modes to hold still for that time (`OhaCastGuard`). A mode run by Valve cannot be asked.
- An item used in step 6 is at risk on the same tick when step 7 follows it (follows from the order, not seen in a
  log).

### Which modes are Valve's

A function we define replaces Valve's, and a function we leave out stays Valve's. We cannot call Valve's version from
ours.

| Mode | Who decides when it runs | Who moves the bot (step 7) |
|---|---|---|
| laning, farm, push (3 lanes), defend (3 lanes), Roshan, rune, ward, team roam, outpost, assemble, secret shop, lotus pool, wisdom shrine | ours | ours |
| retreat | ours | **Valve**: our file has `GetDesire()` and no `Think()` |
| attack | **Valve** for most heroes | **Valve** for most heroes: our file defines nothing except for a short list of heroes Valve's mode handles badly |
| item, evasive maneuvers, watcher | Valve | Valve (no file, on purpose: `AGENTS.md`) |
| roam, defend ally | Valve | Valve (no file) |

Valve's `Think()` runs outside every script timer. The only way to steer a Valve mode is from outside: a higher desire
from one of our modes, or an order from the item think (kiting during Valve's attack mode works that way).

### After our functions return: before the next tick

What is known:

- **The orders that stand are carried out**: path finding, turning, the attack or cast animation. An order takes
  effect a little later, not inside our call: Puck's Phase Shift was on the hero about 0.07 s (two ticks) after the
  order (ten headless games, 2026-12-30).
- **The rest of the game step is the engine's too**: units move, spells and projectiles land, vision is worked out.
- **On a headless server** the tick then ends. The server waits out the rest of its time slot, or starts the next
  tick at once when it is late.
- **In a Local Host lobby the same process is also the client.** It draws the frames between ticks. At 60 FPS every
  second frame carries a tick (a "tick frame"), and a longer tick frame means fewer frames a second.

What is not known:

- Whether the bots think before or after the rest of the game step inside one tick.
- What the engine's share consists of, by function. An operating-system trace names it by module ("What a CPU trace
  shows"); the function names need the engine's own profiler switches, an open item on #543.

Sizes, to place our share (headless server, CPU time per tick, 2026-12-29):

| Game | ms a tick |
|---|---|
| Ten idle heroes in the fountain (a stub script that gives no orders) | 2.7 early to 4.7 late |
| Valve's default bots | 3.4 to 5.2 |
| Our bots | 9.1 to 11.6, about 5 of it timed script |

### From the engine's call to our code and back

The engine does not call our function directly. When a root file loads, we put wrappers around it under the same
name, and the engine finds the outermost one:

```
engine          starts its own clock
  Perf.Wrap     reads the clock (and the Lua memory)
    guard       catches an error, prints [SHy-ERROR]
      our function   rules; Action_... stores an order in the engine
    guard
  Perf.Wrap     adds the time to [SHy-PERF], [SHy-PERFSUM]
engine          prints "Script function ... took" if it was over 2 ms, then the next step
```

- Each call is made for one bot. Inside it, `GetBot()` gives that bot.
- The engine loads every root file once per bot, so a local at the top of a mode file belongs to one bot.
- The five bots of a team share one script state: every module loaded with `require` (all of `bots/lib`) is team
  memory. The other team has its own copy.

## Part 2: what we know about FPS (issue #543, on 2027-01-02)

### Words and meters

- **Tick frame**: a frame of the client that also carries a server tick. Its CPU time is the meter in a lobby. The
  tables from `tools/capture-read.js` give the whole frame's CPU time (21 to 28 ms in game 343); the older reads with
  the probe take one light frame's drawing out (15 to 22 ms in game 335). A number names which.
- **Light frame**: a frame between two ticks. It only draws.
- **Timed script**: the time inside our functions, measured by `Perf.Wrap` around every entry point of part 1.
- **Engine's share**: the tick less the timed script.
- **Lobby meter**: a frame capture joined with the per-second probe line `[SHy-PERFSEC]`. It is the only one that
  shows FPS.
- **Headless meter**: the wall time of a game second on a headless server that runs flat out. No drawing, so it is
  the cleaner meter for the tick itself.
- **The two do not read the same.** For the same bots a lobby tick frame is 6.5 to 8.3 ms longer than a headless tick
  (3.8 to 5.0 ms with idle bots), and the timed script reads 11 to 23% higher in the lobby for the same code and
  heroes. Compare lobby with lobby and headless with headless.
- **One ms of tick frame is worth about 1.75 FPS, once the frame is long.** The FPS follows the whole tick frame's
  CPU time on one curve, whoever's bots play ("Why a fight drops the FPS with our bots and hardly with Valve's"):
  60 FPS holds to about 14 ms, a ms costs 0.3 to 1.3 FPS from 14 to 19 ms and 1.6 to 1.8 FPS above that. The fit of
  one lobby game gave the same slope (1,530 s: FPS = 51.0 - 1.74 x (tick frame - 17.4 ms), drawing taken out, r =
  -0.96).

### The three questions

**1. Why is the FPS lower than with Valve's bots from the first minute? Our bots cost more on every tick.**

- Lobby, same camera corner: a tick frame costs 6.2 to 7.0 ms more CPU with our bots than with Valve's, and 5.0 to
  5.3 ms of that is timed script (game 245 against a control game with Valve's bots).
- Headless: 3.4 to 5.2 ms a tick with Valve's bots against 9.1 to 11.6 with ours, so 5.6 to 7.3 ms more, 4.4 to 5.4
  of it timed script (2026-12-29).
- On the present video settings, with the heroes matched (game 356 against a control game with Valve's bots, both
  2027-01-01, the same ten heroes on the same sides, both spectated; "The same meters with Valve's bots" below): a
  tick frame costs 2.9 to 4.7 ms more with our bots (3.9 to 5.9 with the lighter picture of game 356 taken out), and
  the timed script is 4.2 to 4.9 ms. Nothing is left over: `server.dll` costs the same in both games.
- Game 343 against the same control read 7.7 to 9.4 ms more, with 6 to 7 ms on the server side. The part above the
  script came with that game (its heroes Naga Siren, Techies and Invoker, how our script plays them, the maintainer
  playing, an older build): it is not something our script adds with every lineup.
- So the level our bots add is the time inside our own functions. This is the part we can cut, and the whole of it
  is worth 5 to 7 FPS in game 356.

**2. Why does the FPS fall as a game goes on? Not because of our script time, which stays flat.**

- Game 335 (lobby, 60 minutes): the timed script stayed between 4.2 and 4.75 ms a tick in every five-minute window,
  while the tick frame grew from 15.5 to 21.8 ms. The engine's share grew from 10.9 to 17.2 ms, about 0.10 ms a game
  minute. Game 314, before the calm rule, had the same slope.
- A game with Valve's bots grows too: 0.086 ms a minute in the control game, against 0.034 in the matched game with
  ours (#543, 2026-12-25). Valve's bots stay near 60 FPS for longer because they start with room under the 60 FPS
  limit. On the present video settings (2027-01-01) a tick frame with Valve's bots grew from 13.6 to 18.9 ms in an
  hour and the FPS went from 59.8 to 55; with ours and the same heroes (game 356) it grew from 17.6 to 22.3 ms in 50
  minutes, 4.7 ms against 5.3 with Valve's, while the timed script stayed at 4.2 to 4.9 ms.
- Four suspects for "our scripts make the engine work more over time" were checked on 2026-12-25 and none explains
  the growth: orders given again on every think, the Lua heap, cast and chat callbacks, and units our bots leave on
  the map.

**3. Why does the late game feel jagged? The frame that carries a tick outgrows its 33 ms slot.**

Raw frames of game 335 (lobby, nine bots, 60 minutes; a frame with more than 13.5 ms of CPU time carries a tick):

| | Minutes 0 to 10 | Minutes 50 to 67 |
|---|---|---|
| Frames with a server tick | 30.0 a second | 29.8 a second |
| CPU time of such a frame (median) | 21.0 ms | 27.9 ms |
| Short frames in between (6 to 8 ms each) | 21.0 a second | 8.5 a second |
| Frames of 34 to 45 ms | 7.0% | 21.1% |
| Frames of 45 ms or more | 0.1% | 1.3% |
| FPS | 51 | 38 |

- 60 FPS holds while the tick frame needs under about 14 ms of CPU (the curve below). Ours is 21 ms from the first
  minute, so the picture moves at 30 long frames a second all game and the short frames only fill the gaps. Late,
  the short frames go and a fifth of the long ones overflow.
- The tick frame by part, from the CPU trace of game 343 ("What a CPU trace shows"): the server module 7.4 to 8.2 ms
  a tick, the Lua VM 2.9 to 4.2, `client.dll` at most 5, and the engine's shared modules, particles, the interface
  and Windows the rest. The first estimate cut it another way, by subtraction from one lobby and one headless game
  (drawing 7.4, timed script 4.6, server 7, client work per tick 9). The two do not map onto each other: the
  client's work is spread over `client.dll`, `tier0.dll`, particles, the interface and the render system.
- The server's part grows without a client too: 5.0 ms a tick in the first ten minutes, 5.8, 6.4 and 6.9 in the next
  three (four headless games of 2026-12-30), and ten idle heroes that give no orders grow by as much (2.7 to 4.7).
  So the server-side growth is not our orders. On the client side the main thread's `client.dll` time is the same
  with Valve's bots (within 10 ms a second in three matched minutes). A light frame cost up to 2.4 ms more in games
  343 and 257 than in the control, but less than in the control in game 356 (the control's heroes): that surplus
  came with the heroes of those lineups (game 257 was spectated too), not with every game of our bots.
- The 5% of seconds with the lowest FPS are team fights: tick +4.3 ms against their own five minutes, of it engine
  +3.5 and script +0.8, and the GPU +2.7 ms a frame. Game 343 reads alike: +3.9 ms and -6.7 FPS in the seconds
  with three or more heroes hit, +0.46 ms of it timed script (the section on fights below). With the camera parked
  away from the fights (game 356) the same seconds cost +1.7 ms and -2.4 FPS, +0.5 ms of it timed script.
- What a script cut buys: about 1.7 FPS per ms. Two ms less late would move the frames of 34 ms or more only from
  about 21% to about 19% (read off the table of the game's own ten-minute steps), so it helps the FPS number more
  than the jaggedness. Where the jaggedness ends is known from the control game: at 14 to 19 ms of tick frame there
  were 4 frames of 45 ms or more in 70 minutes, against 1,232 in game 343.

### Events that move the tick

| Event | What was measured | Is it our script time? |
|---|---|---|
| Team fight | Seconds with four or more heroes hit: +2.20 ms a tick, -3.4 FPS (game 314, lobby). Three or more hit: +3.9 ms, -6.7 FPS (game 343, lobby; -8.0 FPS after minute 40). Three or more hit, camera parked elsewhere: +1.7 ms, -2.4 FPS (game 356) | Hardly: +0.05 ms (game 314), +0.46 ms (game 343), +0.48 ms (game 356) |
| Enemy heroes in sight | +0.13 ± 0.03 ms a tick of script per enemy hero the bots see, about 0.5 ms with four in sight (game 314; one game, to be repeated) | Yes, the one event that moves it |
| Heroes coming out of fog | No hitch in 101 cases (longest frame 41 to 43 ms) | - |
| Sunrise | Lobby, ours: +1.3 to +2.2 ms a tick, -2.7 to -4.2 FPS (game 314); +1.0 to +1.7 ms, -1.8 to -3.0 FPS (game 343, five of seven sunrises; at the other two a fight follows). Lobby, Valve's bots: +1.7 ± 0.3 ms, -1.7 ± 0.2 FPS (six sunrises, 2027-01-01). Headless: no step with ten idle heroes, +0.4 with Valve's bots, +0.9 to +1.6 with ours | No: -0.15 ± 0.17 ms headless |
| The day / night change itself | Three or four frames of 28 to 45 ms within 0.2 s, at sunset and sunrise alike, with nobody playing | No |
| An empty map | Nine idle bots held 60.0 FPS for 31 minutes; our bots the same evening 54.5 falling to 46.8 FPS | - |
| The mode a bot is in | Headless, four games: all modes together about 0.3 ms a tick of the engine's share of 6 ms | Outside it, see below |
| The Lua collector's long step | One timed call per collection cycle (every 7 to 12 game seconds per team): 4.3 to 5.9 ms in the first ten minutes, 8 to 10 ms after minute 40. The growth is a leak in the bot API | Inside it; about 0.06 ms a tick on the mean, see below |

**Does the engine work harder depending on the mode we return?** (maintainer's question, 2026-12-30)

- Retreat is the mode where it holds as asked: we return the desire, and Valve's `Think()` then walks the bot home
  outside our timer. It costs +0.06 to +0.07 ms a tick of engine time per bot, against a bot that is laning.
- Attack costs the most, +0.13 to +0.17 per bot, but there Valve decides as well as moves for most heroes (the
  probe counts defend ally with it, which has no file of ours). It is Valve's on both ends, not work behind our
  desire.
- For the modes we move ourselves (push, defend, farm) it is +0.01 to +0.03 per bot. One more bot alive is +0.10.
- The fit cannot tell Valve's think from what the bot does in the mode: the fight itself (attacks, projectiles,
  spells) in attack, the walk home in retreat.
- `team_roam` is not split out: the probe counts six modes and puts every other mode (team roam, rune, Roshan, ward,
  outpost, Valve's own) in one bucket, +0.06 to +0.07 per bot.
- Method: `[SHy-PERFSEC]` of four headless games (8,936 game seconds), blocks of 10 s with the five-minute level
  taken out of every column, one least-squares fit. A correlation, not an experiment.

**The Lua collector** (five games of 2026-12-30: one lobby game and four headless games, both teams)

- Each team has its own Lua state and its own collector. Our scripts never force a collection; the collector runs
  in small steps inside our calls, whenever they allocate memory. Its time is part of the timed script.
- One cycle takes 7 to 12 game seconds. For most of it no call ends with less memory than it started with
  (marking). Then one call carries a long step, and for one or two seconds 80 to 210 calls a second free memory
  (the sweep). The probe shows the cycle that way (`gc=` of `[SHy-PERFSEC]`).
- **The long step grows over a game**: 4.3 to 5.9 ms in the first ten minutes, 5.9 to 8.5 by minute 20, 7.1 to 9.8
  by minute 40, up to 10.3 at minute 65, in all ten team readings. It lands in whatever function is running; the
  engine's "Script function ... took" warnings name `GetDesire`, `ItemUsageThink` and the mode thinks alike.
- **It is one longer tick, not the level and not the fall.** One tick in about 4.5 s is 4 to 10 ms longer. In the
  capture the worst frame of such a second is 2 ms longer than in other seconds early and 4 to 5 ms longer late (45
  to 47 against 41 to 42 ms). On the mean the long step is about 0.06 ms a tick in these games (the leak games
  below read 0.04 per team). All the ticks in which a collection frees memory cost more together, 0.14 ms a tick per
  team ("What a dear tick holds").
- **The memory**: 8.5 to 9.8 MB per team when the scripts load. A minute later it is 28 to 29 MB in the lobby game,
  30 s before the horn with no creep on the map (20 to 36 MB at the same age in the headless games). So most of it
  is our own tables. During a game the readings swing between about 20 and 55 MB (the highest about twice the
  lowest: Lua's stock pacing, a new cycle when the memory has doubled). The lowest reading rises by 8 to 9.5 MB per
  team in an hour.
- **Why the collector's work does not grow on the mean**: with that pacing the work per second follows how much we
  allocate, not how large the heap is. The timed calls of a bot end 0.3 to 0.6 MB a second higher than they started
  (`kb/s=` of `[SHy-PERFSUM]`; 0.6 in game 244), 2.5 to 2.6 MB a second for a team, and 0.1 MB a second more
  appears between our calls (games 403, 407, 414, 415 and 417 to 419, to minute 48).
- **It cannot be switched off for a game** (maintainer's question, 2027-01-02). At that rate a team would pile up
  about 8 GB in 50 minutes. Switching it off for a fight and catching up in a calm moment is the script-run
  collector of "The Lua collector's settings" below.
- **The growth is a leak in the bot API**: `GetIncomingTrackingProjectiles()` keeps about 320 bytes per projectile
  it returns, and no collection frees them (another user's issue, ValveSoftware/Dota2-Gameplay#38539;
  `docs/BOT_API_RUNTIME.md`). Checked on 2026-12-31 in four headless games: a test-only override answered one team
  with an empty list and counted the other team's calls, then the teams were swapped (that pair was cut at minute
  20).

  | Per team, the two full games | Empty answer | Real call |
  |---|---|---|
  | Projectiles returned in the game | 0 | 26,100 and 27,100, two thirds for creeps |
  | Highest heap reading, to minute 10 | 36 and 38 MB | 43 and 44 MB |
  | Highest heap reading, minutes 40 to 50 | 38 and 39 MB | 59 and 60 MB |
  | Long step, to minute 10 | 3.9 and 4.0 ms | 5.5 and 5.6 ms |
  | Long step, minutes 40 to 50 | 4.2 and 4.2 ms | 11.2 and 11.2 ms |
  | Gap between cycles | 7 s all game | 8 s growing to 11 to 14 s |

  - Swapped, by minute 20: long step 4.9 to 5.0 ms with the empty answer, 7.2 to 8.0 ms with the real call.
  - About 27,000 projectiles at 320 bytes is about 8 MB, so most of the heap's growth over a game is this leak.
  - The mean does not move: one call of up to 11 ms about every 10 s per team is about 0.04 ms a tick per team.
  - In the rendered game (game 335, both teams with the leak): after minute 40 the seconds with the long step are
    14.6% of the seconds and carry 219 of the 593 frames of 45 ms or more. At the rate of the other seconds they
    would carry about 64, so about one such frame every 10 s goes with the long step. Frames of 34 ms or more are
    not tied to it. A fix can remove part of those frames; it does not change the FPS number.
  - The A/B harness cannot measure this: its arms share one Lua state and a leak adds up across frames. Use one
    team per arm, as here.

### Where the timed script goes

Game 335 (lobby, nine bots, 60 minutes, with the calm rule), ms a tick for all bots together:

| Part | ms a tick | Share |
|---|---|---|
| Whole timed script | 4.47 | 100% |
| `ItemUsageThink` | 1.97 | 44% |
| `GetDesire()` of all modes | 1.94 | 43% |
| The five other every-tick thinks and `MinionThink` | 0.36 | 8% |
| `Think()` of the modes | 0.20 | 4% |

Before the calm rule, on headless games 326 to 332 with ten bots: 5.27 ms a tick, `ItemUsageThink` 2.68, the desires
2.03, the other thinks 0.34, the mode thinks 0.21.

Inside `ItemUsageThink` (game 335): the 184 item rules 0.35, the hero spells 0.39, and about 1.2 before the throttle
(watchers 0.28, self-items 0.21, roam hits 0.19, trackers 0.15, logs 0.07, last will 0.07, the rest).

The desires (game 335), each asked 3.2 times a second per bot:

| `GetDesire()` | ms a tick | us a call |
|---|---|---|
| `team_roam` | 0.29 | 307 |
| `retreat` | 0.25 | 265 |
| `defend_tower` top / mid / bot | 0.17 / 0.10 / 0.09 | 181 / 102 / 96 |
| `farm` | 0.15 | 160 |
| `push_tower` top / mid / bot | 0.13 / 0.05 / 0.04 | 135 / 47 / 42 |
| `rune`, `roshan`, `ward`, `outpost` | 0.11 to 0.12 each | 120 to 130 |

- The top lane is probably not slower than mid and bot. The three files of each mode are the same wrapper around one
  function, the lanes share cached work, and the engine asks top first. Unmeasured.
- `team_roam`, `retreat`, `defend` and `push` are long rule chains; since PR #683 their desires are cut into
  named steps (`Perf.Step`, `[SHy-PERFALL] kind=detail`). Game 343: `roam.specialUnits`
  (`SpecialUnits.GetDesire`) is 0.164 of team roam's 0.284 ms a tick; `retreat.read` 0.080 of 0.250;
  `defend.building` and `defend.threat` 0.193 of 0.351; `push.start` and `push.after` 0.110 of 0.210.
- `outpost` cannot be dropped although the mode cannot capture: the file also carries the hero holds, the Chain Frost
  spread, Tinker's heal and the roaming.

Over a game (game 335, five-minute windows): `ItemUsageThink` goes from 81,000 calls of 223 us to 66,000 to 70,000
calls of 250 to 280 us. Dead bots do not think and a late-game bot has more to look at; the two cancel and the total
stays flat. Each `GetDesire()` is called about 8,500 times a window all game.

### What a CPU trace shows

`tools/cpu-trace.bat plan` (an administrator terminal, started once at hero pick) records 60 seconds of CPU samples
of the whole PC at 12, 32 and 50 minutes from then, with Windows' own kernel logger, so the game is never left while
it records (an unfocused client runs at 16 to 20 FPS). `node tools/cpu-trace-read.js <file.etl>` gives each sample
of `dota2.exe` its module and its thread. It has module names only: no function names and no call stacks.

Lobby game 343 (2026-12-31, 76 minutes, 9 bots and the maintainer), recordings at game minutes 10, 30 and 48,
288,688 samples of `dota2.exe`:

- **The main thread is busy about 80% of every second** in all three (786, 807 and 799 ms a second). Less the
  short frames that is 23 to 24 ms for each of the 30 tick frames a second, and the frame capture of the same game
  says 21.4 ms (minutes 0 to 10) to 27.2 ms (after minute 50). 60 FPS holds to about 14 ms.

  | main thread, ms a second | minute 10 | minute 30 | minute 48 | per tick |
  |---|---|---|---|---|
  | `server.dll` (the game server, the bot API's functions) | 222 | 234 | 246 | 7.4 to 8.2 ms |
  | `client.dll` | 154 | 174 | 160 | about 5 ms |
  | `vscript.dll` (the Lua VM: our script) | 125 | 88 | 113 | 2.9 to 4.2 ms |
  | `tier0.dll` | 51 | 51 | 49 | 1.7 ms |
  | `particles.dll` | 36 | 48 | 42 | 1.2 to 1.6 ms |
  | `networksystem.dll` | 28 | 30 | 28 | 0.9 ms |
  | `panorama.dll`, `engine2.dll`, `animationsystem.dll` | 69 | 74 | 68 | 2.3 ms |
  | the rest (kernel, render system, physics, scene system, ...) | 102 | 107 | 93 | about 3 ms |

  The per-tick column divides by 30; the client modules also run in the short frames, so for them it is the upper end.
- **The timed script is the `vscript.dll` line.** In the same 60 seconds the probe timed 142.6, 96.7 and 128.5 ms a
  second: 88% to 91% of the timed script is spent inside the Lua VM and its call glue, about a tenth in the engine
  functions it calls. So fewer engine calls save little by themselves; less Lua work does.
- **The game runs our Lua in the interpreter.** JIT-compiled code would lie outside every module, and none of the
  288,688 samples does. A timing made with the tests' stub has to be the interpreted one (`luajit -joff`).
- **Only the server part grew**: `server.dll` +24 ms a second from minute 10 to 48 (0.8 ms a tick), as the headless
  games said. `client.dll`, particles and the rest moved within a few ms.
- **Other threads**: the graphics driver's thread 123 to 177 ms a second, three worker threads about 135 each
  (particles, `client.dll`, scene system). The whole process uses 1.5 to 1.7 cores. The maintainer's laptop has one
  GPU, an integrated one; GPU time is 11 to 14 ms a frame.

Three minutes of one game. What it settles: our Lua is 3 to 4 ms of a tick frame of 23 to 27 ms, the server and the
client's own per-tick work are bigger, and the part that grows with game time is the server's.

### What a dear tick holds

The per-tick probe (`[SHy-PERFTICK]`, `tools/perf-ticks.js`, `docs/MEASURING_PERFORMANCE.md`) in the headless
all-bot games of 2027-01-01 and 2027-01-02 with game 356's heroes (24 teams on the engine's own collector settings,
four builds; 18 of them are the stock teams of games 396 to 407 and 414 to 419), first 2900 game seconds, per team.
Headless only: no lobby capture is joined with the per-tick line yet, so what a dear tick of the script does to a
frame is not measured.

- **The spread.** A team's timed script is 2.2 to 2.7 ms a tick on the mean with a standard deviation of 1.6 to
  1.9 ms; 11 to 18% of the ticks are 4 ms or more and 0.9 to 1.9% are 8 ms or more. Most of that range is the
  build: one build read 1.5 to 1.9% at 8 ms and more where the next two read 0.9 to 1.1%, so compare inside one
  build.
- **Desire rounds are the lumps.** A bot's modes are asked for a desire about 3.2 times a second, so a team has 16
  to 18 rounds a second, and they fall on ticks independently of each other (the counts match a binomial of five
  bots). A tick with 0 / 1 / 2 / 3 rounds costs about 1.4 / 3.2 / 4.8 / 6.5 ms. The number of rounds explains 34 to
  57% of the tick-to-tick variance.
- **Heavy item thinks are not.** They explain 2 to 5% of it, and the bots do not run them on the same tick.
- **A collection makes a tick dear.** About 8% of the ticks carry one (a timed call freed memory), and they are 60
  to 79% of the ticks at 8 ms and more. At the same number of rounds a tick without / with a collection costs 1.3
  / 2.0, 3.1 / 5.8, 4.5 / 9.3 and 6.2 / 11.8 ms (0 to 3 rounds; 47,712 sampled ticks). On the mean that is 0.14 ms a
  tick per team.
  - The mark is "a timed call of the tick ended with less memory": the freeing steps of a cycle. The marking steps
    before them are not in it.
  - What a collection adds grows with the rounds of the tick (0.7, 2.7, 4.8 and 5.6 ms): the collector works in
    step with what a tick allocates, and a desire round allocates.
  - About half of the dear collection ticks, at least, are not the one long step of a cycle. A team has 575 to 683
    collection ticks at 8 ms and more in those 2900 s and 298 to 339 cycles (one in 8.6 to 9.7 s; four stock teams
    of games 403, 407, 415 and 418, counted as runs of seconds in which calls freed memory): a freeing step that
    meets desire rounds is dear too.
- **The two teams are dear on different ticks**: correlation 0.03 to 0.08 between their ticks.

### The Lua collector's settings: tested, none taken

A test switch (PR #700, closed without merge; branch `chore/issue-543-gc-settings-switch`: a module that reads
`Customize.Gc_Settings` in an exported copy) set the collector's pause and step multiplier per team. What the games
showed (`[SHy-GC]`, games 390 to 392 for the first two points):

- The bot VM accepts `collectgarbage("setpause", n)` and `collectgarbage("setstepmul", n)`; the engine's own values
  are 200 and 200 (Lua's defaults); a value set stays for the whole game.
- Each team has its own collector, so one game holds a stock team and a changed one. That is the way to compare a
  setting: changed against stock in the same games, then the sides swapped, three games each (the A/B harness
  cannot: its arms share one collector, and two builds differ by more than the effect).

Eighteen headless games (games 396 to 407 on test/next `9804bcf`, 414 to 419 on `18f4422`; 81,004 ticks a team and
game; the far end from the tick samples of the whole games). Each cell: the changed team against the stock team of the same games, both runs together.

| Setting | Ticks at 8 ms and more | Ticks at 4 ms and more | Mean a tick | Ticks at 15 ms and more | Dearest tick in a thousand | Memory peak |
|---|---|---|---|---|---|---|
| Step multiplier 120 (less work per step) | 7% fewer | 8% more | +0.03 ms | as stock (0.05 to 0.12% against 0.01 to 0.09%) | 13.4 to 15.6 ms against 12.2 to 14.8 | 51 to 56 MB against 48 to 52 |
| Pause 400 (fewer cycles) | 26% fewer | 7% fewer | -0.05 ms | three to four times as many (0.12 to 0.18% against 0.03 to 0.06%) | 15.5 to 17.8 ms against 12.6 to 14.3 | 85 to 96 MB against 48 to 52 |
| Pause 150 (more cycles) | 15% more | 6% more | +0.03 ms | as stock (0.03 to 0.11% against 0.03 to 0.09%) | 12.7 to 16.1 ms against 13.1 to 14.7 | 37 to 40 MB against 46 to 52 |

- **Less work per step** spreads a cycle over half again as many ticks (13% of them instead of 8%), each a little
  cheaper. The dear ticks stay: a step still lands on ticks with desire rounds.
- **Fewer cycles** means fewer dear ticks and worse worst ones. The one step of a cycle that cannot be split grows
  when a lot has piled up since the last cycle: the dearest collection tick in a hundred is 17.8 to 19.2 ms against
  13.7 to 14.2 ms. A stutter is a long frame, so this is not a gain.
- The pause does what it says to the cycles: 126 and 134 in 2900 s at pause 400, 298 to 339 on the engine's own
  settings, 488 and 546 at pause 150 (one team each of games 403, 407, 415 and 418 against the stock team beside it).
- **More cycles** costs more dear ticks and does not trim the worst: the dearest collection tick in a hundred is
  13.4 to 13.6 ms against 13.8. (The long step itself does follow what has piled up, as the facts round below
  measured; between pause 150 and 200 that is about 1 ms, which these tick totals did not show.)
- No setting makes the ticks more even, and the engine's own 200 / 200 is not worse than any of them on the ticks
  that make a stutter.

What is left, and what each can buy:

- **Less garbage: fewer cycles, not a shorter long step.** A cycle starts when the memory has doubled, so half the
  garbage is half the cycles. Ticks with a collection are 60 to 79% of the ticks at 8 ms and more, so that would
  remove about a third of those at most, and about 0.07 ms a tick per team. Unlike pause 400 it does not pay with a
  longer step, because no more piles up per cycle. Where the garbage is made is known by entry point, not yet by
  cause ("Which code allocates" below).
- **Less that stays alive: a shorter long step.** The step's floor follows the live tables, as the leak table above
  says (about 4 ms with an empty projectile answer, 11 ms with the real call, late in a game). How much stays alive
  is measured (17 to 22 MB per team, next section); what it is made of is not.
- **The script running the collector** (stopped while a tick is dear or a fight is on, stepped on ticks with no
  desire round, a memory ceiling as the safety valve): its parts are measured in the next section. No policy is
  built or compared yet.
- Decided by the maintainer on 2027-01-02: the allocation probe first ("Which code allocates"), then the facts round
  for the script-run collector (next section).

### The script running the collector: what its parts cost

A test switch (draft PR #710, not meant to merge; branch `chore/issue-543-gc-run-facts`: `bots/lib/systems/gc_run.lua`
reads `Customize.Gc_Run` in an exported copy and runs a plan of stretches per team) stopped and stepped the collector
from the item think. Three headless games side by side on the night of 2027-01-02 (build `63dabcc`, game 356's
heroes, to game minute 59, no script error). Each test stretch of 150 s sat between two stock stretches of 75 s of
the same team; the plan ran twice, before and after game minute 25. `[SHy-GCRUN]` lines; the full tables are on
#543.

- **`stop`, `step` and `restart` work** on both teams (`collectgarbage("stop")` and `("restart")` return 0, a step
  returns false until it ends a cycle). The API facts are in `docs/BOT_API_RUNTIME.md`.
- **`stop` holds fully.** In 72 holds of 5, 10 and 20 s the memory never dropped once and rose by 2.6 to 3.0 MB a
  game second per team (13, 29 and 50 MB a hold).
- **A step of ours switches the collector's own pacing back on.** Without a `stop` after each step it ran by itself
  again (memory dropped outside our calls 5 times a second). With our step on every tick as well it ran 27 to 34
  cycles a minute against the usual 6 to 10, and that stretch was the worst of the round: 4.3% of ticks at 8 ms and
  more against 1.5% in the stock stretches beside it. With a `stop` after every step nothing ran outside our calls.
- **A cycle, cut into the smallest steps** (`step(0)` in a loop): 6,600 steps and 29 ms of collector work before
  minute 25, 8,400 steps and 44 ms after. Marking is 10 and 14 ms of that, the rest is freeing.
- **One step cannot be cut: the end of marking**, just before the first memory is freed. Every other step is
  small: cut into the smallest steps, the second longest of a cycle was 0.25 ms early and 0.76 ms late.
- **That step is not a fixed cost: it grows with the memory in use when the cycle starts**, so with what has piled
  up and not only with what is alive (about 1,450 cycles we ran, by memory at the start):

  | Memory at the start | Alive after | Longest step, mean | 9 in 10 under |
  |---|---|---|---|
  | under 20 MB (cycles back to back, nothing piled up) | 18 MB | 3.0 ms | 3.9 to 4.2 ms |
  | 20 to 25 MB (the same, late) | 21 MB | 4.3 to 4.4 ms | 5.1 to 6.0 ms |
  | 30 to 35 MB | 15 to 17 MB | 4.2 to 5.7 ms | 5.1 to 6.8 ms |
  | 35 to 40 MB | 19 to 20 MB | 6.6 to 8.3 ms | 8.2 to 9.8 ms |
  | 40 to 45 MB | 21 MB | 7.6 to 10.4 ms | 9.9 to 13.0 ms |
  | 45 to 50 MB | 23 to 24 MB | 8.8 to 12.1 ms | 10.1 to 14.2 ms |
  | 50 to 60 MB | 28 MB | 13.4 ms | 15.8 ms |

  With 21 MB alive it is 4.3 ms when nothing has piled up and 7.6 to 10.4 ms when as much again has. Within a row
  the low figure is a cycle marked inside a few ticks (the smallest steps in slices) and the high one a cycle
  marked with one `step(n)` a tick, over 20 to 110 ticks. Why is not shown. A guess that fits: that step walks every engine object handed to the scripts
  since the last cycle, alive or not (every position is one), and every table changed while marking ran. It fits
  pause 400 above (more piled up, a longer step) and the leak table (more alive, a longer step).
- So a collection tick's cost is that one step plus whatever script runs on the same tick, and the step is shorter
  the earlier a cycle starts and the faster it marks. More cycles cost more collector work in total: the stretch
  with 27 to 34 cycles a minute had a longest step of 3 ms and a mean tick of 3.10 ms against 2.23 stock.
- **`step(n)` has no upper bound in time.** `step(64)` cost 0.46 ms on average, `step(128)` 0.78 ms, `step(256)`
  1.25 ms, and the longest call was 21 to 26 ms for all three. One `step(0)` a tick (0.004 ms) does not keep up:
  it finished one cycle in 18 stretches, and the memory went from 27 to 122 MB in 30 s.
- **Catching up after a stop costs about what the stop saved.** The 30 s after a restart had 2.0% (5 s stop), 3.0%
  (10 s) and 1.9% (20 s) of ticks at 8 ms and more and a longest tick of 21 to 23 ms on average. Over the whole
  stretch, stop included: 1.8% against 1.7% stock (5 s), 2.5% against 2.1% (10 s), 1.3% against 1.8% (20 s). While
  stopped, 0.0 to 0.2% of the ticks were at 8 ms and more early and 0.3 to 1.4% late: what is left without any
  collection.
- **A full collection in one call** is 25 to 65 ms at minute 20 and 40 to 91 ms at minute 58. A second one right
  after it, with nothing to free, is about 18 and 29 ms: the cost of walking what is alive.
- **What stays alive: 17 to 18 MB per team at minute 20, 21 to 22 MB at minute 58** (the memory after a full
  collection).

Running the collector ourselves for a stretch, against the stock stretches beside it (nine stretches a row):

| Stretch | Mean tick ms (stock) | Ticks at 8 ms and more (stock) | Ticks at 15 ms and more (stock) | Longest tick of a stretch, mean |
|---|---|---|---|---|
| Smallest steps until 2 ms of a tick are used | 2.49 (2.63) | 1.16% (2.50%) | 0.09% (0.25%) | 22 to 26 ms |
| The same with 8 ms | 2.49 (2.57) | 2.40% (2.20%) | 0.23% (0.30%) | 18 to 22 ms |
| `step(256)` a tick | 2.42 (2.61) | 1.40% (2.45%) | 0.09% (0.26%) | 15 to 24 ms |
| `step(128)` a tick | 2.82 (2.52) | 2.55% (1.83%) | 0.18% (0.18%) | 21 to 24 ms |
| `step(64)` a tick | 2.59 (2.53) | 1.65% (2.24%) | 0.22% (0.26%) | 19 to 29 ms |
| A full collection every 50 s | 2.38 (2.14) | 1.32% (1.25%) | 0.15% (0.10%) | 79 to 108 ms |
| Stock | | | | 19 ms early, 24 ms late |

- Two shapes had half the ticks at 8 ms and more of the stock stretches beside them, early and late: the 2-ms
  slices and `step(256)`. It holds when the stock stretches that were still catching up from the stretch before
  them (after a hold, a full collection or `step(0)`) are left out: 1.16% against 2.50% and 1.40% against 3.11%.
  `step(128)` and the 8-ms slices were worse than stock, `step(64)` the same. Nine stretches of 150 s are too few
  to rank them: the stock stretches beside them range from 1.6% to 3.1% by themselves. The long-step table says why
  small steps did badly late: marking spread over many ticks lets more pile up before the step that cannot be cut.
- No shape shortened the longest tick of a stretch. A stretch with no collection at all still had one of 12 to
  14 ms, so the very worst ticks are not only the collector's.
- This round gives the parts and their cost. It cannot carry a decision: the stretches are short and follow each
  other in one game. A policy is compared one team per arm (`docs/MEASURING_PERFORMANCE.md`, "A change the harness
  cannot split"), with the pass line written before the games.

### Which code allocates

`[SHy-PERFALLOC]` (`docs/MEASURING_PERFORMANCE.md`) in three headless games of 2027-01-02 (games 432 to 434, test/next
`efc18d4`, game 356's heroes, the part readings switched on, first 2900 game seconds): the Lua memory the timed calls
ended higher by, all ten bots, is 5.07 MB a game second. 2.6% of the calls ended with less memory and are left out,
about 6% of every big name's calls alike. It fits the heap: 2.5 MB a second per team over a cycle of 9 s is about 23
MB, and the memory swings between about 25 and 50 MB.

| By kind of entry point | kb a second | Share of the memory | Share of the script time |
|---|---|---|---|
| The desires (`GetDesire` of all modes) | 3,189 | 63% | 43% |
| `ItemUsageThink` | 1,399 | 28% | 45% |
| The modes' `Think` | 341 | 7% | |
| The other every-tick thinks | 144 | 3% | |

- **A desire round of one bot allocates about 100 kb** (3,189 kb a second over 32 rounds a second). That is why a
  collection costs more the more rounds a tick holds.
- **Spread over the entry points.** Defend's three lanes 859 kb a second (17%; its steps `defend.threat` 323 and
  `defend.building` 231), the hero spells 418, the retreat desire 394 (`retreat.read` 115), team roam 312
  (`roam.specialUnits` 124), the item rules 291, push's three lanes 281, farm 270, ward 248, outpost 240, roam
  hits 211, rune 197, Roshan 180, the laning think 178, self-items 165.
- **This is by caller, not by cause.** Per ms of their own script time the desires allocate alike: 44 to 64 kb
  (retreat 47, team roam 46, farm 49, rune 46, Roshan 44, ward 62, outpost 61, defend top 64; defend mid and bot
  85 and 91, push top 34). The item think is at 21 (its item rules 25, self-items 17, trackers 16, watchers 11;
  the hero spells 44). A rate that steady across unrelated desires points to a kind of work they share, such as
  the unit and hero lists the engine returns as new tables on every call. What inside an entry point allocates is
  not measured. First places to read: the ward desire (its two supports allocate about 19 kb a call; the cores
  leave in its first lines) and defend's two steps.
- **The collector's work falls on the ticks with desire rounds** either way. That is the script-run collector
  above.

What one call allocates (the probe of the facts round above: 27 runs of 200 calls each with the collector stopped,
bytes a call):

| Call | Bytes | Call | Bytes |
|---|---|---|---|
| `Fu.GetLastSeenEnemiesNearLoc` | 1,271 (460 to 1,860) | `GetNearbyHeroes` (allies) | 103 |
| `GetUnitList` (allies, 62 units) | 774 | `GetNearbyCreeps`, `GetNearbyLaneCreeps` | 85 to 91 |
| `GetUnitList` (enemies, 39 units) | 537 | `GetNearbyHeroes` (enemies), `Fu.GetEnemiesNearLoc` | 71 to 72 |
| `Fu.GetAlliesNearLoc` | 238 | `GetNearbyTowers` | 66 |
| `GetHeroLastSeenInfo` | 216 | An empty table | 64 |
| `GetUnitToUnitDistance` (through our override) | 156 | `GetLocation`, `GetLaneFrontLocation`, `Vector()` | 60 |
| `Fu.GetNearbyHeroes` (enemies) | 143 | `GetNearbyTrees` (5.5 trees) | 127 |
| `GetTeamPlayers` | 136 | | |

- `DotaTime`, `GetHealth`, `GetUnitName`, `GetActiveMode`, `HasModifier`, `GetAttackTarget`, `GetAbilityInSlot`,
  `GetItemInSlot`, `GetTeamMember` and `GetTower` allocate nothing.
- A list costs about 64 bytes plus 12 a unit, a position 60. The dear reads are the last-seen ones.
- **`GetUnitToUnitDistance` allocates because of our own override** (`bots/lib/systems/global_overrides.lua`): to
  guard a bad target it makes a new function and reads the target's position on every call, 156 bytes each. The
  engine's call returns a number. The scripts have 1,328 call sites; how often they run in a game second is not
  counted yet, so its share of the garbage is not known.
- **First cause read: defend's threat step.** `getMostThreatenedLane()` and `ReadBaseThreat()` read only what the
  team shares, yet the defend desire asks both once per lane for every bot: 3 asks in a frame when one bot's desires
  are asked, up to 15 when all five are. One lane ask is three `GetTeamPlayers` and fifteen `GetHeroLastSeenInfo`,
  3.6 kb before its own tables. Asking each once per frame for the team is an A/B experiment (draft PR #713,
  maintainer 2027-01-02: "yes"); not measured in a game yet.

### The same meters with Valve's bots

A control game on 2027-01-01: a Local Host lobby, All Pick, ten of Valve's default bots (Unfair), the maintainer
spectating, 69.7 minutes, the video settings of game 343, the frame capture and three CPU recordings at game minutes
10, 30 and 48. Its console has no line of ours. Both captures were read by `node tools/capture-read.js <capture>
<horn> <end>` (`--curve` for the per-second tables of the section on fights), which needs no probe lines: a frame
whose CPU time lies above the valley of the CPU-time histogram carries a tick. On game 343 it gives the numbers of
the read with the probe.

**The laptop and the video settings are not the ceiling.** With Valve's bots the game ran at 57.7 FPS and had 4
frames of 45 ms or longer in 70 minutes; game 343 ran at 43.1 FPS and had 1,232.

| Minute | FPS, Valve's | FPS, ours | Tick frame CPU ms, Valve's | ours | Light frame CPU ms, Valve's | ours |
|---|---|---|---|---|---|---|
| 0 to 5 | 59.8 | 50.5 | 13.6 | 21.4 | 5.1 | 5.7 |
| 10 to 15 | 58.9 | 46.7 | 15.5 | 23.4 | 5.1 | 5.9 |
| 20 to 25 | 57.9 | 44.7 | 16.8 | 24.5 | 4.8 | 6.1 |
| 30 to 35 | 57.7 | 42.3 | 16.9 | 25.9 | 4.7 | 6.9 |
| 40 to 45 | 56.6 | 39.8 | 17.8 | 27.2 | 4.9 | 7.0 |
| 50 to 55 | 54.9 | 37.8 | 18.9 | 28.2 | 5.1 | 7.3 |
| 60 to 65 | 55.0 | 38.1 | 18.9 | 28.1 | 5.1 | 7.5 |

Every second five-minute window is shown; the ones between read up to 2.9 ms lower, in both games.

- **The level is higher in game 343.** A tick frame costs 7.7 to 9.4 ms more CPU than in the control. Less what
  the light frames also cost more, that is a steady 6 to 7 ms all game (5.8 to 7.3 over the fourteen windows), and
  4.0 to 4.9 ms of it is timed script. The about 2 ms left over is not something our script adds with every
  lineup: it is gone with the heroes matched ("The matched game" below).
- **The growth is the game's own.** The tick frame grows by about 5 ms in an hour with Valve's bots too. They start
  at 13.6 ms, so they only fall to 55 FPS. One ms of tick frame is worth about 1.8 FPS between the two games
  (18.9 ms gives 55 FPS, 28.1 ms gives 38).
- **The long frames are ours**: 4 against 1,232 of 45 ms or longer, 2,828 against 41,645 of 33.4 ms or longer.
- **The light frames cost more with our bots, and more as the game goes on** (5.7 to 7.5 ms against a flat 4.6 to
  5.1; GPU 11.6 to 13.6 ms a frame against 9.4 to 10.5). The seat explains little of it: game 257 (2026-12-26, ten
  of our bots, spectated, 45 minutes, the same video settings) starts at 5.1 ms like the control and reaches 7.0 to
  7.1 ms from minute 35 on like game 343, its GPU time going from 9.9 to 12.0 ms. Its tick frame is 20.5 to 28.9 ms.
  So the growth comes with our bots or with their heroes: both games of ours had Naga Siren, Techies and Invoker,
  and the control had no hero with illusions or mines.

The CPU recordings at the same game minutes, main thread, ms a second:

| Module | Minute 10, ours | Valve's | Minute 30, ours | Valve's | Minute 48, ours | Valve's |
|---|---|---|---|---|---|---|
| Main thread, all | 786 | 633 | 807 | 665 | 799 | 688 |
| `vscript.dll` (the Lua VM) | 125 | 0 | 88 | 0 | 113 | 0 |
| `server.dll` | 222 | 172 | 234 | 217 | 246 | 226 |
| `client.dll` | 154 | 164 | 174 | 169 | 160 | 165 |
| `tier0.dll` | 51 | 55 | 51 | 58 | 49 | 54 |
| `particles.dll` | 36 | 39 | 48 | 32 | 42 | 37 |
| FPS in those 60 seconds | 46.9 | 58.8 | 45.5 | 57.3 | 45.3 | 55.6 |

- **Valve's bots run no Lua**: `vscript.dll` is 0.1 ms a second in all three.
- **The main thread's extra work with our bots is the Lua VM and the server module**: the VM 4.2, 2.9 and 3.8 ms a
  tick, `server.dll` 1.7, 0.6 and 0.7 ms more. The other modules are within about 10 ms a second of the control
  (`particles.dll` +17 at minute 30), though the control drew 10 to 12 more frames a second.
- **The `server.dll` surplus of game 343 (51, 17 and 21 ms a second) came with that game.** About 18, 9 and 16 of it are
  the engine functions our Lua calls, which the probe times. The rest read as "server work outside our timers,
  about 1 to 2.5 ms a tick" until the matched game: with the control's heroes `server.dll` costs +12, -9 and -24 ms
  a second against Valve's bots.

One game each, other heroes, ten bots against nine and a human. What it settles: without our bots this laptop holds
55 to 60 FPS on these settings. How much of the difference is our bots is settled by the matched game.

**The matched game** (game 356, 2027-01-01; maintainer: "go for 1,2,4. i'll spectate from the corner"): ten of our
bots with the control's ten heroes on the same sides, spectated, 60 minutes, the same capture and recording plan.

| First 60 minutes | Valve's bots | Ours, game 356 | Ours, game 343 |
|---|---|---|---|
| FPS | 58.0 | 52.6 | 44.4 |
| Tick frame CPU (median of the five-minute windows) | 16.2 ms | 20.0 ms | 24.7 ms |
| Light frame CPU | 4.9 ms | 3.8 ms | 6.4 ms |
| GPU a frame | 9.6 ms | 7.6 ms | 12.1 ms |
| Timed script a tick | none | 4.2 to 4.9 ms | 4.0 to 4.9 ms |
| Frames of 45 ms or longer | 4 | 353 | 732 |

| Minute | FPS, Valve's | FPS, game 356 | Tick frame CPU ms, Valve's | game 356 | Light frame CPU ms, Valve's | game 356 |
|---|---|---|---|---|---|---|
| 0 to 5 | 59.8 | 56.5 | 13.6 | 17.6 | 5.1 | 3.2 |
| 10 to 15 | 58.9 | 54.3 | 15.5 | 19.1 | 5.1 | 3.5 |
| 20 to 25 | 57.9 | 52.4 | 16.8 | 20.2 | 4.8 | 3.6 |
| 30 to 35 | 57.7 | 52.9 | 16.9 | 19.8 | 4.7 | 3.7 |
| 40 to 45 | 56.6 | 49.9 | 17.8 | 21.6 | 4.9 | 4.1 |
| 50 to 55 | 54.9 | 48.7 | 18.9 | 22.3 | 5.1 | 4.5 |

| Main thread, ms a second | Minute 10, game 356 | Valve's | Minute 30, game 356 | Valve's | Minute 48, game 356 | Valve's |
|---|---|---|---|---|---|---|
| All | 647 | 633 | 692 | 665 | 691 | 688 |
| `vscript.dll` (the Lua VM) | 118 | 0 | 120 | 0 | 83 | 0 |
| `server.dll` | 184 | 172 | 208 | 217 | 202 | 226 |
| `client.dll` | 127 | 164 | 137 | 169 | 149 | 165 |
| Tick frame CPU in those 60 seconds | 19.0 | 16.4 | 20.7 | 17.4 | 19.9 | 18.6 |
| FPS in those 60 seconds | 54.8 | 58.4 | 51.9 | 57.3 | 53.5 | 55.5 |

- **Our bots cost 5 FPS with the same heroes, and that is the timed script.** A tick frame costs 2.9 to 4.7 ms more
  (twelve windows, mean 3.8). Game 356 drew a lighter picture than the control on every frame (light frame 3.8
  against 4.9 ms, GPU 7.6 against 9.6 ms: in game 356 the camera was parked in a map corner, in the control it was
  not; maintainer, 2027-01-01), and a tick frame holds
  a drawn frame too: with the light frame taken off both, the gap is 3.9 to 5.9 ms, mean 4.9. That subtraction is
  an approximation. The timed script is 4.2 to 4.9 ms a tick in every window, the Lua VM 3.9, 4.0 and 2.8 ms a tick
  in the recordings, and `server.dll` costs no more than with Valve's bots.
- **The growth is the game's own**: 4.7 ms in 50 minutes with our bots, 5.3 with Valve's, none of it in our script.
- **Game 343 is 8.2 FPS below game 356 with the same script time.** Its 4.7 ms more on a tick frame came with its
  heroes, with how our script plays them, with the maintainer playing or with its older build (`994b528` against
  `0b26ead`). These are not separated.
- **Our tick frames are more uneven.** By CPU time alone, at the same median (17.5 ms in our first ten minutes,
  17.7 ms in the control's minutes 40 to 50): standard deviation 2.9 against 2.3 ms, 5.3% of the tick frames 5 ms
  or more above the median against 1.9%, and 1.0% of them 8 ms or more above it against 0.1%. Over the whole game
  5 to 9% of ours are 5 ms or more above their ten minutes' median, against 0.6 to 2.9% with Valve's bots. A mode's
  desire runs about 3.2 times a second per bot, so some ticks carry several bots' desire rounds and others none: a
  reading, not yet measured per tick. (Counting frames of 33.4 ms or longer does not compare the two games: that
  limit is the tick period itself, and game 356's lighter picture moves its tick frames 1.5 ms towards it.)
- **The light frames cost less than in the control, and still grow** (3.2 to 4.6 ms, flat with Valve's bots). Open.

One game against one game; two games of one build differ by 7 to 12% in script time.

### Why a fight drops the FPS with our bots and hardly with Valve's

Maintainer, 2027-01-01: "so the clash indeed drop the FPS. is that caused by rendering or lua script?" and "in that
case why valve default bots has no significant drop?". Game 343 and the control game again, per game second
(`node tools/capture-read.js ... --curve` prints the curve, the busiest tenth and the sunrise steps of a capture).

**The FPS follows the tick frame's CPU time on one curve, in both games.**

| Tick frame CPU of the second | FPS, Valve's bots | FPS, ours |
|---|---|---|
| 12 to 14 ms | 60.0 | - |
| 14 to 15 | 59.7 | - |
| 15 to 16 | 59.2 | - |
| 16 to 17 | 58.4 | - |
| 17 to 18 | 57.2 | - |
| 18 to 19 | 55.9 | 56.0 |
| 19 to 20 | 54.3 | 54.0 |
| 20 to 21 | 52.6 | 52.2 |
| 21 to 22 | 50.8 | 50.6 |
| 24 to 25 | - | 45.2 |
| 26 to 27 | - | 41.8 |
| 28 to 29 | - | 38.2 |
| 30 to 31 | - | 34.7 |
| 32 to 33 | - | 31.4 |
| 34 to 35 | - | 28.9 |
| 36 to 37 | - | 27.3 |

- Where the games overlap they agree within 0.4 FPS. Nothing else about a game is needed to place its FPS. Game 356
  lies on the same curve: 55.6 FPS at 18 to 19 ms, 54.1 at 19 to 20, 52.5 at 20 to 21, 50.8 at 21 to 22, 45.6 at 24
  to 25.
- **Valve's bots sit at 14 to 19 ms**, where the first ms cost nothing and the next ones 0.3 to 1.3 FPS each. Their
  tick frames last 24 to 29 ms between two pictures on the mean of a second, and about 2% of them run past the
  33.3 ms slot of a tick (2,828 frames of 33.4 ms or longer in 70 minutes).
- **Ours sit at 24 to 30 ms in game 343**, where every ms costs 1.6 to 1.8 FPS. The tick frames last 29 to 33 ms on
  the mean of a second, and about 30% run past the slot (41,645 frames).
- **Ours with the control's heroes (game 356) sit at 17 to 24 ms**, with a heavier upper tail than Valve's at the
  same median ("The matched game" above).

**The same event, two prices.**

| | Tick frame CPU | FPS |
|---|---|---|
| Sunrise, Valve's bots (six, 90 s after against 90 s before) | +1.7 ± 0.3 ms | -1.7 ± 0.2 |
| Sunrise, ours (five of seven; at 50:00 and 70:00 a fight follows: +4.4 and +7.7 ms) | +1.0 to +1.7 ms, mean +1.4 | -1.8 to -3.0, mean -2.5 |
| Busiest tenth of seconds against the calmer half of their five minutes, Valve's bots | 15.8 to 18.7 ms (+2.9) | 58.6 to 55.1 (-3.5) |
| The same, ours (game 343) | 24.1 to 29.7 ms (+5.6) | 46.0 to 36.6 (-9.4) |
| The same, ours with the control's heroes (game 356) | 19.2 to 22.9 ms (+3.7) | 54.4 to 48.2 (-6.2) |
| Sunrise, ours with the control's heroes (five) | +1.1 ± 0.3 ms | -1.7 ± 0.5 |

- A sunrise is on the clock in both games, so it needs no labels: about the same work (1.7 and 1.4 ms), 1.7 FPS with
  Valve's bots and 2.5 with ours, so 1.0 against 1.8 FPS per ms. The first 20 seconds after a sunrise read higher
  (2.3 to 2.5 ms, -4.1 to -4.4 FPS in game 343).
- "Busiest tenth" is not "fights": the control has no line of ours to label a fight with, and heroes, seat and
  camera differ. The busy seconds of game 343 cost about 2.7 ms more than Valve's; with the heroes matched (game
  356) the difference is 0.8 ms, and 0.5 ms of a fight second there is our timed script.

**Inside a fight of ours** (game 343: seconds with three or more heroes damaged by an enemy hero, against the
seconds of the same five minutes with nobody hit and nobody within 1600 of an enemy hero):

| | Seconds | FPS | Tick frame CPU | Timed script | The rest | GPU a frame |
|---|---|---|---|---|---|---|
| Whole game | 337 | -6.7 | +3.9 ms | +0.46 ms | +3.4 ms | +3.5 ms |
| To minute 40 | 123 | -4.5 | +2.8 | +0.44 | +2.4 | +1.7 |
| After minute 40 | 214 | -8.0 | +4.5 | +0.47 | +4.1 | +4.5 |

- **Not the graphics card.** Its time on a tick frame is 11 to 15 ms against 25 to 29 ms of CPU, and a light frame
  lasts about what its CPU takes. One clash lost the most FPS with the GPU below the quiet level.
- **Timed Lua is 10 to 15% of what a fight adds.** In two short clashes with 8 to 9 enemy heroes in sight it was
  about half (+1.4 and +1.7 ms of +3.0 and +3.7, 4 and 2 seconds).
- **In the two fights a CPU recording caught, the rest was the server's simulation and the client's game logic.**
  A capture cannot split it, a recording can: the one at minute 48 holds a fight of 9 seconds (FPS 46.4 to 42.0)
  beside 39 quiet seconds. Main thread, ms a second, fight less quiet:

  | Module | Quiet | Fight | Change |
  |---|---|---|---|
  | `server.dll` | 242 | 262 | +20 |
  | `client.dll` | 157 | 168 | +12 |
  | `particles.dll` | 40 | 49 | +10 |
  | `vscript.dll` (the Lua VM) | 114 | 121 | +7 |
  | animation and physics | 32 | 39 | +6 |
  | drawing (scene and render system, materials, graphics driver) | 38 | 35 | -3 |
  | interface, shared engine modules, Windows | 166 | 162 | -4 |
  | Main thread, all | 788 | 835 | +47 |

  So of the 47 ms a second that fight added, the server module is 20, the client's game logic and particles 22
  and the Lua VM 7 (the probe timed 4.37 and 4.26 ms a tick in the same seconds, so that 7 is inside the noise of
  9 seconds). The modules that draw did not grow, and the other threads did less drawing, as fewer frames were
  made. But this fight was probably not on the maintainer's screen: GPU time went from 9.5 to 9.2 ms a frame and
  the light frame from 6.1 to 5.7 ms, where the fight seconds of the whole game read +3.5 ms of GPU. What the
  client adds in a fight on screen is open. The recording at minute 10 holds a smaller fight (8 seconds, FPS 47.5
  to 45.5, 8 quiet seconds to hold it against): +34 ms a second, spread over the server module, the Lua VM,
  `tier0.dll` and particles (+7 to +9 each), GPU and light frame flat. One fight of 9 seconds and one of 8, neither
  a full team fight.
- **It is not "what the game would cost anyway".** The server module's part holds the work our bots' orders cause.
  That needs the same fight with Valve's bots.

So the fights drop our FPS because our games start with no room under 60 FPS: the 4 to 5 ms our script adds on
every tick, and in game 343 what came with that game, have used it up, and every further ms shows. Cutting
Lua only inside fights reaches about 0.5 ms, under 1 FPS; the level on every tick (4 to 5 ms of timed script) is
worth 5 to 7 FPS at game 356's frame times and about 8 at game 343's.

### What was changed

- **The calm rule** (PR #673, merged 2026-12-30). The heavy part of the item think (item rules, hero spells, dispel,
  last stand) runs on every third tick while the bot is unhurt and no enemy hero is within 1600, as it already did
  while the bot attacks a target it has locked. In every other case it runs on every tick. `Customize.ThinkLess`
  scales the wait.
  - Measured with one team per rule and the teams swapped (four headless games): timed script 5.51 to 4.91 ms a tick
    for ten bots, -0.60 ± 0.09 (-10.9%); the heavy part 1.49 to 0.92 (-38%); the rest of the script did not move.
  - Lobby, the same nine heroes in games 324 and 335: 4.76 to 4.49 ms a tick (-5.8%).
  - FPS: a forecast, not a measured gain. By the fit above the headless -0.60 ms is about 1 FPS and the lobby -0.27
    ms about 0.5 FPS. The captures read 44.7 FPS in game 335 against 44.8 in game 314 over 50 minutes: no gain that
    can be told.
  - Reflexes: 131 Sniper Assassinate shots at a bot Puck in ten headless games. Hit 12 of 52 with the old rule, 11 of
    53 with the calm rule. No loss of dodges that can be told; a small one cannot be ruled out.
- **The heavy part before the horn** (PR #672, merged 2026-12-30): after the game clock steps back to -90 the heavy
  part was skipped for 90 s. Seen in headless games only, where heroes think during the pick.
- **The probe** (PR #626, merged 2026-12-31): `[SHy-PERFSEC]` per game second and team, `[SHy-PERFALL]` with every timed entry
  point per five minutes, `tools/perf-seconds.js` and `tools/perf-split.js` (`--windows` for ms a tick, total ms,
  calls and us a call per five game minutes). Since then: named steps inside the four dear desires (`Perf.Step`,
  PR #683), the CPU trace tools (PR #686) and the per-tick line `[SHy-PERFTICK]` with `tools/perf-ticks.js`
  (PR #695, merged 2027-01-02). None of them changes a decision.
- **One projectile read per unit per frame** (`bots/lib/systems/projectile_reads.lua`, #543): the engine keeps
  about 320 bytes for every projectile `GetIncomingTrackingProjectiles()` returns, so the first ask for a unit in a
  frame goes to the engine and the later asks of that frame get the same list. `[SHy-PROJ] counts` prints per team
  every five minutes what was asked, what the engine returned (`returned=`) and what a kept answer saved
  (`saved=`); `[SHy-PROJ] sites` names the call sites. A projectile in flight is still returned once on every
  frame somebody asks about its target. Measured in lobby game 343 (2026-12-31, 76 minutes): a kept answer saved
  9,242 of 24,915 entries for Radiant and 10,422 of 25,699 for Dire (37% and 41%), with no mismatch in 1,610 and
  3,109 self-checks. The collector's long step in minutes 60 to 70 was 7.1 and 7.8 ms, against 8.8 and 10.3 ms in
  game 335 (one game each, other lineups). What is still returned comes from two places: the creep-attack damage
  read of the last hit (`Fu.GetCreepAttackProjectileWillRealDamage`, 46% of the sampled entries, 69% in the first
  25 minutes) and the outpost mode's Chain Frost check, which asks about every allied hero near the bot on each
  desire call (31%, 45% after minute 25; that game had no Lich).

### Looked at and not done

- **`AbilityLevelUpThink` behind its once-a-second gate**: it costs 0.11 ms a tick, but an entry point that does
  nothing still costs 3 to 5 us a call, so about 0.065 ms a tick (1.4%) can go. At the edge of what the A/B harness
  can tell. Parked at low priority.
- **The bookkeeping parts of the item think on every third frame**: dropped. Five of the six parts gate or give
  orders, and the log-only helpers are 0.17 ms a tick together.
- **Nearby-hero lists kept for a frame** (#251): measured slower in a game, dropped (`docs/MEASURING_PERFORMANCE.md`).
- **An A/B switch against repeated move orders**: dropped with the four suspects above.
- **The Lua collector's pause and step multiplier**: three settings tested against the engine's own in 18 headless
  games, none taken ("The Lua collector's settings"; PR #700 closed on 2027-01-02).
- **Switching the collector off for a game**: about 8 GB per team; not possible.
- **`ItemUsageThink` by situation** (issue #677, design): one situation per tick and item rules tagged by the need
  they serve. It reaches the 0.35 ms of item rules at most, so it is a readability change first. Decided 2026-12-30:
  the situation is worked out at the top of the item think, and work starts after the open PRs that touch the file
  have merged.

### Before blaming the build

A slow game is not always the scripts. Check these first:

- **The laptop.** The game of 2026-12-30 that was "unplayable" ran at half the usual speed per thread and was fixed
  by a reboot. The build was the same.
- **Out of focus.** The client sleeps when its window is not in front: 16 to 20 FPS there is not load.
- **Video settings.** They changed on 2026-12-25 (GPU 4.0 to 7.4 ms a frame before, 10.2 to 17.0 after). Frame time
  and FPS compare only inside one group. They are not the ceiling: with Valve's bots the present settings hold 55 to
  60 FPS for 70 minutes.
- **Two games of one build** differ by 7 to 12% in script time. Compare the same heroes, or use the A/B harness.

### Open

- Split `team_roam` and Valve's own modes out of the "other" bucket (per-mode counts in headless games), and a
  fountain game with forced modes and an empty `Think()` (waits for `vscripts/bots`).
- Cut the dear steps of the desires ("Where the timed script goes"). The first, the special units' scan of team
  roam, is PR #692: open on 2027-01-02; its last check is a log line now, so it waits for a headless pass. The others are not started.
- Name the engine's share by function: the engine's profiler switches on a headless server. The trace above has
  module names only.
- Why our tick frames are more uneven than Valve's at the same median cost (game 356: 5.3% against 1.9% of them
  5 ms or more above the median). From the script's side the lumps are known ("What a dear tick holds": desire
  rounds, and a collection on top of them), the collector's settings do not help, and the garbage is made mostly
  by the desires ("Which code allocates"). Open: what inside them allocates (the first read is the experiment of PR
  #713), and a policy for the script running the collector, compared one team per arm (its parts are measured: "The
  script running the collector"). Also open: what the 17 to 22 MB that stay alive are made of, which sets the long
  step; spreading the desire rounds of a team's bots over the ticks
  (not looked at); and a lobby capture joined with the per-tick line, to see what a dear tick does to a frame.
- Why the light frames grow with our bots in game 356 (3.2 to 4.6 ms) and not with Valve's. (Its lighter picture,
  GPU 7.6 against 9.6 ms a frame, is the camera: parked in a corner in game 356, not in the control.)
- Heroes against seat: game 343 cost 4.7 ms more on a tick frame than game 356 with the same script time. A game
  of ours with the control's heroes that the maintainer plays would separate the two.
- Repeat "enemy heroes in sight" on a second captured game, then find the timed part that rises.
- A call trace game, to settle steps 2 to 4 and 8 to 10 of the tick order.
- The `GetIncomingTrackingProjectiles()` leak: the per-frame read saves 37% to 41% of the entries (game 343). Of
  what is left, the outpost mode's Chain Frost check could run only when the enemy can cast Chain Frost (proposed,
  not decided); the last-hit damage read could only ask less often, which changes last-hit timing and is a decision
  for the maintainer. Also what the memory from before the horn is.
- A second traced game, with a recording after minute 60, where the tick frame is longest.
- A full team fight on screen by module: the two fights the recordings of game 343 caught are small (8 and 9
  seconds) and probably off screen. More traced games will catch one; a recording cannot be started by hand
  without leaving the game.
