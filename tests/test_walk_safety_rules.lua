-- bots/lib/systems/walk_safety_rules.lua: ward and lotus walks are not taken past enemy heroes or across their side of
-- our lane fight (#15, #32; live game 179: Crystal Maiden at 0:20-0:39 and 2:47-3:06).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_crystal_maiden" })
	return require(GetScriptDirectory() .. "/lib/systems/walk_safety_rules")
end

local function P(x, y)
	return { x = x, y = y }
end

-- Radiant's ancient, roughly (only the distances to it matter).
local OUR_BASE = P(-5800, -5300)

T.test("walk safety: the game 179 early ward walk passes Mars at the first wave", function()
	local R = rules()
	-- t=20: Crystal Maiden at 4301,-6098 picks the Dire-side spot 6113,-3427; at t=30 Mars 5983,-4933 and Lion
	-- 6373,-4687 stand between her and it.
	local enemies = { P(5983, -4933), P(6373, -4687) }
	T.eq(R.PathRisk(P(4301, -6098), P(6113, -3427), enemies, nil, nil, true), "path-hero")
end)

T.test("walk safety: the game 179 lotus walk passes Mars and Lion", function()
	local R = rules()
	-- t=180: from 4573,-6102 to the pool 7504,-4405; Mars 5859,-5831 and Lion 5863,-5533 at t=182.
	local enemies = { P(5859, -5831), P(5863, -5533) }
	T.eq(R.PathRisk(P(4573, -6102), P(7504, -4405), enemies, nil, nil, false), "path-hero")
end)

T.test("walk safety: a goal past our front with an enemy hero at the front is path-front", function()
	local R = rules()
	-- The enemy hero is 1500 off the way but 1100 from our front; the pool lies past the front.
	local enemies = { P(5600, -6800) }
	local front = P(5600, -5700)
	T.eq(R.PathRisk(P(3000, -6200), P(7504, -4405), enemies, front, OUR_BASE, false), "path-front")
	T.eq(R.PathRisk(P(3000, -6200), P(7504, -4405), {}, front, OUR_BASE, false), nil, "no enemy hero: safe")
end)

T.test("walk safety: a jungle spot beside the lane is not past the front", function()
	local R = rules()
	-- Radiant's bot-lane small camp side (3978,-5027) is nearer our ancient than a front at 5600,-5700.
	local enemies = { P(5600, -6800) }
	T.eq(R.PathRisk(P(3000, -6200), P(3978, -5027), enemies, P(5600, -5700), OUR_BASE, false), nil)
end)

T.test("walk safety: an enemy hero behind the bot does not block", function()
	local R = rules()
	-- Behind the bot (along the way, before its start) and farther from the goal than the bot.
	T.eq(R.PathRisk(P(0, 0), P(2000, 0), { P(-600, 100) }, nil, nil, false), nil)
	-- Beside the way, between start and goal, within 900.
	T.eq(R.PathRisk(P(0, 0), P(2000, 0), { P(1000, 800) }, nil, nil, false), "path-hero")
	-- Beside the way but farther than 900.
	T.eq(R.PathRisk(P(0, 0), P(2000, 0), { P(1000, 1000) }, nil, nil, false), nil)
end)

T.test("walk safety: an enemy-side spot with an enemy hero next to it", function()
	local R = rules()
	-- 950 from the spot, behind it as seen from the bot (beyond the goal end of the way).
	local enemies = { P(2000, 950) }
	T.eq(R.PathRisk(P(0, 0), P(2000, 0), enemies, nil, nil, true), "spot-hero")
	T.eq(R.PathRisk(P(0, 0), P(2000, 0), { P(3500, 0) }, nil, nil, true), nil, "1500 past the spot")
end)

T.test("walk safety: lotus walk gates", function()
	local R = rules()
	T.eq(R.LotusBlock({ hp = 0.48, ours = 3, theirs = 2 }), "hp", "game 179 t=180: 48% HP")
	T.eq(R.LotusBlock({ hp = 0.9, hit = true }), "hit")
	T.eq(R.LotusBlock({ hp = 0.9, risk = "path-hero" }), "path-hero")
	T.eq(R.LotusBlock({ hp = 0.9, ours = 2, theirs = 4 }), "wave", "our wave losing")
	T.eq(R.LotusBlock({ hp = 0.9, ours = 3, theirs = 3 }), nil)
	T.eq(R.LotusBlock({ hp = 0.3, beside = true }), nil, "already at the pool: no walk to judge")
end)

T.test("walk safety: segment distance", function()
	local R = rules()
	local d, t = R.SegmentDist(P(5, 3), P(0, 0), P(10, 0))
	T.near(d, 3, 1e-6)
	T.near(t, 0.5, 1e-6)
	d, t = R.SegmentDist(P(-4, 3), P(0, 0), P(10, 0))
	T.near(d, 5, 1e-6)
	T.ok(t < 0)
	d = R.SegmentDist(P(3, 4), P(0, 0), P(0, 0))
	T.near(d, 5, 1e-6)
end)

T.test("walk safety: a lone hero near the way does not stop a walk with an ally along (game 180)", function()
	local R = rules()
	local enemies = { P(5000, -5000) }
	T.eq(R.PathRisk(P(4000, -6000), P(6000, -4000), enemies, nil, nil, false, 2), nil, "1 enemy vs 2 of us")
	T.eq(R.PathRisk(P(4000, -6000), P(6000, -4000), enemies, nil, nil, false, 1), "path-hero", "alone")
	enemies[2] = P(5200, -4800)
	T.eq(R.PathRisk(P(4000, -6000), P(6000, -4000), enemies, nil, nil, false, 2), "path-hero", "2 vs 2")
end)
