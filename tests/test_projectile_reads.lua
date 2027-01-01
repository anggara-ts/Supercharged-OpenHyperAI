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
	T.ok(#counts >= 1, "a counts line")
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
	T.eq(#lines("[SHy-PROJ] t="), 0, "no line at load: the console does not show it (game 343)")
	T.ok(Reads.Install(CDOTA_Bot_Script, { log = false }), "a second install is a no-op")
	T.eq(CDOTA_Bot_Script.GetIncomingTrackingProjectiles, Reads.Read)
end)

T.test(
	"chain frost check: on with a Lich, Rubick or Morphling on either team, off without, open while unknown (#543)",
	function()
		local _, Reads = load()
		local function names(...)
			return { ... }
		end
		local possible, found = Reads.ChainFrostFromNames(names("npc_dota_hero_lina", "npc_dota_hero_axe"), 2)
		T.eq(possible, false, "no hero that can cast it")
		T.eq(found, nil)
		possible, found = Reads.ChainFrostFromNames(names("npc_dota_hero_lina", "npc_dota_hero_lich"), 2)
		T.eq(possible, true)
		T.eq(found, "npc_dota_hero_lich")
		T.eq((Reads.ChainFrostFromNames(names("npc_dota_hero_rubick", "npc_dota_hero_axe"), 2)), true, "a stolen cast")
		T.eq(
			(Reads.ChainFrostFromNames(names("npc_dota_hero_axe", "npc_dota_hero_morphling"), 2)),
			true,
			"a morphed cast"
		)
		T.eq((Reads.ChainFrostFromNames(names("npc_dota_hero_lina", ""), 2)), nil, "a hero not picked yet")
		T.eq((Reads.ChainFrostFromNames(names("npc_dota_hero_lina"), 2)), nil, "a name the engine did not give")
		T.eq((Reads.ChainFrostFromNames(names(), 0)), nil, "nobody listed")
		T.eq(
			Reads.FormatChainFrost(12, "lina", 2, 10, true, "npc_dota_hero_lich"),
			"[SHy-PROJ] t=12 lina chain-frost-check=on team=2 players=10 hero=lich"
		)
		T.eq(
			Reads.FormatChainFrost(12, "lina", 3, 10, false, nil),
			"[SHy-PROJ] t=12 lina chain-frost-check=off team=3 players=10 hero=-"
		)
	end
)

local PLAIN_ALLIES = {
	"npc_dota_hero_lina",
	"npc_dota_hero_axe",
	"npc_dota_hero_sven",
	"npc_dota_hero_lion",
	"npc_dota_hero_viper",
}
local PLAIN_ENEMIES = {
	"npc_dota_hero_luna",
	"npc_dota_hero_pudge",
	"npc_dota_hero_bane",
	"npc_dota_hero_kunkka",
	"npc_dota_hero_dazzle",
}

-- Loads the module for a game with these ten heroes, the [SHy-*] lines on.
local function loadGame(allies, enemies)
	T.stub.reset({ hero = allies[1], allies = allies, enemies = enemies, time = 600 })
	CDOTA_Bot_Script.GetIncomingTrackingProjectiles = function()
		return nil
	end
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	return require(GetScriptDirectory() .. READS)
end

T.test("chain frost check: read from the ten picked heroes, once per team (#543)", function()
	local Reads = loadGame(PLAIN_ALLIES, PLAIN_ENEMIES)
	T.eq(Reads.ChainFrostPossible(), false, "ten heroes, none of the three")
	T.eq(Reads.ChainFrostPossible(), false)
	T.eq(#lines("chain-frost-check=off"), 1, "one line per team")
	T.ok(string.find(lines("chain-frost-check=off")[1], "players=10 hero=-", 1, true) ~= nil)

	local withLich = {
		"npc_dota_hero_luna",
		"npc_dota_hero_lich",
		"npc_dota_hero_bane",
		"npc_dota_hero_kunkka",
		"npc_dota_hero_dazzle",
	}
	Reads = loadGame(PLAIN_ALLIES, withLich)
	T.eq(Reads.ChainFrostPossible(), true, "an enemy Lich")
	T.eq(#lines("chain-frost-check=on"), 1)
	T.ok(string.find(lines("chain-frost-check=on")[1], "hero=lich", 1, true) ~= nil)

	local ownLich =
		{ "npc_dota_hero_lina", "npc_dota_hero_axe", "npc_dota_hero_lich", "npc_dota_hero_lion", "npc_dota_hero_viper" }
	Reads = loadGame(ownLich, PLAIN_ENEMIES)
	T.eq(Reads.ChainFrostPossible(), true, "our own Lich: a reflected or stolen cast flies at our heroes")
end)

T.test("chain frost check: stays on while a hero name is missing, and asks again (#543)", function()
	local Reads = loadGame(PLAIN_ALLIES, PLAIN_ENEMIES)
	local real = GetSelectedHeroName
	local asked = 0
	GetSelectedHeroName = function(playerId)
		asked = asked + 1
		return asked == 7 and "" or real(playerId)
	end
	T.eq(Reads.ChainFrostPossible(), true, "one hero not picked yet: the check runs as before")
	T.eq(#lines("chain-frost-check="), 0, "no line before the answer is known")
	GetSelectedHeroName = function()
		error("refused")
	end
	T.eq(Reads.ChainFrostPossible(), true, "an engine error leaves the check on")
	GetSelectedHeroName = real
	T.eq(Reads.ChainFrostPossible(), false, "all ten known: off, and kept")
	GetSelectedHeroName = function()
		error("not asked again")
	end
	T.eq(Reads.ChainFrostPossible(), false)
	GetSelectedHeroName = real
end)

T.test("chain frost check: the outpost mode asks it before it reads any projectile (#543)", function()
	local src = T.read("bots/mode_outpost_generic.lua")
	local gate = string.find(src, 'projectile_reads").ChainFrostPossible()', 1, true)
	local read = string.find(src, "pcall(ChainFrostNear)", 1, true)
	T.ok(gate ~= nil and read ~= nil and gate < read, "the gate comes before the projectile reads")
	local _, count = string.gsub(src, "ChainFrostNear%(%)", "")
	T.eq(count, 1, "one definition and no other caller of the projectile scan")
end)

T.test("chain frost cast: the callback's cast is read, printed and remembered for sinceCast (#543)", function()
	local Reads = loadGame(PLAIN_ALLIES, PLAIN_ENEMIES)
	local ours, theirs = GetTeam(), GetOpposingTeam()
	local cast = {
		spell = "lich_chain_frost",
		team = theirs,
		heroName = "npc_dota_hero_lich",
		location = { x = 100.7, y = -200.2 },
	}
	local found = Reads.ChainFrostCastOf(cast, ours)
	T.eq(found.caster, "lich")
	T.eq(found.x, 100.7)
	T.eq(found.y, -200.2)
	T.eq(Reads.ChainFrostCastOf({ spell = "lich_chain_frost", team = ours }, ours), nil, "our own Lich's cast")
	T.eq(Reads.ChainFrostCastOf({ spell = "lich_frost_nova", team = theirs }, ours), nil, "another spell")
	T.eq(found.side, "enemy")
	local unknown = Reads.ChainFrostCastOf({ spell = "lich_chain_frost" }, ours)
	T.eq(unknown.side, "unknown", "a cast whose team could not be read is kept, and says so")
	T.eq(Reads.ChainFrostCastOf(nil, ours), nil)
	local bare = Reads.ChainFrostCastOf({ spell = "lich_chain_frost", team = theirs }, ours)
	T.eq(bare.x, nil, "a cast without a location")
	T.eq(bare.caster, "?")
	T.eq(
		Reads.FormatChainFrostCast(12.34, "dire", found, "lina", 80, 25, true),
		"[SHy-PROJ] t=12.3 dire chain-frost-cast caster=lich team=enemy loc=100,-201 nearest=lina dist=80"
			.. " level=25 unlimited=yes"
	)
	T.eq(
		Reads.FormatChainFrostCast(12, "radiant", bare, nil, nil, nil, nil),
		"[SHy-PROJ] t=12.0 radiant chain-frost-cast caster=? team=enemy loc=- nearest=- dist=-1 level=? unlimited=?"
	)
	T.ok(
		string.find(
			Reads.FormatChainFrostCast(12, "dire", found, "lina", 80, 18, false),
			"level=18 unlimited=no",
			1,
			true
		) ~= nil
	)

	-- The listener: added once, silent for other casts, one line and a time stamp for a Chain Frost.
	local listener, added = nil, 0
	package.loaded[GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker"] = {
		AddCastListener = function(fn)
			added = added + 1
			listener = fn
		end,
	}
	T.eq(Reads.ChainFrostSinceCast(DotaTime()), nil, "no cast yet")
	Reads.ChainFrostListen()
	Reads.ChainFrostListen()
	T.eq(added, 1, "one listener per Lua state")
	listener({ spell = "lich_frost_nova", team = theirs })
	T.eq(#lines("chain-frost-cast"), 0)
	T.eq(Reads.ChainFrostSinceCast(DotaTime()), nil)
	listener(cast)
	T.eq(#lines("chain-frost-cast"), 1)
	T.ok(string.find(lines("chain-frost-cast")[1], "caster=lich team=enemy loc=100,-201", 1, true) ~= nil)
	T.ok(
		string.find(lines("chain-frost-cast")[1], "level=? unlimited=?", 1, true) ~= nil,
		"a cast without a caster handle: both unread"
	)
	-- A caster whose level and talent can be read.
	listener({
		spell = "lich_chain_frost",
		team = theirs,
		heroName = "npc_dota_hero_lich",
		caster = {
			GetLevel = function()
				return 25
			end,
			GetAbilityByName = function(_, name)
				T.eq(name, "special_bonus_unique_lich_5")
				return {
					IsTrained = function()
						return true
					end,
				}
			end,
		},
	})
	T.ok(string.find(lines("chain-frost-cast")[2], "level=25 unlimited=yes", 1, true) ~= nil)
	T.eq(Reads.ChainFrostSinceCast(DotaTime()), 0)
	T.stub.time = T.stub.time + 2.5
	T.near(Reads.ChainFrostSinceCast(DotaTime()), 2.5, 0.001)
	T.stub.time = T.stub.time + 30
	T.eq(Reads.ChainFrostSinceCast(DotaTime()), nil, "an old cast is forgotten")
end)

T.test("chain frost cast: the outpost mode's spread line carries sinceCast= and slowed= (#543)", function()
	local src = T.read("bots/mode_outpost_generic.lua")
	T.ok(string.find(src, "Reads.ChainFrostListen()", 1, true) ~= nil, "the listener is added from the outpost mode")
	T.ok(
		string.find(src, "chain-frost-spread target=%s allies=%d sinceCast=%s slowed=%d", 1, true) ~= nil,
		"the spread line prints both"
	)
	T.ok(string.find(src, "frostbound=%d creepSlowed=%d creepFrostbound=%d", 1, true) ~= nil)
	T.ok(string.find(src, "Reads.ChainFrostMarksNear(bot, 700)", 1, true) ~= nil)
end)

T.test("chain frost marks: the slow and Frostbound are counted on living units in range (#543)", function()
	local Reads = loadGame(PLAIN_ALLIES, PLAIN_ENEMIES)
	local function unit(modifiers, alive, inRange)
		return {
			inRange = inRange ~= false,
			IsNull = function()
				return false
			end,
			IsAlive = function()
				return alive ~= false
			end,
			HasModifier = function(_, name)
				return modifiers[name] == true
			end,
		}
	end
	local units = {
		unit({ modifier_lich_chainfrost_slow = true }),
		unit({ modifier_lich_chainfrost_slow = true, modifier_lich_chainfrost_frostbound = true }),
		unit({}),
		unit({ modifier_lich_chainfrost_slow = true }, false),
		unit({ modifier_lich_chainfrost_frostbound = true }, true, false),
		{
			IsNull = function()
				error("a unit the engine refuses")
			end,
		},
	}
	local slowed, bound = Reads.CountChainFrostMarks(units, function(each)
		return each.inRange
	end)
	T.eq(slowed, 2, "two living units in range carry the slow")
	T.eq(bound, 1, "one carries Frostbound")
	slowed, bound = Reads.CountChainFrostMarks(nil, function()
		return true
	end)
	T.eq(slowed, 0)
	T.eq(bound, 0)
end)

T.test("chain frost result: what a cast did to the team, from the modifiers, one line per cast (#543)", function()
	local Reads = loadGame(PLAIN_ALLIES, PLAIN_ENEMIES)
	local theirs = GetOpposingTeam()
	T.eq(
		Reads.FormatChainFrostResult(20, "dire", {
			castAt = 10,
			carrierAt = 15.5,
			names = { a = true, b = true },
			maxHeroes = 2,
			heroSeconds = 6.3,
			maxCreeps = 1,
			bound = 3,
			samples = 40,
		}),
		"[SHy-PROJ] t=20.0 dire chain-frost-result cast=10.0 heroes=2 maxHeroes=2 heroSeconds=6.3 maxCreeps=1"
			.. " frostbound=3 lasted=5.5 samples=40"
	)

	local listener = nil
	package.loaded[GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker"] = {
		AddCastListener = function(fn)
			listener = fn
		end,
	}
	Reads.ChainFrostListen()
	local bot = GetBot()
	Reads.ChainFrostTrack(bot)
	T.eq(#lines("chain-frost-result"), 0, "no cast: nothing is followed")

	local cast = { spell = "lich_chain_frost", team = theirs, heroName = "npc_dota_hero_lich" }
	listener(cast)
	-- Two heroes carry the slow for a second, one of them for a second more, then nobody.
	local first, second = GetTeamMember(1), GetTeamMember(2)
	local slowed = { [first] = true, [second] = true }
	for _, member in ipairs({ first, second }) do
		member.HasModifier = function(self, name)
			return name == "modifier_lich_chainfrost_slow" and slowed[self] == true
		end
	end
	for _ = 1, 5 do
		T.stub.time = T.stub.time + 0.2
		Reads.ChainFrostTrack(bot)
		Reads.ChainFrostTrack(bot) -- the same moment again: not a second sample
	end
	slowed[second] = nil
	for _ = 1, 5 do
		T.stub.time = T.stub.time + 0.2
		Reads.ChainFrostTrack(bot)
	end
	slowed[first] = nil
	T.eq(#lines("chain-frost-result"), 0, "still followed while a hero carries the slow")
	for _ = 1, 20 do
		T.stub.time = T.stub.time + 0.5
		Reads.ChainFrostTrack(bot)
		if #lines("chain-frost-result") > 0 then
			break
		end
	end
	local result = lines("chain-frost-result")
	T.eq(#result, 1, "the result prints once nobody has carried a mark for 4 s")
	T.ok(
		string.find(
			result[1],
			"cast=600.0 heroes=2 maxHeroes=2 heroSeconds=3.0 maxCreeps=0 frostbound=0 lasted=2.0",
			1,
			true
		) ~= nil,
		result[1]
	)
	T.stub.time = T.stub.time + 5
	Reads.ChainFrostTrack(bot)
	T.eq(#lines("chain-frost-result"), 1, "closed: nothing more")

	-- A second cast while one is still followed closes the first at once.
	listener(cast)
	listener(cast)
	result = lines("chain-frost-result")
	T.eq(#result, 2)
	T.ok(string.find(result[2], "heroes=0 maxHeroes=0", 1, true) ~= nil, result[2])
end)

T.test("chain frost own cast: a bot's own Chain Frost going on cooldown is counted (#543)", function()
	local Reads = loadGame(PLAIN_ALLIES, PLAIN_ENEMIES)
	local bot = GetBot()
	Reads.ChainFrostTrack(bot)
	T.eq(#lines("chain-frost-own-cast"), 0, "a hero without the spell")
	local cooldown = 0
	bot._chainFrostOwn = {
		GetCooldownTimeRemaining = function()
			return cooldown
		end,
	}
	Reads.ChainFrostTrack(bot)
	T.eq(#lines("chain-frost-own-cast"), 0, "ready: no line")
	cooldown = 100
	Reads.ChainFrostTrack(bot)
	T.eq(#lines("chain-frost-own-cast"), 1)
	T.ok(string.find(lines("chain-frost-own-cast")[1], "lina chain-frost-own-cast cooldown=100.0", 1, true) ~= nil)
	cooldown = 99
	Reads.ChainFrostTrack(bot)
	T.eq(#lines("chain-frost-own-cast"), 1, "counting down: no new line")
end)
