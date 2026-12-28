-- Templar Assassin's Psionic Trap bookkeeping, shared by the two copies of her hero file (#390, live game 121).
-- bot_generic.lua (MinionThink -> X.TrapThink, which sees every trap) and ability_item_usage_generic.lua
-- (X.ConsiderR, which places them) each dofile bots/heroes/hero_templar_assassin.lua, so file locals there are two
-- separate tables: in game 121 every trap-cast said live=0 nearest=-1 while traps were up, and every lane mine was
-- recorded as kind=fight. A require'd module is one table per team's Lua state (as enemy_spell_tracker.lua), so both
-- copies read and write the same state here, one per player ID.
local State = {}

local byPlayer = {}

-- The state of one Templar Assassin:
--   records   live traps by key ({ key, x, y, first, last, kind, lane, creepDist, side, retire, sprung, hit, ... })
--   pending   the lane or vision trap just ordered ({ x, y, kind, lane, creepDist, side, t }) or nil
--   fightPending the chase or retreat trap just ordered ({ x, y, t, cast, spot = escape | ontarget }) or nil
--   logTimes  throttles of the [SHy-TA] lines by key
--   spareLog  the last trap-spare line ({ n, t })
--   lost      lane mines lost to creeps ({ x, y, t }), for TrapRules.LostBlocked
--   t3        our T3 spots by lane ({ x, y }), remembered after a T3 falls (the anchor and defend rims)
--   projection the Psionic Projection just ordered to defend ({ at, to, from, lane, channelled, lastChannel }) or nil, and
--              projectionRetryAt: no new defend projection before this time after one that did not arrive
function State.Get(playerId)
	local state = byPlayer[playerId or -1]
	if state == nil then
		state = { records = {}, pending = nil, logTimes = {}, spareLog = { n = -1, t = -999 }, lost = {}, t3 = {} }
		byPlayer[playerId or -1] = state
	end
	return state
end

return State
