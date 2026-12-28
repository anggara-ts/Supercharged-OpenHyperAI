-- A core whose lane is pushed into the enemy tower takes a rune instead of standing (#71, live game 188, 7:40;
-- maintainer: "he could have go back or take runes instead"). Called by lane_pushed.lua while it is out, before the
-- camp and the back spot. The pick (X.Pick) is pure; X.Think reads the map and gives the walk.
--   kind=up      a rune that is up (RUNE_STATUS_AVAILABLE), within NEAR of the bot, no enemy hero seen at it
--   kind=spawn   a river (power / water) spot that spawns within SOON seconds, within NEAR
-- River runes spawn every 120 s: water at 2:00 and 4:00, power runes from 6:00 (mode_rune_generic.lua, from the logged
-- games). On the spot the rune mode or Valve's item mode picks it up: lane_pushed.Desire stops holding the laning
-- desire while act=rune.
--   [SHy-LANE] t= <hero> pushed-rune rune= kind=up|spawn eta= dist=   once per rune and kind
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")

local X = {}

X.NEAR = 3000
X.SOON = 20
X.RIVER_CYCLE = 120
X.ENEMY_RADIUS = 1200
X.ARRIVE = 150

-- Seconds to the next river rune spawn (one every RIVER_CYCLE s, the first at RIVER_CYCLE).
function X.NextRiverSpawn(now)
	if now < X.RIVER_CYCLE then
		return X.RIVER_CYCLE - now
	end
	local left = X.RIVER_CYCLE - (now % X.RIVER_CYCLE)
	return left >= X.RIVER_CYCLE and 0 or left
end

-- cands: { id, up (bool), river (bool), dist, enemy (bool) }; toSpawn: seconds to the next river spawn. Returns the
-- nearest candidate that passes and its kind, or nil.
function X.Pick(cands, toSpawn)
	local best, bestKind = nil, nil
	for _, c in ipairs(cands or {}) do
		local kind = nil
		if c.dist <= X.NEAR and not c.enemy then
			if c.up then
				kind = "up"
			elseif c.river and toSpawn <= X.SOON then
				kind = "spawn"
			end
		end
		if kind ~= nil and (best == nil or c.dist < best.dist) then
			best, bestKind = c, kind
		end
	end
	return best, bestKind
end

local function RuneIds()
	local ids = {}
	for _, id in ipairs({ RUNE_POWERUP_1, RUNE_POWERUP_2 }) do
		ids[#ids + 1] = { id = id, river = true }
	end
	for _, id in ipairs({ RUNE_BOUNTY_1, RUNE_BOUNTY_2, RUNE_BOUNTY_3, RUNE_BOUNTY_4 }) do
		ids[#ids + 1] = { id = id, river = false }
	end
	return ids
end

-- enemyNear(loc, radius): an enemy hero seen there in the last few seconds (lane_pushed.lua's own check). Returns true
-- when it gave the walk.
function X.Think(bot, enemyNear)
	local now = DotaTime()
	local cands = {}
	for _, rune in ipairs(RuneIds()) do
		local loc = GetRuneSpawnLocation(rune.id)
		if loc ~= nil then
			cands[#cands + 1] = {
				id = rune.id,
				loc = loc,
				river = rune.river,
				up = GetRuneStatus(rune.id) == RUNE_STATUS_AVAILABLE,
				dist = GetUnitToLocationDistance(bot, loc),
				enemy = enemyNear(loc, X.ENEMY_RADIUS),
			}
		end
	end
	local toSpawn = X.NextRiverSpawn(now)
	local pick, kind = X.Pick(cands, toSpawn)
	if pick == nil then
		bot._pushedRuneKey = nil
		return false
	end
	local key = tostring(pick.id) .. ":" .. kind
	if key ~= bot._pushedRuneKey then
		bot._pushedRuneKey = key
		local speed = math.max(bot:GetCurrentMovementSpeed() or 300, 100)
		pcall(
			print,
			string.format(
				"[SHy-LANE] t=%.0f %s pushed-rune rune=%d kind=%s eta=%.0f dist=%d spawn=%.0f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				pick.id,
				kind,
				pick.dist / speed,
				math.floor(pick.dist),
				kind == "spawn" and toSpawn or 0
			)
		)
	end
	if pick.dist > X.ARRIVE then
		bot:Action_MoveToLocation(pick.loc)
	elseif kind == "up" and Fu.IsValid(bot) then
		bot:Action_PickUpRune(pick.id)
	end
	return true
end

return X
