-- bots/lib/systems/hold_still_rules.lua: stand still under Rupture or in an active Minefield Sign area unless moving is
-- the safer choice (#510, live game 1c4f294 at 42:00: bots kept walking in a Techies minefield and under Rupture).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_warlock" })
	return require(GetScriptDirectory() .. "/lib/systems/hold_still_rules")
end

-- A ruptured bot alone: 1000 HP, 6 s left, nobody near, no tower, no ground effect.
local function facts(extra)
	local s = {
		why = "rupture",
		left = 6,
		health = 1000,
		threat = 0,
		enemies = 0,
		allies = 1,
		recentlyHit = false,
		inTowerReach = false,
		inZone = false,
		channelling = false,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("hold still: walking under Rupture costs half the distance moved (movement_damage_pct 50, pure)", function()
	local R = rules()
	-- 300 speed for 6 s = 1800 units, 50% of it.
	T.near(R.MoveCost("rupture", 300, 6, 0.25), 900, 0.001)
end)

T.test("hold still: walking in a minefield costs 300 magical per 200 units, after magic resistance", function()
	local R = rules()
	-- 300 speed for 2 s = 600 units = 3 triggers of 300 = 900, 25% resisted.
	T.near(R.MoveCost("minefield", 300, 2, 0.25), 675, 0.001)
	T.eq(R.MoveCost("other", 300, 2, 0), 0)
end)

T.test("hold still: the enemy threat is their 5 s estimate cut to the time left", function()
	local R = rules()
	T.near(R.Threat(1000, 2.5), 500, 0.001)
	T.near(R.Threat(1000, 8), 1000, 0.001)
	T.eq(R.Threat(0, 5), 0)
	T.eq(R.Threat(500, 0), 0)
end)

T.test("hold still: a lone ruptured bot stands", function()
	local R = rules()
	local act, reason = R.Decide(facts())
	T.eq(act, "stand")
	T.eq(reason, "cheaper")
end)

T.test("hold still: a minefield bot stands too", function()
	local R = rules()
	local act = R.Decide(facts({ why = "minefield", left = 9 }))
	T.eq(act, "stand")
end)

T.test("hold still: inside an enemy tower's reach the bot moves", function()
	local R = rules()
	local act, reason = R.Decide(facts({ inTowerReach = true }))
	T.eq(act, "move")
	T.eq(reason, "tower")
end)

T.test("hold still: on an enemy ground effect the bot moves", function()
	local R = rules()
	local act, reason = R.Decide(facts({ inZone = true }))
	T.eq(act, "move")
	T.eq(reason, "zone")
end)

T.test("hold still: enemies that kill the bot before the debuff ends make it move", function()
	local R = rules()
	local act, reason = R.Decide(facts({ threat = 1000, enemies = 1 }))
	T.eq(act, "move")
	T.eq(reason, "danger")
	-- The same Bloodseeker with too little damage: stand and hit back.
	act = R.Decide(facts({ threat = 400, enemies = 1, recentlyHit = true }))
	T.eq(act, "stand")
end)

T.test("hold still: outnumbered and being hit, moving is the escape", function()
	local R = rules()
	local act, reason = R.Decide(facts({ threat = 300, enemies = 3, allies = 1, recentlyHit = true }))
	T.eq(act, "move")
	T.eq(reason, "fight")
	-- Even numbers, or not hit yet: stand.
	T.eq((R.Decide(facts({ threat = 300, enemies = 2, allies = 2, recentlyHit = true }))), "stand")
	T.eq((R.Decide(facts({ threat = 300, enemies = 3, allies = 1, recentlyHit = false }))), "stand")
end)

T.test("hold still: a cast or a channel (TP home) is left alone", function()
	local R = rules()
	local act, reason = R.Decide(facts({ channelling = true, inTowerReach = true }))
	T.eq(act, nil)
	T.eq(reason, "channel")
end)

T.test("hold still: the debuff's last moment lets the modes move again", function()
	local R = rules()
	local act, reason = R.Decide(facts({ left = 0.1 }))
	T.eq(act, "move")
	T.eq(reason, "ending")
end)

T.test("hold still: a move decision holds 1 s against a new stand", function()
	local R = rules()
	T.eq(R.Settle("move", 10, "stand", 10.5), "move")
	T.eq(R.Settle("move", 10, "stand", 11.1), "stand")
	T.eq(R.Settle("stand", 10, "move", 10.1), "move")
	T.eq(R.Settle(nil, nil, "stand", 10), "stand")
end)

T.test("hold still: the minefield's time left falls back to 10 s from the first sight", function()
	local R = rules()
	T.near(R.MinefieldLeft(4.5, 100, 101), 4.5, 0.001)
	T.near(R.MinefieldLeft(-1, 100, 103), 7, 0.001)
	T.near(R.MinefieldLeft(0, 100, 120), 0, 0.001)
	T.near(R.MinefieldLeft(nil, nil, 120), 10, 0.001)
end)

T.test("hold still: Bloodseeker or Rubick can rupture, Techies can lay the minefield", function()
	local R = rules()
	local rupture, minefield = R.Sources({ "npc_dota_hero_axe", "npc_dota_hero_bloodseeker" })
	T.eq(rupture, true)
	T.eq(minefield, false)
	rupture, minefield = R.Sources({ "npc_dota_hero_rubick", "npc_dota_hero_techies" })
	T.eq(rupture, true)
	T.eq(minefield, true)
	rupture, minefield = R.Sources({ "npc_dota_hero_axe", "npc_dota_hero_lion" })
	T.eq(rupture, false)
	T.eq(minefield, false)
end)

T.test("hold still: without Rupture or a minefield source the tick keeps no state", function()
	T.stub.reset({
		hero = "npc_dota_hero_warlock",
		enemies = {
			"npc_dota_hero_axe",
			"npc_dota_hero_lion",
			"npc_dota_hero_sniper",
			"npc_dota_hero_lich",
			"npc_dota_hero_tusk",
		},
	})
	local HoldStill = require(GetScriptDirectory() .. "/lib/systems/hold_still")
	local bot = GetBot()
	HoldStill.Tick(bot)
	T.eq(bot._holdStill, nil)
	T.eq(bot._holdStillFoes.rupture, false)
	T.eq(HoldStill.Holding(bot), false)
end)

T.test("hold still: an enemy Bloodseeker without Rupture on the bot keeps no hold", function()
	T.stub.reset({
		hero = "npc_dota_hero_warlock",
		enemies = {
			"npc_dota_hero_bloodseeker",
			"npc_dota_hero_lion",
			"npc_dota_hero_sniper",
			"npc_dota_hero_lich",
			"npc_dota_hero_tusk",
		},
	})
	local HoldStill = require(GetScriptDirectory() .. "/lib/systems/hold_still")
	local bot = GetBot()
	HoldStill.Tick(bot)
	T.eq(bot._holdStillFoes.rupture, true)
	T.eq(bot._holdStill, nil)
end)

T.test("hold still: walking out is no escape when the walk alone costs more than the bot's HP", function()
	local R = rules()
	local act, reason = R.Decide(facts({ threat = 1200, enemies = 1, cost = 1500 }))
	T.eq(act, "stand")
	T.eq(reason, "no-escape")
	act, reason = R.Decide(facts({ threat = 1200, enemies = 1, cost = 500 }))
	T.eq(act, "move")
	T.eq(reason, "danger")
end)

T.test("hold still: a second Rupture (more time left than before) restarts the hold's clock", function()
	local R = rules()
	T.eq(R.Refreshed(3, 9), true)
	T.eq(R.Refreshed(3, 2.8), false)
	T.eq(R.Refreshed(nil, 9), false)
end)

-- The engine side under the stub: a ruptured Warlock with an enemy Bloodseeker far away stands, is stopped once,
-- and logs the end of the stand when Rupture is gone.
T.test("hold still: the tick stands a ruptured bot once and ends the stand with the debuff", function()
	local bot = T.stub.reset({
		hero = "npc_dota_hero_warlock",
		time = 600,
		enemies = {
			"npc_dota_hero_bloodseeker",
			"npc_dota_hero_lion",
			"npc_dota_hero_sniper",
			"npc_dota_hero_lich",
			"npc_dota_hero_tusk",
		},
	})
	local HoldStill = require(GetScriptDirectory() .. "/lib/systems/hold_still")
	local ruptured = true
	local clears = 0
	bot.HasModifier = function(_, name)
		return ruptured and name == "modifier_bloodseeker_rupture"
	end
	bot.NumModifiers = function()
		return ruptured and 1 or 0
	end
	bot.GetModifierName = function(_, i)
		return (ruptured and i == 0) and "modifier_bloodseeker_rupture" or nil
	end
	bot.GetModifierRemainingDuration = function()
		return 6
	end
	bot.GetCurrentMovementSpeed = function()
		return 300
	end
	bot.Action_ClearActions = function()
		clears = clears + 1
	end
	T.stub.printed = {}
	HoldStill.Tick(bot)
	local function printed(word)
		for _, line in ipairs(T.stub.printed) do
			if string.find(line, word, 1, true) then
				return line
			end
		end
		return nil
	end
	T.eq(printed("error="), nil)
	T.ok(printed("why=rupture act=stand reason=cheaper") ~= nil, "the stand line")
	T.eq(HoldStill.Holding(bot), true)
	T.eq(clears, 1)
	T.stub.time = 600.1
	HoldStill.Tick(bot)
	T.eq(clears, 1, "stopped once, not every think")
	T.eq(HoldStill.Holding(bot), true)
	ruptured = false
	T.stub.time = 601
	HoldStill.Tick(bot)
	T.eq(printed("error="), nil)
	T.ok(printed("why=rupture end stood=") ~= nil, "the end line")
	T.eq(bot._holdStill, nil)
	T.eq(HoldStill.Holding(bot), false)
end)
