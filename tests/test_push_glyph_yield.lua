-- bots/lib/systems/push_rules.lua and push.lua: the push's Glyph wait yields to the item think's walk-out while its move
-- is fresh (PushRules.GlyphWaitYield, PushRules.GlyphYieldNewEpisode, Push.GlyphWaitYieldThink; #12, headless 345
-- t=2512-2516).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

-- Headless 345 t=2512-2516: Puck's item-think walk-out (kept in push) and the push's glyph wait both gave moves under
-- goodguys_tower3_top; the wait's move replaced the walk-out's and she fell back toward the tower (refall=288).
T.test("glyph wait yields to the walk-out while its move is fresh (headless 345)", function()
	local R = rules()
	T.eq(R.GlyphWaitYield(2512.0, 2512.0), "walk-out", "the walk-out moved on this tick (item think first)")
	T.eq(R.GlyphWaitYield(2512.0, 2512.0 + 1 / 30), "walk-out", "a tick later (the other think order)")
	T.eq(R.GlyphWaitYield(2512.0, 2512.0 + R.GLYPH_WALKOUT_FRESH - 0.001), "walk-out", "inside the window")
	T.eq(
		R.GlyphWaitYield(2512.0, 2512.5),
		nil,
		"a hold that stopped moving (out of reach, cast, retreat): the wait acts"
	)
	T.eq(R.GlyphWaitYield(nil, 2512.0), nil, "no walk-out hold")
	T.eq(R.GlyphWaitYield(2513.0, 2512.0), nil, "a stamp from the future (a new game's clock) does not yield")
	T.eq(R.GlyphYieldNewEpisode(nil, 2512), true, "the first yield logs")
	T.eq(R.GlyphYieldNewEpisode(2512, 2512.5), false, "the same episode: no second line")
	T.eq(R.GlyphYieldNewEpisode(2512, 2513.5), true, "a yield 1.5 s later is a new episode")
end)

-- Headless 345 t=2512-2516: the item think's walk-out (bot._glyphLeaveHold, kept in push) and this wait both steered
-- Puck under a Glyphed T3; the wait's move replaced the walk-out's. While the walk-out's move is fresh the wait gives
-- no order and says glyph-wait-yield; once the walk-out stops moving, the wait acts again.
T.test("push: the glyph wait yields to a running walk-out (glyph-wait-yield, headless 345)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 2512
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	bot._level = 25
	local enemyTeam = GetOpposingTeam()
	local ourTeam = T.stub.teams[GetTeam()]
	for i = 1, #ourTeam do
		if ourTeam[i] ~= bot then
			ourTeam[i]._loc = Vector(-6000, -6000, 0)
		end
	end
	for _, enemy in ipairs(T.stub.teams[enemyTeam]) do
		enemy._loc = Vector(-6000, 6000, 0)
	end
	bot._loc = Vector(6000, -2700, 0)
	local towerName = enemyTeam == TEAM_DIRE and "npc_dota_badguys_tower3_bot" or "npc_dota_goodguys_tower3_bot"
	local tower = T.stub.newUnit({ name = towerName, team = enemyTeam, loc = Vector(6100, -2200, 0), hero = false })
	tower.HasModifier = function(_, name)
		return name == "modifier_fountain_glyph"
	end
	tower.CanBeSeen = function()
		return true
	end
	tower.IsTower = function()
		return true
	end
	tower.GetAttackRange = function()
		return 700
	end
	tower.IsBuilding = function()
		return true
	end
	bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and { tower } or {}
	end
	local orders = 0
	bot.Action_MoveToLocation = function()
		orders = orders + 1
	end
	bot.Action_MoveDirectly = function()
		orders = orders + 1
	end
	bot.Action_AttackUnit = function()
		orders = orders + 1
	end
	local function printed(pattern)
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), pattern, 1, true) then
				return true
			end
		end
		return false
	end
	-- The walk-out moved the bot on this tick (the item think runs before the mode's Think).
	bot._glyphLeaveHold = { tower = tower, towerName = "tower3", moveAt = T.stub.time }
	local ok, err = pcall(function()
		Push.PushThink(bot, 3)
	end)
	T.ok(ok, tostring(err))
	T.eq(orders, 0, "no push order while the walk-out's move is fresh")
	T.ok(printed("glyph-wait-yield why=walk-out"), "the yield line")
	T.ok(bot._glyphWait ~= nil and bot._glyphWait.yields == 1, "the wait counts one yield episode")
	-- The hold stopped moving the bot (out of the reach, a cast, a released retreat): the wait walks it out itself.
	T.stub.time = 2513
	ok, err = pcall(function()
		Push.PushThink(bot, 3)
	end)
	T.ok(ok, tostring(err))
	T.ok(orders >= 1, "the wait gives its move again")
end)
