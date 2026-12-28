-- bots/lib/systems/secret_shop_rules.lua (#609): a secret shop trip waits while an enemy hero was seen near the bot or
-- the shop, or while our base is being hit.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	return require(GetScriptDirectory() .. "/lib/systems/secret_shop_rules")
end

local function at(x, y)
	return { x = x, y = y }
end

T.test("secret shop: game 276 Techies with Weaver 912 away skips the trip", function()
	local R = rules()
	-- t=2929: Techies at 4014,-1946 walking to the Dire-side shop (desire 0.80, so ~1300 from it), Weaver seen 912 away.
	local botLoc = at(4014, -1946)
	local shopLoc = at(4014 + 1300, -1946)
	local seen = { { location = at(4014 + 912, -1946), age = 0 } }
	local nearBot = R.CountNear(seen, botLoc)
	local nearShop = R.CountNear(seen, shopLoc)
	T.eq(nearBot, 1, "Weaver near the bot")
	T.eq(nearShop, 1, "Weaver 388 from the shop")
	T.eq(R.SkipWhy({ base = false, nearBot = nearBot, nearShop = nearShop }), "enemy-near-bot")
	-- Weaver went invisible (Shukuchi) 3 s ago: still counts; 6 s ago: no longer.
	T.eq(R.CountNear({ { location = at(4014 + 912, -1946), age = 3 } }, botLoc), 1, "last seen 3 s ago")
	T.eq(R.CountNear({ { location = at(4014 + 912, -1946), age = 6 } }, botLoc), 0, "last seen 6 s ago")
end)

T.test("secret shop: game 276 base hit by a creep wave skips the trip", function()
	local R = rules()
	-- t=2927 `[SHy-DEFEND] ... mode=secret_shop/0.79 ... creeps=2 heroes=0 hg=0`: the defend read says exposed.
	T.eq(R.SkipWhy({ base = true, nearBot = 0, nearShop = 0 }), "base")
end)

T.test("secret shop: enemy only at the shop, and a clear trip", function()
	local R = rules()
	local botLoc = at(0, 0)
	local shopLoc = at(3000, 0)
	local seen = { { location = at(3500, 0), age = 1 }, { location = at(-5000, 0), age = 0 } }
	local read = { base = false, nearBot = R.CountNear(seen, botLoc), nearShop = R.CountNear(seen, shopLoc) }
	T.eq(read.nearBot, 0)
	T.eq(read.nearShop, 1)
	T.eq(R.SkipWhy(read), "enemy-near-shop")
	T.eq(R.SkipWhy({ base = false, nearBot = 0, nearShop = 0 }), nil, "nothing near: go")
	T.eq(R.CountNear(nil, botLoc), 0)
	T.eq(R.CountNear(seen, nil), 0)
end)

T.test("secret shop: skip line prints on a new reason or every 5 s", function()
	local R = rules()
	local state = {}
	T.eq(R.ShouldLogSkip(state, 100, "base"), true, "first")
	T.eq(R.ShouldLogSkip(state, 101, "base"), false, "same reason inside the gap")
	T.eq(R.ShouldLogSkip(state, 102, "enemy-near-bot"), true, "new reason")
	T.eq(R.ShouldLogSkip(state, 103, nil), false, "no skip, no line")
	T.eq(R.ShouldLogSkip(state, 104, "enemy-near-bot"), false, "same reason after a go inside the gap")
	T.eq(R.ShouldLogSkip(state, 107, "enemy-near-bot"), true, "gap passed")
	local goState = {}
	T.eq(R.ShouldLogGo(goState, 100), true)
	T.eq(R.ShouldLogGo(goState, 105), false, "shop -> farm -> shop inside 10 s")
	T.eq(R.ShouldLogGo(goState, 110), true)
end)
