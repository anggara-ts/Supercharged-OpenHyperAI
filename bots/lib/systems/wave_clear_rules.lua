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

-- An enemy Roshan's Banner (#400, maintainer, live game on 63eb5ea ~46:00: "do bots prioritize roshan banner after
-- heroes? they seems to try to clear creep wave under banner protection"). Game data, 7.42 items.txt
-- item_roshans_banner and its tooltip: "Lane creeps in the area of effect become damage immune while the Banner is up",
-- duration 120, radius 600/900/1200 by level, health 6/8/10, "Creeps and illusions deal 25% damage to the banner", so
-- hero hits kill it like a ward. Its level shows in its health: BannerRadius maps the banner unit's max health 6 / 8 / 10
-- to the radius 600 / 900 / 1200; any other read gives BANNER_RADIUS, the largest (maintainer, 2026-12-12: "i think it is
-- safer to assume largest radius"). BANNER_REACH (beyond the bot's attack range), BANNER_HERO_RADIUS and
-- BANNER_SIDE_RADIUS (the heroes counted on each side) are choices, not game data.
WaveClearRules.BANNER_RADIUS = 1200
local BANNER_LEVELS = { { maxHp = 6, radius = 600 }, { maxHp = 8, radius = 900 }, { maxHp = 10, radius = 1200 } }
-- The banner's radius from its max health, and where it came from ("maxHp", or "default" when the read is missing or
-- matches no level).
function WaveClearRules.BannerRadius(maxHp)
	if type(maxHp) == "number" then
		for _, level in ipairs(BANNER_LEVELS) do
			if math.abs(maxHp - level.maxHp) <= 0.5 then
				return level.radius, "maxHp"
			end
		end
	end
	return WaveClearRules.BANNER_RADIUS, "default"
end
WaveClearRules.BANNER_REACH = 400
WaveClearRules.BANNER_HERO_RADIUS = 600
WaveClearRules.BANNER_SIDE_RADIUS = 1200
-- Is loc ({ x, y }) inside one of the banners ({ { x, y, r = <radius> }, ... })? A banner without r uses radius, else
-- BANNER_RADIUS.
function WaveClearRules.InBanner(loc, banners, radius)
	if loc == nil then
		return false
	end
	for _, b in ipairs(banners or {}) do
		local r = b.r or radius or WaveClearRules.BANNER_RADIUS
		local dx, dy = loc.x - b.x, loc.y - b.y
		if dx * dx + dy * dy <= r * r then
			return true
		end
	end
	return false
end
-- Does the bot hit the banner first? s:
--   dist         the bot's distance to the banner
--   attackRange  the bot's attack range
--   heroesNear   enemy heroes seen within BANNER_HERO_RADIUS of the banner (last 5 s)
--   allies       our heroes within BANNER_SIDE_RADIUS of the banner (the bot included)
--   enemies      enemy heroes seen within BANNER_SIDE_RADIUS of the banner
-- Returns true, or false and why ("far", "heroes").
function WaveClearRules.BannerHit(s)
	if (s.dist or math.huge) > (s.attackRange or 0) + WaveClearRules.BANNER_REACH then
		return false, "far"
	end
	if (s.heroesNear or 0) > 0 and (s.allies or 0) <= (s.enemies or 0) then
		return false, "heroes"
	end
	return true
end
-- The defend steps a banner hit may replace: the wave steps and the walks / holds to the wave or the building, and
-- hg-wait only while it hits (lone-wave-hit). The fights with heroes, the backs and the group-up keep their order.
local BANNER_STEPS = {
	["hg-near"] = true,
	["hg-wave"] = true,
	["hg-meet"] = true,
	["hg-spot"] = true,
	["wave-hit"] = true,
	["lane-creep"] = true,
	["lane-wave"] = true,
	["lane-defend"] = true,
}
function WaveClearRules.BannerStep(step, order)
	if step == "hg-wait" then
		return order == "attack"
	end
	return BANNER_STEPS[step] == true
end

return WaveClearRules
