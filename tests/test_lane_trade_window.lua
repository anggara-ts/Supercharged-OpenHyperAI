-- bots/lib/systems/lane_trade_window.lua (#592 round 3): the laning mode keeps AttackUnit on a Cold Snapped target
-- until the window ends (maintainer, 2026-12-27: "yes agree for cold snap").
local T = ...

local function window()
	T.stub.reset({ hero = "npc_dota_hero_invoker" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_trade_window")
end

local function facts(extra)
	local s = {
		valid = true,
		hp = 0.8,
		towerBlocked = false,
		creepsOnHim = 0,
		dist = 500,
		attackRange = 600,
		chase = false,
		timeLeft = 2,
		debuffOn = true,
		age = 1,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("trade window: holds while the debuff is on and he is safe", function()
	local W = window()
	local hold, why = W.Verdict(facts())
	T.eq(hold, true)
	T.eq(why, "hold")
	-- No debuff to watch (nil): the time decides.
	local noDebuff = facts()
	noDebuff.debuffOn = nil
	T.eq((W.Verdict(noDebuff)), true)
end)

T.test("trade window: ends on HP, tower, creeps, range without a chase, time and the debuff", function()
	local W = window()
	T.eq(select(2, W.Verdict(facts({ valid = false }))), "gone")
	T.eq(select(2, W.Verdict(facts({ timeLeft = 0 }))), "time")
	T.eq(select(2, W.Verdict(facts({ debuffOn = false }))), "debuff")
	T.eq(select(2, W.Verdict(facts({ debuffOn = false, age = 0.2 }))), "hold", "the debuff may still be landing")
	T.eq(select(2, W.Verdict(facts({ hp = 0.44 }))), "hp")
	T.eq(select(2, W.Verdict(facts({ towerBlocked = true }))), "tower")
	T.eq(select(2, W.Verdict(facts({ creepsOnHim = 3 }))), "creeps")
	T.eq(select(2, W.Verdict(facts({ dist = 760 }))), "range", "760 > 600 + 150")
	T.eq(select(2, W.Verdict(facts({ dist = 760, chase = true }))), "hold", "he may step after the target")
end)
