-- bots/lib/systems/lane_danger_rules.lua, lane_danger.lua and lane_pushed_rune.lua (#71, live game 188).
-- Maintainer: "'His waiting spot may sit inside enemy tower range' this is what we must gate. no waiting spot in
-- dangerous area". The gate sits on the laning Think's move and attack orders, so every spot producer goes through it.
local T = ...

local DIR = "/lib/systems/"

local function load()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. DIR .. "lane_danger_rules"),
		require(GetScriptDirectory() .. DIR .. "lane_danger")
end

local function dist(ax, ay, bx, by)
	return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2)
end

-- A Dire mid T1 stand-in and the reach game 040 printed for a hero (868); a T2 close enough that the zones overlap.
local T1 = { x = 500, y = 600, reach = 868 }
local T2 = { x = 1800, y = 1500, reach = 868 }
local HOME = { x = -7000, y = -6500 }

local function outsideAll(R, x, y, zones)
	for _, zone in ipairs(zones) do
		if dist(x, y, zone.x, zone.y) < zone.reach + R.PAD then
			return false
		end
	end
	return true
end

T.test("lane danger: the game 188 front under the Dire mid T1 is clamped out, on our side", function()
	local R = load()
	-- t=454 `follow-front front=335,186`: 446 from the stand-in tower, inside reach + PAD.
	T.ok(R.InDanger(335, 186, { T1 }) ~= nil, "the front is in the zone")
	local x, y, clamped = R.Clamp(335, 186, { T1 }, HOME.x, HOME.y)
	T.ok(clamped, "clamped")
	T.ok(dist(x, y, T1.x, T1.y) >= T1.reach + R.PAD, "outside reach + PAD")
	T.ok(dist(x, y, HOME.x, HOME.y) < dist(T1.x, T1.y, HOME.x, HOME.y), "on our side of the tower")
	local sx, sy, safeClamped = R.Clamp(-1500, -1500, { T1 }, HOME.x, HOME.y)
	T.eq(safeClamped, false, "a safe spot stays")
	T.eq(sx, -1500, "x kept")
	T.eq(sy, -1500, "y kept")
end)

T.test("lane danger: every spot inside one or two zones ends outside all of them", function()
	local R = load()
	local zones = { T1, T2 }
	local checked = 0
	for x = -800, 3000, 100 do
		for y = -800, 3000, 100 do
			if R.InDanger(x, y, zones) ~= nil then
				local cx, cy, clamped = R.Clamp(x, y, zones, HOME.x, HOME.y)
				T.ok(clamped, "clamped " .. x .. "," .. y)
				T.ok(outsideAll(R, cx, cy, zones), "outside both zones from " .. x .. "," .. y)
				checked = checked + 1
			end
		end
	end
	T.ok(checked > 100, "the grid covered the zones")
end)

T.test("lane danger: a walk-in for a creep in the zone is refused, a swing in range goes out", function()
	local R = load()
	-- Sniper (range 710 at level 4 in game 188's log) 1500 out, the creep 300 from the tower: the attack spot is inside.
	local mx, my = R.GuardAttack(-1100, -900, 300, 400, 710, { T1 }, HOME.x, HOME.y)
	T.ok(mx ~= nil, "walk-in refused")
	T.ok(outsideAll(R, mx, my, { T1 }), "walks to a safe spot instead")
	-- The same creep with the bot already in range (a last hit or deny under way): the swing goes out.
	T.eq(R.GuardAttack(-100, -100, 300, 400, 710, { T1 }, HOME.x, HOME.y), nil, "swing goes out")
	-- A creep whose attack spot is outside the zone: no change.
	T.eq(R.GuardAttack(-2500, -2500, -1200, -1100, 710, { T1 }, HOME.x, HOME.y), nil, "safe walk goes out")
end)

-- The order gate: whichever rule made the spot (the front follow, the last-hit wait, the tower clamp with creeps holding
-- the tower, the pushed-lane back spot), a laning move into the zone is issued outside it.
T.test("lane danger: every laning spot producer with the front under the tower gets a spot outside", function()
	local R, LaneDanger = load()
	local issued = {}
	local class = setmetatable({
		Action_MoveToLocation = function(_, loc)
			issued.move = loc
		end,
		Action_AttackUnit = function(_, target)
			issued.attack = target
		end,
	}, { __index = CDOTA_Bot_Script })
	LaneDanger.Install(class)
	local bot = {}
	for k, v in pairs(T.stub.bot) do
		bot[k] = v
	end
	setmetatable(bot, { __index = class })
	bot._loc = Vector(-1500, -1500, 0)
	local oldZones, oldCommitted = LaneDanger.Zones, LaneDanger.Committed
	LaneDanger.Zones = function()
		return { T1 }
	end
	LaneDanger.Committed = function()
		return false
	end
	local spots = {
		{ "follow-front (our front creep, t=454)", Vector(335, 186, 0) },
		{ "lh-prep wait (range behind a creep at the tower)", Vector(-150, -50, 0) },
		{ "tower clamp with 4 holders (t=459)", Vector(250, 350, 0) },
		{ "pushed-out mid back spot behind a deep front", Vector(-100, -100, 0) },
		{ "deny walk next to the tower", Vector(450, 500, 0) },
	}
	bot._laneDangerOn = true
	for _, spot in ipairs(spots) do
		issued.move = nil
		bot:Action_MoveToLocation(spot[2])
		T.ok(issued.move ~= nil, spot[1] .. ": a move went out")
		T.ok(outsideAll(R, issued.move.x, issued.move.y, { T1 }), spot[1] .. ": outside reach + PAD")
	end
	-- A walk-in attack on a creep under the tower becomes a move outside.
	local creep = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", loc = Vector(300, 400, 0) })
	issued.move, issued.attack = nil, nil
	bot:Action_AttackUnit(creep, true)
	T.eq(issued.attack, nil, "no walk-in attack")
	T.ok(issued.move ~= nil and outsideAll(R, issued.move.x, issued.move.y, { T1 }), "moved outside instead")
	-- Outside the laning Think, and in a committed engage with an ally: orders go out unchanged.
	bot._laneDangerOn = false
	bot:Action_MoveToLocation(spots[1][2])
	T.eq(issued.move, spots[1][2], "gate off outside the laning Think")
	bot._laneDangerOn = true
	LaneDanger.Committed = function()
		return true
	end
	bot:Action_MoveToLocation(spots[1][2])
	T.eq(issued.move, spots[1][2], "committed engage with an ally: unchanged")
	LaneDanger.Zones, LaneDanger.Committed = oldZones, oldCommitted
end)

T.test("lane pushed rune: 7:40 waits for the 8:00 river spawn, takes a rune that is up", function()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	local PushedRune = require(GetScriptDirectory() .. DIR .. "lane_pushed_rune")
	T.eq(PushedRune.NextRiverSpawn(460), 20, "7:40: 20 s to the 8:00 rune")
	T.eq(PushedRune.NextRiverSpawn(480), 0, "on the spawn")
	T.eq(PushedRune.NextRiverSpawn(30), 90, "before the first water rune")
	local river = { id = 0, river = true, up = false, dist = 1800, enemy = false }
	local pick, kind = PushedRune.Pick({ river }, 20)
	T.eq(pick, river, "game 188 7:40: the river spot")
	T.eq(kind, "spawn", "kind=spawn")
	T.eq(PushedRune.Pick({ river }, 25), nil, "25 s away: not yet")
	local bounty = { id = 2, river = false, up = true, dist = 1200, enemy = false }
	pick, kind = PushedRune.Pick({ river, bounty }, 20)
	T.eq(pick, bounty, "the nearer rune that is up")
	T.eq(kind, "up", "kind=up")
	T.eq(PushedRune.Pick({ { id = 2, up = true, dist = 1200, enemy = true } }, 99), nil, "an enemy hero at it")
	T.eq(PushedRune.Pick({ { id = 2, up = true, dist = 3500, enemy = false } }, 99), nil, "too far")
end)
