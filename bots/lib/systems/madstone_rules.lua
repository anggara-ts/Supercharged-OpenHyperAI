-- Madstone and the camp pick (#116; maintainer, 2026-12-23: "sure we can try. just balance between lane push vs
-- jungle"). Pure: no bot API calls, so tests/test_madstone_rules.lua can load it.
--
-- Game 240: 9 of 10 bots had no neutral item at 28:00 ([SHy-NEUTRAL] no-neutral-yet), with tier 1 open from 0:00.
-- The bot API has no Madstone count (no such method in the [SHy-API] dump), so a bot estimates its own:
-- 7.42 rules (resource/localization/dota_english.txt, DOTA_Madstone_Explaination_1/2): "Fully clear a neutral creep
-- camp to earn 2 Madstone for yourself and 1 for a random ally (Ancient camps earn 3 and 2)". The random-ally share is
-- not seen, so the estimate is low. The engine crafts the item for a bot by itself; the tier it holds comes from its
-- neutral slot and GameValues.NeutralItemTier. Tier start times and costs: GameValues.NeutralTier (neutral_items.txt).
local MadstoneRules = {}

-- Madstone for the bot that clears a camp, by camp type (FarmRules.CAMP_GOLD's types).
MadstoneRules.GAIN = { small = 2, medium = 2, large = 2, ancient = 3 }
MadstoneRules.DEFAULT_GAIN = 2

-- The camp bonus: each Madstone still needed is worth MADSTONE_GOLD gold in the camp's gold per second
-- (FarmRules.CampScore), times the share of the cost still missing, and lifts a camp at most MAX_LIFT over its own
-- score. With 10, a small or medium camp reaches the cap and a large or ancient camp gets about two thirds of it, so
-- quick camps (more Madstone per second) move up among the camps. Tuning values, not game data.
MadstoneRules.MADSTONE_GOLD = 10
MadstoneRules.MAX_LIFT = 0.3

function MadstoneRules.Gain(campType)
	return MadstoneRules.GAIN[campType or ""] or MadstoneRules.DEFAULT_GAIN
end

-- The highest tier open at now (game seconds), 0 before the first. tiers: GameValues.NeutralTier.
function MadstoneRules.OpenTier(now, tiers)
	local open = 0
	for index, tier in pairs(tiers or {}) do
		if type(index) == "number" and index > open and (now or 0) >= (tier.start_time or math.huge) then
			open = index
		end
	end
	return open
end

-- The Madstone the bot still needs for the open tier it does not hold: need, open tier, that tier's cost. need is 0
-- (and cost nil) when the bot holds the open tier or higher, or no tier is open.
function MadstoneRules.Need(now, held, estimate, tiers)
	local open = MadstoneRules.OpenTier(now, tiers)
	if open == 0 or (held or 0) >= open then
		return 0, open, nil
	end
	local cost = tiers[open].craft_cost or 0
	return math.max(0, cost - (estimate or 0)), open, cost
end

-- The estimate after the bot clears a camp of campType.
function MadstoneRules.AfterClear(estimate, campType)
	return (estimate or 0) + MadstoneRules.Gain(campType)
end

-- The estimate after a new item of tier came (the engine spent that tier's craft_cost), never below 0.
function MadstoneRules.AfterCraft(estimate, tier, tiers)
	local entry = tiers ~= nil and tiers[tier] or nil
	local cost = entry ~= nil and entry.craft_cost or 0
	return math.max(0, (estimate or 0) - cost)
end

-- The bonus added to a camp's score. c: { score (FarmRules.CampScore), walk, kill (seconds), type, need, cost }.
-- 0 when the bot needs no Madstone.
function MadstoneRules.CampBonus(c)
	local need, cost = c.need or 0, c.cost or 0
	if need <= 0 or cost <= 0 then
		return 0
	end
	local score = c.score or 0
	local seconds = math.max(1, (c.walk or 0) + (c.kill or 0))
	local useful = math.min(MadstoneRules.Gain(c.type), need)
	local raw = MadstoneRules.MADSTONE_GOLD * useful / seconds
	local share = math.min(1, need / cost)
	return math.min(raw, MadstoneRules.MAX_LIFT * score) * share
end

-- The lane slack (WaveWatch.Rules.LANE_SLACK: how much farther than the camp a lane wave may be and still win) while
-- the bot needs Madstone: shrinks with the share still missing, down to 0 (the wave then has to be as close as the
-- camp). A wave within WaveWatch.Rules.LANE_NEAR still wins whatever the need (lane first, #333).
function MadstoneRules.LaneSlack(slack, need, cost)
	if (need or 0) <= 0 or (cost or 0) <= 0 then
		return slack
	end
	return slack * (1 - math.min(1, need / cost))
end

return MadstoneRules
