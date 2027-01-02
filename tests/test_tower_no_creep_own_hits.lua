-- bots/lib/systems/push_rules.lua PushRules.TowerNoCreepOwnHits: the no-creep hold gives way to a tower this bot
-- finishes with its own hit or two (#12, live game 213 22:47-23:03, Dire's mid T1 at 41 HP, `groupDps=0 act=hold`).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(a, b)
	return tostring(a) .. "/" .. tostring(b)
end

local function situation(overrides)
	-- t=1367 Bloodseeker: `tower-no-creep-hold tower=badguys_tower1_mid towerHp=41 groupDps=0 fallSecs=- front=2320
	-- act=hold`. His hit (60 after armor), the walk from the reach's edge (1.4s), the attack timings, the tower's damage
	-- on him (100/s) and his HP (1100) are assumed; the log has none of them.
	local s = {
		creepsNear = 0,
		frontToTower = 2320,
		towerHp = 41,
		groupDps = 0,
		towerDps = 100,
		health = 1100,
		backdoor = false,
		ownHitDamage = 60,
		ownInsideWalk = 1.4,
		ownWindup = 0.3,
		ownSpa = 1.2,
	}
	for key, value in pairs(overrides or {}) do
		s[key] = value
	end
	return s
end

T.test("no-creep hold: a tower one hit from falling lets the bot in (live game 213 t=1367)", function()
	local R = rules()
	local verdict, secs, why, hits = R.TowerNoCreepHold(situation())
	T.eq(verdict, "go", "one hit kills it")
	T.eq(why, "own-hits")
	T.eq(hits, 1)
	T.near(secs, 1.7, 0.01, "1.4s walk inside the reach + 0.3s wind-up")
	T.eq((R.TowerNoCreepHold(situation({ ownHitDamage = 0 }))), "hold", "no hit read: the old hold")
	T.eq((R.TowerNoCreepHold(situation({ stepOutSince = 1 }))), "go", "a step-out does not hold a 1-hit tower")
end)

T.test("no-creep hold: own hits only for one or two quick hits the bot survives, any tier", function()
	local R = rules()
	T.eq(pair(R.TowerNoCreepOwnHits(situation({ towerHp = 110 }))), "true/2", "2 hits in 2.9s")
	T.eq(pair(R.TowerNoCreepOwnHits(situation({ towerHp = 130 }))), "false/3", "3 hits: hold")
	T.eq(pair(R.TowerNoCreepOwnHits(situation({ towerHp = 110, ownSpa = 1.8 }))), "false/2", "3.5s: too slow")
	T.eq(pair(R.TowerNoCreepOwnHits(situation({ health = 250 }))), "false/1", "170 taken is over 60% of 250 HP")
	-- A T2 (backdoor protection): 40% of the hit stays, and it regenerates 90 per second until the hits land.
	local big = situation({ backdoor = true, towerHp = 20, ownHitDamage = 500 })
	T.eq(pair(R.TowerNoCreepOwnHits(big)), "true/1", "200 a hit against 20 + 90 * 1.7 = 173")
	T.eq((R.TowerNoCreepOwnHits(situation({ backdoor = true }))), false, "24 a hit: the regen outruns it")
	T.eq((R.TowerNoCreepOwnHits(situation({ towerHp = 0 }))), false, "no tower")
end)
