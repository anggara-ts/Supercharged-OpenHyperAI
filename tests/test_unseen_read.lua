-- global_overrides.lua GetMaxHealth (#348): the engine refuses it on a unit we cannot see ("cannot be seen!" in the
-- in-game console, every think near the enemy high ground). An unseen unit gets its last seen max HP, or a building's
-- base health from the game data, and the first read from a call site prints [SHy-API] unseen-read.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_lina", time = 600 })
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
end

local function building(name, maxHp)
	local unit = T.stub.newUnit({ name = name, team = 2, maxHp = maxHp, hp = maxHp })
	unit.seen = true
	unit.CanBeSeen = function(self)
		return self.seen
	end
	return unit
end

local function readLines()
	local lines = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "unseen-read fn=GetMaxHealth", 1, true) then
			lines[#lines + 1] = line
		end
	end
	return lines
end

T.test("unseen buildings: max HP from the last seen read or the game data, one log line per site (#348)", function()
	load()
	local rax = building("npc_dota_goodguys_melee_rax_top", 2200)
	local range = building("npc_dota_goodguys_range_rax_top", 1300)
	T.eq(rax:GetMaxHealth(), 2200, "seen: the engine value")
	rax._maxHp = nil -- an engine read would now return nil
	range._maxHp = nil
	rax.seen, range.seen = false, false
	T.eq(rax:GetMaxHealth(), 2200, "unseen after a seen read: the kept value, no engine call")
	T.eq(range:GetMaxHealth(), 1300, "unseen, never seen: the game-data base health")
	T.eq(#readLines(), 2, "one unseen-read line per unit")
	local function site(unit)
		local value = unit:GetMaxHealth() -- not a tail call: the frame must stay
		return value
	end
	site(rax)
	T.eq(#readLines(), 3, "a new call site prints once")
	for _ = 1, 3 do
		site(rax)
	end
	T.eq(#readLines(), 3, "no repeat from the same call site")
	local fort = building("npc_dota_badguys_fort", 4500)
	fort.seen = false
	fort._maxHp = nil
	T.eq(fort:GetMaxHealth(), 4500, "the unseen Ancient")
end)

-- GetBoundingRadius (#348, the 5v5 game after game 190): refused on an unseen unit like GetMaxHealth. An unseen unit
-- gets the value kept for its name, else (towers and barracks) for our own building of the same tier and lane, else the
-- engine's value for its hull type from the hull probe (2026-12-18): tower / barracks 144, Radiant Ancient 298.726,
-- Dire Ancient 373.962, fillers 96, melee creeps 16, ranged creeps 8, SMALL-hull heroes (Phantom Lancer) 8, else 24.
local function tower(name, team, radius)
	local unit = building(name, 1800)
	unit._team = team
	unit._radius = radius
	return unit
end

local function unseen(name, team)
	local unit = tower(name, team, 99) -- the engine's answer, never asked
	unit.seen = false
	return unit
end

local function radiusLines()
	local lines = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "unseen-read fn=GetBoundingRadius", 1, true) then
			lines[#lines + 1] = line
		end
	end
	return lines
end

T.test(
	"unseen units: bounding radius kept by name, the mirror tower or the hull value, no engine call (#348)",
	function()
		load()
		local enemyTower = tower("npc_dota_badguys_tower1_bot", 3, 150)
		T.eq(enemyTower:GetBoundingRadius(), 150, "seen: the engine value")
		enemyTower._radius = 160
		T.eq(enemyTower:GetBoundingRadius(), 160, "seen again: still the engine's answer")
		enemyTower._radius = nil -- an engine read would now return the stub's 24
		enemyTower.seen = false
		T.eq(enemyTower:GetBoundingRadius(), 150, "unseen: the first value kept for the name")
		T.eq(#radiusLines(), 1, "the unseen read prints once")
		local function site(unit)
			local value = unit:GetBoundingRadius() -- not a tail call: the frame must stay
			return value
		end
		site(enemyTower)
		T.eq(#radiusLines(), 2, "a new call site prints once")
		for _ = 1, 3 do
			site(enemyTower)
		end
		T.eq(#radiusLines(), 2, "no repeat from the same call site")

		local ourTop = tower("npc_dota_goodguys_tower2_top", 2, 140)
		T.eq(ourTop:GetBoundingRadius(), 140, "our tower, seen")
		T.eq(unseen("npc_dota_badguys_tower2_top", 3):GetBoundingRadius(), 140, "enemy tower never seen: our mirror's")

		T.eq(unseen("npc_dota_badguys_tower3_mid", 3):GetBoundingRadius(), 144, "a tower with no read: 144")
		T.eq(unseen("npc_dota_badguys_range_rax_mid", 3):GetBoundingRadius(), 144, "a barracks with no read: 144")
		T.eq(unseen("npc_dota_badguys_fillers", 3):GetBoundingRadius(), 96, "a filler: 96")

		local ourFort = tower("npc_dota_goodguys_fort", 2, 298.726)
		T.eq(ourFort:GetBoundingRadius(), 298.726, "our Ancient, seen")
		T.eq(
			unseen("npc_dota_badguys_fort", 3):GetBoundingRadius(),
			373.962,
			"the Dire Ancient: its own value, no mirror"
		)
		T.eq(unseen("npc_dota_goodguys_fort", 2):GetBoundingRadius(), 298.726, "the Radiant Ancient")

		local function unseenUnit(name)
			local unit = T.stub.newUnit({ name = name, team = 3 })
			unit.CanBeSeen = function()
				return false
			end
			unit._radius = 99
			return unit:GetBoundingRadius()
		end
		T.eq(unseenUnit("npc_dota_creep_badguys_melee"), 16, "a melee lane creep: 16")
		T.eq(unseenUnit("npc_dota_creep_badguys_ranged"), 8, "a ranged lane creep: 8")
		T.eq(unseenUnit("npc_dota_hero_phantom_lancer"), 8, "a SMALL-hull hero: 8")
		T.eq(unseenUnit("npc_dota_hero_axe"), 24, "any other hero: 24, not the engine's value")
	end
)

-- GetTarget (#348): the engine answers only for our own team ("not a teammate!"); an enemy has no readable target.
T.test("GetTarget: nil for an enemy unit, the engine value for an ally (#348)", function()
	load()
	local bot = GetBot()
	local target = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = 3 })
	local ally = T.stub.newUnit({ name = "npc_dota_hero_axe", team = bot:GetTeam() })
	ally._attackTarget = target
	local enemy = T.stub.newUnit({ name = "npc_dota_hero_elder_titan", team = bot:GetTeam() == 2 and 3 or 2 })
	enemy._attackTarget = target
	T.eq(enemy:GetTarget(), nil, "enemy: nil")
	T.eq(ally:GetTarget(), target, "ally: its target")
end)

-- The one-shot hull probe (#348): one [SHy-API] hull-radius line per team after 0:05, never an error.
T.test("hull probe: one line per team after 0:05, '-' for a unit it cannot read (#348)", function()
	load()
	local Overrides = require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	local function probeLines()
		local lines = {}
		for _, line in ipairs(T.stub.printed) do
			if string.find(line, "hull-radius team=", 1, true) then
				lines[#lines + 1] = line
			end
		end
		return lines
	end
	T.stub.time = 3
	Overrides.ProbeHullRadius()
	T.eq(#probeLines(), 0, "not before 0:05")
	T.stub.time = 6
	Overrides.ProbeHullRadius()
	Overrides.ProbeHullRadius()
	local lines = probeLines()
	T.eq(#lines, 1, "once per team")
	T.ok(string.find(lines[1], "rax_melee=-", 1, true) ~= nil, "no barracks handle: '-'")
	T.ok(string.find(lines[1], "heroes=[%a_]+:24") ~= nil, "our heroes with their radius: " .. lines[1])
end)
