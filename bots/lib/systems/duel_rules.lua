-- One enemy hero on one bot (#325, #305): fight it or leave, and keep that choice for a moment.
--
-- Game 097, 27:00-27:26 (maintainer: "templar assassin won't fight disruptor. just back and forth getting killed"):
-- Templar Assassin, alone, was hit by one hero, the maintainer's Disruptor. Her modes went defend mid > farm >
-- defend top > ... > retreat > defend top ([SHy-FLIP] changes=8), retreat desire 0.17 at 51% HP, HP 0.78 > 0.06; no
-- line shows her hitting Disruptor. 8:51-9:33 the same game, Phantom Lancer traded push / attack with an anti-dive
-- retreat 15 times at the Dire bottom T1.
--
-- Verdict: with exactly one enemy hero near and no enemy tower on us, compare the time to kill it with the time it
-- takes to kill us (each side's estimated damage over 3s; our ready spells count once, DuelRules.ToKill, then our
-- attacks; the enemy's estimate still reads as a rate). "take": we kill it well first; "leave": it kills us
-- first; else nil (no change). In the laning stage "leave" needs real danger (DuelRules.LaneDanger, game 106
-- decision): a long lost fight there is a lane trade (why=lane-trade, no verdict). A verdict is kept
-- VERDICT_HOLD_SECONDS unless our HP fell REVISIT_DROP since it was made or the read moved against it (DuelRules.Keep).
-- The retreat mode reads "leave" (desire up to LEAVE_DESIRE, above the lane jobs at 0.6-0.7), the defend mode
-- "take" (attack that hero). After a retreat of 0.5+ drops while a hero hits us or the read says leave, it is kept 2s
-- (RetreatHold), so the bot does not walk back in every think.
local RetreatRules = require(GetScriptDirectory() .. "/lib/systems/retreat_rules")
local FogFight = require(GetScriptDirectory() .. "/lib/systems/fog_fight")
local FogFightRules = require(GetScriptDirectory() .. "/lib/systems/fog_fight_rules")
local CastCensus = require(GetScriptDirectory() .. "/lib/systems/cast_census")

local DuelRules = {}

DuelRules.HOLD_SECONDS = 2
DuelRules.REVISIT_DROP = 0.2
DuelRules.LEAVE_DESIRE = 0.75
DuelRules.TAKE_MARGIN = 0.75
DuelRules.RADIUS = 1200

-- Allies (#325, games 099 / 100): a lone enemy hero with 2+ of our heroes within ALLY_RADIUS of it (the bot counted)
-- is not a duel. Game 100 t=1717: all five Radiant bots printed duel-leave against Keeper of the Light at 68% inside
-- an Aegis window, each comparing only its own damage; 40 times 2+ bots left the same lone hero in one second. Then
-- toKill uses the damage of every one of those heroes (teamDps), and a lost read gives no verdict ("team") instead
-- of "leave", except under LEAVE_ALONE_HP: a bot that low still leaves on its own read.
DuelRules.ALLY_RADIUS = 1200
DuelRules.LEAVE_ALONE_HP = 0.2
-- A team read that dies first in under TEAM_DYING_SECONDS is a leave after all (game 101, item 1): Keeper of the Light
-- t=650 `duel-team-stay ... toKill=2.3 toDie=0.8 allies=2` and Templar Assassin t=652 toDie=0.9 got no verdict, so no
-- held retreat, and attack 0.95 / retreat swapped 13-20 times in t=641-659 with one enemy near. 19 of the 62
-- duel-team-stay reads of that game had toDie under 2s. why=team-dying; LeaveLift lifts it over attack at any HP.
DuelRules.TEAM_DYING_SECONDS = 2

-- An ally counts toward the team only while it fights (game 101, maintainer's note on PR #330): Dark Willow t=137
-- `duel-take why=team-wins target=spirit_breaker allies=2` counted Sniper, who stood near and last-hit creeps in his
-- laning mode. Fighting: its mode is attack, team roam (team fight), roam (gank) or defend-ally, or it attacks the
-- duel target (any mode: a human ally, or a bot fighting back from its retreat mode).
function DuelRules.AllyFights(mode, attacksTarget)
	if attacksTarget then
		return true
	end
	return mode ~= nil
		and (
			mode == BOT_MODE_ATTACK
			or mode == BOT_MODE_TEAM_ROAM
			or mode == BOT_MODE_ROAM
			or mode == BOT_MODE_DEFEND_ALLY
		)
end

-- An ally that has just left the same target still counts toward the team (game 216 fix, t=1168): Primal Beast read
-- `duel-take why=team-wins target=pudge` and flipped to `duel-leave ... prev=take revisit=fog-outnumbered allies=1`
-- in the same second as Puck's leave on Pudge, because Puck's retreat mode no longer counted as fighting. Counted as a
-- body (not its damage: it is walking out) until its own leave has held LEAVING_ALLY_SECONDS since it began
-- (held.since; an agreeing read renews held.at, not since). held: the ally's bot._duelHeld (nil for a human).
DuelRules.LEAVING_ALLY_SECONDS = 1
function DuelRules.AllyLeaving(held, now, target)
	if held == nil or held.verdict ~= "leave" or held.target == nil or target == nil then
		return false
	end
	local since = held.since or held.at
	if since == nil or now - since >= DuelRules.LEAVING_ALLY_SECONDS then
		return false
	end
	return DuelRules.SameHero(held.target, target)
end

-- A read of the target that cannot be trusted (game 101, Dark Willow t=139: `targetHp=666.00 toDie=518.0`): an unseen
-- hero's GetHealth is our wrapper's 666 (bots/lib/systems/global_overrides.lua) and its max HP and damage read as
-- about 0, which gave "wins". Returns the reason to skip, or nil.
function DuelRules.SkipRead(canBeSeen, maxHealth)
	if not canBeSeen then
		return "unseen"
	end
	if (maxHealth or 0) <= 1 then
		return "max-hp"
	end
	return nil
end

-- The take order (bots/lib/systems/defend.lua) is given only while the target is within the bot's attack range +
-- TAKE_REACH_EXTRA (game 101, Huskar t=1001-1011: a take on a Dark Willow who walked away, and Valve's attack 0.95
-- swapped with defend 0.70 32 times). The radius Valve's own attack mode uses is unverified.
DuelRules.TAKE_REACH_EXTRA = 300
function DuelRules.TakeInReach(distance, attackRange)
	return (distance or math.huge) <= (attackRange or 150) + DuelRules.TAKE_REACH_EXTRA
end

-- The laning stage (game 106 decision, PR #330; maintainer: "he seemed to run away to avoid harass from enemy when
-- laning, making him uderfarmed. the low-hp fight mechanism is okay"): Huskar printed 16 duel-leaves before 10:00, all
-- why=loses, e.g. t=372 hp=0.90 toKill=32.5 toDie=19.2 and t=440 hp=0.91 toKill=32.9 toDie=22.6. A 20-30s fight time
-- is not a lane trade: in the laning stage a lost read is a leave only in real danger, otherwise no verdict
-- (why=lane-trade; the laning mode's harass / aggro rules keep the trade):
--   lane-dying  toDie under LANE_DANGER_SECONDS (t=466: hp=0.21 toDie=3.9)
--   lane-low    our HP under LANE_DANGER_HP (a new read is made only while a hero hit us in the last 2s)
--   lane-outnumbered  our HP under LANE_SECOND_HP and another enemy hero (not the target) within LANE_SECOND_RADIUS
-- Two enemy heroes within RADIUS is no 1-v-1 read (why=not-1v1, the retreat mode's own rules), and a leave held
-- before the second hero came stays (DuelRules.GapKeep why=outnumbered). But a second laner just outside RADIUS was
-- not counted at all (game 110, #330 item 47): Huskar `t=354 duel-lane-stay target=sniper hp=0.40 toKill=15.8
-- toDie=8.2`, Dark Willow 1549 away (`[SHy-FLIPSRC] t=354 dark_willow ... target=huskar dist=1549`), rooted by her
-- Bramble Maze and dead at 5:58; `t=495 ... hp=0.49 toKill=18.9 toDie=10.4`, Dark Willow near again (his t=494.5 death
-- snapshot lists sniper and dark_willow), dead at 8:18. The toDie of both reads counted only the target's damage, and
-- each death came 3-4 s later. So under half HP a lost lane read with a second enemy hero within 1600 is a leave
-- (lane-outnumbered).
-- The values are choices ("toDie under about 6 s, HP under 0.3, or HP under 0.5 with a second enemy hero within
-- 1600"), not game data; 1600 is the largest GetNearbyHeroes radius.
DuelRules.LANING_SECONDS = 600
DuelRules.LANE_DANGER_SECONDS = 6
DuelRules.LANE_DANGER_HP = 0.3
DuelRules.LANE_SECOND_HP = 0.5
DuelRules.LANE_SECOND_RADIUS = 1600

-- In the laning stage: before LANING_SECONDS (10:00), or in the laning mode. Returns "time" | "mode" | nil.
function DuelRules.InLane(now, mode)
	if (now or 0) < DuelRules.LANING_SECONDS then
		return "time"
	end
	if mode ~= nil and mode == BOT_MODE_LANING then
		return "mode"
	end
	return nil
end

-- A lost lane read in real danger: "lane-dying" | "lane-low" | "lane-outnumbered" | nil. others: enemy heroes other
-- than the target within LANE_SECOND_RADIUS (nil: not counted).
function DuelRules.LaneDanger(hp, toDie, others)
	if toDie ~= nil and toDie < DuelRules.LANE_DANGER_SECONDS then
		return "lane-dying"
	end
	if (hp or 1) < DuelRules.LANE_DANGER_HP then
		return "lane-low"
	end
	if (others or 0) >= 1 and (hp or 1) < DuelRules.LANE_SECOND_HP then
		return "lane-outnumbered"
	end
	return nil
end

-- Game 186 fix (#330): four more lane-trade leaves. Two laning deaths that game came right after a
-- `duel-lane-stay ... act=edge` line:
--   Sniper 8:19 mid: t=493 our wave was gone (`no-wave-back wave=none ours=0`), t=496 `duel-lane-stay hp=0.42
--   toDie=7.2 toDieMeas=3.1 act=edge` (the stay read the estimate, not the measured 3.1 s), left at 0.26, dead at t=499;
--   HP 0.81 -> 0.06 in 6 s against MudBot's Sniper a level up and his creeps.
--   Bex 5:21 top: t=312 `tower-exit ... dist=926 reach=868 tower=badguys_tower1_top`, t=313 `duel-lane-stay hp=0.73
--   toDie=12.3 toDieMeas=20.4 act=edge` against Wraith King; 2 s later 0.32 (his stun and hits), dead at t=321.
-- So a lost lane read (why=lane-trade) is a leave too when:
--   lane-tower   an enemy tower within its attack range + LANE_TOWER_PAD of us (Bex: 926 against 700 + 300)
--   lane-burst   our HP share fell LANE_BURST_DROP or more over the last LANE_BURST_SECONDS (Bex: 0.73 -> 0.32), or we
--                are stunned while another enemy hero is within LANE_STUN_ALLY_RADIUS of the target
--   lane-meas    the measured time to die (toDieMeas, the HP really lost over ~2 s) is under LANE_DANGER_SECONDS while
--                our HP share is under LANE_MEAS_HP (Sniper: 3.1 s at 0.42; the estimate read 7.2)
--   lane-no-wave no lane creep of ours within LANE_WAVE_RADIUS (Sniper t=493: ours=0), from LANE_WAVE_FROM on
-- s: { hp, toDieMeas, towerNear, hpDrop, stunnedWithAlly, ourCreeps (nil: not counted) }. Returns the why or nil.
-- The values are choices, not game data (the tower range is read from the tower).
DuelRules.LANE_TOWER_PAD = 300
DuelRules.LANE_BURST_DROP = 0.25
DuelRules.LANE_BURST_SECONDS = 3
DuelRules.LANE_STUN_ALLY_RADIUS = 900
DuelRules.LANE_MEAS_HP = 0.75
DuelRules.LANE_WAVE_RADIUS = 1200
-- Before this time nobody has a wave in the lane, so a missing one is no reason to leave: in games 244, 246, 251 and 252
-- `duel-lane-leave why=no-wave` ended fights before the horn (Techies t=-36, three of ours against one). The creeps
-- leave the barracks at 0:00 and walk at 325 (npc_units.txt), about 17 s to the middle of the mid lane.
DuelRules.LANE_WAVE_FROM = 20
function DuelRules.LaneWave(now, creeps)
	if now < DuelRules.LANE_WAVE_FROM then
		return nil
	end
	return creeps
end
-- Game 188 fix (#330 item 64): the only laning death came 2 s after `duel-lane-stay ... act=edge`. Lion t=475
-- `duel-lane-stay target=crystal_maiden hp=0.64 toKill=16.0 toDie=7.6 lane=time act=edge`, with 6 enemy creeps on him
-- since t=474 (`[SHy-RETREAT] creep-aggro-hold start creeps=6`), rooted, 0.80 -> 0 in 3.5 s, dead at t=477 with an
-- enemy hero out of sight (`[SHy-DANGER] death alone=yes missing=1`). So a lost lane read is a leave too when:
--   lane-loses    toDie under LANE_LOSES_RATIO of toKill and under LANE_LOSES_SECONDS (Lion: 7.6 against 16.0). The
--                 8 s cap keeps the game 106 decision (Huskar 19.2 against 32.5 stays a trade) and the game 110 / 186
--                 reads of 8.2-12.3 s; the game 106 t=494 read at 46% HP (7.1 against 16.8) is a leave now ("the
--                 low-hp fight mechanism is okay").
--   lane-creeps   LANE_CREEP_HITTERS or more enemy lane creeps attacking us (Lion: 6).
--   lane-missing  an enemy hero seen near us in the last LANE_MISSING_SECONDS is out of sight now, while our HP share
--                 is under LANE_MEAS_HP (Lion: missing=1 at 64%).
-- Game 189 fix: Lion t=49 `duel-lane-stay act=edge toKill=20.0 toDie=8.2` with Impale spent, dead at t=62; the 8 s
-- cap missed it by 0.2 s. lane-loses now takes toDie up to LANE_LOSES_SECONDS = 9, and with LANE_LOSES_CREEPS or more
-- enemy lane creeps attacking us the ratio alone (Lion t=354 / 430 / 566: 5-7 creeps on him, each death 3-5 s later).
-- The game 110 Huskar t=354 read (8.2 against 15.8, alone) is a leave now: he died at 5:58, 4 s after it.
-- s: { toKill, toDie, hp, creepHitters, missing } (nil fields: not counted). The values are choices, not game data.
DuelRules.LANE_LOSES_RATIO = 0.6
DuelRules.LANE_LOSES_SECONDS = 9
DuelRules.LANE_LOSES_CREEPS = 2
DuelRules.LANE_CREEP_HITTERS = 3
DuelRules.LANE_CREEP_RADIUS = 500
DuelRules.LANE_MISSING_SECONDS = 5
DuelRules.LANE_LEAVES = {
	["lane-dying"] = true,
	["lane-low"] = true,
	["lane-outnumbered"] = true,
	["lane-tower"] = true,
	["lane-burst"] = true,
	["lane-meas"] = true,
	["lane-no-wave"] = true,
	["lane-loses"] = true,
	["lane-creeps"] = true,
	["lane-missing"] = true,
	["lane-gang"] = true,
}
-- The lane leaves printed as `duel-lane-leave`: creeps= is our lane creeps near, ecreeps= the enemy lane creeps
-- attacking us (game 188: #330 item 66 read creeps= as the enemy's).
DuelRules.LANE_LEAVE_LOGGED = {
	meas = true,
	["no-wave"] = true,
	burst = true,
	tower = true,
	loses = true,
	creeps = true,
	missing = true,
}
function DuelRules.LaneLoses(s)
	if
		s.toKill ~= nil
		and s.toDie ~= nil
		and s.toDie < DuelRules.LANE_LOSES_RATIO * s.toKill
		and (s.toDie <= DuelRules.LANE_LOSES_SECONDS or (s.creepHitters or 0) >= DuelRules.LANE_LOSES_CREEPS)
	then
		return "lane-loses"
	end
	if (s.creepHitters or 0) >= DuelRules.LANE_CREEP_HITTERS then
		return "lane-creeps"
	end
	if (s.missing or 0) >= 1 and (s.hp or 1) < DuelRules.LANE_MEAS_HP then
		return "lane-missing"
	end
	return nil
end
function DuelRules.LaneLeave(s)
	if s.towerNear then
		return "lane-tower"
	end
	if (s.hpDrop or 0) >= DuelRules.LANE_BURST_DROP or s.stunnedWithAlly then
		return "lane-burst"
	end
	if
		s.toDieMeas ~= nil
		and s.toDieMeas > 0
		and s.toDieMeas < DuelRules.LANE_DANGER_SECONDS
		and (s.hp or 1) < DuelRules.LANE_MEAS_HP
	then
		return "lane-meas"
	end
	if s.ourCreeps ~= nil and s.ourCreeps <= 0 then
		return "lane-no-wave"
	end
	return nil
end

-- Two or more enemy heroes on a laner. The duel read needs exactly one of them near, so nothing took a laner out of such
-- a fight: in 59 of them (games 240-251) only our hero died in 15, only an enemy in 3. Maintainer, 2026-12-25: "agree for
-- the lane fights, leave if the hero would die sooner". He leaves (why=lane-gang, lifted like the other lane leaves) when
-- he dies before his target does. What counts as his time to die:
--   under LANE_SECOND_HP  the shorter of the estimate (all of them that reach him) and the measured one: of 52 such
--                         reads with a short estimate (games 200-251, burst-would) 18 died within 8 s
--   above it              only the measured one (HP really lost), under LANE_DANGER_SECONDS (6 of 27 died): the estimate
--                         counts every ready spell of two heroes, and lane trades stay (game 106 decision)
-- s: { hp, toKill, toDie (the estimate, nil: none of them reaches him), toDieMeas (nil: unknown), support (pos 4 / 5,
-- DuelRules.LaneGangSupport) }. Returns "leave" or nil, the why ("lane-gang", "kill": his kill comes first, "trade"),
-- the time to die used (nil: none) and, for a support's leave on the estimate, "support" (the why stays "lane-gang":
-- the lane leaves, the lift and the held record key on it).
DuelRules.LANE_GANG_EVERY = 0.25
-- A support's lost lane trade (#325, game 254; the maintainer accepted the default for pos 4 / 5 on 2026-12-29, Q35):
-- above half HP a pos 4 or 5 leaves on the estimate too, when it gives him LANE_GANG_SUPPORT_SECONDS or less and his
-- kill takes LANE_GANG_SUPPORT_RATIO times that or more. Game 254: Io stayed at 82% and 68% HP on estimates of 4.5 and
-- 3.6 s against a 15 s kill (Chaos Knight and Earthshaker), and all four of Radiant's laning deaths were hers. In the
-- 68 games from 250 on, the `lane-gang act=stay why=trade` stays this rule turns into leaves died within 12 s 10 of 60
-- times for Io (17%) and 6 of 73 for Techies (8%), against 9 of 375 (2.4%) and 11 of 570 (1.9%) for their other
-- stays. The numbers are the card's, not game data. The 1-v-1 lane read (why=lane-trade) is unchanged.
DuelRules.LANE_GANG_SUPPORT_SECONDS = 4.5
DuelRules.LANE_GANG_SUPPORT_RATIO = 2
-- Pure: above half HP (hp), the estimate (toDie, nil: none of them reaches him) and the kill (toKill, nil: unknown).
function DuelRules.LaneGangSupport(hp, toDie, toKill)
	return (hp or 1) >= DuelRules.LANE_SECOND_HP
		and toDie ~= nil
		and toDie > 0
		and toDie <= DuelRules.LANE_GANG_SUPPORT_SECONDS
		and toKill ~= nil
		and toKill >= DuelRules.LANE_GANG_SUPPORT_RATIO * toDie
end
-- The bot's position 1-5 (Role.GetPosition; role.lua is required on first use, so loading the duel rules does not
-- load it and its own requires), nil when the read fails.
function DuelRules.BotPosition(bot)
	local ok, position = pcall(function()
		return require(GetScriptDirectory() .. "/lib/systems/role").GetPosition(bot)
	end)
	return ok and type(position) == "number" and position or nil
end
-- A support's leave lasts (#661 item 3, game 328 t=262): Techies left at hp=0.66 on toKill=8.2 against toDieEst=4.1,
-- exactly the 2x edge; the next read 0.25 s later was just under it (why=trade, a stay), and the read after that a
-- leave again, printed as a second lane-gang-support line in the same second. The held leave itself had stayed (the
-- gap read kept it), only the read and its line had restarted. Now a "trade" stay read of the two-hero lane read does
-- not end a support's held leave: it stays a leave while the support's leave (below) is VERDICT_HOLD_SECONDS or less
-- from its last leave read (enemyCount 2+, as the two-hero read needs). A latched read does not renew it, so the leave
-- ends VERDICT_HOLD_SECONDS after the last read that really said leave. The old rule's kill-first stay (why=kill) is
-- not latched. HP lost does not end it (that is a reason to keep leaving; under half HP the old rule reads the
-- estimate anyway).
-- The held leave belongs to the bot, not to its held record (#661 item 3, games 386 and 415, builds with the game 328
-- fix above and the game 335 fix below): the record in bot._duelHeld is also written and cleared by the 1-v-1 read,
-- the gap read and the fog and rupture rules, some of them with no line. Game 415 lich t=182: the support leave at
-- hp=0.80; at t=183 HP 0.56 (probably a 1-v-1 stay read: Keep ends a held verdict on a 0.2 HP drop, why=hp, and a
-- stay writes no line); the two-hero read's under-half leave at t=183.7 came with no support tag, and at t=185 (HP
-- 0.54 after a tango) a second lane-gang-support line, sinceLast=2.7. Game 415 lich t=588 -> 589 (0.3 s, same target
-- necrolyte) and game 386 oracle t=89 -> 91 (1.6 s, same target zuus, after Zeus's jump) lost the tag with no duel
-- line in between; the log does not show which writer did it. So the leave is now a record on the bot itself
-- (bot._laneGangSupportLeave { at, since }): opened by a support-rule leave read of the two-hero lane read, renewed
-- by every leave read of that read (any rule, any target) while it is open, and open VERDICT_HOLD_SECONDS past the
-- last one. The latch above and the one line per leave read it, not bot._duelHeld. A support-rule leave read inside
-- it while the held record has no support tag prints `lane-gang-support act=continue` (once per leave) where the old
-- code printed a second act=leave line.
-- Pure: true when the bot's support leave (leave) is open; enemyCount: the enemy heroes near (the two-hero read).
function DuelRules.LaneGangSupportHeld(leave, now, enemyCount)
	return leave ~= nil and (enemyCount or 0) >= 2 and now - (leave.at or -999) <= DuelRules.VERDICT_HOLD_SECONDS
end
-- The held leave names every enemy hero near at its leave read (#661 item 3, game 335 t=585-586): primal_beast left
-- Techies and Magnus at t=585 (target techies), and 1 s later Techies was out of the read with Magnus and a third hero
-- near. The read tied to Techies ended the leave three ways (the two-hero read's trade stay was not latched, the gap
-- read cleared it as why=target, the 1-v-1 read replaced it with a plain leave on Magnus), and the next two-hero read
-- printed a second lane-gang-support line 1.3 s after the first. Now a support's held leave keeps the heroes near at
-- its last real leave read (held.foes), and any of them near counts as the held hero: for the latch above, the gap read
-- (DuelRules.GapKeep's heldNear) and DuelRules.Keep's target check. Any other held verdict keeps its one hero.
-- Pure: true when unit is the held hero or, for a support's held leave, one of held.foes.
function DuelRules.HeldFoe(held, unit)
	if held == nil or unit == nil then
		return false
	end
	if DuelRules.SameHero(held.target, unit) then
		return true
	end
	if held.support ~= true or held.foes == nil then
		return false
	end
	for _, foe in ipairs(held.foes) do
		if DuelRules.SameHero(foe, unit) then
			return true
		end
	end
	return false
end
function DuelRules.LaneGang(s)
	local low = (s.hp or 1) < DuelRules.LANE_SECOND_HP
	local toDie = low and s.toDie or nil
	if s.toDieMeas ~= nil and s.toDieMeas > 0 and (toDie == nil or s.toDieMeas < toDie) then
		toDie = s.toDieMeas
	end
	if toDie == nil or not low and toDie >= DuelRules.LANE_DANGER_SECONDS then
		if s.support and DuelRules.LaneGangSupport(s.hp, s.toDie, s.toKill) then
			return "leave", "lane-gang", s.toDie, "support"
		end
		return nil, "trade", toDie
	end
	if s.toKill ~= nil and s.toKill <= toDie then
		return nil, "kill", toDie
	end
	return "leave", "lane-gang", toDie
end

-- The HP share lost over the last LANE_BURST_SECONDS: samples { t, hp } kept on the bot (one every 0.25 s at most,
-- older than LANE_BURST_SECONDS dropped). Returns the highest sampled share minus the current one (0 when none).
function DuelRules.SampleHpDrop(samples, now, hp)
	local last = samples[#samples]
	if last == nil or now - last.t >= 0.25 then
		samples[#samples + 1] = { t = now, hp = hp }
	end
	while samples[1] ~= nil and now - samples[1].t > DuelRules.LANE_BURST_SECONDS do
		table.remove(samples, 1)
	end
	local top = hp
	for _, sample in ipairs(samples) do
		if sample.hp > top then
			top = sample.hp
		end
	end
	return top - hp
end

-- Measured damage (#325, games 114-115, build 100b45d). The estimates (GetEstimatedDamageToTarget over 3s, per bot)
-- miss what a lone hero does to a team that hits him: game 114 t=2268-2274, five Dire bots read
-- `duel-take why=team-wins target=bristleback toKill=4.6-7.1 toDie=7.3-15.3`, and Windrunner, Outworld Destroyer,
-- Spirit Breaker and Ogre Magi died within 6s while he went 0.98 -> 0.46 (11 Dire deaths to him alone in three such
-- fights). Spirit Breaker t=2272 read toDie=3.3 / toKill=3.8 (no verdict, why=team), while his own HP had gone 0.86 ->
-- 0.58 in 2s (about 4s to die at that rate) and Bristleback's 0.94 -> 0.67 in 4s (about 10s to kill). Which
-- part the estimate misses (return damage, damage reduction, area damage) is unverified; the HP the two sides really
-- lose shows it anyway. So outside the laning stage:
--   toDieMeas    the bot's HP / its HP loss per second over the last ~2s (RetreatRules.SecondsToDie on the samples the
--                retreat mode keeps, bot._creepLowHpSamples): toDie is capped by it
--   teamDpsMeas  the target's HP loss per second over the last ~2s (DuelRules.MeasuredLoss, samples kept per bot while
--                it reads that target), once the samples span MEAS_TEAM_SPAN: the team's damage is capped by it. Before
--                that (the team just started to hit) it is not used, so a fight is still taken on the estimate.
-- and a lost team read (toDie under toKill) is a leave when
--   meas-dying   toDieMeas is under MEAS_DYING_SECONDS (the team-dying rule's 2s on the estimate came too late: the
--                Bristleback deaths came 1-2s after reads of 3-4s)
--   meas-loses   toDieMeas is under MEAS_LOSES_SECONDS and under the measured time to kill (target HP / teamDpsMeas):
--                both sides measured, so this is not the game 100 case (each bot compared only its own estimate)
-- In the laning stage the measured values are logged only (game 106 decision: a lane trade with a nuke in it reads a
-- short toDie for 2s, and the maintainer wants lane trades kept). The values 3s / 5s / 1.5s are choices, not game data.
-- Not covered: game 115 Riki t=1715 read `duel-team-stay target=axe toDie=11.2` at 99% HP with no HP lost yet, and
-- was dead 3.5s later (1.00 -> 0.41 -> dead): nothing was measured before the burst.
DuelRules.MEAS_DYING_SECONDS = 3
DuelRules.MEAS_LOSES_SECONDS = 5
DuelRules.MEAS_TEAM_SPAN = 1.5

-- HP lost per second over the samples (RetreatRules.HpSample lists: { t, hp }, oldest first), 0 when none was lost.
-- nil when the samples span less than minSpan (default RetreatRules.HP_RATE_MIN_SPAN) or more than the window (a gap).
function DuelRules.MeasuredLoss(samples, now, health, minSpan)
	local first = samples ~= nil and samples[1] or nil
	if first == nil or health == nil then
		return nil
	end
	local span = now - first.t
	if
		span < (minSpan or RetreatRules.HP_RATE_MIN_SPAN)
		or span > RetreatRules.HP_RATE_WINDOW + RetreatRules.HP_SAMPLE_STEP
	then
		return nil
	end
	return math.max(0, (first.hp - health) / span)
end

-- Spell burst read as a rate (#330, games 114-115; the flaw #351 found in its pick-off read, PickOffRules.ToKill on
-- that PR's branch, written here again because #351 is not on main). toKill was health / (estimate / 3): the estimate
-- (GetEstimatedDamageToTarget(true, target, 3s)) counts our ready spells, and "/ 3" made that one-off burst a rate
-- kept up for the whole fight. Game 115 Leshrac on Night Stalker: t=631 `duel-take toKill=5.0 toDie=15.1`, then t=632
-- `duel-hold read=leave toKill=47.0 toDie=15.1` one second later (the spells cast, HP nearly unchanged); t=743-744 4.2
-- then 37.2. Now the burst (the estimate less ESTIMATE_SECONDS of attacks) counts once, and the health left after it
-- goes at the attack damage per second after the target's armour (DuelRules.AttackDps). The team read sums both
-- over the fighting allies. Unchanged: a target the estimate kills inside the window (health / (estimate / 3)), an
-- attack rate above the estimate's (no burst), and an unknown attack rate (nil: the old read).
-- Not split: toDie. The split can only lengthen it (the unsafe side), and the measured deaths of games 110-115 (Huskar
-- in lane, Bristleback, Riki) all came with a toDie that was already too long; toDieMeas caps it outside the lane.
-- Not covered (unverified): damage that keeps going after the cast (a toggle such as Leshrac's Pulse Nova, an aura, a
-- damage over time) counts once in the burst, not at its rate; the lines log teamDpsMeas= (the target's measured
-- HP loss) next to atk= to show it.
DuelRules.ESTIMATE_SECONDS = 3
-- Seconds to take health: estimate over ESTIMATE_SECONDS (attacks plus the ready spells), attackDps the attack damage
-- per second against the target (nil: unknown). Returns toKill and the burst (nil when attackDps is nil).
function DuelRules.ToKill(health, estimate, attackDps)
	local window = DuelRules.ESTIMATE_SECONDS
	health = health or 0
	estimate = math.max(0, estimate or 0)
	local inWindow = health / math.max(1, estimate / window)
	if attackDps == nil then
		return inWindow, nil
	end
	attackDps = math.max(0, attackDps)
	local burst = math.max(0, estimate - attackDps * window)
	if estimate >= health then
		return inWindow, burst
	end
	return math.max(inWindow, (health - burst) / math.max(1, attackDps)), burst
end

-- from's attack damage per second against to, after to's armour (GetActualIncomingDamage, physical, over
-- GetSecondsPerAttack: the same read as hero_alchemist.lua's hit count). nil when the read fails or is not positive
-- (a 0 would read as a fight that never ends: every bot would leave).
function DuelRules.AttackDps(from, to)
	local ok, dps = pcall(function()
		local hit = to:GetActualIncomingDamage(from:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
		return hit / math.max(0.1, from:GetSecondsPerAttack())
	end)
	if ok and type(dps) == "number" and dps > 0 then
		return dps
	end
	return nil
end

-- The solo why=loses leave against the HP the bot really lost (#325, live game 089efa0 = match 9172492127, 30:00). The
-- maintainer's Weaver at 51% HP was rooted by Naga Siren, and Naga at 95% HP left:
-- `duel-leave why=loses target=weaver hp=0.95 targetHp=0.51 toKill=6.8 toDie=3.3 allies=1 ... toDieMeas=88.8`. The
-- leave reads the estimate (GetEstimatedDamageToTarget over 3 s, the enemy's ready spells in it, divided by 3 as a
-- rate: toDie is not split the way toKill is, DuelRules.ToKill); the measured time only caps it when shorter. Not
-- changed: whether the measured read should overrule the estimate is the maintainer's call (it lags a burst that has
-- not landed yet: game 115 Riki, game 122 Templar Assassin). Logged once per new why=loses leave ([SHy-FIGHT]
-- duel-loses-read): read= est (nothing measured) | meas-agrees | est-off (the measured time EST_OFF_RATIO times the
-- estimate or more), and toDieSplit= (the enemy's burst counted once, then its attack rate after our armour, as for
-- toKill) next to enemyEst= / enemyAtk=, so the next games show which part of the estimate made the short toDie.
-- 3 is the ratio named on the issue card, a choice, not game data.
DuelRules.EST_OFF_RATIO = 3
-- toDie: the leave read's (already capped by toDieMeas when that is shorter); toDieMeas: nil or <= 0 when unknown.
function DuelRules.LosesRead(toDie, toDieMeas)
	if toDie == nil or toDieMeas == nil or toDieMeas <= 0 then
		return "est"
	end
	if toDieMeas >= toDie * DuelRules.EST_OFF_RATIO then
		return "est-off"
	end
	return "meas-agrees"
end

-- The leaves that end a held take at once (DuelRules.Keep) and are lifted over Valve's attack 0.95 at any HP for their
-- whole LEAVE_KEEP (DuelRules.LeaveLift): the bot dies before the hold would run out.
DuelRules.DYING_LEAVES = { ["team-dying"] = true, ["meas-dying"] = true, ["meas-loses"] = true }

-- The fog count (#330, games 213 / 215; fog_fight_rules.lua): enemy heroes the team knows are near the target but
-- that are not in the bot's duel list (seen farther out, last seen near, a cast reported near, gathered at the Roshan
-- pit). Game 213 t=1733: Sniper `duel-team-stay target=bloodseeker toDie=4.7 allies=3` with all five Radiant heroes
-- alive and four in sight at t=1735; Riki 0.69 -> 0.16 HP in a second, all three dead by t=1741. Game 215 t=4582:
-- Pudge `duel-take why=team-wins target=wisp allies=2 toDie=39.7` beside Radiant's five at the Roshan pit, dead at
-- t=4588. After the laning stage (the lane has its own lane-missing read), with fogOthers such heroes:
--   fog-outnumbered  our fighting heroes (allies) two or more fewer than the target and them: a leave, whatever the
--                    read; one fewer: a leave unless the read is a take
--   fog-even         as many, or one fewer with a take read: no verdict (no attack order into a fight the read did not
--                    see; our side counts only the allies fighting within ALLY_RADIUS of the target, theirs everyone
--                    known near, so one fewer may be a real even fight)
--   fog-loses        as many, and the read is lost: a leave (where it was a team stay)
-- Not when the target dies within FOG_KILL_SECONDS (a kill that lands before the others can matter). Both leaves end a
-- held take at once (Keep), except a clear take inside its CLEAR_HOLD_SECONDS (DuelRules.ClearHold), and are lifted to
-- LOW_DESIRE for their LEAVE_KEEP (LeaveLift): the bots that died in game 213 were in push_bot at 0.86, over the plain
-- leave lift of 0.75. 2s is a choice, not game data.
DuelRules.FOG_LEAVES = { ["fog-outnumbered"] = true, ["fog-loses"] = true }
DuelRules.FOG_KILL_SECONDS = 2

-- A clear take holds against the fog count for a moment (#325, game 272; the maintainer accepted the default on
-- 2026-12-29, Q36; it changes the game 213 rule above that a fog leave ends a take at once). Game 272 t=1107 Undying
-- on Techies (0.80) and t=3397 Terrorblade on Io (0.99): `duel-fog-weight clear=true` and `duel-take`, then
-- `duel-leave why=fog-outnumbered` 1-2 s later, no kill. From game 270 on, 74 of 377 clear takes flipped to a fog
-- leave within 3 s; those got the kill within 10 s 23 times (31%), the 303 kept ones 191 times (63%), and the bot died
-- within 10 s in 5 (7%) against 16 (5%). A take is marked clear (held.clearAt, held.fogNames: the fog count's heroes
-- then) on the first take read that is RetreatRules.ClearTake. For CLEAR_HOLD_SECONDS from that mark (not renewed) a
-- fog-outnumbered / fog-loses leave or a fog-even read on the same target keeps the take, unless the fog count has a
-- hero that was not in it at the mark (new-fog) or our HP fell REVISIT_DROP since the take began (hp). fog-even is
-- held too: it ends the take, and the fog leave a moment later would find nothing to hold. A take with no fog hero at
-- the mark never holds: any fog leave brings a new one. The dying leaves (DYING_LEAVES) still end it at once.
-- 2 s is the decision's number.
DuelRules.CLEAR_HOLD_SECONDS = 2
-- Pure: "hold" (keep the take), or why not: "new-fog" | "hp" | "expired" | "target"; nil when held is no marked take.
-- newFog: the first fog hero not in held.fogNames (nil: none).
function DuelRules.ClearHold(held, now, hp, target, newFog)
	if held == nil or held.verdict ~= "take" or held.clearAt == nil then
		return nil
	end
	if now - held.clearAt > DuelRules.CLEAR_HOLD_SECONDS then
		return "expired"
	end
	if target ~= nil and not DuelRules.SameHero(held.target, target) then
		return "target"
	end
	if newFog ~= nil then
		return "new-fog"
	end
	if hp <= (held.hp or 1) - DuelRules.REVISIT_DROP then
		return "hp"
	end
	return "hold"
end
-- Pure: the hero names of the fog count's "name:source,..." list (FogFightRules.Count heroes; "-" or nil: none) as a
-- set.
function DuelRules.FogNames(heroes)
	local names = {}
	for name in string.gmatch(heroes or "", "([^,:]+):[^,]*") do
		names[name] = true
	end
	return names
end
-- Pure: the first hero of the list that is not in names (nil: none, or names nil: no mark).
function DuelRules.FogNewHero(names, heroes)
	if names == nil then
		return nil
	end
	for name in string.gmatch(heroes or "", "([^,:]+):[^,]*") do
		if not names[name] then
			return name
		end
	end
	return nil
end

-- The others by HP (DuelRules.FogClearTake; maintainer, 2026-12-27, PR #330: "1 vs 3 low HP enemies should be
-- triple kill. should we not check by head count but also average/total health?"). s.fogWeight is the others' HP sum
-- (fog_fight_rules.lua FogFightRules.HpWeight: a seen or lastseen hero by its last sample's HP share, anything unread
-- by 1):
--   - a clear take (RetreatRules.ClearTake: the target dies in CLEAR_TAKE_SECONDS or less and the bot lasts
--     CLEAR_TAKE_RATIO times that) against others that are hurt (fogWeight at least FOG_HURT_MARGIN under their head
--     count) and weigh less than our fighting heroes (fogWeight < allies) gets no fog read: the read below decides (a
--     take). The duel's toDie counts the target's damage only, so the others' weight is the guard: full-HP others
--     count as the head count did (one against a lone bot: fog-even; two of ours against the target and one: fog-even).
--   - otherwise the fog rules above count whole heroes from the weight (FogFightRules.Heads: a part of 0.4 or more is
--     a hero), so others with no HP read count as before.
-- Live game bebd18b t=1768: Terrorblade (55%) `duel-leave why=fog-outnumbered target=dazzle targetHp=0.45 toKill=2.1
-- toDie=15.4 allies=1 fog=naga_siren:lastseen,earthshaker:seen` (Earthshaker 0.77, Naga under 0.3). With Naga's own
-- sample she is dropped as low and Earthshaker weighs 0.77 < 1: a take. With her HP unread (1 + 0.77): the leave as
-- before. 0.1 is a choice.
DuelRules.FOG_HURT_MARGIN = 0.1
-- heads: the fog count's heroes (s.fogOthers; nil: no head gate).
function DuelRules.FogClearTake(toKill, toDie, fogWeight, allies, heads)
	if fogWeight == nil or fogWeight >= (allies or 1) then
		return false
	end
	if heads ~= nil and fogWeight > heads - DuelRules.FOG_HURT_MARGIN then
		return false
	end
	return RetreatRules.ClearTake(toKill, toDie)
end

-- Finish a ruptured target (maintainer's decision, 2026-12-24, PR #330 question 2): a target under Bloodseeker's Rupture
-- that is within RUPTURE_FINISH_HITS of the bot's own hits of dying may be finished even with fogged or last-seen
-- enemies near. Moving under Rupture costs it HP (45/50/55% of the distance moved, pure, for 7/9/11 s:
-- scripts/npc/heroes/npc_dota_hero_bloodseeker.txt, bloodseeker_rupture), so the chase is short. Game 242, 14:36
-- (t=863-875): Bloodseeker left a ruptured Shadow Demon (`duel-leave why=fog-outnumbered ... fog=death_prophet:lastseen,
-- earthshaker:cast-vis`) and Shadow Demon got away at 10% HP. The modifier name is the game's
-- (`DOTA_Tooltip_modifier_bloodseeker_rupture`, resource/localization/abilities_english.txt of the 2026-12-11 game files;
-- the game 242 `[SHy-HOLDSTILL] shadow_demon why=rupture` lines read it at runtime). 2 hits is the decision's number.
-- The fog block of DuelRules.Verdict (s.ruptureFinish) and the retreat's FinishKillExempt (mode_retreat_generic.lua,
-- the outnumbered leave) read it; the normal read still decides, so a bot that dies first still leaves.
DuelRules.RUPTURE_MODIFIER = "modifier_bloodseeker_rupture"
DuelRules.RUPTURE_FINISH_HITS = 2
-- Modifiers that keep a target alive through the hits (the list Fu.IsOneAutoAttackKill uses).
DuelRules.NO_DEATH_MODIFIERS = {
	"modifier_abaddon_borrowed_time",
	"modifier_dazzle_shallow_grave",
	"modifier_oracle_false_promise_timer",
	"modifier_item_aeon_disk_buff",
}
-- Pure: the bot's hits the target needs (health / hitDamage, rounded up) when it is ruptured and needs
-- RUPTURE_FINISH_HITS or fewer; nil otherwise or when a value is missing.
function DuelRules.RuptureFinishHits(ruptured, health, hitDamage)
	if not ruptured or health == nil or health <= 0 or hitDamage == nil or hitDamage <= 0 then
		return nil
	end
	local hits = math.ceil(health / hitDamage)
	if hits <= DuelRules.RUPTURE_FINISH_HITS then
		return hits
	end
	return nil
end
-- The read on the handles: the hits (1 or 2), or nil when the target is an illusion, is not ruptured, can't be hurt by
-- a hit now (invulnerable, attack immune, a NO_DEATH_MODIFIERS buff) or needs more hits. The hit is the bot's attack
-- damage after the target's armour (GetActualIncomingDamage, physical: the read of Fu.IsOneAutoAttackKill).
function DuelRules.RuptureFinishRead(bot, target)
	local ok, hits = pcall(function()
		if target == nil or target:IsNull() or not target:IsAlive() or target:IsIllusion() then
			return nil
		end
		if not target:HasModifier(DuelRules.RUPTURE_MODIFIER) or target:IsInvulnerable() or target:IsAttackImmune() then
			return nil
		end
		for _, name in ipairs(DuelRules.NO_DEATH_MODIFIERS) do
			if target:HasModifier(name) then
				return nil
			end
		end
		local hit = target:GetActualIncomingDamage(bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
		return DuelRules.RuptureFinishHits(true, target:GetHealth(), hit)
	end)
	if ok then
		return hits
	end
	return nil
end

-- A gap frame (no hero hit in 2s, the held hero the only one near) that keeps a held take while the bot's measured
-- toDie is under MEAS_DYING_SECONDS, outside the laning stage: a leave (why=meas-dying). Game 114 t=2269-2271: Outworld
-- Destroyer (0.95 -> 0.82), Spirit Breaker (0.97 -> 0.86) and Ogre Magi printed `duel-gap held=take kept=take hit=false`
-- while Bristleback was killing them. Returns true when the held take should turn into that leave.
function DuelRules.GapDying(heldVerdict, gapWhy, toDieMeas, laning)
	return heldVerdict == "take"
		and gapWhy == "kept"
		and not laning
		and toDieMeas ~= nil
		and toDieMeas < DuelRules.MEAS_DYING_SECONDS
end

-- s: { enemiesNear, towerOnUs, myHealth, enemyHealth, myDps, enemyDps, allies (our heroes near the target, the bot
-- included), teamDps (their damage per second, the bot's included), hp (the bot's HP ratio), laning (in the laning
-- stage, DuelRules.InLane), laneOthers (in the laning stage: other enemy heroes within LANE_SECOND_RADIUS),
-- toDieMeas / teamDpsMeas (measured, see MEAS_DYING_SECONDS above; nil when unknown), myAtk / teamAtk (attack damage
-- per second against the target, the bot's and the fighting team's with the bot's; nil when unknown: the old read,
-- DuelRules.ToKill), and in the laning stage (game 186 fix, DuelRules.LaneLeave): towerNear, hpDrop, stunnedWithAlly,
-- ourCreeps; ruptureFinish (the target is ruptured and within RUPTURE_FINISH_HITS: no fog leave; nil: the old read);
-- fogOthers (the fog count's heroes) and fogWeight (their HP sum, DuelRules.FogClearTake; nil: the head count) }.
-- Returns verdict ("take" | "leave" | nil), why, timeToKill, timeToDie (both after the measured caps), and the burst
-- and attack rate the toKill used (nil when the attack rate is unknown).
function DuelRules.Verdict(s)
	if (s.enemiesNear or 0) ~= 1 then
		return nil, "not-1v1"
	end
	-- In the laning stage a lost read under the tower is a leave (game 186 fix, DuelRules.LaneLeave why=lane-tower):
	-- the read goes on below; any other read there gives no verdict, as before.
	if s.towerOnUs and not s.laning then
		return nil, "tower"
	end
	local team = (s.allies or 1) >= 2
	-- The measured caps (games 114-115): outside the laning stage only.
	local toDieMeas = not s.laning and s.toDieMeas or nil
	local teamDpsMeas = not s.laning and s.teamDpsMeas or nil
	local teamRead = team and (s.hp or 1) >= DuelRules.LEAVE_ALONE_HP
	-- Our damage: the bot's, or the team's when that is more (the bot's is part of it).
	local killDps, killAtk = s.myDps or 0, s.myAtk
	if teamRead and (s.teamDps or 0) > killDps then
		killDps, killAtk = s.teamDps, s.teamAtk
	end
	local toKill, burst = DuelRules.ToKill(s.enemyHealth, killDps * DuelRules.ESTIMATE_SECONDS, killAtk)
	-- The team's damage is capped by the target's measured HP loss (games 114-115).
	if teamRead and teamDpsMeas ~= nil then
		toKill = math.max(toKill, (s.enemyHealth or 0) / math.max(1, teamDpsMeas))
	end
	local toDie = (s.myHealth or 0) / math.max(1, s.enemyDps or 0)
	if toDieMeas ~= nil and toDieMeas < toDie then
		toDie = toDieMeas
	end
	if s.towerOnUs and not (toDie < toKill and not teamRead) then
		return nil, "tower", toKill, toDie, burst, killAtk
	end
	-- The fog count (FOG_LEAVES above): outside the laning stage only. Not for a ruptured target within
	-- RUPTURE_FINISH_HITS (s.ruptureFinish, 2026-12-24 decision): the read below decides.
	local fogOthers = not s.laning and (s.fogOthers or 0) or 0
	-- By HP (DuelRules.FogClearTake above): whole heroes from the others' HP sum, and no fog read at all for a clear
	-- take against others weighing less than our heroes. s.fogWeight nil: the head count, as before.
	local fogWeight = s.fogWeight
	if fogOthers > 0 and fogWeight ~= nil then
		if DuelRules.FogClearTake(toKill, toDie, fogWeight, s.allies, fogOthers) then
			fogOthers = 0
		else
			fogOthers = FogFightRules.Heads(fogWeight)
		end
	end
	if fogOthers > 0 and toKill > DuelRules.FOG_KILL_SECONDS and not s.ruptureFinish then
		local foes = 1 + fogOthers
		local allies = s.allies or 1
		local wins = toKill <= toDie * DuelRules.TAKE_MARGIN
		if allies < foes - 1 or allies == foes - 1 and not wins then
			return "leave", "fog-outnumbered", toKill, toDie, burst, killAtk
		end
		if allies == foes - 1 or allies == foes and wins then
			return nil, "fog-even", toKill, toDie, burst, killAtk
		end
		if allies == foes and toDie < toKill then
			return "leave", "fog-loses", toKill, toDie, burst, killAtk
		end
	end
	if toKill <= toDie * DuelRules.TAKE_MARGIN then
		return "take", team and "team-wins" or "wins", toKill, toDie, burst, killAtk
	end
	if toDie < toKill then
		if teamRead then
			if toDie < DuelRules.TEAM_DYING_SECONDS then
				return "leave", "team-dying", toKill, toDie, burst, killAtk
			end
			if toDieMeas ~= nil and toDieMeas < DuelRules.MEAS_DYING_SECONDS then
				return "leave", "meas-dying", toKill, toDie, burst, killAtk
			end
			if
				toDieMeas ~= nil
				and teamDpsMeas ~= nil
				and toDieMeas < DuelRules.MEAS_LOSES_SECONDS
				and toDieMeas < (s.enemyHealth or 0) / math.max(1, teamDpsMeas)
			then
				return "leave", "meas-loses", toKill, toDie, burst, killAtk
			end
			return nil, "team", toKill, toDie, burst, killAtk
		end
		if s.laning then
			local danger = DuelRules.LaneDanger(s.hp, toDie, s.laneOthers)
				or DuelRules.LaneLeave({
					hp = s.hp,
					toDieMeas = s.toDieMeas,
					towerNear = s.towerOnUs or s.towerNear,
					hpDrop = s.hpDrop,
					stunnedWithAlly = s.stunnedWithAlly,
					ourCreeps = s.ourCreeps,
				})
			-- Game 188 fix (DuelRules.LaneLoses): badly lost, creep aggro on us, or a hero out of sight. It reads the
			-- estimated time to die: a short measured burst at high HP stays a trade (game 106 decision; the measured time
			-- counts under LANE_MEAS_HP through LaneLeave why=lane-meas).
			danger = danger
				or DuelRules.LaneLoses({
					toKill = toKill,
					toDie = toDie,
					hp = s.hp,
					creepHitters = s.creepHitters,
					missing = s.laneMissing,
				})
			-- The time to die read out (the edge, the logs): the measured one when it is shorter (game 186 fix).
			if s.toDieMeas ~= nil and s.toDieMeas > 0 and s.toDieMeas < toDie then
				toDie = s.toDieMeas
			end
			if danger == nil then
				return nil, "lane-trade", toKill, toDie, burst, killAtk
			end
			return "leave", danger, toKill, toDie, burst, killAtk
		end
		return "leave", "loses", toKill, toDie, burst, killAtk
	end
	return nil, "even", toKill, toDie, burst, killAtk
end

-- The Aegis carrier's lost duel (#503): live game 5282e6b, 70:25, Radiant's Bloodseeker held the Aegis and printed
-- `duel-leave why=loses target=huskar hp=0.44 targetHp=0.40 toKill=4.0 toDie=3.7`, a near-even duel left with a second
-- life in hand. A why=loses leave of a bot that holds the Aegis becomes no verdict (why=aegis-fight: the fight goes on,
-- no lift) when RetreatRules.AegisFight says the kill fits the Aegis time to die (toDie x 2 + 5). Only why=loses: the
-- team and measured dying leaves and the lane leaves are unchanged. No "take" either: the defend mode would start a
-- new attack on it.
--   verdict, why, toKill, toDie   DuelRules.Verdict's answer; hasAegis: the bot holds item_aegis
--   allies   our fighting heroes near the target, the bot counted; enemies: enemy heroes near (1 in a duel)
-- Returns the verdict, its why and the Aegis time to die (nil when the rule did not apply).
function DuelRules.AegisLeave(verdict, why, hasAegis, toKill, toDie, allies, enemies)
	if verdict ~= "leave" or why ~= "loses" or not hasAegis then
		return verdict, why, nil
	end
	local stay, _, toDieAegis = RetreatRules.AegisFight(toKill, toDie, allies, enemies)
	if stay then
		return nil, "aegis-fight", toDieAegis
	end
	return verdict, why, toDieAegis
end

-- A verdict is kept VERDICT_HOLD_SECONDS after its last agreeing read (game 102 fix; the retreat hold keeps its own 2s,
-- HOLD_SECONDS). Inside it a different read replaces it only on a real change: our HP fell REVISIT_DROP, another
-- hero, a why=team-dying leave, or the read moved READ_MOVE against the held verdict on the side that counts:
--   held take:  toDie fell by READ_MOVE or more (the enemy hits harder, or we got weaker)
--   held leave: toKill fell by READ_MOVE or more (the enemy got low, or allies joined)
-- toKill rising does not end a take, and toDie rising does not end a leave. Game 102: zuus t=137 take (toKill 8.9,
-- toDie 14.0) > t=139 leave (19.1, 13.9: an ally went from attack to its lane mode) > t=144 take; keeper t=1220 take
-- (2.4, 4.6) > t=1222 leave (19.9, 5.1: spells spent, at 96% HP against a Lina at 65%). toDie stayed flat in both,
-- and toKill moved by 115% and 730%: a "30% on either side" rule would have let both flips through.
DuelRules.VERDICT_HOLD_SECONDS = 3
DuelRules.READ_MOVE = 0.3

-- Keep a verdict: held { verdict, at, hp, target, toKill, toDie } from earlier, the new read (verdict, its why, its
-- toKill and toDie; nil when there is no read). Returns the verdict to use, whether it is the held one, and why the
-- held one was replaced (nil when kept or none was held): team-dying | meas-dying | meas-loses | expired | hp | target |
-- danger | kill-near | fog-even. A new why=team-dying, meas-dying or meas-loses leave (DYING_LEAVES), or a
-- fog-outnumbered or fog-loses leave (FOG_LEAVES), replaces a held take or nil at once: the hold would outlast the time
-- the bot has left. A fog-even read (no verdict) ends a held take. Both fog cases keep a clear take inside its
-- CLEAR_HOLD_SECONDS (DuelRules.ClearHold; newFog: the first fog hero not known at its mark, nil: none). The 4th return
-- value is ClearHold's answer when a fog read met a held take (nil otherwise).
function DuelRules.Keep(held, now, hp, verdict, target, why, toKill, toDie, newFog)
	if held == nil or held.verdict == nil then
		return verdict, false, nil
	end
	if DuelRules.DYING_LEAVES[why] and held.verdict ~= "leave" then
		return verdict, false, why
	end
	-- A fog leave, or a fog-even read (see FOG_LEAVES) on a held take, ends it at once: the take was read before the
	-- others were known. A clear take holds CLEAR_HOLD_SECONDS first (DuelRules.ClearHold).
	if DuelRules.FOG_LEAVES[why] and held.verdict ~= "leave" or why == "fog-even" and held.verdict == "take" then
		local clearHold = DuelRules.ClearHold(held, now, hp, target, newFog)
		if clearHold == "hold" then
			return held.verdict, true, nil, clearHold
		end
		return verdict, false, why, clearHold
	end
	if now - held.at > DuelRules.VERDICT_HOLD_SECONDS then
		return verdict, false, "expired"
	end
	if hp <= held.hp - DuelRules.REVISIT_DROP then
		return verdict, false, "hp"
	end
	-- A support's held leave: any hero near at its leave read (DuelRules.HeldFoe).
	if target ~= nil and not DuelRules.HeldFoe(held, target) then
		return verdict, false, "target"
	end
	if verdict == held.verdict then
		-- An agreeing read restarts the hold (held.at; the hp / toKill / toDie it compares with stay those of the first
		-- read), so a different read must last VERDICT_HOLD_SECONDS after the last agreeing one to replace it.
		held.at = now
		-- The kill time of the newest read, for DuelRules.LaneCreepCap: live game 71cae08 t=528, Bloodseeker at 83% HP
		-- turned away from a Sniper near death under 3 creeps on the 3.2 s of a read 2 s before (the limit is 3 s), and
		-- came back at t=529 when a new read said 2.8 s.
		held.killNow = toKill
	else
		local keep = 1 - DuelRules.READ_MOVE
		if held.verdict == "take" and toDie ~= nil and held.toDie ~= nil and toDie <= held.toDie * keep then
			return verdict, false, "danger"
		end
		if held.verdict == "leave" and toKill ~= nil and held.toKill ~= nil and toKill <= held.toKill * keep then
			return verdict, false, "kill-near"
		end
	end
	return held.verdict, true, nil
end

-- A frame that gives no 1-v-1 read (no hero hit the bot in 2s, or not exactly one enemy hero near) used to clear the
-- held verdict (game 103 fix, PR #330 item 22): Keeper of the Light t=1187 duel-take on Lina, t=1188 duel-hold
-- kept=take, then one frame with a second enemy cleared it and the next 1-v-1 read printed duel-leave prev=- (toDie 7.1
-- against the held 9.5: inside READ_MOVE, so the hold would have kept the take). Now such a gap frame keeps the hold
-- until it runs out (held.at is not renewed by a gap) or the target changes:
--   expired / hp: VERDICT_HOLD_SECONDS since the last agreeing read, or our HP fell REVISIT_DROP: cleared
--   none-near:    no enemy hero near: no verdict this frame, the hold stays (paused)
--   target:       the held hero is not among the enemy heroes near: cleared
--   outnumbered:  2+ enemy heroes near: a held leave is returned, a held take is not (the take read was 1-v-1; the
--                 defend mode would attack into two): no verdict this frame, the hold stays (paused)
--   kept:         one enemy hero, the held one, no hit in 2s: the held verdict is returned
-- held: as Keep. enemyCount: enemy heroes near (DuelRules.RADIUS); heldNear: the held hero is one of them (for a
-- support's held leave, any hero near at its leave read: DuelRules.HeldFoe).
-- Returns the verdict for this frame (nil: none), whether to clear the hold, and the why.
function DuelRules.GapKeep(held, now, hp, enemyCount, heldNear)
	if held == nil or held.verdict == nil then
		return nil, false, nil
	end
	if now - held.at > DuelRules.VERDICT_HOLD_SECONDS then
		return nil, true, "expired"
	end
	if hp <= held.hp - DuelRules.REVISIT_DROP then
		return nil, true, "hp"
	end
	if (enemyCount or 0) == 0 then
		return nil, false, "none-near"
	end
	if not heldNear then
		return nil, true, "target"
	end
	if enemyCount >= 2 then
		if held.verdict == "leave" then
			return "leave", false, "outnumbered"
		end
		return nil, false, "outnumbered"
	end
	return held.verdict, false, "kept"
end

-- The retreat hold after a drop: held { d, at } is the last retreat desire of 0.5+ while retreat was active.
-- A hold starts on a drop under 80% of it within HOLD_SECONDS of `at`, when a hero hit the bot in the last 1.5s
-- (stillHit) or the duel read says leave (leave). Once started it lasts HOLD_SECONDS from its start, hit or not
-- (held.startedAt, kept on `held`). Game 100, death_prophet t=145-146: duel-leave, retreat-hold held=1.04, and one
-- second later attack 0.95 won back (no hero hit in the last 1.5s); 6 [SHy-FLIP] windows like it with one enemy near.
-- A desire back over 80% of the held one ends the hold. The caller ends it on a "take" and while rooted.
function DuelRules.RetreatHold(held, now, desire, stillHit, leave)
	if held == nil then
		return desire, false
	end
	if desire >= held.d * 0.8 then
		held.startedAt = nil
		return desire, false
	end
	if held.startedAt ~= nil then
		if now >= held.startedAt and now - held.startedAt <= DuelRules.HOLD_SECONDS then
			return held.d * 0.95, true
		end
		return desire, false
	end
	if now - held.at > DuelRules.HOLD_SECONDS or not (stillHit or leave) then
		return desire, false
	end
	held.startedAt = now
	return held.d * 0.95, true
end

-- Game 188 fix (#330 item 1): a lane retreat under 0.5 was never held (RetreatHold keeps 0.5+ only), so in lane it
-- flipped with the laning mode (0.25-0.33) every second with one enemy hero near: 40 laning <> retreat flips, e.g.
-- `[SHy-FLIP] t=205 crystal_maiden hp=0.29 enemies=1 modes=retreat:0.34@187>laning:0.30@189>retreat:0.41@200>
-- laning:0.30@201>retreat:0.40@202>laning:0.30@202>retreat:0.40@204`; Lion t=163 (retreat 0.30-0.31 against laning
-- 0.25-0.26), Wraith King t=173, Sniper t=385. In the laning stage, with a seen enemy hero within LANE_SECOND_RADIUS,
-- a retreat of LANE_HOLD_MIN or more that is the active mode was kept 3 s after it last won on its own, unless our
-- HP share was back LANE_HOLD_HP_GAIN above the lowest it had in that retreat (game 189 changed the ends, below).
-- Game 189 fix (#330 item 70: 79 laning <> retreat flip pairs against 40, with 168 hold lines). The 3 s hold ran
-- out and the next light retreat won again a few seconds later: Mars t=254-261 `lane-retreat-hold desire=0.00
-- held=0.33`, `-end why=expired` at t=257, laning, retreat again at t=261; CM t=310-327 flipped every 3-4 s at 34% HP
-- with no enemy hero in sight (no hold at all: it needed one near). Now:
--   - the hold has no 3 s timer: it ends when our HP share is back LANE_HOLD_HP_GAIN above its lowest in the hold
--     (why=hp), when no enemy hero is near and our HP share is LANE_SECOND_HP or more (why=gone), or after
--     LANE_HOLD_MAX seconds at LANE_SECOND_HP or more, LANE_HOLD_LOW_MAX under it (why=cap);
--   - under LANE_SECOND_HP it also holds with no enemy hero near (CM t=327);
--   - after a hold ends, a new light retreat (under LANE_REENTER_DESIRE) at LANE_SECOND_HP or more is kept under
--     laning (LANE_REENTER_CAP) for LANE_REENTER_SECONDS (why=reenter), so laning gets its turn without a flip back.
-- held: { d, at, hp, start } while holding, { ended } after a hold ended, or nil; s: { now, desire, retreatActive, hp,
-- enemyNear, inLane }. Returns the desire, the new held and why (hold | hp | gone | cap | reenter | nil). The values are
-- choices, not game data.
DuelRules.LANE_HOLD_HP_GAIN = 0.05
DuelRules.LANE_HOLD_MIN = 0.25
DuelRules.LANE_HOLD_MAX = 5
DuelRules.LANE_HOLD_LOW_MAX = 15
DuelRules.LANE_REENTER_SECONDS = 4
DuelRules.LANE_REENTER_DESIRE = 0.5
DuelRules.LANE_REENTER_CAP = 0.15
function DuelRules.LaneRetreatHold(held, s)
	local low = (s.hp or 1) < DuelRules.LANE_SECOND_HP
	if not s.inLane then
		return s.desire, nil, held ~= nil and held.d ~= nil and "gone" or nil
	end
	if held ~= nil and held.d ~= nil then
		if not s.enemyNear and not low then
			return s.desire, { ended = s.now }, "gone"
		end
		if s.hp >= held.hp + DuelRules.LANE_HOLD_HP_GAIN then
			return s.desire, { ended = s.now }, "hp"
		end
		local cap = (held.hp < DuelRules.LANE_SECOND_HP) and DuelRules.LANE_HOLD_LOW_MAX or DuelRules.LANE_HOLD_MAX
		if s.now - (held.start or held.at) > cap then
			return s.desire, { ended = s.now }, "cap"
		end
		if s.desire < held.d then
			return held.d, held, "hold"
		end
		return s.desire, { d = s.desire, at = s.now, hp = math.min(held.hp, s.hp), start = held.start or held.at }, nil
	end
	if
		held ~= nil
		and held.ended ~= nil
		and s.now - held.ended < DuelRules.LANE_REENTER_SECONDS
		and not low
		and s.desire < DuelRules.LANE_REENTER_DESIRE
		and s.desire > DuelRules.LANE_REENTER_CAP
	then
		return DuelRules.LANE_REENTER_CAP, held, "reenter"
	end
	if held ~= nil and held.ended ~= nil and s.now - held.ended >= DuelRules.LANE_REENTER_SECONDS then
		held = nil
	end
	if s.retreatActive and s.desire >= DuelRules.LANE_HOLD_MIN and (s.enemyNear or low) then
		return s.desire, { d = s.desire, at = s.now, hp = s.hp, start = s.now }, nil
	end
	return s.desire, held, nil
end

-- The "leave" lift (game 098: 11 [SHy-FLIP] windows of 6+ changes with one enemy near showed retreat:0.75 for about
-- a second between laning or attack, against 1 in game 097; earth_spirit t=109-124 flipped laning/retreat 8 times at
-- 65% HP). A leave now lasts LEAVE_KEEP seconds after its last "leave" read, hit or not, and a "take" ends it.
-- Before LANING_SECONDS a leave at 60%+ HP was not lifted (lane trades: lina t=246 at 96%, death_prophet t=602 at
-- 93%); the game 106 decision below replaced that rule. Under LOW_HP the lift is LOW_DESIRE, over Valve's attack
-- mode at 0.95 (huskar t=1155-1165 at 20%: attack 0.95 / retreat 0.75 six times). A why=team-dying leave (the team read, dead
-- in under 2s) is lifted to LOW_DESIRE at any HP and game time, for its whole LEAVE_KEEP (highUntil); so are the
-- measured meas-dying and meas-loses leaves (games 114-115, DYING_LEAVES).
-- A leave read under HIGH_LEAVE_HP whose toDie is under its toKill (it dies first) is lifted to LOW_DESIRE for its
-- whole LEAVE_KEEP too (game 106, #330 item 1: Huskar t=494 `duel-leave why=loses hp=0.46 toKill=16.8 toDie=7.1`,
-- then attack 0.95 beat retreat 0.75 twice by t=495; 38 FLIP windows of 6+ changes with one enemy near).
-- Game 106 decision (#330, the laning stage, DuelRules.LaneDanger): before LANING_SECONDS only a danger leave
-- (why=lane-dying | lane-low | lane-outnumbered) is lifted, to LOW_DESIRE for its whole LEAVE_KEEP like team-dying
-- (at 0.75 it lost to Valve's attack 0.95: the item 1 flip). Any other leave before 10:00 is not lifted at any HP (the
-- old rule skipped it only at 60% HP or more); the duel read gives none, so this is a guard. So the t=494 Huskar leave
-- above (toDie 7.1) is now no leave and no lift in lane (unless a second enemy hero is within 1600: lane-outnumbered);
-- after 10:00 such a read still lifts to 0.96.
-- A leave read that dies first in under FAST_DIE_SECONDS (toDie < toKill and toDie < 4) is lifted to LOW_DESIRE for its
-- whole LEAVE_KEEP at any HP after 10:00 (game 122, #330: Templar Assassin t=2695 `duel-leave why=loses hp=1.00
-- toKill=9.5 toDie=2.5 lift=0.75` stayed in attack 0.88 to 14% HP and died at t=2704 to Death Prophet; 25 reads of that
-- game with toDie <= 3 s under toKill got only 0.75). 4 s is a choice, not game data.
-- s: { verdict, why, now, untilAt, highUntil, hp, toKill, toDie (the leave read's; nil when unknown) }. Returns desire
-- (nil: no lift), the new untilAt, the new highUntil.
DuelRules.LEAVE_KEEP = 3
DuelRules.LOW_HP = 0.4
DuelRules.LOW_DESIRE = 0.96
DuelRules.HIGH_LEAVE_HP = 0.5
DuelRules.FAST_DIE_SECONDS = 4
-- Game 189 fix: Mars t=414 `duel-leave why=lane-missing lift=0.96`, t=415 `duel-take why=wins` ended the lift a second
-- later and laning won (FLIP t=419: retreat 0.96 > laning 0.27 > retreat 0.39 > laning 0.30). In the laning stage a
-- take read inside a lifted lane leave's keep (highUntil) no longer ends it; it runs out after LEAVE_KEEP.
function DuelRules.LeaveLift(s)
	local untilAt, highUntil = s.untilAt, s.highUntil
	if s.verdict == "take" then
		if
			(s.now or 0) < DuelRules.LANING_SECONDS
			and highUntil ~= nil
			and untilAt ~= nil
			and s.now < highUntil
			and s.now < untilAt
		then
			return DuelRules.LOW_DESIRE, untilAt, highUntil
		end
		return nil, nil, nil
	end
	if s.verdict == "leave" then
		if DuelRules.DYING_LEAVES[s.why] or DuelRules.FOG_LEAVES[s.why] or DuelRules.LANE_LEAVES[s.why] then
			untilAt = s.now + DuelRules.LEAVE_KEEP
			highUntil = untilAt
		elseif (s.now or 0) < DuelRules.LANING_SECONDS then
			return nil, nil, nil
		else
			untilAt = s.now + DuelRules.LEAVE_KEEP
			if
				s.toDie ~= nil
				and s.toKill ~= nil
				and s.toDie < s.toKill
				and ((s.hp or 1) < DuelRules.HIGH_LEAVE_HP or s.toDie < DuelRules.FAST_DIE_SECONDS)
			then
				highUntil = untilAt
			end
		end
	end
	if untilAt == nil or s.now >= untilAt then
		return nil, nil, nil
	end
	if (s.hp or 1) < DuelRules.LOW_HP or highUntil ~= nil and s.now < highUntil then
		return DuelRules.LOW_DESIRE, untilAt, highUntil
	end
	return DuelRules.LEAVE_DESIRE, untilAt, highUntil
end

-- Game 189 fix (Lion's 4 lane deaths): the duel's lane-creeps leave (3+ enemy lane creeps on us) covers only the duel
-- read, not the fight modes. Lion t=430: attack 0.60-0.72 and team roam hunt-support/hero 0.64 with
-- `creep-aggro-hold creeps=7`, 0.64 -> 0.13 in 3 s; t=566: attack 0.91 at 74% HP with 6 creeps, 0.74 -> 0.07 in 5 s;
-- t=354: lane cover -> attack 0.77 with 5 creeps. Valve's attack mode (Lion's) has no script desire to cap, so in the
-- laning stage, while the active mode is a fight mode (LANE_CREEP_FIGHT_MODES) and LANE_CREEP_HITTERS or more enemy
-- lane creeps attack us, the retreat desire is lifted to LOW_DESIRE (over attack 0.95 and team roam) and kept
-- LEAVE_KEEP seconds after the last such read. Not while a held duel take kills its target within
-- LANE_CREEP_KILL_SECONDS (a kill worth the creep damage).
-- s: { now, inLane, fightMode, creepHitters, untilAt, takeToKill }. Returns the desire (nil: none) and the new untilAt.
DuelRules.LANE_CREEP_KILL_SECONDS = 3
function DuelRules.LaneCreepCap(s)
	local untilAt = s.untilAt
	if not s.inLane then
		return nil, nil
	end
	if s.takeToKill ~= nil and s.takeToKill <= DuelRules.LANE_CREEP_KILL_SECONDS then
		return nil, nil
	end
	if s.fightMode and (s.creepHitters or 0) >= DuelRules.LANE_CREEP_HITTERS then
		untilAt = s.now + DuelRules.LEAVE_KEEP
	end
	if untilAt ~= nil and s.now < untilAt then
		return DuelRules.LOW_DESIRE, untilAt
	end
	return nil, nil
end

local function Short(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

-- Enemy lane creeps within LANE_CREEP_RADIUS whose attack target is the bot.
local function CreepHitters(bot)
	local count = 0
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(DuelRules.LANE_CREEP_RADIUS, true) or {}) do
		if creep ~= nil and not creep:IsNull() and creep:IsAlive() and creep:GetAttackTarget() == bot then
			count = count + 1
		end
	end
	return count
end
DuelRules.LANE_CREEP_FIGHT_MODES = {
	[BOT_MODE_ATTACK] = "attack",
	[BOT_MODE_TEAM_ROAM] = "team_roam",
	[BOT_MODE_DEFEND_ALLY] = "defend_ally",
	[BOT_MODE_ROAM] = "roam",
}

-- The same hero: handles compared by player ID (a handle may not compare equal to itself between reads).
local function SameHero(a, b)
	if a == nil or b == nil then
		return false
	end
	if a == b then
		return true
	end
	local ok, same = pcall(function()
		return a:IsHero() and b:IsHero() and a:GetPlayerID() == b:GetPlayerID() and a:GetTeam() == b:GetTeam()
	end)
	return ok and same == true
end
DuelRules.SameHero = SameHero

-- An invulnerable target pauses the read (#330 item 54, game 121): Huskar t=1812 `duel-leave why=meas-loses
-- target=death_prophet targetHp=1.00 toKill=1915.0 teamDpsMeas=0` in the same second as Death Prophet's
-- `cyclone-end mod=modifier_eul_cyclone held=2.5` (her self-Eul's against Life Break): no damage lands on a cycloned
-- hero and her HP rose 0.82 -> 1.00 inside it (MeasuredLoss clamps a gain to 0), so the team "lost" a fight it won:
-- the four allies who stayed killed her at t=1815. While the target is invulnerable (IsInvulnerable) or cycloned
-- (modifier_eul_cyclone: seen in the game 121 line above; modifier_wind_waker: the name hero_state.lua uses, not yet
-- seen in a game log), its HP samples are dropped (a sample from before the pause would read the heal as 0 again)
-- and the read gives no new verdict (a held one is kept or runs out as usual, DuelRules.Keep); after the pause the
-- measure starts over and is unused until MEAS_TEAM_SPAN, so the first reads go on the estimate.
DuelRules.MEAS_PAUSE_MODIFIERS = { "modifier_eul_cyclone", "modifier_wind_waker" }
-- invulnerable: the target's IsInvulnerable(); modifier: the first MEAS_PAUSE_MODIFIERS name it has (nil: none).
-- Returns "invuln" when the read pauses, else nil.
function DuelRules.MeasPause(invulnerable, modifier)
	if invulnerable == true or modifier ~= nil then
		return "invuln"
	end
	return nil
end

-- The pause read of a target: returns why (nil: no pause) and the modifier name ("-" when only IsInvulnerable).
function DuelRules.TargetMeasPause(target)
	local modifier = nil
	for _, name in ipairs(DuelRules.MEAS_PAUSE_MODIFIERS) do
		local ok, has = pcall(function()
			return target:HasModifier(name)
		end)
		if ok and has == true then
			modifier = name
			break
		end
	end
	local okInv, invulnerable = pcall(function()
		return target:IsInvulnerable()
	end)
	local why = DuelRules.MeasPause(okInv and invulnerable == true, modifier)
	return why, why ~= nil and (modifier or "-") or nil
end

-- The target's HP samples for the team measure (games 114-115): kept per bot (bot._duelMeasTargetSamples, one every
-- RetreatRules.HP_SAMPLE_STEP over its HP_RATE_WINDOW), started over on another target. `target` must be seen (an
-- unseen hero's GetHealth is our wrapper's 666). paused (DuelRules.MeasPause): drop the samples and measure nothing.
-- Returns the target's HP and teamDpsMeas (nil until the samples span MEAS_TEAM_SPAN, and while paused).
local function SampleTarget(bot, target, now, paused)
	local okId, targetId = pcall(function()
		return target:GetPlayerID()
	end)
	targetId = okId and targetId or -1
	if bot._duelMeasTargetId ~= targetId then
		bot._duelMeasTargetId = targetId
		bot._duelMeasTargetSamples = nil
	end
	local targetHealth = target:GetHealth()
	if paused then
		bot._duelMeasTargetSamples = nil
		return targetHealth, nil
	end
	bot._duelMeasPauseKey = nil
	bot._duelMeasTargetSamples = RetreatRules.HpSample(bot._duelMeasTargetSamples, now, targetHealth)
	return targetHealth, DuelRules.MeasuredLoss(bot._duelMeasTargetSamples, now, targetHealth, DuelRules.MEAS_TEAM_SPAN)
end
DuelRules.SampleTarget = SampleTarget

-- [SHy-DUEL] meas-pause: when a pause starts (target or why changed) and at most every 3s per bot while it lasts.
local function LogMeasPause(bot, now, target, why, modifier, hp, kept)
	local key = tostring(why) .. ":" .. tostring(bot._duelMeasTargetId)
	if key == bot._duelMeasPauseKey and now < (bot._duelMeasPauseLogAt or -999) then
		return
	end
	bot._duelMeasPauseKey = key
	bot._duelMeasPauseLogAt = now + 3
	pcall(
		print,
		string.format(
			"[SHy-DUEL] t=%.0f %s meas-pause why=%s target=%s mod=%s hp=%.2f targetHp=%.2f kept=%s",
			now,
			Short(bot),
			why,
			Short(target),
			modifier or "-",
			hp,
			target:GetHealth() / math.max(1, target:GetMaxHealth()),
			tostring(kept or "-")
		)
	)
end

-- The game read for `bot`, once per think time: returns verdict, target (nil when none), why.
-- Estimated damage per second over 3 s (attacks and ready spells), 0 when the read fails.
local function EstimatedDps(from, to)
	local ok, damage = pcall(function()
		return from:GetEstimatedDamageToTarget(true, to, 3.0, DAMAGE_TYPE_ALL)
	end)
	return ok and type(damage) == "number" and damage / 3 or 0
end

-- The read of a laner with two or more enemy heroes near (DuelRules.LaneGang), at most every LANE_GANG_EVERY s: his
-- target is the one he (with the allies who fight it) kills first, of those in his reach, else of all. A leave is held
-- in bot._duelHeld like a duel's. Returns the target of a leave, or nil.
-- [SHy-FIGHT] t= <hero> lane-gang act=leave|stay why=lane-gang|kill|trade|held target= hp= targetHp= toKill= toDie=
-- toDieEst= toDieMeas= enemies= reach= allies= lane= prev= (on a change of act, else every 3 s): enemies= near, reach=
-- those that reach him, toDie= the time used (-1: none), why=held a trade read inside a support's held leave
-- (DuelRules.LaneGangSupportHeld).
local function LaneGangRead(bot, enemies, hp, toDieMeas, now, laneBy)
	local last = bot._laneGang
	if last ~= nil and now - last.at < DuelRules.LANE_GANG_EVERY then
		return last.target
	end
	local target, toKill, targetReached, allies = nil, nil, false, 1
	local theirDps, reach = 0, 0
	for _, enemy in ipairs(enemies) do
		if enemy:CanBeSeen() and enemy:GetMaxHealth() > 1 then
			local dist = GetUnitToUnitDistance(bot, enemy)
			if DuelRules.TakeInReach(dist, enemy:GetAttackRange()) then
				theirDps, reach = theirDps + EstimatedDps(enemy, bot), reach + 1
			end
			local dps, atk, count = EstimatedDps(bot, enemy), DuelRules.AttackDps(bot, enemy), 1
			for _, ally in ipairs(bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE) or {}) do
				if
					ally ~= nil
					and ally ~= bot
					and not ally:IsNull()
					and ally:IsAlive()
					and not ally:IsIllusion()
					and GetUnitToUnitDistance(ally, enemy) <= DuelRules.ALLY_RADIUS
					and DuelRules.AllyFights(ally:GetActiveMode(), SameHero(ally:GetAttackTarget(), enemy))
				then
					local allyAtk = DuelRules.AttackDps(ally, enemy)
					dps, count = dps + EstimatedDps(ally, enemy), count + 1
					atk = atk ~= nil and allyAtk ~= nil and atk + allyAtk or nil
				end
			end
			local kill = DuelRules.ToKill(enemy:GetHealth(), dps * DuelRules.ESTIMATE_SECONDS, atk)
			local reached = DuelRules.TakeInReach(dist, bot:GetAttackRange())
			if target == nil or reached and not targetReached or reached == targetReached and kill < toKill then
				target, toKill, targetReached, allies = enemy, kill, reached, count
			end
		end
	end
	if target == nil then
		bot._laneGang = { at = now }
		return nil
	end
	local estimate = reach > 0 and bot:GetHealth() / math.max(1, theirDps) or nil
	-- A support's held leave: the bot's own record (DuelRules.LaneGangSupportHeld), not bot._duelHeld.
	local prevHeld = bot._duelHeld
	local supportLeave = bot._laneGangSupportLeave
	local supportHeld = DuelRules.LaneGangSupportHeld(supportLeave, now, #enemies)
	-- The bot's position, read only when the support rule could change the answer (DuelRules.LaneGangSupport).
	local position = DuelRules.LaneGangSupport(hp, estimate, toKill) and DuelRules.BotPosition(bot) or nil
	local verdict, why, toDie, rule = DuelRules.LaneGang({
		hp = hp,
		toKill = toKill,
		toDie = estimate,
		toDieMeas = toDieMeas,
		support = position ~= nil and position >= 4,
	})
	-- A trade stay inside a support's held leave keeps the leave (not renewed); the lane-gang line says why=held.
	local latched = verdict ~= "leave" and why == "trade" and supportHeld
	if latched then
		verdict, why = "leave", "held"
	end
	-- [SHy-FIGHT] t= <hero> lane-gang-support act=continue target= hp= age= since= held=: a support-rule leave read
	-- inside the bot's open support leave while the held record has no support tag (another read replaced or cleared
	-- it; the old code printed a second act=leave line here). Once per leave. age= the seconds since the leave's last
	-- leave read, since= since it began, held= the held record then (verdict:why, "-": none).
	if
		rule == "support"
		and supportHeld
		and not (prevHeld ~= nil and prevHeld.verdict == "leave" and prevHeld.support == true)
		and supportLeave.continueLogged ~= true
	then
		supportLeave.continueLogged = true
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s lane-gang-support act=continue target=%s hp=%.2f age=%.1f since=%.1f held=%s",
				now,
				Short(bot),
				Short(target),
				hp,
				now - supportLeave.at,
				now - supportLeave.since,
				prevHeld ~= nil and (tostring(prevHeld.verdict) .. ":" .. tostring(prevHeld.why)) or "-"
			)
		)
	end
	-- [SHy-FIGHT] t= <hero> lane-gang-support act=leave pos= target= hp= targetHp= toKill= toDieEst= toDieMeas=
	-- enemies= reach= allies= lane= sinceLast=: a pos 4 / 5 leaving a lost lane trade on the estimate (Q35), once per
	-- leave (not while a held support leave lasts, DuelRules.LaneGangSupportHeld). sinceLast= the seconds since this
	-- bot's previous lane-gang-support line (999: none).
	if rule == "support" and not supportHeld then
		local sinceLast = bot._laneGangSupportLineAt ~= nil and now - bot._laneGangSupportLineAt or 999
		bot._laneGangSupportLineAt = now
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s lane-gang-support act=leave pos=%d target=%s hp=%.2f targetHp=%.2f toKill=%.1f toDieEst=%.1f toDieMeas=%.1f enemies=%d reach=%d allies=%d lane=%s sinceLast=%.1f",
				now,
				Short(bot),
				position,
				Short(target),
				hp,
				target:GetHealth() / math.max(1, target:GetMaxHealth()),
				toKill or -1,
				estimate or -1,
				toDieMeas or -1,
				#enemies,
				reach,
				allies,
				laneBy,
				sinceLast
			)
		)
	end
	local act = verdict == "leave" and "leave" or "stay"
	if act ~= bot._laneGangAct or now >= (bot._laneGangLogAt or -999) then
		bot._laneGangAct, bot._laneGangLogAt = act, now + 3
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s lane-gang act=%s why=%s target=%s hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f toDieEst=%.1f toDieMeas=%.1f enemies=%d reach=%d allies=%d lane=%s prev=%s",
				now,
				Short(bot),
				act,
				why,
				Short(target),
				hp,
				target:GetHealth() / math.max(1, target:GetMaxHealth()),
				toKill or -1,
				toDie or -1,
				estimate or -1,
				toDieMeas or -1,
				#enemies,
				reach,
				allies,
				laneBy,
				bot._duelHeld ~= nil and tostring(bot._duelHeld.verdict) or "-"
			)
		)
	end
	bot._laneGang = { at = now, target = verdict == "leave" and target or nil }
	-- A latched read leaves the held record and the bot's support leave as they are (not renewed). A leave read that
	-- continues a support's leave keeps its since (an agreeing read renews held.at, not since; DuelRules.LeavingAlly)
	-- and its tag, whatever the held record became in between (DuelRules.LaneGangSupportHeld).
	if verdict == "leave" and not latched then
		if supportHeld then
			supportLeave.at = now
		elseif rule == "support" then
			bot._laneGangSupportLeave = { at = now, since = now }
		end
		bot._duelHeld = {
			verdict = "leave",
			at = now,
			since = supportHeld and supportLeave.since or now,
			hp = hp,
			target = target,
			why = why,
			toKill = toKill,
			toDie = toDie,
			support = rule == "support" or supportHeld,
			-- The heroes near at this leave read (DuelRules.HeldFoe; the list is this read's own).
			foes = enemies,
		}
	end
	return bot._laneGang.target
end

function DuelRules.Read(bot)
	local now = DotaTime()
	local cache = bot._duelRead
	if cache ~= nil and cache.at == now then
		return cache.verdict, cache.target, cache.why
	end
	cache = { at = now }
	bot._duelRead = cache
	-- The fogged-cast listener (fog_fight.lua, [SHy-FOGCAST]): installed once per team's Lua state; the Roshan kill
	-- read once a second.
	pcall(FogFight.Tick)
	-- Our heroes' spell and item casts, counted and printed every 5 minutes (cast_census.lua, [SHy-CASTS], #47).
	pcall(CastCensus.Tick)
	if not bot:IsAlive() or bot:IsIllusion() then
		bot._duelHeld = nil
		bot._laneGangSupportLeave = nil
		return nil, nil
	end
	-- The HP share lost over the last LANE_BURST_SECONDS (game 186 fix, lane-burst): sampled before the no-read return
	-- below, so the samples from before the first hero hit are there.
	bot._duelLaneHpSamples = bot._duelLaneHpSamples or {}
	local hpDrop =
		DuelRules.SampleHpDrop(bot._duelLaneHpSamples, now, bot:GetHealth() / math.max(1, bot:GetMaxHealth()))
	local heroHit = bot:WasRecentlyDamagedByAnyHero(2.0)
	-- Not hit and nothing held: no read (the enemy list below is only needed for a held verdict's gap).
	if not heroHit and bot._duelHeld == nil then
		return nil, nil
	end
	local enemies = {}
	for _, enemy in ipairs(bot:GetNearbyHeroes(DuelRules.RADIUS, true, BOT_MODE_NONE) or {}) do
		if enemy ~= nil and not enemy:IsNull() and enemy:IsAlive() and not enemy:IsIllusion() then
			enemies[#enemies + 1] = enemy
		end
	end
	local target = enemies[1]
	-- towerOnUs: an enemy tower within 900. towerNear (game 186 fix, lane-tower): within its attack range +
	-- LANE_TOWER_PAD.
	local towerOnUs, towerNear = false, false
	for _, tower in ipairs(bot:GetNearbyTowers(1100, true) or {}) do
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			local dist = GetUnitToUnitDistance(bot, tower)
			if dist <= 900 then
				towerOnUs = true
			end
			if dist <= (tower:GetAttackRange() or 700) + DuelRules.LANE_TOWER_PAD then
				towerNear = true
			end
		end
	end
	local hp = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
	local okMode, botMode = pcall(function()
		return bot:GetActiveMode()
	end)
	local laneBy = DuelRules.InLane(now, okMode and botMode or nil)
	-- The bot's measured time to die (games 114-115): its HP over the last ~2s, sampled by the retreat mode's GetDesire.
	local toDieMeas = RetreatRules.SecondsToDie(bot._creepLowHpSamples, now, bot:GetHealth())
	-- Two or more enemy heroes on a laner: he leaves when he dies before his target (DuelRules.LaneGang). A stay goes on
	-- to the gap read below, which keeps a held leave.
	if heroHit and laneBy ~= nil and #enemies >= 2 then
		local gangTarget = LaneGangRead(bot, enemies, hp, toDieMeas, now, laneBy)
		if gangTarget ~= nil then
			cache.verdict, cache.target, cache.why = "leave", gangTarget, "lane-gang"
			return cache.verdict, cache.target, cache.why
		end
	end
	-- A gap frame (game 103 fix): the held verdict stays until it runs out or the target changes (DuelRules.GapKeep).
	if not heroHit or #enemies ~= 1 then
		local held = bot._duelHeld
		local heldHandle = nil
		for _, enemy in ipairs(enemies) do
			if held ~= nil and SameHero(held.target, enemy) then
				heldHandle = enemy
			end
		end
		-- A support's held leave: else another hero near at its leave read (DuelRules.HeldFoe).
		if heldHandle == nil and held ~= nil and held.support == true then
			for _, enemy in ipairs(enemies) do
				if heldHandle == nil and DuelRules.HeldFoe(held, enemy) then
					heldHandle = enemy
				end
			end
		end
		local heldNear = heldHandle ~= nil
		-- Keep the held target's HP samples going through the gap (a gap over 2s would start them over, and the team
		-- measure needs MEAS_TEAM_SPAN of them).
		local heldSeen = heldNear and heldHandle:CanBeSeen()
		if heldSeen then
			SampleTarget(bot, heldHandle, now, DuelRules.TargetMeasPause(heldHandle) ~= nil)
		end
		local gapVerdict, clear, gapWhy = DuelRules.GapKeep(held, now, hp, #enemies, heldNear)
		if clear then
			bot._duelHeld = nil
		end
		-- The rupture finish (RUPTURE_FINISH_HITS, 2026-12-24 decision) on a gap frame: a held fog leave on the held hero,
		-- alone near and in sight, that is now ruptured and two hits from death ends with its lift (no hero hit in 2 s:
		-- the bot is not dying). [SHy-FIGHT] finish-keep why=rupture src=gap, on each end.
		local gapRupture = gapWhy == "kept"
				and gapVerdict == "leave"
				and heldSeen
				and DuelRules.FOG_LEAVES[held.why]
				and DuelRules.RuptureFinishRead(bot, heldHandle)
			or nil
		if gapRupture ~= nil then
			bot._duelHeld = nil
			bot._duelLeaveUntil = nil
			bot._duelLeaveHighUntil = nil
			gapVerdict = nil
			pcall(
				print,
				string.format(
					"[SHy-FIGHT] t=%.0f %s finish-keep why=rupture src=gap target=%s hits=%d targetHp=%.2f fogWhy=%s age=%.1f hp=%.2f cleared=true",
					now,
					Short(bot),
					Short(heldHandle),
					gapRupture,
					heldHandle:GetHealth() / math.max(1, heldHandle:GetMaxHealth()),
					tostring(held.why),
					now - held.at,
					hp
				)
			)
		end
		-- A held take on a hero who is killing us with no hero hit seen (games 114-115): leave (DuelRules.GapDying).
		if held ~= nil and DuelRules.GapDying(gapVerdict, gapWhy, toDieMeas, laneBy ~= nil) then
			bot._duelHeld = {
				verdict = "leave",
				at = now,
				hp = hp,
				target = heldHandle or held.target,
				why = "meas-dying",
				toDie = toDieMeas,
			}
			local gapTarget = heldHandle or held.target
			local gapLift = DuelRules.LeaveLift({
				verdict = "leave",
				why = "meas-dying",
				now = now,
				untilAt = bot._duelLeaveUntil,
				highUntil = bot._duelLeaveHighUntil,
				hp = hp,
				toDie = toDieMeas,
			})
			pcall(
				print,
				string.format(
					"[SHy-FIGHT] t=%.0f %s duel-leave why=meas-dying target=%s hp=%.2f targetHp=%.2f toKill=-1.0 toDie=%.1f allies=-1 idle=-1 prev=take revisit=gap lift=%s others=- toDieMeas=%.1f teamDpsMeas=-1 burst=-1 atk=-1",
					now,
					Short(bot),
					Short(gapTarget),
					hp,
					heldSeen and heldHandle:GetHealth() / math.max(1, heldHandle:GetMaxHealth()) or -1,
					toDieMeas,
					gapLift and string.format("%.2f", gapLift) or "-",
					toDieMeas
				)
			)
			cache.verdict, cache.target, cache.why = "leave", gapTarget, "meas-dying"
			return cache.verdict, cache.target, cache.why
		end
		-- [SHy-FIGHT] duel-gap: every 3s per bot, or when the why changes (at most once a second).
		if
			held ~= nil
			and gapWhy ~= nil
			and (
				now >= (bot._duelGapLogAt or -999)
				or gapWhy ~= bot._duelGapWhy and now >= (bot._duelGapWhyLogAt or -999)
			)
		then
			bot._duelGapLogAt = now + 3
			bot._duelGapWhyLogAt = now + 1
			bot._duelGapWhy = gapWhy
			pcall(
				print,
				string.format(
					"[SHy-FIGHT] t=%.0f %s duel-gap held=%s kept=%s why=%s enemies=%d hit=%s age=%.1f hp=%.2f",
					now,
					Short(bot),
					tostring(held.verdict),
					tostring(gapVerdict or "-"),
					gapWhy,
					#enemies,
					tostring(heroHit),
					now - held.at,
					hp
				)
			)
		end
		cache.verdict = gapVerdict
		cache.target = gapVerdict ~= nil and (heldHandle or held.target) or nil
		cache.why = gapVerdict ~= nil and held.why or nil
		return cache.verdict, cache.target, cache.why
	end
	-- An unseen target or a max HP of 1 or less: no new verdict; a held one runs out its 2s as usual.
	local skipWhy = DuelRules.SkipRead(target:CanBeSeen(), target:GetMaxHealth())
	if skipWhy ~= nil then
		local held = bot._duelHeld
		local kept = DuelRules.Keep(held, now, hp, nil, target)
		if now >= (bot._duelSkipLogAt or -999) then
			bot._duelSkipLogAt = now + 3
			pcall(
				print,
				string.format(
					"[SHy-FIGHT] t=%.0f %s duel-skip why=%s target=%s hp=%.2f kept=%s",
					now,
					Short(bot),
					skipWhy,
					Short(target),
					hp,
					tostring(kept)
				)
			)
		end
		cache.verdict = kept
		cache.target = kept ~= nil and held.target or nil
		cache.why = kept ~= nil and held.why or nil
		return cache.verdict, cache.target, cache.why
	end
	-- An invulnerable or cycloned target (game 121, DuelRules.MeasPause): no samples and no new verdict; a held one is
	-- kept or runs out as usual.
	local pauseWhy, pauseModifier = DuelRules.TargetMeasPause(target)
	if pauseWhy ~= nil then
		SampleTarget(bot, target, now, true)
		local held = bot._duelHeld
		local kept = DuelRules.Keep(held, now, hp, nil, target)
		LogMeasPause(bot, now, target, pauseWhy, pauseModifier, hp, kept)
		cache.verdict = kept
		cache.target = kept ~= nil and held.target or nil
		cache.why = kept ~= nil and held.why or nil
		return cache.verdict, cache.target, cache.why
	end
	local myDps = EstimatedDps(bot, target)
	local enemyDps = EstimatedDps(target, bot)
	-- Our attack damage per second after the target's armour (the burst split, DuelRules.ToKill; nil when unknown).
	local myAtk = DuelRules.AttackDps(bot, target)
	-- Our fighting heroes within ALLY_RADIUS of the target (the bot counted once; whether GetNearbyHeroes lists the bot
	-- itself is not relied on). DuelRules.AllyFights: an ally that only stands near (last-hitting in lane) is left out.
	-- teamAtk: their attack rates summed with ours (nil when one of them is unknown: then the team reads as before).
	local allies, teamDps, idle, teamAtk = 1, myDps, 0, myAtk
	-- leaving: allies counted by DuelRules.AllyLeaving (their leave on this target began under 1 s ago).
	local leaving = 0
	for _, ally in ipairs(bot:GetNearbyHeroes(1600, false, BOT_MODE_NONE) or {}) do
		if
			ally ~= nil
			and ally ~= bot
			and not ally:IsNull()
			and ally:IsAlive()
			and not ally:IsIllusion()
			and GetUnitToUnitDistance(ally, target) <= DuelRules.ALLY_RADIUS
		then
			local okMode, mode = pcall(function()
				return ally:GetActiveMode()
			end)
			if DuelRules.AllyFights(okMode and mode or nil, SameHero(ally:GetAttackTarget(), target)) then
				allies = allies + 1
				teamDps = teamDps + EstimatedDps(ally, target)
				local allyAtk = DuelRules.AttackDps(ally, target)
				teamAtk = teamAtk ~= nil and allyAtk ~= nil and teamAtk + allyAtk or nil
			elseif DuelRules.AllyLeaving(ally._duelHeld, now, target) then
				allies = allies + 1
				leaving = leaving + 1
			else
				idle = idle + 1
			end
		end
	end
	-- The target's measured HP loss (games 114-115; a seen hero: the unseen ones were skipped above).
	local targetHealth, teamDpsMeas = SampleTarget(bot, target, now)
	-- In the laning stage: the other enemy heroes within LANE_SECOND_RADIUS (the second laner just outside RADIUS;
	-- game 110, DuelRules.LaneDanger why=lane-outnumbered). Only seen heroes: an unseen one is not listed.
	-- Game 186 fix (DuelRules.LaneLeave): ourCreeps = our lane creeps within LANE_WAVE_RADIUS; stunnedWithAlly = we
	-- are stunned and another enemy hero is within LANE_STUN_ALLY_RADIUS of the target.
	local laneOthers, ourCreeps, stunnedWithAlly = nil, nil, false
	local creepHitters, laneMissing = nil, nil
	if laneBy ~= nil then
		laneOthers = 0
		local stunned = bot:IsStunned()
		for _, enemy in ipairs(bot:GetNearbyHeroes(DuelRules.LANE_SECOND_RADIUS, true, BOT_MODE_NONE) or {}) do
			if
				enemy ~= nil
				and not enemy:IsNull()
				and enemy:IsAlive()
				and not enemy:IsIllusion()
				and not SameHero(enemy, target)
			then
				laneOthers = laneOthers + 1
				if stunned and GetUnitToUnitDistance(enemy, target) <= DuelRules.LANE_STUN_ALLY_RADIUS then
					stunnedWithAlly = true
				end
			end
		end
		ourCreeps = DuelRules.LaneWave(now, #(bot:GetNearbyLaneCreeps(DuelRules.LANE_WAVE_RADIUS, false) or {}))
		-- Game 188 fix (DuelRules.LaneLoses): enemy lane creeps attacking us, and enemy heroes seen near us in the last
		-- LANE_MISSING_SECONDS that are out of sight now.
		creepHitters = 0
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(DuelRules.LANE_CREEP_RADIUS, true) or {}) do
			if creep ~= nil and not creep:IsNull() and creep:IsAlive() and creep:GetAttackTarget() == bot then
				creepHitters = creepHitters + 1
			end
		end
		laneMissing = 0
		for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
			if IsHeroAlive(playerId) then
				local info = GetHeroLastSeenInfo(playerId)
				local last = info ~= nil and info[1] or nil
				if
					last ~= nil
					and last.time_since_seen ~= nil
					and last.time_since_seen > 0.5
					and last.time_since_seen <= DuelRules.LANE_MISSING_SECONDS
					and last.location ~= nil
					and GetUnitToLocationDistance(bot, last.location) <= DuelRules.LANE_SECOND_RADIUS
				then
					laneMissing = laneMissing + 1
				end
			end
		end
	end
	-- The fog count (FOG_LEAVES): enemy heroes known near the target but not in the list above (fog_fight.lua).
	local fog = nil
	if laneBy == nil then
		local okFog, known =
			pcall(FogFight.Known, target:GetLocation(), { [target:GetUnitName()] = true }, bot:GetLocation())
		fog = okFog and known or nil
	end
	-- A ruptured target within RUPTURE_FINISH_HITS of the bot's hits (2026-12-24 decision): no fog leave. Read only when
	-- the fog count has others (the only read it changes).
	local ruptureHits = fog ~= nil and (fog.total or 0) > 0 and DuelRules.RuptureFinishRead(bot, target) or nil
	local readIn = {
		ruptureFinish = ruptureHits ~= nil,
		fogOthers = fog ~= nil and fog.total or 0,
		fogWeight = fog ~= nil and (fog.total or 0) > 0 and fog.weight or nil,
		laning = laneBy ~= nil,
		laneOthers = laneOthers,
		enemiesNear = #enemies,
		towerOnUs = towerOnUs,
		towerNear = towerNear,
		hpDrop = hpDrop,
		stunnedWithAlly = stunnedWithAlly,
		ourCreeps = ourCreeps,
		creepHitters = creepHitters,
		laneMissing = laneMissing,
		myHealth = bot:GetHealth(),
		enemyHealth = targetHealth,
		myDps = myDps,
		enemyDps = enemyDps,
		allies = allies,
		teamDps = teamDps,
		hp = hp,
		toDieMeas = toDieMeas,
		teamDpsMeas = teamDpsMeas,
		myAtk = myAtk,
		teamAtk = teamAtk,
	}
	local verdict, why, toKill, toDie, burst, atk = DuelRules.Verdict(readIn)
	-- What the fog count would have said without the rupture finish (fog-outnumbered | fog-loses | fog-even; nil: the
	-- finish changed nothing). Read again only for a ruptured target two hits from death.
	local fogWhy = nil
	if ruptureHits ~= nil then
		readIn.ruptureFinish = nil
		local _, plainWhy = DuelRules.Verdict(readIn)
		if DuelRules.FOG_LEAVES[plainWhy] or plainWhy == "fog-even" then
			fogWhy = plainWhy
		end
	end
	-- The others by HP (DuelRules.FogClearTake, maintainer 2026-12-27): what the head count would have said (fog-
	-- outnumbered | fog-loses | fog-even), read again only when the weight changed the read. A clear take also ends a
	-- held fog leave on the same target and its lift, as the rupture finish does below.
	-- [SHy-FIGHT] t= <hero> duel-fog-weight clear= read= readWhy= heads= target= hp= targetHp= toKill= toDie= allies=
	-- fog= hps= fogw= cleared=: every 3 s per bot, and on each cleared hold.
	if readIn.fogWeight ~= nil and readIn.fogOthers > 0 and not readIn.ruptureFinish then
		local weight = readIn.fogWeight
		readIn.fogWeight = nil
		local _, headsWhy = DuelRules.Verdict(readIn)
		readIn.fogWeight = weight
		if headsWhy ~= why and (DuelRules.FOG_LEAVES[headsWhy] or headsWhy == "fog-even") then
			local clear = DuelRules.FogClearTake(toKill, toDie, weight, allies, readIn.fogOthers)
			local weightHeld = bot._duelHeld
			local cleared = false
			if
				verdict ~= "leave"
				and weightHeld ~= nil
				and weightHeld.verdict == "leave"
				and DuelRules.FOG_LEAVES[weightHeld.why]
				and DuelRules.SameHero(weightHeld.target, target)
			then
				bot._duelHeld = nil
				bot._duelLeaveUntil = nil
				bot._duelLeaveHighUntil = nil
				cleared = true
			end
			if cleared or now >= (bot._duelFogWeightLogAt or -999) then
				bot._duelFogWeightLogAt = now + 3
				pcall(
					print,
					string.format(
						"[SHy-FIGHT] t=%.0f %s duel-fog-weight clear=%s read=%s readWhy=%s heads=%s target=%s hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f allies=%d fog=%s hps=%s fogw=%.2f cleared=%s",
						now,
						Short(bot),
						tostring(clear),
						tostring(verdict or "-"),
						tostring(why or "-"),
						tostring(headsWhy),
						Short(target),
						hp,
						target:GetHealth() / math.max(1, target:GetMaxHealth()),
						toKill or -1,
						toDie or -1,
						allies,
						fog ~= nil and fog.heroes or "-",
						fog ~= nil and fog.hps or "-",
						weight,
						tostring(cleared)
					)
				)
			end
		end
	end
	-- #503: the Aegis carrier counts its second life before a why=loses leave (DuelRules.AegisLeave). A held why=loses
	-- leave is dropped then, so the hold does not walk the bot out of the fight the rule keeps.
	local aegisToDie = nil
	if verdict == "leave" and why == "loses" then
		verdict, why, aegisToDie =
			DuelRules.AegisLeave(verdict, why, bot:FindItemSlot("item_aegis") >= 0, toKill, toDie, allies, #enemies)
		if
			why == "aegis-fight"
			and bot._duelHeld ~= nil
			and bot._duelHeld.verdict == "leave"
			and bot._duelHeld.why == "loses"
		then
			bot._duelHeld = nil
		end
		-- The lift of an earlier leave (DuelRules.LeaveLift, read by WrapRetreat) would keep the retreat up for its
		-- LEAVE_KEEP: it ends with the stay.
		if why == "aegis-fight" then
			bot._duelLeaveUntil = nil
			bot._duelLeaveHighUntil = nil
		end
	end
	-- The rupture finish turned a fog read off (fogWhy above): unless the read is a leave itself (the bot dies first), a
	-- held fog leave on the same target and its lift end too, as the Aegis stay does above.
	-- [SHy-FIGHT] t= <hero> finish-keep why=rupture src=duel target= hits= targetHp= fogWhy= read= readWhy= toKill=
	-- toDie= allies= fog= cleared=: every 3 s per bot, and on each cleared hold.
	if fogWhy ~= nil then
		local fogHeld = bot._duelHeld
		local cleared = false
		if
			verdict ~= "leave"
			and fogHeld ~= nil
			and fogHeld.verdict == "leave"
			and DuelRules.FOG_LEAVES[fogHeld.why]
			and DuelRules.SameHero(fogHeld.target, target)
		then
			bot._duelHeld = nil
			bot._duelLeaveUntil = nil
			bot._duelLeaveHighUntil = nil
			cleared = true
		end
		if cleared or now >= (bot._ruptureFinishLogAt or -999) then
			bot._ruptureFinishLogAt = now + 3
			pcall(
				print,
				string.format(
					"[SHy-FIGHT] t=%.0f %s finish-keep why=rupture src=duel target=%s hits=%d targetHp=%.2f fogWhy=%s read=%s readWhy=%s toKill=%.1f toDie=%.1f allies=%d fog=%s cleared=%s",
					now,
					Short(bot),
					Short(target),
					ruptureHits,
					target:GetHealth() / math.max(1, target:GetMaxHealth()),
					fogWhy,
					tostring(verdict or "-"),
					tostring(why or "-"),
					toKill or -1,
					toDie or -1,
					allies,
					fog ~= nil and fog.heroes or "-",
					tostring(cleared)
				)
			)
		end
	end
	local prevHeld = bot._duelHeld
	-- A fog read against a marked clear take (DuelRules.ClearHold): the first fog hero it did not know.
	local newFog = nil
	if prevHeld ~= nil and prevHeld.clearAt ~= nil and (DuelRules.FOG_LEAVES[why] or why == "fog-even") then
		newFog = DuelRules.FogNewHero(prevHeld.fogNames, fog ~= nil and fog.heroes or nil)
	end
	local kept, wasHeld, revisit, clearHold =
		DuelRules.Keep(prevHeld, now, hp, verdict, target, why, toKill, toDie, newFog)
	-- [SHy-FIGHT] t= <hero> duel-clear-hold act=hold|end why=hold|new-fog|hp|expired|target target= read= readWhy= hp=
	-- heldHp= age= toKill= toDie= heldToKill= heldToDie= allies= fog= new=: a fog read met a clear take (Q36), once
	-- per take for the hold and once for its end (age= the seconds since the clear mark).
	if clearHold ~= nil and prevHeld._clearLogged ~= clearHold then
		prevHeld._clearLogged = clearHold
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s duel-clear-hold act=%s why=%s target=%s read=%s readWhy=%s hp=%.2f heldHp=%.2f age=%.1f toKill=%.1f toDie=%.1f heldToKill=%.1f heldToDie=%.1f allies=%d fog=%s new=%s",
				now,
				Short(bot),
				clearHold == "hold" and "hold" or "end",
				clearHold,
				Short(target),
				tostring(verdict or "-"),
				tostring(why),
				hp,
				prevHeld.hp or -1,
				now - prevHeld.clearAt,
				toKill or -1,
				toDie or -1,
				prevHeld.toKill or -1,
				prevHeld.toDie or -1,
				allies,
				fog ~= nil and fog.heroes or "-",
				newFog or "-"
			)
		)
	end
	-- [SHy-RETREAT] aegis-fight why=duel-loses: only when the bot is not left walking out on a held leave or a lift.
	if why == "aegis-fight" and kept ~= "leave" and (bot._duelLeaveUntil == nil or now >= bot._duelLeaveUntil) then
		RetreatRules.LogAegisFight(bot, now, Short(bot), "duel-loses", toKill, toDie, aegisToDie, allies, #enemies, hp)
	end
	-- The hold kept a verdict against a different read: every 3s per bot ([SHy-FIGHT] duel-hold).
	if wasHeld and verdict ~= nil and verdict ~= kept and now >= (bot._duelHoldLogAt or -999) then
		bot._duelHoldLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s duel-hold kept=%s read=%s why=%s target=%s hp=%.2f age=%.1f toKill=%.1f toDie=%.1f heldToKill=%.1f heldToDie=%.1f allies=%d burst=%.0f atk=%.0f",
				now,
				Short(bot),
				tostring(kept),
				tostring(verdict),
				tostring(why),
				Short(target),
				hp,
				now - prevHeld.at,
				toKill or -1,
				toDie or -1,
				prevHeld.toKill or -1,
				prevHeld.toDie or -1,
				allies,
				burst or -1,
				atk or -1
			)
		)
	end
	-- A take read the fog count turned into no verdict (why=fog-even, see FOG_LEAVES): every 3s per bot.
	-- [SHy-FIGHT] t= <hero> duel-fog-skip why=fog-even target= hp= toKill= toDie= allies= kept= unseen= seen= src= fog=
	-- unplaced= far=
	if why == "fog-even" and now >= (bot._duelFogLogAt or -999) then
		bot._duelFogLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s duel-fog-skip why=fog-even target=%s hp=%.2f toKill=%.1f toDie=%.1f allies=%d kept=%s unseen=%d seen=%d src=%s fog=%s unplaced=%d far=%d dropped=%s leaving=%d fogw=%.2f hps=%s",
				now,
				Short(bot),
				Short(target),
				hp,
				toKill or -1,
				toDie or -1,
				allies,
				tostring(kept or "-"),
				fog ~= nil and fog.unseen or 0,
				fog ~= nil and fog.seen or 0,
				fog ~= nil and fog.src or "-",
				fog ~= nil and fog.heroes or "-",
				fog ~= nil and fog.unplaced or 0,
				fog ~= nil and fog.far or 0,
				fog ~= nil and fog.dropped or "-",
				leaving,
				fog ~= nil and fog.weight or 0,
				fog ~= nil and fog.hps or "-"
			)
		)
	end
	-- A lost read that the allies near the target turned into no verdict (would have been duel-leave): every 3s.
	if why == "team" and kept == nil and now >= (bot._duelTeamLogAt or -999) then
		bot._duelTeamLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s duel-team-stay target=%s hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f allies=%d idle=%d toDieMeas=%.1f teamDpsMeas=%.0f burst=%.0f atk=%.0f unseen=%d seen=%d src=%s fog=%s unplaced=%d far=%d dropped=%s leaving=%d fogw=%.2f hps=%s",
				now,
				Short(bot),
				Short(target),
				hp,
				target:GetHealth() / math.max(1, target:GetMaxHealth()),
				toKill or -1,
				toDie or -1,
				allies,
				idle,
				toDieMeas or -1,
				teamDpsMeas or -1,
				burst or -1,
				atk or -1,
				fog ~= nil and fog.unseen or 0,
				fog ~= nil and fog.seen or 0,
				fog ~= nil and fog.src or "-",
				fog ~= nil and fog.heroes or "-",
				fog ~= nil and fog.unplaced or 0,
				fog ~= nil and fog.far or 0,
				fog ~= nil and fog.dropped or "-",
				leaving,
				fog ~= nil and fog.weight or 0,
				fog ~= nil and fog.hps or "-"
			)
		)
	end
	-- Game 184 fix: a badly lost lane trade keeps the bot at the edge of the hero's reach (DuelRules.LaneEdge, read by
	-- lane_duel_edge.lua from the laning Think).
	local edge = laneBy ~= nil
		and DuelRules.LaneEdge(
			bot._laneEdge ~= nil and now - bot._laneEdge.at <= DuelRules.EDGE_KEEP,
			why,
			toKill,
			toDie,
			hp
		)
	bot._laneEdge = edge and { target = target, at = now } or nil
	-- A lost read in the laning stage that is no real danger (game 106 decision): no leave, every 3s per bot.
	if why == "lane-trade" and now >= (bot._duelLaneStayLogAt or -999) then
		bot._duelLaneStayLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s duel-lane-stay target=%s hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f lane=%s kept=%s others=%d toDieMeas=%.1f teamDpsMeas=%.0f burst=%.0f atk=%.0f act=%s",
				now,
				Short(bot),
				Short(target),
				hp,
				target:GetHealth() / math.max(1, target:GetMaxHealth()),
				toKill or -1,
				toDie or -1,
				laneBy or "-",
				tostring(kept or "-"),
				laneOthers or 0,
				toDieMeas or -1,
				teamDpsMeas or -1,
				burst or -1,
				atk or -1,
				edge and "edge" or "stay"
			)
		)
	end
	-- Game 186 fix: a lost lane read that LaneLeave turned into a leave, every 3s per bot.
	-- [SHy-FIGHT] t= <hero> duel-lane-leave why=meas|no-wave|burst|tower|loses|creeps|missing target= hp= toKill= toDie=
	-- toDieMeas= drop=
	-- creeps= tower= stun=
	local laneLeaveWhy = verdict == "leave" and string.match(why or "", "^lane%-(.+)$") or nil
	if
		laneLeaveWhy ~= nil
		and DuelRules.LANE_LEAVE_LOGGED[laneLeaveWhy] == true
		and now >= (bot._duelLaneLeaveLogAt or -999)
	then
		bot._duelLaneLeaveLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s duel-lane-leave why=%s target=%s hp=%.2f toKill=%.1f toDie=%.1f toDieMeas=%.1f drop=%.2f creeps=%s ecreeps=%s missing=%s tower=%s stun=%s kept=%s",
				now,
				Short(bot),
				laneLeaveWhy,
				Short(target),
				hp,
				toKill or -1,
				toDie or -1,
				toDieMeas or -1,
				hpDrop,
				tostring(ourCreeps or "-"),
				tostring(creepHitters or "-"),
				tostring(laneMissing or "-"),
				tostring(towerNear),
				tostring(stunnedWithAlly),
				tostring(kept or "-")
			)
		)
	end
	if not wasHeld then
		bot._duelHeld = kept ~= nil
				and {
					verdict = kept,
					at = now,
					since = now,
					hp = hp,
					target = target,
					why = why,
					toKill = toKill,
					toDie = toDie,
				}
			or nil
		if kept ~= nil then
			-- prev= / revisit=: the verdict held before and why it gave way (expired, hp, target, danger, kill-near,
			-- team-dying, meas-dying, meas-loses; "-" when none was held). lift=: the retreat desire this leave lifts to
			-- (DuelRules.LeaveLift; "-" for a take; a leave before 10:00 is a lane danger leave, lifted to 0.96).
			-- toDieMeas= / teamDpsMeas=: the measured values (games 114-115; -1 when unknown, and only logged in lane).
			-- burst= / atk=: the spell burst counted once and the attack rate after it (DuelRules.ToKill; -1: unknown).
			local leaveLift = kept == "leave"
				and DuelRules.LeaveLift({
					verdict = kept,
					why = why,
					now = now,
					untilAt = bot._duelLeaveUntil,
					highUntil = bot._duelLeaveHighUntil,
					hp = hp,
					toKill = toKill,
					toDie = toDie,
				})
			pcall(
				print,
				string.format(
					"[SHy-FIGHT] t=%.0f %s duel-%s why=%s target=%s hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f allies=%d idle=%d prev=%s revisit=%s lift=%s others=%s toDieMeas=%.1f teamDpsMeas=%.0f burst=%.0f atk=%.0f unseen=%d seen=%d src=%s fog=%s unplaced=%d far=%d dropped=%s leaving=%d fogw=%.2f hps=%s",
					now,
					Short(bot),
					kept,
					why,
					Short(target),
					hp,
					target:GetHealth() / math.max(1, target:GetMaxHealth()),
					toKill or -1,
					toDie or -1,
					allies,
					idle,
					prevHeld ~= nil and tostring(prevHeld.verdict) or "-",
					revisit or "-",
					leaveLift and string.format("%.2f", leaveLift) or "-",
					laneOthers ~= nil and tostring(laneOthers) or "-",
					toDieMeas or -1,
					teamDpsMeas or -1,
					burst or -1,
					atk or -1,
					fog ~= nil and fog.unseen or 0,
					fog ~= nil and fog.seen or 0,
					fog ~= nil and fog.src or "-",
					fog ~= nil and fog.heroes or "-",
					fog ~= nil and fog.unplaced or 0,
					fog ~= nil and fog.far or 0,
					fog ~= nil and fog.dropped or "-",
					leaving,
					fog ~= nil and fog.weight or 0,
					fog ~= nil and fog.hps or "-"
				)
			)
			-- #325 (DuelRules.LosesRead): what the solo why=loses leave read, once per new such leave.
			-- [SHy-FIGHT] t= <hero> duel-loses-read read=est|meas-agrees|est-off target= hp= targetHp= toKill= toDie=
			-- toDieSplit= toDieMeas= enemyEst= enemyAtk= allies=
			if kept == "leave" and why == "loses" then
				local enemyAtk = DuelRules.AttackDps(target, bot)
				local enemyEst = enemyDps * DuelRules.ESTIMATE_SECONDS
				local toDieSplit = DuelRules.ToKill(bot:GetHealth(), enemyEst, enemyAtk)
				pcall(
					print,
					string.format(
						"[SHy-FIGHT] t=%.0f %s duel-loses-read read=%s target=%s hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f toDieSplit=%.1f toDieMeas=%.1f enemyEst=%.0f enemyAtk=%.0f allies=%d",
						now,
						Short(bot),
						DuelRules.LosesRead(toDie, toDieMeas),
						Short(target),
						hp,
						target:GetHealth() / math.max(1, target:GetMaxHealth()),
						toKill or -1,
						toDie or -1,
						toDieSplit or -1,
						toDieMeas or -1,
						enemyEst,
						enemyAtk or -1,
						allies
					)
				)
			end
		end
	end
	-- The clear mark (DuelRules.ClearHold): the first take read of this hold that is a clear take, with the fog count's
	-- heroes then. Not renewed by later reads.
	local clearHeld = bot._duelHeld
	if
		verdict == "take"
		and kept == "take"
		and clearHeld ~= nil
		and clearHeld.verdict == "take"
		and clearHeld.clearAt == nil
		and RetreatRules.ClearTake(toKill, toDie)
	then
		clearHeld.clearAt = now
		clearHeld.fogNames = DuelRules.FogNames(fog ~= nil and fog.heroes or nil)
	end
	cache.verdict, cache.target = kept, kept ~= nil and target or nil
	cache.why = kept ~= nil and (wasHeld and bot._duelHeld ~= nil and bot._duelHeld.why or why) or nil
	return cache.verdict, cache.target, cache.why
end

-- Wraps the retreat mode's GetDesire: "leave" lifts it (DuelRules.LeaveLift), and a dropped retreat is kept 2s while a
-- hero still hits the bot ([SHy-FLIP] retreat-hold).
function DuelRules.WrapRetreat(getDesire)
	if getDesire == nil then
		return getDesire
	end
	return function(...)
		local desire = getDesire(...)
		local ok, result = pcall(function()
			local bot = GetBot()
			if type(desire) ~= "number" or bot == nil or not bot:IsAlive() then
				return desire
			end
			local now = DotaTime()
			local out = desire
			local verdict, _, verdictWhy = DuelRules.Read(bot)
			local lift
			-- The leave's toKill / toDie: those of the read that made the held verdict.
			local leaveHeld = verdict == "leave" and bot._duelHeld or nil
			lift, bot._duelLeaveUntil, bot._duelLeaveHighUntil = DuelRules.LeaveLift({
				verdict = verdict,
				why = verdictWhy,
				now = now,
				untilAt = bot._duelLeaveUntil,
				highUntil = bot._duelLeaveHighUntil,
				hp = bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
				toKill = leaveHeld and leaveHeld.toKill or nil,
				toDie = leaveHeld and leaveHeld.toDie or nil,
			})
			-- Rooted (game 100, Templar Assassin t=2683 at full HP, Keeper of the Light t=2117 at 75%): the retreat
			-- mode's rooted fight-back drops retreat to low so attack hits back, and the hold raised it to 0.93
			-- again; a rooted bot neither fought nor moved and died. No lift and no hold while rooted.
			if bot:IsRooted() then
				if
					(
						lift ~= nil and out < lift
						or bot._retreatHeldDesire ~= nil and out < bot._retreatHeldDesire.d * 0.8
					) and now >= (bot._retreatRootedLogAt or -999)
				then
					bot._retreatRootedLogAt = now + 3
					pcall(
						print,
						string.format(
							"[SHy-FLIP] t=%.0f %s retreat-hold-skip why=rooted desire=%.2f lift=%.2f hp=%.2f",
							now,
							Short(bot),
							out,
							lift or -1,
							bot:GetHealth() / math.max(1, bot:GetMaxHealth())
						)
					)
				end
				bot._retreatHeldDesire = nil
				return out
			end
			if lift ~= nil and out < lift then
				out = lift
			end
			-- Game 189 fix (DuelRules.LaneCreepCap): no fight mode under 3+ enemy lane creeps in the laning stage.
			-- [SHy-FIGHT] t= <hero> lane-creep-cap mode= desire= creeps= hp= kill= (the kill time of a held take, -1 without
			-- one; when it starts, at most every 2s).
			local activeMode = bot:GetActiveMode()
			local fightName = DuelRules.LANE_CREEP_FIGHT_MODES[activeMode]
			if now < DuelRules.LANING_SECONDS and (fightName ~= nil or bot._laneCreepCapUntil ~= nil) then
				local creeps = fightName ~= nil and CreepHitters(bot) or 0
				local held = verdict == "take" and bot._duelHeld or nil
				local capDesire
				capDesire, bot._laneCreepCapUntil = DuelRules.LaneCreepCap({
					now = now,
					inLane = true,
					fightMode = fightName ~= nil,
					creepHitters = creeps,
					untilAt = bot._laneCreepCapUntil,
					takeToKill = held ~= nil and (held.killNow or held.toKill) or nil,
				})
				if capDesire ~= nil and out < capDesire then
					if fightName ~= nil and now >= (bot._laneCreepCapLogAt or -999) then
						bot._laneCreepCapLogAt = now + 2
						pcall(
							print,
							string.format(
								"[SHy-FIGHT] t=%.0f %s lane-creep-cap mode=%s desire=%.2f creeps=%d hp=%.2f kill=%.1f",
								now,
								Short(bot),
								fightName,
								capDesire,
								creeps,
								bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
								held ~= nil and (held.killNow or held.toKill) or -1
							)
						)
					end
					out = capDesire
				end
			elseif now >= DuelRules.LANING_SECONDS then
				bot._laneCreepCapUntil = nil
			end
			local stillHit = bot:WasRecentlyDamagedByAnyHero(1.5)
			local heldDesire, holding
			if verdict == "take" then
				heldDesire, holding = out, false
				bot._retreatHeldDesire = nil
			else
				heldDesire, holding =
					DuelRules.RetreatHold(bot._retreatHeldDesire, now, out, stillHit, verdict == "leave" or lift ~= nil)
			end
			if holding then
				if now >= (bot._retreatHoldLogAt or -999) then
					bot._retreatHoldLogAt = now + 2
					pcall(
						print,
						string.format(
							"[SHy-FLIP] t=%.0f %s retreat-hold desire=%.2f held=%.2f hp=%.2f hit=%s leave=%s age=%.1f",
							now,
							Short(bot),
							out,
							heldDesire,
							bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
							tostring(stillHit),
							tostring(verdict == "leave" or lift ~= nil),
							now - (bot._retreatHeldDesire.startedAt or now)
						)
					)
				end
				out = heldDesire
			elseif bot:GetActiveMode() == BOT_MODE_RETREAT and out >= 0.5 then
				bot._retreatHeldDesire = { d = out, at = now }
			end
			-- Game 188 fix (DuelRules.LaneRetreatHold): a lane retreat under 0.5 is kept too. A take clears it.
			if verdict == "take" then
				-- Game 189: a take ended the hold with no line (Mars t=415); it is logged now.
				if bot._laneRetreatHold ~= nil and bot._laneRetreatHold.d ~= nil then
					pcall(
						print,
						string.format(
							"[SHy-FLIP] t=%.0f %s lane-retreat-hold-end why=take desire=%.2f hp=%.2f startHp=%.2f",
							now,
							Short(bot),
							out,
							bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
							bot._laneRetreatHold.hp
						)
					)
				end
				bot._laneRetreatHold = nil
			else
				local hpShare = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
				local enemyNear = false
				for _, enemy in ipairs(bot:GetNearbyHeroes(DuelRules.LANE_SECOND_RADIUS, true, BOT_MODE_NONE) or {}) do
					if enemy ~= nil and not enemy:IsNull() and enemy:IsAlive() and not enemy:IsIllusion() then
						enemyNear = true
						break
					end
				end
				local laneOut, laneHeld, laneWhy = DuelRules.LaneRetreatHold(bot._laneRetreatHold, {
					now = now,
					desire = out,
					retreatActive = bot:GetActiveMode() == BOT_MODE_RETREAT,
					hp = hpShare,
					enemyNear = enemyNear,
					inLane = DuelRules.InLane(now, bot:GetActiveMode()) ~= nil,
				})
				-- [SHy-FLIP] t= <hero> lane-retreat-hold desire= held= hp= age= (every 2s while held),
				-- lane-retreat-hold-end why=hp|gone|cap|take (when a hold ends) and lane-retreat-reenter desire= hp=
				-- (a light retreat kept under laning after a hold, every 2s).
				local wasHolding = bot._laneRetreatHold ~= nil and bot._laneRetreatHold.d ~= nil
				if laneWhy == "reenter" then
					if now >= (bot._laneRetreatReenterLogAt or -999) then
						bot._laneRetreatReenterLogAt = now + 2
						pcall(
							print,
							string.format(
								"[SHy-FLIP] t=%.0f %s lane-retreat-reenter desire=%.2f kept=%.2f hp=%.2f",
								now,
								Short(bot),
								out,
								laneOut,
								hpShare
							)
						)
					end
				elseif laneWhy == "hold" and now >= (bot._laneRetreatHoldLogAt or -999) then
					bot._laneRetreatHoldLogAt = now + 2
					pcall(
						print,
						string.format(
							"[SHy-FLIP] t=%.0f %s lane-retreat-hold desire=%.2f held=%.2f hp=%.2f age=%.1f",
							now,
							Short(bot),
							out,
							laneOut,
							hpShare,
							now - (bot._laneRetreatHold.start or bot._laneRetreatHold.at)
						)
					)
				elseif laneWhy ~= nil and laneWhy ~= "hold" and wasHolding then
					pcall(
						print,
						string.format(
							"[SHy-FLIP] t=%.0f %s lane-retreat-hold-end why=%s desire=%.2f hp=%.2f startHp=%.2f",
							now,
							Short(bot),
							laneWhy,
							out,
							hpShare,
							bot._laneRetreatHold.hp
						)
					)
				end
				bot._laneRetreatHold = laneHeld
				out = laneOut
			end
			return out
		end)
		if ok then
			return result
		end
		return desire
	end
end

-- A lane trade that is badly lost keeps the bot at the edge of the enemy hero's reach (game 184 fix). 2:42-3:05 mid:
-- `duel-lane-stay lane=time` kept Sniper in the trade with toKill 23-83s against toDie 10-17s (MudBot's Sniper a
-- level up); his HP went 0.89 -> 0.44 and a retreat TP to the fountain at 3:07 cost him every last hit until 5:00.
-- Laning stays (the game 106 decision: no leave), but while the read is lost by EDGE_RATIO or more (toDie under half of
-- toKill), and afterwards until the HP share is back to EDGE_HP or the read turns, the laning Think keeps him out of the
-- hero's attack range + EDGE_PAD except for a sure last hit or deny (lane_duel_edge.lua).
-- prevActive: the edge held last read; why / toKill / toDie: this read (DuelRules.Verdict); hp: HP share.
DuelRules.EDGE_RATIO = 0.5
DuelRules.EDGE_HP = 0.6
DuelRules.EDGE_PAD = 100
DuelRules.EDGE_KEEP = 2
function DuelRules.LaneEdge(prevActive, why, toKill, toDie, hp)
	if why == "lane-trade" and toKill ~= nil and toDie ~= nil and toDie < DuelRules.EDGE_RATIO * toKill then
		return true
	end
	if prevActive and (hp or 1) < DuelRules.EDGE_HP then
		return why == "lane-trade" or DuelRules.LANE_LEAVES[why] == true
	end
	return false
end

return DuelRules
