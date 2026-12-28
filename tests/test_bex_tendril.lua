-- Bex's Scepter Tendril from Beyond (#406, live game 2026-12-13, 49:00): "bex did not cast tendril onto group of enemies.
-- best to put aside so the tentacle would whip onto one direction and area, hitting many enemies". Game data (client
-- 7029 npc_dota_hero_bex.txt): bex_tendril cast range 900, attack_range 800; bex_tendril_strike strike_cast_range 800,
-- strike_radius 150, a slam in a line at the target in range with the highest Madness.
local T = ...
local Stub = T.stub

local BEX = "npc_dota_hero_bex"

local function rules()
	return require(GetScriptDirectory() .. "/lib/systems/bex_rules")
end

-- 1. The placement rule -------------------------------------------------------------------------------------------------

T.test("bex tendril rules: a slam line counts the heroes within 150 of its 800", function()
	local R = rules()
	local points = { { x = 300, y = 0 }, { x = 700, y = 100 }, { x = 900, y = 0 }, { x = 400, y = 200 } }
	-- From (0, 0) toward (300, 0): (300, 0) and (700, 100) are on it; (900, 0) is past 800, (400, 200) 200 aside.
	T.eq(R.TendrilLineHits(0, 0, 300, 0, points), 2, "two on the line")
	T.eq(R.TendrilLineHits(0, 0, 300, 0, { { x = -100, y = 0 } }), 0, "nobody behind the tentacle")
	T.eq(R.TendrilLineHits(0, 0, 300, 0, points, 250), 3, "a wider strike radius catches the one aside")
end)

T.test("bex tendril rules: the line is the one at the hero with the most Madness", function()
	local R = rules()
	-- Two heroes on one axis east of the spot, a third north: the line at the north one holds one hero.
	local points = { { x = 400, y = 0, mad = 10 }, { x = 700, y = 0, mad = 10 }, { x = 0, y = 500, mad = 40 } }
	local score = R.TendrilScore(0, 0, points, 800)
	T.eq(score.reach, 3, "all three in reach")
	T.eq(score.line, 1, "the maddest is alone on his line")
	T.eq(score.target, 3, "and is the target")
	T.near(score.lineAvg, (2 + 2 + 1) / 3, 1e-9, "the mean over the three lines")
	points[3].mad = 0
	score = R.TendrilScore(0, 0, points, 800)
	T.eq(score.line, 2, "the east pair is maddest: two on the line")
	points[1].mad, points[2].mad, points[3].mad = 0, 0, 0
	T.eq(R.TendrilScore(0, 0, points, 800).line, 1, "a tie takes the worst line (the game's pick is unknown)")
end)

T.test("bex tendril rules: the tentacle goes to one side of a line of heroes, on its axis", function()
	local R = rules()
	-- Bex at (0, 0); three heroes in a north-south line 700 east of her. The old spot (on the line from Bex, short of
	-- the group) slams across the line: one hero per slam. A spot on the axis past an end (the densest point is (700,
	-- -125), so (700, 375) on the 500 ring, 794 from her) puts all three
	-- on one slam.
	local points = { { x = 700, y = -250 }, { x = 700, y = 0 }, { x = 700, y = 250 } }
	local fx, fy = R.TendrilSpot(0, 0, points, 900, 800, 400)
	T.eq(R.TendrilScore(fx, fy, points, 800).line, 1, "the old spot: one hero per slam")
	local best = R.TendrilLineSpot(0, 0, points, { castRange = 900, attackRange = 800 })
	T.ok(best ~= nil, "a spot")
	T.eq(best.line, 3, "all three on one slam")
	T.eq(best.reach, 3, "all three in reach")
	T.ok(best.x * best.x + best.y * best.y <= 900 * 900 + 1e-6, "inside the cast range")
	T.ok(math.abs(best.x - 700) < 50 and math.abs(best.y) > 300, "on the group's axis, past one end of it")
end)

T.test("bex tendril rules: of two equal sides, the one nearer Bex; nothing without heroes", function()
	local R = rules()
	-- An east-west pair straight east of Bex: the west end of the axis faces her.
	local points = { { x = 1100, y = 0 }, { x = 1400, y = 0 } }
	local best = R.TendrilLineSpot(0, 0, points, { castRange = 900, attackRange = 800 })
	T.eq(best.line, 2, "both on one slam")
	T.ok(best.x < 1100, "on her side of the pair")
	T.eq(R.TendrilLineSpot(0, 0, {}, { castRange = 900, attackRange = 800 }), nil, "no heroes")
	-- A lone hero far away: the old spot at the cast range is the only candidate in range.
	best = R.TendrilLineSpot(0, 0, { { x = 3000, y = 0 } }, { castRange = 900, attackRange = 800 })
	T.near(best.x, 900, 1e-6, "at most the cast range")
	T.eq(best.reach, 0, "he is out of reach")
end)

-- 2. bots/heroes/hero_bex.lua ---------------------------------------------------------------------------------------

local CAST_RANGE = { bex_cosmic_horrors = 900, bex_eldritch_grasp = 700, bex_shriek = 1100, bex_tendril = 900 }
local VALUES =
	{ impact_radius = 275, tentacle_range = 425, radial_blast_radius = 550, radius = 350, attack_range = 800 }

local function loadBex()
	Stub.reset({ hero = BEX, slot = 4 })
	local ok, X = Stub.load("bots/heroes/hero_bex")
	if not ok then
		error(tostring(X), 0)
	end
	return X
end

local function ready(names)
	local bot = GetBot()
	for _, name in ipairs(names) do
		local ability = bot:GetAbilityByName(name)
		ability.IsFullyCastable = function()
			return true
		end
		ability.IsTrained = function()
			return true
		end
		ability.GetCastRange = function()
			return CAST_RANGE[name] or 0
		end
		ability.GetCastPoint = function()
			return 0.3
		end
		ability.GetSpecialValueInt = function(_, key)
			return VALUES[key] or 0
		end
	end
	local orders = {}
	local function record(_, ability)
		orders[#orders + 1] = ability:GetName()
	end
	bot.Action_UseAbility = record
	bot.Action_UseAbilityOnLocation = record
	bot.Action_UseAbilityOnEntity = record
	bot.ActionQueue_UseAbilityOnLocation = record
	bot.ActionQueue_UseAbilityOnEntity = record
	for _, enemy in ipairs(Stub.teams[GetOpposingTeam()]) do
		enemy._loc = bot._loc + Vector(9000, 0, 0)
	end
	return bot, orders
end

local function printed(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

T.test("bex: two heroes in the Tendril's reach, in the push mode: the Tendril before The Howling Mass", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_tendril", "bex_howling_mass" })
	bot.GetActiveMode = function()
		return BOT_MODE_PUSH_TOWER_MID
	end
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(900, 0, 0)
	enemies[2]._loc = bot._loc + Vector(1200, 0, 0)
	Stub.time = 10
	X.SkillsComplement()
	T.eq(orders[1], "bex_tendril", "the Tendril goes out first")
	T.eq(#orders, 1, "one order")
	T.ok(printed("tendril why=group heroes=2 dist=%d+ line=2 lineAvg=[%d.]+ target=%S+ before=mass"), "the line")
	-- The probe 1s later: a cooldown means the game took it.
	bot:GetAbilityByName("bex_tendril").GetCooldownTimeRemaining = function()
		return 59
	end
	Stub.time = 11.1
	X.SkillsComplement()
	T.ok(printed("tendril%-result taken=yes mass=no why=group"), "the probe line")
end)

T.test("bex: one hero only and no fight: no Tendril", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_tendril" })
	bot.GetActiveMode = function()
		return BOT_MODE_PUSH_TOWER_MID
	end
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(1000, 0, 0)
	Stub.time = 10
	X.SkillsComplement()
	T.eq(#orders, 0, "no order")
end)

T.test("bex: inside The Howling Mass the Tendril goes out at two heroes, with the tendril-mass line", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_tendril" })
	bot.HasModifier = function(_, name)
		return name == "modifier_bex_howling_mass"
	end
	bot.Action_MoveToLocation = function() end
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(700, -150, 0)
	enemies[2]._loc = bot._loc + Vector(700, 150, 0)
	Stub.time = 10
	X.SkillsComplement()
	T.eq(orders[1], "bex_tendril", "the Tendril goes out in the Mass")
	T.ok(printed("tendril%-mass why=%a+ heroes=2"), "the tendril-mass line")
	-- No cooldown 1.3s later: refused, logged by the Mass refusal check and the probe.
	Stub.time = 11.4
	X.SkillsComplement()
	T.ok(printed("mass%-cast%-refused spell=tendril"), "the refusal line")
	T.ok(printed("tendril%-result taken=no mass=yes"), "the probe line")
end)

T.test("bex: inside The Howling Mass no Tendril while her Shriek runs", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_tendril" })
	bot.HasModifier = function(_, name)
		return name == "modifier_bex_howling_mass"
	end
	bot.Action_MoveToLocation = function() end
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(700, -150, 0)
	enemies[2]._loc = bot._loc + Vector(700, 150, 0)
	Stub.time = 10
	bot._bexShriek = { running = true, mass = true, at = 9.5 }
	X.MassTick()
	T.eq(#orders, 0, "no order while the Mass Shriek runs")
end)

-- 3. Black King Bar in The Howling Mass (live game on 38657b6, 59:20: "bex did not cast bkb when silenced") ----------

local function withBkb(bot)
	local bkb = Stub.newAbility("item_black_king_bar", bot)
	bkb.IsFullyCastable = function()
		return true
	end
	bot.FindItemSlot = function(_, name)
		return name == "item_black_king_bar" and 0 or -1
	end
	bot.GetItemInSlot = function(_, slot)
		return slot == 0 and bkb or nil
	end
	return bkb
end

T.test("bex: silenced in The Howling Mass with two heroes on her, she casts Black King Bar", function()
	local X = loadBex()
	local bot, orders = ready({})
	bot.HasModifier = function(_, name)
		return name == "modifier_bex_howling_mass"
	end
	bot.Action_MoveToLocation = function() end
	withBkb(bot)
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(300, 0, 0)
	enemies[2]._loc = bot._loc + Vector(0, 300, 0)
	bot.IsSilenced = function()
		return true
	end
	Stub.time = 10
	X.SkillsComplement()
	T.eq(orders[1], "item_black_king_bar", "the BKB goes out")
	T.ok(printed("%[SHy%-ITEM%] t=10 bex bkb why=silenced mode=%-?%d+ enemies=2 close=2"), "the bkb line")
	bot.IsMagicImmune = function()
		return true
	end
	Stub.time = 10.6
	X.SkillsComplement()
	T.ok(printed("bkb%-result immune=yes why=silenced"), "the result line")
	T.eq(#orders, 1, "one order")
end)

T.test("bex: silenced in the Mass with one hero near, no Black King Bar", function()
	local X = loadBex()
	local bot, orders = ready({})
	bot.HasModifier = function(_, name)
		return name == "modifier_bex_howling_mass"
	end
	bot.Action_MoveToLocation = function() end
	withBkb(bot)
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(300, 0, 0)
	bot.IsSilenced = function()
		return true
	end
	Stub.time = 10
	X.SkillsComplement()
	T.eq(#orders, 0, "no order")
end)

-- 4. The Mass Shriek is channelled (maintainer, after the live game on 38657b6: "rolling shriek is still a channeling
-- skill, although not stopped by rolling drive"; bex_shriek AbilityChannelTime 4.0, ACT_DOTA_CHANNEL_ABILITY_3) ---------

T.test("bex rules: no spell order during the Mass Shriek unless she is in danger", function()
	local R = rules()
	T.eq(R.ShriekCastHold({ shrieking = false, hp = 1 }), false, "no Shriek: free")
	local hold, why = R.ShriekCastHold({ shrieking = true, hp = 0.8, hurtByHero = true })
	T.eq(hold, true, "healthy and hit: held")
	T.eq(why, "shriek", "why=shriek")
	hold, why = R.ShriekCastHold({ shrieking = true, hp = 0.2, hurtByHero = true })
	T.eq(hold, false, "low and hit: a spell may save her")
	T.eq(why, "low-hp", "why=low-hp")
	hold, why = R.ShriekCastHold({ shrieking = true, hp = 0.5, hpLossPerSec = 0.5 })
	T.eq(hold, false, "dying within a second: free")
	T.eq(why, "dying", "why=dying")
	hold, why = R.ShriekCastHold({ shrieking = true, stopping = true, hp = 0.2, hurtByHero = true })
	T.eq(hold, true, "Shriek Stop on its way: no second order on top")
	T.eq(why, "stopping", "why=stopping")
end)

-- Bex in the Mass with Cosmic Horrors and Eldritch Grasp ready, two enemy heroes 300 from her, her Shriek running.
local function massShriekScene()
	local X = loadBex()
	local bot, orders = ready({ "bex_cosmic_horrors", "bex_eldritch_grasp" })
	bot.HasModifier = function(_, name)
		return name == "modifier_bex_howling_mass"
	end
	bot.Action_MoveToLocation = function() end
	local enemies = Stub.teams[GetOpposingTeam()]
	enemies[1]._loc = bot._loc + Vector(300, 0, 0)
	enemies[2]._loc = bot._loc + Vector(0, 300, 0)
	bot._bexShriek =
		{ start = 9.7, lastHit = 9.7, why = "mass", mass = true, seen = {}, coneHp = {}, running = true, seenOn = true }
	return X, bot, orders
end

T.test("bex: in The Howling Mass no Horrors or Grasp while her Shriek runs, with the mass-cast-hold line", function()
	local X, _, orders = massShriekScene()
	Stub.time = 10
	X.MassTick()
	T.eq(#orders, 0, "no spell order over the channel")
	T.ok(printed("mass%-cast%-hold spell=horrors,grasp why=shriek left=%d%.%d"), "the hold line")
end)

T.test("bex: in The Howling Mass, low and hit while she shrieks, the spells go out and cutBy names them", function()
	local X, bot, orders = massShriekScene()
	bot._hp = 200
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	Stub.time = 10
	X.MassTick()
	T.ok(printed("mass%-cast%-free why=low%-hp"), "the free line")
	T.eq(orders[1], "bex_cosmic_horrors", "the root on them")
	T.eq(bot._bexShriek.lastOrder, "horrors", "noted for shriek-end cutBy=")
end)

T.test("bex: shriek-end names the last order (cutBy=), the disable and whether the Mass is still up", function()
	local X, bot = massShriekScene()
	bot:GetAbilityByName("bex_shriek_stop").IsHidden = function()
		return true
	end
	bot._bexShriek.start, bot._bexShriek.lastOrder = 8, "grasp"
	Stub.time = 9.6
	X.TrackShriek()
	T.ok(
		printed("shriek%-end secs=1%.6 heroesMax=0 how=ended why=mass .* cutBy=grasp disabled=false massOn=true"),
		"the end line"
	)
	T.eq(bot._bexShriek, nil, "state cleared")
end)

T.test("bex: outside the Mass no spell order while her lane Shriek runs", function()
	local X = loadBex()
	local bot, orders = ready({ "bex_cosmic_horrors", "bex_eldritch_grasp" })
	-- An enemy hero in the cone (facing 0 is +x): the empty-cone stop does not end it.
	Stub.teams[GetOpposingTeam()][1]._loc = bot._loc + Vector(500, 0, 0)
	bot._bexShriek = { start = 9.5, lastHit = 9.5, why = "farm", seen = {}, coneHp = {}, onCreeps = true }
	Stub.time = 10
	X.SkillsComplement()
	T.ok(bot._bexShriek ~= nil and bot._bexShriek.running, "the Shriek runs (Shriek Stop shows)")
	T.eq(#orders, 0, "no Horrors or Grasp over it")
end)
