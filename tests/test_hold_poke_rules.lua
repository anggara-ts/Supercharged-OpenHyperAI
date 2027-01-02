-- bots/lib/systems/hold_poke_rules.lua and bots/lib/data/hold_poke_spells.lua (#380): a bot holding behind its own
-- tower pokes a bigger pushing group with a long-range area spell. Spell numbers are from the 7.42 game files
-- (scripts/npc/heroes/npc_dota_hero_<name>.txt), as in the data file's comments.
local T = ...
local Stub = T.stub

local HERO_ABILITIES = assert(loadstring(T.read("tests/data/hero_abilities.lua"), "hero_abilities"))()

local function rules()
	Stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/hold_poke_rules")
end

local function spells()
	Stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/data/hold_poke_spells")
end

local function p(x, y)
	return { x = x, y = y }
end

-- A Radiant tower at (0, 0); the bot holds 700 behind it at (-700, 0); the enemy group pushes from +x.
local BOT = p(-700, 0)

T.test("data: every listed spell is its hero's ability, with a known aim and the keys its aim needs", function()
	local data = spells()
	local count = 0
	for hero, list in pairs(data) do
		local own = {}
		for _, entry in ipairs(HERO_ABILITIES[hero] or {}) do
			own[(string.match(entry, "^[^|]+"))] = true
		end
		T.ok(HERO_ABILITIES[hero] ~= nil, hero .. " is not a hero in tests/data/hero_abilities.lua")
		for _, spell in ipairs(list) do
			count = count + 1
			T.ok(own[spell.name], spell.name .. " is not an ability of " .. hero)
			T.ok(
				spell.aim == "circle" or spell.aim == "line" or spell.aim == "point-line",
				spell.name .. ": aim " .. tostring(spell.aim)
			)
			if spell.aim == "circle" then
				T.ok(type(spell.radius) == "string", spell.name .. ": a circle needs a radius key")
			else
				T.ok(type(spell.width) == "string", spell.name .. ": a line needs a width key")
			end
			if spell.release ~= nil then
				T.ok(own[spell.release], spell.release .. " is not an ability of " .. hero)
				T.ok(spell.channel == true, spell.name .. ": a release only ends a channel")
			end
		end
	end
	T.ok(count >= 6, "the maintainer's six examples at least")
end)

T.test("data: the maintainer's six examples are in the list (#380)", function()
	local data = spells()
	local listed = {}
	for _, list in pairs(data) do
		for _, spell in ipairs(list) do
			listed[spell.name] = spell
		end
	end
	for _, name in ipairs({
		"keeper_of_the_light_illuminate",
		"earthshaker_fissure",
		"queenofpain_sonic_wave",
		"dark_willow_bramble_maze",
		"sniper_shrapnel",
		"death_prophet_carrion_swarm",
	}) do
		T.ok(listed[name] ~= nil, name .. " listed")
	end
	T.eq(listed.queenofpain_sonic_wave.ult, true, "Sonic Wave is an ultimate")
	T.eq(listed.keeper_of_the_light_illuminate.channel, true, "Illuminate is channelled")
	T.eq(listed.keeper_of_the_light_illuminate.release, "keeper_of_the_light_illuminate_end", "Illuminate release")
end)

T.test("trigger: holds behind the tower, outnumbered, in a defend mode", function()
	local R = rules()
	local base = {
		defending = true,
		enemies = 3,
		allies = 1,
		botToEnemies = 1100,
		towerToEnemies = 400,
	}
	T.eq((R.Trigger(base)), true, "defend, 1 vs 3, behind")
	local function with(changes)
		local s = {}
		for k, v in pairs(base) do
			s[k] = v
		end
		for k, v in pairs(changes) do
			s[k] = v
		end
		return s
	end
	T.eq(select(2, R.Trigger(with({ retreating = true }))), "retreat", "never in retreat")
	T.eq(select(2, R.Trigger(with({ defending = false }))), "mode", "not defending, tower not hit")
	T.eq((R.Trigger(with({ defending = false, nearTower = true, towerHit = true }))), true, "holding at a hit tower")
	T.eq(select(2, R.Trigger(with({ enemies = 1 }))), "few-heroes", "one hero")
	T.eq(select(2, R.Trigger(with({ allies = 3 }))), "not-outnumbered", "3 vs 3: the fight logic, not a poke")
	T.eq((R.Trigger(with({ allies = 3, teamHold = true }))), true, "3 vs 3, and the team holds for strength (#466)")
	T.eq(select(2, R.Trigger(with({ teamHold = true, enemies = 1 }))), "few-heroes", "still two heroes at least")
	T.eq(R.TeamHold(100, 100.5), true)
	T.eq(R.TeamHold(100, 101.5), false, "the hold is over")
	T.eq(R.TeamHold(nil, 100), false, "no team call")
	T.eq(select(2, R.Trigger(with({ botToEnemies = 300 }))), "in-front", "the bot is nearer the group than the tower")
end)

T.test("clamp: the aim never leaves the cast range (no walk)", function()
	local R = rules()
	local aim = R.Clamp(BOT, p(1300, 0), 700)
	T.near(R.Dist(BOT, aim), 700 - R.CAST_MARGIN, 0.01, "clamped onto the cast range")
	local inside = R.Clamp(BOT, p(-200, 0), 700)
	T.near(inside.x, -200, 0.01, "inside: unchanged")
	T.eq(R.Clamp(BOT, p(0, 0), 0), nil, "no cast range")
end)

T.test("circle: Shrapnel (1800, radius 475) reaches a group at the tower", function()
	local R = rules()
	local group = { p(100, 50), p(250, -100), p(200, 150) }
	local aim, count = R.BestAim({ aim = "circle", castRange = 1800, radius = 475 }, BOT, group)
	T.eq(count, 3, "all three")
	T.ok(R.Dist(BOT, aim) <= 1800, "within the cast range")
end)

T.test("circle: Crystal Nova (700, radius 425) clamps and counts only what the clamped circle covers", function()
	local R = rules()
	-- The group stands 900-1100 from the bot: the circle's centre stops at 675, so it covers up to ~1100.
	local group = { p(200, 0), p(350, 0), p(600, 0) }
	local aim, count = R.BestAim({ aim = "circle", castRange = 700, radius = 425 }, BOT, group)
	T.ok(R.Dist(BOT, aim) <= 700, "within the cast range")
	T.eq(count, 2, "the hero 1300 away is out of reach")
end)

T.test("line: Illuminate (cast 1800, travel 1550, radius 400) counts heroes along the wave", function()
	local R = rules()
	local group = { p(100, 0), p(500, 300), p(900, -350), p(1000, 0) }
	local geo = { aim = "line", castRange = 1800, travel = 1550, width = 400 }
	local aim, count = R.BestAim(geo, BOT, group)
	-- The wave ends 1550 from the bot (x = 850): the heroes at x = 900 and 1000 are past it.
	T.eq(count, 2, "two heroes within the travel")
	T.ok(R.Dist(BOT, aim) <= 1800, "within the cast range")
end)

T.test("line: Sonic Wave (cast 700, travel 900, 100 -> 450) reaches the tower only", function()
	local R = rules()
	local geo = { aim = "line", castRange = 700, travel = 900, width = 100, widthEnd = 450 }
	-- Heroes at the tower's spot (700 from the bot) and just behind it.
	local near = { p(0, 0), p(150, 200) }
	local _, count = R.BestAim(geo, BOT, near)
	T.eq(count, 2, "both within 900, the far one inside the widening wave")
	-- Heroes 300 past the tower (1000 away): out of the wave's 900.
	local far = { p(300, 0), p(350, 100) }
	local _, farCount = R.BestAim(geo, BOT, far)
	T.eq(farCount, 0, "out of reach")
end)

T.test("point-line: Fissure (1600, radius 225) counts to the aim point", function()
	local R = rules()
	local geo = { aim = "point-line", castRange = 1600, width = 225 }
	local group = { p(0, 100), p(400, -100), p(1200, 0) }
	local aim, count = R.BestAim(geo, BOT, group)
	T.eq(count, 2, "the hero 1900 away is past the cast range")
	T.ok(R.Dist(BOT, aim) <= 1600, "within the cast range")
end)

T.test("ultimates need 3 heroes, or the tower under 25%", function()
	local R = rules()
	T.eq(R.HeroesNeeded(false, 1), 2, "basic spell")
	T.eq(R.HeroesNeeded(true, 1), 3, "ultimate, healthy tower")
	T.eq(R.HeroesNeeded(true, 0.2), 2, "ultimate, tower under 25%")
end)

T.test("mana: the most expensive other spell or 30% stays", function()
	local R = rules()
	-- Keeper level 8: 900 max mana, Illuminate 150, Blinding Light 150 kept -> reserve 270 (30%).
	T.eq(R.ManaReserve(900, 150), 270, "30% is the larger")
	T.eq(R.ManaOk(420, 150, 270), true, "exactly the reserve left")
	T.eq(R.ManaOk(400, 150, 270), false, "under the reserve")
	-- A big ultimate kept: QoP's Sonic Wave 550 on a 1200 pool.
	T.eq(R.ManaReserve(1200, 550), 550, "the ultimate is the larger")
end)

T.test("recast: 3s between pokes, and a zone is not stacked on its own spot", function()
	local R = rules()
	T.eq(R.RecastOk(10, nil, p(0, 0), 475, 10), true, "first cast")
	local last = { t = 10, x = 0, y = 0 }
	T.eq(R.RecastOk(11, last, p(2000, 0), 475, 10), false, "Shrapnel charges: not within 3s")
	T.eq(R.RecastOk(14, last, p(100, 0), 475, 10), false, "the zone still covers that spot")
	T.eq(R.RecastOk(14, last, p(1000, 0), 475, 10), true, "a new spot")
	T.eq(R.RecastOk(21, last, p(100, 0), 475, 10), true, "the zone is gone")
	T.eq(R.RecastOk(14, last, p(100, 0), 400, nil), true, "no zone: 3s is enough")
end)

T.test("pick: most heroes, then a basic spell before an ultimate, then the cheaper", function()
	local R = rules()
	local pick = R.Pick({
		{ name = "a", count = 2, needed = 2, ult = false, cost = 100 },
		{ name = "b", count = 3, needed = 3, ult = true, cost = 300 },
	})
	T.eq(pick.name, "b", "more heroes wins")
	pick = R.Pick({
		{ name = "u", count = 3, needed = 3, ult = true, cost = 300 },
		{ name = "s", count = 3, needed = 2, ult = false, cost = 120 },
	})
	T.eq(pick.name, "s", "basic before ultimate")
	pick = R.Pick({
		{ name = "x", count = 2, needed = 2, ult = false, cost = 120 },
		{ name = "y", count = 2, needed = 2, ult = false, cost = 75 },
	})
	T.eq(pick.name, "y", "the cheaper")
	T.eq(R.Pick({ { name = "u", count = 2, needed = 3, ult = true, cost = 1 } }), nil, "under the bar")
end)

T.test("channel: stops when a hero comes within 500 or hits the bot", function()
	local R = rules()
	T.eq((R.ChannelStop(800, false)), false, "far, untouched")
	T.eq(select(2, R.ChannelStop(450, false)), "close", "close")
	T.eq(select(2, R.ChannelStop(900, true)), "hit", "hit")
	T.eq((R.ChannelStop(nil, false)), false, "nobody seen")
end)

T.test("data: a wave speed key only on a channelled line (#381, game 121)", function()
	local data = spells()
	for _, list in pairs(data) do
		for _, spell in ipairs(list) do
			if spell.speed ~= nil then
				T.ok(type(spell.speed) == "string", spell.name .. ": speed is a special-value key")
				T.ok(spell.channel == true and spell.aim == "line", spell.name .. ": speed on a channelled line only")
			end
		end
	end
	local illuminate = data.keeper_of_the_light[1]
	T.eq(illuminate.speed, "speed", "Illuminate's wave speed key (900 in the 7.42 hero file)")
end)

T.test("result: an instant poke is read 2s after the cast", function()
	local R = rules()
	T.eq(R.ResultAt({ t = 10 }), 12, "Shrapnel, Nethertoxin, Bramble Maze")
	T.eq(R.ResultAt({ t = 10, channel = false, travelSeconds = 5 }), 12, "travel counts only for a channel")
	-- Game 253: Blood Rite (cast point 0.3, delay 2.6) was read before it hit and always said hit=0; Torrent 0.4 + 1.6.
	T.near(R.ResultAt({ t = 10, landSeconds = 2.9 }), 13.4, 0.001, "Blood Rite: after it hit")
	T.near(R.ResultAt({ t = 10, landSeconds = 2.0 }), 12.5, 0.001, "Torrent")
	T.eq(R.ResultAt({ t = 10, landSeconds = 1.0 }), 12, "an early hit keeps the 2 s")
end)

T.test("result: the spells that hit after the 2 s read name their delay", function()
	rules()
	local list = require(GetScriptDirectory() .. "/lib/data/hold_poke_spells")
	T.eq(list.bloodseeker[1].delay, "delay", "Blood Rite")
	T.eq(list.kunkka[1].delay, "delay", "Torrent")
end)

T.test("result: a channelled Illuminate is read after the channel and the wave (game 121)", function()
	local R = rules()
	-- 7.42 hero file: AbilityChannelTime 3, range 1550, speed 900.
	local wave = R.TravelSeconds(1550, 900)
	T.near(wave, 1550 / 900, 0.001, "1.7s of travel")
	-- No end seen yet: the latest end (turn + full channel) plus the wave.
	local open = { t = 10, channel = true, maxChannel = 3, travelSeconds = wave }
	T.near(R.ResultAt(open), 10 + R.CHANNEL_START_SECONDS + 3 + wave + R.WAVE_SLACK_SECONDS, 0.001, "full channel")
	T.ok(R.ResultAt(open) > 10 + R.RESULT_SECONDS, "later than the old 2s read")
	-- Released at 11.2 (an enemy came close): the wave leaves then.
	local released = { t = 10, channel = true, maxChannel = 3, travelSeconds = wave, endAt = 11.2 }
	T.near(R.ResultAt(released), 11.2 + wave + R.WAVE_SLACK_SECONDS, 0.001, "early release")
	-- Upheaval: a channel with no wave.
	local upheaval = { t = 10, channel = true, maxChannel = 16, travelSeconds = 0, endAt = 18 }
	T.near(R.ResultAt(upheaval), 18 + R.WAVE_SLACK_SECONDS, 0.001, "no wave: at the channel end")
	T.eq(R.TravelSeconds(1550, 0), 0, "no speed read")
	T.eq(R.TravelSeconds(nil, 900), 0, "no travel")
end)

T.test("stepIn: only the poke's own order is measured (game 121: later mode moves were counted)", function()
	local R = rules()
	-- The order runs while the bot turns, is in the cast point or channels; then its mode moves it again.
	T.eq(R.PokeOrderDone(10.03, 10, false), false, "the frame after the order: not yet")
	T.eq(R.PokeOrderDone(10.4, 10, true), false, "still in the cast point")
	T.eq(R.PokeOrderDone(10.4, 10, false), true, "the spell is out")
	local DEFEND_MID, DEFEND_BOT, ATTACK, LANING = 12, 13, 2, 1
	T.eq(R.LeftHold(DEFEND_MID, DEFEND_MID, true), false, "same defend mode")
	T.eq(R.LeftHold(DEFEND_MID, DEFEND_BOT, true), false, "another defend mode still holds")
	T.eq(R.LeftHold(DEFEND_MID, ATTACK, false), true, "attack left the hold")
	T.eq(R.LeftHold(LANING, LANING, false), false, "cast at a hit tower from laning, still laning")
	T.eq(R.LeftHold(LANING, ATTACK, false), true, "laning to attack")
	-- Sniper t=1385 (towerDist 1535): his aim was inside the cast range; the 281 he walked came from his defend hold.
	local step, why = R.StepIn(1535, 1535, false, false)
	T.eq(step, 0, "held: the order did not walk")
	T.eq(why, "hold", "held: why")
	step = R.StepIn(1535, 1255, false, false)
	T.eq(step, 280, "an order that walked 280 toward the tower counts")
	step, why = R.StepIn(746, 630, true, false)
	T.eq(step, -1, "left the hold during the order: not measured")
	T.eq(why, "mode-changed", "left: why")
	step, why = R.StepIn(746, 900, false, true)
	T.eq(step, -1, "dead: no step")
	T.eq(why, "died", "dead: why")
end)

T.test("module: hold_poke loads and a hero without a listed spell gives no order", function()
	Stub.reset({ hero = "npc_dota_hero_axe" })
	local HoldPoke = require(GetScriptDirectory() .. "/lib/systems/hold_poke")
	local bot = GetBot()
	T.eq(HoldPoke.Think(bot), false, "Axe: nothing listed")
	T.eq(HoldPoke.Watch(bot), false, "Axe: nothing to watch")
end)

-- Game 252, 49:52-50:04: Bloodseeker held 340 behind the Radiant Ancient with full mana, four Dire heroes on its other
-- side, the last towers down. HoldPoke looked at towers only, so he never cast Blood Rite (range 1500, radius 600).
local function behindAncient()
	local bot = Stub.reset({ hero = "npc_dota_hero_bloodseeker", team = TEAM_RADIANT, time = 2995 })
	local s = { bot = bot, orders = {}, HoldPoke = require(GetScriptDirectory() .. "/lib/systems/hold_poke") }
	local yes = function()
		return true
	end
	s.ancient = GetAncient(TEAM_RADIANT)
	s.ancient.IsBuilding = yes
	for _, ally in ipairs(Stub.teams[TEAM_RADIANT]) do
		ally._loc = Vector(5000, -5000, 0)
	end
	bot._loc = s.ancient._loc + Vector(-240, -240, 0)
	bot._mana, bot._maxMana = 1000, 1000
	bot.GetActiveMode = function()
		return BOT_MODE_DEFEND_TOWER_MID
	end
	bot.Action_UseAbilityOnLocation = function(_, ability, loc)
		s.orders[#s.orders + 1] = { ability = ability, loc = loc }
	end
	s.enemies = Stub.teams[TEAM_DIRE]
	for i, at in ipairs({ { 400, 300 }, { 500, 200 }, { 300, 500 }, { 700, 100 }, { 9000, 9000 } }) do
		s.enemies[i]._loc = s.ancient._loc + Vector(at[1], at[2], 0)
	end
	s.rite = bot:GetAbilityByName("bloodseeker_blood_bath")
	s.rite.IsTrained, s.rite.IsFullyCastable = yes, yes
	s.rite.GetCastRange = function()
		return 1500
	end
	s.rite.GetSpecialValueInt = function(_, key)
		return key == "radius" and 600 or 0
	end
	s.rite.GetManaCost = function()
		return 120
	end
	function s.printed(pattern)
		for _, line in ipairs(Stub.printed) do
			if string.find(line, pattern) then
				return line
			end
		end
		return nil
	end
	return s
end

T.test("module: a bot holding behind our Ancient casts at the heroes hitting it (game 252)", function()
	local s = behindAncient()
	T.eq(s.HoldPoke.Think(s.bot), true, "one order")
	T.eq(#s.orders, 1, "one cast")
	T.eq(s.orders[1].ability, s.rite, "Blood Rite")
	T.ok((s.orders[1].loc - s.ancient._loc):Length2D() <= 900, "on the group in front of the Ancient")
	T.ok(
		s.printed(
			"%[SHy%-POKE%] t=2995 bloodseeker cast spell=bloodseeker_blood_bath heroes=4 need=2 .* at=ancient hold=%-$"
		),
		"the line: " .. tostring(s.printed("SHy%-POKE"))
	)
end)

T.test("module: no poke at the Ancient from far away, with enough of us there, or with one enemy there", function()
	local s = behindAncient()
	s.bot._loc = s.ancient._loc + Vector(-240, 3000, 0)
	T.eq(s.HoldPoke.Think(s.bot), false, "3000 from it")
	s = behindAncient()
	for i, ally in ipairs(Stub.teams[TEAM_RADIANT]) do
		if ally ~= s.bot then
			ally._loc = s.ancient._loc + Vector(-100 * i, -300, 0)
		end
	end
	T.eq(s.HoldPoke.Think(s.bot), false, "five of us against four")
	T.ok(s.printed("skip why=not%-outnumbered .* at=ancient$"), tostring(s.printed("SHy%-POKE")))
	s = behindAncient()
	for i = 2, 5 do
		s.enemies[i]._loc = Vector(5000, 5000, 0)
	end
	T.eq(s.HoldPoke.Think(s.bot), false, "one hero at it")
end)

T.test("module: a tower with the same heroes at it goes before the Ancient", function()
	local s = behindAncient()
	local tower = Stub.newUnit({
		name = "npc_dota_goodguys_tower4",
		team = TEAM_RADIANT,
		loc = s.ancient._loc + Vector(100, 100, 0),
		hero = false,
	})
	tower.IsBuilding = function()
		return true
	end
	s.bot.GetNearbyTowers = function()
		return { tower }
	end
	T.eq(s.HoldPoke.Think(s.bot), true)
	T.ok(s.printed("cast spell=bloodseeker_blood_bath .* at=tower hold=%-$"), tostring(s.printed("SHy%-POKE")))
end)

-- Maintainer, 2026-12-25: "let them chip when waiting for allies to arrive". The team's defend call holds at a tower for
-- strength with as many of us there as of them (#466); before, the poke waited for a smaller number of ours.
T.test("module: while the team's defend call holds, a poke needs no smaller number of ours (#466)", function()
	local s = behindAncient()
	for i, ally in ipairs(Stub.teams[TEAM_RADIANT]) do
		if ally ~= s.bot then
			ally._loc = s.ancient._loc + Vector(-100 * i, -300, 0)
		end
	end
	s.bot._boardHoldAt = 2993
	T.eq(s.HoldPoke.Think(s.bot), false, "five against four, and the hold ended 2 s ago")
	s.bot._boardHoldAt = 2994.8
	Stub.time = 2995.5
	T.eq(s.HoldPoke.Think(s.bot), true, "the hold is on")
	T.ok(s.printed("cast spell=bloodseeker_blood_bath .* allies=5 .* hold=team$"), tostring(s.printed("SHy%-POKE")))
end)

-- #380 game 257 t=2424: Earthshaker died 1 s after his Fissure; the item think does not run while a bot is dead, so the
-- result came at his respawn (t=2477) and read `died=no wait=53.5`.
T.test("rules: a poker died since the cast when it is dead now or its death count went up (game 257)", function()
	local R = rules()
	T.eq(R.DiedSince(false, 3, nil), true, "dead now")
	T.eq(R.DiedSince(true, 3, 4), true, "alive again, one death more: died in between")
	T.eq(R.DiedSince(true, 3, 3), false, "alive, same count")
	T.eq(R.DiedSince(true, nil, 4), false, "count not read at the cast")
	T.eq(R.DiedSince(true, 3, nil), false, "count not read now")
end)

T.test("module: a poker that dies before its result gets it from the dead think at once (game 257)", function()
	local s = behindAncient()
	T.eq(s.HoldPoke.Think(s.bot), true, "the poke")
	T.ok(s.bot._pokePending ~= nil, "its result is pending")
	s.HoldPoke.WatchDead(s.bot)
	T.ok(s.bot._pokePending ~= nil, "alive: nothing from the dead think")
	s.bot._alive = false
	Stub.time = 2996
	s.HoldPoke.WatchDead(s.bot)
	T.eq(s.bot._pokePending, nil, "the result is out")
	T.ok(
		s.printed("result spell=bloodseeker_blood_bath .* wait=1%.0 .* why=died .* died=yes$"),
		tostring(s.printed("result spell="))
	)
end)

T.test("module: a death the item think missed still reads died=yes at the respawn (game 257)", function()
	local s = behindAncient()
	T.eq(s.HoldPoke.Think(s.bot), true, "the poke")
	s.bot._deaths = 1
	Stub.time = 3048
	s.HoldPoke.Watch(s.bot)
	T.eq(s.bot._pokePending, nil, "the result is out")
	T.ok(
		s.printed("result spell=bloodseeker_blood_bath .* why=died .* died=yes$"),
		tostring(s.printed("result spell="))
	)
	s = behindAncient()
	T.eq(s.HoldPoke.Think(s.bot), true, "the poke")
	Stub.time = 2998
	s.HoldPoke.Watch(s.bot)
	T.ok(s.printed("result spell=bloodseeker_blood_bath .* died=no$"), tostring(s.printed("result spell=")))
end)
