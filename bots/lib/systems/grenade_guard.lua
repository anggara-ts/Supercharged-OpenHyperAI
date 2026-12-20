-- Keeps the Blood Grenade in the main inventory before 12:00 (#15, games 130-134). The rules are in swap_rules.lua.
--
-- An item that landed in a full main inventory (a purchase at the fountain, a courier delivery) sent the grenade (the
-- cheapest main item, cost 50) to the backpack, where it cannot be thrown, while branches stayed in main. Swaps cannot
-- undo that: the engine reverts a backpack item swapped into an occupied main slot (games 133/134: grenade-restore
-- result=noop 9 of 9) and refills a free main slot from the backpack within 0.5 s (a branch parked there was back
-- 0.5 s later). So the opening buy keeps one main slot free instead: a starting build with the grenade that would
-- fill all 6 slots buys one Iron Branch fewer (maintainer, 2026-12-13: "for blood grenade, 1 fewer branch is fine").
-- The first item that arrives takes the free slot; a Magic Wand later buys the missing branch.
local SwapRules = require(GetScriptDirectory() .. "/lib/systems/swap_rules")

local GrenadeGuard = {}
GrenadeGuard.Rules = SwapRules

-- The hero's buy list with one branch fewer when the rule applies (see SwapRules.OneFewerBranch). isComposite: the
-- item table of item.lua (a name with an entry there is a recipe made of parts). Prints one
-- [SHy-BUY] grenade-slot line per game.
function GrenadeGuard.OpeningBuyList(buyList, isComposite, heroName)
	local list, info = SwapRules.OneFewerBranch(buyList, isComposite)
	if info ~= nil then
		pcall(
			print,
			string.format(
				"[SHy-BUY] t=%.0f %s grenade-slot why=one-fewer-branch slots=%d branches=%d->%d",
				DotaTime(),
				(string.gsub(heroName or "-", "npc_dota_hero_", "")),
				info.slots,
				info.branches,
				info.branches - 1
			)
		)
	end
	return list
end

-- The buy routine's check before it buys itemName (SwapRules.HoldBranchForGrenade, game 213): true while a support's
-- Iron Branch waits so the last free main slot stays for the ward. lastPart: the branch completes its item.
-- position, mainFree, stashed: Fu.GetPosition, the empty main slots, the stash items (the caller reads them).
-- [SHy-BUY] grenade-slot why=hold-branch once per 60 s per bot while it waits.
function GrenadeGuard.HoldBranch(bot, itemName, lastPart, position, mainFree, stashed)
	local grenadeSlot = bot:FindItemSlot("item_blood_grenade")
	local grenadeInMain = grenadeSlot ~= nil and grenadeSlot >= 0 and grenadeSlot <= 5
	if
		not SwapRules.HoldBranchForGrenade(DotaTime(), itemName, grenadeInMain, position, mainFree, stashed, lastPart)
	then
		return false
	end
	if DotaTime() >= (bot._grenadeBranchHoldLogAt or -999) then
		bot._grenadeBranchHoldLogAt = DotaTime() + 60
		pcall(
			print,
			string.format(
				"[SHy-BUY] t=%.0f %s grenade-slot why=hold-branch item=%s free=%d stash=%d grenade=%d",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				(string.gsub(tostring(itemName), "^item_", "")),
				mainFree or -1,
				stashed or -1,
				grenadeSlot or -1
			)
		)
	end
	return true
end

return GrenadeGuard
