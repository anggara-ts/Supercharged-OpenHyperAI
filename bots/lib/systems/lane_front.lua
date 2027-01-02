-- Laning: our lane front for the front rules (#448, Q48): the engine's GetLaneFrontLocation(our team, lane, 0), or the
-- front-most of our lane creeps near the bot when the engine's front is pinned far from all of them and the waves met by
-- the bot (an enemy lane creep near it; game 321; the rules
-- and the evidence are in lane_front_rules.lua, tests/test_lane_front_rules.lua). Read by lh-prep (its `behind` drop
-- and front=, lane_lh_prep.lua), the laning wait spot (mode_laning_generic.lua and the override laning's, Io and the
-- other override heroes) and the wait-still front= / front0=
-- (lane_wait_still.lua). The other readers of our lane front (lane_danger, lane_cover_count, lane_harass_reset,
-- lane_pull, lane_pushed) still read the engine's.
-- Cost: one answer per bot and frame (GameTime()), from the creep list the laning mode already holds
-- (GetNearbyLaneCreeps(1200, false)); no unit scan of its own. With the bot within 1800 of the engine's front (the
-- normal case; within 1200 while a pin runs) it is one GetLaneFrontLocation and one distance; else Fu.IsValid, IsAlive
-- and GetLocation per creep of that list, and while pinned one GetAmountAlongLane (and for the wait spot a few
-- GetLocationAlongLane steps and the enemy front).
-- [SHy-LANE] t= <hero> front-pinned act=start|hold|end lane= engine=x,y creep=x,y gap= botDist= creeps= enemy= laneDist=
--   secs= why= grace= start= hold=   start once per pin (a gap of 6 s with no front read starts a new one), hold
--   every 15 s while it holds, end once; gap: the engine's front to the nearest of our creeps, rounded up (a pin needs
--   more than PIN_DIST, so a start line never shows gap=3000; game 383's two were about 3000.7, floored; a started pin
--   holds while it is over HOLD_DIST, so a why=gap end shows 2400 or less), botDist: the bot to the creep front,
--   creeps: our lane creeps near the bot, enemy: their live lane creeps near the bot (a start needs 1 or more:
--   maintainer, 2026-12-29; a started pin holds EnemyGrace s with 0, decision D7; -1 where they were not counted),
--   laneDist: the creep front's distance from the lane path, secs: since the pin started, why: on an end line what
--   ended it (enemy: no enemy creep for more than EnemyGrace s; gap: the engine's front within HOLD_DIST of a creep;
--   creeps: none of ours near; lane: the front creep off the lane path; near: the bot near the engine's front), "-" on
--   start and hold, grace: seconds since the last think that counted an enemy creep (-1: no pin state), start: the gap
--   a new pin needs (PIN_DIST), hold: the gap a started pin holds over (HOLD_DIST; maintainer, 2027-01-02, goodnight
--   question 2 on #663)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_front_rules")
local BurstRules = require(GetScriptDirectory() .. "/lib/systems/lane_burst_rules")

local X = {}

local function shortName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function logPin(bot, act, state, lane, engine, creepLoc, gap, creeps, enemyCount, laneDist, now, why, grace)
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s front-pinned act=%s lane=%d engine=%d,%d creep=%d,%d gap=%d botDist=%d creeps=%d enemy=%d laneDist=%d secs=%.1f why=%s grace=%.1f start=%d hold=%d",
			DotaTime(),
			shortName(bot),
			act,
			lane or -1,
			math.floor(engine.x),
			math.floor(engine.y),
			creepLoc ~= nil and math.floor(creepLoc.x) or 0,
			creepLoc ~= nil and math.floor(creepLoc.y) or 0,
			gap ~= nil and math.ceil(gap) or -1,
			creepLoc ~= nil and math.floor(GetUnitToLocationDistance(bot, creepLoc)) or -1,
			creeps or 0,
			enemyCount or -1,
			laneDist ~= nil and math.floor(laneDist) or -1,
			state ~= nil and now - state.since or 0,
			why or "-",
			grace or -1,
			Rules.PIN_DIST,
			Rules.HOLD_DIST
		)
	)
end

-- The answer for this frame: { at, lane, loc, pinned, amount (the creep front's amount along the lane, when pinned) }.
-- Their live lane creeps in the list (read only for a pin candidate).
local function countAlive(list)
	local n = 0
	for _, creep in pairs(list or {}) do
		if Fu.IsValid(creep) and creep:IsAlive() then
			n = n + 1
		end
	end
	return n
end

local function compute(bot, lane, creeps, enemyCreeps, now)
	local engine = GetLaneFrontLocation(GetTeam(), lane, 0)
	local candidate, gap, laneDist, amount, count, enemyCount = nil, nil, nil, nil, 0, nil
	local why = "near"
	local old = bot._laneFrontPin
	-- A started pin holds over HOLD_DIST, a new one needs PIN_DIST (maintainer, 2027-01-02, question 2 on #663).
	local limit = Rules.GapLimit(old, now)
	if not Rules.Near(GetUnitToLocationDistance(bot, engine), limit) then
		local units, points = {}, {}
		for _, creep in pairs(creeps) do
			if Fu.IsValid(creep) and creep:IsAlive() then
				local loc = creep:GetLocation()
				units[#units + 1] = loc
				points[#points + 1] = { x = loc.x, y = loc.y }
			end
		end
		count = #points
		local fountain = Fu.GetTeamFountain()
		local index
		index, gap = Rules.Pinned({ x = engine.x, y = engine.y }, points, { x = fountain.x, y = fountain.y }, limit)
		why = gap == nil and "creeps" or "gap"
		if index ~= nil then
			local ok, along = pcall(GetAmountAlongLane, lane, units[index])
			laneDist = ok and along ~= nil and along.distance or nil
			why = "lane"
			if Rules.OnLane(laneDist) then
				-- And the waves met here (maintainer, 2026-12-29): no enemy creep near is a fresh wave walking out; a
				-- started pin holds through EnemyGrace s without one (decision D7).
				enemyCount = countAlive(enemyCreeps)
				candidate, amount, why = units[index], along.amount, nil
			end
		end
	end
	local pinned, endWhy, grace = Rules.Holds(old, why, enemyCount, now)
	local pinnedAt = pinned and candidate or nil
	local act, state = Rules.Track(old, pinned, now, Rules.WavesMet(enemyCount))
	bot._laneFrontPin = state
	if act == "end" then
		logPin(bot, act, old, lane, engine, nil, gap, count, enemyCount, nil, now, endWhy, grace)
	elseif act ~= nil then
		logPin(bot, act, state, lane, engine, pinnedAt, gap, count, enemyCount, laneDist, now, "-", grace)
	end
	return { at = now, lane = lane, loc = pinnedAt or engine, pinned = pinned, amount = pinned and amount or nil }
end

-- Our lane front and whether it is the pinned fallback. creeps: our lane creeps near the bot (the laning mode's
-- allyLaneCreeps); nil: this frame's answer if there is one, else the engine's front as it is (no scan). enemyCreeps:
-- theirs near the bot (a pin needs one of them alive; nil: none).
function X.Get(bot, lane, creeps, enemyCreeps)
	local now = GameTime()
	local cached = bot._laneFront
	if cached ~= nil and cached.at == now and cached.lane == lane then
		return cached.loc, cached.pinned
	end
	if creeps == nil then
		return GetLaneFrontLocation(GetTeam(), lane, 0), false
	end
	local answer = compute(bot, lane, creeps, enemyCreeps, now)
	bot._laneFront = answer
	return answer.loc, answer.pinned
end

-- The laning wait spot of our front: GetLaneFrontLocation(our team, lane, -standOff), or with a pinned front standOff
-- back along the lane from the creep front (the lane-path steps of the burst step-out, lane_burst_rules.lua LaneSpot;
-- the straight line toward our fountain when the lane gives no point).
function X.WaitSpot(bot, lane, standOff, creeps, enemyCreeps)
	local front, pinned = X.Get(bot, lane, creeps, enemyCreeps)
	if not pinned then
		return GetLaneFrontLocation(GetTeam(), lane, -standOff)
	end
	local amount = bot._laneFront.amount
	local fountain = Fu.GetTeamFountain()
	if amount ~= nil then
		local function locAt(at)
			return GetLocationAlongLane(lane, at)
		end
		local okSign, sign = pcall(BurstRules.LaneSign, locAt, amount, fountain)
		if okSign then
			local okSpot, spot = pcall(BurstRules.LaneSpot, locAt, amount, sign, front, standOff, nil)
			if okSpot and spot ~= nil then
				return spot
			end
		end
	end
	return Fu.AdjustLocationWithOffsetTowardsFountain(front, standOff)
end

-- Whether the wait spot reads the enemy front. engineAnswer: the laning mode's own test on the engine's amounts; with a
-- pinned front of ours (this frame's answer), the enemy front when it is nearer our fountain than our creep front.
function X.EnemyFirst(bot, lane, engineAnswer)
	local cached = bot._laneFront
	if cached == nil or cached.at ~= GameTime() or cached.lane ~= lane or not cached.pinned then
		return engineAnswer
	end
	local fountain = Fu.GetTeamFountain()
	local enemyFront = GetLaneFrontLocation(GetOpposingTeam(), lane, 0)
	return Rules.UseEnemyFront((cached.loc - fountain):Length2D(), (enemyFront - fountain):Length2D())
end

return X
