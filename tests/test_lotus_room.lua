-- A Healing Lotus in a main slot is room for the next one (test game on 9bc4e25, t=1735: Huskar's first lotus filled his
-- last slot and he left a pool that still had lotuses).
local T = ...

local function mapObjectives()
	return require(GetScriptDirectory() .. "/lib/systems/map_objectives")
end

local function botWithLotusIn(slot)
	return {
		FindItemSlot = function(_, name)
			if name == "item_famango" then
				return slot
			end
			return -1
		end,
	}
end

T.test("lotus room: a Healing Lotus in a main slot stacks the next one", function()
	local MapObjectives = mapObjectives()
	T.eq(MapObjectives.HasLotusStackInMain(botWithLotusIn(0)), true)
	T.eq(MapObjectives.HasLotusStackInMain(botWithLotusIn(5)), true)
end)

-- Game 251 t=1046: `stand-result result=taken item=famango:1 ... late=145.5 dist=108 stock=3`, then `why=room`.
T.test("lotus room: in the pool a stack is room at any time after the spawn (game 251)", function()
	local MapObjectives = mapObjectives()
	T.eq(MapObjectives.LotusMainRoom(botWithLotusIn(5), 0, 108), true, "one lotus in the last slot, in the pool")
	T.eq(MapObjectives.LotusMainRoom(botWithLotusIn(-1), 1, 5000), true, "a free slot, anywhere")
	T.eq(MapObjectives.LotusMainRoom(botWithLotusIn(5), 0, 5000), false, "a stack does not start a trip from far")
	T.eq(MapObjectives.LotusMainRoom(botWithLotusIn(-1), 0, 108), false, "no lotus, no free slot")
	T.eq(MapObjectives.LotusMainRoom(botWithLotusIn(5), 0, nil), false, "no distance")
end)

T.test("lotus room: no lotus, or one in the backpack, is no room", function()
	local MapObjectives = mapObjectives()
	T.eq(MapObjectives.HasLotusStackInMain(botWithLotusIn(-1)), false)
	T.eq(MapObjectives.HasLotusStackInMain(botWithLotusIn(6)), false)
end)
