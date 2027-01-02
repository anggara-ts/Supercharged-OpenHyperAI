-- Laning: stand still while waiting (#386 item 3, maintainer live game 122). The wait spot at the end of the laning
-- Think re-ordered a move every 0.3-0.9 s, so a waiting laner never stood still and Templar Assassin lost Inner Peace's
-- regen and Meld's invisibility (values and source in lane_wait_still_rules.lua). Now the wait spot and the lh-prep spot
-- (lane_lh_prep.lua) go through X.Wait: once the bot is within 100 of where it was going it stands still and gets no new
-- order until the spot moves more than 150 or the bot is pushed 150 off. The lh-prep spot holds only within 50 of it,
-- and a still wait at the wait spot ends for it (live game 170, lane_wait_still_rules.lua PREP_SHIFT). While Templar Assassin is melded these two give
-- no move at all (her last hit, a creep-aggro step, the no-wave back-off and retreat still move her). The API side only;
-- the rules are in lane_wait_still_rules.lua (tests/test_lane_wait_still_rules.lua).
-- [SHy-LANE] t= <hero> wait-still secs= kind=wait|prep why=attack|shift|pushed|prep|left|prep-dead|prep-stale|prep-end hp= enemy= at=x,y front=
--   when a still wait of 1 s or more ends, at most every 5 s per bot (why=left: another laning rule gave an order, or the
--   bot left laning; why=prep: a still wait at the wait spot ended for an lh-prep step-up; why=prep-*: lh-prep let its
--   creep go (lane_lh_prep.lua prep-drop: dead, stale, or no pick left); enemy: the nearest visible enemy hero's distance
--   then, -1: none; at: where the bot stood; front: from there to our lane front, GetLaneFrontLocation of the laning
--   lane lh-prep last saw, else the assigned one; live game 206; this frame's pinned-front fallback when the laning
--   mode read one, lane_front.lua, #448 Q48)
--   front0= creep0= range= clamp= (#386 item 46): at the wait's start, front0 the same lane-front distance, creep0 from
--   there to our front-most fresh creep (-1: none seen, or a melee bot), clamp=1 when the wait spot was clamped to it
-- [SHy-LANE] t= <hero> meld-hold kind= hp=      once per Meld: the wait / lh-prep move held so Meld stays on
-- [SHy-LANE] t= <hero> wait-clamp act=clamp|unsafe dist= to= range= hp=   a ranged laner's wait spot more than
--   (range - 150) from our front creep (dist=) moved to to= from it (act=clamp), or left where it was because the new spot
--   is in an enemy tower's or hero's reach (act=unsafe); at most every CLAMP_LOG s per bot (#386 item 46)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_wait_still_rules")
local FollowFront = require(GetScriptDirectory() .. "/lib/systems/lane_follow_front")
local LaneFront = require(GetScriptDirectory() .. "/lib/systems/lane_front")
local FollowRules = require(GetScriptDirectory() .. "/lib/systems/lane_follow_front_rules")
local NoWave = require(GetScriptDirectory() .. "/lib/systems/lane_no_wave")
local StandOffRules = require(GetScriptDirectory() .. "/lib/systems/lane_standoff_rules")

local X = {}

-- A still wait not seen for this many seconds ended (the wait spot is looked at every 0.3-0.9 s).
local STALE_AFTER = 1.5
-- Meld not seen for this many seconds: the next one is a new Meld (its cooldown is 5-11 s, Valve datafeed hero_id=46).
local MELD_GAP = 1
-- Our lane creeps looked at for the front creep (lane_follow_front.lua's CREEP_SCAN), and the wait-clamp line's gap.
local CREEP_SCAN = 1600
local CLAMP_LOG = 5

local function shortName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function distance(a, b)
	return (a - b):Length2D()
end

local function finish(bot, now, why, endAt)
	local still = bot._waitStill
	bot._waitStill = nil
	if still == nil then
		return
	end
	local secs = (endAt or now) - still.since
	if not Rules.ShouldLog(secs, now, bot._waitStillLogAt) then
		return
	end
	bot._waitStillLogAt = now + Rules.LOG_GAP
	local enemy = nil
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local d = GetUnitToUnitDistance(bot, enemyHero)
			if enemy == nil or d < enemy then
				enemy = d
			end
		end
	end
	local at = still.at
	local front = LaneFront.Get(bot, bot._lhPrepLane or bot:GetAssignedLane())
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s wait-still secs=%.1f kind=%s why=%s hp=%.2f enemy=%d at=%d,%d front=%d front0=%d creep0=%d range=%d clamp=%d",
			now,
			shortName(bot),
			secs,
			still.kind,
			why,
			Fu.GetHP(bot),
			enemy ~= nil and math.floor(enemy) or -1,
			math.floor(at.x),
			math.floor(at.y),
			math.floor(distance(at, front)),
			math.floor(still.front0 or -1),
			math.floor(still.creep0 or -1),
			math.floor(bot:GetAttackRange() or 0),
			still.clamped and 1 or 0
		)
	)
end

local function logClamp(bot, now, act, dist, to, range)
	if now < (bot._waitClampLogAt or -999) then
		return
	end
	bot._waitClampLogAt = now + CLAMP_LOG
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s wait-clamp act=%s dist=%d to=%d range=%d hp=%.2f",
			now,
			shortName(bot),
			act,
			math.floor(dist),
			math.floor(to),
			math.floor(range),
			Fu.GetHP(bot)
		)
	)
end

-- A ranged laner's wait spot within its attack range of our front creep (#386 item 46, Rules.ClampToFront). Returns nil
-- (a melee bot, the no-wave tower hold's spot, no fresh creep of ours near) or { front (Vector: our front-most fresh
-- lane creep, FollowRules.Front), fountain { x, y }, range, spot (the clamped spot, nil: kept), ok (the move's
-- destination may be clamped as well: the spot is in range or was clamped, and not unsafe) }. Only at
-- StandOffRules.CLOSER_HP or more; under it the farther stand-off stays (the result then has front only).
local function clampRanged(bot, spot, now)
	local range = bot:GetAttackRange() or 0
	if range <= Rules.RANGED_MIN or NoWave.TowerHold(bot) ~= nil then
		return nil
	end
	local units, creeps = {}, {}
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(CREEP_SCAN, false) or {}) do
		if Fu.IsValid(creep) and creep:IsAlive() then
			local loc = creep:GetLocation()
			units[#units + 1] = creep
			creeps[#creeps + 1] = { x = loc.x, y = loc.y, hp = creep:GetHealth() / math.max(1, creep:GetMaxHealth()) }
		end
	end
	local fountainLoc = Fu.GetTeamFountain()
	local fountain = { x = fountainLoc.x, y = fountainLoc.y }
	local index = FollowRules.Front(creeps, fountain)
	if index == nil then
		return nil
	end
	local result = { front = units[index]:GetLocation(), fountain = fountain, range = range }
	if Fu.GetHP(bot) < StandOffRules.CLOSER_HP then
		return result
	end
	local gap = range - Rules.CLAMP_INSIDE
	local to, why, dist = Rules.ClampToFront({ x = spot.x, y = spot.y }, creeps[index], fountain, gap)
	if to == nil then
		result.ok = why == "in"
		return result
	end
	local target = Vector(to.x, to.y, spot.z)
	if FollowFront.Unsafe(bot, target) then
		logClamp(bot, now, "unsafe", dist, gap, range)
		return result
	end
	result.spot, result.ok = target, true
	if dist - gap >= Rules.CLAMP_LOG_MIN then
		logClamp(bot, now, "clamp", dist, gap, range)
	end
	return result
end

-- lh-prep let its creep go (lane_lh_prep.lua): a still wait on a prep spot ends now (why: prep-dead | prep-stale |
-- prep-end), so the next wait starts fresh at the wait spot instead of carrying the prep hold on.
function X.End(bot, why)
	local still = bot._waitStill
	if still ~= nil and still.kind == "prep" then
		local now = DotaTime()
		-- Not seen for a while (the bot's own hit, a retreat): it ended when last seen, as in X.Wait.
		if now - still.seenAt > STALE_AFTER then
			finish(bot, now, "left", still.seenAt)
		else
			finish(bot, now, why)
		end
	end
end

-- Go to spot or stand still there. kind: "wait" (the wait spot) or "prep" (lh-prep); offset: added to the spot of a move
-- order (the wait spot's random 100), nil: none; direct: Action_MoveDirectly instead of Action_MoveToLocation; farWalk:
-- a plain walk to a spot this far or more gives no order and returns "far", so the caller orders it (the wait spot's
-- own move, with #159's tower detour for a long walk), nil: Wait always orders it. Returns "move", "still", "meld"
-- or "far".
function X.Wait(bot, spot, kind, offset, direct, farWalk)
	local now = DotaTime()
	local still = bot._waitStill
	if still ~= nil and now - still.seenAt > STALE_AFTER then
		finish(bot, now, "left", still.seenAt)
		still = nil
	end
	-- The wait spot (not an lh-prep spot) of a ranged laner within its attack range of our front creep (#386 item 46).
	local clamp = nil
	if kind ~= "prep" then
		-- The no-wave tower hold's last-hit spots are already within reach of their creep (lane_no_wave.lua, #386 item
		-- 40): no random offset on them.
		local _, holdNote = NoWave.TowerHold(bot)
		if holdNote == "lh-tower" or holdNote == "near" then
			offset = nil
		end
		local okClamp, value = pcall(clampRanged, bot, spot, now)
		if okClamp then
			clamp = value
		elseif not bot._waitClampErr then
			bot._waitClampErr = true
			pcall(
				print,
				string.format("[SHy-LANE] t=%.0f %s wait-clamp-error error=%s", now, shortName(bot), tostring(value))
			)
		end
		if clamp ~= nil and clamp.spot ~= nil then
			spot = clamp.spot
		end
	end
	local botLoc = bot:GetLocation()
	local meld = bot:HasModifier("modifier_templar_assassin_meld")
	local last = bot._waitMove
	local toSpot = distance(botLoc, spot)
	local toDest = toSpot
	-- The last move's destination counts only for a move of the same kind (live game 170: a wait move's spot within 150
	-- of the lh-prep spot kept the bot 150+ behind the creep's attack-range edge).
	if last ~= nil and last.kind == kind and distance(last.spot, spot) <= Rules.Tolerance(kind) then
		toDest = distance(botLoc, last.dest)
	end
	local action = bot:GetCurrentActionType()
	local act, why = Rules.Decide({
		meld = meld,
		attacking = action == BOT_ACTION_TYPE_ATTACK or action == BOT_ACTION_TYPE_ATTACKMOVE,
		holding = still ~= nil,
		shift = still ~= nil and distance(still.spot, spot) or 0,
		moved = still ~= nil and distance(botLoc, still.at) or 0,
		toDest = toDest,
		kind = kind,
		heldKind = still ~= nil and still.kind or nil,
		toSpot = toSpot,
	})
	if act == "meld" then
		if bot._meldSeenAt == nil or now - bot._meldSeenAt > MELD_GAP then
			pcall(
				print,
				string.format(
					"[SHy-LANE] t=%.0f %s meld-hold kind=%s hp=%.2f",
					now,
					shortName(bot),
					kind,
					Fu.GetHP(bot)
				)
			)
		end
		bot._meldSeenAt = now
		if still ~= nil then
			still.seenAt = now
		end
		return act
	end
	if act == "still" then
		if still == nil then
			local front0 = LaneFront.Get(bot, bot._lhPrepLane or bot:GetAssignedLane())
			bot._waitStill = {
				at = botLoc,
				spot = spot,
				since = now,
				seenAt = now,
				kind = kind,
				front0 = distance(botLoc, front0),
				creep0 = clamp ~= nil and distance(botLoc, clamp.front) or nil,
				clamped = clamp ~= nil and clamp.spot ~= nil,
			}
		else
			still.seenAt = now
		end
		return act
	end
	if farWalk ~= nil and why == "walk" and distance(botLoc, spot) >= farWalk then
		bot._waitMove = nil
		return "far"
	end
	if still ~= nil then
		finish(bot, now, why)
	end
	local dest = offset ~= nil and spot + offset or spot
	if clamp ~= nil and clamp.ok then
		-- The random offset does not take a ranged bot out of range of our front creep (#386 item 46).
		local inside = Rules.ClampToFront(
			{ x = dest.x, y = dest.y },
			{ x = clamp.front.x, y = clamp.front.y },
			clamp.fountain,
			clamp.range - Rules.DEST_INSIDE
		)
		if inside ~= nil then
			dest = Vector(inside.x, inside.y, dest.z)
		end
	end
	bot._waitMove = { spot = spot, dest = dest, kind = kind }
	if direct then
		bot:Action_MoveDirectly(dest)
	else
		bot:Action_MoveToLocation(dest)
	end
	return act
end

return X
