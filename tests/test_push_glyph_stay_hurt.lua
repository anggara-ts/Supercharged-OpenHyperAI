-- bots/lib/systems/push_rules.lua: a tier 1 Glyph stay with nothing to hit stands past the tower's reach
-- (PushRules.GlyphStayHoldPoint's minDist), and it ends on the HP lost to anything but the tower in 2s
-- (PushRules.GlyphStayHurt, GlyphStayBlock "hurt"). #87, game 244 t=868-879 (Keeper at Radiant's top T1).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(a, b)
	return tostring(a) .. "/" .. tostring(b)
end

T.test("glyph stay: a hold with nothing to hit stands past the tower's reach (game 244 t=868, 749 of 868)", function()
	local R = rules()
	-- Tower at the origin, our side straight down (b = 0,-1), our creeps' centre at (0, -500): 200 behind it is 700
	-- from the tower, inside a reach of 868.
	local edge = 868 + R.GLYPH_STAY_HOLD_MARGIN
	local x, y = R.GlyphStayHoldPoint(0, 0, 0, -500, 0, -1, 200, 0, edge)
	T.near(x, 0, 1e-6, "straight behind: x")
	T.near(y, -968, 1e-6, "out to the reach + 100")
	x, y = R.GlyphStayHoldPoint(0, 0, 0, -500, 0, -1, 200, 150, edge)
	T.ok(math.sqrt(x * x + y * y) >= edge - 1e-6, "to the side: still past it")
	x, y = R.GlyphStayHoldPoint(0, 0, 0, -900, 0, -1, 200, 0, edge)
	T.near(y, -1100, 1e-6, "creeps already past the reach: centre + back, as before")
	x, y = R.GlyphStayHoldPoint(0, 0, 0, -500, 0, -1, 200, 0)
	T.near(y, -700, 1e-6, "no minimum given: as before")
end)

T.test("glyph stay: 0.15 of max HP lost in 2s to anything but the tower ends it (game 244 t=871-874)", function()
	local R = rules()
	-- Keeper: 1.00 until t=871, then Sniper's Shrapnel from the fog and Techies' blast; the tower shot our creeps.
	local samples = {}
	local function add(t, hp, towerOn)
		samples[#samples + 1] = { t = t, hp = hp, towerOn = towerOn }
	end
	add(870.0, 1.00, false)
	add(871.0, 1.00, false)
	add(872.0, 0.86, false)
	T.near(R.GlyphStayHurt(samples, 872.0), 0.14, 1e-6, "0.14 in 2s: not yet")
	local s = { tier = 1, waveBigger = true, hp = 0.86, allies = 4, enemies = 1, creeps = 3, hurt = 0.14 }
	T.eq(R.GlyphStayBlock(s), nil, "under 0.15: the stay goes on")
	add(872.6, 0.80, false)
	s.hp, s.hurt = 0.80, R.GlyphStayHurt(samples, 872.6)
	T.near(s.hurt, 0.20, 1e-6, "0.20 in 1.6s")
	T.eq(R.GlyphStayBlock(s), "hurt", "the stay ends why=hurt")
	T.eq(pair(R.GlyphWait(s)), "edge/tier1", "the wait goes to the edge (glyph-stay-end why=hurt)")
	-- Older samples leave the window; the last one at or before its start stays as the baseline.
	add(875.0, 0.80, false)
	T.near(R.GlyphStayHurt(samples, 875.0), 0, 1e-6, "nothing lost in the last 2s")
	T.eq(#samples, 2, "pruned to the baseline and the newest")
	-- The tower's shots are not counted here (the tower-on-me block reads them).
	local towerHits = {
		{ t = 10.0, hp = 1.00, towerOn = false },
		{ t = 10.5, hp = 0.90, towerOn = true },
		{ t = 11.0, hp = 0.80, towerOn = true },
		{ t = 11.5, hp = 0.75, towerOn = false },
	}
	T.near(R.GlyphStayHurt(towerHits, 11.5), 0, 1e-6, "drops next to a tower shot: not counted")
	-- A gap (another mode had the bot): the loss since the last sample counts in full.
	local gap = { { t = 20.0, hp = 0.9, towerOn = false }, { t = 23.0, hp = 0.6, towerOn = false } }
	T.near(R.GlyphStayHurt(gap, 23.0), 0.3, 1e-6, "0.3 since the last look")
	T.near(R.GlyphStayHurt({}, 5), 0, 1e-6, "no samples")
end)
