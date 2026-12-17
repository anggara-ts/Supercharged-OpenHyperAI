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

T.test("lotus room: no lotus, or one in the backpack, is no room", function()
	local MapObjectives = mapObjectives()
	T.eq(MapObjectives.HasLotusStackInMain(botWithLotusIn(-1)), false)
	T.eq(MapObjectives.HasLotusStackInMain(botWithLotusIn(6)), false)
end)
