-- Shared bot system: cheaper paths for two item use rules (#52). MEASUREMENT BUILD: an A/B experiment of
-- bots/dev/perf_ab.lua (docs/MEASURING_PERFORMANCE.md); the experiment and the path that loses come out before the PR
-- merges.
--
-- Game 132, 41:00 team fight (maintainer: "min 41 fps dropped to 30 mid team fight"): [SHy-PERF] why=over-budget
-- for about 5 bots per 10 s window at 20-26 ms/s, ItemUsageThink about half of it, and two item rules on top:
--   - Bex, item_ash_legion_shield: 26-36 ms per 10 s. The rule scans every allied unit (creeps, wards, buildings)
--     with up to 7 string.find each, on every item think, while its fight rule only counts when the bot is going on
--     someone and was hit by a hero in the last 2 s.
--   - Techies, UseDustNow 17-25 ms and item_dust 6-11 ms per 10 s: the Dust rule runs twice per item think (the
--     Dust gate ahead of the busy check, then the item loop), and reads the trees around the bot on every run.
--
-- Arm items.ash (ability_item_usage_generic.lua, the item_ash_legion_shield rule): the fight gate first. Outside
-- it, the rule only looks for a golem (one plain find per valid unit, the range check only for a golem). Inside it,
-- the old count. Both read the allied unit list through Fu.GetCachedUnitList (once per frame for the team).
-- Arm items.dust (the item_dust rule and Usage.UseDustNow): one enemy list for the three enemy reads, the trees only
-- once an enemy hero passes the fog-vanish checks, the invisibility table read once, and the item loop's second
-- call in a think returns NONE when UseDustNow's call already said NONE on that frame.
-- Every arm decides the same things as the old code: tests/test_item_rule_gates.lua compares them case by case.
local PerfAb = require(GetScriptDirectory() .. "/dev/perf_ab")
local ItemRuleGates = {}

ItemRuleGates.switch = PerfAb.Define({
	name = "items",
	variants = {
		{ name = "ash", on = { "ash" } },
		{ name = "dust", on = { "dust" } },
		{ name = "both", on = { "ash", "dust" } },
	},
})

-- True when a valid allied unit within radius of bot has "golem" in its name: what the old loop returned HIGH for.
-- Game data (scripts/npc/npc_units.txt, 2026-12-11): npc_dota_warlock_golem, and the neutral golems a Helm of the
-- Dominator / Overlord can take (npc_dota_neutral_mud_golem, _mud_golem_split, _granite_golem, _rock_golem,
-- _frostbitten_golem, ...), which are allied units then. "golem" has no pattern character: a plain find matches
-- exactly what string.find(name, "golem") did.
function ItemRuleGates.GolemInRange(Fu, bot, units, radius)
	for _, unit in pairs(units or {}) do
		if
			unit ~= nil
			and not unit:IsNull()
			and string.find(unit:GetUnitName() or "", "golem", 1, true) ~= nil
			and Fu.IsValid(unit)
			and Fu.IsInRange(bot, unit, radius)
		then
			return true
		end
	end
	return false
end

-- The enemies of `enemies` within radius of location, in the same order: what Fu.GetEnemiesNearLoc(location, radius)
-- gives when `enemies` is its answer for a larger radius on the same frame (it keeps the heroes within the radius by
-- GetUnitToLocationDistance, in the order of the enemy hero list).
function ItemRuleGates.Within(enemies, location, radius)
	local result = {}
	for _, enemy in pairs(enemies or {}) do
		if GetUnitToLocationDistance(enemy, location) <= radius then
			result[#result + 1] = enemy
		end
	end
	return result
end

-- hero_roles_map.InvisHeroes, read once (CanGoInvisible asked require for it on every call for every hero that
-- cannot go invisible, because it keeps only a true answer). False when the table is missing, as the old read.
local invisHeroes = nil
function ItemRuleGates.InvisHeroes()
	if invisHeroes == nil then
		local okR, roles = pcall(require, GetScriptDirectory() .. "/lib/data/hero_roles_map")
		invisHeroes = okR and type(roles) == "table" and roles.InvisHeroes ~= nil and roles.InvisHeroes or false
	end
	return invisHeroes
end

-- The Dust rule's answer for a bot on this frame, when it was NONE: UseDustNow asks the rule ahead of the item loop,
-- and the loop asks it again in the same think. Nothing between the two changes what the rule reads (the same frame,
-- and an earlier NONE left the bot's Dust state as it was), so the second answer is the first.
function ItemRuleGates.DustSaidNone(bot, now)
	bot._dustNoneAt = now
end
function ItemRuleGates.DustForget(bot)
	bot._dustNoneAt = nil
end
-- True once, for the next ask on the same frame.
function ItemRuleGates.DustTakeNone(bot, now)
	if bot._dustNoneAt ~= nil and bot._dustNoneAt == now then
		bot._dustNoneAt = nil
		return true
	end
	return false
end

return ItemRuleGates
