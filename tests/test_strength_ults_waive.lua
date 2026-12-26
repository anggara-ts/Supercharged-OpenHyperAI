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

-- The base close-out after a buyback (#405 / #558, the maintainer's decision of 2026-12-24 after game 244): with one of
-- their barracks down, 3 or fewer of theirs alive (or back within 10 s) and more of ours, a Roshan call does not end or
-- block a strength window on a base building. Game 244: Dire's mid ranged and melee barracks fell at t=2864 and t=2868;
-- `advantage-start why=dead2 alive=5/3` at t=2876 (Earthshaker and Keeper dead), Earthshaker's buyback the same second,
-- and `strength-end why=roshan-first kind=late-even target=badguys_tower4 front=5/0 alive=5/4` at t=2881.
T.test(
	"strength base close-out: one buyback while we still outnumber keeps the push, 4 of theirs alive does not",
	function()
		local R = rules()
		T.eq(R.DEFAULTS.closeOutMaxAlive, 3, "the maintainer's number: 4 or 5 of theirs alive is the walk home")
		local holds, why = R.CloseOutHolds({ raxDown = 2, ours = 5, theirs = 3 })
		T.eq(holds, true, "game 244 t=2876 before the buyback (5 against 3, two barracks down): keep pushing")
		T.eq(why, "outnumber", "why")
		holds, why = R.CloseOutHolds({ raxDown = 1, ours = 5, theirs = 3 })
		T.eq(holds, true, "three dead and one buyback (5 against 3): keep pushing")
		T.eq(why, "outnumber", "why")
		holds, why = R.CloseOutHolds({ raxDown = 2, ours = 5, theirs = 4 })
		T.eq(holds, false, "game 244 t=2881 as logged (alive=5/4 after Earthshaker's buyback): the old rule")
		T.eq(why, "their-alive", "4 of theirs alive")
		holds, why = R.CloseOutHolds({ raxDown = 2, ours = 5, theirs = 5 })
		T.eq(holds, false, "all five of theirs alive")
		T.eq(why, "their-alive", "why")
		-- The maintainer, 2026-12-26: "when all tower down, 5v4 is okay".
		holds, why = R.CloseOutHolds({ raxDown = 2, ours = 5, theirs = 4, towersUp = 0 })
		T.eq(holds, true, "5 against 4 with no tower of their base left")
		T.eq(why, "towers-down", "why")
		holds, why = R.CloseOutHolds({ raxDown = 2, ours = 5, theirs = 4, towersUp = 1 })
		T.eq(holds, false, "one tower stands: the old rule")
		T.eq(why, "their-alive", "why")
		holds, why = R.CloseOutHolds({ raxDown = 2, ours = 5, theirs = 5, towersUp = 0 })
		T.eq(holds, false, "5 against 5")
		T.eq(why, "not-more", "why")
		holds, why = R.CloseOutHolds({ raxDown = 2, ours = 3, theirs = 3 })
		T.eq(holds, false, "3 against 3: we don't outnumber them")
		T.eq(why, "not-more", "why")
		holds, why = R.CloseOutHolds({ raxDown = 0, ours = 5, theirs = 1 })
		T.eq(holds, false, "no barracks of theirs down: not in their base")
		T.eq(why, "no-rax", "why")
		holds, why = R.CloseOutHolds({ raxDown = 1, ours = 5 })
		T.eq(holds, false, "their alive count not read")
		T.eq(why, "no-read", "why")
		local keep
		keep, why = R.RoshanKeep({ tier = 4, raxDown = 2, ours = 5, theirs = 3 })
		T.eq(keep, true, "a window on their T4 with the close-out on: no Roshan first")
		T.eq(why, "outnumber", "why")
		keep, why = R.RoshanKeep({ tier = 3, raxDown = 2, ours = 5, theirs = 3 })
		T.eq(keep, false, "a window on a T3 elsewhere: the Roshan first as before")
		T.eq(why, "not-base", "why")
		keep, why = R.RoshanKeep({ tier = 4, raxDown = 2, ours = 5, theirs = 4 })
		T.eq(keep, false, "game 244 t=2881: the Roshan first as before")
		T.eq(why, "their-alive", "why")
		keep, why = R.RoshanKeep({ tier = 4, raxDown = 2, ours = 5, theirs = 3, humanRosh = "ping" })
		T.eq(keep, false, "a human pinged Roshan: the whole team goes")
		T.eq(why, "human-rosh", "why")
		keep = R.RoshanKeep({ tier = 4, raxDown = 2, ours = 5, theirs = 3, humanRosh = false })
		T.eq(keep, true, "only bots call it: the push goes on")
	end
)

-- One tower of their base stands (the stub has none).
local function towerUp()
	local enemyTeam = GetOpposingTeam()
	T.stub.towers[enemyTeam][TOWER_BASE_1] =
		T.stub.newUnit({ name = "npc_dota_badguys_tower4", team = enemyTeam, hero = false })
end
-- The team tick on the stub API with a window on their T4 and Roshan up, all five of ours past the Roshan mode's checks
-- (the t=2881 shape above). The stub has no barracks: GetBarracks reads nil, so all six count as down.
local function roshanFirstTick(deadEnemies, humanCall)
	local bot = T.stub.reset({ hero = "npc_dota_hero_bloodseeker", time = 2881 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	require(GetScriptDirectory() .. "/lib/systems/human_orders").TeamRoshCall = function()
		return humanCall or false
	end
	Fu.IsRoshanAlive = function()
		return true
	end
	Fu.GetCurrentRoshanLocation = function()
		return Vector(-2900, 2300, 0)
	end
	Fu.GetLastSeenEnemiesNearLoc = function()
		return {}
	end
	Fu.DoesTeamHaveAegis = function()
		return false
	end
	for slot = 1, 5 do
		GetTeamMember(slot)._roshWhy = "kill-window"
	end
	local enemyTeam = GetOpposingTeam()
	towerUp()
	for slot = 1, deadEnemies do
		T.stub.teams[enemyTeam][slot]._alive = false
	end
	local state = S.State()
	state.active, state.kind, state.lane, state.tier = true, "late-even", 2, 4
	state.target, state.targetName = GetAncient(enemyTeam), "badguys_tower4"
	state.startedAt, state.aliveAtStart, state.lastTargetHp = 2871, 5, 1
	-- A fresh tick, also if the module outlived the stub reset.
	state.lastTick, state.closeOutKeepLogAt, state.roshanFirstAt, state.roshBlockedUntil = -999, nil, nil, nil
	state.roshCall, state.keepSince, state.keepOffLogAt = nil, nil, nil
	T.stub.printed = {}
	local okTick, err = pcall(S._Tick, bot)
	T.ok(okTick, "tick: " .. tostring(err))
	local keepLine, roshanEnd = nil, false
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "strength-keep why=close-out", 1, true) then
			keepLine = line
		end
		if string.find(line, "strength-end why=roshan-first", 1, true) then
			roshanEnd = true
		end
	end
	return S, state, keepLine, roshanEnd
end

T.test(
	"strength base close-out: the team tick keeps a T4 window through a Roshan call, not with 4 of theirs up",
	function()
		local S, state, keepLine, roshanEnd = roshanFirstTick(2)
		T.ok(keepLine ~= nil, "5 against 3: a strength-keep line")
		T.ok(keepLine ~= nil and string.find(keepLine, "ours=5 theirs=3 rax=6", 1, true) ~= nil, tostring(keepLine))
		T.ok(keepLine ~= nil and string.find(keepLine, "at=running kind=late-even", 1, true) ~= nil, tostring(keepLine))
		T.eq(roshanEnd, false, "no strength-end why=roshan-first")
		T.eq(state.roshanFirstOn, false, "no Roshan first: the Roshan desire is not boosted")
		T.eq(state.roshanFirstAt, nil, "no give-up clock")
		T.eq(state.active, true, "the window goes on (nothing else ends it on the stub)")
		T.eq(S.CloseOutKeeps(), true, "the close-out read for the Roshan window call")
		S, state, keepLine, roshanEnd = roshanFirstTick(1)
		T.eq(keepLine, nil, "5 against 4: no strength-keep line")
		T.eq(roshanEnd, true, "the window ends for Roshan as before")
		T.eq(state.active, false, "window over")
		T.eq(S.CloseOutKeeps(), false, "no close-out read")
	end
)

local function printedLine(pattern)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

T.test("strength base close-out: a human's Roshan call takes the whole team off the building", function()
	local S, state, keepLine, roshanEnd = roshanFirstTick(2, "ping")
	T.eq(keepLine, nil, "5 against 3, but a human pinged Roshan: no keep")
	T.eq(roshanEnd, true, "the window ends for Roshan")
	T.eq(state.active, false)
	T.eq(S.CloseOutKeeps(), false, "so no bot's Roshan desire is capped")
	T.ok(
		printedLine("strength%-keep%-end why=human%-rosh held=0 ours=5 theirs=3 .*call=ping"),
		"the line names the call"
	)
end)

T.test("strength base close-out: a human's Roshan call counts until the take is over", function()
	local R = rules()
	local call, m = R.HumanRosh(nil, 1561, "ping", 0, true)
	T.eq(call, "ping", "the order runs")
	call, m = R.HumanRosh(m, 1585, "ping", 4, true)
	T.eq(call, "ping")
	call, m = R.HumanRosh(m, 1588, false, 4, true)
	T.eq(call, "take", "game 246: the order is over after 25 s, four bots are at Roshan")
	call, m = R.HumanRosh(m, 1591, false, 4, false)
	T.eq(call, false, "Roshan is dead")
	T.eq(m, nil)
	T.eq(R.HumanRosh(nil, 1600, false, 4, true), false, "a take that no human called")
	call, m = R.HumanRosh({ orderAt = 1585, botAt = 1585 }, 1588, false, 0, true)
	T.eq(call, "take", "one read without a bot in Roshan mode")
	T.eq(R.HumanRosh(m, 1590, false, 0, true), false, "nobody goes")
	T.eq(R.HumanRosh({ orderAt = 1585, botAt = 1644 }, 1646, false, 4, true), false, "a minute after the order")
end)

T.test("strength base close-out: the order's end does not pull the team off Roshan", function()
	local S, state = roshanFirstTick(2, "ping")
	require(GetScriptDirectory() .. "/lib/systems/human_orders").TeamRoshCall = function()
		return false
	end
	local taker, mode = GetTeamMember(2), BOT_MODE_ROSHAN
	taker.GetActiveMode = function()
		return mode
	end
	-- A window that would keep the bots on the building, 3 s and 6 s after the order.
	state.active, state.tier = true, 4
	for _, t in ipairs({ 2884, 2887 }) do
		T.stub.time, state.closeOutKeepAt = t, t
		T.eq(S.CloseOutKeeps(), false, "one of ours is still taking Roshan")
	end
	mode = BOT_MODE_LANING
	T.stub.time, state.closeOutKeepAt = 2892, 2892
	T.eq(S.CloseOutKeeps(), true, "nobody is at Roshan any more")
end)

T.test("strength base close-out: the end of a keep is logged with its reason", function()
	local S, state = roshanFirstTick(2)
	T.eq(S.CloseOutKeeps(), true)
	T.eq(printedLine("strength%-keep%-end"), nil, "it still holds")
	T.stub.teams[GetOpposingTeam()][1]._alive = true
	T.stub.time = 2891
	state.lastTick = -999
	local okTick, err = pcall(S._Tick, GetBot())
	T.ok(okTick, "tick: " .. tostring(err))
	T.ok(printedLine("strength%-keep%-end why=their%-alive held=10 ours=5 theirs=4 .*call=%-"), "a fourth one is back")
end)

-- The Roshan desire of a window the close-out keeps (#405 / #558): game 244 t=2880-2881, Io and Bloodseeker took the
-- team's Roshan window call (0.90) and Techies and Puck the Roshan mode's team-call (0.96) one second later.
T.test("strength base close-out: the Roshan cap keeps a bot's Roshan desire under its push floor", function()
	local R = rules()
	local value, capped, why = R.CloseOutRoshanCap(0.96, 0.78, "team-call")
	T.near(value, 0.63, 0.001, "team-call 0.96 well under the push floor 0.78")
	T.eq(capped, true, "capped")
	T.eq(why, "capped", "why")
	value, capped, why = R.CloseOutRoshanCap(0.6, 0.78, "kill-window")
	T.eq(value, 0.6, "the Roshan mode's kill-window desire is under the floor already")
	T.eq(capped, false, "not capped")
	T.eq(why, "under", "why")
	value, capped, why = R.CloseOutRoshanCap(0.95, 0.78, "finishing")
	T.eq(value, 0.95, "a bot finishing Roshan keeps its desire")
	T.eq(why, "exempt", "why")
	T.eq(select(3, R.CloseOutRoshanCap(0.95, 0.78, "order")), "exempt", "a human's Roshan order")
	T.eq(select(3, R.CloseOutRoshanCap(0.95, 0.78, "ping")), "exempt", "a human's Roshan ping")
	T.eq(select(2, R.CloseOutRoshanCap(0.96, 0.78, "timer+pressure")), true, "#87's timer+pressure is capped")
	T.near(R.CloseOutRoshanCap(0.96, 0.58, "team-call"), 0.43, 0.001, "under a floor kept under retreat")
	T.eq(select(3, R.CloseOutRoshanCap(nil, 0.78, "team-call")), "no-read", "no desire")
end)

-- A bot of a late-even window on their T4 that the close-out keeps (the strength push's tick is not run: the state is
-- set as one of its ticks leaves it).
local function closeOutWindow()
	local bot = T.stub.reset({ hero = "npc_dota_hero_techies" })
	T.stub.time = 2881
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local state = S.State()
	state.active, state.kind, state.lane, state.tier = true, "late-even", 2, 4
	state.targetName, state.startedAt, state.lastTick, state.closeOutKeepAt = "badguys_tower4", 2871, 2881, 2881
	state.roshCall = nil
	bot._level = 20
	return bot, S, state
end

T.test("strength base close-out: a team-call does not take the window's bots, also one already at Roshan", function()
	local bot, S, state = closeOutWindow()
	T.eq(S.CloseOutKeeps(), true, "the close-out read is fresh")
	bot._roshWhy = "team-call"
	local margin = require(GetScriptDirectory() .. "/lib/systems/strength_rules").CLOSE_OUT_ROSH_MARGIN
	T.near(S.RoshanDesire(bot, 0.96), S.FLOOR - margin, 0.001, "team-call 0.96: under the push floor")
	local capLine = nil
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "strength-keep-cap", 1, true) then
			capLine = line
		end
	end
	T.ok(capLine ~= nil and string.find(capLine, "was=0.96 why=team-call", 1, true) ~= nil, tostring(capLine))
	bot.GetActiveMode = function()
		return BOT_MODE_ROSHAN
	end
	T.eq(S.LaneDesire(bot, 2, 0.1), S.FLOOR, "a bot already in Roshan mode still gets the window's push floor")
	T.near(S.RoshanDesire(bot, 0.96), S.FLOOR - margin, 0.001, "and its team-call stays under it")
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local teamRoshCall = Orders.TeamRoshCall
	Orders.TeamRoshCall = function()
		return "order"
	end
	T.eq(S.CloseOutKeeps(), false, "a human's call between two ticks counts at once")
	T.eq(S.RoshanDesire(bot, 0.96), 0.96, "every bot of the window is free to go")
	Orders.TeamRoshCall = teamRoshCall
	T.eq(S.CloseOutKeeps(), false, "the order is over, but this bot is still at Roshan")
	state.roshCall = nil
	T.eq(S.CloseOutKeeps(), true, "no human call: the close-out holds")
	bot._roshWhy = "finishing"
	T.eq(S.RoshanDesire(bot, 0.95), 0.95, "finishing Roshan: left alone")
	bot._roshWhy = "order"
	T.eq(S.RoshanDesire(bot, 0.95), 0.95, "a human's order: left alone")
	bot._roshWhy = "team-call"
	bot._retreatFinalDesire = { d = 0.6, t = 2881 }
	T.near(S.RoshanDesire(bot, 0.96), 0.58 - margin, 0.001, "under the floor that is kept under the bot's retreat")
	bot._retreatFinalDesire = nil
	state.closeOutKeepAt = nil
	T.eq(S.CloseOutKeeps(), false, "no close-out")
	T.eq(S.RoshanDesire(bot, 0.96), 0.96, "no close-out: the team-call as before")
	T.eq(S.LaneDesire(bot, 2, 0.1), 0.1, "no close-out: a bot at Roshan gets no push floor, as before")
	state.closeOutKeepAt = 2881 - 7
	T.eq(S.CloseOutKeeps(), false, "a close-out read older than two ticks is stale")
end)

T.test("strength base close-out: the team's Roshan window call stays off while the close-out keeps a window", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	T.stub.time = 44 * 60
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.IsRoshanAlive = function()
		return true
	end
	local DefendSplit = require(GetScriptDirectory() .. "/lib/systems/defend_split")
	DefendSplit.DefendDesire = function()
		return 0, false, 0
	end
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local W = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
	local function armed()
		W.State().lastTick = -999
		local okTick, err = pcall(W._Tick)
		T.ok(okTick, "tick: " .. tostring(err))
		return W.State().armed == true
	end
	T.eq(armed(), true, "no strength window, all five of ours alive at 44:00: the even call arms")
	local strength = S.State()
	strength.active, strength.kind, strength.closeOutKeepAt = true, "late-even", T.stub.time
	T.eq(armed(), false, "a late-even window the close-out keeps: the call is off")
	bot._roshWhy = "kill-window"
	T.eq(W.Desire(bot, 0.6), 0.6, "so the kill-window desire is not raised to the call")
	strength.closeOutKeepAt = nil
	T.eq(armed(), true, "a late-even window without the close-out: the call as before")
	strength.kind = "lead"
	T.eq(armed(), false, "a lead window: off as before")
end)

-- A human's Roshan call goes before every push while their base is open and we are more (maintainer, 2026-12-25), also
-- the push after a wipe. Game 252: a ping at t=2883; from t=2895 two bots read `call desire=0.75 why=ping` against
-- `advantage-push desire=0.90`, three refused the ping of t=2905 as `busy:push-mid`, and nobody went before t=2907.
T.test("strength base close-out: a Roshan ping goes before every push, also the one after a wipe", function()
	local cands = {
		{ state = "busy:push-mid" },
		{ state = "busy:push-top" },
		{ state = "busy:defend-mid" },
		{ state = "fight" },
		{ state = "low-hp" },
		{ state = "ok" },
	}
	local OrderRules = require(GetScriptDirectory() .. "/lib/systems/human_order_rules")
	T.eq(OrderRules.FreePushers(cands), 2, "the two pushers can answer the ping")
	T.eq(cands[1].state, "ok")
	T.eq(cands[2].state, "ok")
	T.eq(cands[3].state, "busy:defend-mid", "a defender stays")
	T.eq(cands[4].state, "fight", "a fight ends first")
	T.eq(cands[5].state, "low-hp")
	T.eq(OrderRules.FreePushers(nil), 0, "no candidates")

	local bot = T.stub.reset({ hero = "npc_dota_hero_life_stealer", time = 2895 })
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local function dead(count)
		for slot = 1, 5 do
			T.stub.teams[GetOpposingTeam()][slot]._alive = slot > count
		end
		S.State().baseOpenAt = nil
	end
	dead(3)
	T.eq(S.BaseCloseOut(), true, "5 against 2, their barracks down")
	T.eq(Orders.PushCap(bot, 0.9), nil, "no order: the push as before")
	local order = { id = 22, kind = "rosh", tier = "ask", bots = {} }
	order.bots[bot:GetPlayerID()] = { state = "obey", unit = bot }
	Orders.state.order = order
	T.near(Orders.PushCap(bot, 0.9), 0.74, 0.001, "the push after the wipe stays under the ping's 0.75")
	T.ok(printedLine("push%-cap id=22 why=rosh%-call from=0.90 to=0.74"), "one line says so")
	dead(1)
	T.eq(S.BaseCloseOut(), true, "5 against 4 with no tower of their base left")
	towerUp()
	dead(1)
	T.eq(S.BaseCloseOut(), false, "5 against 4, one tower stands")
	T.eq(Orders.PushCap(bot, 0.9), nil, "4 of theirs alive: a ping asks, the push may go on")
	dead(3)
	order.kind = "farm"
	T.eq(Orders.PushCap(bot, 0.9), nil, "only a Roshan call")
	order.kind, order.tier = "rosh", "force-all"
	T.near(Orders.PushCap(bot, 0.9), 0.96, 0.001, "a forced call as before")
	Orders.state.order = nil
end)
