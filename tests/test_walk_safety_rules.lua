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

-- Dire's ancient, roughly: "past the front" is measured along front -> enemy ancient.
local ENEMY_BASE = P(5500, 4900)

T.test("walk safety: the game 185 5:20 lotus walk with our wave at their T1 is not path-front", function()
	local R = rules()
	-- Crystal Maiden near our bot T1, our front ~870 from their bot T1, MudBot's Mars and Lion defending it (bb_sample
	-- t=310 / t=316), 1400-1900 from the pool and off her way.
	local enemies = { P(6096, -3655), P(6319, -3322) }
	local front = P(6300, -2900)
	T.eq(R.PathRisk(P(4000, -6000), P(7504, -4405), enemies, front, OUR_BASE, false, 1, ENEMY_BASE), nil)
	local cross, along = R.FrontCross(P(4000, -6000), P(7504, -4405), front, OUR_BASE, ENEMY_BASE)
	T.eq(cross, false)
	T.ok(along < 0, "the pool lies behind the front along the lane: " .. tostring(along))
	-- The old straight-line rule (no enemy ancient given) still calls it past the front.
	T.eq(R.PathRisk(P(4000, -6000), P(7504, -4405), enemies, front, OUR_BASE, false, 1), "path-front")
end)

T.test("walk safety: a way across our lane front with an enemy hero there stays path-front", function()
	local R = rules()
	local enemies = { P(5600, -6800) }
	local front = P(5600, -5700)
	local why, cross = R.PathRisk(P(3000, -6200), P(7504, -4405), enemies, front, OUR_BASE, false, 1, ENEMY_BASE)
	T.eq(why, "path-front")
	T.eq(cross, true, "the way passes the front within 600")
end)

-- Game 186, t=585: Crystal Maiden and Wraith King with our wave at their bot T1 (ours=8 theirs=0) walk back to the bottom
-- pool, 1386 behind the front; an enemy hero by the front. Before: cross=yes (the bot stood at the front) -> path-front.
T.test("walk safety: a walk back from the front does not cross it (game 186)", function()
	local R = rules()
	local front = P(6300, -2900)
	local me = P(6250, -2700) -- by the front, a step ahead of it
	local pool = P(7504, -4405)
	local cross, along = R.FrontCross(me, pool, front, OUR_BASE, ENEMY_BASE)
	T.eq(cross, false, "heading back toward our side")
	T.ok(along < 0, "the pool lies behind the front: " .. tostring(along))
	local enemies = { P(6400, -2000) }
	T.eq(R.PathRisk(me, pool, enemies, front, OUR_BASE, false, 2, ENEMY_BASE), nil, "no path-front")
	-- The same walk the other way (from behind the pool to past the front) still crosses.
	local cross2 = R.FrontCross(P(7504, -4405), P(6300, -2300), front, OUR_BASE, ENEMY_BASE)
	T.eq(cross2, true, "heading forward through the front")
end)

-- Game 186, t=509 / t=520: Crystal Maiden ~5600 from the bottom pool, alone, the wave even (ours=4 theirs=4), MudBot's
-- Mars 5759,-5875 and Lion 5686,-5578 at our bottom lane front, ~1000 from her way. cross=no along=1651: still path-front
-- (the pool lies past the front and the heroes at the front stand by the way).
T.test("walk safety: the game 186 8:29 walk past Mars and Lion at the front stays path-front", function()
	local R = rules()
	local front = P(5300, -6000)
	local enemies = { P(5759, -5875), P(5686, -5578) }
	local why, cross = R.PathRisk(P(-172, -4885), P(7504, -4405), enemies, front, OUR_BASE, false, 1, ENEMY_BASE)
	T.eq(why, "path-front")
	T.eq(cross, false, "not a crossing: the enemy heroes stand by the way")
end)

-- Game 187, t=536 / t=458: Crystal Maiden walked toward the bottom pool; the way passed beside the front but ended
-- behind it (`cross=yes along=-371`, the ward walk `cross=yes along=-316`). Not a crossing.
T.test("walk safety: a walk ending behind the front does not cross it (game 187)", function()
	local R = rules()
	local front = P(6600, -4100)
	local me = P(5806, -4900)
	local pool = P(7504, -4405)
	local cross, along = R.FrontCross(me, pool, front, OUR_BASE, ENEMY_BASE)
	T.ok(along < 0, "the pool lies behind the front: " .. tostring(along))
	T.eq(cross, false, "beside the front, not across it")
	-- A goal past the front on the same side still crosses.
	local cross2, along2 = R.FrontCross(me, P(7200, -3300), front, OUR_BASE, ENEMY_BASE)
	T.ok(along2 > 0, "past the front: " .. tostring(along2))
	T.eq(cross2, true, "heading through the front")
end)

T.test("walk safety: lotus spawn marks", function()
	local R = rules()
	T.eq(R.NearMark(357, 180, 20), true, "3 s before 6:00")
	T.eq(R.NearMark(190, 180, 20), true, "10 s after 3:00")
	T.eq(R.NearMark(320, 180, 20), false, "5:20: 40 s before 6:00")
	T.eq(R.NearMark(100, 180, 20), false)
	T.eq(R.NearMark(5, 180, 20), false, "no lotus before the first mark")
end)

T.test("walk safety: the game 185 spawn contests (5:20 goes, 6:00 does not)", function()
	local R = rules()
	local pool = P(7504, -4405)
	-- 6:00: Mars and Lion last seen near their T1 (bb_sample t=356-358), 1650-1800 from the pool, coming for the
	-- spawn; Wraith King not with her.
	local why, n = R.ContestBlock({
		pool = pool,
		enemies = { P(6262, -3293), P(6767, -2807) },
		nearMark = true,
		withUs = 1,
	})
	T.eq(why, "contest-outnumbered")
	T.eq(n, 2)
	T.eq(
		R.ContestBlock({ pool = pool, enemies = { P(6262, -3293), P(6767, -2807) }, nearMark = true, withUs = 2 }),
		nil,
		"with her lane partner along"
	)
	-- 5:20: the same two ~1600 from the pool, mid-cycle: off the mark only 1200 of the pool counts.
	why, n = R.ContestBlock({ pool = pool, enemies = { P(6096, -3655), P(6319, -3322) }, nearMark = false, withUs = 1 })
	T.eq(why, nil)
	T.eq(n, 0)
	T.eq(R.LotusBlock({ hp = 0.9, ours = 3, theirs = 2, contest = "contest-outnumbered" }), "contest-outnumbered")
	T.eq(R.LotusBlock({ hp = 0.9, ours = 7, theirs = 2 }), nil, "5:20: wave pushed, nothing blocks")
end)

T.test(
	"walk safety rules: a new push-near check-in asks the lotus walk checks with a margin (#472, game 189)",
	function()
		local R = rules()
		local strict = { hpMargin = R.STRICT_HP_MARGIN, waveMargin = R.STRICT_WAVE_MARGIN }
		-- The walk stops under 0.6 HP; a new check-in needs 0.7 (game 189: Lion checked in at t=735 and his walk stopped at 0.57 HP, t=744).
		T.eq(R.LotusBlock({ hp = 0.65, ours = 4, theirs = 2 }), nil, "a walk under way at 0.65")
		T.eq(
			R.LotusBlock({ hp = 0.65, ours = 4, theirs = 2, hpMargin = strict.hpMargin }),
			"hp",
			"a new check-in at 0.65"
		)
		-- An even wave lets a walk go on, but a new check-in waits for ours to lead by one.
		T.eq(R.LotusBlock({ hp = 0.9, ours = 4, theirs = 4 }), nil, "even wave, walk under way")
		T.eq(
			R.LotusBlock({ hp = 0.9, ours = 4, theirs = 4, waveMargin = strict.waveMargin }),
			"wave",
			"even wave, new check-in"
		)
		T.eq(R.LotusBlock({ hp = 0.9, ours = 5, theirs = 4, waveMargin = strict.waveMargin }), nil, "ours lead by one")
	end
)
