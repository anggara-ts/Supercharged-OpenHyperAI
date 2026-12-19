-- bots/lib/systems/tormentor_take_rules.lua and Fu.IsDoingTormentor (#495). Our Tormentor take runs in
-- mode_assemble_with_humans_generic.lua (BOT_MODE_ASSEMBLE_WITH_HUMANS, `bot.tormentor_state`); Fu.IsDoingTormentor read
-- the side shop / watcher modes, so in game 204 (take logged as `modes=assemble_with_humans:0.60`, side_shop 0 times)
-- no Tormentor branch fired during a take, and they fired during Valve's watcher visits instead.
local T = ...
local Stub = T.stub

local WATCHER = BOT_MODE_WATCHER or 28

local function load()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 1500 })
	local R = require(GetScriptDirectory() .. "/lib/systems/tormentor_take_rules")
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	return bot, R, Fu
end

local function setMode(unit, mode)
	unit.GetActiveMode = function()
		return mode
	end
end

local function doingLines()
	local found = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "[SHy-TORMENTOR]", 1, true) and string.find(line, "doing-tormentor", 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

T.test("tormentor rules: the take is the assemble-with-humans mode with the Tormentor state on", function()
	local _, R = load()
	T.eq(R.MODE, 15, "BOT_MODE_ASSEMBLE_WITH_HUMANS (docs/BOT_API_RUNTIME.md)")
	T.ok(R.IsTake(15, true), "our mode, state on")
	T.ok(not R.IsTake(15, false), "our mode, state off: the scout walk (scout_go)")
	T.ok(not R.IsTake(15, nil), "our mode, state never set")
	T.ok(not R.IsTake(WATCHER, true), "Valve's watcher mode is not a take")
	T.ok(not R.IsTake(BOT_MODE_SIDE_SHOP, true), "side shop mode is not a take")
	T.ok(not R.IsTake(BOT_MODE_ROSHAN, true), "another mode while the state is on")
end)

T.test("tormentor rules: the retreat exemption holds only in the Tormentor fight", function()
	local _, R = load()
	T.ok(R.RetreatExempt(300, true), "hitting the Tormentor")
	T.ok(R.RetreatExempt(R.RETREAT_EXEMPT_RADIUS, true), "target is the Tormentor, at the edge")
	T.ok(not R.RetreatExempt(R.RETREAT_EXEMPT_RADIUS + 1, true), "past it")
	-- The gather spots are ~870 to ~1360 from their Tormentor (map_info.lua): waiting there is not the fight.
	T.ok(not R.RetreatExempt(870, false), "waiting at the Dire day gather spot")
	T.ok(not R.RetreatExempt(1360, false), "waiting at the Radiant day gather spot")
	T.ok(not R.RetreatExempt(6000, false), "on the walk")
	T.ok(not R.RetreatExempt(nil, true), "no distance")
end)

T.test("Fu.IsDoingTormentor: watcher and side shop trips are not the Tormentor", function()
	local bot, _, Fu = load()
	bot.tormentor_state = true
	setMode(bot, WATCHER)
	T.ok(not Fu.IsDoingTormentor(bot), "watcher mode")
	setMode(bot, BOT_MODE_SIDE_SHOP)
	T.ok(not Fu.IsDoingTormentor(bot), "side shop mode")
	bot.tormentor_state = false
	setMode(bot, BOT_MODE_ASSEMBLE_WITH_HUMANS)
	T.ok(not Fu.IsDoingTormentor(bot), "our mode with the state off (scout walk)")
	T.eq(#doingLines(), 0, "no doing-tormentor line")
end)

T.test("Fu.IsDoingTormentor: true on our take, logged once per take", function()
	local bot, _, Fu = load()
	bot.tormentor_state = true
	setMode(bot, BOT_MODE_ASSEMBLE_WITH_HUMANS)
	T.ok(Fu.IsDoingTormentor(bot), "take on")
	T.ok(Fu.IsDoingTormentor(bot), "still on")
	T.eq(#doingLines(), 1, "one line for the take")
	local line = doingLines()[1]
	T.ok(string.find(line, "lich", 1, true) ~= nil and string.find(line, "t=", 1, true) ~= nil, "names the hero and t=")
	-- Another mode wins for a moment inside the take: no second line when ours comes back.
	setMode(bot, BOT_MODE_RETREAT)
	T.ok(not Fu.IsDoingTormentor(bot), "retreat active")
	setMode(bot, BOT_MODE_ASSEMBLE_WITH_HUMANS)
	T.ok(Fu.IsDoingTormentor(bot), "back on")
	T.eq(#doingLines(), 1, "same take, still one line")
	-- The take ends (state off) and a new one starts: a new line.
	bot.tormentor_state = false
	T.ok(not Fu.IsDoingTormentor(bot), "take over")
	bot.tormentor_state = true
	T.ok(Fu.IsDoingTormentor(bot), "next take")
	T.eq(#doingLines(), 2, "a line for the next take")
end)
