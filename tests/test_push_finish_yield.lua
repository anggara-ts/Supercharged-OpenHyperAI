-- bots/lib/systems/push_rules.lua / push.lua / ability_item_usage_generic.lua: the no-creep tower-deflect walk-out
-- yields to a finish hold on a low tower with allies there (PushRules.FinishDeflectYield, Push.FinishDeflectYieldNow,
-- Usage.DeflectFinishYield; #87, the maintainer's default of 2026-12-24). Game 242 t=791-800 (Radiant's mid T1 at 393
-- HP, fell at t=836) and game 244 t=1228-1230 (the same tower at 423 HP).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_shadow_demon" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(a, b)
	return tostring(a) .. "/" .. tostring(b)
end

local function countPrinted(text)
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test(
	"finish yield: a finish hold on a low tower with two allies at it keeps the bot hitting (game 242 t=797)",
	function()
		local R = rules()
		-- Shadow Demon at t=797 on 393 of 1800 HP (0.22), Earthshaker and Keeper there: health about 620 at 0.56, the
		-- tower's 430 in 5s on him, our 5s estimate 1054 and nothing measured yet (real=0: nobody had hit it).
		local s = { holding = true, towerHp = 393, towerHpRatio = 0.22, allies = 2, health = 620, hp = 0.56 }
		s.towerDamage5s, s.damage5s, s.real5s = 430, 1054, 0
		T.eq(pair(R.FinishDeflectYield(s)), "true/finish", "393 / (1054 / 5) = 1.9s of shots: 620 - 160 >= 0.4 * 1107")
		s.real5s = 100
		T.eq(
			pair(R.FinishDeflectYield(s)),
			"false/dies",
			"the measured 100 in 5s: 20s of shots, he would not outlive them"
		)
		s.real5s, s.health, s.hp = 0, 500, 0.45
		T.eq(pair(R.FinishDeflectYield(s)), "false/dies", "0.45: 500 - 160 = 340 < 0.4 * 1111")
		s.health, s.hp = 620, 0.56
		s.allies = 1
		T.eq(pair(R.FinishDeflectYield(s)), "false/allies", "one other ally: the walk-out, as before")
		s.allies, s.towerHpRatio = 2, 0.25
		T.eq(pair(R.FinishDeflectYield(s)), "false/hp", "25%: not a low tower")
		s.towerHpRatio, s.glyphed = 0.22, true
		T.eq(pair(R.FinishDeflectYield(s)), "false/glyph", "glyphed")
		s.glyphed, s.holding = nil, false
		T.eq(pair(R.FinishDeflectYield(s)), "false/no-hold", "no finish hold on it")
		s.holding, s.health = true, nil
		T.eq(pair(R.FinishDeflectYield(s)), "false/no-health", "no health read")
		-- Game 244 t=1228, Earthshaker: 423 HP (0.235), Death Prophet and Shadow Demon there, estimate 1492, health
		-- about 1000 at 0.92.
		local es = { holding = true, towerHp = 423, towerHpRatio = 0.235, allies = 2, health = 1000, hp = 0.92 }
		es.towerDamage5s, es.damage5s = 430, 1492
		T.eq(pair(R.FinishDeflectYield(es)), "true/finish", "game 244: yields")
	end
)

T.test("finish yield: the hold's tanking drop waits on it, its other drops do not", function()
	local R = rules()
	local s = { towerAlive = true, allies = 3, enemiesNear = 0, damage5s = 1054, towerHp = 393, hp = 0.56, age = 1 }
	s.tanking, s.real5s, s.hitting, s.selfHitting = true, 0, 1, false
	s.health, s.towerDamage5s = 620, 430
	T.eq(select(2, R.FinishHold(s)), "tanking", "another of ours hits it: the tanking drop, as before")
	s.deflectYield = true
	T.eq(pair(R.FinishHold(s)), "true/ok", "the yield: kept, he hits on")
	T.eq(R.FinishKeepWhy(s, "ok"), "tank-yield", "the finish-hold-keep line")
	s.hitting = 0
	T.eq(select(2, R.FinishHold(s)), "tank-alone", "nobody else hits and nobody walks in: tank-alone still drops it")
	s.hitting, s.hp = 1, 0.25
	T.eq(select(2, R.FinishHold(s)), "low-hp", "low HP still ends it")
end)

T.test("finish yield: push.lua answers the item think from the hold's read, one line per 5s", function()
	T.stub.reset({ hero = "npc_dota_hero_shadow_demon", time = 797 })
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	local tower = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_mid",
		team = TEAM_RADIANT,
		loc = Vector(0, 0, 0),
		hero = false,
		maxHp = 1800,
	})
	T.stub.printed = {}
	T.eq(Push.FinishDeflectYieldNow(bot, tower, "no-creep", "start"), false, "no hold: no yield")
	local read = { at = 797, ok = true, why = "finish", allies = 2, ratio = 0.22, towerHp = 393 }
	bot._finishHold = { lane = LANE_MID, tower = tower, start = 796, yieldRead = read }
	bot._finishHoldActiveAt = 797
	T.eq(Push.FinishDeflectYieldNow(bot, tower, "no-creep", "start"), true, "the hold's read says yield")
	T.eq(
		countPrinted("deflect-yield why=finish towerHp=393 ratio=0.22 allies=2 hp="),
		1,
		"the line: " .. tostring(T.stub.printed[#T.stub.printed])
	)
	T.eq(countPrinted("from=no-creep phase=start lane=" .. tostring(LANE_MID)), 1, "from, phase and lane")
	T.eq(Push.FinishDeflectYieldNow(bot, tower, "no-creep", "walk"), true, "still yields")
	T.eq(countPrinted("deflect-yield"), 1, "no second line within 5s")
	local other = T.stub.newUnit({ name = "npc_dota_goodguys_tower2_mid", team = TEAM_RADIANT, hero = false })
	T.eq(Push.FinishDeflectYieldNow(bot, other, "no-creep", "start"), false, "another tower: no yield")
	read.ok = false
	T.eq(Push.FinishDeflectYieldNow(bot, tower, "no-creep", "start"), false, "the read says no")
	read.ok, read.at = true, 795.5
	T.eq(Push.FinishDeflectYieldNow(bot, tower, "no-creep", "start"), false, "a read over 1s old")
	read.at, bot._finishHoldActiveAt = 797, 795
	T.eq(Push.FinishDeflectYieldNow(bot, tower, "no-creep", "start"), false, "a hold not kept in the last second")
end)

-- The item think on the stub: a no-creep back-off under an enemy tower on a straight lane (as
-- tests/test_deflect_walk_rules.lua's walkSetup). Stub top lane: y = 3000, the Radiant tower at -2000,3000.
local function walkSetup()
	local bot = T.stub.reset({ hero = "npc_dota_hero_sniper", team = TEAM_DIRE, time = 1503 })
	bot._loc = Vector(-1500, 3400, 0)
	GetAmountAlongLane = function(lane, loc)
		if lane == LANE_TOP then
			return { amount = (loc.x + 6000) / 12000, distance = math.abs(loc.y - 3000) }
		end
		return { amount = 0.5, distance = 5000 }
	end
	local tower = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_top",
		team = TEAM_RADIANT,
		loc = Vector(-2000, 3000, 0),
		hero = false,
		maxHp = 1800,
	})
	function tower:IsBuilding()
		return true
	end
	function tower:CanBeSeen()
		return true
	end
	function tower:GetAttackTarget()
		return bot
	end
	function tower:GetAttackRange()
		return 700
	end
	function tower:GetBoundingRadius()
		return 0
	end
	function bot:GetBoundingRadius()
		return 0
	end
	local orders = {}
	function bot:Action_MoveToLocation(loc)
		orders[#orders + 1] = { kind = "path", x = loc.x, y = loc.y }
	end
	function bot:Action_MoveDirectly(loc)
		orders[#orders + 1] = { kind = "direct", x = loc.x, y = loc.y }
	end
	local ok, Usage = T.stub.load("ability_item_usage_generic")
	T.ok(ok, "ability_item_usage_generic loads: " .. tostring(Usage))
	T.stub.printed = {}
	return bot, Usage, tower, orders
end

local function holdOn(bot, tower, now)
	bot._finishHold = {
		lane = LANE_TOP,
		tower = tower,
		start = now - 1,
		yieldRead = { at = now, ok = true, why = "finish", allies = 2, ratio = 0.2, towerHp = 360 },
	}
	bot._finishHoldActiveAt = now
	bot._deflectYieldLogAt = nil
end

T.test("finish yield: no back-off walk-out while the hold yields, and a running one ends why=finish", function()
	local bot, Usage, tower, orders = walkSetup()
	local t0 = T.stub.time
	holdOn(bot, tower, t0)
	T.eq(Usage.BackOffTower(tower, "no-creep"), "finish", "the hold yields: no walk-out")
	T.eq(bot._deaggroWalk, nil, "no walk state, so no mode hold")
	T.eq(#orders, 0, "no move order")
	T.eq(countPrinted("deflect-yield why=finish"), 1, "the yield line")
	T.eq(countPrinted("from=no-creep phase=start"), 1, "phase=start")
	-- Without the hold the walk-out starts as before; the hold's read then ends it on the next think.
	bot._finishHold = nil
	T.eq(Usage.BackOffTower(tower, "no-creep"), "walk", "no hold: the walk-out starts")
	T.stub.time = t0 + 0.3
	holdOn(bot, tower, T.stub.time)
	T.eq(Usage.WalkAfterDeflect(), false, "the walk-out ends")
	T.eq(bot._deaggroWalk, nil, "no walk state")
	T.eq(countPrinted("tower-deflect-walk-end why=finish phase=walk"), 1, "the walk end line")
	T.eq(countPrinted("from=no-creep phase=walk"), 1, "the yield line, phase=walk")
	-- A hold on another tower does not stop it.
	bot._finishHold = nil
	T.eq(Usage.BackOffTower(tower, "no-creep"), "walk", "the walk-out starts again")
	local other = T.stub.newUnit({ name = "npc_dota_goodguys_tower2_top", team = TEAM_RADIANT, hero = false })
	T.stub.time = t0 + 0.6
	holdOn(bot, other, T.stub.time)
	T.eq(Usage.WalkAfterDeflect(), true, "a hold on another tower: still walking")
	T.eq(countPrinted("tower-deflect-walk-end why=finish"), 1, "no second end line")
end)

-- #327 item 62 (headless game 359 t=2599-2616: Magnus and Invoker walked out of the Dire mid T3's reach on each tower
-- shot while their stay, act=finish-here, had them hit it): the back-off walk-out yields to a fresh stay on that tower.
T.test(
	"stay yield: no back-off walk-out while the bot's stay is fresh on that tower, and a running one ends",
	function()
		local bot, Usage, tower, orders = walkSetup()
		local t0 = T.stub.time
		bot._stayHere = { tower = tower, at = t0 - 0.2, towerHp = 1800 }
		T.eq(Usage.BackOffTower(tower, "no-creep"), "stay", "the stay yields: no walk-out")
		T.eq(bot._deaggroWalk, nil, "no walk state, so no mode hold")
		T.eq(#orders, 0, "no move order")
		T.eq(countPrinted("stay-deflect-yield tower=goodguys_tower1_top"), 1, "the yield line")
		T.eq(Usage.BackOffTower(tower, "no-creep"), "stay", "still yields")
		T.eq(countPrinted("stay-deflect-yield"), 1, "no second line within 3 s")
		-- A stale stay: the walk-out starts; a fresh stay then ends it.
		bot._stayHere.at = t0 - 2
		T.eq(Usage.BackOffTower(tower, "no-creep"), "walk", "stale stay: the walk-out starts")
		T.stub.time = t0 + 0.3
		bot._stayHere = { tower = tower, at = T.stub.time, towerHp = 1800 }
		T.eq(Usage.WalkAfterDeflect(), false, "the walk-out ends")
		T.eq(countPrinted("tower-deflect-walk-end why=stay phase=walk"), 1, "the walk end line")
		-- A stay on another tower does not stop a walk-out.
		local other = T.stub.newUnit({ name = "npc_dota_goodguys_tower2_top", team = TEAM_RADIANT, hero = false })
		bot._stayHere = { tower = other, at = T.stub.time, towerHp = 2000 }
		T.eq(Usage.BackOffTower(tower, "no-creep"), "walk", "another tower: the walk-out starts")
	end
)
