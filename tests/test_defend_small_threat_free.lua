-- defend.lua basePushWindow.SmallThreatFree (#87 x #400, game 138 74:02): in a long dead3 window with one enemy hero on
-- our high ground, #87 sends one hero; the base rim floor leaves every other bot to the window's push.
local T = ...
local Stub = T.stub

T.test("base rim floor: a bot #87 did not send keeps the window's push", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_huskar", team = TEAM_DIRE, time = 4443 })
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	local Window = Defend.BasePushWindow
	local saved = Window.push
	local sent = false
	Window.push = {
		SmallThreatKept = function()
			return true
		end,
		SmallThreatSent = function()
			return sent
		end,
	}
	T.eq(Window.SmallThreatFree(bot), true, "kept, not sent: free")
	T.eq(Window.Floor(bot, LANE_TOP, { enemyNear = 21, loc = Vector(-6000, 2000, 0) }, 0.85), 0.85, "no raise")
	T.eq(bot._basePushFloor, nil, "no floor key")
	sent = true
	T.eq(Window.SmallThreatFree(bot), false, "the sent bot answers the threat")
	Window.push = {}
	T.eq(Window.SmallThreatFree(bot), false, "a build without #87's functions: as before")
	Window.push = saved
end)
