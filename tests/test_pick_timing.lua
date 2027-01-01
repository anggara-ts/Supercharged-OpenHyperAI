-- bots/lib/systems/pick_timing.lua: the bots pick at once when no human is still picking (#619).
local T = ...

local function timing()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/pick_timing")
end

T.test("pick times: five picks within about 2 s, the two teams in turn", function()
	local P = timing()
	local radiant = P.Times(10, false, 5)
	local dire = P.Times(10, true, 5)
	T.eq(#radiant, 5)
	T.eq(#dire, 5)
	T.near(radiant[1], 10.5, 0.001)
	T.near(radiant[5], 12.1, 0.001)
	T.near(dire[1], 10.7, 0.001)
	T.near(dire[5], 12.3, 0.001)
	-- Each Dire pick comes between two Radiant picks, so each pick sees the one before it.
	for slot = 1, 4 do
		T.ok(radiant[slot] < dire[slot] and dire[slot] < radiant[slot + 1], "turns at slot " .. slot)
	end
	-- Game 282 took 35 s from the first bot pick to the last.
	T.ok(dire[5] - radiant[1] < 2.5, "all ten within 2.5 s")
end)

T.test("pick times: a team with a human has fewer bots to schedule", function()
	local P = timing()
	local times = P.Times(0, false, 4)
	T.eq(#times, 4)
	T.near(times[4], 0.5 + 3 * P.GAP, 0.001)
end)
