-- #294, game 122 39:42-39:55: Huskar met the mega wave ~1200 out from the top rim and fought it alone while Templar
-- Assassin, Lone Druid and the bear stood on the rim spot (`hg-spot wave=0`): only creeps within the step-down (1600)
-- of the rim were its wave. A creep of the rim's lane that fights one of our heroes up to 2000 out now widens the
-- wave (DefendLaneRules.InAllyFightBand / RimWaveRadius / InRimWave), and the rim's bots join (`why=ally-fighting`).
local T = ...
local Stub = T.stub

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
end

T.test("rim wave: the fight band is past the step-down and within 2000", function()
	local R = rules()
	T.eq(R.InAllyFightBand(1200), false, "inside the step-down: counted anyway")
	T.eq(R.InAllyFightBand(1600), false, "at the step-down")
	-- Game 122: Huskar ~1200 from the rim, the creeps on him ~1600-1750 out.
	T.eq(R.InAllyFightBand(1700), true, "the wave on Huskar")
	T.eq(R.InAllyFightBand(2000), true, "at the edge")
	T.eq(R.InAllyFightBand(2300), false, "too far down the lane")
	T.eq(R.InAllyFightBand(nil), false, "no distance")
end)

T.test("rim wave: the radius widens while an ally fights and holds 2s after", function()
	local R = rules()
	local radius, widened = R.RimWaveRadius(false, nil, 100)
	T.eq(radius, 1600, "no fight: the step-down")
	T.eq(widened, false)
	radius, widened = R.RimWaveRadius(true, 100, 100)
	T.eq(radius, 2000, "an ally fights the wave")
	T.eq(widened, true)
	T.eq((R.RimWaveRadius(false, 100, 101.5)), 2000, "held 1.5s after the last read (a swing gap)")
	T.eq((R.RimWaveRadius(false, 100, 102.5)), 1600, "over after 2.5s")
end)

T.test("rim wave: which creeps are the rim's wave", function()
	local R = rules()
	local inWave, widened = R.InRimWave(false, 1700, 1600)
	T.eq(inWave, false, "game 122: 1700 out, nobody fighting it -> wave=0")
	inWave, widened = R.InRimWave(false, 1700, 2000)
	T.eq(inWave, true, "game 122: 1700 out with Huskar fighting it")
	T.eq(widened, true, "counted only by the widening: why=ally-fighting")
	inWave, widened = R.InRimWave(false, 900, 2000)
	T.eq(inWave, true, "on the ramp")
	T.eq(widened, false, "on the ramp: the rim's own wave")
	T.eq((R.InRimWave(false, 2300, 2000)), false, "past the widened radius")
	T.eq((R.InRimWave(true, nil, 1600)), true, "a base creep")
end)

-- The defend Think end to end (setup as in tests/test_defend_think.lua): Radiant, mid down to the T4s, the rim where
-- the mid T3 stood.
local ANCIENT = { x = -5500, y = -5000 }
local MID_T3 = { x = -4000, y = -3500 }

local function building(name, loc)
	local unit = Stub.newUnit({ name = name, team = TEAM_RADIANT, loc = Vector(loc.x, loc.y, 0), hero = false })
	unit.IsBuilding = function()
		return true
	end
	return unit
end

local function setup()
	local bot = Stub.reset({ hero = "npc_dota_hero_juggernaut", team = TEAM_RADIANT, time = 2500 })
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	Stub.ancients[TEAM_RADIANT] = building("npc_dota_goodguys_fort", ANCIENT)
	local towers = Stub.towers[TEAM_RADIANT]
	towers[Dota.Tower.Mid3] = building("npc_dota_goodguys_tower3_mid", MID_T3)
	towers[Dota.Tower.Top3] = building("npc_dota_goodguys_tower3_top", { x = -6600, y = -1800 })
	towers[Dota.Tower.Bot3] = building("npc_dota_goodguys_tower3_bot", { x = -3800, y = -6100 })
	towers[Dota.Tower.Base1] = building("npc_dota_goodguys_tower4", { x = -5000, y = -4700 })
	towers[Dota.Tower.Base2] = building("npc_dota_goodguys_tower4", { x = -5300, y = -4400 })
	_G.GetBarracks = function()
		return nil
	end
	local creeps = {}
	local listAll = GetUnitList
	_G.GetUnitList = function(listType)
		if listType == UNIT_LIST_ENEMY_CREEPS then
			return creeps
		end
		return listAll(listType)
	end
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
	return { bot = bot, Defend = Defend, Dota = Dota, orders = orders, towers = towers, creeps = creeps }
end

local function think(g, seconds)
	Stub.time = Stub.time + seconds
	local before = #g.orders
	g.Defend.DefendThink(g.bot, LANE_MID)
	T.eq(#g.orders, before + 1, "one order per think")
	return g.orders[#g.orders]
end

local function printedSince(from, pattern)
	for i = from + 1, #Stub.printed do
		if string.find(Stub.printed[i], pattern) then
			return Stub.printed[i]
		end
	end
	return nil
end

-- One enemy hero in the fog for ageSecs (his sighting by the enemy base, out of every other read): with him unknown
-- the rim keeps the step-down limit (DefendLaneRules.RimClearHeroes, #294 game 231).
local function fogHero(ageSecs)
	local fogged = Stub.teams[TEAM_DIRE][1]:GetPlayerID()
	local lastSeen = GetHeroLastSeenInfo
	_G.GetHeroLastSeenInfo = function(pid)
		local info = lastSeen(pid)
		if pid == fogged and info ~= nil and info[1] ~= nil then
			info[1].time_since_seen = ageSecs
		end
		return info
	end
end

T.test("rim wave: game 122, the rim's bots join an ally fighting the wave past the step-down", function()
	local g = setup()
	-- Game 122 had enemy heroes unaccounted for: the step-down limit holds, so only the ally's fight widens the wave.
	fogHero(30)
	think(g, 3) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	-- The rim: the T3 spot, 250 toward the Ancient. The wave ~1800 out from it; Templar Assassin on the rim.
	local rim = { x = MID_T3.x - 250 / math.sqrt(2), y = MID_T3.y - 250 / math.sqrt(2) }
	g.bot._loc = Vector(rim.x - 100, rim.y - 100, 0)
	local creep = Stub.newUnit({
		name = "npc_dota_creep_badguys_melee_upgraded",
		team = TEAM_DIRE,
		loc = Vector(rim.x + 1270, rim.y + 1270, 0),
	})
	g.creeps[#g.creeps + 1] = creep
	-- Huskar's place: an ally ~1200 out, next to the wave.
	local ally = Stub.teams[TEAM_RADIANT][2]
	ally._loc = Vector(rim.x + 1150, rim.y + 1150, 0)

	local order = think(g, 3)
	T.ok(order[1] ~= "attack", "nobody fighting it: the bot holds the rim (" .. tostring(order[1]) .. ")")

	-- The creep hits the ally: the bot walks out and hits it.
	creep.GetAttackTarget = function()
		return ally
	end
	local mark = #Stub.printed
	order = think(g, 3)
	T.eq(order[1], "attack", "joins the fight")
	T.eq(order[3], creep, "the wave creep on the ally")
	local line = printedSince(mark, "hg%-step step=hg%-wave")
	T.ok(line ~= nil and string.find(line, "why=ally%-fighting") ~= nil, "logs why=ally-fighting: " .. tostring(line))
	T.ok(line ~= nil and string.find(line, "ally=%S+ rimDist=%d+") ~= nil, "logs ally= rimDist=: " .. tostring(line))

	-- A swing gap (no attack target for a moment): the fight still counts for 2s.
	creep.GetAttackTarget = function()
		return nil
	end
	order = think(g, 1)
	T.eq(order[3], creep, "held through a swing gap")
	order = think(g, 3)
	T.ok(order[1] ~= "attack", "the fight is over: back to the rim")

	-- The ally hits the creep (the creep's own target elsewhere): the same.
	ally.GetAttackTarget = function()
		return creep
	end
	order = think(g, 3)
	T.eq(order[3], creep, "the ally hits the wave")

	-- Too far down the lane (2300 out): not the rim's wave even with the ally on it.
	creep._loc = Vector(rim.x + 1630, rim.y + 1630, 0)
	ally._loc = Vector(rim.x + 1500, rim.y + 1500, 0)
	order = think(g, 3)
	T.ok(order[1] ~= "attack", "2300 out: the bot holds the rim")
end)

-- #294, live game 213 39:25: `hg-step step=hg-wave ... wave=1 heroes=0 target=warlock_minor_imp` walked Bloodseeker,
-- Primal Beast and Techies down off the top rim to Warlock's imp, with `base-assign lane=top ... heroesSeen=4
-- heroEta=8`; Bloodseeker died outside the T3. The rim's wave is lane creeps only (DefendLaneRules.IsLaneCreepName),
-- and a step down waits while the heroes with the wave are not fewer than us (DefendLaneRules.RimWaveStepDown).
T.test("rim wave: lane creeps are the wave, summons are not", function()
	local R = rules()
	T.eq(R.IsLaneCreepName("npc_dota_creep_badguys_melee"), true)
	T.eq(R.IsLaneCreepName("npc_dota_creep_badguys_ranged_upgraded"), true)
	T.eq(R.IsLaneCreepName("npc_dota_creep_goodguys_melee_upgraded_mega"), true)
	T.eq(R.IsLaneCreepName("npc_dota_badguys_siege"), true, "siege has no creep_ in its name")
	T.eq(R.IsLaneCreepName("npc_dota_goodguys_siege_upgraded"), true)
	T.eq(R.IsLaneCreepName("npc_dota_warlock_minor_imp"), false, "game 213: Warlock's imp")
	T.eq(R.IsLaneCreepName("npc_dota_furion_treant"), false)
	T.eq(R.IsLaneCreepName("npc_dota_lycan_wolf1"), false)
	T.eq(R.IsLaneCreepName("npc_dota_neutral_kobold"), false)
	T.eq(R.IsLaneCreepName(nil), false)
end)

T.test("rim wave: no step down to a wave the enemy heroes walk up with unless we are more", function()
	local R = rules()
	-- Game 213 t=2365: four on the way up top (heroEta 8), three bots at the rim, the wave ~1000 out.
	local ok, heroes = R.RimWaveStepDown({ rimDist = 1000, heroesByWave = 0, heroesOnWay = 4, heroEta = 8, allies = 3 })
	T.eq(ok, false, "game 213: 3 against 4")
	T.eq(heroes, 4)
	T.eq((R.RimWaveStepDown({ rimDist = 1000, heroesOnWay = 4, heroEta = 8, allies = 4 })), false, "even: wait")
	T.eq((R.RimWaveStepDown({ rimDist = 1000, heroesOnWay = 4, heroEta = 8, allies = 5 })), true, "five: go")
	T.eq((R.RimWaveStepDown({ rimDist = 1000, heroesOnWay = 4, heroEta = 25, allies = 1 })), true, "far: go")
	T.eq((R.RimWaveStepDown({ rimDist = 1000, heroesOnWay = 4, allies = 1 })), false, "no eta: counts as near")
	T.eq((R.RimWaveStepDown({ rimDist = 1000, heroesByWave = 1, allies = 1 })), false, "one by the wave, alone")
	T.eq((R.RimWaveStepDown({ rimDist = 1000, heroesByWave = 1, allies = 2 })), true, "two against one")
	T.eq((R.RimWaveStepDown({ rimDist = 1000, heroesByWave = 0, heroesOnWay = 0, allies = 1 })), true, "no heroes")
	T.eq((R.RimWaveStepDown({ rimDist = 500, heroesOnWay = 4, heroEta = 8, allies = 1 })), true, "on the rim")
	T.eq((R.RimWaveStepDown({ rimDist = nil, heroesOnWay = 4, allies = 1 })), true, "a base creep")
end)

-- The rim spot of setup(): the mid T3 spot, 250 toward the Ancient. dir: out along the mid lane.
local function rimOut(out)
	local rim = { x = MID_T3.x - 250 / math.sqrt(2), y = MID_T3.y - 250 / math.sqrt(2) }
	return Vector(rim.x + out / math.sqrt(2), rim.y + out / math.sqrt(2), 0), rim
end

T.test("rim wave: game 213, the rim's bots do not walk down to a summon", function()
	local g = setup()
	think(g, 3) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	local _, rim = rimOut(0)
	g.bot._loc = Vector(rim.x - 100, rim.y - 100, 0)
	-- 1300 out: past the zone's front (HG_ZONE_FRONT), inside the step-down.
	local imp = Stub.newUnit({ name = "npc_dota_warlock_minor_imp", team = TEAM_DIRE, loc = rimOut(1300) })
	g.creeps[#g.creeps + 1] = imp
	local mark = #Stub.printed
	local order = think(g, 3)
	T.ok(order[1] ~= "attack", "the imp alone: the bot holds the rim (" .. tostring(order[1]) .. ")")
	local line = printedSince(mark, "hg%-wave%-skip")
	T.ok(line ~= nil and string.find(line, "why=summon", 1, true) ~= nil, "logs why=summon: " .. tostring(line))
	-- A lane creep next to it: the wave, and the target.
	local creep = Stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, loc = rimOut(1250) })
	g.creeps[#g.creeps + 1] = creep
	order = think(g, 3)
	T.eq(order[1], "attack", "a lane creep: the bot meets the wave")
	T.eq(order[3], creep, "the lane creep, not the imp")
end)

T.test("rim wave: game 213, no step down with the enemy heroes behind the wave, even when 'stronger'", function()
	local g = setup()
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.WeAreStronger = function()
		return true
	end
	think(g, 3) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	local _, rim = rimOut(0)
	g.bot._loc = Vector(rim.x - 100, rim.y - 100, 0)
	local creep = Stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, loc = rimOut(1300) })
	g.creeps[#g.creeps + 1] = creep
	-- An enemy hero 1300 behind the creep (2600 from the rim: not at the rim; out of the old 1200 read).
	Stub.teams[TEAM_DIRE][1]._loc = rimOut(2600)
	-- Our other four far off (the stub puts them by our Ancient, within 2500 of the rim).
	for _, ally in ipairs(Stub.teams[TEAM_RADIANT]) do
		if ally ~= g.bot then
			ally._loc = Vector(-6000, 3000, 0)
		end
	end
	local mark = #Stub.printed
	local order = think(g, 3)
	T.ok(order[1] ~= "attack", "alone against the hero behind the wave: the bot holds the rim")
	local line = printedSince(mark, "hg%-wave%-skip")
	T.ok(
		line ~= nil and string.find(line, "why=heroes-behind", 1, true) ~= nil,
		"logs heroes-behind: " .. tostring(line)
	)
	T.ok(line ~= nil and string.find(line, "heroes=1 allies=1", 1, true) ~= nil, "the count: " .. tostring(line))
	-- An ally on the rim: two against one, the bot meets the wave.
	Stub.teams[TEAM_RADIANT][2]._loc = Vector(rim.x - 50, rim.y - 150, 0)
	order = think(g, 3)
	T.eq(order[1], "attack", "two against one: the bot meets the wave")
	T.eq(order[3], creep)
end)

-- #294 item 44, game 245 t=2011-2013: Io and Techies, ~4000 from the top rim, read heroes=4 allies=4 (each counted
-- itself), then fewer heroes were in sight and both stepped down into them.
T.test("rim wave: game 245, an outnumbered read holds 5s and a far bot is no rim ally", function()
	local R = rules()
	local hold = { heroes = 4, at = 2012 }
	local function step(now, allies, onWay)
		return R.RimWaveStepDown({
			rimDist = 1208,
			heroesOnWay = onWay,
			heroEta = 7,
			allies = allies,
			hold = hold,
			now = now,
		})
	end
	local ok, heroes, held = step(2013, 3, 2)
	T.eq(ok, false, "two in sight a second later: held")
	T.eq(heroes, 4)
	T.eq(held, true)
	T.eq((step(2013, 5, 2)), true, "more of ours than the held count: go")
	T.eq((step(2017, 3, 2)), true, "5s later: go")
	T.eq(select(3, step(2013, 3, 3)), false, "outnumbered now is not a held read")
	T.eq((R.RimWaveStepDown({ rimDist = 500, allies = 1, hold = hold, now = 2013 })), true, "on the rim")
	T.eq(R.RimStepAllies(4, 4340, 2500), 3, "Io 4340 out")
	T.eq(R.RimStepAllies(4, 900, 2500), 4, "at the rim")
end)

T.test("rim wave: game 245, the heroes out of sight for a second do not reopen the step down", function()
	local g = setup()
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.WeAreStronger = function()
		return true
	end
	think(g, 3) -- the T3 seen standing
	g.towers[g.Dota.Tower.Mid3]._alive = false
	local _, rim = rimOut(0)
	g.bot._loc = Vector(rim.x - 100, rim.y - 100, 0)
	local creep = Stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, loc = rimOut(1300) })
	g.creeps[#g.creeps + 1] = creep
	local dire = Stub.teams[TEAM_DIRE][1]
	dire._loc = rimOut(2600)
	for _, ally in ipairs(Stub.teams[TEAM_RADIANT]) do
		if ally ~= g.bot then
			ally._loc = Vector(-6000, 3000, 0)
		end
	end
	T.ok(think(g, 3)[1] ~= "attack", "alone against the hero behind the wave: holds")
	dire._loc = Vector(6000, 6000, 0)
	local mark = #Stub.printed
	T.ok(think(g, 2)[1] ~= "attack", "2s after he left sight: still holds")
	T.ok(printedSince(mark, "hg%-wave%-skip why=heroes%-held") ~= nil, "logs heroes-held")
	local order = think(g, 6)
	T.eq(order[1], "attack", "the hold is over: meets the wave")
	T.eq(order[3], creep)
end)

-- #294, game 231 32:52-33:13 (maintainer: "io and primal beast do not clear creep wave in front of mid t3"): Primal
-- Beast and Io stood on the mid rim behind the standing T3 with `hg-step step=hg-spot ... wave=0` while the rim read
-- `base-assign lane=mid wave=11 atRim=0 ... nextEta=5..8` (the wave 1600-2600 out) and all five enemy heroes were seen
-- on the top lane. With no enemy hero able to be near, the rim's wave reaches RIM_CLEAR_RADIUS
-- (DefendLaneRules.RimClearHeroes / RimClearRadius / RimOutWhy).
T.test("rim wave: game 231, which enemy heroes keep the step-down limit", function()
	local R = rules()
	local rim = { x = -4822, y = -4316 }
	-- Game 231: the five seen on the top lane, 6000+ from the mid rim, a few seconds ago.
	local top = {
		{ x = -6500, y = 2500, age = 0 },
		{ x = -6300, y = 2200, age = 1 },
		{ x = -6700, y = 2800, age = 2 },
		{ x = -6000, y = 3000, age = 0 },
		{ x = -6400, y = 2000, age = 3 },
	}
	T.eq(R.RimClearHeroes(top, rim, 5), 0, "game 231: all five far, seen")
	T.eq(R.RimClearHeroes(top, rim, nil), 0, "alive defaults to the sightings")
	T.eq(R.RimClearHeroes({ { x = rim.x + 3000, y = rim.y + 2000, age = 0 } }, rim, 1), 1, "one seen ~3600 out")
	T.eq(R.RimClearHeroes({ { x = rim.x + 5000, y = rim.y, age = 0 } }, rim, 1), 0, "one seen 5000 out")
	T.eq(R.RimClearHeroes({ { x = rim.x + 5000, y = rim.y, age = 4 } }, rim, 1), 1, "5000 out 4s ago: may be 3800 now")
	T.eq(R.RimClearHeroes({ { x = rim.x + 9000, y = rim.y, age = 20 } }, rim, 1), 1, "in the fog for 20s")
	T.eq(R.RimClearHeroes({ { x = rim.x + 9000, y = rim.y } }, rim, 1), 1, "no age: unknown")
	T.eq(R.RimClearHeroes({ top[1], top[2], top[3], top[4] }, rim, 5), 1, "an alive hero with no sighting")
	T.eq(R.RimClearHeroes({}, rim, 0), 0, "all dead")
end)

-- #294 item 50 (games 276-283): the clear went off, on and off again within 10s (game 278 t=3138-3147). Off, it turns
-- on only when no hero could be near within CLEAR_ON_AHEAD more seconds; on, it stays on as before.
T.test("rim wave: item 50, the clear turns on with a margin and stays on as before", function()
	local R = rules()
	local rim = { x = -4822, y = -4316 }
	local top = {
		{ x = -6500, y = 2500, age = 0 },
		{ x = -6300, y = 2200, age = 1 },
		{ x = -6700, y = 2800, age = 2 },
		{ x = -6000, y = 3000, age = 0 },
		{ x = -6400, y = 2000, age = 3 },
	}
	T.eq(R.RimClearRead(top, rim, 5, false), 0, "game 231 still turns the clear on")
	local edge = { { x = rim.x + 5000, y = rim.y, age = 0 } }
	T.eq(R.RimClearHeroes(edge, rim, 1), 0, "seen 5000 out: far now")
	T.eq(R.RimClearRead(edge, rim, 1, false), 1, "off: 5000 out may be near within the margin, the clear stays off")
	T.eq(R.RimClearRead(edge, rim, 1, true), 0, "on: it stays on while he can't be near now")
	local far = { { x = rim.x + 6000, y = rim.y, age = 0 } }
	T.eq(R.RimClearRead(far, rim, 1, false), 0, "6000 out: past the margin, on")
	T.eq(R.RimClearRead({ { x = rim.x + 5000, y = rim.y, age = 4 } }, rim, 1, true), 1, "on: off once he may be near")
	T.eq(R.RimClearRead({}, rim, 0, false), 0, "all dead")
	-- The rim-clear line's why=: what keeps the clear off.
	T.eq(R.RimClearWhy({ { x = rim.x + 3000, y = rim.y, age = 0 } }, rim, 1, 0), "fresh", "seen near now")
	-- Item 81: a sighting 2-4s old is a new one that reached the read late ("recent"), apart from a long fog one.
	T.eq(R.RimClearWhy({ { x = rim.x + 5000, y = rim.y, age = 4 } }, rim, 1, 0), "recent", "seen 4s ago, grown near")
	T.eq(R.RimClearWhy({ { x = rim.x + 6000, y = rim.y, age = 8 } }, rim, 1, 0), "aged", "a fog sighting grown near")
	T.eq(R.RimClearWhy(edge, rim, 1, R.CLEAR_ON_AHEAD), "fresh", "near only with the margin, seen now")
	T.eq(R.RimClearWhy(far, rim, 2, 0), "unseen", "an alive hero with no sighting")
	T.eq(R.RimClearWhy(far, rim, 1, 0), nil, "on")
	-- The youngest sighting that keeps it off: its age and distance.
	local why, age, dist =
		R.RimClearWhy({ { x = rim.x + 6000, y = rim.y, age = 8 }, { x = rim.x + 3000, y = rim.y, age = 2 } }, rim, 2, 0)
	T.eq(why, "recent", "the youngest names it")
	T.eq(age, 2, "its age")
	T.near(dist, 3000, 1, "its distance")
end)

-- #294 item 81, headless game 287 (build e902e4e): `rim-clear act=off was=on lastFor=2..3 why=aged` at t=3235 (mid),
-- 3946 and 4141 (all three Dire rims), each 0-2s after a Radiant respawn (`[SHy-FIGHT] t=3234 radiant own-respawn
-- techies lvl=19 api=70`, Wisp 3946, Techies 4140). The engine keeps a dead hero's last sighting (where he died) and
-- its age grows while he is dead, so after the respawn it counted near every rim. The log has no sighting coordinates:
-- the death spot here is made up (the Radiant jungle), the ages are the game's.
T.test("rim wave: item 81, a respawned hero stands at his fountain", function()
	local R = rules()
	-- Dire rims (any three spots on the Dire high ground) and the Radiant fountain (map_info.lua).
	local rims = { { x = 3500, y = 5800 }, { x = 4300, y = 3800 }, { x = 6200, y = 3000 } }
	local fountain = { x = -6619, y = -6336 }
	local deathSpot = { x = -2000, y = -1500 }
	-- Techies died 72s ago (70s respawn), back 2s ago: the engine's sighting is the death spot, 72s old.
	local stale = { x = deathSpot.x, y = deathSpot.y, age = 72 }
	for i, rim in ipairs(rims) do
		T.eq(R.RimClearHeroes({ stale }, rim, 1), 1, "game 287: the stale death sighting is near rim " .. i)
	end
	local moved = R.RimSighting(deathSpot, 72, 2, 70, fountain)
	T.eq(moved.respawn, true, "moved to the fountain")
	T.eq(moved.x, fountain.x)
	T.eq(moved.age, 2, "aged from the respawn")
	for i, rim in ipairs(rims) do
		T.eq(R.RimClearHeroes({ moved }, rim, 1), 0, "at his fountain 2s after the respawn: far from rim " .. i)
		T.eq(R.RimClearRead({ moved }, rim, 1, true), 0, "the clear stays on at rim " .. i)
	end
	T.eq(R.RimClearHeroes({ R.RimSighting(deathSpot, 72, 0, 70, fountain) }, rims[2], 1), 0, "just back")
	-- Seen since the respawn: the real sighting wins.
	local seenAfter = R.RimSighting({ x = 3000, y = 3000 }, 1, 20, 70, fountain)
	T.eq(seenAfter.respawn, nil, "seen after the respawn")
	T.eq(seenAfter.x, 3000)
	T.eq(seenAfter.age, 1)
	-- A short death (an Aegis, 5s) keeps the sighting: he came back where he fell.
	local aegis = R.RimSighting(deathSpot, 9, 3, 5, fountain)
	T.eq(aegis.respawn, nil, "an Aegis death keeps the sighting")
	T.eq(aegis.age, 9)
	-- No respawn known: as before.
	local none = R.RimSighting(deathSpot, 72, nil, nil, fountain)
	T.eq(none.respawn, nil, "no respawn known")
	T.eq(none.age, 72)
	-- An unknown death length counts as a respawn.
	T.eq(R.RimSighting(deathSpot, 72, 2, nil, fountain).respawn, true, "death length unknown")
end)

T.test("rim wave: game 231, the clear radius and the walk's reason", function()
	local R = rules()
	local radius, on = R.RimClearRadius(1600, 0)
	T.eq(radius, 2600, "no hero can be near: HIGH_GROUND_RADIUS, the base-assign wave radius")
	T.eq(on, true)
	radius, on = R.RimClearRadius(1600, 1)
	T.eq(radius, 1600, "a hero may be near: the step-down")
	T.eq(on, false)
	T.eq((R.RimClearRadius(1600, nil)), 1600, "no rim read: the step-down")
	T.eq((R.RimClearRadius(2000, 0)), 2600, "an ally fight and clear: the larger")
	T.eq((R.RimClearRadius(2000, 2)), 2000, "an ally fight only")
	T.eq(R.RimOutWhy(1200, true, true), nil, "inside the step-down")
	T.eq(R.RimOutWhy(1800, true, false), "ally-fighting")
	T.eq(R.RimOutWhy(1800, true, true), "ally-fighting", "the fight band wins")
	T.eq(R.RimOutWhy(2300, true, true), "wave-out", "past the fight band")
	T.eq(R.RimOutWhy(1800, false, true), "wave-out")
	T.eq(R.RimOutWhy(1800, false, false), nil)
	T.eq(R.RimOutWhy(nil, false, true), nil)
end)

T.test("rim wave: game 231, the rim's bot clears the wave past the step-down with no enemy hero near", function()
	local g = setup()
	-- The mid T3 stands (tier 3, the rim 250 behind it); the bot on the rim; the stub's enemy heroes by their base.
	local _, rim = rimOut(0)
	g.bot._loc = Vector(rim.x - 100, rim.y - 100, 0)
	-- 2000 out from the rim: past the step-down and the zone's front, inside HIGH_GROUND_RADIUS.
	local creep = Stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, loc = rimOut(2000) })
	g.creeps[#g.creeps + 1] = creep
	local mark = #Stub.printed
	local order = think(g, 3)
	T.eq(order[1], "attack", "meets the wave")
	T.eq(order[3], creep)
	local line = printedSince(mark, "hg%-step step=hg%-wave")
	T.ok(line ~= nil and string.find(line, "why=wave-out", 1, true) ~= nil, "logs why=wave-out: " .. tostring(line))
	T.ok(line ~= nil and string.find(line, "tier=3", 1, true) ~= nil, "the T3 stands: " .. tostring(line))
	T.ok(line ~= nil and string.find(line, "rimDist=%d+") ~= nil, "logs rimDist=: " .. tostring(line))
	T.ok(
		line ~= nil and string.find(line, "clear=on waveOut=1", 1, true) ~= nil,
		"logs clear=on waveOut=1: " .. tostring(line)
	)
	-- 2900 out: past the clear radius too; the bot holds the rim.
	creep._loc = rimOut(2900)
	order = think(g, 3)
	T.ok(order[1] ~= "attack", "2900 out: holds the rim (" .. tostring(order[1]) .. ")")
end)

T.test("rim wave: game 231, an enemy hero in the fog keeps the step-down limit", function()
	local g = setup()
	fogHero(30)
	local _, rim = rimOut(0)
	g.bot._loc = Vector(rim.x - 100, rim.y - 100, 0)
	g.creeps[#g.creeps + 1] =
		Stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, loc = rimOut(2000) })
	local mark = #Stub.printed
	local order = think(g, 3)
	T.ok(order[1] ~= "attack", "one hero unknown: the bot holds the rim (" .. tostring(order[1]) .. ")")
	local line = printedSince(mark, "hg%-step step=hg%-spot")
	T.ok(
		line ~= nil and string.find(line, "clear=off clearHeroes=1", 1, true) ~= nil,
		"logs clear=off clearHeroes=1: " .. tostring(line)
	)
end)
