-- #378 game 136: Keeper's own Illuminate is not started while he falls with an enemy hero near (t=1398), no tower
-- deflect order ends a channel (t=1403, his retreat TP), and no hero file defines one X.<name> twice (the second
-- X.EnemyHeroNear replaced the first).
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	return require(GetScriptDirectory() .. "/lib/systems/illuminate_rules")
end

T.test("illuminate cast guard: HP at the channel's end", function()
	local R = rules()
	T.eq(R.HpAtChannelEnd(0.8, nil, 3), 0.8, "not losing HP: as now")
	T.eq(R.HpAtChannelEnd(0.0, 0, 3), 0, "dead already")
	-- 0.6 HP lost at 0.1 a second (ttd 6s): 0.3 after 3s.
	T.near(R.HpAtChannelEnd(0.6, 6, 3), 0.3, 1e-6, "0.1 a second over 3s")
	T.ok(R.HpAtChannelEnd(0.6, 2, 3) < 0, "dies before the end")
end)

T.test("illuminate cast guard: falling with an enemy hero near (game 136 t=1398)", function()
	local R = rules()
	-- t=1398: 0.59 HP under a tower (0.73 at t=1395, 0.66 at t=1397), Visage 739 away, no hero hit yet.
	local s = { castWhy = "bound", heroHit = false, enemyNear = true, hp = 0.59, ttd = 8.4, drops = 1, remaining = 3 }
	local why, dangerWhy = R.CastSkipWhy(s)
	T.eq(why, "danger", "0.59 HP losing 0.07 a second: under 0.5 before the channel ends")
	T.eq(dangerWhy, "falling", "the danger why")
	-- The same loss with no enemy hero near: a tower alone does not end the channel (the release needs a hero hit).
	s.enemyNear = false
	T.eq(R.CastSkipWhy(s), nil, "no enemy hero near: cast")
	-- An enemy hero near but he holds his HP: cast.
	s.enemyNear, s.ttd = true, nil
	T.eq(R.CastSkipWhy(s), nil, "not losing HP: cast")
	-- Healthy and losing a little: still over half at the end.
	s.hp, s.ttd = 0.95, 20
	T.eq(R.CastSkipWhy(s), nil, "0.95 HP, 20s to die: 0.81 at the end")
	-- The game 130 rules still come first.
	s.heroHit, s.hp, s.ttd, s.drops = true, 0.45, 9, 2
	why, dangerWhy = R.CastSkipWhy(s)
	T.eq(dangerWhy, "hp", "hit under half HP: the release's own hp rule")
	-- The release rules (DangerWhy) are unchanged: a channel under a tower with no hero hit is kept.
	T.eq(R.DangerWhy({ heroHit = false, enemyNear = true, hp = 0.59, ttd = 8.4, drops = 1, remaining = 2 }), nil)
end)

T.test("illuminate cast guard: no hero file defines one X.<name> twice", function()
	-- The later definition silently replaces the earlier one (game 136: Keeper's X.EnemyHeroNear).
	local found = {}
	for _, path in ipairs(T.files("^bots/heroes/hero_.*%.lua$")) do
		local seen = {}
		for name in string.gmatch("\n" .. T.read(path), "\nfunction X%.([%w_]+)%s*%(") do
			if seen[name] then
				found[#found + 1] = path .. ": X." .. name
			end
			seen[name] = true
		end
	end
	T.eq(table.concat(found, ", "), "", "duplicate X functions")
end)

T.test("illuminate cast guard: no tower deflect order while channelling (game 136 t=1403)", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_keeper_of_the_light", time = 1403 })
	local tower = Stub.newUnit({ name = "npc_dota_goodguys_tower3_top", team = Stub.CONSTANTS.TEAM_RADIANT })
	tower.IsBuilding = function()
		return true
	end
	tower.GetAttackTarget = function()
		return bot
	end
	bot.GetNearbyTowers = function()
		return { tower }
	end
	local ordered = false
	bot.Action_AttackUnit = function()
		ordered = true
	end
	bot.IsChanneling = function()
		return true
	end
	local ok, Usage = Stub.load("ability_item_usage_generic")
	T.ok(ok, "ability_item_usage_generic loads: " .. tostring(Usage))
	Stub.printed = {}
	T.eq(Usage.DeflectTowerAggro(), false, "no deflect")
	T.eq(ordered, false, "no attack order")
	local logged = false
	for _, line in ipairs(Stub.printed) do
		logged = logged or string.find(line, "tower-deflect-skip why=channel", 1, true) ~= nil
	end
	T.ok(logged, "tower-deflect-skip why=channel")
end)
