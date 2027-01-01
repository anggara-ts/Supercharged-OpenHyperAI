-- bots/lib/systems/ward_cover_rules.lua (#375, maintainer Q15): an enemy-side contest ward spot is skipped while no
-- ally is within 1800 of it and 3+ enemies are unseen, or enemies were just seen at Roshan's pit (games 307 t=1996 and
-- 308 t=887: a lone support died at such a spot).
local T = ...

local function rules(opts)
	T.stub.reset(opts or { hero = "npc_dota_hero_wisp", time = 887 })
	return require(GetScriptDirectory() .. "/lib/systems/ward_cover_rules")
end

T.test("ward cover: only contest spots on the enemy side are checked", function()
	local R = rules()
	T.eq(R.Applies({ role = "contest", side = "dire" }, "radiant"), true)
	T.eq(R.Applies({ role = "contest", side = "radiant" }, "radiant"), false)
	T.eq(R.Applies({ role = "hunt", side = "dire" }, "radiant"), false)
	T.eq(R.Applies({ role = "uber", side = "dire" }, "radiant"), false)
	T.eq(R.Applies({ role = "early", side = "dire" }, "radiant"), false)
	T.eq(R.Applies(nil, "radiant"), false)
end)

T.test("ward cover: unseen heroes are the ones missing over 5 s (never seen counts)", function()
	local R = rules()
	T.eq(R.Unseen({ { ago = 0 }, { ago = 5 }, { ago = 5.1 }, { ago = nil }, { ago = 30 } }), 3)
	T.eq(R.Unseen({}), 0)
end)

T.test("ward cover: a sighting within 1600 of Roshan's pit in the last 10 s", function()
	local R = rules()
	local pit = { x = -2984, y = 2349 }
	local near = { x = -2900, y = 2400, ago = 4 }
	local seen, dist = R.RoshanSighting(pit, { { x = 0, y = 0, ago = 0 }, near })
	T.eq(seen, near)
	T.ok(dist < 200, "distance " .. tostring(dist))
	T.eq(R.RoshanSighting(pit, { { x = -2900, y = 2400, ago = 10.5 } }), nil)
	T.eq(R.RoshanSighting(pit, { { x = -2984, y = 2349 + 1700, ago = 1 } }), nil)
	T.eq(R.RoshanSighting(nil, { near }), nil)
end)

T.test("ward cover: no ally near and 3+ unseen, or Roshan contested, skips the spot", function()
	local R = rules()
	T.eq(R.Skip(0, 3, nil), true)
	T.eq(select(2, R.Skip(0, 3, nil)), "unseen")
	T.eq(R.Skip(0, 0, { ago = 2 }), true)
	T.eq(select(2, R.Skip(0, 0, { ago = 2 })), "roshan")
	-- One ally within 1800 covers it.
	T.eq(R.Skip(1, 5, { ago = 2 }), false)
	-- Nobody near, but two unseen and Roshan quiet: the ward goes.
	T.eq(R.Skip(0, 2, nil), false)
end)

-- Smoke runs on the stub API: Radiant Io, the Dire bank of the top Roshan pit (-1700, 2728) of game 308.
local function spots()
	return {
		{ location = Vector(-1700, 2728, 0), role = "contest", side = "dire" },
		{ location = Vector(-3379, 743, 0), role = "contest", side = "radiant" },
		{ location = Vector(1015, 3593, 0), role = "uber", side = "dire" },
	}
end

local function skipLines()
	local found = {}
	for _, line in ipairs(T.stub.printed or {}) do
		if string.find(line, "contest-skip", 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

T.test("ward cover: every enemy seen far from Roshan, the enemy contest spot stays", function()
	local R = rules()
	local bot = GetBot()
	local out = R.Drop(bot, spots(), "observer")
	T.eq(#out, 3)
	T.eq(#skipLines(), 0)
end)

T.test("ward cover: three enemies unseen and no ally near, the enemy contest spot is dropped", function()
	local R = rules()
	local bot = GetBot()
	for i = 1, 3 do
		T.stub.teams[TEAM_DIRE][i]._seenAge = 20
	end
	local out = R.Drop(bot, spots(), "sentry")
	T.eq(#out, 2)
	T.eq(out[1].side, "radiant")
	local lines = skipLines()
	T.eq(#lines, 1)
	T.ok(string.find(lines[1], "why=unseen kind=sentry at=-1700,2728 allies=0 unseen=3", 1, true), lines[1])
	-- The same verdict on the next think prints nothing new (one line per spot per 10 s).
	T.stub.time = T.stub.time + 2
	R.Drop(bot, spots(), "sentry")
	T.eq(#skipLines(), 1)
end)

T.test("ward cover: an enemy just seen at Roshan's pit drops it; an ally at the spot keeps it", function()
	local R = rules()
	local bot = GetBot()
	local enemy = T.stub.teams[TEAM_DIRE][1]
	enemy._seenLoc = Vector(-2900, 2400, 0)
	enemy._seenAge = 4
	local out = R.Drop(bot, spots(), "observer")
	T.eq(#out, 2)
	local lines = skipLines()
	T.eq(#lines, 1)
	T.ok(string.find(lines[1], "why=roshan kind=observer", 1, true), lines[1])
	T.eq(R.Keep(bot, spots()[1], "roshan"), nil)
	-- An ally (slot 2) walks to the spot; the verdict is read again after CACHE_SECS.
	T.stub.teams[TEAM_RADIANT][2]._loc = Vector(-1800, 2600, 0)
	T.stub.time = T.stub.time + R.CACHE_SECS
	out = R.Drop(bot, spots(), "observer")
	T.eq(#out, 3)
	local spot, kind = R.Keep(bot, spots()[1], "roshan")
	T.ok(spot ~= nil, "objective spot kept")
	T.eq(kind, "roshan")
end)
