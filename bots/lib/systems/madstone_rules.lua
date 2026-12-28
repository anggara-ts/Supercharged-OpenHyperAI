-- Madstone and the camp pick (#116; maintainer, 2026-12-23: "sure we can try. just balance between lane push vs
-- jungle"). Pure: no bot API calls, so tests/test_madstone_rules.lua can load it.
--
-- Game 240: 9 of 10 bots had no neutral item at 28:00 ([SHy-NEUTRAL] no-neutral-yet), with tier 1 open from 0:00.
-- The bot API has no Madstone count (no such method in the [SHy-API] dump), so a bot estimates its own:
-- 7.42 rules (resource/localization/dota_english.txt, DOTA_Madstone_Explaination_1/2): "Fully clear a neutral creep
-- camp to earn 2 Madstone for yourself and 1 for a random ally (Ancient camps earn 3 and 2)". The random-ally share is
-- not seen, so the estimate is low. The engine crafts the item for a bot by itself; the tier it holds comes from its
-- neutral slot and GameValues.NeutralItemTier. Tier start times and costs: GameValues.NeutralTier (neutral_items.txt).
-- The reward is an item_madstone_bundle (items.txt: madstone_primary "2 3 4", madstone_secondary "1 2 3", Turbo
-- "3 4 6" / "2 3 4"; which bundle level a camp drops is not in the files, and Turbo is not modelled here).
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

-- The bundles (game 242: the estimate stayed 0 until 30:42, because only farm-mode clears counted, 17 of 340 camp
-- switches; camps killed while laning, pushing or defending were not counted). A cleared camp drops an
-- item_madstone_bundle; the watcher in item_purchase_generic.lua sees it leave the dropped-item list and names the
-- hero nearest it on its last scan (1 s apart).
--
-- A bundle's camp is the camp nearest the bundle within BUNDLE_CAMP_RADIUS (else the camp type is unknown and the gain
-- is DEFAULT_GAIN). Game 242: bundles lay 53-589 from their camp; the two nearest camps on the map are 1292 apart, so a
-- bundle within 650 of a camp is nearer to it than to any other camp.
MadstoneRules.BUNDLE_CAMP_RADIUS = 650
-- A bundle that went counts as taken by the bot only when the bot was the nearest hero, within BUNDLE_TAKE_DIST, on the
-- last scan. Game 242: the bundles taken at age 1 s had the nearest hero 137-493 away; the "taken" ones with it
-- 667-1152 away came back into the list or were seen expiring by another bot. A tuning value: the pickup radius is
-- unverified.
MadstoneRules.BUNDLE_TAKE_DIST = 600
-- A farm clear and the bundle that camp dropped are one camp: whichever comes second within MERGE_SECONDS adds nothing.
MadstoneRules.MERGE_SECONDS = 5

-- The type of the camp nearest (x, y) within BUNDLE_CAMP_RADIUS, or nil. camps: a list of { x =, y =, type = }
-- (GetNeutralSpawners()).
function MadstoneRules.CampTypeAt(camps, x, y)
	local bestType, bestDist = nil, MadstoneRules.BUNDLE_CAMP_RADIUS
	for _, camp in ipairs(camps or {}) do
		local dx, dy = camp.x - x, camp.y - y
		local dist = math.sqrt(dx * dx + dy * dy)
		if dist <= bestDist then
			bestType, bestDist = camp.type, dist
		end
	end
	return bestType
end

-- What a bundle that left the dropped-item list was: "expired" when it lay its whole die_time (age from its first
-- sighting, the scan 1 s apart), else "taken".
function MadstoneRules.BundleFate(age, dieTime)
	return (age or 0) >= dieTime - 1 and "expired" or "taken"
end

-- Whether this bot took a bundle that went: taken, the bot the nearest hero on the last scan (bySelf), within
-- BUNDLE_TAKE_DIST.
function MadstoneRules.TakenBySelf(fate, bySelf, byDist)
	return fate == "taken" and bySelf == true and (byDist or math.huge) <= MadstoneRules.BUNDLE_TAKE_DIST
end

-- Counts one camp for the bot. s: the bot's state { est, bundleAt, clearAt } (bundleAt / clearAt: when the last bundle
-- / farm clear was counted). kind: "bundle" (a bundle this bot took) or "clear" (farm mode found its camp empty).
-- Returns the Madstone added: 0 when the other kind was counted within MERGE_SECONDS (the same camp: that count is then
-- used up, so it pairs with one event only).
function MadstoneRules.Credit(s, kind, now, campType)
	local mine, other = "clearAt", "bundleAt"
	if kind == "bundle" then
		mine, other = "bundleAt", "clearAt"
	end
	if s[other] ~= nil and math.abs(now - s[other]) <= MadstoneRules.MERGE_SECONDS then
		s[other] = nil
		return 0
	end
	s[mine] = now
	local gain = MadstoneRules.Gain(campType)
	s.est = (s.est or 0) + gain
	return gain
end

-- A counted bundle came back into the dropped-item list (out of sight for a scan, not taken; game 242: one bundle at
-- the same spot left the list three times in 20 s): takes its gain back. at: when it was counted.
function MadstoneRules.Uncredit(s, gain, at)
	s.est = math.max(0, (s.est or 0) - (gain or 0))
	if at ~= nil and s.bundleAt == at then
		s.bundleAt = nil
	end
end

-- A craft is held (s.craftTier) until the bundle watcher's next scan settles it, so the bundle that paid for the item
-- is counted first whichever of the two reads comes first (game 242: the item was in the slot on the scan that saw
-- the bundle go).
function MadstoneRules.NoteCraft(s, tier)
	s.craftTier = math.max(s.craftTier or 0, tier)
end

-- Takes a held craft's cost off. Returns the estimate before and the cost (nil, nil: no craft held).
function MadstoneRules.SettleCraft(s, tiers)
	local tier = s.craftTier
	if tier == nil then
		return nil, nil
	end
	s.craftTier = nil
	local before = s.est or 0
	s.est = MadstoneRules.AfterCraft(before, tier, tiers)
	local entry = tiers ~= nil and tiers[tier] or nil
	return before, entry ~= nil and entry.craft_cost or -1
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
