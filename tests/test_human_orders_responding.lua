-- bots/lib/systems/human_orders.lua Orders.Responding (#684): the read the farm TP asks before it TPs a bot away.
local T = ...
-- #684 (game 341 t=2292): the farm TP asks whether a bot answers a human order. The read never changes the order.
T.test("human orders: Responding names the order a bot obeys, and only that", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 900 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local bot, other = GetTeamMember(1), GetTeamMember(2)
	T.eq(Orders.Responding(bot), nil, "no order")
	local entry = { state = "obey", unit = bot }
	local order = { id = 6, kind = "tormentor", tier = "ask", bots = { [bot:GetPlayerID()] = entry } }
	Orders.state.order = order
	T.eq(Orders.Responding(bot), order, "the bot obeys the Tormentor order")
	T.eq(Orders.Responding(other), nil, "a bot not in the order")
	entry.state = "queue"
	T.eq(Orders.Responding(bot), nil, "a queued bot (dead or low) is not answering it")
	T.eq(entry.state, "queue", "the read changed nothing")
	Orders.state.order = nil
end)

-- #684 (game 343 t=4160): the fountain TP back to a lane spent the scroll of a bot that had just obeyed a Tormentor
-- order. Every farm TP of the item think asks FarmTpOrderSkip, the fountain one too.
T.test("human orders: every farm TP asks FarmTpOrderSkip", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	for _, reason in ipairs({ "fountain-out", "fountain-farm", "boots-lane", "lane-farm" }) do
		T.ok(src:find('Usage.FarmTpOrderSkip(bot, "' .. reason .. '")', 1, true) ~= nil, reason)
	end
end)
