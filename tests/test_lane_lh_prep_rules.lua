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

T.test("lh prep: a line on a change of creep, at most every 3 s", function()
	local R = rules()
	T.eq(R.ShouldLog(true, 10, nil), true)
	T.eq(R.ShouldLog(false, 10, nil), false)
	T.eq(R.ShouldLog(true, 12, 13), false)
	T.eq(R.ShouldLog(true, 13, 13), true)
end)
