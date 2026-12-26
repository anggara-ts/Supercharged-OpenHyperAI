-- bots/lib/hero/minion.lua: a summon that can neither move nor attack gets no orders (game 132: the planted Roshan's
-- Banner got the SimpleAttackThink move fallback, and the server refused it ~30 times a second for 2 minutes with
-- "invalid order (31) ... DOTA_UNIT_CAP_MOVE_NONE"), and a unit with base move speed 0 gets no move order.
local T = ...
local Stub = T.stub

local ORDER_PREFIXES = { "^Action_", "^ActionPush_", "^ActionQueue_" }
local ORDER_METHODS = {
	"AttackMove",
	"AttackUnit",
	"Delay",
	"DropItem",
	"MoveDirectly",
	"MovePath",
	"MoveToLocation",
	"MoveToUnit",
	"PickUpItem",
	"PickUpRune",
	"UseAbility",
	"UseAbilityOnEntity",
	"UseAbilityOnLocation",
	"UseAbilityOnTree",
	"UseShrine",
}

local function noTarget()
	return nil
end

-- An allied summon next to the owner that records every order it is given. enemyNear: an enemy hero within 1000.
-- baseSpeed: GetBaseMovementSpeed (the stub's default is 300).
local function summon(owner, name, enemyNear, baseSpeed)
	local loc = owner:GetLocation()
	local unit = Stub.newUnit({
		name = name,
		team = owner:GetTeam(),
		loc = Vector(loc.x + 300, loc.y, loc.z),
		hero = false,
	})
	unit.orders = {}
	for _, prefix in ipairs(ORDER_PREFIXES) do
		local head = string.sub(prefix, 2)
		for _, method in ipairs(ORDER_METHODS) do
			local key = head .. method
			unit[key] = function()
				unit.orders[#unit.orders + 1] = key
			end
		end
	end
	unit.Action_ClearActions = function()
		unit.orders[#unit.orders + 1] = "Action_ClearActions"
	end
	unit.GetAttackTarget = noTarget
	local enemy = Stub.newUnit({
		name = "npc_dota_hero_sven",
		team = GetOpposingTeam(),
		loc = Vector(loc.x + 600, loc.y, loc.z),
	})
	unit.GetNearbyHeroes = function(_, _, enemies)
		if enemies and enemyNear then
			return { enemy }
		end
		return {}
	end
	if baseSpeed ~= nil then
		unit.GetBaseMovementSpeed = function()
			return baseSpeed
		end
	end
	return unit
end

local function think(name, enemyNear, baseSpeed)
	-- time 700: past the per-unit think gate (a minion that has not thought yet counts from 0).
	local owner = Stub.reset({ hero = "npc_dota_hero_techies", time = 700 })
	owner.GetAttackTarget = noTarget
	local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
	local unit = summon(owner, name, enemyNear, baseSpeed)
	Minion.MinionThink(unit)
	return unit.orders
end

for _, enemyNear in ipairs({ false, true }) do
	local situation = enemyNear and "enemy hero near" or "no enemy near"
	T.test("minion immobile: control, an unknown mobile summon gets an order, " .. situation, function()
		local orders = think("npc_dota_test_mobile_summon", enemyNear)
		T.eq(#orders, 1, "one order")
		T.eq(orders[1], enemyNear and "Action_AttackUnit" or "Action_MoveToLocation", "the order")
	end)
	T.test("minion immobile: the planted Roshan's Banner gets no order, " .. situation, function()
		T.eq(#think("npc_dota_unit_roshans_banner", enemyNear), 0, "no order")
		-- The name check alone, with the stub's move speed (300): it does not rely on the speed guard.
		T.eq(#think("npc_dota_unit_roshans_banner", enemyNear, 300), 0, "no order at speed 300")
	end)
	T.test("minion immobile: Lich's Ice Spire and a Psionic Trap get no order, " .. situation, function()
		T.eq(#think("npc_dota_lich_ice_spire", enemyNear), 0, "ice spire")
		T.eq(#think("npc_dota_templar_assassin_psionic_trap", enemyNear), 0, "psionic trap")
	end)
end

T.test("minion immobile: an unknown summon with base move speed 0 attacks but gets no move order", function()
	local orders = think("npc_dota_test_turret", true, 0)
	T.eq(#orders, 1, "attacks a near enemy")
	T.eq(orders[1], "Action_AttackUnit", "the order")
	T.eq(#think("npc_dota_test_turret", false, 0), 0, "no move order with nothing to attack")
end)

T.test("minion immobile: the skip line prints once per unit", function()
	local owner = Stub.reset({ hero = "npc_dota_hero_techies", time = 700 })
	owner.GetAttackTarget = noTarget
	local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
	local banner = summon(owner, "npc_dota_unit_roshans_banner", false)
	local printed = {}
	local realPrint = print
	print = function(line)
		printed[#printed + 1] = line
	end
	local ok, err = pcall(function()
		for step = 1, 5 do
			Stub.time = 700 + step
			Minion.MinionThink(banner)
		end
	end)
	print = realPrint
	T.ok(ok, tostring(err))
	local skips = 0
	for _, line in ipairs(printed) do
		if string.find(tostring(line), "skip-immobile", 1, true) then
			skips = skips + 1
			T.ok(string.find(line, "unit=npc_dota_unit_roshans_banner why=name", 1, true) ~= nil, line)
		end
	end
	T.eq(skips, 1, "one skip line")
	T.eq(#banner.orders, 0, "no order")
end)
