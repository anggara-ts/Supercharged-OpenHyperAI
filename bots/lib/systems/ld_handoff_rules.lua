-- Pure rules for the Lone Druid -> Spirit Bear item hand-off (#341): plain values in, so tests/test_ld_handoff_rules.lua
-- can check them without the bot API. bots/lib/systems/ld_handoff.lua reads the game and calls these.
--
-- The bot API has no give-item order (docs/BOT_API_RUNTIME.md: the item orders are Action_DropItem and
-- Action_PickUpItem only), so Lone Druid drops a bear item at the bear and the bear picks it up. Game 121 looped:
-- Lone Druid picked his own drop back up (the own-drop pickup in item_purchase_generic.lua and team roam), while the
-- bear sat in its outpost leash (1.20) and its pickup (team roam ld-transfer, 0.6) rarely ran. Phase Boots went back
-- to Lone Druid four times (t=391-524) before the bear got them at t=571; the Diffusal Blade took from t=1033 to
-- t=1293.
local R = {}

R.BEAR_REACH = 800 -- the bear walks to a hand-off item this close from its outpost leash (team roam's pickup: 800)
R.LD_STEP_OFF = 300 -- Lone Druid stands at least this far from a hand-off item after the drop
R.GIVE_UP_SECS = 60 -- on the ground this long and the bear never came: Lone Druid may take it back
R.UNDROPPED_SECS = 30 -- a drop order that never put the item on the ground is forgotten after this
R.WATCH_SECS = 0.5 -- the hand-off watch reads the ground at most this often

-- Pure: should Lone Druid leave this ground item (his own drop) for the bear?
-- secsOnGround nil: not timed yet (counts as just dropped).
function R.LeaveForBear(itemName, bearItemsMap, bearAlive, bearHasIt, secsOnGround)
	if itemName == nil or bearItemsMap == nil or not bearItemsMap[itemName] then
		return false
	end
	if not bearAlive or bearHasIt then
		return false
	end
	return secsOnGround == nil or secsOnGround < R.GIVE_UP_SECS
end

-- Pure: should the bear go for a hand-off item now (from its outpost leash, which otherwise beats the pickup)?
function R.BearGoes(dist, bearHasIt, hasFreeSlot, bearHp)
	if dist == nil or bearHasIt or not hasFreeSlot then
		return false
	end
	return dist <= R.BEAR_REACH and (bearHp or 0) > 0.3
end

-- Pure: what became of a marked hand-off. "pickup": the bear holds it; "repick": Lone Druid holds it again after it
-- lay on the ground; "gone": it was on the ground and nobody of the two holds it (sold, or picked up by someone
-- else); "forget": the drop order never put it on the ground; nil: still waiting.
function R.Outcome(grounded, onGround, bearHasIt, ldHasIt, secsSinceMark)
	if bearHasIt then
		return "pickup"
	end
	if onGround then
		return nil
	end
	if grounded then
		return ldHasIt and "repick" or "gone"
	end
	if (secsSinceMark or 0) >= R.UNDROPPED_SECS then
		return "forget"
	end
	return nil
end

return R
