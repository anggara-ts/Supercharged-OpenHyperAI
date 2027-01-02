-- bots/lib/systems/push.lua: GetPushDesire and PushThink run on the stub API without a script error (#12: the
-- high-ground gather, the cap sources and the open-Ancient count run on every push think).
local T = ...

T.test("push: GetPushDesire and PushThink run for every lane", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1800
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	bot._level = 20
	for lane = 1, 3 do
		local desire = Push.GetPushDesire(bot, lane)
		T.ok(type(desire) == "number", "desire is a number for lane " .. lane)
		Push.PushThink(bot, lane)
	end
end)

T.test("push: a dead-enemies window near their fountain gathers below the high ground", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1800
	local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	bot._level = 20
	-- Our lane front stands at their high ground (3500 from the Dire fountain); -delta walks back toward our base.
	local frontFn = _G.GetLaneFrontLocation
	_G.GetLaneFrontLocation = function(_, _, delta)
		local back = -(delta or 0)
		local sign = GetTeam() == TEAM_RADIANT and 1 or -1
		return Vector(sign * (4500 - back * 0.7), sign * (4000 - back * 0.7), 0)
	end
	local enemyTeam = T.stub.teams[GetOpposingTeam()]
	KillWindow.Tick()
	for i = 1, 3 do
		enemyTeam[i]._level = 20
		enemyTeam[i]._alive = false
	end
	-- The two alive ones far from the lane front.
	enemyTeam[4]._loc = Vector(-6000, 6000, 0)
	enemyTeam[5]._loc = Vector(-6000, 6000, 0)
	-- Our other four far away: this bot is alone near their high ground.
	local ourTeam = T.stub.teams[GetTeam()]
	for i = 1, #ourTeam do
		if ourTeam[i] ~= bot then
			ourTeam[i]._loc = Vector(-6000, -6000, 0)
		end
	end
	bot._loc = Vector(3000, 2500, 0)
	T.stub.time = 1801
	KillWindow.Tick()
	T.stub.time = 1802
	local ok, err = pcall(function()
		for lane = 1, 3 do
			Push.GetPushDesire(bot, lane)
		end
		Push.PushThink(bot, 1)
	end)
	_G.GetLaneFrontLocation = frontFn
	T.ok(ok, tostring(err))
	local seen = false
	for _, line in ipairs(T.stub.printed) do
		if string.find(tostring(line), "hg-gather lane=1 need=2", 1, true) then
			seen = true
		end
	end
	T.ok(seen, "a lone bot in a dead-enemies window gathers (need=2)")
	T.ok(bot._hgGatherActive ~= nil and bot._hgGatherActive.spot ~= nil, "gather spot kept for PushThink")
	T.ok(bot._hgGather ~= nil and bot._hgGather[1] ~= nil and bot._hgGather[1].since ~= nil, "lane 1 state kept")
	-- The Roshan-first state and the creep pressure read on the same stub.
	local count = Push.CreepPressureLanes()
	T.ok(type(count) == "number", "pressure lanes")
	local on, why = Push.RoshanFirstState(bot)
	T.eq(on, false, "3 enemies dead: no Roshan first")
	T.ok(type(why) == "string", "why")
end)

-- Game 251 53:24: Life Stealer and Silencer of Dire's strength push went up to Radiant's mid T4 against 4-5.
T.test("push: a strength push's bots gather below the high ground (game 251)", function()
	T.stub.reset({ hero = "npc_dota_hero_life_stealer" })
	T.stub.time = 1802
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	bot._level = 20
	local frontFn = _G.GetLaneFrontLocation
	_G.GetLaneFrontLocation = function(_, _, delta)
		local back = -(delta or 0)
		local sign = GetTeam() == TEAM_RADIANT and 1 or -1
		return Vector(sign * (4500 - back * 0.7), sign * (4000 - back * 0.7), 0)
	end
	-- All ten alive, nobody else near the lane front.
	for _, unit in ipairs(T.stub.teams[GetOpposingTeam()]) do
		unit._loc = Vector(-6000, 6000, 0)
	end
	local ourTeam = T.stub.teams[GetTeam()]
	local ally = nil
	for i = 1, #ourTeam do
		if ourTeam[i] ~= bot then
			ourTeam[i]._level = 20
			ourTeam[i]._loc = Vector(-6000, -6000, 0)
			ally = ally or ourTeam[i]
		end
	end
	bot._loc = Vector(3000, 2500, 0)
	local function gathers()
		local found = 0
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), "hg-gather lane=1 need=3", 1, true) then
				T.ok(string.find(line, "why=strength", 1, true) ~= nil, line)
				found = found + 1
			end
		end
		return found
	end
	-- We hold the Aegis (the strength push's note): against five living hg_many.lua holds the lane first without it
	-- (why=five-alive, Q24 of 2026-12-29), before the gather this test is about.
	require(GetScriptDirectory() .. "/lib/systems/hg_many").Note(GetTeam(), nil, nil, true, 1802)
	local ok, err = pcall(function()
		-- Not in the strength push: two together are capped, and the cap is stamped for the strength push's floor.
		ally._loc = Vector(2900, 2400, 0)
		Push.GetPushDesire(bot, 1)
		T.eq(gathers(), 0, "no gather without the strength push")
		T.ok(bot._hgCap ~= nil and bot._hgCap[1] == 1802, "the cap is stamped")
		-- Its bots gather: two together, and one alone.
		T.stub.time = 1803
		bot._strengthJoin = { lane = 1, at = 1803 }
		Push.GetPushDesire(bot, 1)
		T.eq(gathers(), 1, "two of three: gather")
		T.eq(bot._hgCap[1], 1802, "no new cap")
		ally._loc = Vector(-6000, -6000, 0)
		T.stub.time = 1811
		bot._strengthJoin.at = 1811
		Push.GetPushDesire(bot, 1)
		T.eq(gathers(), 2, "alone: gather too, not dropped as alone")
		T.ok(bot._hgGatherActive ~= nil and bot._hgGatherActive.lane == 1, "PushThink walks to the spot")
	end)
	_G.GetLaneFrontLocation = frontFn
	T.ok(ok, tostring(err))
end)

T.test("push: a glyphed enemy tower keeps the bot at it (glyph-wait), the end prints glyph-end", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1300
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	bot._level = 20
	-- Game 074 t=1308: Dire's bottom T1 glyphed, this bot 500 from it, no creeps of ours, nobody else near.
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
	local towerName = enemyTeam == TEAM_DIRE and "npc_dota_badguys_tower1_bot" or "npc_dota_goodguys_tower1_bot"
	local tower = T.stub.newUnit({ name = towerName, team = enemyTeam, loc = Vector(6100, -2200, 0), hero = false })
	local glyphed = true
	tower.HasModifier = function(_, name)
		return glyphed and name == "modifier_fountain_glyph"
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
	local moved, attacked = nil, nil
	bot.Action_MoveToLocation = function(_, location)
		moved = location
	end
	bot.Action_AttackUnit = function(_, unit)
		attacked = unit
	end
	local ok, err = pcall(function()
		Push.PushThink(bot, 3)
	end)
	T.ok(ok, tostring(err))
	T.ok(attacked == nil, "the glyphed tower is not attacked")
	T.ok(moved ~= nil, "the bot got a move order")
	T.ok(bot._glyphWait ~= nil and bot._glyphWait.mode == "edge", "no creeps of ours: waits at the edge")
	local function printed(pattern)
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), pattern, 1, true) then
				return true
			end
		end
		return false
	end
	T.ok(printed("glyph-wait lane=3"), "glyph-wait line")
	T.ok(printed("why=no-creeps"), "why")
	-- Game 078 (maintainer: "standing still is bad"): at the edge with nothing to hit, the bot side-steps along it
	-- instead of a move to its own spot, and stays out of the tower's reach.
	bot._loc = moved
	moved = nil
	T.stub.time = 1303
	ok, err = pcall(function()
		Push.PushThink(bot, 3)
	end)
	T.ok(ok, tostring(err))
	T.ok(moved ~= nil, "a move order at the edge")
	local stepped = moved ~= nil and math.sqrt((moved.x - bot._loc.x) ^ 2 + (moved.y - bot._loc.y) ^ 2) or 0
	T.ok(stepped >= 100, "a side-step, not a stand-still: " .. stepped)
	local fromTower = moved ~= nil and math.sqrt((moved.x - 6100) ^ 2 + (moved.y + 2200) ^ 2) or 0
	T.ok(fromTower > 750, "the step stays outside the tower's reach: " .. fromTower)
	-- The Glyph ends: the next desire think closes the episode.
	glyphed = false
	T.stub.time = 1307
	ok, err = pcall(function()
		Push.GetPushDesire(bot, 3)
	end)
	T.ok(ok, tostring(err))
	T.ok(bot._glyphWait == nil, "episode closed")
	T.ok(printed("glyph-end why=ended lane=3"), "glyph-end line")
	T.ok(printed("moves=2 backs=0 spread=-1"), "glyph-end counts the moves (out of range, one side-step), no ally")
end)

-- #87 game 211 fix (maintainer 2026-12-20): three bots at a glyphed tower on the pushed lane take three dice slots in
-- their order across the lane, walk there, hold with no move order, and the end line reads the slot spread.
T.test("push: a Glyph wait on the lane gives each bot its own dice slot and holds there (glyph-slot)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1300
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local enemyTeam = GetOpposingTeam()
	local ourTeam = T.stub.teams[GetTeam()]
	for _, enemy in ipairs(T.stub.teams[enemyTeam]) do
		enemy._loc = Vector(-6000, 6000, 0)
	end
	-- The stub's bottom lane runs along y = -3000 (GetLocationAlongLane), and every unit is at 0.5 of it: the tower
	-- stands on the lane, and the lane runs west from it toward our fountain.
	local towerName = enemyTeam == TEAM_DIRE and "npc_dota_badguys_tower1_bot" or "npc_dota_goodguys_tower1_bot"
	local tower = T.stub.newUnit({ name = towerName, team = enemyTeam, loc = Vector(0, -3000, 0), hero = false })
	local glyphed = true
	tower.HasModifier = function(_, name)
		return glyphed and name == "modifier_fountain_glyph"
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
	-- Three bots 850 west of the tower (its reach is 748; the slots stand 898 to 1138 out): + lat is south of the walk
	-- west, so slot 1 stands at lat +80, slot 2 on the path, slot 3 at lat -80.
	local bots, moves = {}, {}
	for i = 1, 5 do
		local member = ourTeam[i]
		if i <= 3 then
			member._loc = Vector(-850, -3000 - (2 - i) * 80, 0)
			member._level = 20
			member.GetNearbyTowers = function(_, _, enemy)
				return enemy and { tower } or {}
			end
			member.Action_MoveToLocation = function(_, location)
				moves[i] = location
			end
			bots[i] = member
		else
			member._loc = Vector(-6000, -6000, 0)
		end
	end
	local function thinkAll(time)
		T.stub.time = time
		for i = 1, 3 do
			T.stub.bot = bots[i]
			moves[i] = nil
			local ok, err = pcall(function()
				Push.PushThink(bots[i], 3)
			end)
			T.ok(ok, tostring(err))
		end
	end
	local function count(pattern)
		local n = 0
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), pattern, 1, true) then
				n = n + 1
			end
		end
		return n
	end
	thinkAll(1300)
	for i = 1, 3 do
		T.ok(bots[i]._glyphWait ~= nil and bots[i]._glyphWait.lanePath ~= nil, "bot " .. i .. " waits on the lane")
		T.eq(bots[i]._glyphWait.dice, nil, "bot " .. i .. ": no pick on the first think")
	end
	thinkAll(1300.4)
	local dice, held = {}, {}
	for i = 1, 3 do
		dice[i] = bots[i]._glyphWait.dice
		T.ok(dice[i] ~= nil and dice[i].index ~= nil and dice[i].spot ~= nil, "bot " .. i .. " has a slot")
		T.ok(not held[dice[i].index], "bot " .. i .. " has its own slot")
		held[dice[i].index] = true
		T.ok(moves[i] ~= nil, "bot " .. i .. " walks to its slot")
	end
	T.ok(dice[3].lat < dice[2].lat and dice[2].lat < dice[1].lat, "slots keep the bots' order across the lane")
	T.eq(dice[2].index, 3, "the bot on the path takes the middle")
	T.eq(count("glyph-slot tower="), 3, "one glyph-slot line per bot")
	T.eq(count("plain=yes"), 3, "the plain pattern")
	-- At their slots: no move order, and the spread is read.
	for i = 1, 3 do
		bots[i]._loc = dice[i].spot
	end
	thinkAll(1301)
	for i = 1, 3 do
		T.eq(moves[i], nil, "bot " .. i .. " holds at its slot with no move order")
		T.ok(bots[i]._glyphWait.slotSpread ~= nil, "bot " .. i .. " read the slot spread")
		T.ok(
			(bots[i]._glyphWait.slotSpread or 0) >= 150,
			"bot " .. i .. " 150+ from the nearest: " .. tostring(bots[i]._glyphWait.slotSpread)
		)
	end
	thinkAll(1301.5)
	T.eq(count("glyph-slot tower="), 3, "still one glyph-slot line per bot")
	-- The Glyph ends: each end line carries slotSpread=.
	glyphed = false
	T.stub.time = 1303
	for i = 1, 3 do
		T.stub.bot = bots[i]
		local ok, err = pcall(function()
			Push.GetPushDesire(bots[i], 3)
		end)
		T.ok(ok, tostring(err))
		T.ok(bots[i]._glyphWait == nil, "bot " .. i .. " wait closed")
	end
	T.eq(count("glyph-end why=ended lane=3"), 3, "three glyph-end lines")
	T.eq(count(" slotSpread="), 3, "each with slotSpread=")
end)

-- #87 (maintainer, live game 2026-12-19): at a glyphed T1 with our wave bigger than theirs the bot stays and attacks
-- (glyphed creeps are targetable, they only take no damage), and re-positions behind our creeps with nothing to hit.
T.test("push: a glyphed T1 with our bigger wave: the bot stays, attacks, re-positions (glyph-stay)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1300
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	bot._level = 20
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
	bot._loc = Vector(6000, -2800, 0)
	local towerName = enemyTeam == TEAM_DIRE and "npc_dota_badguys_tower1_bot" or "npc_dota_goodguys_tower1_bot"
	local tower = T.stub.newUnit({ name = towerName, team = enemyTeam, loc = Vector(6100, -2200, 0), hero = false })
	local glyphed = true
	local function glyph(_, name)
		return glyphed and name == "modifier_fountain_glyph"
	end
	tower.HasModifier = glyph
	-- 5s of the Glyph left (2s in: the creeps' immunity is still on, the tower's 7s are not over).
	tower.GetModifierRemainingDuration = function()
		return glyphed and 5 or 0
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
	-- Three of ours under the tower (1650 HP) against one of theirs (300 HP, glyphed).
	local ours = {}
	for i, at in ipairs({ { 6050, -2550 }, { 6000, -2500 }, { 6150, -2600 } }) do
		ours[i] = T.stub.newUnit({
			name = "npc_dota_creep_melee",
			team = GetTeam(),
			loc = Vector(at[1], at[2], 0),
			hero = false,
			maxHp = 550,
		})
	end
	local theirCreep = T.stub.newUnit({
		name = "npc_dota_creep_melee",
		team = enemyTeam,
		loc = Vector(6100, -2350, 0),
		hero = false,
		maxHp = 550,
		hp = 300,
	})
	theirCreep.HasModifier = glyph
	local theirs = { theirCreep }
	bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and { tower } or {}
	end
	bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return enemy and theirs or ours
	end
	local moved, attacked = nil, nil
	bot.Action_MoveToLocation = function(_, location)
		moved = location
	end
	bot.Action_AttackUnit = function(_, unit)
		attacked = unit
	end
	local function printed(pattern)
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), pattern, 1, true) then
				return true
			end
		end
		return false
	end
	local ok, err = pcall(function()
		Push.PushThink(bot, 3)
	end)
	T.ok(ok, tostring(err))
	T.ok(bot._glyphWait ~= nil and bot._glyphWait.staying == true, "bigger wave at a T1: stay")
	T.ok(printed("mode=stay why=bigger-wave"), "glyph-wait mode=stay line")
	T.ok(attacked == theirCreep, "the glyphed enemy creep is attacked (targetable, no damage)")
	T.ok(printed("glyph-stay-step act=creeps"), "glyph-stay-step act=creeps line")
	T.ok(printed("immune=yes"), "the creep still had the Glyph")
	-- Their creep gone: nothing to hit, a move behind our creeps, not a stand-still.
	theirs = {}
	attacked, moved = nil, nil
	T.stub.time = 1301.5
	ok, err = pcall(function()
		Push.PushThink(bot, 3)
	end)
	T.ok(ok, tostring(err))
	T.ok(attacked == nil and moved ~= nil, "nothing to hit: a move order")
	local fromTower = moved ~= nil and math.sqrt((moved.x - 6100) ^ 2 + (moved.y + 2200) ^ 2) or 0
	-- Our creeps' centre is about 350 from the tower; the spot is 150+ behind it.
	T.ok(fromTower >= 480, "the hold spot is behind our creeps: " .. fromTower)
	-- The Glyph ends: the wait and the stay end.
	glyphed = false
	T.stub.time = 1303
	ok, err = pcall(function()
		Push.GetPushDesire(bot, 3)
	end)
	T.ok(ok, tostring(err))
	T.ok(bot._glyphWait == nil, "episode closed")
	T.ok(printed("glyph-stay-end why=glyph-ended"), "glyph-stay-end line")
	T.ok(printed("glyph-end why=ended lane=3"), "glyph-end line")
end)

T.test("push: a lone bot walks to this lane's push group instead of dropping (alone-join, game 085 35:17)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1800
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	bot._level = 20
	-- Every lane front in the middle of the map, far from both fountains (no high-ground rules).
	local frontFn = _G.GetLaneFrontLocation
	local function middleFront(_, _, delta)
		return Vector(-(delta or 0) * 0.1, 0, 0)
	end
	-- Four enemies alive (game 085 t=2147: alive 5/4, no window), far away; one dead.
	local enemies = T.stub.teams[GetOpposingTeam()]
	for _, enemy in ipairs(enemies) do
		enemy._level = 20
		enemy._loc = Vector(6500, 6500, 0)
	end
	enemies[5]._alive = false
	-- Two allies at the lane front (the group), two far off, this bot alone 5000 away.
	local ourTeam = T.stub.teams[GetTeam()]
	local slots = {}
	for i = 1, #ourTeam do
		if ourTeam[i] ~= bot then
			slots[#slots + 1] = i
		end
	end
	ourTeam[slots[1]]._loc = Vector(400, 300, 0)
	ourTeam[slots[2]]._loc = Vector(600, 500, 0)
	ourTeam[slots[3]]._loc = Vector(-7000, 6000, 0)
	ourTeam[slots[4]]._loc = Vector(-7200, 6200, 0)
	bot._loc = Vector(-5000, -1000, 0)
	local moved = nil
	bot.Action_MoveToLocation = function(_, location)
		moved = location
	end
	-- The engine's lane desire and the team's push lane (top), which the stub doesn't model.
	local laneDesireFn, whichLane = _G.GetPushLaneDesire, Push.WhichLaneToPush
	_G.GetPushLaneDesire = function()
		return 0.8
	end
	Push.WhichLaneToPush = function()
		return 1
	end
	local desire, gate = nil, nil
	_G.GetLaneFrontLocation = middleFront
	local ok, err = pcall(function()
		for lane = 1, 3 do
			local laneDesire = Push.GetPushDesire(bot, lane)
			if lane == 1 then
				desire, gate = laneDesire, bot._pushGate
			end
		end
		Push.PushThink(bot, 1)
	end)
	_G.GetLaneFrontLocation = frontFn
	_G.GetPushLaneDesire, Push.WhichLaneToPush = laneDesireFn, whichLane
	T.ok(ok, tostring(err))
	local function printed(pattern)
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), pattern, 1, true) then
				return true
			end
		end
		return false
	end
	T.ok(bot._pushJoin ~= nil and bot._pushJoin[1] ~= nil, "lane 1: joining the group")
	T.eq(gate, nil, "lane 1: no gate dropped the push")
	T.ok(type(desire) == "number" and desire >= 0.5, "lane 1 keeps a push desire: " .. tostring(desire))
	T.ok(moved ~= nil and math.abs(moved.x - 500) < 1 and math.abs(moved.y - 400) < 1, "walks to the group")
	T.ok(printed("push-gate lane=1 why=alone-join group=2 atFront=2"), "alone-join line while walking")
	-- Nobody on the lane: the old drop.
	ourTeam[slots[1]]._loc = Vector(-7000, 6000, 0)
	ourTeam[slots[2]]._loc = Vector(-7000, 6000, 0)
	T.stub.time = 1801
	_G.GetLaneFrontLocation = middleFront
	ok, err = pcall(function()
		Push.GetPushDesire(bot, 1)
	end)
	_G.GetLaneFrontLocation = frontFn
	T.ok(ok, tostring(err))
	T.eq(bot._pushGate, "alone", "no group: dropped as alone")
end)

T.test("push: the fort window and the kept window run on the stub (game 102 t=1827-1835)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1835
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	local ancient = GetAncient(GetOpposingTeam())
	local at = ancient:GetLocation()
	T.ok(Push.FortOpen(ancient), "the Ancient is open")
	-- A T3 on the walk from the top lane, and one 2000 off it.
	bot._loc = Vector(at.x - 3500, at.y + 900, 0)
	local function tower(x, y)
		local unit = T.stub.newUnit({
			name = "npc_dota_badguys_tower3_top",
			team = GetOpposingTeam(),
			loc = Vector(x, y, 0),
			hero = false,
		})
		unit.GetAttackRange = function()
			return 700
		end
		return unit
	end
	local ok, err = pcall(function()
		T.eq(select(2, Push.FortWindowAllowsUnit(bot, ancient, ancient, true)), "fort", "the Ancient")
		local onPath = tower(at.x - 2500, at.y + 800)
		T.eq(select(2, Push.FortWindowAllowsUnit(bot, ancient, onPath, true)), "blocks", "a tower on the walk")
		local offPath = tower(at.x - 2500, at.y - 1500)
		T.eq(select(2, Push.FortWindowAllowsUnit(bot, ancient, offPath, true)), "skip", "a tower off the walk")
		T.eq(select(2, Push.FortWindowAllowsUnit(bot, ancient, offPath, false)), "backdoor", "Ancient protected")
		Push.LogFortWindow(bot, "skip", offPath, ancient)
		Push.LogFortWindow(bot, "blocks", onPath, ancient)
		Push.WindowFort()
	end)
	T.ok(ok, tostring(err))
	-- The keep: three of ours at their Ancient, 5 alive against 2.
	local ourTeam = T.stub.teams[GetTeam()]
	for i = 1, 3 do
		ourTeam[i]._loc = Vector(at.x - 300 * i, at.y, 0)
	end
	local advantage = { desire = 0.9, why = "wipe" }
	local input = { alliesAlive = 5, enemiesAlive = 2, now = 1835 }
	local desire, why
	ok, err = pcall(function()
		desire, why = Push.AdvantageKeep(advantage, input, "none")
	end)
	T.ok(ok, tostring(err))
	T.eq(desire, 0.8, "kept")
	T.eq(why, "keep", "why=keep")
	input.enemiesAlive = 4
	advantage.desire, advantage.why = desire, why
	desire, why = Push.AdvantageKeep(advantage, input, "none")
	T.eq(desire, nil, "5/4: ends")
	T.eq(why, "none", "why unchanged")
	local function printed(pattern)
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), pattern, 1, true) then
				return true
			end
		end
		return false
	end
	T.ok(printed("fort-window-skip skipped=badguys_tower3_top"), "fort-window-skip line")
	T.ok(printed("fort-window-pass why=blocks target=badguys_tower3_top"), "fort-window-pass line")
	T.ok(printed("advantage-keep why=ancient was=wipe alive=5/2"), "advantage-keep line")
end)

-- #327 item 62 (game 314 t=2914): farWho= names the far member by its own spot, not by its index in the read (#87's
-- Push.HgReadyDropFarHumans compacts the read's lists, not the units).
T.test("push: hg-ready-hold farWho= names the far member (#327 item 62)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1607
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	local front = Vector(4300, 3800, 0)
	local ourTeam = T.stub.teams[GetTeam()]
	for i = 1, #ourTeam do
		ourTeam[i]._loc = Vector(4300 + i * 100, 3800, 0)
		ourTeam[i]._hp = ourTeam[i]._maxHp * 0.9
	end
	-- Within 3000 of the front, about 2300 from the group's centre.
	ourTeam[#ourTeam]._loc = Vector(4300, 6700, 0)
	local farName = (string.gsub(ourTeam[#ourTeam]:GetUnitName(), "npc_dota_hero_", ""))
	T.stub.printed = {}
	local read = Push.HgReadyRead(bot, 3, front)
	T.eq(read.ok, false, "one far: hold")
	T.eq(read.far, 1, "far=1")
	local line = nil
	for _, printedLine in ipairs(T.stub.printed) do
		if string.find(tostring(printedLine), "hg-ready-hold", 1, true) then
			line = tostring(printedLine)
		end
	end
	T.ok(line ~= nil and string.find(line, "farWho=" .. farName .. ":bot:", 1, true) ~= nil, tostring(line))
end)

T.test("push: with no enemy T4 standing the window's target is their Ancient at once (game 104 fix 4)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 2235
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local ancient = GetAncient(GetOpposingTeam())
	-- The last T4 just fell: the window still holds its handle.
	local deadT4 =
		T.stub.newUnit({ name = "npc_dota_badguys_tower4", team = GetOpposingTeam(), hero = false, alive = false })
	local adv = { desire = 0.9, why = "dead3", at = DotaTime(), lane = 2, laneTarget = deadT4 }
	local fort
	local ok, err = pcall(function()
		fort = Push.WindowFortNoT4(adv)
	end)
	T.ok(ok, tostring(err))
	T.eq(fort, ancient, "the Ancient")
	T.eq(adv.laneTarget, ancient, "the window's target moved to it")
	-- A T4 still standing: no change.
	local t4 = T.stub.newUnit({ name = "npc_dota_badguys_tower4", team = GetOpposingTeam(), hero = false })
	T.stub.towers[GetOpposingTeam()][TOWER_BASE_1] = t4
	adv.laneTarget = deadT4
	T.eq(Push.WindowFortNoT4(adv), nil, "a T4 stands")
	T.eq(Push.WindowFortNoT4({ desire = nil, at = DotaTime() }), nil, "no window")
end)

T.test("push: a dead2 window stays off their high ground with a hurt team (#12, game 122 fix)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1509
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local enemy = GetOpposingTeam()
	-- Only a T4 stands: every lane's next building is on their high ground.
	local t4 =
		T.stub.newUnit({ name = "npc_dota_badguys_tower4", team = enemy, hero = false, loc = Vector(5300, 4800, 0) })
	T.stub.towers[enemy][TOWER_BASE_1] = t4
	local ourTeam = T.stub.teams[GetTeam()]
	for i = 1, #ourTeam do
		ourTeam[i]._loc = Vector(4300, 3800, 0)
		ourTeam[i]._hp = ourTeam[i]._maxHp * 0.8
	end
	-- Game 122 t=1509: Huskar at 0.27.
	ourTeam[1]._hp = ourTeam[1]._maxHp * 0.27
	local function printed(pattern)
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), pattern, 1, true) then
				return true
			end
		end
		return false
	end
	local advantage = { desire = nil, why = "none" }
	local desire, why
	local ok, err = pcall(function()
		desire, why = Push.DeadHgRead(advantage, 0.8, "dead2", 22)
	end)
	T.ok(ok, tostring(err))
	T.eq(desire, nil, "no window")
	T.eq(why, "hg-not-ready", "why")
	T.ok(printed("advantage-skip why=hg-not-ready target=badguys_tower4 to=-"), "advantage-skip line")
	-- Healed: the window opens, and its T4 passes the check once (latched).
	ourTeam[1]._hp = ourTeam[1]._maxHp * 0.8
	T.stub.time = 1510
	desire, why = Push.DeadHgRead(advantage, 0.8, "dead2", 22)
	T.eq(desire, 0.8, "ready: the window opens")
	advantage.desire, advantage.why, advantage.deadHgLeft, advantage.lane, advantage.laneTarget =
		0.8, "dead2", 21, 2, t4
	ok, err = pcall(function()
		Push.DeadHgWindowCheck(advantage)
	end)
	T.ok(ok, tostring(err))
	T.ok(advantage.deadHgPass, "the pass is kept for the window")
	T.ok(printed("advantage-hg-go target=badguys_tower4 window=dead2 left=21"), "advantage-hg-go line")
end)

T.test("push: a long window goes back to the lane our heroes stand on (#324, live game 7132d75)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 3865
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local enemy = GetOpposingTeam()
	-- Mid's next building is the T4 (no mid tower or barracks in the stub); top has a T1 far away, bot the T2.
	local t4 =
		T.stub.newUnit({ name = "npc_dota_badguys_tower4", team = enemy, hero = false, loc = Vector(5300, 4800, 0) })
	local t2 = T.stub.newUnit({
		name = "npc_dota_badguys_tower2_bot",
		team = enemy,
		hero = false,
		loc = Vector(6300, -1000, 0),
	})
	local t1 = T.stub.newUnit({
		name = "npc_dota_badguys_tower1_top",
		team = enemy,
		hero = false,
		loc = Vector(-6500, 6500, 0),
	})
	T.stub.towers[enemy][TOWER_BASE_1] = t4
	T.stub.towers[enemy][TOWER_BOT_2] = t2
	T.stub.towers[enemy][TOWER_TOP_1] = t1
	-- Templar Assassin 1649 from the T4 with Dazzle dying beside her (t=3862 `hp=0.00`); the rest across the map.
	local ourTeam = T.stub.teams[GetTeam()]
	for i = 1, #ourTeam do
		ourTeam[i]._loc = Vector(-5000, -5000, 0)
		ourTeam[i]._hp = ourTeam[i]._maxHp * 0.8
	end
	ourTeam[1]._loc = Vector(5300 - 1649, 4800, 0)
	ourTeam[1]._hp = ourTeam[1]._maxHp
	ourTeam[2]._loc = Vector(5300 - 1500, 4600, 0)
	ourTeam[2]._hp = ourTeam[2]._maxHp * 0.01
	local function printed(pattern)
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), pattern, 1, true) then
				return true
			end
		end
		return false
	end
	-- t=3865, two of theirs alive: the team-wide gate refuses the T4 and swaps the window to the bot T2.
	local adv = {
		desire = 0.8,
		why = "dead2",
		deadHgLeft = 98,
		lane = 2,
		laneTarget = t4,
		enemiesAlive = 2,
		firstLeft = 98,
	}
	local ok, err = pcall(function()
		Push.DeadHgWindowCheck(adv)
	end)
	T.ok(ok, tostring(err))
	T.eq(adv.lane, 3, "swapped to bot")
	T.eq(adv.laneTarget, t2, "the T2")
	T.ok(printed("window-lane lane=3 why=hg-gate was=2"), "the swap prints a window-lane line")
	-- t=3867: dead3, one alive, 76s to the first respawn, TA hurt for a moment: no ready hero at mid yet.
	adv.why, adv.enemiesAlive, adv.firstLeft = "dead3", 1, 76
	ourTeam[1]._hp = ourTeam[1]._maxHp * 0.2
	T.stub.time = 3867
	Push.DeadHgWindowCheck(adv)
	T.eq(adv.lane, 3, "nobody ready at mid: still bot")
	-- One second later: no new look yet (every 2s).
	ourTeam[1]._hp = ourTeam[1]._maxHp
	T.stub.time = 3868
	Push.DeadHgWindowCheck(adv)
	T.eq(adv.lane, 3, "within the 2s: no new look")
	-- t=3869: TA healed (Dazzle still beside her at 0.01): the window goes back to mid.
	T.stub.time = 3869
	ok, err = pcall(function()
		Push.DeadHgWindowCheck(adv)
	end)
	T.ok(ok, tostring(err))
	T.eq(adv.lane, 2, "back to mid")
	T.eq(adv.laneTarget, t4, "the T4")
	T.ok(adv.deadHgPass, "passed: no swap back")
	T.ok(printed("window-lane lane=2 why=long-window was=3"), "window-lane why=long-window")
end)

T.test("push: a wipe window's target keeps going when its why turns dead3 (#12, game 122 fix)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1800
	local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local enemy = GetOpposingTeam()
	local t4 =
		T.stub.newUnit({ name = "npc_dota_badguys_tower4", team = enemy, hero = false, loc = Vector(5300, 4800, 0) })
	T.stub.towers[enemy][TOWER_BASE_1] = t4
	local ourTeam = T.stub.teams[GetTeam()]
	for i = 1, #ourTeam do
		ourTeam[i]._loc = Vector(4300, 3800, 0)
	end
	ourTeam[1]._hp = ourTeam[1]._maxHp * 0.27
	-- The wipe window took the T4; then the first enemy respawned and the why turned dead3 with a short clock.
	local adv = { desire = 0.9, why = "wipe", at = DotaTime(), lane = 2, laneTarget = t4 }
	Push.DeadHgWindowCheck(adv)
	adv.why, adv.deadHgLeft = "dead3", 4
	T.stub.time = 1801
	Push.DeadHgWindowCheck(adv)
	T.eq(adv.laneTarget, t4, "the T4 stays the target")
	T.eq(adv.deadHgEnd, nil, "no end asked")
	-- The window's time: the 2nd longest respawn left of the dead enemies.
	KillWindow.Tick()
	local enemyTeam = T.stub.teams[enemy]
	for i = 1, 3 do
		enemyTeam[i]._level = 20
		enemyTeam[i]._alive = false
	end
	T.stub.time = 1802
	KillWindow.Tick()
	local left = KillWindow.NthLongestLeft(2)
	T.ok(type(left) == "number" and left > 5, "two dead: a time")
	T.eq(KillWindow.NthLongestLeft(4), nil, "three dead: no 4th")
	-- The window-end allies stay counts those back soon as alive (#12, game 215 fix).
	T.eq(KillWindow.EnemiesBackWithin(1e9), 3, "three dead, all back some time")
	T.eq(KillWindow.EnemiesBackWithin(-1e9), 0, "none back before now")
	enemyTeam[1]._alive = true
	T.eq(KillWindow.EnemiesBackWithin(1e9), 2, "one already back (not ticked yet): not counted twice")
	-- One read per player (#87 game 257 fix): the enemy back this second is alive, so he is in one count, not neither.
	local alive, back = KillWindow.EnemiesAliveAndBack(1e9)
	T.eq(alive, 3, "two never died, one just back")
	T.eq(back, 2, "two still dead, back some time")
	alive, back = KillWindow.EnemiesAliveAndBack(-1e9)
	T.eq(alive + back, 3, "none back before now: only the living")
	enemyTeam[2]._alive = true
	alive, back = KillWindow.EnemiesAliveAndBack(1e9)
	T.eq(alive + back, 5, "a second one back: still five in all")
end)

T.test("push: the ordinary push's high-ground go holds while the group is hurt (#12, game 122 second task)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1507
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	local front = Vector(4300, 3800, 0)
	local ourTeam = T.stub.teams[GetTeam()]
	for i = 1, #ourTeam do
		ourTeam[i]._loc = Vector(4300 + i * 100, 3800, 0)
		ourTeam[i]._hp = ourTeam[i]._maxHp * 0.8
	end
	ourTeam[1]._hp = ourTeam[1]._maxHp * 0.23
	local function printed(pattern)
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), pattern, 1, true) then
				return true
			end
		end
		return false
	end
	local read
	local ok, err = pcall(function()
		read = Push.HgReadyRead(bot, 2, front)
	end)
	T.ok(ok, tostring(err))
	T.eq(read.ok, false, "one under 0.3: hold")
	T.eq(read.n, 5, "the five at the front")
	T.ok(printed("hg-ready-hold why=hg-not-ready lane=2 n=5"), "hg-ready-hold line")
	-- Healed a second later: the hold lasts PushRules.HG_READY_HOLD seconds.
	ourTeam[1]._hp = ourTeam[1]._maxHp * 0.8
	T.stub.time = 1508
	T.eq(Push.HgReadyRead(bot, 2, front).ok, false, "held")
	T.stub.time = 1513
	T.eq(Push.HgReadyRead(bot, 2, front).ok, true, "after the hold: goes")
	-- Nobody at the front: not judged.
	for i = 1, #ourTeam do
		ourTeam[i]._loc = Vector(-6000, -6000, 0)
	end
	T.stub.time = 1514
	T.eq(Push.HgReadyRead(bot, 2, front).ok, true, "nobody there yet")
end)

-- #87 / #327 item 62, the maintainer's decision of 2026-12-29: the ready read does not wait for a far human.
T.test("push: the high-ground ready read leaves out a human far from the bots (game 314 t=2926)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 2926
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	local front = Vector(4300, 3800, 0)
	local ourTeam = T.stub.teams[GetTeam()]
	for i = 1, #ourTeam do
		ourTeam[i]._loc = Vector(4300 + i * 100, 3800, 0)
		ourTeam[i]._hp = ourTeam[i]._maxHp * 0.8
	end
	-- Slot 5 is a human about 2600 to the side of the four bots, still within 3000 of the front.
	local human = ourTeam[5] ~= bot and ourTeam[5] or ourTeam[4]
	human._loc = Vector(7200, 3800, 0)
	local isPlayerBot = IsPlayerBot
	IsPlayerBot = function(pid)
		return pid ~= human:GetPlayerID()
	end
	local function printed(pattern)
		for _, line in ipairs(T.stub.printed) do
			if string.find(tostring(line), pattern, 1, true) then
				return true
			end
		end
		return false
	end
	local ok, err = pcall(function()
		local read = Push.HgReadyRead(bot, 2, front)
		T.eq(read.ok, true, "the four bots are ready: no hold for the human")
		T.eq(read.n, 4, "the human is not counted")
		T.eq(read.far, 0, "nobody far")
		T.ok(printed("hg-ready-human-skip lane=2"), "the line")
		-- The same spot as a bot: it is waited for, as before.
		IsPlayerBot = isPlayerBot
		T.stub.time = 2927
		read = Push.HgReadyRead(bot, 2, front)
		T.eq(read.ok, false, "a far bot holds the go")
		T.eq(read.n, 5, "five counted")
	end)
	IsPlayerBot = isPlayerBot
	T.ok(ok, tostring(err))
end)

-- #87 D1 fix after games 328 / 329: the unaccounted count and the enemy edge come from one loop over the last-seen reads.
T.test("push: Push.WindowEndUnaccounted counts their heroes last seen near the bot (enemy edge)", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1800
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local enemyTeam = T.stub.teams[GetOpposingTeam()]
	local at = Vector(0, 0, 0)
	for i = 1, 5 do
		enemyTeam[i]._loc = Vector(6000, 6000, 0)
		enemyTeam[i]._seenAge = 0
	end
	-- Two seen 2 s ago within 2500, one now at 2400, one at 2600 (out), one in the fog for 30 s at the bot.
	enemyTeam[1]._seenLoc, enemyTeam[1]._seenAge = Vector(1000, 0, 0), 2
	enemyTeam[2]._seenLoc, enemyTeam[2]._seenAge = Vector(0, 1500, 0), 2
	enemyTeam[3]._loc = Vector(2400, 0, 0)
	enemyTeam[4]._loc = Vector(2600, 0, 0)
	enemyTeam[5]._seenLoc, enemyTeam[5]._seenAge = Vector(100, 0, 0), 30
	local unaccounted, near = Push.WindowEndUnaccounted(at)
	T.eq(unaccounted, 1, "the one 30 s in the fog")
	T.eq(near, 3, "seen within 5 s and within 2500")
	local count, none = Push.WindowEndUnaccounted()
	T.eq(count, 1, "no spot: the count alone")
	T.eq(none, 0, "no spot: no edge read")
end)
