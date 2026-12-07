-- Shared bot system: pure rules for a farming bot and a team defend call (#165). No bot API calls, so they can be
-- tested with plain numbers. Used by bots/lib/systems/farm_defend.lua (FarmDefend.PingAnswer) for
-- bots/mode_farm_generic.lua.
--
-- Game 107, 12:34-13:20: a defend call for the Dire mid T2 made every farming bot's farm desire drop to VERYLOW
-- (`farm-left:defend_ping`), but Huskar's and Templar Assassin's defend modes never took them (their defend desire
-- was cut, e.g. by the level rule), so no mode had a real desire and they wandered at farm 0.05 / roam 0.08-0.46
-- for about a minute. Farm now yields only to a bot whose own defend mode answers the call.
local FarmDefendRules = {}

-- Defend reasons (bot._defendWhy, bots/lib/systems/defend.lua) that mean the defend logic picked this bot for that
-- lane, whatever the desire reads against farm: a human's order, a base rim assignment, the siege group-up and the
-- fights at our Ancient.
FarmDefendRules.PICKED_WHY = {
	order = true,
	["base-assign"] = true,
	["group-up"] = true,
	["ancient-heroes"] = true,
	["ancient-last-stand"] = true,
}

-- A defend desire at or above this answers the call whatever farm reads: the level the defend code already treats as a
-- commitment (pingForDefense pings above 0.5, the defend chat fires at 0.5; bots/lib/systems/defend.lua). Game 107:
-- the mid defenders read 0.48-0.60 while an unscaled farm desire read 0.60-0.65, so a plain "beats farm" would have
-- kept a fresh defender (0.55) farming where the old yield sent it.
FarmDefendRules.COMMIT_DESIRE = 0.5

local LANES = { 1, 2, 3 }

-- Which lane's defend read decides. The lane of the threatened objective when it has a read; otherwise (no lane:
-- the ping table can exist without one) the lane this bot wants to defend most.
--   lane   the threatened lane, or nil
--   reads  lane -> { desire =, why = } (only fresh reads; missing lanes have none)
-- Returns the lane and its read, or nil, nil when there is no read at all.
function FarmDefendRules.PickRead(lane, reads)
	reads = reads or {}
	if lane ~= nil then
		if reads[lane] ~= nil then
			return lane, reads[lane]
		end
		return nil, nil
	end
	local bestLane, bestRead = nil, nil
	for _, id in ipairs(LANES) do
		local read = reads[id]
		if read ~= nil and (bestRead == nil or (read.desire or 0) > (bestRead.desire or 0)) then
			bestLane, bestRead = id, read
		end
	end
	return bestLane, bestRead
end

-- Does this farming bot leave farm for the defend call?
--   trigger        "ancient" (enemy heroes at our Ancient: everybody goes), "tower" (2+ enemy heroes at an inner
--                  tower) or "ping" (the pinged lane's front objective is threatened)
--   defendDesire   this bot's final defend desire for that lane (nil: no fresh read)
--   defendWhy      the defend rule that gave it (bot._defendWhy)
--   held           this bot is in that lane's defend mode, or left it within the defend hold window
--   farmDesire     farm's own desire this frame; nil on the first check, before farm has worked it out
-- Returns answer (true = leave farm) and why:
--   leave: base, no-read (the defend mode gave no read: keep the old yield), held, picked, committed (defend desire
--          at or above COMMIT_DESIRE), defend-beats-farm
--   stay:  pending (farmDesire not known yet: ask again with it), not-picked (a defend rule cut this bot to 0),
--          defend-low (the defend desire is above 0 but below farm)
function FarmDefendRules.Answer(trigger, defendDesire, defendWhy, held, farmDesire)
	if trigger == "ancient" then
		return true, "base"
	end
	if defendDesire == nil then
		return true, "no-read"
	end
	-- A defender whose desire dips mid-fight (game 107: Keeper of the Light read defend_tower_mid 0.28 at 12:38)
	-- must not walk back to farm; but a desire cut to 0 (outnumbered, level) means its defend mode won't run.
	if held and defendDesire > 0 then
		return true, "held"
	end
	if FarmDefendRules.PICKED_WHY[defendWhy or ""] and defendDesire > 0 then
		return true, "picked"
	end
	if defendDesire >= FarmDefendRules.COMMIT_DESIRE then
		return true, "committed"
	end
	if farmDesire == nil then
		return false, "pending"
	end
	if defendDesire > farmDesire then
		return true, "defend-beats-farm"
	end
	if defendDesire <= 0 then
		return false, "not-picked"
	end
	return false, "defend-low"
end

return FarmDefendRules
