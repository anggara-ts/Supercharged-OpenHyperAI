-- bots/mode_outpost_generic.lua ThinkIndividualRoaming, Primal Beast's Onslaught steer (#515, code read 12-23): the
-- retreat and farm branches sat under `if bot.onslaught_status ~= nil` as its elseif, so they never ran (and would
-- have indexed nil). They are branches of the status kind now: a retreat charge is steered to its point, a farm
-- charge onto the creeps, and a status without a point gives no order and no error.
local T = ...
local Stub = T.stub

-- A Primal Beast bot in Onslaught's wind-up with the given status; returns the bot and its move orders.
local function setup(status)
	local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast", time = 600 })
	bot.HasModifier = function(_, name)
		return name == "modifier_primal_beast_onslaught_windup"
	end
	bot.onslaught_status = status
	local orders = {}
	bot.Action_MoveToLocation = function(_, loc)
		orders[#orders + 1] = loc
	end
	local ok, err = Stub.load("mode_outpost_generic")
	if not ok then
		error(tostring(err), 0)
	end
	return bot, orders
end

local function printed(text)
	for _, line in ipairs(Stub.printed) do
		if string.find(tostring(line), text, 1, true) then
			return true
		end
	end
	return false
end

T.test("onslaught steer: a retreat charge is steered to its point", function()
	local point = Vector(-7000, -6500, 0)
	local _, orders = setup({ "retreat", point })
	T.eq(ThinkIndividualRoaming(), true, "the steer gave the order")
	T.eq(#orders, 1, "one move")
	T.ok((orders[1] - point):Length2D() < 1, "to the retreat point")
	T.ok(printed("onslaught-steer kind=retreat"), "[SHy-PRIMAL_BEAST] onslaught-steer kind=retreat printed")
end)

T.test("onslaught steer: a retreat status without a point gives no order and no error", function()
	local _, orders = setup({ "retreat" })
	local ok, err = pcall(ThinkIndividualRoaming)
	T.ok(ok, tostring(err))
	T.eq(#orders, 0, "no move")
end)

T.test("onslaught steer: no status during the wind-up gives no error", function()
	local _, orders = setup(nil)
	local ok, err = pcall(ThinkIndividualRoaming)
	T.ok(ok, tostring(err))
	T.eq(#orders, 0, "no move")
end)

T.test("onslaught steer: a farm charge is steered onto the creeps", function()
	local bot, orders = setup({ "farm", Vector(0, 0, 0) })
	local creeps = {}
	for i = 1, 4 do
		creeps[i] = Stub.newUnit({
			name = "npc_dota_creep_badguys_melee",
			team = TEAM_DIRE,
			loc = bot:GetLocation() + Vector(300 + i * 20, 0, 0),
			hero = false,
		})
	end
	local spot = bot:GetLocation() + Vector(350, 0, 0)
	bot.GetNearbyCreeps = function()
		return creeps
	end
	bot.FindAoELocation = function()
		return { count = 4, targetloc = spot }
	end
	T.eq(ThinkIndividualRoaming(), true, "the steer gave the order")
	T.eq(#orders, 1, "one move")
	T.ok((orders[1] - spot):Length2D() < 1, "onto the creeps")
	T.ok(printed("onslaught-steer kind=farm"), "[SHy-PRIMAL_BEAST] onslaught-steer kind=farm printed")
end)
