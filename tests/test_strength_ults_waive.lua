-- bots/lib/systems/strength_rules.lua: the ults gate's waiver and the close-out (#405, game 242). Numbers are the
-- teams' reads from the [SHy-PUSH] strength-skip / strength-push lines of games 242, 213 and 215.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	local R = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
	R.SetScale(1)
	return R
end

-- The Decide inputs of a mid-game read: nothing to defend, our five alive, two of three core ultimates ready.
local function inputs(over)
	local i = {
		now = 1800,
		teamSize = 5,
		theirSize = 5,
		respawnSoon = 0,
		laning = false,
		baseThreat = false,
		defendPing = false,
		defendDesire = 0,
		aliveUs = 5,
		aliveThem = 5,
		aegis = false,
		ultsReady = 2,
		ultsTotal = 3,
		ultsReadyAll = 2,
	}
	for k, v in pairs(over or {}) do
		i[k] = v
	end
	return i
end

-- Game 242 t=1739: `dire strength-skip why=ults nw=35000/20895 lvl=13.6/9.2 ults=0/3 alive=5/0 aegis=true`.
local G242_1739 =
	{ ourNw = 35000, theirNw = 20895, ourLvl = 13.6, theirLvl = 9.2, ultsReady = 0, aliveThem = 0, aegis = true }
-- Game 242 t=1802: `nw=40600/22845 lvl=14.2/9.8 ults=0/3 alive=4/3 defend=0.32`.
local G242_1802 = {
	ourNw = 40600,
	theirNw = 22845,
	ourLvl = 14.2,
	theirLvl = 9.8,
	ultsReady = 0,
	aliveUs = 4,
	aliveThem = 3,
	defendDesire = 0.32,
}
-- Game 242 t=1221: `nw=21100/14090 lvl=10.0/7.6 ults=0/3 alive=5/5` (nwLead 0.50, lvlLead 2.4: not overwhelming).
local G242_1221 = { ourNw = 21100, theirNw = 14090, ourLvl = 10.0, theirLvl = 7.6, ultsReady = 0 }

T.test("strength ults waiver: an overwhelming lead pushes without the ultimates (game 242 t=1739, t=1802)", function()
	local R = rules()
	local ok, lead = R.Decide(inputs(G242_1739))
	T.eq(ok, true, "t=1739 nwLead 0.68 lvlLead 4.4, ults 0/3, alive 5/0: push")
	T.eq(lead, "nw", "the net worth route")
	local pass, gate, waive = R.UltsGate(inputs(G242_1739), 0.68, 4.4)
	T.eq(pass, true, "gate passes")
	T.eq(gate, "waived", "waived, not ready")
	T.eq(waive, "lead", "by the lead (checked before the dead count)")
	ok = R.Decide(inputs(G242_1802))
	T.eq(ok, true, "t=1802 nwLead 0.78 lvlLead 4.4, ults 0/3, alive 4/3: push")
end)

T.test("strength ults waiver: a normal lead still waits for the ultimates (game 242 t=1221, game 074 Dire)", function()
	local R = rules()
	local ok, why = R.Decide(inputs(G242_1221))
	T.eq(ok, false, "nwLead 0.50 but lvlLead 2.4 with ults 0/3 and all five alive: no push")
	T.eq(why, "ults", "skip reason")
	-- Game 074 Dire (tests/test_strength_rules.lua): 11% and +2.6 levels, 1 of 3 ready.
	ok, why = R.Decide(inputs({ ourNw = 69145, theirNw = 62391, ourLvl = 19.6, theirLvl = 17, ultsReady = 1 }))
	T.eq(ok, false, "game 074 Dire with 1 of 3 ready: no push")
	T.eq(why, "ults", "skip reason")
	-- No net worth read: the lead arm needs it.
	ok, why = R.Decide(inputs({ ourLvl = 15, theirLvl = 11, ultsReady = 0 }))
	T.eq(ok, false, "+4 levels, net worth unknown, ults 0/3: no push")
	T.eq(why, "ults", "skip reason")
end)

T.test("strength ults waiver: three of them dead for a while waives it, the ones back soon do not count", function()
	local R = rules()
	-- Game 242 t=1198: `nw=... nwLead=0.46 lvlLead=2.4 ults=0/3 alive=5/2`.
	local dead3 = { ourNw = 20250, theirNw = 13840, ourLvl = 10.0, theirLvl = 7.6, ultsReady = 0, aliveThem = 2 }
	T.eq(R.DeadLong(inputs(dead3)), 3, "five minus two alive")
	local ok = R.Decide(inputs(dead3))
	T.eq(ok, true, "3 dead, nobody back soon: push without the ultimates")
	local _, gate, waive = R.UltsGate(inputs(dead3), 0.46, 2.4)
	T.eq(gate, "waived", "waived")
	T.eq(waive, "dead", "by the dead count")
	dead3.respawnSoon = 1
	T.eq(R.DeadLong(inputs(dead3)), 2, "one of the three back within 10 s")
	local ok2, why2 = R.Decide(inputs(dead3))
	T.eq(ok2, false, "then two dead for a while: the gate holds")
	T.eq(why2, "ults", "skip reason")
	-- Game 215 t=4950: `alive=5/1`, three of the four dead back within 2-5 s.
	T.eq(R.DeadLong(inputs({ aliveThem = 1, respawnSoon = 3 })), 1, "game 215: one dead for a while")
	T.eq(R.DeadLong(inputs({ aliveThem = 4, respawnSoon = 3 })), 0, "never under 0")
	T.eq(R.DeadLong(inputs({ theirSize = 4, aliveThem = 1 })), 3, "a team of four")
	T.eq(R.DeadLong({ aliveThem = 2 }), 3, "theirSize unset: five")
end)

T.test("strength ults waiver: the gate's own answers and the scale knob", function()
	local R = rules()
	T.eq(select(2, R.UltsGate(inputs({ ultsTotal = 0, ultsReady = 0 }), 0.1, 1)), "no-ults", "no core ultimate learned")
	T.eq(select(2, R.UltsGate(inputs({ ultsReady = 2 }), 0.1, 1)), "ready", "2 of 3 ready")
	T.eq(select(2, R.UltsGate(inputs({ ultsReady = 1 }), 0.39, 5)), "short", "nwLead 0.39: under 0.40")
	T.eq(select(2, R.UltsGate(inputs({ ultsReady = 1 }), 0.4, 3)), "waived", "0.40 and 3 levels: the edges count")
	R.SetScale(1.5)
	local ok, why = R.Decide(inputs(G242_1802))
	T.eq(ok, false, "scale 1.5: the waiver needs 0.60 and 4.5 levels (t=1802 has 4.4)")
	T.eq(why, "ults", "skip reason")
	R.SetScale(1)
end)

T.test("strength ults waiver: the strength-push line's fields", function()
	local R = rules()
	T.eq(
		R.UltsWaiveField(inputs(G242_1739), 0.68, 4.4, "lead"),
		"ultsWaived=yes waive=lead deadLong=5",
		"waived by the lead, all five of them dead"
	)
	T.eq(
		R.UltsWaiveField(inputs({ ultsReady = 2 }), 0.68, 4.4, "lead"),
		"ultsWaived=no waive=- deadLong=0",
		"ultimates ready: not waived"
	)
	T.eq(
		R.UltsWaiveField(inputs({ ultsReady = 0, aliveThem = 2 }), -0.05, 0, "late-even"),
		"ultsWaived=no waive=- deadLong=3",
		"a late-even window never reaches the gate"
	)
end)

T.test("strength close-out: a won game goes on, the game 213 and 215 walks home stay", function()
	local R = rules()
	-- Game 242 t=1796: `advantage-end why=respawn ... alive=4/2`, `respawnSoon=2`; t=1802 nwLead 0.78 lvlLead 4.4.
	local go, why = R.CloseOut(inputs({
		ourNw = 40600,
		theirNw = 22845,
		ourLvl = 14.2,
		theirLvl = 9.8,
		ultsReady = 0,
		aliveUs = 4,
		aliveThem = 2,
		respawnSoon = 2,
	}))
	T.eq(go, true, "game 242 t=1796: close out")
	T.eq(why, "lead", "by the lead (the dead count is 1 with two back soon)")
	-- Ultimates ready do not make a normal lead a close-out (game 213 t=1723: `strength-push why=lead
	-- nw=35965/27085 lvl=13.2/11.8 ults=3/3 alive=5/4 aegis=true`; four died at that T3 at t=1736-1752).
	go, why = R.CloseOut(inputs({
		ourNw = 35965,
		theirNw = 27085,
		ourLvl = 13.2,
		theirLvl = 11.8,
		ultsReady = 3,
		aliveThem = 4,
		aegis = true,
	}))
	T.eq(go, false, "game 213 t=1723: no close-out, the walk home stays")
	T.eq(why, "no-waive", "a lead, but not an overwhelming one")
	-- Game 215 t=4950: `nw=103705/112435 lvl=29.4/28.4 ults=2/3 ultsAll=3/5 alive=5/1`, three back within 2-5 s.
	go, why = R.CloseOut(inputs({
		now = 4950,
		ourNw = 103705,
		theirNw = 112435,
		ourLvl = 29.4,
		theirLvl = 28.4,
		ultsReadyAll = 3,
		aliveThem = 1,
		respawnSoon = 3,
	}))
	T.eq(go, false, "game 215 t=4950: no close-out")
	T.eq(why, "late-even", "no lead: only the late-even push")
	-- Game 215 t=4424 (Radiant): `nw=91160/106705 lvl=27.2/28.4 alive=5/3`.
	go, why = R.CloseOut(inputs({ now = 4424, ourNw = 91160, theirNw = 106705, ourLvl = 27.2, theirLvl = 28.4 }))
	T.eq(go, false, "game 215 t=4424: no close-out")
	T.eq(why, "behind-lvl", "the Decide skip reason")
	-- Something to defend stops it like any push.
	go, why = R.CloseOut(inputs({ ourNw = 40600, theirNw = 22845, ourLvl = 14.2, theirLvl = 9.8, defendDesire = 0.5 }))
	T.eq(go, false, "a lane to defend: no close-out")
	T.eq(why, "defend", "skip reason")
end)
