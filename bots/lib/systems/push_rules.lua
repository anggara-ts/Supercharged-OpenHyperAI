-- Shared bot system: pure push / Roshan team rules (no bot API calls), so they can be tested with real numbers.
-- Used by bots/lib/systems/push.lua, bots/lib/systems/kill_window.lua and mode_roshan_generic.lua (#12).
local PushRules = {}
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

-- Respawn seconds of a dead enemy at `level`, from what our own heroes' deaths showed (learned[level] = seconds,
-- the same rules hold for both teams). Enemy heroes can't be asked: GetRespawnTime() on an enemy handle never
-- answered (games 066/067: all 50+ enemy deaths logged `respawn=30s known=false`), so the window used a flat 30s
-- while late-game respawns ran 70-125s (own deaths, `[SHy-DEATH] ... respawned=`), and Roshan calls were dropped
-- as window-short. Nearest learned level wins (ties: the higher one); nothing learned or no level: `default`. A value
-- learned at a lower level never goes under `default` (early samples of 12-20s must not shorten a level-20 window).
-- Returns seconds, source ("learned" or "default"), level used.
function PushRules.RespawnEstimate(learned, level, default)
	if type(learned) ~= "table" or type(level) ~= "number" or level < 1 then
		return default, "default", nil
	end
	local bestLevel, bestGap = nil, nil
	for knownLevel, seconds in pairs(learned) do
		if type(knownLevel) == "number" and type(seconds) == "number" and seconds > 0 then
			local gap = math.abs(knownLevel - level)
			if bestGap == nil or gap < bestGap or gap == bestGap and knownLevel > bestLevel then
				bestLevel, bestGap = knownLevel, gap
			end
		end
	end
	if bestLevel == nil then
		return default, "default", nil
	end
	if bestLevel < level then
		return math.max(learned[bestLevel], default or 0), "learned", bestLevel
	end
	return learned[bestLevel], "learned", bestLevel
end

-- The Roshan wait's clock for an enemy whose respawn is an estimate (push.lua Push.RoshanWaitsForBaseTargetRaw, #87
-- game 433 t=3064): a respawn learned at his level or up to RESPAWN_LOW_GAP levels below, the nearest one; nil when
-- there is none (the wait then reads RespawnEstimate's answer). RespawnEstimate takes the nearest level either way
-- and a tie goes up, so it can run long: Sand King died at level 17 with 16 and 18 learned, the estimate read 65 s
-- (level 18) and he was back in 54 s, while the wait still held the push for an 11 s take with 19 s on its clock.
-- A respawn does not get shorter as the level rises (own deaths' GetRespawnTime by level, games 314 and 402: 12:44,
-- 13:46, 14:48, 15:50, 16:52, 17:54, 19:70, 20:75), so a sample at or below his level does not run long; a respawn
-- talent or an extra-time debuff on him is not read (unverified). The window's count keeps RespawnEstimate.
PushRules.RESPAWN_LOW_GAP = 2
function PushRules.RespawnLowerBound(learned, level, maxGap)
	if type(learned) ~= "table" or type(level) ~= "number" or level < 1 then
		return nil, nil
	end
	local gap = maxGap or PushRules.RESPAWN_LOW_GAP
	local bestLevel = nil
	for knownLevel, seconds in pairs(learned) do
		if
			type(knownLevel) == "number"
			and type(seconds) == "number"
			and seconds > 0
			and knownLevel <= level
			and level - knownLevel <= gap
			and (bestLevel == nil or knownLevel > bestLevel)
		then
			bestLevel = knownLevel
		end
	end
	if bestLevel == nil then
		return nil, nil
	end
	return learned[bestLevel], bestLevel
end

-- Advantage window (#12, maintainer 2026-11-21: "when a team picks aegis, raise the push desire as long as our base
-- is not being pushed" and "5 enemies death also should affect push desire"). One rule:
--   s.aegis        our team holds the Aegis
--   s.alliesAlive  our heroes alive
--   s.enemiesAlive enemy heroes alive
--   s.dead         enemy heroes dead with more than 5s of respawn left
--   s.deadLong     enemy heroes dead with 20s+ of respawn left
--   s.baseThreat   enemy heroes on our high ground / at our Ancient, or 2+ enemy creeps at our Ancient
--   s.now          DotaTime() (optional): no window before the horn
--   s.enemyHeroes  how many heroes the enemy team has, dead ones included (optional): no window without any
-- Returns desire (nil when no window) and why.
--   every enemy dead: 0.9 (wipe); 3+ dead for 20s+: 0.9; 2+ dead with 4-5 of ours alive: 0.8;
--   Aegis with 4+ alive: 0.8 (0.85 on top of a dead window).
function PushRules.Advantage(s)
	if s == nil then
		return nil, "none"
	end
	if s.baseThreat then
		return nil, "base-threat"
	end
	-- Before the horn, or before the enemy heroes are in the game, "no enemy alive" is not a wipe (#12, game 088:
	-- t=-88 radiant advantage-start why=wipe dead=0 alive=1/0).
	if s.now ~= nil and s.now < 0 then
		return nil, "pre-horn"
	end
	if s.enemyHeroes ~= nil and s.enemyHeroes < 1 then
		return nil, "no-enemy-heroes"
	end
	local alliesAlive = s.alliesAlive or 0
	local enemiesAlive = s.enemiesAlive or 5
	local desire, why = nil, "none"
	if alliesAlive >= 1 and enemiesAlive == 0 then
		desire, why = 0.9, "wipe"
	elseif (s.deadLong or 0) >= 3 and alliesAlive > enemiesAlive then
		desire, why = 0.9, "dead3"
	elseif (s.dead or 0) >= 2 and alliesAlive >= 4 and alliesAlive > enemiesAlive then
		desire, why = 0.8, "dead2"
	end
	if s.aegis and alliesAlive >= 4 then
		if desire == nil then
			desire, why = 0.8, "aegis"
		else
			desire, why = math.max(desire, 0.85), why .. "+aegis"
		end
	end
	return desire, why
end

-- An Aegis-only window (why "aegis" with no enemy dead) does not go up their high ground (game 106 fix A.3, 22:12:
-- `advantage-start why=aegis dead=0 alive=5/5` on Dire's mid T3 with Sniper at 0.08 and Death Prophet at 0.34; at 22:58
-- four Dire arrived, Earth Spirit, Viper and Dark Willow died and Dire lost nobody). s.why: PushRules.Advantage's why;
-- s.dead: enemy heroes dead now (one dead lets the window go, as the plan says; "aegis" alone also covers one dead);
-- s.targetHg: the window's target (or, before it picks one, every lane's next target) is a tier 3+ tower, a barracks or
-- the Ancient; s.allReady: every hero of ours alive, at AEGIS_HG_READY_HP or more and within AEGIS_HG_GROUP of their
-- centre (the caller latches a pass for the rest of that window); s.held: this window was already skipped for it (kept
-- while the Aegis-only reason lasts, so the window does not start and end every read). Returns true when no window
-- opens: the strength push's own gates decide the high ground. AEGIS_HG_READY_HP is the plan's 50%; AEGIS_HG_GROUP is
-- a choice.
PushRules.AEGIS_HG_READY_HP = 0.5
PushRules.AEGIS_HG_GROUP = 2000
function PushRules.AegisHighGroundSkip(s)
	if s.why ~= "aegis" or (s.dead or 0) > 0 or s.allReady then
		return false
	end
	return s.held == true or s.targetHg == true
end

-- A dead2 / dead3 window up their high ground needs a ready team and the time to get there (#12, game 122 25:09:
-- `dire advantage-start why=dead2 respawnLeft=22` on Radiant's mid T3 with Huskar at 0.27 and Keeper at 0.34 HP; TA and
-- Dazzle chased Viper and Sniper to the Ancient and Dire lost 5 for 2; every Dire window that game took the mid T3).
-- Only the Aegis-only window had a high-ground check (AegisHighGroundSkip). Used for each target the window may take.
--   s.why          PushRules.Advantage's why (dead2 / dead3, also with +aegis; wipe, aegis and keep are not checked)
--   s.targetHg     the target is a tier 3+ tower, a barracks or the Ancient
--   s.alive        our heroes alive (the dead window's own numbers rule already asks 4+ for dead2, more than theirs for
--                  dead3, so the dead are not counted against readiness)
--   s.avgHp        their average HP ratio; s.minHp the lowest one
--   s.far          how many of them stand more than AEGIS_HG_GROUP from the group's centre
--   s.eta          the group's walk to the target (PushRules.GroupEta), seconds
--   s.respawnLeft  seconds while 2+ of theirs stay dead (push.lua: KillWindow.NthLongestLeft(2); nil: not checked)
-- Returns go, why: true "not-dead" | "outer" | "ready"; false "hg-not-ready" (average under DEAD_HG_AVG_HP, anyone
-- under DEAD_HG_MIN_HP, or not grouped) | "short-window" (respawnLeft < eta + DEAD_HG_TOWER_TIME). The 0.5 average is
-- the Aegis gate's 50%; 0.3, the 10s of tower time and the grouping are choices (the plan's numbers), not game data.
PushRules.DEAD_HG_AVG_HP = 0.5
PushRules.DEAD_HG_MIN_HP = 0.3
PushRules.DEAD_HG_TOWER_TIME = 10
-- After the gate ended a running window, no new one for this many seconds (push.lua Push.DeadHgRead).
PushRules.DEAD_HG_RECHECK = 5
-- Is a group ready for their high ground? s.alive (heroes counted, at least 1), s.avgHp at least DEAD_HG_AVG_HP,
-- s.minHp at least DEAD_HG_MIN_HP, s.far 0 (nobody more than AEGIS_HG_GROUP from the group's centre). Shared by the dead
-- window (DeadWindowTarget) and the ordinary push's high-ground go (push.lua Push.HgReadyRead, game 122 second task).
-- Returns ready, why ("ready" | "hg-not-ready").
function PushRules.HgReady(s)
	if
		(s.alive or 0) < 1
		or (s.avgHp or 0) < PushRules.DEAD_HG_AVG_HP
		or (s.minHp or 0) < PushRules.DEAD_HG_MIN_HP
		or (s.far or 0) > 0
	then
		return false, "hg-not-ready"
	end
	return true, "ready"
end
-- After the ordinary push's go was refused, the hold lasts at least this many seconds (no go / hold flip as HP regens
-- around a limit; push.lua Push.HgReadyRead).
PushRules.HG_READY_HOLD = 5
-- Who the ordinary push's ready read counts (push.lua Push.HgReadyRead): a human teammate more than AEGIS_HG_GROUP from
-- the centre of the bots at the front is left out (#87 / #327 item 62, the maintainer's decision of 2026-12-29, Q7 /
-- Q18: "high-ground wait: correct, don't count for human far away"). Game 314 t=2915-2954: three bots held at the mid
-- rim on `hg-ready-hold ... far=1` for the human, split-pushing another lane. The bots then decide by their own numbers;
-- a far bot still counts (and holds the go) as before. With no bot in the read everybody is kept. xs, ys: the members'
-- coordinates, humans[i]: true for a human. Returns keep (keep[i] true: counted) and apart (each member's distance to the
-- bots' centre, nil without bots).
function PushRules.HgReadyKeep(xs, ys, humans)
	local keep, apart = {}, {}
	local bx, by, bots = 0, 0, 0
	for i = 1, #xs do
		keep[i] = true
		if not humans[i] then
			bx, by, bots = bx + xs[i], by + ys[i], bots + 1
		end
	end
	if bots == 0 then
		return keep, apart
	end
	bx, by = bx / bots, by / bots
	for i = 1, #xs do
		apart[i] = math.sqrt((xs[i] - bx) ^ 2 + (ys[i] - by) ^ 2)
		if humans[i] and apart[i] > PushRules.AEGIS_HG_GROUP then
			keep[i] = false
		end
	end
	return keep, apart
end
function PushRules.IsDeadWindow(why)
	local head = string.sub(tostring(why or ""), 1, 5)
	return head == "dead2" or head == "dead3"
end
function PushRules.DeadWindowTarget(s)
	if not PushRules.IsDeadWindow(s.why) then
		return true, "not-dead"
	end
	if not s.targetHg then
		return true, "outer"
	end
	-- Our heroes already at the target, in a long or restarted window (PushRules.HereGoes).
	if PushRules.HereGoes(s) then
		return true, "here"
	end
	if not PushRules.HgReady(s) then
		return false, "hg-not-ready"
	end
	if s.respawnLeft ~= nil and s.respawnLeft < (s.eta or 0) + PushRules.DEAD_HG_TOWER_TIME then
		return false, "short-window"
	end
	return true, "ready"
end

-- The group's walk to a target: the mean over `members` ({ x =, y =, speed = }) of the distance past GROUP_ETA_REACH
-- (about a tower's attack range: the hitting distance) over the hero's move speed (at least 200). Seconds; 0 with no
-- member.
PushRules.GROUP_ETA_REACH = 700
function PushRules.GroupEta(members, x, y)
	local total, n = 0, 0
	for _, member in ipairs(members or {}) do
		local distance = math.sqrt((member.x - x) ^ 2 + (member.y - y) ^ 2)
		total = total + math.max(0, distance - PushRules.GROUP_ETA_REACH) / math.max(200, member.speed or 0)
		n = n + 1
	end
	return n > 0 and total / n or 0
end

-- A window's target within reach (#12, game 132 t=2169-2218): Dire's five died at t=2162-2168 and Radiant's window
-- (`advantage-start why=dead3 dead=5 respawnLeft=40`) picked Dire's top T2 (about -660,5950) while Radiant stood at
-- its own top T3 (-6500,-3150), about 10,800 away in a straight line and more along the lane. Nobody TP'd
-- (`wipe-tp-hold`), the window ended at t=2218 and no building took a hit. The lane pick (push.lua
-- Push.WhichLaneToPush) weighs distances but not the clock.
-- RouteEta: one hero's time to a target, walking or by TP then walking. walkDist: hero to target; tpDist: our nearest
-- TP spot to the target (nil: none); straight lines, times WINDOW_PATH_FACTOR (the lanes bend: top lane from our T3 to
-- their T2 is an L, about 1.3x the straight line). The TP route counts only when it saves WINDOW_TP_GAIN of walking.
-- TP_CHANNEL_SECONDS: item_tpscroll AbilityChannelTime 3.0 (scripts/npc/items.txt, game data 2026-12-11); the extra
-- seconds for the cast and the TP rule's turn, the path factor and the gain are choices. Returns seconds, "walk"|"tp".
PushRules.TP_CHANNEL_SECONDS = 3.0
PushRules.WINDOW_TP_EXTRA = 2
PushRules.WINDOW_TP_GAIN = 3000
PushRules.WINDOW_PATH_FACTOR = 1.25
function PushRules.RouteEta(walkDist, tpDist, speed)
	local pace = math.max(200, speed or 0)
	local walk = math.max(0, walkDist * PushRules.WINDOW_PATH_FACTOR - PushRules.GROUP_ETA_REACH) / pace
	if tpDist == nil or walkDist - tpDist < PushRules.WINDOW_TP_GAIN then
		return walk, "walk"
	end
	local tp = PushRules.TP_CHANNEL_SECONDS
		+ PushRules.WINDOW_TP_EXTRA
		+ math.max(0, tpDist * PushRules.WINDOW_PATH_FACTOR - PushRules.GROUP_ETA_REACH) / pace
	if tp < walk then
		return tp, "tp"
	end
	return walk, "walk"
end
-- The window TP's landing and go / walk (live game 190, 58:50: `tpscroll why=window-tp:tower_mid from=-5073,-4575
-- to=-3592,-171`, `tp-landing building=#DOTA_OutpostName_South`; three heroes TP'd from our base to an outpost west
-- of mid for the mid ranged barracks and walked back to the mid lane). Fu.GetNearbyLocationToTp picks the spot by the
-- straight line, which favours an outpost off the lane. Now each spot is scored by the walk to the target along the
-- lane (Push.LanePathDist): the walk from the spot to the lane (OFF_LANE_FACTOR: jungle paths bend, a choice), the lane
-- itself between the two points, and the target's own distance from the lane.
--   LanePathCost(offFrom, along, offTo): that walk in units.
--   WindowTpLandingPick(cands): cands = { { kind = "tower"|"outpost"|"fountain", cost = } }; the cheapest lane spot (a
--     tower or the fountain), an outpost only when it beats that by WINDOW_TP_OUTPOST_MARGIN (a lane push walks the lane,
--     so an outpost is taken only when it is clearly better). Returns the index (nil: no candidate) and why:
--     lane | outpost.
--   WindowTpDecision(walkSecs, tpSecs): "faster" when the TP route (channel + cast + walk from the landing) is at least
--     WINDOW_TP_MIN_SAVE seconds faster than walking, else "walk".
PushRules.OFF_LANE_FACTOR = 1.5
PushRules.WINDOW_TP_OUTPOST_MARGIN = 1500
PushRules.WINDOW_TP_MIN_SAVE = 5
function PushRules.LanePathCost(offFrom, along, offTo)
	return (offFrom or 0) * PushRules.OFF_LANE_FACTOR + (along or 0) + (offTo or 0) * PushRules.OFF_LANE_FACTOR
end
function PushRules.WindowTpLandingPick(cands)
	local laneBest, laneCost, outBest, outCost = nil, math.huge, nil, math.huge
	for i, c in ipairs(cands or {}) do
		if c.cost ~= nil then
			if c.kind == "outpost" then
				if c.cost < outCost then
					outBest, outCost = i, c.cost
				end
			elseif c.cost < laneCost then
				laneBest, laneCost = i, c.cost
			end
		end
	end
	if outBest ~= nil and outCost + PushRules.WINDOW_TP_OUTPOST_MARGIN < laneCost then
		return outBest, "outpost"
	end
	if laneBest ~= nil then
		return laneBest, "lane"
	end
	return outBest, outBest ~= nil and "outpost" or nil
end
function PushRules.WindowTpDecision(walkSecs, tpSecs)
	if walkSecs == nil or tpSecs == nil then
		return "walk"
	end
	if tpSecs + PushRules.WINDOW_TP_MIN_SAVE <= walkSecs then
		return "faster"
	end
	return "walk"
end
-- What keeps a "faster" window TP from going out (games 191-192: `window-tp why=faster` 9 times with no
-- `tpscroll why=window-tp` after it; Jakiro's at t=1096 came 6s after his heal-trip TP). s = { hasTp (a TP scroll or
-- Boots of Travel), tpReady (castable now), now, holdUntil (bot._noTpUntil), enemiesNear (enemy heroes within 1600: the
-- TP rule's push branch needs none), pushMode (the bot's active mode is a push) }. Returns nil (it can go) or why:
-- no-scroll | cd | hold | enemies | mode. "mode" is the only one where the route is still offered: the TP goes once the
-- push mode is active.
function PushRules.WindowTpBlock(s)
	if not s.hasTp then
		return "no-scroll"
	end
	if not s.tpReady then
		return "cd"
	end
	if (s.now or 0) < (s.holdUntil or -math.huge) then
		return "hold"
	end
	if (s.enemiesNear or 0) > 0 then
		return "enemies"
	end
	if not s.pushMode then
		return "mode"
	end
	return nil
end
-- Barracks names (live game 190, 59:00): the unit names are npc_dota_badguys_range_rax_mid and
-- npc_dota_badguys_melee_rax_mid ("range", not "ranged"). push.lua matched "ranged", so a ranged barracks fell to the
-- default building cost 2 and a T4 (1.8) beat it: Sniper and Drow Ranger hit badguys_tower4 at 59:47 while
-- badguys_range_rax_mid stood (`step=hit-target target=badguys_tower4`).
function PushRules.IsRangedBarracksName(name)
	return type(name) == "string"
		and string.find(name, "rax", 1, true) ~= nil
		and string.find(name, "range", 1, true) ~= nil
end
function PushRules.IsMeleeBarracksName(name)
	return type(name) == "string"
		and string.find(name, "rax", 1, true) ~= nil
		and string.find(name, "melee", 1, true) ~= nil
end
-- The group's time to a target: the mean RouteEta over `members` ({ x =, y =, speed = }), and how many of them take the
-- TP route. 0, 0 with no member.
function PushRules.GroupRouteEta(members, x, y, tpDist)
	local total, n, tpCount = 0, 0, 0
	for _, member in ipairs(members or {}) do
		local eta, route = PushRules.RouteEta(math.sqrt((member.x - x) ^ 2 + (member.y - y) ^ 2), tpDist, member.speed)
		total, n = total + eta, n + 1
		if route == "tp" then
			tpCount = tpCount + 1
		end
	end
	return n > 0 and total / n or 0, tpCount
end
-- The window's lane by the clock: s.pick (the lane Push.WhichLaneToPush chose), s.left (seconds the window has: while
-- 2+ of theirs stay dead, else to the first respawn; nil: unknown), s.lanes ({ [lane] = { eta =, hold = } }: eta is
-- GroupRouteEta to that lane's next building, hold the window hold's own answer for it, Push.WindowHoldAnswers).
-- hold = "fits" or "reach" decides the lane: the hold (PR #550) drops a window on a tower it does not reach in the
-- second the lane is picked, whatever the clock says (#87 item 211; game 246: `window-reach why=fits|reach` and
-- `window-drop why=reach` in the same second five times, e.g. t=1228 the mid T2, eta 18 + 10 against left 30, but
-- fallSecs=212.6 against half of left 26). With any other answer, or none (a T3 or deeper, one of ours at the tower, a
-- build without that hold), a lane fits when its eta + DEAD_HG_TOWER_TIME is within left.
-- A lane with refused = true (the high-ground gate does not let the window go there, push.lua Push.WindowReachGate)
-- never replaces the pick.
-- Returns lane, why: the pick when it fits ("fits"), or the fastest lane that fits instead ("reach"). No lane fits:
-- "none-fits" with the lane the clock alone gives, as before the hold's answer (the pick, or the fastest lane within
-- left; the hold is dropped on it and read again: game 246 t=1331 and 1341, and the mid T2 fell at t=1352). The clock
-- or the pick's eta is unknown: the pick ("no-clock" / "no-eta").
function PushRules.WindowReachLane(s)
	if s.left == nil then
		return s.pick, "no-clock"
	end
	local lanes = s.lanes or {}
	local picked = lanes[s.pick]
	if picked == nil or picked.eta == nil then
		return s.pick, "no-eta"
	end
	local function clockFits(info)
		return info.eta + PushRules.DEAD_HG_TOWER_TIME <= s.left
	end
	local function holdFits(info)
		if info.hold == "fits" or info.hold == "reach" then
			return info.hold == "fits"
		end
		return clockFits(info)
	end
	-- The pick when the test passes it, else the fastest lane it passes (nil: none).
	local function choose(test)
		if test(picked) then
			return s.pick
		end
		local best, bestEta = nil, math.huge
		for lane = 1, 3 do
			local info = lanes[lane]
			if info ~= nil and info.eta ~= nil and not info.refused and info.eta < bestEta and test(info) then
				best, bestEta = lane, info.eta
			end
		end
		return best
	end
	local lane = choose(holdFits)
	if lane ~= nil then
		return lane, lane == s.pick and "fits" or "reach"
	end
	return choose(clockFits) or s.pick, "none-fits"
end
-- The wipe's TP hold (push.lua GetPushDesire, game 067: Clinkz and Death Prophet TP'd off Radiant's bottom T3 with all
-- five Radiant dead): a bot within WIPE_TP_HOLD_RANGE of our lane front keeps no TP. Not when that front sits in our
-- own half (game 132 t=2169-2218: the front was at our top T3 after Dire's push, the target across the map, and the
-- hold kept every TP). s.frontDist (bot to our lane front), s.frontOwnHalf. Returns hold, why: front-near, or far /
-- front-own-half.
PushRules.WIPE_TP_HOLD_RANGE = 3000
function PushRules.WipeTpHold(s)
	if (s.frontDist or math.huge) >= PushRules.WIPE_TP_HOLD_RANGE then
		return false, "far"
	end
	if s.frontOwnHalf then
		return false, "front-own-half"
	end
	return true, "front-near"
end

-- The dead window's lane when its high-ground target does not go (game 122 fix): among `lanes` ({ [lane] = { go =,
-- dist = } }, dist from the group's centre to that lane's target), the nearest one that goes. nil when none goes (no
-- window).
function PushRules.DeadWindowLane(lanes)
	local best, bestDist = nil, math.huge
	for lane = 1, 3 do
		local info = lanes ~= nil and lanes[lane] or nil
		if info ~= nil and info.go and (best == nil or (info.dist or math.huge) < bestDist) then
			best, bestDist = lane, info.dist or math.huge
		end
	end
	return best
end

-- Do enemy creeps on our high ground (no enemy hero there) count as a base threat (game 104 fix 5)? Game 104 37:28 and
-- 37:32: `advantage-end why=base-threat baseHeroes=0 baseCreeps=true` with our Ancient at 1.00 and theirs at 0.49; the
-- team scattered and their fort fell only at 38:14. A running window (s.running: the advantage window, or a strength
-- push) keeps going while our Ancient is at BASE_CREEPS_KEEP_HP or more (s.ancientHp); the defence's base-assign still
-- sends a bot to the creeps. No window yet: the creeps still keep one from starting, except in a long dead window
-- (s.longDead, PushRules.LongDead; game 138 74:07-75:06: three Radiant heroes dead for 90s+, our Ancient at 1.00, and no
-- Dire window for 59s while 15-23 creeps stood at the top rim, `hgcreeps=` of [SHy-DEFEND]). Returns true when they count.
PushRules.BASE_CREEPS_KEEP_HP = 0.9
function PushRules.BaseCreepsEnd(s)
	if (s.running or s.longDead) and (s.ancientHp or 0) >= PushRules.BASE_CREEPS_KEEP_HP then
		return false
	end
	return true
end

-- Enemy creeps alone at our base with a defender on them do not end a running window (#405, game 256 90:45-91:07,
-- maintainer 2026-12-26 "go build"). Radiant's dead3 window ended at t=5445 (`advantage-end why=base-threat
-- baseHeroes=0 baseCreeps=true`, our Ancient under BASE_CREEPS_KEEP_HP) while Magnus already defended those creeps
-- (`push-yield why=split-defend`, `base-assign ... assigned=magnataur`); the four pushers walked to Roshan instead of the
-- mid barracks next to them. Read after BaseCreepsEnd, whatever our Ancient's HP.
--   heroes  enemy heroes on our high ground or at our Ancient (push.lua baseThreat.heroes)
--   rims    the base assignment's rims (defend.lua BaseAssignment, through DefendSplit.TeamRead): { why = RimThreat
--           reason or nil, heroes =, need = RimNeed, near = enemy creeps within the rim's wave radius, assigned = bots
--           assigned there }
-- A threatened rim with creeps there (near >= 1, or the Ancient hit) needs a bot assigned unless the defence needs none
-- there (need 0: the enemy-dead window cap of a later defence branch sends one bot to one rim and nobody to the others,
-- on purpose). An "early" rim whose wave has not come yet (near 0) does not count either way. A rim no longer
-- threatened (why nil) whose kept bot still fights its last creeps counts as defended (game 256 t=5455: base `wave=1
-- ... assigned=magnataur why=none`). Returns defended, why: true "creeps-defended"; false "heroes" (an enemy hero at our
-- base), "open" (creeps there and nobody on them) or "no-rim" (no rim with creeps has a defender: creeps the
-- assignment does not see).
function PushRules.BaseCreepsDefended(heroes, rims)
	if (heroes or 0) > 0 then
		return false, "heroes"
	end
	local defended = 0
	for _, rim in ipairs(rims or {}) do
		if rim.why ~= nil then
			if rim.why == "heroes" or (rim.heroes or 0) > 0 then
				return false, "heroes"
			end
			if (rim.near or 0) >= 1 or rim.why == "ancient-hit" then
				if (rim.assigned or 0) >= 1 then
					defended = defended + 1
				elseif (rim.need or 1) >= 1 then
					return false, "open"
				end
			end
		elseif (rim.heroes or 0) > 0 then
			return false, "heroes"
		elseif (rim.near or 0) >= 1 and (rim.assigned or 0) >= 1 then
			defended = defended + 1
		end
	end
	if defended == 0 then
		return false, "no-rim"
	end
	return true, "creeps-defended"
end
-- A defender moving between rims leaves one for a second (game 256 t=5446: `base-assign-move from=bot to=base`, the
-- bot rim's last 4 creeps with nobody for that read). The keep holds CREEPS_DEFENDED_GRACE seconds after the last
-- defended read (lastAt), so one such read does not end the window. A choice, not game data.
PushRules.CREEPS_DEFENDED_GRACE = 2
function PushRules.CreepsDefendedGrace(lastAt, now)
	return lastAt ~= nil and now ~= nil and now - lastAt >= 0 and now - lastAt <= PushRules.CREEPS_DEFENDED_GRACE
end

-- Roshan waits for the next enemy base building in reach (#405, game 256 t=5457-5467, maintainer 2026-12-26 "go
-- build"): four of ours stood 576-949 from Dire's mid melee barracks (`base-target-pick ... dist=576`) with four Dire
-- heroes dead for 35s more, and a kill-window Roshan call (`rosh-window call ... why=kill-window`, `call
-- why=team-call`) walked all four to the pit, where `drop why=base-threat` let it go: neither was taken. While the
-- window has time left and the building is within ROSHAN_WAIT_REACH of our heroes, a new Roshan call yields to the push;
-- Roshan comes after it falls. Numbers are choices, not game data.
--   ROSHAN_WAIT_HEROES  how many of ours have to be there (the dist read is the one of that many-th nearest)
--   ROSHAN_WAIT_REACH   in reach at this distance; ROSHAN_WAIT_KEEP while it already was (no flip at the edge)
PushRules.ROSHAN_WAIT_HEROES = 2
PushRules.ROSHAN_WAIT_REACH = 1200
PushRules.ROSHAN_WAIT_KEEP = 1500
-- The n-th smallest distance of `list` ({ { dist =, speed = } }; the largest when it has fewer) and that entry's
-- speed. nil for an empty list.
function PushRules.ReachDist(list, n)
	local sorted = {}
	for _, entry in ipairs(list or {}) do
		if entry.dist ~= nil then
			sorted[#sorted + 1] = entry
		end
	end
	if #sorted == 0 then
		return nil, nil
	end
	table.sort(sorted, function(a, b)
		return a.dist < b.dist
	end)
	local entry = sorted[math.min(math.max(1, n or 1), #sorted)]
	return entry.dist, entry.speed
end
-- Seconds to take a building `dist` away: the walk at `speed` (under 100: 300) and its fall (`fall`,
-- PushRules.FallSeconds; DEAD_HG_TOWER_TIME when unknown).
function PushRules.ReachTake(dist, speed, fall)
	local walk = math.max(0, dist or 0) / ((speed or 0) >= 100 and speed or 300)
	return walk + (fall or PushRules.DEAD_HG_TOWER_TIME)
end
-- s.dist (ReachDist to the building), s.respawnLeft (the first dead enemy's respawn left; nil: none dead), s.take
-- (ReachTake), s.was (this building was in reach at the last read). Returns wait, why: true "target-in-reach"; false
-- "no-target" | "no-window" | "far" | "short".
function PushRules.RoshanWaitsForTarget(s)
	if s == nil or s.dist == nil then
		return false, "no-target"
	end
	if s.respawnLeft == nil then
		return false, "no-window"
	end
	if s.dist > (s.was and PushRules.ROSHAN_WAIT_KEEP or PushRules.ROSHAN_WAIT_REACH) then
		return false, "far"
	end
	if s.respawnLeft <= (s.take or math.huge) then
		return false, "short"
	end
	return true, "target-in-reach"
end

-- The Aegis counts as held for AEGIS_GRACE seconds after it was last seen (#324 game 100 t=3112-3115: its holder's
-- reincarnation and the bots' 2s team-Aegis caches flickered the read, four window end / start pairs in 3s). The
-- reincarnation delay is 5s (Aegis of the Immortal, reincarnate_time; unverified against the 7.42 item data).
PushRules.AEGIS_GRACE = 6
function PushRules.AegisHeld(hasAegis, now, lastSeenAt)
	if hasAegis then
		return true
	end
	return lastSeenAt ~= nil and (now or 0) - lastSeenAt <= PushRules.AEGIS_GRACE
end

-- A window that starts again within this many seconds of its end keeps the ended window's lane (push.lua WindowLane).
PushRules.WINDOW_LANE_KEEP = 5

-- A long window and the heroes already at their high ground (#324, live game 7132d75 64:25-64:55, maintainer: "TA went
-- home instead of getting barracks. 4 radiant heroes down only lina left"). Dire's dead2 window restarted on the mid
-- lane (`window-lane lane=2 why=kept target=goodguys_range_rax_mid`) with Templar Assassin next to Radiant's mid
-- barracks, and in the same second the high-ground gate swapped it to the bot T2 (`advantage-skip why=hg-not-ready
-- target=goodguys_range_rax_mid to=goodguys_tower2_bot ... minHp=0.01 far=5`): the gate judged the whole team, so a
-- 1% Dazzle across the map kept TA off a barracks she stood next to. The gate checked each target once, so when the
-- window grew to dead3 with one enemy alive and 74s to the first respawn nothing looked again, and every bot walked
-- 23-39s to the bot T2 (22%). Numbers here are choices (the plan's), not game data.
-- A long window: at most LONG_WINDOW_ALIVE enemy heroes alive and LONG_WINDOW_LEFT seconds or more to the first
-- respawn (`firstLeft`: KillWindow.DeadCounts' shortest respawn left, the window's respawnLeft).
PushRules.LONG_WINDOW_ALIVE = 1
PushRules.LONG_WINDOW_LEFT = 40
function PushRules.IsLongWindow(enemiesAlive, firstLeft)
	return enemiesAlive ~= nil
		and enemiesAlive <= PushRules.LONG_WINDOW_ALIVE
		and firstLeft ~= nil
		and firstLeft >= PushRules.LONG_WINDOW_LEFT
end

-- A small base threat does not end (or block) a long dead3 window (#12, game 138 74:02: `dire advantage-end
-- why=base-threat dead=3 deadLong=3 respawnLeft=96 alive=5/2 baseHeroes=1` one second after it started, with one
-- Radiant hero on Dire's top high ground and a 22-creep wave at that rim; the next window started only at t=4506 with
-- respawnLeft=33). With SMALL_THREAT_DEAD or more enemy heroes dead and their shortest respawn over LONG_WINDOW_LEFT
-- seconds, at most SMALL_THREAT_HEROES enemy hero on our high ground (none at our Ancient) is answered by one hero
-- (SmallThreatSend) and the rest keep pushing. 2+ heroes, a hero at our Ancient, fewer dead or a short respawn: the
-- old base-threat end. Creeps go through BaseCreepsEnd as without a hero. Numbers are choices (the plan's), not game data.
--   s.heroes     enemy heroes (no illusions) seen on our high ground or at our Ancient, each counted once
--   s.atAncient  enemy heroes within the Ancient's threat radius (push.lua ancientThreatRadius)
--   s.dead       enemy heroes dead with more than 5s left (KillWindow.DeadCounts); s.minLeft their shortest respawn left
-- Returns keep, why: true "small-threat"; false "heroes" | "at-ancient" | "dead" | "respawn".
PushRules.SMALL_THREAT_HEROES = 1
PushRules.SMALL_THREAT_DEAD = 3
-- A long dead window: SMALL_THREAT_DEAD or more enemy heroes dead and their shortest respawn over LONG_WINDOW_LEFT
-- seconds (also BaseCreepsEnd's s.longDead).
function PushRules.LongDead(dead, minLeft)
	return (dead or 0) >= PushRules.SMALL_THREAT_DEAD and minLeft ~= nil and minLeft > PushRules.LONG_WINDOW_LEFT
end
function PushRules.SmallBaseThreat(s)
	if s == nil or (s.heroes or 0) > PushRules.SMALL_THREAT_HEROES then
		return false, "heroes"
	end
	if (s.atAncient or 0) > 0 then
		return false, "at-ancient"
	end
	if (s.dead or 0) < PushRules.SMALL_THREAT_DEAD then
		return false, "dead"
	end
	if s.minLeft == nil or s.minLeft <= PushRules.LONG_WINDOW_LEFT then
		return false, "respawn"
	end
	return true, "small-threat"
end
-- Who answers a small base threat (SmallBaseThreat). cands: { id =, dist = (to the enemy hero), defending = (in a
-- defend mode) } for each of our living heroes; previous: the id sent before. The one sent stays while alive (in
-- cands), so the answer does not flip between two heroes; else a hero already there (within SMALL_THREAT_THERE: one in
-- a defend mode first, then the nearest); else the nearest. Returns id, why ("kept" | "there" | "nearest"), or nil.
PushRules.SMALL_THREAT_THERE = 1600
function PushRules.SmallThreatSend(cands, previous)
	if cands == nil or #cands == 0 then
		return nil, "none"
	end
	if previous ~= nil then
		for _, cand in ipairs(cands) do
			if cand.id == previous then
				return previous, "kept"
			end
		end
	end
	local best, bestThere = nil, nil
	for _, cand in ipairs(cands) do
		local dist = cand.dist or math.huge
		if dist <= PushRules.SMALL_THREAT_THERE then
			if
				bestThere == nil
				or cand.defending == true and bestThere.defending ~= true
				or (cand.defending == true) == (bestThere.defending == true)
					and dist < (bestThere.dist or math.huge)
			then
				bestThere = cand
			end
		end
		if best == nil or dist < (best.dist or math.huge) then
			best = cand
		end
	end
	if bestThere ~= nil then
		return bestThere.id, "there"
	end
	return best.id, "nearest"
end
-- Our heroes "here" at a target: within HERE_RADIUS of it (TA stood 1649 from Radiant's T4 and next to the mid
-- barracks). `members` { x =, y =, speed =, hp = }. HereGroup returns { n =, avgHp =, minHp =, eta =, ready = } (eta:
-- PushRules.GroupEta of those heroes; 0 with nobody).
PushRules.HERE_RADIUS = 2000
-- One group's numbers (HereGroup): n, avgHp, minHp, eta (PushRules.GroupEta).
function PushRules.GroupStats(members, x, y)
	local hpSum, minHp = 0, 1
	for _, member in ipairs(members) do
		hpSum, minHp = hpSum + (member.hp or 0), math.min(minHp, member.hp or 0)
	end
	local n = #members
	return {
		n = n,
		avgHp = n > 0 and hpSum / n or 0,
		minHp = n > 0 and minHp or 0,
		eta = PushRules.GroupEta(members, x, y),
	}
end
-- Returns PushRules.GroupStats of every hero there, with .ready: the same for those of them at DEAD_HG_MIN_HP or more
-- (live game 7132d75 t=3862: Dazzle at 0.00-0.15 stood next to TA; a hurt hero leaves, he does not hold the others).
function PushRules.HereGroup(members, x, y)
	local here, ready = {}, {}
	for _, member in ipairs(members or {}) do
		if math.sqrt((member.x - x) ^ 2 + (member.y - y) ^ 2) <= PushRules.HERE_RADIUS then
			here[#here + 1] = member
			if (member.hp or 0) >= PushRules.DEAD_HG_MIN_HP then
				ready[#ready + 1] = member
			end
		end
	end
	local stats = PushRules.GroupStats(here, x, y)
	stats.ready = PushRules.GroupStats(ready, x, y)
	return stats
end
-- Seconds a building of `hp` takes to fall at `dmg5s` (the team's damage over 5s, push.lua's base-first estimate). nil
-- when unknown.
function PushRules.FallSeconds(hp, dmg5s)
	if hp == nil or hp <= 0 or dmg5s == nil or dmg5s <= 0 then
		return nil
	end
	return hp * 5 / dmg5s
end
-- The high-ground gate for the heroes already at the target (PushRules.DeadWindowTarget), instead of the whole team:
--   - in a long window, the ready heroes there (HereGroup .ready: a hurt one beside them goes home, one enemy is alive);
--   - in a window that restarted on its lane (s.restartKept, push.lua WindowLane why=restart-kept) with at least as
--     many of ours there as enemy heroes alive, every hero there.
-- They pass PushRules.HgReady (next to the target, so not "far"), and their walk plus the target's fall (s.need, else
-- DEAD_HG_TOWER_TIME) fits the clock (s.firstLeft in a long window, else s.respawnLeft).
--   s.here: PushRules.HereGroup; s.need: PushRules.FallSeconds; s.enemiesAlive, s.firstLeft; s.restartKept;
--   s.respawnLeft: the gate's own clock (2+ of theirs dead).
function PushRules.HereGoes(s)
	local here = s.here
	if here == nil or (here.n or 0) < 1 then
		return false
	end
	local long = PushRules.IsLongWindow(s.enemiesAlive, s.firstLeft)
	local restart = s.restartKept and here.n >= (s.enemiesAlive or 5)
	if not long and not restart then
		return false
	end
	local judged = long and here.ready or here
	if judged == nil or (judged.n or 0) < 1 then
		return false
	end
	if not PushRules.HgReady({ alive = judged.n, avgHp = judged.avgHp, minHp = judged.minHp, far = 0 }) then
		return false
	end
	local left = long and s.firstLeft or s.respawnLeft
	return left == nil or (judged.eta or 0) + (s.need or PushRules.DEAD_HG_TOWER_TIME) <= left
end
-- A long window's lane: the lane whose target the gate passed for the heroes there (lanes[lane].why == "here"), most
-- heroes there first, then the shortest walk. It beats another lane's outer tower (the bot T2 at 22% cost a 23-39s
-- walk); the current lane stays when it is a "here" lane too, or when more of ours are already at its target
-- (HereGroup n) and the group's walk there is under LONG_WINDOW_WALK seconds.
--   s.lanes: { [lane] = { why = (the gate's why), here = (heroes there), eta = (the whole group's walk, seconds) } }
--   s.current: the window's lane.
-- Returns lane, why ("here": stay; "group-there": stay; "long-window": switch) or nil when no lane has heroes there.
PushRules.LONG_WINDOW_WALK = 15
-- Seconds between two looks in a long window without a pass (push.lua Push.DeadHgWindowCheck; t=3866 the hurt heroes
-- were still beside TA, by t=3869 they had gone).
PushRules.LONG_WINDOW_RECHECK = 2
function PushRules.LongWindowLane(s)
	local lanes = s.lanes or {}
	local best = nil
	for lane = 1, 3 do
		local info = lanes[lane]
		if info ~= nil and info.why == "here" then
			local bestInfo = best ~= nil and lanes[best] or nil
			if
				bestInfo == nil
				or (info.here or 0) > (bestInfo.here or 0)
				or (info.here or 0) == (bestInfo.here or 0)
					and (info.eta or math.huge) < (bestInfo.eta or math.huge)
			then
				best = lane
			end
		end
	end
	if best == nil then
		return nil
	end
	local current = s.current ~= nil and lanes[s.current] or nil
	if best == s.current or current ~= nil and current.why == "here" then
		return s.current, "here"
	end
	if
		current ~= nil
		and (current.here or 0) > (lanes[best].here or 0)
		and (current.eta or math.huge) < PushRules.LONG_WINDOW_WALK
	then
		return s.current, "group-there"
	end
	return best, "long-window"
end
-- A window that starts again (push.lua WindowLane, a new window after an end): within WINDOW_RESTART_SPAN seconds of
-- the end it keeps the ended window's lane while that lane's target stands and either the end was under
-- WINDOW_LANE_KEEP seconds ago or our heroes are at the target (s.here: HereGroup n). Otherwise it picks again.
--   s.lastLane, s.ago (seconds since the end), s.standing (the old target), s.here.
-- Returns "restart-kept", "restart-repick", or nil (no restart: no old lane, or the end is too old).
PushRules.WINDOW_RESTART_SPAN = 15
function PushRules.WindowRestart(s)
	if s.lastLane == nil or s.ago == nil or s.ago > PushRules.WINDOW_RESTART_SPAN then
		return nil
	end
	if s.standing and (s.ago <= PushRules.WINDOW_LANE_KEEP or (s.here or 0) >= 1) then
		return "restart-kept"
	end
	return "restart-repick"
end
-- Allies the high-ground gather needs before it goes up (push.lua, PushRules.HgGather's s.need): 3; 2 in a window of 2+
-- dead or a kept window; 1 in a long window (PushRules.IsLongWindow: one hero may take the high ground with at most
-- one enemy alive and 40s+ to the first respawn). s.window (an advantage window runs), s.dead, s.why, s.enemiesAlive,
-- s.firstLeft.
function PushRules.HgGatherNeed(s)
	if not s.window then
		return 3
	end
	if PushRules.IsLongWindow(s.enemiesAlive, s.firstLeft) then
		return 1
	end
	if (s.dead or 0) >= 2 or s.why == "keep" then
		return 2
	end
	return 3
end

-- Did our own deaths end the window (s: the PushRules.Advantage input of the think that ended it)? True when the same
-- enemy dead would still open a window with all `players` of ours alive (#324 game 100 t=1732: the Aegis window ended
-- with alive=3/2 and was labelled why=respawn).
function PushRules.AdvantageLostToOurDeaths(s, players)
	if s == nil or s.baseThreat then
		return false
	end
	local full = {}
	for key, value in pairs(s) do
		full[key] = value
	end
	full.alliesAlive = math.max(players or 5, s.alliesAlive or 0)
	return (s.alliesAlive or 0) < full.alliesAlive and PushRules.Advantage(full) ~= nil
end

-- The push cap while every enemy hero is alive and we don't have more alive (#12, game 067 33:00 and game 066
-- 67:54-81:58: `lock-capped why=cap desire=0.41 allies=2 alive=5/5` kept 3 of 5 farming at 0.6-0.77 farm).
--   s.enemiesAlive, s.alliesAlive, s.nwLead (our inventory net worth minus theirs), s.levelLead (our average level
--   minus theirs), s.tier (next target on the lane: 1 = T1, 2 = T2, 3 = high ground, 4 = Ancient)
-- Returns cap, joiners (how many bots, closest to the lane front first, may push above it), why; nil when the cap
-- does not apply. Ahead = 2000+ net worth or 1+ average level, the mirror of the behind-stop rule in push.lua.
function PushRules.FiveAliveCap(s)
	if s == nil or (s.enemiesAlive or 0) < 5 or (s.alliesAlive or 0) > (s.enemiesAlive or 0) then
		return nil, 5, "off"
	end
	local ahead = (s.nwLead or 0) >= 2000 or (s.levelLead or 0) >= 1
	local outer = (s.tier or 3) <= 2
	if ahead and outer then
		return 0.75, 4, "ahead+outer"
	elseif ahead then
		return 0.7, 3, "ahead"
	elseif outer then
		-- Split push unless grouping is plausible (#333, maintainer priority; game 099: 135 `group-join why=outer` lines,
		-- against 34 `ahead` and 60 `ahead+outer`): with every enemy alive and no lead, an outer tower no longer pulls
		-- 3 bots into one push. They keep the even cap and spread over the map. Ahead, advantage windows and the
		-- high-ground gather are unchanged.
		return 0.41, 2, "outer-split"
	end
	return 0.41, 2, "even"
end

-- A bot on a wave claim is no joiner of that all-alive group push (#12, game 243 t=1302-1315): Io took the top wave
-- claim at t=1302 and teleported to our top T1 (`wave-claim ... how=tp`). At t=1304, still in the TP's channel, the
-- join raised it to a 0.75 mid push (`group-join why=ahead+outer rank=1/4`) over the claim's farm desire, and the
-- claim ended at t=1315 with the T1 hit for 189 (`wave-result ... why=busy busyMode=9`). push.lua
-- (Push.WaveClaimJoinSkip) asks only for a bot the join would raise; a skipped bot keeps the 0.41 cap.
--   s.claimAcked: the bot holds a wave claim it has taken (bots/lib/systems/wave_watch.lua WaveWatch.HeldBy, acked)
--   s.teleporting: the bot is in a TP's channel (modifier_teleporting or IsChanneling)
--   s.claimAge: seconds since the farm mode last held a claim for the bot (bot._waveClaimTpAt; nil: never)
-- Returns the group-join-skip reason ("wave-claim", "wave-claim-tp") or nil (the bot may join).
-- JOIN_CLAIM_TP_SECONDS: a claim that ended during the TP's channel keeps the bot out until the TP lands
-- (item_tpscroll AbilityChannelTime 3.0, items.txt 7.42, plus 1 s).
PushRules.JOIN_CLAIM_TP_SECONDS = 4
function PushRules.GroupJoinClaimSkip(s)
	if s == nil then
		return nil
	end
	if s.claimAcked then
		return "wave-claim"
	end
	if s.teleporting and (s.claimAge or math.huge) <= PushRules.JOIN_CLAIM_TP_SECONDS then
		return "wave-claim-tp"
	end
	return nil
end

-- A Roshan call the team answers outranks a push (#12, game 067 32:11: a 4-bot kill-window call at 0.60 lost to a
-- 0.99 kill push; 20s later every call dropped window-short). Returns the push desire to use and whether it yielded.
--   roshDesire / roshAge: this bot's Roshan desire and how many seconds ago it was computed. Only a gather call
--   (0.9+: a team call, or a kill-window take that fits) wins; a plain 0.60 call (timer, or a kill window held back
--   while the team is on the T2 / high ground or in a fight) does not cut the push.
--   finishingTower: the push is finishing a tower the group can kill in ~5s (that one goes first)
function PushRules.PushUnderRosh(pushDesire, roshDesire, roshAge, finishingTower)
	if type(pushDesire) ~= "number" or type(roshDesire) ~= "number" then
		return pushDesire, false
	end
	if finishingTower or (roshAge or 99) > 1.5 or roshDesire < 0.9 or pushDesire < roshDesire then
		return pushDesire, false
	end
	return math.max(0, roshDesire - 0.05), true
end

-- Push desire in a lane-locked group push (push.lua, the branch that returns before the normal path; game 067:
-- `lock-capped why=cap desire=0.25 alive=4/0` at t=1376, no wipe push with all five Radiant dead). In order:
--   raise to s.advantage (advantage window) or s.joinCap (a joiner of an all-alive push);
--   cap: s.maxPush (own HP, high ground, backdoor and the all-alive cap already folded in);
--   alone-vs-2: one hero against 2+ near it, 0.2;
--   fewer-than-alive: fewer allies near than enemies alive at a T2+ (T3+ for a joiner) within 6000 of their
--     Ancient, 0.4; not in an advantage window, not while gathering below their high ground (s.gathering); with
--     their Ancient open and us ahead it counts the enemies seen near instead (PushRules.FewerThanAliveCount);
--   group-hurt: s.groupHurt (2+ allies under 40%, average under 60%, near their base) while enemies can still
--     punish it, 0.15; never with every enemy dead.
-- Returns desire, the last cap that applied (nil when none), "advantage" / "join" when raised.
function PushRules.LockDesire(s)
	local desire = s.base or 0
	local raised = nil
	if s.advantage ~= nil and desire < s.advantage then
		desire, raised = s.advantage, "advantage"
	elseif s.joinCap ~= nil and desire < s.joinCap then
		desire, raised = s.joinCap, "join"
	end
	local cap = nil
	if s.maxPush ~= nil and s.maxPush < desire then
		desire, cap = s.maxPush, "cap"
	end
	local alliesNear = s.alliesNear or 1
	local enemiesAlive = s.enemiesAlive or 5
	if alliesNear <= 1 and (s.enemiesNear or 0) >= 2 and desire > 0.2 then
		desire, cap = 0.2, "alone-vs-2"
	end
	if
		s.advantage == nil
		and not s.gathering
		and s.nearAncient
		and (s.tier or 1) >= (s.joinCap ~= nil and 3 or 2)
		and alliesNear < PushRules.FewerThanAliveCount(s.ancientOpen, s.ahead, enemiesAlive, s.enemiesNear)
		and desire > 0.4
	then
		desire, cap = 0.4, "fewer-than-alive"
	end
	if s.groupHurt and enemiesAlive > 0 and enemiesAlive >= alliesNear - 2 and desire > 0.15 then
		desire, cap = 0.15, "group-hurt"
	end
	return desire, cap, raised
end

-- The enemy count the fewer-than-alive cap compares our allies near with (#12, game 068 50:33-51:01: four Dire at
-- Radiant's open Ancient, 18k ahead, no Radiant hero near, were capped at 0.40 because all five Radiant were alive at
-- their fountain; farm then walked them home). With their Ancient open (both T4s down) and us ahead: the enemies seen
-- near the bot. Otherwise: the enemies alive.
function PushRules.FewerThanAliveCount(ancientOpen, ahead, enemiesAlive, enemiesNear)
	if ancientOpen and ahead then
		return enemiesNear or 0
	end
	return enemiesAlive or 5
end

-- Range from their Ancient inside which the fewer-than-alive cap applies (push.lua, LockDesire's s.nearAncient).
PushRules.FEWER_THAN_ALIVE_RANGE = 6000
-- How long a refused join stays refused, so a lane front moving around the range does not flip it (#165).
PushRules.JOIN_CAP_BLOCK_SECONDS = 5

-- Whether a joiner of an all-alive push (FiveAliveCap) is refused the join desire because the fewer-than-alive cap
-- would cut it to 0.4 where the push sends it (#165, game 110 38:44-39:10: Earth Spirit, Sniper and Death Prophet,
-- 4 alive against 5, were lifted to 0.70 outside 6000 of the Dire Ancient and capped to 0.40 inside it; farm at 0.50
-- sat between and walked them back out, 23-25 mode changes in 10 s each). One verdict for both: the largest group
-- the join can bring (its joiners, or the allies already near if more) is compared with the cap's count.
--   s.tier: next target on the lane (the joiner's fewer-than-alive cap starts at 3)
--   s.botToAncient / s.frontToAncient: distance from the bot / the lane front to their Ancient (nil: unknown, far)
--   s.joiners: how many bots the join lets in (FiveAliveCap); s.alliesNear: allies near the bot, itself included
--   s.enemiesAlive, s.enemiesNear, s.ancientOpen, s.ahead: as for FewerThanAliveCount
-- Returns blocked, group, need.
function PushRules.JoinBlockedByFewerThanAlive(s)
	local range = PushRules.FEWER_THAN_ALIVE_RANGE
	local group = math.max(s.joiners or 0, s.alliesNear or 1)
	local need = PushRules.FewerThanAliveCount(s.ancientOpen, s.ahead, s.enemiesAlive, s.enemiesNear)
	if (s.tier or 1) < 3 then
		return false, group, need
	end
	local near = (s.botToAncient or math.huge) < range or (s.frontToAncient or math.huge) < range
	return near and group < need, group, need
end

-- HP under which a bot's push is capped at 0.25: 50%, or 30% with every enemy dead (the wipe push's own floor).
function PushRules.OwnHpCapBelow(wipe)
	return wipe and 0.3 or 0.5
end

-- The own-HP cap with its inputs (#12, game 068 2331-2376: in a dead-enemies window with no enemy hero near, bots
-- at 0.50-0.52 flipped between `advantage-push desire=0.80` and `lock-capped desire=0.25` every few seconds).
--   s.wipe: every enemy dead (0.3); s.aegisHolder: this bot holds the Aegis (0.3: it comes back where it falls);
--   s.window: an advantage window (dead enemies or the Aegis; game 069 1543-1640: Puck and Alchemist were held at
--   0.46-0.53 in the Aegis window) and s.enemiesNear == 0: 0.4; else 0.5. s.deadWindow is the older name of
--   s.window. s.wasCapped: the cap held this bot last think: it lets go 0.05 higher, so HP ticking around the line
--   doesn't flip the push.
--   s.aegisStay (#12, game 103 35:12-35:23): this bot holds the Aegis in an advantage window: no cap at all (0). Death
--   Prophet took the Aegis at 34:09, `lock-capped src=own-hp` held her at 0.29-0.16 in a dead3+aegis window, and the
--   Aegis expired unused 3s before the second T4 fell. A death with the Aegis respawns her where she fell.
-- Returns the HP under which the cap applies.
function PushRules.OwnHpCap(s)
	if s.aegisStay then
		return 0
	end
	local below = PushRules.OwnHpCapBelow(s.wipe or s.aegisHolder)
	if not s.wipe and not s.aegisHolder and (s.window or s.deadWindow) and (s.enemiesNear or 0) == 0 then
		below = 0.4
	end
	if s.wasCapped then
		below = below + 0.05
	end
	return below
end

-- The high-ground cap (#12): near the enemy fountain, with enemies alive, a push of fewer than s.need allies near the
-- bot (3; 2 in a window of 2+ dead) is capped at 0.15. Game 068 52:33-54:00: the five-alive rule let 3 Dire join
-- (`lock-capped why=cap desire=0.15 allies=1-2 alive=5/5 hg=true five=ahead joiners=3`), the cap cut each of them to
-- 0.15 before the 3 could meet, and Undying went up alone and died. A bot of an allowed group push instead gathers
-- at a spot below the high ground (out of tower range) at the push desire and goes up when s.need are there.
--   s.nearEnemyFountain: the lane front is within 5000 of their fountain
--   s.enemiesAlive, s.alliesAlive; s.alliesNear: allies within 1600 of the bot (itself included);
--   s.atSpot: allies within 1600 of the gather spot (nil when there is no spot)
--   s.groupAllowed: an advantage window, a bot of the running strength push (push.lua Push.InStrengthPush), or a joiner
--     of an all-alive push the later caps let up the high ground
--   s.released: the group went up less than ~12s ago (latched, so walking up doesn't drop the count and turn back)
--   s.gatherAge: seconds this bot has been gathering; s.coolDown: a gather that gave up less than 30s ago
--   s.atFront: our heroes at this lane's front (PushRules.HgGatherLane's count); 3+ there with no more enemies alive
--     than that: the group is already up, "go" (game 085 50:43: Shadow Fiend, Sniper and Phoenix at the mid T3
--     against 1-2 alive were held at 0.15). A bot arriving alone then walks up to them instead of waiting below.
--   s.otherLane: the team gathers on another lane (PushRules.HgGatherLane): "cap" here, but only after the "go"
--     checks, so a group that is already there is never held back by it
-- Returns "none" (no high-ground cap), "go" (enough allies: no cap, latch the release), "cap" (0.15) or "gather".
function PushRules.HgGather(s)
	if not s.nearEnemyFountain or (s.enemiesAlive or 5) == 0 then
		return "none"
	end
	if (s.alliesAlive or 0) < (s.enemiesAlive or 5) then
		return "cap"
	end
	local need = s.need or 3
	if (s.alliesNear or 1) >= need or (s.atSpot or 0) >= need then
		return "go"
	end
	local atFront = s.atFront or 0
	if atFront >= 3 and (s.enemiesAlive or 5) <= atFront then
		return "go"
	end
	if s.released then
		return "go"
	end
	if s.otherLane then
		return "cap"
	end
	if not s.groupAllowed or s.atSpot == nil or s.coolDown then
		return "cap"
	end
	if (s.gatherAge or 0) > 45 then
		return "cap"
	end
	return "gather"
end

-- The T4 window (#12, game 101, push.lua Push.WindowT4): while a window's target is a T4, the push's targets are a T4,
-- the Ancient, or a barracks that has taken hits (hpRatio under 1); no other lane's T3 or outer tower. And an
-- advantage-window chase of a hero behind a tower (HitHeroBehindTower) only within T4_WINDOW_HERO_RADIUS of a T4
-- (s.t4WindowDist: the hero's distance to the nearest standing T4, nil outside a T4 window).
PushRules.T4_WINDOW_HERO_RADIUS = 600
function PushRules.IsT4Name(name)
	return type(name) == "string" and string.find(name, "tower4", 1, true) ~= nil
end
function PushRules.T4WindowAllows(name, hpRatio)
	if type(name) ~= "string" then
		return false
	end
	if PushRules.IsT4Name(name) or string.find(name, "_fort", 1, true) ~= nil then
		return true
	end
	return string.find(name, "rax", 1, true) ~= nil and (hpRatio or 1) < 1
end

-- The T4 window's route (#12, live game on build 56070de, 32:57-33:45): after the Dire top T3 fell the window went to
-- mid (`window-lane lane=2 ... target=badguys_tower3_mid`), base-first made its target a T4, and all five Radiant
-- bots walked up mid past the full-HP mid T3 (`finish-tower-skip why=t4-window tower=badguys_tower3_mid towerHp=2378
-- dist=229-796`) to hit the T4s under it; Earth Spirit and Dark Willow died. Now the T4 window runs on a lane whose T3
-- is down, approaching the T4 from that T3's spot, and no push step goes inside a live T3's reach +
-- T4_ROUTE_MARGIN. T3_REACH: the tower's attack range when it cannot be read (npc_units "npc_dota_badguys_tower3_*"
-- AttackRange 700; unverified for this patch).
PushRules.T4_ROUTE_MARGIN = 200
PushRules.T3_REACH = 700
-- The enemy T3s' spots when a fallen one was never seen standing (bots/lib/data/site.lua's tower fall spots), per
-- enemy team: [2] Radiant's, [3] Dire's; lanes 1 top, 2 mid, 3 bot.
PushRules.T3_FALLBACK_SPOTS = {
	[2] = { { x = -6600, y = -3072 }, { x = -4314, y = -3887 }, { x = -3586, y = -6131 } },
	[3] = { { x = 3087, y = 5690 }, { x = 4024, y = 3445 }, { x = 6354, y = 2606 } },
}
-- The first live T3 ({ x =, y =, reach = }) whose reach + margin covers (x, y), else nil.
function PushRules.InTowerReach(x, y, towers, margin)
	for _, tower in ipairs(towers or {}) do
		local reach = (tower.reach or PushRules.T3_REACH) + (margin or 0)
		if (tower.x - x) ^ 2 + (tower.y - y) ^ 2 <= reach * reach then
			return tower
		end
	end
	return nil
end
-- Is the walk from a lane's T3 spot (fromX, fromY) to the T4 (t4X, t4Y) clear of every live T3's reach + margin?
-- Returns clear, the T3 that covers it (nil when clear).
function PushRules.T4ApproachClear(fromX, fromY, t4X, t4Y, liveT3s, margin)
	for _, tower in ipairs(liveT3s or {}) do
		local reach = (tower.reach or PushRules.T3_REACH) + (margin or 0)
		if PushRules.PointToSegment(tower.x, tower.y, fromX, fromY, t4X, t4Y) < reach then
			return false, tower
		end
	end
	return true, nil
end
-- The lane a T4 window runs on. s.lane: the window's lane; s.lanes[1..3]: { t3Down = bool, spot = { x =, y = } (the
-- T3's spot), dist = the bot's distance to that spot (optional) }; s.t4: { x =, y = } (the T4 to take); s.liveT3s:
-- { { x =, y =, reach = } } (the standing enemy T3s); s.margin (default T4_ROUTE_MARGIN).
-- Candidates: lanes whose T3 is down, the window's own lane first, then the nearest. The first whose walk from its T3
-- spot to the T4 is clear of the live T3s (PushRules.T4ApproachClear) wins: why "ok" (the window's lane) or
-- "broken-lane" (another lane). None clear: the first candidate with why "barracks" (its barracks first, not the T4).
-- No lane with its T3 down: nil, "live-t3" (no T4 window: a T4 is not attackable before a T3 falls anyway).
-- Returns lane, why.
function PushRules.T4WindowRoute(s)
	local candidates = {}
	local lanes = s.lanes or {}
	if lanes[s.lane] ~= nil and lanes[s.lane].t3Down then
		candidates[1] = s.lane
	end
	local others = {}
	for lane = 1, 3 do
		if lane ~= s.lane and lanes[lane] ~= nil and lanes[lane].t3Down then
			others[#others + 1] = lane
		end
	end
	table.sort(others, function(a, b)
		return (lanes[a].dist or math.huge) < (lanes[b].dist or math.huge)
	end)
	for _, lane in ipairs(others) do
		candidates[#candidates + 1] = lane
	end
	if #candidates == 0 then
		return nil, "live-t3"
	end
	local margin = s.margin or PushRules.T4_ROUTE_MARGIN
	for _, lane in ipairs(candidates) do
		local spot = lanes[lane].spot
		if
			spot ~= nil
			and s.t4 ~= nil
			and PushRules.T4ApproachClear(spot.x, spot.y, s.t4.x, s.t4.y, s.liveT3s, margin)
		then
			return lane, lane == s.lane and "ok" or "broken-lane"
		end
	end
	return candidates[1], "barracks"
end
-- The T4 window ends for every pusher (live game 56070de fix): base-first's last check said it does not fit (why short,
-- no-window or unmeasured; "raw" is an unknown read and flickers, game 102 t=1574), or the route found no lane with its
-- T3 down. baseFirst: { fits =, why = } or nil (no base-first in the build, or no fresh check). Returns why or nil.
PushRules.T4_END_HOLD = 10
PushRules.T4_BASE_FIRST_FRESH = 2
PushRules.T4_PULL_SECONDS = 8
PushRules.T4_PULL_ARRIVED = 400
function PushRules.T4WindowEnd(baseFirst, routeWhy)
	if routeWhy == "live-t3" then
		return "live-t3"
	end
	if baseFirst ~= nil and baseFirst.fits == false and baseFirst.why ~= "raw" then
		return baseFirst.why or "short"
	end
	return nil
end
-- After the T4 window ended (T4WindowEnd): does this pusher pull out to the route lane's T3 spot? While the end is
-- younger than T4_PULL_SECONDS, the bot is more than T4_PULL_ARRIVED from the spot and deeper than it (closer to the
-- nearest T4 than the spot is). s: age, toSpot, toT4, spotToT4. Returns bool.
function PushRules.T4PullOut(s)
	return (s.age or math.huge) <= PushRules.T4_PULL_SECONDS
		and (s.toSpot or 0) > PushRules.T4_PULL_ARRIVED
		and (s.toT4 or math.huge) < (s.spotToT4 or 0)
end
-- The point `distance` from (tx, ty) toward (fx, fy) (the approach to a T4 from the route lane's T3 spot).
function PushRules.PointToward(tx, ty, fx, fy, distance)
	local dx, dy = fx - tx, fy - ty
	local length = math.sqrt(dx * dx + dy * dy)
	if length < 1 then
		return tx, ty
	end
	return tx + dx / length * distance, ty + dy / length * distance
end

-- The fort window (#12, game 102 t=1827: `window-lane ... target=badguys_fort`, and in the same second every pusher went
-- `step=approach-target target=badguys_tower3_top`, a 214 HP T3 about 1700 away, while the Ancient was open with all
-- five Dire heroes dead or respawning). While the advantage window's target is the Ancient (push.lua Push.WindowFort),
-- the push's target is the Ancient. Another building only when the Ancient still has backdoor protection
-- (s.ancientOpen false) or when it is a tower whose attack covers the walk to the Ancient (s.blocksPath,
-- PushRules.BlocksPath). Returns allowed, why ("fort" / "backdoor" / "blocks" / "skip").
function PushRules.IsFortName(name)
	return type(name) == "string" and string.find(name, "_fort", 1, true) ~= nil
end
function PushRules.FortWindowAllows(s)
	if s == nil or PushRules.IsFortName(s.name) then
		return true, "fort"
	end
	if not s.ancientOpen then
		return true, "backdoor"
	end
	if s.blocksPath then
		return true, "blocks"
	end
	return false, "skip"
end
-- Does a tower at (tx, ty) with attack range `range` cover the straight walk from the hero (bx, by) to the Ancient
-- (ax, ay)? Only a tower nearer to the hero than the Ancient, whose distance to that segment is within range + 100
-- (a hero's hull and a step).
function PushRules.BlocksPath(bx, by, ax, ay, tx, ty, range)
	local dx, dy = ax - bx, ay - by
	local lengthSq = dx * dx + dy * dy
	local towerDistSq = (tx - bx) * (tx - bx) + (ty - by) * (ty - by)
	if towerDistSq >= lengthSq then
		return false
	end
	local along = lengthSq > 0 and math.max(0, math.min(1, ((tx - bx) * dx + (ty - by) * dy) / lengthSq)) or 0
	local px, py = bx + along * dx, by + along * dy
	local offSq = (tx - px) * (tx - px) + (ty - py) * (ty - py)
	local reach = (range or 700) + 100
	return offSq <= reach * reach
end

-- Keep an advantage window after a respawn (#12, game 102 t=1835: `advantage-end why=respawn ... alive=5/2` with the
-- Ancient at 0.87 and both T4s down; the push went to the top barracks and the enemy got back to five). A window that
-- was open on the previous read stays while we have 2 or more heroes alive than they do, the Ancient can be attacked
-- and at least ADVANTAGE_KEEP_NEAR of our heroes stand within ADVANTAGE_KEEP_RADIUS of it. It never opens a window.
--   s.wasOpen, s.alliesAlive, s.enemiesAlive (the live counts: KillWindow's `dead` leaves out enemies 5s or less from
--   their respawn), s.baseThreat, s.ancientOpen, s.alliesNearAncient
PushRules.ADVANTAGE_KEEP_RADIUS = 1500
PushRules.ADVANTAGE_KEEP_NEAR = 2
PushRules.ADVANTAGE_KEEP_DESIRE = 0.8
function PushRules.AdvantageKeep(s)
	if s == nil or not s.wasOpen or s.baseThreat or not s.ancientOpen then
		return false
	end
	if (s.alliesAlive or 0) < (s.enemiesAlive or 5) + 2 then
		return false
	end
	return (s.alliesNearAncient or 0) >= PushRules.ADVANTAGE_KEEP_NEAR
end

-- A push's hero target behind an enemy tower (#12, game 068 16:52-16:58: push's hit-hero step walked Clinkz past
-- Radiant's mid T2 toward Alchemist 1006 away; he died next to the tower. Game 069 22:48: Undying stood 1064 from
-- Dire's mid T2, outside range + 150, and Alchemist and Axe chased him past it up to the T3 and died). Covered: the
-- hero is farther from us than the tower and either stands within the tower's range + 150 or the straight path to him
-- passes within it (s.pathToTower). Taken anyway when:
--   the tower is under 25%; our creeps tank it and more of ours than theirs are near (s.creepsTanking, s.fightOurs);
--   an advantage window is open (s.advantage); the enemies who can respond (alive and not seen far away,
--   s.responders) are no more than our heroes on the chase (s.chasers; game 069 33:30: 3 alive, all near, against 3
--   of ours, in a dead2 window: the deep chase killed two and the T3 and barracks fell);
--   the target dies before the tower kills us (s.killTime <= 5s and under s.surviveTime), unless more can respond than
--   chase (why=outnumbered: the numbers come first).
-- An advantage window or even numbers also need the target to die before the tower kills us
-- (s.killTime < s.surviveTime): game 092, Rubick chased with survive under kill (`why=advantage survive=4.7 kill=4.9`,
-- `why=numbers survive=3.6 kill=4.1`) and died within 8s. That refusal is `slow-kill`.
-- A low tower and the creep tank need it too, and the creep tank also needs fewer responders than chasers (game 099
-- 16:20: `why=creeps-tank` on Zeus under Dire's full-HP mid T2 with responders=4 chasers=4 and kill 4.3-5.1: Dark
-- Willow, Death Prophet and Lina died at 982-986; game 099 14:52: Earth Spirit died after `why=tower-low`). A chase
-- that fails them goes on to the checks below. s.surviveTime counts the tower and the enemy heroes near the target
-- (push.lua HeroCoveredByTower; it counted the tower only).
-- Returns skip, why.
function PushRules.KillBeforeTower(killTime, surviveTime)
	return type(killTime) == "number" and type(surviveTime) == "number" and killTime < surviveTime
end

-- Which enemy tower covers a chase (#12, game 122 fix, 25:02-25:09: TA, Keeper and Lone Druid chased Viper and Sniper
-- from the mid T3 toward the Radiant Ancient with no hit-hero-take / hit-hero-skip line). push.lua's HeroCoveredByTower
-- read only the nearest tower of bot:GetNearbyTowers(1600) and returned silently when it was not a valid building;
-- Fu.IsValidBuilding refuses an invulnerable tower (Utils.IsValidUnit), and a T4 is invulnerable until a T3 falls,
-- so a chase under the T4s was never checked. Now every standing tower: towers = { { x =, y =, range =, tier = } }
-- (range: the tower's attack range, nil: T3_REACH), the bot at (bx, by), the target at (tx, ty). A tower covers the
-- chase when its range + 150 reaches the target or the straight walk to it, and the target is beyond it (bot to target
-- longer than bot to tower), as HitHeroBehindTower reads it. Returns the covering tower's index (the highest tier, then
-- the nearest to the target) and "covered"; else nil, why ("no-tower" | "clear" | "in-front", from the tower nearest to
-- the target or its walk) and that tower's index.
function PushRules.CoveringTower(towers, bx, by, tx, ty)
	local botToTarget = math.sqrt((tx - bx) ^ 2 + (ty - by) ^ 2)
	local best, bestTier, bestDist = nil, -1, math.huge
	local nearest, nearestDist, nearestWhy = nil, math.huge, "no-tower"
	for i, tower in ipairs(towers or {}) do
		local reach = (tower.range or PushRules.T3_REACH) + 150
		local targetToTower = math.sqrt((tower.x - tx) ^ 2 + (tower.y - ty) ^ 2)
		local pathToTower = PushRules.PointToSegment(tower.x, tower.y, bx, by, tx, ty)
		local botToTower = math.sqrt((tower.x - bx) ^ 2 + (tower.y - by) ^ 2)
		if (targetToTower <= reach or pathToTower <= reach) and botToTarget > botToTower then
			local tier = tower.tier or 0
			if tier > bestTier or tier == bestTier and targetToTower < bestDist then
				best, bestTier, bestDist = i, tier, targetToTower
			end
		else
			local near = math.min(targetToTower, pathToTower)
			if near < nearestDist then
				nearest, nearestDist = i, near
				nearestWhy = (targetToTower <= reach or pathToTower <= reach) and "in-front" or "clear"
			end
		end
	end
	if best ~= nil then
		return best, "covered"
	end
	return nil, nearestWhy, nearest
end

function PushRules.HitHeroBehindTower(s)
	local reach = (s.towerRange or 700) + 150
	if (s.targetToTower or math.huge) > reach and (s.pathToTower or math.huge) > reach then
		return false, "clear"
	end
	if (s.botToTarget or 0) <= (s.botToTower or 0) then
		return false, "in-front"
	end
	local killFirst = PushRules.KillBeforeTower(s.killTime, s.surviveTime)
	-- Game 098 24:05 (t=1445): Zeus took Lina under the Radiant bottom T2 at 26% (`why=tower-low kill=10.6
	-- survive=7.6`) and died 5s later. A low tower lets the chase through only when the target dies first too.
	if (s.towerHp or 1) < 0.25 then
		if killFirst then
			return false, "tower-low"
		end
		return true, "slow-kill"
	end
	-- #324 (game 097, 25:53): a base-push chase took three bots under a T4 and then toward the mid T3 while the
	-- bottom barracks was the target. No chase under a T4 unless the kill is quick, nor under another lane's T3+.
	if (s.towerTier or 0) >= 4 and not (s.killTime ~= nil and s.killTime <= 3) then
		return true, "t4"
	end
	if s.otherLane and (s.towerTier or 0) >= 3 then
		return true, "other-lane-tower"
	end
	if
		s.creepsTanking
		and s.fightOurs
		and killFirst
		and s.responders ~= nil
		and s.chasers ~= nil
		and s.responders < s.chasers
	then
		return false, "creeps-tank"
	end
	if s.advantage then
		-- In a T4 window (#12, game 101 t=1496-1498: three bots chased Spirit Breaker away from the mid T4 with
		-- why=advantage, and the window ended with the T4 at 98%): only a hero within T4_WINDOW_HERO_RADIUS of a T4.
		if s.t4WindowDist ~= nil and s.t4WindowDist > PushRules.T4_WINDOW_HERO_RADIUS then
			return true, "t4-window"
		end
		if PushRules.KillBeforeTower(s.killTime, s.surviveTime) then
			return false, "advantage"
		end
		return true, "slow-kill"
	end
	if s.responders ~= nil and s.chasers ~= nil and s.responders <= s.chasers then
		if PushRules.KillBeforeTower(s.killTime, s.surviveTime) then
			return false, "numbers"
		end
		return true, "slow-kill"
	end
	-- Numbers before the quick kill (#305 item 5 / #325, maintainer decision 2026-12-29, the default accepted: "the
	-- others lgtm with default answers"): more enemies who can respond than chasers is no take, however quick the kill.
	-- Game 272 t=1168, Terrorblade at Radiant's bottom T2 at 96% HP: `hit-hero-take why=kill-first target=naga_siren
	-- responders=5 chasers=4 kill=4.9 survive=7.5`; Reverse Polarity caught him and he died at t=1173. The quick kill
	-- (kill-first) is left only for a chase whose counts are unknown.
	if s.responders ~= nil and s.chasers ~= nil and s.responders > s.chasers then
		return true, "outnumbered"
	end
	if s.killTime ~= nil and s.killTime <= 5 and PushRules.KillBeforeTower(s.killTime, s.surviveTime) then
		return false, "kill-first"
	end
	return true, "behind-tower"
end

-- Where a push steps out of a tower's aggro (#324, game 097 25:58: Phantom Lancer and Earth Spirit stepped out of
-- the mid T3's range "toward the fountain", into mid, 2500 from the bottom lane they pushed). Candidates, best
-- first: straight out of the reach toward our lane front (stays on the lane), straight out from the bot's side,
-- then toward the fountain. The first that is outside every other enemy tower's reach (+200) wins.
-- The lane and radial points count only on our side of the tower (toward our fountain): game 098 24:06 (t=1446-1450),
-- Dire's lane front was at the Radiant bottom T2 itself and Zeus's step-out went to (-370,-7156), then (-1196,-6589),
-- past the tower toward the Radiant fountain; he died at the tower.
-- When none of the three is clear (#324, game 110 33:18-33:25 and 36:13: at the Dire T4 pair the lane and radial points
-- stood in the other T4's or the mid T3's reach, `step-out-pick why=lane-covered` 5 times): a ring around the tower on
-- our side, at the safe distance and STEP_OUT_RING_STEP further out twice, every STEP_OUT_RING_DEGREES; the clear point
-- nearest the bot wins ("ring"). Then the fountain line, STEP_OUT_WALK_STEP at a time up to STEP_OUT_WALK_MAX past the
-- safe distance, until clear ("fountain-walk"): with the mid T3 standing it is about 2000 from the T4, past the T3's
-- reach, which is why the ring goes first. Else the first covered point as before. Choices, not game data.
-- passable(x, y) (optional, IsLocationPassable in game): ring and fountain-line points must also be walkable ground.
-- tower/bot/front/fountain: { x =, y = }; others: { { x =, y =, reach = } }. Returns x, y, why.
PushRules.STEP_OUT_RING_DEGREES = 15
PushRules.STEP_OUT_RING_STEP = 300
PushRules.STEP_OUT_WALK_STEP = 100
PushRules.STEP_OUT_WALK_MAX = 2500
function PushRules.StepOutPoint(tower, safe, bot, front, fountain, others, passable)
	local function along(px, py)
		local dx, dy = px - tower.x, py - tower.y
		local length = math.sqrt(dx * dx + dy * dy)
		if length < 1 then
			return nil
		end
		return tower.x + dx / length * safe, tower.y + dy / length * safe
	end
	local function clear(x, y)
		for _, other in ipairs(others or {}) do
			local dx, dy = x - other.x, y - other.y
			if dx * dx + dy * dy <= (other.reach + 200) * (other.reach + 200) then
				return false
			end
		end
		return true
	end
	local function ourSide(x, y)
		if fountain == nil then
			return true
		end
		return (x - tower.x) * (fountain.x - tower.x) + (y - tower.y) * (fountain.y - tower.y) > 0
	end
	local firstX, firstY, firstWhy = nil, nil, nil
	for _, candidate in ipairs({ { front, "lane" }, { bot, "radial" }, { fountain, "fountain" } }) do
		local point = candidate[1]
		local x, y = nil, nil
		if point ~= nil then
			x, y = along(point.x, point.y)
		end
		if x ~= nil and candidate[2] ~= "fountain" and not ourSide(x, y) then
			x, y = nil, nil
		end
		if x ~= nil then
			if clear(x, y) then
				return x, y, candidate[2]
			end
			if firstX == nil then
				firstX, firstY, firstWhy = x, y, candidate[2] .. "-covered"
			end
		end
	end
	if fountain ~= nil and bot ~= nil then
		local bestX, bestY, bestDist = nil, nil, math.huge
		for ring = 0, 2 do
			local radius = safe + ring * PushRules.STEP_OUT_RING_STEP
			for degrees = 0, 359, PushRules.STEP_OUT_RING_DEGREES do
				local angle = math.rad(degrees)
				local x, y = tower.x + math.cos(angle) * radius, tower.y + math.sin(angle) * radius
				if ourSide(x, y) and clear(x, y) and (passable == nil or passable(x, y)) then
					local dx, dy = x - bot.x, y - bot.y
					local dist = dx * dx + dy * dy
					if dist < bestDist then
						bestX, bestY, bestDist = x, y, dist
					end
				end
			end
			if bestX ~= nil then
				return bestX, bestY, "ring"
			end
		end
		local dx, dy = fountain.x - tower.x, fountain.y - tower.y
		local length = math.sqrt(dx * dx + dy * dy)
		if length >= 1 then
			for out = safe + PushRules.STEP_OUT_WALK_STEP, safe + PushRules.STEP_OUT_WALK_MAX, PushRules.STEP_OUT_WALK_STEP do
				local x, y = tower.x + dx / length * out, tower.y + dy / length * out
				if clear(x, y) and (passable == nil or passable(x, y)) then
					return x, y, "fountain-walk"
				end
			end
		end
	end
	return firstX, firstY, firstWhy
end

-- Radians off the lane, one per team slot 1..5, so five bots waiting out a Glyph do not share one edge point
-- (game 092 t=1324: spread=54 for all five). Slots 1..5 are -0.8, -0.4, 0, 0.4, 0.8. At an edge of about 970 that is
-- about 380 between neighbours, past GLYPH_SPREAD (300).
PushRules.GLYPH_SLOT_STEP = 0.4
function PushRules.GlyphSlotAngle(slot)
	local index = math.floor(slot or 3)
	if index < 1 then
		index = 1
	elseif index > 5 then
		index = 5
	end
	return (index - 3) * PushRules.GLYPH_SLOT_STEP
end

-- The preferred first spot of team slot `slot` on a Glyph wait's edge (cursor review fix A.1): the lane axis (bx, by:
-- the unit vector tower -> our side, never turned) turned by PushRules.GlyphSlotAngle, `radius` from the tower (tx,
-- ty). Only the spot is turned: the arc, the exits and the back-step keep the lane axis, so no slot's arc reaches past
-- GLYPH_EDGE_ARC off the lane (c489a972 turned the axis itself: slots 1 and 5 got arc ends ~1.6 rad off the lane and a
-- "straight back along the lane" exit 0.8 rad off it, into the trees beside the lane, the games 089/091 failure).
-- x, y: the bot. nil when the straight walk there passes within minDist of the tower (a chord across the arc dips
-- back into the reach: the exit branch would then pull the bot out again). Returns x, y or nil.
function PushRules.GlyphSlotGoal(tx, ty, x, y, bx, by, slot, radius, minDist)
	local angle = PushRules.GlyphSlotAngle(slot)
	local cosine, sine = math.cos(angle), math.sin(angle)
	local dx, dy = bx * cosine - by * sine, bx * sine + by * cosine
	local gx, gy = tx + dx * radius, ty + dy * radius
	if PushRules.PointToSegment(tx, ty, x, y, gx, gy) < (minDist or 0) then
		return nil
	end
	return gx, gy
end

-- The walk to the slot's spot goes along the edge in steps of at most GLYPH_SLOT_MAX_STEP radians: a straight walk
-- from the lane exit (about reach + 50, on the lane) to a slot 0.4-0.8 rad away cuts back into the reach (at a reach
-- of 868 and an edge of 968, a 0.4 rad chord from 920 comes within 917 of the tower), and the exit branch would pull
-- the bot out again. A 0.3 rad step from reach + 50 stays about 918 out.
PushRules.GLYPH_SLOT_MAX_STEP = 0.3
PushRules.GLYPH_SLOT_DONE = 0.05
-- The bot's angle off the lane axis (bx, by), radians, + toward the slots 4-5 side.
function PushRules.GlyphBearing(tx, ty, x, y, bx, by)
	local ux, uy = x - tx, y - ty
	if ux * ux + uy * uy < 1 then
		return 0
	end
	return math.atan2(bx * uy - by * ux, bx * ux + by * uy)
end
-- The next step toward the slot's spot: a point on the edge (`radius` from the tower) at most GLYPH_SLOT_MAX_STEP from
-- the bot's bearing toward the slot's angle, inside the arc (GLYPH_EDGE_ARC). Returns x, y, done (the bot's bearing is
-- within GLYPH_SLOT_DONE of the slot's angle) and the radians left.
function PushRules.GlyphSlotStep(tx, ty, x, y, bx, by, slot, radius)
	local bearing = PushRules.GlyphBearing(tx, ty, x, y, bx, by)
	local left = PushRules.GlyphSlotAngle(slot) - bearing
	local maxStep = PushRules.GLYPH_SLOT_MAX_STEP
	local angle = bearing + math.max(-maxStep, math.min(maxStep, left))
	angle = math.max(-PushRules.GLYPH_EDGE_ARC, math.min(PushRules.GLYPH_EDGE_ARC, angle))
	local cosine, sine = math.cos(angle), math.sin(angle)
	local dx, dy = bx * cosine - by * sine, bx * sine + by * cosine
	return tx + dx * radius, ty + dy * radius, math.abs(left) <= PushRules.GLYPH_SLOT_DONE, math.abs(left)
end

-- PushThink's walk to the lane front (#12, game 071 47:20-47:41): a bot 2000+ from its lane's front walks there,
-- unless a hero hit it in the last 3s, or the lane has none of its own buildings left (s.laneTier 4: T3 and both
-- barracks down) and a target building was found (another lane's barracks or the T4s): then the bot stays on that
-- target ("lane-done") instead of walking back to a front with nothing to take.
-- Returns "walk", "lane-done" or "stay".
function PushRules.FrontWalk(s)
	if (s.distanceToFront or 0) <= 2000 or s.recentlyHit then
		return "stay"
	end
	if (s.laneTier or 0) >= 4 and s.hasTarget then
		return "lane-done"
	end
	return "walk"
end

-- No walk back to the lane front right after a tower step-out or in a window at its target (#324, game 110: 27:02-27:34
-- Earth Spirit, Death Prophet, Viper and Sniper stepped out of the Dire mid T2 at 805 HP as Radiant's dead2 window opened
-- and walked 6600-6977 back to our lane front, returning at 27:34 after the window ended; 17:16 and 18:14 the same, also
-- for bots that had not stepped out themselves but stood next to one that had). Asked only when the walk would run
-- (2000+ from the front, no hero hit in 3s). s: finish (this bot holds a finish on a tower of this lane within 2000),
-- window (a window runs on this lane), windowTargetDist (bot to the
-- window's target building, nil: none), alliesNear (ours within 1600, the bot counted), ownSince (seconds since this
-- bot's step-out on this lane, nil: none), groupSince / groupTowerDist (the team's last step-out on this lane and the bot's
-- distance to its tower), switchGo / switchTargetDist (the team's fresh lane switch keeps this bot at its T3, and the
-- bot's distance to it). Returns "finish", "window" or "switch" (no walk: the push goes on at the target), "switch-walk"
-- (the walk goes to the switch's T3), "step-out" or "group-step-out" (hold out of the tower's reach), or nil (walk).
-- Choices, not game data.
PushRules.FRONT_HOLD_SECONDS = 8
PushRules.FRONT_HOLD_RANGE = 2000
PushRules.FRONT_HOLD_WINDOW_ALLIES = 3
-- The fall-back to wait for our wave is a team decision (live game 188, 31:47, maintainer: "CM left behind and
-- sometimes walk back to enemy tower when other 4 teammate went back to wait for ally creep wave"). Radiant pushed the
-- Dire top T3 in a dead3/dead2 window with no creep at it; the tower hit Crystal Maiden (`tower-step-out why=damage`
-- t=1896) and the other four walked back toward our wave, out of FRONT_HOLD_RANGE of the tower, so their hold asked
-- nothing (their front-hold lines stop at t=1902). She stood 1959-1968 from the tower, inside the range, and her
-- alliesNear (ours within 1600 of her, `allies=4`) still counted the four walking away: `front-hold why=window act=push`
-- at t=1902 and t=1906 sent her back to the tower alone, and `why=step-out act=to-point` at t=1904 walked her back to
-- her step-out point by the tower. othersNear counts only the other heroes that stay with the push: within
-- FRONT_HOLD_RANGE of the tower and within FRONT_HOLD_GROUP_RADIUS of this bot or of the tower. A window push (back
-- toward the tower) needs FRONT_HOLD_GROUP_OTHERS of them; a hold after a step-out (staying just out of the reach)
-- needs FRONT_HOLD_STAY_OTHERS, so a pair still holds together. Fewer gives "group-back": the walk to our lane front
-- runs, the same walk the group took. nil othersNear (not counted) keeps the old answers. Choices, not game data.
PushRules.FRONT_HOLD_GROUP_OTHERS = 2
PushRules.FRONT_HOLD_STAY_OTHERS = 1
PushRules.FRONT_HOLD_GROUP_RADIUS = 1200
-- While the team's fresh lane switch keeps this bot (switchGo with its T3 known) the walk back to our lane front is not
-- the group's walk: the group is walking to that T3 (PR #327 item 61, headless game 318 t=2412-2420: after
-- `team-lane-switch tower=badguys_tower3_bot`, Sniper 982 from it with no other there yet printed `front-hold
-- why=group-back allies=0` and `step=to-front dist=3748`; Io, Techies and Magnus flipped between `why=switch-walk` at
-- 2001-2045 and `why=group-back` at 1951-1990 every think, walking out and in at the 2000 line). So "group-back"
-- becomes "switch-walk": the bot waits at the switch's spot out of the T3's reach (the caller's act=gather within
-- FRONT_HOLD_RANGE) until enough of ours are there for "window" or "switch". No lone push (live game 188).
local function groupBack(s)
	if s.switchGo and s.switchTargetDist ~= nil then
		return "switch-walk"
	end
	return "group-back"
end
function PushRules.FrontWalkHold(s)
	if s.finish then
		return "finish"
	end
	local tooFewToPush = s.othersNear ~= nil and s.othersNear < PushRules.FRONT_HOLD_GROUP_OTHERS
	local groupLeft = s.othersNear ~= nil and s.othersNear < PushRules.FRONT_HOLD_STAY_OTHERS
	if
		s.window
		and s.windowTargetDist ~= nil
		and s.windowTargetDist <= PushRules.FRONT_HOLD_RANGE
		and (s.alliesNear or 0) >= PushRules.FRONT_HOLD_WINDOW_ALLIES
	then
		if tooFewToPush then
			return groupBack(s)
		end
		return "window"
	end
	if s.ownSince ~= nil and s.ownSince <= PushRules.FRONT_HOLD_SECONDS then
		if groupLeft then
			return groupBack(s)
		end
		return "step-out"
	end
	-- The team's fresh lane switch keeps this bot at its T3 (switchGo: LaneSwitchRules.GoHolds, switchTargetDist: to
	-- that T3; headless game 291 t=2546 and t=2566, Earthshaker, Necrophos and Puck walked 3000-6000 to our lane front
	-- from the switch's T3): "switch", no walk, the push goes on there as in a window. The team's step-out note does not
	-- hold it (the caller drops the note at that T3); this bot's own step-out above still does.
	if s.switchGo and s.switchTargetDist ~= nil and s.switchTargetDist <= PushRules.FRONT_HOLD_RANGE then
		if tooFewToPush then
			return groupBack(s)
		end
		return "switch"
	end
	-- Farther from it (headless game 299 t=2522-2528: 2181-4285 from the new T3, `lane-switch-yield why=front-walk ok=1`
	-- 14 times and no effect; Bloodseeker `step=to-front dist=10284` to our bottom creep front): "switch-walk", the
	-- walk goes to the switch's T3, not to our lane front. The caller asks only within LaneSwitchRules.GO_NEAR.
	if s.switchGo and s.switchTargetDist ~= nil then
		return "switch-walk"
	end
	if
		s.groupSince ~= nil
		and s.groupSince <= PushRules.FRONT_HOLD_SECONDS
		and s.groupTowerDist ~= nil
		and s.groupTowerDist <= PushRules.FRONT_HOLD_RANGE
	then
		if groupLeft then
			return "group-back"
		end
		return "group-step-out"
	end
	return nil
end

-- A step-out goes to the tower's reach + STEP_OUT_PAST_REACH at least (live game df7ed7d 13:55, Radiant mid push: the
-- step-outs ended at 903-909 from the Dire mid T1, just past its 868 reach, and the next approach walked back in; 8
-- step-outs in 25 s). safe is the caller's distance (attack range + 200); reach the tower's reach for this bot (attack
-- range plus both hulls). Choices, not game data.
PushRules.STEP_OUT_PAST_REACH = 200
function PushRules.StepOutSafe(safe, reach)
	return math.max(safe or 0, (reach or 0) + PushRules.STEP_OUT_PAST_REACH)
end

-- A push with no lane creep at the tower does not walk into its reach unless the tower falls fast (live game df7ed7d
-- 13:55: Sniper, Viper, Death Prophet and Winter Wyvern at the Dire mid T1 with no creeps, 13 approaches and 8 damage
-- step-outs in 25 s, Viper died): with no allied lane creep within TOWER_NO_CREEP_CREEP_RANGE of the tower and our lane
-- front further than TOWER_NO_CREEP_FRONT_RANGE from it, the group goes in only when its attacks bring the tower down
-- in TOWER_NO_CREEP_FALL_SECONDS and the tower's damage on this bot over that time stays under
-- TOWER_NO_CREEP_HP_SHARE of its HP; else it holds out of the reach for the next wave. After a step-out of this bot
-- it keeps holding for FRONT_HOLD_SECONDS even if the numbers look good again (they flip as heroes walk in).
-- s: creepsNear (allied lane creeps within the range of the tower), frontToTower (our lane front to the tower),
-- towerHp, groupDps (our attack damage on the tower per second), towerDps (the tower's damage per second on this bot),
-- health (this bot's HP), stepOutSince (seconds since this bot's step-out on this tower, nil: none); and for a window
-- (PushRules.TowerNoCreepWindowGo, checked after the step-out hold): windowLeft, windowDps, heroes, backdoor.
-- Returns "go" or "hold", fallSecs (nil when the group does no damage) and why: "own-hits" when this bot's own hits
-- take it (PushRules.TowerNoCreepOwnHits, then also the hits as a 4th value), "window" when the window let it go;
-- on a step-out hold "step-out-window" (the window would let it go once the hold ends) or "step-out".
-- Choices, not game data.
PushRules.TOWER_NO_CREEP_CREEP_RANGE = 700
PushRules.TOWER_NO_CREEP_FRONT_RANGE = 600
PushRules.TOWER_NO_CREEP_FALL_SECONDS = 5
PushRules.TOWER_NO_CREEP_HP_SHARE = 0.6
function PushRules.TowerNoCreepHold(s)
	local fallSecs = nil
	if (s.groupDps or 0) > 0 then
		fallSecs = (s.towerHp or 0) / s.groupDps
	end
	if (s.creepsNear or 0) > 0 or (s.frontToTower or math.huge) <= PushRules.TOWER_NO_CREEP_FRONT_RANGE then
		return "go", fallSecs
	end
	-- This bot's own hit or two take it (PushRules.TowerNoCreepOwnHits): go, before the step-out hold (the tower falls,
	-- so the numbers cannot flip back). The 4th value: the hits it needs.
	local ownGo, ownHits, ownSecs = PushRules.TowerNoCreepOwnHits(s)
	if ownGo then
		return "go", ownSecs, "own-hits", ownHits
	end
	if s.stepOutSince ~= nil and s.stepOutSince <= PushRules.FRONT_HOLD_SECONDS then
		-- "step-out-window": the window would take the tower; the caller keeps the bot just out of reach for it.
		return "hold", fallSecs, PushRules.TowerNoCreepWindowGo(s) and "step-out-window" or "step-out"
	end
	local windowGo, windowFall = PushRules.TowerNoCreepWindowGo(s)
	if windowGo then
		return "go", windowFall, "window"
	end
	if fallSecs ~= nil and fallSecs <= PushRules.TOWER_NO_CREEP_FALL_SECONDS then
		local taken = (s.towerDps or 0) * fallSecs
		if taken <= PushRules.TOWER_NO_CREEP_HP_SHARE * (s.health or 0) then
			return "go", fallSecs
		end
	end
	return "hold", fallSecs
end

-- The no-creep hold gives way to a big window (PR #327, live game 5037a70 63:19-63:27: four enemies dead for 60+ s,
-- `window=59 dmg5s=2650`, and the group stood 2000 from Dire's 1152 HP mid T3 printing `groupDps=0 act=hold`: the
-- group's damage was read only within 1600 of the tower, so a group out there never read any). The group goes in
-- when its damage, after the backdoor protection, takes the tower within TOWER_NO_CREEP_WINDOW_SHARE of the window
-- and the tower's hits, shared over the heroes, stay under TOWER_NO_CREEP_HP_SHARE of this bot's HP.
-- s (besides TowerNoCreepHold's): windowLeft (seconds left in the advantage window on this lane, nil: none),
-- windowDps (the heroes' attack damage on the tower per second, read wherever they stand), heroes (how many of ours
-- that is), walk (their mean seconds to walk into attack range; nil: TOWER_NO_CREEP_WINDOW_WALK), backdoor (the tower has backdoor protection: game data npc_units.txt gives `backdoor_protection` to the
-- T2s and `backdoor_protection_in_base` to the T3s, T4s, barracks and Ancient, none to the T1s; with no creep of ours
-- near, it is on).
-- Backdoor protection (npc_abilities.txt, 2026-12-11): radius 900, activation_time 15, regen_rate 90; the tooltip
-- says the structure "takes reduced damage" but no value is in the game data (unverified). TOWER_NO_CREEP_BACKDOOR_SHARE
-- is the share of the heroes' damage that stays, read from #501's own measurement (live game 5282e6b 60:14: estimate
-- 1964 per 5s, and the T4s lost 1201 HP in 19s with no creep at them: (1201 / 19 + 90) / (1964 / 5) = 0.39). That read
-- also holds heroes who were not hitting, so it errs low (safe). TOWER_NO_CREEP_WINDOW_WALK: seconds to walk in when the caller
-- has no read (as TempoRules.BASE_FIRST_WALK). Share and walk are choices, not game data. Returns go, fallSecs (walk included; nil when
-- not checked or the regen beats the damage).
PushRules.TOWER_NO_CREEP_BACKDOOR_SHARE = 0.4
PushRules.TOWER_NO_CREEP_BACKDOOR_REGEN = 90
PushRules.TOWER_NO_CREEP_WINDOW_SHARE = 0.5
PushRules.TOWER_NO_CREEP_WINDOW_WALK = 6
function PushRules.TowerNoCreepWindowGo(s)
	if s.windowLeft == nil or s.windowLeft <= 0 or (s.windowDps or 0) <= 0 then
		return false, nil
	end
	local rate = s.windowDps
	if s.backdoor then
		rate = rate * PushRules.TOWER_NO_CREEP_BACKDOOR_SHARE - PushRules.TOWER_NO_CREEP_BACKDOOR_REGEN
	end
	if rate <= 0 then
		return false, nil
	end
	local walk = type(s.walk) == "number" and s.walk or PushRules.TOWER_NO_CREEP_WINDOW_WALK
	local fallSecs = (s.towerHp or 0) / rate + walk
	if fallSecs > PushRules.TOWER_NO_CREEP_WINDOW_SHARE * s.windowLeft then
		return false, fallSecs
	end
	local taken = (s.towerDps or 0) * fallSecs / math.max(1, s.heroes or 1)
	return taken <= PushRules.TOWER_NO_CREEP_HP_SHARE * (s.health or 0), fallSecs
end

-- The no-creep hold gives way to a tower this bot finishes with its own hits (#12, live game 213 22:47-23:03): Dire's
-- mid T1 stood at 41 HP for 28s while Bloodseeker, Primal Beast and Techies held about 2000 out printing
-- `tower-no-creep-hold towerHp=41 groupDps=0 act=hold` (the group's damage is read only near the tower). Maintainer,
-- 30:00: "tower hp is low and we can finish fast, keep attacking even if no ally creep nearby". Go when this bot's
-- hits take the tower in at most TOWER_NO_CREEP_OWN_HITS hits and TOWER_NO_CREEP_OWN_SECONDS from entering the
-- tower's reach (the walk from the reach's edge into attack range, the wind-up, the hits), and the tower's damage on it
-- over that time stays under TOWER_NO_CREEP_HP_SHARE of its HP. The walk up to the reach's edge is outside the tower's
-- fire and is not counted. Any tier: on a backdoor-protected tower the hit keeps TOWER_NO_CREEP_BACKDOOR_SHARE and the
-- tower regenerates TOWER_NO_CREEP_BACKDOOR_REGEN per second over the hits (see TowerNoCreepWindowGo). s (besides
-- TowerNoCreepHold's): ownHitDamage (this bot's damage per hit on the tower, after armor), ownInsideWalk (seconds
-- from the tower's reach into attack range), ownWindup (seconds to the first hit landing), ownSpa (seconds per attack).
-- Returns go, hits and seconds (nil when there is no hit read). Choices, not game data.
PushRules.TOWER_NO_CREEP_OWN_HITS = 2
PushRules.TOWER_NO_CREEP_OWN_SECONDS = 3
function PushRules.TowerNoCreepOwnHits(s)
	local perHit = s.ownHitDamage or 0
	if s.backdoor then
		perHit = perHit * PushRules.TOWER_NO_CREEP_BACKDOOR_SHARE
	end
	if perHit <= 0 or (s.towerHp or 0) <= 0 then
		return false, nil, nil
	end
	local lead = (s.ownInsideWalk or 0) + (s.ownWindup or 0)
	local spa = s.ownSpa or 1.7
	local hits = math.ceil(s.towerHp / perHit)
	local secs = lead + (hits - 1) * spa
	-- The regen over the hits needs more hits, which take longer: a few rounds settle it (or pass the limit).
	for _ = 1, 3 do
		if not s.backdoor or hits > PushRules.TOWER_NO_CREEP_OWN_HITS then
			break
		end
		hits = math.ceil((s.towerHp + PushRules.TOWER_NO_CREEP_BACKDOOR_REGEN * secs) / perHit)
		secs = lead + (hits - 1) * spa
	end
	if hits > PushRules.TOWER_NO_CREEP_OWN_HITS or secs > PushRules.TOWER_NO_CREEP_OWN_SECONDS then
		return false, hits, secs
	end
	return (s.towerDps or 0) * secs <= PushRules.TOWER_NO_CREEP_HP_SHARE * (s.health or 0), hits, secs
end

-- No creep of ours on the enemy high ground (maintainer, live game 5037a70 63:19: "if no ally creep in enemy high
-- ground, get out of high ground instead of standing still. not waiting there"; "leave high ground, or move to nearby
-- lane t3 if t2 already down and ally creep is there"). Is a held tower on the high ground? The T3s and T4s (the
-- barracks and the Ancient are no towers: the no-creep hold never holds at them).
function PushRules.IsHighGroundTowerName(name)
	return type(name) == "string"
		and (string.find(name, "tower3", 1, true) ~= nil or string.find(name, "tower4", 1, true) ~= nil)
end
-- Which lane's T3 the group moves to instead: LaneSwitchRules.Pick (bots/lib/systems/lane_switch_rules.lua; #614
-- decision: a neighbouring lane only, its T2 down, its T3 seen with the backdoor protection off; our creeps there are no
-- longer needed). Our creeps within NO_CREEP_SWITCH_CREEP_RANGE of the held tower still make the hold wait for them
-- (creepsComing, act=wait-creeps), and of another lane's T3 are logged (creeps=).
PushRules.NO_CREEP_SWITCH_CREEP_RANGE = 1500
-- Where the group leaves the high ground to: down the lane it came from, LEAVE_HG_PAST past the T3's reach from the
-- lane's T3 spot, toward our side of the lane. anchor: the T3 spot { x, y }; toward: a point of the lane on our side of
-- it (GetLocationAlongLane); bot: { x, y }; reach: the T3's attack range. Returns x, y, done (the bot is already that
-- far down the lane: it holds where it is). A choice, not game data: the T3 ramps are about 500 long.
PushRules.LEAVE_HG_PAST = 600
function PushRules.LeaveHighGroundPoint(anchor, toward, bot, reach)
	local dx, dy = toward.x - anchor.x, toward.y - anchor.y
	local length = math.sqrt(dx * dx + dy * dy)
	if length < 1 then
		return nil, nil, false
	end
	dx, dy = dx / length, dy / length
	local away = (reach or PushRules.T3_REACH) + PushRules.LEAVE_HG_PAST
	local x, y = anchor.x + dx * away, anchor.y + dy * away
	local done = false
	if bot ~= nil then
		done = (bot.x - anchor.x) * dx + (bot.y - anchor.y) * dy >= away
	end
	return x, y, done
end

-- Finish hold (#12, game 072 10:11-10:38): once a tower can be finished (FinishTower: 2+ allies whose 5s damage beats
-- its HP), the push stays on it through the other gates while: the tower stands, our base is not hit, 2+ of ours are
-- at it, fewer enemy heroes than ours are near it, the bot is above 30% HP, our 5s damage still beats its HP, and for
-- 15s at most. A Glyph pauses it (game 074 21:48-22:06, maintainer live 2026-11-23): while the tower has the Glyph the
-- hold is kept ("glyph": the bots wait at the tower, PushRules.GlyphWait) without the damage and 15s checks; the
-- caller stops the 15s clock for the Glyph's duration (s.age excludes it). Was: a Glyph dropped the hold every think.
-- Returns keep, why.
PushRules.FINISH_COMING_RANGE = 1800
-- Our net-worth lead under which two arriving enemies end a finish as "stronger" (game 105 fix A.2). A choice, set
-- against game 105's drops: Dire at +180..+380 (died after the hold) and -1905 drop; Radiant at +2475 (t=1435), +4965
-- (t=635) and +11185 (t=1930) keep.
PushRules.FINISH_STRONGER_LEAD = 1000
-- After a "stronger" or "outdamaged" drop the bot's push desire stays under FINISH_DROP_OUT_CAP for
-- FINISH_DROP_OUT_SECONDS on every lane, so the drop takes it out of the tower's fight (game 105: the dropped bots stayed
-- in push mode at the tower and died). Choices, not game data.
PushRules.FINISH_DROP_OUT_SECONDS = 5
PushRules.FINISH_DROP_OUT_CAP = 0.1
function PushRules.FinishDropOut(why)
	return why == "stronger" or why == "outdamaged" or why == "behind"
end
-- The focused bot's horizon for "outdamaged" (game 106 fix A.3; a choice, the plan's 2-3s).
PushRules.FINISH_FOCUS_SECONDS = 2.5
-- A tower that falls in about a second is not left for a tanking drop (game 106 fix A.1, 24:03-24:08: Spirit Breaker,
-- Zeus and Templar Assassin dropped why=tanking at towerHp 693 / 527 / 364 with dmg5s 3189-3916, and the tower stood
-- until 30:45). Kept when our 5s damage, at that rate, kills it within FINISH_KILL_SOON_SECONDS, the bot is above
-- FINISH_KILL_SOON_HP and the tower has no Glyph (the multishot). Choices, not game data.
PushRules.FINISH_KILL_SOON_SECONDS = 1.5
PushRules.FINISH_KILL_SOON_HP = 0.5
function PushRules.FinishKillsSoon(s)
	if s.glyphed or (s.hp or 0) <= PushRules.FINISH_KILL_SOON_HP or (s.towerHp or 0) <= 0 then
		return false
	end
	-- The measured loss caps the estimate when it is known (#12, game 131 t=863: Huskar tanked Radiant's bottom T1 on
	-- dmg5s=1932 against 267 HP while the tower lost real=110 in 5s).
	local damage5s = s.damage5s or 0
	if s.real5s ~= nil then
		damage5s = math.min(damage5s, s.real5s)
	end
	return damage5s / 5 * PushRules.FINISH_KILL_SOON_SECONDS >= s.towerHp
end
-- A finish hold needs real hits on the tower (#12, game 131 t=857-872, maintainer: "huskar still standing at bottom
-- radiant t1 rim and still hit by the tower"): armed `finish-tower hp=428 ... real=140 hitting=2 arm=low`, then held
-- at the rim (`finish-hold why=gate:cap dmg5s=1932 towerHp=267 real=110`) for 10s of tower shots with no creep, his
-- own `tower-deflect-walk from=no-creep` and the hold's attack in turn, HP 0.87 to 0.57, until `finish-drop
-- why=timeout real=76`. The 5s estimate counts every bot near the tower, hitting or not. After FINISH_REAL_HITS_GRACE
-- seconds of a hold (the walk in), the measured loss (s.real5s) must kill it within the hold's time left (at least
-- FINISH_KILL_SOON_SECONDS); while there are too few samples for it (nil), one of our heroes must attack it now
-- (s.hitting; nil: not read). The measured loss decides when known: games 130/131 armed `hitting=0` holds that our
-- creeps and heroes finished (game 131 t=2017 `real=173 hitting=0 arm=low` on 414 HP, fell at t=2028). True: drop
-- it, "no-real-hits". Choices, not game data.
PushRules.FINISH_REAL_HITS_GRACE = 2
PushRules.FINISH_HOLD_SECONDS = 15
-- Returns drop and, when the quick-finish wait (PushRules.FinishHitsWait) kept a hold this check would have dropped,
-- a second value true (the caller's [SHy-PUSH] finish-over=no-real-hits line); when the grace from attack range
-- (PushRules.FinishGraceAge) kept it, a third value true (the caller's finish-hold-keep why=walk-in line).
function PushRules.FinishNoRealHits(s)
	if s.hitting == nil or s.glyphed or (s.age or 0) < PushRules.FINISH_REAL_HITS_GRACE then
		return false
	end
	local drop
	if s.real5s == nil then
		drop = s.hitting < 1
	else
		local left = math.max(PushRules.FINISH_KILL_SOON_SECONDS, PushRules.FINISH_HOLD_SECONDS - (s.age or 0))
		drop = s.real5s / 5 * left < (s.towerHp or 0)
	end
	if drop and PushRules.FinishHitsWait(s) then
		return false, true
	end
	if drop and PushRules.FinishGraceAge(s) < PushRules.FINISH_REAL_HITS_GRACE then
		return false, false, true
	end
	return drop
end
-- The no-real-hits grace counts from this bot's attack reach on the tower, not from the arm (#87 item 149, maintainer
-- 2026-12-24: "use your default answers"). Game 242 t=794-796: Windranger armed Radiant's mid T1 at 393 HP from 1154
-- away and dropped `finish-hold-skip why=no-real-hits held=2 real=0 hitting=0` before her first hit; the tower stood
-- until t=836. s.reachAge: seconds since this bot was first within its attack reach of the tower on this hold (Glyph
-- seconds left out); false: not yet; nil: not read (the grace counts from the arm, as before). For a bot that never
-- gets there the grace starts FINISH_WALK_IN_MAX seconds into the hold: a hold arms within 1200 of the tower
-- (FinishTower's GetNearbyTowers(1200), LOW_IN_REACH_RANGE), and a melee hero at 300 move speed walks the about 1000
-- to its reach in about 3.5s. Returns the seconds the grace has run (under 0 while it waits). A choice.
PushRules.FINISH_WALK_IN_MAX = 5
function PushRules.FinishGraceAge(s)
	local age = s.age or 0
	if s.reachAge == nil then
		return age
	end
	local capped = age - PushRules.FINISH_WALK_IN_MAX
	if s.reachAge == false then
		return capped
	end
	return math.max(s.reachAge, capped)
end
-- A finish the group ends at once waits for its real hits (#12, live game 213 30:00, maintainer: "it seems that 'get
-- back when the ally creep is <3' rule take over 'tower hp is low and we can finish fast, keep attacking even if no
-- ally creep nearby'"). Radiant's four armed Dire's bottom T1 at 448 HP on dmg5s=1373-2491, and 2s later each one
-- dropped `finish-hold-skip why=no-real-hits`: t=1791 `real=86 hitting=3` and t=1792 `real=120 hitting=2` (the 3s of
-- samples still held the walk in), Puck the moment the Glyph ended (t=1799 `held=9 real=- hitting=0`: the grace was
-- spent before the Glyph, which clears the samples), Primal Beast at t=1804 (`real=52 hitting=1`, his hits cut by the
-- deflect walk-out). The tower stood 21s. While our 5s estimate is FINISH_QUICK_FACTOR times the tower's HP, the
-- no-real-hits drop waits until our heroes have hit it for FINISH_REAL_WINDOW seconds (the samples then hold only
-- hits), at most FINISH_QUICK_WAIT seconds from when the tower could be hit (the hold's start, or the Glyph's end).
-- Game 131's Huskar (1932 against 267, 7x, hitting for 6s) still drops: the wait is over by then, and his tanking
-- alone is the tank-alone drop before it. s.sinceGo: seconds since the tower could be hit (nil: not read, no wait);
-- s.hitFor: seconds our heroes hit it since then. Returns true while the drop waits. Choices, not game data.
PushRules.FINISH_QUICK_FACTOR = 3
PushRules.FINISH_QUICK_WAIT = 6
-- The group ends it at once: not Glyphed, and our 5s estimate is FINISH_QUICK_FACTOR times its HP. Such a hold also
-- ends this bot's tower-deflect walk-out on that tower (Push.LogFinishOver), so the finish's attack order runs.
function PushRules.FinishQuick(s)
	return not s.glyphed and (s.towerHp or 0) > 0 and (s.damage5s or 0) >= s.towerHp * PushRules.FINISH_QUICK_FACTOR
end
function PushRules.FinishHitsWait(s)
	if s.sinceGo == nil or not PushRules.FinishQuick(s) then
		return false
	end
	if s.sinceGo >= PushRules.FINISH_QUICK_WAIT then
		return false
	end
	return (s.hitFor or 0) < PushRules.FINISH_REAL_WINDOW
end
-- After a held finish dropped while staying was safe (alone, tanking, slow), the bot may arm it again on that tower
-- for FINISH_REARM_SECONDS past the lane gates (not-team-lane, the lane front 2500 away; game 106 fix A.1, 24:03: the
-- Glyph ended, the lane front had jumped to 8991, `push-gate why=not-team-lane` kept them off a 693 HP tower).
PushRules.FINISH_REARM_SECONDS = 8
function PushRules.FinishReArmAfter(why)
	return why == "alone" or why == "tanking" or why == "slow"
end
-- Our heroes count at a Glyphed tower from this far (game 106 fix A.1, 23:56-24:01: the five waited the Glyph out at
-- 970-1368 from Radiant's mid T2, Push.TowerHitters counted 1 within 1200, and all five dropped the finish why=alone).
-- The Glyph wait's cap (the reach + 500, about 1370) + 200.
PushRules.FINISH_GLYPH_HITTER_RANGE = 1600
-- A low enemy tower in reach is a finish target whatever the lane (game 106 fix A.2, 35:44: Sniper at full HP 346 from
-- Dire's T4 at 409 HP, 16%, walked 5476 to the top lane's front: `finish-tower-check hp=409 why=lane-front`). The
-- tower can be hit (no Glyph, no backdoor), is under LOW_IN_REACH_HP of its HP, within LOW_IN_REACH_RANGE of the bot,
-- and fewer enemy heroes than our heroes stand within 1200 of it (strictly fewer, not the plan's "at most": the finish
-- hold drops on as many, why=enemies, so an even count would arm and drop every think). s: attackable, hpRatio (the
-- tower's), distance (bot to tower), enemiesNear, alliesNear (our heroes at the tower, the bot included). Returns true
-- and "low-in-reach", or false and why: closed | hp | far | enemies.
PushRules.LOW_IN_REACH_HP = 0.25
PushRules.LOW_IN_REACH_RANGE = 1200
function PushRules.LowInReach(s)
	if not s.attackable then
		return false, "closed"
	end
	if (s.hpRatio or 1) >= PushRules.LOW_IN_REACH_HP then
		return false, "hp"
	end
	if (s.distance or math.huge) > PushRules.LOW_IN_REACH_RANGE then
		return false, "far"
	end
	if (s.enemiesNear or 0) >= math.max(1, s.alliesNear or 0) then
		return false, "enemies"
	end
	return true, "low-in-reach"
end
-- The lane-front gate of the first finish arm (push.lua FinishTower): a tower FINISH_LANE_FRONT_RANGE or more from this
-- lane's front is refused (`finish-tower-check why=lane-front`), unless it has the Glyph and no backdoor protection
-- (s.glyphOnly: the group at it still counts) or it is a low tower in reach on this lane (#87 item 149, game 242
-- t=791-796: Keeper, Earthshaker, Windranger and Shadow Demon printed `why=lane-front front=2728-2908` on Radiant's mid
-- T1 at 393 HP, ratio 0.22, 1083-1154 away, and `finish-tower why=low-in-reach` in the same second; game 237 t=1271
-- the same at 0.24 and 851). s.lowInReach: PushRules.LowInReach passed and our 5s damage at it beats its HP (as
-- Push.FinishExemptArm's); s.sameLane: this lane is the tower's
-- (Push.LowInReachLane), so the other two lanes' desires do not arm a hold on it. Returns refuse.
PushRules.FINISH_LANE_FRONT_RANGE = 2500
function PushRules.FinishLaneFrontRefuses(s)
	if (s.frontDist or 0) < PushRules.FINISH_LANE_FRONT_RANGE or s.glyphOnly then
		return false
	end
	return not (s.lowInReach and s.sameLane)
end
-- The finish arms on damage that is really landing (#12, game 107 fix A.1, 23:55: all five Dire armed
-- `finish-tower hp=2500 dmg5s=3036 allies=5` on Radiant's full-HP mid T2 while they still walked in
-- (`step=approach-target dist=562-1407`); the tower lost 419 HP in the next 5s and about 820 in the 5s after, the hold
-- lifted past behind-stop, and all five died at 24:12-24:22). Our 5s estimate (Push.TowerHitters, the engine's
-- GetEstimatedDamageToTarget of every bot within 1200, hitting or not) read 1.6-7x the HP the tower lost in game 107
-- (t=690 2203 vs about 810; t=1189 2041 vs 635; t=1435 3036 vs 419-930; t=1848 1619 vs 1030). Under FINISH_REAL_HP of
-- its HP the tower is armed as before; above it the estimate must beat its HP and so must the measured loss (the
-- tower's HP over the last FINISH_REAL_WINDOW seconds, scaled to 5s; read from FINISH_REAL_MIN_SPAN seconds of
-- samples on). s: hpRatio, towerHp, estimate5s, real5s (nil: not enough samples). Returns arm and why:
-- low | dmg, or est | real-wait | real-slow. Only the first arm (FinishTower) reads it: a re-arm after a Glyph
-- (Push.FinishExemptArm) keeps the estimate, the Glyph's seconds read as no loss. Choices, not game data.
PushRules.FINISH_REAL_HP = 0.25
PushRules.FINISH_REAL_WINDOW = 3
PushRules.FINISH_REAL_MIN_SPAN = 2
-- In an advantage window on the tower's lane (#324, game 110 27:02-27:34: Radiant's dead2 window with respawnLeft=29
-- opened at the Dire mid T2 at 805 HP; the measured loss had been 382 per 5s, about 11s to kill, but the finish needed
-- the kill within 5s, and the window ended with the T2 standing): s.windowLeft (the window's seconds until the first
-- respawn) and s.windowReal5s (the measured loss, or the last one read before a Glyph) arm it when that loss kills the
-- tower FINISH_WINDOW_MARGIN seconds before the respawn ("window"). Otherwise the checks below, as before.
-- The kill must also fit FINISH_WINDOW_MAX_KILL, the finish hold's own 15s timeout (PushRules.FinishHold "timeout").
PushRules.FINISH_WINDOW_MARGIN = 3
PushRules.FINISH_WINDOW_MAX_KILL = 15
function PushRules.FinishArmDamage(s)
	if (s.hpRatio or 1) < PushRules.FINISH_REAL_HP then
		return true, "low"
	end
	if s.windowLeft ~= nil and (s.windowReal5s or 0) > 0 then
		local killSeconds = (s.towerHp or 0) / (s.windowReal5s / 5)
		if
			killSeconds <= s.windowLeft - PushRules.FINISH_WINDOW_MARGIN
			and killSeconds <= PushRules.FINISH_WINDOW_MAX_KILL
		then
			return true, "window"
		end
	end
	if (s.estimate5s or 0) < (s.towerHp or 0) then
		return false, "est"
	end
	if s.real5s == nil then
		return false, "real-wait"
	end
	if s.real5s < (s.towerHp or 0) then
		return false, "real-slow"
	end
	return true, "dmg"
end
-- The measured loss over 5s from a tower's HP samples ({ t =, hp = }, oldest first; the last is the current HP). Drops
-- the samples older than FINISH_REAL_WINDOW (keeping one), and returns nil while they span under FINISH_REAL_MIN_SPAN.
function PushRules.RealDamage5s(samples, now)
	while #samples > 1 and samples[1].t < now - PushRules.FINISH_REAL_WINDOW do
		table.remove(samples, 1)
	end
	local first, last = samples[1], samples[#samples]
	if first == nil or now - first.t < PushRules.FINISH_REAL_MIN_SPAN then
		return nil
	end
	return math.max(0, first.hp - last.hp) / (now - first.t) * 5
end
-- An enemy that likely holds the Aegis (game 107 fix A.1: Radiant took it at 23:59 and Dire's finish held on): Roshan
-- died within the Aegis's time (PushRules.AegisLeft) and our team has not held an Aegis since that kill (ourSeenAt: the
-- last time our team held one, nil: never). A proxy: the enemy may have used it or let it expire.
function PushRules.EnemyAegisLikely(killAt, now, turbo, ourSeenAt)
	if PushRules.AegisLeft(killAt, now, turbo) == nil then
		return false
	end
	return ourSeenAt == nil or ourSeenAt < killAt
end
-- How far behind in net worth "clearly stronger" is for the behind-stop finish drop (PushRules.FinishHold "behind").
-- A choice: game 107's drop came at -4375; behind-stop itself starts at 2000 behind.
PushRules.FINISH_BEHIND_STRONG_LEAD = 3000
-- No new finish on a tier 3 or 4 tower while every enemy hero is alive and about as many of them come (game 106 fix
-- A.3, 22:12-23:13: Radiant held a finish on Dire's mid T3 in an Aegis window as four Dire arrived; Earth Spirit, Viper
-- and Dark Willow died, Dire lost nobody). s: tier, allEnemiesAlive, coming (enemy heroes within FINISH_COMING_RANGE of
-- the tower), allies (our heroes at it). True when the finish is not armed. It runs before the low-in-reach finish.
function PushRules.FinishArmHgBlocked(s)
	return (s.tier or 0) >= 3 and s.allEnemiesAlive == true and (s.coming or 0) >= (s.allies or 0) - 1
end
-- The last hit on a nearly dead tower outweighs a drop for the enemies' damage or a stronger team (#12, game 119
-- t=2195-2202: all five Radiant bots waited out the Glyph on Dire's second T4 at 10 HP, and at t=2199-2202 every one
-- dropped `finish-drop why=outdamaged ... towerHp=10 coming=3-4 enemyDmg5s=1624-3678`, then a 5s drop-out and a 5s
-- finish block; the Glyph ended at about t=2202 and nobody hit the tower until t=2213).
-- The window our hits must kill it in (FINISH_LAST_HIT_SECONDS, counted from the Glyph's end on a Glyphed tower) and
-- the most Glyph seconds left for it to count (FINISH_LAST_HIT_GLYPH_LEFT). Choices from the plan ("~1.5s", "~2s"),
-- not game data.
PushRules.FINISH_LAST_HIT_SECONDS = 1.5
PushRules.FINISH_LAST_HIT_GLYPH_LEFT = 2
-- The override is read again every think with a fresh window, so it could hold a bot whose hits never land while the
-- enemies wear it down. It expires FINISH_LAST_HIT_SLACK seconds after the window it first fired for (glyphLeft + the
-- window at that moment; the caller stamps it and passes s.lastHitExpired). A choice.
PushRules.FINISH_LAST_HIT_SLACK = 0.5
-- The expiry is not for a tower whose measured loss (s.real5s) takes its HP within FINISH_LAST_HIT_SECONDS (#12, live
-- game 213 t=1350-1351: all four Radiant dropped `finish-drop why=stronger` on Dire's mid T1 at 41 HP with
-- `real=360-486 hitting=2-3 ourHits1s=46-350`; the override from t=1348 had run out, and the tower stood at 41 HP for
-- 25s more). The hits are landing, so it falls in the window; the "dies" check still applies.
function PushRules.FinishRealKills(s)
	return s.real5s ~= nil and (s.towerHp or 0) > 0 and s.real5s / 5 * PushRules.FINISH_LAST_HIT_SECONDS >= s.towerHp
end
-- How many attacks one hero lands in [startAt, startAt + window]: it walks in for `travel` seconds (it may walk while
-- the Glyph is up), then each attack lands `windup` (+ `flight` for a projectile) after it starts, one every `spa`.
function PushRules.HitsInWindow(startAt, window, travel, windup, spa, flight)
	local endAt = (startAt or 0) + (window or 0)
	local firstLand = math.max(startAt or 0, travel or 0) + (windup or 0) + (flight or 0)
	if firstLand > endAt then
		return 0
	end
	return 1 + math.floor((endAt - firstLand) / math.max(0.1, spa or 1.7))
end
-- s: towerHp, ourHits (the damage our heroes' attacks land on the tower within the window), glyphLeft (seconds of
-- Glyph left, 0: none), health (this bot's HP), enemyDamage5s and towerDamage5s (on this bot, over 5s). Returns true
-- and "last-hit" when our hits kill the tower in the window and this bot outlives it (the enemies' and the tower's
-- damage over glyphLeft + the window stays under its HP); else false and why: no-data | expired | glyph-long | short
-- | dies. s.lastHitExpired: this hold's override ran past its first window (FINISH_LAST_HIT_SLACK).
function PushRules.FinishLastHit(s)
	if s.ourHits == nil or s.health == nil or (s.towerHp or 0) <= 0 then
		return false, "no-data"
	end
	if s.lastHitExpired and not PushRules.FinishRealKills(s) then
		return false, "expired"
	end
	local glyphLeft = s.glyphLeft or 0
	if glyphLeft > PushRules.FINISH_LAST_HIT_GLYPH_LEFT then
		return false, "glyph-long"
	end
	if s.ourHits < s.towerHp then
		return false, "short"
	end
	local horizon = glyphLeft + PushRules.FINISH_LAST_HIT_SECONDS
	if ((s.enemyDamage5s or 0) + (s.towerDamage5s or 0)) * horizon / 5 >= s.health then
		return false, "dies"
	end
	return true, "last-hit"
end
-- Returns keep, why and, when the last hit (PushRules.FinishLastHit) kept a hold that would have dropped, the reason
-- it overrode ("stronger", "behind" or "outdamaged"); then why is "last-hit". s.ourHits nil: never overridden.
function PushRules.FinishHold(s)
	if not s.towerAlive then
		return false, "fell"
	end
	-- Standing but out of sight (game 099 t=1600: it read as "fell" while the tower stood until 1618). s.towerSeen nil:
	-- not given, seen.
	if s.towerSeen == false then
		return false, "unseen"
	end
	if s.baseThreat then
		return false, "base"
	end
	-- A low tower in reach (PushRules.LowInReach, game 106 fix A.2) may be finished by one bot while no enemy hero is
	-- near it.
	if (s.allies or 0) < 2 and not (s.lowInReach and (s.enemiesNear or 0) == 0) then
		return false, "alone"
	end
	if (s.enemiesNear or 0) >= (s.allies or 0) then
		return false, "enemies"
	end
	-- A stronger team arriving (game 104 fix 7, 22:20-22:28: all five Dire held a finish on Radiant's top T1 while 3-4
	-- Radiant heroes arrived, `finish-hold ... allies=4` against enemies=3 at t=1341, and all five died; Dire was 15%
	-- behind in net worth). s.enemiesComing: enemy heroes within FINISH_COMING_RANGE of the tower; s.nwLead: our
	-- inventory net worth minus theirs (nil: not read). Two or more coming, at most one fewer than us, and we are behind
	-- in net worth: "stronger" (an even or ahead team keeps the count rule above).
	-- Game 105 fix A.2: `why=stronger` never printed (coming >= allies - 1 was never true while the five held a finish:
	-- t=1250-1253 Dire, allies=5, coming=2-3, nwLead=180-380, then TA, Zeus and Spirit Breaker died at 20:50-21:05).
	-- Now two or more coming with our lead under FINISH_STRONGER_LEAD is "stronger", whatever our count.
	local coming = s.enemiesComing or 0
	-- The last hit (PushRules.FinishLastHit, game 119 fix V) skips the stronger / behind / outdamaged drops below;
	-- `overrode` keeps the first one it skipped. The other drops still apply.
	local lastHit = PushRules.FinishLastHit(s)
	local overrode = nil
	if coming >= 2 and s.nwLead ~= nil and s.nwLead < PushRules.FINISH_STRONGER_LEAD then
		if not lastHit then
			return false, "stronger"
		end
		overrode = overrode or "stronger"
	end
	-- The behind-stop gate (we are behind with every enemy alive) is not lifted while we are behind in net worth and
	-- the enemy likely holds the Aegis or is FINISH_BEHIND_STRONG_LEAD ahead (game 107 fix A.1, 24:00-24:05:
	-- `finish-hold why=gate:behind-stop desire=0.00->0.90` at nwLead -4375 with Radiant's fresh Aegis; all five Dire
	-- died). s.behindStop: that gate returned no push this think; s.enemyAegis (PushRules.EnemyAegisLikely). Kept only
	-- for a tower under FINISH_REAL_HP or one the measured loss (s.real5s) kills within 5s; not on the estimate, which
	-- read 3850 against 1150 HP there.
	if s.behindStop and s.nwLead ~= nil and s.nwLead < 0 then
		if s.enemyAegis or s.nwLead <= -PushRules.FINISH_BEHIND_STRONG_LEAD then
			local towerHp = s.towerHp or 0
			local low = (s.towerHpRatio or 1) < PushRules.FINISH_REAL_HP
			if not low and not (s.real5s ~= nil and towerHp > 0 and s.real5s >= towerHp) then
				if not lastHit then
					return false, "behind"
				end
				overrode = overrode or "behind"
			end
		end
	end
	-- The bot the enemies (or the tower) hit (game 106 fix A.3, 22:58: the hold dropped why=outdamaged at held=0 and
	-- Earth Spirit died 2s later): s.focused (an enemy hero hit it lately, or the tower shoots it). Their damage over
	-- FINISH_FOCUS_SECONDS (s.enemyDamage5s and s.towerDamage5s scaled from 5s) kills it: "outdamaged", whatever our
	-- lead or count.
	if s.focused and s.enemyDamage5s ~= nil and s.health ~= nil then
		local burst = (s.enemyDamage5s + (s.towerDamage5s or 0)) * PushRules.FINISH_FOCUS_SECONDS / 5
		if burst >= s.health then
			if not lastHit then
				return false, "outdamaged"
			end
			overrode = overrode or "outdamaged"
		end
	end
	-- s.enemyDamage5s: the enemies' estimated damage on this bot in 5s; s.health: its HP. They kill it first: "outdamaged".
	-- Game 105 fix A.2: 35 of the 40 outdamaged drops were the team that was ahead and outnumbering (t=1930: Radiant 4v2
	-- at the last T4, nwLead 11185): the sum of every enemy's damage on this one bot. Now only when we are not ahead (lead
	-- at or under 0, unknown, or as many coming as we have at the tower), or when that damage split over our heroes at
	-- the tower still kills this bot.
	if s.enemyDamage5s ~= nil and s.health ~= nil and s.enemyDamage5s >= s.health then
		local notAhead = s.nwLead == nil or s.nwLead <= 0 or coming >= (s.allies or 0)
		if notAhead or s.enemyDamage5s / math.max(1, s.allies or 0) >= s.health then
			if not lastHit then
				return false, "outdamaged"
			end
			overrode = overrode or "outdamaged"
		end
	end
	if (s.hp or 1) < 0.3 then
		return false, "low-hp"
	end
	-- The tower shoots this bot and no allied creep is in its reach (#305, game 095: Weaver 92% -> 25% under Dire's
	-- bottom T1 with holders=0). Also while Glyphed: the multishot hits harder.
	if s.tanking and not PushRules.FinishKillsSoon(s) then
		-- No other hero of ours hits the tower (s.hitting counts this bot when it hits it, s.selfHitting): it tanks the
		-- tower alone (game 131 t=860-871, Huskar `onMe=1` with no creep), unless allies walk in
		-- (PushRules.FinishTankAlone, #87 item 149).
		local alone = PushRules.FinishTankAlone(s)
		if alone == "drop" then
			return false, "tank-alone"
		elseif alone == nil and not s.deflectYield then
			-- Not while the deflect walk-out yields to this hold (s.deflectYield: PushRules.FinishDeflectYield, #87
			-- game 244 fix): the tower's shots would only move to the next of ours that hits it.
			return false, "tanking"
		end
	end
	if s.glyphed then
		if overrode then
			return true, "last-hit", overrode
		end
		return true, "glyph"
	end
	if not overrode and PushRules.FinishNoRealHits(s) then
		return false, "no-real-hits"
	end
	if (s.damage5s or 0) < (s.towerHp or 0) then
		return false, "slow"
	end
	if (s.age or 0) > 15 then
		return false, "timeout"
	end
	if overrode then
		return true, "last-hit", overrode
	end
	return true, "ok"
end
-- The tank-alone drop waits while allies walk in (#87 item 149, maintainer 2026-12-24). Game 242 t=797-799: Shadow
-- Demon, Earthshaker and Death Prophet each came to Radiant's mid T1 (393 HP) first, took its shots with no creep and
-- dropped `finish-hold-skip why=tank-alone held=0-1 allies=3 hitting=0`, one after another, each blocked for 5s; the
-- tower stood until t=836. s.alliesWalkingIn: our heroes walking in on the tower (PushRules.FinishWalkInSecs);
-- s.walkInSecs: the FINISH_WALK_IN_ALLIES-th fastest one's seconds to its reach; s.tankKeptFor: seconds since this
-- hold was first kept this way (nil: not yet). Kept while FINISH_WALK_IN_ALLIES or more walk in, the tower has no Glyph
-- (multishot), the keep has run under FINISH_TANK_KEEP_SECONDS (the walk-in reach plus 1s for the first attack), and
-- the tower's damage on this bot (s.towerDamage5s) until they get there leaves it FINISH_TANK_KEEP_HP of its HP: the
-- low-hp drop's 0.3 plus the walk out of the tower's 700 range under its fire (a tier 1 tower deals about 110 a second
-- before armor, GameValues.Tower[1]: 88-92 damage, BaseAttackSpeed 110, AttackRate 0.9; a tier 2+ about 210).
-- Returns nil (another of our heroes hits the tower, or hitting is not read: not alone), "drop" or "kept". Choices.
PushRules.FINISH_WALK_IN_ALLIES = 2
PushRules.FINISH_TANK_KEEP_SECONDS = 4
PushRules.FINISH_TANK_KEEP_HP = 0.4
function PushRules.FinishTankAlone(s)
	if s.hitting == nil or s.hitting - (s.selfHitting and 1 or 0) >= 1 then
		return nil
	end
	if s.glyphed or (s.alliesWalkingIn or 0) < PushRules.FINISH_WALK_IN_ALLIES then
		return "drop"
	end
	if (s.tankKeptFor or 0) >= PushRules.FINISH_TANK_KEEP_SECONDS then
		return "drop"
	end
	local hp = s.hp or 0
	if hp <= 0 or s.health == nil then
		return "drop"
	end
	local after = s.health - (s.towerDamage5s or 0) / 5 * (s.walkInSecs or 0)
	if after < PushRules.FINISH_TANK_KEEP_HP * s.health / hp then
		return "drop"
	end
	return "kept"
end
-- One of our heroes walking in on the tower (PushRules.FinishTankAlone): alive, not retreating, outside its attack
-- reach of the tower (one already there and not hitting it is not on its way), moving toward it (FINISH_HEADING_SPEED
-- or more, within acos(FINISH_HEADING_COS) of the direction: BlinkRules.Heading's values), and at its reach within
-- FINISH_WALK_IN_SECONDS: the no-real-hits grace (2s) plus about one attack, about 900 past its reach at 300 move
-- speed. a: alive, retreating, gap (its distance to the tower minus its attack reach), speed (its move speed), vx, vy
-- (its velocity), tx, ty (the tower's position minus its own). Returns its seconds to its reach, or nil. Choices.
-- An ally already inside its reach whose first hit is pending walks in with 0s (#87 game 244 fix, t=1230: Earthshaker
-- dropped `finish-hold-skip why=tank-alone allies=3 hitting=0 walkIn=1` while Death Prophet, holding her own finish on
-- that tower, had just reached it, `reach=0.0 hitting=0`): a.inReachFor, the seconds since her own finish hold on this
-- tower first had her within her reach (nil: she holds none there), at most FINISH_PENDING_SECONDS (the no-real-hits
-- grace a hold gives its own first hits), and no other attack target (a.otherTarget). One there longer and not hitting
-- is not on its way.
PushRules.FINISH_WALK_IN_SECONDS = 3
PushRules.FINISH_HEADING_SPEED = 150
PushRules.FINISH_HEADING_COS = 0.8
PushRules.FINISH_PENDING_SECONDS = PushRules.FINISH_REAL_HITS_GRACE
function PushRules.FinishWalkInSecs(a)
	if not a.alive or a.retreating then
		return nil
	end
	if (a.gap or 0) <= 0 then
		if a.otherTarget or a.inReachFor == nil or a.inReachFor > PushRules.FINISH_PENDING_SECONDS then
			return nil
		end
		return 0
	end
	local vx, vy, tx, ty = a.vx or 0, a.vy or 0, a.tx or 0, a.ty or 0
	local moving = math.sqrt(vx * vx + vy * vy)
	local toTower = math.sqrt(tx * tx + ty * ty)
	if moving < PushRules.FINISH_HEADING_SPEED or toTower < 1 then
		return nil
	end
	if (vx * tx + vy * ty) / (moving * toTower) < PushRules.FINISH_HEADING_COS then
		return nil
	end
	local secs = a.gap / math.max(100, a.speed or moving)
	if secs > PushRules.FINISH_WALK_IN_SECONDS then
		return nil
	end
	return secs
end
-- secsList: PushRules.FinishWalkInSecs of each ally that walks in (sorted here). Returns how many, and the
-- FINISH_WALK_IN_ALLIES-th fastest one's seconds (nil when fewer).
function PushRules.FinishWalkInCount(secsList)
	table.sort(secsList)
	return #secsList, secsList[PushRules.FINISH_WALK_IN_ALLIES]
end
-- Why a kept hold passed a drop of the old rules (#87 item 149), for the caller's [SHy-PUSH] finish-hold-keep line:
-- "allies-coming" (PushRules.FinishTankAlone kept a lone tank), "tank-yield" (the tanking drop waited for the deflect
-- yield, PushRules.FinishDeflectYield) or "walk-in" (the no-real-hits grace waits for the attack reach,
-- PushRules.FinishGraceAge); nil. why: PushRules.FinishHold's second value of the kept hold.
function PushRules.FinishKeepWhy(s, why)
	if s.tanking and not PushRules.FinishKillsSoon(s) then
		local alone = PushRules.FinishTankAlone(s)
		if alone == "kept" then
			return "allies-coming"
		end
		if alone == nil and s.deflectYield then
			return "tank-yield"
		end
	end
	if why == "ok" and select(3, PushRules.FinishNoRealHits(s)) then
		return "walk-in"
	end
	return nil
end
-- The tower-deflect walk-out yields to a finish hold (#87 game 244 fix; maintainer 2026-12-24, "for open decisions,
-- let's use your and fable defaults": the walk-out yields to a finish hold on an enemy tower under 25% HP when 2+
-- allies are within about 1200). Game 242 t=791-800, Radiant's mid T1 at 393 HP (22%) and no creep: Death Prophet,
-- Keeper, Earthshaker, Shadow Demon and Death Prophet again took its shots one at a time, each walked out to 1118
-- (`tower-deflect-walk ... exit=1118 from=no-creep`) and lost its hold; the tower stood until t=836. Game 244 t=1228:
-- Earthshaker's walk-out, ended by the quick finish (`finish-over=deflect-walk`), started again a second later.
-- While this bot holds a finish on the tower (s.holding), the tower has no Glyph and is under FINISH_REAL_HP of its HP
-- (the low-in-reach arm's 25%), FINISH_YIELD_ALLIES or more of our other heroes are at it (s.allies: Push.TowerHitters
-- within 1200, this bot left out), and the tower's damage on this bot until it falls leaves it FINISH_TANK_KEEP_HP of
-- its HP (as the tank-alone keep reads it; the time: the tower's HP over our 5s estimate, capped by the measured loss
-- once that is above 0, which it is not before our first hits): the no-creep walk-out does not start (a running one
-- ends), and the hold's tanking drop waits (PushRules.FinishHold). The hold's other drops (low-hp, outdamaged,
-- stronger, tank-alone) still end it, and the walk-out with it. s: holding, glyphed, towerHp, towerHpRatio, allies,
-- health, hp, towerDamage5s, damage5s, real5s. Returns yield, why: "finish", or no-hold | glyph | hp | allies |
-- no-health | dies. Choices.
PushRules.FINISH_YIELD_ALLIES = 2
function PushRules.FinishDeflectYield(s)
	if not s.holding then
		return false, "no-hold"
	end
	if s.glyphed then
		return false, "glyph"
	end
	if (s.towerHpRatio or 1) >= PushRules.FINISH_REAL_HP or (s.towerHp or 0) <= 0 then
		return false, "hp"
	end
	if (s.allies or 0) < PushRules.FINISH_YIELD_ALLIES then
		return false, "allies"
	end
	local hp = s.hp or 0
	if hp <= 0 or s.health == nil then
		return false, "no-health"
	end
	local rate = s.damage5s or 0
	if s.real5s ~= nil and s.real5s > 0 then
		rate = math.min(rate, s.real5s)
	end
	local secs = s.towerHp / math.max(1, rate / 5)
	local after = s.health - (s.towerDamage5s or 0) / 5 * secs
	if after < PushRules.FINISH_TANK_KEEP_HP * s.health / hp then
		return false, "dies"
	end
	return true, "finish"
end

-- Seconds a bot may not start a new finish on the same tower after its hold dropped with this why (#12, game 101
-- t=953-955: Earth Spirit dropped for enemies at hp 0.31, FinishTower armed a new hold 2s later and it dropped again at
-- hp 0.13). Only the drops where staying is the danger: enemies and low-hp. 0: no block.
PushRules.FINISH_BLOCK_SECONDS = 5
function PushRules.FinishBlockSeconds(why)
	if why == "enemies" or why == "low-hp" or why == "stronger" or why == "outdamaged" or why == "behind" then
		return PushRules.FINISH_BLOCK_SECONDS
	end
	-- No re-arm loop on a tower nobody really hits or this bot tanks alone (game 131 t=868: re-armed at real=0).
	if why == "no-real-hits" or why == "tank-alone" then
		return PushRules.FINISH_BLOCK_SECONDS
	end
	return 0
end

-- Glyph of Fortification, 7.42 (abilities_english.txt in pak01_dir.vpk, DOTA_Tooltip_ability_fountain_glyph*):
-- structures invulnerable for 7s, lane creeps for 3s, towers get multishot with 5 additional targets "excludes tier 1
-- towers", 2 charges. Nothing in the game files changes the tower's damage per target (the 7.37 "+100% damage" note
-- is Elder Titan's innate Tip the Scales, not the Glyph).
PushRules.GLYPH_STRUCTURE_SECONDS = 7
PushRules.GLYPH_MULTISHOT_TARGETS = 6

-- Tier of a tower from its unit name (npc_dota_badguys_tower2_mid -> 2); nil for anything else.
function PushRules.TowerTier(name)
	return tonumber(string.match(name or "", "tower(%d)"))
end

-- Seconds of Glyph left on a building: the modifier's remaining time when the API gives one (`read`), else 7s from
-- when the bot first saw it (`elapsed`). Returns seconds, source ("modifier" or "timer").
function PushRules.GlyphLeft(read, elapsed)
	if type(read) == "number" and read >= 0 then
		return read, "modifier"
	end
	return math.max(0, PushRules.GLYPH_STRUCTURE_SECONDS - (elapsed or 0)), "timer"
end

-- What a pusher does while the enemy tower in front has the Glyph (#12). The tower can't be hit for 7s, its creeps for
-- 3s; the group waits it out at the tower and hits what it can:
--   "back"  - leave as before (the lane-front step back): HP under 30%, or more enemy heroes than ours near the tower.
--   "edge"  - wait just outside the tower's range, hitting creeps and heroes outside it, at every tier: a tier 2+ tower
--             ("multishot": it hits 5 more targets, so our creeps don't keep it off us), a tier 1 tower ("tier1", or
--             "no-creeps" with none of ours in its range).
-- Game 074 (maintainer: "if we have nearby ally creep, no need to back off except when outnumbered") had a "stay" mode
-- at a tier 1 with our creeps under it. Game 078 replaced it (maintainer, 2026-11-24: "i'd like to revert how bot react
-- to t1 glyph ... standing still under t1 ... i like how they dont attack creep under shield"; "agree to walk back and
-- wait at the edge. but standing still is bad. enemy could easily land disables or setup team fight to standstill
-- heroes"): game 078 t=508 Puck stood under Dire's mid T1 at 49% HP in mode=stay.
-- The tier 1 "stay" came back in another form (maintainer, live game 2026-12-19: "when enemy activated glyph, no need
-- to leave t1 attack tower area if there are many ally creeps to tank tower attack ... but still consider the 3s enemy
-- creep immunity"; "standing still is bad, but attacking glyphed creeps/t1 is okay i think, let's try"; "3 creeps is
-- still to few, lets compare creep count with enemies'. if our wave is bigger we can stay. just make sure we don't
-- ignore or run from enemy heroes if we outnumber them"):
--   "stay"  - a tier 1 only (no multishot, so the tower shoots one target: our creeps), when our wave at the tower is
--             bigger than theirs (PushRules.GlyphWaveBigger), HP 50%+, no more enemy heroes than ours, and the tower
--             has not stayed on this bot (PushRules.GlyphStayBlock). The bot never stands still there: it attacks
--             (PushRules.GlyphStayStep). Glyphed units are targetable but take no damage (game files:
--             DOTA_Tooltip_modifier_fountain_glyph_Description "Impervious to damage"), so an attack on them is a
--             swing that lands for real once the creeps' 3s end. Once a wait leaves "stay" it does not come back
--             (s.stayOff), so the bots do not walk in and out under the tower.
-- s: tier, hp, allies, enemies (heroes within 1200 of the tower), creeps (ours in its range), and for "stay": waveBigger
-- (bool), towerOnMe (the tower has been on this bot for GLYPH_STAY_TOWER_SECONDS), heroNear (an enemy hero within
-- GLYPH_FIGHT_REACH of the bot), hpLost (share of max HP lost since the stay started), stayOff. Returns mode, why.
function PushRules.GlyphWait(s)
	if (s.hp or 1) < 0.3 then
		return "back", "low-hp"
	end
	if (s.enemies or 0) > (s.allies or 0) then
		return "back", "outnumbered"
	end
	if (s.tier or 1) >= 2 then
		return "edge", "multishot"
	end
	if (s.creeps or 0) < 1 then
		return "edge", "no-creeps"
	end
	if PushRules.GlyphStayBlock(s) == nil then
		return "stay", "bigger-wave"
	end
	return "edge", "tier1"
end

-- Why a tier 1 Glyph wait may not "stay" (nil: it may). Checked in this order: "tier" (tier 2+), "off" (this wait
-- left the stay already), "wave" (our wave is not bigger, or unknown), "low-hp" (under GLYPH_STAY_HP), "hp-lost"
-- (GLYPH_STAY_HP_LOST or more of max HP lost since the stay started), "hurt" (s.hurt, PushRules.GlyphStayHurt: the
-- HP lost to anything but the tower in the last 2s), "outnumbered" (more enemy heroes than ours),
-- "tower-on-me" (the tower stayed on this bot: the deflect had its chance), "deflect-walk" (the walk-out after a
-- deflect is running), "hero-near" (an enemy hero within
-- GLYPH_FIGHT_REACH while we do not outnumber them). Choices from the plan, not game data.
PushRules.GLYPH_STAY_HP = 0.5
PushRules.GLYPH_STAY_HP_LOST = 0.25
PushRules.GLYPH_STAY_TOWER_SECONDS = 1
-- The HP a staying bot lost to anything but the tower over the last GLYPH_STAY_HURT_SECONDS (#87 game 244 fix; Keeper
-- at Radiant's top T1, t=868-874: `glyph-stay-step act=hold why=no-hero` 23 times at dist 749 of reach 868 while
-- Sniper's Shrapnel from the fog and Techies' blast took her from 1.00 to 0.66, `glyph-stay-end hpLost=0.34`; she died
-- at t=879). samples: { t =, hp = (share of max HP), towerOn = (the tower shot this bot) }, oldest first, pruned here
-- to the window (the last one at or before its start stays as the baseline). A drop between two samples counts unless
-- the tower was on the bot at either of them. Returns the share of max HP lost. Choices, not game data.
PushRules.GLYPH_STAY_HURT = 0.15
PushRules.GLYPH_STAY_HURT_SECONDS = 2
function PushRules.GlyphStayHurt(samples, now)
	while #samples > 1 and samples[2].t <= now - PushRules.GLYPH_STAY_HURT_SECONDS do
		table.remove(samples, 1)
	end
	local lost = 0
	for i = 2, #samples do
		local before, after = samples[i - 1], samples[i]
		if not before.towerOn and not after.towerOn and before.hp > after.hp then
			lost = lost + before.hp - after.hp
		end
	end
	return lost
end
function PushRules.GlyphStayBlock(s)
	if (s.tier or 1) >= 2 then
		return "tier"
	end
	if s.stayOff then
		return "off"
	end
	if s.waveBigger ~= true then
		return "wave"
	end
	if (s.hp or 1) < PushRules.GLYPH_STAY_HP then
		return "low-hp"
	end
	if (s.hpLost or 0) >= PushRules.GLYPH_STAY_HP_LOST then
		return "hp-lost"
	end
	-- GLYPH_STAY_HURT of max HP lost in the last GLYPH_STAY_HURT_SECONDS to anything but the tower
	-- (PushRules.GlyphStayHurt): heroes this bot may not see hit it (#87 game 244 fix).
	if (s.hurt or 0) >= PushRules.GLYPH_STAY_HURT then
		return "hurt"
	end
	if (s.enemies or 0) > (s.allies or 0) then
		return "outnumbered"
	end
	if s.towerOnMe then
		return "tower-on-me"
	end
	-- The deflect's walk-out started (ability_item_usage_generic.lua Usage.WalkAfterDeflect: our creeps in the reach
	-- are down to 1, an enemy hero came, or 6s): it moves the bot from the item think, after this mode's order.
	if s.deflectWalk then
		return "deflect-walk"
	end
	if s.heroNear and (s.allies or 0) <= (s.enemies or 0) then
		return "hero-near"
	end
	return nil
end

-- Is our wave at the tower bigger than theirs? ours, theirs: { hp = summed health, n = count } of the lane creeps
-- within GLYPH_STAY_WAVE_RADIUS of the tower (a siege creep counts by its HP). Bigger HP wins; equal HP: more creeps.
-- No creep of ours: false.
PushRules.GLYPH_STAY_WAVE_RADIUS = 900
function PushRules.GlyphWaveBigger(ours, theirs)
	local ourHp, ourCount = (ours or {}).hp or 0, (ours or {}).n or 0
	local theirHp, theirCount = (theirs or {}).hp or 0, (theirs or {}).n or 0
	if ourCount < 1 or ourHp <= 0 then
		return false
	end
	if ourHp ~= theirHp then
		return ourHp > theirHp
	end
	return ourCount > theirCount
end

-- An enemy hero while staying at a glyphed tier 1 (maintainer: "don't ignore or run from enemy heroes if we outnumber
-- them"). Heroes are not covered by the Glyph. Replaces GlyphFight's allies >= enemies + 2 for this mode: when we
-- outnumber them (allies > enemies), the hero is fought unless the tower and their heroes kill this bot first.
-- s: hp, allies, enemies, targetDist (nil: no hero), underTower (the bot or the hero inside the tower's reach: the
-- tower turns on a hero who hits a hero under it), killSeconds (our heroes' time to kill it), dieSeconds (this bot's
-- time to die to the tower and their heroes). Unknown times: fight only with two heroes more (the old rule).
-- Returns fight (bool), why.
function PushRules.GlyphStayFight(s)
	if s.targetDist == nil then
		return false, "no-hero"
	end
	if (s.hp or 1) < PushRules.GLYPH_STAY_HP then
		return false, "low-hp"
	end
	if (s.allies or 0) <= (s.enemies or 0) then
		return false, "not-outnumbering"
	end
	if s.targetDist > PushRules.GLYPH_FIGHT_REACH then
		return false, "far"
	end
	if not s.underTower then
		return true, "outnumber"
	end
	if type(s.killSeconds) == "number" and type(s.dieSeconds) == "number" then
		if s.killSeconds < s.dieSeconds then
			return true, "kills-first"
		end
		return false, "dies-first"
	end
	if (s.allies or 0) >= (s.enemies or 0) + 2 then
		return true, "outnumber-unknown"
	end
	return false, "unknown"
end

-- What a staying bot does this think (never stands still). s: fight (an enemy hero to fight, GlyphStayFight),
-- creep (an enemy lane creep to attack: during the creeps' 3s too, they are targetable, the first hit that does damage
-- lands as it ends), secs (seconds since the Glyph went up: GLYPH_STRUCTURE_SECONDS - its time left), tower (the
-- tower can be attacked). Returns "hero", "creeps", "tower" (from GLYPH_STRUCTURE_SECONDS) or "hold" (a short
-- re-position behind our creeps, PushRules.GlyphStayHoldPoint).
function PushRules.GlyphStayStep(s)
	if s.fight then
		return "hero"
	end
	if s.creep then
		return "creeps"
	end
	if s.tower and (s.secs or 0) >= PushRules.GLYPH_STRUCTURE_SECONDS then
		return "tower"
	end
	return "hold"
end

-- A hold spot behind our creep line: from the centre of our creeps (cx, cy) `back` further along (bx, by) (the unit
-- vector tower -> our side), and `lat` to the side (signed). Never closer to the tower (tx, ty) than that centre:
-- if it would be, it is moved out along the tower -> spot line to the centre's distance + back. minDist (optional):
-- never closer than that either (Push.GlyphStayThink: the tower's reach + GLYPH_STAY_HOLD_MARGIN, so a stay with
-- nothing to hit stands at the reach edge, not inside it; #87 game 244 fix: Keeper's hold spot behind our creeps
-- under Radiant's top T1 was 749 from it, reach 868). Returns x, y.
PushRules.GLYPH_STAY_HOLD_MARGIN = 100
function PushRules.GlyphStayHoldPoint(tx, ty, cx, cy, bx, by, back, lat, minDist)
	local x = cx + bx * back - by * lat
	local y = cy + by * back + bx * lat
	local centre = math.sqrt((cx - tx) ^ 2 + (cy - ty) ^ 2)
	local dx, dy = x - tx, y - ty
	local dist = math.sqrt(dx * dx + dy * dy)
	local want = math.max(centre + back, minDist or 0)
	if dist < want then
		if dist < 1 then
			dx, dy, dist = bx, by, 1
		end
		x, y = tx + dx / dist * want, ty + dy / dist * want
	end
	return x, y
end

-- A hero under a glyphed tier 1 (#322, game 097 11:32, maintainer: "radiant team should have ganked lanaya instead
-- of back when glyphed. t1 only get invulnerability without projectile buff"). The Glyph makes buildings and creeps
-- immune, and only tier 2-4 towers get the multishot (+5 targets); a glyphed T1 attacks one target as usual. So
-- under a T1 the wait is for the tower and creeps only: an enemy hero in reach is taken when we clearly outnumber
-- the heroes there (allies >= enemies + 2), our HP is fine and the hero is close. s: { tier, hp, allies, enemies,
-- targetDist (nil: no hero) }. Returns fight (bool), why.
PushRules.GLYPH_FIGHT_REACH = 900
function PushRules.GlyphFight(s)
	if (s.tier or 1) ~= 1 then
		return false, "multishot"
	end
	if s.targetDist == nil then
		return false, "no-hero"
	end
	if (s.hp or 1) < 0.5 then
		return false, "low-hp"
	end
	if (s.allies or 0) < (s.enemies or 0) + 2 then
		return false, "not-outnumbering"
	end
	if s.targetDist > PushRules.GLYPH_FIGHT_REACH then
		return false, "far"
	end
	return true, "outnumber"
end

-- The edge wait's arc (#12, game 078): the waiting bots stay within this many radians either side of the line from
-- the tower back along the lane toward our side (no walk around the tower to its far side), and about this far from each other, so one
-- AoE disable can't catch the group.
PushRules.GLYPH_EDGE_ARC = 0.8
PushRules.GLYPH_SPREAD = 300

-- A point `radius` from the tower (tx, ty) in the direction of (px, py), kept within `maxAngle` radians of (bx, by),
-- the unit vector from the tower toward our side (back along the lane). Returns x, y.
function PushRules.GlyphEdgePoint(tx, ty, px, py, bx, by, radius, maxAngle)
	local dx, dy = px - tx, py - ty
	local length = math.sqrt(dx * dx + dy * dy)
	if length < 1 then
		dx, dy = bx, by
	else
		dx, dy = dx / length, dy / length
	end
	local cosMax = math.cos(maxAngle)
	if dx * bx + dy * by < cosMax then
		-- Past the arc's end: the end on the side the point is on (rotate b by +-maxAngle).
		local side = (bx * dy - by * dx) >= 0 and 1 or -1
		local sinMax = math.sin(maxAngle) * side
		dx, dy = bx * cosMax - by * sinMax, bx * sinMax + by * cosMax
	end
	return tx + dx * radius, ty + dy * radius
end

-- Distance from (x, y) to the nearest of `points` ({ x =, y = } each), or nil with none.
function PushRules.NearestDistance(x, y, points)
	local best = nil
	for _, point in ipairs(points or {}) do
		local distance = math.sqrt((point.x - x) ^ 2 + (point.y - y) ^ 2)
		if best == nil or distance < best then
			best = distance
		end
	end
	return best
end

-- The next side-step of a bot waiting at a glyphed tower's edge with nothing to hit (#12, game 078: no standing
-- still). s: tx, ty (tower), x, y (bot), bx, by (unit vector tower -> our side), radius (the edge), step (distance
-- of one step), side (1 or -1: the way it goes this time; the caller flips it after every step), maxAngle (the arc),
-- allies ({ x =, y = } of the other waiting allies or where they are walking to), minGap (spread), passable (optional
-- function(x, y) -> bool). Candidates: `side` then the other way, one step then two, each put on the edge arc; a
-- candidate that lands within a third of a step of the bot (the arc's end) is no move, and one that is not passable
-- (trees, cliffs) would leave the bot standing: both are skipped. The first one minGap+ from every ally wins, else the one farthest
-- from its nearest ally. Returns x, y, the side taken, the nearest ally's distance there (nil: no ally).
function PushRules.GlyphSideStep(s)
	local tx, ty, x, y = s.tx, s.ty, s.x, s.y
	local ux, uy = x - tx, y - ty
	local length = math.sqrt(ux * ux + uy * uy)
	if length < 1 then
		ux, uy = s.bx, s.by
	else
		ux, uy = ux / length, uy / length
	end
	-- The tangent at the bot (90 degrees from the tower -> bot direction).
	local px, py = -uy, ux
	local side = (s.side or 1) >= 0 and 1 or -1
	local step = s.step or 250
	local minGap = s.minGap or PushRules.GLYPH_SPREAD
	local best, bestGap = nil, -1
	for _, try in ipairs({ { side, 1 }, { -side, 1 }, { side, 2 }, { -side, 2 } }) do
		local cx, cy = PushRules.GlyphEdgePoint(
			tx,
			ty,
			x + px * step * try[1] * try[2],
			y + py * step * try[1] * try[2],
			s.bx,
			s.by,
			s.radius,
			s.maxAngle or PushRules.GLYPH_EDGE_ARC
		)
		if math.sqrt((cx - x) ^ 2 + (cy - y) ^ 2) >= step / 3 and (s.passable == nil or s.passable(cx, cy)) then
			local gap = PushRules.NearestDistance(cx, cy, s.allies)
			if gap == nil or gap >= minGap then
				return cx, cy, try[1], gap
			end
			if gap > bestGap then
				best, bestGap = { cx, cy, try[1] }, gap
			end
		end
	end
	if best == nil then
		-- Every candidate was skipped (blocked all around): go back onto the edge.
		local cx, cy =
			PushRules.GlyphEdgePoint(tx, ty, x, y, s.bx, s.by, s.radius, s.maxAngle or PushRules.GLYPH_EDGE_ARC)
		return cx, cy, -side, PushRules.NearestDistance(cx, cy, s.allies)
	end
	return best[1], best[2], best[3], bestGap
end

-- The walk out of a glyphed tower's reach (#12, games 089 t=880-887 at the top T2 and 091 t=1657-1664 at the bottom
-- T2; maintainer, game 091: "dire team still move aside perpendicular to radiant bottom lane, hit obstacle and stand
-- still being hit by radiant t2 when glyphed"). One move order to the edge on the bot's own bearing (up to 0.8 rad
-- off the lane) sent Wraith King, Zeus and Winter Wyvern into the trees beside the lane: they got 455-566 from the
-- tower against a reach of about 850 (`glyph-end ... moves=1`) and Winter Wyvern went from 84% to 25% HP.
-- Now the bot walks to the first of these candidates, and takes the next one when it has not gained
-- GLYPH_REPATH_GAIN from the tower in GLYPH_REPATH_SECONDS (PushRules.GlyphExitStalled).
PushRules.GLYPH_EXIT_ARC = 0.35 -- the bot's own bearing, kept this close to the lane (spreads bots a little)
PushRules.GLYPH_REPATH_SECONDS = 1
PushRules.GLYPH_REPATH_GAIN = 50

-- Exit candidates, best first. s: tx, ty (tower), x, y (bot), bx, by (unit vector tower -> our side along the lane),
-- radius (the edge: reach + 100), lane ({ x =, y = }: a point on the lane path toward our side at least radius from the
-- tower, or nil), towerHit (the tower hit the bot: straight back along the lane first), passable (optional
-- function(x, y) -> bool). Kinds: "own" (the bot's bearing within GLYPH_EXIT_ARC), "back" (straight back along the
-- lane), "lane" (the lane point), "side" (the arc's two ends, the bot's side first). Not tower hit: own, back, lane,
-- sides; tower hit: back, lane, own, sides. Ground that can't be walked is left out, except the lane point (the lane
-- is walkable); "own" is left out when it is within 100 of "back". Never empty (falls back to "back").
-- Returns a list of { x =, y =, kind = }.
function PushRules.GlyphExitPoints(s)
	local tx, ty, bx, by, radius = s.tx, s.ty, s.bx, s.by, s.radius
	local ox, oy = PushRules.GlyphEdgePoint(tx, ty, s.x, s.y, bx, by, radius, PushRules.GLYPH_EXIT_ARC)
	local backX, backY = tx + bx * radius, ty + by * radius
	local own = { x = ox, y = oy, kind = "own" }
	local back = { x = backX, y = backY, kind = "back" }
	-- The arc's ends: rotate b by +-GLYPH_EDGE_ARC, the end on the bot's side of the lane line first.
	local ux, uy = s.x - tx, s.y - ty
	local botSide = (bx * uy - by * ux) >= 0 and 1 or -1
	local sides = {}
	for _, sign in ipairs({ botSide, -botSide }) do
		local cosA, sinA = math.cos(PushRules.GLYPH_EDGE_ARC), math.sin(PushRules.GLYPH_EDGE_ARC) * sign
		sides[#sides + 1] =
			{ x = tx + (bx * cosA - by * sinA) * radius, y = ty + (bx * sinA + by * cosA) * radius, kind = "side" }
	end
	local order
	if s.towerHit then
		order = { back, s.lane, own, sides[1], sides[2] }
	else
		order = { own, back, s.lane, sides[1], sides[2] }
	end
	local points = {}
	for i = 1, 5 do
		local point = order[i]
		if point ~= nil then
			if point == s.lane then
				points[#points + 1] = { x = point.x, y = point.y, kind = "lane" }
			elseif
				not (point == own and math.sqrt((ox - backX) ^ 2 + (oy - backY) ^ 2) < 100)
				and (s.passable == nil or s.passable(point.x, point.y))
			then
				points[#points + 1] = point
			end
		end
	end
	if #points == 0 then
		points[1] = back
	end
	return points
end

-- Has the walk out stalled? p: the bot's progress on the current candidate ({} at the start; this keeps best =
-- the farthest distance from the tower so far, bestAt = when it last grew by GLYPH_REPATH_GAIN). distance: now, from
-- the tower. True when the bot has not gained GLYPH_REPATH_GAIN for GLYPH_REPATH_SECONDS (standing against trees);
-- the clock then starts again for the next candidate.
-- A slow walk is not a stall (#12, game 099 23:12: Earth Spirit, slowed to 100 move speed, "stalled" at 835 of a 868
-- reach and the next exit points sent him back to 458 and 279; he died at 1396). speedRatio (optional): current move
-- speed over base, at most 1; the window grows to GLYPH_REPATH_SECONDS / speedRatio (3x at most). 0 (rooted, stunned)
-- restarts the clock, and so does a gap of more than GLYPH_REPATH_MAX_GAP between two calls (the push Think did not run:
-- a disable).
PushRules.GLYPH_REPATH_MAX_GAP = 0.9
PushRules.GLYPH_REPATH_MIN_RATIO = 1 / 3
function PushRules.GlyphExitStalled(p, distance, now, speedRatio)
	local lastAt = p.lastAt
	p.lastAt = now
	if p.best == nil or distance >= p.best + PushRules.GLYPH_REPATH_GAIN then
		p.best, p.bestAt = math.max(distance, p.best or 0), now
		return false
	end
	local ratio = math.min(speedRatio or 1, 1)
	if ratio <= 0 or (lastAt ~= nil and now - lastAt > PushRules.GLYPH_REPATH_MAX_GAP) then
		p.bestAt = now
		return false
	end
	if now - p.bestAt >= PushRules.GLYPH_REPATH_SECONDS / math.max(ratio, PushRules.GLYPH_REPATH_MIN_RATIO) then
		p.best, p.bestAt = distance, now
		return true
	end
	return false
end

-- Does the walk from the bot (x, y) to the point (px, py) keep it at least as far from the tower (tx, ty) as it is
-- now (distance)? The exit points all lie on the edge, but the straight walk to one can pass the tower (game 099
-- 23:12: the lane and own points took Earth Spirit from 835 back to 458 and 279). GLYPH_EXIT_AWAY_SLACK of rounding.
PushRules.GLYPH_EXIT_AWAY_SLACK = 25
function PushRules.GlyphExitAway(tx, ty, x, y, px, py, distance)
	return PushRules.PointToSegment(tx, ty, x, y, px, py) >= distance - PushRules.GLYPH_EXIT_AWAY_SLACK
end

-- The exit point to take after a stall: the next one in the list (after index, wrapping) whose walk keeps the bot
-- as far from the tower (GlyphExitAway). s: tx, ty (tower), x, y (bot), distance (bot to tower). nil when none does:
-- the caller then steps straight away (GlyphAwayPoint).
function PushRules.GlyphExitNext(points, index, s)
	local count = #points
	for step = 1, count - 1 do
		local i = (index + step - 1) % count + 1
		local point = points[i]
		if PushRules.GlyphExitAway(s.tx, s.ty, s.x, s.y, point.x, point.y, s.distance) then
			return i
		end
	end
	return nil
end

-- The point `radius` from the tower straight through the bot (tower -> bot direction); along (bx, by) when the bot
-- stands on the tower's centre.
function PushRules.GlyphAwayPoint(tx, ty, x, y, bx, by, radius)
	local dx, dy = x - tx, y - ty
	local length = math.sqrt(dx * dx + dy * dy)
	if length < 1 then
		dx, dy, length = bx, by, 1
	end
	return tx + dx / length * radius, ty + dy / length * radius
end

-- The lane cost factor for the lane's next target (Push.WhichLaneToPush): a barracks
-- (npc_dota_<team>_<melee|range>_rax_<lane>, the names game 100 printed) is the push's real prize, so its lane costs
-- BARRACKS_LANE_FACTOR (#324 game 100: after the Dire mid T3 fell at 28:22, the windows at t=1762-2093 all chose the
-- T3 top; the mid barracks stood until 45:16). Anything else: 1.
PushRules.BARRACKS_LANE_FACTOR = 0.5
function PushRules.LaneTargetFactor(unitName)
	if type(unitName) == "string" and string.find(unitName, "_rax_", 1, true) then
		return PushRules.BARRACKS_LANE_FACTOR
	end
	return 1
end

-- A Glyph exit that stalled inside the tower's reach (distance < reach) while the tower hits the bot goes straight away
-- from the tower, not to the next exit point (#12 game 100 t=1389: Keeper of the Light stalled at 726 of 868 toward
-- the lane, then a tower-hit repath at 728 sent him back to the lane-back point; HP 0.48 to 0.27).
function PushRules.GlyphStallAway(distance, reach, hit)
	return hit == true and (distance or math.huge) < (reach or 0)
end

-- How much a tower counts in a fight estimate (Fu.WeAreStronger) while it has the Glyph: per target its damage is
-- unchanged, so a tier 1 tower (no multishot) counts as usual (1). A tier 2+ tower hits up to 6 targets at once, so
-- against a group it deals its damage to each hero of the group in its range (`heroesInRange`, at least 1, at most 6).
-- Was a flat 2 for every glyphed tower.
function PushRules.GlyphTowerFactor(towerName, glyphed, heroesInRange)
	if not glyphed then
		return 1
	end
	local tier = PushRules.TowerTier(towerName)
	if tier == nil or tier < 2 then
		return 1
	end
	return math.min(math.max(heroesInRange or 1, 1), PushRules.GLYPH_MULTISHOT_TARGETS)
end

-- When a lane-done episode ends (push.lua LaneDoneTick): the target fell, the bot died or stopped thinking for 3s+,
-- it was out of push mode for 2s+, or 20s passed. Returns the reason or nil.
function PushRules.LaneDoneEpisodeEnd(s)
	if not s.targetAlive then
		return "fell"
	end
	if not s.botAlive or (s.gap or 0) > 3 then
		return "died"
	end
	if (s.outOfPush or 0) > 2 then
		return "left-push"
	end
	if (s.age or 0) >= 20 then
		return "cap"
	end
	return nil
end

-- Distance from point (px, py) to the segment (ax, ay)-(bx, by).
function PushRules.PointToSegment(px, py, ax, ay, bx, by)
	local dx, dy = bx - ax, by - ay
	local lengthSq = dx * dx + dy * dy
	local t = 0
	if lengthSq > 0 then
		t = math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy) / lengthSq))
	end
	local cx, cy = ax + t * dx, ay + t * dy
	return math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy))
end

-- The push step hold (#12, game 101 t=1109-1120, 1503-1514: PushThink's steps alternated at the Dire T4 with no
-- enemy hero near; push.lua Push.StepHoldThink). The step PushThink last ordered is kept STEP_HOLD_SECONDS unless:
-- an enemy hero is near (heroNear), a hero or tower hit the bot (hit), its HP dropped STEP_HOLD_HP_DROP or more since
-- (hpDrop), the push target fell (targetGone), the step's unit is gone (unitOk false), a move arrived (reached), or
-- creeps hit a bot whose step is not an attack (creepHit, order). Returns keep, why
-- (hold / done / hero / hit / hp / target / unit / reached / creeps).
PushRules.STEP_HOLD_SECONDS = 2
PushRules.STEP_HOLD_HP_DROP = 0.1
function PushRules.StepHold(s)
	if (s.age or math.huge) >= PushRules.STEP_HOLD_SECONDS then
		return false, "done"
	end
	if s.heroNear then
		return false, "hero"
	end
	if s.hit then
		return false, "hit"
	end
	if (s.hpDrop or 0) >= PushRules.STEP_HOLD_HP_DROP then
		return false, "hp"
	end
	if s.targetGone then
		return false, "target"
	end
	if s.unitOk == false then
		return false, "unit"
	end
	if s.reached then
		return false, "reached"
	end
	if s.creepHit and s.order ~= "attack" then
		return false, "creeps"
	end
	return true, "hold"
end

-- What a pushing bot does while it waits (#12, game 099 21:18-21:55: Templar Assassin, Keeper of the Light and Zeus
-- held the bottom push at 4800-5060,-4200 inside a Radiant wave; the push stepped them 700 back each time the creeps
-- hit them and walked them in again, `[SHy-STUCK] ... moved=220/173/128` and HP 0.90 -> 0.54 with no enemy hero, then
-- they took the tower fight low. Maintainer, 2026-12-01: "when waiting they can attack the creeps or clear nearby camp
-- instead idling back and forth"). s:
--   heroesNear   enemy heroes within 1000 (the push's own hero rules answer then)
--   creepsOnMe   enemy lane creeps hitting the bot (or one, for a creep hit in the last second: GatherRecentHit)
--   underTower   a standing enemy tower's reach covers the bot
--   hp, toDie    the bot's HP ratio, seconds the creeps on it need to kill it
--   gathering    waiting for the group at a gather spot (the hg-gather below their high ground)
--   camp         a camp near the gather spot it may farm (ours, or covered by our wave)
-- Returns act, why: "creeps" (hit that wave: the push needs it gone anyway), "camp" (farm it until the group is ready),
-- "wait" (out of the creeps' range: under a tower or too hurt to trade), or nil (the push's usual step).
--   waitAge      seconds since the bot's current wait began (nil: it is not waiting). A wait holds at least
--                GATHER_WAIT_HOLD seconds, and while it runs the creeps are hit again only above
--                GATHER_CREEP_RESUME_SECONDS (#12 game 100 t=2804-2816: Spirit Breaker switched creeps / wait 8 times on
--                toDie 5.3-17 around the 6s line, then `[SHy-STUCK] ... push_tower_mid moved=165`; 13 such STUCK lines).
PushRules.GATHER_CREEP_MIN_HP = 0.35
PushRules.GATHER_CREEP_MIN_SECONDS = 6
PushRules.GATHER_CREEP_RESUME_SECONDS = 9
PushRules.GATHER_WAIT_HOLD = 2
--   latched      (game 107 fix A.4) the creep this bot hit last is still a target: alive, seen, within GATHER_LATCH_RANGE,
--                outside every enemy tower's reach, for GATHER_LATCH_MAX seconds at most (Push.GatherAct). With no creep
--                on the bot and no hold running it is hit on ("creeps", "latch") instead of the push's step walking off
--                and back when its creep turns to our wave (game 107: 4 of the 6 pacing [SHy-STUCK] push lines came
--                after `act=creeps why=hit`). Not under GATHER_CREEP_MIN_HP. Choices, not game data.
PushRules.GATHER_LATCH_MAX = 6
PushRules.GATHER_LATCH_RANGE = 1200
-- The maintainer's "~1500" less the walk around the camp: the bot stays inside the 1600 the gather counts as at the spot.
PushRules.GATHER_CAMP_RADIUS = 1000
--   ownBase      (#12, live game on build 38657b6, t=3344-3354) an enemy lane creep to hit at our own high ground and no
--                enemy hero or enemy tower near (PushRules.GatherOwnBase). Dire Huskar, pushing mid at HP 0.31-0.39 after a
--                kill, met the Radiant wave in front of his own mid barracks: `gather-act act=wait why=low ... toDie=73.1`,
--                then why=hold and why=spot walked him 700 back from it for 9s while it hit the barracks. At our own base
--                the wave is a defence, not a push step: it is hit whatever the HP ratio (the hurt wait, its hold and its
--                spot do not apply), unless the creeps on the bot kill it within GATHER_OWN_BASE_MIN_SECONDS (a choice).
PushRules.GATHER_OWN_BASE_MIN_SECONDS = 3
--   banner       (#12, live game on build 64496b0, t=4447-4497) an enemy Roshan's Banner in reach
--                (PushRules.GatherBannerReach) protects enemy lane creeps near the bot (game data item_roshans_banner:
--                lane creeps in its radius are damage immune). Radiant planted one by Dire's top T3 at t=4422; Huskar,
--                Templar Assassin and Dazzle hit or waited on the creeps it protected (`gather-act act=creeps
--                why=own-base`, `act=wait why=no-target ... attackers=10`) and the banner stood at 12 health for 44s.
--                The banner is hit first ("banner", "protected"): every hero hit takes the same pips off it, so the
--                bot's HP ratio does not matter, only that the creeps on it do not kill it within
--                GATHER_OWN_BASE_MIN_SECONDS. Away from our base (bannerOwnBase false) the hurt floor
--                GATHER_CREEP_MIN_HP and an enemy tower over the bot still come first.
--   bannerHeroes enemy heroes within 1600 of the bot or seen within 1000 of the banner: any one leaves the banner to
--                the fight rules (the own-base hit has the same 1600 read).
--   window       a base window runs (its T4 or Ancient is the target): a banner away from our base is left, as a far
--                wave is (GatherActWindowSkip).
--   summon       (#12, live game on build 1c4f294, 47:28, maintainer: "4 radiant heroes just standing still close to
--                each other being hit by warlock golem near dire outpost") an enemy unit that is not a lane creep, a
--                hero, a neutral, Roshan or a Tormentor (a Warlock golem, any summon or controlled unit: Push.GatherSummon)
--                hits the bot or an ally next to it, or stands next to the bot. The gather read only lane creeps: the
--                golem's hits counted as `attackers=1` (WasRecentlyDamagedByCreep) with no target and no damage
--                (`act=wait why=no-target ... toDie=99.0 target=-`), so Bloodseeker, Puck, Primal Beast and Largo
--                stepped 700 back and held for 20s while it followed them and hit Puck down to 0.30. Only at t=2854 did
--                Puck's push step hit it (`wave-hit target=warlock_golem hp=1377`).
--   summonKill   seconds the bot and its allies near the summon need to kill it (GatherSummonKillSeconds)
--   summonOnMe   the summon hits this bot
--   summonLatched the bot already hits it (its creep latch): the kill limit is GATHER_SUMMON_KEEP_SECONDS, so an
--                estimate near the line does not flip hit / step away every think
-- A summon the group kills within GATHER_SUMMON_KILL_SECONDS is hit ("creeps", "summon"), unless the bot stands under an
-- enemy tower or dies before it falls (toDie). Otherwise the bot it hits steps away from it ("wait", "summon"), and
-- the push's step runs for the others. It goes before the wait's hold and the no-target step-out: a summon follows the
-- bot, so a wait out of its range never ends. GATHER_SUMMON_* are choices, not game data.
PushRules.GATHER_SUMMON_KILL_SECONDS = 6
PushRules.GATHER_SUMMON_KEEP_SECONDS = 9
-- An enemy summon this close to the bot counts though its attack target reads nil, and an ally this close to the bot is
-- "next to it" (the gather's hit is on the summon, so a farther ally fights it on its own gather).
PushRules.GATHER_SUMMON_RANGE = 700
-- Allies within this distance of the summon add their hits to summonKill.
PushRules.GATHER_SUMMON_ALLY_RANGE = 1200
--   shrug        (#87 item 95) a healthy pusher with one or two creeps on it (PushRules.GatherShrugs): under a tower or
--                with no creep to hit outside one, it does not step out; the push's own step goes on (nil, "shrug").
-- A step 700 back is no answer to one creep. Games 246-252: 123 of 144 waits were a bot at 60% HP or more with one or
-- two creeps on it and 15 s or more to live, and 50 of those 123 ended in a push [SHy-STUCK]. Game 252 t=1939-1955:
-- Primal Beast (why=tower), Bloodseeker and Phantom Lancer (why=no-target), HP 0.98-1.00 with one creep each, stood
-- 14-16 s behind the wave while Techies and Io alone hit it at Dire's mid T1. s:
--   creeps, hp, toDie   as creepsOnMe, hp, toDie of GatherAct
--   towerHit            an enemy tower hit the bot in the last 2 s: the old step out of its reach stays
--   gathering           at a gather spot the bot stands and waits: the old answers stay
-- The three limits are choices, not game data.
PushRules.GATHER_SHRUG_CREEPS = 2
PushRules.GATHER_SHRUG_HP = 0.6
PushRules.GATHER_SHRUG_SECONDS = 15
function PushRules.GatherShrugs(s)
	return not s.gathering
		and not s.towerHit
		and (s.creeps or 0) >= 1
		and (s.creeps or 0) <= PushRules.GATHER_SHRUG_CREEPS
		and (s.hp or 0) >= PushRules.GATHER_SHRUG_HP
		and (s.toDie or 0) >= PushRules.GATHER_SHRUG_SECONDS
end
function PushRules.GatherAct(s)
	if (s.heroesNear or 0) > 0 then
		return nil, "heroes"
	end
	if
		s.banner
		and (s.bannerHeroes or 0) == 0
		and (not s.window or s.bannerOwnBase)
		and (s.toDie or math.huge) >= PushRules.GATHER_OWN_BASE_MIN_SECONDS
		and (s.bannerOwnBase or not s.underTower and (s.hp or 1) >= PushRules.GATHER_CREEP_MIN_HP)
	then
		return "banner", "protected"
	end
	if s.summon and not s.underTower then
		local limit = s.summonLatched and PushRules.GATHER_SUMMON_KEEP_SECONDS or PushRules.GATHER_SUMMON_KILL_SECONDS
		local kill = s.summonKill or math.huge
		if kill <= limit and (s.toDie or math.huge) > math.max(PushRules.GATHER_OWN_BASE_MIN_SECONDS, kill) then
			return "creeps", "summon"
		end
		if s.summonOnMe then
			return "wait", "summon"
		end
	end
	if s.ownBase and (s.toDie or math.huge) >= PushRules.GATHER_OWN_BASE_MIN_SECONDS then
		return "creeps", "own-base"
	end
	-- s.atOwnBase (#87 item 222, game 242: Io t=1821-1823 at our mid T3, Bloodseeker t=2443-2445 at our bottom T3,
	-- Primal Beast t=2565-2567, each `act=wait why=no-target attackers=1 toDie=99.0` and then why=hold and why=spot with
	-- no enemy hero near): the bot stands within GATHER_OWN_BASE_RANGE of our T3s, barracks, T4s or Ancient with no
	-- enemy hero within 1600 and no enemy tower near (PushRules.GatherOwnBase on the bot alone), and no creep of the
	-- wave is in its hit range (ownBase found none). At our base the wave is not waited out: no hurt, hold, spot or
	-- no-target wait, the push's own step walks to it (nil, "own-base-step"). Unless the creeps on it kill it within
	-- GATHER_OWN_BASE_MIN_SECONDS (the hurt wait then steps out, as for ownBase).
	local ownBaseStep = s.atOwnBase and (s.toDie or math.huge) >= PushRules.GATHER_OWN_BASE_MIN_SECONDS
	local waiting = s.waitAge ~= nil
	local holding = waiting and s.waitAge < PushRules.GATHER_WAIT_HOLD
	-- s.switchGo (headless game 291 t=2551-2566: Bloodseeker at 0.78-0.92 HP printed `gather-act act=wait why=tower`,
	-- then why=hold, spot and block-hold, at the Radiant mid T3 the team's switch had sent him to): the bot is within
	-- FRONT_HOLD_RANGE of the team's fresh switch T3 and passes its own tower damage check there (LaneSwitchRules.GoHolds).
	-- No wait under it, no hold or spot for the wave: the push's own step hits the T3 (nil, "switch"). A bot the creeps
	-- on it would kill (under GATHER_CREEP_MIN_HP or GATHER_CREEP_MIN_SECONDS to live) still steps out.
	if s.switchGo then
		local hurtNow = (s.hp or 1) < PushRules.GATHER_CREEP_MIN_HP
			or (s.toDie or math.huge) < PushRules.GATHER_CREEP_MIN_SECONDS
		if not hurtNow then
			return nil, "switch"
		end
	end
	if (s.creepsOnMe or 0) > 0 then
		-- A wait that runs keeps its 2 s hold (it began when the bot was hurt or had more creeps on it).
		if s.shrug and not holding and (s.underTower or s.noTarget) then
			return nil, "shrug"
		end
		if s.underTower then
			return "wait", "tower"
		end
		local minSeconds = waiting and PushRules.GATHER_CREEP_RESUME_SECONDS or PushRules.GATHER_CREEP_MIN_SECONDS
		local hurt = (s.hp or 1) < PushRules.GATHER_CREEP_MIN_HP or (s.toDie or math.huge) < minSeconds
		if ownBaseStep and (hurt or holding or s.noTarget) then
			return nil, "own-base-step"
		end
		if hurt then
			return "wait", "low"
		end
		if holding then
			return "wait", "hold"
		end
		-- Every creep on the bot stands in an enemy tower's reach (s.noTarget): nothing to hit, step out.
		if s.noTarget then
			return "wait", "no-target"
		end
		return "creeps", "hit"
	end
	-- At our own base a wait from before ends here (s.atOwnBase above).
	if ownBaseStep and (holding or s.spotHolding) then
		return nil, "own-base-step"
	end
	-- Out of the creeps' range: stand there for the rest of the hold, not straight back into the wave.
	if holding then
		return "wait", "hold"
	end
	-- A no-target step-out keeps its spot while it holds (PushRules.GatherSpotHold).
	if s.spotHolding then
		return "wait", "spot"
	end
	if s.latched and (s.hp or 1) >= PushRules.GATHER_CREEP_MIN_HP then
		return "creeps", "latch"
	end
	if s.gathering and s.camp then
		return "camp", "camp"
	end
	return nil, "none"
end
-- Does a creep hit in the last second count as the wave's when no enemy lane creep targets the bot any more (the push's
-- old creep check, Push.GatherAct at the lane front)? Only with an enemy lane creep near: the engine's
-- WasRecentlyDamagedByCreep also answers for a neutral's hit (#12, game 246: a jungle camp hit Bloodseeker at t=1318-1329
-- and t=1387-1391 and Io at t=1823-1831; each logged `gather-act act=wait why=no-target attackers=1 toDie=99.0
-- target=-`, stepped 700 back, held that spot and why=block-hold, walked in again, and ended in [SHy-STUCK] with
-- enemies=0). Without one the gather act leaves the hit alone: the push's own step fights a unit that targets the bot
-- (step=hit-unit) or walks on. s:
--   recentHit    a creep hit the bot in the last second and none is counted on it
--   laneCreeps   enemy lane creeps within the 1200 Push.GatherAct reads, whoever they hit
function PushRules.GatherRecentHit(s)
	return s.recentHit == true and (s.laneCreeps or 0) > 0
end
-- Is an enemy Roshan's Banner in reach of a gather act (PushRules.GatherAct banner)? dist: the bot's distance to it;
-- radius: its radius (600 / 900 / 1200 by level, game data item_roshans_banner). In reach within the larger of its
-- radius and GATHER_BANNER_REACH (a choice, the 1600 our base counts): a bot at a wave the banner protects stands
-- inside its radius or just outside it.
PushRules.GATHER_BANNER_REACH = 1600
function PushRules.GatherBannerReach(dist, radius)
	return dist ~= nil and dist <= math.max(radius or 0, PushRules.GATHER_BANNER_REACH)
end
-- A lane creep's unit name (melee, ranged, flagbearer, upgraded and mega creeps, siege): the gather's lane-creep reads
-- already cover it, so PushRules.GatherAct summon never counts it.
function PushRules.IsLaneCreepName(name)
	name = name or ""
	return string.find(name, "creep_goodguys", 1, true) ~= nil
		or string.find(name, "creep_badguys", 1, true) ~= nil
		or string.find(name, "goodguys_siege", 1, true) ~= nil
		or string.find(name, "badguys_siege", 1, true) ~= nil
end
-- Seconds the group needs to kill a summon (PushRules.GatherAct summonKill): its health over the group's attack damage
-- per second after its armour (dps: the engine's GetActualIncomingDamage on the summon). math.huge with no damage.
function PushRules.GatherSummonKillSeconds(hp, dps)
	if (dps or 0) <= 0 then
		return math.huge
	end
	return math.max(0, hp or 0) / dps
end
-- Is a gather act at our own base (PushRules.GatherAct ownBase)? s:
--   heroesNear    enemy heroes within 1600 of the bot (one makes it a fight: the old rules)
--   enemyTowers   standing enemy towers within 1600 (none stand in our base)
--   creepDist     the creep's distance to the nearest of our standing T3s, barracks, T4s and Ancient
--   botDist       the bot's distance to that nearest building
-- Our base: the creep or the bot within GATHER_OWN_BASE_RANGE of such a building (the maintainer's ~1600; T1 and T2
-- towers do not count, so a push meeting a wave at our outer towers keeps the hurt wait).
PushRules.GATHER_OWN_BASE_RANGE = 1600
function PushRules.GatherOwnBase(s)
	if (s.heroesNear or 0) > 0 or (s.enemyTowers or 0) > 0 then
		return false
	end
	local range = PushRules.GATHER_OWN_BASE_RANGE
	return (s.creepDist or math.huge) <= range or (s.botDist or math.huge) <= range
end
-- The no-target step-out's spot (game 106 fix A.5: 9 SHy-STUCK push lines with enemies=0 within 10s of a gather-act;
-- `act=wait why=no-target` and why=hold flipped every second at attackers=1, the hitting creep in a tower's reach, and
-- the push step walked the bot back into it after each 2s hold). The bot holds one spot out of the creeps' range while
-- enemy creeps stay within GATHER_SPOT_CREEP_RANGE of where it was hit (read from GATHER_SPOT_MIN seconds on), for
-- GATHER_SPOT_MAX seconds at most; then no new no-target step-out for GATHER_SPOT_BLOCK seconds, so the push's usual
-- step runs. s: age (seconds since the spot was taken), creepsNearSpot (enemy lane creeps near where it was hit),
-- creepsOnMe (creeps still pressing the bot). Returns hold and why: hold | timeout | wave-left. Choices, not game data.
-- Game 107 fix A.4: every wait takes this spot when it starts (was: only no-target; why=hold walked to another spot
-- 700 behind wherever the bot stood, so no-target then hold a second later went to two spots: Templar Assassin 15:11,
-- Spirit Breaker 22:43, Death Prophet 27:27, each followed by [SHy-STUCK] push lines with enemies=0), and the 2s hold ends
-- into the spot hold instead of the push's step. A bot still hit at its spot after GATHER_SPOT_RENEW seconds takes a
-- new spot 700 further back.
-- Game 108 fix: 15 [SHy-STUCK] push enemies=0 within 10s of gather-act (items 86/93/144/154). 12 of 17 gather-spot-end
-- why=wave-left fired at held<=1.5 (GATHER_SPOT_MIN was 1): WasRecentlyDamagedByCreep set attackers with no creep
-- near `from`, the spot ended, and GATHER_SPOT_BLOCK then returned false so PushThink walked back into the wave.
-- GATHER_SPOT_MIN is 2.5s, and wave-left never fires while creepsOnMe > 0 (still pressed). During the block, push.lua
-- stands at the last spot instead of thrashing.
-- Game 109 fix: 34 STUCK near gather-act (need <15). gather-spot-end why=timeout with creeps=2-7 (ES t=993 creeps=4)
-- returned false while the wave was still near; same think PushThink hit-unit then approach-target under the tower.
-- No timeout into a living wave: while creepsNearSpot > 0 the spot keeps holding; wave-left ends it when they leave.
-- Game 111 fix: 43 STUCK near gather-act (36 pacing path>=2*moved; need <15 / <6). After gather-spot-end why=wave-left
-- the block let PushThink resume (act=nil → return false) and thrash approach-target / hit-target / tower-step-out
-- under the tower (ES/Viper t=999-1005, DW t=1519-1522). While GATHER_SPOT_BLOCK runs near a tower or still pressed,
-- push.lua keeps standing at the last spot (GatherBlockHold) instead of releasing into that thrash.
PushRules.GATHER_SPOT_RENEW = 3
PushRules.GATHER_SPOT_MAX = 6
PushRules.GATHER_SPOT_BLOCK = 5
PushRules.GATHER_SPOT_CREEP_RANGE = 900
PushRules.GATHER_SPOT_MIN = 2.5
-- The step-out block (GATHER_SPOT_BLOCK) applies to a wait of this why: not to one under a tower or too hurt to trade,
-- which steps out whatever the block (push.lua still reuses the last spot during the block).
function PushRules.GatherSpotBlocks(why)
	return why ~= "tower" and why ~= "low"
end
-- During GATHER_SPOT_BLOCK, stand at the last spot (game 111) when still pressed or an enemy tower is near.
-- Open ground with no tower and no creeps: the push's usual step may run. s: attackers, nearTower.
function PushRules.GatherBlockHold(s)
	return (s.attackers or 0) > 0 or s.nearTower == true
end
function PushRules.GatherSpotHold(s)
	-- Still pressed: the wave has not left (game 108: wave-left at 1.1s while attackers came from recent damage).
	if (s.creepsOnMe or 0) > 0 then
		return true, "hold"
	end
	if (s.age or 0) >= PushRules.GATHER_SPOT_MIN and (s.creepsNearSpot or 0) < 1 then
		return false, "wave-left"
	end
	-- (#87 item 95) A healthy bot with no creep on it goes back in after GATHER_SPOT_MAX when another of our heroes is at
	-- that wave (s.allies): the wave does not leave while the ally fights it (game 252 t=1939-1955: 14-16 s).
	if
		(s.hp or 0) >= PushRules.GATHER_SHRUG_HP
		and (s.allies or 0) >= 1
		and (s.age or 0) >= PushRules.GATHER_SPOT_MAX
	then
		return false, "ally-fights"
	end
	-- Wave still near the spot: keep holding. Game 109: timeout at GATHER_SPOT_MAX with creeps=4 (ES t=993) released
	-- into PushThink thrash under the tower (34 STUCK near gather-act).
	if (s.creepsNearSpot or 0) >= 1 then
		return true, "hold"
	end
	-- Under MIN with no creeps read yet, or a long empty hold: leave after MAX (safety; wave-left usually ends first).
	if (s.age or 0) >= PushRules.GATHER_SPOT_MAX then
		return false, "timeout"
	end
	return true, "hold"
end

-- No creep fight on a far wave in a base window (#12, game 103 31:51-32:16: Earth Spirit ran `gather-act act=creeps
-- where=front` on the top wave 3500 from the window's T4 for 25s while three of ours hit the base). While the advantage
-- window's target is a T4 or the Ancient (push.lua Push.WindowT4 / Push.WindowFort; base-first sets a T4 too), the
-- push's creep step ("creeps" at the lane front) is skipped more than GATHER_WINDOW_FAR from that target: the bot walks
-- on to it. A wait (too hurt, under a tower) and the gather spot's own acts stay.
--   act, where   PushRules.GatherAct's act and the caller's where
--   windowDist   the bot's distance to the window's target (nil: no such window)
-- Returns true when the creep step is skipped. GATHER_WINDOW_FAR: the plan's "about 1500" (a choice, not game data).
-- why: GatherAct's why. A summon hit (why=summon) is never skipped: unlike a wave, a summon follows the group to the
-- window's target.
PushRules.GATHER_WINDOW_FAR = 1500
function PushRules.GatherActWindowSkip(act, where, windowDist, why)
	return act == "creeps"
		and why ~= "summon"
		and where == "front"
		and windowDist ~= nil
		and windowDist > PushRules.GATHER_WINDOW_FAR
end

-- A lane our creeps press (#12, maintainer idea 2026-11-22): the lane's next target is their T3 or deeper (tier 3+:
-- T1 and T2 down) and our lane front, with 2+ of our creeps, stands within 1500 of that target. Such a wave pulls
-- their heroes home.
function PushRules.LaneUnderPressure(tier, frontToTarget, creepsAtFront)
	return (tier or 1) >= 3 and (frontToTarget or math.huge) <= 1500 and (creepsAtFront or 0) >= 2
end

-- Roshan desire bonus for creep pressure: +0.1 per pressed lane, at most +0.2.
function PushRules.CreepPressureBonus(lanes)
	return math.min(0.2, 0.1 * math.max(0, lanes or 0))
end

-- Aegis first (#12, maintainer decision 2026-11-22: "forcing a 5v5 on the enemy high ground with every enemy alive
-- is a gamble; taking the Aegis first is safer"). Roshan comes before the high-ground push when:
--   their base is open (s.baseOpen: a lane's next target is
--   a T3 or deeper), Roshan is (assumed) alive, we don't hold the Aegis, no advantage window is open (dead enemies
--   still push first), our base is not threatened, 4+ of ours are alive, and we are ahead or our creeps press a lane
--   (s.ahead / s.pressureLanes; an even game has no high-ground push to replace, and a 5v5 Roshan there is the same
--   gamble).
-- A dead enemy no longer turns it off (game 191, 25:29: `aegis-first off why=enemy-dead alive=5/4` while 28% ahead,
-- and Dire took the first Aegis by 28:14): with no advantage window open the dead hero opens no push, and Roshan is
-- safer with one fewer defender. A window that does open (dead2, dead3, wipe) still pushes first (s.advantage).
-- Returns on, why.
function PushRules.RoshanFirst(s)
	if s == nil then
		return false, "none"
	end
	if s.baseThreat then
		return false, "base-threat"
	end
	if s.advantage then
		return false, "advantage"
	end
	if s.ourAegis then
		return false, "have-aegis"
	end
	if not s.roshAlive then
		return false, "rosh-dead"
	end
	if not s.baseOpen then
		return false, "base-closed"
	end
	if (s.alliesAlive or 0) < 4 then
		return false, "few-alive"
	end
	if not s.ahead and (s.pressureLanes or 0) < 1 then
		return false, "even"
	end
	return true, s.ahead and "ahead" or "pressure"
end

-- The team's high-ground gather lane (#12, game 085 50:43: Ringmaster, 15000 away, set the gather lane to bot because
-- he asked first, and the three heroes at the mid T3 were capped to 0.15). Worked out from the team's positions only,
-- so every bot gets the same answer whichever asks:
--   s.counts[lane]: our heroes at that lane's front (within 3000 of it or 1600 of its gather spot)
--   s.kept: the team's pick of the last HG_GATHER_KEEP seconds, or the lane a gathering bot within 4000 of its spot
--     set less than 3s ago (nil when none).
--   s.advLane: the group push's locked lane (nil when none); s.hgLanes[lane]: its front is near their fountain
-- The kept lane, then the advantage lane, each unless another lane has HG_GATHER_SWITCH (2) more allies (game 101
-- t=1878-1916: with a margin of one ally the pick went 1 > 2 > 1 > 2 in 11s, counts 2/1, 1/3, 2/2, 1/2, while the
-- window's lane was 1; nobody met and Death Prophet waited alone on the mid high ground). Else the lane with the most
-- allies; on a tie the advantage push's lane, then the lowest tied lane. With nobody at any front: the kept lane, the
-- advantage lane, the lowest high-ground lane, then lane 1.
-- Returns lane, why (kept / adv-lane / most-allies / first-hg / first).
PushRules.HG_GATHER_KEEP = 10
PushRules.HG_GATHER_SWITCH = 2
function PushRules.HgGatherLane(s)
	local counts = s.counts or {}
	local best = 0
	for lane = 1, 3 do
		best = math.max(best, counts[lane] or 0)
	end
	local kept, advLane = s.kept, s.advLane
	if kept ~= nil and best < (counts[kept] or 0) + PushRules.HG_GATHER_SWITCH then
		return kept, "kept"
	end
	if advLane ~= nil and best < (counts[advLane] or 0) + PushRules.HG_GATHER_SWITCH then
		return advLane, "adv-lane"
	end
	if best >= 1 then
		local tied, first = 0, nil
		for lane = 1, 3 do
			if (counts[lane] or 0) == best then
				tied = tied + 1
				first = first or lane
			end
		end
		if tied > 1 and advLane ~= nil and (counts[advLane] or 0) == best then
			return advLane, "adv-lane"
		end
		return first, "most-allies"
	end
	if advLane ~= nil then
		return advLane, "adv-lane"
	end
	for lane = 1, 3 do
		if s.hgLanes ~= nil and s.hgLanes[lane] then
			return lane, "first-hg"
		end
	end
	return 1, "first"
end

-- The walk home after a push window ends (#12, game 131 t=698-727, maintainer: "why'd lina back and forth near dire
-- bottom t1? she died ganked afterwards"): Radiant pushed bot in a dead2 window, `advantage-end why=respawn` at t=704,
-- and Lina stayed at Dire's bottom T1 for 23s in push step-outs, front holds and team roam's help-core with one ally
-- near (`front-hold ... allies=2` at t=717); farm's enemy-half withdraw (outnumbered) came only at t=719 and Templar
-- Assassin, Huskar and Keeper killed her at t=727. A bot that pushed in the window, still in their half (or within
-- WINDOW_END_TOWER_RANGE of an enemy tower) with fewer than WINDOW_END_WITHDRAW_ALLIES of our heroes (itself counted)
-- within WINDOW_END_WITHDRAW_RADIUS, walks home for up to WINDOW_END_WITHDRAW_SECONDS after the end: farm's
-- enemy-half withdraw at WINDOW_END_WITHDRAW_DESIRE (above team roam's hunts, under a hurt bot's retreat), the push
-- under WINDOW_END_PUSH_CAP. Not while a finish hold runs or the bot is in a fight the fight read wins. s:
--   windowOn   a window runs (a new one, or the same one again)
--   sinceEnd   seconds since the last window ended (nil: none ended)
--   pushedIn   this bot pushed in that window
--   enemyHalf  the bot is in their half (Fu.IsInEnemyArea); towerNear: an enemy tower within WINDOW_END_TOWER_RANGE
--   alliesNear our heroes within WINDOW_END_WITHDRAW_RADIUS, the bot counted
--   finishing  a finish hold runs; inFight: hit by a hero lately or attacking one; stronger: the fight read wins
--   hp         the bot's HP ratio (optional): a fight-wins stay under WINDOW_END_FIGHT_MIN_HP with no ally near
--              (alliesNear 1: itself) walks home instead (why=low-alone, game 213 fix)
--   fightAllies our heroes within WINDOW_END_FIGHT_RADIUS now, the bot counted (optional, nil: not read, the stay holds
--              as before): the fight-wins stay holds only with WINDOW_END_FIGHT_ALLIES or more; with fewer it is
--              refused and the rules below decide (the walk home goes on unless a strength-go / outnumber stay holds)
--   alliesAlive, enemiesAlive  heroes alive on each team (optional): the allies stay holds only while we are not
--              fewer (game 132 fix, t=1755-1769: Shadow Demon, Lina, Muerta and Visage stood 3-4 together under
--              Dire's mid T2 with alive=4/5, all on the allies stay; Shadow Demon tanked the tower 0.99 -> 0.47 and
--              Visage died there at t=1769)
--   respawnSoon dead enemies back within WINDOW_END_RESPAWN_SOON seconds (optional): counted as alive for the allies
--              and join stays (game 215 fix, t=4950: Pudge, Huskar and Sniper stayed in Radiant's base on
--              `alive=5/1 end=respawn` while three Radiant heroes respawned in 2-5 s; Huskar and Pudge died at
--              t=4968-4970)
--   respawnEnd, deepBase  the window ended on the enemy's respawn (end=respawn) and the bot was within
--              WINDOW_END_DEEP_RADIUS of their Ancient at some point after the end (push.lua keeps it for that end,
--              so a bot walking out does not stay again at the edge): no allies or join stay (why=deep-base; game 215
--              t=4424: four Radiant bots under Dire's mid high ground, `alive=5/4 end=respawn`, died at t=4435-4446)
--   inBase     the bot was within WINDOW_END_DEEP_RADIUS of their Ancient at some point after this window end, on any
--              end (optional; push.lua keeps it for that end like deepBase): no allies or join stay either, the walk
--              keeps its enemy-half / tower why (#87 item 312, the maintainer's rules "4/5 enemy alive then we should get
--              back", 2026-12-24, and "'otherwise back off' is when the team has noting to do in enemy base. do not
--              wait, back off. the wait made them caught by magnus or group damager", 2026-12-28). Game 283 t=2002-2017:
--              after `advantage-end why=aegis-hg` four Dire bots stayed 8 s on `window-end-stay why=allies allies=3
--              alive=5/4 respawnSoon=1 theirs=5` at Radiant's top tier 3 (2343 of 2500 HP, `finish-tower-check
--              why=real-slow`), about 1250 from Radiant's Ancient; the window then ended as a lost fight and Undying,
--              Bloodseeker and Puck died at t=2012-2017 within 1400 of it. A finish hold, a won fight with 2 allies within
--              1200 and both close-outs still hold.
--   t4sDown    both of their T4 towers are down (optional; #87 / #327, the maintainer's decision of 2026-12-29, Q49):
--              the deep-base and in-base rules above are skipped, so the allies and join stays hold again and no
--              why=deep-base walk starts; their Ancient is open and the waits were for a fight at the T4s. A bot with too
--              few allies, or with fewer of ours alive than theirs (back soon counted), still walks home (enemy-half /
--              tower). Game 322 t=3679-3696: Dire, 5 alive against 4 with Radiant's Ancient at 59% and both T4s down,
--              walked out on `window-end-withdraw why=deep-base allies=3 ... alive=5/4 rax=2`, and two were pulled to farm
--              (`join-vs-home winner=home why=deep-base joiners=3`). Only while fewer than T4S_DOWN_STAY_BELOW of theirs
--              live, back soon counted (the maintainer, 2026-12-29: the default "the stay holds only while fewer than
--              five of theirs live", as "when all tower down, 5v4 is okay"): against five, hg_many.lua's five-alive rule
--              (Q24) caps the push below their high ground, so the group would stand idle in their base.
--   closeOut   the strength push's close-out says go (optional, see below): why=strength-go
--   safe       the bot is out of danger (optional, PushRules.WindowEndSafe; nil: not read, the walk goes on as before):
--              off their high ground and outside every enemy tower's reach plus the margin, with fewer than
--              WINDOW_END_UNACCOUNTED_MIN of theirs unaccounted for. The walk ends there (why=safe) instead of at our
--              half; the stays still answer first, and a hurt bot alone in a won fight still walks (low-alone)
--   enemyBase, raxDown  the bot is in their base (within WINDOW_END_DEEP_RADIUS of their Ancient) and how many of their
--              barracks are down (optional): the base close-out (PushRules.CloseOutHolds), why=outnumber
--   deathSinceEnd  an enemy hero died since this window end (optional; push.lua advantage.lastEnemyDeathAt; nil: not
--              read, a window ends the walk as before). After a losing-fight end (s.losing) a new window ends the walk
--              only when one did (#87 item 343; the losing-fight exit of 2026-12-13, "back off when no enemy team
--              died"): the Aegis reason stays off after that exit, but a dead2 / dead3 window on the same dead started
--              again within a second, the exit undone by the read that had just called the fight lost. Logs up to game
--              327: 18 of the 107 losing-fight ends were followed within 10 s by a window on the same dead count (12 more
--              on a higher one: the fight was being won). Game 327 t=2842-2843: Dire's `advantage-end why=losing-fight
--              dead=2` (avgHp 0.50), `advantage-start why=dead2 dead=2` a second later.
-- Returns withdraw, why, fightRefused: enemy-half / tower / low-alone / deep-base, or window / no-end / late / not-in /
-- our-half / allies / finishing / fight-wins / strength-go / outnumber / safe; fightRefused: a won fight was refused its stay
-- for too few allies near (fightAllies), true only on the answers after that check. Numbers are choices (the
-- maintainer's "about 3 allies within 1200"), not game data.
PushRules.WINDOW_END_WITHDRAW_SECONDS = 25
PushRules.WINDOW_END_WITHDRAW_ALLIES = 3
PushRules.WINDOW_END_WITHDRAW_RADIUS = 1200
-- WINDOW_END_TOWER_RANGE: an enemy tower's reach (GameValues.Tower[1..4].AttackRange 700, scripts/npc/npc_units.txt, every
-- tier alike) plus WINDOW_END_SAFE_MARGIN, 1300 as before. The walk home ends outside it (why=safe, #87 D1 of 2026-12-30,
-- PushRules.WindowEndSafe). The margin is a choice: 600 is 2 s of walking at 300 move speed, so a step or a creep pull
-- back toward the tower does not put the bot in reach again.
PushRules.WINDOW_END_TOWER_REACH = GameValues.Tower ~= nil
		and GameValues.Tower[1] ~= nil
		and GameValues.Tower[1].AttackRange
	or 700
PushRules.WINDOW_END_SAFE_MARGIN = 600
PushRules.WINDOW_END_TOWER_RANGE = PushRules.WINDOW_END_TOWER_REACH + PushRules.WINDOW_END_SAFE_MARGIN
PushRules.WINDOW_END_WITHDRAW_DESIRE = 0.7
PushRules.WINDOW_END_PUSH_CAP = 0.25
-- A choice (the strength push's own join HP, strength_push.lua MIN_HP), not game data.
PushRules.WINDOW_END_FIGHT_MIN_HP = 0.45
-- The fight-wins stay needs the bot and 2 allies within 1200 (#87, the maintainer's decision of 2026-12-28 on the
-- goodnight question 19: "the stay holds only with 2 allies within 1200, else the walk home goes on"). Game 276
-- t=2827-2832: Undying's deep-base walk out of Radiant's base stopped on a fight-wins stay while the 3 s read within
-- 1600 saw 4 allies, and he died at t=2832 with `[SHy-DEATH] ... allies=1` (within 1200). Headless games 279-282 show
-- more: `[SHy-FARM] window-end-walk-stop why=fight-wins ... near=0` or `near=1`. The count is read now, not the most
-- over WINDOW_END_ALLIES_SECONDS. Choices, not game data.
PushRules.WINDOW_END_FIGHT_ALLIES = 3
PushRules.WINDOW_END_FIGHT_RADIUS = 1200
-- Choices, not game data: an enemy back within 10 s reaches a bot in his base before the walk home is done; 3500 from
-- their Ancient covers their T3 ring and its ramps (game 215: the staying bots stood 3190-3300 from it; the mid T3 is
-- about 2000 from it) and stays short of their T2 towers (the mid T2 about 4200, the others 4700 and more; read from
-- the game 215 push approach points, not exact).
PushRules.WINDOW_END_RESPAWN_SOON = 10
PushRules.WINDOW_END_DEEP_RADIUS = 3500
-- The open-Ancient stay (t4sDown above) holds only against fewer living than this: the maintainer's number (2026-12-29).
PushRules.T4S_DOWN_STAY_BELOW = 5
-- Enemies the allies / join stays count: alive now plus those back within WINDOW_END_RESPAWN_SOON (game 215 fix).
function PushRules.WindowEndEnemies(s)
	if s.enemiesAlive == nil then
		return nil
	end
	return s.enemiesAlive + (s.respawnSoon or 0)
end
-- The base close-out after a buyback (#87 / #405, the maintainer's decision of 2026-12-24 after game 244: "if only 1
-- buyback and still outnumbering then continue. 4/5 enemy alive then we should get back"). With one of their barracks
-- down, our heroes in their base stay on while CLOSE_OUT_MAX_ALIVE or fewer of theirs are alive and more of ours are;
-- 4 or 5 of theirs alive, or not more of ours, and they walk home as before. Game 244 t=2876-2877: Dire's mid ranged
-- barracks fell at t=2866, Earthshaker bought back at t=2876 and the dead2 window ended; Puck read `alive=5/3` and the
-- others `alive=5/4` (Keeper dead, no buyback), and all four walked out on `window-end-withdraw why=deep-base`.
-- With every tier 3 and tier 4 tower of theirs down, four of theirs are no reason to leave while five of ours live (the
-- maintainer, 2026-12-26: "when all tower down, 5v4 is okay").
-- s: raxDown (their barracks down), ours (our heroes alive), theirs (theirs alive; the window end counts those back
-- within WINDOW_END_RESPAWN_SOON too, PushRules.WindowEndEnemies), towersUp (their tier 3 and tier 4 towers standing,
-- nil: not read). Returns holds, why: outnumber / towers-down, or no-rax / no-read / their-alive / not-more. The strength
-- push's close-out (#558, StrengthRules) asks the same question: one rule once both are on main. CLOSE_OUT_MAX_ALIVE is
-- the maintainer's number, not game data.
PushRules.CLOSE_OUT_MAX_ALIVE = 3
function PushRules.CloseOutHolds(s)
	if s == nil or (s.raxDown or 0) < 1 then
		return false, "no-rax"
	end
	if s.ours == nil or s.theirs == nil then
		return false, "no-read"
	end
	local many = s.theirs > PushRules.CLOSE_OUT_MAX_ALIVE
	if many and s.towersUp ~= 0 then
		return false, "their-alive"
	end
	if s.ours <= s.theirs then
		return false, "not-more"
	end
	return true, many and "towers-down" or "outnumber"
end
function PushRules.WindowEndWithdraw(s)
	if s.windowOn and not (s.losing and s.deathSinceEnd == false) then
		return false, "window"
	end
	if s.sinceEnd == nil then
		return false, "no-end"
	end
	if s.sinceEnd > PushRules.WINDOW_END_WITHDRAW_SECONDS then
		return false, "late"
	end
	if not s.pushedIn then
		return false, "not-in"
	end
	if not s.enemyHalf and not s.towerNear then
		return false, "our-half"
	end
	local enemies = PushRules.WindowEndEnemies(s)
	-- Deep in their base after their respawn ended the window: no allies or join stay (game 215 fix). Not with both of
	-- their T4s down (Q49): their open Ancient is what there is to do there.
	local t4Open = s.t4sDown and enemies ~= nil and enemies < PushRules.T4S_DOWN_STAY_BELOW
	local deep = s.respawnEnd and s.deepBase and not t4Open
	-- In their base after any window end: nothing to wait for there (#87 item 312), unless their T4s are down (Q49).
	local inBase = deep or (s.inBase and not t4Open)
	if
		not s.losing
		and not inBase
		and (s.alliesNear or 1) >= PushRules.WINDOW_END_WITHDRAW_ALLIES
		and (s.alliesAlive == nil or enemies == nil or s.alliesAlive >= enemies)
	then
		return false, "allies"
	end
	-- A group push this bot was asked into (game 186 fix) holds it there like allies near: the group-join called
	-- WINDOW_END_WITHDRAW_ALLIES or more joiners, so the others are on their way.
	if
		not s.losing
		and not inBase
		and (s.joiners or 0) >= PushRules.WINDOW_END_WITHDRAW_ALLIES
		and (s.alliesAlive == nil or enemies == nil or s.alliesAlive >= enemies)
	then
		return false, "join"
	end
	-- A barracks the bot hits that falls within RAX_FINISH_SECONDS (s.raxFinishing, PushRules.RaxFinishFits) holds it
	-- like a finish hold; a slower barracks gets the walk home (Q3 of 2026-12-29).
	if s.finishing or s.raxFinishing then
		return false, s.finishing and "finishing" or "finishing-rax"
	end
	local fightRefused = false
	if s.inFight and s.stronger and not s.losing then
		-- Not for a hurt bot alone (game 213 t=2488: Pudge, `window-end-stay why=fight-wins allies=0 hp=0.30`, died at
		-- t=2496): it walks home (why=low-alone). hp nil (not read): the stay holds as before.
		if s.hp ~= nil and s.hp < PushRules.WINDOW_END_FIGHT_MIN_HP and (s.alliesNear or 1) <= 1 then
			return true, "low-alone"
		end
		-- Only with 2 allies within 1200 (#87, 2026-12-28 decision): with fewer, the answers below decide.
		if s.fightAllies == nil or s.fightAllies >= PushRules.WINDOW_END_FIGHT_ALLIES then
			return false, "fight-wins"
		end
		fightRefused = true
	end
	-- s.closeOut: the game is won and the strength push runs now (StrengthRules.CloseOut, PR #558; read by push.lua
	-- Push.StrengthCloseOut while a strength window is on): no walk home deep in their base, in their half or at their
	-- tower (why=strength-go; game 242 t=1796: four Dire bots walked out of Radiant's base on `why=deep-base` at
	-- alive=4/2, nwLead 0.78, lvlLead 4.4, and the strength push was held 25 s after it). Not out of a losing fight, and
	-- not for a hurt bot alone (the low-alone line above): those still walk.
	if
		s.closeOut
		and not s.losing
		and not (s.hp ~= nil and s.hp < PushRules.WINDOW_END_FIGHT_MIN_HP and (s.alliesNear or 1) <= 1)
	then
		return false, "strength-go", fightRefused
	end
	-- The base close-out (PushRules.CloseOutHolds, #87 game 244 decision): in their base with a barracks of theirs down,
	-- 3 or fewer of theirs alive (back soon counted) and more of ours, the window end does not walk the bot out, deep
	-- after end=respawn too (why=outnumber). Not out of a losing fight, and not for a hurt bot alone.
	if
		s.enemyBase
		and not s.losing
		and not (s.hp ~= nil and s.hp < PushRules.WINDOW_END_FIGHT_MIN_HP and (s.alliesNear or 1) <= 1)
		and PushRules.CloseOutHolds({
			raxDown = s.raxDown,
			ours = s.alliesAlive,
			theirs = enemies,
			towersUp = s.towersUp,
		})
	then
		return false, "outnumber", fightRefused
	end
	-- Out of danger (#87 D1 of 2026-12-30): the walk ends here, not at the river line. A deep-base walk too: safe reads
	-- where the bot is now (off their high ground), deepBase where it was after the end.
	if s.safe then
		return false, "safe", fightRefused
	end
	if deep then
		return true, "deep-base", fightRefused
	end
	return true, s.enemyHalf and "enemy-half" or "tower", fightRefused
end

-- The window-end walk's latch (#12, game 186 t=1629-1652 fix): Bex and Crystal Maiden switched between farm's walk
-- home and the top T2 group push every 1-3s with no enemy near (`[SHy-FLIP] bex changes=6`, `crystal_maiden
-- changes=14`): the allies count went 2 -> 1 -> 2 as the group walked, and the group-join came and went. A switch
-- between the soft answers (allies / join -> enemy-half / tower, or back to allies) waits WINDOW_END_HOLD_SECONDS
-- after the last switch; the others (a window, late, our half, not in, finishing, and the join taking over) apply at
-- once, and so does a walk home from a losing fight. A won fight (fight-wins) does not end a walk home that started
-- less than WINDOW_END_HOLD_SECONDS ago (#87 item 315, after the 2026-12-28 decision "the stay holds only with 2 allies
-- within 1200, else the walk home goes on"): the fight read and the count within 1200 change from one 0.25 s tick to the
-- next, so a walk refused its stay came back to it 0.3-3 s later. Headless games 284-294: Bloodseeker 284 t=3025
-- (`window-end-fight-refused near=1`, then `window-end-walk-stop why=fight-wins ... since=0.3 near=2`), Earthshaker
-- 292 t=3038-3039 (walk stopped after 0.6 s, died at t=3044 in Radiant's base), Primal Beast 289 t=3864-3865 (stopped
-- after 0.3 s, died at t=3870). The attack and retreat modes still act on a fight while the walk runs. The allies near
-- are the most seen within WINDOW_END_ALLIES_RADIUS over the last WINDOW_END_ALLIES_SECONDS
-- (Push.WindowEndWithdrawTick). Numbers are choices, not game data.
-- prev: { active =, why =, changedAt = } (nil: first answer). Returns withdraw, why, changedAt, held.
PushRules.WINDOW_END_HOLD_SECONDS = 6
PushRules.WINDOW_END_ALLIES_RADIUS = 1600
PushRules.WINDOW_END_ALLIES_SECONDS = 3
local WINDOW_END_SOFT = { allies = true, ["enemy-half"] = true, tower = true }
-- A walk home lasts at least WINDOW_END_MIN_WALK seconds (#87, the maintainer's decision of 2026-12-29, Q3: "a walk
-- home lasts at least 3 s (stops back-and-forth)"; game 314 36:40, Bloodseeker at Radiant's bottom barracks): any stay
-- that would end a walk younger than that waits, a new advantage window (why=window) too, except the answers that are
-- no stay decision: our-half / not-in (home already or never in), late / no-end (the walk is over), and a finish
-- (finishing, finishing-rax: the building falls now). The 5th return names the clause that held: "min-walk".
-- respawnWalk (optional, PushRules.RespawnBeforeBack): a new window (why=window) does not end a walk home, at any age,
-- when the enemy respawns before the bot could walk back and finish (#87, the maintainer's decision of 2026-12-29, O2;
-- game 314 t=2207 Bloodseeker: walk 7 s old, the new window's respawnLeft=6). The 5th return: "respawn-walk".
PushRules.WINDOW_END_MIN_WALK = 3
local WINDOW_END_MIN_WALK_EXEMPT = {
	["our-half"] = true,
	["not-in"] = true,
	late = true,
	["no-end"] = true,
	finishing = true,
	["finishing-rax"] = true,
}
function PushRules.WindowEndLatch(prev, now, withdraw, why, losing, respawnWalk)
	if prev == nil or prev.active == nil or prev.active == withdraw then
		local changedAt = (prev ~= nil and prev.active == withdraw) and prev.changedAt or now
		return withdraw, why, changedAt, false
	end
	-- A won fight waits like a soft answer while the walk is young (#87 item 315).
	if
		prev.active
		and not withdraw
		and why == "fight-wins"
		and now - (prev.changedAt or -999) < PushRules.WINDOW_END_HOLD_SECONDS
	then
		return prev.active, prev.why, prev.changedAt, true
	end
	local fromSoft = WINDOW_END_SOFT[prev.why] or prev.why == "join"
	if
		fromSoft
		and WINDOW_END_SOFT[why]
		and not (withdraw and losing)
		and now - (prev.changedAt or -999) < PushRules.WINDOW_END_HOLD_SECONDS
	then
		return prev.active, prev.why, prev.changedAt, true
	end
	if prev.active and not withdraw and why == "window" and respawnWalk then
		return prev.active, prev.why, prev.changedAt, true, "respawn-walk"
	end
	if
		prev.active
		and not withdraw
		and not WINDOW_END_MIN_WALK_EXEMPT[why]
		and now - (prev.changedAt or -999) < PushRules.WINDOW_END_MIN_WALK
	then
		return prev.active, prev.why, prev.changedAt, true, "min-walk"
	end
	return withdraw, why, now, false
end
-- A barracks finished in a window end only when it falls within RAX_FINISH_SECONDS (#87, the maintainer's decision of
-- 2026-12-29, Q3: "a bot finishes a barracks only if it dies within about 3 s"). hp: the barracks' HP; dps: the attack
-- damage per second of our heroes hitting it (push.lua Push.WindowEndRaxRead). Returns fits, fallIn (seconds, nil when
-- nobody hits it). The 3 s is the maintainer's number, not game data.
PushRules.RAX_FINISH_SECONDS = 3
function PushRules.RaxFinishFits(hp, dps)
	if type(hp) ~= "number" or type(dps) ~= "number" or dps <= 0 then
		return false, nil
	end
	local fallIn = hp / dps
	return fallIn <= PushRules.RAX_FINISH_SECONDS, fallIn
end
-- A new window does not turn a walk home back when the enemy respawns before the bot could walk back and finish (#87,
-- the maintainer's decision of 2026-12-29, O2: "respawn time left < time to walk back + the 3 s finish bound; no flat
-- 15 s"). respawnLeft: seconds to their first respawn (push.lua advantage.minLeft, the advantage-start respawnLeft=);
-- dist: from the bot to where its walk home began (its fight spot); speed: its move speed (floor 100, nil: 300, as in
-- Push.DeadHgTarget's eta). Returns keepWalking, back (seconds to walk back; nil when respawnLeft or dist is unknown).
function PushRules.RespawnBeforeBack(respawnLeft, dist, speed)
	if type(respawnLeft) ~= "number" or type(dist) ~= "number" then
		return false, nil
	end
	local back = dist / math.max(100, speed or 300)
	return respawnLeft < back + PushRules.RAX_FINISH_SECONDS, back
end

-- The walk home ends out of danger (#87, the maintainer's decision of 2026-12-30, D1: "holding the desire to walk back
-- past half of the map seems not right"; leaving means off their high ground and outside enemy tower reach plus a
-- margin, not the river line; the 25 s cap stays). Off their high ground: farther than WINDOW_END_DEEP_RADIUS from their
-- Ancient (their T3 ring and its ramps, the in-base read of PushRules.WindowEndWithdraw), read where the bot is now.
-- Outside tower reach: no enemy tower within WINDOW_END_TOWER_RANGE (reach 700 + margin 600, the walk's own towerNear
-- read, so tower and safe never disagree). ancientDist: to their Ancient (nil or below 0: not read); towerDist: to the
-- nearest enemy tower within WINDOW_END_TOWER_RANGE (-1: none). Returns safe, why: safe / hg / tower / no-read.
function PushRules.WindowEndSafeSpot(ancientDist, towerDist)
	if type(ancientDist) ~= "number" or ancientDist < 0 then
		return false, "no-read"
	end
	if ancientDist <= PushRules.WINDOW_END_DEEP_RADIUS then
		return false, "hg"
	end
	if type(towerDist) == "number" and towerDist >= 0 and towerDist <= PushRules.WINDOW_END_TOWER_RANGE then
		return false, "tower"
	end
	return true, "safe"
end
-- A safe spot ends the walk only while fewer than WINDOW_END_UNACCOUNTED_MIN of their living heroes are unaccounted for:
-- not seen anywhere in the last WINDOW_END_UNACCOUNTED_SECONDS, a hero never seen counted (the maintainer's "where are
-- the live enemies at?"; #665's dive give-up counts them the same way, 3 and 5 s: one rule once both are on main). With
-- 3 or more of them in the fog the walk keeps the old end, our half (why=unaccounted). s: ancientDist, towerDist
-- (PushRules.WindowEndSafeSpot), unaccounted (nil: not read). Returns safe, why: safe / hg / tower / unaccounted /
-- no-read.
PushRules.WINDOW_END_UNACCOUNTED_MIN = 3
PushRules.WINDOW_END_UNACCOUNTED_SECONDS = 5
-- Out of danger also needs no enemy-hero edge at the bot (#87 D1 of 2026-12-30, "out of danger"; headless games 328 /
-- 329, build a780b37: `window-end-safe walk=- walked=0.0` with the fight on the bot, 328 t=1952 Magnus at the end of a
-- lost fight, `enemies1200=9` 3 s later, dead at t=1961; 329 t=3405 Largo alone at alive=3/5, dead at t=3413). The read
-- is farm's own one for its enemy-half withdraw (mode_farm_generic.lua EnemyHalfWithdrawWhy, why=outnumbered): their
-- heroes last seen within WINDOW_END_EDGE_RADIUS of the bot in the last WINDOW_END_UNACCOUNTED_SECONDS (Fu.
-- GetLastSeenEnemiesNearLoc's 5 s) against our heroes within WINDOW_END_EDGE_ALLIES_RADIUS, the bot counted. More of
-- theirs than ours there: not safe (why=enemies). The same read, so a safe stop is never one farm walks home at once as
-- outnumbered. Choices of that code, not game data.
PushRules.WINDOW_END_EDGE_RADIUS = 2500
PushRules.WINDOW_END_EDGE_ALLIES_RADIUS = 1600
-- enemiesNear, alliesNear (the bot counted; nil: not read). Returns edge (true: more of theirs, not safe).
function PushRules.WindowEndEdge(enemiesNear, alliesNear)
	if type(enemiesNear) ~= "number" or type(alliesNear) ~= "number" then
		return false
	end
	return enemiesNear > math.max(1, alliesNear)
end
-- s: ancientDist, towerDist, unaccounted, enemiesNear, alliesNear (PushRules.WindowEndEdge; nil: not read, no edge).
-- Returns safe, why: safe / hg / tower / unaccounted / enemies / no-read.
function PushRules.WindowEndSafe(s)
	local spot, why = PushRules.WindowEndSafeSpot(s.ancientDist, s.towerDist)
	if not spot then
		return false, why
	end
	if type(s.unaccounted) ~= "number" then
		return false, "no-read"
	end
	if s.unaccounted >= PushRules.WINDOW_END_UNACCOUNTED_MIN then
		return false, "unaccounted"
	end
	if PushRules.WindowEndEdge(s.enemiesNear, s.alliesNear) then
		return false, "enemies"
	end
	return true, "safe"
end
-- Their living heroes unaccounted for (PushRules.WindowEndSafe). sinceSeen: one entry per living enemy, the seconds since
-- it was last seen anywhere (false: never seen; push.lua reads GetHeroLastSeenInfo). Returns the count.
function PushRules.WindowEndUnaccounted(sinceSeen)
	local count = 0
	for _, since in ipairs(sinceSeen or {}) do
		if type(since) ~= "number" or since > PushRules.WINDOW_END_UNACCOUNTED_SECONDS then
			count = count + 1
		end
	end
	return count
end
-- The no-return guard (#87 D1 of 2026-12-30: "after leaving, only a push back onto the same target stays capped until
-- the existing group reads allow it"). It arms for the rest of that window end (the 25 s the walk had; it lapses with
-- them) when a running walk ends on safe, on our half (the old end, kept with 3+ unaccounted) or on a new window (their
-- respawn comes late enough to walk back and finish, PushRules.RespawnBeforeBack; when their first dead hero is back
-- that read moves to the next one's longer timer, so the window can win a tick later), and when the first answer after
-- the end is safe (out of danger already, no walk). A stay (allies, join, fight-wins, finishing, strength-go,
-- outnumber) does not arm it. Returns arm.
local WINDOW_END_NO_RETURN_BY = { safe = true, ["our-half"] = true, window = true }
function PushRules.WindowEndNoReturnArms(prevActive, withdraw, why)
	if withdraw or not WINDOW_END_NO_RETURN_BY[why] then
		return false
	end
	return prevActive == true or why == "safe"
end
-- The guard lifts on the group reads the walk's stays use: WINDOW_END_WITHDRAW_ALLIES of our heroes within
-- WINDOW_END_FIGHT_RADIUS (1200) now, the bot counted, and not fewer of ours alive (allies); a group push asked with that
-- many joiners (join); the strength push's close-out (strength-go); or the base close-out's count
-- (PushRules.CloseOutHolds: a barracks of theirs down, 3 or fewer of theirs alive and more of ours; outnumber). Their
-- heroes back within WINDOW_END_RESPAWN_SOON count as alive (PushRules.WindowEndEnemies). Not out of a losing fight.
-- s: near (our heroes within 1200, the bot counted), joiners, alliesAlive, enemiesAlive, respawnSoon, closeOut, raxDown,
-- towersUp, losing. Returns lifts, why (allies / join / strength-go / outnumber; nil while it holds).
function PushRules.WindowEndNoReturnLifts(s)
	if s.losing then
		return false, nil
	end
	local enemies = PushRules.WindowEndEnemies(s)
	local notFewer = s.alliesAlive == nil or enemies == nil or s.alliesAlive >= enemies
	if (s.near or 1) >= PushRules.WINDOW_END_WITHDRAW_ALLIES and notFewer then
		return true, "allies"
	end
	if (s.joiners or 0) >= PushRules.WINDOW_END_WITHDRAW_ALLIES and notFewer then
		return true, "join"
	end
	if s.closeOut then
		return true, "strength-go"
	end
	if
		PushRules.CloseOutHolds({ raxDown = s.raxDown, ours = s.alliesAlive, theirs = enemies, towersUp = s.towersUp })
	then
		return true, "outnumber"
	end
	return false, nil
end
-- The push desire under the walk home and the guard (push.lua Push.GetPushDesire): at most WINDOW_END_PUSH_CAP while
-- the walk runs (every lane, as before; farm's walk at 0.7 outranks it), and WINDOW_END_NO_RETURN_DESIRE on the guarded
-- lane (noReturnLane), walk or not; the other lanes are free. Not during a high-ground pull-out (it walks home on its
-- own). Returns desire, capped.
-- WINDOW_END_NO_RETURN_DESIRE (#87 D1 of 2026-12-30, "a lone bot leaves at once"): after the walk ends nothing else
-- outranks a push of 0.25, so the capped push stayed the bot's mode and walked it back onto the same lane. Headless game
-- 328 t=2888-2902 (build a780b37): Techies' `window-end-no-return state=capped lane=3 desire=0.55 cap=0.25`, then
-- `lock-capped lane=3 desire=0.15` and `step=fallback-attack-move lane=3` (PushThink on lane 3 with allies=0); dead at
-- t=2902 alone against 4. Wisp and Magnus: `[SHy-STUCK] mode=push_tower_bot/0.28` and `/0.17` in that time. So the
-- guarded lane gets no push desire at all until the guard lifts.
PushRules.WINDOW_END_NO_RETURN_DESIRE = 0
function PushRules.WindowEndPushCap(desire, walking, noReturnLane, lane, pullOut)
	if pullOut then
		return desire, false
	end
	if noReturnLane ~= nil and noReturnLane == lane then
		if desire > PushRules.WINDOW_END_NO_RETURN_DESIRE then
			return PushRules.WINDOW_END_NO_RETURN_DESIRE, true
		end
		return desire, false
	end
	if walking and desire > PushRules.WINDOW_END_PUSH_CAP then
		return PushRules.WINDOW_END_PUSH_CAP, true
	end
	return desire, false
end
-- The guard's lane: the lane the bot pushed (push.lua bot._pushThinkLane), when it thought on it within
-- WINDOW_END_LANE_SECONDS before the window end (farm reads it the same way, FarmRules.HOME_TOWER_LANE_SECONDS).
-- Returns the lane or nil.
PushRules.WINDOW_END_LANE_SECONDS = 15
function PushRules.WindowEndLane(lane, thinkAt, endAt)
	if lane == nil or type(thinkAt) ~= "number" or type(endAt) ~= "number" then
		return nil
	end
	if thinkAt < endAt - PushRules.WINDOW_END_LANE_SECONDS then
		return nil
	end
	return lane
end

-- A walk home ends on the base close-out (why=outnumber) only once its count held WINDOW_END_CLOSE_OUT_HOLD seconds (#87
-- item 199, game 251 t=2965: `window-end-stay why=outnumber ours=5 theirs=3` for three walking bots, theirs=4 again a
-- second later; an enemy who has just bought back is for a moment neither alive nor coming back. The walk went on with a
-- new goal). A first answer (no walk running) applies at once. prev: the last answer { active =, why = }; since: when
-- this run of outnumber answers began (nil: none). Returns withdraw, why, since. The seconds are a choice.
PushRules.WINDOW_END_CLOSE_OUT_HOLD = 1.5
function PushRules.CloseOutSettled(prev, now, withdraw, why, since)
	if withdraw or why ~= "outnumber" then
		return withdraw, why, nil
	end
	since = since or now
	if prev ~= nil and prev.active and now - since < PushRules.WINDOW_END_CLOSE_OUT_HOLD then
		return true, prev.why, since
	end
	return withdraw, why, since
end

-- The Aegis window's losing-fight exit (#12, maintainer decision 2026-12-13: "the recommendation for back off when no
-- enemy team died lgtm"; game 133 t=2194-2304: the Radiant Aegis window after Roshan won one fight (Keeper died at
-- t=2230), stayed, and lost five heroes in 50s). The team leaves the window and backs off together when two of the
-- group are under LOSING_HURT_HP, or the group's average HP is under LOSING_AVG_HP, and no enemy hero died in the last
-- LOSING_DEATH_SECONDS (an enemy death keeps the window: the fight is being won). The window-end walk then runs
-- without its allies / fight-wins stays (s.losing in WindowEndWithdraw). hps: HP ratios of the group's living heroes;
-- lastEnemyDeathAge: seconds since an enemy hero died (nil: none seen).
-- Returns losing, hurtCount, averageHp. Numbers are choices (the maintainer's "about 35%" / "about 55%").
PushRules.LOSING_HURT_HP = 0.35
PushRules.LOSING_HURT_COUNT = 2
PushRules.LOSING_AVG_HP = 0.55
PushRules.LOSING_DEATH_SECONDS = 5
function PushRules.LosingFight(hps, lastEnemyDeathAge)
	local count, sum, hurt = 0, 0, 0
	for _, hp in ipairs(hps or {}) do
		count = count + 1
		sum = sum + hp
		if hp < PushRules.LOSING_HURT_HP then
			hurt = hurt + 1
		end
	end
	if count == 0 then
		return false, 0, 1
	end
	local average = sum / count
	if lastEnemyDeathAge ~= nil and lastEnemyDeathAge <= PushRules.LOSING_DEATH_SECONDS then
		return false, hurt, average
	end
	return hurt >= PushRules.LOSING_HURT_COUNT or average < PushRules.LOSING_AVG_HP, hurt, average
end

-- Why an advantage window ended (push.lua ReadAdvantage), for the advantage-end line and for the walk home after it: the
-- walk reads "respawn" and "losing-fight". s: base (enemies or creeps in our base), why (what the reads answered), hgSkip
-- (that answer is the high-ground check of a dead2 / dead3 window), was (the window's own reason), aegisHeld, ourDeaths
-- (AdvantageLostToOurDeaths), buyback.
-- A lost fight keeps its name since game 254: until then every one of the 62 losing-fight exits in the logs was stored as
-- respawn, our-deaths or buyback, so the group never took the walk home that exit is for (game 254 t=1986: three of four
-- stayed at Radiant's mid tier 2 and died there within 3 s).
function PushRules.WindowEndReason(s)
	if s.base then
		return "base-threat"
	end
	if s.why == "aegis-hg" or s.why == "losing-fight" or s.hgSkip then
		return s.why
	end
	if string.find(s.was or "", "aegis", 1, true) and not s.aegisHeld then
		return "aegis-gone"
	end
	if s.ourDeaths then
		-- The enemy dead still open a window with all of ours alive: our deaths ended it, not their respawn (#324 game 100
		-- t=1732: advantage-end why=respawn with alive=3/2).
		return "our-deaths"
	end
	if s.buyback then
		return "buyback"
	end
	-- A kept window (Push.AdvantageKeep) whose lead, Ancient or heroes at it went.
	return s.was == "keep" and "keep-lost" or "respawn"
end

-- The walk home outbids attack mode (#12, game 132 t=1754-1769): farm's window-end walk ran at
-- WINDOW_END_WITHDRAW_DESIRE (0.7), and attack mode (0.71-0.95) kept the bots at Dire's mid T2: Shadow Demon tanked the
-- tower for 8s (0.99 -> 0.47), Visage died there. Their attack mode is Valve's (they are not on
-- Utils.BuggyHeroesDueToValveTooLazy), so its desire can't be capped from Lua: the walk has to outbid it. Once attack
-- is the active mode at or above the walk's desire, the walk is held at WINDOW_END_OVER_ATTACK (above attack's 0.95)
-- for the rest of that window end. Retreat's hard retreat only fires out of attack / roam / team roam, so while the walk
-- holds only the creep-low retreat (0.98, under 25% HP) beats it: a bot an enemy hero hit in the last second under
-- WINDOW_END_HELD_HURT_HP (s.hurt) gets the walk's own desire back, so retreat's ordinary desires (0.9) take it. The latch is needed because
-- attack's desire can't be read while farm is the active mode (without it the two would swap every think). The
-- fight-wins stay (WindowEndWithdraw) still ends the walk. s: base (the walk's desire), attackActive (attack is the
-- active mode), attackDesire (the active mode's desire), held (latched for this window end).
-- Returns desire, held, why: over-attack (latched now) / held / hurt / base.
-- While held, farm's HP fade runs over WINDOW_END_HELD_FADE_LOW..HIGH instead of 0.2..0.45, so the walk does not fall
-- back under attack at 0.44 HP (the creep-low retreat takes a bot under 0.25). Numbers are choices, not game data.
PushRules.WINDOW_END_OVER_ATTACK = 0.96
PushRules.WINDOW_END_HELD_FADE_LOW = 0.2
PushRules.WINDOW_END_HELD_FADE_HIGH = 0.3
PushRules.WINDOW_END_HELD_HURT_HP = 0.6
function PushRules.WindowEndHold(s)
	if s.hurt then
		return s.base, s.held == true, "hurt"
	end
	if s.held then
		return PushRules.WINDOW_END_OVER_ATTACK, true, "held"
	end
	if s.attackActive and (s.attackDesire or 0) >= (s.base or 0) then
		return PushRules.WINDOW_END_OVER_ATTACK, true, "over-attack"
	end
	return s.base, false, "base"
end

-- The pull-out of a lone bot when its high-ground gather ends without the group's "go" (#12, game 101 t=1916-1940:
-- Death Prophet stayed near the mid gather spot after the window ended and died there 1v5). push.lua
-- Push.HgGatherEnded. s: alliesNear (our heroes within 1600 of the bot, itself included), spotDist (bot to the gather
-- spot), gaveUp (the gather timed out), windowOn (the advantage window still runs), windowWasOn (one ran when it last
-- gathered: a gather of an all-alive push has none, and its end, e.g. the team's pick moving to another lane, is no
-- pull), enemiesAlive (now) and enemiesAliveAtStart (when it last gathered).
-- Returns pull, why: window-end / respawn / gave-up, or allies / far / none.
PushRules.HG_PULL_OUT_SECONDS = 10
PushRules.HG_PULL_OUT_DESIRE = 0.8
PushRules.HG_PULL_OUT_SPOT = 3000
function PushRules.HgPullOut(s)
	if (s.alliesNear or 1) > 1 then
		return false, "allies"
	end
	if (s.spotDist or 0) > PushRules.HG_PULL_OUT_SPOT then
		return false, "far"
	end
	if s.gaveUp then
		return true, "gave-up"
	end
	if s.windowWasOn and not s.windowOn then
		return true, "window-end"
	end
	if s.enemiesAliveAtStart ~= nil and (s.enemiesAlive or 0) > s.enemiesAliveAtStart then
		return true, "respawn"
	end
	return false, "none"
end

-- The push gate for a bot with no ally within 1600 while 3+ enemies are alive (#12, game 085 35:17-35:56: bots that
-- reached the top push one after another each counted as "alone" and went back to farm: `push-gate why=alone` from
-- Phoenix, Shadow Fiend, Ringmaster and Sniper while the others pushed top).
--   s.alliesNear: allies within 1600 (itself included); s.enemiesAlive; s.enemiesNear: enemy heroes within 1600
--   s.window: an advantage window, or a joiner of an all-alive group push (as before: it may come alone)
--   s.group: other allies on this lane's push: within 3000 of its front, or in its push mode within 6000 of it
--   s.joinAge: seconds this bot has been walking to that group
-- Returns "pass" (not alone), "window", "join" (walk to the group: push-gate why=alone-join) or "drop", and why.
PushRules.ALONE_JOIN_MAX_SECONDS = 45
function PushRules.AloneGate(s)
	if (s.alliesNear or 1) > 1 or (s.enemiesAlive or 5) < 3 then
		return "pass", "not-alone"
	end
	local enemiesNear = s.enemiesNear or 0
	if s.window and enemiesNear == 0 then
		return "window", "window"
	end
	if enemiesNear > 0 then
		return "drop", "alone"
	end
	if (s.group or 0) >= 2 then
		if (s.joinAge or 0) > PushRules.ALONE_JOIN_MAX_SECONDS then
			return "drop", "join-timeout"
		end
		return "join", "alone-join"
	end
	return "drop", "alone"
end

-- No heal-trip TP while a wipe or dead3 window runs (#12, game 102 t=1805: `heal-trip hp=0.29 foes=0` took Death
-- Prophet from their T4s to our fountain in a wipe window with 20s of respawn left, and three heroes took the T4s
-- without her). s:
--   why          the advantage window's why (Push.AdvantageWindow; nil: no window). "wipe" / "dead3" with or without
--                "+aegis".
--   left         seconds until the first dead enemy respawns (nil: unknown)
--   enemiesNear  enemy heroes within 1600 of the bot;  alliesNear  allied heroes within 1600 (itself not counted)
--   dead         enemy heroes dead now (nil: unknown). Game 103 t=1916-1927: Sniper's trip was held `why=dead3`, then
--                the window's why turned to dead2 once one respawn fell under 20s (KillWindow.DeadCounts), and at
--                t=1927 he took `tpscroll why=heal-trip` at 0.42 with no foe near while the team hit the T4. Three
--                dead hold whatever the why says.
--   baseTarget   the window's target is a T4 or the Ancient (Push.WindowT4 / Push.WindowFort): held too ("base").
--   aegisHolder  this bot holds the Aegis in the window: held ("aegis"; it respawns where it falls).
--   groupNear    (game 104 fix 3) our heroes within 3000 of the bot or near the window's target / lane front (nil: not
--                read). In a wipe, dead3 or base window a bot that walked away from the group still counts them: it
--                walks back instead of going home (game 104: Earth Spirit 30:43 hp=0.32 and Death Prophet 33:43 TP'd
--                home from T4 windows with `allies=0`, DP after `heal-trip-release why=alone`).
--   lowHp, hp    (game 104 fix 3) the trip's HP reason and the bot's HP ratio. A trip for mana only (lowHp false) in a
--                wipe, dead3 or base window is held while hp is HEAL_TRIP_MANA_HP or more, wherever the allies are
--                ("mana"; game 104 31:05: Sniper TP'd home at hp=0.60 mana=0.19 from a dead3 window). nil: as before.
--   aegisLeft    (game 107 fix A.3) seconds until our Aegis expires (PushRules.AegisLeft; nil: the window's why has no
--                Aegis, or unknown). A base or Aegis window does not end on one enemy's respawn (25:45: Death Prophet's
--                trip went `window-short` on a 9s respawn in an Aegis window on their T4, 194s of Aegis left): for
--                kind base / aegis the window's end is the Aegis's, when given.
--   retreatTpHeld (game 107 fix A.3) the low-HP retreat TP of this bot is held now (bot._retreatTpHeldUntil,
--                PushRules.RetreatTpHold): the heal trip is held too while no enemy hero is near ("retreat-held"; the
--                same second, at 25:45, `retreat-tp-hold` stayed and the heal-trip TP went home).
-- Returns hold (true: no heal trip, the bot walks out of tower range instead) and why (the release reason when false).
-- HEAL_TRIP_HOLD_LEFT: under this many seconds of window the trip goes (a choice: about a TP channel and a walk back).
PushRules.HEAL_TRIP_HOLD_LEFT = 10
PushRules.HEAL_TRIP_MANA_HP = 0.5
function PushRules.HealTripHold(s)
	if s == nil or type(s.why) ~= "string" then
		return false, "no-window"
	end
	local kind = string.match(s.why, "^(%a+%d?)")
	if kind ~= "wipe" and kind ~= "dead3" then
		if (s.dead or 0) >= 3 then
			kind = "dead3"
		elseif s.baseTarget then
			kind = "base"
		elseif s.aegisHolder then
			kind = "aegis"
		else
			return false, "window-" .. tostring(kind)
		end
	end
	if kind ~= "aegis" and s.lowHp == false and (s.hp or 0) >= PushRules.HEAL_TRIP_MANA_HP then
		return true, "mana"
	end
	if (s.enemiesNear or 0) > 0 then
		return false, "enemy-near"
	end
	if s.retreatTpHeld then
		return true, "retreat-held"
	end
	local allies = s.alliesNear or 0
	if kind ~= "aegis" and s.groupNear ~= nil then
		allies = math.max(allies, s.groupNear)
	end
	if allies < 1 then
		return false, "alone"
	end
	local left = s.left
	if (kind == "base" or kind == "aegis") and s.aegisLeft ~= nil then
		left = s.aegisLeft
	end
	if left ~= nil and left < PushRules.HEAL_TRIP_HOLD_LEFT then
		return false, "window-short"
	end
	return true, kind
end

-- Seconds until an Aegis taken at Roshan's kill expires (game 107 fix A.3). Valve datafeed itemdata item_id=117
-- (item_aegis): disappear_time 300, disappear_time_turbo 240. killAt: Roshan's last kill on the DotaTime() clock
-- (Fu.GetRoshanKillTime, 0: never); now: DotaTime(). nil when there was no kill or the Aegis is gone.
PushRules.AEGIS_SECONDS = 300
PushRules.AEGIS_SECONDS_TURBO = 240
function PushRules.AegisLeft(killAt, now, turbo)
	if killAt == nil or killAt <= 0 then
		return nil
	end
	local left = (turbo and PushRules.AEGIS_SECONDS_TURBO or PushRules.AEGIS_SECONDS) - (now - killAt)
	if left <= 0 then
		return nil
	end
	return left
end

-- The own-HP floor of a bot whose heal trip was held in a wipe window (PushRules.HealTripHold): its push is not capped
-- above this, so it stays at the push and its tower step-out keeps it out of the T4's reach instead of the retreat
-- walking it home (game 102 t=1802: `lock-capped ... adv=wipe hp=0.28 src=own-hp`). A choice, not game data.
-- HEAL_TRIP_HELD_HP_ALIVE (game 104 fix 3): the same in a dead3 or base window, where enemies are alive: higher. Game 104
-- 30:41-30:43: Earth Spirit at 0.27-0.32 was `lock-capped src=own-hp` in a T4 window, the retreat walked him away from
-- the group and the trip went.
PushRules.HEAL_TRIP_HELD_HP = 0.2
PushRules.HEAL_TRIP_HELD_HP_ALIVE = 0.25
function PushRules.HealTripHeldHp(wipe)
	return wipe and PushRules.HEAL_TRIP_HELD_HP or PushRules.HEAL_TRIP_HELD_HP_ALIVE
end

-- The low-HP retreat TP (ability_item_usage_generic.lua `撤退:3`, HP under 0.34) in a window (#12, game 105 fix A.4,
-- t=1933: Death Prophet `tpscroll why=撤退:3 hp=0.20 foes=0 allies=0` while the window had targeted their last T4 since
-- t=1926, dead3). It is held in a wipe or dead3 window (the why, or 3+ enemies dead) or one whose target is a T4 or the
-- Ancient, while no enemy hero is within 1600 and the bot's HP is at least RETREAT_TP_HOLD_HP. s: why (the window's,
-- nil: none), dead, baseTarget, enemiesNear (enemy heroes within 1600), hp. Returns hold, why: wipe | dead3 | base, or
-- no-window | window-<why> | enemy-near | hp. RETREAT_TP_HOLD_HP is also the held bot's push floor
-- (Push.HealTripHeldFloor), so the push keeps it at the hold spot (Push.RetreatTpHeldThink). A choice, not game data.
PushRules.RETREAT_TP_HOLD_HP = 0.15
function PushRules.RetreatTpHold(s)
	if s == nil or type(s.why) ~= "string" then
		return false, "no-window"
	end
	local kind = string.match(s.why, "^(%a+%d?)")
	if kind ~= "wipe" and kind ~= "dead3" then
		if (s.dead or 0) >= 3 then
			kind = "dead3"
		elseif s.baseTarget then
			kind = "base"
		else
			return false, "window-" .. tostring(kind)
		end
	end
	if (s.enemiesNear or 0) > 0 then
		return false, "enemy-near"
	end
	if (s.hp or 0) < PushRules.RETREAT_TP_HOLD_HP then
		return false, "hp"
	end
	return true, kind
end

-- Hit the T4 directly (#12, items 86 and 93; game 102 t=1803-1812: Lina and Dark Willow at the T4 in a wipe window
-- went tower-step-out, gather-act, hit-unit and approach-target in turn, `[SHy-STUCK] moved=121 path=1292`). s:
--   window        an advantage window runs, or no enemy hero is alive (with enemies alive and no window: no change)
--   alliesNear    our other heroes within 1600 (0: a lone bot keeps the push's own lone-bot rules)
--   gatherWait    the bot holds a wait out of the creeps' range (Push.GatherWaitHolding)
--   enemiesNear   enemy heroes within 1600;  isT4  the push's target is a standing T4
--   attackable    the T4 can be attacked (no Glyph, no backdoor protection)
--   distance, attackRange   the bot's distance to the T4 and its attack range
--   towerOnMe     the T4's attack target is the bot, or a tower hit it lately (the caller uses the tower step-out's
--                 window: 4s under 60% HP, else 1s)
--   hp            the bot's HP ratio;  creepHit  creeps hit the bot in the last second
-- Returns hit and why: hit | no-window | alone | wait | enemy-near | not-t4 | closed | far | tower-on-me | hp | creeps.
-- T4_DIRECT_REACH: how far past its attack range the bot walks in to hit (game 102 sniper, t=1745: path 1000-1400
-- against moved 100-240 within this). T4_DIRECT_HP: under it the step-out rules decide (a choice).
PushRules.T4_DIRECT_REACH = 300
PushRules.T4_DIRECT_HP = 0.25
function PushRules.T4DirectHit(s)
	-- s.lowInReach: the T4 is a low tower in reach (PushRules.LowInReach, game 106 fix A.2): no window or ally needed.
	if not s.window and not s.lowInReach then
		return false, "no-window"
	end
	if (s.alliesNear or 0) < 1 and not s.lowInReach then
		return false, "alone"
	end
	if s.gatherWait then
		return false, "wait"
	end
	if (s.enemiesNear or 0) > 0 then
		return false, "enemy-near"
	end
	if not s.isT4 then
		return false, "not-t4"
	end
	if not s.attackable then
		return false, "closed"
	end
	if (s.distance or math.huge) > (s.attackRange or 0) + PushRules.T4_DIRECT_REACH then
		return false, "far"
	end
	if s.towerOnMe then
		return false, "tower-on-me"
	end
	if (s.hp or 0) < PushRules.T4_DIRECT_HP then
		return false, "hp"
	end
	-- Creeps on a hurt bot: the push's creep step (Push.GatherAct) hits or leaves them first.
	if s.creepHit and (s.hp or 0) < 0.5 then
		return false, "creeps"
	end
	return true, "hit"
end

-- The window walk to a far outer tower (#405, game 236 18:28-18:51): Radiant killed four Dire heroes at our bottom T2
-- (`advantage-push lane=3 why=dead3 respawnLeft=27`, `window-lane target=badguys_tower1_bot`) and stood at that T2 for
-- 25 s (`[SHy-STUCK] mode=push_tower_bot moved=0-192`, `window-stay ... creeps=false`). The push walks to our lane front,
-- which was at our own T2, and only goes for a building it can see within 2600 (pickPushTarget, the lane-building
-- step both need Fu.CanBeAttacked, which needs CanBeSeen): a fogged T1 7000 away never became its target. Now, in a
-- window on this lane whose target is a T1 or T2 more than WINDOW_ADVANCE_NEAR away or still unseen, the group walks to
-- it, but only when TowerNoCreepWindowGo says the group would take it on arrival (the rule the no-creep hold uses there),
-- so the walk never ends in a hold under the tower while the dead respawn. Within WINDOW_ADVANCE_NEAR of a tower it can
-- see, the push's own steps run (PushRules.FrontWalkHold keeps them there in a window).
-- WindowAdvanceGate(s), the cheap checks: s.window (a window runs on this lane), s.tier (the target's tower tier, nil:
-- not a tower), s.dist (bot to target), s.seen, s.enemiesNear (enemy heroes within 1600), s.recentlyHit (a hero hit the
-- bot in 3 s), s.creepsOnMe (a creep hit it in the last second), s.hp (HP ratio), s.alliesNear (ours within 1600, the
-- bot counted), s.hasData (the tower values from bots/lib/data/game_values.lua could be read). Returns nil when the
-- walk may go, else why: no-window | not-outer | near | enemies | hit | creeps | low-hp | alone | no-data.
-- WindowAdvance(s): the gate, then PushRules.TowerNoCreepWindowGo(s) (windowLeft, windowDps, heroes, walk, towerHp,
-- towerDps, health, backdoor). Returns act ("walk" or nil), why (the gate's, "no-fit", or "fits") and fallSecs.
-- WINDOW_ADVANCE_NEAR is FRONT_HOLD_RANGE (inside it the front hold keeps the push at the target);
-- WINDOW_ADVANCE_ALLIES is FRONT_HOLD_WINDOW_ALLIES (the hold's own need, so a group that walks in is held there);
-- WINDOW_ADVANCE_HP and WINDOW_ADVANCE_PATH_FACTOR (the walk over the straight line) are choices, not game data.
PushRules.WINDOW_ADVANCE_NEAR = PushRules.FRONT_HOLD_RANGE
PushRules.WINDOW_ADVANCE_ALLIES = PushRules.FRONT_HOLD_WINDOW_ALLIES
PushRules.WINDOW_ADVANCE_HP = 0.4
PushRules.WINDOW_ADVANCE_PATH_FACTOR = 1.2
function PushRules.WindowAdvanceGate(s)
	if not s.window then
		return "no-window"
	end
	if s.tier ~= 1 and s.tier ~= 2 then
		return "not-outer"
	end
	if s.seen and (s.dist or 0) <= PushRules.WINDOW_ADVANCE_NEAR then
		return "near"
	end
	if (s.enemiesNear or 0) > 0 then
		return "enemies"
	end
	if s.recentlyHit then
		return "hit"
	end
	if s.creepsOnMe then
		return "creeps"
	end
	if (s.hp or 0) < PushRules.WINDOW_ADVANCE_HP then
		return "low-hp"
	end
	if (s.alliesNear or 0) < PushRules.WINDOW_ADVANCE_ALLIES then
		return "alone"
	end
	if not s.hasData then
		return "no-data"
	end
	return nil
end
function PushRules.WindowAdvance(s)
	local blocked = PushRules.WindowAdvanceGate(s)
	if blocked ~= nil then
		return nil, blocked, nil
	end
	local go, fallSecs = PushRules.TowerNoCreepWindowGo(s)
	if not go then
		return nil, "no-fit", fallSecs
	end
	return "walk", "fits", fallSecs
end

-- The window's hold drops when the push group can't take its target (#405, game 236 18:28-18:51; maintainer,
-- 2026-12-23: "yes drop if the reading after headcount reassigned will not reach the push target"). The advantage
-- window holds every bot's push at its desire (0.90 for a wipe / dead3) on the window's lane; when no building fits,
-- the window walk (WindowAdvance) skips and the hold kept the team at our lane front, waiting for creeps (game 236: 25 s
-- at our own bottom T2). The group is ours alive and not in a defend mode (the bots that went to defend are out of it);
-- it is read again when its headcount changes (WindowHoldReread). s: tier (the window target's tower tier, nil: not a
-- tower), near (one of the group within WINDOW_ADVANCE_NEAR of the target, seen: the push's own steps take it), group
-- (the headcount), hasData (the tower values from game_values.lua), then TowerNoCreepWindowGo's windowLeft, windowDps,
-- heroes, walk, towerHp, towerDps, health, backdoor, read on the group. Returns dropped, why and fallSecs:
--   not-outer / near / no-data / no-left: no read (the hold stays; T3s, barracks and the Ancient have their own rules);
--   headcount: fewer than WINDOW_ADVANCE_ALLIES in the group (the walk's own need: a smaller group never walks);
--   reach: TowerNoCreepWindowGo says no, the rule the walk and the no-creep hold use (so the hold drops exactly where
--   the walk would skip);
--   fits: the hold stays.
function PushRules.WindowHoldDrop(s)
	if s.tier ~= 1 and s.tier ~= 2 then
		return false, "not-outer", nil
	end
	if s.near then
		return false, "near", nil
	end
	if (s.group or 0) < PushRules.WINDOW_ADVANCE_ALLIES then
		return true, "headcount", nil
	end
	if not s.hasData then
		return false, "no-data", nil
	end
	if s.windowLeft == nil then
		return false, "no-left", nil
	end
	local go, fallSecs = PushRules.TowerNoCreepWindowGo(s)
	if not go then
		return true, "reach", fallSecs
	end
	return false, "fits", fallSecs
end

-- When the window's hold is read again (WindowHoldDrop): h is the team's last read ({ group =, target =, readAt =,
-- dropped =, pending =, pendingSince = }, nil: none yet in this window), group the headcount now, target the window
-- target's name. A first read and a new target read at once; a new headcount reads once it has stayed
-- WINDOW_HOLD_SETTLE seconds (a bot that flips between defend and another mode for a frame does not re-read every
-- think). A dropped hold is also read again every WINDOW_HOLD_DROPPED_REREAD seconds: its inputs move on their own
-- (a wave of ours reaches a T2 and its backdoor goes, the respawn timer of a window that goes on, an unseen tower seen
-- low, the group walks up to it), so one bad read does not end the window for good. A standing hold is the old
-- behaviour and is not read on a timer. Returns reread and since: the time the new headcount was first seen (nil: no
-- new headcount pending); the caller keeps h.pending = group and h.pendingSince = since. Both seconds are choices, not
-- game data.
PushRules.WINDOW_HOLD_SETTLE = 1.5
PushRules.WINDOW_HOLD_DROPPED_REREAD = 3
function PushRules.WindowHoldReread(h, group, target, now)
	if h == nil or h.group == nil or h.target ~= target then
		return true, nil
	end
	if h.dropped and now - (h.readAt or -999) >= PushRules.WINDOW_HOLD_DROPPED_REREAD then
		return true, nil
	end
	if group == h.group then
		return false, nil
	end
	if h.pending ~= group or h.pendingSince == nil then
		return false, now
	end
	return now - h.pendingSince >= PushRules.WINDOW_HOLD_SETTLE, h.pendingSince
end

-- The plain push pick's T4 and #615's T4 rule ("we can go t4 if 4 enemies down and death timer is enough to bring
-- towers down", maintainer 2026-12-28; #327, game 335 t=2889 and t=3323: four Dire bots `base-target-pick
-- goodguys_tower4 why=t4-only` after the mid melee barracks fell, then `t4-direct-hit`, with no t4-take line; the
-- second time one second after the window's own `t4-skip src=window`). The pick's cost never asked the rule there:
-- only the base-first fit and the window's T4 did. s:
--   isT4         the candidate is an enemy T4
--   windowOwn    it is this lane's T4 window target (Push.WindowT4): the window's own gate decided it
--   raxStanding  an enemy barracks stands (the pick line's t4-only / base-first case; with no barracks left the pick
--                is as before: an open question for the maintainer)
--   ruleLoaded   #615's rule is in the build (bots/lib/systems/open_lane.lua)
-- Returns nil when the pick asks the rule, else the pick line's t4rule= text: "-" (not a T4), "window", "no-rax" or
-- "off" (no rule in the build).
function PushRules.PickT4Exempt(s)
	if not s.isT4 then
		return "-"
	end
	if s.windowOwn then
		return "window"
	end
	if not s.raxStanding then
		return "no-rax"
	end
	if not s.ruleLoaded then
		return "off"
	end
	return nil
end

return PushRules
