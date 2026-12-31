-- Area initiators open into packed enemies (#228). Maintainer, 2026-12-23 after game 240: "some heroes are stronger
-- against many enemies like earthshaker, enigma, or sandking ... solo hero like huskar make sense to back off from
-- packed enemies, some are best to initiate against them. make sure there are team to follow up though"; decided with
-- the default on 2026-12-24. Every hero uses one count to engage (allies near the target against enemies near it,
-- or a team fight already running), so an Earthshaker with Blink and Echo Slam ready stays out of four packed enemies
-- like a Huskar would. The exception, for the heroes of SPELLS only: the spell (and Blink when the path lands by
-- Blink) is ready, MIN_CAUGHT+ enemy heroes stand inside the spell's radius around the landing point, and
-- MIN_FOLLOWERS+ allies above FOLLOWER_HP HP and not retreating can reach that point within the follower time
-- (walking, or by their own Blink). Otherwise the old count rule stays; heroes not in SPELLS are unchanged. Pure
-- rules: the bot reads are in area_open.lua. The numbers are the decision's, not game data.
-- The follower time (maintainer, 2026-12-25, after games 244-246: "apply default answer for open decisions"; the
-- default on #228: "3.5 s for an opener that blinks, 2 s kept for one that walks in, and the hold line prints the
-- nearest ally's eta"): FOLLOW_SECONDS for an opener that walks in or casts from where it stands,
-- FOLLOW_SECONDS_BLINK for one whose own path lands by Blink. With one limit of 2 s no Blink opener fired in games
-- 244-246: the landing can be a Blink away (blink_range 1200 in items.txt, about 3.6 s on foot at 330 speed), so
-- allies standing next to the opener never counted (all four via=blink-slam holds: why=followers followers=0).
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

local AreaOpenRules = {}

AreaOpenRules.MIN_CAUGHT = 3
AreaOpenRules.MIN_FOLLOWERS = 2
AreaOpenRules.FOLLOWER_HP = 0.5
AreaOpenRules.FOLLOW_SECONDS = 2
AreaOpenRules.FOLLOW_SECONDS_BLINK = 3.5

-- The area spell of each area initiator. radius: the spell's radius key in the game files (GameValues, per ability
-- level; 2026-12-11 values: Echo Slam 700, Black Hole 420, Reverse Polarity pull_radius 430, Chronosphere 500, Ravage
-- 1250, Epicenter epicenter_radius_base 450 (it grows per pulse), Vacuum 325/400/475/550, Overgrowth 800, Rain of
-- Chaos aoe 600). generic: the generic Blink initiate may use the exception for this hero, because the hero's own
-- file casts the spell on landing while going on someone. Not generic:
--   Magnus: his file casts Reverse Polarity only in a team fight (2+ allies in attack mode), so a generic Blink would
--     land him alone; his own Blink + RP combos take the exception instead.
--   Sand King: Epicenter has a 2 s cast point and goes before the Blink; his file has no Blink combo (not wired).
--   Warlock: Rain of Chaos has a 900 cast range and his file already casts it into 3+ heroes with no ally check; a
--     Blink onto the target would only put a backliner inside the pack (listed for the shared table, not wired).
-- PR #518's SpreadRules.AREA (the hold-back against these spells, not on main yet) lists the same spells: the two
-- can share one table once both are merged.
AreaOpenRules.SPELLS = {
	npc_dota_hero_earthshaker = { ability = "earthshaker_echo_slam", radius = "echo_slam_damage_range", generic = true },
	npc_dota_hero_enigma = { ability = "enigma_black_hole", radius = "radius", generic = true },
	npc_dota_hero_magnataur = { ability = "magnataur_reverse_polarity", radius = "pull_radius", generic = false },
	npc_dota_hero_faceless_void = { ability = "faceless_void_chronosphere", radius = "radius", generic = true },
	npc_dota_hero_tidehunter = { ability = "tidehunter_ravage", radius = "radius", generic = true },
	npc_dota_hero_sand_king = { ability = "sandking_epicenter", radius = "epicenter_radius_base", generic = false },
	npc_dota_hero_dark_seer = { ability = "dark_seer_vacuum", radius = "radius", generic = true },
	npc_dota_hero_treant = { ability = "treant_overgrowth", radius = "radius", generic = true },
	npc_dota_hero_warlock = { ability = "warlock_rain_of_chaos", radius = "aoe", generic = false },
}

-- The area spell entry of a hero (unit name), or nil.
function AreaOpenRules.Spell(heroName)
	return AreaOpenRules.SPELLS[heroName]
end

-- The spell's radius at an ability level (nil: the highest) from the game files, or nil when they have none.
function AreaOpenRules.Radius(entry, level)
	if entry == nil then
		return nil
	end
	local radius = GameValues.Get(entry.ability, entry.radius, level)
	if type(radius) ~= "number" or radius <= 0 then
		return nil
	end
	return radius
end

-- A Blink item's range (items.txt blink_range through GameValues.BlinkRange), or nil for any other item.
function AreaOpenRules.BlinkRange(itemName)
	local range = (GameValues.BlinkRange or {})[itemName]
	if type(range) ~= "number" then
		return nil
	end
	return range
end

-- Seconds an ally needs to reach a point dist away at speed; with its own Blink of blinkRange ready the Blink is taken
-- as instant and only the rest is walked. math.huge when it has to walk and cannot move.
function AreaOpenRules.FollowerEta(dist, speed, blinkRange)
	local walk = dist or math.huge
	if blinkRange ~= nil and blinkRange > 0 then
		walk = math.max(0, walk - blinkRange)
	end
	if walk <= 0 then
		return 0
	end
	if speed == nil or speed <= 0 then
		return math.huge
	end
	return walk / speed
end

-- The follower time of a path: FOLLOW_SECONDS_BLINK when the opener's own path lands by Blink (the via=blink* paths,
-- the callers' needsBlink), FOLLOW_SECONDS for every other path. A follower's own Blink is FollowerEta's, not this.
function AreaOpenRules.FollowSeconds(byBlink)
	if byBlink then
		return AreaOpenRules.FOLLOW_SECONDS_BLINK
	end
	return AreaOpenRules.FOLLOW_SECONDS
end

-- The follower checks that are not about time: an allied hero other than the opener, alive, not an illusion, above
-- FOLLOWER_HP, not retreating and not hitting a building (it stays on that). a: { self, alive, illusion, hp (0-1),
-- retreating, onBuilding, dist, speed, blinkRange }.
function AreaOpenRules.MayFollow(a)
	if a == nil or a.self or not a.alive or a.illusion then
		return false
	end
	if (a.hp or 0) <= AreaOpenRules.FOLLOWER_HP or a.retreating or a.onBuilding then
		return false
	end
	return true
end

-- Can this ally follow the opener within limit seconds (FollowSeconds; FOLLOW_SECONDS when left out)?
function AreaOpenRules.IsFollower(a, limit)
	if not AreaOpenRules.MayFollow(a) then
		return false
	end
	return AreaOpenRules.FollowerEta(a.dist, a.speed, a.blinkRange) <= (limit or AreaOpenRules.FOLLOW_SECONDS)
end

-- How many of the allies (a list of IsFollower inputs) can follow within limit seconds.
function AreaOpenRules.CountFollowers(allies, limit)
	local count = 0
	for _, ally in ipairs(allies or {}) do
		if AreaOpenRules.IsFollower(ally, limit) then
			count = count + 1
		end
	end
	return count
end

-- The smallest FollowerEta among the allies who pass MayFollow, whatever the limit (the lines' eta=): how far the
-- nearest ally who could follow is from the landing point. nil when no ally passes.
function AreaOpenRules.NearestEta(allies)
	local nearest = nil
	for _, ally in ipairs(allies or {}) do
		if AreaOpenRules.MayFollow(ally) then
			local eta = AreaOpenRules.FollowerEta(ally.dist, ally.speed, ally.blinkRange)
			if nearest == nil or eta < nearest then
				nearest = eta
			end
		end
	end
	return nearest
end

-- The lines' eta= text: seconds with one decimal, or "-" with no eta (nil) or one that never arrives (math.huge).
function AreaOpenRules.EtaText(eta)
	if type(eta) ~= "number" or eta ~= eta or eta == math.huge then
		return "-"
	end
	return string.format("%.1f", eta)
end

-- The lines' limit= text: the follower time that applied, written as 2 or 3.5 (FOLLOW_SECONDS when left out).
function AreaOpenRules.LimitText(limit)
	return string.format("%g", tonumber(limit) or AreaOpenRules.FOLLOW_SECONDS)
end

-- May the area initiator open now? s: { retreating, spellReady, needsBlink, blinkReady, caught, followers }.
-- Returns ok and why: "ok", or the first reason it may not: "retreat", "spell", "blink", "caught", "followers".
function AreaOpenRules.Verdict(s)
	if s.retreating then
		return false, "retreat"
	end
	if not s.spellReady then
		return false, "spell"
	end
	if s.needsBlink and not s.blinkReady then
		return false, "blink"
	end
	if (s.caught or 0) < AreaOpenRules.MIN_CAUGHT then
		return false, "caught"
	end
	if (s.followers or 0) < AreaOpenRules.MIN_FOLLOWERS then
		return false, "followers"
	end
	return true, "ok"
end

-- A charge path (#515): Primal Beast's Onslaught at heroes (bots/heroes/hero_primal_beast.lua X.ConsiderOnslaught,
-- the engage branch). Maintainer, 2026-12-30: "go" on the plan: he charges at heroes only when MIN_FOLLOWERS+ allies
-- can reach the landing within the charge time (wind-up + travel), he has CHARGE_HP HP or more, and the enemy count
-- at the landing counts the fogged ones from last-seen info. Games 211, 212, 228, 253: 8 of 17 and 8 of 14 deaths came
-- within 4 s of his own charge or Trample, and game 253 had charges at 38-43% HP with death 6-8 s later. The escape,
-- teleport-interrupt and farm charges are not gated. Not SPELLS / Verdict: a charge catches one target (no
-- MIN_CAUGHT) and keeps the hero file's own count (allies near the target against the enemies there, CHARGE_RADIUS).
-- CHARGE_HP and CHARGE_RADIUS are choices (the plan's "about 50%", the hero file's old count radius), not game data.
-- CHARGE_RECHECK: a held charge is read again after this many seconds (a choice: the fog and follower reads are not
-- run on every think of a hold); a charge that goes always comes from a fresh read.
AreaOpenRules.CHARGE_HP = 0.5
AreaOpenRules.CHARGE_RADIUS = 1200
AreaOpenRules.CHARGE_RECHECK = 0.25
-- The followers a charge needs (maintainer, 2026-12-31: "adjust the primal beast follower according to how many
-- enemies in target landing"): CHARGE_SMALL_FOLLOWERS when the enemy heroes at the landing (in sight + fog) are
-- CHARGE_SMALL_FIGHT or fewer (a lane 2v2, a lone target), MIN_FOLLOWERS for more. Game 340: with 2 needed, every lane
-- charge was held (allies=2: one follower at most) and so were charges at a lone Io with an ally beside him (t=1610,
-- t=2129 followers=1 eta=0.0). The deaths of games 211 and 212 came from charges into team fights. Choices, not data.
AreaOpenRules.CHARGE_SMALL_FIGHT = 2
AreaOpenRules.CHARGE_SMALL_FOLLOWERS = 1

-- How many followers a charge at a landing with this many enemy heroes (in sight + fog) needs.
function AreaOpenRules.ChargeFollowersNeeded(enemies)
	if (enemies or 0) <= AreaOpenRules.CHARGE_SMALL_FIGHT then
		return AreaOpenRules.CHARGE_SMALL_FOLLOWERS
	end
	return AreaOpenRules.MIN_FOLLOWERS
end

-- Seconds from the cast to the landing: the wind-up the release timer waits (the hero file's remap of the distance
-- onto 0.3 .. chargeup_time) plus the travel at charge_speed (heroes/npc_dota_hero_primal_beast.txt, 2026-12-11:
-- charge_speed 1200, chargeup_time 2.2, max_distance 2000). No speed read (nil or 0): the wind-up only.
function AreaOpenRules.ChargeSeconds(windup, dist, chargeSpeed)
	local seconds = math.max(0, windup or 0)
	if chargeSpeed ~= nil and chargeSpeed > 0 and dist ~= nil and dist > 0 then
		seconds = seconds + dist / chargeSpeed
	end
	return seconds
end

-- May the charge at heroes go? s: { hp (0-1), allies (ours within CHARGE_RADIUS of the landing, the charger too),
-- seen (enemy heroes in sight within CHARGE_RADIUS of it), fogged (enemy heroes out of sight known near it),
-- followers (allies who reach it within the charge time) }. Returns ok and why: "ok", or the first reason it may not,
-- cheapest read first: "hp", "count" (the seen ones alone outnumber ours: the old rule), "fog" (the fogged ones tip
-- it), "followers".
function AreaOpenRules.ChargeVerdict(s)
	if (s.hp or 0) < AreaOpenRules.CHARGE_HP then
		return false, "hp"
	end
	local allies, seen = s.allies or 0, s.seen or 0
	if allies < seen then
		return false, "count"
	end
	if allies < seen + (s.fogged or 0) then
		return false, "fog"
	end
	if (s.followers or 0) < AreaOpenRules.ChargeFollowersNeeded(seen + (s.fogged or 0)) then
		return false, "followers"
	end
	return true, "ok"
end

-- The charge lines' count text: a number, or "-" when that read was not made.
function AreaOpenRules.CountText(n)
	if type(n) ~= "number" then
		return "-"
	end
	return string.format("%d", n)
end

return AreaOpenRules
