-- Pure rules of the team blackboard (team_board.lua, #466): entry expiry, a hero's fight readiness, the power read at a
-- fight spot, and the team's engage call at a defend spot. They take plain numbers and tables, so
-- tests/test_team_board_rules.lua can pin them with game values; team_board.lua is the only code that reads the bot API.
--
-- The engage call (maintainer, live game a725c4a: "for this decision per team, do we implement in that team blackboard?
-- check for skill readiness, and initiate when all are ready to follow up"). The 16:10 case: Radiant held their top T2
-- against four heroes until t=955, then went in on head count alone (`lane-initiate why=allies-grouped power=no
-- allyRaw=570 enemyRaw=646`), each bot on its own read (Largo `why=stronger allyRaw=373 enemyRaw=125` from a 1600 read
-- while Bloodseeker still waited, Techies `blast-skip why=initiate2-outnumbered`); Largo died at t=966, Bloodseeker at
-- t=969. One call per spot, read by every defender:
--   hold         fewer of us at the spot than FollowersNeeded, or the power read is against us;
--   chip         a hold while enemy heroes stand inside our tower's range: hit from outside their reach, the tower works;
--   ready-check  enough of us there and the read not against us: wait for an opener and enough fight-ready followers,
--                at most READY_CHECK_MAX seconds, then go with who is ready if the read still is not against us;
--   go           the opener goes first; the followers commit when it cast, or FOLLOW_MAX seconds after the go.
-- A call is latched LATCH_SECONDS: it changes before that only to go from a ready-check (ready, or its timeout), at the
-- ready-check timeout, on an override, and between hold and chip (the same "do not engage" call). Override: our tower
-- under TOWER_FALLING_HP or an ally caught (disabled while heroes hit it) goes with whoever is ready when enough are
-- (need, at least GO_MIN_READY) and the read is not against us; a falling T1 against FAR_HOLD_ENEMIES or more holds
-- (game 213 fix; Step).
--
-- The numbers are map-scale choices of the maintainer's decision (issue #466, 2026-12-19), not game data.
local TeamBoardRules = {}

-- An entry without its own expiry lives this long (seconds).
TeamBoardRules.DEFAULT_TTL = 2
-- A hero writes its readiness at most this often (seconds); the entry lives READY_TTL.
TeamBoardRules.READY_EVERY = 1
TeamBoardRules.READY_TTL = 2.5
-- The call's inputs (heroes at the spot, the power read) are refreshed at most this often per spot (seconds).
TeamBoardRules.CALL_EVERY = 0.5
-- A call stays at least this long (seconds), except for the changes listed at the top.
TeamBoardRules.LATCH_SECONDS = 5
-- A ready-check waits at most this long for an opener and its followers (seconds).
TeamBoardRules.READY_CHECK_MAX = 4
-- On a go, the followers commit at the latest this long after it (seconds), cast or not (a hero file may refuse the cast:
-- Techies' blast-skip at t=959).
TeamBoardRules.FOLLOW_MAX = 1
-- Enemy heroes at the spot (in sight, or seen there in the last FOG_SEEN seconds) that make a team call; below that the
-- old lane rules decide (the grouped push of #303: GROUP_ENEMIES).
TeamBoardRules.MIN_ENEMIES = 3
TeamBoardRules.FOG_SEEN = 5
-- The spot's enemy count is the lane read's (#303 TeamGroupRules.LaneEnemies, the same numbers; team_board.lua uses
-- Fu.TeamGroup's when it is loaded): the most of the heroes in sight, the fog count (the danger map's enemies seen in the
-- last FOG_COUNT_SEEN s that could be within its 1200 of the tower in its 5 s horizon) and the forecast count (enemies
-- last seen within FORECAST_RADIUS of the tower in the last FORECAST_SEEN s). Game 213: the board counted 3 (in sight,
-- or last seen within 1600 in 5 s) where the lane read had fog=4-5 forecast=4-5, so it went in at t=1051, 1436 and 2069
-- while the lane rule held; an invisible Riki and a Sniper standing back drop out of the 1600 read.
TeamBoardRules.FOG_COUNT_SEEN = 5
TeamBoardRules.FORECAST_RADIUS = 2500
TeamBoardRules.FORECAST_SEEN = 10
-- Our heroes within this distance of the spot are at it (defend.lua's defendRadius).
TeamBoardRules.PRESENT_RADIUS = 1600
-- A hero counts as ready (and may open) only this close to the spot: within reach of the fight. A hero 1500 out
-- (Bloodseeker at t=955, toSpot=1701) would follow seconds late. The hold spot is 700 behind the tower, spread 150.
TeamBoardRules.READY_REACH = 1100
-- The opener must also be in reach of the nearest enemy hero seen at the spot (TeamBoardRules.OpenReach: its listed
-- opener spell's cast range + OPEN_WALK, else READY_REACH) and running the defend Think (it stamped the board in the
-- last DEFEND_FRESH seconds). Live game 5037a70 t=872: the go named Primal Beast, who gave no defend step for 2.7 s
-- (`role=opener after=2.7`) and was 1330 from Huskar at t=874. A flat 1100 to the enemies was too short: the board's
-- hold spot is 700 behind the tower and its range ~750, so an enemy outside it is ~1450 from a holding hero.
TeamBoardRules.DEFEND_FRESH = 1
-- The walk an opener may make before its spell's cast range (units; a map-scale choice of the maintainer, 2026-12-19).
TeamBoardRules.OPEN_WALK = 400
-- A go's step comes before the defend forecast's pre-defend hold (#388) while the bot is this close to the spot: the
-- spot radius, as every defender there reads the call.
TeamBoardRules.GO_REACH = 1600
-- A previous forecast step counts this long for the board-over-forecast log (seconds).
TeamBoardRules.OVER_FORECAST_SECONDS = 2
-- Tower HP ratio under which the tower is falling (the override; defend.lua gives a lane up under 0.25 too).
TeamBoardRules.TOWER_FALLING_HP = 0.25
-- Power ratio (ours / theirs) bands: under AGAINST_RATIO the read is against us, under LOSING_RATIO clearly losing,
-- FOR_RATIO and up for us; between AGAINST_RATIO and FOR_RATIO even.
TeamBoardRules.AGAINST_RATIO = 0.9
TeamBoardRules.LOSING_RATIO = 0.6
TeamBoardRules.FOR_RATIO = 1.1
-- A hero under this HP ratio does not count as fight-ready.
TeamBoardRules.READY_HP = 0.3
-- A go at the ready-check timeout needs at least this many fight-ready heroes at the spot; an override's go too.
TeamBoardRules.GO_MIN_READY = 2
-- An ally at the spot that cast a listed opener (OPENERS) in the last OPENER_CAST_WINDOW s, or is in its cast point now,
-- in any mode, a human too (live game 236: of Radiant's 30 calls none named an opener, because CanOpen needs the defend
-- Think and Primal Beast's Onslaught runs in his own hold; t=834 he went in alone while the call read
-- `ready-check why=opener ready=0/3`). The call goes for the others (why=opener-cast) unless the read is losing or
-- blind, with OPENER_CAST_MIN_PRESENT of us at the spot (the caster counted). A choice, not game data. Game 237 fix
-- (OpenerCastGate): not when the caster was retreating (the cast is an escape, not an opener), not with fewer of us
-- there than the call needs, not on a read against us with fewer ready than it needs, and only with the caster near
-- an enemy hero (its reach read, within CastReach of the spell it cast).
TeamBoardRules.OPENER_CAST_WINDOW = 3
TeamBoardRules.OPENER_CAST_MIN_PRESENT = 2
-- This many enemy heroes disabled at once at the spot is an opened fight, whoever opened it and with what spell: the
-- call goes when enough of us are there and the read is not against us (why=disabled), without waiting for an opener or
-- for ready followers. Game 253 t=2353, Dire's top T1, after Earthshaker's Echo Slam (not in OPENERS):
-- `state=ready-check why=opener ready=0/3 power=for r=1.29 enemies=4 present=3 need=3 disabled=3`; Life Stealer and
-- Lion, 700 away, were sent back and Earthshaker died (maintainer: "min 39 ES initiation did not followed up by
-- others"). A choice, not game data; the allies outside a defend call follow by open_fight.lua (#228).
TeamBoardRules.OPEN_DISABLED = 2
-- Against this many enemy heroes or more: a hold waits at the far spot (FarHold), an even read with some of them unseen
-- is against us (Against), and a falling T1 is not defended (Step's override).
TeamBoardRules.FAR_HOLD_ENEMIES = 4
-- The board line repeats at most this often while the call is not hold (seconds).
TeamBoardRules.LOG_EVERY = 5
-- The team's deficit (game 216 fix, find216a finding 1): behind by NW_BEHIND or more in net worth ((ours - theirs) /
-- theirs), or by LVL_BEHIND or more average levels, the power read's bars rise with it: the ratio is divided by
-- (1 + deficit), deficit = the larger of the net worth part and LVL_STEP per level behind (the larger, not the sum: an
-- item and a level gap come together, and the power formula already sees part of both). While behind, an "even" read
-- is against us too, so a go needs the raised "for" bar, FOR_RATIO * (1 + deficit). Live game 216 t=2113, Radiant top
-- T2: `go why=ready power=for r=1.38` at nwLead=-0.28 lvlLead=-2.6 (bar 1.41: a hold), 5 of ours dead for 1; t=1470
-- the same at nwLead=-0.27, r=1.32 (bar 1.40), 3 for 1. Map-scale choices of this fix, not game data.
TeamBoardRules.NW_BEHIND = 0.2
TeamBoardRules.LVL_BEHIND = 2
TeamBoardRules.LVL_STEP = 0.1
TeamBoardRules.DEFICIT_MAX = 1
-- An alive enemy hero not in sight may be at the spot (the power read counts it, game 216 fix) when its last-seen spot
-- is within PRESENT_RADIUS + REACH_SPEED * (seconds since seen) of the tower, or it was never seen: the invisible Riki
-- of t=2113 (`[SHy-FOGCAST] caster=riki spell=item_urn_of_shadows` during the fight; no count placed him). A hero seen
-- elsewhere a moment ago does not count. REACH_SPEED is about a booted hero's move speed (a map-scale choice,
-- unverified; a TP is faster and is not covered). It feeds only the power read (EnemyPower, Against), not the head
-- count, the MIN_ENEMIES gate or the far hold.
TeamBoardRules.REACH_SPEED = 350
-- An enemy hero out of sight who was under LEFT_HURT_HP when last seen has left the fight: for LEFT_HURT_SECONDS he
-- counts neither in the spot's number of enemies nor in the power read (LeftHurt). Game 252, Dire bottom T1: Bloodseeker
-- teleported home at 0.10 HP (t=842-845) and the call counted him until t=855: `hold why=timeout-power power=even
-- r=0.95 enemies=4 seen=2 may=4` at t=845, three of ours fight-ready 1500 behind the tower. Without him that read is
-- 462 against 364 (r=1.27) and the ready-check of t=836 ends in a go; the three went in at t=855, on the maintainer's
-- ping, and killed two for none.
-- 20 s: at the fountain he went from 0.08 to 0.82 HP in 13 s (t=845-858), and a second TP waits 80 s (items.txt
-- item_tpscroll AbilityCooldown). 0.25 is a choice, below READY_HP, where a hero of ours stops counting as ready.
TeamBoardRules.LEFT_HURT_HP = 0.25
TeamBoardRules.LEFT_HURT_SECONDS = 20
-- Game 242 (the spot's count reads it since the game 245 fix; a map-scale choice of the fix plan, not game data):
--   HOLD_NEAR: a hero within this of its own hold point (team_board.lua HoldSpot) waits there; HoldOut counts those the
--     spot count leaves out (farther than PRESENT_RADIUS from the tower: the far spot, 1500 behind it with a 150 spread,
--     is 1350-1650 out).
TeamBoardRules.HOLD_NEAR = 600
-- The far hold is kept (FarKeep, night 12-23 fix, item 14) FAR_KEEP_SECONDS after its last far read, while the call
-- stays a hold or chip and more than FAR_RELEASE_ENEMIES enemy heroes are counted at the spot. Game 242 mid2
-- t=841-848: Techies, Bloodseeker and Io went 700, 1500, 700, 1500 as the count went 3, 4, 3, 4 (44 flips within 6 s
-- in the game). Map-scale choices of the fix plan, not game data.
TeamBoardRules.FAR_KEEP_SECONDS = 5
TeamBoardRules.FAR_RELEASE_ENEMIES = 2
-- Enough of us wait near our T2 (FullNear). Maintainer, 2026-12-25: "yes they were too far and not chipping to defend.
-- let's try closer". Game 251, Radiant bottom T2: all five stood at the far spot (t=1125-1145 `hold_behind=1500 far=power
-- present=5`, r 0.98 / 0.82 / 0.88 against 4-5) while the tower went from full HP to 0.44 in 10 s. At a tower of
-- FULL_TIER with FULL_PRESENT of ours there and a power ratio of FULL_RATIO or more the hold stays at the near spot,
-- whatever its reason, and goes back only under FULL_KEEP_PRESENT or FULL_KEEP_RATIO. Choices, not game data.
-- It asked for all five and 0.8 at first, and that was too rare: game 252, Radiant bottom T2, four or five there at 0.60 to
-- 0.75 from t=928 on, near for 2 s only (t=958-960), and the tower went from full HP to 0.08. In games 240 to 252 it fits
-- 8 of 175 T2 hold lines against 4+; four at 0.6 (LOSING_RATIO: every read that is not losing) fits 48. Maintainer,
-- 2026-12-25: "let's try bots wait closer to t2, and let them chip when waiting for allies to arrive".
TeamBoardRules.FULL_TIER = 2
TeamBoardRules.FULL_PRESENT = 4
TeamBoardRules.FULL_RATIO = 0.6
TeamBoardRules.FULL_KEEP_PRESENT = 3
TeamBoardRules.FULL_KEEP_RATIO = 0.5
-- A cast is an escape, not an opener (OpenerCastGate's "retreat", night 12-23 fix, items 7 and 24), when the caster
-- retreated (retreat mode, or a retreat desire of 0.9 or more: hero_state.lua bot._retreatHighAt) from ESCAPE_WINDOW s
-- before the cast on. On a read against us (Against) the call follows a cast only with an enemy hero at the spot
-- disabled (stunned, rooted, hexed or nightmared), or a ratio of at least OPENER_AGAINST_RATIO (an even read held for
-- the deficit or the fog). Game 242: the four opener-cast gos at power=against (t=1114, 1171, 1259, 1698; r 0.64-0.77)
-- cost 7 of ours for 0 kills; at t=1259 and t=1698 the caster had just printed `duel-leave ... lift=0.96`
-- (`drop=release:Retreat`) and cast in the cast override's mode, not retreat. Choices of the fix plan, not game data.
TeamBoardRules.ESCAPE_WINDOW = 2
TeamBoardRules.OPENER_AGAINST_RATIO = 0.95
-- A go whose named opener (a CanOpen opener, not a cast one) has neither committed nor cast this long after the go is
-- dropped to a hold (why=opener-held; night 12-23 fix, item 11; game 238: Techies `role=opener after=8.4`).
TeamBoardRules.OPENER_HELD_MAX = 3

-- Spells that start a fight, from the hero files' ability names (checked in the 2026-12-11 game data,
-- scripts/npc/heroes/npc_dota_hero_<name>.txt). Blast Off is techies_suicide. Any castable ultimate that targets enemies
-- is an opener too (the generic rule: the bot API does not say which spell stuns).
TeamBoardRules.OPENERS = {
	primal_beast_onslaught = true,
	primal_beast_pulverize = true,
	puck_dream_coil = true,
	puck_illusory_orb = true,
	largo_catchy_lick = true,
	techies_suicide = true,
	bloodseeker_rupture = true,
}

-- The key fight items a readiness entry reports (main slots).
TeamBoardRules.KEY_ITEMS = {
	item_blink = "blink",
	item_overwhelming_blink = "blink",
	item_swift_blink = "blink",
	item_arcane_blink = "blink",
	item_black_king_bar = "bkb",
	item_force_staff = "force",
	item_hurricane_pike = "force",
}

-- The fallback head count when team_group_rules.lua (#303) is not loaded: the same numbers as its FollowersNeeded
-- (MIN_FOLLOWERS 2, INITIATE_SLACK 1, BIG_PUSH_ENEMIES 4 needs at least BIG_PUSH_MIN_GROUPED 3): 2 against 3, 3
-- against 4, 4 against 5.
function TeamBoardRules.FollowersNeeded(enemies)
	enemies = enemies or 0
	local floor = enemies >= 4 and 3 or 2
	return math.max(floor, enemies - 1)
end

-- Is an entry still on the board at now?
function TeamBoardRules.IsLive(entry, now)
	return entry ~= nil and entry.expires ~= nil and now < entry.expires
end

-- Was a listed opener just cast? phase: in its cast point now; cooldown: the spell's full cooldown at its level,
-- remaining: its cooldown left (our own spells read, docs/BOT_API_RUNTIME.md; an enemy's do not).
function TeamBoardRules.OpenerCastNow(phase, cooldown, remaining)
	if phase == true then
		return true
	end
	if type(cooldown) ~= "number" or type(remaining) ~= "number" or cooldown <= 0 or remaining <= 0 then
		return false
	end
	return remaining >= cooldown - TeamBoardRules.OPENER_CAST_WINDOW
end

-- How long ago a listed opener was cast (OpenerCastNow's inputs): 0 in its cast point, else its cooldown spent; nil
-- when it does not read.
function TeamBoardRules.CastAgo(phase, cooldown, remaining)
	if phase == true then
		return 0
	end
	if type(cooldown) ~= "number" or type(remaining) ~= "number" or cooldown <= 0 or remaining <= 0 then
		return nil
	end
	return math.max(0, cooldown - remaining)
end

-- Was a cast an escape (night 12-23 fix, items 7 and 24)? castAt the cast's time, retreatAt the caster's last retreat
-- (retreat mode, or a retreat desire of 0.9 or more; nil: none seen). A retreat from ESCAPE_WINDOW s before the cast on
-- (after it too) makes it one. Game 242 t=1698: Puck `duel-leave ... lift=0.96` and `drop=release:Retreat` at t=1697,
-- the Orb at t=1698 in the cast override's mode; the board read his mode at the read, not at the cast.
function TeamBoardRules.EscapeCast(castAt, retreatAt)
	if castAt == nil or retreatAt == nil then
		return false
	end
	return retreatAt >= castAt - TeamBoardRules.ESCAPE_WINDOW
end

-- Does an ability's target team (ABILITY_TARGET_TEAM: 1 friendly, 2 enemy, 3 both) include enemies?
function TeamBoardRules.TargetsEnemy(targetTeam)
	return type(targetTeam) == "number" and targetTeam % 4 >= 2
end

-- A hero's fight readiness from its spells: spells = { { name, castable, ult, enemy, area }, ... } (castable: trained,
-- not passive or hidden, off cooldown with the mana for it; enemy: its target team includes enemies; area: a point or
-- area spell with no target team). Returns fightReady (a castable spell that targets enemies, an area spell, an
-- ultimate or a listed opener), opener (the listed opener ready, else a castable enemy ultimate; nil when none) and
-- listed (the opener is one of OPENERS). Area spells count because the game files give many point nukes and disables
-- no target team (2026-12-11 data: puck_illusory_orb and puck_dream_coil have no AbilityUnitTargetTeam); a point
-- blink counts too, an over-count the power read still gates.
function TeamBoardRules.Readiness(spells)
	local fightReady, opener, listed = false, nil, false
	for _, spell in ipairs(spells or {}) do
		if spell.castable then
			if spell.enemy or spell.ult or spell.area or TeamBoardRules.OPENERS[spell.name] then
				fightReady = true
			end
			if TeamBoardRules.OPENERS[spell.name] then
				if not listed then
					opener, listed = spell.name, true
				end
			elseif spell.ult and spell.enemy and opener == nil then
				opener = spell.name
			end
		end
	end
	return fightReady, opener, listed
end

-- The HP weight of a hero's power: 0.5 at a quarter HP or less, 1 at full (Fu.WeAreStronger's readiness range).
function TeamBoardRules.HpWeight(hp)
	hp = hp or 1
	local w = 0.5 + 0.5 * (hp - 0.25) / 0.75
	return math.max(0.5, math.min(1, w))
end

-- A hero's power, the same formula as Fu.WeAreStronger's raw read (combat.lua): log(1 + raw offensive power) *
-- sqrt(attack damage * attack speed * 5), times its HP weight.
function TeamBoardRules.HeroPower(rawOffensive, attackDamage, attackSpeed, hp)
	local swing = math.max(0, (attackDamage or 0) * (attackSpeed or 0) * 5)
	return math.log(1 + math.max(0, rawOffensive or 0)) * math.sqrt(swing) * TeamBoardRules.HpWeight(hp)
end

-- The forecast's count at a tower (#303 TeamGroupRules.ForecastCount): enemies = the danger map's entries { x =, y =,
-- unseen = seconds since seen, at the last-seen spot }, x / y the tower.
function TeamBoardRules.ForecastCount(enemies, x, y)
	local count, radius2 = 0, TeamBoardRules.FORECAST_RADIUS * TeamBoardRules.FORECAST_RADIUS
	for _, e in ipairs(enemies or {}) do
		local dx, dy = (e.x or 0) - (x or 0), (e.y or 0) - (y or 0)
		if (e.unseen or 0) <= TeamBoardRules.FORECAST_SEEN and dx * dx + dy * dy <= radius2 then
			count = count + 1
		end
	end
	return count
end

-- The enemy count at the spot and what made it: the most of seen (in sight), fog and forecast; src "seen", "fog" or
-- "forecast" (seen on a tie with it, then fog), as the lane read's LaneSrc.
function TeamBoardRules.SpotCount(seen, fog, forecast)
	seen, fog, forecast = seen or 0, fog or 0, forecast or 0
	local counted = math.max(seen, fog, forecast)
	if seen >= counted then
		return counted, "seen"
	elseif fog >= counted then
		return counted, "fog"
	end
	return counted, "forecast"
end

-- An enemy hero's power as last known: power = HeroPower at full HP when last in sight (DangerMap.LastPower; nil: never
-- seen), hp = his HP share then, ago = the seconds since. After LEFT_HURT_SECONDS he counts as healed. nil when unknown.
function TeamBoardRules.LastKnownPower(power, hp, ago)
	if power == nil then
		return nil
	end
	if hp == nil or ago == nil or ago > TeamBoardRules.LEFT_HURT_SECONDS then
		hp = 1
	end
	return power * TeamBoardRules.HpWeight(hp)
end

-- The enemy side of the read: the power of the heroes in sight plus, for each enemy counted at the spot but not in
-- sight, the average last known power of the unseen ones that may be there (knownPower = their sum, known = how many;
-- LastKnownPower). One of whom nothing is known counts with the average of those in sight, as every unseen one did
-- before. Maintainer, 2026-12-25: "yes let's try using average last known strength". The old number moved with who
-- happened to be in sight: game 252 bottom T2 from r=0.83 (t=958) to 0.59 (t=960) with the same four counted, game 244
-- top T2 from enemy=2307 (one in sight) to 1010 (all four) in 5 s (t=2681-2686). In games 240 to 252 somebody counted was
-- out of sight in 436 of 557 board lines.
function TeamBoardRules.EnemyPower(seenPower, seen, counted, knownPower, known)
	seenPower, seen, counted, known = seenPower or 0, seen or 0, counted or 0, known or 0
	if seen <= 0 then
		return seenPower
	end
	local missing = math.max(0, counted - seen)
	local asKnown = math.min(missing, known)
	local power = seenPower + seenPower / seen * (missing - asKnown)
	if asKnown > 0 then
		power = power + (knownPower or 0) / known * asKnown
	end
	return power
end

-- The team's deficit for the power read (0 when not behind): nwPct = (our net worth - theirs) / theirs (nil: unknown,
-- only the levels count), lvlLead = our average level - theirs (nil: unknown).
function TeamBoardRules.Deficit(nwPct, lvlLead)
	local nwPart, lvlPart = 0, 0
	if nwPct ~= nil and nwPct <= -TeamBoardRules.NW_BEHIND then
		nwPart = -nwPct
	end
	if lvlLead ~= nil and lvlLead <= -TeamBoardRules.LVL_BEHIND then
		lvlPart = -lvlLead * TeamBoardRules.LVL_STEP
	end
	return math.min(TeamBoardRules.DEFICIT_MAX, math.max(nwPart, lvlPart))
end

-- May an enemy hero not in sight be at the spot? dist from its last-seen spot to the tower, ago the seconds since it
-- was seen (either nil: never seen, it may be anywhere).
function TeamBoardRules.MayBeAt(dist, ago)
	if ago == nil or dist == nil then
		return true
	end
	return dist <= TeamBoardRules.PRESENT_RADIUS + TeamBoardRules.REACH_SPEED * math.max(0, ago)
end

-- Has an enemy hero left the fight nearly dead? hp = his HP share when last in sight (nil: unknown), ago = the seconds
-- since (nil: never seen). One in sight never has: the reads weigh him by his HP.
function TeamBoardRules.LeftHurt(hp, ago)
	return hp ~= nil
		and ago ~= nil
		and ago > 0
		and ago <= TeamBoardRules.LEFT_HURT_SECONDS
		and hp < TeamBoardRules.LEFT_HURT_HP
end

-- The danger map's enemies without those who left nearly dead (LeftHurt); the same table when none did.
function TeamBoardRules.StillFighting(enemies)
	local kept = nil
	for index, e in ipairs(enemies or {}) do
		if TeamBoardRules.LeftHurt(e.hp, e.unseen) then
			if kept == nil then
				kept = {}
				for i = 1, index - 1 do
					kept[i] = enemies[i]
				end
			end
		elseif kept ~= nil then
			kept[#kept + 1] = e
		end
	end
	return kept or enemies or {}
end

-- The power read: "blind" (no enemy hero in sight to read), "losing", "against", "even" or "for", the ratio and the raw
-- ratio (ally / enemy). deficit (Deficit; nil or 0 when not behind) divides the ratio, so every bar rises with it.
function TeamBoardRules.PowerTag(ally, enemy, seen, deficit)
	if (seen or 0) <= 0 then
		return "blind", 0, 0
	end
	if (enemy or 0) <= 0 then
		return "for", 99, 99
	end
	local raw = (ally or 0) / enemy
	local ratio = raw / (1 + math.max(0, deficit or 0))
	if ratio < TeamBoardRules.LOSING_RATIO then
		return "losing", ratio, raw
	elseif ratio < TeamBoardRules.AGAINST_RATIO then
		return "against", ratio, raw
	elseif ratio < TeamBoardRules.FOR_RATIO then
		return "even", ratio, raw
	end
	return "for", ratio, raw
end

-- How close to the nearest enemy hero an opener must be: a listed opener spell with a cast range (read from the ability
-- handle: Onslaught, Catchy Lick, Blast Off and Dream Coil each have their own) reaches castRange + OPEN_WALK; any other
-- opener (a generic enemy ultimate, or a spell that reports no cast range) READY_REACH.
function TeamBoardRules.OpenReach(entry)
	local castRange = entry ~= nil and entry.listed and tonumber(entry.castRange) or nil
	if castRange ~= nil and castRange > 0 then
		return castRange + TeamBoardRules.OPEN_WALK
	end
	return TeamBoardRules.READY_REACH
end

-- How close to the nearest enemy hero an ally that just cast a listed opener must be for the call to follow it (game 237
-- fix): the spell's reach (OpenReach: its cast range + OPEN_WALK, READY_REACH when it reports none), at most READY_REACH,
-- the old fixed bar. Pulverize (cast range 200, 2026-12-11 game data) reaches 600; the others 1100.
function TeamBoardRules.CastReach(castRange)
	local reach = TeamBoardRules.OpenReach({ listed = true, castRange = castRange })
	return math.min(TeamBoardRules.READY_REACH, reach)
end

-- May the call follow an ally that just cast a listed opener (s.openerCast = { name, spell, reach, limit, retreating }:
-- reach the caster's distance to the nearest enemy hero seen, nil when none is seen; limit its CastReach; retreating
-- true when the cast was an escape: the caster in retreat mode, or EscapeCast)? Returns ok and the skip reason:
-- "retreat" (a cast while retreating is an escape, not an opener), "losing" / "blind" (the read), "alone" (fewer than
-- OPENER_CAST_MIN_PRESENT of us), "short" (fewer of us at the spot than s.need), "unready" (a read against us, Against,
-- with fewer than need fight-ready), "against" (a read against us with no enemy hero at the spot disabled, s.disabled,
-- and s.ratio under OPENER_AGAINST_RATIO; night 12-23 fix, items 7 and 24), "reach-unknown" (no enemy hero seen near
-- the caster) or "far" (the caster farther than its limit). Game 242: the opener-cast gos at power=against r=0.64-0.85
-- (t=1029, 1114, 1171, 1259, 1698) lost 7 of ours for 1 kill; t=1171 printed `opener-cast-skip why=losing` and, the same
-- second, a go on the next read at r=0.64 (Bloodseeker, Techies and Puck dead at t=1174-1180). Game 237: t=1182
-- `go why=opener-cast ready=2/3 need=4 power=against` after Puck's Orb (Io died 0 v 4, Puck 1 v 5: short); t=1325
-- `ready=3/5 need=4 power=against` after Techies' Blast Off, who died alone a second later (unready); both escapes
-- cast while retreating (maintainer, 2026-12-23: retreat). Live game 236 t=834 (`ready=0/3 need=2 power=for`, Primal
-- Beast's Onslaught, a won fight) still follows: an even or "for" read needs the head count only, since ready counts
-- heroes near the tower, not near the fight.
function TeamBoardRules.OpenerCastGate(s)
	local cast = s.openerCast
	if cast == nil then
		return false, "none"
	end
	if cast.retreating == true then
		return false, "retreat"
	end
	if s.power == "losing" or s.power == "blind" then
		return false, s.power
	end
	local present, ready, need = s.present or 0, s.ready or 0, s.need or 1
	if present < TeamBoardRules.OPENER_CAST_MIN_PRESENT then
		return false, "alone"
	end
	if present < need then
		return false, "short"
	end
	local against = TeamBoardRules.Against(s)
	if ready < math.max(need, TeamBoardRules.GO_MIN_READY) and against then
		return false, "unready"
	end
	if against and (s.disabled or 0) <= 0 and (s.ratio or 0) < TeamBoardRules.OPENER_AGAINST_RATIO then
		return false, "against"
	end
	if cast.reach == nil then
		return false, "reach-unknown"
	end
	if cast.reach > (cast.limit or TeamBoardRules.READY_REACH) then
		return false, "far"
	end
	return true, nil
end

-- Is an ally retreating, so it is not named the opener (game 364 fix, PR #514 item 11)? inRetreat: its active mode is
-- retreat; hardUntil: the end of the retreat mode's hard hold (mode_retreat_generic.lua bot._hardRetreatUntil, 2-3 s
-- from a hard retreat); leaveUntil: the end of its outnumbered leave hold (bot._outnumberedLeaveUntil, LEAVE_HOLD 3 s,
-- extended while they outnumber us). The holds count before the mode: the retreat desire is set in the frame before the
-- mode changes. Game 364 t=1191, Radiant top T2: `[SHy-RETREAT] viper hard-retreat healthy-outnumbered ... leave=true`,
-- then the go named Viper the same second (`engage ... state=go why=ready opener=viper`); he left the hold at t=1194
-- (`leave-hold-end age=3.1`) and opened 2.9 s after the go (`lane-initiate role=opener after=2.9`) while Kunkka and
-- Phantom Assassin had gone in at 0.7 s and 1 s. Returns retreating and its source ("mode", "leave", "hold"; nil when not).
function TeamBoardRules.Retreating(inRetreat, hardUntil, leaveUntil, now)
	if inRetreat == true then
		return true, "mode"
	end
	if type(now) ~= "number" then
		return false, nil
	end
	if type(leaveUntil) == "number" and now < leaveUntil then
		return true, "leave"
	end
	if type(hardUntil) == "number" and now < hardUntil then
		return true, "hold"
	end
	return false, nil
end

-- CanOpen without the retreat check: an opener spell, the defend Think, not blind, and in reach.
local function OpensIfStaying(entry)
	if entry.opener == nil or entry.inDefend ~= true or entry.blind == true then
		return false
	end
	local reach = entry.enemyDist
	if reach == nil then
		reach = entry.dist
	end
	return (reach or math.huge) <= TeamBoardRules.OpenReach(entry)
end

-- May a ready entry open? It has an opener spell, runs the defend Think (inDefend), is not blind (entry.blind: its own
-- sight has no enemy hero; game 216 fix: Puck opened at t=2113 on a strength read with `power=blind enemyRaw=0`), the
-- nearest enemy hero seen at the spot is within OpenReach (enemyDist; nil: none seen, the spot distance counts), and it
-- is not retreating (entry.retreating, TeamBoardRules.Retreating; game 364 fix). The defend Think's stamp
-- (DEFEND_FRESH) does not show a retreat: a bot that stamped it 0.5 s ago may be in its hard retreat hold now.
function TeamBoardRules.CanOpen(entry)
	return OpensIfStaying(entry) and entry.retreating ~= true
end

-- Counts the readiness entries at the spot: entries = { { alive, dist, enemyDist, inDefend, hp, fightReady, opener,
-- listed, castRange, caught, name, pid }, ... }. Returns present (within PRESENT_RADIUS), ready (fight-ready within READY_REACH),
-- the opener entry (ready and CanOpen: a listed opener first, then the nearest to the enemies), caught (an ally at the
-- spot disabled while heroes hit it), skipped (ready heroes with an opener spell that CanOpen refused) and retreatSkips
-- (those of them CanOpen refused only for retreating, game 364 fix: the list, nil when none; the next one opens).
function TeamBoardRules.Count(entries)
	local present, ready, opener, caught, skipped, retreatSkips = 0, 0, nil, false, 0, nil
	for _, entry in ipairs(entries or {}) do
		if entry.alive ~= false and (entry.dist or math.huge) <= TeamBoardRules.PRESENT_RADIUS then
			present = present + 1
			if entry.caught then
				caught = true
			end
			if
				entry.fightReady
				and (entry.hp or 1) >= TeamBoardRules.READY_HP
				and not entry.caught
				and (entry.dist or math.huge) <= TeamBoardRules.READY_REACH
			then
				ready = ready + 1
				if entry.opener ~= nil and not TeamBoardRules.CanOpen(entry) then
					skipped = skipped + 1
					if entry.retreating == true and OpensIfStaying(entry) then
						retreatSkips = retreatSkips or {}
						retreatSkips[#retreatSkips + 1] = entry
					end
				elseif entry.opener ~= nil then
					local reach = entry.enemyDist or entry.dist or 0
					local best = opener ~= nil and (opener.enemyDist or opener.dist or 0) or 0
					if
						opener == nil
						or (entry.listed and not opener.listed)
						or (entry.listed == opener.listed and reach < best)
					then
						opener = entry
					end
				end
			end
		end
	end
	return present, ready, opener, caught, skipped, retreatSkips
end

local RANK = { hold = 0, chip = 0, ["ready-check"] = 1, go = 2 }
function TeamBoardRules.Rank(state)
	return RANK[state] or 0
end

local function newCall(prev, state, why, now, s)
	local call = {
		state = state,
		why = why,
		since = now,
		latchUntil = now + TeamBoardRules.LATCH_SECONDS,
		checkSince = state == "ready-check" and now or nil,
		goAt = state == "go" and now or nil,
		opener = nil,
	}
	if state == "go" and why == "opener-cast" then
		-- The fight is already opened: name the caster, so no follower waits for another opener (Release: "cast").
		call.opener = s.openerCast.name
		-- Its player id too (night 12-23 fix, item 11), so the caster's own line reads role=opener, not follower.
		call.openerPid = s.openerCast.pid
		call.openerSpell = s.openerCast.spell
		call.openerCast = true
		-- The caster's reach at the go and its limit (CastReach), for the board line (opener_reach= / opener_limit=).
		call.openerReach, call.openerLimit = s.openerCast.reach, s.openerCast.limit
	elseif state == "go" and why ~= "disabled" then
		local opener = s.opener
		call.opener = opener ~= nil and opener.name or nil
		call.openerPid = opener ~= nil and opener.pid or nil
		call.openerSpell = opener ~= nil and opener.opener or nil
	end
	if prev ~= nil and TeamBoardRules.Rank(prev.state) == TeamBoardRules.Rank(state) then
		-- Same state with a new reason, or hold <-> chip: keep the clocks, so an enemy stepping in and out of the
		-- tower's range does not restart the latch.
		call.since, call.latchUntil = prev.since, prev.latchUntil
		call.checkSince = prev.checkSince
		if prev.state == state then
			call.goAt = prev.goAt
			call.opener, call.openerPid, call.openerSpell = prev.opener, prev.openerPid, prev.openerSpell
		end
	end
	return call
end

-- Is the power read against us? s.power "against", "losing" or "blind" is; an "even" one is too while the team is behind
-- (s.deficit > 0, Deficit; why "power-behind", game 216 fix), and against FAR_HOLD_ENEMIES or more when some of them are
-- not in sight (s.seen below the count: the larger of s.enemies and s.powerEnemies, the heroes that may be there):
-- where they are is a guess (until 2026-12-25 their power was one too, EnemyPower). Live game 213 t=1436, Radiant mid
-- T2: the board saw 3 of the 4 the lane read counted (`fog=4 forecast=4`) and the lane rule held on `power=no allyRaw=692
-- enemyRaw=843 raw_enemies=4`; counted as 4, the board's read is 715 against 516 * 4 / 3 = 688, r=1.04 "even", and it
-- went in (`go why=ready ready=3/4`): Puck, Techies and Io died within 8 s. Returns against and the hold's why: "power",
-- "power-behind" for an even read while behind, or "power-fog" for the guessed even read.
function TeamBoardRules.Against(s)
	local power = s.power
	if power == "against" or power == "losing" or power == "blind" then
		return true, "power"
	end
	if power == "even" and (s.deficit or 0) > 0 then
		return true, "power-behind"
	end
	local enemies = math.max(s.enemies or 0, s.powerEnemies or 0)
	if power == "even" and enemies >= TeamBoardRules.FAR_HOLD_ENEMIES and (s.seen or enemies) < enemies then
		return true, "power-fog"
	end
	return false, nil
end

-- The next call at a spot. call = the current one (nil: none yet); s = {
--   need       heroes of ours the call needs at the spot (FollowersNeeded of the enemies there)
--   present    our heroes at the spot (Count), those on the far hold included (HoldOut; not while the call is a go)
--   ready      fight-ready heroes of ours at the spot (Count)
--   opener     the opener entry (Count), or nil
--   caught     an ally at the spot caught (Count)
--   power      PowerTag's tag (with the team's deficit)
--   deficit    the team's deficit (Deficit; 0 when not behind), for Against
--   enemies    enemy heroes counted at the spot (SpotCount); seen: those in sight (both for Against)
--   powerEnemies  the count the power read used: enemies plus those that may be there (MayBeAt), for Against
--   tier       the tower's tier (1 or 2: the override does not defend a falling T1 against FAR_HOLD_ENEMIES or more)
--   towerHp    the tower's HP ratio (nil: unknown)
--   inTower    enemy heroes inside our tower's attack range
--   openerCast an ally at the spot that just cast a listed opener ({ name, spell, reach, limit, retreating, pid };
--              OpenerCastNow), or nil; the call follows it only when OpenerCastGate allows
--   ratio      PowerTag's ratio (for OpenerCastGate)
--   disabled   enemy heroes at the spot disabled now (for OpenerCastGate and OPEN_DISABLED)
--   openerHeld seconds the current go's named opener has neither committed nor cast (0 or nil: not held; a go at
--              OPENER_HELD_MAX or more drops to a hold, why=opener-held)
-- }. Returns the call and whether its state changed.
-- The override (a falling tower or a caught ally) goes only with ready >= need (at least GO_MIN_READY) and the read not
-- against us (Against). Live game 213: t=916 `go why=ally-caught ready=1/4`, and t=2069 `go why=tower-falling ready=2/4`
-- at a top T1 the lane read counted five at (`fog=5 forecast=5`; `lane-hold why=tower-falling-outnumbered` the same
-- second), each lost three or four of ours. Its holds: <reason>-losing (a losing or blind read), -power (against, or the
-- guessed even read), -outnumbered (a T1 against FAR_HOLD_ENEMIES or more), -short (too few ready; for a go already on,
-- too few of us there, as on the plain path).
function TeamBoardRules.Step(call, s, now)
	local prev = call
	local prevState = prev ~= nil and prev.state or nil
	local power = s.power
	local against, againstWhy = TeamBoardRules.Against(s)
	local present, ready, need = s.present or 0, s.ready or 0, s.need or 1
	local want, why, free = nil, nil, prev == nil
	local falling = s.towerHp ~= nil and s.towerHp <= TeamBoardRules.TOWER_FALLING_HP
	if prevState == "go" and not prev.openerCast and (s.openerHeld or 0) >= TeamBoardRules.OPENER_HELD_MAX then
		-- The named opener neither committed nor cast in OPENER_HELD_MAX s (night 12-23 fix, item 11; game 238 Techies
		-- `role=opener after=8.4 ready=1/3 power=against`): the go ends, through its latch.
		return newCall(prev, (s.inTower or 0) > 0 and "chip" or "hold", "opener-held", now, s), true
	end
	if prevState == "go" and now < prev.latchUntil then
		return prev, false
	end
	if s.openerCast ~= nil and prevState ~= "go" and TeamBoardRules.OpenerCastGate(s) then
		-- Someone went in: follow at once, through the latch (a go's latch is kept above). A cast the gate refuses falls
		-- through to the rules below, as with no cast.
		want, why, free = "go", "opener-cast", true
	elseif
		prevState ~= "go"
		and not against
		and (s.disabled or 0) >= TeamBoardRules.OPEN_DISABLED
		and present >= math.max(need, TeamBoardRules.OPENER_CAST_MIN_PRESENT)
	then
		-- The fight is open already: no opener is named (newCall), so every follower commits at once (Release).
		want, why, free = "go", "disabled", true
	elseif falling or s.caught then
		local reason = falling and "tower-falling" or "ally-caught"
		if power == "losing" or power == "blind" then
			want, why = "hold", reason .. "-losing"
		elseif against then
			want, why = "hold", reason .. "-power"
		elseif s.tier == 1 and (s.enemies or 0) >= TeamBoardRules.FAR_HOLD_ENEMIES then
			want, why = "hold", reason .. "-outnumbered"
		elseif prevState ~= "go" and ready < math.max(need, TeamBoardRules.GO_MIN_READY) then
			want, why = "hold", reason .. "-short"
		elseif prevState == "go" and present < need then
			-- A go already on keeps on the head count as the plain path does: five seconds into the fight its spells are
			-- used and its HP is down, so the ready count would end it in the middle.
			want, why = "hold", reason .. "-short"
		else
			want, why = "go", reason
		end
		-- An override acts at once, through the latch (a go's latch is kept above).
		free = true
	elseif prevState == "ready-check" then
		local timedOut = now - (prev.checkSince or now) >= TeamBoardRules.READY_CHECK_MAX
		if s.opener ~= nil and ready >= need and not against then
			want, why, free = "go", "ready", true
		elseif timedOut then
			free = true
			if against then
				want, why = "hold", "timeout-power"
			elseif present < need then
				want, why = "hold", "timeout-short"
			elseif ready < TeamBoardRules.GO_MIN_READY then
				want, why = "hold", "timeout-unready"
			else
				want, why = "go", "timeout"
			end
		else
			want, why = "ready-check", s.opener ~= nil and "followers" or "opener"
		end
	elseif present < need then
		want, why = "hold", "short"
	elseif against then
		want, why = "hold", againstWhy
	elseif prevState == "go" then
		want, why = "go", "kept"
	elseif s.opener ~= nil and ready >= need then
		want, why = "go", "ready"
	else
		want, why = "ready-check", s.opener ~= nil and "followers" or "opener"
	end
	if want == "hold" and (s.inTower or 0) > 0 then
		want = "chip"
	end
	if prevState == "go" and want == "go" then
		-- A go that still holds (or an override that keeps it) re-latches: it ends LATCH_SECONDS after the last read
		-- that kept it.
		prev.latchUntil = now + TeamBoardRules.LATCH_SECONDS
		return prev, false
	end
	if prevState ~= nil and TeamBoardRules.Rank(want) == TeamBoardRules.Rank(prevState) then
		-- hold <-> chip, or a ready-check that goes on: no latch between them.
		free = true
	end
	if prevState ~= nil and not free and now < prev.latchUntil then
		return prev, false
	end
	if prevState == want and prev.why == why then
		return prev, false
	end
	return newCall(prev, want, why, now, s), prevState ~= want
end

-- Do enough of us stay near our T2 (the constants above)? fullAt: the last read that said so with a ratio (nil: none);
-- within FAR_KEEP_SECONDS of it the lower keep numbers count, and a read with nobody in sight (power "blind", ratio 0)
-- changes nothing.
function TeamBoardRules.FullNear(s, fullAt, now)
	if s.tier ~= TeamBoardRules.FULL_TIER then
		return false
	end
	local on = fullAt ~= nil and (now or fullAt) - fullAt < TeamBoardRules.FAR_KEEP_SECONDS
	if s.power == "blind" then
		return on
	end
	return (s.present or 0) >= (on and TeamBoardRules.FULL_KEEP_PRESENT or TeamBoardRules.FULL_PRESENT)
		and (s.ratio or 0) >= (on and TeamBoardRules.FULL_KEEP_RATIO or TeamBoardRules.FULL_RATIO)
end

-- Does a hold or chip call wait at the far hold spot (team_board.lua FAR_HOLD_BEHIND, 1500 behind the tower) instead
-- of the near one (HOLD_BEHIND, 700)? Against FAR_HOLD_ENEMIES or more enemy heroes at the spot, when too few of us are
-- there (present < need), or when the hold is for power: the call's why is "power" / "timeout-power", or the read is
-- losing or blind. Live game 213, t=1004 (16:44), Dire mid T1: `state=chip why=power ready=3/3 power=losing enemies=4
-- in_tower=4`; present = need = 3, so Huskar waited 700 behind a tower four heroes stood under, was Ruptured and died at
-- t=1011, while the lane rule seconds before had said `lane-hold why=power-no hold_behind=1500`. A ready-check (and a
-- go's wait) stays near: the team is about to go in. An override's hold (tower-falling-* / ally-caught-*, game 213 fix)
-- against 4+ is far too: the call does not go in there. Against fewer than FAR_HOLD_ENEMIES (but more than
-- FAR_RELEASE_ENEMIES) a losing or blind read holds far too (night 12-23 fix, item 14: game 242 t=843, mid2
-- `state=chip why=power enemies=3 power=losing` held at 700 between two far holds). Returns far (bool) and why ("short",
-- "power", "power-losing", "power-blind", "override", "read-losing" / "read-blind" against fewer than 4, "full" when
-- enough of us stay near our T2 (FullNear, fullAt), or nil when near).
function TeamBoardRules.FarHold(state, why, s, fullAt, now)
	s = s or {}
	if state ~= "hold" and state ~= "chip" then
		return false, nil
	end
	if (s.enemies or 0) < TeamBoardRules.FAR_HOLD_ENEMIES then
		if (s.enemies or 0) > TeamBoardRules.FAR_RELEASE_ENEMIES and (s.power == "losing" or s.power == "blind") then
			return true, "read-" .. s.power
		end
		return false, nil
	end
	if TeamBoardRules.FullNear(s, fullAt, now) then
		return false, "full"
	end
	if (s.present or 0) < (s.need or 0) then
		return true, "short"
	end
	if why == "power" or why == "timeout-power" or why == "power-fog" or why == "power-behind" then
		return true, "power"
	end
	if s.power == "losing" or s.power == "blind" then
		return true, "power-" .. s.power
	end
	if
		type(why) == "string"
		and (string.sub(why, 1, 14) == "tower-falling-" or string.sub(why, 1, 12) == "ally-caught-")
	then
		return true, "override"
	end
	return false, nil
end

-- Keeps a far hold through a dip in the count (night 12-23 fix, item 14). far / farWhy: FarHold's answer now; state the
-- call's state; s its inputs; kept the spot's record from the last read ({ at = the last far read, why = its reason },
-- nil: none). A far read renews the record. A near read on a hold or chip stays far (why "kept") while the last far read
-- is under FAR_KEEP_SECONDS old and more than FAR_RELEASE_ENEMIES enemy heroes are counted; a ready-check or go ends
-- it, and so do enough of us near our T2 (farWhy "full"). Returns far, its why and the record to keep (nil when none).
function TeamBoardRules.FarKeep(far, farWhy, state, s, kept, now)
	if far then
		return true, farWhy, { at = now, why = farWhy }
	end
	if farWhy == "full" then
		return false, farWhy, nil
	end
	if state ~= "hold" and state ~= "chip" then
		return false, nil, nil
	end
	if
		kept ~= nil
		and now - (kept.at or -math.huge) < TeamBoardRules.FAR_KEEP_SECONDS
		and ((s or {}).enemies or 0) > TeamBoardRules.FAR_RELEASE_ENEMIES
	then
		return true, "kept", kept
	end
	return false, nil, nil
end

-- How many of ours wait at their hold point but outside the spot count (hold_out=, game 242; the spot read
-- adds those on the far hold to present since the game 245 fix): members = { { alive, towerDist, holdDist }, ... },
-- towerDist the distance to the
-- tower, holdDist to the hero's own hold point. Game 242 t=811-816, Radiant mid T1 (the tower at -1234,-1232: `[SHy-PUSH]
-- hit-target ... to=-1234,-1232` with dist= the distance to it): all five on the far hold, three of them 1625-1720 from
-- the tower (`[SHy-STUCK]` at=), and the line read present=2-3. Counting them would not have changed that call: it held
-- far on the power read (t=753 `present=4 need=4 far=power`; t=758-788 Puck dead) and then on the falling-T1 override
-- against 4-5 (t=786-835; t=812 `present=3 need=3 far=override`).
function TeamBoardRules.HoldOut(members)
	local count = 0
	for _, member in ipairs(members or {}) do
		if
			member.alive ~= false
			and (member.towerDist or 0) > TeamBoardRules.PRESENT_RADIUS
			and (member.holdDist or math.huge) <= TeamBoardRules.HOLD_NEAR
		then
			count = count + 1
		end
	end
	return count
end

-- The call a spot's read makes on its own (the hold-spot line's out_call=): a fresh Step (no latch, no ready-check clock)
-- on s, and FarHold on it. Returns the state, its why and far (bool).
function TeamBoardRules.FreshCall(s, now)
	local call = TeamBoardRules.Step(nil, s, now or 0)
	return call.state, call.why, TeamBoardRules.FarHold(call.state, call.why, s) == true
end

-- Does a go at a spot hold for a bot this far from it (dist), so the go's step comes before the defend forecast's
-- pre-defend hold (#388, live game 5037a70 t=875-881: Puck `lane-fight why=board`, then `forecast-hold why=hold-only`
-- in the same second)? The call must be a go inside its latch, refreshed by a defender in the last fresh seconds, and
-- the bot within GO_REACH. A hold, chip or ready-check call never overrides the forecast. For a bot that committed to
-- this go (committed; night 12-23 fix, item 12) the go holds without a refresh while its latch runs, and past the latch
-- until the next read decides it (no read since the latch ended, at most fresh seconds after it). Game 242: t=718 Primal
-- Beast, Puck and Bloodseeker `go-miss why=stale committed=true read_age=2.0-2.3` inside the t=716 go's latch, then
-- `forecast-hold`; t=1176 Techies the same 222 from the spot (died t=1180); t=715 Primal Beast `go-miss why=latch
-- committed=true read_age=0.3` a second before the read that kept the go (t=716).
function TeamBoardRules.GoHolds(call, readAt, now, dist, fresh, committed)
	return TeamBoardRules.GoMiss(call, readAt, now, dist, fresh, committed) == nil
		and call ~= nil
		and call.state == "go"
end

-- Why a go does not hold for a bot (GoHolds false on a go call): "latch" (it ran out), "stale" (no defender refreshed
-- it in the last fresh seconds) or "reach" (the bot is more than GO_REACH from the spot); nil when it holds or the call
-- is not a go. committed: the bot committed to this go (GoHolds). For the [SHy-BOARD] go-miss line (game 213, tracker
-- item 12: pudge t=1181 and warlock t=1188 printed `forecast-hold` within 5 s of a go at the Dire mid T1; Warlock's go
-- step the same second had toSpot=1542, at the edge of GO_REACH, so the cause is likely the reach, not proven).
function TeamBoardRules.GoMiss(call, readAt, now, dist, fresh, committed)
	if call == nil or call.state ~= "go" then
		return nil
	end
	fresh = fresh or 2
	local latchUntil = call.latchUntil or -math.huge
	if now >= latchUntil then
		local undecided = committed == true and (readAt or -math.huge) < latchUntil and now - latchUntil <= fresh
		if not undecided then
			return "latch"
		end
	elseif committed ~= true and now - (readAt or -math.huge) > fresh then
		return "stale"
	end
	if (dist or math.huge) > TeamBoardRules.GO_REACH then
		return "reach"
	end
	return nil
end

-- Why a go held for a committed bot that it would not hold for another (the go-kept line): "stale" (no refresh in the
-- last fresh seconds) or "latch-end" (the latch ran out and no read decided it yet); nil when the go holds for anyone,
-- or does not hold.
function TeamBoardRules.GoKept(call, readAt, now, dist, fresh)
	if not TeamBoardRules.GoHolds(call, readAt, now, dist, fresh, true) then
		return nil
	end
	local miss = TeamBoardRules.GoMiss(call, readAt, now, dist, fresh, false)
	if miss == "latch" then
		return "latch-end"
	end
	return miss
end

-- Did the go take the think from the defend forecast? The bot's previous defend step was a forecast one (forecast-hold,
-- forecast-farm) in the last OVER_FORECAST_SECONDS, or the forecast lifted its defend desire (defendWhy pre-defend).
function TeamBoardRules.OverForecast(prevStep, prevStepAt, defendWhy, now)
	if defendWhy == "pre-defend" then
		return true
	end
	return type(prevStep) == "string"
		and string.sub(prevStep, 1, 9) == "forecast-"
		and now - (prevStepAt or -math.huge) <= TeamBoardRules.OVER_FORECAST_SECONDS
end

-- Does a call keep a bot this far from its spot (dist) off a creep snipe (team roam's last-hit snipe, through the
-- overlay or as a mode)? A ready-check or a go, refreshed by a defender in the last fresh seconds, with the bot within
-- PRESENT_RADIUS. A hold or chip call does not (a far hold may farm). The snipe won team roam as a mode in defend mode
-- and took the think from the defend step: game 244 t=1650-1651 Windrunner, the named opener, `walk-hit
-- mode=defend_tower_mid` and `snipe-path path=mode` as the mid T2 call went go at t=1651; she committed at t=1653
-- (`role=opener release=opener after=2.5 waited=0.0`). Game 286 t=1918 Necrophos the same at the bot T2 (after=1.1).
function TeamBoardRules.SnipeHeld(state, readAt, now, dist, fresh)
	if state ~= "go" and state ~= "ready-check" then
		return false
	end
	if now - (readAt or -math.huge) > (fresh or 2) then
		return false
	end
	return (dist or math.huge) <= TeamBoardRules.PRESENT_RADIUS
end

-- May a follower commit on a go call? The opener itself always may. s = { isOpener, openerCast (its opener spell left
-- ready or is being cast), openerAlive }. Returns ok and why: "opener", "no-opener", "cast", "opener-dead", "timer", or
-- "wait".
function TeamBoardRules.Release(call, now, s)
	if call == nil or call.state ~= "go" then
		return false, "no-go"
	end
	s = s or {}
	if s.isOpener then
		return true, "opener"
	end
	if call.opener == nil then
		return true, "no-opener"
	end
	if s.openerCast or call.openerCast then
		return true, "cast"
	end
	if s.openerAlive == false then
		return true, "opener-dead"
	end
	if now >= (call.goAt or now) + TeamBoardRules.FOLLOW_MAX then
		return true, "timer"
	end
	return false, "wait"
end

-- A go is watched in every mode (TeamBoard.WatchGo, #514 items 3 and 60) for this long after it started: a bot that
-- fights at the spot from another mode in that time commits to it. Longer than a go's latch (LATCH_SECONDS) plus a
-- second, so a kept go is covered; a choice of the fix, not game data.
TeamBoardRules.WATCH_GO_SECONDS = 6
-- A follower not committed this long after the go prints where it is (`[SHy-BOARD] go-away`): FOLLOW_MAX plus half a
-- second of think cadence, the bound of PR #514 item 3.
TeamBoardRules.GO_AWAY_AFTER = 1.5

-- Does a bot's active mode fight the target it has (TeamBoard's FightingAt)? Attack mode, and team roam (its help-core
-- and gank steps hit a hero). Games 388 t=1290 (Muerta `help-core-keep target=tiny`) and 410 t=3060 (Grimstroke and
-- Centaur `help-core-keep target=undying`): team roam took the followers 0.5-1 s after the go and they fought the
-- heroes at the tower from it. Retreat and the defend modes are not: the defend Think commits its own bots (GoBranch).
function TeamBoardRules.FightMode(mode)
	return mode == BOT_MODE_ATTACK or mode == BOT_MODE_TEAM_ROAM
end

-- Is a bot watched for a go (TeamBoard.WatchGo)? goAt the go's start; committedGoAt the go the bot committed to
-- (bot._boardGoAt); follower true when it was in reach at the go (call.goPids); seenGoAt the go it read in the defend
-- Think (bot._boardGoSeen). A bot not committed yet, within WATCH_GO_SECONDS of the go, that the go counts on (a
-- follower, or one that saw it) is.
function TeamBoardRules.GoWatch(goAt, committedGoAt, follower, seenGoAt, now)
	if goAt == nil or committedGoAt == goAt then
		return false
	end
	if now - goAt > TeamBoardRules.WATCH_GO_SECONDS then
		return false
	end
	return follower == true or seenGoAt == goAt
end

-- Has a watched follower stayed out of the go long enough for its go-away line (GO_AWAY_AFTER)?
function TeamBoardRules.GoAway(goAt, now, follower)
	return follower == true and goAt ~= nil and now - goAt >= TeamBoardRules.GO_AWAY_AFTER
end

return TeamBoardRules
