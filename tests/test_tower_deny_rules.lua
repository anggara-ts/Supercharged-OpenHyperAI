-- bots/lib/systems/tower_deny_rules.lua and tower_deny.lua: deny our own low tower from any mode when near (#521, live
-- game 213: Dire's mid T1 sat at 2% for about 28 s with Dire heroes near and nobody denied it).
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/tower_deny_rules")
end

-- A tier 1 at 4% with the enemy at it, a healthy bot in range, in a mode we can hold.
local function facts(extra)
	local s = {
		tier = 1,
		hp = 0.04,
		dist = 400,
		reach = 1000,
		inRange = true,
		attackable = true,
		backdoor = false,
		creepHit = true,
		threatened = true,
		botHp = 0.8,
		enemiesNearBot = 0,
		busy = false,
		holdable = true,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

-- The ids go by lane (bots/lib/dota/enums.lua: TOP_1..3 = 0..2, MID_1..3 = 3..5, BOT_1..3 = 6..8, BASE_1..2 = 9..10).
-- Game 272: the old grouping by thirds refused badguys_tower1_bot (id 6) as a tier 3 and let a top tier 2 through.
T.test("tower deny: tiers from the tower ids, which go by lane (TOP_1 = 0, TOP_2 = 1 .. BASE_2 = 10)", function()
	local R = rules()
	T.eq(R.Tier(0), 1) -- top 1
	T.eq(R.Tier(1), 2) -- top 2
	T.eq(R.Tier(2), 3) -- top 3
	T.eq(R.Tier(3), 1) -- mid 1
	T.eq(R.Tier(4), 2) -- mid 2
	T.eq(R.Tier(5), 3) -- mid 3
	T.eq(R.Tier(6), 1) -- bot 1
	T.eq(R.Tier(7), 2) -- bot 2
	T.eq(R.Tier(8), 3) -- bot 3
	T.eq(R.Tier(9), 4) -- base 1
	T.eq(R.Tier(10), 4) -- base 2
end)

T.test("tower deny: reach is the attack range plus a short walk, 700 to 1100 (no long walk, no TP)", function()
	local R = rules()
	T.eq(R.Reach(150), 700, "melee: the old push-mode 700")
	T.eq(R.Reach(600), 1000, "ranged: 600 + 400")
	T.eq(R.Reach(1000), 1100, "a long-range hero: capped")
	T.eq(R.Reach(nil), 700)
end)

T.test("tower deny: a tier 1 below the threshold while the enemy is at it; tier 2-4 never (#600)", function()
	local R = rules()
	T.eq(R.Decide(facts({ tier = 1 })), "low", "tier 1")
	for tier = 2, 4 do
		local why, skip = R.Decide(facts({ tier = tier }))
		T.eq(why, nil, "tier " .. tier .. " is not denied")
		T.eq(skip, "tier", "tier " .. tier)
	end
	T.eq(R.Decide(facts({ creepHit = false, threatened = true })), "low", "enemy heroes at it, no creeps")
end)

T.test("tower deny: a tier 1 below 5% is denied with nobody at it; higher tiers are not", function()
	local R = rules()
	local alone = { creepHit = false, threatened = false }
	T.eq(R.Decide(facts({ tier = 1, hp = 0.02, creepHit = false, threatened = false })), "t1-free")
	local why, skip = R.Decide(facts({ tier = 1, hp = 0.06, creepHit = false, threatened = false }))
	T.eq(why, nil, "6%: above the free-deny line")
	T.eq(skip, "safe")
	alone.tier = 2
	alone.hp = 0.02
	why, skip = R.Decide(facts(alone))
	T.eq(why, nil, "a tier 2 nobody hits keeps shooting")
	T.eq(skip, "tier")
end)

T.test("tower deny: no deny above the threshold, out of reach, or on an untargetable tower", function()
	local R = rules()
	local _, skip = R.Decide(facts({ hp = 0.08 }))
	T.eq(skip, "hp")
	_, skip = R.Decide(facts({ hp = 0 }))
	T.eq(skip, "hp", "a dead tower")
	_, skip = R.Decide(facts({ dist = 1200, reach = 1000 }))
	T.eq(skip, "far")
	_, skip = R.Decide(facts({ attackable = false }))
	T.eq(skip, "immune", "Glyph or invulnerable")
end)

T.test("tower deny: the bot's own state comes first (cast, unholdable mode, low HP, a walk into enemies)", function()
	local R = rules()
	local _, skip = R.Decide(facts({ busy = true }))
	T.eq(skip, "busy")
	_, skip = R.Decide(facts({ holdable = false }))
	T.eq(skip, "mode")
	_, skip = R.Decide(facts({ botHp = 0.2 }))
	T.eq(skip, "low-hp")
	_, skip = R.Decide(facts({ inRange = false, enemiesNearBot = 2, botHp = 0.4 }))
	T.eq(skip, "walk-danger")
	T.eq(R.Decide(facts({ inRange = true, enemiesNearBot = 3, botHp = 0.4 })), "low", "in range: one hit, no walk")
	T.eq(R.Decide(facts({ inRange = false, enemiesNearBot = 2, botHp = 0.7 })), "low", "healthy: walks the short way")
end)

T.test("tower deny: backdoor protection with no enemy creeps at the tower: no deny (old push rule)", function()
	local R = rules()
	local _, skip = R.Decide(facts({ backdoor = true, creepHit = false }))
	T.eq(skip, "backdoor")
	T.eq(R.Decide(facts({ backdoor = true, creepHit = true })), "low")
end)

T.test("tower deny: modes whose Think we can hold; Valve's attack, retreat and evasive are not", function()
	local R = rules()
	for _, name in ipairs({ "none", "laning", "farm", "push_tower_mid", "defend_tower_mid", "team_roam", "rune" }) do
		T.ok(R.ModeHoldable(name, nil), name)
	end
	for _, name in ipairs({ "retreat", "evasive_maneuvers", "item", "roam", "side_shop", "defend_ally", "?" }) do
		T.ok(not R.ModeHoldable(name, nil), name)
	end
	T.ok(not R.ModeHoldable("attack", nil), "Valve's attack mode")
	T.ok(R.ModeHoldable("attack", true), "our attack override")
end)

T.test("tower deny: a running deny ends when the tower falls, after the cap, or when refused", function()
	local R = rules()
	local h = { startAt = 100, attacked = true }
	T.eq(R.HoldEnd(h, 101, false, "low", nil), "dead")
	T.eq(R.HoldEnd(h, 101, true, "low", nil), nil, "keeps going")
	T.eq(R.HoldEnd(h, 100 + R.MAX_HOLD + 0.1, true, "low", nil), "timeout")
	T.eq(R.HoldEnd(h, 101, true, nil, "mode"), "mode", "the bot switched to a mode we cannot hold")
	local walking = { startAt = 100, attacked = false, inRangeAt = nil }
	T.eq(R.HoldEnd(walking, 103, true, "low", nil), nil, "still walking: not refused")
	local refused = { startAt = 100, attacked = false, inRangeAt = 101 }
	T.eq(R.HoldEnd(refused, 102, true, "low", nil), nil, "in range, the first swing is still coming")
	T.eq(R.HoldEnd(refused, 101 + R.REFUSE_AFTER + 0.1, true, "low", nil), "refused")
	T.eq(R.Cooldown("dead"), 0)
	T.eq(R.Cooldown("refused"), R.REFUSED_COOLDOWN)
	T.eq(R.Cooldown("timeout"), R.COOLDOWN)
end)

-- The engine side with the stub: our tier 1 mid tower at 2% next to the bot, no enemy near.
T.test("tower deny tick: a bot next to our tier 1 at 2% attacks it and logs why=t1-free", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich" })
	local loc = bot:GetLocation()
	local tower = Stub.newUnit({
		name = "npc_dota_goodguys_tower1_mid",
		team = bot:GetTeam(),
		loc = loc + Vector(300, 0, 0),
		maxHp = 1800,
		hp = 40,
		hero = false,
	})
	-- The engine's tower ids go by lane: TOWER_MID_1 is 3 (id 1 is TOWER_TOP_2, a tier 2 the rule never denies).
	Stub.towers[bot:GetTeam()][3] = tower
	local attacked = nil
	bot.Action_AttackUnit = function(_, target)
		attacked = target
	end
	local TowerDeny = require(GetScriptDirectory() .. "/lib/systems/tower_deny")
	T.eq(TowerDeny.Tick(bot), true, "ordered this think")
	T.eq(attacked, tower)
	T.ok(TowerDeny.Holding(bot), "mode Thinks held")
	local logged = false
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "[SHy-DENY]", 1, true) and string.find(line, "why=t1-free", 1, true) then
			logged = true
		end
	end
	T.ok(logged, "the [SHy-DENY] tower-deny line")
	-- The tower falls: the hold ends with result=dead and lets the modes run again.
	tower._alive = false
	Stub.time = Stub.time + 1
	T.eq(TowerDeny.Tick(bot), false)
	T.ok(not TowerDeny.Holding(bot), "hold released")
	local ended = false
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "deny-end", 1, true) and string.find(line, "result=dead", 1, true) then
			ended = true
		end
	end
	T.ok(ended, "the deny-end line")
end)

T.test("tower deny tick: no low tower costs nothing and orders nothing", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich" })
	local attacked = nil
	bot.Action_AttackUnit = function(_, target)
		attacked = target
	end
	local TowerDeny = require(GetScriptDirectory() .. "/lib/systems/tower_deny")
	T.eq(TowerDeny.Tick(bot), false)
	T.eq(attacked, nil)
end)

T.test("tower deny tick: our tier 2 at 4% is never denied, even while the enemy hits it (#600)", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich" })
	local tower = Stub.newUnit({
		name = "npc_dota_goodguys_tower2_mid",
		team = bot:GetTeam(),
		loc = bot:GetLocation() + Vector(300, 0, 0),
		maxHp = 2500,
		hp = 100,
		hero = false,
	})
	Stub.towers[bot:GetTeam()][4] = tower
	local attacked = nil
	bot.Action_AttackUnit = function(_, target)
		attacked = target
	end
	local TowerDeny = require(GetScriptDirectory() .. "/lib/systems/tower_deny")
	T.eq(TowerDeny.Tick(bot), false, "nobody hits it: a tier 2 keeps shooting")
	tower._hp = 80
	Stub.time = Stub.time + 0.6
	T.eq(TowerDeny.Tick(bot), false, "its HP fell: still not denied (tier 2)")
	T.eq(attacked, nil)
	for _, line in ipairs(Stub.printed) do
		T.ok(not string.find(line, "tower-deny tower=", 1, true), "no tower-deny line: " .. line)
	end
end)
