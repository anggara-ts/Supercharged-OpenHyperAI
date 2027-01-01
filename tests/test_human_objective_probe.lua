-- bots/lib/systems/human_objective_probe.lua (#111): a human ally at an outpost is logged on entry, on a change of
-- its active ability / capture ability, and once on exit with the owner change; a team of bots logs nothing.
local T = ...
local Stub = T.stub

local function lines(pattern)
	local found = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(tostring(line), pattern, 1, true) then
			found[#found + 1] = tostring(line)
		end
	end
	return found
end

local function has(line, text)
	return line ~= nil and string.find(line, text, 1, true) ~= nil
end

-- Lich (slot 1, a bot) probes; Lina (slot 2) is the human; the north outpost is neutral.
local function setup()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 600 })
	local P = require(GetScriptDirectory() .. "/lib/systems/human_objective_probe")
	P.Reset()
	local outpost = Stub.newUnit({
		name = "#DOTA_OutpostName_North",
		team = TEAM_NEUTRAL or 4,
		loc = Vector(3392, -448, 0),
		hero = false,
	})
	GetUnitList = function()
		return { outpost }
	end
	local human = GetTeamMember(2)
	human.IsBot = function()
		return false
	end
	local capture = Stub.newAbility("ability_capture", human, false)
	local s = { channeling = false, hasCapture = false }
	human.GetAbilityByName = function(_, name)
		return name == "ability_capture" and s.hasCapture and capture or nil
	end
	human.IsChanneling = function()
		return s.channeling
	end
	human.GetCurrentActiveAbility = function()
		return s.channeling and capture or nil
	end
	bot.GetAbilityByName = function()
		return nil
	end
	human._loc = Vector(3592, -448, 0)
	Stub.printed = {}
	return P, bot, human, outpost, s
end

T.test("human objective probe: a human's outpost capture is logged from entry to end", function()
	local P, bot, human, outpost, s = setup()
	P.Tick(bot)
	T.eq(#lines("objective-probe by=slot1"), 1, "the probe names its bot and the human")
	local objective = lines("[SHy-HUMAN] t=600 lina objective kind=outpost")
	T.eq(#objective, 1, "the entry line")
	T.ok(has(objective[1], "edge=enter dist=200 active=- channel=false"), objective[1])
	T.ok(has(objective[1], "capture=nil lamp=nil by=lich botCapture=nil botLamp=nil botDist="), objective[1])
	T.ok(has(objective[1], "owner=" .. tostring(TEAM_NEUTRAL or 4)), objective[1])
	Stub.time = 600.5
	P.Tick(bot)
	T.eq(#lines(" objective kind="), 1, "nothing changed: no new line")
	-- The capture shows up and the channel starts.
	Stub.time = 601
	s.hasCapture, s.channeling = true, true
	P.Tick(bot)
	local change = lines("edge=change")
	T.eq(#change, 1, "a change of the active ability is logged")
	T.ok(has(change[1], "active=ability_capture channel=true"), change[1])
	T.ok(has(change[1], "capture=ok"), change[1])
	-- Six seconds later the outpost is ours and the human walks off.
	for step = 1, 12 do
		Stub.time = 601 + step * 0.5
		if Stub.time >= 607 then
			s.channeling = false
			outpost._team = GetTeam()
		end
		P.Tick(bot)
	end
	T.eq(#lines("objective-end"), 0, "still at the outpost")
	Stub.time = 607.5
	human._loc = Vector(0, 0, 0)
	P.Tick(bot)
	local finish = lines("objective-end")
	T.eq(#finish, 1, "one end line")
	T.ok(has(finish[1], "kind=outpost at=3392,-448 why=left secs=7.5 channelSecs=6.0"), finish[1])
	T.ok(has(finish[1], "maxActive=ability_capture captureSeen=nil,ok lampSeen=nil"), finish[1])
	T.ok(
		has(finish[1], "owner-before=" .. tostring(TEAM_NEUTRAL or 4) .. " owner-after=" .. tostring(GetTeam())),
		finish[1]
	)
	Stub.time = 608
	P.Tick(bot)
	T.eq(#lines("objective-end"), 1, "no second end line")
end)

T.test("human objective probe: a human's capture or lamp cast is logged, a bot's is not", function()
	local P, bot, human = setup()
	P.Tick(bot)
	Stub.printed = {}
	P.OnCast({ spell = "ability_capture", caster = human, heroName = "npc_dota_hero_lina", team = GetTeam() })
	local cast = lines("objective-cast")
	T.eq(#cast, 1, "the human's cast")
	T.ok(
		has(cast[1], "lina objective-cast spell=ability_capture loc=3592,-448 kind=outpost at=3392,-448 dist=200"),
		cast[1]
	)
	P.OnCast({ spell = "ability_capture", caster = human, heroName = "npc_dota_hero_lina", team = GetTeam() })
	P.OnCast({ spell = "ability_lamp_use", caster = bot, heroName = "npc_dota_hero_lich", team = GetTeam() })
	P.OnCast({ spell = "lina_dragon_slave", caster = human, heroName = "npc_dota_hero_lina", team = GetTeam() })
	T.eq(#lines("objective-cast"), 1, "throttled; a bot's cast and other spells are left out")
end)

T.test(
	"human objective probe: a cast at 0,0 (no location) prints nothing and does not throttle the real one",
	function()
		local P, bot, human = setup()
		P.Tick(bot)
		Stub.printed = {}
		P.OnCast({
			spell = "ability_capture",
			caster = human,
			heroName = "npc_dota_hero_lina",
			team = GetTeam(),
			location = Vector(0, 0, 0),
		})
		T.eq(#lines("objective-cast"), 0, "the 0,0 cast is left out")
		P.OnCast({
			spell = "ability_capture",
			caster = human,
			heroName = "npc_dota_hero_lina",
			team = GetTeam(),
			location = Vector(3392, -448, 0),
		})
		local cast = lines("objective-cast")
		T.eq(#cast, 1, "the real cast right after it")
		T.ok(has(cast[1], "loc=3392,-448 kind=outpost"), cast[1])
	end
)

T.test("human objective probe: a team of bots logs nothing", function()
	local P, bot, human = setup()
	human.IsBot = function()
		return true
	end
	P.Tick(bot)
	Stub.time = 601
	P.Tick(bot)
	-- Only the one-time scan line after the horn, which says what each read returned.
	local all = lines("[SHy-HUMAN]")
	T.eq(#all, 1, table.concat(all, " | "))
	T.ok(has(all[1], "objective-probe-scan") and has(all[1], "humans=0 found=-"), all[1])
	T.ok(has(all[1], "players=10:true,11:true,12:true,13:true,14:true"), all[1])
	T.ok(has(all[1], "members=1:lich:true:10,2:lina:true:11,"), all[1])
	T.ok(has(all[1], "extraArg=ok"), all[1])
end)

-- The test game on 63eb5ea: a human on Dire in team slot 1 whose player ID GetTeamPlayers lists last (the bots
-- first), and whose own IsBot() is not relied on (it reads true here). Templar Assassin (slot 2) probes.
local function setupDire()
	local bot = Stub.reset({ team = TEAM_DIRE, slot = 2, hero = "npc_dota_hero_templar_assassin", time = 600 })
	local P = require(GetScriptDirectory() .. "/lib/systems/human_objective_probe")
	P.Reset()
	local outpost = Stub.newUnit({
		name = "#DOTA_OutpostName_North",
		team = TEAM_NEUTRAL or 4,
		loc = Vector(3392, -448, 0),
		hero = false,
	})
	local team = GetTeam()
	local allies = {}
	for slot = 1, 5 do
		allies[slot] = GetTeamMember(slot)
	end
	local human = allies[1]
	local humanPid = human:GetPlayerID()
	local ids = {}
	for slot = 2, 5 do
		ids[#ids + 1] = allies[slot]:GetPlayerID()
	end
	ids[#ids + 1] = humanPid
	local stubTeamPlayers = GetTeamPlayers
	GetTeamPlayers = function(t)
		if t == team then
			return ids
		end
		return stubTeamPlayers(t)
	end
	IsPlayerBot = function(pid)
		return pid ~= humanPid
	end
	GetUnitList = function(listType)
		if listType == UNIT_LIST_ALLIED_HEROES then
			return allies
		end
		return { outpost }
	end
	human.IsBot = function()
		return true
	end
	human.GetAbilityByName = function()
		return nil
	end
	human.GetCurrentActiveAbility = function()
		return nil
	end
	bot.GetAbilityByName = function()
		return nil
	end
	human._loc = Vector(3592, -448, 0)
	Stub.printed = {}
	local name = (string.gsub(human:GetUnitName(), "npc_dota_hero_", ""))
	return P, bot, human, humanPid, ids, name, allies
end

T.test("human objective probe: a Dire human is found by player ID, the prober by player ID", function()
	local P, bot, human, humanPid, ids, name, allies = setupDire()
	-- GetBot() and GetTeamMember() may give different handles for one hero: same player ID, another table.
	local proxy = setmetatable({}, { __index = bot })
	P.Tick(proxy)
	local scan = lines("objective-probe-scan")
	T.eq(#scan, 1, "one scan line after the horn")
	local players = {}
	for i, pid in ipairs(ids) do
		players[i] = pid .. ":" .. tostring(pid ~= humanPid)
	end
	T.ok(has(scan[1], "team=" .. tostring(GetTeam()) .. " players=" .. table.concat(players, ",")), scan[1])
	T.ok(has(scan[1], "members=1:" .. name .. ":true:" .. humanPid .. ","), scan[1])
	T.ok(has(scan[1], "humans=1 found=pid" .. humanPid .. "@slot1:" .. name .. ":pid"), scan[1])
	T.ok(has(scan[1], "prober=" .. bot:GetPlayerID()), scan[1])
	T.eq(#lines("objective-probe by=slot2 humans=pid" .. humanPid .. "@slot1:" .. name), 1, "the probe line")
	local entry = lines(name .. " objective kind=outpost")
	T.eq(#entry, 1, "the prober's other handle samples the human")
	T.ok(has(entry[1], "edge=enter dist=200") and has(entry[1], "by=templar_assassin"), entry[1])
	-- Another bot does not sample; the prober's own handle does.
	human.IsChanneling = function()
		return true
	end
	Stub.time = 601
	P.Tick(allies[3])
	T.eq(#lines("edge=change"), 0, "a bot that is not the prober samples nothing")
	Stub.time = 601.5
	P.Tick(bot)
	local change = lines("edge=change")
	T.eq(#change, 1, "the prober's handle samples")
	T.ok(has(change[1], "channel=true"), change[1])
end)

T.test("human objective probe: a human no team slot returns is found in the allied hero list", function()
	local P, bot, _, humanPid, _, name = setupDire()
	local stubMember = GetTeamMember
	GetTeamMember = function(slot)
		if slot == 1 then
			return nil
		end
		return stubMember(slot)
	end
	P.Tick(bot)
	local scan = lines("objective-probe-scan")
	T.eq(#scan, 1)
	T.ok(has(scan[1], "members=1:nil,"), scan[1])
	T.ok(has(scan[1], "humans=1 found=pid" .. humanPid .. ":" .. name .. ":pid"), scan[1])
	T.eq(#lines(name .. " objective kind=outpost"), 1, "sampled through the hero list handle")
end)

T.test("human objective probe: a read passes no extra argument (IsBot fails on one)", function()
	local P, bot, human = setup()
	human.IsBot = function(_, ...)
		if select("#", ...) > 0 then
			error("wrong number of arguments")
		end
		return false
	end
	P.Tick(bot)
	T.eq(#lines("objective-probe by=slot1 humans=pid11@slot2:lina:isbot"), 1, "the human is found by IsBot()")
	T.eq(#lines("[SHy-HUMAN] t=600 lina objective kind=outpost"), 1, "and sampled")
	local scan = lines("objective-probe-scan")
	T.ok(has(scan[1], "members=1:lich:true:10,2:lina:false:11,"), tostring(scan[1]))
end)

T.test("human objective probe: a hero whose reads fail is a bot, and IsPlayerBot never gets nil", function()
	local P, bot, human = setup()
	human.IsBot = function()
		error("read failed")
	end
	human.GetPlayerID = function()
		error("read failed")
	end
	local nilCalls = 0
	IsPlayerBot = function(pid)
		if pid == nil then
			nilCalls = nilCalls + 1
		end
		return true
	end
	P.Tick(bot)
	Stub.time = 606
	P.Tick(bot)
	T.eq(nilCalls, 0, "the game warns on IsPlayerBot(nil) (test game on 63eb5ea)")
	local scan = lines("objective-probe-scan")
	T.ok(has(scan[1], "2:lina:?:?,") and has(scan[1], "humans=0"), tostring(scan[1]))
	T.ok(has(scan[1], "readError=GetPlayerID:"), tostring(scan[1]))
end)
