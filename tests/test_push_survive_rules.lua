-- bots/lib/systems/push_rules.lua: the behind-tower survive estimate (#325, maintainer decision 2026-12-30 D4):
-- enemies seen near in the last few seconds and their ready disables count, not only the heroes in sight.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

T.test("survive: nobody unseen and no disable is the old figure", function()
	local R = rules()
	-- Game 272 t=1168, Terrorblade: heroDps=68 (204 over 3 s), towerDps=89, survive=7.5 -> about 1178 HP.
	local survive, heroDps, disable, fill = R.SurviveTime({ hp = 1178, towerDps = 89, estimates = { 120, 84 } })
	T.near(heroDps, 68, 0.01, "visible heroes only")
	T.near(survive, 1178 / (89 + 68), 0.01, "HP over tower + heroes")
	T.eq(disable, 0, "no disables")
	T.near(fill, 34, 0.01, "the mean visible damage per second")
end)

T.test("survive: enemies seen near in the last seconds add the mean visible estimate (game 272 t=1168)", function()
	local R = rules()
	-- Five could respond. If two were in sight and three more were seen near in the fog (the old line did not print
	-- those counts):
	local survive, heroDps = R.SurviveTime({ hp = 1178, towerDps = 89, estimates = { 120, 84 }, seenNear = 3 })
	T.near(heroDps, 68 + 3 * 34, 0.01, "three fogged heroes at the visible mean")
	T.ok(survive < 4.9, "now under the logged kill=4.9: no kill-first take")
	T.ok(not R.KillBeforeTower(4.9, survive), "KillBeforeTower refuses it")
end)

T.test("survive: a stun chain comes off the survive time", function()
	local R = rules()
	local base = R.SurviveTime({ hp = 1178, towerDps = 89, estimates = { 120, 84 } })
	local survive, _, disable = R.SurviveTime({ hp = 1178, towerDps = 89, estimates = { 120, 84 }, disableSecs = 3 })
	T.near(disable, 3.0, 0.01, "the chain seconds")
	T.near(survive, base - 3.0, 0.01, "held seconds come off")
	T.eq(R.SurviveTime({ hp = 100, towerDps = 100, disableSecs = 4 }), 0, "never below 0")
	T.eq(select(3, R.SurviveTime({ hp = 1000, disableSecs = -1 })), 0, "no negative chain")
end)

T.test("survive: the chain is the lane burst check's (two heroes with a ready disable)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	local Burst = require(GetScriptDirectory() .. "/lib/systems/lane_burst_rules")
	T.eq(Burst.ChainSecs({ { hero = 1, secs = 2 } }), 0, "one stun alone is no chain")
	T.near(Burst.ChainSecs({ { hero = 1, secs = 2 }, { hero = 2, secs = 1.5 } }), 3.5, 0.01, "two heroes chain")
end)

T.test("survive: missing reads fall back without an error", function()
	local R = rules()
	local survive, heroDps, disable, fill = R.SurviveTime({ hp = 1500, seenNear = 2 })
	T.near(survive, 1500 / R.SURVIVE_TOWER_DPS, 0.01, "tower fallback, no visible estimate to fill with")
	T.eq(heroDps, 0, "no hero damage")
	T.eq(disable, 0, "no disables")
	T.eq(fill, 0, "no fill")
	-- A failed read (0) is not averaged into the fill.
	local _, dps = R.SurviveTime({ hp = 1000, towerDps = 100, estimates = { 0, 90 }, seenNear = 1 })
	T.near(dps, 30 + 30, 0.01, "the fill is the mean of the positive estimates")
	T.ok(R.SurviveTime(nil) >= 0, "nil input")
end)
