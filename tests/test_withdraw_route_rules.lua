-- bots/lib/systems/withdraw_route_rules.lua: the farm mode's walk home goes around enemy heroes on the way (#12, live
-- game 187 21:01: Bex walked home into Lion, Crystal Maiden and Sniper and died).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bex" })
	return require(GetScriptDirectory() .. "/lib/systems/withdraw_route_rules")
end

local function P(x, y, name)
	return { x = x, y = y, name = name }
end

-- Game 187, t=1266: Bex at 3739,-608 walking to -1524,-1507; MudBot's positions from its bb_sample lines.
local FROM = P(3739, -608)
local TO = P(-1524, -1507)
local ENEMIES = { P(2861, -1226, "lion"), P(2186, -1435, "crystal_maiden"), P(1502, -1369, "sniper") }

T.test("withdraw route: game 187 21:06, three heroes on the line home -> a detour that keeps 900 from all", function()
	local R = rules()
	local blocker = R.Blocker(FROM, TO, ENEMIES)
	T.ok(blocker ~= nil, "the straight walk is blocked")
	T.ok(R.Clearance(FROM, TO, ENEMIES) < R.PATH_NEAR, "straight walk passes within 600")
	local via, why, _, kind = R.Route(FROM, TO, ENEMIES, {})
	T.eq(why, "detour")
	T.eq(kind, "side")
	T.ok(R.Clearance(FROM, via, ENEMIES) >= R.KEEP, "the first leg keeps 900 from Lion, CM and Sniper")
end)

T.test("withdraw route: nobody on the way -> straight walk", function()
	local R = rules()
	local via, why = R.Route(FROM, TO, { P(3000, 3000, "lion") }, {})
	T.eq(why, "clear")
	T.eq(via, nil)
end)

T.test("withdraw route: a hero behind the bot does not block the walk home", function()
	local R = rules()
	local via, why = R.Route(FROM, TO, { P(4200, -500, "mars") }, {})
	T.eq(why, "clear")
	T.eq(via, nil)
end)

T.test("withdraw route: no clear detour -> the nearest ally hero, else the straight walk", function()
	local R = rules()
	local from, to = P(0, 0), P(-4000, 0)
	local ring = {
		P(-700, 0, "a"),
		P(700, 0, "b"),
		P(0, 700, "c"),
		P(0, -700, "d"),
		P(-500, 500, "e"),
		P(-500, -500, "f"),
		P(500, 500, "g"),
		P(500, -500, "h"),
	}
	local via, why, _, kind = R.Route(from, to, ring, { P(-300, 200), P(3000, 3000) })
	T.eq(why, "ally")
	T.eq(kind, "hero")
	T.eq(via.x, -300, "the nearer ally")
	local via2, why2 = R.Route(from, to, ring, {})
	T.eq(why2, "none")
	T.eq(via2, nil)
end)
