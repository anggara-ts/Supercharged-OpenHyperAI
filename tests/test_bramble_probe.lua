-- bots/lib/systems/bramble_probe.lua (#310, game 095): one probe per enemy Bramble Maze cast and team, a second after
-- the cast; nothing for our own team's casts or other spells.
local T = ...
local Stub = T.stub

local function probe()
	Stub.reset({ hero = "npc_dota_hero_huskar" })
	local P = require(GetScriptDirectory() .. "/lib/systems/bramble_probe")
	P.Reset()
	return P
end

local function probeLines()
	local n = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "[SHy-BRAMBLE]", 1, true) and string.find(line, " probe ", 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("bramble probe: an enemy cast is probed once, a second later", function()
	local P = probe()
	local bot = GetBot()
	Stub.time = 138
	P.OnCast({
		spell = "dark_willow_bramble_maze",
		heroName = "npc_dota_hero_dark_willow",
		team = GetOpposingTeam(),
		location = Vector(-500, 300, 0),
	})
	P.Tick(bot)
	T.eq(probeLines(), 0, "the brambles are not all up yet")
	Stub.time = 139.2
	P.Tick(bot)
	T.eq(probeLines(), 4, "thinkers, enemy-other, enemies, avoidance")
	Stub.time = 140
	P.Tick(bot)
	T.eq(probeLines(), 4, "once per cast and team")
end)

T.test("bramble probe: our own cast and other spells are left alone", function()
	local P = probe()
	local bot = GetBot()
	Stub.time = 200
	P.OnCast({ spell = "dark_willow_bramble_maze", team = GetTeam(), location = Vector(0, 0, 0) })
	P.OnCast({ spell = "dark_willow_bedlam", team = GetOpposingTeam(), location = Vector(0, 0, 0) })
	P.OnCast({ spell = "dark_willow_bramble_maze", team = GetOpposingTeam() })
	Stub.time = 202
	P.Tick(bot)
	T.eq(probeLines(), 0)
	T.eq(P.DURATION, 12, "placement_duration (7.42)")
end)
