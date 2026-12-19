-- bots/lib/systems/lane_creep_wave_rules.lua: a laner hit by enemy lane creeps fights back when it kills them
-- clearly faster than they kill it, else leaves, and holds the choice (#386, maintainer live game).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_creep_wave_rules")
end

local function state(extra)
	local s = { pos = 1, hp = 0.8, attackers = 3, heroNear = false, inReach = true, killSecs = 3, dieSecs = 10 }
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("creep wave: kill secs count whole hits of each creep", function()
	local R = rules()
	T.eq(R.KillSecs({ 100, 50 }, 50, 1.5), 4.5)
	T.eq(R.KillSecs({ 10 }, 0, 1.5), math.huge)
end)

T.test("creep wave: die secs use the creeps' damage per second and the armor", function()
	local R = rules()
	T.near(R.ArmorMultiplier(0), 1, 0.001)
	T.near(R.ArmorMultiplier(5), 0.769, 0.001)
	T.near(
		R.DieSecs(600, { { damage = 20, secondsPerAttack = 1 }, { damage = 20, secondsPerAttack = 1 } }, 0),
		15,
		0.01
	)
	T.eq(R.DieSecs(600, {}, 0), math.huge)
end)

T.test("creep wave: kills them well before they kill it: fight", function()
	local R = rules()
	local act, why = R.Decide(state(), nil, 100)
	T.eq(act, "fight")
	T.eq(why, "faster")
end)

T.test("creep wave: they kill it first (Templar Assassin 5 creeps at 0.53): leave", function()
	local R = rules()
	local act, why = R.Decide(state({ killSecs = 9, dieSecs = 10.7 }), nil, 100)
	T.eq(act, "leave")
	T.eq(why, "slower")
end)

T.test("creep wave: hero set to punish, no creep in reach, low HP: leave", function()
	local R = rules()
	T.eq(select(2, R.Decide(state({ heroNear = true }), nil, 100)), "hero")
	T.eq(select(2, R.Decide(state({ inReach = false }), nil, 100)), "reach")
	T.eq(select(2, R.Decide(state({ hp = 0.2 }), nil, 100)), "hp")
end)

T.test("creep wave: supports and no creep on the bot: no choice", function()
	local R = rules()
	T.eq((R.Decide(state({ pos = 5 }), nil, 100)), nil)
	T.eq((R.Decide(state({ attackers = 0 }), nil, 100)), nil)
end)

-- Live game on build 7132d75, 7:00-7:40: Dazzle (pos 5) alone in the top lane, HP 0.67-0.93, 1-3 enemy lane creeps on him, his core
-- Templar Assassin elsewhere: he only stepped away (creep-aggro-step / creep-aggro-end, 0 last hits that minute).
local function dazzle(extra)
	local s = { pos = 5, hp = 0.81, coreDist = nil, heroDist = nil, heroSeenAgo = nil, on = false }
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test(
	"creep wave: a support with no core and no enemy hero near plays the lane like a core (live game 7132d75)",
	function()
		local R = rules()
		local on, why = R.SupportFarm(dazzle())
		T.eq(on, true, "no core, no hero, HP 0.81")
		T.eq(why, "no-core")
		T.eq((R.SupportFarm(dazzle({ coreDist = 1450 }))), true, "core 1450 away: past 1200 + 200")
		T.eq((R.SupportFarm(dazzle({ hp = 0.67 }))), true, "HP 0.67 (t=431)")
		-- One melee creep on him (t=424-438, attackers=1): his hits kill it before it kills him.
		local act, actWhy = R.Decide(
			state({ pos = 5, hp = 0.76, attackers = 1, killSecs = 15, dieSecs = 27, supportFarm = true }),
			nil,
			424
		)
		T.eq(act, "fight", "hits the creep on him back")
		T.eq(actWhy, "faster")
		-- Three full creeps on him (t=422, t=431): they kill him first, he leaves.
		T.eq(
			(
				R.Decide(
					state({ pos = 5, hp = 0.81, attackers = 3, killSecs = 45, dieSecs = 9, supportFarm = true }),
					nil,
					422
				)
			),
			"leave"
		)
		-- The same support without the flag keeps the plain step.
		T.eq((R.Decide(state({ pos = 5, attackers = 1, killSecs = 15, dieSecs = 27 }), nil, 424)), nil)
	end
)

T.test("creep wave: a core near, an enemy hero near or just seen, or low HP: the support yields again", function()
	local R = rules()
	-- t=408: Templar Assassin next to him (LH yield why=core-swing): the support rules.
	T.eq(select(2, R.SupportFarm(dazzle({ coreDist = 700 }))), "core")
	T.eq(select(2, R.SupportFarm(dazzle({ coreDist = 1150, on = true }))), "core", "a core back within 1200 ends it")
	T.eq((R.SupportFarm(dazzle({ coreDist = 1300, on = true }))), true, "1300 keeps a running one")
	T.eq((R.SupportFarm(dazzle({ coreDist = 1300 }))), false, "1300 does not start one")
	T.eq(select(2, R.SupportFarm(dazzle({ heroDist = 900 }))), "hero")
	T.eq(select(2, R.SupportFarm(dazzle({ heroSeenAgo = 2 }))), "hero", "seen 2s ago")
	T.eq((R.SupportFarm(dazzle({ heroSeenAgo = 3.5 }))), true, "seen 3.5s ago")
	T.eq(select(2, R.SupportFarm(dazzle({ hp = 0.48 }))), "hp", "under 0.5 it does not start")
	T.eq((R.SupportFarm(dazzle({ hp = 0.48, on = true }))), true, "a running one keeps going to 0.45")
	T.eq(select(2, R.SupportFarm(dazzle({ hp = 0.44, on = true }))), "hp")
	T.eq(select(2, R.SupportFarm(dazzle({ pos = 1 }))), "core-role")
end)

T.test("creep wave: a choice is held 2s against the numbers, then flips", function()
	local R = rules()
	local slower = state({ killSecs = 9, dieSecs = 10.7 })
	local act, why, held = R.Decide(slower, { act = "fight", at = 100 }, 101)
	T.eq(act, "fight")
	T.eq(why, "hold")
	T.eq(held, true)
	act = R.Decide(slower, { act = "fight", at = 100 }, 102.5)
	T.eq(act, "leave")
	act = R.Decide(state(), { act = "leave", at = 100 }, 101)
	T.eq(act, "leave")
	act = R.Decide(state(), { act = "leave", at = 100 }, 102.5)
	T.eq(act, "fight")
end)

T.test("creep wave: a held fight ends at once when it cannot go on", function()
	local R = rules()
	T.eq((R.Decide(state({ heroNear = true }), { act = "fight", at = 100 }, 100.5)), "leave")
	T.eq((R.Decide(state({ inReach = false }), { act = "fight", at = 100 }, 100.5)), "leave")
	T.eq((R.Decide(state({ dieSecs = 1, killSecs = 9 }), { act = "fight", at = 100 }, 100.5)), "leave")
end)
