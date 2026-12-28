-- Lone Druid -> Spirit Bear item hand-off (#341). The rules and the game 121 story are in ld_handoff_rules.lua.
--
-- Lone Druid drops the item at the bear (team roam ld-transfer, mode_team_roam_generic.lua) and marks it here. While
-- it waits on the ground:
--   * Lone Druid's own-drop pickups (item_purchase_generic.lua, team roam ItemOps) leave it alone (LeaveForBear),
--     and Lone Druid steps off it (StepOffPoint), so a pickup we do not control is less likely to reach it;
--   * the bear's outpost leash (mode_outpost_generic.lua) goes for it first (BearTarget).
-- [SHy-LD] t= <hero> handoff item= step=drop|leave|bear-go|pickup|repick|gone secs= ... (each step once per hand-off).
-- Item.LdHandoff() (bots/lib/systems/item.lua) loads this module.
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local R = require(GetScriptDirectory() .. "/lib/systems/ld_handoff_rules")

local LdHandoff = { Rules = R }

local LD_NAME = "npc_dota_hero_lone_druid"

local function IsBearUnit(bot)
	return string.find(bot:GetUnitName(), "lone_druid_bear", 1, true) ~= nil
end

local function Alive(unit)
	return unit ~= nil and not unit:IsNull() and unit:IsAlive()
end

local function Short(itemName)
	return (string.gsub(itemName or "-", "^item_", ""))
end

local function Log(who, itemName, step, extra)
	pcall(
		print,
		string.format(
			"[SHy-LD] t=%.0f %s handoff item=%s step=%s %s",
			DotaTime(),
			who,
			Short(itemName),
			step,
			extra or ""
		)
	)
end

local function Marks(state)
	state.handoffs = state.handoffs or {}
	return state.handoffs
end

local function BearHas(state, itemName)
	return Alive(state.bear) and state.bear:FindItemSlot(itemName) >= 0
end

-- The ground entry of Lone Druid's own drop of a bear item, or nil.
local function IsLdBearDrop(state, drop)
	return drop ~= nil
		and drop.item ~= nil
		and not drop.item:IsNull()
		and state.hero ~= nil
		and drop.owner == state.hero
		and state.bearItemsMap ~= nil
		and state.bearItemsMap[drop.item:GetName()] == true
end

-- Lone Druid issued a drop of a bear item at the bear (called on every drop order; logs once per hand-off).
function LdHandoff.NoteDrop(bot, itemName)
	local state = Utils.GetLoneDruid(bot)
	local marks = Marks(state)
	if marks[itemName] ~= nil then
		return
	end
	marks[itemName] = { at = DotaTime(), grounded = false }
	local bearDist = Alive(state.bear) and GetUnitToUnitDistance(bot, state.bear) or -1
	Log("lone_druid", itemName, "drop", string.format("secs=0 bearDist=%d", bearDist))
end

-- Should Lone Druid (bot) leave this ground entry for the bear? false for any other bot or item.
function LdHandoff.LeaveForBear(bot, drop, where)
	if bot:GetUnitName() ~= LD_NAME then
		return false
	end
	local state = Utils.GetLoneDruid(bot)
	if not IsLdBearDrop(state, drop) then
		return false
	end
	local itemName = drop.item:GetName()
	local marks = Marks(state)
	local mark = marks[itemName]
	if mark == nil then
		-- Dropped by something else than the hand-off (it is a bear item all the same): time it from now.
		mark = { at = DotaTime(), grounded = true }
		marks[itemName] = mark
	end
	mark.grounded = true
	local secs = DotaTime() - mark.at
	local leave = R.LeaveForBear(itemName, state.bearItemsMap, Alive(state.bear), BearHas(state, itemName), secs)
	if leave and not mark.left then
		mark.left = true
		Log("lone_druid", itemName, "leave", string.format("secs=%.0f by=%s", secs, where or "-"))
	end
	return leave
end

-- Lone Druid only: the hand-off item lying within LD_STEP_OFF of him, and the point to step back to; nil when none.
function LdHandoff.StepOffPoint(bot)
	if bot:GetUnitName() ~= LD_NAME then
		return nil
	end
	local state = Utils.GetLoneDruid(bot)
	for _, drop in pairs(GetDroppedItemList() or {}) do
		if IsLdBearDrop(state, drop) and LdHandoff.LeaveForBear(bot, drop, "step-off") then
			local dist = GetUnitToLocationDistance(bot, drop.location)
			if dist < R.LD_STEP_OFF then
				-- Away from the item; standing on it (no direction), toward his own Ancient.
				local away = bot:GetLocation()
				if dist < 50 then
					away = GetAncient(GetTeam()):GetLocation()
				end
				return Utils.GetOffsetLocationTowardsTargetLocation(drop.location, away, R.LD_STEP_OFF + 100)
			end
		end
	end
	return nil
end

local function HasFreeSlot(unit)
	for slot = 0, 8 do
		if unit:GetItemInSlot(slot) == nil then
			return true
		end
	end
	return false
end

-- The bear only: the closest hand-off item it should go for now, or nil.
function LdHandoff.BearTarget(bot, hpRatio)
	if not IsBearUnit(bot) then
		return nil
	end
	local state = Utils.GetLoneDruid(bot)
	if state.hero == nil then
		return nil
	end
	local best, bestDist = nil, nil
	local freeSlot = nil
	for _, drop in pairs(GetDroppedItemList() or {}) do
		if IsLdBearDrop(state, drop) then
			if freeSlot == nil then
				freeSlot = HasFreeSlot(bot)
			end
			local dist = GetUnitToLocationDistance(bot, drop.location)
			local itemName = drop.item:GetName()
			if
				R.BearGoes(dist, bot:FindItemSlot(itemName) >= 0, freeSlot, hpRatio)
				and (bestDist == nil or dist < bestDist)
			then
				best, bestDist = drop, dist
			end
		end
	end
	return best, bestDist
end

-- The bear walks to / picks up the hand-off item (from the mode that won). Logs bear-go once per hand-off.
function LdHandoff.BearFetch(bot, drop, dist, mode)
	local state = Utils.GetLoneDruid(bot)
	local itemName = drop.item:GetName()
	local mark = Marks(state)[itemName]
	if mark == nil then
		mark = { at = DotaTime(), grounded = true }
		Marks(state)[itemName] = mark
	end
	if not mark.bearGo then
		mark.bearGo = true
		Log(
			"lone_druid_bear",
			itemName,
			"bear-go",
			string.format("secs=%.0f dist=%d mode=%s", DotaTime() - mark.at, dist or -1, mode or "-")
		)
	end
	if (dist or 0) <= 100 then
		bot:Action_PickUpItem(drop.item)
	else
		bot:Action_MoveToLocation(drop.location)
	end
end

-- Lone Druid only, every frame: what became of each marked hand-off (read at most every WATCH_SECS).
function LdHandoff.Watch(bot)
	if bot:GetUnitName() ~= LD_NAME then
		return
	end
	local state = Utils.GetLoneDruid(bot)
	if state.handoffs == nil or next(state.handoffs) == nil then
		return
	end
	local now = DotaTime()
	if now < (state.handoffWatchAt or -99) then
		return
	end
	state.handoffWatchAt = now + R.WATCH_SECS
	local onGround = {}
	for _, drop in pairs(GetDroppedItemList() or {}) do
		if IsLdBearDrop(state, drop) then
			onGround[drop.item:GetName()] = true
		end
	end
	for itemName, mark in pairs(state.handoffs) do
		if onGround[itemName] then
			mark.grounded = true
		end
		local outcome = R.Outcome(
			mark.grounded,
			onGround[itemName] == true,
			BearHas(state, itemName),
			bot:FindItemSlot(itemName) >= 0,
			now - mark.at
		)
		if outcome ~= nil then
			state.handoffs[itemName] = nil
			if outcome ~= "forget" then
				Log(
					outcome == "pickup" and "lone_druid_bear" or "lone_druid",
					itemName,
					outcome,
					string.format("secs=%.0f bearAlive=%s", now - mark.at, Alive(state.bear) and "yes" or "no")
				)
			end
		end
	end
end

return LdHandoff
