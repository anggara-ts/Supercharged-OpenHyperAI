-- Teleport hold rules (#317). Pure functions for ability_item_usage_generic.lua's TP hold wrapper.
--
-- Game 097, 11:29 (maintainer: "lanaya could have picked better teleport spot, not in the middle of 4 enemies"):
-- Templar Assassin's defend TP to the Dire bottom T1 logged `tp-hold why=lone-into-5 ... allies=1` and then
-- `tpscroll why=前往守塔:tower_bot` in the same second. The hold line prints once per 5s, so a later think whose
-- count passed (allies 2 against 5) went out silently. Two changes: a hold is kept for STICKY_SECONDS on the same
-- spot, and "lone" also means outnumbered by two or more, not only "fewer than 2 allies".
local TpHoldRules = {}

TpHoldRules.STICKY_SECONDS = 3
TpHoldRules.STICKY_RADIUS = 1800

-- enemies: enemy heroes near the TP target; allies: our heroes there or teleporting there, not counting the bot.
function TpHoldRules.Lone(enemies, allies)
	if (enemies or 0) < 3 then
		return false
	end
	return (allies or 0) < 2 or (allies or 0) + 1 < enemies - 1
end

-- A hold set at (hx, hy) until `untilAt` still covers a TP to (x, y) at `now`.
function TpHoldRules.Sticky(now, untilAt, hx, hy, x, y)
	if untilAt == nil or hx == nil or now >= untilAt then
		return false
	end
	local dx, dy = x - hx, y - hy
	return dx * dx + dy * dy <= TpHoldRules.STICKY_RADIUS * TpHoldRules.STICKY_RADIUS
end

-- A sticky hit (the TP rule asks again for the held spot): the hold is renewed for STICKY_SECONDS while a fresh count
-- there is still lone, and otherwise runs out at its old time. So it lets go only after STICKY_SECONDS of counts that
-- are not lone, not on the first one. Game 100, t=2537: Spirit Breaker's hold (lone-into-5) was never renewed, ran
-- out 3s after it was set, and one count a second later sent the TP 170 from the held spot.
-- Returns the new untilAt and whether it was renewed.
function TpHoldRules.StickyNext(now, untilAt, lone)
	if lone then
		return now + TpHoldRules.STICKY_SECONDS, true
	end
	return untilAt, false
end

-- The fountain TP's fallback landing (our lane front minus 1500, "fountain TP safe") when the -500 front is
-- outnumbered: hold it too when 2+ enemy heroes were last seen near that landing and fewer of ours are there. Game 100,
-- 48:22 (t=2902): Lina TP'd from the fountain to the front in the Dire base, alone against 4, and died 7s later.
-- Game 101 t=1406 (#328 item 6): Earth Spirit's safe landing read enemies=0, but the lane front 1000 ahead had
-- frontEnemies=5 frontAllies=0; he was rooted at t=1411 and dead at t=1414. So the safe landing is also held while the
-- front it backs up is outnumbered: 3+ enemy heroes there and our heroes fewer than them minus one.
function TpHoldRules.FountainSafeHold(enemies, allies, frontEnemies, frontAllies)
	if (enemies or 0) >= 2 and (allies or 0) < (enemies or 0) then
		return true
	end
	return TpHoldRules.FrontOutnumbered(frontEnemies, frontAllies)
end

-- Our lane front is outnumbered (FountainSafeHold's front rule): 3+ enemy heroes there and our heroes fewer than them
-- minus one.
function TpHoldRules.FrontOutnumbered(frontEnemies, frontAllies)
	return (frontEnemies or 0) >= 3 and (frontAllies or 0) < (frontEnemies or 0) - 1
end

-- A held defend TP's landing next to an outnumbered lane front is not taken (#317, game 238 16:54, t=1014): Keeper of
-- the Light, sent by the defend forecast from the fountain, was held lone-into-5 at the Dire bottom T1 (6269,-2240,
-- 14% HP). PickAim then re-aimed her 700 behind the same T1 (6323,-1542, 86 from the held spot): no enemy hero was
-- within 1200 of it, but all 5 Radiant heroes stood within 1600 of our lane front (6696,-2021, about 600 from the
-- landing; the fountain TP had just read fountain-tp-safe hold frontEnemies=5 frontAllies=0). The T1 fell at t=1016
-- and she died 0 v 5 at t=1022.
-- The front is measured as the fountain TP measures it: GetLaneFrontLocation(our team, lane, FRONT_OFFSET), enemy
-- heroes last seen within FRONT_RADIUS in the last LAST_SEEN_AGE seconds, ours there or teleporting there. A landing
-- within FRONT_NEAR of it is skipped (a choice: inside the circle those heroes were counted in). Game 098 t=1170
-- (Lina, behind the bot T2) keeps its landing: about 2 Dire within 1600 of that front, not outnumbered.
-- front: { x =, y =, enemies =, allies = } or nil (nil: never skips).
TpHoldRules.FRONT_OFFSET = -500
TpHoldRules.FRONT_RADIUS = 1600
TpHoldRules.FRONT_NEAR = 1600
function TpHoldRules.FrontSkip(landX, landY, front)
	if front == nil or front.x == nil or front.y == nil then
		return false
	end
	if not TpHoldRules.FrontOutnumbered(front.enemies, front.allies) then
		return false
	end
	local dx, dy = landX - front.x, landY - front.y
	return dx * dx + dy * dy <= TpHoldRules.FRONT_NEAR * TpHoldRules.FRONT_NEAR
end

-- Enemy heroes count at a TP landing when last seen within this many seconds (#328, game 101 t=1744: Spirit
-- Breaker's defend TP read foes=0 with the 5s window and landed into 3-4 heroes, dead at t=1749). A choice.
TpHoldRules.LAST_SEEN_AGE = 10

-- The defended tower's label from a defend TP reason ("前往守塔:tower_bot" -> "bot"), or nil.
function TpHoldRules.DefendLane(reason)
	local reasonText = tostring(reason)
	if string.find(reasonText, "前往守塔", 1, true) == nil then
		return nil
	end
	return string.match(reasonText, "tower_(%a+)$")
end

-- Where a held defend TP lands instead (#317, game 098 19:30, maintainer: "lina TPed to t3, too far from bot t2. she
-- could have TP to t2 but behind the tower"). A point-targeted TP lands at the friendly building nearest the click,
-- up to 800 from it toward the click, so a click AIM_BACK behind a tower (toward our fountain) lands behind it.
-- Each tower, outermost first, is tried with that landing: taken when the enemy heroes within AIM_RADIUS of the
-- landing are no more than our heroes there (a lone bot needs none). Game 098 t=1170: Lina's old fallback skipped the
-- bot T2 (-250,-6050) because 5 Dire stood within 1800 of the tower itself (x 369..1068); 700 behind it, at about
-- (-945,-6135), none was within 1200. Only when every tower fails does the lane's tier 3 take the TP, at 300 behind
-- it, while fewer than 3 enemies stand within 1800 of it (the old check).
-- towers: { tier =, x =, y = } for the lane's alive towers (any order; tiers above 3 are ignored).
-- fountain: { x =, y = }. targetToFountain: the held target's distance to our fountain (towers more than 500
-- farther out than the target are skipped). count(x, y, radius) -> enemies, allies (allies not counting the bot).
-- front (optional, TpHoldRules.FrontSkip): a landing next to an outnumbered lane front is skipped ("t1:front5/0" in
-- the summary), the T3 fallback too; nil keeps the old rule.
-- Returns pick { tier =, x =, y =, landX =, landY =, enemies =, allies =, why = "clear"|"covered"|"t3-fallback" }
-- or nil, a "t2:0/0,t3:1/0" summary of what was tried (enemies/allies), and the list of tiers skipped for the front.
TpHoldRules.AIM_BACK = 700
TpHoldRules.AIM_RADIUS = 1200
-- Barracks landings: TP channel 3.0 s; a hero moves about 300-350/s, so ~1000 during the channel plus the 1200 landing check.
TpHoldRules.RAX_AIM_RADIUS = 2400
TpHoldRules.FALLBACK_BACK = 300
TpHoldRules.FALLBACK_RADIUS = 1800

function TpHoldRules.Behind(tower, fountain, back)
	local dx, dy = fountain.x - tower.x, fountain.y - tower.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then
		return tower.x, tower.y
	end
	return tower.x + dx / len * back, tower.y + dy / len * back
end

function TpHoldRules.PickAim(towers, fountain, targetToFountain, count, front)
	local list = {}
	for _, tower in ipairs(towers or {}) do
		if (tower.tier or 9) <= 3 then
			list[#list + 1] = tower
		end
	end
	table.sort(list, function(a, b)
		return a.tier < b.tier
	end)
	local tried = {}
	local skipped = {}
	local tier3 = nil
	for _, tower in ipairs(list) do
		if tower.tier == 3 then
			tier3 = tower
		end
		local tdx, tdy = fountain.x - tower.x, fountain.y - tower.y
		local toFountain = math.sqrt(tdx * tdx + tdy * tdy)
		local inReach = targetToFountain == nil or toFountain <= targetToFountain + 500
		local landX, landY = TpHoldRules.Behind(tower, fountain, TpHoldRules.AIM_BACK)
		if inReach and TpHoldRules.FrontSkip(landX, landY, front) then
			tried[#tried + 1] = string.format("t%d:front%d/%d", tower.tier, front.enemies or 0, front.allies or 0)
			skipped[#skipped + 1] = tower.tier
		elseif inReach then
			local enemies, allies = count(landX, landY, TpHoldRules.AIM_RADIUS)
			enemies, allies = enemies or 0, allies or 0
			tried[#tried + 1] = string.format("t%d:%d/%d", tower.tier, enemies, allies)
			if enemies <= allies then
				return {
					tier = tower.tier,
					x = tower.x,
					y = tower.y,
					landX = landX,
					landY = landY,
					enemies = enemies,
					allies = allies,
					why = enemies == 0 and "clear" or "covered",
				},
					table.concat(tried, ","),
					skipped
			end
		end
	end
	if tier3 ~= nil then
		local enemies, allies = count(tier3.x, tier3.y, TpHoldRules.FALLBACK_RADIUS)
		enemies, allies = enemies or 0, allies or 0
		local landX, landY = TpHoldRules.Behind(tier3, fountain, TpHoldRules.FALLBACK_BACK)
		-- A T3 skipped for the front (or whose fallback landing is next to it) is not taken here either.
		local frontSkipped = skipped[#skipped] == 3 or TpHoldRules.FrontSkip(landX, landY, front)
		if frontSkipped and skipped[#skipped] ~= 3 then
			skipped[#skipped + 1] = 3
		end
		if enemies < 3 and not frontSkipped then
			return {
				tier = 3,
				x = tier3.x,
				y = tier3.y,
				landX = landX,
				landY = landY,
				enemies = enemies,
				allies = allies,
				why = "t3-fallback",
			},
				table.concat(tried, ","),
				skipped
		end
	end
	return nil, table.concat(tried, ","), skipped
end

-- Every defend TP lands behind the defended tower (#328, maintainer decision, game 101: "always TP behind tower when
-- defending tower (or always on the other side of grouped enemy), but backing up ally teleport to nearby ally and
-- allowed to be in front"). Before, the click was the lane front, so the TP landed between the tower and the wave.
-- "Behind" is away from the centre of the enemy heroes last seen within DEFEND_SIDE_RADIUS of the tower, or toward
-- our fountain when none is seen; AIM_BACK from the tower, inside the TP's 800 landing reach (see PickAim).
-- Returns landX, landY, side ("behind" | "away") and the enemy heroes counted for the side.
-- enemies: { { x =, y = }, ... } the enemy heroes last seen (any distance; the rule takes those near the tower).
TpHoldRules.DEFEND_SIDE_RADIUS = 1800
-- A defend landing closer than this to the bot is walked to, not teleported to (a choice).
TpHoldRules.DEFEND_WALK = 2500
function TpHoldRules.DefendSide(tower, fountain, enemies)
	-- tower.back: a landing distance of its own (a barracks, TpHoldRules.BaseTargets); AIM_BACK otherwise.
	local back = tower.back or TpHoldRules.AIM_BACK
	local sumX, sumY, n = 0, 0, 0
	local radiusSq = TpHoldRules.DEFEND_SIDE_RADIUS * TpHoldRules.DEFEND_SIDE_RADIUS
	for _, enemy in ipairs(enemies or {}) do
		local dx, dy = enemy.x - tower.x, enemy.y - tower.y
		if dx * dx + dy * dy <= radiusSq then
			sumX, sumY, n = sumX + enemy.x, sumY + enemy.y, n + 1
		end
	end
	if n > 0 then
		local dx, dy = tower.x - sumX / n, tower.y - sumY / n
		local len = math.sqrt(dx * dx + dy * dy)
		-- A centre on the tower itself gives no side: toward the fountain.
		if len >= 50 then
			return tower.x + dx / len * back, tower.y + dy / len * back, "away", n
		end
	end
	local landX, landY = TpHoldRules.Behind(tower, fountain, back)
	return landX, landY, "behind", n
end

-- Which tower a defend TP lands behind. The defended tower is the lane's living tower nearest the enemy front; when
-- its landing (DefendSide) has more enemy heroes than ours within AIM_RADIUS (as PickAim counts, the bot not counted;
-- a single enemy hero is taken on, why=one), the next one in is tried, and so on. When every landing is covered the innermost tried one is taken (why=deepest):
-- the lone-into hold (TpHoldRules.Lone) still counts it before the TP goes.
-- towers: { tier =, x =, y = } of the lane's living towers (any order; tier 4 = a base tower when the lane has none;
-- label = "rax" / back = for a barracks from TpHoldRules.BaseTargets).
-- enemyFront: { x =, y = } or nil (nil: the outermost tower). enemies: as DefendSide. count(x, y, radius) ->
-- enemies, allies. Returns pick { tier, x, y, landX, landY, side, near (enemies counted for the side), enemies,
-- allies, why = "clear" | "covered" | "deepest", label ("t1".."t4" | "rax"), towerFront, landFront (tower and
-- landing distance to the enemy front, -1 without one) } or nil (no tower), and a "t1:2/0,t2:0/0" summary.
function TpHoldRules.DefendAim(towers, fountain, enemyFront, enemies, count)
	local list = {}
	for _, tower in ipairs(towers or {}) do
		list[#list + 1] = tower
	end
	if #list == 0 then
		return nil, ""
	end
	table.sort(list, function(a, b)
		return a.tier < b.tier
	end)
	local function FrontDist(x, y)
		if enemyFront == nil then
			return -1
		end
		local dx, dy = x - enemyFront.x, y - enemyFront.y
		return math.sqrt(dx * dx + dy * dy)
	end
	local start = 1
	if enemyFront ~= nil then
		local best = math.huge
		for i, tower in ipairs(list) do
			-- A fallback entry (a T4 behind a standing barracks, BaseTargets) is only tried inward, never the start.
			local d = tower.fallback and math.huge or FrontDist(tower.x, tower.y)
			if d < best then
				start, best = i, d
			end
		end
	end
	local tried, pick = {}, nil
	for i = start, #list do
		local tower = list[i]
		local landX, landY, side, near = TpHoldRules.DefendSide(tower, fountain, enemies)
		local aimRadius = tower.label == "rax" and TpHoldRules.RAX_AIM_RADIUS or TpHoldRules.AIM_RADIUS
		local enemiesThere, alliesThere = count(landX, landY, aimRadius)
		enemiesThere, alliesThere = enemiesThere or 0, alliesThere or 0
		local label = tower.label or ("t" .. tower.tier)
		tried[#tried + 1] = string.format("%s:%d/%d", label, enemiesThere, alliesThere)
		pick = {
			tier = tower.tier,
			label = label,
			x = tower.x,
			y = tower.y,
			landX = landX,
			landY = landY,
			side = side,
			near = near,
			enemies = enemiesThere,
			allies = alliesThere,
			towerFront = FrontDist(tower.x, tower.y),
			landFront = FrontDist(landX, landY),
		}
		-- One enemy hero at the landing is no reason to give up the tower: the bot and the tower against him.
		if enemiesThere <= alliesThere or enemiesThere == 1 then
			pick.why = enemiesThere == 0 and "clear" or (enemiesThere <= alliesThere and "covered" or "one")
			return pick, table.concat(tried, ",")
		end
	end
	pick.why = "deepest"
	return pick, table.concat(tried, ",")
end

-- What a defend TP lands behind once the lane has no T1-T3 left (#328, game 132 fix). Game 132: SD at t=2949 (mid)
-- and Techies / Muerta at t=3319, 4071, 4114 (bottom) all TP'd behind a T4 ("tp-aim ... tower=t4") while that lane's
-- barracks still stood (mid range barracks until t=3297, bottom barracks until t=4131): the enemy hit the barracks
-- and our heroes landed next to the Ancient. While a barracks of the lane stands it is the defended building: the
-- landing is behind it, the T4s only its covered fallback (DefendAim tries inward). The T4s alone once the lane's
-- barracks are gone (base=rax-gone), or when the threat is already at the T4s or the Ancient (base=threat-at-t4: the
-- enemy front, or BASE_THREAT_HEROES enemy heroes within DEFEND_SIDE_RADIUS of a T4 / the Ancient, nearer it than to
-- every standing barracks).
-- The barracks landing: behind the barracks nearest our fountain (the deeper one), toward the fountain or away from
-- the enemy heroes (DefendSide), at most half the barracks' distance to the nearest T4 or the Ancient minus 50
-- (between RAX_BACK_MIN and AIM_BACK): any landing that close to the barracks is nearer it than a T4 or the Ancient,
-- whichever side it is on (in game 132 a point 700 behind the mid T3 was already about as near a T4 as the T3).
-- Item data (items.txt, item_tpscroll):
-- DOTA_UNIT_TARGET_BUILDING with maximum_distance 800, so the landing stays within 800 of the barracks. Which
-- building the engine picks for a clicked point is unverified (the [SHy-TP] tp-land line shows where the bot stood).
-- rax: { { x =, y = }, ... } the lane's standing barracks; t4s: the standing T4s; ancient: { x =, y = } or nil;
-- enemyFront, enemies: as DefendAim. Returns the list for DefendAim (a barracks: tier 3, label "rax", back =; a T4:
-- tier 4, label "t4") and base = "rax-up" | "rax-gone" | "threat-at-t4".
TpHoldRules.RAX_BACK_MIN = 200
TpHoldRules.BASE_THREAT_HEROES = 2
function TpHoldRules.BaseTargets(rax, t4s, fountain, ancient, enemyFront, enemies)
	local t4List = {}
	for _, tower in ipairs(t4s or {}) do
		t4List[#t4List + 1] = { tier = 4, label = "t4", x = tower.x, y = tower.y }
	end
	if rax == nil or #rax == 0 then
		return t4List, "rax-gone"
	end
	local function DistSq(ax, ay, b)
		return (ax - b.x) * (ax - b.x) + (ay - b.y) * (ay - b.y)
	end
	local inner = {}
	for _, tower in ipairs(t4s or {}) do
		inner[#inner + 1] = tower
	end
	if ancient ~= nil then
		inner[#inner + 1] = ancient
	end
	-- The inner building (a T4 or the Ancient) nearer to (x, y) than every barracks in raxList, or nil.
	local function NearerInner(x, y, raxList)
		local raxBest = math.huge
		for _, building in ipairs(raxList) do
			raxBest = math.min(raxBest, DistSq(x, y, building))
		end
		for _, building in ipairs(inner) do
			if DistSq(x, y, building) < raxBest then
				return building
			end
		end
		return nil
	end
	if #t4List > 0 then
		if enemyFront ~= nil and NearerInner(enemyFront.x, enemyFront.y, rax) ~= nil then
			return t4List, "threat-at-t4"
		end
		local radiusSq = TpHoldRules.DEFEND_SIDE_RADIUS * TpHoldRules.DEFEND_SIDE_RADIUS
		local atBase = 0
		for _, enemy in ipairs(enemies or {}) do
			local building = NearerInner(enemy.x, enemy.y, rax)
			if building ~= nil and DistSq(enemy.x, enemy.y, building) <= radiusSq then
				atBase = atBase + 1
			end
		end
		if atBase >= TpHoldRules.BASE_THREAT_HEROES then
			return t4List, "threat-at-t4"
		end
	end
	local anchor = nil
	for _, building in ipairs(rax) do
		if anchor == nil or DistSq(building.x, building.y, fountain) < DistSq(anchor.x, anchor.y, fountain) then
			anchor = building
		end
	end
	local innerDist = math.huge
	for _, building in ipairs(inner) do
		innerDist = math.min(innerDist, math.sqrt(DistSq(anchor.x, anchor.y, building)))
	end
	local back = math.max(TpHoldRules.RAX_BACK_MIN, math.min(TpHoldRules.AIM_BACK, innerDist / 2 - 50))
	local list = { { tier = 3, label = "rax", x = anchor.x, y = anchor.y, back = back } }
	for _, tower in ipairs(t4List) do
		tower.fallback = true
		list[#list + 1] = tower
	end
	return list, "rax-up"
end

-- Channel time (7.42 items.txt in pak01_dir.vpk, as concoction_rules.lua cites): item_tpscroll AbilityChannelTime 3.0.
TpHoldRules.TP_CHANNEL = 3.0
-- A retreat TP needs this much life left past its channel (a choice).
TpHoldRules.DIES_MARGIN = 0.5
-- The retreat TPs to the fountain (ability_item_usage_generic.lua's TP rule): 撤退:2/3 with enemy heroes near, and
-- 撤退:1 with none seen in the last 2s (the low-HP TP under 19%, and the full-stash TP that shares the reason).
-- 撤退:1 was not checked until games 114-115 (#317): game 115 t=2301 Pudge's `撤退:1 hp=0.13 foes=0` went out with
-- Roshan on him and he died in the channel at t=2302.
TpHoldRules.RETREAT_REASONS = { ["撤退:1"] = true, ["撤退:2"] = true, ["撤退:3"] = true }
-- English names of those reasons for log lines (#317: tp-after-skip prints why= next to reason=), from the TP rule's
-- conditions: 撤退:1 no enemy hero near (HP under 19%, or a full inventory with a stash to fetch), 撤退:2 hit by an
-- enemy hero in the last 6s with few enemies near (the juke TP), 撤退:3 level 9+ low on HP or HP + mana with at most
-- one enemy near.
TpHoldRules.RETREAT_REASON_WHY = { ["撤退:1"] = "no-enemy", ["撤退:2"] = "juke", ["撤退:3"] = "low" }
function TpHoldRules.ReasonWhy(reason)
	return TpHoldRules.RETREAT_REASON_WHY[tostring(reason)] or "-"
end
-- The name a chaser seen only in the fog gets on the log lines (#317, games 319-320: `near=pid0` when the bot had not
-- seen him in sight this game): the cached name, else the player's picked hero (GetSelectedHeroName, prefix cut),
-- else pid<N>.
function TpHoldRules.ChaserName(cached, selected, pid)
	if cached ~= nil and cached ~= "" then
		return cached
	end
	if type(selected) == "string" and selected ~= "" then
		return (string.gsub(selected, "npc_dota_hero_", ""))
	end
	return "pid" .. tostring(pid)
end

-- The fountain TP with no enemy hero near (撤退:1) is not channelled under a non-hero attacker (#317, games 114-115):
-- Roshan within ROSHAN_NEAR of the bot while he attacks the bot or the bot is losing HP, or an enemy tower that hit the
-- bot lately. game 115 t=2300-2302: Pudge stepped out of Roshan at hp=500 with roshDmg3s=588, TP'd at t=2301 and died
-- in the channel at t=2302; the enemy-hero counts read 0. 600 is a choice: Roshan's melee reach and a step.
TpHoldRules.ROSHAN_NEAR = 600
-- reason: the TP's cast reason; roshanDist: distance to Roshan (nil: not seen); roshanOnBot: his attack target is the
-- bot; losing: the bot's HP loss rate is above 0; towerHit: an enemy tower hit the bot lately. Returns "roshan",
-- "tower" or nil (the TP goes).
function TpHoldRules.FountainTpHit(reason, roshanDist, roshanOnBot, losing, towerHit)
	if reason ~= "撤退:1" then
		return nil
	end
	if towerHit then
		return "tower"
	end
	if roshanDist ~= nil and roshanDist <= TpHoldRules.ROSHAN_NEAR and (roshanOnBot or losing) then
		return "roshan"
	end
	return nil
end

-- A retreat TP the bot does not live through (#328, game 102): at 6:06 Spirit Breaker's 撤退:2 TP went out at hp 0.39
-- after he lost 0.40 of his HP in the 3s before (0.79 at t=363, dead at t=368, 2s into the 3s channel); at 13:16
-- Sniper's at hp 0.14, dead 2s later. hp: health now; lossRate: HP per second lost (nil: not measured, the TP goes);
-- channel: the TP's channel in seconds. Returns whether the bot dies first, and the time to die (math.huge when it is
-- not losing HP).
function TpHoldRules.RetreatTpDies(hp, lossRate, channel)
	if hp == nil or lossRate == nil or lossRate <= 0 then
		return false, math.huge
	end
	local ttd = hp / lossRate
	return ttd < (channel or TpHoldRules.TP_CHANNEL) + TpHoldRules.DIES_MARGIN, ttd
end

-- A retreat TP into a burst (#328, game 103 fix): at 5:36 Huskar's 撤退:2 TP went out at hp 0.27 with Sniper and Dark
-- Willow hitting him, and he died at 5:39 inside the channel. The measured loss rate (RetreatTpDies) read too low:
-- his regen hid it (Berserker's Blood: health regen up to 25-70% of Strength as HP drops, datafeed hero 59). With 2+
-- enemy heroes hitting and HP under BURST_HP, the TP also needs the bot to outlive the channel against what those
-- heroes deal in it: burst = their GetEstimatedDamageToTarget over window seconds (the channel plus the margin),
-- minus the bot's own regen.
-- hpShare: HP share now; hp: HP now; hitting: enemy heroes that hit the bot lately; burst: their estimated damage over
-- window seconds; regen: the bot's HP regen per second. Returns whether the bot dies first, and the time to die
-- (math.huge when the rule does not apply or the burst does not beat the regen).
-- Game 104 fix (#328 item 14): at 9:51 Huskar's 撤退:2 TP went out at hp 0.35 with Sniper and Dark Willow on him, and
-- he died at 9:55: the 0.3 line kept the burst read off. The time to die decides now; BURST_HP only keeps a healthy
-- bot's TP out of the read (0.6, the hard-retreat's healthy line, a choice).
TpHoldRules.BURST_HP = 0.6
-- Game 184 fix: one hero is enough. 6:08 Sniper (mid, one enemy Sniper on him): `tp-skip why=dies ttd=3.1 hp=0.33
-- rate=85`, then at 6:09 the 0.5-1.5s loss rate read 0 between two of the enemy Sniper's hits and `tpscroll
-- why=撤退:2 hp=0.34` went out; he died at 6:11 in the channel. The burst read (the hitter's estimated damage over the
-- channel) does not fall to 0 between hits, so it now counts a single hero hitting too.
TpHoldRules.BURST_HITTERS = 1
function TpHoldRules.RetreatTpBurstDies(hpShare, hp, hitting, burst, window, regen)
	if (hitting or 0) < TpHoldRules.BURST_HITTERS or (hpShare or 1) >= TpHoldRules.BURST_HP or hp == nil then
		return false, math.huge
	end
	if window == nil or window <= 0 then
		return false, math.huge
	end
	local rate = (burst or 0) / window - (regen or 0)
	if rate <= 0 then
		return false, math.huge
	end
	local ttd = hp / rate
	return ttd < TpHoldRules.TP_CHANNEL + TpHoldRules.DIES_MARGIN, ttd
end

-- A defend TP behind a T3 or a T4 counts enemy heroes (seen in the last LAST_SEEN_AGE seconds) and ours (there or
-- teleporting there) this far from the landing (#328, game 103 fix): at 34:49 Spirit Breaker and Huskar TP'd behind the
-- top T4 reading 0 enemy heroes within 1800 while the five Radiant heroes stood about 2400 away; they reached the
-- landing 4s later. 3000 is a choice: a few seconds' walk, inside the base.
TpHoldRules.BASE_COUNT_RADIUS = 3000

-- A defend TP is held below this HP share while 3+ enemy heroes are counted at the defended tower and ours are fewer,
-- the bot included (#328, game 102 t=1189: Huskar at hp 0.59 TP'd to the bottom T3 with 3 enemy heroes there and none
-- of ours, dead at t=1196). The 0.75 line is a choice from the game 102 team review.
-- The bot counts since game 252 (t=935-944, bottom T2, 4 of ours against 5): Primal Beast at 0.70 was held with his
-- scroll ready, walked 20 s to the same tower and made it five against five there when it was nearly down. Of 24 such
-- holds in 18 earlier games 21 ended with the bot at the tower within 45 s anyway, so the hold only made it late.
TpHoldRules.DEFEND_LOW_HP = 0.75
-- hp: the bot's HP share; enemies, allies: Usage.TpHoldCount at the tower (allies not counting the bot).
function TpHoldRules.DefendLowHp(hp, enemies, allies)
	return (hp or 1) < TpHoldRules.DEFEND_LOW_HP and (enemies or 0) >= 3 and (allies or 0) + 1 < (enemies or 0)
end

-- A group-up (defend.lua SiegeGroupUp) lets a TP to its point go without the lone-into count only once this many of
-- our heroes stand within GROUP_UP_RADIUS of the point (the bot not counted; defend.lua counts within 1600 too).
TpHoldRules.GROUP_UP_ALLIES = 2
TpHoldRules.GROUP_UP_RADIUS = 1600

-- A team-fight TP (支援团战) counts the fight first (#328, game 105 fix): at 29:33 Spirit Breaker TP'd about 11200 to the
-- top fight with 2 of ours there against 5 Radiant heroes; Templar Assassin and Huskar died during his channel and he
-- landed into the five (dead at 29:41). Counted within FIGHT_RADIUS of the fight: our living heroes there or teleporting
-- there (the bot not counted), and enemy heroes seen there in the last LAST_SEEN_AGE seconds. 1600 is a choice: the
-- radius the bots count a fight in (Fu.GetTeamFightLocation reads 1400-1500 around an ally).
TpHoldRules.FIGHT_RADIUS = 1600
-- An ally teleporting to a landing this far from the fight counts as there (a scroll lands up to 1800 from the fight).
TpHoldRules.FIGHT_TP_RADIUS = 2500
-- No team-fight TP while fewer of ours are at the fight than enemy heroes there.
function TpHoldRules.FightTpSkip(allies, enemies)
	return (allies or 0) < (enemies or 0)
end
-- During the channel the team-fight TP is cancelled once the fight is lost: none of ours left there while an enemy
-- hero is, or the enemy heroes there are 2 or more above ours. A fight that only got even keeps the TP (a margin of one
-- over the skip above, so a count that moves by one does not cancel a TP the skip let go).
function TpHoldRules.FightTpCancel(allies, enemies)
	allies, enemies = allies or 0, enemies or 0
	return allies == 0 and enemies >= 1 or enemies >= allies + 2
end
-- The channel watcher looks for the bot's TP to the fight this long after the TP rule chose it: the cast follows within
-- a frame or two, then the channel (TP_CHANNEL).
TpHoldRules.FIGHT_TP_WATCH = TpHoldRules.TP_CHANNEL + 2

-- A retreat TP skipped because the bot dies in the channel (why=dies or burst) stays skipped this long (game 184 fix,
-- 6:08-6:11 above: the skip let go one second later when the loss rate dipped between two hits). untilAt: the time
-- the hold ends (nil: none). Returns whether the hold still runs.
TpHoldRules.DIES_HOLD = 3
function TpHoldRules.DiesHeld(now, untilAt)
	return untilAt ~= nil and now ~= nil and now < untilAt
end
-- Which skips start that hold: dies, burst and (#591, headless game 308 t=2164) roshan. Techies, 194 from Roshan,
-- got `tp-skip why=roshan ... rate=85 roshanOnBot=false`; within the same second the loss rate read 0 between two
-- hits, FountainTpHit let the TP go (`tpscroll why=撤退:1`) and he died in the channel at t=2166.
TpHoldRules.SKIP_HOLDS = { dies = true, burst = true, roshan = true }
function TpHoldRules.SkipHolds(why)
	return TpHoldRules.SKIP_HOLDS[why] == true
end

-- A laning-stage retreat TP from a single enemy hero walks to our tower instead (game 184 fix): before 10:00 six
-- retreat TPs to the fountain (game 183: three), each 60-90s out of the lane; Sniper's at 3:07 (`tpscroll why=撤退:2
-- hp=0.34 foes=1`) left mid with 0 last hits from 3:00 to 5:00. One hero, enough HP to walk and our tower near: the
-- tower covers the walk and the bot stays in the lane. s: time (DotaTime), enemies (enemy heroes near the bot),
-- hp (HP share), towerDist (to our nearest standing tower; nil: none). Returns true when the bot walks.
TpHoldRules.WALK_TOWER_UNTIL = 600
TpHoldRules.WALK_TOWER_HP = 0.25
TpHoldRules.WALK_TOWER_DIST = 2500
function TpHoldRules.WalkTower(s)
	if (s.time or 0) >= TpHoldRules.WALK_TOWER_UNTIL or s.enemies ~= 1 then
		return false
	end
	if (s.hp or 0) < TpHoldRules.WALK_TOWER_HP then
		return false
	end
	return s.towerDist ~= nil and s.towerDist <= TpHoldRules.WALK_TOWER_DIST
end

-- Can a chaser reach the bot during a retreat TP's channel (game 185 fix)? 6:13 Crystal Maiden, chased by Mars and Lion,
-- started `tpscroll why=撤退:2` at 3% HP; nothing had hit her during the chase (`creep-low tp-keep hp=0.03 ttd=-1.0`),
-- so no damage-based skip could fire. Mars was 600-900 away at the start (5576,-4316 at t=366, 4342,-4408 at t=374.4;
-- she channelled at about 4008,-4439), caught her about 1.5 s in, and she died in the channel. Maintainer: "can she
-- decide whether safe to TP".
-- The channel: she stands still, so a chaser closes at his full speed and her own speed does not count there:
--   reach = max(0, dist - (his attack range + REACH_PAD) - spellRange) / his speed + held
-- (held: seconds he still cannot move, a root or stun of ours on him). A chaser is a threat when reach < the channel
-- left + REACH_MARGIN and what he lands would kill her (her HP share under REACH_LOW_HP, or her HP no more than one of
-- his attacks).
-- The walk away instead uses both speeds: the gap closes at (his speed - hers). Then:
--   * she is as fast or faster: walking keeps the gap (walk=keep), plan=walk; she TPs once out of reach.
--   * he is faster: caught after catch = max(0, dist - his reach) / (his speed - hers) + held. If she gets to our tower or
--     an ally first (safeIn < catch): plan=walk.
--   * a ready root or stun of hers that he is in cast range of (disable: name, duration, range, castPoint) makes the
--     channel safe (reach + duration - castPoint >= channel + margin): plan=disable-tp, cast it, then TP.
--   * nothing helps: plan=walk-caught, she keeps walking and keeps the scroll. Maintainer (2026-12-17): "nothing helps,
--     keep walking anyway. she can tp back to lane when respawn. your version will most likely waste a TP".
-- s: chan (channel seconds left), hpShare, hp, mySpeed, safeIn (seconds to our tower or allies; nil: none), disable (nil:
-- none ready), chasers: list of { name, dist, speed, range, hit (one attack's damage), held, unseen (seconds since seen;
-- 0 visible), spellRange (0: unknown), canDisable (in sight, and her disable can target him) }. Returns nil (the TP is safe) or { plan, chaser, reach, catch, walk }.
TpHoldRules.REACH_PAD = 100
TpHoldRules.REACH_MARGIN = 0.3
TpHoldRules.REACH_LOW_HP = 0.25
-- A fogged chaser counts up to REACH_UNSEEN seconds after he was seen, and not once he is REACH_LOST seconds out of sight
-- and farther than three seconds of his speed (the maintainer's rule from the same note). Choices.
TpHoldRules.REACH_UNSEEN = 3
TpHoldRules.REACH_LOST = 2
-- A fogged chaser's speed and range when none was read while he was in sight. Choices.
TpHoldRules.REACH_DEFAULT_SPEED = 300
TpHoldRules.REACH_DEFAULT_RANGE = 150
function TpHoldRules.ReachTime(c)
	local speed = math.max(c.speed or TpHoldRules.REACH_DEFAULT_SPEED, 1)
	local gap = (c.dist or 0)
		- (c.range or TpHoldRules.REACH_DEFAULT_RANGE)
		- TpHoldRules.REACH_PAD
		- (c.spellRange or 0)
	return math.max(0, gap) / speed + (c.held or 0)
end
function TpHoldRules.ReachCounts(c)
	local unseen = c.unseen or 0
	if unseen > TpHoldRules.REACH_UNSEEN then
		return false
	end
	local speed = c.speed or TpHoldRules.REACH_DEFAULT_SPEED
	return not (unseen >= TpHoldRules.REACH_LOST and (c.dist or 0) > speed * 3)
end
function TpHoldRules.ReachPlan(s)
	local chan = (s.chan or TpHoldRules.TP_CHANNEL) + TpHoldRules.REACH_MARGIN
	local worst, worstReach = nil, nil
	for _, c in ipairs(s.chasers or {}) do
		if TpHoldRules.ReachCounts(c) then
			local lethal = (s.hpShare or 1) < TpHoldRules.REACH_LOW_HP or (s.hp ~= nil and s.hp <= (c.hit or 0))
			local reach = TpHoldRules.ReachTime(c)
			if lethal and reach < chan and (worstReach == nil or reach < worstReach) then
				worst, worstReach = c, reach
			end
		end
	end
	if worst == nil then
		return nil
	end
	local his = worst.speed or TpHoldRules.REACH_DEFAULT_SPEED
	local mine = s.mySpeed or 0
	local result = { chaser = worst, reach = worstReach }
	if mine >= his then
		result.plan, result.walk = "walk", "keep"
		return result
	end
	local gap = (worst.dist or 0) - (worst.range or TpHoldRules.REACH_DEFAULT_RANGE) - TpHoldRules.REACH_PAD
	result.catch = math.max(0, gap) / (his - mine) + (worst.held or 0)
	result.walk = string.format("caught:%.1f", result.catch)
	if s.safeIn ~= nil and s.safeIn < result.catch then
		result.plan = "walk"
		return result
	end
	local disable = s.disable
	if
		disable ~= nil
		and worst.canDisable
		and (worst.dist or math.huge) <= (disable.range or 0)
		and worstReach + (disable.duration or 0) - (disable.castPoint or 0) >= chan
	then
		result.plan = "disable-tp"
		return result
	end
	result.plan = "walk-caught"
	return result
end

-- Own roots and stuns the reach plan may cast before a retreat TP, with the special value that holds their duration
-- and the modifier they put on the target (its time left is the chaser's held). crystal_maiden_frostbite: Valve
-- datafeed herodata hero_id=5 (2026-12-17): duration 1.5/2/2.5/3, AbilityCastRange 600, AbilityCastPoint 0.3; the
-- duration is read in game with GetSpecialValueFloat("duration"). Other heroes' disables are not listed yet.
TpHoldRules.REACH_DISABLES = {
	crystal_maiden_frostbite = { key = "duration", modifier = "modifier_crystal_maiden_frostbite" },
}

-- #317 diagnostic: why ReachPlan let a retreat TP go a think after a reach skip (game 300 t=1496-1500: Sniper's skip
-- read Bloodseeker at dist=1326 unseen=2.1, the TP went out a second later and Bloodseeker killed him in the channel).
-- s: ReachPlan's input. Names the chaser that reaches the bot first (counted or not) and the rule that let him out:
-- "fog" (unseen past REACH_UNSEEN), "lost" (REACH_LOST out of sight and far), "not-lethal" (the bot's HP outlives his
-- hit), "slow" (he does not reach within the channel), "reach" (he would hold the TP). Returns
-- "n=<chasers> near=<name>:<dist>:<unseen>:<reach>:<why>", or "n=0" with no chaser.
function TpHoldRules.ReachSummary(s)
	if s == nil then
		return "n=-"
	end
	local chasers = s.chasers or {}
	local near, nearReach = nil, nil
	for _, c in ipairs(chasers) do
		local reach = TpHoldRules.ReachTime(c)
		if nearReach == nil or reach < nearReach then
			near, nearReach = c, reach
		end
	end
	if near == nil then
		return "n=0"
	end
	local why = "reach"
	local unseen = near.unseen or 0
	if unseen > TpHoldRules.REACH_UNSEEN then
		why = "fog"
	elseif not TpHoldRules.ReachCounts(near) then
		why = "lost"
	elseif not ((s.hpShare or 1) < TpHoldRules.REACH_LOW_HP or (s.hp ~= nil and s.hp <= (near.hit or 0))) then
		why = "not-lethal"
	elseif nearReach >= (s.chan or TpHoldRules.TP_CHANNEL) + TpHoldRules.REACH_MARGIN then
		why = "slow"
	end
	return string.format(
		"n=%d near=%s:%.0f:%.1f:%.1f:%s",
		#chasers,
		tostring(near.name),
		near.dist or -1,
		unseen,
		nearReach,
		why
	)
end

return TpHoldRules
