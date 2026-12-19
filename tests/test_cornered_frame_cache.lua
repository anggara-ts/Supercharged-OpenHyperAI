-- #486: AbilityContext.IsCornered is asked by both Build() and the ability-item think on the
-- same frame. Its two nearby-hero scans cannot change within a frame, so the answer is cached
-- on the unit by GameTime(). A test that changes enemies must move the clock like a real frame.
local T = ...
local Stub = T.stub
local FRAME = 1 / 30

T.test("AbilityContext.IsCornered: keeps one answer per frame, re-reads on the next (#486)", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 600 })
	bot._hp = 80
	bot.IsRooted = function()
		return true
	end
	-- No allies near: otherwise the "at most one friend" rule answers false on its own.
	for i = 2, 5 do
		Stub.teams[TEAM_RADIANT][i]._alive = false
	end
	local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")

	-- No enemy near: the answer is false.
	T.eq(AbilityContext.IsCornered(bot), false, "no enemies: not cornered")

	-- Three enemies walk in during the same frame. The cached answer stands.
	local dire = Stub.teams[TEAM_DIRE]
	for i = 1, 3 do
		dire[i]._loc = bot:GetLocation() + Vector(100 * i, 0, 0)
	end
	T.eq(AbilityContext.IsCornered(bot), false, "same frame keeps the earlier answer")
	T.eq(AbilityContext.IsCornered(bot), false, "and again")

	-- A real new frame sees the enemies and the root.
	Stub.time = Stub.time + FRAME
	T.eq(AbilityContext.IsCornered(bot), true, "next frame is cornered")
end)
