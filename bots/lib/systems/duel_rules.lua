-- One enemy hero on one bot (#325, #305): fight it or leave, and keep that choice for a moment.
--
-- Game 097, 27:00-27:26 (maintainer: "templar assassin won't fight disruptor. just back and forth getting killed"):
-- Templar Assassin, alone, was hit by one hero, the maintainer's Disruptor. Her modes went defend mid > farm >
-- defend top > ... > retreat > defend top ([SHy-FLIP] changes=8), retreat desire 0.17 at 51% HP, HP 0.78 > 0.06; no
-- line shows her hitting Disruptor. 8:51-9:33 the same game, Phantom Lancer traded push / attack with an anti-dive
-- retreat 15 times at the Dire bottom T1.
--
-- Verdict: with exactly one enemy hero near and no enemy tower on us, compare the time to kill it with the time it
-- takes to kill us (each side's estimated damage over 3s). "take": we kill it well first; "leave": it kills us
-- first; else nil (no change). In the laning stage "leave" needs real danger (DuelRules.LaneDanger, game 106
-- decision): a long lost fight there is a lane trade (why=lane-trade, no verdict). A verdict is kept
-- VERDICT_HOLD_SECONDS unless our HP fell REVISIT_DROP since it was made or the read moved against it (DuelRules.Keep).
-- The retreat mode reads "leave" (desire up to LEAVE_DESIRE, above the lane jobs at 0.6-0.7), the defend mode
-- "take" (attack that hero). After a retreat of 0.5+ drops while a hero hits us or the read says leave, it is kept 2s
-- (RetreatHold), so the bot does not walk back in every think.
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

-- s: { enemiesNear, towerOnUs, myHealth, enemyHealth, myDps, enemyDps, allies (our heroes near the target, the bot
-- included), teamDps (their damage per second, the bot's included), hp (the bot's HP ratio), laning (in the laning
-- stage, DuelRules.InLane), laneOthers (in the laning stage: other enemy heroes within LANE_SECOND_RADIUS) }.
-- Returns verdict ("take" | "leave" | nil), why, timeToKill, timeToDie.
function DuelRules.Verdict(s)
	if (s.enemiesNear or 0) ~= 1 then
		return nil, "not-1v1"
	end
	if s.towerOnUs then
		return nil, "tower"
	end
	local team = (s.allies or 1) >= 2
	local killDps = s.myDps or 0
	if team and (s.hp or 1) >= DuelRules.LEAVE_ALONE_HP then
		killDps = math.max(killDps, s.teamDps or 0)
	end
	local toKill = (s.enemyHealth or 0) / math.max(1, killDps)
	local toDie = (s.myHealth or 0) / math.max(1, s.enemyDps or 0)
	if toKill <= toDie * DuelRules.TAKE_MARGIN then
		return "take", team and "team-wins" or "wins", toKill, toDie
	end
	if toDie < toKill then
		if team and (s.hp or 1) >= DuelRules.LEAVE_ALONE_HP then
			if toDie < DuelRules.TEAM_DYING_SECONDS then
				return "leave", "team-dying", toKill, toDie
			end
			return nil, "team", toKill, toDie
		end
		if s.laning then
			local danger = DuelRules.LaneDanger(s.hp, toDie, s.laneOthers)
			if danger == nil then
				return nil, "lane-trade", toKill, toDie
			end
			return "leave", danger, toKill, toDie
		end
		return "leave", "loses", toKill, toDie
	end
	return nil, "even", toKill, toDie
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
-- held one was replaced (nil when kept or none was held): team-dying | expired | hp | target | danger | kill-near.
-- A new why=team-dying leave replaces a held take or nil at once: the hold would outlast the time the bot has left.
function DuelRules.Keep(held, now, hp, verdict, target, why, toKill, toDie)
	if held == nil or held.verdict == nil then
		return verdict, false, nil
	end
	if why == "team-dying" and held.verdict ~= "leave" then
		return verdict, false, "team-dying"
	end
	if now - held.at > DuelRules.VERDICT_HOLD_SECONDS then
		return verdict, false, "expired"
	end
	if hp <= held.hp - DuelRules.REVISIT_DROP then
		return verdict, false, "hp"
	end
	if target ~= nil and not DuelRules.SameHero(held.target, target) then
		return verdict, false, "target"
	end
	if verdict == held.verdict then
		-- An agreeing read restarts the hold (held.at; the hp / toKill / toDie it compares with stay those of the first
		-- read), so a different read must last VERDICT_HOLD_SECONDS after the last agreeing one to replace it.
		held.at = now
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
-- held: as Keep. enemyCount: enemy heroes near (DuelRules.RADIUS); heldNear: the held hero is one of them.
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

-- The "leave" lift (game 098: 11 [SHy-FLIP] windows of 6+ changes with one enemy near showed retreat:0.75 for about
-- a second between laning or attack, against 1 in game 097; earth_spirit t=109-124 flipped laning/retreat 8 times at
-- 65% HP). A leave now lasts LEAVE_KEEP seconds after its last "leave" read, hit or not, and a "take" ends it.
-- Before LANING_SECONDS a leave at 60%+ HP was not lifted (lane trades: lina t=246 at 96%, death_prophet t=602 at
-- 93%); the game 106 decision below replaced that rule. Under LOW_HP the lift is LOW_DESIRE, over Valve's attack
-- mode at 0.95 (huskar t=1155-1165 at 20%: attack 0.95 / retreat 0.75 six times). A why=team-dying leave (the team read, dead
-- in under 2s) is lifted to LOW_DESIRE at any HP and game time, for its whole LEAVE_KEEP (highUntil).
-- A leave read under HIGH_LEAVE_HP whose toDie is under its toKill (it dies first) is lifted to LOW_DESIRE for its
-- whole LEAVE_KEEP too (game 106, #330 item 1: Huskar t=494 `duel-leave why=loses hp=0.46 toKill=16.8 toDie=7.1`,
-- then attack 0.95 beat retreat 0.75 twice by t=495; 38 FLIP windows of 6+ changes with one enemy near).
-- Game 106 decision (#330, the laning stage, DuelRules.LaneDanger): before LANING_SECONDS only a danger leave
-- (why=lane-dying | lane-low | lane-outnumbered) is lifted, to LOW_DESIRE for its whole LEAVE_KEEP like team-dying
-- (at 0.75 it lost to Valve's attack 0.95: the item 1 flip). Any other leave before 10:00 is not lifted at any HP (the
-- old rule skipped it only at 60% HP or more); the duel read gives none, so this is a guard. So the t=494 Huskar leave
-- above (toDie 7.1) is now no leave and no lift in lane (unless a second enemy hero is within 1600: lane-outnumbered);
-- after 10:00 such a read still lifts to 0.96.
-- s: { verdict, why, now, untilAt, highUntil, hp, toKill, toDie (the leave read's; nil when unknown) }. Returns desire
-- (nil: no lift), the new untilAt, the new highUntil.
DuelRules.LEAVE_KEEP = 3
DuelRules.LOW_HP = 0.4
DuelRules.LOW_DESIRE = 0.96
DuelRules.HIGH_LEAVE_HP = 0.5
function DuelRules.LeaveLift(s)
	local untilAt, highUntil = s.untilAt, s.highUntil
	if s.verdict == "take" then
		return nil, nil, nil
	end
	if s.verdict == "leave" then
		if s.why == "team-dying" or s.why == "lane-dying" or s.why == "lane-low" or s.why == "lane-outnumbered" then
			untilAt = s.now + DuelRules.LEAVE_KEEP
			highUntil = untilAt
		elseif (s.now or 0) < DuelRules.LANING_SECONDS then
			return nil, nil, nil
		else
			untilAt = s.now + DuelRules.LEAVE_KEEP
			if (s.hp or 1) < DuelRules.HIGH_LEAVE_HP and s.toDie ~= nil and s.toKill ~= nil and s.toDie < s.toKill then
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

local function Short(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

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

-- The game read for `bot`, once per think time: returns verdict, target (nil when none), why.
function DuelRules.Read(bot)
	local now = DotaTime()
	local cache = bot._duelRead
	if cache ~= nil and cache.at == now then
		return cache.verdict, cache.target, cache.why
	end
	cache = { at = now }
	bot._duelRead = cache
	if not bot:IsAlive() or bot:IsIllusion() then
		bot._duelHeld = nil
		return nil, nil
	end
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
	local towerOnUs = false
	for _, tower in ipairs(bot:GetNearbyTowers(900, true) or {}) do
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			towerOnUs = true
		end
	end
	local hp = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
	-- A gap frame (game 103 fix): the held verdict stays until it runs out or the target changes (DuelRules.GapKeep).
	if not heroHit or #enemies ~= 1 then
		local held = bot._duelHeld
		local heldHandle = nil
		for _, enemy in ipairs(enemies) do
			if held ~= nil and SameHero(held.target, enemy) then
				heldHandle = enemy
			end
		end
		local heldNear = heldHandle ~= nil
		local gapVerdict, clear, gapWhy = DuelRules.GapKeep(held, now, hp, #enemies, heldNear)
		if clear then
			bot._duelHeld = nil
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
	local function EstimatedDps(from, to)
		local ok, damage = pcall(function()
			return from:GetEstimatedDamageToTarget(true, to, 3.0, DAMAGE_TYPE_ALL)
		end)
		return ok and type(damage) == "number" and damage / 3 or 0
	end
	local myDps = EstimatedDps(bot, target)
	local enemyDps = EstimatedDps(target, bot)
	-- Our fighting heroes within ALLY_RADIUS of the target (the bot counted once; whether GetNearbyHeroes lists the bot
	-- itself is not relied on). DuelRules.AllyFights: an ally that only stands near (last-hitting in lane) is left out.
	local allies, teamDps, idle = 1, myDps, 0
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
			else
				idle = idle + 1
			end
		end
	end
	local okMode, botMode = pcall(function()
		return bot:GetActiveMode()
	end)
	local laneBy = DuelRules.InLane(now, okMode and botMode or nil)
	-- In the laning stage: the other enemy heroes within LANE_SECOND_RADIUS (the second laner just outside RADIUS;
	-- game 110, DuelRules.LaneDanger why=lane-outnumbered). Only seen heroes: an unseen one is not listed.
	local laneOthers = nil
	if laneBy ~= nil then
		laneOthers = 0
		for _, enemy in ipairs(bot:GetNearbyHeroes(DuelRules.LANE_SECOND_RADIUS, true, BOT_MODE_NONE) or {}) do
			if
				enemy ~= nil
				and not enemy:IsNull()
				and enemy:IsAlive()
				and not enemy:IsIllusion()
				and not SameHero(enemy, target)
			then
				laneOthers = laneOthers + 1
			end
		end
	end
	local verdict, why, toKill, toDie = DuelRules.Verdict({
		laning = laneBy ~= nil,
		laneOthers = laneOthers,
		enemiesNear = #enemies,
		towerOnUs = towerOnUs,
		myHealth = bot:GetHealth(),
		enemyHealth = target:GetHealth(),
		myDps = myDps,
		enemyDps = enemyDps,
		allies = allies,
		teamDps = teamDps,
		hp = hp,
	})
	local prevHeld = bot._duelHeld
	local kept, wasHeld, revisit = DuelRules.Keep(prevHeld, now, hp, verdict, target, why, toKill, toDie)
	-- The hold kept a verdict against a different read: every 3s per bot ([SHy-FIGHT] duel-hold).
	if wasHeld and verdict ~= nil and verdict ~= kept and now >= (bot._duelHoldLogAt or -999) then
		bot._duelHoldLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s duel-hold kept=%s read=%s why=%s target=%s hp=%.2f age=%.1f toKill=%.1f toDie=%.1f heldToKill=%.1f heldToDie=%.1f allies=%d",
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
				allies
			)
		)
	end
	-- A lost read that the allies near the target turned into no verdict (would have been duel-leave): every 3s.
	if why == "team" and kept == nil and now >= (bot._duelTeamLogAt or -999) then
		bot._duelTeamLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s duel-team-stay target=%s hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f allies=%d idle=%d",
				now,
				Short(bot),
				Short(target),
				hp,
				target:GetHealth() / math.max(1, target:GetMaxHealth()),
				toKill or -1,
				toDie or -1,
				allies,
				idle
			)
		)
	end
	-- A lost read in the laning stage that is no real danger (game 106 decision): no leave, every 3s per bot.
	if why == "lane-trade" and now >= (bot._duelLaneStayLogAt or -999) then
		bot._duelLaneStayLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-FIGHT] t=%.0f %s duel-lane-stay target=%s hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f lane=%s kept=%s others=%d",
				now,
				Short(bot),
				Short(target),
				hp,
				target:GetHealth() / math.max(1, target:GetMaxHealth()),
				toKill or -1,
				toDie or -1,
				laneBy or "-",
				tostring(kept or "-"),
				laneOthers or 0
			)
		)
	end
	if not wasHeld then
		bot._duelHeld = kept ~= nil
				and { verdict = kept, at = now, hp = hp, target = target, why = why, toKill = toKill, toDie = toDie }
			or nil
		if kept ~= nil then
			-- prev= / revisit=: the verdict held before and why it gave way (expired, hp, target, danger, kill-near,
			-- team-dying; "-" when none was held). lift=: the retreat desire this leave lifts to (DuelRules.LeaveLift;
			-- "-" for a take; a leave before 10:00 is a lane danger leave, lifted to 0.96).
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
					"[SHy-FIGHT] t=%.0f %s duel-%s why=%s target=%s hp=%.2f targetHp=%.2f toKill=%.1f toDie=%.1f allies=%d idle=%d prev=%s revisit=%s lift=%s others=%s",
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
					laneOthers ~= nil and tostring(laneOthers) or "-"
				)
			)
		end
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
			return out
		end)
		if ok then
			return result
		end
		return desire
	end
end

return DuelRules
