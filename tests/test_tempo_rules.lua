-- bots/lib/systems/tempo_rules.lua (#12: the lane-front push gate, the early-game anti-dive by tower tier, the Roshan
-- respawn window) and smoke runs of bots/lib/systems/roshan_window.lua and the Roshan kill-time latch on the stub API.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_leshrac" })
	return require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
end

T.test("tempo: the lane-front gate blocks only when the enemies outnumber us there (game 084 43:52)", function()
	local R = rules()
	local function gate(enemies, allies, us, them)
		return { R.LaneFrontBlocks(enemies, allies, us, them) }
	end
	-- Game 084, 43:52-43:59: Leshrac, Weaver and Ringmaster pushing mid with 2 Dire heroes at the wave.
	local g = gate(2, 3, 5, 5)
	T.eq(g[1], false, "2 enemies vs 3 of ours: keep pushing")
	T.eq(g[2], "outnumber", "logged as push-keep")
	g = gate(2, 2, 5, 5)
	T.eq(g[1], false, "2 v 2: keep pushing (equal numbers)")
	g = gate(3, 2, 5, 5)
	T.eq(g[1], true, "3 enemies vs 2: blocked")
	T.eq(g[2], "outnumbered", "reason")
	g = gate(2, 1, 5, 5)
	T.eq(g[1], true, "2 enemies vs a lone pusher: blocked (the old rule's case)")
	g = gate(2, 4, 4, 5)
	T.eq(g[1], true, "fewer of us alive: blocked whatever the front")
	T.eq(g[2], "fewer-alive", "reason")
	g = gate(2, 1, 5, 2)
	T.eq(g[1], false, "game 098 t=3148: 5 alive against 2 at the fort: let the push gather")
	T.eq(g[2], "alive-lead", "logged as push-keep")
	g = gate(3, 0, 5, 3)
	T.eq(g[1], false, "5 against 3 alive: 2 more of us")
	g = gate(3, 1, 5, 4)
	T.eq(g[1], true, "one more alive only: blocked as before")
	g = gate(1, 0, 5, 5)
	T.eq(g[1], false, "one enemy hero: never blocks")
	T.eq(g[2], nil, "no line")
end)

T.test(
	"tempo: early-game dive - the killable / low-target exceptions hold for a tier-1 tower only (game 084)",
	function()
		local R = rules()
		T.eq(R.TowerTier("npc_dota_badguys_tower2_top"), 2, "tier from the name")
		T.eq(R.TowerTier("npc_dota_goodguys_tower1_bot"), 1, "tier 1")
		T.eq(R.TowerTier("npc_dota_badguys_tower4"), 4, "T4")
		T.eq(R.TowerTier("npc_dota_badguys_fort"), nil, "not a tower")
		T.eq(R.TowerTier(nil), nil, "no name")
		-- Game 084, 1:21-1:34: Underlord after the 5% Spirit Bear under Dire's top T2 (killable and low).
		local allowed, why = R.EarlyDiveAllowed(2, true, true)
		T.eq(allowed, false, "T2: no dive even on a killable 5% target")
		T.eq(why, "tower-tier2", "reason")
		allowed, why = R.EarlyDiveAllowed(3, true, false)
		T.eq(allowed, false, "T3 too")
		T.eq(why, "tower-tier2", "reason")
		allowed, why = R.EarlyDiveAllowed(1, true, false)
		T.eq(allowed, true, "T1: a killable target may be chased in")
		T.eq(why, "killable", "reason")
		allowed, why = R.EarlyDiveAllowed(1, false, true)
		T.eq(allowed, true, "T1: a low target with the tower busy")
		T.eq(why, "low-target", "reason")
		allowed, why = R.EarlyDiveAllowed(1, false, false)
		T.eq(allowed, false, "T1: neither: the old anti-dive")
		T.eq(why, "tower", "reason")
		T.eq((R.EarlyDiveAllowed(nil, true, false)), true, "unknown tier: the old rule")
	end
)

T.test("tempo: Roshan respawn phases and the peek interval", function()
	local R = rules()
	T.eq(R.RoshanPhase(nil, false), "never", "no kill yet")
	T.eq(R.RoshanPhase(7 * 60, false), "dead", "under 8 minutes")
	T.eq(R.RoshanPhase(8 * 60, false), "window", "8 minutes: may be up")
	T.eq(R.RoshanPhase(10 * 60 + 59, false), "window", "still in the window")
	T.eq(R.RoshanPhase(11 * 60, false), "up", "11 minutes: surely up")
	T.eq(R.RoshanPhase(4 * 60, true), "window", "turbo: half")
	local function due(over)
		local p =
			{ phase = "window", seen = false, pitVisible = false, tripActive = false, lastTripEnd = nil, now = 100 }
		for k, v in pairs(over or {}) do
			p[k] = v
		end
		return { R.PeekDue(p) }
	end
	T.eq(due()[1], true, "in the window, unseen, no trip yet: go")
	T.eq(due({ phase = "dead" })[2], "phase-dead", "too early")
	T.eq(due({ phase = "up" })[2], "phase-up", "past 11 minutes: counted up anyway")
	T.eq(due({ seen = true })[2], "seen", "already seen")
	T.eq(due({ pitVisible = true })[2], "pit-visible", "a ward or a hero already sees the pit")
	T.eq(due({ tripActive = true })[2], "trip-active", "a trip is running")
	T.eq(due({ lastTripEnd = 50 })[2], "interval", "50s after the last trip")
	T.eq(due({ lastTripEnd = 40 })[1], true, "60s after the last trip: again")
	-- Game 087 35:27: the peek sent the pos 1 away from the base siege.
	T.eq(due({ siege = "strength" })[1], false, "no peek while a strength push runs")
	T.eq(due({ siege = "advantage" })[2], "siege-advantage", "nor in an advantage window")
	T.eq(due({ siege = "their-hg" })[2], "siege-their-hg", "nor with the team on their high ground")
	T.eq(due({ siege = "strength", phase = "dead" })[2], "phase-dead", "the phase is read first")
	-- Game 251 39:46: Io went to look while nobody was on the bottom high ground with eight creeps on it.
	T.eq(due({ siege = R.PeekHomeWhy("open") })[2], "siege-our-base", "an open base entrance comes first")
	T.eq(R.PeekHomeWhy("heroes"), "our-base", "enemy heroes at one of our base entrances")
	T.eq(R.PeekHomeWhy("covered"), nil, "a defender is on it: the look goes on")
	T.eq(R.PeekHomeWhy("no-rim"), nil, "nothing threatens our base")
	T.eq(due({ siege = R.PeekHomeWhy(nil) })[1], true, "no read: as before")
end)

T.test("tempo: the peeker is the nearest healthy support, else the nearest healthy bot", function()
	local R = rules()
	local pick = R.PickPeeker({
		{ id = 1, support = false, dist = 1000, ok = true },
		{ id = 2, support = true, dist = 5000, ok = true },
		{ id = 3, support = true, dist = 3000, ok = false },
		{ id = 4, support = true, dist = 4000, ok = true },
	})
	T.eq(pick.id, 4, "the nearest support that is free")
	pick = R.PickPeeker({
		{ id = 1, support = false, dist = 6000, ok = true },
		{ id = 2, support = true, dist = 1000, ok = false },
		{ id = 3, support = false, dist = 2000, ok = true },
	})
	T.eq(pick.id, 3, "no free support: the nearest free bot")
	T.eq(R.PickPeeker({ { id = 1, support = true, dist = 10, ok = false } }), nil, "nobody free")
end)

T.test("tempo: the Roshan window call - late, all alive, nothing to defend, no lead push", function()
	local R = rules()
	local function call(over)
		local c = {
			roshAlive = true,
			now = 44 * 60,
			aliveUs = 5,
			aliveThem = 5,
			teamSize = 5,
			defendDesire = 0.1,
			defendPing = false,
			baseThreat = false,
			leadPush = false,
			active = false,
		}
		for k, v in pairs(over or {}) do
			c[k] = v
		end
		return { R.RoshanCallOk(c) }
	end
	T.eq(call()[1], true, "game 084 at 44:00 with Roshan up: call")
	T.eq(call({ roshAlive = false })[2], "rosh-dead", "Roshan not known up")
	T.eq(call({ now = 25 * 60 })[2], "early", "before 30:00")
	T.eq(call({ aliveUs = 4 })[2], "alive", "one of ours dead: no new call")
	T.eq(call({ aliveUs = 4, aliveThem = 4, active = true })[1], true, "a running call survives one death (4 v 4)")
	T.eq(call({ aliveUs = 4, aliveThem = 5, active = true })[1], false, "but not fewer than them")
	T.eq(call({ aliveUs = 3, aliveThem = 2, active = true })[2], "alive", "under 4 alive: off")
	T.eq(call({ defendDesire = 0.5 })[2], "defend", "a lane to defend")
	T.eq(call({ defendPing = true })[2], "defend", "a defend ping")
	T.eq(call({ baseThreat = true })[2], "base", "enemies at our base")
	T.eq(call({ leadPush = true })[2], "lead-push", "a team that leads pushes instead")
end)

T.test("roshan window: the team tick runs on the stub API; the kill time is latched on the DotaTime clock", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_leshrac" })
	T.stub.time = 2097
	-- Game 084: GetRoshanKillTime read ~195s ahead of DotaTime().
	_G.GetRoshanKillTime = function()
		return 2292
	end
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	T.eq(Fu.GetRoshanKillTime(), 2097, "the kill is the DotaTime of the first read")
	T.stub.time = 2097 + 300
	T.eq(Fu.GetRoshanKillTime(), 2097, "unchanged raw value: same kill time")
	T.eq(Fu.IsRoshanAlive(), false, "5 minutes after the kill: dead")
	T.stub.time = 2097 + 661
	T.eq(Fu.IsRoshanAlive(), true, "11 minutes after the kill (not 11 minutes after the raw value)")
	local W = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
	T.stub.time = 2097 + 8 * 60 + 5
	local okTick, err = pcall(W._Tick)
	T.ok(okTick, "tick: " .. tostring(err))
	local state = W.State()
	T.eq(state.phase, "window", "8:05 after the kill: the respawn window")
	T.eq(W.Desire(bot, 0), W.Desire(bot, 0), "desire stable within the tick")
	T.eq(type(W.EvenTakeOk(5, 5)), "boolean", "even-take answer")
	T.eq(W.Think(bot) == true or W.Think(bot) == false, true, "think runs")
end)

T.test("roshan window: a human's order ends the walk to look into the pit (game 254 t=2527)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_earthshaker" })
	T.stub.time = 2527
	local W = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local state = W.State()
	state.lastTick, state.tripStart = T.stub.time, 2515
	state.peekerId, state.peekerUnit = bot:GetPlayerID(), bot:GetUnitName()
	T.eq(W.Desire(bot, 0), W.PEEK_DESIRE, "on his way")
	Orders.ForBot = function()
		return { kind = "tormentor" }, {}
	end
	T.eq(W.Desire(bot, 0), 0, "called: the order's desire decides")
	T.eq(state.peekerId, nil, "the look is over")
	T.eq(state.lastTripEnd, 2527, "the next one a trip's time later")
end)

T.test("roshan window: an armed call raises a timer desire to the call strength and lifts the even refusal", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_leshrac" })
	T.stub.time = 44 * 60
	local W = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
	local state = W.State()
	state.armed, state.lastTick = true, T.stub.time
	bot._roshWhy = "timer"
	T.eq(W.Desire(bot, 0.3), W.CALL_DESIRE, "timer at 0.30: raised to the call")
	T.eq(bot._roshWhy, "rosh-window", "reason for the strength push's Roshan first")
	T.eq(W.EvenTakeOk(5, 5), true, "5 v 5 may take Roshan while armed")
	T.eq(W.EvenTakeOk(4, 5), false, "not with fewer of ours")
	bot._roshWhy = "timer+pressure"
	T.eq(W.Desire(bot, 0.3), W.CALL_DESIRE, "#87 timer+pressure: raised too")
	bot._roshWhy = "even(5v5)"
	T.eq(W.Desire(bot, 0), 0, "a refusal stays a refusal")
	bot._roshWhy = "human-invite"
	T.eq(W.Desire(bot, 0.2), 0.2, "a human team's invite is not raised")
	bot._roshWhy = "timer"
	bot._retreatFinalDesire = { d = 0.7, t = T.stub.time }
	T.near(W.Desire(bot, 0.3), 0.68, 0.001, "kept under the bot's retreat")
	bot._retreatFinalDesire = nil
	state.armed = false
	T.eq(W.Desire(bot, 0.3), 0.3, "not armed: unchanged")
end)

T.test(
	"tempo: early-game deep tower - tier 2+ blocks inside its reach, tier 1 and the mid game never (game 087)",
	function()
		local R = rules()
		-- Game 087, 0:26-0:31: Puck harassed Marci past Dire's mid T1 into the mid T2's range and died there.
		T.eq(R.DeepTowerBlocks(2, 800, 700, true), true, "T2 within range + 200")
		T.eq(R.DeepTowerBlocks(3, 899, 700, true), true, "T3 at the edge")
		T.eq(R.DeepTowerBlocks(2, 900, 700, true), false, "just outside range + 200")
		T.eq(R.DeepTowerBlocks(1, 100, 700, true), false, "T1: its own rules (a last hit under it is fine)")
		T.eq(R.DeepTowerBlocks(2, 100, 700, false), false, "after the early game: no block")
		T.eq(R.DeepTowerBlocks(nil, 100, 700, true), false, "not a tower")
		T.eq(R.DeepTowerBlocks(4, 850, nil, true), true, "unknown range: 700")
	end
)

T.test("tempo: lane / farm TP waits while an enemy hero is near us or hits our tower (game 087 11:42)", function()
	local R = rules()
	-- Game 087, 11:42: Zeus TP'd away from mid with foes=1 allies=1.
	T.eq(R.LaneTpBlocked(1, false), true, "one enemy near the bot or an ally")
	T.eq(R.LaneTpBlocked(0, true), true, "enemy heroes on our tower")
	T.eq(R.LaneTpBlocked(0, false), false, "nobody near: the TP goes")
	T.eq(R.LaneTpBlocked(nil, nil), false, "nothing known: the TP goes")
	-- #388, live game 131: Huskar's push TP at 0.21 (push-gate why=alone-join desire=0.21) while the mid T2 fell.
	T.eq(R.PushTpLow(0.21), true, "game 131 Huskar: walks")
	T.eq(R.PushTpLow(0.16), true, "game 130 Visage t=776: walks")
	T.eq(R.PushTpLow(R.PUSH_TP_MIN_DESIRE), false, "at the floor: the TP goes")
	T.eq(R.PushTpLow(0.55), false, "an ordinary push (game 130 average 0.55): the TP goes")
	T.eq(R.PushTpLow(0.78), false, "a strength push: the TP goes")
	T.eq(R.PushTpLow(nil), true, "no desire read: walks")
end)

T.test(
	"tempo: DeepTower.InReach sees an invulnerable T2 behind its T1, not a T1, and only in the early game",
	function()
		local bot = T.stub.reset({ hero = "npc_dota_hero_puck", time = 26 })
		local DeepTower = require(GetScriptDirectory() .. "/lib/systems/deep_tower")
		local enemyTeam = GetOpposingTeam()
		local here = bot:GetLocation()
		T.eq(DeepTower.InReach(here), nil, "no towers: nothing")
		-- Stub towers have attack range 150: the reach is 350.
		T.stub.towers[enemyTeam][TOWER_MID_1] =
			T.stub.newUnit({ name = "npc_dota_badguys_tower1_mid", team = enemyTeam, loc = here, hero = false })
		T.eq(DeepTower.InReach(here), nil, "a T1 is not a deep tower")
		local t2 = T.stub.newUnit({
			name = "npc_dota_badguys_tower2_mid",
			team = enemyTeam,
			loc = here + Vector(300, 0, 0),
			hero = false,
		})
		function t2:IsInvulnerable()
			return true
		end
		T.stub.towers[enemyTeam][TOWER_MID_2] = t2
		local tower, dist = DeepTower.InReach(here)
		T.ok(tower == t2, "the invulnerable T2 is seen")
		T.near(dist, 300, 0.01, "its distance")
		T.eq(DeepTower.InReach(here + Vector(-200, 0, 0)), nil, "500 away: outside the reach")
		T.ok(DeepTower.InReach(here + Vector(-200, 0, 0), here) == t2, "any of the spots counts")
		DeepTower.LogSkip(bot, "harass", tower, dist, nil)
		local lines = 0
		for _, line in ipairs(T.stub.printed) do
			if
				string.find(
					line,
					"skip why=deep-tower tower=badguys_tower2_mid invuln=true dist=300 src=harass",
					1,
					true
				)
			then
				lines = lines + 1
			end
		end
		T.eq(lines, 1, "the skip line")
		T.stub.time = 12 * 60
		T.eq(DeepTower.InReach(here), nil, "12:00: the early game is over")
	end
)
