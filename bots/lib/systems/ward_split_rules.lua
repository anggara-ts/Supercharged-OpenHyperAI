-- Shared bot system: the pos-4 / pos-5 split of ward buys (#376). Pure: tests/test_ward_split_rules.lua.
--
-- Maintainer (2026-12-24, PR #396 question 11): "cap the pos-4 ward buys to a fair split with pos 5", so a pos 4's
-- own items stay on time (Techies' Soul Ring target 12:00, Arcane Boots 17:00). Games 237-242, where both supports
-- buy by the same rule (top up to 2 held of each kind, item_purchase_generic.lua):
--   - Observer Wards cost 0 (7.42 items.txt: item_ward_observer "ItemCost" "0", stock 4, one back every 135 s). Each
--     team bought about what the shop restocked (23 each in game 242, never more than 5 apart), so the team's count is
--     set by the stock, not by who buys, and an observer costs pos 4 no gold. A ward that costs nothing is never
--     skipped.
--   - Sentry Wards cost 50 (item_ward_sentry "ItemCost" "50", stock 8, one every 70 s). Techies (pos 4) bought 11-21
--     a game against Io's (pos 5) 5-13, 7-10 of them (350-500 gold) before his Soul Ring.
--   - Why pos 5 bought so few: a support holds at most 2 of each, so its buys follow its plants. Io bought 10-25 wards
--     a game (Keeper of the Light at pos 5 16-37, Techies 24-44), with 11-25 ward goals a game to Techies' 46-92, and
--     sat on full charges, so his own top-up rule stopped him. He cannot pick up what pos 4 skips: a skipped sentry is
--     mostly a sentry the team does not buy (replay of games 237-242: Radiant 17-32 sentries a game, 11-22 with this
--     rule; Dire, whose pos 5 plants, 16-36 and 15-36).
-- Rule: a pos-4 bot skips a ward that costs gold while it has bought more of that kind than the team's pos-5 bot.
-- Pos 5 stays the main buyer. With no pos-5 bot on the team, or one that is dead, the old rule applies.
local WardSplitRules = {}

-- How many more than pos 5 a pos 4 may have bought before it skips. 0: it buys while it has bought at most as many
-- as pos 5, so it ends at most one ahead.
WardSplitRules.MARGIN = 0

-- true and why when a pos-4 bot skips this ward buy, else false and why.
-- cost: the ward's gold cost; pos4Bought / pos5Bought: this game's buys of the ward by the pos 4 and the pos 5;
-- pos5State: "alive" (a bot), "dead", "human" or "none".
function WardSplitRules.Skip(cost, pos4Bought, pos5Bought, pos5State)
	if cost == nil or cost <= 0 then
		return false, "free"
	end
	if pos5State ~= "alive" then
		return false, "no-pos5"
	end
	if (pos4Bought or 0) > (pos5Bought or 0) + WardSplitRules.MARGIN then
		return true, "split"
	end
	return false, "share"
end

-- true when a buy order went through: the gold went down. A free ward never counts, and needs no count (Skip lets it
-- through).
function WardSplitRules.Bought(goldBefore, goldAfter)
	return goldBefore ~= nil and goldAfter ~= nil and goldAfter < goldBefore
end

return WardSplitRules
