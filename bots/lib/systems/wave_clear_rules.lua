-- Wave clear while pushing and defending (#400). Maintainer decision (2026-12-07): "make bots wait for last hit only
-- for early game when laning. when pushing or defending, always hit enemy creeps or use skills to clear wave". Pure
-- rules; the callers are push.lua (PushThink: which creep to hit), defend.lua (DefendStep: a move step that hits a
-- creep in reach instead) and Fu.IsAllowedToSpam (item_ability.lua, through ManaRules.DefendWaveSpam /
-- PushFarmSpam).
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
-- hero hits kill it like a ward. Its health is in pips (maintainer, 2026-12-13: "banners and some units are now have HP
-- in pips. hero / creeps attack hit count in pips too so they would have fixed amount of hit needed to take down the unit
-- regardless the attack damage amount"); game 129 read a level-1 banner as maxHp=24. Inferred, not game data: a hero hit
-- takes BANNER_HERO_HIT_PIPS = 4 pips and a creep hit 1 (the 25%), so 6 / 8 / 10 hero hits are 24 / 32 / 40 health
-- ([SHy-BANNER] banner-hp drop= checks it in game). BannerRadius maps the banner unit's max health 24 / 32 / 40 (or the
-- item's 6 / 8 / 10) to the radius 600 / 900 / 1200; any other read gives BANNER_RADIUS, the largest (maintainer,
-- 2026-12-12: "i think it is safer to assume largest radius"). BANNER_REACH (beyond the bot's attack range),
-- BANNER_HERO_RADIUS and BANNER_SIDE_RADIUS (the heroes counted on each side) are choices, not game data.
WaveClearRules.BANNER_RADIUS = 1200
WaveClearRules.BANNER_HERO_HIT_PIPS = 4
local BANNER_LEVELS = {
	{ hits = 6, radius = 600 },
	{ hits = 8, radius = 900 },
	{ hits = 10, radius = 1200 },
}
-- The banner's radius from its max health, and where it came from ("maxHp", or "default" when the read is missing or
-- matches no level).
function WaveClearRules.BannerRadius(maxHp)
	if type(maxHp) == "number" then
		for _, level in ipairs(BANNER_LEVELS) do
			local pips = level.hits * WaveClearRules.BANNER_HERO_HIT_PIPS
			if math.abs(maxHp - pips) <= 0.5 or math.abs(maxHp - level.hits) <= 0.5 then
				return level.radius, "maxHp"
			end
		end
	end
	return WaveClearRules.BANNER_RADIUS, "default"
end
-- Hero hits a banner with this health still takes: health / BANNER_HERO_HIT_PIPS when its health is in pips (max health
-- over 10; a pip banner hit down to 10 or less is still in pips), else the health itself (the item's 6 / 8 / 10). nil
-- for no read.
function WaveClearRules.BannerHits(health, maxHp)
	if type(health) ~= "number" then
		return nil
	end
	if (type(maxHp) == "number" and maxHp or health) > 10 then
		return math.ceil(health / WaveClearRules.BANNER_HERO_HIT_PIPS - 0.001)
	end
	return math.ceil(health - 0.001)
end
-- A banner's health from one read to the next: the drop, or nil when it did not drop (a first read, the same, a rise).
function WaveClearRules.BannerDrop(from, to)
	if type(from) ~= "number" or type(to) ~= "number" or to >= from then
		return nil
	end
	return from - to
end
-- Does our next hero hit kill the banner? Every hero hit takes the same pips, whatever its damage.
function WaveClearRules.BannerHitKills(health, maxHp)
	local hits = WaveClearRules.BannerHits(health, maxHp)
	return hits ~= nil and hits <= 1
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
-- How far the bot goes for a banner (#400, live game 138 t=4447-4497, maintainer: "dire hero trying to clear creep wave
-- under banner. they didn't take down the banner first"; TA's banner-hit at dist=1183 ended why=far a second later and
-- the banner sat at 3 hero hits for 44 s while the bots hit the creeps it made immune). Returns the reach and why:
--   "range"  attack range + BANNER_REACH (a banner merely near the bot)
--   "wave"   s.protectedWave (the creeps the bot's step works on stand in this banner's radius): the banner's radius
--            (s.radius, else BANNER_RADIUS) + attack range, since those creeps take no damage until it dies
--   "pull"   a banner BANNER_PULL_HITS hero hits or fewer from dead (s.hits): BANNER_PULL_RADIUS from the bot
-- The reach is the largest of those; why names the narrowest one that covers s.dist (a bot within range + 400 is
-- "range" even with its wave under the banner), or the largest when s.dist is missing or beyond it. BANNER_PULL_HITS /
-- BANNER_PULL_RADIUS are choices, not game data; BANNER_FINISH_HITS (2) stays the separate rule for finishing a banner
-- past enemy heroes.
WaveClearRules.BANNER_PULL_HITS = 3
WaveClearRules.BANNER_PULL_RADIUS = 1600
function WaveClearRules.BannerReach(s)
	local range = s.attackRange or 0
	local base = range + WaveClearRules.BANNER_REACH
	local waveReach = s.protectedWave and (s.radius or WaveClearRules.BANNER_RADIUS) + range or nil
	local pullReach = (s.hits ~= nil and s.hits <= WaveClearRules.BANNER_PULL_HITS)
			and WaveClearRules.BANNER_PULL_RADIUS
		or nil
	local reach, by = base, "range"
	if waveReach ~= nil and waveReach > reach then
		reach, by = waveReach, "wave"
	end
	if pullReach ~= nil and pullReach > reach then
		reach, by = pullReach, "pull"
	end
	if s.dist ~= nil and s.dist <= reach then
		if s.dist <= base then
			by = "range"
		elseif waveReach ~= nil and s.dist <= waveReach then
			by = "wave"
		else
			by = "pull"
		end
	end
	return reach, by
end
-- Does the bot hit the banner first? s:
--   dist           the bot's distance to the banner
--   attackRange    the bot's attack range
--   radius         the banner's radius (BannerRadius)
--   protectedWave  the creeps the bot's step works on stand in this banner's radius (BannerReach "wave")
--   hits           hero hits the banner still takes (BannerHits; BannerReach "pull")
--   heroesNear     enemy heroes seen within BANNER_HERO_RADIUS of the banner (last 5 s)
--   allies         our heroes within BANNER_SIDE_RADIUS of the banner (the bot included)
--   enemies        enemy heroes seen within BANNER_SIDE_RADIUS of the banner
--   finish         the banner is about to die (BannerFinish)
--   urgent         the bot's base rim has enemy heroes or the Ancient is losing HP
-- Returns true, or false and why ("far": beyond BannerReach, "heroes"). A banner about to die is finished with heroes by
-- it, unless the base needs the bot now (#400, game 132 t=4054-4056: muerta took a banner from 24 to 2 pips, then the
-- heroes by it stopped the hits and the base assignment walked him 13,000 home with the banner one hit from dead). The
-- hero rule is the same at every reach.
function WaveClearRules.BannerHit(s)
	if (s.dist or math.huge) > WaveClearRules.BannerReach(s) then
		return false, "far"
	end
	if (s.heroesNear or 0) > 0 and (s.allies or 0) <= (s.enemies or 0) and not (s.finish and not s.urgent) then
		return false, "heroes"
	end
	return true
end
-- A banner about to die: at most BANNER_FINISH_HITS hero hits left (8 pips), or those hits take the bot at most
-- BANNER_FINISH_SECONDS (hits x seconds per attack). Choices, not game data.
WaveClearRules.BANNER_FINISH_HITS = 2
WaveClearRules.BANNER_FINISH_SECONDS = 2
function WaveClearRules.BannerFinish(hits, secondsPerAttack)
	if hits == nil then
		return false
	end
	if hits <= WaveClearRules.BANNER_FINISH_HITS then
		return true
	end
	return secondsPerAttack ~= nil
		and secondsPerAttack > 0
		and hits * secondsPerAttack <= WaveClearRules.BANNER_FINISH_SECONDS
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
