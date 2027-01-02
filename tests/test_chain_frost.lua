-- #543: bots/lib/systems/chain_frost.lua finds a Chain Frost by the cast callback and the marks it leaves (no
-- projectile read) and answers it by how many allied units share the bounces.
local T = ...

local FROST = "/lib/systems/chain_frost"
local ALLIES = {
	"npc_dota_hero_lina",
	"npc_dota_hero_axe",
	"npc_dota_hero_sven",
	"npc_dota_hero_lion",
	"npc_dota_hero_viper",
}
local ENEMIES = {
	"npc_dota_hero_lich",
	"npc_dota_hero_pudge",
	"npc_dota_hero_bane",
	"npc_dota_hero_kunkka",
	"npc_dota_hero_dazzle",
}

-- Loads the module with a cast listener the test can call, the [SHy-*] lines on.
local function load()
	T.stub.reset({ hero = ALLIES[1], allies = ALLIES, enemies = ENEMIES, time = 600 })
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	local hook = {}
	package.loaded[GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker"] = {
		AddCastListener = function(fn)
			hook.added = (hook.added or 0) + 1
			hook.cast = fn
		end,
	}
	package.loaded[GetScriptDirectory() .. FROST] = nil
	local ChainFrost = require(GetScriptDirectory() .. FROST)
	-- In a game the first outpost desire of a bot adds the listener (ChainFrost.Consider).
	ChainFrost.Listen()
	return ChainFrost, hook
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

-- Puts every hero of the bot's team far away, then `near` of them (not the bot) next to the bot.
local function place(bot, near)
	local placed = {}
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if member ~= bot then
			if #placed < near then
				member._loc = bot._loc + Vector(100 * (#placed + 1), 0, 0)
				placed[#placed + 1] = member
			else
				member._loc = bot._loc + Vector(5000 + 300 * slot, 0, 0)
			end
		end
	end
	return placed
end

local function mark(unit, modifiers)
	unit.HasModifier = function(_, name)
		return modifiers[name] == true
	end
end

local function enemyCast(target, extra)
	local cast = {
		spell = "lich_chain_frost",
		team = GetOpposingTeam(),
		heroName = "npc_dota_hero_lich",
		location = target and target._loc or nil,
	}
	for key, value in pairs(extra or {}) do
		cast[key] = value
	end
	return cast
end

T.test("chain frost: the values come from the game files (#543)", function()
	local ChainFrost = load()
	T.eq(ChainFrost.BOUNCE_RANGE, 550, "jump_range of lich_chain_frost")
	T.eq(ChainFrost.WATCH_RANGE, 700)
	T.eq(ChainFrost.CROWD, 4)
end)

T.test(
	"chain frost: leave with few units to share the bounces, stay in a crowd, leave from an unlimited orb",
	function()
		local ChainFrost = load()
		local function decide(o)
			local verdict, rule = ChainFrost.Decide(o)
			return tostring(verdict) .. "/" .. tostring(rule)
		end
		T.eq(decide({ why = nil, others = 3 }), "nil/nil", "no orb near")
		T.eq(decide({ why = "cast", others = 0 }), "nil/nil", "nobody to bounce to")
		T.eq(decide({ why = "cast", others = 2, immune = true }), "nil/nil", "a debuff-immune bot is not hit")
		T.eq(decide({ why = "cast", others = 1 }), "leave/few", "two units: five hits each")
		T.eq(decide({ why = "slow", others = 3 }), "leave/few")
		T.eq(decide({ why = "slow", others = 4 }), "stay/crowd", "five units: two hits each")
		T.eq(decide({ why = "frostbound", others = 9 }), "stay/crowd")
		T.eq(decide({ why = "slow", others = 9, unlimited = true }), "leave/unlimited", "the talent as read")
		T.eq(decide({ why = "slow", others = 9, level = 25 }), "leave/unlimited", "talent unread: level 25 counts")
		T.eq(decide({ why = "slow", others = 9, level = 24 }), "stay/crowd")
		T.eq(decide({ why = "slow", others = 9, level = 30, unlimited = false }), "stay/crowd", "read and not taken")
		T.eq(
			decide({ why = "slow", others = 9, level = nil, unlimited = nil }),
			"stay/crowd",
			"nothing read: the count rule"
		)
	end
)

T.test("chain frost: the callback's cast is read with its side, and the lines are formed (#543)", function()
	local ChainFrost = load()
	local ours, theirs = GetTeam(), GetOpposingTeam()
	local found = ChainFrost.CastOf({
		spell = "lich_chain_frost",
		team = theirs,
		heroName = "npc_dota_hero_lich",
		location = { x = 100.7, y = -200.2 },
	}, ours)
	T.eq(found.caster, "lich")
	T.eq(found.side, "enemy")
	T.eq(found.x, 100.7)
	T.eq(ChainFrost.CastOf({ spell = "lich_chain_frost", team = ours }, ours).side, "own")
	T.eq(ChainFrost.CastOf({ spell = "lich_chain_frost" }, ours).side, "unknown")
	T.eq(ChainFrost.CastOf({ spell = "lich_frost_nova", team = theirs }, ours), nil, "another spell")
	T.eq(ChainFrost.CastOf(nil, ours), nil)
	T.eq(
		ChainFrost.FormatCast(12.34, "dire", found, "lina", 80, 25, true),
		"[SHy-PROJ] t=12.3 dire chain-frost-cast caster=lich team=enemy loc=100,-201 nearest=lina dist=80"
			.. " level=25 unlimited=yes"
	)
	T.eq(
		ChainFrost.FormatCast(12, "radiant", { caster = "?", side = "unknown" }, nil, nil, nil, nil),
		"[SHy-PROJ] t=12.0 radiant chain-frost-cast caster=? team=unknown loc=- nearest=- dist=-1 level=? unlimited=?"
	)
	T.eq(
		ChainFrost.FormatDecision(620, "lina", "leave", {
			why = "cast",
			rule = "few",
			heroes = 1,
			creeps = 2,
			sinceCast = 0.13,
			slowed = 0,
			frostbound = 0,
			creepSlowed = 0,
			creepFrostbound = 0,
			level = 18,
			unlimited = false,
		}),
		"[SHy-OUTPOST] t=620 lina chain-frost-spread why=cast rule=few heroes=1 creeps=2 sinceCast=0.1 slowed=0"
			.. " frostbound=0 creepSlowed=0 creepFrostbound=0 level=18 unlimited=no"
	)
	T.ok(
		string.find(
			ChainFrost.FormatDecision(620, "lina", "stay", {
				why = "slow",
				rule = "crowd",
				heroes = 4,
				creeps = 0,
				slowed = 2,
				frostbound = 1,
				creepSlowed = 0,
				creepFrostbound = 0,
			}),
			"lina chain-frost-stay why=slow rule=crowd heroes=4 creeps=0 sinceCast=- slowed=2 frostbound=1",
			1,
			true
		) ~= nil
	)
	T.eq(
		ChainFrost.FormatResult(20, "dire", {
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
end)

T.test("chain frost: the marks are counted on living units in range (#543)", function()
	local ChainFrost = load()
	local function unit(modifiers, alive, inRange)
		return {
			inRange = inRange ~= false,
			IsNull = function()
				return false
			end,
			IsAlive = function()
				return alive ~= false
			end,
			GetUnitName = function()
				return "unit" .. tostring(modifiers)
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
	local names = {}
	local slowed, bound = ChainFrost.CountMarks(units, function(each)
		return each.inRange
	end, names)
	T.eq(slowed, 2, "two living units in range carry the slow")
	T.eq(bound, 1, "one carries Frostbound")
	local named = 0
	for _ in pairs(names) do
		named = named + 1
	end
	T.eq(named, 2, "the slowed units are named")
	slowed, bound = ChainFrost.CountMarks(nil, function()
		return true
	end)
	T.eq(slowed, 0)
	T.eq(bound, 0)
end)

T.test("chain frost: the moved line shows the gain on the nearest ally (#543)", function()
	local ChainFrost = load()
	T.eq(
		ChainFrost.FormatMoved(
			622.4,
			"lina",
			{ rule = "few", after = 2.03, moved = 412, allyDist0 = 180, allyDist1 = 655, slowed = true }
		),
		"[SHy-OUTPOST] t=622 lina chain-frost-moved rule=few after=2.0 moved=412 allyDist0=180 allyDist1=655 gain=475 slowed=yes"
	)
end)

T.test("chain frost: no cast, no work; a cast at a hero near the bot makes it leave (#543)", function()
	local ChainFrost, hook = load()
	local bot = GetBot()
	local near = place(bot, 1)
	local listed = 0
	local realList = GetUnitList
	GetUnitList = function(kind)
		listed = listed + 1
		return realList(kind)
	end
	T.eq(ChainFrost.Consider(bot), false, "no Chain Frost in the game so far")
	T.eq(ChainFrost.Consider(bot), false)
	T.eq(hook.added, 1, "one listener per Lua state")
	T.eq(listed, 0, "no unit list is read while no Chain Frost is live")

	-- The enemy Lich casts at the ally next to the bot: the orb is on its way, nobody is slowed yet.
	hook.cast(enemyCast(near[1]))
	T.eq(#lines("chain-frost-cast"), 1)
	T.ok(string.find(lines("chain-frost-cast")[1], "team=enemy", 1, true) ~= nil)
	T.ok(string.find(lines("chain-frost-cast")[1], "dist=0 level=? unlimited=?", 1, true) ~= nil)
	T.stub.time = T.stub.time + 0.1
	T.eq(ChainFrost.Consider(bot), true, "one other unit in bounce range: leave")
	local spread = lines("chain-frost-spread")
	T.eq(#spread, 1)
	T.ok(
		string.find(spread[1], "why=cast rule=few heroes=1 creeps=0 sinceCast=0.1 slowed=0", 1, true) ~= nil,
		spread[1]
	)
	T.stub.time = T.stub.time + 0.1
	T.eq(ChainFrost.Consider(bot), true)
	T.eq(#lines("chain-frost-spread"), 1, "at most one line per 2 s per bot")

	-- The flight window is over and nobody carries a mark: nothing to answer.
	T.stub.time = T.stub.time + 2
	T.eq(ChainFrost.Consider(bot), false, "no mark near after the cast window")
	-- Two seconds after the first spread decision: where the bot stands against its nearest ally.
	local moved = lines("chain-frost-moved")
	T.eq(#moved, 1, "one line per spread decision")
	T.ok(string.find(moved[1], " chain-frost-moved rule=few after=2.1 moved=0 ", 1, true) ~= nil, moved[1])
	T.ok(string.find(moved[1], " gain=0 slowed=no", 1, true) ~= nil, moved[1])
	-- The ally carries the slow: the orb is bouncing there.
	mark(near[1], { modifier_lich_chainfrost_slow = true })
	T.stub.time = T.stub.time + 0.5
	T.eq(ChainFrost.Consider(bot), true)
	T.ok(string.find(lines("chain-frost-spread")[2], "why=slow rule=few", 1, true) ~= nil)
	-- Long after the cast and the last mark: the window is closed, nothing is read.
	mark(near[1], {})
	T.stub.time = T.stub.time + 20
	T.eq(ChainFrost.Consider(bot), false) -- the cast's result line closes here
	T.eq(#lines("chain-frost-result"), 1)
	listed = 0
	T.eq(ChainFrost.Consider(bot), false)
	T.eq(listed, 0, "the window closed: no unit list is read")
end)

T.test("chain frost: a crowd stays, an unlimited orb makes it leave, an immune bot stays (#543)", function()
	local ChainFrost, hook = load()
	local bot = GetBot()
	local near = place(bot, 4)
	hook.cast(enemyCast(near[1]))
	T.stub.time = T.stub.time + 0.1
	T.eq(ChainFrost.Consider(bot), false, "four other units in bounce range: the bounces are shared")
	local stay = lines("chain-frost-stay")
	T.eq(#stay, 1)
	T.ok(string.find(stay[1], "why=cast rule=crowd heroes=4 creeps=0", 1, true) ~= nil, stay[1])

	-- Three heroes and two creeps count the same.
	ChainFrost, hook = load()
	bot = GetBot()
	near = place(bot, 3)
	bot.GetNearbyCreeps = function(_, radius, enemy)
		T.eq(radius, 550)
		T.eq(enemy, false)
		return { {}, {} }
	end
	hook.cast(enemyCast(near[1]))
	T.stub.time = T.stub.time + 0.1
	T.eq(ChainFrost.Consider(bot), false)
	T.ok(string.find(lines("chain-frost-stay")[1], "rule=crowd heroes=3 creeps=2", 1, true) ~= nil)

	-- The caster has the talent: leave even from a crowd.
	ChainFrost, hook = load()
	bot = GetBot()
	near = place(bot, 4)
	hook.cast(enemyCast(near[1], {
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
	}))
	T.stub.time = T.stub.time + 0.1
	T.eq(ChainFrost.Consider(bot), true)
	T.ok(string.find(lines("chain-frost-spread")[1], "rule=unlimited heroes=4 creeps=0", 1, true) ~= nil)
	T.ok(string.find(lines("chain-frost-spread")[1], "level=25 unlimited=yes", 1, true) ~= nil)

	-- The caster is level 25 and more and did not take the talent: the read "no" stands, the crowd stays. (The first
	-- games of the rule printed unlimited=? on every decision whose cast line read unlimited=no.)
	ChainFrost, hook = load()
	bot = GetBot()
	near = place(bot, 4)
	hook.cast(enemyCast(near[1], {
		caster = {
			GetLevel = function()
				return 27
			end,
			GetAbilityByName = function()
				return {
					IsTrained = function()
						return false
					end,
				}
			end,
		},
	}))
	T.stub.time = T.stub.time + 0.1
	T.eq(ChainFrost.Consider(bot), false, "level 27 without the talent: shared in a crowd")
	T.ok(string.find(lines("chain-frost-stay")[1], "rule=crowd heroes=4 creeps=0", 1, true) ~= nil)
	T.ok(
		string.find(lines("chain-frost-stay")[1], "level=27 unlimited=no", 1, true) ~= nil,
		lines("chain-frost-stay")[1]
	)

	-- A debuff-immune bot is not a target.
	ChainFrost, hook = load()
	bot = GetBot()
	near = place(bot, 1)
	bot.IsMagicImmune = function()
		return true
	end
	hook.cast(enemyCast(near[1]))
	T.stub.time = T.stub.time + 0.1
	T.eq(ChainFrost.Consider(bot), false)
	T.eq(#lines("chain-frost-spread"), 0)
end)

T.test(
	"chain frost: the bot keeps away from a unit that carries the orb; our own cast only opens the window",
	function()
		local ChainFrost, hook = load()
		local bot = GetBot()
		local near = place(bot, 1)
		-- The carrier stands between the bounce range and the watch range, with Frostbound: nobody else is near.
		near[1]._loc = bot._loc + Vector(650, 0, 0)
		hook.cast(enemyCast(nil))
		T.stub.time = T.stub.time + 3
		T.eq(ChainFrost.Consider(bot), false, "no mark yet")
		mark(near[1], { modifier_lich_chainfrost_frostbound = true })
		T.eq(ChainFrost.Consider(bot), true, "the orb waits on a unit 650 away: keep out of its range")
		T.ok(string.find(lines("chain-frost-spread")[1], "why=frostbound rule=few heroes=0 creeps=0", 1, true) ~= nil)

		-- The bot itself carries the slow and nobody is near: nothing to bounce to.
		ChainFrost, hook = load()
		bot = GetBot()
		place(bot, 0)
		hook.cast(enemyCast(bot))
		mark(bot, { modifier_lich_chainfrost_slow = true })
		T.stub.time = T.stub.time + 0.1
		T.eq(ChainFrost.Consider(bot), false)

		-- Our own Lich casts: no target of ours, but a reflected orb shows by its marks.
		ChainFrost, hook = load()
		bot = GetBot()
		near = place(bot, 1)
		hook.cast({
			spell = "lich_chain_frost",
			team = GetTeam(),
			heroName = "npc_dota_hero_lich",
			location = near[1]._loc,
		})
		T.eq(#lines("chain-frost-cast"), 0, "our own cast is not logged as coming at us")
		T.stub.time = T.stub.time + 0.1
		T.eq(ChainFrost.Consider(bot), false, "our own cast is not a threat by itself")
		mark(near[1], { modifier_lich_chainfrost_slow = true })
		T.eq(ChainFrost.Consider(bot), true, "an ally slowed by a Chain Frost: it came back at us")
	end
)

T.test("chain frost result: what a cast did to the team, one line per cast (#543)", function()
	local ChainFrost, hook = load()
	local bot = GetBot()
	place(bot, 0)
	ChainFrost.Consider(bot)
	T.eq(#lines("chain-frost-result"), 0, "no cast: nothing is followed")
	hook.cast(enemyCast(nil))
	-- Two far heroes carry the slow for a second, one of them for a second more, then nobody.
	local first, second = nil, nil
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if member ~= bot then
			if first == nil then
				first = member
			elseif second == nil then
				second = member
			end
		end
	end
	mark(first, { modifier_lich_chainfrost_slow = true })
	mark(second, { modifier_lich_chainfrost_slow = true })
	for _ = 1, 5 do
		T.stub.time = T.stub.time + 0.2
		ChainFrost.Consider(bot)
		ChainFrost.Consider(bot) -- the same moment again: not a second sample
	end
	mark(second, {})
	for _ = 1, 5 do
		T.stub.time = T.stub.time + 0.2
		ChainFrost.Consider(bot)
	end
	mark(first, {})
	T.eq(#lines("chain-frost-result"), 0, "still followed while a hero carries the slow")
	for _ = 1, 20 do
		T.stub.time = T.stub.time + 0.5
		ChainFrost.Consider(bot)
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
	-- A second cast while one is still followed closes the first at once.
	hook.cast(enemyCast(nil))
	hook.cast(enemyCast(nil))
	T.eq(#lines("chain-frost-result"), 2)
end)

T.test("chain frost own cast: a bot's own Chain Frost going on cooldown is counted (#543)", function()
	local ChainFrost = load()
	local bot = GetBot()
	ChainFrost.Consider(bot)
	T.eq(#lines("chain-frost-own-cast"), 0, "a hero without the spell")
	local cooldown = 0
	bot._chainFrostOwn = {
		GetCooldownTimeRemaining = function()
			return cooldown
		end,
	}
	ChainFrost.Consider(bot)
	cooldown = 100
	ChainFrost.Consider(bot)
	T.eq(#lines("chain-frost-own-cast"), 1)
	T.ok(string.find(lines("chain-frost-own-cast")[1], "lina chain-frost-own-cast cooldown=100.0", 1, true) ~= nil)
	cooldown = 99
	ChainFrost.Consider(bot)
	T.eq(#lines("chain-frost-own-cast"), 1, "counting down: no new line")
end)

T.test("chain frost: the outpost mode asks the module and reads no projectile for it (#543)", function()
	local src = T.read("bots/mode_outpost_generic.lua")
	T.ok(string.find(src, '/lib/systems/chain_frost").Consider(bot)', 1, true) ~= nil)
	T.ok(string.find(src, "GetIncomingTrackingProjectiles", 1, true) == nil, "no projectile read in the outpost mode")
	local module = T.read("bots/lib/systems/chain_frost.lua")
	local _, reads = string.gsub(module, ":GetIncomingTrackingProjectiles%(", "")
	T.eq(reads, 0, "no projectile read in the rule")
end)
