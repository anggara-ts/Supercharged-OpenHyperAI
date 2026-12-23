-- Pure rules for nuker spell use (#47): Death Prophet's Crypt Swarm and Lina's solo combo. No bot API calls: the
-- hero files pass plain numbers, so tests/test_nuker_rules.lua can check them.
local NukerRules = {}

-- An ultimate (Exorcism, Laguna Blade) counts as "coming" when it is learned, not running, and off cooldown within this many seconds: the
-- mana for it is kept. 15s is about one Crypt Swarm / Dragon Slave cooldown and a half (datafeed hero_id 43:
-- Crypt Swarm 10/9/8/7s; hero_id 25: Dragon Slave 11/10/9/8s).
NukerRules.ULT_SOON = 15

-- Mana at or above this share of the maximum counts as full: the regeneration from here on is wasted, so a spell
-- costs little (the same line as FULL_MANA_RATIO in PR #148's lane_nuke_rules.lua for Leshrac).
NukerRules.FULL_MANA_RATIO = 0.9

-- Lina's combo goes when the spells she can afford, in order, deal at least this share of the target's current HP
-- ("kills or nearly kills"); auto attacks and Fiery Soul finish the rest.
NukerRules.NEARLY_KILL = 0.85

-- Dragon Slave harass in lane is worth it when it leaves the target at or under this HP share: mode_retreat_generic.lua
-- sends a bot home at 60% HP or less within 4000 of its fountain (RetreatTag 350) and hard-retreats under 60% when
-- outnumbered, so a hero pushed under 60% leaves the lane.
NukerRules.HARASS_PUSH_OUT_HP = 0.6

-- Mana to keep for the ultimate: its cost while it is learned, not already running, and ready within ULT_SOON
-- seconds; otherwise nothing.
function NukerRules.UltReserve(learned, cost, cooldownLeft, active)
	if not learned or active or cooldownLeft > NukerRules.ULT_SOON then
		return 0
	end
	return cost
end

-- The reserve a fight cast keeps: the ultimate's mana only while she has it. A hero who can't cast the ultimate
-- anyway keeps fighting with her basic spells instead of holding mana she doesn't have.
function NukerRules.FightReserve(mana, ultReserve)
	if mana < ultReserve then
		return 0
	end
	return ultReserve
end

-- Can a spell of this cost be cast and still leave the reserve?
function NukerRules.CanSpend(mana, cost, reserve)
	return mana - cost >= reserve
end

-- Spare mana to spam a basic spell (Death Prophet's Crypt Swarm on a hero or a creep wave, #47)? The maintainer
-- (2026-11-21): "death prophet can spam crypt swarm to enemy hero and lane creep to push when the mana regen is
-- enough". Spare when, after the cast, the reserve is still there and either
--   her regeneration pays the cost back before the spell is ready again (regen * cooldown >= cost), or
--   her mana is full (FULL_MANA_RATIO), so the regeneration would be wasted anyway.
--   mana, maxMana  current and maximum mana; cost, cooldown: the spell's; regen: mana per second; reserve: mana to keep
function NukerRules.SpareMana(mana, maxMana, cost, cooldown, regen, reserve)
	if maxMana == nil or maxMana <= 0 or cost == nil or cost <= 0 or mana == nil then
		return false
	end
	if mana - cost < (reserve or 0) then
		return false
	end
	return (regen or 0) * (cooldown or 0) >= cost or mana >= maxMana * NukerRules.FULL_MANA_RATIO
end

-- Does Dragon Slave push a laning enemy out? hp / maxHp: the target's; damage: Dragon Slave's damage after resist.
function NukerRules.HarassPushesOut(hp, maxHp, damage)
	if maxHp <= 0 then
		return false
	end
	return (hp - damage) / maxHp <= NukerRules.HARASS_PUSH_OUT_HP
end

-- A lane Dragon Slave on creeps alone goes when its line kills at least this many lane creeps.
NukerRules.LANE_WAVE_KILLS = 2

-- Is the point (px, py) inside Dragon Slave's line cast from (ox, oy) towards (tx, ty)? The wave travels `length` from
-- the caster whatever the aim point, and narrows from widthStart to widthEnd (datafeed hero_id 25:
-- dragon_slave_distance 1075, dragon_slave_width_initial 275, dragon_slave_width_end 200).
function NukerRules.OnSlaveLine(ox, oy, tx, ty, px, py, length, widthStart, widthEnd)
	local dx, dy = tx - ox, ty - oy
	local norm = math.sqrt(dx * dx + dy * dy)
	if norm <= 0 or length <= 0 then
		return false
	end
	dx, dy = dx / norm, dy / norm
	local along = (px - ox) * dx + (py - oy) * dy
	if along < 0 or along > length then
		return false
	end
	local across = math.abs((px - ox) * dy - (py - oy) * dx)
	return across <= widthStart + (widthEnd - widthStart) * along / length
end

-- Lina's Dragon Slave in lane (#398). The maintainer, 2026-12-13: "lina don't spam dragon slave for last hitting creeps
-- or harassing enemy even when full mana". s is a table of plain values:
--   ox, oy                       Lina's position
--   length, widthStart, widthEnd the wave's reach and width
--   creeps   { {x =, y =, kill =}, ... }  enemy lane creeps in range; kill: the wave's damage kills it
--   heroes   { {x =, y =, pushOut =}, ... }  enemy heroes in range, nearest first, where they are after the cast
--            point; pushOut: NukerRules.HarassPushesOut
--   spare        NukerRules.SpareMana: the regen pays the wave back before it is ready again, or her mana is full
--   canSpend     the old allowance without spare mana (some mana left, the combo reserve kept)
--   inTowerRange she stands inside an enemy tower's attack range
-- Each killable creep and each hero is tried as the aim. With spare mana: the line that kills LANE_WAVE_KILLS creeps
-- (one that also hits a hero first: "lane-both", else "lane-wave"), else the nearest hero ("lane-harass"). Without
-- it, the old rules: creeps only together with a hero on the line ("lane-both"), a hero only when the hit pushes it
-- out of the lane ("lane-harass").
-- Returns { why =, aim = "creep" | "hero", index =, kills =, hero = (index of a hero on the line or nil) }, or
-- { skip = reason, kills = most kills on one line }.
function NukerRules.LaneSlave(s)
	if s.inTowerRange then
		return { skip = "tower", kills = 0 }
	end
	if not s.spare and not s.canSpend then
		return { skip = "mana", kills = 0 }
	end
	local function line(aim, index, tx, ty)
		local result = { aim = aim, index = index, kills = 0 }
		for _, creep in ipairs(s.creeps) do
			if
				creep.kill
				and NukerRules.OnSlaveLine(s.ox, s.oy, tx, ty, creep.x, creep.y, s.length, s.widthStart, s.widthEnd)
			then
				result.kills = result.kills + 1
			end
		end
		for i, hero in ipairs(s.heroes) do
			if NukerRules.OnSlaveLine(s.ox, s.oy, tx, ty, hero.x, hero.y, s.length, s.widthStart, s.widthEnd) then
				result.hero = i
				break
			end
		end
		return result
	end
	local function better(a, b)
		if b == nil then
			return true
		end
		local aBoth = a.kills >= NukerRules.LANE_WAVE_KILLS and a.hero ~= nil
		local bBoth = b.kills >= NukerRules.LANE_WAVE_KILLS and b.hero ~= nil
		if aBoth ~= bBoth then
			return aBoth
		end
		return a.kills > b.kills
	end
	local best
	local heroLines = {}
	for i, creep in ipairs(s.creeps) do
		if creep.kill then
			local candidate = line("creep", i, creep.x, creep.y)
			if better(candidate, best) then
				best = candidate
			end
		end
	end
	for i, hero in ipairs(s.heroes) do
		local candidate = line("hero", i, hero.x, hero.y)
		heroLines[i] = candidate
		if better(candidate, best) then
			best = candidate
		end
	end
	local bestKills = best and best.kills or 0
	if best ~= nil and best.kills >= NukerRules.LANE_WAVE_KILLS and best.hero ~= nil then
		best.why = "lane-both"
		return best
	end
	if s.spare then
		if best ~= nil and best.kills >= NukerRules.LANE_WAVE_KILLS then
			best.why = "lane-wave"
			return best
		end
		if heroLines[1] ~= nil then
			heroLines[1].why = "lane-harass"
			return heroLines[1]
		end
		return { skip = "no-hero-few-kills", kills = bestKills }
	end
	for i, hero in ipairs(s.heroes) do
		if hero.pushOut then
			heroLines[i].why = "lane-harass"
			return heroLines[i]
		end
	end
	if #s.heroes == 0 then
		return { skip = "no-hero-few-kills", kills = bestKills }
	end
	return { skip = "no-push-out", kills = bestKills }
end

-- Lina's solo combo, Light Strike Array -> Dragon Slave -> Laguna Blade, on one enemy hero. s is a table of plain values:
--   disabled                   the target is stunned / rooted / hexed now, or her Light Strike Array is on its way to it
--   hp                         the target's current HP
--   mana                       Lina's mana
--   lsaReady, lsaInRange, lsaCost, lsaDamage           (damage after magic resist and spell amp)
--   slaveReady, slaveInRange, slaveCost, slaveDamage
--   lagunaReady, lagunaInRange, lagunaCost, lagunaDamage
--   committed                  the combo already started on this target (a step went in the last few seconds)
-- Plans the spells she can cast and afford in that order and returns the first one ("lsa", "slave", "laguna") and why
-- ("disabled" when the target is already held, "kill" when her stun opens the combo), or nil when the plan does not
-- deal NEARLY_KILL of the target's HP or nothing holds the target (no disable and no Light Strike Array to open).
-- Once committed and the target is held, the rest of the combo goes without the damage check: the check passed for
-- the whole combo when it opened, and the spells left (Dragon Slave + Laguna) never pass it again on their own.
function NukerRules.LinaComboStep(s)
	local plan = {}
	local mana = s.mana
	local damage = 0
	local spells = {
		{ "lsa", s.lsaReady and s.lsaInRange, s.lsaCost, s.lsaDamage },
		{ "slave", s.slaveReady and s.slaveInRange, s.slaveCost, s.slaveDamage },
		{ "laguna", s.lagunaReady and s.lagunaInRange, s.lagunaCost, s.lagunaDamage },
	}
	for _, spell in ipairs(spells) do
		if spell[2] and mana >= spell[3] then
			mana = mana - spell[3]
			damage = damage + spell[4]
			plan[#plan + 1] = spell[1]
		end
	end
	if #plan == 0 or s.hp <= 0 then
		return nil
	end
	if s.committed and s.disabled then
		return plan[1], "disabled"
	end
	if damage < s.hp * NukerRules.NEARLY_KILL then
		return nil
	end
	if s.disabled then
		return plan[1], "disabled"
	end
	if plan[1] == "lsa" then
		return "lsa", "kill"
	end
	return nil
end

return NukerRules
