# Headless all-bot games

A Dota dedicated server with no client runs a full bot game from our scripts: no rendering, sped up, with the same
`-condebug` console that `tools/after-game.js` reads. Use it for all-bot games (a test-build check, a long game while
nobody watches, script time per frame). It does not replace the Custom Lobby for anything that needs a human, the
lobby settings or the client's frame rate.

## Run one

```
node tools/export-bots.js --test-game      # what the server plays: Dota's vscripts/bots
node tools/headless-game.js                # as fast as the CPU allows, stops when the game ends (cap 30 min wall clock)
node tools/after-game.js                   # the review, as after a lobby game
```

`node tools/headless-game.js --dry-run` prints the command line to start it by hand. Options: `--timescale N`
(default 10, 1 = real time), `--minutes M` (wall-clock cap), `--dota <game/dota>`, `--force` (start even when a
`dota2.exe` runs: both would write `console.log`, so close the client first). A `console.log` that already holds a match
is kept as `console.headless-prev-<time>.log` first.

By hand, from `dota 2 beta/game/bin/win64`:

```
.\dota2.exe -dedicated -console -insecure -condebug -fill_with_bots +sv_cheats 1 +host_force_frametime_to_equal_tick_interval 1 +host_timescale 10 +sv_hibernate_when_empty 0 +sv_lan 1 +dota_force_gamemode 1 +dota_surrender_on_disconnect 0 +map dota
```

## What each part does, and what was found (2026-12-27, Dota build 7052)

- `-dedicated -console -insecure`: a server with its own console window, no client, no VAC.
- `-condebug`: the console goes to `dota 2 beta/game/dota/console.log` (no match id, so no `console.<matchid>.log`).
- `-fill_with_bots`: 5 bots on each team, which run the scripts in `scripts/vscripts/bots` (the lobby's "Local Dev
  Script"): `Radiant bot scripting using script path ...\vscripts\bots`, then `ClientPutInServer create new player
  controller [pos1 (Bot)]` x10, our `[SHy-BUILD]`, `[SHy-PICK]` for the lineup heroes, strategy time, pre-game.
  - `+dota_bot_populate` (and `+dota_dev forcegamestart`) on the command line did nothing, before or after `+map`:
    no bot joined, and with no player the server killed a fort after 60 s ("Players are all disconnected, looking for
    their fort... Killing fort with team 2", match length 0).
- `+sv_cheats 1`: needed by the `host_*` commands.
- `+host_force_frametime_to_equal_tick_interval 1 +host_timescale 4`: each server frame advances the game by exactly one
  1/30 s tick, and the timescale runs the frames four times as fast, so a 40 min game takes about 10 min if the CPU
  keeps up (the tool prints the game seconds per wall second since its last line). Measured on the maintainer's
  laptop (2026-12-27, timescale 4, build bebd18b): about 3.4x from 0:30 to 10:41 game time (206, 206 and 197 game
  seconds per wall minute), so the CPU, not the setting, sets the pace there; a late game with more units may run
  slower. At `host_timescale 10` (same build, 4 min) the pace was the same, 3.2x-3.6x (150 -> 768 game seconds), with
  every tick still played (`[SHy-FRAMECACHE] window=300s frames=8998` / `9000`) and Dota at about 8% of the
  laptop's CPU: one core runs the server, so a higher setting only means "as fast as that core goes". **Not measured yet**: whether a bot's per-frame script time is the same as at 1x (it should be: a bot thinks
  once per tick).
- `+sv_hibernate_when_empty 0`: an empty server keeps running.
- `+dota_surrender_on_disconnect 0`: no surrender with no human: the 4x run played on to 10:41 with 10 bots (the run
  without bots and without this setting had its fort killed after 60 s; which of the two made the difference is not
  separated).
- `+dota_force_gamemode 1 +map dota`: All Pick on the normal map. Our `[SHy-MATCH]` line printed `mode=0`.

## Does a sped-up game play like a normal one?

Yes, as far as the bots can tell (checked 2026-12-27 against the lobby game 257 of the same build bebd18b):

- **No skipped thinks.** With `host_force_frametime_to_equal_tick_interval 1` every server frame is one 1/30 s tick;
  the timescale only runs the frames sooner. When the CPU cannot keep up, the game runs slower in wall time (3.4x
  instead of 4x here), it does not drop ticks. Each bot thought once per tick: `ItemUsageThink=.../300` in every
  10 s `[SHy-PERF]` window (30 per game second, as in game 257: 432 of 435 windows read 300) and
  `[SHy-FRAMECACHE] ... window=300s frames=8988` / `9000` (game 257: 8998 / 9000).
- **The scripts decide on game time only.** Every decision reads `DotaTime()` / `GameTime()`, which the timescale
  speeds up with the game. `RealTime()` (wall clock) is read only to time our own code (`[SHy-PERF]`, the A/B harness,
  match trace) and by `pause_diff.lua`, which calls a think gap a pause when wall time runs ahead of game time: at a
  timescale above 1 it can miss a pause, never invent one. No script uses the engine's asynchronous path query
  (`GeneratePath`), whose answer could come back after more ticks in a sped-up game.
- **Script cost per tick is comparable.** `[SHy-PERF]` ms are CPU time per game second; the first 11 minutes read about
  25 ms/s per bot headless and about 20 ms/s in game 257 (few samples, other load on the laptop). Each bot's first
  over-budget window after the pre-game start reads about 10x (`ItemUsageThink=.../3002`): the game clock goes from
  -5 back to -90 when pre-game starts, so that "10 s" window covers about 100 game seconds. Ignore it.
- Commonly repeated advice that does not apply here: `fps_max` and graphics settings (a dedicated server draws
  nothing), and "bots break above 2.5x" (no source found; with the forced frame time a tick is the same at any speed).
  Values above 4 are not tried.

## Limits

- No lobby: no lobby bot difficulty (#234 reads it), no lobby options; the lineup in `bots/customize/general.lua` still
  forces the picks.
- No human, so no ping, chat-command or "needs a human" item can be tested.
- No client frame rate: `[SHy-PERF]` / `[SHy-AB]` script time per frame still works, the FPS (CapFrameX) does not.
- One `dota2.exe` at a time on this machine as far as the console goes: the client and the server would write the same
  `console.log`.
- The server warned "Version out of date (GC wants 7057, we are 7052)" and ran anyway (LAN, no matchmaking); check
  Steam for a Dota update before trusting a game's numbers against the live patch.
- Whether a client on the same machine can join it as a spectator is not tried yet.
