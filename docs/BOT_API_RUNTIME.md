# Dota bot API: what the game really exposes

Runtime dump from the game itself, not from the online docs. Taken on 2026-11-16 (game 033, bot build 2026.11.16-082) by the `[SHy-API]` dump in `ability_item_usage_generic.lua` (`a.DumpBotApi`), which runs once per game from Radiant's first bot. To refresh it, start any game and grep the console log for `[SHy-API]`.

The online references ([Valve Developer Wiki](https://developer.valvesoftware.com/wiki/Dota_Bot_Scripting), [ModDota](https://docs.moddota.com/lua_bots/)) carry no date and describe an older API. Where they disagree with this file, this file wins.

The list of known limitations (what bots can't do, why, and the workaround) is kept in the main post of
[discussion #50](https://github.com/anggara-ts/Supercharged-OpenHyperAI/discussions/50); update it when a limitation is
confirmed or disproved.

See also: upstream's [`docs/BOT_API_REFERENCE.md`](https://github.com/forest0xia/dota2bot-OpenHyperAI/blob/pr-140-refactor/docs/BOT_API_REFERENCE.md)
(forest0xia/dota2bot-OpenHyperAI, branch `pr-140-refactor`, written for 7.41a from the online docs). It is an
unverified secondary source: its claims that matter to us are listed on #243 to be probed in a game.

## Key findings

- **No vector-target order.** Abilities can only be cast with no target, on a unit, on a location or on a tree (plus the Push/Queue variants). A vector-targeted spell cannot have its direction chosen: Windranger's Gale Force, Pangolier's Swashbuckle, Tusk's Walrus Kick (Scepter), Clinkz's Burning Army (Scepter), Marci's Rebound landing, Broodmother's Spinner's Snare (Scepter) and Muerta's Dead Shot are cast at a point with the engine's default direction (#36, discussion #50 item 1).
- **No alt-cast.** Cast orders have no alt flag. `ToggleAutoCast()` on an alt-castable ability flips the button's state (`GetAutoCastState()` reads it back), but bot casts ignore it: Puck's Illusory Orb and Grimstroke's Stroke of Fate still curved with it on (game 043). It works for real autocast abilities (Quill Spray, Frost Arrows). For Illusory Orb and Stroke of Fate, aiming at the full range and turning to face the point first were both tried: the path still curves (#36). Discussion #50 item 2. The curve was judged by eye; #191 measures it: Puck flips the switch after every Orb and logs each Orb's largest offset from the aimed line (`[SHy-PUCK] orb-path alt= dev=`), so one game compares both states.
- `GetCurrentCharges`, `GetInitialCharges` and `GetSecondaryCharges` exist on abilities as well as items. On the Ward Dispenser the first is observers and the second sentries (game 032). Whether they return charges for charge-based abilities (Mirana's Leap, Techies' mines, ...) has not been tested; `bots/lib/systems/charge_tracker.lua` still tracks those itself.
- `GetToggleState`, `IsInAbilityPhase`, `GetDamageType`, `GetTargetType/Team/Flags` are available on abilities.
- **A learned talent is already in the ability's own value** (#46). The game files link a unique talent's bonus into the
  ability (`"radius" { "value" "315" "special_bonus_unique_axe_2" "+70" }`), and `GetSpecialValueFloat(key)` on the ability
  includes it once learned: `[SHy-TALENT] ... included=yes` in games 069-070 for Axe (+3 Culling Blade speed duration), Enigma
  (+10 Eidolon attack speed) and Riki (+50 Smoke Screen radius). The talent's own `"value"` and `"bonus_<key>"` read 0
  (`talentValue=0.00 talentBonus=0.00` in every line), so a hero script adds nothing for the talent. Proven for flat
  links only; a percent link (Dawnbreaker's `"+80%"` hammer range and speed) is watched by `talent_watch.lua`.
- **A bot's points from level 15** (#45, #488). Every hero with the attribute bonus (`special_bonus_attributes`) gets
  no point at hero levels 15-17 and 19-22: the game puts those seven levels into the attribute bonus by itself, before
  the script's next think (`[SHy-SKILL] level-up level=15 points=0 attr=1` ... `level=22 points=0 attr=7`, the same on
  every hero in games 050-051 and 202-205). Points a bot still holds stay (`level=15 points=3 attr=1`). Invoker, who has
  no attribute bonus, gets a point at each of those levels. So a bot sees 23 points: 1-14, 18 and 23-30.
  Since 7.40 talents use their own talent points, at levels 10, 15, 20, 25 and 27-30 (patch notes, General Changes;
  `https://www.dota2.com/datafeed/patchnoteslist?language=english` lists the versions). The game caps learned talents
  at that count: a 7th talent at level 28 was refused with `points=1 canUpgrade=true` and learned at 29 (game 085).
  **A bot cannot learn a talent without an ability point** (game 206): every one of the ten bots that reached level 15
  ordered its due talent there with `GetAbilityPoints() == 0`, and the game refused all ten
  (`[SHy-TALENT] rejected talent=... level=15 canUpgrade=true points=0`; Riki the same at 16). The same talents were
  learned at once when a point came (level 23, `points=1`). So a bot pays an ability point for every talent, and the
  level 15 and 20 talents wait for the next point (18, or 23-24) unless a point is held for them.
- **`GetRoshanKillTime()` is not on the `DotaTime()` clock** (game 084, #12): it read about 195s ahead for both kills. The kill at t~2097 (Aegis claimed at t=2099) was counted from 2292, so the "11 minutes after the kill" call came at t=2952 (2292 + 660). The kill at t~3016 (Aegis claimed at t=3018) gave `[SHy-ROSH] seen-alive since-kill=406` at t=3617, so a kill time of 3211. That fits `GameTime()`, which also counts the time before the horn, but it is unverified. `Fu.GetRoshanKillTime()` (`bots/lib/general_utils/map_info.lua`) keeps the `DotaTime()` of the first read of a new value instead, and logs `[SHy-ROSH] kill-time raw= dota= game= rawAhead=` once per kill to settle it.
- **Roshan's spell block can't be read** (game 104, #12): `HasModifier("modifier_roshan_spell_block")` read true and `GetAbilityByName("roshan_spell_block"):GetCooldownTimeRemaining()` read -1.0 in all 16 reads of two takes, also 1s after each pop (`[SHy-ROSH] spellblock-read mod=yes abilityCd=-1.0`, `spellblock-result ... mod=yes abilityCd=-1.0`). Neither tells whether the block is up. `bots/lib/systems/roshan_spells.lua` keeps its own timer from the pop instead (15s cooldown, npc_abilities.txt `roshan_spell_block` AbilityCooldown 15.0) and treats a negative cooldown as no read.
- Item management beyond buy/sell: `ActionImmediate_DisassembleItem`, `ActionImmediate_SetItemCombineLock`, `ActionImmediate_SwapItems`.
- Shrines and runes have their own orders: `Action_UseShrine`, `Action_PickUpRune` (plus Push/Queue). `GetOutpost`, `GetShrine`, `GetShrineCooldown`, `IsShrineHealing`, `GetNearbyShrines` are available.
- **`GetBuybackCooldown()` is a ready-at time, not seconds left** (game 138, #420): it reads 0 before a hero's first buyback, then stays at one value until the next buyback: the `GameTime()` the buyback is ready (Necrophos bought back at t=3156 and read 3819 = 3156 + 480 s cooldown + 183 s `GameTime()` ahead of `DotaTime()`; three more heroes fit the same sum). Seconds left = max(0, value - `GameTime()`): `PurchaseRules.BuybackCooldownLeft` (`bots/lib/systems/purchase_rules.lua`); `[SHy-BUY] buyback-cd raw= game= left=` logs the reading.
- **A mode file replaces Valve's mode whole, even without `Think`.** Game 063 (#141): a `mode_item_generic.lua` that defined only `GetDesire` won the item mode 3.5-5.3s at a time on the river bounties and water runes, and nothing was picked up (`[SHy-ITEMMODE] result ... picked=no`); Valve's item `Think` did not run behind it. The file was removed.
- **The item think runs before the active mode's Think on a frame, and far more often. The first sentence of the next note has the order the wrong way round.** Read from the engine's own warnings, not documented by Valve: it prints `Script function '...' on bot ... took` for a call over 2 ms, and on a slow frame a bot's calls are printed in order. In the logs of 252 games `ItemUsageThink` comes before the mode's `Think` 88 times and after it 24 times (a log time is only exact to the second, so some pairs span two frames), and 4 to 0 when both are very slow. `ItemUsageThink` runs on every frame (30 a second), the mode's `Think` 5 to 6 times a second. So a walk ordered from `ItemUsageThink` on every frame wins (game 206), since the mode's order lasts one frame, and a single attack or cast from it can lose (game 064). The whole order: `docs/frame_tick_report_game244.html`, section 3.
- **The item think acts after the active mode's Think on a frame (inferred, not documented by Valve).** Code that moves a bot from `ItemUsageThink` overrides the mode's order of the same frame: game 206 (#371), Sniper's tower-deflect walk-out stood still for 12 s while push_tower_top logged `step=to-front` moves about 4000 north, and his distance from the tower never rose, so the mode's move did not win; the stall was the walk's own direct move into the trees. Game 064 (#165) is the counter-case: the last-hit overlay's attack from the item think was still replaced by the mode's next orders before the swing landed, so code that needs a few frames holds the mode Thinks (`OhaCastGuard` in `bots/lib/systems/global_overrides.lua`). A Valve-run mode Think (Valve's attack mode for heroes without our attack override, evasive maneuvers, item, roam) cannot be held from Lua.
- **Inside an allied hero, Life Stealer's only callback is `ItemPurchaseThink`, and a cast ordered from there is not carried out** (#14). Game 249: he sat inside Slardar from 12:53 to 19:18, and `[SHy-PERFSUM]` at t=1112 counted 9000 calls of his in 300 s, every one of them `ItemPurchaseThink`: no item, ability, mode or minion think ran. The test game on build 71cae08 ordered Consume from there: `Action_UseAbility`, `ActionPush_UseAbility` and `ActionQueue_UseAbility` on his own handle, and `Action_UseAbility` on his handle from the host's think. Consume read castable and not hidden, and the order showed in his action list (`GetCurrentActionType()` 6, `NumQueuedActions()` 1 to 3), but nothing was cast in 596 seconds with a repeat every 10 seconds. He came out when the host died, like in the four stays before it (2.2 to 13.5 minutes). So bots use Infest on creeps only.
- **Inside a creep his orders do nothing either: he can't steer it and can't come out** (#14). The spells: Infest is `life_stealer_infest`, the way out is `life_stealer_consume` (hidden until he is inside; immediate, no target). Taking over the creep has no spell on his list; the game file still holds a hidden `life_stealer_control` without a tooltip. Game 254 had two more stays: 44.5 s in one of his own siege creeps at full HP (it died), and the last 77 s of the game in an enemy's melee creep that nobody attacked (193 thinks, 60 Consume orders). At Infest level 3 the host loses no health (`creep_max_hp_drain_pct_per_second` 1.5 / 0.75 / 0), so there is no upper limit to a stay. `bots/lib/systems/infest_probe.lua` prints what the engine shows during a stay, a bot's or a human's (`infest-probe`, `infest-walk`, `infest-cast`), and a bot's creep tries other ways to give the walk order (`infest-try way= gained=`). Game 252, two stays: a Radiant melee creep for 22.8 s (he was Dire) and one of his own flagbearers for 33.3 s. `MinionThink` does run for the creep, about every 0.3 s (72 and 106 thinks), and the creep has a castable `life_stealer_consume` of its own, although the game file lists the spell only on the hero. But the first creep was told to walk to our fountain and ended 306 farther from it, and 47 Consume orders, the creep's own and his by turns, did not bring him out. An enemy's creep is on his team while he is inside, so the enemy heroes attack it: at t=1603 Phantom Lancer and Io were hitting it (943, then 812 HP), and he was out about a second later. An order still in his list is refused once he is out: `invalid order (60). Ability is hidden`, once at t=1604, and three times in game 251 for the three orders queued inside Earthshaker. So a stay ends when the creep dies, and he heals until then. Game 253: an enemy's creep died after 5 to 8 s (three stays), but one of his own flagbearers, entered at 14% HP with Infest at level 3, held him from t=2640 to the end of the game 186 s later. At level 3 the host loses no health by itself (`creep_max_hp_drain_pct_per_second` 1.5 / 0.75 / 0). So bots use one of their own creeps only at the lower levels.
- **One script state per team, shared by `hero_selection.lua` and that team's bots.** Each team runs its own copy (both print `[SHy-MATCH] start` and each prints `game` once), so module tables are per team. Within a team, `hero_selection.lua` and the bot scripts get the same `require`d modules: in game 068 Radiant slot 1 (Puck) played pos 2 and slot 4 (Alchemist) pos 1, values that only `hero_selection.lua` writes into `Role.RoleAssignment` (the default is 1..5 by slot). The `!pos` swaps (#210) rely on this. A chat callback can get the other team's all-chat lines too, so a command handler must check the sender's team. Unverified: whether the `hero_selection.lua` chat callback still fires after the horn, and what one `InstallChatCallback` does to an earlier one in the same state.
- **On a Dire team with a human, the `GetTeamPlayers` order is not the `GetTeamMember` slot order** (games 086 and 087, #222). The human had player ID 1 on Dire (bots 6-9). Our wrapped `GetTeamPlayers` (`bots/lib/systems/global_overrides.lua`) read `6,1,7,8,9`, the human second (`[SHy-MATCH] ... dire=zuus,marci,...`), while a `GetTeamMember(1..5)` loop listed the human first (`[SHy-DEFEND] tower-undefended ... bots=marci:...,zuus:...`). So `GetTeamMember(i)` is not the hero of `GetTeamPlayers(team)[i]` there: find a member by its own `IsBot()` / `GetPlayerID()`, as `human_orders.lua` does. Unverified: the engine's own `GetTeamPlayers` order before our wrapper reorders it, and whether code that keys `Role.RoleAssignment` or `!Xpos` by the `GetTeamPlayers` index pairs it with `GetTeamMember` anywhere.
- **A handle method called with one argument more than it takes does not read** (#111, test game on test/next 63eb5ea). The human objective probe called every method as `unit[method](unit, nil)` and found no human, while plain `member:IsBot()` reads in the same game did (`[SHy-GLYPH] ... humans=1`). Its fallback then called `IsPlayerBot(nil)`, and the console printed `IsPlayerBot parameter 1: expected integer but got void.` 10 times every 5 s (2 teams x 5 slots per probe refresh), so `IsBot()` and `GetPlayerID()` both failed with the extra `nil`. Pass a method only the arguments it takes. `IsPlayerBot(nil)` prints that warning instead of raising, and does not read false. The failure of the extra argument is inferred from the warning rate; `[SHy-HUMAN] objective-probe-scan ... extraArg=` reads it directly in the next game with that build.
- **Tested in 7.42 games (063-064):**
  - `Action_ClearActions(true)` stops an attack wind-up: 70 of 70 stops held (`[SHy-LH] cancel-result stopped=yes method=clear`, #157).
  - The time left on an enemy hero's `modifier_teleporting` counts down with the clock (`[SHy-ALCHEMIST] tp-left ... real=yes`, 4 of 4, #122/#166), so it is the real remaining TP time.
  - **No `GetCurrentXP` on the bot handle**: the unit methods have only `GetXPNeededToLevel` (and `GetLevel`), so a hero's XP gain has to be read from the drop in XP still needed plus a level change (game 069: the shrine stand read `xp=+0` every time, #32). The Shrine of Wisdom's `ability_xp_fountain` reads `GetCurrentCharges()` -1 and `GetCooldownTimeRemaining()` -1 (`[SHy-WISDOM] covered ... charges=-1 cd=-1`, game 069), so whether the shrine is ready can't be read.
  - `Action_PickUpRune` on a river rune spot: a water rune (type 7) was taken (`river-pickup-try worked=yes type=7`, 1 sample); the river bounty (type 5) was not, 0 of 4 (games 063-064). Valve's own item mode takes both (#149).
  - Games 075-085 (#32): at the top river spot (`RUNE_POWERUP_1`, id 0) the order took a water rune every time it was judged (worked=yes 9, unsure 2, no 0). It never took anything at the bottom spot (`RUNE_POWERUP_2`, id 1: worked=no 14 of 14, water runes and bounties), and never a river bounty or a type -1 rune at the top spot (no 12, one unsure). The maintainer's pings put the bottom rune 40-90 from `GetRuneSpawnLocation(RUNE_POWERUP_2)` (game 081), so the spot is right; why id 1 fails is unknown. While a failing order runs, the bot sometimes walks 167-287 off the spot (5 of 16 failed orders in games 081-085). Valve's item mode took the rune 0.2-0.4s after the bot let go on the spot (10 of 11).
  - `GetIncomingTrackingProjectiles()` on an enemy hero lists the projectiles our team has flying at it (caster on our team; `[SHy-ALCHEMIST] no-brew why=finish-hit ... proj=245`, game 065 t=3155: Alchemist's allies' shots at Clinkz, #122).
  - **An enemy hero's cooldowns do not read.** `GetCooldownTimeRemaining()` on an enemy hero's ability returned 0 for a whole 68-minute game (game 067, Nyx Assassin, Clinkz, Dark Willow, Death Prophet and Undying on the other team): no `[SHy-ALCHEMIST] enemy-spell-cd` line, which prints any listed spell read above 0, and Nyx's Vendetta read ready 4s and 6s after it was cast (cooldown 80/70/60, datafeed hero 88). Enemy items read nothing either (game 068: no `enemy-spell-cd ... item=true` line in 60 minutes; Dark Willow's slots read 3s after her Eul's showed nothing), and `GetCooldown()` on an enemy ability or item handle gives no value (0 `cdSrc=api` in 235 `[SHy-ENEMYCD] seen` lines; the engine refuses the call, see "Calls the engine refuses"). Not settled: whether `GetItemInSlot` on an enemy returns nothing or the item's cooldown reads 0. `GetLevel()` and `GetMana()` on the same handles do read (learned levels, and Dark Willow at 3% mana was let through), except that the ability handle passed to the cast callback often reads level -1. Workaround: `bots/lib/systems/enemy_spell_tracker.lua` notes when the team sees a spell used (the cast callback, or its modifier on a visible hero) and applies the game-data cooldown from then (#122).
  - **`InstallCastCallback(-1, fn)` reports enemy casts** (game 068, `[SHy-ENEMYCD] cast-callback ... team=enemy`): spells and items (t=5 Nyx Assassin `item_ward_sentry`, t=28 `wisp_spirits`, t=32 `dark_willow_bramble_maze`), allied casts too, and casts out of our vision (Clinkz's Skeleton Walk at the Dire fountain). `fn` gets one table with the keys `ability` (handle), `channel_start`, `location`, `player_id`, `unit`. It misses some casts: no call for Dark Willow's Shadow Realm at 918 and 1743, Nyx's Vendetta at 1749, and several Skeleton Walks (918, 1544, 1827, 2006, 2136, 2183, 2476) (#122).
  - **`GetIncomingTrackingProjectiles()` leaks Lua memory** ([ValveSoftware/Dota2-Gameplay#38539](https://github.com/ValveSoftware/Dota2-Gameplay/issues/38539), another user's report of 2026-12-22; **reproduced by us on version 7052**, four headless games of 2026-12-31, #543): each projectile entry the call returns stays in the team's Lua memory, about 320 bytes, and no collection frees it; a call that returns no projectile does not leak (94% of our calls). Test: a test-only override answered one team with an empty list and counted the other team's calls, then the teams were swapped (`[SHy-LEAKTEST]`, test only). The counting team got about 27,000 projectiles returned in a 50-minute game, two thirds for creeps (the last-hit and deny rules) and about half in the first ten minutes; its highest heap reading rose from 43 to 60 MB and the collector's long step from 5.5 to 11 ms. The stubbed team stayed at 38 MB and about 4 ms. So ask for the projectiles of the one unit a rule is about, as rarely as the rule allows, and never for every unit in a list. The scripts ask the engine once per unit per frame (`bots/lib/systems/projectile_reads.lua` wraps the method; `[SHy-PROJ] counts` and `sites` say what is still returned and from which lines): do not change the list or its entries, every reader of the frame gets the same table. What it costs in a game: `docs/TICK_AND_PERFORMANCE.md`, "The Lua collector".
  - **A passive item's proc is listed in `GetIncomingTrackingProjectiles()` with the item's own `ability` handle** (headless game 294, #621): Invoker's Rattlecage (`item_rattlecage`, `DOTA_ABILITY_BEHAVIOR_PASSIVE` in items.txt) showed as `spell=item_rattlecage ... why=projectile kind=tracking`, `is_attack=false`, and `GetBehavior()` on that enemy item handle answered without an error (the unit-target finder calls it unprotected, and its Linken's lines printed). Whether the value carries the PASSIVE bit (2) and whether `IsPassive()` answers on an enemy item are not known yet: `[SHy-DODGE] dodge-skip why=passive-proc ... by=list|passive|behavior` shows which read caught it.
  - **Spirit Breaker's Charge of Darkness is listed in the charged hero's `GetIncomingTrackingProjectiles()`** (one sample, game 104 t=1295): Death Prophet's Eul's read it as a tracking projectile, `[SHy-DODGE] ... spell=spirit_breaker_charge_of_darkness dist=407 why=projectile kind=tracking tti=0.38 src=default`, with `is_attack=false` and the charge's `ability` handle (no speed field, so the time to impact was the default). Whether it is listed for the whole charge or only near its end is not known yet. In that sample the self-Eul's ended the charge: his `charge-land ... targetState=invulnerable`, `charge-end-read took=0.7 targetDist=192`, and no bash (`[SHy-DODGE] result ... hit=false`). The earlier read of a charge comes from Spirit Breaker's own `modifier_spirit_breaker_charge_of_darkness`, his velocity and the closing distance (`Fu.IncomingCharge`); the dodge items answer the projectile first, and one item per charge (#343).
  - `WasRecentlyDamagedByHero(ally, 1.0)` on an enemy hero handle never read true: 33 of 33 reads in game 069, 9 of them with 1-3 allied heroes attacking that hero (`[SHy-ALCHEMIST] concoction start ... byHit=0`, no `ally-hit-read error=`). Not usable to tell whether our heroes are damaging an enemy. The tracker samples the enemy's HP instead (`EnemySpells.HealthLossRate`); `InstallDamageCallback` is untested (#122).
  - `GetModifierRemainingDuration(GetModifierByName(name))` reads the time left of an enemy hero's own escape modifier, not only `modifier_teleporting`: Nyx Assassin's Vendetta read 47.3s left of the 50s buff (level 2, datafeed hero 88) 2.7s after she cast it (game 069 t=2754, `[SHy-ENEMYCD] ... via=modifier remaining=47.3 castAgo=2.7`; her own `vendetta-engage` line says t=2751; one sample, #122).
  - `GetModifierRemainingDuration` on `modifier_wisp_relocate_return` reads -2.0 for bot scripts (game 237): treat a negative value as unknown.
  - **Spirit Breaker's charge modifiers never read on the hero he charges.** `HasModifier("modifier_spirit_breaker_charge_of_darkness_target")` and `HasModifier("modifier_spirit_breaker_charge_of_darkness_vision")` (both in the 7.42 server modifier list) read false on Dark Willow every time she was the one charged: game 102 t=195 (sbDist=829) and game 103 t=472, 638 and 1440 (Spirit Breaker's own `charge ... target=dark_willow` lines), each `[SHy-DW] charge-probe ... target=no vision=no mine=-` (no modifier of hers names spirit_breaker or charge either). The charge itself does read on the charging Spirit Breaker (`modifier_spirit_breaker_charge_of_darkness` on the enemy hero). Workaround: read a visible charging Spirit Breaker's heading and closing speed toward her, within 2500 (`Fu.IncomingCharge`, `bots/lib/systems/incoming_charge_rules.lua`, #343). Whether an untargetable hero (Dark Willow's Shadow Realm) drops a charge that is already running is unverified; the maintainer reported (2026-12-01) that it still reaches her, so her realm is not cast against a charge (`[SHy-DW] realm-skip why=charge-not-dodged`). Charges ordered at her while the realm was already on never started (game 103 t=274, 632, 635, `charge-land started=0`; #136).
  - A hero that vanishes from sight while its last spot is still in our vision is not a sign it used an invisibility spell: 0 of 11 such vanishes in game 068 were new casts (two were the observer's own deaths), so the tracker no longer counts them (#122).
  - **The running mode is read at 1.1 times the desire it returned.** `GetActiveModeDesire()` of a push that returned 0.65 reads 0.71 (`[SHy-PUSH] push-yield ... desire=0.65`, then `[SHy-STUCK] mode=push_tower_mid/0.71`, game 254 t=1014 to 1018), and another mode at 0.70 did not take the bot. A desire that has to lose against another mode's `d` while its own mode runs must return less than `d / 1.1`.
  - **A Weaver's Swarm beetle (`npc_dota_weaver_swarm`) reads 4 health per attack it has left** (#602, game 273, `[SHy-ROAM] swarm ... hp=`): max health 12/16/20/24, that is 4 x the game file's `destroy_attacks` 3/4/4/5 (+1 with the talent), and one hero hit takes 4 (12 -> 8 -> 4). It is in `GetUnitList(UNIT_LIST_ENEMIES)`, and a latched beetle reads 33-140 from its host. Unverified: whether its bites read as hero damage for `WasRecentlyDamagedByAnyHero`.
  - **During Necrophos's Death Seeker (Aghanim's Shard) the caster is a projectile out of the world**, untargetable (maintainer, 2026-12-28: "the hero become a projectile and can not be targeted by enemy. it simply out of map"). `modifier_necrophos_death_seeker_ethereal` (and `modifier_death_seeker_out_of_world`) are strings in the 7.42 `server.dll`, but neither ever read on him through the API: 41 casts in two headless games, each sampled every think for 4 s from the cooldown starting (`HasModifier` and `GetModifierName` over `NumModifiers`). He read attack-immune only in the windows where his own Ghost Shroud was up. So there is no ethereal Necrophos to read after Death Seeker (#13, PR #547).
  - A mode file that defines only `GetDesire` still replaces that Valve mode entirely: Valve's `Think` does not run behind it (the item-mode trial, #141, game 063).
  - No hidden item or extra ability gives outpost capture or watcher use: every bot's slots 17-25 are empty and there is no `capture` / `lamp` / `watcher` ability beyond the normal slots (`[SHy-API] slots`, #172, game 064).
  - **`GetGlyphCooldown()` reads the charge refill once no charge is left** (7.42 Glyph: 2 charges, 6 minute replenish, 7s between uses). While the 7s between uses runs it reads that (`[SHy-GLYPH] glyph-result ... cd=5.0` 2s after every cast, also after the last charge). After that, with no charge left, it reads the time until a charge comes back: game 084 Dire `glyph-skip ... cd=342.0` at t=3070, 18s after its last charge went, = 6 minutes after its first cast at t=3052; Radiant `cd=128.0` at t=1174 = t=942 + 360. With a charge ready it reads 0, so it never says whether 1 or 2 are left. The bots keep their own count and correct it from this (`[SHy-GLYPH] charge-sync`, #12).
  - **No Scan** (maintainer question, 2026-12-22): the runtime dump (`[SHy-API]` globals and unit methods) has `ActionImmediate_Glyph` and `GetGlyphCooldown` but no scan or radar order or reader, so a bot can neither scan an area nor read a scan's result. Listed in the main post of discussion #50.
  - **An item that comes out of the backpack can't be used for 6s, and the API does not show it** (game 085, #116): Venomancer's Vital Toadstool reached a main slot at t=1374. Eat orders 1.4s later consumed nothing while the item read `cd=0.0 fully=true` (`[SHy-FORAGE] eat-result ok=no ... inMain=1.4 ... cd=0.0 fully=true`); the next try, 6.2s after the swap, ate it (`ok=yes ... inMain=6.2`). So `IsFullyCastable()` and `GetCooldownTimeRemaining()` read ready during the lock: a rule has to count the 6s itself.
  - `ActionImmediate_SwapItems` of a backpack item with an **occupied** main slot did nothing: 0 of 6 Forager mushroom swaps moved (game 085, `[SHy-FORAGE] swap-result ... ok=no`, with Clarity, Magic Wand and Smoke in the main slot), the same as the pull-check numbers in discussion #50. Into an **empty** main slot the mushroom was there 0.5s later 3 of 3 (`swap-result ... ok=yes`; unverified whether the order moved it or the engine refilled the empty slot from the backpack by itself, discussion #50): one while the bot was alive (t=1374, then eaten), two while it was dead; after one of those the mushroom was back in the backpack when the bot respawned (t=1465, Smoke in its main slot, no script swap logged).
  - Bot item swaps between the main inventory and the backpack don't take effect: every one of 60 checked swaps from a main slot into an empty backpack slot, and 156 of 157 from the backpack into a main slot, printed `[SHy-ITEM] swap-noop` (games 032-070, #15). To move an item, drop it and pick it up: a picked-up item goes into the first free main slot, else the backpack.
  - Valve's item mode bids 1.00 at Roshan drops: `[SHy-FLIP] ... item:1.00@<t>` at the drop second in games 036, 040, 051 and 070, against 0.90 for runes. It takes the Aegis for whichever bot is closest, unless one of our modes bids above 1.00 (desires above 1 are accepted: retreat's 1.10 shows as the active mode's desire). That such a mode wins against the item mode is unverified until a game shows it (#15, `[SHy-ROSH] aegis-taken match=`).
  - 7.42 `item_aegis`: `AllowedInBackpack 0`, so it needs a free main slot; with six full main slots the pick-up fails with the server line `Can't pick up item, no room in inventory` (order 68).
  - Unconfirmed: `IsAlive()` on an enemy hero handle may read false after it TPs out, turns invisible or leaves vision (seen 5 times in game 064's hunt trace).
  - **No swap order worked in any condition the probe tried; drop and pick up instead** (#218, #219). The pre-game probe (game 236, Io at the fountain, all six main slots full) gave 12 swap orders: a main item with a backpack item in both argument orders, and a main item into an empty backpack slot, each while the bot stood idle with no orders, while it got a move order every think, and in its normal modes. 11 printed `result=noop` and 1 `result=other` (a different item slid into the empty backpack slot), so nothing moved (`[SHy-SWAP] probe-summary cond=idle|busy|modes moved=0`, `probe-done moved=0 tries=12`). A backpack item into an empty main slot was not tried (no main slot was free), and the sell cases were skipped (the bot had left the shop). The maintainer's decision (2026-12-23): no swap orders, drop and pick up instead; open PR #119 removes the swap orders that `main` still gives.
    - **Drop and pick up moves an item** (games 306-318, builds with #119): the drop + pick-up rule in the swap bullet above holds both ways.
      - Backpack -> main: 14 `[SHy-ITEM] backpack-move` drops with a main slot free. 10 ended `backpack-move-result result=main` (slot 0-5), within 2 s of the drop. 3 ended `result=backpack`, each in the same second another item arrived in a main slot (`[SHy-COURIER] arrived smoke_of_deceit slot=1`, `claymore slot=5`, `ring_of_health slot=3`; the Claymore was a courier delivery, bought 11 s earlier). In two of them the mushroom had reached a main slot first (`[SHy-FORAGE] eat ... slot1` / `slot5`, `inMain=0.7` / `1.2`). Whether the arriving item pushed it back into the backpack is unverified. #119 waits while the courier carries items for the bot (`backpack-move-skip why=courier`). 1 ended `result=lost`: the mushroom was eaten from the main slot as it arrived (`eat-result ok=yes ... inMain=0.0`), so it was used, not lost. That this picked-up item could be used at once, against the 6s lock above, is one observation (unverified).
      - Main -> backpack: 31 of 32 items put down at the Roshan pit for the Aegis and picked back up came back into the backpack (`[SHy-ROSH] aegis-room ... pickedBack=yes slot=6|7|8`), since the main slots were full again by then. The other one (`slot=5`) found a main slot free.
  - **A move order turns a hero while it charges Hoodwink's Sharpshooter** (rooted and disarmed by `modifier_hoodwink_sharpshooter_windup`), so the bolt can be aimed during the charge without a vector order: games 064-065, `[SHy-HOODWINK] sharpshooter-release ... reaims=62 turned=124` (4.3s of charge) and `reaims=39 turned=80`, about 2 degrees per frame with a move order, which is the ability's `turn_rate` of 60 degrees a second (datafeed hero_id=123). 30 of the 31 releases that had a target were on the bolt line (#7, #125).
  - **`GetNearbyTrees` does not list a tree planted by Hoodwink's Acorn Shot**: 22 of 22 `[SHy-HOODWINK] planted-tree listed=false` in games 064-065, read one second after the acorn left, the nearest listed tree 276-1284 from the spot. A script that needs such a tree remembers it from the cast (`bots/lib/systems/planted_trees.lua`, #7). Not settled yet: whether Sprout's trees are listed (`[SHy-HOODWINK] sprout-trees listed=`); `ability_item_usage_generic.lua` assumes they are (8 trees around a sprouted bot).
  - The cast callback's `location` key holds the cast spot of Nature's Prophet's Sprout: game 082, a human Furion's casts read `location=` 400-760 from the caster (cast range 775 at level 3). Whether it is the target's spot for a unit-targeted bot cast is not confirmed yet (`[SHy-TREES] sprout kept= fromCaster=`, #7).
  - **The cast callback reports enemy casts made out of our sight, and the out-of-sight caster's handle gives no position** (#330, `[SHy-FOGCAST]` probe in `bots/lib/systems/fog_fight.lua`, one game, 878 lines of enemy-hero casts whose caster our team could not see):
    - The callback is not limited by vision. It reports no-target items with no visible effect (Phase Boots 292 lines, Power Treads 137) and Teleport destinations 8000-9000 from our nearest hero.
    - The caster handle (`unit`) is not null, and `GetLocation()` on it does not error (878 of 878 read). But the position is never usable: 0 of 878 gave a spot that was not nil or about 0,0.
    - `location` is the target spot. For a unit-target spell it is the target unit's spot, so for Assassinate, Urn or Blink Strike it is our own hero, 0 from it. A point spell gives its target point (Nimbus, Shrapnel, Hook, the TP destination). 255 of the 878 had a spot; 243 of those 255 were in our vision.
    - A no-target cast can carry a stale `location`: 3 of 459 no-target item casts had one. One example is a Power Treads toggle that reported the spot of a watcher lit 45 minutes earlier. A script should drop `location` for a cast whose behaviour has no point and no unit target. `fog_fight.lua` reads `GetBehavior()` for this; whether it reads on an out-of-sight enemy's ability handle is logged as `beh=` and not confirmed yet.
    - `GetHeroLastSeenInfo`'s age for such a caster is usually not near 0, even when the spot is in our vision (median about 10 s), because the caster stands far from the spot.
  - **`GetHeroLastSeenInfo`'s age can lag a hero in sight, and an invisible enemy can stay listed** (#330 item 113, games 272 and 276, `[SHy-FOGCAST] track-pick why=unseen` on one unit of the hero's name in `GetUnitList(UNIT_LIST_ENEMY_HEROES)` that passed `CanBeSeen()`, `IsIllusion()` and the max-HP read):
    - A visible hero with no invisibility read `time_since_seen` 0.1-0.4 s on such a unit (game 276: 13 lines on six heroes; game 272: 40 of 124 lines at 0.2 s or less). The lines print only when the age is over 0.1 s, at most every 10 s per hero, so how often it lags is not known. Some read much longer (Necrolyte 22.6 s two seconds before a bot targeted him), unexplained.
    - An invisible enemy is listed with `CanBeSeen()` true and its HP read while its age keeps growing: game 276, Invoker at 38 s inside his Ghost Walk (his own log shows the walk), and 22 of 49 lines on a human Weaver within 2 s of a bot's sentry or dust line on him (Shukuchi). Whether a reveal was on him at those moments is not known.
    - So `fog_fight.lua` samples a lone unit up to 0.5 s of age only when its invisible read is false and it stands near the last-seen spot. Whether `IsInvisible()` answers on an enemy handle is not confirmed yet (`invis=` on the track-pick lines).
  - **An enemy Bramble Maze is visible to the bot API** (#310, `[SHy-BRAMBLE] probe` lines, two games with an enemy Dark Willow): about a second after the cast, `GetUnitList(UNIT_LIST_THINKERS)` holds 6-9 units named `thinker` within 700 of the cast spot (the datafeed says 8 brambles, `placement_count`), and `GetAvoidanceZones()` lists 5-7 zones near it. The enemy lists (`UNIT_LIST_ENEMIES`, `UNIT_LIST_ENEMY_OTHER`) show no bramble unit, and no listed unit near the spot carries `modifier_dark_willow_bramble_maze`. Not checked: that each zone or thinker is one bramble, and whether a zone goes away when its bramble roots someone. Bots still walked onto grown brambles 3-10s after the cast, so whatever moved them did not keep out of these zones (which mode it was is not logged yet; unverified for Valve's retreat). The bots use the cast spot from the cast callback instead (`bots/lib/systems/maze_avoid.lua`).
- **`GetAssignedLane()` can name a lane the bot does not lane in** (#448). Io as position 5 lanes in the safelane (our
  laning mode sends positions 1 and 5 there), but `[SHy-TP] ... posLane=bot engineLane=mid` (`GetAssignedLane()` read at a
  TP) shows mid in most games from 195 to 318. It read bot in some games (255, 256, 260, 262-265 and others), and as Dire
  she read mid in games 266, 268 and 269. Elder Titan showed the same in games 191, 192 and 199; every other hero's
  engine lane matched its position lane. In games 306-318 every `[SHy-LANE] burst-back` of hers aimed `line` with
  `laneDist=5800-7150`, and her `lh-prep ... front=` read 7600 at the median against 400-700 for every other laner.
  Whether our `UpdateLaneAssignments()` table or the engine gives her mid is unverified: `[SHy-ROLE] lanes` (hero_selection.lua)
  prints the table handed to the engine so the next game can tell. Lane code reads the laning mode's own lane (`botLane`,
  `bot._coverLane`) and falls back to `GetAssignedLane()` only without one.
- **No respawn time for a dead enemy hero.** `GetRespawnTime()` is a unit method, and asking it on the enemy handle found in `GetUnitList(UNIT_LIST_ENEMY_HEROES)` (or finding no handle) never gave a value: in games 066 and 067 every enemy death (77 of 77) logged `[SHy-FIGHT] ... death <hero> respawn=30s known=false` (the 30s fallback). `IsHeroAlive(pid)` does flip back at the respawn. Own heroes' respawns ran 12-30s early and 70-125s late (`[SHy-DEATH] ... respawned=`). `bots/lib/systems/kill_window.lua` (#12) now learns the respawn time per level from our own deaths (`GetRespawnTime()` on our dead hero, else the observed time) and uses it for an enemy of that level (`GetHeroLevel(pid)`, which does answer for an enemy player ID: in a sparring game every `[SHy-CS] enemy-levels` value matched the level read on the visible hero, 14 lines, no miss). A game shows it: `[SHy-FIGHT] ... own-respawn <hero> lvl= api= observed=` (is the API value the full timer?) and `death ... src=learned(...)`.
- **The bot VM accepts the Lua collector's settings, per team** (#543, headless all-bot games on 2027-01-02, `[SHy-GC]` of the test switch in closed PR #700). `collectgarbage("setpause", n)` and `collectgarbage("setstepmul", n)` work and return the value before; the engine's own values are 200 and 200 (Lua's defaults). A value set stays for the whole game (no window line of 21 games read another). Each team has its own collector: Radiant at 210 / 190 left Dire reading 200 / 200 in the same game. No tested setting made the ticks more even (`docs/TICK_AND_PERFORMANCE.md`, "The Lua collector's settings").
- **The bot VM lets a script stop and step the Lua collector** (#543, three headless all-bot games on the night of 2027-01-02, `[SHy-GCRUN]` of the test switch in draft PR #710). `collectgarbage("stop")` and `collectgarbage("restart")` return 0, `collectgarbage("step", n)` returns false until the step ends a cycle, `collectgarbage("collect")` runs a full cycle, and `_VERSION` is "Lua 5.1" with no `jit` table to read. `stop` holds: in 72 stops of 5 to 20 s the memory never dropped and grew by 2.6 to 3.0 MB a game second per team. A `step` switches the collector's own pacing back on, so a script that paces it must call `stop` again after every step. `step(0)` is the smallest step (a cycle is 6,600 to 8,400 of them); one step, the end of marking, cannot be cut and grows with the memory in use when the cycle starts (3 ms on average under 20 MB, 13 ms at 50 to 60 MB); a `step(n)` has no upper bound in time (21 to 26 ms at worst for n of 64 to 256). A full collection in one call is 25 to 91 ms. Nothing of this ships: what the parts cost is in `docs/TICK_AND_PERFORMANCE.md`, "The script running the collector".
- **What an engine call allocates in Lua memory** (#543, the same games, 200 calls each with the collector stopped): a unit or hero list about 64 bytes plus 12 a unit (`GetUnitList` of 62 allies 774 bytes, `GetNearbyHeroes` 71 to 103, `GetTeamPlayers` 136), a position 60 (`GetLocation`, `GetLaneFrontLocation`, `Vector()`), `GetHeroLastSeenInfo` 216. `GetUnitToUnitDistance` read 156, but that is our override in `bots/lib/systems/global_overrides.lua` (a new function and a position read per call to guard a bad target), not the engine. `DotaTime`, `GetHealth`, `GetUnitName`, `GetActiveMode`, `HasModifier`, `GetAttackTarget`, `GetAbilityInSlot`, `GetItemInSlot`, `GetTeamMember` and `GetTower` allocate nothing. Every call that returns a list or a position makes a new one, so a value several readers of one frame need is worth asking once.

## 7.42 check (2026-11-19)

Dump taken in the first 7.42 game (game 049, build 2026.11.19-ea05353), which prints every numeric UPPER_CASE global
since #110. Issue #109.

- **No function changes.** 167 global functions, 220 unit / bot methods and 50 ability methods: the same names as the
  pre-7.42 dump (game 048).
- **363 constants.** The fallback values in `bots/lib/dota/enums.lua` (`ENGINE_NAME or fallback`) differ from the
  engine in 73 places (desire steps, `GAME_STATE_*`, `HEROPICK_STATE_*`); they are never used, because the engine
  defines those names. Values marked * below are our own: `bots/lib/systems/global_overrides.lua` sets the
  `BOT_MODE_DESIRE_*` steps (0.7 scale) and `BOT_DESIRE_OVERRIDE` before the dump runs.
- **Names that do not exist** (they read as nil, so a comparison with them never matches): `BOT_ACTION_TYPE_ATTACK_MOVE`
  (the engine has `BOT_ACTION_TYPE_ATTACKMOVE`), `DOTA_GAMERULES_STATE_POST_GAME` (`GAME_STATE_POST_GAME`),
  `BOT_MODE_GANK`, `ITEM_TARGET_TYPE_NONE`. Fixed in #112.
- **Items.** `GetItemCost` and `GetItemComponents` know the 7.42 items (Bloodslinger, Caduceus, Ristul's Devotion,
  Berserker's Sabatons, Skypiercer, Starforge, Greater Horn of Battle) and the changed recipes. The removed Helm of
  the Overlord and Khanda (`item_angels_demise`) still answer with a cost; the game files mark them obsolete and not
  purchasable. Neutral items, Aegis and the observer ward have no cost (0).
- **Abilities.** `[SHy-API] abilities <hero>` lists each bot's slots 0-35 as the engine has them, (t) talent,
  (h) hidden. Souvenirs and similar granted abilities (Ringmaster's Weighted Pie, Crystal Ball) are not in the slots
  at the start of the game.
- **No map abilities on heroes (#53, #111).** Before 7.42 every hero carried `ability_capture`,
  `abyssal_underlord_portal_warp`, `twin_gate_portal_warp` and `ability_lamp_use` (hidden, slots 23-26 in the
  engine's own ability list printed when Rubick steals a spell, game 043). Since 7.42 none of them is in the
  `[SHy-API] abilities` dump (games 049-062, slots 0-35), and `GetAbilityByName("ability_capture")` /
  `("ability_lamp_use")` return nil. The game files still define all four. So a script can't capture outposts,
  light watchers, or use Twin Gates or Underlord's Fiend's Gate with an ability.
  **Watchers work through Valve's own watcher mode (#370, game 118).** With no `mode_watcher_generic.lua`, Valve's
  mode walks a bot to a watcher and channels `ability_lamp_use` itself: 20 channels in one game, each followed by the
  watcher's vision. **The lamp comes with the first use and stays (#111).** `GetAbilityByName("ability_lamp_use")`
  reads nil on every bot at the horn (`[SHy-WATCHER] state lamp=nil`) and at a bot's first visit (game 118: nil on
  `native-enter` 600-900 away, a castable handle during the channel ~200 away). After that the bot keeps it: in
  games 306-314 all 68 bots read `lamp=nil` on their first `native-enter` and `lamp=ok/castable=true` on every
  later one, including 99 visits after a death of that bot and 4 that started in the fountain, 11000+ away. 34 of 37
  `native-cast` / `native-channel` lines near a watcher outside mode 28 read ok. The exceptions are Meepo's
  clones: each clone is its own unit and reads nil until it has lit a watcher itself. A human hero is the same: `[SHy-HUMAN] objective ... lamp=nil` until the first
  lamp cast and `lamp=hidden` after it (game 215: nil up to t=4013, cast at t=4154, hidden from t=4179; game 314:
  first cast at t=305, hidden on every later read, at outposts too), and its `ability_capture` reads nil before its
  first capture and hidden after it (games 215 and 314). So the engine adds the ability at the first use (an
  interaction order, which only Valve's mode gives for a bot) and keeps it; a replacement mode never sees it before
  that. `[SHy-WATCHER] state lamp= was=` logs every change (read every 10s per bot), so a lost lamp would show. **Valve's outpost mode does not get `ability_capture` (#111, two trial games with
  `Customize.Outpost_Native_Trial = true`).** It walked bots to the outposts (game 130: 163 visits, closest ~120),
  but `GetAbilityByName("ability_capture")` was nil on every visit (`[SHy-OUTPOST] native-exit ... capture=nil
  captureMax=nil`), the only `native-channel` lines were TP scrolls, and the end-of-match count was 0 outposts. So,
  unlike the watcher's lamp, the capture ability never appears, and replacing the mode loses nothing.
  Game files: `ability_capture` is a channelled unit-target ability, cast range 300, `base_capture_time` 6.0.
  Confirmed for Twin Gates: the #226
  interaction probe walked a bot of each team to a gate (within ~140) and ordered `Action_MoveToUnit`,
  `Action_AttackUnit` and `Action_UseShrine` on it; no order started a channel and the warp ability never came
  (`[SHy-PROBE] interact kind=gate step=summary result=no why=never-came ... channel=false`, 4 tries in games
  076-077). So the trip
  planner never routes through a gate, and the same order probe planned in #53 was dropped. `[SHy-TRAVEL]
  warp-abilities` checks the two warp names once per bot; if Valve gives heroes the ability back, the gate route in
  `bots/lib/systems/objective_travel.lua` turns on by itself.

### Constants by group (game-mode, hero-pick and animation activity constants left out)

- **ABILITY_BEHAVIOR**: `ABILITY_BEHAVIOR_AOE`=32, `ABILITY_BEHAVIOR_ATTACK`=131072, `ABILITY_BEHAVIOR_AURA`=65536, `ABILITY_BEHAVIOR_AUTOCAST`=4096, `ABILITY_BEHAVIOR_CHANNELLED`=128, `ABILITY_BEHAVIOR_DIRECTIONAL`=1024, `ABILITY_BEHAVIOR_DONT_ALERT_TARGET`=16777216, `ABILITY_BEHAVIOR_DONT_CANCEL_CHANNEL`=536870912, `ABILITY_BEHAVIOR_DONT_CANCEL_MOVEMENT`=8388608, `ABILITY_BEHAVIOR_DONT_RESUME_ATTACK`=33554432, `ABILITY_BEHAVIOR_DONT_RESUME_MOVEMENT`=262144, `ABILITY_BEHAVIOR_HIDDEN`=1, `ABILITY_BEHAVIOR_IGNORE_BACKSWING`=134217728, `ABILITY_BEHAVIOR_IGNORE_CHANNEL`=4194304, `ABILITY_BEHAVIOR_IGNORE_PSEUDO_QUEUE`=2097152, `ABILITY_BEHAVIOR_IMMEDIATE`=2048, `ABILITY_BEHAVIOR_ITEM`=256, `ABILITY_BEHAVIOR_LAST_RESORT_POINT`=-2147483648, `ABILITY_BEHAVIOR_NONE`=0, `ABILITY_BEHAVIOR_NORMAL_WHEN_STOLEN`=67108864, `ABILITY_BEHAVIOR_NOT_LEARNABLE`=64, `ABILITY_BEHAVIOR_NO_TARGET`=4, `ABILITY_BEHAVIOR_OPTIONAL_NO_TARGET`=32768, `ABILITY_BEHAVIOR_OPTIONAL_POINT`=16384, `ABILITY_BEHAVIOR_OPTIONAL_UNIT_TARGET`=8192, `ABILITY_BEHAVIOR_PASSIVE`=2, `ABILITY_BEHAVIOR_POINT`=16, `ABILITY_BEHAVIOR_ROOT_DISABLES`=524288, `ABILITY_BEHAVIOR_RUNE_TARGET`=268435456, `ABILITY_BEHAVIOR_TOGGLE`=512, `ABILITY_BEHAVIOR_UNIT_TARGET`=8, `ABILITY_BEHAVIOR_UNRESTRICTED`=1048576, `ABILITY_BEHAVIOR_VECTOR_TARGETING`=1073741824
- **ABILITY_TARGET_FLAG**: `ABILITY_TARGET_FLAG_CHECK_DISABLE_HELP`=65536, `ABILITY_TARGET_FLAG_DEAD`=8, `ABILITY_TARGET_FLAG_FOW_VISIBLE`=128, `ABILITY_TARGET_FLAG_INVULNERABLE`=64, `ABILITY_TARGET_FLAG_MAGIC_IMMUNE_ENEMIES`=16, `ABILITY_TARGET_FLAG_MANA_ONLY`=32768, `ABILITY_TARGET_FLAG_MELEE_ONLY`=4, `ABILITY_TARGET_FLAG_NONE`=0, `ABILITY_TARGET_FLAG_NOT_ANCIENTS`=512, `ABILITY_TARGET_FLAG_NOT_ATTACK_IMMUNE`=16384, `ABILITY_TARGET_FLAG_NOT_CREEP_HERO`=131072, `ABILITY_TARGET_FLAG_NOT_DOMINATED`=2048, `ABILITY_TARGET_FLAG_NOT_ILLUSIONS`=8192, `ABILITY_TARGET_FLAG_NOT_MAGIC_IMMUNE_ALLIES`=32, `ABILITY_TARGET_FLAG_NOT_NIGHTMARED`=524288, `ABILITY_TARGET_FLAG_NOT_SUMMONED`=4096, `ABILITY_TARGET_FLAG_NO_INVIS`=256, `ABILITY_TARGET_FLAG_OUT_OF_WORLD`=262144, `ABILITY_TARGET_FLAG_PLAYER_CONTROLLED`=1024, `ABILITY_TARGET_FLAG_PREFER_ENEMIES`=1048576, `ABILITY_TARGET_FLAG_RANGED_ONLY`=2
- **ABILITY_TARGET_TEAM**: `ABILITY_TARGET_TEAM_BOTH`=3, `ABILITY_TARGET_TEAM_ENEMY`=2, `ABILITY_TARGET_TEAM_FRIENDLY`=1, `ABILITY_TARGET_TEAM_NONE`=0
- **ABILITY_TARGET_TYPE**: `ABILITY_TARGET_TYPE_ALL`=55, `ABILITY_TARGET_TYPE_BASIC`=18, `ABILITY_TARGET_TYPE_BUILDING`=4, `ABILITY_TARGET_TYPE_COURIER`=16, `ABILITY_TARGET_TYPE_CREEP`=2, `ABILITY_TARGET_TYPE_HERO`=1, `ABILITY_TARGET_TYPE_NONE`=0, `ABILITY_TARGET_TYPE_OTHER`=32, `ABILITY_TARGET_TYPE_TREE`=64
- **ATTRIBUTE**: `ATTRIBUTE_AGILITY`=1, `ATTRIBUTE_INTELLECT`=2, `ATTRIBUTE_INVALID`=-1, `ATTRIBUTE_STRENGTH`=0
- **BARRACKS**: `BARRACKS_BOT_MELEE`=4, `BARRACKS_BOT_RANGED`=5, `BARRACKS_MID_MELEE`=2, `BARRACKS_MID_RANGED`=3, `BARRACKS_TOP_MELEE`=0, `BARRACKS_TOP_RANGED`=1
- **BOT_ACTION_DESIRE**: `BOT_ACTION_DESIRE_ABSOLUTE`=1, `BOT_ACTION_DESIRE_HIGH`=0.75, `BOT_ACTION_DESIRE_LOW`=0.25, `BOT_ACTION_DESIRE_MODERATE`=0.5, `BOT_ACTION_DESIRE_NONE`=0, `BOT_ACTION_DESIRE_VERYHIGH`=0.9, `BOT_ACTION_DESIRE_VERYLOW`=0.1
- **BOT_ACTION_TYPE**: `BOT_ACTION_TYPE_ATTACK`=4, `BOT_ACTION_TYPE_ATTACKMOVE`=5, `BOT_ACTION_TYPE_DELAY`=11, `BOT_ACTION_TYPE_DROP_ITEM`=9, `BOT_ACTION_TYPE_IDLE`=1, `BOT_ACTION_TYPE_MOVE_TO`=2, `BOT_ACTION_TYPE_MOVE_TO_DIRECTLY`=3, `BOT_ACTION_TYPE_NONE`=0, `BOT_ACTION_TYPE_PICK_UP_ITEM`=8, `BOT_ACTION_TYPE_PICK_UP_RUNE`=7, `BOT_ACTION_TYPE_SHRINE`=10, `BOT_ACTION_TYPE_USE_ABILITY`=6
- **BOT_MODE**: `BOT_MODE_ASSEMBLE`=14, `BOT_MODE_ASSEMBLE_WITH_HUMANS`=15, `BOT_MODE_ATTACK`=2, `BOT_MODE_DEFEND_ALLY`=18, `BOT_MODE_DEFEND_TOWER_BOT`=13, `BOT_MODE_DEFEND_TOWER_MID`=12, `BOT_MODE_DEFEND_TOWER_TOP`=11, `BOT_MODE_EVASIVE_MANEUVERS`=19, `BOT_MODE_FARM`=17, `BOT_MODE_ITEM`=21, `BOT_MODE_LANING`=1, `BOT_MODE_LOTUS_POOL`=30, `BOT_MODE_NONE`=0, `BOT_MODE_OUTPOST`=26, `BOT_MODE_PUSH_TOWER_BOT`=10, `BOT_MODE_PUSH_TOWER_MID`=9, `BOT_MODE_PUSH_TOWER_TOP`=8, `BOT_MODE_RETREAT`=4, `BOT_MODE_ROAM`=3, `BOT_MODE_ROSHAN`=20, `BOT_MODE_RUNE`=7, `BOT_MODE_SECRET_SHOP`=5, `BOT_MODE_SIDE_SHOP`=6, `BOT_MODE_TEAM_ROAM`=16, `BOT_MODE_WARD`=22, `BOT_MODE_WATCHER`=28, `BOT_MODE_WISDOM_SHRINE`=29
- **BOT_MODE_DESIRE**: `BOT_MODE_DESIRE_ABSOLUTE`=0.7*, `BOT_MODE_DESIRE_HIGH`=0.525*, `BOT_MODE_DESIRE_LOW`=0.175*, `BOT_MODE_DESIRE_MODERATE`=0.35*, `BOT_MODE_DESIRE_NONE`=0*, `BOT_MODE_DESIRE_VERYHIGH`=0.6*, `BOT_MODE_DESIRE_VERYLOW`=0.05*
- **COURIER_ACTION**: `COURIER_ACTION_BURST`=5, `COURIER_ACTION_ENEMY_SECRET_SHOP`=7, `COURIER_ACTION_RETURN`=0, `COURIER_ACTION_RETURN_STASH_ITEMS`=2, `COURIER_ACTION_SECRET_SHOP`=1, `COURIER_ACTION_SIDE_SHOP2`=9, `COURIER_ACTION_SIDE_SHOP`=8, `COURIER_ACTION_TAKE_AND_TRANSFER_ITEMS`=6, `COURIER_ACTION_TAKE_STASH_ITEMS`=3, `COURIER_ACTION_TRANSFER_ITEMS`=4
- **COURIER_STATE**: `COURIER_STATE_AT_BASE`=1, `COURIER_STATE_AT_SECRET_SHOP`=7, `COURIER_STATE_DEAD`=5, `COURIER_STATE_DELIVERING_ITEMS`=3, `COURIER_STATE_GOING_TO_SECRET_SHOP`=6, `COURIER_STATE_IDLE`=0, `COURIER_STATE_MOVING`=2, `COURIER_STATE_RETURNING_TO_BASE`=4
- **DAMAGE_TYPE**: `DAMAGE_TYPE_ALL`=7, `DAMAGE_TYPE_MAGICAL`=2, `DAMAGE_TYPE_PHYSICAL`=1, `DAMAGE_TYPE_PURE`=4
- **DIFFICULTY**: `DIFFICULTY_EASY`=1, `DIFFICULTY_HARD`=3, `DIFFICULTY_INVALID`=5, `DIFFICULTY_MEDIUM`=2, `DIFFICULTY_NPX`=9, `DIFFICULTY_PASSIVE`=0, `DIFFICULTY_UNFAIR`=4
- **GAME_STATE**: `GAME_STATE_CUSTOM_GAME_SETUP`=9, `GAME_STATE_DISCONNECT`=7, `GAME_STATE_GAME_IN_PROGRESS`=5, `GAME_STATE_HERO_SELECTION`=2, `GAME_STATE_INIT`=0, `GAME_STATE_LAST`=13, `GAME_STATE_PLAYER_DRAFT`=12, `GAME_STATE_POST_GAME`=6, `GAME_STATE_PRE_GAME`=4, `GAME_STATE_STRATEGY_TIME`=3, `GAME_STATE_TEAM_SHOWCASE`=8, `GAME_STATE_WAIT_FOR_MAP_TO_LOAD`=10, `GAME_STATE_WAIT_FOR_PLAYERS_TO_LOAD`=1
- **ITEM_SLOT_TYPE**: `ITEM_SLOT_TYPE_BACKPACK`=1, `ITEM_SLOT_TYPE_INVALID`=-1, `ITEM_SLOT_TYPE_MAIN`=0, `ITEM_SLOT_TYPE_STASH`=2
- **LANE**: `LANE_BOT`=3, `LANE_MID`=2, `LANE_NONE`=0, `LANE_TOP`=1
- **PURCHASE_ITEM**: `PURCHASE_ITEM_DISALLOWED_ITEM`=78, `PURCHASE_ITEM_INSUFFICIENT_GOLD`=63, `PURCHASE_ITEM_INVALID_ITEM_NAME`=33, `PURCHASE_ITEM_NOT_AT_HOME_SHOP`=67, `PURCHASE_ITEM_NOT_AT_SECRET_SHOP`=62, `PURCHASE_ITEM_NOT_AT_SIDE_SHOP`=66, `PURCHASE_ITEM_OUT_OF_STOCK`=82, `PURCHASE_ITEM_SUCCESS`=-1
- **RUNE**: `RUNE_ARCANE`=6, `RUNE_BOUNTY`=5, `RUNE_BOUNTY_1`=2, `RUNE_BOUNTY_2`=3, `RUNE_BOUNTY_3`=4, `RUNE_BOUNTY_4`=5, `RUNE_DOUBLEDAMAGE`=0, `RUNE_HASTE`=1, `RUNE_ILLUSION`=2, `RUNE_INVALID`=-1, `RUNE_INVISIBILITY`=3, `RUNE_POWERUP_1`=0, `RUNE_POWERUP_2`=1, `RUNE_REGENERATION`=4, `RUNE_SHIELD`=9, `RUNE_WATER`=7, `RUNE_XP`=8
- **RUNE_STATUS**: `RUNE_STATUS_AVAILABLE`=1, `RUNE_STATUS_MISSING`=2, `RUNE_STATUS_UNKNOWN`=0
- **SHOP**: `SHOP_HOME`=0, `SHOP_SECRET2`=5, `SHOP_SECRET`=2, `SHOP_SIDE2`=4, `SHOP_SIDE`=1
- **TEAM**: `TEAM_DIRE`=3, `TEAM_NEUTRAL`=4, `TEAM_NONE`=5, `TEAM_RADIANT`=2
- **TOWER**: `TOWER_BASE_1`=9, `TOWER_BASE_2`=10, `TOWER_BOT_1`=6, `TOWER_BOT_2`=7, `TOWER_BOT_3`=8, `TOWER_MID_1`=3, `TOWER_MID_2`=4, `TOWER_MID_3`=5, `TOWER_TOP_1`=0, `TOWER_TOP_2`=1, `TOWER_TOP_3`=2
- **UNIT_LIST**: `UNIT_LIST_ALL`=0, `UNIT_LIST_ALLIED_BUILDINGS`=5, `UNIT_LIST_ALLIED_CREEPS`=3, `UNIT_LIST_ALLIED_HEROES`=2, `UNIT_LIST_ALLIED_OTHER`=6, `UNIT_LIST_ALLIED_WARDS`=4, `UNIT_LIST_ALLIES`=1, `UNIT_LIST_ENEMIES`=7, `UNIT_LIST_ENEMY_BUILDINGS`=11, `UNIT_LIST_ENEMY_CREEPS`=9, `UNIT_LIST_ENEMY_HEROES`=8, `UNIT_LIST_ENEMY_OTHER`=12, `UNIT_LIST_ENEMY_WARDS`=10, `UNIT_LIST_NEUTRAL_CREEPS`=13, `UNIT_LIST_THINKERS`=14
- **other**: `BOT_DESIRE_OVERRIDE`=1*, `DOTA_ABILITY_BEHAVIOR_NOT_LEARNABLE`=64, `GLYPH_COOLDOWN`=360, `SHRINE_BASE_1`=0, `SHRINE_BASE_2`=1, `SHRINE_BASE_3`=2, `SHRINE_JUNGLE_1`=3, `SHRINE_JUNGLE_2`=4

## Chat and pings (#225)

- **Chat from inside the chat callback (seen once, game 078, #225).** `bot:ActionImmediate_Chat` called inside the function given to `InstallChatCallback` said nothing: `!debug` switched the mode at t=700 (`[SHy-CHAT] heard cmd=!debug`, then 25 decision lines), but its reply never reached the chat, and the game printed no `CLocalize::FindSafe` echo of it. A line said from the bot's own think does show up. Queue anything said in reply to chat and say it from a think (`AboutRules.Note` for `!about` in #217, `callbackChat` in `ability_item_usage_generic.lua`).
- **Human pings arrive spaced out (games 077-078, #225).** The times of the human's pings as `GetMostRecentPing` sees them came a median 1.5s apart, even when the human clicked fast (game 077: 51 gaps under 6s, the shortest 1.0s; game 078: 90th percentile 3.8s). Pings may be rate-limited or dropped by the game; this is not confirmed. `GetMostRecentPing` keeps only the last ping, so a reader that polls slower than that misses some.
- **`normal_ping` cannot tell an X-ping (danger ping) from a ping clicked on a unit (game 075, #225, #222).** A ping
  clicked on a building or a hero arrives with `normal_ping = false`, the same as the X-ping: `[SHy-PING] 6279 -2150 0
  normal=false` on the Dire bottom T1 (at ~6269,-2240), `6283 -4364 normal=false` on Winter Wyvern, and pings on our
  fountain building. Only the distance to the target tells them apart, so a script has to pick a radius. In our match
  logs up to game 251, 180 of the 250 non-normal pings within 1000 of a building landed within 250 of it, then only 4-9
  per 50 more up to 550. So `human_order_rules.lua` `Rules.Classify` reads a non-normal ping within
  `DIRECT_CLICK_RADIUS` (250) of a building, or of Roshan or the Tormentor while visible, as a click on it (push,
  defend, rosh, "go" for the Tormentor; `ANCIENT_CLICK_RADIUS`, 350, for an Ancient: clicks on it landed up to 272
  from its centre), one within 500 of an enemy hero as an order on him (focus, gank), and any other one as "danger, back
  off": beside the Roshan pit, the Tormentor, a building, a camp or an enemy wave too (a ping clicked on a creep reads as
  danger as well). For Roshan and the Tormentor the 250 is not measured yet; the `[SHy-PING] ... x-ping` line logs the
  distances. The scripts read `location`,
  `time` and `normal_ping` from `GetMostRecentPing`; whether the table has any field naming the pinged unit is not
  checked.
- **An alt-click on a unit the team cannot see is a plain ping (games 255-256).** Roshan in the pit, a neutral or the
  Tormentor with no vision of it: the client sends the alt-click as a normal ground ping (`normal_ping = true`), not as
  a ping on the unit, and our scripts read it as a normal one. The maintainer, game 256: "i alt ping directly at roshan
  just now and it become normal ping". With vision the same click arrives as `normal = false`. So a human who wants
  Roshan without vision of the pit X-pings (danger ping) beside it, or types `!rosh`.

## Names that come from our own scripts

The dump reads the live tables, so it also lists what OpenHyperAI defines or replaces. These are **not** engine API:

- Global functions defined by our scripts: `AttackUnits`, `ConsiderMove`, `GetAdjustedDesireValue`, `HandleIdleBotState`, `_HandleIdleBotStateInner`, `IsLanMode`, `LoadCustomize`, `OhaCastGuard`, `SafeAbility`, `SafeCall`, `ShouldSkipBotThink`, `UseAstralPull`, `UseCyclone`, `UseDispelMagic`, `UseHurlBoulder`, `UseWindWalk`, `VerifyLastSwap`.
- Engine globals that our scripts wrap (the engine has them; ours adds checks or logging): `GetScriptDirectory`, `GetTeamPlayers`, `GetUnitToLocationDistance`, `GetUnitToUnitDistance`, `RandomFloat`, `next`, `print`.
- Methods added to `CDOTA_Bot_Script` by `bots/lib/systems/global_overrides.lua`: `OriginalGetHealth`, `OriginalGetMaxHealth`, and `GetUnitToLocationDistance` as a method (the engine only has the global). It also wraps these engine methods: `ActionImmediate_SwapItems`, `ActionPush_UseAbility`, `Action_AttackUnit`, `Action_UseAbility`, `GetAbilityByName`, `GetAssignedLane`, `GetAttackRange`, `GetAttackTarget`, `GetCastRange`, `GetHealth`, `GetLocation`, `GetMagicResist`, `GetMana`, `GetMaxHealth`, `GetMaxMana`, `GetNearbyCreeps`, `GetNearbyHeroes`, `GetNearbyLaneCreeps`, `GetNearbyNeutralCreeps`, `GetNearbyTowers`, `GetTarget`, `GetUnitName`, `HasModifier`, `IsAttackImmune`, `IsChanneling`, `IsIllusion`, `IsInvulnerable`, `IsMagicImmune`, `IsUsingAbility`, `NumModifiers`, and `WasRecentlyDamagedByAnyHero` (through `bots/lib/systems/unit_read_guard.lua`, #627). `bots/lib/systems/order_restrict.lua` (installed last by
  `global_overrides.lua`) wraps every unit order, `Action_*`, `ActionPush_*` and `ActionQueue_*` except `*_Delay` and
  `Action_ClearActions`, to drop the orders of a unit Bex has swallowed (see "Calls the engine refuses").
- Three of those wrappers answer `nil` for any unit that is not a hero: `GetNearbyTowers`, `IsIllusion` and `WasRecentlyDamagedByAnyHero`. A summon, brewling or ward gets `nil`, not an empty table, so `pairs(unit:GetNearbyTowers(...))` stops the think with "bad argument #1 to 'pairs' (table expected, got nil)" (game 085: `primal_split.lua:357`, #13). Minion code guards the result (`or {}`) or scans `GetUnitList(UNIT_LIST_*_BUILDINGS)` by distance, as `minion_lib/utils.lua` `GetWeakestTower` does.

### Globals in the files the engine loads (#13)

A global function written at the top level of a file the engine loads itself (`ability_item_usage_generic.lua`,
`item_purchase_generic.lua`, `bot_generic.lua`, `hero_selection.lua`, `mode_*_generic.lua`) is **not** in the shared
`_G`. The globals dump runs inside `ability_item_usage_generic.lua` from its own `ItemUsageThink`, walks `pairs(_G)`,
and lists none of that file's own callbacks (`ItemUsageThink`, `AbilityUsageThink`, `BuybackUsageThink`), nor
`ItemPurchaseThink`, `MinionThink` or the `GetDesireHelper` that eight mode files define; it does list the globals
written by modules loaded with `require` (`ConsiderMove`, `SafeCall`, `VerifyLastSwap`). Same result in all 30 logs
with the dump up to game 062 (n=167). The files do not share one private table either: in game 062 the
`GetDesireHelper` of four different mode files each printed its own lines (`[SHy-TORMENTOR] ... stay` from
`mode_assemble_with_humans_generic.lua`, `[SHy-FARM] ... enemy-camp`, `[SHy-ROAM] ... last-hit-skip`,
`[SHy-WARD] ... objective-ward`); with one shared table, the last file loaded would have replaced the others. So the
engine runs each of those files with its own environment, and a top-level helper there needs no `local` to stay
apart. A global written by a `require`d module (`bots/lib/`, `bots/heroes/`) is shared by every bot and every file.

A hero file is loaded twice per bot: `bot_generic.lua` and `ability_item_usage_generic.lua` each `dofile`
`bots/heroes/hero_<name>.lua`, so its file locals are two separate copies. State that `MinionThink` (bot_generic)
and the ability use (`X.SkillsComplement`, `X.Consider*`) must both see belongs in a `require`d module, which is one
table per team's Lua state. Game 121 (#390): Templar Assassin's traps were recorded by `MinionThink` and never seen by
her trap casts (`[SHy-TA] trap-cast ... live=0 nearest=-1` while traps were up); the fix keeps them in
`bots/lib/systems/ta_trap_state.lua`.

## Counts

| Group | Functions |
|---|---|
| Unit / bot methods (CDOTA_Bot_Script) | 220 |
| Ability and item methods (CDOTABaseAbility_BotScript) | 50 |
| Global functions | 173 |
| CDOTA_TeamCommander | 1 |

## Unit / bot methods (CDOTA_Bot_Script)

### Action

`Action_AttackMove`, `Action_AttackUnit`, `Action_ClearActions`, `Action_Delay`, `Action_DropItem`, `Action_MoveDirectly`, `Action_MovePath`, `Action_MoveToLocation`, `Action_MoveToUnit`, `Action_PickUpItem`, `Action_PickUpRune`, `Action_UseAbility`, `Action_UseAbilityOnEntity`, `Action_UseAbilityOnLocation`, `Action_UseAbilityOnTree`, `Action_UseShrine`

### ActionImmediate

`ActionImmediate_Buyback`, `ActionImmediate_Chat`, `ActionImmediate_Courier`, `ActionImmediate_DisassembleItem`, `ActionImmediate_Glyph`, `ActionImmediate_LevelAbility`, `ActionImmediate_Ping`, `ActionImmediate_PurchaseItem`, `ActionImmediate_SellItem`, `ActionImmediate_SetItemCombineLock`, `ActionImmediate_SwapItems`

- `ActionImmediate_Ping(x, y, bNormal)`: both kinds show on the minimap for the team and a spectator (game 104 probe, -1:15). `true` is a normal ping with no chat; `false` is a danger ping and the game adds its own "caution" chat line naming the nearest building (e.g. "caution bottom tier 1 tower"). The stack ping uses `true`, the defend call `false`.

### ActionPush

`ActionPush_AttackMove`, `ActionPush_AttackUnit`, `ActionPush_Delay`, `ActionPush_DropItem`, `ActionPush_MoveDirectly`, `ActionPush_MovePath`, `ActionPush_MoveToLocation`, `ActionPush_MoveToUnit`, `ActionPush_PickUpItem`, `ActionPush_PickUpRune`, `ActionPush_UseAbility`, `ActionPush_UseAbilityOnEntity`, `ActionPush_UseAbilityOnLocation`, `ActionPush_UseAbilityOnTree`, `ActionPush_UseShrine`

### ActionQueue

`ActionQueue_AttackMove`, `ActionQueue_AttackUnit`, `ActionQueue_Delay`, `ActionQueue_DropItem`, `ActionQueue_MoveDirectly`, `ActionQueue_MovePath`, `ActionQueue_MoveToLocation`, `ActionQueue_MoveToUnit`, `ActionQueue_PickUpItem`, `ActionQueue_PickUpRune`, `ActionQueue_UseAbility`, `ActionQueue_UseAbilityOnEntity`, `ActionQueue_UseAbilityOnLocation`, `ActionQueue_UseAbilityOnTree`, `ActionQueue_UseShrine`

### Can

`CanBeSeen`

### Find

`FindAoELocation`, `FindItemSlot`

### Get

`GetAbilityByName`, `GetAbilityInSlot`, `GetAbilityPoints`, `GetAbilityTarget`, `GetAcquisitionRange`, `GetActiveMode`, `GetActiveModeDesire`, `GetActualIncomingDamage`, `GetAnimActivity`, `GetAnimCycle`, `GetArmor`, `GetAssignedLane`, `GetAttackDamage`, `GetAttackPoint`, `GetAttackProjectileSpeed`, `GetAttackRange`, `GetAttackSpeed`, `GetAttackTarget`, `GetAttributeValue`, `GetBaseDamage`, `GetBaseDamageVariance`, `GetBaseHealthRegen`, `GetBaseManaRegen`, `GetBaseMovementSpeed`, `GetBoundingRadius`, `GetBountyGoldMax`, `GetBountyGoldMin`, `GetBountyXP`, `GetBuybackCooldown`, `GetBuybackCost`, `GetCourierValue`, `GetCurrentActionType`, `GetCurrentActiveAbility`, `GetCurrentMovementSpeed`, `GetCurrentVisionRange`, `GetDayTimeVisionRange`, `GetDenies`, `GetDifficulty`, `GetEstimatedDamageToTarget`, `GetEvasion`, `GetExtrapolatedLocation`, `GetFacing`, `GetGold`, `GetGroundHeight`, `GetHealth`, `GetHealthRegen`, `GetHealthRegenPerStr`, `GetIncomingTrackingProjectiles`, `GetItemInSlot`, `GetItemSlotType`, `GetLastAttackTime`, `GetLastHits`, `GetLevel`, `GetLocation`, `GetMagicResist`, `GetMana`, `GetManaRegen`, `GetManaRegenPerInt`, `GetMaxHealth`, `GetMaxMana`, `GetModifierAuxiliaryUnits`, `GetModifierByName`, `GetModifierList`, `GetModifierName`, `GetModifierRemainingDuration`, `GetModifierStackCount`, `GetMostRecentPing`, `GetMovementDirectionStability`, `GetNearbyBarracks`, `GetNearbyCreeps`, `GetNearbyFillers`, `GetNearbyHeroes`, `GetNearbyLaneCreeps`, `GetNearbyNeutralCreeps`, `GetNearbyShrines`, `GetNearbyTowers`, `GetNearbyTrees`, `GetNetWorth`, `GetNextItemPurchaseValue`, `GetNightTimeVisionRange`, `GetOffensivePower`, `GetPlayerID`, `GetPrimaryAttribute`, `GetQueuedActionType`, `GetRawOffensivePower`, `GetRemainingLifespan`, `GetRespawnTime`, `GetSecondsPerAttack`, `GetSlowDuration`, `GetSpellAmp`, `GetStashValue`, `GetStunDuration`, `GetTalent`, `GetTarget`, `GetTeam`, `GetUnitName`, `GetUnitToLocationDistance`, `GetVelocity`, `GetXPNeededToLevel`

### Has

`HasBlink`, `HasBuyback`, `HasInvisibility`, `HasMinistunOnAttack`, `HasModifier`, `HasScepter`, `HasSilence`

### Is

`IsAlive`, `IsAncientCreep`, `IsAttackImmune`, `IsBlind`, `IsBlockDisabled`, `IsBot`, `IsBuilding`, `IsCastingAbility`, `IsChanneling`, `IsCourier`, `IsCreep`, `IsDisarmed`, `IsDominated`, `IsEvadeDisabled`, `IsFacingLocation`, `IsFort`, `IsHero`, `IsHexed`, `IsIllusion`, `IsInvisible`, `IsInvulnerable`, `IsMagicImmune`, `IsMinion`, `IsMuted`, `IsNightmared`, `IsNull`, `IsRooted`, `IsSilenced`, `IsSpeciallyDeniable`, `IsSpeciallyUndeniable`, `IsStunned`, `IsTower`, `IsUnableToMiss`, `IsUsingAbility`

### Other

`DistanceFromFountain`, `DistanceFromSecretShop`, `DistanceFromSideShop`, `NumModifiers`, `NumQueuedActions`, `OriginalGetHealth`, `OriginalGetMaxHealth`, `TimeSinceDamagedByAnyHero`, `TimeSinceDamagedByCreep`, `TimeSinceDamagedByHero`, `TimeSinceDamagedByPlayer`, `TimeSinceDamagedByTower`, `UsingItemBreaksInvisibility`

### Set

`SetNextItemPurchaseValue`, `SetTarget`

### Was

`WasRecentlyDamagedByAnyHero`, `WasRecentlyDamagedByCreep`, `WasRecentlyDamagedByHero`, `WasRecentlyDamagedByPlayer`, `WasRecentlyDamagedByTower`

## Ability and item methods (CDOTABaseAbility_BotScript)

### Can

`CanAbilityBeUpgraded`, `CanBeDisassembled`

### Get

`GetAOERadius`, `GetAbilityDamage`, `GetAutoCastState`, `GetBehavior`, `GetCastPoint`, `GetCastRange`, `GetCaster`, `GetChannelTime`, `GetChannelledManaCostPerSecond`, `GetCooldown`, `GetCooldownTimeRemaining`, `GetCurrentCharges`, `GetDamageType`, `GetDuration`, `GetEstimatedDamageToTarget`, `GetHeroLevelRequiredToUpgrade`, `GetInitialCharges`, `GetLevel`, `GetManaCost`, `GetMaxLevel`, `GetName`, `GetPowerTreadsStat`, `GetSecondaryCharges`, `GetSpecialValueFloat`, `GetSpecialValueInt`, `GetTargetFlags`, `GetTargetTeam`, `GetTargetType`, `GetToggleState`

### Is

`IsActivated`, `IsChanneling`, `IsCombineLocked`, `IsCooldownReady`, `IsFullyCastable`, `IsHidden`, `IsInAbilityPhase`, `IsItem`, `IsNull`, `IsOwnersManaEnough`, `IsPassive`, `IsStealable`, `IsStolen`, `IsTalent`, `IsToggle`, `IsTrained`, `IsUltimate`

### Other

`ProcsMagicStick`, `ToggleAutoCast`

## Bex & Bogg (client 7029, #406)

- **Shriek of Shuggoth is no engine channel.** It has `AbilityChannelTime 4.0` but no `DOTA_ABILITY_BEHAVIOR_CHANNELLED`,
  so `bot:IsChanneling()` stays false while it runs; Shriek Stop shows (`IsHidden()` false) and the Shriek's cooldown
  starts (`[SHy-BEX] shriek-probe channel=false stop=true cd=true`, 2026-12-12 games). Inside The Howling Mass the radial
  Shriek is cast and deals damage (`shriek-end why=mass coneDmg=311`).
- **The Shriek still behaves as a channel for orders, in The Howling Mass too**, although `IsChanneling()` is false
  (above). The game file gives it `AbilityChannelTime 4.0` and `AbilityCastAnimation ACT_DOTA_CHANNEL_ABILITY_3`
  (`npc_dota_hero_bex.txt`, client 7029), and the tooltip calls it CHANNELED. One game (2026-12-13) is consistent with
  a spell order cutting the Mass Shriek and the Mass's move orders not cutting it: of 17 Mass Shrieks, 10 ran 4.3-4.4 s
  while she rolled; the two that ended right after a spell order of ours ran 1.6 s (an Eldritch Grasp) and 0.6 s (a
  Cosmic Horrors the game then refused); one Grasp did not cut it (4.3 s, one of the 10). The other early ends had another cause: the
  Mass ending in the same second (2.0 s, 2.1 s), very likely a silence (0.8 s, Muerta's The Calling up) or her own
  Shriek Stop (`how=dying`, twice). The script now holds
  every spell order in the Mass while the Shriek runs unless she is in danger, and `shriek-end` prints `cutBy=` (our
  last order meanwhile), `disabled=` and `massOn=`, so the next games settle it. Track the Shriek with the script's own
  state (Shriek Stop visible, the cooldown), not `IsChanneling()`.
- **Move orders steer The Howling Mass** (`howling-mass-steer` distance to the target 1424, then 12;
  `howling-mass-end moved=1530`).
- **Spell orders during The Howling Mass are taken only sometimes** (game 128): Cosmic Horrors 3 of 8, Eldritch Grasp
  4 of 6 (`[SHy-BEX] mass-cast-refused` 7 lines, `howling-mass-end casts=`). The refusals came with a second order in
  the same second (Horrors then Shriek / Grasp, or Horrors then a steer move), so the script now holds each spell order
  in the Mass until its cooldown shows (at most cast point + 1.0 s). Whether a lone order is ever refused is not known yet.
  **Answer (games 126-143, 15 games with Bex):** lone orders are refused too, at about the same rate after the hold fix
  as before it. Over those games 166 Mass spell orders were taken (`howling-mass-end casts=`: Grasp 84, Horrors 82)
  and 52 refused (`mass-cast-refused`: Grasp 24, Horrors 27, Tendril 1), about 1 in 4. The refusals follow no
  target, range or mode: Grasp on enemy heroes, creeps, towers and on herself, Horrors with no unit target, all with
  the active mode unchanged (`mode=26 modeNow=26` on most lines) and the anchor still in cast range (`distNow=`).
  Treated as an engine limit: the script orders the spell, retries a refused one once 1 s later (most retries are
  taken: 6 second refusals, `n=2`, against 35 first ones; the oldest lines carry no `n=`), and then leaves that spell for the rest of
  the Mass, so at most two orders per spell are spent.
- **Swallowed heroes are not visible to the API during Engorge** (game 128): 0.5 s after the cast
  `[SHy-BEX] engorge-probe seen=0 invulnerable=0 mods=-`, so the swallowed heroes are not in
  `GetNearbyHeroes` / the enemy list at all. The engine console names the victim modifier `modifier_bex_engorge_victim`.
  At 2392 two heroes were swallowed while the script counted one in the radius (`engorge why=finish heroes=1`).
- **Eldritch Grasp takes an allied tower as its target** (game 132). The game file allows it
  (`AbilityUnitTargetType` HERO | BASIC | BUILDING | OTHER, `AbilityUnitTargetTeam` FRIENDLY,
  `AbilityUnitTargetFlags` INVULNERABLE, `npc_dota_hero_bex.txt` client 7029), and the game took it: in the Mass,
  `eldritch-grasp anchor=npc_dota_badguys_tower2_mid kind=tower` at 2681, then `engorge ... cdGrasp=15.0` at 2684;
  `tower4` at 3055 (`howling-mass-end casts=grasp`) and at 4057 (`cdGrasp=11.3`). The one refusal on a tower
  (`mass-cast-refused spell=grasp n=1` at 2408, the retry on the same tower n=2 at 2410) is not a target rule: a creep
  anchor was refused the same way at 3383. Its cause is not known yet; the refusal line now names the anchor, its
  distance at the order and at the check, and the active mode at both.
- **A Mass order can vanish with the cast hold on** (game 132, t=1755): the order went out with the outpost hold
  active (`howling-mass ... held=true`) and `bot._castHoldUntil` on for 2.1 s, so every mode Think we own was
  skipped by `OhaCastGuard`, yet the modifier never showed (`howling-mass-missed secs=2.2 disabled=false`). She was
  about 1800 from the group spot afterwards (1375 at the order), so something moved her in the 1.0 s cast point. Which
  mode was active in between is unknown: `[SHy-FLIP]` is sampled after the item think's hold check, so it has no
  sample during a hold (it shows outpost at 1755 and defend at 1757 only). The missed line came 2.2 s after the order,
  not 1.5 s: no item think reached the hero script during the hold. `howling-mass-missed` now prints `phase=` (the
  last sample in the cast phase), `thinks=` / `gap=` (hero-script thinks), `reads=` (outpost desire reads, which go
  on under the hold), `far=` (how far she was moved) and `modes=`.

## Global functions

`AddAvoidanceZone`, `AddConditionalAvoidanceZone`, `AttackUnits`, `CMBanHero`, `CMPickHero`, `Clamp`, `ConsiderMove`, `CreateHTTPRequest`, `CreateRemoteHTTPRequest`, `DebugDrawCircle`, `DebugDrawLine`, `DebugDrawText`, `DebugPause`, `DebuggerBreak`, `DotaTime`, `GameTime`, `GeneratePath`, `GetAdjustedDesireValue`, `GetAllTrees`, `GetAmountAlongLane`, `GetAncient`, `GetAvoidanceZones`, `GetBarracks`, `GetBot`, `GetBotAbilityByHandle`, `GetBotByHandle`, `GetCMCaptain`, `GetCMPhaseTimeRemaining`, `GetCourier`, `GetCourierForPlayer`, `GetCourierState`, `GetDefendLaneDesire`, `GetDroppedItemList`, `GetFarmLaneDesire`, `GetGameMode`, `GetGameState`, `GetGameStateTimeRemaining`, `GetGlyphCooldown`, `GetHeightLevel`, `GetHeroAssists`, `GetHeroDeaths`, `GetHeroKills`, `GetHeroLastSeenInfo`, `GetHeroLevel`, `GetHeroPickState`, `GetIncomingTeleports`, `GetItemComponents`, `GetItemCost`, `GetItemStockCount`, `GetLaneFrontAmount`, `GetLaneFrontLocation`, `GetLinearProjectileByHandle`, `GetLinearProjectiles`, `GetLocationAlongLane`, `GetNeutralSpawners`, `GetNumCouriers`, `GetOpposingTeam`, `GetOutpost`, `GetPushLaneDesire`, `GetRoamDesire`, `GetRoamTarget`, `GetRoshanDesire`, `GetRoshanKillTime`, `GetRuneSpawnLocation`, `GetRuneStatus`, `GetRuneTimeSinceSeen`, `GetRuneType`, `GetScriptDirectory`, `GetSelectedHeroName`, `GetShopLocation`, `GetShrine`, `GetShrineCooldown`, `GetTeam`, `GetTeamForPlayer`, `GetTeamMember`, `GetTeamPlayers`, `GetTimeOfDay`, `GetTower`, `GetTowerAttackTarget`, `GetTreeLocation`, `GetUnitList`, `GetUnitPotentialValue`, `GetUnitToLocationDistance`, `GetUnitToLocationDistanceSqr`, `GetUnitToUnitDistance`, `GetUnitToUnitDistanceSqr`, `GetWorldBounds`, `HandleIdleBotState`, `InstallCastCallback`, `InstallChatCallback`, `InstallCourierDeathCallback`, `InstallDamageCallback`, `InstallRoshanDeathCallback`, `IsCMBannedHero`, `IsCMPickedHero`, `IsCourierAvailable`, `IsFlyingCourier`, `IsHeroAlive`, `IsInCMBanPhase`, `IsInCMPickPhase`, `IsItemPurchasedFromSecretShop`, `IsItemPurchasedFromSideShop`, `IsLanMode`, `IsLocationPassable`, `IsLocationVisible`, `IsPlayerBot`, `IsPlayerInHeroSelectionControl`, `IsRadiusVisible`, `IsShrineHealing`, `IsTeamPlayer`, `LoadCustomize`, `Max`, `Min`, `Msg`, `OHA_RAW_PRINT`, `OhaCastGuard`, `PointToLineDistance`, `QAngle`, `RandomFloat`, `RandomFloatWrapper`, `RandomInt`, `RandomVector`, `RealTime`, `RemapValClamped`, `RemoveAvoidanceZone`, `RollPercentage`, `SafeAbility`, `SafeCall`, `Script_RandomFloat`, `Script_RemapVal`, `SelectHero`, `SetCMCaptain`, `ShouldSkipBotThink`, `UseAstralPull`, `UseCyclone`, `UseDispelMagic`, `UseHurlBoulder`, `UseWindWalk`, `Vector`, `VerifyLastSwap`, `Warning`, `_HandleIdleBotStateInner`, `assert`, `collectgarbage`, `dofile`, `error`, `gcinfo`, `getfenv`, `getmetatable`, `ipairs`, `load`, `loadfile`, `loadstring`, `log`, `module`, `newproxy`, `next`, `pairs`, `pcall`, `print`, `printstack`, `rawequal`, `rawget`, `rawset`, `require`, `select`, `setfenv`, `setmetatable`, `tonumber`, `tostring`, `type`, `unpack`, `xpcall`

## CDOTA_TeamCommander

### Is

`IsNull`

- **Calls the engine refuses** (game 106, #348). Each refused call prints a `[Developer]` warning in the in-game
  console (developer output on) and returns a placeholder instead of the value. These warnings are **not** written to
  the `-condebug` log file of a lobby game, so its log never shows them: watch the console in game. A dedicated server
  (`tools/headless-game.js`) does write them to its console log, without the `[VScript]` prefix.
  - `WasRecentlyDamagedByAnyHero(t)` on a hero that is not our teammate (#627): "'CDOTA_Bot_Script::WasRecentlyDamagedByAnyHero'
    called on an entity (npc_dota_hero_sniper ...) that is not a teammate!". Headless game 313 printed it 139 times (Sniper
    69, Magnus 51, Invoker 11, Io 8) in bursts of about 50 a minute, and 19 headless consoles since game 258 had it, up
    to 259 a game, on heroes of either team (Io, Magnus, Techies, Bloodseeker, Undying, Primal Beast, ...). What the engine
    answers then is unverified: `bots/lib/systems/unit_read_guard.lua` answers `false` without asking it (callers read it
    as a boolean) and asks it once at each of the first 10 call sites to print the answer:
    `[SHy-APIGUARD] t= <hero> WasRecentlyDamagedByAnyHero refused-read unit= at=<file:line> engine=`. A unit that is not
    a hero still gets `nil`. In the same consoles `WasRecentlyDamagedByHero`, `ByCreep`, `ByTower` and `ByPlayer` printed
    no warning, but none of their enemy-handle callers (Zeus, Clinkz and Spirit Breaker's hunt trace) played in those
    games, so whether they are refused on an enemy hero is unverified.
  - A call site from the bot VM: it has no `debug` library, so `debug.getinfo` gives nothing (every `unseen-read ...
    from=?` line). `pcall(error, "", level)` should give the `file:line: ` of that stack level instead: the VM keeps line
    positions (`[SHy-ERROR]` lines carry them, e.g. `...a\scripts\vscripts\bots\lib\systems\global_overrides.lua:790:`,
    the path cut to about 60 characters). `unit_read_guard.lua` reads its call sites that way (#627); its first
    `refused-read ... at=` line in a game shows whether it works there (`at=?` if not).
  - `WasRecentlyDamagedByCreep(t)` on a unit that is not a bot: "called on an entity (npc_dota_badguys_tower1_top ...)
    that isn't a bot!" for all six tier-1 towers. Read a building's hits from its HP drop instead. The
    `WasRecentlyDamagedByAnyHero` wrapper (`bots/lib/systems/unit_read_guard.lua`) returns nil for a non-hero;
    whether `WasRecentlyDamagedByTower` / `ByCreep` work on our own summons (Visage's familiars) is unverified.
  - `GetNetWorth()` on an enemy hero: "called on an entity (npc_dota_hero_earth_spirit ...) that is not a teammate!";
    it returns -1 (game 105 `[SHy-PUSH] strength-nw-probe ... nw=-1` for all ten heroes). Only our own heroes' net worth
    reads; the strength push compares item costs (`bots/lib/systems/strength_push.lua`).
  - `GetMaxHealth()` on a unit we can't see: "called on an entity (npc_dota_badguys_fort ...) that cannot be seen!" for
    the enemy Ancient in fog; our own Ancient reads. Towers too: game 105's strength push read an unseen
    `badguys_tower3_mid` as `targetHp=666.00`, i.e. the wrapped `GetHealth` (666 for an unseen unit) over a refused
    max HP of 1 or less. Check `CanBeSeen()` first. The `GetMaxHealth` wrapper in `global_overrides.lua` has no
    such guard.
  - `GetAttackDamage()` on an enemy tower in fog (a 2026-12-21 game, 6:20): "'CDOTA_Bot_Script::GetAttackDamage'
    called on an entity (npc_dota_goodguys_tower1_top ...) that cannot be seen!", from the Glyph leave check. A tower's
    damage is constant by tier (`scripts/npc/npc_units.txt`), so the scripts read a tower's `GetAttackDamage` /
    `GetSecondsPerAttack` from `bots/lib/systems/tower_values.lua` (`Fu.TowerValues`, which reads
    `bots/lib/data/game_values.lua`) instead, seen or not. The attack speed is the engine's `GetAttackSpeed` while the
    tower is seen (0.5-5, else the table's 1.10) and the table's in fog; the interval is `AttackRate` (0.9) over it. Headless games (2026-12-28) still printed it 20-75 times a
    game from the reads left on the engine then (the enemy tower's shot on a creep a bot denies, `last_hit_timing.lua`
    `TowerShotBefore`; the laning tower checks): all go through `Fu.TowerValues` now. Its one probe per tower,
    while the tower is seen, prints
    the engine's reads next to the table's: `[SHy-API] tower-damage tier= api= table= dDmg= apiRate= rate= dRate= apiSpeed= speed= src=` (`rate`: the interval the scripts use, with the live speed; `speed`: the table's).
    Answered by games 243-395 (2839 lines): `GetAttackDamage` is the table's 90 / 172 on every line; `GetAttackSpeed` is
    `BaseAttackSpeed / 100` (1.100) on 2837, and `GetSecondsPerAttack` is `AttackRate / GetAttackSpeed` on all of them.
    The two others read a buffed speed: 1.450 (Ogre Magi's Bloodlust, `bonus_attack_speed 35` at level 1, targets
    buildings) and 1.400 (Assault Cuirass, `aura_attack_speed 30`). So the engine's tower attack speed holds buffs and
    auras, and a buffed tower prints `[SHy-API] tower-speed apiSpeed= speed=1.10 rate=`.
  - `GetArmor()` and `GetActualIncomingDamage()` on an enemy tower in fog (headless games, 2026-12-28: 37 and 100 of
    each a game, "'CDOTA_Bot_Script::GetArmor' called on an entity (npc_dota_badguys_tower1_mid ...) that cannot be
    seen!", in pairs, on a tower the team had just left; the scripts that ask both are the finish-damage reads of a
    hit on a tower, in the push and the tower hold). A hit on a
    tower goes through `Fu.TowerValues.HitOn`: the engine's read while the tower is seen, else the armor formula on
    the tier's `ArmorPhysical` (T1 12, T2-T3 16, T4 21; bonus armor not counted).
  - `GetCooldown()` on an enemy hero's ability or item handle (game 107): "'CDOTABaseAbility_BotScript::GetCooldown'
    called on an ability that is not a teammate!". It never gave a value there anyway (game 068: 0 `cdSrc=api` in 235
    `[SHy-ENEMYCD] seen` lines). `bots/lib/systems/enemy_spell_tracker.lua` no longer asks it and takes the cooldown
    from the game data. Our own and our teammates' abilities read it (`item_ability.lua`, the hero files).
  - `GetCooldownTimeRemaining()` on any ability or item that is not our team's: an enemy hero's, and Roshan's
    (`roshan_spell_block`): "'CDOTABaseAbility_BotScript::GetCooldownTimeRemaining' called on an ability that is not a
    teammate!" (live game 236: many lines a second whenever enemy heroes were in sight, from the laning stun-chain read
    over every visible enemy's spells, Alchemist's disable checks and the Roshan spell-block read). It returns 0 there
    (game 067). `bots/lib/systems/ability_guard.lua` (#545) answers both cooldown reads with 0 for a handle whose caster
    is not on our team, without asking the engine, and prints `[SHy-APIGUARD] ... refused-read at=<file:line>` once
    per calling line. Read an enemy's cooldowns from `EnemySpells.State` (the casts the team saw) instead.
  - Any order to Beastmaster's Summon Raptor hawks (`npc_dota_beastmaster_hawk`, headless games of 2026-12-29, #348):
    "'CDOTA_Bot_Script::Action_MoveToLocation' called on an entity (npc_dota_beastmaster_hawk ...) that isn't the
    currently running bot, its minions, or the courier!", 4 to 195 a game, from Beastmaster's own `MinionThink`. This
    is the reworked ability, not a bot-API limit (maintainer, 2026-12-29): the hawks cannot be controlled by anyone,
    a player included. They circle Beastmaster by themselves and attack enemies in range (game data 2026-12-11,
    `beastmaster_summon_raptor`: `roaming_radius` 280, `roaming_seconds_per_rotation` 4, `attack_radius` 500,
    `hawk_base_attack_interval` 4; the unit is WARD-class). The engine still hands the hawk to its owner's minion
    think, so the warning is the expected answer to an order nobody may give. `bots/lib/hero/minion.lua` gives a hawk
    no order (`[SHy-BEASTMASTER] hawk-free`). His Razorback (boar) and the Scepter Thunderhide stay controllable.
  - Any order (move, attack, cast) on a unit whose commands are restricted (game 138, #348): the **server** console,
    which the `-condebug` log does hold, prints "tried to execute invalid order (74). Unit can't perform command, unit
    has commands restricted." for each one, without the unit or the order. Game 138 had 342: 210 from 1 s before to
    6 s after one of Bex's Engorges (the console's "Adding buff modifier_bex_engorge_victim from npc_dota_hero_bex on
    ..."; the tooltip calls it `modifier_bex_howling_mass_victim`, "Out of world and invulnerable"), at 18-22 a second.
    `bots/lib/systems/order_restrict.lua` drops a swallowed unit's orders before they reach the engine
    (`[SHy-THINK] skip why=engorged`). A Mad hero (`modifier_bex_madness_debuff`, the tooltip's forced attack on an
    ally) showed no such burst: 3 refusals in all in the three windows where Bex saw a hero Mad with no Engorge near,
    so its orders go through and are only counted (`[SHy-THINK] watch why=mad`, `watch-end ... sent=`). The other 129
    have no Engorge or Madness line near them; their cause is not known.
  - `GetCurrentActiveAbility()` on a unit that is not a hero and not on our team: "'CDOTA_Bot_Script::GetCurrentActiveAbility'
    called on an entity (npc_dota_roshan ...) that isn't a bot!". Headless server consoles of 2026-12-28/29 (30 games):
    708 warnings, 4 to 65 a game, all on neutral-team units that cast spells (Roshan 541, mud golem 89, ogre seal 19,
    ogre mauler 18, black dragon 18, ancient frog mage 16, radigull 4, ice shaman 3). Heroes read fine on either team,
    a human's hero too (`[SHy-HUMAN] objective ... active=sniper_shrapnel`). What the refused read returns is unverified
    (no caller errored, so most likely nil). `bots/lib/systems/active_ability_guard.lua` answers nil without asking
    the engine, asks it once at each of the first 10 call sites to print its answer, and names the line:
    `[SHy-APIGUARD] t= <hero> GetCurrentActiveAbility refused-read unit= at=<file:line> engine=`. Our own non-heroes
    (summons, dominated creeps) still ask the engine; whether it refuses them is unverified (no warning seen).

The bot handle (`GetBot()`) exposes the same 220 functions as `CDOTA_Bot_Script`.

## Enemy hero handles

- An enemy hero's handle can read `IsNull()` once the hero leaves vision, while the hero is alive: game 065, Clinkz's hunt ended at once with `hunt end why=target-gone target=-` (the name read needs a live handle) right after Zeus' Heavenly Jump (t=2001) and Alchemist's Blink (t=2353); both lived. So a script that keeps an enemy hero should also keep its player ID (`IsHeroAlive`, `GetHeroDeaths`, `GetHeroLastSeenInfo`) and look the hero up again in `GetUnitList` (#97 does this for the hunt; whether the new handle is found has not been confirmed yet, `[SHy-CLINKZ] hunt step=refind`).

## Aggro orders (#12, #71)

- An attack order on any visible enemy hero draws the aggro of nearby enemy lane creeps (the creep-aggro pull).
- An attack order on any allied creep inside an enemy tower's range moves the tower's target off the hero, even when
  the creep is outside the hero's attack range: the order itself is what counts, the hero does not need to reach or
  hit the creep. Source: maintainer, 2026-12-05 (PR #360). `Usage.DeflectTowerAggro` picks from every allied lane
  creep in the tower's reach except siege creeps (#371: with only a siege creep the tower went back to the hero;
  the bot walks out instead) and `Usage.StopDeflectChase` cancels the walk to an out-of-range creep
  0.15s after the order by timer + `creepDist` vs attack range (`Action_ClearActions`), not by `GetAttackTarget`:
  game 111 printed 107 `[SHy-AGGRO] tower-deflect-stop` lines, all `stopped=0` with `target=none` or `other` — the
  API does not expose that creep as the attack target during the brief walk. Lines: `[SHy-AGGRO] tower-deflect ...
  inRange=0`, `result=... inRange=0`, and `tower-deflect-stop stopped=1` (after the game 111/112 fix).

## Attack timing (#71)

- `GetAttackPoint()` is the hero's attack point in seconds at 1.0 attack speed (the
  `[SHy-LH] probe` lines: Earth Spirit 0.35, Puck 0.5, the game files' `AttackAnimationPoint`); the wind-up is
  `GetAttackPoint() / GetAttackSpeed()`. Attack activity is `GetAnimActivity() == 1503`, also through the backswing.
  `GetAnimCycle()` runs 0..1 through the attack animation (a human Leshrac's `[SHy-HUMAN] state` lines read up to 0.97
  in the backswing, game 074). Its exact unit is unverified: in games 060-073, 144 `[SHy-LH] release` / `cancel` lines
  gave cycle / seconds into the wind-up = 0.99 on average (0.83 after dividing by attack speed). The code reads the
  open part of a wind-up as `(GetAttackPoint() - GetAnimCycle()) / GetAttackSpeed()` (the bot's own swing and allied
  heroes' swings), with `GameTime() - GetLastAttackTime()` telling a backswing from a new wind-up.
  `GetAttackTarget`, `GetAnimActivity` and `GetAnimCycle` work on a human ally's handle (`[SHy-HUMAN] state`, game
  074); `GetLastAttackTime` on one is not checked yet.
- `GetLastAttackTime()` marks the **release** of the bot's own attack (the projectile launch for a ranged hero), not
  the start of the wind-up. Game 104 timed it for 7 ranged bots (Sniper, Keeper of the Light, Death Prophet, Lina,
  Dark Willow, Huskar, Zeus; 20 and 60 attacks each): the value changed 1.02-1.12 wind-ups
  (`GetAttackPoint() / GetAttackSpeed()`) after the first frame of attack activity 1503, and the new value itself was
  1.01-1.08 wind-ups after that start. So `GameTime() - GetLastAttackTime()` is the time since the attack went out, and
  the next wind-up may start `GetSecondsPerAttack()` less the wind-up after it (`KiteRules.Window`, #72). Melee heroes
  were not timed.
