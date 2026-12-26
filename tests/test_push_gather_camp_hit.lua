-- bots/lib/systems/push_rules.lua / push.lua: a jungle camp that hits a pushing bot is not the lane's wave
-- (PushRules.GatherRecentHit, Push.GatherAct; #12, game 246: Bloodseeker t=1318-1329 and t=1387-1391, Io t=1823-1831).
-- The gather act read any creep hit of the last second as one attacker of the wave: `gather-act act=wait why=no-target
-- attackers=1 toDie=99.0 target=-`, a 700 step back, the spot hold and why=block-hold, then [SHy-STUCK] with enemies=0.
local T = ...

T.test("a recent creep hit counts as the wave's only with an enemy lane creep near", function()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	local R = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	T.ok(R.GatherRecentHit({ recentHit = true, laneCreeps = 1 }), "a lane creep near: the wave's hit")
	T.ok(not R.GatherRecentHit({ recentHit = true, laneCreeps = 0 }), "no lane creep near: a camp's hit")
	T.ok(not R.GatherRecentHit({ recentHit = true }), "lane creeps not read")
	T.ok(not R.GatherRecentHit({ recentHit = false, laneCreeps = 4 }), "a wave near, no hit")
end)

-- A pushing Bloodseeker by the bottom lane's camp, away from every building of ours, hit by a creep in the last second.
-- opts.neutral: a camp's creep 200 away hits it. opts.laneCreepAt: an enemy lane creep that far, hitting something else.
local function hitGame(opts)
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	T.stub.time = 1318
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	bot._loc = Vector(4649, -3699, 0)
	bot._hp = bot._maxHp * (opts.hp or 1)
	local game = { bot = bot, Push = Push, laneCreeps = {}, nearCreeps = {} }
	if opts.neutral then
		local neutral = T.stub.newUnit({
			name = "npc_dota_neutral_ogre_mauler",
			team = TEAM_NEUTRAL,
			loc = Vector(4849, -3699, 0),
			hero = false,
		})
		neutral.GetAttackTarget = function()
			return bot
		end
		game.nearCreeps[1] = neutral
	end
	if opts.laneCreepAt ~= nil then
		local creep = T.stub.newUnit({
			name = "npc_dota_creep_badguys_melee",
			team = TEAM_DIRE,
			loc = Vector(4649, -3699 - opts.laneCreepAt, 0),
			hero = false,
		})
		game.laneCreeps[1], game.nearCreeps[#game.nearCreeps + 1] = creep, creep
	end
	local function near(list, radius, enemy)
		local found = {}
		for _, unit in ipairs(enemy and list or {}) do
			if GetUnitToUnitDistance(bot, unit) <= radius then
				found[#found + 1] = unit
			end
		end
		return found
	end
	bot.GetNearbyLaneCreeps = function(_, radius, enemy)
		return near(game.laneCreeps, radius, enemy)
	end
	bot.GetNearbyCreeps = function(_, radius, enemy)
		return near(game.nearCreeps, radius, enemy)
	end
	bot.WasRecentlyDamagedByCreep = function()
		return true
	end
	bot.Action_AttackUnit = function(_, unit)
		game.attacked = unit
	end
	bot.Action_MoveToLocation = function(_, location)
		game.moved = location
	end
	-- One gather act at the lane front, seconds after the last one; the order it gave is in attacked / moved.
	function game.act(seconds)
		T.stub.time = T.stub.time + (seconds or 0)
		game.attacked, game.moved = nil, nil
		local ok, acted = pcall(Push.GatherAct, bot, "front", nil, nil)
		T.ok(ok, tostring(acted))
		return acted
	end
	-- The printed lines that hold text.
	function game.lines(text)
		local found = {}
		for _, printed in ipairs(T.stub.printed) do
			if string.find(printed, text, 1, true) then
				found[#found + 1] = printed
			end
		end
		return found
	end
	return game
end

T.test(
	"Push.GatherAct: a jungle camp on the bot and no lane creep near -> no order, no hold (game 246 t=1318)",
	function()
		local g = hitGame({ neutral = true })
		T.eq(g.act(), false, "the push's own step runs")
		T.ok(g.attacked == nil and g.moved == nil, "no order")
		T.ok(not g.Push.GatherWaitHolding(g.bot), "no wait and no spot hold")
		T.ok(not g.Push.GatherSpotBlocked(g.bot), "no step-out block")
		T.eq(#g.lines("gather-act act="), 0, "no gather-act line")
		local skip = g.lines("gather-act-skip why=no-lane-creep")
		T.eq(#skip, 1, "the skip line")
		local line = skip[1] or ""
		T.ok(string.find(line, "bloodseeker", 1, true) ~= nil, "names the bot: " .. line)
		T.ok(
			string.find(line, "where=front by=neutral_ogre_mauler byDist=200 onMe=1 ", 1, true) ~= nil,
			"names the camp's creep: " .. line
		)
		-- #87 item 125 reads dist= on the gather-act-skip lines as the window target's distance (over 1500).
		T.ok(string.find(line, " dist=", 1, true) == nil, "no dist= field: " .. line)
		T.eq(g.act(1), false, "a second later: still the push's step")
		T.eq(#g.lines("gather-act-skip why=no-lane-creep"), 1, "one line in 5s")
		T.eq(g.act(5), false, "6s later: still the push's step")
		T.eq(#g.lines("gather-act-skip why=no-lane-creep"), 2, "the next line after 5s")
	end
)

T.test("Push.GatherAct: a lane creep past 1200 is not the wave near the bot (stub)", function()
	local g = hitGame({ neutral = true, laneCreepAt = 1300 })
	T.eq(g.act(), false, "no gather act")
	T.ok(g.attacked == nil and g.moved == nil, "no order")
	T.eq(#g.lines("gather-act-skip why=no-lane-creep"), 1, "the skip line")
end)

T.test("Push.GatherAct: hit by a wave creep that turned to something else -> the old answers (stub)", function()
	-- Within 1200 but out of the bot's hits: the no-target step-out of a bot at half HP.
	local g = hitGame({ laneCreepAt = 900, hp = 0.5 })
	T.eq(g.act(), true, "a gather act")
	T.ok(g.moved ~= nil and g.attacked == nil, "a step back")
	T.eq(#g.lines("gather-act act=wait why=no-target where=front attackers=1"), 1, "the no-target wait")
	T.eq(#g.lines("gather-act-skip"), 0, "no skip line")
	-- In the bot's hits: that creep is hit.
	g = hitGame({ laneCreepAt = 250 })
	T.eq(g.act(), true, "a gather act")
	T.ok(g.attacked ~= nil and g.attacked == g.laneCreeps[1], "hits the wave's creep")
	T.eq(#g.lines("gather-act act=creeps why=hit where=front attackers=1"), 1, "the creep hit")
end)

T.test("Push.GatherAct: one creep on a healthy pusher -> no step back (#87 item 95, game 252 t=1939; stub)", function()
	local g = hitGame({ laneCreepAt = 900, hp = 0.98 })
	T.eq(g.act(), false, "the push's own step runs")
	T.ok(g.attacked == nil and g.moved == nil, "no order")
	T.ok(not g.Push.GatherWaitHolding(g.bot), "no wait and no spot hold")
	T.eq(#g.lines("gather-act act="), 0, "no gather-act line")
	T.eq(#g.lines("gather-act-skip why=shrug where=front attackers=1"), 1, "the skip line")
	-- A tower that hits the bot: the old step back.
	g = hitGame({ laneCreepAt = 900, hp = 0.98 })
	g.bot.WasRecentlyDamagedByTower = function()
		return true
	end
	T.eq(g.act(), true, "hit by a tower: a gather act")
	T.ok(g.moved ~= nil, "it steps back")
end)

T.test("Push.GatherAct: a healed bot leaves its spot when an ally fights the wave (#87 item 95; stub)", function()
	local g = hitGame({ laneCreepAt = 900, hp = 0.5 })
	T.eq(g.act(), true, "at half HP: the step-out starts")
	local ally = nil
	for _, hero in ipairs(T.stub.teams[g.bot:GetTeam()]) do
		if hero ~= g.bot then
			ally = ally or hero
			hero._loc = Vector(0, 0, 0)
		end
	end
	ally._loc = Vector(4649, -4000, 0)
	g.bot.GetNearbyHeroes = function(_, _, enemy)
		return enemy and {} or { g.bot, ally }
	end
	g.bot.WasRecentlyDamagedByCreep = function()
		return false
	end
	for second = 1, 5 do
		T.eq(g.act(1), true, second .. "s: at the spot, the wave is near")
	end
	g.bot._hp = g.bot._maxHp
	T.eq(g.act(1), false, "6s, healed, the ally at the wave: back in")
	T.eq(#g.lines("gather-spot-end why=ally-fights"), 1, "the end line")
	T.ok(not g.Push.GatherSpotBlocked(g.bot), "no block, so no why=block-hold")
end)

T.test("Push.GatherAct: a camp's hits do not keep a step-out from a wave that left (game 246 Io, held=7.2)", function()
	local g = hitGame({ neutral = true, laneCreepAt = 900, hp = 0.5 })
	T.eq(g.act(), true, "the wave near: the step-out starts")
	-- The wave is gone, the camp still hits the bot: the hold runs out as after any wave (GATHER_SPOT_MIN).
	g.laneCreeps, g.nearCreeps[2] = {}, nil
	T.eq(g.act(1), true, "1s: the 2s hold")
	T.eq(g.act(1), true, "2s: the spot")
	T.eq(g.act(1), false, "3s: the spot ends")
	local ended = g.lines("gather-spot-end why=wave-left")
	T.eq(#ended, 1, "wave-left")
	T.ok(string.find(ended[1] or "", "attackers=0", 1, true) ~= nil, "no attacker counted: " .. tostring(ended[1]))
	T.eq(g.act(1), false, "4s: no why=block-hold while the camp hits it")
	T.ok(g.attacked == nil and g.moved == nil, "no order")
end)
