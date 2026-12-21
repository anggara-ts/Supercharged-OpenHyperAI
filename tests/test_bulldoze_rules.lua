-- bots/lib/systems/bulldoze_rules.lua (#136 game 102): Spirit Breaker's Bulldoze before a disable lands, and in a
-- retreat under pressure.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_spirit_breaker" })
	return require(GetScriptDirectory() .. "/lib/systems/bulldoze_rules")
end

T.test("bulldoze rules: which spells are disables", function()
	local R = rules()
	T.ok(R.IsDisable("dark_willow_bramble_maze", false), "Bramble Maze (root zone, game 102 t=362)")
	T.ok(R.IsDisable("lion_voodoo", false), "Hex")
	T.ok(R.IsDisable("lion_impale", false), "Earth Spike")
	T.ok(R.IsDisable("mirana_arrow", false), "Sacred Arrow")
	T.ok(R.IsDisable("invoker_tornado", false), "Tornado (a linear disable)")
	T.ok(R.IsDisable("some_stun_projectile", true), "a stun projectile (Fu.IsStunProjectileSpell)")
	T.ok(not R.IsDisable("queenofpain_sonic_wave", false), "a nuke")
	T.ok(not R.IsDisable("hoodwink_sharpshooter", false), "a damage skillshot")
	T.ok(not R.IsDisable("pudge_meat_hook", false), "a hook: status resistance does nothing to it")
	T.ok(not R.IsDisable("dark_willow_shadow_realm", false), "a buff")
	T.ok(not R.IsDisable(nil, false), "no name")
end)

T.test("bulldoze rules: a disable zone at his feet", function()
	local R = rules()
	-- game 102 t=362: Bramble Maze on him, rooted 0.9s later; [SHy-BRAMBLE] rooted castDist=105..396 age=0.5..0.9
	T.ok(R.ZoneReaches("dark_willow_bramble_maze", 0.1, 168), "cast 168 away, 0.1s ago")
	T.ok(R.ZoneReaches("dark_willow_bramble_maze", 0.4, 580), "inside placement 500 + latch 90")
	T.ok(not R.ZoneReaches("dark_willow_bramble_maze", 0.4, 650), "outside the maze")
	T.ok(not R.ZoneReaches("dark_willow_bramble_maze", 1.5, 100), "an old maze: the root came or he walked")
	T.ok(R.ZoneReaches("lina_light_strike_array", 0.2, 300), "another area disable, default radius")
	T.ok(not R.ZoneReaches("lina_light_strike_array", 0.2, 500), "outside the default radius")
	T.ok(not R.ZoneReaches("lion_voodoo", 0.1, 0), "a single-target disable is no zone")
	T.ok(not R.ZoneReaches("lina_dragon_slave", 0.1, 0), "not a disable")
end)

T.test("bulldoze rules: a projectile in time", function()
	local R = rules()
	T.ok(R.InTime(0.5), "lands in 0.5s")
	T.ok(R.InTime(1.5), "lands in 1.5s")
	T.ok(not R.InTime(2.5), "still far: later")
	T.ok(not R.InTime(0.05), "lands before the order: no")
	T.ok(not R.InTime(nil), "unknown")
end)

T.test("bulldoze rules: in a retreat", function()
	local R = rules()
	T.eq(R.RetreatWhy({ hitBy = 2, hpRatio = 0.8 }), "hit-by", "hit by two heroes at any HP")
	-- game 102 t=365: hp 0.59 hitBy=2, Dark Willow standing and casting (not chasing)
	T.eq(R.RetreatWhy({ hitBy = 2, hpRatio = 0.59, hitRecently = true }), "hit-by", "game 102 t=365")
	T.eq(R.RetreatWhy({ hitBy = 1, hpRatio = 0.4, hitRecently = true }), "low-hp", "low and hit")
	T.eq(R.RetreatWhy({ hitBy = 0, hpRatio = 0.4, enemyClose = true }), "low-hp", "low with an enemy close")
	T.eq(R.RetreatWhy({ hitBy = 0, hpRatio = 0.4 }), nil, "low, walking home alone: keep it")
	T.eq(R.RetreatWhy({ hitBy = 1, hpRatio = 0.7, hitRecently = true }), nil, "above half, one hitter")
end)

T.test("bulldoze rules: the chase cast (#136, after game 103)", function()
	local R = rules()
	local function chase(over)
		local c = {
			chasing = true,
			charging = false,
			dist = 800,
			attackRange = 150,
			distGrew = true,
			targetSpeed = 300,
			ownSpeed = 320,
			hpRatio = 0.8,
			invisible = false,
		}
		for k, v in pairs(over or {}) do
			c[k] = v
		end
		return R.ChaseWhyNot(c)
	end
	T.eq(chase(), nil, "the target gets away 800 off: cast")
	T.eq(chase({ distGrew = false, targetSpeed = 320 }), nil, "not away yet, but as fast as him: cast")
	T.eq(chase({ distGrew = false, targetSpeed = 280 }), "closing", "slower and not away: he catches up")
	T.eq(chase({ chasing = false }), "not-chasing", "not in an attack mode")
	T.eq(chase({ charging = true }), "charging", "the charge carries him")
	T.eq(chase({ invisible = true }), "invisible", "a cast ends Shadow Walk")
	T.eq(chase({ hpRatio = 0.29 }), "low-hp", "under 0.3")
	T.eq(chase({ hpRatio = 0.3 }), nil, "0.3")
	-- (pairs skips a nil override, so the no-target case is built without dist)
	T.eq(R.ChaseWhyNot({ chasing = true, hpRatio = 0.8 }), "no-target", "no hero target")
	T.eq(chase({ dist = 250 }), "in-range", "within his attack range + 100")
	T.eq(chase({ dist = 251 }), nil, "just outside")
	T.eq(chase({ dist = 1200 }), nil, "1200")
	T.eq(chase({ dist = 1201 }), "far", "beyond 1200")
end)
