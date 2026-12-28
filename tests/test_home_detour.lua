-- The walk home round an enemy tower (#12, bots/lib/systems/home_detour.lua): GeneratePath's answer is read in either
-- order, and an error drops the detour and prints, instead of failing unseen on every think (games 074 to 253).
local T = ...
local Stub = T.stub

local function count(pattern)
	local n = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(tostring(line), pattern, 1, true) then
			n = n + 1
		end
	end
	return n
end

-- Round Dire's mid tier 2 through their jungle side (the path of the rules test, game 072).
local function roundPath()
	return { Vector(3600, 1500, 128), Vector(3000, 900, 128), Vector(1800, 1000, 128), Vector(0, -200, 128) }
end

-- Radiant's Puck walks home in retreat mode from behind Dire's mid tier 2; answer(callback) plays the engine.
local function behindTower(answer)
	local bot = Stub.reset({ hero = "npc_dota_hero_puck", slot = 2, time = 600 })
	bot._loc = Vector(3300, 2900, 128)
	local tower = {
		IsNull = function()
			return false
		end,
		IsAlive = function()
			return true
		end,
		GetAttackRange = function()
			return 700
		end,
		GetLocation = function()
			return Vector(2593, 2170, 128)
		end,
		GetUnitName = function()
			return "npc_dota_badguys_tower2_mid"
		end,
	}
	bot.GetNearbyTowers = function()
		return { tower }
	end
	bot.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	rawset(_G, "GeneratePath", function(_, _, _, callback)
		answer(callback)
	end)
	Stub.printed = {}
	return bot, require(GetScriptDirectory() .. "/lib/systems/home_detour")
end

-- GeneratePath is no stub of ours: take it away again, also after a failed check.
local function detourTest(name, fn)
	T.test(name, function()
		local ok, err = pcall(fn)
		rawset(_G, "GeneratePath", nil)
		if not ok then
			error(err, 0)
		end
	end)
end

detourTest("home detour: the path is walked, whichever way round the engine hands it back", function()
	for _, order in ipairs({ "distance first", "waypoints first" }) do
		local bot, Detour = behindTower(function(callback)
			if order == "distance first" then
				callback(6200, roundPath())
			else
				callback(roundPath(), 6200)
			end
		end)
		T.eq(Detour.SafeDesire(bot), nil, order .. ": the first think asks for a path")
		T.ok((Detour.SafeDesire(bot) or 0) > 1, order .. ": the next one walks it, above retreat")
		T.eq(count("tower-detour why=behind-tower"), 1, order .. ": one start line")
		T.eq(count("path=6200 waypoints=4 used=yes"), 1, order .. ": what came back")
		local target = nil
		bot.Action_MoveToLocation = function(_, location)
			target = location
		end
		T.eq(Detour.Think(bot), true, order .. ": Think gives the order")
		T.ok(target ~= nil and target.x == 3600 and target.y == 1500, order .. ": to the first waypoint")
	end
end)

detourTest("home detour: an answer nobody can read ends it with a line, not with an error", function()
	local bot, Detour = behindTower(function(callback)
		callback("6200", true)
	end)
	T.eq(Detour.SafeDesire(bot), nil, "asks")
	T.eq(Detour.SafeDesire(bot), nil, "no walk")
	T.eq(count("used=no skip=no-path"), 1, "says so")
	T.eq(count("back=string,boolean"), 1, "and what came back")
	T.eq(count("[SHy-ERROR]"), 0, "no error")
	T.eq(bot._homeDetour, nil, "nothing left over")
end)

detourTest("home detour: an error is printed three times at most and leaves nothing behind", function()
	local bot, Detour = behindTower(function() end)
	bot.GetNearbyTowers = function()
		error("no towers today")
	end
	for i = 1, 5 do
		Stub.time = 600 + 10 * i
		bot._homeDetour = { used = false } -- half set up, as after a bad answer
		if i > 1 then
			bot._homeDetour = nil
		end
		T.eq(Detour.SafeDesire(bot), nil, "no desire, think " .. i)
		T.eq(bot._homeDetour, nil, "dropped, think " .. i)
	end
	T.eq(count("[SHy-ERROR]"), 3, "three lines per bot")
	T.ok(count("home-detour:") == 3 and count("puck") >= 3, "with the hero and the rule")
end)

detourTest("home detour: the outpost mode takes the walk", function()
	local bot = behindTower(function(callback)
		callback(6200, roundPath())
	end)
	local ok, err = Stub.load("mode_outpost_generic")
	T.ok(ok, tostring(err))
	pcall(GetDesire) -- asks for the path; the rest of the mode may miss a stub here
	T.near(GetDesire(), 1.15, 1e-9, "its desire is the detour's")
	T.ok(bot._homeDetour ~= nil and bot._homeDetour.used == true, "and the walk is on")
end)
