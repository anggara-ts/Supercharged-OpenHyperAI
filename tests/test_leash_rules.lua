-- bots/lib/systems/leash_rules.lua (#348, live game on build 3f2b3ab): a leash blocks a ROOT_DISABLES spell or item
-- like a root, but IsRooted() misses it; Techies ordered Blast Off under Dream Coil every think and the engine refused
-- each one ("(73) Ability can't be used while rooted"). Fu.RootedOrLeashedWhy reads both; Techies' Blast Off and
-- Magnus's Skewer skip with [SHy-LEASH] skip, and the order watch names any other sender ([SHy-LEASH] order).
local T = ...
local Stub = T.stub

local WITH_PUCK = {
	"npc_dota_hero_puck",
	"npc_dota_hero_axe",
	"npc_dota_hero_sniper",
	"npc_dota_hero_lich",
	"npc_dota_hero_pudge",
}
local NO_LEASHER = {
	"npc_dota_hero_axe",
	"npc_dota_hero_sniper",
	"npc_dota_hero_lich",
	"npc_dota_hero_pudge",
	"npc_dota_hero_zuus",
}

-- The bot's modifiers and root, read through the class methods (as the engine's), so every wrapper sees them.
-- allies: the stub's default team has a Tidehunter, so a game without a leasher sets both teams.
local function setState(enemies, hero, allies)
	local bot = Stub.reset({
		hero = hero or "npc_dota_hero_techies",
		time = 600,
		enemies = enemies or WITH_PUCK,
		allies = allies,
	})
	local reads = { modifier = 0 }
	CDOTA_Bot_Script.HasModifier = function(unit, name)
		reads.modifier = reads.modifier + 1
		return unit._mods ~= nil and unit._mods[name] == true
	end
	CDOTA_Bot_Script.IsRooted = function(unit)
		return unit._rooted == true
	end
	return bot, reads
end

local function lines(word)
	local found = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "[SHy-LEASH]", 1, true) and string.find(line, word, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

local function nextFrame()
	Stub.time = Stub.time + 1 / 30
end

T.test("leash rules: modifier names, the ROOT_DISABLES set from the game files", function()
	setState()
	local R = require(GetScriptDirectory() .. "/lib/systems/leash_rules")
	local function has(set)
		return function(_, name)
			return set[name] == true
		end
	end
	T.eq(R.WhyFrom(has({ modifier_puck_coiled = true }), {}), "coil", "Dream Coil")
	T.eq(R.WhyFrom(has({ modifier_slark_pounce_leash = true }), {}), "pounce", "Pounce")
	T.eq(R.WhyFrom(has({ modifier_tidehunter_dead_in_the_water = true }), {}), "anchor", "Dead in the Water")
	T.eq(R.WhyFrom(has({ modifier_grimstroke_soul_chain = true }), {}), nil, "Soulbind is not read")
	T.eq(R.WhyFrom(has({}), {}), nil, "nothing")
	T.eq(R.BlockedWhy(true, "coil"), "rooted", "a root first")
	T.eq(R.BlockedWhy(false, "coil"), "coil")
	T.eq(R.BlockedWhy(false, nil), nil)
	local count = 0
	for _ in pairs(R.ROOT_DISABLES) do
		count = count + 1
	end
	T.eq(count, 68, "68 ROOT_DISABLES names in scripts/npc 2026-12-11")
	for _, name in ipairs({
		"techies_suicide",
		"magnataur_skewer",
		"item_blink",
		"item_tpscroll",
		"puck_ethereal_jaunt",
	}) do
		T.eq(R.RootDisables(name), true, name)
	end
	-- Moves the caster by its tooltip, but not flagged: the engine does not refuse it while rooted.
	T.eq(R.RootDisables("puck_waning_rift"), false, "Waning Rift")
	T.eq(R.RootDisables("item_travel_boots"), false, "Boots of Travel carry no flag")
	T.eq(R.RootDisables(nil), false)
	T.eq(R.LogDue(nil, 10), true)
	T.eq(R.LogDue(9, 10), false)
	T.eq(R.LogDue(7, 10), true)
end)

T.test("leash rules: Fu.RootedOrLeashedWhy reads a root and the coil, once per frame (#348)", function()
	local bot, reads = setState()
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	T.eq(Fu.RootedOrLeashedWhy(bot), nil, "free")
	T.eq(Fu.IsRootedOrLeashed(bot), false)
	nextFrame()
	bot._mods = { modifier_puck_coiled = true }
	T.eq(Fu.RootedOrLeashedWhy(bot), "coil", "coiled: IsRooted() false, the leash still blocks")
	T.eq(Fu.LeashWhy(bot), "coil")
	local before = reads.modifier
	T.eq(Fu.RootedOrLeashedWhy(bot), "coil", "same frame")
	T.eq(reads.modifier, before, "no second modifier read in the frame")
	nextFrame()
	bot._rooted = true
	T.eq(Fu.RootedOrLeashedWhy(bot), "rooted", "a root wins")
	T.eq(Fu.LeashWhy(bot), "coil", "the leash alone")
	nextFrame()
	bot._rooted, bot._mods = false, {}
	T.eq(Fu.RootedOrLeashedWhy(bot), nil, "the coil broke")
	T.eq(Fu.RootedOrLeashedWhy(nil), nil, "nil unit")
end)

T.test("leash rules: no modifier read in a game without Puck, Slark or Tidehunter", function()
	local bot, reads = setState(NO_LEASHER, nil, {
		"npc_dota_hero_juggernaut",
		"npc_dota_hero_lina",
		"npc_dota_hero_lion",
		"npc_dota_hero_rubick",
		"npc_dota_hero_crystal_maiden",
	})
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local before = reads.modifier
	bot._mods = { modifier_puck_coiled = true }
	T.eq(Fu.LeashWhy(bot), nil, "no leasher picked")
	T.eq(reads.modifier, before, "no read")
	bot._rooted = true
	T.eq(Fu.RootedOrLeashedWhy(bot), "rooted", "a root still counts")
end)

T.test("leash rules: Techies does not order Blast Off under Dream Coil, one skip line (#348)", function()
	local bot = setState()
	local ok, X = Stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local blast = bot:GetAbilityByName("techies_suicide")
	blast.IsFullyCastable = function()
		return true
	end
	blast.IsHidden = function()
		return false
	end
	bot._mods = { modifier_puck_coiled = true }
	T.eq(X.ConsiderBlastOff(), BOT_ACTION_DESIRE_NONE, "coiled")
	T.eq(X.ConsiderBlastOff(true), BOT_ACTION_DESIRE_NONE, "the Soul Ring caller too")
	local skip = lines("skip spell=techies_suicide")
	T.eq(#skip, 1, "one line per 3 s")
	T.ok(
		skip[1] ~= nil and string.find(skip[1], "techies skip spell=techies_suicide why=coil", 1, true) ~= nil,
		skip[1]
	)
	Stub.time = Stub.time + 3
	bot._mods, bot._rooted = {}, true
	T.eq(X.ConsiderBlastOff(), BOT_ACTION_DESIRE_NONE, "rooted")
	T.eq(#lines("why=rooted"), 1, "the root has its own line")
end)

T.test("leash rules: Magnus does not order Skewer or a Blink combo under Dream Coil (#348)", function()
	local bot = setState(nil, "npc_dota_hero_magnataur")
	local ok, X = Stub.load("bots/heroes/hero_magnataur")
	T.ok(ok, tostring(X))
	local skewer = bot:GetAbilityByName("magnataur_skewer")
	skewer.IsFullyCastable = function()
		return true
	end
	bot._mods = { modifier_puck_coiled = true }
	T.eq(X.ConsiderSkewer(), BOT_ACTION_DESIRE_NONE, "coiled")
	T.eq(#lines("magnataur skip spell=magnataur_skewer why=coil"), 1)
end)

T.test("leash rules: the order watch names a leap ordered under the coil, and lets it through (#348)", function()
	local bot = setState()
	local sent = 0
	CDOTA_Bot_Script.Action_UseAbility = function()
		sent = sent + 1
	end
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	local function ability(name)
		return {
			GetName = function()
				return name
			end,
			IsHidden = function()
				return false
			end,
		}
	end
	bot:Action_UseAbility(ability("item_tpscroll"))
	T.eq(sent, 1, "free: sent")
	T.eq(#lines("order"), 0, "free: no line")
	nextFrame()
	bot._mods = { modifier_puck_coiled = true }
	bot:Action_UseAbility(ability("item_tpscroll"))
	bot:Action_UseAbility(ability("item_tpscroll"))
	bot:Action_UseAbility(ability("item_magic_wand"))
	T.eq(sent, 4, "log only: every order still reaches the engine")
	local order = lines("order spell=item_tpscroll")
	T.eq(#order, 1, "one line per 3 s per spell")
	T.ok(
		order[1] ~= nil and string.find(order[1], "why=coil method=Action_UseAbility", 1, true) ~= nil,
		tostring(order[1])
	)
	T.eq(#lines("item_magic_wand"), 0, "a cast a leash does not block")
end)
