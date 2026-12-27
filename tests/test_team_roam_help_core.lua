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

T.test("team roam rules: help-core skips a fight the enemy group wins (#228, game 237 t=2742-2748)", function()
	local R = rules()
	local function why(ours, near, missing, stronger)
		return R.HelpCoreFogSkipWhy({ ours = ours, near = near, missing = missing, stronger = stronger })
	end
	-- Game 237: five Radiant within 1200 of Zeus, five Dire in sight (Io's duel line: seen=4 beside its target), the
	-- team 18865 net worth and 4.4 levels behind. As many with a lost read: skip.
	T.eq(why(5, 5, 0, false), "fog-loses", "five against five, lost read")
	-- Dire printed help-core-keep at the same ticks and won the fight: as many with a won read still helps.
	T.eq(why(5, 5, 0, true), nil, "five against five, won read")
	-- Io's own read: four of ours against the five. One fewer and lost: skip.
	T.eq(why(4, 5, 0, false), "fog-outnumbered", "one fewer, lost read")
	T.eq(why(4, 5, 0, true), nil, "one fewer with a won read: no verdict, help")
	-- Enemies out of sight but last seen near the target count like the ones in sight.
	T.eq(why(3, 1, 4, true), "fog-outnumbered", "two fewer counting the missing ones: skip whatever the read")
	T.eq(why(3, 3, 2, true), "fog-outnumbered", "three against five, won read: skip")
	-- A lone target (no other enemy hero known near it): the old help, whatever the read.
	T.eq(why(1, 1, 0, false), nil, "lone target")
	T.eq(why(2, 0, 1, false), nil, "a target only last seen, alone")
	-- More of ours: help.
	T.eq(why(4, 3, 0, false), nil, "four against three")
end)
