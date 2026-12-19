-- #165, game 188: help-core keeps team roam once it won (bots/lib/systems/team_roam_rules.lua HelpCoreAllowed).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/team_roam_rules")
end

T.test("team roam rules: help-core keeps team roam once it won (#165, game 188 t=1326-1331)", function()
	local R = rules()
	-- Not in another fight mode (attack, roam, defend ally): help-core would pull the bot off its own target.
	T.ok(not R.HelpCoreAllowed(true, false), "attack / roam / defend ally")
	T.ok(R.HelpCoreAllowed(false, false), "push, farm, laning")
	T.ok(R.HelpCoreAllowed(true, true), "team roam itself")
	-- Game 188, Sniper at the bot push: help-core raw 0.81, push_tower_bot 0.41. Each think the mode with the higher
	-- desire runs next; count how often the mode changes over 10 thinks.
	local push, raw = 0.41, 0.81
	local function changes(gate)
		local inRoam, flips = false, 0
		for _ = 1, 10 do
			local helping = gate(inRoam, inRoam)
			local roam = helping and R.AdjustDesire(raw, not inRoam, false) or 0
			local nextRoam = roam > push
			if nextRoam ~= inRoam then
				flips = flips + 1
			end
			inRoam = nextRoam
		end
		return flips, inRoam
	end
	local oldFlips = changes(function(goingOnSomeone)
		return not goingOnSomeone
	end)
	T.eq(oldFlips, 10, "the old gate: team roam and the push swap every think (the 15 changes in 5 s)")
	local newFlips, endsInRoam = changes(R.HelpCoreAllowed)
	T.eq(newFlips, 1, "one change: push -> team roam")
	T.ok(endsInRoam, "and team roam keeps the help")
	T.eq(R.AdjustDesire(raw, true, false), 0.5, "the push cut still applies while pushing (0.5 > 0.41 wins)")
	T.eq(R.AdjustDesire(raw, false, false), raw, "and lifts once team roam runs: no drop under the push")
end)
