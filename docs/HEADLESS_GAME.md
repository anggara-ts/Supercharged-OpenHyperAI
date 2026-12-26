# Headless all-bot games

A Dota dedicated server with no client runs a full bot game from our scripts: no rendering, sped up, with the same
`-condebug` console that `tools/after-game.js` reads. Use it for all-bot games (a test-build check, a long game while
nobody watches, script time per frame). It does not replace the Custom Lobby for anything that needs a human, the
lobby settings or the client's frame rate.

## Run one

```
node tools/export-bots.js --test-game      # what the server plays: Dota's vscripts/bots
node tools/headless-game.js                # 4x speed, stops when the game ends (cap 30 min wall clock)
node tools/after-game.js                   # the review, as after a lobby game
```

`node tools/headless-game.js --dry-run` prints the command line to start it by hand. Options: `--timescale N`
(default 4, 1 = real time), `--minutes M` (wall-clock cap), `--dota <game/dota>`, `--force` (start even when a
`dota2.exe` runs: both would write `console.log`, so close the client first). A `console.log` that already holds a match
is kept as `console.headless-prev-<time>.log` first.

By hand, from `dota 2 beta/game/bin/win64`:

```
.\dota2.exe -dedicated -console -insecure -condebug -fill_with_bots +sv_cheats 1 +host_force_frametime_to_equal_tick_interval 1 +host_timescale 4 +sv_hibernate_when_empty 0 +sv_lan 1 +dota_force_gamemode 1 +dota_surrender_on_disconnect 0 +map dota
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
  slower. **Not measured yet**: whether a bot's per-frame script time is the same as at 1x (it should be: a bot thinks
  once per tick).
- `+sv_hibernate_when_empty 0`: an empty server keeps running.
- `+dota_surrender_on_disconnect 0`: no surrender with no human: the 4x run played on to 10:41 with 10 bots (the run
  without bots and without this setting had its fort killed after 60 s; which of the two made the difference is not
  separated).
- `+dota_force_gamemode 1 +map dota`: All Pick on the normal map. Our `[SHy-MATCH]` line printed `mode=0`.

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
