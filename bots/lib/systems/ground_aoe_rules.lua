-- Pure rules for stepping out of a lingering enemy ground area (PR #327; maintainer, live game 5037a70 63:19: "step out
-- of sharpnel should be generic, not only this case"). No bot API calls, so the tests can feed real numbers.
-- Used by bots/lib/systems/ground_aoe.lua.
local Rules = {}

-- The areas, by the modifier the area puts on a hero standing in it (names: the DOTA_Tooltip_modifier_* entries of
-- abilities_english.txt, 2026-12-11; the repo already reads the last two in ability_item_usage_generic.lua and
-- dispel.lua). Values from the hero files in scripts/npc/heroes (game data 2026-12-11):
--   sniper_shrapnel                 radius 400 425 450 475, duration 10.0, slow_duration 2 (the slow stays 2s after the
--                                   area is left); a ground point up to 1800 away (AbilityCastRange).
--   crystal_maiden_freezing_field   radius 810, slow_duration 1.0, AbilityChannelTime 10; centred on Crystal Maiden
--                                   while she channels.
--   disruptor_static_storm          radius 550, duration 6.0; a ground point.
-- hero: the hero who casts it (Rubick can steal any of them, Rules.Sources); ability / special: where the radius is
-- read on a seen caster; radius: the largest level, used when the caster is not seen; centred: the area moves with
-- the caster (its centre is the caster); linger: seconds the modifier stays after the area is left; duration: how long
-- the area lasts at most (the keep-out after a step-out, Rules.KeepOut, ends by then).
-- Left out on purpose: Jakiro's Macropyre (a line from Jakiro: stepping away from Jakiro walks along the fire, and the
-- line's direction is not known), Chronosphere and Ice Path (no walking out of them), and areas the bot is already
-- dodged out of by Valve's evasive mode.
Rules.AREAS = {
	modifier_sniper_shrapnel_slow = {
		hero = "npc_dota_hero_sniper",
		ability = "sniper_shrapnel",
		special = "radius",
		radius = 475,
		centred = false,
		linger = 2,
		duration = 10,
	},
	modifier_crystal_maiden_freezing_field_slow = {
		hero = "npc_dota_hero_crystal_maiden",
		ability = "crystal_maiden_freezing_field",
		special = "radius",
		radius = 810,
		centred = true,
		linger = 1,
		duration = 10,
	},
	modifier_disruptor_static_storm = {
		hero = "npc_dota_hero_disruptor",
		ability = "disruptor_static_storm",
		special = "radius",
		radius = 550,
		centred = false,
		linger = 0,
		duration = 6,
	},
}
-- Past the edge by this much (a choice, not game data).
Rules.MARGIN = 100

-- The area modifiers to look for, from the enemy lineup (hero names): a list of modifier names, empty when no enemy
-- casts one. Rubick can steal any of them.
function Rules.Sources(names)
	local heroes = {}
	for _, name in ipairs(names or {}) do
		heroes[name] = true
	end
	local list = {}
	for modifier, area in pairs(Rules.AREAS) do
		if heroes[area.hero] or heroes["npc_dota_hero_rubick"] then
			list[#list + 1] = modifier
		end
	end
	table.sort(list)
	return list
end

-- May the bot step out now? s: casting, channelling, attackingHero (its attack target is an enemy hero), holdStill
-- (#511's stand is on), ruptured (walking under Rupture costs HP: hold_still decides, never this rule), retreating
-- (the retreat already walks it away), magicImmune (the three areas do magical damage and slow; under debuff immunity
-- unverified, so not stepped out), sieging (it hits an enemy building in its attack range: Shrapnel on the high ground
-- is Sniper's siege defence, and walking out every few seconds would end the siege, so the push's own rules decide).
-- Asked on every think of a running step too: a step ends when one turns true. Returns ok, why (the first reason).
function Rules.MayStep(s)
	if s.casting then
		return false, "casting"
	end
	if s.channelling then
		return false, "channel"
	end
	if s.holdStill then
		return false, "hold-still"
	end
	if s.ruptured then
		return false, "rupture"
	end
	if s.attackingHero then
		return false, "fight"
	end
	if s.retreating then
		return false, "retreat"
	end
	if s.magicImmune then
		return false, "immune"
	end
	if s.sieging then
		return false, "siege"
	end
	return true, nil
end

local function unit(dx, dy)
	local length = math.sqrt(dx * dx + dy * dy)
	if length < 1 then
		return nil, nil
	end
	return dx / length, dy / length
end

local function inReach(x, y, towers)
	for _, tower in ipairs(towers or {}) do
		local reach = tower.reach or 700
		if (tower.x - x) ^ 2 + (tower.y - y) ^ 2 <= reach * reach then
			return true
		end
	end
	return false
end

-- Where to step. s: bot { x, y }; radius; margin (nil: Rules.MARGIN); centre { x, y } (the area's centre when known:
-- an avoidance zone, or a centred area's caster), centreFrom (the from answer for a centre, nil: "zone"), caster { x, y } (a seen caster of a ground-point area), back { x, y }
-- (our fountain); towers { { x, y, reach } } (enemy towers: never step into one's reach); passable(x, y) (nil: all).
-- With a centre: the nearest point outside it (radius + margin from the centre, on the bot's side). With a caster:
-- radius + margin straight away from it (the area is cast toward the bot, so its centre is mostly on the caster's
-- side). Else: radius + margin toward our fountain. A blocked point (a tower's reach, not passable) turns 45, 90 and
-- 135 degrees either way, then tries the fountain direction. Returns x, y, from (zone|centreFrom|caster|back), or nil.
local TURNS = { 0, 45, -45, 90, -90, 135, -135 }
function Rules.StepOutPoint(s)
	local margin = s.margin or Rules.MARGIN
	local distance = (s.radius or 0) + margin
	local originX, originY, dirX, dirY, from
	if s.centre ~= nil then
		originX, originY = s.centre.x, s.centre.y
		dirX, dirY = unit(s.bot.x - s.centre.x, s.bot.y - s.centre.y)
		from = s.centreFrom or "zone"
	elseif s.caster ~= nil then
		originX, originY = s.bot.x, s.bot.y
		dirX, dirY = unit(s.bot.x - s.caster.x, s.bot.y - s.caster.y)
		from = "caster"
	end
	local backX, backY = nil, nil
	if s.back ~= nil then
		backX, backY = unit(s.back.x - s.bot.x, s.back.y - s.bot.y)
	end
	if dirX == nil then
		originX, originY, dirX, dirY, from = s.bot.x, s.bot.y, backX, backY, "back"
	end
	local function ok(x, y)
		return not inReach(x, y, s.towers) and (s.passable == nil or s.passable(x, y))
	end
	if dirX ~= nil then
		for _, turn in ipairs(TURNS) do
			local angle = math.rad(turn)
			local cosA, sinA = math.cos(angle), math.sin(angle)
			local rx, ry = dirX * cosA - dirY * sinA, dirX * sinA + dirY * cosA
			local x, y = originX + rx * distance, originY + ry * distance
			if ok(x, y) then
				return x, y, from
			end
		end
	end
	if backX ~= nil and from ~= "back" then
		local x, y = s.bot.x + backX * distance, s.bot.y + backY * distance
		if ok(x, y) then
			return x, y, "back"
		end
	end
	return nil, nil, nil
end

-- How long the step may take: the walk at the bot's speed plus a second, at most MAX_STEP seconds (a choice).
Rules.MAX_STEP = 3
function Rules.StepSeconds(distance, speed)
	return math.min(Rules.MAX_STEP, (distance or 0) / math.max(100, speed or 0) + 1)
end

-- Keep out of an area the bot stepped out of, while it lasts (PR #327 item 20, game 235 t=800-809: Bloodseeker stepped
-- out of a Shrapnel at t=800 and t=807 (`src=zone`, the same centre about -576,-398), the push's gather walked him back
-- to its spot inside it (`gather-act act=wait why=spot spotDist=60` at t=808, `[SHy-STUCK] t=808 moved=292 path=1111`)
-- and he stepped out again at t=809; Techies the same at t=1281-1284). The step's mode hold ended on arrival and the
-- modifier was not read again for linger + 0.5 s, so nothing kept him out. Now, with the area's centre known (a listed
-- zone, or Crystal Maiden for Freezing Field), the bot is turned back at its edge: true when it is inside the radius,
-- or within the radius + margin and nearer the centre than on the last look (walking in). s: dist (to the centre),
-- lastDist (nil: first look), radius, margin (nil: Rules.MARGIN).
function Rules.KeepOut(s)
	local dist, radius = s.dist or math.huge, s.radius or 0
	if dist <= radius then
		return true
	end
	if dist > radius + (s.margin or Rules.MARGIN) then
		return false
	end
	return s.lastDist ~= nil and dist < s.lastDist - 1
end

return Rules
