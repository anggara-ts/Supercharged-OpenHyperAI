-- bots/lib/systems/projectile_reads.lua (#543): GetIncomingTrackingProjectiles leaks Lua memory for every projectile it
-- returns, so a unit is asked from the engine once per frame and every later ask of that frame gets the same list.
-- The answer is passed on as the engine gave it (nil stays nil), a new frame asks again, every 64th kept answer is
-- checked against the engine, and [SHy-PROJ] counts what was asked, returned and saved.
local T = ...

local READS = "/lib/systems/projectile_reads"

-- Puts a counting engine method on the class before global_overrides.lua wraps it. The engine's answer for a unit is
-- unit.testProjectiles (nil when unset).
local function load()
	T.stub.reset({ hero = "npc_dota_hero_lina", time = 600 })
	local calls = { n = 0 }
	CDOTA_Bot_Script.GetIncomingTrackingProjectiles = function(unit)
		calls.n = calls.n + 1
		return unit.testProjectiles
	end
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	return calls, require(GetScriptDirectory() .. READS)
end

local function lines(text)
	local found = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

local function nextFrame()
	T.stub.time = T.stub.time + 1 / 30
end

T.test("projectile reads: one engine call per unit per frame, the same list back (#543)", function()
	local calls, Reads = load()
	local creep = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = GetOpposingTeam() })
	local other = T.stub.newUnit({ name = "npc_dota_creep_badguys_ranged", team = GetOpposingTeam() })
	creep.testProjectiles = { { is_attack = true }, { is_attack = false } }
	other.testProjectiles = {}

	local first = creep:GetIncomingTrackingProjectiles()
	T.eq(first, creep.testProjectiles, "the engine's own list")
	T.eq(creep:GetIncomingTrackingProjectiles(), first, "the same list on the same frame")
	T.eq(creep:GetIncomingTrackingProjectiles(), first)
	T.eq(calls.n, 1, "three asks, one engine call")
	T.eq(#other:GetIncomingTrackingProjectiles(), 0, "another unit has its own answer")
	T.eq(calls.n, 2)

	local stats = Reads.Stats()
	T.eq(stats.calls, 4)
	T.eq(stats.engine, 2)
	T.eq(stats.kept, 2)
	T.eq(stats.returned, 2, "two entries came from the engine")
	T.eq(stats.saved, 4, "two kept answers of two entries each")

	nextFrame()
	creep.testProjectiles = { { is_attack = true } }
	T.eq(#creep:GetIncomingTrackingProjectiles(), 1, "a new frame asks the engine again")
	T.eq(calls.n, 3)
end)

T.test("projectile reads: nil stays nil and is asked once a frame (#543)", function()
	local calls = load()
	local bot = GetBot()
	bot.testProjectiles = nil
	T.eq(bot:GetIncomingTrackingProjectiles(), nil)
	T.eq(bot:GetIncomingTrackingProjectiles(), nil, "the kept nil, not an empty list")
	T.eq(calls.n, 1)
	T.eq(select("#", pcall(bot.GetIncomingTrackingProjectiles, bot)), 2, "the pcall form goes through the wrapper")
	T.eq(calls.n, 1)
end)

T.test("projectile reads: an engine error reaches the caller and is not kept (#543)", function()
	local _, Reads = load()
	local bot = GetBot()
	local fail = true
	-- Install took the engine method when global_overrides loaded: swap it by installing again over a new one.
	CDOTA_Bot_Script.GetIncomingTrackingProjectiles = function()
		if fail then
			error("engine refused")
		end
		return { { is_attack = true } }
	end
	T.ok(Reads.Install(CDOTA_Bot_Script, { log = false }))
	T.eq(pcall(bot.GetIncomingTrackingProjectiles, bot), false, "the error is raised")
	fail = false
	T.eq(#bot:GetIncomingTrackingProjectiles(), 1, "the same frame asks again: no answer was kept")
end)

T.test("projectile reads: every 64th kept answer is checked, and a moving engine turns the reuse off (#543)", function()
	local calls, Reads = load()
	local creep = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = GetOpposingTeam() })
	creep.testProjectiles = { { is_attack = true } }
	creep:GetIncomingTrackingProjectiles()
	for _ = 1, Reads.CHECK_EVERY - 1 do
		creep:GetIncomingTrackingProjectiles()
	end
	T.eq(calls.n, 1, "63 kept answers, no check yet")
	creep:GetIncomingTrackingProjectiles()
	T.eq(calls.n, 2, "the 64th kept answer asks the engine again")
	T.eq(Reads.Stats().checked, 1)
	T.eq(Reads.Stats().mismatch, 0, "the same number of projectiles")

	-- An engine that changes its answer within a frame: three differing checks in a window turn the reuse off.
	for check = 1, Reads.MIN_MISMATCHES do
		for _ = 1, Reads.CHECK_EVERY - 1 do
			creep:GetIncomingTrackingProjectiles()
		end
		creep.testProjectiles = {}
		for _ = 1, check do
			creep.testProjectiles[#creep.testProjectiles + 1] = { is_attack = true }
		end
		creep.testProjectiles[#creep.testProjectiles + 1] = { is_attack = false }
		creep:GetIncomingTrackingProjectiles()
	end
	T.eq(Reads.Stats().mismatch, Reads.MIN_MISMATCHES)
	T.eq(Reads.IsEnabled(), true, "still on inside the window")
	T.stub.time = T.stub.time + Reads.REPORT_WINDOW + 1
	creep:GetIncomingTrackingProjectiles()
	T.eq(Reads.IsEnabled(), false, "off after the window's report")
	local before = calls.n
	creep:GetIncomingTrackingProjectiles()
	creep:GetIncomingTrackingProjectiles()
	T.eq(calls.n, before + 2, "every call goes to the engine once it is off")
	local counts = lines("[SHy-PROJ]")
	T.ok(#counts >= 2, "the install line and a counts line")
	T.ok(string.find(table.concat(counts, "\n"), " counts window=", 1, true) ~= nil, table.concat(counts, "\n"))
	T.ok(string.find(table.concat(counts, "\n"), "mismatch=3 on=true", 1, true) ~= nil, table.concat(counts, "\n"))
end)

T.test("projectile reads: the report lines (#543)", function()
	local _, Reads = load()
	local counts = {
		calls = 1000,
		engine = 600,
		kept = 394,
		returned = 80,
		creepReturned = 60,
		saved = 50,
		creepSaved = 40,
		checked = 6,
		mismatch = 0,
	}
	T.eq(
		Reads.FormatCounts(900, "lina", 300, 2, counts, true),
		"[SHy-PROJ] t=900 lina counts window=300s team=2 calls=1000 engine=600 kept=394 returned=80 creepReturned=60"
			.. " saved=50 creepSaved=40 checked=6 mismatch=0 on=true"
	)
	T.eq(
		Reads.FormatSites(900, "lina", 300, 5, { ["lib/a.lua:10"] = 3, ["lib/b.lua:20"] = 7, ["lib/c.lua:5"] = 3 }, 2),
		"[SHy-PROJ] t=900 lina sites window=300s sampled=5 list=lib/b.lua:20=7,lib/a.lua:10=3"
	)
	T.eq(Reads.FormatSites(900, "lina", 300, 0, {}, 8), "[SHy-PROJ] t=900 lina sites window=300s sampled=0 list=-")
end)

T.test("projectile reads: installed on the unit class by global_overrides (#543)", function()
	local _, Reads = load()
	T.eq(CDOTA_Bot_Script.GetIncomingTrackingProjectiles, Reads.Read)
	T.eq(#lines("[SHy-PROJ] t="), 1, "one install line")
	T.ok(string.find(lines("[SHy-PROJ] t=")[1], "installed=yes", 1, true) ~= nil, lines("[SHy-PROJ] t=")[1])
	T.ok(Reads.Install(CDOTA_Bot_Script, { log = false }), "a second install is a no-op")
	T.eq(CDOTA_Bot_Script.GetIncomingTrackingProjectiles, Reads.Read)
end)
