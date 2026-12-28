-- bots/lib/systems/dive_rules.lua DiveRules.TowerHoldFinish: retreat's tower hold hits a tower that falls to this bot's
-- own hit or two instead of walking out (#12, live game 213 22:52-23:03, Dire's mid T1 at 41 HP).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/dive_rules")
end

local function situation(overrides)
	-- t=1352 Bloodseeker: `tower-hold-run why=not-killable dist=612 hp=0.78`, the tower at 41 HP (ratio 0.02). The hit
	-- (60 after armor), the walk in (0.7s) and the attack timings are assumed; the log has none of them.
	local s = {
		attackable = true,
		towerHp = 41,
		towerHpRatio = 0.02,
		hitDamage = 60,
		walkSecs = 0.7,
		windup = 0.3,
		spa = 1.2,
		hp = 0.78,
		enemies = 1,
		allies = 3,
	}
	for key, value in pairs(overrides or {}) do
		s[key] = value
	end
	return s
end

T.test("tower hold finish: a 41 HP tower is hit, not walked away from (live game 213)", function()
	local R = rules()
	local go, why, hits, secs = R.TowerHoldFinish(situation())
	T.eq(go, true, "one hit kills it")
	T.eq(why, "finish")
	T.eq(hits, 1)
	T.near(secs, 1.0, 0.01, "0.7s walk + 0.3s wind-up")
	-- Primal Beast at 866: about 1.7s to walk in.
	T.eq(R.TowerHoldFinish(situation({ walkSecs = 1.7 })), true, "2.0s: in time")
	T.eq(select(2, R.TowerHoldFinish(situation({ walkSecs = 3 }))), "slow", "3.3s: walks out")
end)

T.test("tower hold finish: only a tower one or two hits (or under 5%) from falling, the bot safe enough", function()
	local R = rules()
	T.eq(select(2, R.TowerHoldFinish(situation({ towerHp = 200, towerHpRatio = 0.1 }))), "hits", "4 hits: walks out")
	T.eq(R.TowerHoldFinish(situation({ towerHp = 110, towerHpRatio = 0.06 })), true, "2 hits: 0.7 + 0.3 + 1.2 = 2.2s")
	local s = situation({ towerHp = 100, towerHpRatio = 0.04, hitDamage = 30 })
	T.eq(select(2, R.TowerHoldFinish(s)), "slow", "under 5% but 4 hits take 4.6s")
	s.spa = 0.6
	T.eq(R.TowerHoldFinish(s), true, "4 fast hits in 2.8s")
	T.eq(select(2, R.TowerHoldFinish(situation({ hp = 0.3 }))), "hp", "under 35% HP: walks out")
	T.eq(select(2, R.TowerHoldFinish(situation({ enemies = 3 }))), "enemies", "as many enemies as ours")
	T.eq(select(2, R.TowerHoldFinish(situation({ enemies = 1, allies = 1 }))), "enemies", "alone with an enemy")
	T.eq(R.TowerHoldFinish(situation({ enemies = 0, allies = 1 })), true, "alone, no enemy near")
	T.eq(select(2, R.TowerHoldFinish(situation({ attackable = false }))), "closed", "Glyphed or invulnerable")
	T.eq(select(2, R.TowerHoldFinish(situation({ hitDamage = 0 }))), "closed", "no hit read")
end)
