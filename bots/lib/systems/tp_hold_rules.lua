-- Teleport hold rules (#317). Pure functions for ability_item_usage_generic.lua's TP hold wrapper.
--
-- Game 097, 11:29 (maintainer: "lanaya could have picked better teleport spot, not in the middle of 4 enemies"):
-- Templar Assassin's defend TP to the Dire bottom T1 logged `tp-hold why=lone-into-5 ... allies=1` and then
-- `tpscroll why=前往守塔:tower_bot` in the same second. The hold line prints once per 5s, so a later think whose
-- count passed (allies 2 against 5) went out silently. Two changes: a hold is kept for STICKY_SECONDS on the same
-- spot, and "lone" also means outnumbered by two or more, not only "fewer than 2 allies".
local TpHoldRules = {}

TpHoldRules.STICKY_SECONDS = 3
TpHoldRules.STICKY_RADIUS = 1800

-- enemies: enemy heroes near the TP target; allies: our heroes there or teleporting there, not counting the bot.
function TpHoldRules.Lone(enemies, allies)
	if (enemies or 0) < 3 then
		return false
	end
	return (allies or 0) < 2 or (allies or 0) + 1 < enemies - 1
end

-- A hold set at (hx, hy) until `untilAt` still covers a TP to (x, y) at `now`.
function TpHoldRules.Sticky(now, untilAt, hx, hy, x, y)
	if untilAt == nil or hx == nil or now >= untilAt then
		return false
	end
	local dx, dy = x - hx, y - hy
	return dx * dx + dy * dy <= TpHoldRules.STICKY_RADIUS * TpHoldRules.STICKY_RADIUS
end

-- The defended tower's label from a defend TP reason ("前往守塔:tower_bot" -> "bot"), or nil.
function TpHoldRules.DefendLane(reason)
	local reasonText = tostring(reason)
	if string.find(reasonText, "前往守塔", 1, true) == nil then
		return nil
	end
	return string.match(reasonText, "tower_(%a+)$")
end

-- Fallback landings for a held defend TP, nearest the fight first: the lane's tier 2, then tier 3. Each entry is
-- { tier =, x =, y = } for an alive tower; keep those at least `minBack` closer to our fountain than the target.
-- Returns the first, or nil.
function TpHoldRules.PickFallback(towers, targetToFountain, minBack, holdAt)
	table.sort(towers, function(a, b)
		return a.tier < b.tier
	end)
	for _, tower in ipairs(towers) do
		if tower.toFountain <= targetToFountain - (minBack or 1000) and not (holdAt and holdAt(tower)) then
			return tower
		end
	end
	return nil
end

return TpHoldRules
