-- Pure rules for what Io's Spirits and Overcharge may cost in lane (#47, game 251, maintainer: "while harassing using
-- spirit (please consider managing her mana)"). Plain values in, so tests/test_wisp_mana_rules.lua checks them without
-- the bot API.
-- Game file npc_dota_hero_wisp.txt (2026-12-11): wisp_spirits mana 90/100/110/120, cooldown 15, five Spirits, one a
-- second, on a circle of default_radius 425 (200 to 650 when steered in or out; the bots do not steer yet), each hits a
-- hero within hero_hit_radius 110; wisp_overcharge mana 40/60/80/100; wisp_tether mana 40; wisp_relocate mana 175.
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

local WispManaRules = {}

local ORBIT = GameValues.Get("wisp_spirits", "default_radius") or 425
local ORBIT_MAX = GameValues.Get("wisp_spirits", "max_range") or 650
local HIT = GameValues.Get("wisp_spirits", "hero_hit_radius") or 110

-- No Spirit reaches a hero farther than this, however it is steered (the old rule cast at 800).
WispManaRules.REACH = ORBIT_MAX + HIT
-- The ring the unsteered Spirits hit in, with a step of room on both sides: she and the target move while they spawn.
WispManaRules.SLACK = 75
WispManaRules.RING_NEAR = ORBIT - HIT - WispManaRules.SLACK
WispManaRules.RING_FAR = ORBIT + HIT + WispManaRules.SLACK

-- The mana a harass cast in lane leaves her: one Tether, and Relocate when it is ready, else one more Spirits for a
-- real fight. o.tetherCost, o.spiritsCost, o.relocateCost (each 0 while not learned; Relocate also 0 on cooldown).
function WispManaRules.HarassReserve(o)
	return (o.tetherCost or 0) + math.max(o.spiritsCost or 0, o.relocateCost or 0)
end

-- Cast Spirits at the enemy heroes now? o.dist (the nearest enemy hero, nil: none), o.laning, o.fight (a real fight in
-- lane: she is chased, or an ally near her is being saved or goes on a hurt hero), o.mana, o.spiritsCost, o.tetherCost,
-- o.relocateCost. Returns cast, why. After the laning stage only the reach counts, as before.
function WispManaRules.SpiritsCast(o)
	if o.dist == nil or o.dist > WispManaRules.REACH then
		return false, "reach"
	end
	if not o.laning then
		return true, "fight"
	end
	local after = (o.mana or 0) - (o.spiritsCost or 0)
	if o.fight then
		if after < (o.tetherCost or 0) then
			return false, "mana"
		end
		return true, "fight"
	end
	if o.dist < WispManaRules.RING_NEAR or o.dist > WispManaRules.RING_FAR then
		return false, "ring"
	end
	if after < WispManaRules.HarassReserve(o) then
		return false, "mana"
	end
	return true, "harass"
end

-- Cast Overcharge on the tethered ally now? o.laning, o.allyFighting (the old test, which counts creeps), o.preyHp (the
-- HP share of the enemy hero the ally goes on, nil: none), o.engageHp (TetherRules.ENGAGE_HP). In lane it was cast
-- every 25 s on an ally that hit creeps; now only when he goes on a hurt hero.
function WispManaRules.OverchargeCast(o)
	if not o.laning then
		return o.allyFighting == true
	end
	return o.preyHp ~= nil and o.preyHp <= (o.engageHp or 0)
end

return WispManaRules
