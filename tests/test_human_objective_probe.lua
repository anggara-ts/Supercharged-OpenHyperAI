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
	T.ok(has(objective[1], "capture=nil lamp=nil by=lich botCapture=nil"), objective[1])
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

T.test("human objective probe: a team of bots logs nothing", function()
	local P, bot, human = setup()
	human.IsBot = function()
		return true
	end
	P.Tick(bot)
	Stub.time = 601
	P.Tick(bot)
	T.eq(#lines("[SHy-HUMAN]"), 0)
end)
