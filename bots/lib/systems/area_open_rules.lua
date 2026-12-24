-- Area initiators open into packed enemies (#228). Maintainer, 2026-12-23 after game 240: "some heroes are stronger
-- against many enemies like earthshaker, enigma, or sandking ... solo hero like huskar make sense to back off from
-- packed enemies, some are best to initiate against them. make sure there are team to follow up though"; decided with
-- the default on 2026-12-24. Every hero uses one count to engage (allies near the target against enemies near it,
-- or a team fight already running), so an Earthshaker with Blink and Echo Slam ready stays out of four packed enemies
-- like a Huskar would. The exception, for the heroes of SPELLS only: the spell (and Blink when the path lands by
-- Blink) is ready, MIN_CAUGHT+ enemy heroes stand inside the spell's radius around the landing point, and
-- MIN_FOLLOWERS+ allies above FOLLOWER_HP HP and not retreating can reach that point within FOLLOW_SECONDS (walking,
-- or by their own Blink). Otherwise the old count rule stays; heroes not in SPELLS are unchanged. Pure rules: the bot
-- reads are in area_open.lua. The numbers are the decision's, not game data.
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

local AreaOpenRules = {}

AreaOpenRules.MIN_CAUGHT = 3
AreaOpenRules.MIN_FOLLOWERS = 2
AreaOpenRules.FOLLOWER_HP = 0.5
AreaOpenRules.FOLLOW_SECONDS = 2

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

-- A Blink item's range (items.txt blink_range through GameValues.Item), or nil for any other item.
function AreaOpenRules.BlinkRange(itemName)
	local item = GameValues.Item[itemName]
	if item == nil or type(item.blink_range) ~= "number" then
		return nil
	end
	return item.blink_range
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

-- Can this ally follow the opener? a: { self, alive, illusion, hp (0-1), retreating, dist, speed, blinkRange }.
function AreaOpenRules.IsFollower(a)
	if a == nil or a.self or not a.alive or a.illusion then
		return false
	end
	if (a.hp or 0) <= AreaOpenRules.FOLLOWER_HP or a.retreating then
		return false
	end
	return AreaOpenRules.FollowerEta(a.dist, a.speed, a.blinkRange) <= AreaOpenRules.FOLLOW_SECONDS
end

-- How many of the allies (a list of IsFollower inputs) can follow.
function AreaOpenRules.CountFollowers(allies)
	local count = 0
	for _, ally in ipairs(allies or {}) do
		if AreaOpenRules.IsFollower(ally) then
			count = count + 1
		end
	end
	return count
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

return AreaOpenRules
