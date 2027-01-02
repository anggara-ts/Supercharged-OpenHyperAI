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
-- The bot's body (GetBoundingRadius) counts at the edge (PR #327, game 244: 30 of 31 repeat step-outs of one area
-- started 0-24 outside the drawn radius, so the slow most likely holds a unit whose body touches the area; unverified,
-- the step-out and keep-out lines print body=). A hero's is 24 for most; nil or 0 reads as BODY.
Rules.BODY = 24
function Rules.Body(radius)
	if type(radius) == "number" and radius > 0 then
		return radius
	end
	return Rules.BODY
end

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

-- May the bot step out now? s: casting, channelling, attackingHero (its attack target is an enemy hero), chasing (in
-- attack mode with an enemy hero as the mode's target, before the first hit: game 244 t=-27, Shadow Demon walked into
-- a Shrapnel toward Sniper with no attack target yet; maintainer 2026-12-24: chasing an enemy core back into one may be
-- right), holdStill
-- (#511's stand is on), ruptured (walking under Rupture costs HP: hold_still decides, never this rule), retreating
-- (the retreat already walks it away), magicImmune (the three areas do magical damage and slow; under debuff immunity
-- unverified, so not stepped out), sieging (it hits an enemy building in its attack range: Shrapnel on the high ground
-- is Sniper's siege defence, and walking out every few seconds would end the siege, so the push's own rules decide),
-- chaseKept (it was chasing less than a second ago, Rules.ChaseKept: asked last, so this reason means only the memory
-- kept it).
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
	if s.chasing then
		return false, "chase"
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
	if s.chaseKept then
		return false, "chase-kept"
	end
	return true, nil
end

-- A chase is kept for CHASE_KEEP seconds after the last think it was true (PR #327, game 246: Windranger t=1327, in
-- attack mode with her target not read for a moment, and Keeper of the Light t=308, whose mode went from attack to
-- outpost, walked out of a Shrapnel in the same second as their skip reason=chase). A choice, not game data: a real
-- change of mind leaves the area a second later. s: now, lastAt (the last think with a chase, nil: none), keep (nil:
-- CHASE_KEEP). The caller ends it when the chased hero is dead (game 249 t=2106-2107: with their target dead, leaving
-- was right).
Rules.CHASE_KEEP = 1
function Rules.ChaseKept(s)
	return s.lastAt ~= nil and s.now - s.lastAt <= (s.keep or Rules.CHASE_KEEP)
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

-- Inside another area (PR #327 addendum, maintainer 2026-12-24: "escaping second sharpnel could corner the target hero
-- between 2 sharpnels"; game 244: 60 of 206 step-outs aimed inside another Shrapnel stepped out of within 10 s): within
-- its radius + body + margin of its centre.
local function inArea(x, y, areas, pad)
	for _, area in ipairs(areas or {}) do
		local reach = (area.radius or 0) + pad
		if (area.x - x) ^ 2 + (area.y - y) ^ 2 <= reach * reach then
			return true
		end
	end
	return false
end

-- Nearer to a seen enemy hero than the bot is now (the same addendum: never step back toward the hero chasing it).
local function towardEnemy(x, y, bot, enemies)
	for _, enemy in ipairs(enemies or {}) do
		if (enemy.x - x) ^ 2 + (enemy.y - y) ^ 2 < (enemy.x - bot.x) ^ 2 + (enemy.y - bot.y) ^ 2 then
			return true
		end
	end
	return false
end

-- Where to step. s: bot { x, y }; radius; body (the bot's body, Rules.Body; nil: 0); margin (nil: Rules.MARGIN);
-- centre { x, y } (the area's centre when known: an avoidance zone, or a centred area's caster), centreFrom (the from
-- answer for a centre, nil: "zone"), caster { x, y } (a seen caster of a ground-point area), back { x, y } (our
-- fountain); towers { { x, y, reach } } (enemy towers: never step into one's reach); passable(x, y) (nil: all);
-- areas { { x, y, radius } } (the other listed areas: never step within radius + body + margin of one); enemies
-- { { x, y } } (seen enemy heroes near, not the bot's own target: never step nearer to one than the bot is now).
-- With a centre: the nearest point outside it (radius + body + margin from the centre, on the bot's side). With a
-- caster: radius + body + margin straight away from it (the area is cast toward the bot, so its centre is mostly on
-- the caster's side). Else: radius + body + margin toward our fountain. A blocked point (a tower's reach, not
-- passable, another area, toward an enemy hero) turns 45, 90 and 135 degrees either way, then tries the fountain
-- direction. Returns x, y, from (zone|centreFrom|caster|back); or nil, nil, nil, why: "cornered" when another area or
-- an enemy hero blocked a direction (the bot walks on through the area it is in), else "no-point".
-- goal { x, y } (nil: none): a walk home or a retreat (#87 triage, headless game 285 t=2911: Earthshaker's window-end
-- walk home stepped out of a Shrapnel at -4090,-4655 to -4473,-5115, deeper into their base, and died at t=2919; game
-- 294 t=4174: Primal Beast the same, -4776,-4116 to -5038,-4397, his walk going to 5528,5000). The step goes out on the
-- goal's side: with a centre, the edge on the line from the centre to the goal; the fallback walks toward the goal, not
-- our fountain; and no point lies behind the bot as seen from the goal (its walk would come back through the area).
-- None left: no step, the walk goes on through the area.
-- With a goal the point must also bring the bot nearer to it by GOAL_PROGRESS of the step's length (PR #327 item 65,
-- headless game 321 t=901: Beastmaster's retreat from 826,503 out of a Shrapnel at 700,649 took the 90-degree turn to
-- 295,1090, a 792 step that ended 15 farther from our fountain; the old check refused only a point behind the bot).
-- Calibrated on the other 16 withdraw / retreat step-outs of headless games 315-322: measured against the team
-- fountain their steps gain 0.29-1.00 of their length, the game 321 one -0.02. A choice, not game data.
Rules.GOAL_PROGRESS = 0.2
local TURNS = { 0, 45, -45, 90, -90, 135, -135 }
function Rules.StepOutPoint(s)
	local margin = s.margin or Rules.MARGIN
	local distance = (s.radius or 0) + (s.body or 0) + margin
	local originX, originY, dirX, dirY, from
	local goalX, goalY = nil, nil
	if s.goal ~= nil then
		goalX, goalY = unit(s.goal.x - s.bot.x, s.goal.y - s.bot.y)
	end
	if s.centre ~= nil then
		originX, originY = s.centre.x, s.centre.y
		if goalX ~= nil then
			dirX, dirY = unit(s.goal.x - s.centre.x, s.goal.y - s.centre.y)
		else
			dirX, dirY = unit(s.bot.x - s.centre.x, s.bot.y - s.centre.y)
		end
		from = s.centreFrom or "zone"
	elseif s.caster ~= nil then
		originX, originY = s.bot.x, s.bot.y
		dirX, dirY = unit(s.bot.x - s.caster.x, s.bot.y - s.caster.y)
		from = "caster"
	end
	local backX, backY = nil, nil
	if goalX ~= nil then
		backX, backY = goalX, goalY
	elseif s.back ~= nil then
		backX, backY = unit(s.back.x - s.bot.x, s.back.y - s.bot.y)
	end
	if dirX == nil then
		originX, originY, dirX, dirY, from = s.bot.x, s.bot.y, backX, backY, "back"
	end
	local pad = (s.body or 0) + margin
	local cornered = false
	local function ok(x, y)
		if inReach(x, y, s.towers) or (s.passable ~= nil and not s.passable(x, y)) then
			return false
		end
		if goalX ~= nil then
			local stepLength = math.sqrt((x - s.bot.x) ^ 2 + (y - s.bot.y) ^ 2)
			local fromGoal = math.sqrt((s.goal.x - s.bot.x) ^ 2 + (s.goal.y - s.bot.y) ^ 2)
			local toGoal = math.sqrt((s.goal.x - x) ^ 2 + (s.goal.y - y) ^ 2)
			if fromGoal - toGoal < Rules.GOAL_PROGRESS * stepLength then
				return false
			end
		end
		if inArea(x, y, s.areas, pad) or towardEnemy(x, y, s.bot, s.enemies) then
			cornered = true
			return false
		end
		return true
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
	return nil, nil, nil, cornered and "cornered" or "no-point"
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
-- lastDist (nil: first look), radius, body (the bot's body, Rules.Body; nil: 0; game 244: the edge is radius + body),
-- margin (nil: Rules.MARGIN).
function Rules.KeepOut(s)
	local dist, radius = s.dist or math.huge, (s.radius or 0) + (s.body or 0)
	if dist <= radius then
		return true
	end
	if dist > radius + (s.margin or Rules.MARGIN) then
		return false
	end
	return s.lastDist ~= nil and dist < s.lastDist - 1
end

-- A long keep-out gives up (PR #327, maintainer 2026-12-24 after game 244: "it might be reasonable to get back into
-- sharpnel, eg when the path is safer or bots are chasing back enemy core that almost died. except when you can really
-- tell the cases"). Game 244: 18 of 215 kept areas turned a bot back 30 or more times, 4-9 s at the edge while its mode
-- (push, defence, attack) kept walking it in (Earthshaker t=2857-2866, 107 turns). We can't tell a walk to a spot inside
-- from a walk through or a chase, so after RELEASE_HOLD seconds of turn-backs in a row the bot is let go for that area.
-- A turn-back within RELEASE_GAP of the last one continues the row (the mode's walk in and the turn alternate, about
-- 8-14 turns a second in game 244). Both are choices, not game data.
Rules.RELEASE_HOLD = 2
Rules.RELEASE_GAP = 0.5
-- s: now, since (the row's first turn-back, nil: none), lastAt (the last turn-back, nil: none), hold, gap (nil: the
-- defaults). Called on a turn-back. Returns since (the row's start, now when a new row starts), release (true once the
-- row has lasted hold seconds).
function Rules.KeepOutRow(s)
	local since = s.since
	if since == nil or s.lastAt == nil or s.now - s.lastAt > (s.gap or Rules.RELEASE_GAP) then
		since = s.now
	end
	return since, s.now - since >= (s.hold or Rules.RELEASE_HOLD)
end

-- The same area as a kept one: centres within match (a zone listed again, or Crystal Maiden for Freezing Field).
-- s: kept { x, y } (its centre now), centre { x, y } (nil: not known), match (nil: 100, ground_aoe.lua ZONE_MATCH).
function Rules.SameArea(s)
	if s.kept == nil or s.centre == nil then
		return false
	end
	local dx, dy = s.centre.x - s.kept.x, s.centre.y - s.kept.y
	local match = s.match or 100
	return dx * dx + dy * dy <= match * match
end

-- A step-out that repeats an area (game 244: 31 repeats of one centre within 10 s, for the next game's review).
-- s: last { x, y, at, untilAt, modifier } (the last step-out with a known centre, nil: none), now, modifier, centre
-- (nil: not known; the last area's own when no listed zone holds the bot), dist (the bot to the centre), radius, body,
-- match. Returns again (seconds since that step-out) and edge (dist - radius - body: below 0 is inside the edge), or
-- nil when it is not a repeat.
function Rules.Repeat(s)
	local last = s.last
	if last == nil or s.centre == nil or last.modifier ~= s.modifier or s.now >= (last.untilAt or -math.huge) then
		return nil, nil
	end
	if not Rules.SameArea({ kept = last, centre = s.centre, match = s.match }) then
		return nil, nil
	end
	return s.now - last.at, (s.dist or 0) - (s.radius or 0) - (s.body or 0)
end

-- Out of the area already (PR #327, game 246: 7 of 63 step-outs began 1-7 past the edge of the Shrapnel the same bot
-- had stepped out of 1-9 s before, e.g. Windranger t=68 at -6088,4535, 3 past the one at -6148,4958). The slow stays
-- for the linger, and only a finished step pauses its read: after a step cut short (evasive maneuvers, a cast) or a
-- later turn-back, just past the edge with no listed zone on the bot, it read as a new area and walked it 520-600 on.
-- s: edge (the bot to the kept area's centre - radius - body, as Rules.Repeat's; nil: not known), linger (the area's;
-- 0: the modifier means inside), lingered (this slow was put down to the area once already and the bot has not been
-- inside since: it outlasted the linger, so it is something else's), near (nil: EDGE_NEAR, a choice).
-- Inside the edge by distance the step goes on as before, because one zone read can miss an area (game 244 t=-26:
-- Earthshaker 134 inside a Shrapnel that was listed for him at t=-29 and again at t=-24).
Rules.EDGE_NEAR = 60
function Rules.LeftArea(s)
	if s.edge == nil or s.lingered or (s.linger or 0) <= 0 then
		return false
	end
	return s.edge >= 0 and s.edge <= (s.near or Rules.EDGE_NEAR)
end

return Rules
