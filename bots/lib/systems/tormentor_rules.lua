-- Shared bot system: pure Tormentor rules (#495), no bot API calls, so they are tested without a game.
--
-- Our Tormentor take runs in mode_assemble_with_humans_generic.lua: that file replaces Valve's assemble-with-humans
-- mode, and its GetDesire is above zero only for the take (`bot.tormentor_state` true, reason do_tormentor) or for the
-- lone scout walk that checks whether the Tormentor is up (state still false, reason scout_go). So "doing the
-- Tormentor" is that mode active while the state is on. It used to read BOT_MODE_SIDE_SHOP / BOT_MODE_WATCHER (the
-- upstream layout, where the Tormentor ran in a side shop mode file): game 204 shows the take as
-- `modes=assemble_with_humans:0.60` and side_shop 0 times, so the Tormentor branches never fired during a take, and
-- they fired during Valve's own watcher visits instead.
local TormentorRules = {}

-- BOT_MODE_ASSEMBLE_WITH_HUMANS is 15 in the game's bot API (docs/BOT_API_RUNTIME.md, the [SHy-API] dump).
TormentorRules.MODE = BOT_MODE_ASSEMBLE_WITH_HUMANS or 15

-- The retreat mode's Tormentor exemption (no retreat above 20% HP, like at Roshan) only holds this close to the
-- Tormentor: the Tormentor's hits are the reason for it, and a take also covers the walk across the map and the wait
-- at the gather spot (Fu.GetTormentorWaitingLocation is ~1350 from the Tormentor, bots/lib/general_utils/map_info.lua).
TormentorRules.RETREAT_EXEMPT_RADIUS = 1600

-- Is a unit in this active mode, with this Tormentor state, on our Tormentor take?
function TormentorRules.IsTake(activeMode, tormentorState)
	return tormentorState == true and activeMode == TormentorRules.MODE
end

-- Does the retreat mode's Tormentor exemption hold at this distance from the Tormentor?
function TormentorRules.RetreatExempt(distanceToTormentor)
	return distanceToTormentor ~= nil and distanceToTormentor <= TormentorRules.RETREAT_EXEMPT_RADIUS
end

return TormentorRules
