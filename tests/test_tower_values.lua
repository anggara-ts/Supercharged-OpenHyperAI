-- bots/lib/systems/tower_values.lua (#348): a tower's damage, attack speed and seconds per attack come from the game
-- files (GameValues.Tower), never from the engine (GetAttackDamage on an unseen enemy tower is refused). One probe per
-- tower name, only while the tower is seen, reads the engine once for the log.
local T = ...

local function load()
	T.stub.reset()
	return require(GetScriptDirectory() .. "/lib/systems/tower_values"),
		require(GetScriptDirectory() .. "/lib/data/game_values")
end

-- A stub tower whose engine attack reads count their calls; seen: what CanBeSeen answers.
local function newTower(name, seen)
	local tower = T.stub.newUnit({ name = name, team = TEAM_DIRE, hero = false })
	tower._calls = 0
	local function count()
		tower._calls = tower._calls + 1
		return 999
	end
	tower.GetAttackDamage = count
	tower.GetSecondsPerAttack = count
	tower.GetAttackSpeed = count
	tower.IsTower = function()
		return true
	end
	tower.CanBeSeen = function()
		return tower._seen
	end
	tower._seen = seen
	return tower
end

local function probeLines()
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "[SHy-API]", 1, true) and string.find(line, "tower-damage", 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("tower values: tier from the unit name", function()
	local TowerValues = load()
	T.eq(TowerValues.TierFromName("npc_dota_goodguys_tower1_top"), 1)
	T.eq(TowerValues.TierFromName("npc_dota_badguys_tower2_mid"), 2)
	T.eq(TowerValues.TierFromName("npc_dota_badguys_tower3_bot"), 3)
	T.eq(TowerValues.TierFromName("npc_dota_goodguys_tower4"), 4, "a T4 has no lane suffix")
	T.eq(TowerValues.TierFromName("npc_dota_watch_tower"), nil, "a watch tower has no tier")
	T.eq(TowerValues.TierFromName("npc_dota_badguys_melee_rax_top"), nil, "a barracks")
	T.eq(TowerValues.TierFromName("npc_dota_creep_badguys_melee"), nil, "a creep")
	T.eq(TowerValues.TierFromName(nil), nil)
end)

T.test("tower values: every tier reads the table and never asks the engine", function()
	local TowerValues, GameValues = load()
	local names = {
		"npc_dota_goodguys_tower1_top",
		"npc_dota_badguys_tower2_mid",
		"npc_dota_goodguys_tower3_bot",
		"npc_dota_badguys_tower4",
	}
	for tier, name in ipairs(names) do
		local row = GameValues.Tower[tier]
		local tower = newTower(name, false)
		T.eq(TowerValues.Damage(tower), (row.AttackDamageMin + row.AttackDamageMax) / 2, "tier " .. tier .. " damage")
		T.near(TowerValues.AttackSpeed(tower), row.BaseAttackSpeed / 100, 1e-9, "tier " .. tier .. " attack speed")
		T.near(
			TowerValues.SecondsPerAttack(tower),
			row.AttackRate / (row.BaseAttackSpeed / 100),
			1e-9,
			"tier " .. tier .. " seconds per attack"
		)
		T.eq(TowerValues.UnitDamage(tower), TowerValues.Damage(tower), "tier " .. tier .. " through UnitDamage")
		T.near(
			TowerValues.Damage(tower) / TowerValues.SecondsPerAttack(tower),
			GameValues.TowerDps(tier),
			1e-9,
			"tier " .. tier .. " matches GameValues.TowerDps"
		)
		T.eq(tower._calls, 0, "tier " .. tier .. ": unseen, no engine read")
	end
	-- 7.42 npc_units.txt (2026-12-11): T1 88-92, T2 170-174.
	T.eq(TowerValues.TableDamage(1), 90)
	T.eq(TowerValues.TableDamage(2), 172)
	T.eq(probeLines(), 0, "no probe while unseen")
end)

T.test("tower values: one probe per tower name once it is seen", function()
	local TowerValues = load()
	local tower = newTower("npc_dota_badguys_tower1_top", false)
	TowerValues.Damage(tower)
	T.eq(probeLines(), 0, "in fog: no probe yet")
	tower._seen = true
	TowerValues.Damage(tower)
	TowerValues.SecondsPerAttack(tower)
	TowerValues.AttackSpeed(tower)
	TowerValues.Damage(tower)
	T.eq(probeLines(), 1, "seen: one probe line")
	T.eq(tower._calls, 3, "the probe's three engine reads, and nothing else")
	local line
	for _, printed in ipairs(T.stub.printed) do
		if string.find(printed, "tower-damage", 1, true) then
			line = printed
		end
	end
	T.ok(string.find(line, "tower=badguys_tower1_top tier=1 api=999.000 table=90.0 dDmg=909.000", 1, true), line)
	-- Another tower gets its own probe; the first one never again.
	local other = newTower("npc_dota_badguys_tower2_top", true)
	TowerValues.Damage(other)
	TowerValues.Damage(tower)
	T.eq(probeLines(), 2, "one line per tower")
end)

T.test("tower values: other attackers still read the engine", function()
	local TowerValues = load()
	local creep = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", hero = false })
	creep.GetAttackDamage = function()
		return 21
	end
	creep.GetSecondsPerAttack = function()
		return 1
	end
	T.eq(TowerValues.UnitDamage(creep), 21)
	T.eq(TowerValues.UnitSecondsPerAttack(creep), 1)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	T.eq(Fu.TowerValues, TowerValues, "Fu.TowerValues is the module")
end)

-- The armor formula (pure): Dota's 1 - 0.06a / (1 + 0.06|a|).
T.test("tower values: armor reduction formula and game-file armor", function()
	local TowerValues = load()
	T.near(TowerValues.ArmorReduced(100, 0), 100, 1e-9, "no armor")
	T.near(TowerValues.ArmorReduced(100, 12), 100 * (1 - 0.72 / 1.72), 1e-9, "T1 armor 12")
	T.near(TowerValues.ArmorReduced(100, -5), 100 * (1 + 0.3 / 1.3), 1e-9, "negative armor adds damage")
	T.near(TowerValues.ArmorReduced(100, nil), 100, 1e-9, "nil armor counts as 0")
	-- 7.42 npc_units.txt (2026-12-11): T1 12, T2-T3 16, T4 21.
	T.eq(TowerValues.TableArmor(1), 12)
	T.eq(TowerValues.TableArmor(2), 16)
	T.eq(TowerValues.TableArmor(3), 16)
	T.eq(TowerValues.TableArmor(4), 21)
	T.eq(TowerValues.TableArmor(9), nil)
end)

-- A hit on a tower in fog never asks the engine (headless game 284: GetArmor / GetActualIncomingDamage refused on an
-- enemy tower that cannot be seen); a seen one does, with the GetArmor fallback when the read is 0 (Glyph).
T.test("tower values: a hit on a tower in fog uses the game-file armor", function()
	local TowerValues = load()
	local function hitTower(name, seen, incoming, armor)
		local tower = newTower(name, seen)
		tower._reads = {}
		tower.GetActualIncomingDamage = function(_, raw)
			if not tower._seen then
				error("GetActualIncomingDamage on an unseen tower")
			end
			tower._reads[#tower._reads + 1] = "incoming"
			return incoming(raw)
		end
		tower.GetArmor = function()
			if not tower._seen then
				error("GetArmor on an unseen tower")
			end
			tower._reads[#tower._reads + 1] = "armor"
			return armor
		end
		return tower
	end
	local fogT1 = hitTower("npc_dota_badguys_tower1_mid", false)
	T.near(TowerValues.HitOn(fogT1, 100), TowerValues.ArmorReduced(100, 12), 1e-9, "T1 in fog: armor 12")
	local fogT2 = hitTower("npc_dota_goodguys_tower2_top", false)
	T.near(TowerValues.HitOn(fogT2, 100), TowerValues.ArmorReduced(100, 16), 1e-9, "T2 in fog: armor 16")
	T.eq(fogT1._calls + fogT2._calls, 0, "in fog: no engine attack read")
	local seen = hitTower("npc_dota_badguys_tower1_mid", true, function(raw)
		return raw * 0.5
	end, 99)
	T.eq(TowerValues.HitOn(seen, 100), 50, "seen: the engine's read")
	T.eq(table.concat(seen._reads, ","), "incoming")
	local glyphed = hitTower("npc_dota_badguys_tower1_mid", true, function()
		return 0
	end, 12)
	T.near(TowerValues.HitOn(glyphed, 100), TowerValues.ArmorReduced(100, 12), 1e-9, "seen, reads 0: its GetArmor")
	T.eq(table.concat(glyphed._reads, ","), "incoming,armor")
	local noTier = hitTower("npc_dota_watch_tower", false)
	T.eq(TowerValues.HitOn(noTier, 100), 100, "no listed tier in fog: armor 0")
end)
