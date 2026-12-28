-- bots/lib/systems/roshan_rotate_rules.lua (a hurt hitter rotates instead of leaving a short Roshan take, #404).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_muerta" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_rotate_rules")
end

-- Game 132: Roshan's HP as Radiant saw it (spellblock-read / step-out / rosh-leave lines, t=3934-3958).
local GAME_132 = {
	{ 3934, 0.98 },
	{ 3943, 0.94 },
	{ 3948, 0.83 },
	{ 3949, 0.82 },
	{ 3953, 0.68 },
	{ 3954, 0.67 },
	{ 3955, 0.61 },
	{ 3958, 0.57 },
}

-- The track as it stood at time `upTo` (samples up to and including it).
local function trackAt(R, upTo)
	local track = nil
	for _, sample in ipairs(GAME_132) do
		if sample[1] <= upTo then
			track = R.NoteHp(track, sample[1], sample[2])
		end
	end
	return track
end

local function ttkAt(R, now, roshHp)
	return R.TimeToKill(roshHp, R.DropRate(trackAt(R, now), now))
end

T.test("Verdict: game 132's three leavers rotate (no enemy hero near)", function()
	local R = rules()
	local leavers = {
		{ "muerta", 3949, 0.45, 0.82 },
		{ "techies", 3955, 0.38, 0.61 },
		{ "lina", 3958, 0.37, 0.57 },
	}
	for _, case in ipairs(leavers) do
		local name, now, hp, roshHp = case[1], case[2], case[3], case[4]
		local ttk = ttkAt(R, now, roshHp)
		T.ok(ttk ~= nil and ttk < R.TTK_MAX, name .. " has a short time to kill, got " .. tostring(ttk))
		local verdict, why = R.Verdict(hp, roshHp, ttk, 0)
		T.eq(verdict, "rotate", name .. " rotates")
		T.eq(why, "short", name .. " why")
	end
end)

T.test("Verdict: the same hitters leave with an enemy hero near", function()
	local R = rules()
	for _, case in ipairs({ { 3949, 0.45, 0.82 }, { 3955, 0.38, 0.61 }, { 3958, 0.37, 0.57 } }) do
		local ttk = ttkAt(R, case[1], case[3])
		local verdict, why = R.Verdict(case[2], case[3], ttk, 1)
		T.eq(verdict, "leave", "leaves at t=" .. case[1])
		T.eq(why, "foes", "why at t=" .. case[1])
	end
end)

T.test("Verdict: below the danger line a hitter leaves even a short take", function()
	local R = rules()
	local verdict, why = R.Verdict(R.DANGER_HP - 0.01, 0.57, 20, 0)
	T.eq(verdict, "leave", "leaves")
	T.eq(why, "danger", "why")
	T.eq((R.Verdict(R.DANGER_HP, 0.57, 20, 0)), "rotate", "at the line it still rotates")
end)

T.test("Verdict: an unknown or long time to kill leaves; 40% done allows a longer one", function()
	local R = rules()
	T.eq(select(2, R.Verdict(0.4, 0.82, nil, 0)), "no-ttk", "no reading")
	T.eq(select(2, R.Verdict(0.4, 0.82, math.huge, 0)), "slow", "Roshan not losing HP")
	T.eq(select(2, R.Verdict(0.4, 0.82, R.TTK_MAX + 1, 0)), "slow", "above the cap before 40% done")
	T.eq((R.Verdict(0.4, R.DONE_HP, R.TTK_MAX + 1, 0)), "rotate", "40% done: the same time still rotates")
	T.eq(select(2, R.Verdict(0.4, R.DONE_HP, R.TTK_MAX_DONE + 1, 0)), "slow", "even done, a stalled take leaves")
end)

T.test("DropRate: game 132 numbers, window, staleness and a reset", function()
	local R = rules()
	-- t=3949: samples 3943..3949 inside the 8s window: (0.94 - 0.82) / 6 = 0.02 per second.
	T.near(R.DropRate(trackAt(R, 3949), 3949), 0.02, 0.0001, "rate at t=3949")
	T.near(ttkAt(R, 3949, 0.82), 41, 0.5, "about 41s to kill at t=3949")
	-- t=3958: samples 3953..3958 (3948/3949 fell out): (0.68 - 0.57) / 5 = 0.022.
	T.near(R.DropRate(trackAt(R, 3958), 3958), 0.022, 0.0001, "rate at t=3958")
	T.eq(R.DropRate(trackAt(R, 3958), 3958 + R.STALE + 1), nil, "stale track: no rate")
	T.eq(R.LastHp(trackAt(R, 3958), 3958 + R.STALE + 1), nil, "stale track: no HP")
	T.eq(R.LastHp(trackAt(R, 3958), 3960), 0.57, "fresh track: the last HP")
	local one = R.NoteHp(nil, 100, 0.9)
	T.eq(R.DropRate(one, 100), nil, "one sample: no rate")
	local reset = R.NoteHp(R.NoteHp(one, 103, 0.8), 104, 1.0)
	T.eq(#reset, 1, "a new Roshan (HP up) starts a new track")
	local flat = R.NoteHp(R.NoteHp(nil, 0, 1.0), 5, 1.0)
	T.eq(R.TimeToKill(1.0, R.DropRate(flat, 5)), math.huge, "a Roshan nobody hits: no kill")
end)

T.test("Verdict: Muerta at t=3949 still rotates with the track filled every 0.5s, as in game", function()
	local R = rules()
	-- Roshan's HP between the game-132 readings, linear, one sample per 0.5s from t=3934 to t=3949.
	local track = nil
	for i = 0, 30 do
		local now = 3934 + i * 0.5
		local hp
		if now <= 3943 then
			hp = 0.98 - (now - 3934) / 9 * 0.04
		elseif now <= 3948 then
			hp = 0.94 - (now - 3943) / 5 * 0.11
		else
			hp = 0.83 - (now - 3948) * 0.01
		end
		track = R.NoteHp(track, now, hp)
	end
	local ttk = R.TimeToKill(0.82, R.DropRate(track, 3949))
	T.ok(ttk > 45 and ttk < R.TTK_MAX, "about 51s to kill, got " .. tostring(ttk))
	T.eq((R.Verdict(0.45, 0.82, ttk, 0)), "rotate", "rotates")
end)

T.test("CountsInTake: a stepped-out ally counts for 5s after its stamp, then no longer", function()
	local R = rules()
	T.eq(R.GRACE, 5, "grace")
	T.eq(R.CountsInTake(3965, 650, nil), true, "in the pit ring")
	-- Shadow Demon's step-out (t=3963, 3s stamp to 3966), standing 900 from the pit.
	T.eq(R.CountsInTake(3965, 900, 3966), true, "during the stamp")
	T.eq(R.CountsInTake(3971, 900, 3966), true, "5s after it")
	T.eq(R.CountsInTake(3971.1, 900, 3966), false, "after the grace")
	T.eq(R.CountsInTake(3965, R.GRACE_RANGE + 1, 3966), false, "too far from the pit")
	T.eq(R.CountsInTake(3965, 900, nil), false, "outside the ring with no stamp")
end)

-- Game 135, t=1990: all four hitters had stepped out in turn (t=1981-1987), Roshan read -1.00 (unseen) and the take
-- was re-checked as a new one and dropped (`drop why=commit-fit group-hurt`, `nobody-acked`) at Roshan 0.11.
T.test("KeepLastSeen: game 135 t=1990, Roshan last seen 0.11 3s ago keeps the take", function()
	local R = rules()
	T.eq(R.KeepLastSeen(0.11, 3), true, "0.11 seen 3s ago")
	T.eq(R.KeepLastSeen(0.5, 15), true, "the edges keep")
end)

T.test("KeepLastSeen: a reading 20s old, above 50%, or none is the normal re-check", function()
	local R = rules()
	T.eq(R.KeepLastSeen(0.11, 20), false, "0.11 seen 20s ago")
	T.eq(R.KeepLastSeen(0.51, 3), false, "above 50%")
	T.eq(R.KeepLastSeen(nil, 3), false, "never seen")
	T.eq(R.KeepLastSeen(0.11, nil), false, "no age")
	T.eq(R.KeepLastSeen(0.11, -1), false, "a reading from the future")
end)

-- Take turns tanking (#591). Live game on bebd18b, t=2242-2254: Techies stepped out at 761 HP with Roshan's 3s damage
-- 540 (`step-out hp=761 roshDmg3s=540`, need 945) and held out at 794-832 HP (`step-out-hold`, t=2245-2249) while Roshan hit
-- Terrorblade, then Magnus (`rosh-hit-trace hp=868 seen=true target=terrorblade dist=948` at t=2252).
T.test("Healthy: above 1.75x Roshan's 3s damage; unknown damage reads nil", function()
	local R = rules()
	T.eq(R.HEALTHY_FACTOR, 1.75, "the step-out margin")
	T.eq(R.Healthy(761, 540), false, "Techies at the step-out (need 945)")
	T.eq(R.Healthy(946, 540), true, "just over the margin")
	T.eq(R.Healthy(2400, 540), true, "a full Terrorblade")
	T.eq(R.Healthy(761, nil), nil, "no damage reading")
	T.eq(R.Healthy(761, 0), nil, "a zero reading")
end)

T.test("TurnBack: Techies at 868 HP goes back after a second out while Terrorblade tanks", function()
	local R = rules()
	local o = { outFor = 1.2, hp = 868, dmg3s = 540, tankAlly = true, tankHp = 2400, tankDmg3s = 540, foes = 0 }
	T.eq(select(2, R.TurnBack(o)), "back", "back in")
	T.eq(R.TurnBack(o), true, "back in (bool)")
	o.outFor = 0.5
	T.eq(select(2, R.TurnBack(o)), "short", "under a second out")
	o.outFor = 1.2
	o.foes = 1
	T.eq(select(2, R.TurnBack(o)), "foes", "an enemy hero near")
	o.foes = 0
	o.tankAlly = false
	T.eq(select(2, R.TurnBack(o)), "no-tank", "Roshan hits nobody of ours (or this hitter)")
	o.tankAlly = true
	o.tankHp = 700
	T.eq(select(2, R.TurnBack(o)), "tank-hurt", "the tank is under its own margin")
	o.tankDecoy = true
	T.eq(select(2, R.TurnBack(o)), "back", "a hurt illusion or summon tanks: back in")
	o.tankDecoy = nil
	o.tankHp = 2400
	o.hp = 500
	T.eq(select(2, R.TurnBack(o)), "own-low", "under one 3s of hits")
	o.hp = 868
	o.dmg3s = nil
	T.eq(select(2, R.TurnBack(o)), "own-low", "no damage reading for itself")
end)

T.test("NobodyHealthy: the t=2252 take goes on (Terrorblade and Magnus healthy)", function()
	local R = rules()
	local hitters = {
		{ hp = 868, dmg3s = 540 }, -- Techies
		{ hp = 400, dmg3s = 540 }, -- Bloodseeker at 0.22
		{ hp = 2400, dmg3s = 540 }, -- Terrorblade
		{ hp = 2500, dmg3s = 480 }, -- Magnus
	}
	T.eq(R.NobodyHealthy(hitters, 0.41, 20), false, "two healthy tanks")
	T.eq(select(2, R.NobodyHealthy(hitters, 0.41, 20)), "healthy", "why")
end)

T.test("NobodyHealthy: everyone under the margin leaves, unless Roshan is about to die", function()
	local R = rules()
	local hurt = { { hp = 868, dmg3s = 540 }, { hp = 400, dmg3s = 540 }, { hp = 900, dmg3s = 540 } }
	T.eq(R.NobodyHealthy(hurt, 0.41, 20), true, "all hurt, Roshan 41%")
	T.eq(R.NobodyHealthy(hurt, 0.41, nil), true, "all hurt, no time to kill")
	T.eq(select(2, R.NobodyHealthy(hurt, 0.1, 20)), "finishing", "Roshan at 10%")
	T.eq(select(2, R.NobodyHealthy(hurt, 0.3, 6)), "finishing", "6s to kill")
	T.eq(R.FINISH_TTK, 10, "the finish window is 10s (goodnight question 17)")
	T.eq(select(2, R.NobodyHealthy(hurt, 0.3, 10)), "finishing", "10s to kill")
	T.eq(R.NobodyHealthy(hurt, 0.3, 11), true, "11s to kill: the team leaves")
	T.eq(select(2, R.NobodyHealthy({}, 0.41, 20)), "no-hitters", "nobody in the take")
	T.eq(select(2, R.NobodyHealthy(hurt, 0.41, 20, true)), "decoy", "Roshan hits an illusion or a summon")
	hurt[#hurt + 1] = { hp = 900, dmg3s = nil }
	T.eq(R.NobodyHealthy(hurt, 0.41, 20), false, "a hitter with no damage reading counts as healthy")
end)

T.test("TeamLeaveStep: 1.5s of nobody healthy starts a 20s leave, kept to its end", function()
	local R = rules()
	local state, leaving, started = R.TeamLeaveStep(nil, 100, true)
	T.eq(leaving, false, "first reading")
	state, leaving = R.TeamLeaveStep(state, 101, true)
	T.eq(leaving, false, "1s")
	state, leaving, started = R.TeamLeaveStep(state, 101.5, true)
	T.eq(leaving and started, true, "1.5s: starts")
	state, leaving, started = R.TeamLeaveStep(state, 105, false)
	T.eq(leaving, true, "kept while running, whatever the reading")
	T.eq(started, false, "not started again")
	state, leaving = R.TeamLeaveStep(state, 115, false)
	T.eq(leaving, true, "still running at 13.5s (past the old 12s)")
	state, leaving = R.TeamLeaveStep(state, 121.6, false)
	T.eq(leaving, false, "ended after 20s")
	state, leaving = R.TeamLeaveStep(state, 122, true)
	state, leaving = R.TeamLeaveStep(state, 122.5, false)
	state, leaving = R.TeamLeaveStep(state, 123.5, true)
	T.eq(leaving, false, "a healthy reading resets the count")
end)

-- A coming tank (goodnight question 11; game 265 t=1818: Magnus at 95% HP, 4364 from Roshan, in Roshan mode).
T.test("IsComingTank: a healthy ally in Roshan mode within 3000, beyond the take", function()
	local R = rules()
	T.eq(R.IsComingTank(2900, true, 2850, 540, 0.96), true, "Magnus at 2900")
	T.eq(R.IsComingTank(4364, true, 2850, 540, 0.96), false, "Magnus at 4364 (game 265): too far")
	T.eq(R.IsComingTank(1200, true, 2850, 540, 0.96), false, "in the take already (a hitter, not coming)")
	T.eq(R.IsComingTank(2900, false, 2850, 540, 0.96), false, "not in Roshan mode")
	T.eq(R.IsComingTank(2900, true, 900, 540, 0.96), false, "hurt: not a tank")
	T.eq(R.IsComingTank(2900, true, 2850, nil, 0.96), false, "no damage reading")
end)

-- Game 294 t=4994-5000: every Dire hero dropped Roshan (`drop desire=0.00 why=base-threat`, Necrophos 295 from him)
-- and stayed in Roshan mode at desire 0 (`think-hold why=desire0`). At t=5000 Necrophos, walking out at 1695 with
-- 3255 HP against a need of 1207, was named the coming tank (`rosh-wait-tank start tank=necrolyte dist=1695
-- tankHp=3255/1207`). 295 to 1695 in 6 s is about 115 a 0.5 s reading, so the reading before read about 1580.
T.test("LiveAnswer: Roshan mode at desire 0 (a drop) is not a take", function()
	local R = rules()
	T.eq(R.LiveAnswer(true, 0.96), true, "a call")
	T.eq(R.LiveAnswer(true, 0), false, "a drop: the mode still runs at 0")
	T.eq(R.LiveAnswer(true, nil), false, "no reading")
	T.eq(R.LiveAnswer(false, 0.9), false, "another mode")
end)

T.test("IsComingTank: game 294 Necrophos, dropped and walking out, is not a coming tank", function()
	local R = rules()
	local dmg = 1207 / R.HEALTHY_FACTOR
	local coming, why = R.IsComingTank(1695, true, 3255, dmg, 0, 1580, 0.5)
	T.eq(coming, false, "desire 0 (the drop)")
	T.eq(why, "desire0", "why")
	coming, why = R.IsComingTank(1695, true, 3255, dmg, 0.96, 1580, 0.5)
	T.eq(coming, false, "a live answer, but the distance grew by 115 in a reading")
	T.eq(why, "leaving", "why")
	T.eq(R.IsComingTank(1695, true, 3255, dmg, 0.96, 1850, 0.5), true, "the same hero walking in: coming")
	T.eq(R.IsComingTank(1695, true, 3255, dmg, 0.96, 1660, 0.5), true, "a step of 35 out (pathing): still coming")
	T.eq(R.IsComingTank(1695, true, 3255, dmg, 0.96, nil, nil), true, "no earlier reading: counts")
	T.eq(R.IsComingTank(1695, true, 3255, dmg, 0.96, 1400, 3), true, "an earlier reading 3 s old: stale, counts")
end)

T.test("WaitForTank: hurt take with a coming tank waits, at most 15s, never with foes", function()
	local R = rules()
	local wait, why, since = R.WaitForTank(true, 1, 0, nil, 100)
	T.eq(wait, true, "starts")
	T.eq(since, 100, "since")
	wait, why, since = R.WaitForTank(true, 1, 0, since, 115)
	T.eq(wait, true, "15s: still waiting")
	wait, why, since = R.WaitForTank(true, 1, 0, since, 115.5)
	T.eq(why, "cap", "past 15s: the leave goes on")
	wait, why = R.WaitForTank(true, 1, 0, since, 120)
	T.eq(wait, false, "not started again in the same take")
	wait, why, since = R.WaitForTank(false, 1, 0, since, 121)
	T.eq(why, "take-ok", "the take is healthy again")
	T.eq(since, nil, "the wait is cleared")
	T.eq(select(2, R.WaitForTank(true, 1, 1, nil, 130)), "foes", "an enemy near: the leave as before")
	T.eq(select(2, R.WaitForTank(true, 0, 0, nil, 130)), "no-tank", "nobody coming")
end)

-- The glue: RoshanRotate.TakeTurns with the live game's numbers.
local function takeTurnsGame(opts)
	local Stub = T.stub
	local C = Stub.CONSTANTS
	Stub.reset({
		hero = "npc_dota_hero_techies",
		time = 2251,
		allies = {
			"npc_dota_hero_techies",
			"npc_dota_hero_terrorblade",
			"npc_dota_hero_magnataur",
			"npc_dota_hero_bloodseeker",
			"npc_dota_hero_wisp",
		},
	})
	local team = Stub.teams[C.TEAM_RADIANT]
	local techies, tb, magnus = team[1], team[2], team[3]
	local pit = Stub.Vector(2700, -2700, 0)
	local roshan = Stub.newUnit({ name = "npc_dota_roshan", team = C.TEAM_NEUTRAL, loc = pit, maxHp = 20000 })
	roshan._hp = 8200
	roshan._attackTarget = tb
	roshan.GetEstimatedDamageToTarget = function()
		return 540
	end
	techies._loc = Stub.Vector(1753, -3012, 0)
	techies._maxHp, techies._hp = 1812, opts.techiesHp or 868
	tb._loc, tb._maxHp, tb._hp = pit, 3000, opts.tbHp or 2400
	magnus._loc, magnus._maxHp, magnus._hp = pit, 3000, opts.magnusHp or 2500
	for _, unit in ipairs({ techies, tb, magnus }) do
		unit.GetActiveMode = function()
			return C.BOT_MODE_ROSHAN
		end
		-- A live Roshan answer (the team call): a Roshan mode at desire 0 is a drop, not a take (game 294).
		unit.GetActiveModeDesire = function()
			return 0.96
		end
	end
	-- The hold that kept Techies out (another branch's step-out stamp, margin and cap).
	techies._roshStepOutUntil = 2252
	techies._roshStepOutNeed = 945
	techies._roshStepOutCapAt = 2256
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.GetLastSeenEnemiesNearLoc = function()
		return {}
	end
	Fu.Utils.GameStates = Fu.Utils.GameStates or {}
	Fu.Utils.GameStates.roshHandle = roshan
	local RoshanRotate = require(GetScriptDirectory() .. "/lib/systems/roshan_rotate")
	-- A coming tank: Bloodseeker healthy, in Roshan mode, comingDist from the pit.
	local bloodseeker = team[4]
	if opts.comingDist ~= nil then
		bloodseeker._loc = Stub.Vector(2700 - opts.comingDist, -2700, 0)
		bloodseeker._maxHp, bloodseeker._hp = 2500, 2400
		bloodseeker.GetActiveMode = function()
			return C.BOT_MODE_ROSHAN
		end
		bloodseeker.GetActiveModeDesire = function()
			return opts.comingDesire or 0.96
		end
	end
	return {
		Fu = Fu,
		RoshanRotate = RoshanRotate,
		techies = techies,
		tb = tb,
		magnus = magnus,
		bloodseeker = bloodseeker,
		roshan = roshan,
	}
end

local function printedWith(text)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			return line
		end
	end
	return nil
end

T.test("TakeTurns: Techies stepped out goes back a second later while Terrorblade tanks", function()
	local g = takeTurnsGame({})
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "no leave")
	T.ok(g.techies._roshStepOutUntil ~= nil, "still out in the first second")
	T.stub.time = 2252.2
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "no leave")
	T.eq(g.techies._roshStepOutUntil, nil, "step-out stamp ended")
	T.eq(g.techies._roshStepOutNeed, nil, "hold margin ended (no step-out-hold)")
	T.eq(g.techies._roshStepOutCapAt, nil, "hold cap ended")
	T.ok(printedWith("rosh-turn back") ~= nil, "logs rosh-turn back")
	T.ok(printedWith("tank=terrorblade") ~= nil, "names the tank")
	T.eq(g.Fu.ShouldLeaveRoshanFight(g.techies), false, "the take goes on")
end)

T.test("TakeTurns: nobody healthy in the take for 1.5s sends the team out (rosh-team-leave)", function()
	local g = takeTurnsGame({ tbHp = 800, magnusHp = 700 })
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "first reading")
	T.stub.time = 2251.6
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.tb), false, "0.6s in: not yet")
	T.stub.time = 2252.6
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.magnus), true, "1.6s: the team leaves")
	T.ok(printedWith("rosh-team-leave why=nobody-healthy hitters=3") ~= nil, "team line")
	T.eq(g.Fu.ShouldLeaveRoshanFight(g.tb), true, "Terrorblade leaves too")
	T.ok(printedWith("rosh-leave why=nobody-healthy") ~= nil, "per-hero line")
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), true, "Techies leaves with them")
	T.eq(g.techies._roshStepOutNeed, nil, "his hold ended")
	T.stub.time = 2265
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.tb), true, "still off Roshan 12s later")
	T.stub.time = 2273
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.tb), false, "the leave ends after 20s")
end)

-- Headless game 309 t=1447-1449: Sniper 611/645, Techies 667/750 (stepped out), Invoker 486/855 and Roshan's target
-- (855 = 1.75 * 489, his 3s damage to Invoker). The leave waited 1.5s; Invoker died at t=1449.
T.test("Urgent / TeamLeaveStep: Roshan's dying target starts the leave on the first reading", function()
	local R = rules()
	T.eq(R.Urgent(486, 855 / 1.75), true, "Invoker 486 against 489 in 3s: urgent")
	T.eq(R.Urgent(611, 645 / 1.75), false, "Sniper 611 against 369: under need, not dying")
	T.eq(R.Urgent(800, 540), false, "800 against 540 (x1.25 = 675): not urgent")
	T.eq(R.Urgent(486, nil), false, "unknown damage: not urgent")
	local state, leaving, started = R.TeamLeaveStep(nil, 1447.5, true, true)
	T.eq(leaving, true, "leaves on the first nobody-healthy reading")
	T.eq(started, true, "started now")
	T.ok(state.untilAt ~= nil and state.untilAt > 1447.5, "for LEAVE_SECONDS")
	local _, notYet = R.TeamLeaveStep(nil, 1447.5, true, false)
	T.eq(notYet, false, "not urgent: the 1.5s confirm still runs")
	local _, noLeave = R.TeamLeaveStep(nil, 1447.5, false, true)
	T.eq(noLeave, false, "someone healthy: urgent alone starts nothing")
end)

T.test("TakeTurns: game 309, Roshan's dying target sends the team out at the first reading", function()
	local g = takeTurnsGame({ tbHp = 600, magnusHp = 700 })
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.magnus), true, "Terrorblade 600 against 540 in 3s: the team leaves at once")
	local line = printedWith("rosh-team-leave why=nobody-healthy")
	T.ok(line ~= nil and string.find(line, "urgent=yes", 1, true) ~= nil, "the line says urgent=yes")
end)

T.test("TakeTurns: Roshan at 5% keeps the take even with nobody healthy", function()
	local g = takeTurnsGame({ tbHp = 800, magnusHp = 700 })
	g.roshan._hp = 1000
	for _, at in ipairs({ 2251, 2251.6, 2252.2, 2252.8, 2253.4 }) do
		T.stub.time = at
		T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.tb), false, "finishing at " .. at)
	end
end)

T.test("IsHittingRoshan / GetProperTarget: a stepped-out hitter still sees Roshan as its target", function()
	local g = takeTurnsGame({})
	T.eq(g.Fu.IsSteppedOutOfRoshan(g.techies), true, "out, Roshan in sight")
	T.eq(g.Fu.IsHittingRoshan(g.techies), true, "counts as hitting for the Roshan spell rules")
	T.eq(g.Fu.GetProperTarget(g.techies), g.roshan, "the Roshan spell rules see him as botTarget")
	T.eq(g.Fu.IsHittingRoshan(g.tb), false, "in the pit, not attacking, not out: as before")
	T.eq(g.Fu.GetProperTarget(g.tb), nil, "no target: as before")
	T.stub.time = 2252.5
	g.techies._roshStepOutNeed = nil
	T.eq(g.Fu.IsSteppedOutOfRoshan(g.techies), false, "the stamp ran out")
	g.techies._roshRotateUntil = 2254
	g.roshan.CanBeSeen = function()
		return false
	end
	T.eq(g.Fu.IsSteppedOutOfRoshan(g.techies), false, "rotating, but Roshan out of sight")
end)

T.test("TakeTurns: a Terrorblade illusion tanking counts as a tank, whatever its HP", function()
	local g = takeTurnsGame({ tbHp = 800, magnusHp = 700 })
	local illusion = T.stub.newUnit({
		name = "npc_dota_hero_terrorblade",
		team = T.stub.CONSTANTS.TEAM_RADIANT,
		loc = g.roshan._loc,
		hp = 300,
	})
	illusion.IsIllusion = function()
		return true
	end
	g.roshan._attackTarget = illusion
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "first reading")
	T.stub.time = 2252.2
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "no team leave")
	T.eq(g.techies._roshStepOutNeed, nil, "Techies goes back while the illusion tanks")
	T.stub.time = 2253
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.tb), false, "still no team leave 2s on")
	T.ok(printedWith("rosh-team-leave") == nil, "no rosh-team-leave line")
end)

-- rosh-leave-walk (#591, game 261 t=1459: Io stayed ~100 from where the team leave caught her, 198 from Roshan).
T.test("LeaveWalkStep: a hitter in reach logs start, once a second, then out", function()
	local R = rules()
	local walk, step = R.LeaveWalkStep(nil, 1479, 1459, 198)
	T.eq(step, "start", "in reach at the leave: start")
	walk, step = R.LeaveWalkStep(walk, 1479, 1459.5, 190)
	T.eq(step, nil, "nothing within the second")
	walk, step = R.LeaveWalkStep(walk, 1479, 1460, 180)
	T.eq(step, "walk", "a line each second")
	walk, step = R.LeaveWalkStep(walk, 1479, 1460.2, R.ROTATE_OFFSET + 1)
	T.eq(step, "out", "out of reach: one out line")
	walk, step = R.LeaveWalkStep(walk, 1479, 1461.5, 150)
	T.eq(step, nil, "done for this leave")
	walk, step = R.LeaveWalkStep(walk, 1600, 1580, 150)
	T.eq(step, "start", "a new leave starts a new walk")
end)

T.test("LeaveWalkStep: a hitter out of reach at the leave logs nothing; a stuck one stops at the cap", function()
	local R = rules()
	local walk, step = R.LeaveWalkStep(nil, 1479, 1459, 7824)
	T.eq(step, nil, "Terrorblade 7824 away: no walk")
	walk, step = R.LeaveWalkStep(walk, 1479, 1460, 100)
	T.eq(step, nil, "not started later either")
	walk = nil
	local lines, last = 0, nil
	for at = 0, 30 do
		walk, step = R.LeaveWalkStep(walk, 1479, 1459 + at, 198)
		if step ~= nil then
			lines = lines + 1
			last = step
		end
	end
	T.eq(lines, R.WALK_MAX_LINES + 1, "start + walk lines up to the cap, then the cap line")
	T.eq(last, "cap", "ends with the cap line")
end)

T.test("TakeTurns: the team leave prints rosh-leave-walk for a hitter in Roshan's reach", function()
	local g = takeTurnsGame({ tbHp = 800, magnusHp = 700 })
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "first reading")
	T.stub.time = 2252.6
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.magnus), true, "the team leaves")
	local line = printedWith("rosh-leave-walk step=start")
	T.ok(line ~= nil, "start line for Magnus in the pit")
	T.ok(line ~= nil and string.find(line, "magnataur", 1, true) ~= nil, "names Magnus")
	T.ok(line ~= nil and string.find(line, "roshOn=false", 1, true) ~= nil, "Roshan hits Terrorblade, not Magnus")
	g.magnus._loc = T.stub.Vector(2700 - 300, -2700, 0)
	T.stub.time = 2253.7
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.magnus), true, "still leaving")
	line = printedWith("rosh-leave-walk step=walk")
	T.ok(line ~= nil and string.find(line, "moved=300", 1, true) ~= nil, "moved since the last line")
end)

-- Headless game 304 t=2693-2703: Puck reached step=out at 617 from Roshan, started a TP (4.8s left on it), Roshan
-- turned on her and she died with no enemy near. 1450 ~ Roshan's 270 speed * that 4.8s channel + his 150 attack range.
T.test("LeaveHoldsTp: no TP within 1450 of Roshan during a team leave", function()
	local R = rules()
	T.eq(R.LEAVE_NO_TP_RANGE, 1450, "270 * 4.8 + 150 = 1446")
	T.eq(R.LeaveHoldsTp(617), true, "Puck at step=out (617): held")
	T.eq(R.LeaveHoldsTp(1315), true, "where she died, ~1315 from the pit: held")
	T.eq(R.LeaveHoldsTp(1450), true, "at the edge: held")
	T.eq(R.LeaveHoldsTp(1451), false, "past his reach: the TP rule decides")
	T.eq(R.LeaveHoldsTp(nil), false, "no reading: not held")
end)

T.test("TakeTurns: the team leave holds the TP of a hitter near Roshan, not of one further away", function()
	local g = takeTurnsGame({ tbHp = 800, magnusHp = 700 })
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "first reading")
	T.stub.time = 2252.6
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.magnus), true, "the team leaves")
	T.ok(g.magnus._noTpUntil ~= nil and g.magnus._noTpUntil > 2252.6, "Magnus in the pit: no TP")
	local line = printedWith("rosh-leave-no-tp")
	T.ok(line ~= nil and string.find(line, "magnataur", 1, true) ~= nil, "logs the hold for Magnus")
	g.techies._loc = T.stub.Vector(2700 - 1600, -2700, 0)
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), true, "Techies leaves too")
	T.eq(g.techies._noTpUntil, nil, "Techies 1600 from Roshan: his TP is not held")
end)

T.test(
	"TakeTurns: a healthy Bloodseeker coming in Roshan mode 2900 away: the hurt hitters wait out, no leave",
	function()
		local g = takeTurnsGame({ tbHp = 800, magnusHp = 700, comingDist = 2900 })
		T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "first reading")
		local start = printedWith("rosh-wait-tank start tank=bloodseeker dist=2900")
		T.ok(start ~= nil, "wait line names the coming tank")
		T.ok(
			start ~= nil and string.find(start, "desire=0.96 last=-1", 1, true) ~= nil,
			"his desire, no reading before"
		)
		T.ok(printedWith("rosh-wait-tank out") ~= nil, "Techies stands out")
		T.ok(g.techies._roshRotateUntil ~= nil, "Techies has a rotate stamp (walks to the rotate spot)")
		T.stub.time = 2252.6
		T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.magnus), false, "1.6s: no team leave while he comes")
		T.ok((g.magnus._roshRotateUntil or 0) > 2252.6, "Magnus (hurt) stands out too")
		T.ok(printedWith("rosh-team-leave") == nil, "no rosh-team-leave line")
		T.eq(g.RoshanRotate.WaitingForTank(T.stub.CONSTANTS.TEAM_RADIANT, 2252.6), true, "the team waits")
		-- He arrives in the take: the reading counts him as a healthy hitter and the wait ends.
		g.bloodseeker._loc = g.roshan._loc
		T.stub.time = 2253.2
		T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.tb), false, "no leave")
		T.ok(printedWith("rosh-wait-tank end why=healthy") ~= nil, "wait end line: he arrived")
	end
)

T.test("TakeTurns: the coming tank 4364 away (game 265) is too far: the team leaves as before", function()
	local g = takeTurnsGame({ tbHp = 800, magnusHp = 700, comingDist = 4364 })
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "first reading")
	T.stub.time = 2252.6
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.magnus), true, "the team leaves")
	T.ok(printedWith("rosh-wait-tank") == nil, "no wait line")
end)

T.test("TakeTurns: a coming tank, but an enemy hero near the pit: the team leaves as before", function()
	local g = takeTurnsGame({ tbHp = 800, magnusHp = 700, comingDist = 2900 })
	g.Fu.GetLastSeenEnemiesNearLoc = function()
		return { {} }
	end
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "first reading")
	T.stub.time = 2252.6
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.magnus), true, "the team leaves")
	T.ok(printedWith("rosh-wait-tank start") == nil, "no wait")
end)

-- Game 265 t=1815: Techies at 0.32 HP left a 76% Roshan as `rosh-leave why=slow ttk=inf` (nobody hitting while the
-- hitters stood out). During a coming-tank wait the slow / no-ttk leave is a step-out instead.
local function slowTakeGame(comingDist)
	local g = takeTurnsGame({ techiesHp = 580, tbHp = 800, magnusHp = 700, comingDist = comingDist })
	g.roshan._hp = 15200
	return g
end

T.test("ShouldLeaveRoshanFight: Techies at 0.32 HP stays out while a tank comes (no slow / no-ttk leave)", function()
	local g = slowTakeGame(2900)
	for _, at in ipairs({ 2251, 2252, 2253, 2254 }) do
		T.stub.time = at
		T.eq(g.Fu.ShouldLeaveRoshanFight(g.techies), false, "stays in the take at " .. at)
	end
	T.ok(printedWith("rosh-leave why=") == nil, "no rosh-leave line")
	T.ok(printedWith("rosh-team-leave") == nil, "no team leave")
	T.ok((g.techies._roshRotateUntil or 0) > 2254, "stands out of Roshan's reach")
end)

T.test("ShouldLeaveRoshanFight: the same take with nobody coming: Techies leaves (as before)", function()
	local g = slowTakeGame(nil)
	T.eq(g.Fu.ShouldLeaveRoshanFight(g.techies), true, "leaves")
	T.ok(printedWith("rosh-leave why=no-ttk") ~= nil, "the old no-ttk leave")
end)

T.test("TakeTurns: a wait with Roshan out of sight for 2s ends (why=no-reading)", function()
	local g = takeTurnsGame({ tbHp = 800, magnusHp = 700, comingDist = 2900 })
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "the wait starts")
	T.eq(g.RoshanRotate.WaitingForTank(T.stub.CONSTANTS.TEAM_RADIANT, 2251), true, "waiting")
	g.roshan.CanBeSeen = function()
		return false
	end
	T.stub.time = 2253.5
	g.RoshanRotate.TakeTurns(g.Fu, g.techies)
	T.ok(printedWith("rosh-wait-tank end why=no-reading") ~= nil, "end line")
	T.eq(g.RoshanRotate.WaitingForTank(T.stub.CONSTANTS.TEAM_RADIANT, 2253.5), false, "no longer waiting")
end)

T.test("TakeTurns: a coming Bloodseeker at desire 0 (he dropped Roshan) is no tank: the team leaves", function()
	local g = takeTurnsGame({ tbHp = 800, magnusHp = 700, comingDist = 2900, comingDesire = 0 })
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "first reading")
	T.ok(printedWith("rosh-wait-tank start") == nil, "no wait")
	T.ok(printedWith("rosh-wait-tank skip tank=bloodseeker why=desire0 dist=2900") ~= nil, "skip line says why")
	T.stub.time = 2252.6
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.magnus), true, "the team leaves as before")
end)

T.test("TakeTurns: a reading of the coming tank from an earlier take is stale: last=-1, he counts", function()
	local g = takeTurnsGame({ tbHp = 800, magnusHp = 700, comingDist = 2800 })
	g.bloodseeker._roshReadDist, g.bloodseeker._roshReadAt = 1200, 2240
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "first reading")
	local start = printedWith("rosh-wait-tank start tank=bloodseeker dist=2800")
	T.ok(start ~= nil, "the wait starts")
	T.ok(start ~= nil and string.find(start, "last=-1", 1, true) ~= nil, "the 11 s old reading is not shown")
end)

T.test("TakeTurns: a coming Bloodseeker walking away from Roshan is no tank", function()
	local g = takeTurnsGame({ tbHp = 800, magnusHp = 700, comingDist = 1800 })
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.techies), false, "first reading: he counts, the wait starts")
	T.ok(printedWith("rosh-wait-tank start tank=bloodseeker dist=1800") ~= nil, "wait start")
	g.bloodseeker._loc = T.stub.Vector(2700 - 1920, -2700, 0)
	T.stub.time = 2251.6
	T.eq(g.RoshanRotate.TakeTurns(g.Fu, g.magnus), false, "second reading")
	T.ok(printedWith("rosh-wait-tank end why=no-tank") ~= nil, "the wait ends: he walks away")
	T.ok(printedWith("rosh-wait-tank skip tank=bloodseeker why=leaving dist=1920 last=1800") ~= nil, "skip line")
end)

-- Headless game 306 t=2923-2926 with its numbers: Radiant dropped Roshan (0.80) for base-threat, every hero in Roshan
-- mode at desire 0. Magnus (1082 HP, need 1086) had stepped out 560 from him; Io, Sniper and Techies (full HP) were
-- 200-290 from him. The stepped-out Magnus read the take alone and started a team leave (list=magnataur:1082/1086).
T.test("Dropped: a Roshan mode at desire 0 has dropped; another mode has not", function()
	local R = rules()
	T.eq(R.Dropped(true, 0), true, "Roshan mode at 0: dropped")
	T.eq(R.Dropped(true, 0.95), false, "a live answer")
	T.eq(R.Dropped(false, 0), false, "retreat while stepped out: not a drop")
end)

T.test("TakeTurns: game 306, a stepped-out hero of a team that dropped Roshan starts no team leave", function()
	local Stub = T.stub
	local C = Stub.CONSTANTS
	Stub.reset({
		hero = "npc_dota_hero_magnataur",
		time = 2924.5,
		allies = {
			"npc_dota_hero_magnataur",
			"npc_dota_hero_wisp",
			"npc_dota_hero_sniper",
			"npc_dota_hero_techies",
			"npc_dota_hero_invoker",
		},
	})
	local team = Stub.teams[C.TEAM_RADIANT]
	local magnus = team[1]
	local pit = Stub.Vector(2700, -2700, 0)
	local roshan = Stub.newUnit({ name = "npc_dota_roshan", team = C.TEAM_NEUTRAL, loc = pit, maxHp = 20000 })
	roshan._hp = 16000
	roshan._attackTarget = team[2]
	roshan.GetEstimatedDamageToTarget = function()
		return 1086 / 1.75
	end
	magnus._loc, magnus._maxHp, magnus._hp = Stub.Vector(2700 - 560, -2700, 0), 2516, 1082
	magnus._roshRotateUntil = 2928
	for i, dist in ipairs({ 0, 286, 275, 246 }) do
		local unit = team[i]
		if i > 1 then
			unit._loc, unit._maxHp, unit._hp = Stub.Vector(2700 - dist, -2700, 0), 2000, 2000
		end
		unit.GetActiveMode = function()
			return C.BOT_MODE_ROSHAN
		end
		unit.GetActiveModeDesire = function()
			return 0
		end
	end
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.GetLastSeenEnemiesNearLoc = function()
		return {}
	end
	Fu.Utils.GameStates = Fu.Utils.GameStates or {}
	Fu.Utils.GameStates.roshHandle = roshan
	local RoshanRotate = require(GetScriptDirectory() .. "/lib/systems/roshan_rotate")
	for _, at in ipairs({ 2924.5, 2925.1, 2925.7, 2926.3 }) do
		Stub.time = at
		T.eq(RoshanRotate.TakeTurns(Fu, magnus), false, "Magnus at " .. at)
	end
	T.ok(printedWith("rosh-team-leave") == nil, "no team leave (was: list=magnataur:1082/1086)")
	local line = printedWith("rosh-take-off why=desire0")
	T.ok(line ~= nil and string.find(line, "out=yes", 1, true) ~= nil, "Magnus: out of the readings while out")
end)

-- Game 294 t=4994-5001 with its numbers: Puck (1256 HP, need 1386) 1572 from Roshan and Necrophos (3255 HP, need 1207)
-- walking out from 1580 to 1695, both in Roshan mode at desire 0 after the base-threat drop. (Radiant in the stub; the
-- game was Dire.)
T.test("TakeTurns: game 294, the team dropped Roshan: no coming-tank wait and no team leave", function()
	local Stub = T.stub
	local C = Stub.CONSTANTS
	Stub.reset({
		hero = "npc_dota_hero_puck",
		time = 4999.5,
		allies = {
			"npc_dota_hero_puck",
			"npc_dota_hero_necrolyte",
			"npc_dota_hero_bloodseeker",
			"npc_dota_hero_earthshaker",
			"npc_dota_hero_primal_beast",
		},
	})
	local team = Stub.teams[C.TEAM_RADIANT]
	local puck, necro = team[1], team[2]
	local pit = Stub.Vector(-2700, 2300, 0)
	local roshan = Stub.newUnit({ name = "npc_dota_roshan", team = C.TEAM_NEUTRAL, loc = pit, maxHp = 20000 })
	roshan._hp = 16600
	roshan._attackTarget = puck
	roshan.GetEstimatedDamageToTarget = function(_, _, target)
		return target == puck and 1386 / 1.75 or 1207 / 1.75
	end
	puck._loc, puck._maxHp, puck._hp = Stub.Vector(-2700 + 1572, 2300, 0), 1900, 1256
	necro._loc, necro._maxHp, necro._hp = Stub.Vector(-2700 + 1580, 2300, 0), 3600, 3255
	for _, unit in ipairs({ puck, necro }) do
		unit.GetActiveMode = function()
			return C.BOT_MODE_ROSHAN
		end
		unit.GetActiveModeDesire = function()
			return 0
		end
	end
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.GetLastSeenEnemiesNearLoc = function()
		return {}
	end
	Fu.Utils.GameStates = Fu.Utils.GameStates or {}
	Fu.Utils.GameStates.roshHandle = roshan
	local RoshanRotate = require(GetScriptDirectory() .. "/lib/systems/roshan_rotate")
	T.eq(RoshanRotate.TakeTurns(Fu, puck), false, "Puck: no leave")
	T.eq(RoshanRotate.TakeTurns(Fu, necro), false, "Necrophos: no leave")
	necro._loc = Stub.Vector(-2700 + 1695, 2300, 0)
	for _, at in ipairs({ 5000, 5000.6, 5001.2, 5001.8 }) do
		Stub.time = at
		T.eq(RoshanRotate.TakeTurns(Fu, puck), false, "Puck at " .. at)
		T.eq(RoshanRotate.TakeTurns(Fu, necro), false, "Necrophos at " .. at)
	end
	T.ok(printedWith("rosh-wait-tank") == nil, "no coming-tank wait (was: start tank=necrolyte dist=1695)")
	T.ok(printedWith("rosh-team-leave") == nil, "no team leave of a take nobody is in")
	T.eq(RoshanRotate.WaitingForTank(C.TEAM_RADIANT, 5001.8), false, "the team does not wait")
	T.eq(puck._roshRotateUntil, nil, "Puck gets no wait step-out stamp")
	T.ok(printedWith("rosh-take-off why=desire0") ~= nil, "Puck: out of the readings, once")
end)
