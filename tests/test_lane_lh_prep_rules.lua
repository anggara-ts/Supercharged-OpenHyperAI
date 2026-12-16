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

T.test("lh prep: the spot is safe past every enemy hero's attack range + 150 (melee counts as 350)", function()
	local R = rules()
	local bot, spot = { x = 0, y = 0 }, { x = 400, y = 0 }
	T.eq(R.HeroNeed(550), 700)
	T.eq(R.HeroNeed(150), 500, "melee: 350 + 150")
	local place = R.SafeSpot(bot, spot, { { x = 1101, y = 0, range = 550 } })
	T.eq(place.safe, "yes", "701 from Sniper")
	T.eq(place.x, 400)
	place = R.SafeSpot(bot, spot, {})
	T.eq(place.safe, "yes", "no hero")
end)

T.test("lh prep: an unsafe spot falls back to the safe point on the line toward it, else none", function()
	local R = rules()
	local bot, spot = { x = 0, y = 0 }, { x = 400, y = 0 }
	-- Sniper at 1000: the spot is 600 from him (needs 700): the first safe point back toward the bot is x = 300.
	local place = R.SafeSpot(bot, spot, { { x = 1000, y = 0, range = 550 } })
	T.eq(place.safe, "part")
	T.near(place.x, 250, 0.01, "50-unit steps: 350 is 650 from him, 300 is 700 (not past), 250 is 750")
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
	T.eq(R.HeroNeed(600), 750)
	local bot, spot = { x = 0, y = 0 }, { x = 400, y = 0 }
	-- Lion (range 600) 1050 from the bot, 650 from the spot: unsafe with the pad (750), safe without it.
	local lion = { { x = 1050, y = 0, range = 600 } }
	T.eq(R.SafeSpot(bot, spot, lion, {}, 0).safe, "yes")
	T.eq(R.SafeSpot(bot, spot, lion, {}).safe, "part")
end)
