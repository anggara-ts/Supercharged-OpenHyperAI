-- Pure rules for Templar Assassin's lone pick (#390, maintainer, live game 132: "do TA hunt lone enemy? she may put
-- trap behind the target, blink to near enemy so that they are inside TA attack range then meld and hit them. spring
-- trap when they try to escape"). No API calls: bots/heroes/hero_templar_assassin.lua passes plain values, so
-- tests/test_ta_trap_rules.lua can check them.
--
-- Game data:
--   npc_dota_hero_templar_assassin.txt (2026-12-11), templar_assassin_meld: cast point 0, bonus_damage 50/100/150/200,
--   bonus_armor -2/-4/-6/-8 (the hit that ends Meld). templar_assassin_psionic_trap: trap_radius 400.
--   Valve datafeed item_id=1 (bots/lib/systems/blink_rules.lua): Blink Dagger blink_range 1200, blink_range_clamp 960.
local TaHunt = {}

-- The target: no other enemy hero within ALONE_RADIUS of it, no enemy tower within TOWER_RADIUS, Templar above MIN_HP,
-- and her burst over BURST_WINDOW seconds (the Meld hit plus her normal hits, after the target's armor) at least its HP.
TaHunt.ALONE_RADIUS = 1200
TaHunt.TOWER_RADIUS = 900
TaHunt.MIN_HP = 0.5
TaHunt.BURST_WINDOW = 3
-- In reach: within attack range + WALK_IN already, or with Blink within BLINK_RANGE + attack range * LAND_FRACTION.
-- BLINK_RANGE is the 1200 range less 50, so a target that moves meanwhile does not push the aim past the range (an aim
-- past it lands BLINK_CLAMP away; hero_legion_commander.lua's blink-duel uses 1150 too).
TaHunt.WALK_IN = 300
TaHunt.BLINK_RANGE = 1150
TaHunt.BLINK_CLAMP = 960
TaHunt.LAND_FRACTION = 0.8
-- The trap goes TRAP_BEHIND behind the target on its escape path, and charges up to CHARGE_WAIT before the Blink.
TaHunt.TRAP_BEHIND = 500
TaHunt.CHARGE_WAIT = 2
-- Spring: the target inside the trap (TRAP_RADIUS less INSIDE_PAD) and about to leave her attack range, or walking
-- away from her (its distance to her grows by AWAY_MIN in the 0.5 s look-ahead) once the trap is charged or the target
-- is about to walk out of it (an uncharged trap on a target that only steps back would waste the charge).
TaHunt.TRAP_RADIUS = 400
TaHunt.INSIDE_PAD = 12
TaHunt.AWAY_MIN = 25

-- Raw damage (before armor) of the Meld hit plus the normal hits that fit in window seconds after it.
function TaHunt.Burst(attackDamage, meldBonus, secondsPerAttack, window)
	local hits = 0
	if (secondsPerAttack or 0) > 0 then
		hits = math.floor((window or TaHunt.BURST_WINDOW) / secondsPerAttack)
	end
	return (attackDamage or 0) + (meldBonus or 0) + hits * (attackDamage or 0)
end

-- s: {
--   hp            Templar's HP ratio; attackRange; blinkReady (a Blink item castable); meldReady
--   enemies       { { dist (from her), hp, burst (her burst on it after its armor), others (other enemy heroes within
--                 ALONE_RADIUS of it), towerNear, ok (visible, alive, attackable, not invulnerable) } }
-- }
-- Returns the index of the target (the lowest hp - burst among those that pass), and why: pick, or the first reason
-- in this order when none passes: hp (she is too hurt), no-meld, none (no enemy), not-alone, tower, tough (it survives
-- the burst), far (out of reach).
function TaHunt.PickTarget(s)
	if (s.hp or 0) <= TaHunt.MIN_HP then
		return nil, "hp"
	end
	if not s.meldReady then
		return nil, "no-meld"
	end
	local reach = (s.attackRange or 0) + TaHunt.WALK_IN
	if s.blinkReady then
		reach = math.max(reach, TaHunt.BLINK_RANGE + (s.attackRange or 0) * TaHunt.LAND_FRACTION)
	end
	local rank = { ["not-alone"] = 1, tower = 2, tough = 3, far = 4 }
	local best, bestMargin, why
	for index, enemy in ipairs(s.enemies or {}) do
		if enemy.ok then
			local fail
			if (enemy.others or 0) > 0 then
				fail = "not-alone"
			elseif enemy.towerNear then
				fail = "tower"
			elseif (enemy.hp or math.huge) > (enemy.burst or 0) then
				fail = "tough"
			elseif (enemy.dist or math.huge) > reach then
				fail = "far"
			end
			if fail == nil then
				local margin = enemy.hp - enemy.burst
				if bestMargin == nil or margin < bestMargin then
					best, bestMargin = index, margin
				end
			elseif why == nil or rank[fail] > rank[why] then
				-- The reason of the enemy that came closest to a pick (later in the order).
				why = fail
			end
		end
	end
	if best ~= nil then
		return best, "pick"
	end
	return nil, why or "none"
end

-- Where she blinks: on the target's far side from its escape (homeDir, any length; nil: the near side, toward her), so
-- it runs from her into the trap; attackRange * LAND_FRACTION from it. A spot past BLINK_RANGE from her is not reached
-- (a Blink aimed past it lands BLINK_CLAMP away): the near side is tried then. Returns spot, side (far | near), or nil.
function TaHunt.LandingSpot(targetPos, homeDir, myPos, attackRange)
	local r = (attackRange or 0) * TaHunt.LAND_FRACTION
	local function spot(dx, dy)
		local len = math.sqrt(dx * dx + dy * dy)
		if len < 1 then
			return nil
		end
		local p = { x = targetPos.x + dx / len * r, y = targetPos.y + dy / len * r }
		local ddx, ddy = p.x - myPos.x, p.y - myPos.y
		if math.sqrt(ddx * ddx + ddy * ddy) <= TaHunt.BLINK_RANGE then
			return p
		end
		return nil
	end
	if homeDir ~= nil then
		local far = spot(-homeDir.x, -homeDir.y)
		if far ~= nil then
			return far, "far"
		end
	end
	local near = spot(myPos.x - targetPos.x, myPos.y - targetPos.y)
	if near ~= nil then
		return near, "near"
	end
	return nil
end

-- s: { trapDist, trapDistSoon (the target's distance to the trap now and in the look-ahead), taDist, taDistSoon (to
-- Templar), attackRange, charged }. Returns spring, why (range | away | none).
function TaHunt.ShouldSpring(s)
	if (s.trapDist or math.huge) > TaHunt.TRAP_RADIUS - TaHunt.INSIDE_PAD then
		return false, "none"
	end
	if (s.taDistSoon or 0) > (s.attackRange or 0) then
		return true, "range"
	end
	local ready = s.charged or (s.trapDistSoon or 0) > TaHunt.TRAP_RADIUS
	if ready and (s.taDistSoon or 0) > (s.taDist or 0) + TaHunt.AWAY_MIN then
		return true, "away"
	end
	return false, "none"
end

-- One step of a running pick. s: {
--   phase      "charge" (the trap charges, before the Blink) | "hit" (after the Blink and Meld)
--   secs       seconds in this phase; targetOk (visible, alive, attackable); targetDead; others (other enemy heroes
--              within ALONE_RADIUS of the target); hp (Templar's HP ratio), retreatHp (the line to give up at)
--   dist       her distance to the target; attackRange; retreatHigh (the retreat mode wants out hard right now)
-- }
-- Returns the end reason or nil to go on: kill, abort-hp, abort-target (lost or untargetable before the Blink),
-- abort-help (a second enemy before the Blink), escaped (after the Blink: lost, out of reach, or HIT_TIME over).
TaHunt.HIT_TIME = 8
TaHunt.ESCAPE_GAP = 700
function TaHunt.StepWhy(s)
	if s.targetDead then
		return "kill"
	end
	if (s.hp or 0) < (s.retreatHp or 0) or s.retreatHigh then
		return "abort-hp"
	end
	if s.phase == "charge" then
		if not s.targetOk then
			return "abort-target"
		elseif (s.others or 0) > 0 then
			return "abort-help"
		end
		return nil
	end
	if not s.targetOk or (s.dist or math.huge) > (s.attackRange or 0) + TaHunt.ESCAPE_GAP then
		return "escaped"
	end
	if (s.secs or 0) >= TaHunt.HIT_TIME then
		return "escaped"
	end
	return nil
end

return TaHunt
