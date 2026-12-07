-- Wave clear while pushing and defending (#400). Maintainer decision (2026-12-07): "make bots wait for last hit only
-- for early game when laning. when pushing or defending, always hit enemy creeps or use skills to clear wave". Pure
-- rules; the callers are push.lua (PushThink: which creep to hit), defend.lua (DefendStep: a move step that hits a
-- creep in reach instead) and Fu.IsAllowedToSpam (item_ability.lua, through ManaRules.DefendWaveSpam).
local WaveClearRules = {}

-- Which enemy creep a pushing bot hits. cands: { { hp = <health>, inRange = <no walk needed>, current = <the bot's
-- attack target now> }, ... }; killsOf(i): our next hit kills cands[i] (asked at most twice: for the current target and
-- the lowest-HP creep, as the damage read costs several API calls). Returns the index to hit and why ("lowest",
-- "current"), or nil when no creep is in range (the caller's old walk to the nearest creep then runs). The lowest-HP
-- creep in range, so the last hits still come while the wave goes down; the current target instead while its swing may
-- be on the way (a new attack order cancels it), unless the lowest-HP creep dies to our hit and the current one does
-- not.
function WaveClearRules.PickCreep(cands, killsOf)
	local current, lowest = nil, nil
	for i, c in ipairs(cands or {}) do
		if c.inRange then
			if c.current then
				current = i
			end
			if lowest == nil or c.hp < cands[lowest].hp then
				lowest = i
			end
		end
	end
	if lowest == nil then
		return nil
	end
	if current == nil or current == lowest then
		return lowest, "lowest"
	end
	if killsOf(current) or not killsOf(lowest) then
		return current, "current"
	end
	return lowest, "lowest"
end

-- Defend steps whose move order gives way to a hit on an enemy creep in reach (DefendStep), and how far the creep may
-- be beyond the bot's attack range: a walk to the building (lane-defend) or to #394's forecast spot (forecast-hold)
-- may close in by WALK_SLACK. Steps that back the bot off from enemy heroes keep their move: lane-back (outnumbered,
-- hold-back, #304's "pressed"), forecast-hold hold-only (1-2 of ours against 3+ heroes), back-off. So do group-up,
-- ancient-heroes / ancient-hit (home to the Ancient) and the high-ground steps.
WaveClearRules.WALK_SLACK = 300
local DEFEND_WALK_STEPS = {
	["lane-defend"] = WaveClearRules.WALK_SLACK,
	["forecast-hold"] = WaveClearRules.WALK_SLACK,
}
-- Returns the reach beyond attack range, or nil when this step keeps its move.
function WaveClearRules.DefendHitReach(step, why, order)
	if order ~= "move" or step == "forecast-hold" and why == "hold-only" then
		return nil
	end
	return DEFEND_WALK_STEPS[step]
end

-- No creep hit instead of the move while an enemy hero is seen (or was, in the last 5 s: Fu.GetLastSeenEnemiesNearLoc)
-- this close to the bot, or hit the bot in the last HERO_HIT_SECS.
WaveClearRules.HERO_RADIUS = 1200
WaveClearRules.HERO_HIT_SECS = 2

return WaveClearRules
