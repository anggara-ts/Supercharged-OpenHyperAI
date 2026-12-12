-- bots/lib/systems/purchase_gate.lua (#52, MEASUREMENT BUILD): the purchase.gate arm of the A/B harness must buy,
-- sell and swap on the same frames as the old code, and run the think's per-frame part far less often. The decision
-- trace (tests/decision_trace.lua) does not run ItemPurchaseThink, so this is its check.
local T = ...
local Stub = T.stub
local FRAME = 1 / 30

T.test("purchase gate: skips only the frames the think's own gate stops", function()
	Stub.reset({ hero = "npc_dota_hero_weaver" })
	local Gate = require(GetScriptDirectory() .. "/lib/systems/purchase_gate")
	T.eq(Gate.Skips({}, 600), false, "before the first run: the think runs (and starts its timer)")
	local unit = { lastItemPurchaseFrameProcessTime = 600, _purchaseFirstAt = -90, _openingShopDone = true }
	T.eq(Gate.Skips(unit, 600.5), true, "half a second after a run")
	T.eq(Gate.Skips(unit, 601), false, "a second after a run")
	unit = { lastItemPurchaseFrameProcessTime = -88, _purchaseFirstAt = -90 }
	T.eq(Gate.Skips(unit, -88 + 1 / 30), false, "the first 5 s of the bot: every frame")
end)

-- Weaver pos 4 with her start kit and gold for more, at 1:40, for `frames` frames in one arm of the harness. Returns
-- every order with its frame, and how often the think's per-frame part (its ARDM check) ran.
local function run(arm, frames)
	local unit = Stub.reset({ hero = "npc_dota_hero_weaver", slot = 4, time = 100 })
	local bag = {}
	local function newItem(name)
		return {
			GetName = function()
				return name
			end,
			IsNull = function()
				return false
			end,
			GetCurrentCharges = function()
				return 1
			end,
		}
	end
	for slot, name in ipairs({ "item_tango", "item_branches", "item_circlet", "item_magic_stick" }) do
		bag[slot - 1] = newItem(name)
	end
	unit.GetItemInSlot = function(_, slot)
		return bag[slot]
	end
	unit.FindItemSlot = function(_, name)
		for slot = 0, 16 do
			if bag[slot] ~= nil and bag[slot]:GetName() == name then
				return slot
			end
		end
		return -1
	end
	unit.GetGold = function()
		return 5000
	end
	-- Loaded at 0:00: past its first 5 s, the think runs once a second.
	unit._purchaseFirstAt = 0
	local frame = 0
	local orders = {}
	unit.ActionImmediate_PurchaseItem = function(_, name)
		orders[#orders + 1] = string.format("%d buy %s", frame, name)
		for slot = 0, 8 do
			if bag[slot] == nil then
				bag[slot] = newItem(name)
				break
			end
		end
		return 0
	end
	unit.ActionImmediate_SellItem = function(_, item)
		orders[#orders + 1] = string.format("%d sell %s", frame, item ~= nil and item:GetName() or "nil")
	end
	unit.ActionImmediate_SwapItems = function(_, a, b)
		orders[#orders + 1] = string.format("%d swap %s %s", frame, tostring(a), tostring(b))
	end
	local ok, err = Stub.load("item_purchase_generic")
	T.ok(ok, "item_purchase_generic loads: " .. tostring(err))
	local PerfAb = require(GetScriptDirectory() .. "/dev/perf_ab")
	T.ok(PerfAb.Pin(arm), "arm " .. arm .. " exists: " .. table.concat(PerfAb.Arms(), ","))
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local perFrame = 0
	local staleCheck = Fu.IsStaleARDMHero
	Fu.IsStaleARDMHero = function(...)
		perFrame = perFrame + 1
		return staleCheck(...)
	end
	for i = 1, frames do
		frame = i
		Stub.time = Stub.time + FRAME
		pcall(_G.ItemPurchaseThink)
	end
	return orders, perFrame
end

T.test("purchase gate: the gate arm orders the same things on the same frames, and thinks far less", function()
	local frames = 150 -- 5 s
	local offOrders, offRuns = run("off", frames)
	local gateOrders, gateRuns = run("purchase.gate", frames)
	T.ok(#offOrders > 0, "the old code buys something in 5 s: " .. table.concat(offOrders, "; "))
	T.eq(table.concat(gateOrders, "; "), table.concat(offOrders, "; "), "the same orders on the same frames")
	T.eq(offRuns, frames, "off: the per-frame part runs on every frame")
	T.ok(gateRuns >= 5 and gateRuns <= 7, "gate: about once a second, ran " .. gateRuns)
end)
