-- bots/lib/systems/duel_rules.lua: the rupture finish (maintainer's decision of 2026-12-24, PR #330 question 2). A target
-- under Bloodseeker's Rupture that dies to two of the bot's hits may be finished even with fogged or last-seen enemies
-- near: no fog leave in DuelRules.Verdict, and the outnumbered leave's FinishKillExempt (mode_retreat_generic.lua) lets
-- the bot stay. Its own file so it does not share an edit spot with other PRs in test_duel_rules.lua.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/duel_rules"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/duel_rules")
end

T.test("rupture finish: two hits or fewer on a ruptured target", function()
	local R = rules()
	T.eq(R.RUPTURE_FINISH_HITS, 2, "the decision's number")
	T.eq(R.RuptureFinishHits(true, 150, 80), 2, "150 HP, 80 a hit: two hits")
	T.eq(R.RuptureFinishHits(true, 80, 80), 1, "one hit")
	T.eq(R.RuptureFinishHits(true, 161, 80), nil, "three hits: too many")
	T.eq(R.RuptureFinishHits(false, 80, 80), nil, "not ruptured")
	T.eq(R.RuptureFinishHits(true, 80, nil), nil, "no hit read")
	T.eq(R.RuptureFinishHits(true, 80, 0), nil, "a zero hit")
	T.eq(R.RuptureFinishHits(true, 0, 80), nil, "already dead")
	T.eq(R.RuptureFinishHits(true, nil, 80), nil, "no health read")
end)

T.test("rupture finish: the read on the handles", function()
	local R = rules()
	local state = { hp = 150, modifiers = { modifier_bloodseeker_rupture = true }, invulnerable = false }
	local target = {
		IsNull = function()
			return false
		end,
		IsAlive = function()
			return true
		end,
		IsIllusion = function()
			return state.illusion == true
		end,
		GetHealth = function()
			return state.hp
		end,
		HasModifier = function(_, name)
			return state.modifiers[name] == true
		end,
		IsInvulnerable = function()
			return state.invulnerable
		end,
		IsAttackImmune = function()
			return false
		end,
		-- 100 attack damage, 20% taken off by armour.
		GetActualIncomingDamage = function(_, damage)
			return damage * 0.8
		end,
	}
	local bot = {
		GetAttackDamage = function()
			return 100
		end,
	}
	T.eq(R.RUPTURE_MODIFIER, "modifier_bloodseeker_rupture")
	T.eq(R.RuptureFinishRead(bot, target), 2, "150 HP at 80 a hit")
	state.hp = 170
	T.eq(R.RuptureFinishRead(bot, target), nil, "three hits")
	state.hp = 150
	state.modifiers.modifier_bloodseeker_rupture = nil
	T.eq(R.RuptureFinishRead(bot, target), nil, "Rupture ended")
	state.modifiers.modifier_bloodseeker_rupture = true
	state.modifiers.modifier_dazzle_shallow_grave = true
	T.eq(R.RuptureFinishRead(bot, target), nil, "Shallow Grave keeps it alive")
	state.modifiers.modifier_dazzle_shallow_grave = nil
	state.invulnerable = true
	T.eq(R.RuptureFinishRead(bot, target), nil, "invulnerable")
	state.invulnerable = false
	state.illusion = true
	T.eq(R.RuptureFinishRead(bot, target), nil, "an illusion")
	state.illusion = false
	T.eq(R.RuptureFinishRead(bot, target), 2, "the real hero again")
	T.eq(R.RuptureFinishRead(bot, {}), nil, "a failed read gives no finish")
	T.eq(R.RuptureFinishRead(bot, nil), nil, "no target")
end)

T.test("rupture finish: no fog leave on a ruptured target two hits from death", function()
	local R = rules()
	-- One of ours on the ruptured target, two more enemies known near (last seen, seen casting): 1 against 3.
	-- toKill = 150 / (150 / 3) = 3.0 s (over FOG_KILL_SECONDS), toDie = 1200 / 60 = 20 s.
	local s = {
		enemiesNear = 1,
		myHealth = 1200,
		enemyDps = 60,
		enemyHealth = 150,
		myDps = 50,
		allies = 1,
		hp = 0.74,
		fogOthers = 2,
	}
	local verdict, why = R.Verdict(s)
	T.eq(verdict, "leave", "without the rupture finish: the fog leave")
	T.eq(why, "fog-outnumbered")
	s.ruptureFinish = true
	verdict, why = R.Verdict(s)
	T.eq(verdict, "take", "ruptured, two hits from death: the read decides")
	T.eq(why, "wins")
	-- The bot that dies first still leaves: toDie = 200 / 100 = 2.0 s, under toKill.
	s.myHealth, s.enemyDps = 200, 100
	verdict, why = R.Verdict(s)
	T.eq(verdict, "leave", "dies first: still a leave")
	T.eq(why, "loses")
	-- In the laning stage the fog count is not used either way.
	s.myHealth, s.enemyDps, s.laning = 1200, 60, true
	T.ok(select(2, R.Verdict(s)) ~= "fog-outnumbered", "lane: no fog")
end)

T.test("rupture finish: wired into the duel read and the outnumbered leave", function()
	local duel = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(duel, "ruptureFinish = ruptureHits ~= nil,", 1, true) ~= nil, "the duel read passes it")
	T.ok(
		string.find(duel, "toKill > DuelRules.FOG_KILL_SECONDS and not s.ruptureFinish", 1, true) ~= nil,
		"the fog block skips it"
	)
	T.ok(string.find(duel, "finish-keep why=rupture src=duel", 1, true) ~= nil, "the duel log line")
	T.ok(
		string.find(duel, 'if DuelRules.FOG_LEAVES[plainWhy] or plainWhy == "fog-even" then', 1, true) ~= nil,
		"the duel line prints only when the fog count would have decided"
	)
	T.ok(string.find(duel, "finish-keep why=rupture src=gap", 1, true) ~= nil, "a held fog leave ends on a gap frame")
	local retreat = T.read("bots/mode_retreat_generic.lua")
	T.ok(
		string.find(retreat, 'if not targetKill and src == "hard-retreat" and dist <= reach', 1, true) ~= nil,
		"the outnumbered leave only, not creep-low"
	)
	T.ok(string.find(retreat, ".RuptureFinishRead(bot, botTarget)", 1, true) ~= nil, "FinishKillExempt reads it")
	T.ok(string.find(retreat, "local hitTime = (bot:GetSecondsPerAttack() or 1.7) * hits", 1, true) ~= nil, "two hits")
	T.ok(string.find(retreat, "finish-keep why=rupture src=hard-retreat off=%s", 1, true) ~= nil, "the retreat line")
	T.ok(
		string.find(retreat, "and (outnumbered or bot._outnumberedLeaveUntil ~= nil)", 1, true) ~= nil,
		"the retreat line prints only when a leave or its hold was turned off"
	)
end)
