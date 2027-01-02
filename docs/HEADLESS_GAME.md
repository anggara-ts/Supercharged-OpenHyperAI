# Headless all-bot games

A Dota dedicated server with no client runs a full bot game from our scripts: no rendering, sped up, with a console
log that `tools/after-game.js` reads like a lobby game's. Several servers can run side by side. Use it for all-bot
games: a smoke test of a build, more samples of a rare case, a long game while nobody watches, script time per frame.
It does not replace the Custom Lobby for anything that needs a human, the lobby settings or the client's frame rate,
and a game the maintainer did not watch decides no strategy question (see AGENTS.md, Testing in a game).

## Run one or more

```
node tools/export-bots.js --test-game      # what the servers play: Dota's vscripts/bots
node tools/headless-game.js                # one game at 4x, stops when the game ends (cap 30 min wall clock)
node tools/headless-game.js --instance 2   # two games side by side
node tools/after-game.js                   # the newest game; --game NNN for the other ones
```

Options: `--instance N` (servers side by side, default 1), `--timescale N` (default 4, 1 = real time),
`--minutes M` (wall-clock cap), `--dota <game/dota>`, `--dry-run` (print the command lines), `--force` (start even
when another server runs or the client is in a match, and do not watch the client), `--allow-sleep` (see below).

**Beside an idle client** (maintainer, 2026-12-27: "allow running dedicated cli when i'm idle"). The tool starts while
the Dota client is open in the menu and refuses while it is in a match. It reads the client's own `-condebug` console
(`console.log` and the match tear-offs `console.<match id>.log`, never its own `console.1<15 digits>.log`): the newest
game-rules state across them, where `POST_GAME`, `DISCONNECT` or leaving the server (`CL:  disconnect`,
`Disconnecting from server`) ends a match and any other state is one. Every 10 s it reads what the client wrote since;
when the client starts a match (a lobby, a Valve match, a hero demo or a replay all print the states), it stops every
server at once (`stopped: the Dota client started a match ..., so the game was cut short`). With a client open, the
servers use ports 27115, 27125, ... instead of 27015, away from a lobby's local server. It still refuses when the
client runs without `-condebug` (its state can't be read) or another headless server runs (`-dedicated` in the
command line).

Each server's console is its standard output: the tool writes it to `dota 2 beta/game/dota/console.<id>.log`, the name
Dota gives a match's console, with the `MM/DD hh:mm:ss` prefix and the `[VScript]` tag on script lines, so
`split-console.js` splits it into a game like any other. The id is `1<epoch ms><instance>` (15 digits, never a real
match id), and `after-game.js` marks such a game **Headless game** at the top of its review.

By hand, from `dota 2 beta/game/bin/win64` (add `-condebug` for a `console.log`; a second server needs another
`-port`):

```
.\dota2.exe -dedicated -console -insecure -port 27015 -fill_with_bots +sv_cheats 1 +host_force_frametime_to_equal_tick_interval 1 +host_timescale 4 +sv_hibernate_when_empty 0 +sv_lan 1 +tv_enable 0 +dota_force_gamemode 1 +dota_surrender_on_disconnect 0 +map dota
```

## What each part does, and what was found (2026-12-27, Dota build 7052)

- `-dedicated -console -insecure`: a server with no client and no VAC.
- `-port`: each server needs its own (27015, 27025, ...); `+tv_enable 0` keeps a second SourceTV port from clashing.
- `-fill_with_bots`: 5 bots on each team, which run the scripts in `scripts/vscripts/bots` (the lobby's "Local Dev
  Script"): `Radiant bot scripting using script path ...\vscripts\bots`, then `ClientPutInServer create new player
  controller [pos1 (Bot)]` x10, our `[SHy-BUILD]`, `[SHy-PICK]` for the lineup heroes, strategy time, pre-game.
  - `+dota_bot_populate` (and `+dota_dev forcegamestart`) on the command line did nothing, before or after `+map`:
    no bot joined, and with no player the server killed a fort after 60 s ("Players are all disconnected, looking for
    their fort... Killing fort with team 2", match length 0).
- `+sv_cheats 1`: needed by the `host_*` commands.
- `+host_force_frametime_to_equal_tick_interval 1 +host_timescale N`: each server frame advances the game by exactly
  one 1/30 s tick, and the timescale runs the frames sooner. See the speed section.
- `+sv_hibernate_when_empty 0`: an empty server keeps running.
- `+dota_surrender_on_disconnect 0`: no surrender with no human: the games played on past 10:00 with 10 bots (the run
  without bots and without this setting had its fort killed after 60 s; which of the two made the difference is not
  separated).
- `+dota_force_gamemode 1 +map dota`: All Pick on the normal map. Our `[SHy-MATCH]` line printed `mode=0`.
- The console log: `-condebug` writes `console.log` for one server only; `+con_logfile <name>` wrote nothing. The
  server's standard output carries the same lines, without the time prefix and the `[VScript]` tag, which the tool
  adds.

## Speed: the most a game runs at

Measured on the maintainer's laptop (build bebd18b, Dota client closed):

| Setting | Game seconds per wall second | Every tick played |
|---|---|---|
| `host_timescale 4`, one server | about 3.4 (0:30 to 10:41 in 3 min: 206, 206, 197 game seconds per minute) | yes: `[SHy-FRAMECACHE] window=300s frames=8988` / `9000` |
| `host_timescale 10`, one server | 3.2 to 3.6 (150 to 768 game seconds in 3 min), the same as at 4 | yes: `frames=8998` / `9000` |
| `host_timescale 4`, two servers | 3.5 each, the same as one | not measured (90 s run) |

- The ceiling is one CPU core: a server runs its game on one thread, and Dota used about 8% of the laptop's CPU at
  timescale 4 and at 10. Above about 3.4 the setting changes nothing there; a late game with more units may run slower.
- More games, not a faster game: two servers each kept 3.5x, so N servers give about N games in the time of one
  while N stays under the core count (memory per server not measured).
- Each server showed about 8% of the laptop's CPU in Task Manager (maintainer, 2026-12-27: "same ~8% cpu usage each
  instance so i think we can run up to 4 instances in parallel when you need it, or in series depending on your
  needs"). That was later capped at three (see Several servers: the limit and the efficiency cores).
- The default stays at 4, the measured ceiling.

### Several servers: the limit and the efficiency cores

- **At most three servers at a time** (maintainer, 2026-12-31: "4 headless is too much, next we run max 3"). With four side by
  side, four cores ran at full load and the other eight stayed low ("why only 4 cpu at max util? other 8 low util").
- **Name a console by its last nine digits, not four.** The ids of two rounds can end alike: on 2027-01-02 a reader
  that took "the console ending 3601" found two files and left that game out.
- **The exception: three more on the efficiency cores.** Pinned by CPU affinity, three servers on the performance cores
  and three on the efficiency cores ran together (maintainer approved it as a trial, 2026-12-31). On this laptop the
  masks were `0xC03` (performance) and `0x3FC` (efficiency), set about a minute after each server starts (PowerShell
  `(Get-Process -Id <pid>).ProcessorAffinity = 0xC03`, the server found by the `-port` in its command line).
  Game seconds per wall second, by game phase, in that 3 + 3 round:

  | Game time | Performance cores | Efficiency cores |
  |---|---:|---:|
  | 0-15 min | 2.43 | 1.94 |
  | 15-30 min | 2.31 | 1.90 |
  | 30-45 min | 2.53 | 2.06 |
  | 45+ min | 2.50 | 2.21 |

  Three servers alone on the performance cores ran at 2.5 to 3.2. With 3 + 3, six games took about 30 minutes, against
  four in about 27 minutes before: about 50% more games per hour. An efficiency-core game plays every tick like the
  others, only slower, so its bot decisions are the same; its `[SHy-PERF]` times are not comparable with a
  performance-core game.
- **A different lineup per server.** All servers play the one `vscripts/bots`, and only `hero_selection.lua` reads the
  lineup (`Customize.Radiant_Heros` / `Dire_Heros`), when the server loads the map. So servers started one at a time,
  with the exported `customize/general.lua` replaced before each start and the next one started once the last has printed
  its ten `[SHy-PICK] ... pick team=` lines, each play their own ten heroes (the all-heroes sweep, 2027-01-02: six
  servers, each with its intended picks). `headless-game.js` starts all its instances at once, so this needs one run of
  it per server, each with its own port.

## Does a sped-up game play like a normal one?

Yes, as far as the bots can tell (checked against the lobby game 257 of the same build):

- **No skipped thinks.** With `host_force_frametime_to_equal_tick_interval 1` every server frame is one 1/30 s tick;
  the timescale only runs the frames sooner. When the CPU cannot keep up, the game runs slower in wall time (3.4x
  instead of 4x or 10x), it does not drop ticks. Each bot thought once per tick: `ItemUsageThink=.../300` in every
  10 s `[SHy-PERF]` window in the game (30 per game second, as in game 257: 432 of 435 windows read 300), and
  `[SHy-FRAMECACHE] ... window=300s frames=8988` / `9000` (game 257: 8998 / 9000).
- **The scripts decide on game time only.** Every decision reads `DotaTime()` / `GameTime()`, which the timescale
  speeds up with the game. `RealTime()` (wall clock) is read only to time our own code (`[SHy-PERF]`, the A/B harness,
  match trace) and by `pause_diff.lua`, which calls a think gap a pause when wall time runs ahead of game time: at a
  timescale above 1 it can miss a pause, never invent one. No script uses the engine's asynchronous path query
  (`GeneratePath`), whose answer could come back after more ticks in a sped-up game.
- **Script cost per tick compares between headless games run the same way, not with a lobby game.** `[SHy-PERF]` ms
  are CPU time per game second. For the same code and heroes the timed script reads 11 to 23% higher in a lobby than
  on one headless server, and two servers side by side read about 1.5 times as much as one (#543, 2026-12-29;
  `docs/TICK_AND_PERFORMANCE.md`, "Words and meters"). The first read went the other way, about 24-25 ms/s per bot
  headless against about 20 ms/s in game 257 (few samples, other load on the laptop). Each bot's first
  over-budget window after the pre-game start reads about 10x (`ItemUsageThink=.../3002`): the game clock goes from
  -5 back to -90 when pre-game starts, so that "10 s" window covers about 100 game seconds. Ignore it.
- Commonly repeated advice that does not apply here: `fps_max` and graphics settings (a dedicated server draws
  nothing), and "bots break above 2.5x" (no source found; with the forced frame time a tick is the same at any speed).

## Metering a light server (idle heroes, Valve's bots)

Found on 2026-12-29 (#543; the runs and their numbers are in `docs/sunrise_control_runs.html`, which also lists the
stubs and the sampler):

- **The speed-up tops out at 10.** `--timescale 40` ran at 10: 100 ms of wall time per game second, a 3.3 ms slot per
  tick.
- **Wall time is a meter only while the server is the limit.** Our bots need 9 to 12 ms a tick, so the server never
  waits and wall time per game second is the cost of 30 ticks. Ten idle heroes or Valve's default bots need 2.7 to
  5 ms: where a tick fits the slot the server sleeps out the rest (0.30 of a core in the pre-game), and wall time
  reads a flat 3.3 ms. `tools/perf-seconds.js` assumes timescale 4 for its "clock's floor" line, so at another
  timescale that line is wrong.
- **CPU time of the server process works in both cases.** Read the process's total CPU time a few times a second
  beside the run and cut it on the game clock. Where both meters work they agree (9.11 against 9.11 ms a tick).
- **Idle heroes:** a `Think()` in `bot_generic.lua` takes a bot over completely (no mode, no item or ability use, no
  purchase), so an empty one leaves every hero at its spawn point. The folder needs a `hero_selection.lua` too: the
  tool refuses to start without one.
- **Valve's default bots with a clock:** a `team_desires.lua` that defines only `TeamThink` is called every frame for
  each team and leaves every decision to Valve's bots. It is where a game clock line can be printed when none of our
  scripts are loaded.
- Put such stubs only into Dota's `vscripts/bots` (move the export aside, put it back, check `build_info.lua`), and
  move their `console.1<15 digits>.log` out of the Dota folder so `after-game.js` does not number them as games.

## Limits

- **Sleep.** A laptop in Modern Standby freezes the servers: on 2026-12-27 both servers of a night run stopped at about
  35 game minutes from 03:10 to 08:20, and the wall-clock cap fired only on wake. So the tool keeps Windows and the
  screen awake while servers run (a PowerShell child that holds `SetThreadExecutionState` with the continuous,
  system and display flags; on a Modern Standby laptop the screen going off is what starts standby). It ends with the
  run. `--allow-sleep` skips it. A closed lid still sleeps. Linux / macOS: nothing is held, use `systemd-inhibit` /
  `caffeinate` by hand.

- No lobby: no lobby bot difficulty (#234 reads it), no lobby options; the lineup in `bots/customize/general.lua` still
  forces the picks.
- No human, so no ping, chat-command or "needs a human" item can be tested.
- No client frame rate: `[SHy-PERF]` / `[SHy-AB]` script time per frame still works, the FPS (CapFrameX) does not.
- Not while the maintainer plays: a server takes a CPU core from the game. The tool refuses while the client is in a
  match and stops its servers when one starts (see Beside an idle client).
- The server warned "Version out of date (GC wants 7057, we are 7052)" and ran anyway (LAN, no matchmaking); check
  Steam for a Dota update before trusting a game's numbers against the live patch.
- A client does not join such a server (maintainer, 2026-12-28: "i never made to connect a client to separate server.
  the dota still need the game coordinator even in a local host lobby"). So a headless game cannot be watched, and
  the client's share of a lobby frame cannot be measured by pointing a client at one (#543). A CPU recording of a
  lobby game names it by module instead (`tools/cpu-trace.bat`).
