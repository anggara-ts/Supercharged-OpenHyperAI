-- bots/lib/systems/tower_threat.lua (#285): "a tower that exists or can hit me". Fu.IsValidBuilding rejects an
-- invulnerable or unseen tower, so a protected T2, a Glyphed tower and a tower in the fog read as no tower (game 087).
-- Also its callers: DeepTower (same answers for a seen tower, the game files' range for one in the fog), the brewling
-- tower rules (GetNearbyTowers is nil for a non-hero) and the strength push's fogged target HP (game 245).
local T = ...
local Stub = T.stub

local function tower(name, team, loc, opts)
	opts = opts or {}
	local unit = Stub.newUnit({ name = name, team = team, loc = loc, hero = false, hp = opts.hp, maxHp = opts.maxHp })
	unit.IsBuilding = function()
		return true
	end
	unit.IsInvulnerable = function()
		return opts.invulnerable == true
	end
	unit.CanBeSeen = function()
		return opts.unseen ~= true
	end
	if opts.alive == false then
		unit._alive = false
	end
	if opts.range ~= nil then
		unit.GetAttackRange = function()
			return opts.range
		end
	end
	return unit
end

T.test("tower threat: RangeRule reads the engine for a seen tower and the game files otherwise", function()
	Stub.reset({ hero = "npc_dota_hero_lina", time = 600 })
	local TowerThreat = require(GetScriptDirectory() .. "/lib/systems/tower_threat")
	local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
	T.eq(TowerThreat.RangeRule(true, 750, 2), 750, "seen: the engine's range")
	T.eq(TowerThreat.RangeRule(false, 200, 2), GameValues.Tower[2].AttackRange, "fog: the tier's range, not 200")
	T.eq(TowerThreat.RangeRule(false, nil, 3), GameValues.Tower[3].AttackRange, "fog, no read: the tier's range")
	T.eq(TowerThreat.RangeRule(true, nil, 4), GameValues.Tower[4].AttackRange, "seen, no read: the tier's range")
	T.eq(TowerThreat.RangeRule(true, 0, nil), GameValues.Tower[1].AttackRange, "no tier: tier 1's")
	T.eq(GameValues.Tower[2].AttackRange, 700, "7.42 npc_units.txt: a T2 reaches 700")
end)

T.test("tower threat: KnownHp keeps a fogged tower's last seen HP", function()
	Stub.reset({ hero = "npc_dota_hero_lina", time = 600 })
	local TowerThreat = require(GetScriptDirectory() .. "/lib/systems/tower_threat")
	local hp, src, age = TowerThreat.KnownHp(0.8, 0.5, 10)
	T.eq(hp, 0.8, "seen now wins")
	T.eq(src, "seen", "src seen")
	T.eq(age, 0, "age 0")
	hp, src, age = TowerThreat.KnownHp(nil, 0.57, 79.4)
	T.eq(hp, 0.57, "fog: the last seen ratio")
	T.eq(src, "last", "src last")
	T.near(age, 79.4, 1e-9, "its age")
	hp, src, age = TowerThreat.KnownHp(nil, nil, nil)
	T.eq(hp, nil, "never seen: nil (the caller's default)")
	T.eq(src, "none", "src none")
	T.eq(age, nil, "no age")
end)

T.test("tower threat: Stands accepts invulnerable and unseen towers, not dead or missing ones", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lina", time = 600 })
	local TowerThreat = require(GetScriptDirectory() .. "/lib/systems/tower_threat")
	local enemyTeam = GetOpposingTeam()
	local here = bot:GetLocation()
	T.eq(TowerThreat.Stands(nil), false, "nil")
	T.eq(TowerThreat.Stands(3), false, "a number (a player id)")
	local protected = tower("npc_dota_badguys_tower2_mid", enemyTeam, here, { invulnerable = true })
	local fogged = tower("npc_dota_badguys_tower3_mid", enemyTeam, here, { unseen = true })
	local dead = tower("npc_dota_badguys_tower1_mid", enemyTeam, here, { alive = false })
	T.eq(TowerThreat.Stands(protected), true, "a protected T2 stands")
	T.eq(TowerThreat.Stands(fogged), true, "a fogged T3 stands")
	T.eq(TowerThreat.Stands(dead), false, "a dead tower does not")
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	T.eq(Fu.IsValidBuilding(protected), false, "the old check misses the protected T2")
	T.eq(Fu.IsValidBuilding(fogged), false, "and the fogged T3")
end)

T.test("tower threat: Near lists a team's towers by id, nearest first, seen or not", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lina", time = 600 })
	local TowerThreat = require(GetScriptDirectory() .. "/lib/systems/tower_threat")
	local enemyTeam = GetOpposingTeam()
	local here = bot:GetLocation()
	T.eq(#TowerThreat.Near(enemyTeam, here, 1600), 0, "no towers: empty")
	local t1 = tower("npc_dota_badguys_tower1_mid", enemyTeam, here + Vector(900, 0, 0))
	local t2 = tower("npc_dota_badguys_tower2_mid", enemyTeam, here + Vector(300, 0, 0), { invulnerable = true })
	local t3 = tower("npc_dota_badguys_tower3_mid", enemyTeam, here + Vector(0, 1200, 0), { unseen = true })
	local far = tower("npc_dota_badguys_tower1_top", enemyTeam, here + Vector(5000, 0, 0))
	Stub.towers[enemyTeam][TOWER_MID_1] = t1
	Stub.towers[enemyTeam][TOWER_MID_2] = t2
	Stub.towers[enemyTeam][TOWER_MID_3] = t3
	Stub.towers[enemyTeam][TOWER_TOP_1] = far
	-- A new frame: the list read above (no towers) is kept for one GameTime() only.
	Stub.time = Stub.time + 1 / 30
	local near = TowerThreat.Near(enemyTeam, here, 1600)
	T.eq(#near, 3, "three in 1600, the far T1 left out")
	T.ok(near[1].tower == t2, "nearest first: the protected T2")
	T.near(near[1].dist, 300, 0.01, "its distance")
	T.ok(near[2].tower == t1, "then the T1")
	T.ok(near[3].tower == t3, "then the fogged T3")
	T.eq(#TowerThreat.Near(enemyTeam, here, 500), 1, "radius 500: the T2 only")
	T.eq(#TowerThreat.Near(GetTeam(), here, 1600), 0, "our team has none")
	t2._alive = false
	Stub.time = Stub.time + 1 / 30
	T.ok(TowerThreat.Near(enemyTeam, here, 1600)[1].tower == t1, "a tower that fell is gone next frame")
end)

T.test("tower threat: DeepTower answers as before for a seen tower", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_puck", time = 26 })
	local DeepTower = require(GetScriptDirectory() .. "/lib/systems/deep_tower")
	local TempoRules = require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
	local enemyTeam = GetOpposingTeam()
	local here = bot:GetLocation()
	for _, case in ipairs({
		{ id = TOWER_MID_2, name = "npc_dota_badguys_tower2_mid", tier = 2, range = nil },
		{ id = TOWER_MID_3, name = "npc_dota_badguys_tower3_mid", tier = 3, range = 700 },
		{ id = TOWER_BASE_1, name = "npc_dota_badguys_tower4", tier = 4, range = 700 },
	}) do
		Stub.towers[enemyTeam] = {}
		local unit = tower(case.name, enemyTeam, here, { invulnerable = true, range = case.range })
		Stub.towers[enemyTeam][case.id] = unit
		for dist = 0, 1200, 50 do
			local spot = here + Vector(dist, 0, 0)
			-- The rule DeepTower ran before #285: the engine's range of the seen tower.
			local before = TempoRules.DeepTowerBlocks(case.tier, dist, unit:GetAttackRange(), true)
			T.eq(DeepTower.InReach(spot) ~= nil, before, case.name .. " at " .. dist)
		end
	end
end)

T.test("tower threat: DeepTower reaches a fogged T2 with the game files' range, not 200", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_puck", time = 26 })
	local DeepTower = require(GetScriptDirectory() .. "/lib/systems/deep_tower")
	local enemyTeam = GetOpposingTeam()
	local here = bot:GetLocation()
	-- The GetAttackRange wrapper (global_overrides.lua) answers 200 for an unseen unit: the stub tower does the same.
	local t2 = tower("npc_dota_badguys_tower2_mid", enemyTeam, here, { unseen = true, range = 200 })
	Stub.towers[enemyTeam][TOWER_MID_2] = t2
	local found, dist = DeepTower.InReach(here + Vector(800, 0, 0))
	T.ok(found == t2, "800 away: inside 700 + 200 slack")
	T.near(dist, 800, 0.01, "its distance")
	T.eq(DeepTower.InReach(here + Vector(950, 0, 0)), nil, "950 away: outside")
	DeepTower.LogSkip(bot, "harass", t2, dist, nil)
	local logged = false
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "skip why=deep-tower tower=badguys_tower2_mid", 1, true) then
			logged = string.find(line, "seen=false range=700", 1, true) ~= nil
		end
	end
	T.ok(logged, "the skip line names seen=false range=700")
end)

-- A fire brewling (no spells) next to its Radiant owner, every nearby list nil as in the game (global_overrides.lua).
local function fireBrewling(owner)
	local unit = Stub.newUnit({
		name = "npc_dota_brewmaster_fire_1",
		team = owner:GetTeam(),
		loc = owner:GetLocation(),
		hero = false,
	})
	for _, name in ipairs({
		"GetNearbyHeroes",
		"GetNearbyTowers",
		"GetNearbyLaneCreeps",
		"GetNearbyCreeps",
		"GetNearbyBarracks",
	}) do
		unit[name] = function()
			return nil
		end
	end
	unit.orders = {}
	unit.Action_AttackUnit = function(_, target)
		unit.orders[#unit.orders + 1] = { "attack", target }
	end
	unit.Action_MoveToLocation = function()
		unit.orders[#unit.orders + 1] = { "move" }
	end
	return unit
end

local function printed(text)
	for _, line in ipairs(Stub.printed) do
		if string.find(tostring(line), text, 1, true) then
			return true
		end
	end
	return false
end

T.test("tower threat: a laning brewling steps away from a protected enemy tower it could not see before", function()
	local owner = Stub.reset({ hero = "npc_dota_hero_brewmaster", time = 700 })
	owner.GetActiveMode = function()
		return BOT_MODE_LANING
	end
	local PrimalSplit = require(GetScriptDirectory() .. "/lib/hero/minion_lib/primal_split")
	local minion = fireBrewling(owner)
	local enemyTeam = GetOpposingTeam()
	Stub.towers[enemyTeam][TOWER_MID_2] = tower(
		"npc_dota_badguys_tower2_mid",
		enemyTeam,
		owner:GetLocation() + Vector(400, 0, 0),
		{ invulnerable = true }
	)
	PrimalSplit.MinionThink(owner, minion)
	T.eq(#minion.orders, 1, "one order")
	T.eq(minion.orders[1][1], "move", "it walks away")
	T.ok(printed("tower-rule why=lane-hold tower=badguys_tower2_mid dist=400 seen=true invuln=true"), "the hold line")
	T.ok(printed("tower-rule why=lane-flee tower=badguys_tower2_mid dist=400"), "the flee line")
end)

T.test("tower threat: a pushing brewling hits the nearest tower it can attack", function()
	local owner = Stub.reset({ hero = "npc_dota_hero_brewmaster", time = 1500 })
	owner.GetActiveMode = function()
		return BOT_MODE_PUSH_TOWER_MID
	end
	local PrimalSplit = require(GetScriptDirectory() .. "/lib/hero/minion_lib/primal_split")
	local minion = fireBrewling(owner)
	local enemyTeam = GetOpposingTeam()
	local here = owner:GetLocation()
	local t2 = tower("npc_dota_badguys_tower2_mid", enemyTeam, here + Vector(300, 0, 0), { invulnerable = true })
	local t1 = tower("npc_dota_badguys_tower1_mid", enemyTeam, here + Vector(900, 0, 0))
	Stub.towers[enemyTeam][TOWER_MID_2] = t2
	Stub.towers[enemyTeam][TOWER_MID_1] = t1
	PrimalSplit.MinionThink(owner, minion)
	T.eq(#minion.orders, 1, "one order")
	T.eq(minion.orders[1][1], "attack", "an attack")
	T.ok(minion.orders[1][2] == t1, "on the T1: the protected T2 is not a target")
	T.ok(printed("tower-rule why=push-target tower=badguys_tower1_mid dist=900"), "the push-target line")
end)

T.test("tower threat: a strength push target in the fog counts at its last seen HP (game 245)", function()
	Stub.reset({ hero = "npc_dota_hero_lina", time = 1675 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local StrengthPush = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local enemyTeam = GetOpposingTeam()
	local seen = true
	local t3 = Stub.newUnit({
		name = "npc_dota_badguys_tower3_mid",
		team = enemyTeam,
		loc = Vector(0, 0, 0),
		hp = 1424,
		maxHp = 2500,
		hero = false,
	})
	t3.CanBeSeen = function()
		return seen
	end
	Stub.towers[enemyTeam][Dota.Tower.Mid3] = t3
	local hp, src = StrengthPush.KnownHpRatio(t3)
	T.near(hp, 1424 / 2500, 1e-6, "seen: its ratio")
	T.eq(src, "seen", "src seen")
	-- Push.WipeRoshSeenTick runs from every bot's push desire, every 2 s: it keeps the ratio while the tower is seen.
	Push.WipeRoshSeenTick(DotaTime())
	seen = false
	Stub.time = Stub.time + 79
	local age
	hp, src, age = StrengthPush.KnownHpRatio(t3)
	T.near(hp, 1424 / 2500, 1e-6, "fog: the last seen ratio, not 1.00")
	T.eq(src, "last", "src last")
	T.near(age, 79, 1e-6, "seen 79 s ago")
	local t2 =
		Stub.newUnit({ name = "npc_dota_badguys_tower2_bot", team = enemyTeam, loc = Vector(0, 0, 0), hero = false })
	t2.CanBeSeen = function()
		return false
	end
	Stub.towers[enemyTeam][Dota.Tower.Bot2] = t2
	hp, src = StrengthPush.KnownHpRatio(t2)
	T.eq(hp, nil, "never seen: nil (counted as full)")
	T.eq(src, "none", "src none")
end)
