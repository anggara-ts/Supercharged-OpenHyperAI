-- Pure rules for giving an allied hero a Tango (#15, game 111 1:50): plain values in, so
-- tests/test_tango_give_rules.lua can check them without the bot API.
--
-- Game data (scripts/npc/items.txt, item_tango, read 2026-12-05 from the d2vpkr copy; the Valve datafeed
-- itemdata item_id=44 agrees): AbilityBehavior UNIT_TARGET, target TREE | CUSTOM (an allied hero gets one Tango),
-- AbilityCastRange 165, AbilityCastPoint 0.0. Unverified: that the give to an ally uses the same 165 (the data has
-- one cast range; the dist= of a result=given line shows it). The caller reads the range from the item handle
-- (GetCastRange) and falls back to CAST_RANGE.
--
-- Game 111 1:50: Crystal Maiden picked Slark from 800 away, ordered the give once and walked; the laning mode's next
-- order replaced the walk, and the team's 40s give cooldown was already spent, so nobody gave again.
local TangoGiveRules = {}

TangoGiveRules.CAST_RANGE = 165
-- An ally this much further than the cast range can still be picked: the walk is short enough that the re-issued
-- give lands before another order takes the bot elsewhere.
TangoGiveRules.PICK_MARGIN = 300
-- A latched give is dropped once the ally is this much further than the cast range (he walked off).
TangoGiveRules.LEASH_MARGIN = 450
-- A latched give that did not land in this many seconds is dropped (other orders kept replacing it).
TangoGiveRules.LATCH_CAP = 3.0
-- Seconds this bot waits before it picks an ally again after a dropped give.
TangoGiveRules.RETRY_BACKOFF = 10

local function Range(castRange)
	if type(castRange) ~= "number" or castRange <= 0 then
		return TangoGiveRules.CAST_RANGE
	end
	return castRange
end

-- The furthest ally the bot picks for a give.
function TangoGiveRules.PickRange(castRange)
	return Range(castRange) + TangoGiveRules.PICK_MARGIN
end

-- s: {
--   chargesNow     - the bot's Tango charges now (0 when the item is gone)
--   chargesAtStart - the bot's Tango charges when the give started
--   allyGotTango   - the ally holds a single Tango now (it had none when the give started)
--   allyAlive      - the ally is valid and alive
--   allyHasTango   - the ally holds a full Tango now (bought or given by someone else)
--   retreating     - the bot is in retreat mode
--   fighting       - the bot fights a hero (the give would replace its attack orders)
--   dist           - bot to ally distance
--   castRange      - the give's cast range (item handle; nil: CAST_RANGE)
--   elapsed        - seconds since the give started
-- }
-- Returns "given", "keep" (order the give again), or "dropped" and a reason. Only this bot's charge drop counts as
-- given: a single Tango in the ally's hands with this bot's charges unchanged came from another giver.
function TangoGiveRules.LatchVerdict(s)
	if (s.chargesNow or 0) < (s.chargesAtStart or 0) then
		return "given"
	end
	if s.allyGotTango then
		return "dropped", "other-gave"
	end
	if not s.allyAlive then
		return "dropped", "gone"
	end
	if s.allyHasTango then
		return "dropped", "has-tango"
	end
	if s.retreating then
		return "dropped", "retreat"
	end
	if s.fighting then
		return "dropped", "fight"
	end
	if (s.dist or math.huge) > Range(s.castRange) + TangoGiveRules.LEASH_MARGIN then
		return "dropped", "far"
	end
	if (s.elapsed or 0) > TangoGiveRules.LATCH_CAP then
		return "dropped", "override"
	end
	return "keep"
end

return TangoGiveRules
