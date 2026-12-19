-- Pure rules for Crystal Maiden's Crystal Nova on creep waves (#476, game 186). No bot API calls, so
-- tests/test_crystal_nova_wave_rules.lua drives them with plain values; the hero file
-- (bots/heroes/hero_crystal_maiden.lua X.ConsiderNovaWave) reads the game and calls them.
--
-- Game data (Valve datafeed herodata hero_id=5, read 2026-12-17): crystal_maiden_crystal_nova radius 425, cast range
-- 700, nova_damage 110/160/210/260, mana 115/135/155/175, cooldown 11/10/9/8. crystal_maiden_frostbite mana
-- 125/135/145/155, damage_per_second 100, duration 1.5/2/2.5/3, creep_multiplier 4 ("Deals 4x damage to non-ancient
-- creeps", abilities_english.txt): a rank-4 Frostbite does 1200 to one creep. crystal_maiden_freezing_field mana
-- 250/425/600.
--
-- Maintainer, game 186 at 32:10-32:45: "CM dont use frost nova to clear wave, only frostbite". She cast six Frostbites
-- and no Nova there in farm mode, alone. The old wave branches wanted Nova rank 3+, and the skill build keeps Nova at
-- rank 1 until about hero level 12 ([SHy-SKILL] ranks-12 crystal_nova=1). The gate now asks whether the Nova does
-- enough to the wave, not which rank it is.

local Rules = {}

-- A Nova that kills this many creeps is always worth it (the old farm and push branches used 2 too).
Rules.MIN_KILLS = 2
-- Otherwise it needs this many creeps in the spot...
Rules.MIN_CREEPS = 3
-- ...and must take this share of their remaining HP. A judgement value: with a third gone, the allies' or her own
-- attacks finish the wave fast. Rank 1 (110) against fresh 550 HP melee creeps is 0.20, a skip; rank 2 (160) against
-- half-HP creeps of a wave being pushed is 0.58, a cast.
Rules.MIN_SHARE = 0.33
-- Laning: only a wave already at our tower (tower attack range 700, plus a little), so she does not push the lane,
-- and only with no other ally hero within 1200, so she does not take the last hits of the core she lanes with.
Rules.TOWER_REACH = 800
-- Freezing Field counts in the mana kept back once its cooldown is this close to ready (seconds).
Rules.FIELD_SOON = 15

-- Share of the creeps' remaining HP a Nova of this damage removes. healths: current HP of each creep in the spot.
function Rules.Share(damage, healths)
	local total, dealt = 0, 0
	for _, hp in ipairs(healths or {}) do
		if hp > 0 then
			total = total + hp
			dealt = dealt + math.min(damage, hp)
		end
	end
	if total <= 0 then
		return 0
	end
	return dealt / total
end

-- Creeps in the spot this Nova kills.
function Rules.Kills(damage, healths)
	local kills = 0
	for _, hp in ipairs(healths or {}) do
		if hp > 0 and hp <= damage then
			kills = kills + 1
		end
	end
	return kills
end

-- Mana to keep after the Nova: a Frostbite, plus Freezing Field when it is learned and ready within FIELD_SOON.
-- retain is the hero file's floor (retainMana).
function Rules.Reserve(retain, frostbiteCost, fieldCost, fieldCooldown)
	local keep = frostbiteCost or 0
	if fieldCost ~= nil and fieldCost > 0 and (fieldCooldown or 0) <= Rules.FIELD_SOON then
		keep = keep + fieldCost
	end
	return math.max(retain or 0, keep)
end

-- o.mode: "push", "defend", "farm", "lane" or nil; o.towerDist: our nearest tower to the spot and o.allies: other
-- ally heroes within 1200 (both lane only);
-- o.damage, o.healths (creeps in the spot), o.mana, o.cost (the Nova), o.reserve.
-- Returns cast (bool), why: the mode on a cast, else the reason it skipped
-- ("mode", "lane-out", "lane-ally", "few", "weak", "mana").
function Rules.Decide(o)
	if o.mode == nil then
		return false, "mode"
	end
	if o.mode == "lane" and (o.towerDist == nil or o.towerDist > Rules.TOWER_REACH) then
		return false, "lane-out"
	end
	if o.mode == "lane" and (o.allies or 0) > 0 then
		return false, "lane-ally"
	end
	local healths = o.healths or {}
	local kills = Rules.Kills(o.damage, healths)
	if kills < Rules.MIN_KILLS then
		if #healths < Rules.MIN_CREEPS then
			return false, "few"
		end
		if Rules.Share(o.damage, healths) < Rules.MIN_SHARE then
			return false, "weak"
		end
	end
	if (o.mana or 0) - (o.cost or 0) < (o.reserve or 0) then
		return false, "mana"
	end
	return true, o.mode
end

return Rules
