-- bots/heroes/hero_viper.lua X.SetPoisonAutocast (#118, game 106): at Roshan, one think without the on-reason turned
-- Poison Attack's autocast off, and it flipped on / off every 3-4 s (21:44-22:08). An on-reason now keeps it on 4 s.
local T = ...
local Stub = T.stub

-- Viper with a Poison Attack whose autocast state the test can read.
local function viper()
	local bot = Stub.reset({ hero = "npc_dota_hero_viper", slot = 2, time = 1300 })
	local ok, X = Stub.load("bots/heroes/hero_viper")
	if not ok then
		error(tostring(X), 0)
	end
	local poison = bot:GetAbilityByName("viper_poison_attack")
	local state = { on = false }
	poison.GetAutoCastState = function()
		return state.on
	end
	poison.ToggleAutoCast = function()
		state.on = not state.on
	end
	return X, state
end

local function printed(text)
	local n = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, text, 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("viper: an on-reason keeps Poison Attack's autocast on for 4 s (game 106, Roshan t=1304-1328)", function()
	local X, state = viper()
	Stub.time = 1304
	T.eq(X.SetPoisonAutocast(true, "roshan"), true, "turned on")
	T.ok(state.on, "on")
	Stub.time = 1307
	T.eq(X.SetPoisonAutocast(false, "idle"), false, "3 s after the last on-reason: kept")
	T.ok(state.on, "still on")
	Stub.time = 1307.5
	X.SetPoisonAutocast(true, "roshan")
	Stub.time = 1311
	T.eq(X.SetPoisonAutocast(false, "idle"), false, "the on-reason at 1307.5 renewed it")
	Stub.time = 1311.6
	T.eq(X.SetPoisonAutocast(false, "idle"), true, "4 s without an on-reason: off")
	T.ok(not state.on, "off")
	T.eq(printed("poison-autocast off why=idle"), 1, "the off line")
end)

T.test("viper: low mana turns the autocast off at once, and on / off log on their own throttles", function()
	local X, state = viper()
	Stub.time = 1320
	X.SetPoisonAutocast(true, "roshan")
	Stub.time = 1321
	T.eq(X.SetPoisonAutocast(false, "low-mana"), true, "low mana: off at once")
	T.ok(not state.on, "off")
	T.eq(printed("poison-autocast on why=roshan"), 1, "the on line")
	T.eq(printed("poison-autocast off why=low-mana"), 1, "the off line, 1 s after the on line")
end)
