-- bots/lib/systems/kill_window_rules.lua and its use in kill_window.lua (#405): an Aegis reincarnation is not a death
-- for the kill window. Game 138, 74:00: Necrophos died at t=4439 with the Aegis and stood up at 4444; IsHeroAlive read
-- false in between, so Dire's window opened at 4442 on `advantage-start why=dead3 dead=3` that was really 2.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ time = 0 })
	return require(GetScriptDirectory() .. "/lib/systems/kill_window_rules")
end

T.test("kill window rules: a death after the Aegis was seen is held 5.5 s, then undone by the stand-up", function()
	local Rules = rules()
	local state = {}
	T.eq(Rules.Step(state, 4430, true, false), true)
	Rules.NoteSighting(state, 4430, true, 30)
	local alive, event = Rules.Step(state, 4439, false, false)
	T.eq(alive, true, "counted alive while he reincarnates")
	T.eq(event, "hold")
	T.near(state.holdUntil, 4444.5, 0.01)
	T.eq((Rules.Step(state, 4442, false, false)), true, "still held at 4442 (the window opened here in game 138)")
	local back, backEvent, downFor = Rules.Step(state, 4444, true, false)
	T.eq(back, true)
	T.eq(backEvent, "back")
	T.near(downFor, 5, 0.01)
	T.eq(state.aegisSince, nil, "the Aegis is used up")
	-- The next death is a real one.
	T.eq((Rules.Step(state, 4500, false, false)), false)
end)

T.test("kill window rules: a held death that runs out counts, from the time he fell", function()
	local Rules = rules()
	local state = {}
	Rules.Step(state, 4430, true, false)
	Rules.NoteSighting(state, 4430, true, 30)
	Rules.Step(state, 4439, false, false)
	T.eq((Rules.Step(state, 4444.4, false, false)), true)
	local alive, event, heldFor = Rules.Step(state, 4444.6, false, false)
	T.eq(alive, false)
	T.eq(event, "expired")
	T.near(heldFor, 5.6, 0.01)
	T.eq(state.downAt, 4439)
	local again, againEvent = Rules.Step(state, 4446, false, false)
	T.eq(again, false)
	T.eq(againEvent, nil, "expired is reported once")
end)

T.test("kill window rules: no Aegis seen, or seen without it since, counts the death at once", function()
	local Rules = rules()
	local state = {}
	Rules.Step(state, 4430, true, false)
	T.eq((Rules.Step(state, 4439, false, false)), false)
	local later = {}
	Rules.Step(later, 4400, true, false)
	Rules.NoteSighting(later, 4400, true, 30)
	Rules.NoteSighting(later, 4420, false, 30)
	Rules.NoteSighting(later, 4421, false, 30)
	T.eq((Rules.Step(later, 4439, false, false)), true, "two reads without it keep the memory (one may have failed)")
	local cleared = {}
	Rules.Step(cleared, 4400, true, false)
	Rules.NoteSighting(cleared, 4400, true, 30)
	for i = 1, 3 do
		Rules.NoteSighting(cleared, 4420 + i, false, 30)
	end
	T.eq((Rules.Step(cleared, 4439, false, false)), false, "three visible reads without it in a row clear it")
end)

T.test("kill window rules: an Aegis seen more than its 300 s lifetime ago is not trusted", function()
	local Rules = rules()
	local state = {}
	Rules.Step(state, 4000, true, false)
	Rules.NoteSighting(state, 4000, true, 30)
	T.eq((Rules.Step(state, 4301, false, false)), false)
end)

T.test("kill window rules: the aegis-seen line is asked once per possession", function()
	local Rules = rules()
	local state = {}
	T.eq(Rules.NoteSighting(state, 10, true, 20), true)
	T.eq(Rules.NoteSighting(state, 11, true, 20), false)
	T.eq(Rules.NoteSighting(state, 12, false, 20), false)
	T.eq(Rules.NoteSighting(state, 13, true, 20), false, "a read with it again resets the misses")
	T.eq(Rules.NoteSighting(state, 14, false, 20), false)
	T.eq(Rules.NoteSighting(state, 15, false, 20), false)
	T.eq(Rules.NoteSighting(state, 16, false, 20), true, "the third miss in a row drops it")
	T.eq(Rules.NoteSighting(state, 17, false, 20), false)
end)

T.test(
	"kill window rules: Wraith King's Reincarnation holds 3.5 s from level 6, then waits out its cooldown",
	function()
		local Rules = rules()
		local young = {}
		Rules.Step(young, 600, true, true)
		Rules.NoteSighting(young, 600, false, 5)
		T.eq((Rules.Step(young, 610, false, true)), false, "level 5: no ultimate yet")

		local state = {}
		Rules.Step(state, 1000, true, true)
		Rules.NoteSighting(state, 1000, false, 12)
		local alive, event = Rules.Step(state, 1010, false, true)
		T.eq(alive, true)
		T.eq(event, "hold")
		T.near(state.holdUntil, 1013.5, 0.01)
		local _, backEvent = Rules.Step(state, 1013, true, true)
		T.eq(backEvent, "back")
		T.eq(state.holdVia, "wk")
		T.eq(state.wkUsedAt, 1013)
		T.eq((Rules.Step(state, 1073, false, true)), false, "60 s later: on cooldown, a real death")
		Rules.Step(state, 1120, true, true)
		T.eq((Rules.Step(state, 1124, false, true)), true, "111 s after: ready again (120 - 10 with the Scepter)")
	end
)

T.test("kill window rules: an unforeseen 3 s Wraith King stand-up starts his cooldown", function()
	local Rules = rules()
	local state = {}
	Rules.Step(state, 1000, true, true)
	T.eq((Rules.Step(state, 1010, false, true)), false, "level not seen: not held")
	Rules.Step(state, 1013, true, true)
	T.eq(state.wkUsedAt, 1013)
end)

-- kill_window.lua with the stub: a Dire bot, Radiant's Shadow Demon and Techies die at t=4436, Necrophos (seen with
-- the Aegis) at 4439, and he stands up at 4444.
local function game(aegis, unseen)
	local bot = Stub.reset({
		hero = "npc_dota_hero_huskar",
		team = TEAM_DIRE,
		time = 4430,
		enemies = {
			"npc_dota_hero_visage",
			"npc_dota_hero_techies",
			"npc_dota_hero_shadow_demon",
			"npc_dota_hero_necrolyte",
			"npc_dota_hero_keeper_of_the_light",
		},
	})
	local radiant = Stub.teams[TEAM_RADIANT]
	local necro = radiant[4]
	necro._level = 30
	if aegis then
		necro.HasModifier = function(_, name)
			return name == "modifier_item_aegis"
		end
	end
	if unseen then
		necro.CanBeSeen = function()
			return false
		end
	end
	local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
	KillWindow.Tick()
	return { bot = bot, radiant = radiant, necro = necro, KillWindow = KillWindow }
end

local function at(g, time)
	Stub.time = time
	return g.KillWindow.Tick()
end

local function printed(text)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, text, 1, true) then
			return line
		end
	end
	return nil
end

T.test("kill window: game 138 t=4439-4444, the Aegis death is not counted (dead stays 2)", function()
	local g = game(true)
	T.ok(printed("aegis-seen necrolyte src=modifier") ~= nil, "aegis-seen line")
	g.radiant[2]._alive, g.radiant[3]._alive = false, false
	T.eq(at(g, 4436).fresh, 2)
	g.necro._alive = false
	T.eq(at(g, 4439).fresh, 2, "his fall is held")
	T.ok(printed("death necrolyte aegis-pending=yes via=aegis hold=5.5s counted=no") ~= nil, "pending line")
	T.eq(at(g, 4442).fresh, 2, "t=4442: still 2, no dead3 window")
	T.eq(g.KillWindow.RespawningWithin(100), 2)
	g.necro._alive = true
	local snap = at(g, 4444)
	T.eq(snap.fresh, 2)
	T.eq(snap.buyback, false)
	T.ok(printed("aegis necrolyte deadFor=5s push stays held=yes") ~= nil, "back line")
	T.near(g.KillWindow.WindowLeft(), 4436 + 30 - 4444, 0.01)
	T.eq(at(g, 4446).fresh, 2)
end)

T.test("kill window: without an Aegis read the same death counts at once (dead=3)", function()
	local g = game(false)
	g.radiant[2]._alive, g.radiant[3]._alive = false, false
	at(g, 4436)
	g.necro._alive = false
	T.eq(at(g, 4439).fresh, 3)
	T.eq(printed("aegis-pending"), nil)
end)

T.test("kill window: an Aegis on a hero we can't see is not read", function()
	local g = game(true, true)
	T.eq(printed("aegis-seen"), nil)
	g.necro._alive = false
	T.eq(at(g, 4439).fresh, 1)
end)

T.test("kill window: a held death that runs out counts from the time he fell", function()
	local g = game(true)
	g.necro._alive = false
	T.eq(at(g, 4439).fresh, 0)
	T.eq(at(g, 4444.4).fresh, 0)
	T.eq(at(g, 4445).fresh, 1)
	T.ok(printed("death-held necrolyte via=aegis") ~= nil, "death-held line")
	-- Respawn 30 s (the stub's GetRespawnTime reads 0, so the default) from 4439, not from 4445.
	T.near(g.KillWindow.WindowLeft(), 4439 + 30 - 4445, 0.01)
end)

-- #87 game 316 t=2214: Magnus was 2 s from his respawn and Techies 26 s; KillWindow.DeadCounts (over 5 s left only)
-- read dead=1 respawnLeft=26, and the Roshan wait held the push for a 13 s take. The wait's clock is FirstBack.
T.test("kill window: FirstBack counts a dead enemy within 5 s of his respawn (game 316 t=2214)", function()
	local g = game(false)
	g.radiant[2]._alive = false
	at(g, 4436)
	g.radiant[3]._alive = false
	at(g, 4460)
	-- t=4462: Techies 4436 + 30 - 4462 = 4 s left, Shadow Demon 28 s (the stub's respawn is the 30 s default).
	at(g, 4462)
	local dead, deadLong, minLeft = g.KillWindow.DeadCounts()
	T.eq(dead, 1, "DeadCounts leaves Techies out")
	T.eq(deadLong, 1)
	T.near(minLeft, 28, 0.01)
	local all, first, text = g.KillWindow.FirstBack()
	T.eq(all, 2, "both dead")
	T.near(first, 4, 0.01, "Techies' 4 s is the clock")
	T.eq(text, "techies:4,shadow_demon:28")
	-- t=4470: Techies still dead past his estimate reads 0 (back any moment), not left out.
	at(g, 4470)
	all, first = g.KillWindow.FirstBack()
	T.eq(all, 2)
	T.eq(first, 0)
	local R = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	-- The t=2214 read: dist=1082 take=13; with Magnus' 2 s the wait ends, with Techies' 26 s it held.
	local wait, why = R.RoshanWaitsForTarget({ dist = 1082, respawnLeft = 2, take = 13 })
	T.eq(tostring(wait) .. "/" .. why, "false/short", "Magnus back before the barracks falls")
	wait, why = R.RoshanWaitsForTarget({ dist = 1082, respawnLeft = 26, take = 13 })
	T.eq(tostring(wait) .. "/" .. why, "true/target-in-reach", "the old read")
end)
