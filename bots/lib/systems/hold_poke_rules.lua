-- Hold-and-poke (#380): pure rules for a bot that holds behind its own tower against a bigger pushing group and hits
-- it with a long-range area spell while it waits for its team. No bot API calls here, so
-- tests/test_hold_poke_rules.lua drives them with plain numbers; the game side is bots/lib/systems/hold_poke.lua and
-- the spell list bots/lib/data/hold_poke_spells.lua.
--
-- Maintainer (2026-12-07): "can we make the hold group enemy rule generic and used by all heroes that has long cast
-- range that can be cast safely with area damage like kotl illuminate, eartshaker fissure, queen of pain ultimate,
-- willow bramble, etc? sniper sharpnel and DP carrion swarm is a good example".
--
-- Points are anything with x and y (a Vector or { x =, y = }).
local Rules = {}

-- Enemy heroes this close to one of our towers are "at the tower" (judgement value from the issue: about the tower's
-- attack range plus a step).
Rules.TOWER_ZONE = 900
-- The same for our Ancient. Wider: it is a big building, and a ranged hero hits it from further out (game 252, 49:52: the
-- closest of four Dire heroes at our Ancient stood about 1000 from it).
Rules.ANCIENT_ZONE = 1200
-- Our heroes this close to that tower count as present (the bot itself included: it holds about 700 behind it).
Rules.ALLY_ZONE = 1300
-- Outside a defend mode the bot must be this close to the tower, and the tower hit by a hero, to hold there.
Rules.NEAR_TOWER = 1300
Rules.MIN_HEROES = 2
-- The team's defend call holds at a T1 / T2 instead of fighting (team_board.lua stamps bot._boardHoldAt on every step of
-- such a hold, #466) while the stamp is this fresh. Maintainer, 2026-12-25: "let them chip when waiting for allies to
-- arrive": that hold is about strength, so it also waits with as many of us there as of them.
Rules.TEAM_HOLD_SECONDS = 1
-- An ultimate needs this many heroes in reach, or the tower below ULT_TOWER_HP of its health.
Rules.ULT_MIN_HEROES = 3
Rules.ULT_TOWER_HP = 0.25
-- Mana kept after the cast: the hero's most expensive other spell, and never less than this share of its pool.
Rules.MANA_RESERVE_PCT = 0.3
-- A channelled poke stops when an enemy hero comes this close.
Rules.CHANNEL_STOP_DIST = 500
-- Aim this far inside the cast range, so a rounding error never turns the cast into a walk.
Rules.CAST_MARGIN = 25
-- The same spell is not poked again for this long (a spell with charges, such as Shrapnel, could go three times in a
-- second otherwise).
Rules.RECAST_SECONDS = 3
-- The result of an instant poke is read this long after the cast; one that hits later (Blood Rite, Torrent) is read
-- this long after its hit.
Rules.RESULT_SECONDS = 2
Rules.LAND_SLACK_SECONDS = 0.5
-- A channelled poke that has not begun channelling this long after the order (turn + cast point) never will.
Rules.CHANNEL_START_SECONDS = 1.5
-- A channelled poke's result is read this long after its wave reached the end of its travel.
Rules.WAVE_SLACK_SECONDS = 0.5

local function dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end
Rules.Dist = dist

-- The middle of a list of points.
function Rules.Center(points)
	local n = #points
	if n == 0 then
		return nil
	end
	local x, y = 0, 0
	for i = 1, n do
		x = x + points[i].x
		y = y + points[i].y
	end
	return { x = x / n, y = y / n }
end

-- Whether a bot may poke from where it stands. s:
--   retreating     the bot is in retreat
--   defending      the bot is in a defend mode
--   nearTower      the bot is within NEAR_TOWER of the tower
--   towerHit       the tower was hit by an enemy hero just now
--   enemies        enemy heroes within TOWER_ZONE of the tower
--   allies         our heroes within ALLY_ZONE of the tower (the bot included)
--   teamHold       the team's defend call holds there (Rules.TeamHold): our number does not matter then
--   botToEnemies   the bot's distance to the middle of those enemies
--   towerToEnemies the tower's distance to it
-- Returns ok, why.
function Rules.Trigger(s)
	if s.retreating then
		return false, "retreat"
	end
	if not s.defending and not (s.nearTower and s.towerHit) then
		return false, "mode"
	end
	if (s.enemies or 0) < Rules.MIN_HEROES then
		return false, "few-heroes"
	end
	if (s.allies or 0) >= s.enemies and not s.teamHold then
		return false, "not-outnumbered"
	end
	-- Behind the tower: the group reaches the tower before it reaches the bot.
	if s.botToEnemies == nil or s.towerToEnemies == nil or s.botToEnemies <= s.towerToEnemies then
		return false, "in-front"
	end
	return true, "hold"
end

-- Is the team's hold on? holdAt: the bot's last step of it (bot._boardHoldAt; nil: none, or a build without that stamp).
function Rules.TeamHold(holdAt, now)
	return holdAt ~= nil and now >= holdAt and now - holdAt <= Rules.TEAM_HOLD_SECONDS
end

-- The point toward `point` from `origin` that is at most range - CAST_MARGIN away.
function Rules.Clamp(origin, point, range)
	local d = dist(origin, point)
	local reach = range - Rules.CAST_MARGIN
	if reach <= 0 then
		return nil
	end
	if d <= reach then
		return { x = point.x, y = point.y }
	end
	local k = reach / d
	return { x = origin.x + (point.x - origin.x) * k, y = origin.y + (point.y - origin.y) * k }
end

function Rules.CountCircle(center, radius, points)
	local n = 0
	for _, p in ipairs(points) do
		if dist(center, p) <= radius then
			n = n + 1
		end
	end
	return n
end

-- Heroes on a path from `origin` toward `toward`, `length` long, with half width r0 at the start and r1 at the end.
function Rules.CountLine(origin, toward, length, r0, r1, points)
	local d = dist(origin, toward)
	if d <= 0 or length <= 0 then
		return 0
	end
	local ux, uy = (toward.x - origin.x) / d, (toward.y - origin.y) / d
	r1 = r1 or r0
	local n = 0
	for _, p in ipairs(points) do
		local px, py = p.x - origin.x, p.y - origin.y
		local along = px * ux + py * uy
		if along >= 0 and along <= length then
			local r = r0 + (r1 - r0) * (along / length)
			local off = math.abs(px * uy - py * ux)
			if off <= r then
				n = n + 1
			end
		end
	end
	return n
end

-- The best aim point for a spell and how many of `points` it reaches. geo:
--   aim        "circle" | "line" | "point-line"
--   castRange  the spell's cast range
--   radius     circle radius
--   travel     a line's travel (line only; nil: the cast range)
--   width, widthEnd  a line's half width at the hero and at the far end
-- Every aim point is within the cast range of `origin` (never a walk). Candidates: each hero, the middle of every
-- pair and the middle of all of them.
function Rules.BestAim(geo, origin, points)
	local candidates = {}
	for i = 1, #points do
		candidates[#candidates + 1] = points[i]
		for j = i + 1, #points do
			candidates[#candidates + 1] = { x = (points[i].x + points[j].x) / 2, y = (points[i].y + points[j].y) / 2 }
		end
	end
	if #points > 2 then
		candidates[#candidates + 1] = Rules.Center(points)
	end
	local bestAim, bestCount = nil, 0
	for _, c in ipairs(candidates) do
		local aim = Rules.Clamp(origin, c, geo.castRange or 0)
		if aim ~= nil and dist(origin, aim) > 0 then
			local count
			if geo.aim == "circle" then
				count = Rules.CountCircle(aim, geo.radius or 0, points)
			elseif geo.aim == "line" then
				local travel = (geo.travel or 0) > 0 and geo.travel or geo.castRange
				count = Rules.CountLine(origin, aim, travel, geo.width or 0, geo.widthEnd, points)
			else
				-- point-line: the path ends at the aim point; a hero just past it is still within the half width.
				local length = dist(origin, aim)
				count = Rules.CountLine(
					origin,
					aim,
					length + (geo.widthEnd or geo.width or 0),
					geo.width or 0,
					geo.widthEnd,
					points
				)
			end
			if count > bestCount then
				bestAim, bestCount = aim, count
			end
		end
	end
	return bestAim, bestCount
end

-- How many heroes a spell needs in reach.
function Rules.HeroesNeeded(isUlt, towerHpRatio)
	if isUlt and not (towerHpRatio ~= nil and towerHpRatio < Rules.ULT_TOWER_HP) then
		return Rules.ULT_MIN_HEROES
	end
	return Rules.MIN_HEROES
end

function Rules.ManaReserve(maxMana, otherCost)
	return math.max(otherCost or 0, (maxMana or 0) * Rules.MANA_RESERVE_PCT)
end

function Rules.ManaOk(mana, cost, reserve)
	if mana == nil or cost == nil then
		return false
	end
	return mana - cost >= (reserve or 0)
end

-- May the spell go again? last: { t, x, y } of its last poke (nil: never). A zone spell (an area that stays for
-- zoneSeconds) does not go onto a spot it still covers.
function Rules.RecastOk(now, last, aim, radius, zoneSeconds)
	if last == nil then
		return true
	end
	if now - last.t < Rules.RECAST_SECONDS then
		return false
	end
	if zoneSeconds ~= nil and zoneSeconds > 0 and now - last.t < zoneSeconds and aim ~= nil then
		return dist(aim, last) > (radius or 0)
	end
	return true
end

-- The poke to cast from a list of { name, count, needed, ult, cost }: the most heroes, then a basic spell before an
-- ultimate, then the cheaper one. nil when none reaches its `needed`.
function Rules.Pick(options)
	local best = nil
	for _, o in ipairs(options) do
		if o.count >= o.needed then
			if
				best == nil
				or o.count > best.count
				or (o.count == best.count and (best.ult and not o.ult))
				or (o.count == best.count and (best.ult == o.ult) and (o.cost or 0) < (best.cost or 0))
			then
				best = o
			end
		end
	end
	return best
end

-- Stop a channelled poke? nearestEnemy: distance to the closest enemy hero (nil: none seen); hitByHero: the bot
-- took hero damage just now.
function Rules.ChannelStop(nearestEnemy, hitByHero)
	if nearestEnemy ~= nil and nearestEnemy < Rules.CHANNEL_STOP_DIST then
		return true, "close"
	end
	if hitByHero then
		return true, "hit"
	end
	return false, nil
end

-- Seconds a wave needs for `travel` at `speed` (0 when either is unknown).
function Rules.TravelSeconds(travel, speed)
	if travel == nil or speed == nil or travel <= 0 or speed <= 0 then
		return 0
	end
	return travel / speed
end

-- When to read a poke's result. p:
--   t              the cast
--   channel        a channelled spell (its damage leaves when the channel ends)
--   endAt          when the channel was seen to end or was released (nil: not yet)
--   maxChannel     the spell's channel time (the latest end when no end was seen)
--   travelSeconds  the wave's travel time after the channel (TravelSeconds)
--   landSeconds    an instant spell with a delay: its cast point plus the delay (nil: it hits at once)
-- An instant spell: RESULT_SECONDS after the cast, or LAND_SLACK_SECONDS after a later hit. Game 121: 3 of 4
-- Illuminates read hit=0 at +2s, while Keeper still channelled (up to 3s) and before the wave (1550 at 900/s) left him.
function Rules.ResultAt(p)
	if not p.channel then
		return p.t + math.max(Rules.RESULT_SECONDS, (p.landSeconds or 0) + Rules.LAND_SLACK_SECONDS)
	end
	local endAt = p.endAt or (p.t + Rules.CHANNEL_START_SECONDS + (p.maxChannel or 0))
	return endAt + (p.travelSeconds or 0) + Rules.WAVE_SLACK_SECONDS
end

-- The poke's own order runs at least this long (the order may not show as an action in the very next frame).
Rules.ORDER_MIN_SECONDS = 0.1

-- Is the poke's own order over (turn, cast point and channel done)? busy: the bot still casts, channels or has a spell
-- order. What the bot does after that belongs to its mode, not to the poke.
function Rules.PokeOrderDone(now, castAt, busy)
	return now >= castAt + Rules.ORDER_MIN_SECONDS and not busy
end

-- Did the bot leave its hold? It holds while it stays in the mode it cast from, or in a defend mode.
function Rules.LeftHold(castMode, mode, defending)
	return mode ~= castMode and not defending
end

-- How far the poke's own order moved the bot toward the tower: towerDist (at the cast) - towerDistAfter (when the
-- order was over), only while the bot held. Game 121: the 3 step-ins (116, 281, 356) were moves after the cast, from
-- the defend mode's own steps (Dark Willow's hg-step attack, Sniper walking to his hold spot) and Keeper's attack-mode
-- Pogo Stick; every aim was inside the cast range.
-- Returns the step (-1 when not measured) and why: "hold", "mode-changed" or "died".
function Rules.StepIn(towerDist, towerDistAfter, left, died)
	if died then
		return -1, "died"
	end
	if left then
		return -1, "mode-changed"
	end
	return towerDist - towerDistAfter, "hold"
end

-- Did the bot die since its poke? alive: bot:IsAlive() now; deathsAtCast / deathsNow: GetHeroDeaths at the cast and now
-- (nil: not read). #380 game 257 t=2424: Earthshaker died 1 s after his Fissure and the result line came at his
-- respawn (t=2477, `died=no wait=53.5`): a dead bot's item think does not run (match_trace.lua DeathWatch: the death
-- count changes at respawn), so the result was read alive again. The death count still shows it then.
function Rules.DiedSince(alive, deathsAtCast, deathsNow)
	if not alive then
		return true
	end
	return deathsAtCast ~= nil and deathsNow ~= nil and deathsNow > deathsAtCast
end

return Rules
