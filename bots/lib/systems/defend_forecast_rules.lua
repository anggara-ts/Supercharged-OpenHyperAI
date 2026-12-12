-- Shared bot system: pure rules for the defend forecast (#388). No bot API calls, so they can be tested with game
-- numbers; the game side is bots/lib/systems/defend_forecast.lua.
--
-- Maintainer (live game 122, 2026-12-07): "can bots check last pushed lane and prepare to defend before the enemy start
-- hitting the tower? this may be considered as split push/defend", then "go for #388" with the trade rule as proposed:
-- keep our push when it takes its tower before the enemy takes ours (a base-race trade), otherwise pre-defend; split:
-- the 1-2 bots nearest the threatened lane pre-defend while the rest keep pushing, and against 3+ heroes those 1-2 only
-- hold and poke. The defender value (wave clear / disable) is a tie-break on arrival time.
--
-- Every number below is a choice (map scale or a guess at a mid-game hero), not game data, unless it says otherwise.
local DefendForecastRules = {}

-- A forecast: MIN_GROUP enemy heroes last seen (within SEEN_AGE seconds) within NEAR_RADIUS of our next standing
-- outer tower, or of the spot of the tower before it in that lane; "tower-fell" when that tower fell within
-- FELL_RECENT seconds. Or the enemy creep front past the middle of the lane (nearer our tower than theirs) with
-- FRONT_HEROES heroes within FRONT_RADIUS of it ("wave").
DefendForecastRules.SEEN_AGE = 10
DefendForecastRules.NEAR_RADIUS = 2500
DefendForecastRules.MIN_GROUP = 3
DefendForecastRules.FELL_RECENT = 60
DefendForecastRules.FRONT_HEROES = 2
DefendForecastRules.FRONT_RADIUS = 1600
-- A forecast is kept this long after it last held (vision on a pushing group flickers).
DefendForecastRules.HOLD = 8

-- Why a lane's next tower is the next target, or nil.
--   s.enemies      enemy heroes seen near the tower or the fallen one before it
--   s.fellAgo      seconds since the tower before it fell (nil: unknown, or this is a T1)
--   s.frontPast    the enemy creep front is nearer our tower than theirs
--   s.frontHeroes  enemy heroes seen near that front
function DefendForecastRules.LaneWhy(s)
	if (s.enemies or 0) >= DefendForecastRules.MIN_GROUP then
		if s.fellAgo ~= nil and s.fellAgo <= DefendForecastRules.FELL_RECENT then
			return "tower-fell"
		end
		return "group-near"
	end
	if s.frontPast and (s.frontHeroes or 0) >= DefendForecastRules.FRONT_HEROES then
		return "wave"
	end
	return nil
end

-- The lane to forecast: the one with the most heroes (a fallen tower and a deeper tier break ties). lanes: list of
-- { lane, why, enemies, tier }. previous: the last forecast { lane, why, enemies, tier, lastAt } (nil: none), kept for
-- HOLD seconds when no lane holds now. Returns the forecast (a copy with lastAt / held set) or nil.
function DefendForecastRules.PickLane(lanes, previous, now)
	local best, bestScore = nil, 0
	for _, entry in ipairs(lanes or {}) do
		if entry.why ~= nil then
			local score = (entry.enemies or 0) * 10 + (entry.why == "tower-fell" and 5 or 0) + (entry.tier or 1)
			if score > bestScore then
				best, bestScore = entry, score
			end
		end
	end
	if best ~= nil then
		return {
			lane = best.lane,
			why = best.why,
			enemies = best.enemies or 0,
			tier = best.tier,
			seenAge = best.seenAge,
			lastAt = now,
			since = (previous ~= nil and previous.lane == best.lane) and previous.since or now,
		}
	end
	if previous ~= nil and now - (previous.lastAt or -math.huge) <= DefendForecastRules.HOLD then
		local kept = {}
		for k, v in pairs(previous) do
			kept[k] = v
		end
		kept.held = true
		return kept
	end
	return nil
end

-- Time for a group to take a building: walk there, then its HP at HERO_TOWER_DPS per hero (creeps and armour left out;
-- both sides use the same rate, so the trade compares HP per hero and the walk). math.huge with no heroes.
DefendForecastRules.HERO_TOWER_DPS = 60
DefendForecastRules.HERO_SPEED = 300
function DefendForecastRules.TakeTime(hp, heroes, walkDist, speed)
	if hp == nil or (heroes or 0) <= 0 then
		return math.huge
	end
	local walk = math.max(0, walkDist or 0) / math.max(100, speed or DefendForecastRules.HERO_SPEED)
	return walk + math.max(0, hp) / (heroes * DefendForecastRules.HERO_TOWER_DPS)
end

-- The trade: "keep-push" when our push takes its building before the enemy takes ours (by TRADE_MARGIN seconds when we
-- were not trading yet; once trading, while it is still faster at all), else "pre-defend". No push: "pre-defend".
-- No latch: when our push target falls (ourTake nil) the next read is "pre-defend".
DefendForecastRules.TRADE_MARGIN = 2
function DefendForecastRules.Trade(ourTake, theirTake, last)
	if ourTake == nil or ourTake == math.huge or theirTake == nil then
		return "pre-defend"
	end
	local margin = last == "keep-push" and 0 or DefendForecastRules.TRADE_MARGIN
	if ourTake + margin < theirTake then
		return "keep-push"
	end
	return "pre-defend"
end

-- Can this bot be sent? s: alive, hp (ratio), level, channeling, laning (its own laning-phase flag), busy (its mode is
-- retreat, Roshan, a fight, a save, or another lane's defence), enemyNear (enemy heroes close to it), finishing (it
-- pushes a building that is about to fall).
DefendForecastRules.MIN_HP = 0.4
DefendForecastRules.MIN_LEVEL = 6
function DefendForecastRules.Free(s)
	if not s.alive or s.channeling or s.laning or s.busy or s.finishing then
		return false
	end
	if (s.hp or 0) < DefendForecastRules.MIN_HP or (s.level or 0) < DefendForecastRules.MIN_LEVEL then
		return false
	end
	return (s.enemyNear or 0) == 0
end

-- The defender value tie-break. free: candidates { id, eta, value = { clear = bool, disable = bool } } (eta in seconds;
-- for a rim, eta may be a table keyed by the rim's lane: etaKey). nearestIndex: the nearest one's index. want: "clear"
-- or "disable". A candidate with that value goes instead of the nearest when it arrives within VALUE_ETA_WINDOW seconds
-- of it. Without eta / value fields the nearest is kept (the old rule). Returns the index and "nearest" | want.
DefendForecastRules.VALUE_ETA_WINDOW = 6
local function EtaOf(b, etaKey)
	if type(b.eta) == "table" then
		return b.eta[etaKey]
	end
	return b.eta
end
local function HasValue(b, want)
	return b.value ~= nil and want ~= nil and b.value[want] == true
end
function DefendForecastRules.ValuePick(free, nearestIndex, want, etaKey)
	local nearest = free[nearestIndex]
	if nearest == nil then
		return nearestIndex, "nearest"
	end
	if HasValue(nearest, want) then
		return nearestIndex, want
	end
	local nearestEta = EtaOf(nearest, etaKey)
	if nearestEta == nil then
		return nearestIndex, "nearest"
	end
	local bestIndex, bestEta = nil, math.huge
	for i, b in ipairs(free) do
		local eta = EtaOf(b, etaKey)
		if
			i ~= nearestIndex
			and HasValue(b, want)
			and eta ~= nil
			and eta <= nearestEta + DefendForecastRules.VALUE_ETA_WINDOW
			and eta < bestEta
		then
			bestIndex, bestEta = i, eta
		end
	end
	if bestIndex ~= nil then
		return bestIndex, want
	end
	return nearestIndex, "nearest"
end

-- Pick n defenders from cands ({ id, eta, value }), nearest first, with the value tie-break. Returns a list of
-- { id, eta, pick }.
function DefendForecastRules.PickDefenders(cands, n, want)
	local remaining = {}
	for _, b in ipairs(cands or {}) do
		remaining[#remaining + 1] = b
	end
	local picked = {}
	while #picked < (n or 0) and #remaining > 0 do
		local nearestIndex, nearestEta = 1, math.huge
		for i, b in ipairs(remaining) do
			if (b.eta or math.huge) < nearestEta then
				nearestIndex, nearestEta = i, b.eta or math.huge
			end
		end
		local index, pick = DefendForecastRules.ValuePick(remaining, nearestIndex, want)
		local b = table.remove(remaining, index)
		picked[#picked + 1] = { id = b.id, eta = b.eta, pick = pick }
	end
	return picked
end

-- Who does what for a forecast. s:
--   enemies    enemy heroes in the forecast
--   decision   Trade(): "keep-push" or "pre-defend"
--   bots       { id, eta, free, pusher, value }
--   previous   { [id] = act } from the last plan on the same lane (a picked bot stays picked while it is free)
-- Returns { [id] = { act, pick, eta, holdOnly } } for every bot:
--   "pre-defend"  goes to the tower (trade lost, or no push): up to enemies + 1 bots, nearest by ETA
--   "split"       we trade: our pushers keep pushing and the SPLIT_MAX nearest other free bots go
--   "keep-push"   a pusher that stays on the push
--   "keep-farm"   a free bot not needed, or a bot that is busy
-- holdOnly: SPLIT_MAX or fewer go against HOLD_ONLY_ENEMIES or more heroes: they hold behind the tower and poke, no fight.
DefendForecastRules.SPLIT_MAX = 2
DefendForecastRules.HOLD_ONLY_ENEMIES = 3
local function IsSent(act)
	return act == "pre-defend" or act == "split"
end
function DefendForecastRules.Plan(s)
	local enemies = s.enemies or 0
	local trading = s.decision == "keep-push"
	local need = trading and DefendForecastRules.SPLIT_MAX or math.min(5, enemies + 1)
	local sentAct = trading and "split" or "pre-defend"
	local previous = s.previous or {}
	local acts, cands, kept = {}, {}, {}
	for _, b in ipairs(s.bots or {}) do
		local eligible = b.free and not (trading and b.pusher)
		if eligible and IsSent(previous[b.id]) and #kept < need then
			kept[#kept + 1] = { id = b.id, eta = b.eta, pick = "kept" }
		elseif eligible then
			cands[#cands + 1] = b
		end
	end
	local picked = DefendForecastRules.PickDefenders(cands, need - #kept, "disable")
	for _, p in ipairs(picked) do
		kept[#kept + 1] = p
	end
	local holdOnly = #kept <= DefendForecastRules.SPLIT_MAX and enemies >= DefendForecastRules.HOLD_ONLY_ENEMIES
	for _, p in ipairs(kept) do
		acts[p.id] = { act = sentAct, pick = p.pick, eta = p.eta, holdOnly = holdOnly }
	end
	for _, b in ipairs(s.bots or {}) do
		if acts[b.id] == nil then
			acts[b.id] = { act = b.pusher and "keep-push" or "keep-farm", eta = b.eta, holdOnly = false }
		end
	end
	return acts
end

-- A sent bot's desire for the forecast lane's defend mode: above farm (StrengthPush.FARM_CAP 0.7) and a normal push
-- (0.525-0.65), below the strength-push floor (0.78, which the forecast turns off for a sent bot) and the base rules.
DefendForecastRules.SENT_DESIRE = 0.75
-- A sent bot's push desire is capped here (a kill push at 0.9+ is left alone).
DefendForecastRules.PUSH_CAP = 0.3
DefendForecastRules.KILL_PUSH = 0.9
-- Defend reasons the forecast may lift (bots/lib/systems/defend.lua bot._defendWhy): the cuts that only say "nobody
-- is hitting the tower yet" or "someone else is closer", and the push-group cut (the trade decides that one). Never an
-- order, the level / laning cuts, Roshan, a tower that is low or out of reach, the outnumbered cuts or the base rules.
DefendForecastRules.LIFT = {
	lane = true,
	["no-threat"] = true,
	["no-heroes"] = true,
	far = true,
	["others-closer"] = true,
	["closer-lane"] = true,
	["push-group"] = true,
	["pre-defend"] = true,
}
function DefendForecastRules.SentDesire(act, desire, why)
	if act == nil or not IsSent(act.act) or not DefendForecastRules.LIFT[why or ""] then
		return desire, false
	end
	if (desire or 0) >= DefendForecastRules.SENT_DESIRE then
		return desire, false
	end
	return DefendForecastRules.SENT_DESIRE, true
end
function DefendForecastRules.PushCap(act, desire)
	if act == nil or not IsSent(act.act) or (desire or 0) >= DefendForecastRules.KILL_PUSH then
		return desire
	end
	return math.min(desire or 0, DefendForecastRules.PUSH_CAP)
end

-- Farm a camp during a forecast hold. Maintainer (live game on build 77ed2d5, 2026-12-13): "yes farm nearby camp is
-- better than idle waiting". That game, t=1973-2002: Dire's Templar Assassin, Huskar, Keeper and Bex stood ~20s at the
-- mid T2 (`forecast-hold why=wait wave=0 heroes=0`) until `forecast-end why=gone`. Map-scale choices, not game data:
-- the camp within FARM_RADIUS of the hold spot; the bot is back at the spot FARM_BACK_MARGIN seconds before the
-- forecast's theirTake; recalled when an enemy hero is seen within FARM_ENEMY_RADIUS of it or of the tower.
DefendForecastRules.FARM_RADIUS = 900
DefendForecastRules.FARM_MIN_HP = 0.5
DefendForecastRules.FARM_BACK_MARGIN = 2
DefendForecastRules.FARM_ENEMY_RADIUS = 1600
-- A bot starts a camp only from the hold spot (still walking there: it goes to the spot first).
DefendForecastRules.FARM_AT_HOLD = 400
-- With this many sent, one stays at the hold spot.
DefendForecastRules.FARM_STAY_FROM = 3
-- After a farm ends (not "cleared"), no new one for this long (seconds), so a theirTake near the limit does not flip it.
DefendForecastRules.FARM_RETRY = 5

-- Who stays at the hold spot when FARM_STAY_FROM or more are sent: among those already at the tower (within
-- FARM_STAY_NEAR of it: the hold spot is 350 behind it), the lowest farm priority (the highest position number; cores go
-- to the camp); on a tie the previous one, then the nearest to the tower. A bot still on its way is never the stayer, so
-- the ones already there do not all leave. sent: list of { id, position, towerDist }. Returns the id, or nil (1-2 sent:
-- both may farm; nobody there yet: nobody farms either, a camp starts only from the hold spot).
DefendForecastRules.FARM_STAY_NEAR = 800
function DefendForecastRules.FarmStayer(sent, previous)
	sent = sent or {}
	if #sent < DefendForecastRules.FARM_STAY_FROM then
		return nil
	end
	local best = nil
	for _, b in ipairs(sent) do
		local position, dist = b.position or 0, b.towerDist or math.huge
		if dist <= DefendForecastRules.FARM_STAY_NEAR then
			local bestPosition = best ~= nil and (best.position or 0) or nil
			if
				best == nil
				or position > bestPosition
				or position == bestPosition
					and best.id ~= previous
					and (b.id == previous or dist < (best.towerDist or math.huge))
			then
				best = b
			end
		end
	end
	return best ~= nil and best.id or nil
end

-- Whether a camp lies toward the last-seen enemy group: nearer to it than the hold spot is. Unknown: no.
function DefendForecastRules.CampTowardEnemy(campToEnemy, holdToEnemy)
	return campToEnemy ~= nil and holdToEnemy ~= nil and campToEnemy < holdToEnemy
end

-- Does a sent bot farm a camp now instead of standing at the hold spot? s:
--   farming     it farms now
--   wait        the hold is the pre-defend wait (no enemy hero or creep at the tower; the forecast holds)
--   enemyNear   enemy heroes seen within FARM_ENEMY_RADIUS of the bot or the tower
--   stayer      this bot is the one that stays (FarmStayer)
--   hp          its HP ratio
--   theirTake   the forecast's time for the enemy to take the tower (seconds; nil: unknown)
--   back        seconds to walk back to the hold spot from where it stands (checked while farming)
--   campBack    seconds from the camp to the hold spot (checked to start, so it does not turn back halfway out)
--   camp        the nearest camp: { dist (to the hold spot), ours, towardEnemy }, nil: none
--   cleared     the farmed camp has nothing left
--   atHold      it stands at the hold spot
--   sinceEnd    seconds since its last farm ended (nil: never, or that one was cleared)
-- Returns farm, why. A false why while farming is the forecast-farm-end reason: enemy | ended | stayer | hp | recall |
-- cleared.
function DefendForecastRules.Farm(s)
	if (s.enemyNear or 0) > 0 then
		return false, "enemy"
	end
	if not s.wait then
		return false, "ended"
	end
	if s.stayer then
		return false, "stayer"
	end
	if (s.hp or 0) < DefendForecastRules.FARM_MIN_HP then
		return false, "hp"
	end
	local back = s.farming and (s.back or 0) or (s.campBack or math.huge)
	if s.theirTake == nil or back + DefendForecastRules.FARM_BACK_MARGIN >= s.theirTake then
		return false, "recall"
	end
	if s.farming then
		if s.cleared then
			return false, "cleared"
		end
		return true, "farm"
	end
	if s.sinceEnd ~= nil and s.sinceEnd < DefendForecastRules.FARM_RETRY then
		return false, "retry"
	end
	if not s.atHold then
		return false, "walking"
	end
	local camp = s.camp
	if camp == nil then
		return false, "no-camp"
	end
	if (camp.dist or math.huge) > DefendForecastRules.FARM_RADIUS or not camp.ours or camp.towardEnemy then
		return false, "camp"
	end
	return true, "farm"
end

return DefendForecastRules
