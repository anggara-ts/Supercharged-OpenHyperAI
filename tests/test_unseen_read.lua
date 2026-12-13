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
