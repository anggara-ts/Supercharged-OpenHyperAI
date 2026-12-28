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
-- { lane, why, enemies, tier, ids }. previous: the last forecast { lane, why, enemies, tier, lastAt, ids } (nil: none),
-- kept for HOLD seconds when no lane holds now, with only those of its heroes that still live (ids: the player IDs it
-- counted, isAlive: a function of a player ID). Under FRONT_HEROES of them it ends: nil, "dead" (game 251 t=3388: the
-- two heroes of a held forecast were dead, and it still called the Aegis holder home from a winning T4 push).
-- Returns the forecast (a copy with lastAt / held set) or nil.
function DefendForecastRules.PickLane(lanes, previous, now, isAlive)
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
			ids = best.ids,
			seenAge = best.seenAge,
			lastAt = now,
			since = (previous ~= nil and previous.lane == best.lane) and previous.since or now,
		}
	end
	if previous ~= nil and now - (previous.lastAt or -math.huge) <= DefendForecastRules.HOLD then
		local living = DefendForecastRules.Living(previous, isAlive)
		if living < DefendForecastRules.FRONT_HEROES then
			return nil, "dead"
		end
		local kept = {}
		for k, v in pairs(previous) do
			kept[k] = v
		end
		kept.held = true
		kept.enemies = living
		return kept
	end
	return nil
end
-- How many heroes of a forecast still live; its own count when it has no player IDs.
function DefendForecastRules.Living(forecast, isAlive)
	if forecast.ids == nil or isAlive == nil then
		return forecast.enemies or 0
	end
	local count = 0
	for _, id in ipairs(forecast.ids) do
		if isAlive(id) then
			count = count + 1
		end
	end
	return count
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
-- This is the fresh read; the game uses TradeHeld() below, which keeps a decision against small changes.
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

-- The trade with hysteresis (game 130). The trade flipped every 2-6s while both take times stayed within 2s of each
-- other: radiant t=821 keep-push ourTake=13 theirTake=15, t=823 pre-defend 15/13; Dire t=822 / 828 / 834 keep-push
-- against t=825 / 832 pre-defend, and no tower fell. Our take time moves with the pushers counted each second (bots
-- step in and out of the push mode). Now a decision is kept:
--   - at least TRADE_MIN seconds ("min-time");
--   - then until the other side wins by TRADE_SWITCH seconds or more ("margin");
--   - a keep-push through a gap of up to PUSH_GAP seconds with no bot in a push mode, while its target stands ("gap").
-- It is read fresh (Trade() with TRADE_MARGIN) on a new situation (reset): the forecast lane or tier changed, our push
-- target fell, or a hero died on either side (a respawn is not: game 130 had own-respawn lines inside the Visage
-- flips); the read after a reset starts a new TRADE_MIN. Our push on the forecast lane (sameLane) switches to
-- pre-defend after TRADE_MIN, without a margin. s:
--   ourTake, theirTake  Trade()'s inputs (ourTake nil or math.huge: no push now)
--   sameLane            our push is on the forecast lane
--   last                the decision in force (nil: none yet)
--   since               seconds since it was taken
--   reset               the situation changed
--   pushGap             seconds since a push was last read (nil: there is one now)
-- Returns the decision and why it was kept against the fresh read (nil when it is the fresh read or a switch).
DefendForecastRules.TRADE_MIN = 6
DefendForecastRules.TRADE_SWITCH = 3
DefendForecastRules.PUSH_GAP = 5
function DefendForecastRules.TradeHeld(s)
	local fresh = s.sameLane and "pre-defend" or DefendForecastRules.Trade(s.ourTake, s.theirTake, nil)
	local last = s.last
	if last == nil or s.reset or fresh == last then
		return fresh, nil
	end
	if (s.since or math.huge) < DefendForecastRules.TRADE_MIN then
		return last, "min-time"
	end
	if s.sameLane then
		return "pre-defend", nil
	end
	local hasPush = s.ourTake ~= nil and s.ourTake ~= math.huge and s.theirTake ~= nil
	if last == "keep-push" then
		if not hasPush then
			if s.pushGap ~= nil and s.pushGap <= DefendForecastRules.PUSH_GAP then
				return last, "gap"
			end
			return "pre-defend", nil
		end
		if s.theirTake + DefendForecastRules.TRADE_SWITCH <= s.ourTake then
			return "pre-defend", nil
		end
		return last, "margin"
	end
	-- last is pre-defend and the fresh read says keep-push (so there is a push).
	if s.ourTake + DefendForecastRules.TRADE_SWITCH <= s.theirTake then
		return "keep-push", nil
	end
	return last, "margin"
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

-- A new pick that cannot help in time (game 130). 123 of 155 forecast-skip lines were why=tower-low-or-no-tp: the
-- defend mode (bots/lib/systems/defend.lua, canReach) refuses a T1 / T2 to a bot with no TP ready and a walk over
-- REACH_WALK seconds, so each second the slot went to the next such bot. And bots were sent from an arrival time far
-- above the enemy's take time (radiant t=2212: earth_spirit eta=30 against theirTake=15; the tower fell first). A
-- candidate is late when it cannot reach (reach == false) or its eta is over theirTake + LATE_SLACK (the take time
-- leaves out creeps and armour, so it runs short).
DefendForecastRules.REACH_WALK = 11
DefendForecastRules.LATE_SLACK = 5
function DefendForecastRules.Late(b, theirTake)
	if b.reach == false then
		return true
	end
	return b.eta ~= nil
		and theirTake ~= nil
		and theirTake ~= math.huge
		and b.eta > theirTake + DefendForecastRules.LATE_SLACK
end

-- Can a bot without a TP walk to the forecast tower in time? (live game 188, t=2283-2311). The walk cut is REACH_WALK
-- seconds (the defend mode's own T1 / T2 cut), or, when the forecast knows the enemy's take time, that time plus
-- LATE_SLACK: a pre-defend starts before the hits, so a longer walk still arrives first. Lion (TP used 49s earlier on a
-- fountain TP out) read eta=16 against theirTake=18-26, was marked late (reach=false) twice and kept farming; the
-- fight came at t=2326 with three of ours and he arrived at t=2343, after two deaths. walkSecs: the walk in seconds;
-- theirTake: the enemy's take time (nil or math.huge: unknown).
function DefendForecastRules.WalkReach(walkSecs, theirTake)
	if walkSecs == nil then
		return false
	end
	if walkSecs <= DefendForecastRules.REACH_WALK then
		return true
	end
	return theirTake ~= nil and theirTake ~= math.huge and walkSecs <= theirTake + DefendForecastRules.LATE_SLACK
end

-- Who does what for a forecast. s:
--   enemies    enemy heroes in the forecast
--   decision   TradeHeld(): "keep-push" or "pre-defend"
--   theirTake  the enemy's take time (Late())
--   towerLow   the tower is low with enemies at it: the defend mode refuses it to everyone, so no new pick
--   contested  the tower is contested (Contest()): towerLow is false then, theirTake a fixed CONTEST_ETA, no hold-only
--   bots       { id, eta, free, pusher, value, reach, release, sentFor }
--              release: the bot must leave a job it was sent on (retreat, Roshan, a fight away from the tower, another
--              lane's defence, low HP, or its defend mode refused the lift: forecast-skip)
--              sentFor: seconds since it was sent (nil: not sent)
--   previous   { [id] = act } from the last plan on the same lane
-- Returns { [id] = { act, pick, eta, holdOnly, late } } for every bot:
--   "pre-defend"  goes to the tower (trade lost, or no push): up to enemies + 1 bots, nearest by ETA
--   "split"       we trade: our pushers keep pushing and the SPLIT_MAX nearest other free bots go
--   "keep-push"   a pusher that stays on the push
--   "keep-farm"   a free bot not needed, or a bot that is busy
-- A sent bot stays sent (game 130):
--   - for SENT_MIN seconds whatever the count needed, unless it must leave (release): pick="min-time" when it would
--     have been dropped (not free: its own TP channel, a pusher while we trade). Visage t=2314 was sent with a TP
--     (eta=3), dropped the next second while channelling it, and its act flipped five times in five seconds;
--   - after that until it must leave (release), free or not (pick="kept"), and whatever the count needed while we
--     pre-defend; while we trade, up to the count needed (SPLIT_MAX). Game 132, Dire mid T2 t=1749-1780 (churn=4, the
--     trade stayed pre-defend): bots at the tower were dropped at sentFor 8-9 because they were not free while doing the
--     job (an enemy hero near, attack mode, their own TP channel: Templar Assassin t=1749 / 1769, Huskar t=1761 /
--     1772) and re-picked a second or two later; the count needed also fell with the enemies seen (5, 4, 2).
-- A sent bot that is not kept gets drop = "release" | "need" (forecast-act drop=).
-- holdOnly: SPLIT_MAX or fewer go against HOLD_ONLY_ENEMIES or more heroes: they hold behind the tower and poke, no fight.
DefendForecastRules.SPLIT_MAX = 2
DefendForecastRules.HOLD_ONLY_ENEMIES = 3
DefendForecastRules.SENT_MIN = 8
local function IsSent(act)
	return act == "pre-defend" or act == "split"
end
DefendForecastRules.IsSent = IsSent
function DefendForecastRules.Plan(s)
	local enemies = s.enemies or 0
	local trading = s.decision == "keep-push"
	local need = trading and DefendForecastRules.SPLIT_MAX or math.min(5, enemies + 1)
	local sentAct = trading and "split" or "pre-defend"
	local previous = s.previous or {}
	local acts, cands, kept, older = {}, {}, {}, {}
	local lateIds = {}
	local drops = {}
	for _, b in ipairs(s.bots or {}) do
		local eligible = b.free and not (trading and b.pusher)
		local wasSent = IsSent(previous[b.id])
		if wasSent and b.release then
			drops[b.id] = "release"
		elseif wasSent and (b.sentFor or 0) < DefendForecastRules.SENT_MIN then
			kept[#kept + 1] = { id = b.id, eta = b.eta, pick = eligible and "kept" or "min-time" }
		elseif wasSent then
			older[#older + 1] = b
		elseif eligible and not b.release then
			if s.towerLow or DefendForecastRules.Late(b, s.theirTake) then
				lateIds[b.id] = true
			else
				cands[#cands + 1] = b
			end
		end
	end
	for _, b in ipairs(older) do
		if not trading or #kept < need then
			kept[#kept + 1] = { id = b.id, eta = b.eta, pick = "kept" }
		else
			drops[b.id] = "need"
		end
	end
	local picked = DefendForecastRules.PickDefenders(cands, need - #kept, "disable")
	for _, p in ipairs(picked) do
		kept[#kept + 1] = p
	end
	-- A contested tower (Contest()): as many of ours as theirs come, so nobody only holds behind it.
	local holdOnly = not s.contested
		and #kept <= DefendForecastRules.SPLIT_MAX
		and enemies >= DefendForecastRules.HOLD_ONLY_ENEMIES
	for _, p in ipairs(kept) do
		acts[p.id] = { act = sentAct, pick = p.pick, eta = p.eta, holdOnly = holdOnly }
	end
	for _, b in ipairs(s.bots or {}) do
		if acts[b.id] == nil then
			acts[b.id] = {
				act = b.pusher and "keep-push" or "keep-farm",
				eta = b.eta,
				holdOnly = false,
				late = lateIds[b.id] == true,
				drop = drops[b.id],
			}
		end
	end
	return acts
end

-- The most changes within window seconds (default CHURN_WINDOW): times is the list of change times (oldest first).
-- Game 130: 28 bot windows with 5+ sent / not-sent changes in 10s (churn= on forecast-end); the trade switches are
-- counted over TRADE_CHURN_WINDOW (tradeChurn=).
DefendForecastRules.CHURN_WINDOW = 10
DefendForecastRules.TRADE_CHURN_WINDOW = 20
function DefendForecastRules.Churn(times, window)
	window = window or DefendForecastRules.CHURN_WINDOW
	local most, first = 0, 1
	for i = 1, #(times or {}) do
		while times[i] - times[first] > window do
			first = first + 1
		end
		most = math.max(most, i - first + 1)
	end
	return most
end

-- A bot released from its send (forecast-act drop=release:<why>: retreat, Roshan, a fight far from the tower, a
-- refused lift) is not sent again for RELEASE_HOLD seconds. It was 6 s (game 130: Visage's mode flickered for 4 s),
-- and that let a send / release pair repeat inside one CHURN_WINDOW: all four churn=4 forecast-ends of games 256-283
-- were one bot sent, released, sent again 6 s later in the same state, and released again (game 260 dire bot T1,
-- Primal Beast t=641 / 642 Retreat / 648 / 650 refused; game 266 dire mid T1, Bloodseeker t=1129 / 1130 fight-far /
-- 1136 / 1138 fight-far; game 272 top T1, Techies t=912 / 913 fight-far / 919 / 922 refused, and bot T2, Terrorblade
-- t=3543 / 3545 fight-far / 3551 / 3553 refused). Held for the whole window, the next send is the window's third
-- change at most.
DefendForecastRules.RELEASE_HOLD = DefendForecastRules.CHURN_WINDOW

-- Lone pick stickiness (game 130, radiant t=2377-2404: the pick changed eight times, earth_spirit, visage,
-- earth_spirit, visage, lina, ...). The bot picked last stays picked while it can still come and arrives within
-- LONE_KEEP seconds of the new best.
DefendForecastRules.LONE_KEEP = 5
function DefendForecastRules.KeepLone(keptEta, bestEta)
	return keptEta ~= nil and bestEta ~= nil and keptEta <= bestEta + DefendForecastRules.LONE_KEEP
end

-- Whether the last lone pick stays. Game 132, radiant spot -6592,-3408 t=2832-2838: muerta > lina > muerta > lina in 6s.
-- Muerta was "kept" at t=2832 from a pick read long before (the cached pick had no age check: the spot's next lines,
-- t=3608, kept Lina from t=2838), Lina beat her by 6s at t=2833, fell out of the pool for one read in a fight at t=2835
-- (busy=4), and came back at t=2838. s:
--   pickedFor  seconds since the bot became the pick (nil: no previous pick)
--   readAgo    seconds since the pick was last read (older than LONE_STALE: no previous pick)
--   present    the bot is alive and ours
--   retreat    it is in retreat (it leaves)
--   released   it is in retreat or at Roshan
--   busy       it is in a fight (attack, saving an ally)
--   bestBusy   the new best is itself in retreat, at Roshan or in a fight (every bot is: busy= equals the bot count)
--   keptEta, bestEta  its arrival time and the new best's
-- Kept LONE_MIN seconds whatever the arrival times and fights ("min-time") unless it died or retreats, or went to Roshan
-- while the new best is free; after that while it is not in a fight or at Roshan and arrives within LONE_KEEP seconds
-- of the new best ("kept"). Returns keep, why.
-- Game 212 (radiant t=1928-1937, busy=5, the five at Roshan and in a fight 8000 away): techies > primal_beast > largo >
-- techies > largo in 9s. Roshan voided the hold although the new best was at Roshan too, so it swapped one Roshan bot
-- for another each read. A pick read within LONE_STALE (8s: LONE_MIN, so the minimum time is not cut by a short gap in
-- the reads) is still the previous pick.
DefendForecastRules.LONE_MIN = 8
DefendForecastRules.LONE_STALE = 8
function DefendForecastRules.LoneHold(s)
	if
		s.pickedFor == nil
		or not s.present
		or s.retreat
		or (s.released and not s.bestBusy)
		or (s.readAgo or math.huge) > DefendForecastRules.LONE_STALE
	then
		return false, nil
	end
	if s.pickedFor < DefendForecastRules.LONE_MIN then
		return true, "min-time"
	end
	if not s.busy and not s.released and DefendForecastRules.KeepLone(s.keptEta, s.bestEta) then
		return true, "kept"
	end
	return false, nil
end

-- The lone pick's TP (game 212, dire t=4258: Pudge was picked for creeps at our Ancient at eta=3, a TP counted, and
-- walked 6435 with no TP line; t=4130 Sniper eta=3 the same). The arrival time counts the TP only where it is ordered:
-- past TP_COUNT_DIST from the TP spot (the defend TP rule TPs only past its own tpDistance - 500, TP_SENT_DIST), and not
-- for LONE_TP_RETRY seconds after a counted TP went unused. The pick's TP spot goes to the defend TP rule
-- (DefendForecast.LoneTpSpot, [SHy-TP] defend-tp-try src=lone). LoneTpUnused: the pick counted a TP LONE_TP_GRACE
-- seconds ago or more, it is not channelling it, and the TP is still ready (a block in the defend TP rule: an enemy
-- near, the 20s repeat): its arrival time is the walk from then on. s: { via, pickedFor, tpReady, channeling }.
DefendForecastRules.LONE_TP_GRACE = 3
DefendForecastRules.LONE_TP_RETRY = 20
function DefendForecastRules.LoneTpCounts(tpReady, tpDist, unusedAgo)
	return DefendForecastRules.TpCounts(tpReady, tpDist)
		and (unusedAgo == nil or unusedAgo > DefendForecastRules.LONE_TP_RETRY)
end
function DefendForecastRules.LoneTpUnused(s)
	return s.via == "tp"
		and (s.pickedFor or 0) >= DefendForecastRules.LONE_TP_GRACE
		and s.tpReady == true
		and not s.channeling
end

-- Who the lone pick may name in a base defence (game 242, radiant). The pick named Primal Beast for creeps at our mid
-- T3 at t=1626 while the base assignment gave that rim to Bloodseeker, at t=1984 while the forecast had sent him to the
-- top T2 (the bottom rim's bots were Techies and Wisp), and six times at t=2266-2273 while the assignment held him on
-- the top rim with 4 enemy heroes there. Each time the assignment zeroed that read (base-desire why=base-not-needed /
-- base-assigned-other) and he never came.
-- entries: { rim = the bot's base rim (a lane, "base", or nil: none), sentLane = the lane of its live forecast send
-- (pre-defend / split; nil: not sent), hp = HP ratio, there = other allies within 2500 of the spot or teleporting to
-- it, yielding = it yields to its retreat after a lone pick ended outnumbered: bot._loneYield }. rimKey: the spot's
-- rim (its lane, or "base" at the Ancient); active: the base assignment is on. Returns the entries the pick may choose
-- from, their kind and the counts left out { assigned, sent, hurt, there, yield }:
--   "rim"   (active) the spot's own rim has bots: those. The assignment answers these creeps; the pick names the
--           nearest.
--   "free"  (active) bots with no rim, not sent to another lane by the forecast, at LONE_FREE_HP or more (the base
--           assignment's own HP cut, defend.lua BaseAssignment), and with nobody else at the spot: defend.lua reads the
--           pick only for a bot with no other ally there (others == 0), so a far bot named while one ally stands at
--           the spot could never come. A free pick keeps its desire through the assignment's cut (why=hg-lone).
--   "all"   (no base assignment) every bot not sent to another lane.
-- In "free" and "all" a yielding bot is left out too (game 283, radiant spot -5712,-4864 t=3487-3497: Techies ended
-- outnumbered at t=3492 and Magnus at t=3493, each then=retreat, and the pick went magnataur > techies > magnataur >
-- techies in 7 s; DefendForecast.LoneKeep gives a yielding bot no keep, so the named bot could not come). The rim's own
-- bots stay: the assignment holds them, and the yield does not cut an assigned read.
-- Unlike the busy filter there is no fallback: a bot the assignment or the forecast holds elsewhere is never named.
DefendForecastRules.LONE_FREE_HP = 0.3
function DefendForecastRules.LonePool(entries, rimKey, active)
	local skipped = { assigned = 0, sent = 0, hurt = 0, there = 0, yield = 0 }
	if active then
		local own = {}
		for _, entry in ipairs(entries) do
			if entry.rim ~= nil and entry.rim == rimKey then
				own[#own + 1] = entry
			end
		end
		if #own > 0 then
			return own, "rim", skipped
		end
	end
	local pool = {}
	for _, entry in ipairs(entries) do
		if active and entry.rim ~= nil then
			skipped.assigned = skipped.assigned + 1
		elseif entry.sentLane ~= nil and entry.sentLane ~= rimKey then
			skipped.sent = skipped.sent + 1
		elseif entry.yielding then
			skipped.yield = skipped.yield + 1
		elseif active and (entry.hp or 1) < DefendForecastRules.LONE_FREE_HP then
			skipped.hurt = skipped.hurt + 1
		elseif active and (entry.there or 0) > 0 then
			skipped.there = skipped.there + 1
		else
			pool[#pool + 1] = entry
		end
	end
	return pool, active and "free" or "all", skipped
end

-- Bots at a team objective in a lone pick that is not a rim pick (game 276, radiant t=2914-2920, #394 item 44). The team
-- called Roshan at t=2906 (each bot's Roshan desire 0.96, some still in a defend mode while they walked); at t=2914
-- the pick named Techies via=tp for creeps at our T4 with busy=5. His lone-keep desire 0.85 never beat the call: he
-- printed lone-keep mode=Roshan, lone-tp-unused mode=Roshan at t=2917, and never came; the pick moved to Wisp only
-- when the call dropped at t=2920. entries: { committed = the bot's Roshan desire, read this second, is
-- LONE_COMMIT_DESIRE or more (the team call is 0.96: above both hg-creeps desires, 0.5 and 0.85, so a named bot can
-- not leave for the creeps); objective = it is in the Roshan or Tormentor mode (mode 15, assemble_with_humans: game
-- 276 t=1712 doing-tormentor lines) without such a call; retreat; eta }. A committed bot is never named (nobody
-- left: pick=none); an objective bot is left out while another bot that is neither and not retreating arrives within
-- LONE_OBJECTIVE_ETA seconds (20 s, a choice: the creeps hit a T3 / T4 for about that long before a second wave).
-- Returns the entries the pick may choose from and how many were left out.
-- 2026-12-28 (Q18): held = { [objectiveKind] = true } for an objective the hold read keeps its bots on
-- (DefendForecastRules.ObjectiveHold: the objective dies before the wave takes a building); an objective bot
-- (entry.objectiveKind "roshan" | "tormentor") of a held objective is left out even when nobody else can come.
DefendForecastRules.LONE_COMMIT_DESIRE = 0.9
DefendForecastRules.LONE_OBJECTIVE_ETA = 20
function DefendForecastRules.LoneObjectivePool(entries, held)
	local reach = false
	for _, entry in ipairs(entries) do
		if
			not entry.committed
			and not entry.objective
			and not entry.retreat
			and (entry.eta or math.huge) <= DefendForecastRules.LONE_OBJECTIVE_ETA
		then
			reach = true
		end
	end
	local pool, skipped = {}, 0
	for _, entry in ipairs(entries) do
		local kept = entry.objective and held ~= nil and held[entry.objectiveKind] == true
		if entry.committed or (reach and entry.objective) or kept then
			skipped = skipped + 1
		else
			pool[#pool + 1] = entry
		end
	end
	return pool, skipped
end

-- A lone pick whose counted TP went unused (lone-tp-unused) is read again at once with that bot's walk (game 276
-- t=2917: Techies stayed named at eta=17 through his 8 s hold). At most once per spot in LONE_REPICK_EVERY seconds
-- (LONE_TP_RETRY: the unused bot's TP does not count again for that long), so a spot where no bot can TP does not walk
-- the name through the team every LONE_TP_GRACE seconds; a second unused TP inside that keeps the walking pick.
DefendForecastRules.LONE_REPICK_EVERY = DefendForecastRules.LONE_TP_RETRY
function DefendForecastRules.LoneRepick(lastRepickAgo)
	return lastRepickAgo == nil or lastRepickAgo >= DefendForecastRules.LONE_REPICK_EVERY
end

-- A free lone pick once enemy heroes come near its wave (game 257, dire mid T3). Primal Beast was named for 5 creeps
-- at t=2464 (lone-pick pool=free eta=3) and kept (lone-keep, hg-step hg-wave). Techies came into sight near the T3 at
-- about t=2471 (hg-zone why=hero-near). defend.lua's creep-only read needs no enemy hero within 2600 of the tower, so
-- it stopped, the read fell through to the plain lane rule (why=lane, 0.60), and the base assignment cut it (t=2473
-- base-desire 0.60->0.00 why=base-not-needed) because he had no rim: the rim counted no creeps and no heroes in its
-- own radius until t=2476. The pick and the assignment disagreed while the wave stood. He died at t=2478, alone
-- against four. LoneHeroesHold decides whether the pick still holds on that read.
-- s: { creeps = the lane's enemy creeps (defend.lua LaneThreat), enemies = enemy heroes counted at the tower (the
-- larger of those in sight and those seen in the last DefendOutnumberedRules.FOG_SEEN seconds, the rim verdict's
-- count), ours = our heroes there (the bot itself, the allies near and the TPs coming), rim = the base assignment gave
-- the bot a rim now, sent = the forecast sent it to another lane, readOutnumbered = the lane read itself is an
-- outnumbered cut (defend.lua why=outnumbered / hg-outnumbered), hp = its HP ratio, since = seconds since the pick
-- was last read on the creep-only path, fightOutnumbered = the bot's own fight read says the enemies near it outnumber
-- it (LoneFightOutnumbered), zeroFor = seconds the lane read has stood at 0 desire (nil while above 0) }. Returns keep,
-- why and, for "outnumbered", which read said it (src "read" | "fight" | "tower"):
--   keep  "even" (heroes near, not more than ours), "creeps" (none counted) or "wait" (the read is at 0, for less than
--         LONE_ZERO_GRACE seconds)
--   end   "got-rim" (the assignment takes over), "sent", "hurt" (under LONE_FREE_HP, the assignment's own cut),
--         "wave-gone" (under LONE_WAVE_MIN creeps: the branch's own threshold), "outnumbered" (enemies at least
--         LONE_HEROES_MARGIN more than ours: DefendOutnumberedRules.RIM_MARGIN, the margin the rim verdict falls back
--         at; or the bot's own fight read), "no-desire" (the lane read stood at 0 for LONE_ZERO_GRACE seconds),
--         "timeout" (LONE_HEROES_MAX seconds since the last creep-only read: a choice, so a pick that walked off does
--         not come back to life on the next wave)
-- Headless games 260 / 261 (2026-12-27): the pick was only checked while the lane read was above 0, so a pick whose wave
-- died stayed remembered until the next pick (lone-heroes act=end why=repicked enemies=0 creeps=0 desire=0.00 for=199,
-- Primal Beast t=1832) and never printed act=keep; wave-gone and no-desire now end it on the read where it happens.
-- LONE_ZERO_GRACE (3 s, a choice) lets one frame of a 0 read (the lane rules flick between whys) pass.
DefendForecastRules.LONE_WAVE_MIN = 2
DefendForecastRules.LONE_HEROES_MARGIN = 1
DefendForecastRules.LONE_HEROES_MAX = 20
DefendForecastRules.LONE_ZERO_GRACE = 3
function DefendForecastRules.LoneHeroesHold(s)
	if s.rim then
		return false, "got-rim"
	end
	if s.sent then
		return false, "sent"
	end
	if s.readOutnumbered then
		return false, "outnumbered", "read"
	end
	if s.fightOutnumbered then
		return false, "outnumbered", "fight"
	end
	if (s.hp or 1) < DefendForecastRules.LONE_FREE_HP then
		return false, "hurt"
	end
	if (s.creeps or 0) < DefendForecastRules.LONE_WAVE_MIN then
		return false, "wave-gone"
	end
	if s.zeroFor ~= nil and s.zeroFor >= DefendForecastRules.LONE_ZERO_GRACE then
		return false, "no-desire"
	end
	if (s.since or 0) > DefendForecastRules.LONE_HEROES_MAX then
		return false, "timeout"
	end
	local enemies = s.enemies or 0
	if enemies - math.max(s.ours or 1, 1) >= DefendForecastRules.LONE_HEROES_MARGIN then
		return false, "outnumbered", "tower"
	end
	if s.zeroFor ~= nil then
		return true, "wait"
	end
	return true, enemies > 0 and "even" or "creeps"
end

-- The lone pick's own fight read (maintainer, 2026-12-27 on #394: "PB should retreat when they see enemies outnumbering
-- him"). Game 257 t=2474: Primal Beast's duel read left (duel-leave why=fog-outnumbered seen=1 fog=magnataur, retreat
-- 0.51) while the kept defend read stood at 0.60 (hg-lone after the round-1 fix); he died at t=2478 against four.
-- seen = enemy heroes in sight within LONE_FIGHT_RADIUS of the bot, fog = those the danger map last saw there in the
-- last LONE_FIGHT_SEEN seconds, ours = our heroes within LONE_FIGHT_RADIUS (the bot itself once), duelWhy = the duel
-- read's held leave why when the build has it (bot._duelHeld, fix #325) and it is fresh, else nil. Outnumbered: the
-- larger count is LONE_HEROES_MARGIN or more above ours, or the duel read left as outnumbered.
-- LONE_FIGHT_RADIUS 1600: the duel read's own ally reach (GetNearbyHeroes 1600); LONE_FIGHT_SEEN 5: a last-seen spot
-- older than that is too far behind a moving fight. Choices, not game data.
DefendForecastRules.LONE_FIGHT_RADIUS = 1600
DefendForecastRules.LONE_FIGHT_SEEN = 5
function DefendForecastRules.LoneFightOutnumbered(seen, fog, ours, duelWhy)
	if duelWhy ~= nil and string.find(tostring(duelWhy), "outnumbered", 1, true) ~= nil then
		return true
	end
	return math.max(seen or 0, fog or 0) - math.max(ours or 1, 1) >= DefendForecastRules.LONE_HEROES_MARGIN
end

-- After a lone pick ends as outnumbered the bot retreats: its defend desire on every lane is 0 for LONE_YIELD_SECONDS
-- (maintainer, 2026-12-27), so neither the kept read nor the base assignment's floor (game 257 t=2477
-- `base-desire 0.00->0.70 why=lone-hold`) outranks the retreat. 5 s: about the walk out of a T3's reach at the move
-- speed of a hero (a choice). Returns the seconds to yield for an end why (0: no yield).
DefendForecastRules.LONE_YIELD_SECONDS = 5
function DefendForecastRules.LoneYieldSeconds(why)
	return why == "outnumbered" and DefendForecastRules.LONE_YIELD_SECONDS or 0
end

-- The hold-only spot (game 212). A hold-only bot (SPLIT_MAX or fewer of ours against HOLD_ONLY_ENEMIES or more) waited
-- 350 behind its tower, inside the group's reach: Warlock (dire bot T2, t=1640, forecast-hold why=hold-only at the
-- spot) was hit by five at t=1643 and died at t=1646; Techies (radiant bot T2, t=3287) died at t=3293, both alone. It
-- went there with the group in the fog (heroes=0 near the tower) and the creeps-at-tower branch walked it to the tower
-- (Warlock t=1634 lane-fog, Techies t=3278).
-- HoldKind: where a sent bot waits on its T1 / T2. s: { holdOnly, heroes (enemy heroes seen within 1600 of the tower),
-- creeps (enemy creeps at the tower), groupDist (the forecast group's distance to the tower, nil: unknown) }. Returns
-- nil (the lane-defence rules play it), or why ("wait" | "hold-only") and far (the hold-only spot, not the near one):
--   * not hold-only: heroes or creeps at the tower: nil (the defence); else "wait" at HOLD_BEHIND;
--   * hold-only: at the far spot from the send on. "hold-only" while their heroes are at the tower or the group arrives
--     within HOLD_LEAVE_ETA seconds (a walk from groupDist - the group's reach); creeps alone with the group further
--     out: nil (the bot clears them); else "wait" (it may farm a camp).
DefendForecastRules.HOLD_BEHIND = 350
DefendForecastRules.HOLD_ONLY_BEHIND = { 1200, 1600, 2000 }
DefendForecastRules.HOLD_LEAVE_ETA = 8
DefendForecastRules.HOLD_GROUP_REACH = 700
DefendForecastRules.HOLD_GROUP_SAFE = 1400
function DefendForecastRules.GroupEta(groupDist)
	if groupDist == nil then
		return nil
	end
	return math.max(0, groupDist - DefendForecastRules.HOLD_GROUP_REACH) / DefendForecastRules.HERO_SPEED
end
function DefendForecastRules.HoldKind(s)
	local heroes, creeps = s.heroes or 0, s.creeps or 0
	if not s.holdOnly then
		if heroes > 0 or creeps > 0 then
			return nil, false
		end
		return "wait", false
	end
	local eta = DefendForecastRules.GroupEta(s.groupDist)
	if heroes > 0 or (eta ~= nil and eta <= DefendForecastRules.HOLD_LEAVE_ETA) then
		return "hold-only", true
	end
	if creeps > 0 then
		return nil, false
	end
	return "wait", true
end
-- HoldOnlyPick: the hold-only spot among spots (behind the tower on our side of the lane, near to far: one per
-- HOLD_ONLY_BEHIND distance): the first at least HOLD_GROUP_SAFE from the group's last seen spot (nil: the first), else
-- the farthest.
function DefendForecastRules.HoldOnlyPick(spots, groupLoc)
	if spots == nil or #spots == 0 then
		return nil
	end
	if groupLoc == nil then
		return spots[1]
	end
	for _, spot in ipairs(spots) do
		local dx, dy = spot.x - groupLoc.x, spot.y - groupLoc.y
		if dx * dx + dy * dy >= DefendForecastRules.HOLD_GROUP_SAFE * DefendForecastRules.HOLD_GROUP_SAFE then
			return spot
		end
	end
	return spots[#spots]
end
-- HoldOnlyWalk: the lane path from the tower toward our base, as amounts along the lane. towerAmount: the tower's
-- amount; towardBase: -1 or 1 (the side whose point is nearer our fountain); point(amount) the lane point;
-- dist(point) its distance to the tower; passable(point). Returns one spot per HOLD_ONLY_BEHIND distance (fewer when the
-- lane ends first). The lane path is walkable; passable() guards the odd point that is not.
DefendForecastRules.HOLD_WALK_STEP = 0.005
function DefendForecastRules.HoldOnlyWalk(towerAmount, towardBase, point, dist, passable)
	local spots, want = {}, 1
	local amount = towerAmount
	local steps = DefendForecastRules.HOLD_ONLY_BEHIND
	for _ = 1, 200 do
		amount = amount + towardBase * DefendForecastRules.HOLD_WALK_STEP
		if amount < 0 or amount > 1 or want > #steps then
			break
		end
		local p = point(amount)
		if p ~= nil and dist(p) >= steps[want] and passable(p) then
			spots[#spots + 1] = p
			want = want + 1
		end
	end
	return spots
end

-- A sent bot's desire for the forecast lane's defend mode: above farm (StrengthPush.FARM_CAP 0.7) and a normal push
-- (0.525-0.65), below the strength-push floor (0.78, which the forecast turns off for a sent bot) and the base rules.
DefendForecastRules.SENT_DESIRE = 0.75
-- A sent bot's push desire is capped here (a two-kill push, 0.99 in push.lua, is left alone).
-- Game 212 (radiant t=2151-2167): four bots sent to the mid T2 stayed in PushTowerTop (13 forecast-absent why=mode in
-- the game). Their top push read 0.91, push.lua's one-kill floor (`push-gate why=defend-ping was=0.91` at t=2167),
-- over the old 0.9 bar, so it was never capped although the trade had chosen pre-defend. A one-kill window on another
-- lane does not outweigh the trade's read; two kills (0.99) still do.
DefendForecastRules.PUSH_CAP = 0.3
DefendForecastRules.KILL_PUSH = 0.95
-- The same bots, t=2151-2162: before the kill floor, defend.lua's commit gate refused them the mid lane
-- (forecast-absent skip=committed-other / other-lane): Valve's lane desire times the tier weight picked another lane
-- and zeroed mid. A refused lift keeps the push (forecast-skip, Refused), so they stayed on it. SentGatePass: the gate
-- does not zero the forecast lane of a bot sent there (sentLane == lane) when it is Valve's pick or a 5s commit to it
-- (no base-lane assignment: assigned == nil; a bot the base defence assigned keeps its rim).
DefendForecastRules.GATE_REASONS = { ["other-lane"] = true, ["committed-other"] = true }
function DefendForecastRules.SentGatePass(sentLane, lane, reason, assigned)
	return sentLane ~= nil
		and sentLane == lane
		and assigned == nil
		and DefendForecastRules.GATE_REASONS[reason or ""] == true
end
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
-- The fountain TP out of a bot the forecast sent (live game 188, t=2314-2318): Sniper was sent to the top T2 from our
-- fountain (forecast-act act=pre-defend eta=16), and the fountain TP out sent him to the bottom T2 (his own lane, chosen
-- by position and mode), so the TP was spent (forecast-absent why=tp-spent) and the top fight had three of ours. A sent
-- bot's fountain TP goes to the forecast lane. Returns the lane to TP to and whether the forecast chose it.
function DefendForecastRules.FountainTpLane(sentLane, ownLane)
	if sentLane ~= nil then
		return sentLane, true
	end
	return ownLane, false
end

-- The Roshan mode's desire for a bot the forecast sent (live game 188, t=2317: Lion's Roshan peek at 0.88). A sent bot
-- in the Roshan mode is released (Rules.Plan, drop=release:Roshan), so a peek or a gather that outbids the defend lift
-- (SENT_DESIRE) took a defender away. A take the bot is already committed to (the Roshan mode's commit) is kept.
-- Returns the desire and whether it was capped.
DefendForecastRules.ROSH_SENT_CAP = DefendForecastRules.SENT_DESIRE - 0.05
function DefendForecastRules.SentRoshDesire(sent, committed, desire)
	if not sent or committed or type(desire) ~= "number" or desire <= DefendForecastRules.ROSH_SENT_CAP then
		return desire, false
	end
	return DefendForecastRules.ROSH_SENT_CAP, true
end
-- Returns the desire and whether the bot is held off the push (true for a sent bot even when its desire was already
-- under the cap: the caller must then not raise it, e.g. the strength-push floor; game 130, shadow_demon t=3206 got
-- pre-defend and a strength-join at 0.78 from was=0.00 in the same second).
function DefendForecastRules.PushCap(act, desire)
	if act == nil or not IsSent(act.act) or (desire or 0) >= DefendForecastRules.KILL_PUSH then
		return desire, false
	end
	return math.min(desire or 0, DefendForecastRules.PUSH_CAP), true
end

-- Live game 131, Dire t=2230-2265. The forecast read the mid T2 falling (`forecast-lane lane=mid tier=2 enemies=4
-- trade=pre-defend theirTake=3`). The tower read 0.45, 0.30, then 0.26, and from t=2232 the defend mode refused it to
-- every sent bot (`forecast-skip why=tower-low-or-no-tp`: defend.lua refused a T1 / T2 under 25% HP while an enemy hero
-- was near). The forecast still sent a new bot each second, and the acts flipped every 1-2s. Maintainer: "min 37 dire
-- mid t2 is pushed but dire team went top instead". A second-opinion review found theirTake read 2-3s for 30+s while
-- the tower stood, so it is no gate.
--
-- GivenUp: the tower the defend mode refuses to everyone (defend.lua reads DefendForecast.TowerLow, which asks this).
-- Its forecast ends (forecast-end why=given-up) and it gets no new one while it stays like that.
-- Maintainer, live game 137 (2026-12-13): "giving up tower <10% hp only when the tower is pushed by enemy heroes. if
-- only creep, defend it", then: "10% tower HP threshold is too small to defend. if the team decide to defend and wait
-- for other to defend, that time the tower might already down if we don't have glyph". So:
--   * a hero push (an enemy hero AT the tower: last seen within GIVE_UP_RADIUS of it within GIVE_UP_SEEN seconds) gives
--     the tower up under GIVE_UP_HP (25%); while our Glyph is ready (GetGlyphCooldown() == 0) only under
--     CONTEST_MIN_HP (10%), since the Glyph buys the defenders the time to come;
--   * creeps alone (no hero at it) never give it up for its HP.
-- Until game 137 a hero last seen anywhere within 2500 of the defend spot counted, so a tower hit by creeps alone was
-- given up while a hero walked past it in the lane.
--   GIVE_UP_RADIUS 1200: a choice. A hero hitting or tanking the tower stands within its attack range (unverified
--                  here; a ranged hero hits from up to ~700 off the tower's edge), one walking past 2000 away does not.
--   GIVE_UP_SEEN 5: Fu.GetLastSeenEnemiesNearLoc's own window (time_since_seen < 5.0), the read defend.lua used before:
--                  "now" for a hero at the tower.
-- heroAge: the youngest time_since_seen of an enemy hero within GIVE_UP_RADIUS of the tower (nil: none seen there within
-- SEEN_AGE); glyphReady: our Glyph has a charge ready.
DefendForecastRules.GIVE_UP_HP = 0.25
DefendForecastRules.GIVE_UP_RADIUS = 1200
DefendForecastRules.GIVE_UP_SEEN = 5
-- Our Glyph counts as ready for GiveUpFloor while GetGlyphCooldown() reads GLYPH_GAP or less. docs/BOT_API_RUNTIME.md:
-- it reads 0 with a charge ready and the 7s between uses right after every cast (also the last one), then the refill
-- time (minutes) when no charge is left. Read as "== 0", the save Glyph itself flipped the floor back to 25% the next
-- second and gave up the tower it had just saved (the game-131 "the 7s bought nothing"). So a Glyph cast in the last
-- 7s counts too; a refill reading under 7 counts a few seconds early, which is harmless.
DefendForecastRules.GLYPH_GAP = 7
function DefendForecastRules.GlyphCounts(cooldown)
	return cooldown ~= nil and cooldown <= DefendForecastRules.GLYPH_GAP
end
-- The HP under which a hero push gives the tower up: GIVE_UP_HP, or CONTEST_MIN_HP while the Glyph is ready.
function DefendForecastRules.GiveUpFloor(glyphReady)
	if glyphReady then
		return DefendForecastRules.CONTEST_MIN_HP
	end
	return DefendForecastRules.GIVE_UP_HP
end
function DefendForecastRules.GivenUp(hpRatio, heroAge, glyphReady)
	return (hpRatio or 1) < DefendForecastRules.GiveUpFloor(glyphReady)
		and heroAge ~= nil
		and heroAge < DefendForecastRules.GIVE_UP_SEEN
end
-- Game 132: the radiant mid T2 was given up at t=2301 (hp=0.15), and at t=2304 it got a new forecast (why=wave, the
-- heroes last seen 5s before) that sent Lina and Visage, then Muerta, with no contest: the heroes had dropped out of
-- the given-up read (5s) while the forecast still counted them (SEEN_AGE, 10s). So a given-up tower stays given up
-- (wasGivenUp) while it stays under the floor and a hero was last seen at it within GIVE_UP_HOLD seconds (heroes in the
-- fog still hitting it). GIVE_UP_HOLD = SEEN_AGE: the latch runs out when the forecast's own hero read does, so the
-- forecast never counts heroes at a tower the latch has let go. Once no hero was at it for that long (the creeps alone
-- hit it), it is defended again (maintainer, live game 137: "if only creep, defend it").
-- Returns held, and when a given-up tower is let go, why: "creeps-only" (still under the floor, no hero at it for
-- GIVE_UP_HOLD seconds), "glyph" (between the two floors and the Glyph came ready) or "hp" (at GIVE_UP_HP or more).
DefendForecastRules.GIVE_UP_HOLD = DefendForecastRules.SEEN_AGE
function DefendForecastRules.GivenUpHeld(hpRatio, heroAge, wasGivenUp, glyphReady)
	if DefendForecastRules.GivenUp(hpRatio, heroAge, glyphReady) then
		return true, nil
	end
	if wasGivenUp ~= true then
		return false, nil
	end
	local hp = hpRatio or 1
	if hp >= DefendForecastRules.GIVE_UP_HP then
		return false, "hp"
	end
	if hp >= DefendForecastRules.GiveUpFloor(glyphReady) then
		return false, "glyph"
	end
	if heroAge ~= nil and heroAge <= DefendForecastRules.GIVE_UP_HOLD then
		return true, nil
	end
	return false, "creeps-only"
end

-- Contest: a given-up tower is defended after all when we are as many as they are. Maintainer (after game 131): "when
-- both team have same number of heroes alive and available to defend, then try to defend." A second-opinion review
-- turned it into this rule. s:
--   ours     our heroes that can be there: bots within CONTEST_NEAR of the tower in any mode, bots teleporting in, and
--            bots that are free (Free()) with an ETA within CONTEST_ETA seconds; a human only when there or teleporting
--   theirs   enemy heroes seen within NEAR_RADIUS of the tower (SEEN_AGE), the most over the last CONTEST_PEAK seconds
--   hp       the tower's HP ratio
--   on       the contest is on now; onFor: seconds since it came on
--   offAgo   seconds since it last dropped (nil: never)
-- On at ours >= theirs with at least CONTEST_OURS of ours (theirTake is no gate: it read 2-3s for 30s+ in game 131).
-- It is read every second (the forecast's tick) and drops at once when they are more than we are (theirs > ours), when
-- ours falls under CONTEST_OURS (a lone defender is not sent in) or when the tower falls under CONTEST_MIN_HP. After a
-- drop, no new contest for CONTEST_RETRY seconds. Game 132, radiant top T2: contest-on t=2120 ours=2 theirs=1; four of
-- Dire came at t=2125, Visage fought them two against four (hg-step lane-fight heroes=4 allies=2) and died at t=2127,
-- while the old rule kept a contest 10s against being outnumbered (contest-off why=outnumbered t=2130 dur=10).
-- Returns on, why:
--   on:  "even" (it comes on) | "kept"
--   off: "hp" | "alone" | "outnumbered" | "retry"
-- CONTEST_MIN_HP: decided by the maintainer (live game 131): "tower under 10% hp can be given up". Under 10% a tower
-- falls to a few more hits, so it stays given up.
DefendForecastRules.CONTEST_NEAR = 1600
DefendForecastRules.CONTEST_ETA = 8
DefendForecastRules.CONTEST_PEAK = 5
DefendForecastRules.CONTEST_OURS = 2
DefendForecastRules.CONTEST_MIN_HP = 0.10
DefendForecastRules.CONTEST_RETRY = 10
function DefendForecastRules.Contest(s)
	local ours, theirs = s.ours or 0, s.theirs or 0
	if (s.hp or 0) < DefendForecastRules.CONTEST_MIN_HP then
		return false, "hp"
	end
	if s.on then
		if ours < DefendForecastRules.CONTEST_OURS then
			return false, "alone"
		end
		if theirs > ours then
			return false, "outnumbered"
		end
		return true, "kept"
	end
	if s.offAgo ~= nil and s.offAgo < DefendForecastRules.CONTEST_RETRY then
		return false, "retry"
	end
	if ours < DefendForecastRules.CONTEST_OURS then
		return false, "alone"
	end
	if ours >= theirs then
		return true, "even"
	end
	return false, "outnumbered"
end

-- The most of a list of samples { at, n } within CONTEST_PEAK seconds of now; drops the older ones from the list.
function DefendForecastRules.Peak(samples, now)
	local most = 0
	for index = #samples, 1, -1 do
		local sample = samples[index]
		if now - sample.at > DefendForecastRules.CONTEST_PEAK then
			table.remove(samples, index)
		elseif sample.n > most then
			most = sample.n
		end
	end
	return most
end

-- Why a sent bot is not at its tower (more than ABSENT_DIST from it) ABSENT_AFTER seconds after it was sent. Game 132:
-- 3 of 16 forecast-check lines with sent>=1 had ours=0. Dire top T1 t=773: Bex, Keeper and Huskar were sent at eta=3
-- (a TP ready), never teleported, walked 7-8k, and Bex took a rune on the way; Dire mid T1 t=1576: Bex's TP went to the
-- bottom T1 (fountain TP out). s:
--   channeling  in a channel (its TP)
--   defending   its mode is the forecast lane's defend mode
--   tpAtSend    a TP was ready when it was sent; tpNow: one is ready now
-- Returns "channel" | "mode" (another mode won) | "tp-unused" (a TP ready then and now, not used) | "tp-spent" (its TP
-- is spent and it is still far: a TP to another place) | "walk" (no TP when sent: still walking).
DefendForecastRules.ABSENT_AFTER = 10
DefendForecastRules.ABSENT_DIST = 1600
function DefendForecastRules.AbsentWhy(s)
	if s.channeling then
		return "channel"
	end
	if not s.defending then
		return "mode"
	end
	if s.tpAtSend and s.tpNow then
		return "tp-unused"
	end
	if s.tpAtSend then
		return "tp-spent"
	end
	return "walk"
end

-- Live game on build 38657b6 (Dire, 10:01-11:20; maintainer: "min 10-11 bex walk back and forth between t1 bottom and
-- t1 mid"). Two Radiant heroes with a wave at Dire's bottom T1 (`why=wave enemies=2 theirTake=16`); Huskar was
-- retreating and Keeper warding, so Bex (mid) was the nearest free bot at eta=3 (a TP in its bag, 7189 away). It never
-- teleported (`forecast-absent why=tp-unused tp=true/true`, no `defend-tp-try` line): the defend TP rule TPs only a bot
-- far off the defended lane's path, which a mid laner never is. It walked 30s, the two left (`forecast-end why=gone
-- hit=false`), it walked back to mid, and was sent again at t=648 (5152 away) and t=680. The tower was never hit.
--
-- TpCounts: the arrival time may count the TP only where it is used. A sent bot more than TP_SENT_DIST from the tower
-- TPs to it (the defend TP rule asks DefendForecast.SentTpSpot); nearer, it walks. TP_SENT_DIST is the defend TP rule's
-- own minimum TP distance (tpDistance 5500 - 500, ability_item_usage_generic.lua). The arrival time counts the TP only
-- past TP_COUNT_DIST, a little farther: a bot sent from just over TP_SENT_DIST may walk under it before its TP think
-- runs, and then walks the rest (the second send above was from 5239).
DefendForecastRules.TP_SENT_DIST = 5000
DefendForecastRules.TP_COUNT_DIST = 5500
function DefendForecastRules.TpCounts(tpReady, dist)
	return tpReady == true and (dist or 0) > DefendForecastRules.TP_COUNT_DIST
end

-- ResendLeft: a bot sent from another lane whose forecast ended with no hit on the tower (why=gone, hit=false) is not
-- sent to that tower again for RESEND_HOLD seconds, unless the threat grew: more enemy heroes than at the end, the tower
-- hit in this forecast, or its HP down by RESEND_HP_DROP or more since the end. block: { lane, tier, at, enemies, hp }
-- (nil: none). Returns the seconds left, or nil when the bot may be sent.
DefendForecastRules.RESEND_HOLD = 60
DefendForecastRules.RESEND_HP_DROP = 0.02
function DefendForecastRules.ResendLeft(block, lane, tier, enemies, hp, hit, now)
	if block == nil or block.lane ~= lane or block.tier ~= tier or hit then
		return nil
	end
	local left = DefendForecastRules.RESEND_HOLD - (now - (block.at or -math.huge))
	if left <= 0 then
		return nil
	end
	if (enemies or 0) > (block.enemies or 0) then
		return nil
	end
	if hp ~= nil and block.hp ~= nil and hp <= block.hp - DefendForecastRules.RESEND_HP_DROP then
		return nil
	end
	return left
end
-- Which ended forecast blocks a re-send: it ended because the enemies left or died (gone, dead), its tower was not hit,
-- and the bot was sent from another lane (its assigned lane is not the forecast lane).
function DefendForecastRules.BlocksResend(why, hit, offLane)
	return (why == "gone" or why == "dead") and not hit and offLane == true
end

-- LaneOwnFirst: until LANE_OWN_END, a T1 forecast against LANE_OWN_ENEMIES or fewer heroes (a wave with a lane's
-- heroes) is that lane's own job. A bot from another lane is not sent while one of the lane's own bots is alive and near
-- (within LANE_OWN_NEAR of the tower, or arriving on foot no later than this bot), unless the tower is already hit. A
-- lane bot that is not free (retreating, warding) still counts: it is back before a mid laner walks over. s:
--   now, tier, enemies, hit   the game time, the forecast tier, its enemy heroes, the tower lost HP in this forecast
--   ownLane                   this bot's assigned lane is the forecast lane
--   eta                       this bot's arrival time
--   own                       the lane's own bots alive: { dist, eta } (eta on foot)
-- Returns true when this bot is held back, and the nearest own bot's index.
DefendForecastRules.LANE_OWN_END = 720
DefendForecastRules.LANE_OWN_ENEMIES = 2
DefendForecastRules.LANE_OWN_NEAR = 3000
function DefendForecastRules.LaneOwnFirst(s)
	if
		s.ownLane
		or s.hit
		or (s.now or math.huge) >= DefendForecastRules.LANE_OWN_END
		or s.tier ~= 1
		or (s.enemies or 0) > DefendForecastRules.LANE_OWN_ENEMIES
	then
		return false, nil
	end
	local bestIndex, bestDist = nil, math.huge
	for i, o in ipairs(s.own or {}) do
		local dist = o.dist or math.huge
		local near = dist <= DefendForecastRules.LANE_OWN_NEAR or (o.eta ~= nil and s.eta ~= nil and o.eta <= s.eta)
		if near and dist < bestDist then
			bestIndex, bestDist = i, dist
		end
	end
	return bestIndex ~= nil, bestIndex
end

-- TeamPreDefend: the team is pre-defending. This needs a pre-defend trade and a sent bot whose defend lift holds on
-- the forecast lane, read within LIFT_FRESH seconds, with the forecast itself read within LIFT_FRESH seconds too. A
-- forecast whose every sent bot is refused (forecast-skip) does not count, and neither does a given-up tower. The
-- strength push reads it: no new window (StrengthRules.Decide, why=pre-defend). A running window ended for it too
-- until the decision of 2026-12-25 (#405): now it goes on without the sent bots (StrengthRules.EndWhy sentOff). s:
--   lane, decision, age      the team's forecast lane, its trade, seconds since it was read (nil lane: none)
--   liftLane, liftAge        the lane of the last lift, seconds since it (nil: none)
DefendForecastRules.LIFT_FRESH = 2
function DefendForecastRules.TeamPreDefend(s)
	return s ~= nil
		and s.lane ~= nil
		and s.decision == "pre-defend"
		and (s.age or math.huge) <= DefendForecastRules.LIFT_FRESH
		and s.liftLane == s.lane
		and (s.liftAge or math.huge) <= DefendForecastRules.LIFT_FRESH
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

-- The objective hold (maintainer 2026-12-28, Q18: "we should measure the creep wave power (how many creeps/siege, do
-- the wave has visible enemy hero) and decide whether to send a defender or let our creep wave handle it based on the
-- roshan remaining kill time"; Q25: "same as point [18], check for creep wave power"). Game 279 at 37:04 (t=2224): all
-- five Radiant bots were on the Tormentor call (`order=go here=4/5`) when 10 creeps with no hero pushed our mid T3
-- (`base-assign lane=mid wave=10 ours=6 heroes=0 why=pushed`). The base assignment gave the rim to Magnus, then Sniper,
-- then Invoker (`base-desire ... 0.00->0.85 why=base-assign was=roshan-tormentor`); they TP'd home and the take fell
-- apart (`give-up why=declined`). The read (bots/lib/systems/objective_hold.lua) compares two times:
--   WaveCostTime       how long the wave needs to take the building it walks at, against what defends it
--   ObjectiveKillTime  how long the hitters need to kill Roshan / the Tormentor
-- and ObjectiveHold keeps the objective's bots on it when the wave has no visible hero and the objective dies first.

-- A lane creep's kind from its unit name (npc_units.txt: npc_dota_creep_<team>_melee / _ranged, npc_dota_<team>_siege,
-- the _upgraded (super) and _upgraded_mega (mega) creeps after barracks fall). "melee" | "ranged" | "siege" | "super" |
-- "mega".
function DefendForecastRules.CreepKind(name)
	name = name or ""
	if string.find(name, "siege", 1, true) ~= nil then
		return "siege"
	end
	if string.find(name, "upgraded_mega", 1, true) ~= nil then
		return "mega"
	end
	if string.find(name, "upgraded", 1, true) ~= nil then
		return "super"
	end
	if string.find(name, "ranged", 1, true) ~= nil then
		return "ranged"
	end
	return "melee"
end

-- Seconds until a creep wave takes the building it walks at, or math.huge when the read says it never does. s:
--   walk        seconds until the wave is in attack range of the building
--   creepHp     the wave's HP, all creeps
--   buildingDps the wave's damage per second on the building (after the building's armor)
--   rawDps      the wave's damage per second before armor (what it does to our creeps)
--   buildingHp  the building's HP now
--   towerDps    the damage per second of our towers in reach of the building, on the creeps (0 for a barracks alone)
--   oursHp      our lane creeps' HP at the building; oursDps their damage per second
-- The model (choices, logged on every objective-hold line so a game can judge it):
--   1. Our creeps take the wave's hits first: for oursHp / rawDps seconds (at most until the wave is dead) the building
--      takes nothing, while the tower and our creeps (half their damage on average: they die during it) hit the wave.
--   2. Then the wave's damage falls as the tower kills its creeps one by one (straight down from its full value to 0
--      over the time the tower needs for the wave's HP), so the building takes buildingDps * clear / 2 in all. A wave
--      that does not reach buildingHp that way never takes it.
function DefendForecastRules.WaveCostTime(s)
	local walk = math.max(0, s.walk or 0)
	local creepHp = math.max(0, s.creepHp or 0)
	local hit = math.max(0, s.buildingDps or 0)
	local buildingHp = math.max(1, s.buildingHp or 1)
	if creepHp <= 0 or hit <= 0 then
		return math.huge
	end
	local tower = math.max(0, s.towerDps or 0)
	local absorb = 0
	local left = creepHp
	local oursHp = math.max(0, s.oursHp or 0)
	local rawDps = math.max(0, s.rawDps or 0)
	if oursHp > 0 and rawDps > 0 then
		local defence = tower + math.max(0, s.oursDps or 0) / 2
		absorb = oursHp / rawDps
		if defence > 0 then
			absorb = math.min(absorb, creepHp / defence)
		end
		left = creepHp - defence * absorb
		if left <= 0 then
			return math.huge
		end
	end
	local waveHit = hit * left / creepHp
	if tower <= 0 then
		return walk + absorb + buildingHp / waveHit
	end
	local clear = left / tower
	local total = waveHit * clear / 2
	if total < buildingHp then
		return math.huge
	end
	local fall = clear * (1 - math.sqrt(math.max(0, 1 - 2 * buildingHp / (waveHit * clear))))
	return walk + absorb + fall
end

-- Seconds until the hitters take pool (Roshan's HP, the Tormentor's shield) down to 0, or math.huge when they never do.
-- hitters: { { eta = seconds until it hits, dps = its damage per second on the objective }, ... }; regen: the
-- objective's HP (shield) regained per second. Each hitter starts on its eta.
function DefendForecastRules.ObjectiveKillTime(pool, regen, hitters)
	local left = math.max(0, pool or 0)
	if left <= 0 then
		return 0
	end
	regen = math.max(0, regen or 0)
	local list = {}
	for _, hitter in ipairs(hitters or {}) do
		if (hitter.dps or 0) > 0 then
			list[#list + 1] = { eta = math.max(0, hitter.eta or 0), dps = hitter.dps }
		end
	end
	table.sort(list, function(a, b)
		return a.eta < b.eta
	end)
	local now, rate = 0, 0
	for _, hitter in ipairs(list) do
		local span = hitter.eta - now
		local net = rate - regen
		if span > 0 then
			if net > 0 and net * span >= left then
				return now + left / net
			end
			left = math.min(math.max(0, pool), left - net * span)
		end
		now = math.max(now, hitter.eta)
		rate = rate + hitter.dps
	end
	local net = rate - regen
	if net <= 0 then
		return math.huge
	end
	return now + left / net
end

-- The kill time a hold compares (fresh: ObjectiveKillTime now; hitters: how many hit; now: game time; last: the
-- previous read of a held hold { finishAt, hitters }, nil when it was not held). The Tormentor's pool is its full
-- shield on every read (its shield left cannot be read), so its fresh kill time never counts down while the wave's
-- cost does: a held take would be dropped halfway. While held, the finish time stamped when the hold started is kept
-- (fewer hitters than then, or more than OBJECTIVE_OVERDUE seconds past it, start from the fresh read again).
-- Returns the kill time to use and the finish time to keep (nil, nil when fresh is nil).
DefendForecastRules.OBJECTIVE_OVERDUE = 10
function DefendForecastRules.HoldKill(fresh, hitters, now, last)
	if fresh == nil then
		return nil, nil
	end
	if last ~= nil and last.finishAt ~= nil and (hitters or 0) >= (last.hitters or 0) then
		local left = last.finishAt - now
		if left >= -DefendForecastRules.OBJECTIVE_OVERDUE then
			return math.max(0, left), last.finishAt
		end
	end
	return fresh, now + fresh
end

-- Keep the objective's bots on it? s: { heroes = visible enemy heroes with the wave, creeps = the wave's creeps,
-- kill = the kill time (HoldKill; nil: unknown), cost = WaveCostTime, held = this objective held for this wave on the
-- last read }. Returns hold, why:
--   false "no-wave"   no creep read at the spot (a radius that misses the wave must not read as a harmless one)
--   false "heroes"    an enemy hero is with the wave (the defence as today)
--   false "unknown"   the kill time could not be read (the objective unseen, no hitter): as today
--   false "slow-take" the take needs more than OBJECTIVE_HOLD_MAX seconds: too far ahead to trust
--   false "wave-first" the wave takes the building first (kill + OBJECTIVE_HOLD_MARGIN over the cost; a held objective
--                     keeps holding until kill passes the cost itself, so the verdict does not flip every second)
--   true  "hold"      the objective dies before the wave takes a building
-- OBJECTIVE_HOLD_MARGIN (5 s) and OBJECTIVE_HOLD_MAX (60 s, the Roshan mode's own longest kill time) are choices.
DefendForecastRules.OBJECTIVE_HOLD_MARGIN = 5
DefendForecastRules.OBJECTIVE_HOLD_MAX = 60
function DefendForecastRules.ObjectiveHold(s)
	if (s.creeps or 0) <= 0 then
		return false, "no-wave"
	end
	if (s.heroes or 0) > 0 then
		return false, "heroes"
	end
	local kill = s.kill
	if kill == nil then
		return false, "unknown"
	end
	if kill > DefendForecastRules.OBJECTIVE_HOLD_MAX then
		return false, "slow-take"
	end
	local cost = s.cost or math.huge
	local margin = s.held and 0 or DefendForecastRules.OBJECTIVE_HOLD_MARGIN
	if kill + margin > cost then
		return false, "wave-first"
	end
	return true, "hold"
end

return DefendForecastRules
