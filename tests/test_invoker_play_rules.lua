-- bots/lib/systems/invoker_play_rules.lua: Invoker's Forged Spirits, the standby pair and the Ghost Walk hunt (PR #593,
-- round 2; maintainer, 2026-12-27, after game 271).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_invoker" })
	return require(GetScriptDirectory() .. "/lib/systems/invoker_play_rules")
end

T.test(
	"invoker spirits: a hurt spirit that is hit steps back, and comes back above half HP or after 2 s quiet",
	function()
		local R = rules()
		T.eq(R.SpiritBack({ hp = 0.3, hitAgo = 0.3, backing = false }), true)
		T.eq(R.SpiritBack({ hp = 0.3, hitAgo = nil, backing = false }), false, "never hit: no step back")
		T.eq(R.SpiritBack({ hp = 0.3, hitAgo = 1.5, backing = false }), false, "not hit now")
		T.eq(R.SpiritBack({ hp = 0.4, hitAgo = 0.3, backing = false }), false, "over 35%")
		-- Already stepping back: holds under 50% while still hit within 2 s.
		T.eq(R.SpiritBack({ hp = 0.45, hitAgo = 1.5, backing = true }), true)
		T.eq(R.SpiritBack({ hp = 0.55, hitAgo = 0.2, backing = true }), false, "over 50%")
		T.eq(R.SpiritBack({ hp = 0.3, hitAgo = 2.1, backing = true }), false, "quiet for 2 s")
	end
)

T.test("invoker spirits: hero target first, then a creep, then a tanked tower, else stay near Invoker", function()
	local R = rules()
	T.eq(R.SpiritAct({ back = true, hero = true, creep = true }), "back")
	T.eq(R.SpiritAct({ hero = true, creep = true, tower = true }), "hero")
	T.eq(R.SpiritAct({ creep = true, tower = true }), "creep")
	T.eq(R.SpiritAct({ tower = true, far = true }), "tower")
	T.eq(R.SpiritAct({ far = true }), "follow")
	T.eq(R.SpiritAct({}), "stay")
end)

T.test("invoker standby: Cold Snap + Forge Spirit early (Quas-Exort), Meteor pairs once Exort is 4", function()
	local R = rules()
	T.eq(table.concat(R.StandbyPair(2, 0, 2), "+"), "ColdSnap+ForgeSpirit", "QE build, level 4")
	T.eq(table.concat(R.StandbyPair(2, 1, 3), "+"), "ColdSnap+ForgeSpirit", "Wex not caught up")
	T.eq(table.concat(R.StandbyPair(3, 2, 4), "+"), "ColdSnap+ChaosMeteor", "Meteor learnable, Wex under 4")
	T.eq(table.concat(R.StandbyPair(4, 4, 6), "+"), "Tornado+ChaosMeteor")
	T.eq(table.concat(R.StandbyPair(2, 3, 0), "+"), "ColdSnap+Tornado", "QW build, no Exort")
	T.eq(table.concat(R.StandbyPair(3, 4, 1), "+"), "ColdSnap+Tornado", "QW build, Exort behind Wex")
	T.eq(table.concat(R.StandbyPair(1, 0, 0), "+"), "ColdSnap")
	T.eq(#R.StandbyPair(0, 1, 0), 0)
end)

T.test("invoker standby: invokes the missing spell, keeps a held pair and a fresh slot-4 spell", function()
	local R = rules()
	local pair = { "ColdSnap", "ForgeSpirit" }
	T.eq((R.StandbyNext({ pair = pair, slot3 = "ForgeSpirit", slot4 = "ColdSnap", slot4Key = "ColdSnap" })), nil)
	local _, why = R.StandbyNext({ pair = pair, slot3 = "ColdSnap", slot4 = "ForgeSpirit", slot4Key = "ForgeSpirit" })
	T.eq(why, "held")
	local key
	key, why = R.StandbyNext({ pair = pair, slot3 = nil, slot4 = nil })
	T.eq(key, "ColdSnap")
	T.eq(why, "missing")
	key = R.StandbyNext({ pair = pair, slot3 = "ColdSnap", slot4 = "Sunstrike", slot4Key = "Sunstrike" })
	T.eq(key, "ForgeSpirit")
	-- A Sunstrike invoked 3 s ago sits on slot 4: the next Invoke would drop it, so wait.
	key, why = R.StandbyNext({
		pair = pair,
		slot3 = "ColdSnap",
		slot4 = "Sunstrike",
		slot4Key = "Sunstrike",
		slot4Recent = true,
	})
	T.eq(key, nil)
	T.eq(why, "keep-recent")
end)

local function huntFacts(extra)
	local s = {
		now = 1800,
		targetAllies = 0,
		targetAtTower = false,
		selfSlow = 10,
		mana = 900,
		manaNeed = 175 + 100 + 75,
		dist = 2400,
		targetVision = 1800,
		speed = 420,
		duration = 50,
		gwReady = true,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("invoker hunt: Ghost Walk for a long walk to a lone hero out of his sight", function()
	local R = rules()
	local go, why = R.HuntStart(huntFacts())
	T.eq(go, true)
	T.eq(why, "go")
	local cases = {
		{ { now = 540 }, "early" },
		{ { targetAllies = 1 }, "allies" },
		{ { targetAtTower = true }, "tower" },
		-- Wex 4 reads -5 in the game file: slower than walking.
		{ { selfSlow = -5 }, "self-slow" },
		{ { mana = 300 }, "mana" },
		{ { dist = 1400, targetVision = 800 }, "near" },
		{ { dist = 1700 }, "seen" },
		-- (2400 - 450) / 30 = 65 s, longer than the 50 s of Ghost Walk.
		{ { dist = 2400, speed = 30 }, "too-far" },
		{ { gwReady = false }, "gw-not-ready" },
	}
	for _, case in ipairs(cases) do
		go, why = R.HuntStart(huntFacts(case[1]))
		T.eq(go, false, case[2])
		T.eq(why, case[2])
	end
	-- A read that is not a number never starts it.
	local noRead = huntFacts()
	noRead.selfSlow = nil
	go, why = R.HuntStart(noRead)
	T.eq(go, false)
	T.eq(why, "self-slow")
end)

T.test("invoker hunt: holds until 450 away, opens when the walk breaks, drops at his allies or a tower", function()
	local R = rules()
	local base = { dist = 1200, targetAllies = 0, targetAtTower = false, timeLeft = 40, speed = 420, invisible = true }
	local act, why = R.HuntKeep(base)
	T.eq(act, "hold")
	act, why = R.HuntKeep({ dist = 400, timeLeft = 40, speed = 420, invisible = true })
	T.eq(act, "open")
	T.eq(why, "near")
	act, why = R.HuntKeep({ dist = 1200, timeLeft = 40, speed = 420, invisible = false })
	T.eq(act, "open")
	T.eq(why, "broken")
	act, why = R.HuntKeep({ dist = 1200, targetAllies = 2, timeLeft = 40, speed = 420, invisible = true })
	T.eq(act, "drop")
	T.eq(why, "allies")
	act, why = R.HuntKeep({ dist = 1200, targetAtTower = true, timeLeft = 40, speed = 420, invisible = true })
	T.eq(why, "tower")
	act, why = R.HuntKeep({ dist = 3000, timeLeft = 5, speed = 420, invisible = true })
	T.eq(act, "drop")
	T.eq(why, "too-far")
end)
