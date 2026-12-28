-- bots/lib/systems/lane_lh_prep_rules.lua: a laner stands at the attack-range edge of a dying creep before its last hit
-- or deny, out of the enemy heroes' reach (#386 item 2, maintainer live game 122).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_lh_prep_rules")
end

local function creep(kind, hpShare, dist, extra)
	local c = { kind = kind, hp = math.floor(550 * hpShare), hpShare = hpShare, dist = dist, nearTower = false }
	for key, value in pairs(extra or {}) do
		c[key] = value
	end
	return c
end

T.test("lh prep: the nearest lane creep under 50% HP, enemy (last hit) or ours (deny)", function()
	local R = rules()
	local s = { shortRange = false, damage = 60 }
	T.eq(R.Pick({ creep("lh", 0.6, 300), creep("lh", 0.4, 700), creep("deny", 0.45, 500) }, s), 3, "nearest low creep")
	T.eq(R.Pick({ creep("lh", 0.5, 300) }, s), nil, "50% exactly: not yet")
	T.eq(R.Pick({ creep("lh", 0.3, 300, { nearTower = true }), creep("lh", 0.4, 800) }, s), 2, "not by an enemy tower")
	T.eq(R.Pick({ creep("deny", 0.3, 300, { blocked = true }) }, s), nil, "spot in the exit zone / a deep tower")
	T.eq(R.Pick({}, s), nil)
end)

T.test("lh prep: the old short-range wait spot (enemy creep within 2.5 hits) stays a subset", function()
	local R = rules()
	-- A 1200 HP siege creep at 140 HP (12%) is under 50% anyway; a flagbearer-like 300 max HP creep at 160 (53%)
	-- is within 2.5 hits of a 70 damage Huskar only.
	local tough = { kind = "lh", hp = 160, hpShare = 0.53, dist = 400 }
	T.eq(R.Pick({ tough }, { shortRange = true, damage = 70 }), 1, "short range: 160 <= 2.5 x 70")
	T.eq(R.Pick({ tough }, { shortRange = false, damage = 70 }), nil, "long range: only under 50%")
	local ours = { kind = "deny", hp = 160, hpShare = 0.53, dist = 400 }
	T.eq(R.Pick({ ours }, { shortRange = true, damage = 70 }), nil, "the 2.5-hit rule was for enemy creeps only")
end)

T.test("lh prep: the spot is 50 inside the attack range, never closer than both hulls + 60 (live game 170)", function()
	local R = rules()
	T.eq(R.IN_RANGE_PAD, 50)
	T.eq(R.SpotDist(550, 16, 24), 516, "Sniper: 550 + 16 - 50, in reach (was 606)")
	T.eq(R.SpotDist(150, 16, 24), 116, "melee 150: 150 + 16 - 50")
	T.eq(R.SpotDist(100, 16, 24), 100, "short melee: the hull guard 16 + 24 + 60")
	T.eq(R.SpotDist(0, 16, 24), 100, "never on the creep")
	T.eq(R.SpotDist(550, nil, nil), 500, "no hull read")
	local src = T.read("bots/lib/systems/lane_lh_prep.lua")
	T.ok(src:find("Rules.SpotDist(attackRange", 1, true) ~= nil, "the API side uses it")
	T.ok(src:find("EDGE_PAD", 1, true) == nil, "the old outside-reach pad is gone")
end)

T.test("lh prep: gate on the bot's HP and creep aggro", function()
	local R = rules()
	T.eq(R.Gate(0.45, 0.45, 0), true)
	local ok, why = R.Gate(0.44, 0.45, 0)
	T.eq(ok, false)
	T.eq(why, "hp")
	ok, why = R.Gate(0.9, 0.45, 2)
	T.eq(ok, false)
	T.eq(why, "aggro")
	T.eq(R.Gate(0.9, 0.45, 1), true, "one creep on it: still steps up")
end)

T.test("lh prep: the spot is safe past every enemy hero's attack range + 100 (melee counts as 350)", function()
	local R = rules()
	local bot, spot = { x = 0, y = 0 }, { x = 400, y = 0 }
	T.eq(R.HeroNeed(550), 650, "live game 180: + 100, was + 150")
	T.eq(R.HeroNeed(150), 450, "melee: 350 + 100")
	local place = R.SafeSpot(bot, spot, { { x = 1101, y = 0, range = 550 } })
	T.eq(place.safe, "yes", "701 from Sniper")
	T.eq(place.x, 400)
	place = R.SafeSpot(bot, spot, {})
	T.eq(place.safe, "yes", "no hero")
end)

T.test("lh prep: an unsafe spot falls back to the safe point on the line toward it, else none", function()
	local R = rules()
	local bot, spot = { x = 0, y = 0 }, { x = 400, y = 0 }
	-- Sniper at 1000: the spot is 600 from him (needs 650): the first safe point back toward the bot is x = 300.
	local place = R.SafeSpot(bot, spot, { { x = 1000, y = 0, range = 550 } })
	T.eq(place.safe, "part")
	T.near(place.x, 300, 0.01, "50-unit steps: 350 is 650 from him (not past), 300 is 700")
	-- A melee hero on the bot: no point on the line gains anything.
	T.eq(R.SafeSpot(bot, spot, { { x = 100, y = 0, range = 150 } }), nil)
	-- The spot within one step of the bot and not safe: none.
	T.eq(R.SafeSpot(bot, { x = 40, y = 0 }, { { x = 100, y = 0, range = 150 } }), nil)
end)

T.test(
	"lh prep: enemy creeps that would target the bot keep the spot out of their reach (#386 sparring game)",
	function()
		local R = rules()
		T.eq(R.CreepNeed(500), 550, "melee: 500 + 50")
		T.eq(R.CreepNeed(800), 850, "siege")
		-- t=397: Sniper (range 550) goes to deny our siege creep 876 away: the edge spot is 270 in front of him. An enemy
		-- ranged creep already on him stands at (450, 100): 206 from the spot, 461 from him: no point on the way is out of
		-- its 600 + 50, so no step-up (the wait spot keeps him back). Before: safe=yes, nearest=-1.
		local bot, spot = { x = 0, y = 0 }, { x = 270, y = 0 }
		local onHim = { { x = 450, y = 100, acquire = 600 } }
		T.eq(R.CreepsAt(spot, onHim), 1)
		T.eq(R.SafeSpot(bot, spot, {}, onHim), nil, "t=397: no step-up into the creep on him")
		-- The same deny with the enemy creeps busy on other targets (not passed in): the spot stands.
		T.eq(R.SafeSpot(bot, spot, {}, {}).safe, "yes")
		-- A melee creep with no target 800 ahead of the bot: the spot at 400 is 400 from it (needs more than 550): the safe
		-- point on the line back is at 200 (250 is exactly 550 from it, not past it).
		local idle = { { x = 800, y = 0, acquire = 500 } }
		local place = R.SafeSpot(bot, { x = 400, y = 0 }, {}, idle)
		T.eq(place.safe, "part")
		T.near(place.x, 200, 0.01, "600 from the idle creep")
		T.eq(R.CreepsAt({ x = 400, y = 0 }, idle), 1)
		-- Heroes and creeps together: both must be clear.
		T.eq(R.SafeSpot(bot, { x = 400, y = 0 }, { { x = 1101, y = 0, range = 550 } }, idle).safe, "part")
	end
)

T.test("lh prep: a bot past the creep gets its spot on our side (toward our fountain)", function()
	local R = rules()
	T.eq(R.Anchor(5000, 5400), "bot", "the bot nearer our fountain than the creep")
	T.eq(R.Anchor(5600, 5400), "fountain", "the bot past the creep (after a harass)")
	T.eq(R.Anchor(5400, 5400), "bot")
end)

T.test("lh prep: a line on a change of creep, at most every 3 s", function()
	local R = rules()
	T.eq(R.ShouldLog(true, 10, nil), true)
	T.eq(R.ShouldLog(false, 10, nil), false)
	T.eq(R.ShouldLog(true, 12, 13), false)
	T.eq(R.ShouldLog(true, 13, 13), true)
end)

T.test("lh-prep: a melee last hit keeps only the enemy hero's range above 60% HP (game 172 decision)", function()
	local R = rules()
	T.eq(R.HeroPad(150, "lh", 0.8), 0)
	T.eq(R.HeroPad(150, "lh", 0.59), R.SAFE_PAD, "low HP keeps the pad")
	T.eq(R.HeroPad(150, "deny", 0.8), R.SAFE_PAD, "denies keep the pad")
	T.eq(R.HeroPad(550, "lh", 1.0), R.SAFE_PAD, "ranged keeps the pad")
	T.eq(R.HeroNeed(600, 0), 600)
	T.eq(R.HeroNeed(600), 700, "live game 180: + 100")
	local bot, spot = { x = 0, y = 0 }, { x = 400, y = 0 }
	-- Lion (range 600) 1050 from the bot, 650 from the spot: unsafe with the pad (700), safe without it.
	local lion = { { x = 1050, y = 0, range = 600 } }
	T.eq(R.SafeSpot(bot, spot, lion, {}, 0).safe, "yes")
	T.eq(R.SafeSpot(bot, spot, lion, {}).safe, "part")
end)

T.test("lh prep: the soonest-dying candidate, not the nearest (live game 178, 11:36)", function()
	local R = rules()
	local s = { shortRange = false, damage = 60 }
	-- Game 178 t=689: our siege creep at 39% next to Wraith King, nobody hitting it; an enemy melee creep at the
	-- clash line 760 away dying in ~1.2 s.
	local siege = creep("deny", 0.39, 439, { dps = 0 })
	local melee = creep("lh", 0.30, 760, { dps = 130 })
	local index, why = R.PickSoonest({ siege, melee }, s)
	T.eq(index, 2, "the dying last hit, not the creep nobody hits")
	T.eq(why, "soonest")
	-- A deny that dies 1 s sooner than the last hit loses to it (DENY_MARGIN 1.5).
	local deny = creep("deny", 0.30, 300, { hp = 100, dps = 100 }) -- 1.0 s
	local lh = creep("lh", 0.30, 600, { hp = 200, dps = 100 }) -- 2.0 s
	index, why = R.PickSoonest({ deny, lh }, s)
	T.eq(index, 2, "last hit first")
	T.eq(why, "lh-first")
	-- 2 s sooner: the deny wins.
	local lateLh = creep("lh", 0.30, 600, { hp = 300, dps = 100 }) -- 3.0 s
	index, why = R.PickSoonest({ deny, lateLh }, s)
	T.eq(index, 1, "a much sooner deny")
	T.eq(why, "soonest")
end)

T.test("lh prep: no damage on any candidate keeps the nearest; one candidate is 'only'", function()
	local R = rules()
	local s = { shortRange = false, damage = 60 }
	local index, why = R.PickSoonest({ creep("lh", 0.4, 700), creep("deny", 0.45, 500) }, s)
	T.eq(index, 2)
	T.eq(why, "nearest")
	index, why = R.PickSoonest({ creep("lh", 0.6, 300), creep("lh", 0.4, 700, { dps = 50 }) }, s)
	T.eq(index, 2)
	T.eq(why, "only")
	T.eq(R.PickSoonest({ creep("lh", 0.6, 300) }, s), nil, "no candidate")
	T.eq(R.PickSoonest({ creep("lh", 0.3, 300, { nearTower = true, dps = 90 }) }, s), nil, "by an enemy tower")
end)

T.test("lh prep: a second candidate within 450 pulls the spot toward it, the pick stays in reach", function()
	local R = rules()
	local s = { shortRange = false, damage = 60 }
	local a = creep("lh", 0.3, 300, { x = 0, y = 0, dps = 100 })
	local b = creep("lh", 0.4, 500, { x = 300, y = 0, dps = 50 })
	local far = creep("lh", 0.4, 900, { x = 900, y = 0, dps = 200 })
	T.eq(R.Partner({ a, b, far }, 1, s), 2, "the near one, not the one 900 away")
	T.eq(R.Partner({ a, far }, 1, s), nil)
	-- Melee spot 100 from creep a, on the far side from b; reach 150 + 60.
	local spot = R.CoverSpot({ x = -100, y = 0 }, { x = 0, y = 0 }, { x = 300, y = 0 }, 210)
	T.ok(spot.x > -100, "moved toward b")
	T.ok(math.abs(spot.x) <= 210, "a stays within reach")
	T.ok(spot.x <= 100, "at most half the way")
	-- A spot already out of reach does not move.
	local stay = R.CoverSpot({ x = -500, y = 0 }, { x = 0, y = 0 }, { x = 300, y = 0 }, 210)
	T.eq(stay.x, -500)
end)

T.test("lh prep: an unsafe edge spot first looks around the creep, still in range (live game 180)", function()
	local R = rules()
	local bot = { x = -800, y = 0 }
	-- Creep at the origin, edge spot 500 out toward a Sniper (range 550, needs 650) at 1000: in toward the creep on the
	-- same line, 300 out is 700 from him: safe and still within the 500 reach.
	local around = { x = 0, y = 0, max = 500, min = 100 }
	local place = R.SafeSpot(bot, { x = 500, y = 0 }, { { x = 1000, y = 0, range = 550 } }, nil, nil, around)
	T.eq(place.safe, "arc")
	T.near(place.x, 300, 0.01)
	T.near(place.y, 0, 0.01)
	-- The Sniper 600 out on that line: nothing on it is safe, the arc turns until a point is (in range, 650+ from him).
	place = R.SafeSpot(bot, { x = 500, y = 0 }, { { x = 600, y = 0, range = 550 } }, nil, nil, around)
	T.eq(place.safe, "arc")
	T.ok(math.sqrt(place.x ^ 2 + place.y ^ 2) <= 500 + 0.01, "in range of the creep")
	T.ok(math.sqrt((place.x - 600) ^ 2 + place.y ^ 2) > 650, "out of his reach")
	-- Without around: the old step back toward the bot.
	place = R.SafeSpot(bot, { x = 500, y = 0 }, { { x = 1000, y = 0, range = 550 } })
	T.eq(place.safe, "part")
end)

-- Live game 206 (maintainer, 6:26): Dire Sniper (range 710 by the log's walk-spot lines) held our siege creep at 24% HP,
-- nobody hitting it (`pick=nearest death=-1.0`), for 37 s at a spot by our mid T1 while the wave fought ahead.
T.test("lh prep drop: an untouched creep far behind our lane front is dropped (live game 206)", function()
	local R = rules()
	-- The spot 1100 nearer our fountain than our lane front; 710 + 200 = 910 is the limit.
	local behind = R.BehindFront(5000, 6100)
	T.eq(behind, 1100)
	T.eq(R.Drop({ behind = behind, range = 710, death = nil }), "behind", "nobody hits it")
	T.eq(R.Drop({ behind = behind, range = 710, death = 8 }), "behind", "hit, but it dies only in 8 s")
	T.eq(R.Drop({ behind = 900, range = 710, death = nil }), nil, "900 behind: within range + 200")
	T.eq(R.Drop({ behind = -300, range = 710, death = nil }), nil, "ahead of the front")
	T.eq(R.Drop({ behind = nil, range = 710, death = nil }), nil, "front not known")
end)

T.test("lh prep drop: a deny by our tower that dies within 3 s is still taken (the soonest kill)", function()
	local R = rules()
	T.eq(R.Drop({ behind = 1500, range = 710, death = 2.5 }), nil)
	T.eq(R.Drop({ behind = 1500, range = 710, death = 3 }), nil, "3 s exactly")
	T.eq(R.Drop({ behind = 1500, range = 710, death = 3.1 }), "behind")
	T.eq(R.Drop({ held = 30, death = 1 }), nil, "held long, but it dies now: the last hit comes")
end)

T.test("lh prep drop: a creep held over 4 s with no hit is stale, and stays out until it dies soon", function()
	local R = rules()
	T.eq(R.Drop({ held = 4 }), nil, "4 s exactly")
	T.eq(R.Drop({ held = 4.1 }), "stale")
	T.eq(R.Drop({ held = 37, death = nil }), "stale", "game 206: 37 s on one siege creep")
	T.eq(R.Drop({ held = 5, death = 6 }), "stale", "hit slowly")
	T.eq(R.StaleCleared(nil), false, "still untouched: not picked again")
	T.eq(R.StaleCleared(5), false)
	T.eq(R.StaleCleared(2), true, "dies within 3 s: back in the pick")
end)

T.test("lh prep drop: a dead or gone creep ends the wait first", function()
	local R = rules()
	T.eq(R.Drop({ alive = false, death = 1 }), "dead")
	T.eq(R.Drop({ alive = true }), nil)
end)

T.test("lh prep: the line compares with the last creep printed, not the last picked (live game 206)", function()
	local src = T.read("bots/lib/systems/lane_lh_prep.lua")
	T.ok(src:find("bot._lhPrepLogged ~= target.creep", 1, true) ~= nil, "changed is against the printed creep")
	T.ok(src:find("bot._lhPrepLogged, bot._lhPrepLoggedSafe = target.creep", 1, true) ~= nil, "set only on a print")
	T.ok(src:find("prep-drop why=%s creep=%s secs=%.1f front=%d", 1, true) ~= nil, "prep-drop line")
	T.ok(src:find("cover=%s front=%d", 1, true) ~= nil, "lh-prep front=")
	local still = T.read("bots/lib/systems/lane_wait_still.lua")
	T.ok(still:find("enemy=%d at=%d,%d front=%d", 1, true) ~= nil, "wait-still at= front=")
	T.ok(still:find("function X.End(", 1, true) ~= nil, "lh-prep can end a prep wait")
end)
