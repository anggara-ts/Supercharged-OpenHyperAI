-- bots/lib/systems/defend.lua, the last stand at our Ancient (#294, bots/lib/systems/last_stand_rules.lua): Defend.
-- DefendThink's hold behind the Ancient and Defend.LastStandHold's desire. The setup is test_defend_think.lua's (a
-- Radiant bot in the mid defend mode, mid down to the T4s).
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

-- The last stand at our Ancient (#294, bots/lib/systems/last_stand_rules.lua). The v0.14 game, 44:23: Wraith King and
-- Anti-Mage walked out to Broodmother with Windranger and Techies still on their way, and were killed one by one.
T.test("defend think: last stand: hold behind the Ancient, hit the closest in reach, all in only for a kill", function()
	local g = setup()
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local spot = Fu.AdjustLocationWithOffsetTowardsFountain(g.ancient:GetLocation(), 300)
	local radiant, dire = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	-- Us: the bot and one ally behind the Ancient, two on their way, one dead.
	g.bot._loc = Vector(spot.x, spot.y, 0)
	radiant[2]._loc = Vector(spot.x - 100, spot.y, 0)
	radiant[3]._loc = Vector(-3000, -1000, 0)
	radiant[4]._loc = Vector(-1000, -6000, 0)
	radiant[5]._alive = false
	for i = 1, 4 do
		radiant[i].GetEstimatedDamageToTarget = function()
			return 100
		end
	end
	-- Five Dire heroes on the far side of the Ancient (700-1100 from the bot).
	for i = 1, 5 do
		dire[i]._loc = Vector(g.ancient:GetLocation().x + 200 + 60 * i, g.ancient:GetLocation().y + 200, 0)
	end
	local function lastStandThink()
		g.bot._lastStandAt = Stub.time + 3
		return think(g)
	end
	local order = lastStandThink()
	T.eq(lastStep(), "last-stand")
	T.eq(order[1], "move", "nobody in reach: stays behind the Ancient")
	T.ok(dist(order[2], spot) <= 50, "on the hold spot")
	T.ok(string.find(table.concat(Stub.printed, "\n"), "last%-stand step=gather why=allies%-coming") ~= nil)
	-- The hold outbids attack mode on a lane that reads the last stand.
	g.bot._defendWhy = "ancient-last-stand"
	T.ok(g.Defend.LastStandHold(g.bot, LANE_MID, 0.9) > 0.95, "above attack mode's 0.95")
	T.eq(g.Defend.LastStandHold(g.bot, LANE_MID, 0.5), 0.5, "a lane that does not read the last stand keeps its desire")
	-- An enemy walks into reach: hit him, from the spot.
	dire[1]._loc = Vector(spot.x + 200, spot.y + 100, 0)
	order = lastStandThink()
	T.eq(order[1], "attack")
	T.eq(order[3], dire[1])
	-- A killable enemy far behind the front line is left alone; the closest is still the target.
	dire[5]._hp = 50
	order = lastStandThink()
	T.eq(order[3], dire[1], "no dive for the killable one behind the front")
	-- The closest one is killable: all in on him (the hold no longer outbids attack mode).
	dire[1]._hp = 50
	order = lastStandThink()
	T.eq(order[1], "attack")
	T.eq(order[3], dire[1])
	T.eq(g.Defend.LastStandHold(g.bot, LANE_MID, 0.9), 0.9, "a kill: today's desire, attack mode may fight")
	dire[1]._hp, dire[5]._hp = 1000, 1000
	-- Even numbers (two dead, the others arrived): today's base fight.
	dire[4]._alive, dire[5]._alive = false, false
	radiant[3]._loc = Vector(spot.x + 50, spot.y - 50, 0)
	order = lastStandThink()
	T.ok(lastStep() ~= "last-stand" or order[1] == "attack", "today's steps once even")
	T.eq(g.Defend.LastStandHold(g.bot, LANE_MID, 0.9), 0.9)
	-- No last stand stamped (the desire helper did not see one): no plan.
	Stub.time = Stub.time + 5
	T.eq(g.Defend.LastStandPlan(g.bot), nil)
end)

-- Game 237, 57:17-57:33 (#294): Primal Beast (32%) and Bloodseeker (30-34%) read `base-desire 0.12->0.00
-- why=base-not-needed was=hg-outnumbered` on every lane and left the defence while the Ancient fell 0.99 -> 0.27 in
-- 30 s. The desire helper's cut is stubbed here by the reading it left (the desire and bot._defendWhy).
local function outnumberedAtAncient(g)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local spot = Fu.AdjustLocationWithOffsetTowardsFountain(g.ancient:GetLocation(), 300)
	local radiant, dire = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
	g.bot._loc = Vector(spot.x, spot.y, 0)
	radiant[2]._loc = Vector(spot.x - 100, spot.y, 0)
	radiant[3]._loc = Vector(-3000, -1000, 0)
	radiant[4]._alive, radiant[5]._alive = false, false
	for i = 1, 5 do
		dire[i]._loc = Vector(g.ancient:GetLocation().x + 200 + 60 * i, g.ancient:GetLocation().y + 200, 0)
	end
	g.bot.GetActiveMode = function()
		return g.Dota.BotMode.DefendTowerMid
	end
	return Fu, spot, radiant, dire
end

T.test("defend think: last stand: a cut bot keeps one base lane (base-not-needed, hg-outnumbered)", function()
	local g = setup()
	outnumberedAtAncient(g)
	g.bot._lastStandAt = Stub.time
	-- A fit bot whose one-hero read (base-floor) the base assignment zeroed.
	g.bot._defendWhy = "base-not-needed"
	T.eq(g.Defend.LastStandHold(g.bot, LANE_MID, 0), 0.965, "its defend mode's base lane: the hold")
	T.ok(string.find(table.concat(Stub.printed, "\n"), "last%-stand%-keep lane=mid was=base%-not%-needed") ~= nil)
	g.bot._defendWhy = "base-not-needed"
	T.eq(g.Defend.LastStandHold(g.bot, LANE_TOP, 0), 0, "only one lane is raised")
	-- Another lane read the last stand within the last second: that lane holds, nothing is raised here.
	g.bot._defendLaneRead = { [LANE_TOP] = { desire = 0.9, at = Stub.time } }
	g.bot._defendWhy = "base-not-needed"
	T.eq(g.Defend.LastStandHold(g.bot, LANE_MID, 0), 0)
	g.bot._defendLaneRead = nil
	-- Readings the last stand leaves alone.
	for _, why in ipairs({ "order", "ping", "roshan-tormentor", "base-assigned-other" }) do
		g.bot._defendWhy = why
		T.eq(g.Defend.LastStandHold(g.bot, LANE_MID, 0), 0, why .. " keeps its reading")
	end
	-- A hurt bot: the high ground's outnumbered cut, the base assignment's zero and the hurt-and-hit release.
	g.bot._lastStandHurt = true
	for _, cut in ipairs({ { "hg-outnumbered", 0.12 }, { "base-not-needed", 0 }, { "low-hp-hit", 0 } }) do
		g.bot._defendWhy = cut[1]
		T.eq(g.Defend.LastStandHold(g.bot, LANE_MID, cut[2]), 0.9, "hurt, " .. cut[1] .. ": the hurt hold (0.90)")
	end
	-- A commit has no hold, but a cut bot is still in the last stand: it reads the last stand's own 0.90 (attack mode
	-- fights it). A kill on the closest enemy, in the bot's reach:
	g.bot._lastStandHurt = nil
	local dire = Stub.teams[TEAM_DIRE]
	for i = 1, 5 do
		Stub.teams[TEAM_RADIANT][i].GetEstimatedDamageToTarget = function()
			return 100
		end
	end
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local spot = Fu.AdjustLocationWithOffsetTowardsFountain(g.ancient:GetLocation(), 300)
	dire[1]._loc, dire[1]._hp = Vector(spot.x + 150, spot.y + 50, 0), 50
	Stub.time = Stub.time + 1
	g.bot._lastStandAt = Stub.time
	T.eq(g.Defend.LastStandPlan(g.bot).step, "commit")
	g.bot._defendWhy = "base-not-needed"
	T.eq(g.Defend.LastStandHold(g.bot, LANE_MID, 0), 0.9, "a kill: 0.90, not zeroed")
	dire[1]._hp = 1000
	-- The Ancient under 40%: all in, fit or hurt.
	g.ancient._hp = 300
	Stub.time = Stub.time + 4
	g.bot._lastStandAt = Stub.time
	T.eq(g.Defend.LastStandPlan(g.bot).why, "ancient-low")
	g.bot._defendWhy = "base-not-needed"
	T.eq(g.Defend.LastStandHold(g.bot, LANE_MID, 0), 0.9, "a low Ancient, fit: 0.90")
	g.bot._lastStandHurt = true
	g.bot._defendWhy = "hg-outnumbered"
	T.eq(g.Defend.LastStandHold(g.bot, LANE_MID, 0.12), 0.9, "a low Ancient, hurt: 0.90")
	-- No last stand stamped: no plan, the cut stays.
	Stub.time = Stub.time + 5
	g.bot._defendWhy = "base-not-needed"
	T.eq(g.Defend.LastStandHold(g.bot, LANE_MID, 0), 0)
end)

T.test("defend think: last stand: a hurt bot holds at the fountain side and chips only while safe", function()
	local g = setup()
	local Fu, spot, _, dire = outnumberedAtAncient(g)
	local hurtSpot = Fu.AdjustLocationWithOffsetTowardsFountain(g.ancient:GetLocation(), 800)
	g.bot._hp = 200
	g.bot._lastStandHurt = true
	local function hurtThink()
		g.bot._lastStandAt = Stub.time + 3
		return think(g)
	end
	-- On the plain hold spot: walk back to the hurt spot.
	local order = hurtThink()
	T.eq(lastStep(), "last-stand")
	T.eq(order[1], "move")
	T.ok(dist(order[2], hurtSpot) <= 50, "to the hurt spot, behind the hold spot")
	T.ok(dist(hurtSpot, spot) >= 450, "further toward the fountain than the hold spot")
	T.ok(string.find(table.concat(Stub.printed, "\n"), "last%-stand%-hurt act=spot") ~= nil)
	-- On the hurt spot with an enemy hero in attack range: chip him.
	g.bot._loc = Vector(hurtSpot.x, hurtSpot.y, 0)
	g.bot.GetAttackRange = function()
		return 600
	end
	dire[1]._loc = Vector(hurtSpot.x + 300, hurtSpot.y + 200, 0)
	order = hurtThink()
	T.eq(order[1], "attack")
	T.eq(order[3], dire[1])
	-- An enemy hero hits it: into the fountain, no hit back.
	g.bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	order = hurtThink()
	T.eq(order[1], "move")
	T.ok(dist(order[2], Fu.GetTeamFountain()) <= 50, "into the fountain")
	T.ok(string.find(table.concat(Stub.printed, "\n"), "last%-stand%-hurt act=fountain") ~= nil)
end)

-- Game 240, t=3407-3439 (#294; maintainer 2026-12-24 on #553: the hold goes above the attack desire): Bloodseeker's Valve
-- attack mode read 1.08-1.42 over the 0.965 hold, and he went from 0.99 to 0.57 HP in 5 s.
T.test("defend think: last stand: the hold goes above an attack mode that reads higher", function()
	local g = setup()
	outnumberedAtAncient(g)
	local function hold(why, desire)
		g.bot._lastStandAt = Stub.time
		g.bot._defendWhy = why
		return g.Defend.LastStandHold(g.bot, LANE_MID, desire)
	end
	T.eq(hold("ancient-last-stand", 0.9), 0.965, "attack mode not read: the plain hold")
	-- Attack mode is the active mode at 1.08.
	g.bot.GetActiveMode = function()
		return g.Dota.BotMode.Attack
	end
	g.bot.GetActiveModeDesire = function()
		return 1.08
	end
	T.eq(hold("ancient-last-stand", 0.9), 1.5, "above Valve's 1.08: the outpost holds' 1.50")
	T.ok(
		string.find(table.concat(Stub.printed, "\n"), "last%-stand%-over%-attack lane=mid desire=1%.50 attack=1%.08")
			~= nil
	)
	-- The defend mode runs now, so attack mode is not read: the raise stays.
	g.bot.GetActiveMode = function()
		return g.Dota.BotMode.DefendTowerMid
	end
	Stub.time = Stub.time + 1
	T.eq(hold("ancient-last-stand", 0.9), 1.5, "kept while the hold lasts")
	T.eq(hold("base-not-needed", 0), 1.5, "a cut bot on its base lane: the raised hold too")
	-- A retreat override of this think (the 1.25 over-evasive) stays above it.
	g.bot._retreatDesireNow, g.bot._retreatDesireAt = 1.25, Stub.time
	T.near(hold("ancient-last-stand", 0.9), 1.24, 1e-9, "under a retreat override")
	g.bot._retreatDesireNow = 0.98
	T.eq(hold("ancient-last-stand", 0.9), 1.5, "the 0.98 retreats: attack beat them too")
	g.bot._retreatDesireNow = nil
	-- A human's forced order: no raise, its 0.97 outbids the plain hold.
	local HumanOrders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local capForOrder = HumanOrders.CapForOrder
	HumanOrders.CapForOrder = function()
		return 0.96
	end
	T.eq(hold("ancient-last-stand", 0.9), 0.965, "a forced order: the plain hold")
	HumanOrders.CapForOrder = capForOrder
	-- Hurt: the hurt hold (0.90), under the retreats.
	g.bot._lastStandHurt = true
	T.eq(hold("ancient-last-stand", 0.9), 0.9, "hurt: no raise")
	g.bot._lastStandHurt = nil
	-- No hold asked for OVER_ATTACK_GAP seconds: the record ends.
	Stub.time = Stub.time + 6
	T.eq(hold("ancient-last-stand", 0.9), 0.965, "a new hold: the plain hold until attack reads higher again")
end)
