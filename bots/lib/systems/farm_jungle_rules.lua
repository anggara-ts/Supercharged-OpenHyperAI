-- Shared bot system: pure rules (no bot API calls) for the enemy jungle after a window-end walk home (#12, maintainer
-- decision 2026-12-30, D2). For a while after a window-end walk the farm pick takes our own camps in our half only
-- (games 131 / 132: a lone bot on the enemy side was ganked). When 3 or more enemies are seen at their base, the pick
-- may take their camps too: those on the bot's side of their jungle, far from where the enemies were seen. Read by
-- mode_farm_generic.lua (FarmMode.EnemyJungleLift); tests: tests/test_farm_jungle_rules.lua.
local FarmJungleRules = {}

-- An enemy counts as seen when its last sighting (GetHeroLastSeenInfo time_since_seen) is this fresh: "seen in the
-- last few seconds". Older than that it may already walk to us.
FarmJungleRules.SEEN_SECONDS = 5
-- At their base: last seen this close to their Ancient. 4000 reaches their T3 towers, barracks and fountain (their
-- high ground); the same map-scale radius as defend_forecast.lua's BASE_RADIUS (enemy heroes at our base).
FarmJungleRules.BASE_RADIUS = 4000
-- Enemies seen at their base before their camps open (decision D2: 3 or more; 2 keep our half only).
FarmJungleRules.MIN_AT_BASE = 3
-- A camp opens only this far from every enemy seen in the last SEEN_SECONDS. 4000 is about 11 s of walking at 350
-- move speed, on top of the up-to-5 s old sighting: about the time a bot takes to walk into a camp and clear it. It
-- also keeps out their camps next to their high ground (inside BASE_RADIUS of their Ancient), the ones a defender
-- reaches first.
FarmJungleRules.CAMP_CLEAR = 4000

-- sightings: list of { age = seconds since seen, baseDist = sighting to their Ancient, x =, y = } for the living
-- enemies. Returns the sightings that count as seen at their base (fresh, within BASE_RADIUS) and all the fresh ones
-- (seen within SEEN_SECONDS anywhere: a camp must be far from those too).
function FarmJungleRules.AtBase(sightings)
	local spots, fresh = {}, {}
	for _, seen in ipairs(sightings or {}) do
		if seen.age ~= nil and seen.age <= FarmJungleRules.SEEN_SECONDS then
			fresh[#fresh + 1] = seen
			if seen.baseDist ~= nil and seen.baseDist <= FarmJungleRules.BASE_RADIUS then
				spots[#spots + 1] = seen
			end
		end
	end
	return spots, fresh
end

-- s.atBase: enemies seen at their base (#AtBase). s.walkCanReturn: the window end can still start the walk home again
-- (#87 Push.WindowEndWithdrawTick, PushRules.WINDOW_END_WITHDRAW_SECONDS after it), and s.fewerAlive: they have more
-- heroes alive than we do (the farm's enemy-half withdraw, why=fewer-alive). Either would walk the bot home from their
-- camp at once, the game 132 withdraw>pick loop. s.safeEnded: that walk already ended out of danger (#87 D1, push.lua's
-- safeEnd for this window end): it does not start again for that end, so the walk window does not hold (headless games
-- 326 / 327: `own-half-keep why=walk-window` after `window-end-walk-stop why=safe`). Returns lift (their camps may be
-- picked) and why: seen-base | walk-window | fewer-alive | unseen.
function FarmJungleRules.Lift(s)
	if s.walkCanReturn and not s.safeEnded then
		return false, "walk-window"
	end
	if s.fewerAlive then
		return false, "fewer-alive"
	end
	if (s.atBase or 0) >= FarmJungleRules.MIN_AT_BASE then
		return true, "seen-base"
	end
	return false, "unseen"
end

-- An enemy camp at x, y, botDist from the bot, with spots (#AtBase's fresh list): open when every spot is at least
-- CAMP_CLEAR from it and the bot is closer to it than the nearest spot is (the bot's side of their jungle). Returns
-- open and the nearest spot's distance to the camp (math.huge without spots).
function FarmJungleRules.CampOpen(x, y, botDist, spots)
	local nearest = math.huge
	for _, spot in ipairs(spots or {}) do
		local dx, dy = spot.x - x, spot.y - y
		local d = math.sqrt(dx * dx + dy * dy)
		if d < nearest then
			nearest = d
		end
	end
	return nearest >= FarmJungleRules.CAMP_CLEAR and (botDist or math.huge) <= nearest, nearest
end

return FarmJungleRules
