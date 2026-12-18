-- bots/lib/systems/defend.lua Defend.DefendThink (#53): the defend modes' Think. It replaces Valve's defend Think, so
-- every path must issue an order; once a lane is down to its T3, the spot is the rim where the T3 stood.
local T = ...
local Stub = T.stub

-- Radiant base, map-like spots: Ancient, mid T3 and T1, the T4s.
local ANCIENT = { x = -5500, y = -5000 }
local MID_T3 = { x = -4000, y = -3500 }
local MID_T1 = { x = -1500, y = -1200 }

local function building(name, loc)
	local unit = Stub.newUnit({ name = name, team = TEAM_RADIANT, loc = Vector(loc.x, loc.y, 0), hero = false })
	unit.IsBuilding = function()
		return true
	end
	return unit
end

-- A Radiant bot in the mid defend mode; returns the bot, the Defend module, the Dota enums and the order log.
local function setup(opts)
	opts = opts or {}
	local bot = Stub.reset({ hero = "npc_dota_hero_juggernaut", team = TEAM_RADIANT, time = 2500 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	local ancient = building("npc_dota_goodguys_fort", ANCIENT)
	Stub.ancients[TEAM_RADIANT] = ancient
	local towers = Stub.towers[TEAM_RADIANT]
	towers[Dota.Tower.Mid3] = building("npc_dota_goodguys_tower3_mid", MID_T3)
	-- Top and bottom still have their T3s (tier 3): mid is the only lane down to the T4s.
	towers[Dota.Tower.Top3] = building("npc_dota_goodguys_tower3_top", { x = -6600, y = -1800 })
	towers[Dota.Tower.Bot3] = building("npc_dota_goodguys_tower3_bot", { x = -3800, y = -6100 })
	towers[Dota.Tower.Base1] = building("npc_dota_goodguys_tower4", { x = -5000, y = -4700 })
	towers[Dota.Tower.Base2] = building("npc_dota_goodguys_tower4", { x = -5300, y = -4400 })
	if opts.t1 then
		towers[Dota.Tower.Mid1] = building("npc_dota_goodguys_tower1_mid", MID_T1)
	end
	local barracks = {}
	_G.GetBarracks = function(team, id)
		return team == TEAM_RADIANT and barracks[id] or nil
	end
	local creeps = {}
	local listAll = GetUnitList
	_G.GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return creeps
		end
		return listAll(listType)
	end
	-- Every creep in these tests walks the mid lane.
	_G.GetAmountAlongLane = function(lane)
		return { amount = 0.3, distance = lane == LANE_MID and 100 or 3000 }
	end
	bot._loc = Vector(-3000, -2800, 0)
	local orders = {}
	bot.Action_MoveToLocation = function(_, loc)
		orders[#orders + 1] = { "move", loc }
	end
	bot.Action_AttackMove = function(_, loc)
		orders[#orders + 1] = { "attack-move", loc }
	end
	bot.Action_AttackUnit = function(_, unit)
		orders[#orders + 1] = { "attack", unit:GetLocation(), unit }
	end
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	return {
		bot = bot,
		Defend = Defend,
		Dota = Dota,
		orders = orders,
		towers = towers,
		barracks = barracks,
		creeps = creeps,
		ancient = ancient,
	}
end

local function think(g)
	Stub.time = Stub.time + 3
	local before = #g.orders
	g.Defend.DefendThink(g.bot, LANE_MID)
	T.eq(#g.orders, before + 1, "one order per think")
	return g.orders[#g.orders]
end

local function lastStep()
	for i = #Stub.printed, 1, -1 do
		local step = string.match(Stub.printed[i], "hg%-step step=(%S+)")
		if step ~= nil then
			return step
		end
	end
	return nil
end

local function dist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

local function creep(g, x, y)
	local unit = Stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, loc = Vector(x, y, 0) })
	g.creeps[#g.creeps + 1] = unit
	return unit
end

T.test("defend think: a T1 still up is held", function()
	local g = setup({ t1 = true })
	local order = think(g)
	T.eq(lastStep(), "lane-defend")
	T.ok(dist(order[2], MID_T1) <= 300, "at the T1")
end)

T.test("defend think: the rim stays where the T3 stood, through the T4s and the Ancient", function()
	local g = setup()
	local order = think(g)
	T.eq(lastStep(), "hg-spot", "T3 up, no wave")
	T.ok(dist(order[2], MID_T3) <= 500, "at the T3")
	-- T3 down, barracks up: tier 3, same rim.
	g.towers[g.Dota.Tower.Mid3]._alive = false
	g.barracks[g.Dota.Barracks.MidMelee] = building("npc_dota_goodguys_melee_rax_mid", { x = -4400, y = -3900 })
	order = think(g)
	T.eq(lastStep(), "hg-spot", "T3 down")
	T.ok(dist(order[2], MID_T3) <= 500, "rim at the T3 spot, not the barracks: " .. dist(order[2], MID_T3))
	-- Barracks down (T4s), then the T4s down (Ancient): the rim, not the Ancient (game 068 52:30).
	g.barracks[g.Dota.Barracks.MidMelee]._alive = false
	order = think(g)
	T.eq(lastStep(), "hg-spot", "tier 4")
	T.ok(dist(order[2], MID_T3) <= 500, "rim at tier 4")
	g.towers[g.Dota.Tower.Base1]._alive = false
	g.towers[g.Dota.Tower.Base2]._alive = false
	order = think(g)
	T.eq(lastStep(), "hg-spot", "tier 5")
	T.ok(dist(order[2], MID_T3) <= 500, "rim at tier 5")
	T.ok(dist(order[2], ANCIENT) > 1500, "not at the Ancient")
end)

T.test("defend think: meet the wave at the rim, not further than the step-down", function()
	local g = setup()
	think(g) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	-- A wave 900 out from the T3 on the ramp, the bot back by the T4s: walk to it.
	g.bot._loc = Vector(-5000, -4600, 0)
	local first = creep(g, MID_T3.x + 640, MID_T3.y + 640)
	local order = think(g)
	T.eq(lastStep(), "hg-wave")
	T.eq(order[3], first, "attacks the wave creep")
	-- A creep far down the lane (3500 out) is not met; the bot holds the rim.
	first._alive = false
	creep(g, MID_T3.x + 2500, MID_T3.y + 2500)
	order = think(g)
	T.eq(lastStep(), "hg-spot")
	T.ok(dist(order[2], MID_T3) <= 500, "holds the rim")
end)

T.test(
	"defend think: heroes at the rim: wait at the T4s alone, fight with the team; heroes at the Ancient call everyone home",
	function()
		local g = setup()
		local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
		Fu.WeAreStronger = function()
			return false
		end
		think(g) -- the T3 seen standing
		g.towers[g.Dota.Tower.Mid3]._alive = false
		local dire = Stub.teams[TEAM_DIRE]
		-- Three heroes on the rim itself (~1900 from the Ancient): a rim fight, not "heroes at the Ancient".
		for i = 1, 3 do
			dire[i]._loc = Vector(MID_T3.x - 180 + 60 * i, MID_T3.y - 180, 0)
		end
		-- Our other four far away (top lane): alone against three, the rim's bots wait at the T4s by the Ancient
		-- (DefendLaneRules.LoneRimHold, #294 game 122; before: hg-back to the Ancient).
		local radiant = Stub.teams[TEAM_RADIANT]
		for i = 2, 5 do
			radiant[i]._loc = Vector(-6000, 3000, 0)
		end
		local order = think(g)
		T.eq(lastStep(), "ancient-heroes")
		local lastLine = ""
		for i = #Stub.printed, 1, -1 do
			if string.find(Stub.printed[i], "hg-step step=", 1, true) then
				lastLine = Stub.printed[i]
				break
			end
		end
		T.ok(string.find(lastLine, "why=lone-hold", 1, true) ~= nil, "held: " .. lastLine)
		T.ok(dist(order[2], ANCIENT) <= 800, "back at the T4s by the Ancient")
		-- Three allies by the Ancient, within reach of the rim (2500): four against three, fight at the rim.
		for i = 2, 4 do
			radiant[i]._loc = Vector(ANCIENT.x + 300, ANCIENT.y + 300 * i, 0)
		end
		order = think(g)
		T.eq(lastStep(), "hg-fight")
		T.ok(dist(order[2], MID_T3) <= 1200, "at the rim, no chase")
		dire[1]._loc = Vector(ANCIENT.x + 500, ANCIENT.y, 0)
		think(g)
		T.eq(lastStep(), "ancient-heroes")
	end
)

T.test(
	"defend think: a held Keeper steps out, casts Illuminate at the rim and walks back (#294, live 35:50)",
	function()
		local g = setup()
		local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
		Fu.WeAreStronger = function()
			return false
		end
		g.bot.GetUnitName = function()
			return "npc_dota_hero_keeper_of_the_light"
		end
		-- Illuminate ready: cast range 1800, the wave travels range 1550 (the game-file note in defend_lane_rules.lua).
		local illuminate = g.bot:GetAbilityByName("keeper_of_the_light_illuminate")
		local cooldown = 0
		illuminate.IsTrained = function()
			return true
		end
		illuminate.IsFullyCastable = function()
			return cooldown == 0
		end
		illuminate.GetCooldownTimeRemaining = function()
			return cooldown
		end
		illuminate.GetCastRange = function()
			return 1800
		end
		illuminate.GetSpecialValueInt = function(_, key)
			return key == "range" and 1550 or 0
		end
		g.bot.Action_UseAbilityOnLocation = function(_, ability, loc)
			g.orders[#g.orders + 1] = { "cast", loc, ability }
		end
		local function lonePoke()
			for i = #Stub.printed, 1, -1 do
				local act = string.match(Stub.printed[i], "lone%-poke act=(%S+ why=%S+)")
				if act ~= nil then
					return act
				end
			end
			return nil
		end
		think(g) -- the T3 seen standing
		g.towers[g.Dota.Tower.Mid3]._alive = false
		-- Three heroes on the rim, our other four far away: Keeper is held at the T4s (as in the test above).
		local dire = Stub.teams[TEAM_DIRE]
		for i = 1, 3 do
			dire[i]._loc = Vector(MID_T3.x - 180 + 60 * i, MID_T3.y - 180, 0)
		end
		for i = 2, 5 do
			Stub.teams[TEAM_RADIANT][i]._loc = Vector(-6000, 3000, 0)
		end
		-- The rim: 250 behind where the T3 stood, toward the Ancient.
		local length = dist(MID_T3, ANCIENT)
		local rim = {
			x = MID_T3.x + (ANCIENT.x - MID_T3.x) / length * 250,
			y = MID_T3.y + (ANCIENT.y - MID_T3.y) / length * 250,
		}
		local order = think(g)
		T.eq(lonePoke(), "step why=walk")
		T.eq(order[1], "move")
		local spot = order[2]
		T.ok(dist(spot, rim) >= 1100 and dist(spot, rim) <= 1450, "within reach of the rim: " .. dist(spot, rim))
		T.ok(dist(spot, ANCIENT) < dist(rim, ANCIENT), "behind the rim")
		for i = 1, 3 do
			T.ok(dist(spot, dire[i]._loc) >= 1200, "1200 from every hero")
		end
		-- At the spot: cast at the hero nearest the rim.
		g.bot._loc = Vector(spot.x, spot.y, 0)
		order = think(g)
		T.eq(lonePoke(), "cast why=hero")
		T.eq(order[1], "cast")
		T.eq(order[3], illuminate)
		T.ok(dist(order[2], rim) <= 200, "aimed at the rim's hero")
		-- Used: back to the hold, the hold's own order.
		cooldown = 10
		order = think(g)
		T.eq(lonePoke(), "back why=cast")
		T.ok(order[1] ~= "cast", "no second cast")
		-- Ready again with a wave that travels only 1100 (under the 1200 rule): no spot, the hold stays.
		cooldown = 0
		illuminate.GetSpecialValueInt = function(_, key)
			return key == "range" and 1100 or 0
		end
		g.bot._loc = Vector(ANCIENT.x + 300, ANCIENT.y + 300, 0)
		order = think(g)
		T.ok(order[1] ~= "cast", "no cast")
		T.eq(lonePoke(), "skip why=too-close")
	end
)

T.test(
	"defend think: hg-fight entered again after another step holds 3s before hg-back (#294, game 100 t=2539)",
	function()
		local g = setup()
		local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
		Fu.WeAreStronger = function()
			return false
		end
		-- This test is about the hg-fight / hg-back hold; the lone-bot hold at the T4s (#294 game 122) would take the
		-- lone bot off the rim first, so it is switched off here.
		local Rules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
		local groupHeroes = Rules.RIM_GROUP_HEROES
		Rules.RIM_GROUP_HEROES = 99
		think(g) -- the T3 seen standing
		g.towers[g.Dota.Tower.Mid3]._alive = false
		local dire = Stub.teams[TEAM_DIRE]
		local radiant = Stub.teams[TEAM_RADIANT]
		local function heroesAtRim(on)
			for i = 1, 3 do
				dire[i]._loc = on and Vector(MID_T3.x - 180 + 60 * i, MID_T3.y - 180, 0) or Vector(6000, 6000, 0)
			end
		end
		-- Our other four far away (top lane), or three of them by the Ancient, within reach of the rim.
		local function alliesNear(on)
			for i = 2, 5 do
				local near = on and i <= 4
				radiant[i]._loc = near and Vector(ANCIENT.x + 300, ANCIENT.y + 300 * i, 0) or Vector(-6000, 3000, 0)
			end
		end
		local function thinkAt(dt)
			Stub.time = Stub.time + dt
			local before = #g.orders
			g.Defend.DefendThink(g.bot, LANE_MID)
			T.eq(#g.orders, before + 1, "one order per think")
			return g.orders[#g.orders]
		end
		-- Four against three: hg-fight, long ago.
		heroesAtRim(true)
		alliesNear(true)
		thinkAt(3)
		T.eq(lastStep(), "hg-fight")
		-- The heroes leave: another step for a while.
		heroesAtRim(false)
		thinkAt(10)
		T.ok(lastStep() ~= "hg-fight", "another step: " .. tostring(lastStep()))
		-- They come back: hg-fight again, then the allies go a fifth of a second later. The old stamp let hg-back through.
		heroesAtRim(true)
		thinkAt(10)
		alliesNear(false)
		local order = thinkAt(0.2)
		T.ok(dist(order[2], MID_T3) <= 1200, "still fighting at the rim inside the hold")
		order = thinkAt(3)
		T.eq(lastStep(), "hg-back", "back once the hold is over")
		T.ok(dist(order[2], ANCIENT) <= 800, "back at the Ancient")
		-- since= on the switch line: seconds since the bot entered hg-fight again, not since its first fight.
		local since
		for i = #Stub.printed, 1, -1 do
			since = since
				or tonumber(string.match(Stub.printed[i], "hg%-step step=hg%-back last=hg%-fight since=(%S+)"))
		end
		T.ok(since ~= nil and since >= 3 and since < 4, "since= counts from the re-entry: " .. tostring(since))
		Rules.RIM_GROUP_HEROES = groupHeroes
	end
)

T.test("defend think: two waves on two rims: each bot meets its own rim's wave", function()
	local g = setup()
	think(g) -- the T3s seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	g.towers[g.Dota.Tower.Top3]._alive = false
	local TOP_T3 = { x = -6600, y = -1800 }
	-- Creeps north of y=-2600 walk the top lane, the rest mid.
	_G.GetAmountAlongLane = function(lane, loc)
		local creepLane = loc.y > -2600 and LANE_TOP or LANE_MID
		return { amount = 0.3, distance = lane == creepLane and 100 or 3000 }
	end
	-- This bot by the mid rim, one ally by the top rim, the other three far away.
	g.bot._loc = Vector(-4300, -3900, 0)
	local radiant = Stub.teams[TEAM_RADIANT]
	radiant[2]._loc = Vector(-6400, -2200, 0)
	for i = 3, 5 do
		radiant[i]._loc = Vector(3000, 3000, 0)
	end
	local topCreep = creep(g, TOP_T3.x + 300, TOP_T3.y + 300)
	creep(g, TOP_T3.x + 400, TOP_T3.y + 300)
	local midCreep = creep(g, MID_T3.x + 300, MID_T3.y + 300)
	creep(g, MID_T3.x + 400, MID_T3.y + 300)
	local order = think(g)
	T.ok(order[1] == "attack" and order[3] ~= topCreep, "attacks the mid wave, not the top one")
	local lines = table.concat(Stub.printed, " | ")
	T.ok(string.find(lines, "base-assign lane=top", 1, true) ~= nil, "top rim assigned")
	T.ok(string.find(lines, "base-assign lane=mid", 1, true) ~= nil, "mid rim assigned")
	-- The top wave grows and the top ally stays there; this bot keeps the mid rim while its wave lives.
	for _ = 1, 3 do
		creep(g, TOP_T3.x + 500, TOP_T3.y + 300)
	end
	order = think(g)
	T.ok(order[3] ~= topCreep, "still the mid wave")
	T.ok(midCreep:IsAlive(), "mid wave alive")
	-- Desires: this bot reads at least 0.7 for mid and 0 for top; a bot no rim needs reads 0 on both.
	T.ok(g.Defend.GetDefendDesire(g.bot, LANE_MID) >= 0.7, "assigned rim")
	T.eq(g.Defend.GetDefendDesire(g.bot, LANE_TOP), 0, "the other rim")
	T.eq(g.Defend.GetDefendDesire(radiant[4], LANE_MID), 0, "not needed")
end)

T.test("defend think: no Ancient, no buildings: still one order", function()
	local g = setup()
	Stub.ancients[TEAM_RADIANT] = nil
	for id in pairs(g.towers) do
		g.towers[id] = nil
	end
	creep(g, -2000, -2000)
	think(g)
	T.ok(lastStep() ~= nil, "logged a step")
end)

T.test("defend think: group-up holds the point", function()
	local g = setup()
	g.bot._defendGroupUpUntil = Stub.time + 100
	g.bot._defendGroupUpPoint = Vector(-6000, -5600, 0)
	local order = think(g)
	T.eq(lastStep(), "group-up")
	T.eq(order[1], "move")
	g.bot._loc = Vector(-6000, -5600, 0)
	order = think(g)
	T.eq(order[1], "attack-move", "at the point")
end)

-- #400 (maintainer, live game 7132d75 74:33: "it only need 3 second to cast TP to reach top lane t3"): Templar Assassin
-- (Dire) skipped a defend TP to our top high ground (3641,5766) with `tp-skip why=not-worth walk=18s tp=16s`: every
-- Dire tower was dead (tower3_top at 3960, both tower4 by 4276), so the TP landing helper fell back to the fountain,
-- while the top melee barracks stood until 4482 and the fillers until 4696+. The barracks and filler spots below are
-- SYNTHETIC (not in the log); the speed is SYNTHETIC too.
T.test("tp landing: with the towers dead a TP lands at a barracks or a filler, not the fountain (#400)", function()
	Stub.reset({ hero = "npc_dota_hero_templar_assassin", team = TEAM_DIRE, time = 4473 })
	local barracks = {}
	_G.GetBarracks = function(team, id)
		return team == TEAM_DIRE and barracks[id] or nil
	end
	local filler = Stub.newUnit({
		name = "npc_dota_badguys_fillers",
		team = TEAM_DIRE,
		loc = Vector(5300, 5100, 0),
		hero = false,
		alive = false,
	})
	local listAll = GetUnitList
	_G.GetUnitList = function(listType)
		if listType == UNIT_LIST_ALLIED_BUILDINGS then
			return { filler }
		end
		return listAll(listType)
	end
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local target = Vector(3641, 5766, 0)
	local speed = 350
	local function tpSeconds(landing)
		return 3.0 + dist(landing, target) / speed
	end
	-- No tower, barracks or filler of ours: the fountain, as before (the game's tp=16s).
	local landing = Fu.GetNearbyLocationToTp(target)
	T.near(dist(landing, Fu.GetTeamFountain()), 0, 1, "nothing left: the fountain")
	T.eq(Fu.GetNearbyTpBuilding(target), nil, "no building")
	-- The top melee barracks stands next to the high ground.
	local rax = Stub.newUnit({
		name = "npc_dota_badguys_melee_rax_top",
		team = TEAM_DIRE,
		loc = Vector(4000, 6100, 0),
		hero = false,
	})
	barracks[BARRACKS_TOP_MELEE] = rax
	T.eq(Fu.GetNearbyTpBuilding(target), rax, "the barracks")
	landing = Fu.GetNearbyLocationToTp(target)
	T.near(dist(landing, rax:GetLocation()), 575, 1, "575 from the barracks toward the target")
	T.ok(tpSeconds(landing) <= 4, "a 3-4s TP: " .. tostring(tpSeconds(landing)))
	-- The barracks falls; a filler still stands (the list is read once, alive re-checked on every call).
	rax._alive = false
	filler._alive = true
	T.eq(Fu.GetNearbyTpBuilding(target), filler, "the filler")
	landing = Fu.GetNearbyLocationToTp(target)
	T.near(dist(landing, filler:GetLocation()), 575, 1, "575 from the filler toward the target")
	-- A tower of ours nearer than the barracks still wins.
	rax._alive = true
	local tower = Stub.newUnit({
		name = "npc_dota_badguys_tower3_top",
		team = TEAM_DIRE,
		loc = Vector(3600, 5800, 0),
		hero = false,
	})
	Stub.towers[TEAM_DIRE][TOWER_TOP_3] = tower
	T.eq(Fu.GetNearbyTpBuilding(target), tower, "the nearer tower")
end)

-- Creeps and heroes on our half (x < 0) walk the mid lane; the Dire heroes wait in their base, off every lane.
local function laneByHalf()
	_G.GetAmountAlongLane = function(lane, loc)
		local onMid = loc ~= nil and loc.x < 0 and lane == LANE_MID
		return { amount = 0.3, distance = onMid and 100 or 3000 }
	end
	for _, unit in ipairs(Stub.teams[TEAM_DIRE]) do
		unit._loc = Vector(6000, 6000, 0)
	end
end

T.test("defend think: hg-meet walks out to a wave below the step-down, not with a hero on the lane (#400)", function()
	local g = setup()
	laneByHalf()
	think(g) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	-- Ranged, at the rim; the wave ~2000 out from the T3 (~2250 from the rim), past the 1600 step-down.
	g.bot.GetAttackRange = function()
		return 600
	end
	g.bot._loc = Vector(MID_T3.x - 150, MID_T3.y - 150, 0)
	local waveCreep = creep(g, MID_T3.x + 1400, MID_T3.y + 1400)
	local order = think(g)
	T.eq(lastStep(), "hg-meet")
	T.eq(order[1], "attack")
	T.eq(order[3], waveCreep, "hits the wave")
	local meetLine
	for _, line in ipairs(Stub.printed) do
		meetLine = string.find(line, "step=hg-meet", 1, true) ~= nil and line or meetLine
	end
	T.ok(meetLine ~= nil and string.find(meetLine, "waveTowerDist=", 1, true) ~= nil, "logs waveTowerDist=")
	-- A Dire hero seen on the lane: the bot holds the rim and says why.
	Stub.teams[TEAM_DIRE][1]._loc = Vector(-1500, -1300, 0)
	order = think(g)
	T.eq(lastStep(), "hg-spot")
	T.ok(dist(order[2], MID_T3) <= 1200, "holds the rim")
	local skipped = false
	for _, line in ipairs(Stub.printed) do
		skipped = skipped or string.find(line, "hg-meet-skip why=lane-hero", 1, true) ~= nil
	end
	T.ok(skipped, "hg-meet-skip why=lane-hero")
	-- The hero gone, but the bot still far from the rim (walking in): to the rim first.
	Stub.teams[TEAM_DIRE][1]._loc = Vector(6000, 6000, 0)
	g.bot._loc = Vector(-6500, 1500, 0)
	order = think(g)
	T.eq(lastStep(), "hg-spot", "far from the rim: no meet")
	T.eq(order[1], "move", "walks to the rim")
end)

T.test("defend think: a lone ranged support hits the creeps on the barracks, a melee one waits (#400)", function()
	local g = setup()
	laneByHalf()
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.GetPosition = function()
		return 5
	end
	think(g) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	local rax = building("npc_dota_goodguys_melee_rax_mid", { x = -4400, y = -3900 })
	g.barracks[g.Dota.Barracks.MidMelee] = rax
	-- Our other four far away: alone against six creeps, so LoneWaveBackOff sends the bot behind the Ancient.
	for i = 2, 5 do
		Stub.teams[TEAM_RADIANT][i]._loc = Vector(-6000, 3000, 0)
	end
	g.bot._loc = Vector(ANCIENT.x - 200, ANCIENT.y - 200, 0)
	g.bot.GetAttackRange = function()
		return 600
	end
	local wave = {}
	for i = 1, 6 do
		wave[i] = creep(g, -4300 + 30 * i, -3800)
		wave[i].GetAttackTarget = function()
			return rax
		end
	end
	local order = think(g)
	T.eq(lastStep(), "hg-wait")
	T.eq(order[1], "attack", "hits a creep on the barracks")
	T.eq(order[3], wave[1], "the one nearest to the bot")
	local hitLine = false
	for _, line in ipairs(Stub.printed) do
		hitLine = hitLine or string.find(line, "why=lone-wave-hit", 1, true) ~= nil
	end
	T.ok(hitLine, "hg-step step=hg-wait why=lone-wave-hit")
	-- Melee: back to the back spot.
	g.bot.GetAttackRange = function()
		return 150
	end
	order = think(g)
	T.eq(lastStep(), "hg-wait")
	T.ok(order[1] ~= "attack", "melee keeps the back-off")
end)

T.test(
	"defend think: an enemy Roshan's Banner is hit first, a creep it protects is not (#400, live game 63eb5ea)",
	function()
		local g = setup({ t1 = true })
		-- The bot by the T1, a creep at the tower and the enemy banner just behind it.
		g.bot._loc = Vector(MID_T1.x, MID_T1.y - 300, 0)
		local protectedCreep = creep(g, MID_T1.x + 200, MID_T1.y + 200)
		local banner = Stub.newUnit({
			name = "npc_dota_roshans_banner",
			team = TEAM_DIRE,
			loc = Vector(MID_T1.x + 300, MID_T1.y + 300, 0),
			hero = false,
			-- Level 1 (items.txt: 6 health, 600 radius).
			maxHp = 6,
		})
		local listBefore = GetUnitList
		_G.GetUnitList = function(listType)
			if listType == UNIT_LIST_ENEMIES then
				local units = { banner }
				for _, unit in ipairs(listBefore(listType) or {}) do
					units[#units + 1] = unit
				end
				return units
			end
			return listBefore(listType)
		end
		g.bot.GetNearbyLaneCreeps = function()
			return { protectedCreep }
		end
		g.bot.GetAttackRange = function()
			return 600
		end
		local order = think(g)
		T.eq(order[1], "attack")
		T.eq(order[3], banner, "hits the banner first")
		local function seen(text)
			for _, line in ipairs(Stub.printed) do
				if string.find(line, text, 1, true) then
					return true
				end
			end
			return false
		end
		T.ok(seen("[SHy-BANNER]") and seen("seen-enemy"), "the one-time probe")
		T.ok(seen("radius=600 radiusFrom=maxHp"), "the level read from its max health")
		T.ok(seen("banner-hit dist="), "banner-hit logged")
		-- Its creep stands in the banner: the reach is the radius + range (600 + 600), but 671 is within range + 400, so
		-- the line names the short reach.
		T.ok(seen("range=600 reach=1200 by=range"), "banner-hit reach= by=range logged")
		-- Melee, 671 from the banner: beyond range + 400 (550), but the creep the step would hit stands in the banner's
		-- 600 radius, so the reach is 600 + 150 = 750 (game 138 t=4450): it walks to the banner.
		g.bot.GetAttackRange = function()
			return 150
		end
		order = think(g)
		T.eq(order[3], banner, "walks to the banner over its immune creep")
		T.ok(seen("range=150 reach=750 by=wave"), "banner-hit by=wave logged at once (a new reach kind)")
		-- 1000 from the banner (beyond 750): the creep it protects is not hit, the bot holds.
		g.bot._loc = Vector(MID_T1.x - 300, MID_T1.y - 500, 0)
		order = think(g)
		T.ok(order[3] ~= protectedCreep, "no hit on the immune creep")
		T.eq(order[1], "move", "holds where it stands")
		T.ok(seen("banner-skip-creep n=1"), "banner-skip-creep logged")
		-- A hit on the banner: its health drop prints once (banner-hp), to check the pips per hit in a game.
		banner._hp = 4
		local BannerGuard = require(GetScriptDirectory() .. "/lib/systems/banner_guard")
		BannerGuard.EnemyBanners(g.bot)
		T.ok(seen("banner-hp from=6 to=4 drop=2"), "banner-hp logged")
		-- A banner alive whose location the engine no longer gives (game 129 t=2823, banner_guard.lua:95 broke
		-- DEFEND_TOWER_TOP_Think): skipped without an error, and its creep is free again.
		banner.GetLocation = function()
			return nil
		end
		g.bot.GetAttackRange = function()
			return 600
		end
		order = think(g)
		T.ok(order[3] ~= banner, "no hit on a banner without a location")
		T.eq(order[3], protectedCreep, "the creep is hit again")
		local banners, locs = BannerGuard.EnemyBanners(g.bot)
		T.eq(#banners, 0, "the banner is skipped")
		T.eq(#locs, 0, "no spot for it either")
	end
)
