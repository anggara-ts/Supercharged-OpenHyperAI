-- bots/lib/systems/window_rules.lua WindowRules.GatherOpenedLane (#324 item 9, game 239 t=2754-2826): in a window the
-- high-ground gather goes to the window's lane when it is opened, and keeps its last opened lane only with ours there.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_shadow_demon" })
	return require(GetScriptDirectory() .. "/lib/systems/window_rules")
end

T.test("gather lane: an opened lane with none of ours there does not pull the gather (game 239 t=2762)", function()
	local R = rules()
	-- Dire's window on mid, hitting the mid T3 (`window-lane lane=2 why=strength target=goodguys_tower3_mid`); the bot
	-- lane opened (T3 down, a barracks hit); `counts=0/4/0`, the gather's last pick mid.
	local lanes = {
		{ t3Down = false, raxStanding = 2, raxHit = false, raxHp = 1, allies = 0 },
		{ t3Down = false, raxStanding = 2, raxHit = false, raxHp = 1, allies = 4 },
		{ t3Down = true, raxStanding = 1, raxHit = true, raxHp = 0.6, allies = 0 },
	}
	T.eq(R.GatherOpenedLane({ lanes = lanes, window = 2, was = 2 }), nil, "no move: the gather's own pick (mid)")
	T.eq(R.OpenedLane({ lanes = lanes, was = 2 }), 3, "the old rule took bot with none of ours there")
end)

T.test("gather lane: the window's opened lane comes first (game 239 t=2790)", function()
	local R = rules()
	-- t=2780: the mid T3 fell and the window kept mid (`window-lane lane=2 why=opened target=goodguys_melee_rax_mid`);
	-- the gather sat on bot (`hg-gather-lane pick=3 why=opened allies=0 counts=0/4/0 was=3`).
	local lanes = {
		{ t3Down = false, raxStanding = 2, raxHit = false, raxHp = 1, allies = 0 },
		{ t3Down = true, raxStanding = 2, raxHit = true, raxHp = 0.9, allies = 4 },
		{ t3Down = true, raxStanding = 1, raxHit = true, raxHp = 0.6, allies = 0 },
	}
	local lane, why = R.GatherOpenedLane({ lanes = lanes, window = 2, was = 3 })
	T.eq(lane, 2, "the window's lane")
	T.eq(why, "opened")
	T.eq(R.OpenedLane({ lanes = lanes, was = 3 }), 3, "the old rule kept bot")
	-- The window's mid not opened: the last pick stays with ours there, no fewer than at the window's lane.
	lanes[2] = { t3Down = false, raxStanding = 2, raxHit = false, raxHp = 1, allies = 1 }
	lanes[3].allies = 2
	lane, why = R.GatherOpenedLane({ lanes = lanes, window = 2, was = 3 })
	T.eq(lane, 3, "two of ours at bot, one at mid")
	T.eq(why, "opened-kept")
	lanes[2].allies = 3
	T.eq(R.GatherOpenedLane({ lanes = lanes, window = 2, was = 3 }), nil, "more of ours at the window's lane")
	lanes[2].allies, lanes[3].allies = 0, 0
	T.eq(R.GatherOpenedLane({ lanes = lanes, window = 2, was = 3 }), nil, "none of ours at bot: no keep")
	lanes[3].allies = 1
	T.eq(R.GatherOpenedLane({ lanes = lanes, was = 3 }), 3, "no window lane known: the last pick with ours there")
end)

T.test("gather lane: game 099 t=2199, the window's opened top is the gather lane", function()
	local R = rules()
	-- `hg-gather-lane pick=2 why=most-allies counts=1/2/0` while the window was on top and a top barracks stood hit.
	local lanes = {
		{ t3Down = true, raxStanding = 1, raxHit = true, raxHp = 0.9, allies = 1 },
		{ t3Down = false, raxStanding = 2, raxHit = false, raxHp = 1, allies = 2 },
		{ t3Down = false, raxStanding = 2, raxHit = false, raxHp = 1, allies = 0 },
	}
	local lane, why = R.GatherOpenedLane({ lanes = lanes, window = 1, was = 2 })
	T.eq(lane, 1)
	T.eq(why, "opened")
end)

T.test("WindowStay.GatherOpenedLane runs on the stub: no opened lane", function()
	T.stub.reset({ hero = "npc_dota_hero_shadow_demon" })
	local WindowStay = require(GetScriptDirectory() .. "/lib/systems/window_stay")
	T.eq(WindowStay.GatherOpenedLane(nil, { 0, 0, 0 }, 2), nil, "no barracks hit")
	T.eq(WindowStay.OpenedLane(1), nil, "the window lane's own keep: unchanged")
end)
