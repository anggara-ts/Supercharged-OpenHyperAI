-- bots/lib/systems/push_rules.lua: a pushing bot standing at our own base with no creep of the wave in its hit range does
-- not wait (PushRules.GatherAct atOwnBase; #87 item 222, game 242: Io t=1821-1823 at our mid T3, Bloodseeker
-- t=2443-2445 at our bottom T3, Primal Beast t=2565-2567, each `wait why=no-target`, then why=hold and why=spot with
-- no enemy hero near).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_wisp" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(act, why)
	return tostring(act) .. "/" .. tostring(why)
end

T.test("gather act at our own base with no creep to hit: no wait (game 242 Io t=1821-1823)", function()
	local R = rules()
	-- t=1821: `act=wait why=no-target attackers=1 toDie=99.0 hp=1.00 target=-`, at our mid T3, no enemy hero near.
	local s = {
		heroesNear = 0,
		creepsOnMe = 1,
		underTower = false,
		hp = 1.0,
		toDie = 99,
		noTarget = true,
		ownBase = false,
		atOwnBase = true,
	}
	T.eq(pair(R.GatherAct(s)), "nil/own-base-step", "t=1821: no no-target step-out at our base")
	-- t=1822: `why=hold waited=1.0`, nothing on him.
	s.creepsOnMe, s.noTarget, s.waitAge, s.spotHolding = 0, false, 1.0, true
	T.eq(pair(R.GatherAct(s)), "nil/own-base-step", "t=1822: no 2s hold at our base")
	-- t=1823: `why=spot waited=2.0`.
	s.waitAge = 2.0
	T.eq(pair(R.GatherAct(s)), "nil/own-base-step", "t=1823: no spot hold at our base")
	-- Hurt with a creep on him but out of its range: no hurt wait either while the creeps do not kill him soon.
	s = { heroesNear = 0, creepsOnMe = 1, hp = 0.3, toDie = 20, noTarget = true, atOwnBase = true }
	T.eq(pair(R.GatherAct(s)), "nil/own-base-step", "HP 0.3, toDie 20: the push's step")
end)

T.test("gather act at our own base: the old answers where they still apply", function()
	local R = rules()
	-- The creeps kill the bot within GATHER_OWN_BASE_MIN_SECONDS: the hurt wait still steps out.
	local s = {
		heroesNear = 0,
		creepsOnMe = 4,
		hp = 0.1,
		toDie = R.GATHER_OWN_BASE_MIN_SECONDS - 0.5,
		noTarget = true,
		atOwnBase = true,
	}
	T.eq(pair(R.GatherAct(s)), "wait/low", "dies to the wave: steps out")
	-- A creep to hit at our base: the own-base hit, as before.
	s = { heroesNear = 0, creepsOnMe = 1, hp = 1.0, toDie = 99, ownBase = true, atOwnBase = true }
	T.eq(pair(R.GatherAct(s)), "creeps/own-base", "the own-base hit comes first")
	-- A creep in range that the own-base read did not name: still hit, not skipped.
	s = { heroesNear = 0, creepsOnMe = 1, hp = 1.0, toDie = 99, noTarget = false, atOwnBase = true }
	T.eq(pair(R.GatherAct(s)), "creeps/hit", "a target in range is hit")
	-- An enemy hero within 1000: the push's hero rules first.
	s = { heroesNear = 1, creepsOnMe = 1, hp = 1.0, toDie = 99, noTarget = true, atOwnBase = true }
	T.eq(pair(R.GatherAct(s)), "nil/heroes", "a hero near")
	-- The latched creep is still hit at our base.
	s = { heroesNear = 0, creepsOnMe = 0, hp = 1.0, toDie = 99, latched = true, atOwnBase = true }
	T.eq(pair(R.GatherAct(s)), "creeps/latch", "the latch")
	-- Away from our base: the waits as before.
	s = { heroesNear = 0, creepsOnMe = 1, hp = 1.0, toDie = 99, noTarget = true, atOwnBase = false }
	T.eq(pair(R.GatherAct(s)), "wait/no-target", "not our base: the no-target step-out")
	s = { heroesNear = 0, creepsOnMe = 0, hp = 1.0, toDie = 99, waitAge = 1.0 }
	T.eq(pair(R.GatherAct(s)), "wait/hold", "atOwnBase not read: the hold")
	s.waitAge, s.spotHolding = 2.0, true
	T.eq(pair(R.GatherAct(s)), "wait/spot", "atOwnBase not read: the spot")
	-- Under an enemy tower (none stands in our base, so atOwnBase is false there; the rule still answers first).
	s = { heroesNear = 0, creepsOnMe = 1, underTower = true, hp = 1.0, toDie = 99, atOwnBase = true }
	T.eq(pair(R.GatherAct(s)), "wait/tower", "under a tower")
end)

T.test(
	"own base read on the bot alone: within 1600 of our T3 / barracks / T4 / Ancient, no hero, no enemy tower",
	function()
		local R = rules()
		local range = R.GATHER_OWN_BASE_RANGE
		T.ok(R.GatherOwnBase({ heroesNear = 0, enemyTowers = 0, botDist = range }), "the bot at the edge")
		T.ok(not R.GatherOwnBase({ heroesNear = 0, enemyTowers = 0, botDist = range + 1 }), "out in a lane")
		T.ok(not R.GatherOwnBase({ heroesNear = 1, enemyTowers = 0, botDist = 500 }), "a hero within 1600")
		T.ok(not R.GatherOwnBase({ heroesNear = 0, enemyTowers = 1, botDist = 500 }), "an enemy tower near")
	end
)
