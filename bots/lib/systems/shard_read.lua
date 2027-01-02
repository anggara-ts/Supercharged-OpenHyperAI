-- Does a hero have Aghanim's Shard? One shared read (#47, headless game 420: Anti-Mage took the Shard at t=1665 and
-- Witch Doctor at t=2264, and neither's Shard check ever printed, because both waited on the buff).
--
-- The bot API does not show modifier_item_aghanims_shard on a hero that consumed the Shard (hero_largo.lua, #198 item
-- 15: game 074, Largo's Shard at t=5002 and the buff never read; game 078, a human Leshrac's Shard left his stash and
-- his modifier list never showed it; game 017, Techies had the Shard barrel and the buff read false). The API has
-- HasScepter but no Shard call. So the read is:
--   mod    the buff, in case the engine does show it
--   latch  the Shard item was seen in one of the hero's slots (0-16: inventory, backpack, stash, neutral) or our own
--          purchase code ordered it (bot.ohaShardOrderAt, item_purchase_generic.lua: the only Shard purchase, after a
--          stock and a 1400 gold check; a Shard bought at the fountain is consumed before it shows in a slot), and at
--          least 1 s later it is in none of his slots and not on his courier: it was consumed. A latched read stays
--          true for the game. An order the shop refuses would latch too (seen=order on the line says so), and the
--          buy code never retries it; games 400-429 had no failed Shard order next to 189 bought lines.
-- The latch needs the hero's own slots and courier, so it only runs for a hero of our team with a known courier
-- (bot.theCourier); for any other unit the read is the buff alone. Until the read turns true it looks at the slots
-- every 0.5 s at most per hero (Largo's old read rate); once true it stays true (a consumed Shard is never lost).
-- [SHy-SHARD] t= <hero> shard-read has=true src=mod|latch seen=slot|order|none, once per hero when the read first
-- turns true.
local ShardRead = {}

ShardRead.ITEM = "item_aghanims_shard"
ShardRead.MODIFIER = "modifier_item_aghanims_shard"
-- The Shard Roshan drops: our item think uses it from the slot (Usage.ConsiderItemDesire.item_aghanims_shard_roshan),
-- so it too leaves the slots when used. It is shareable (foreign_items.lua), so handing it to an ally would also latch;
-- bots are not known to hand items over (unverified).
ShardRead.ITEMS = { item_aghanims_shard = true, item_aghanims_shard_roshan = true }
ShardRead.READ_EVERY = 0.5

-- Pure: one read of the latch. state = { seen, latched } (kept per hero); mod: the buff read; inSlot: the item is in
-- one of his slots now; onCourier: it is on his courier (true when his courier is not known: no latch then);
-- bought: our purchase code ordered it at least 1 s ago. Returns has, src.
function ShardRead.Step(state, mod, inSlot, onCourier, bought)
	if inSlot then
		state.seen = "slot"
	elseif bought and not state.seen then
		state.seen = "order"
	end
	if state.seen and not inSlot and not onCourier then
		state.latched = true
	end
	if mod then
		return true, "mod"
	end
	if state.latched then
		return true, "latch"
	end
	return false, nil
end

local function holds(unit, lastSlot)
	for slot = 0, lastSlot do
		local ok, item = pcall(unit.GetItemInSlot, unit, slot)
		if ok and item ~= nil then
			local okName, name = pcall(item.GetName, item)
			if okName and ShardRead.ITEMS[name] then
				return true
			end
		end
	end
	return false
end

local function readMod(unit)
	local ok, mod = pcall(unit.HasModifier, unit, ShardRead.MODIFIER)
	return ok and mod == true
end

-- Is this unit a hero of our team (not an illusion) whose slots we can read? Only those latch.
local function ownHero(unit)
	local okTeam, team = pcall(unit.GetTeam, unit)
	local okHero, isHero = pcall(unit.IsHero, unit)
	local okIllusion, isIllusion = pcall(unit.IsIllusion, unit)
	return okTeam and team == GetTeam() and okHero and isHero == true and not (okIllusion and isIllusion == true)
end

-- Has the unit (a hero handle; nil or a dead handle gives false) the Shard? State lives on the handle
-- (unit._ohaShardRead, like bot.theCourier), so a Meepo clone or a Tempest Double reads its own slots.
function ShardRead.Has(unit)
	if unit == nil then
		return false
	end
	local okNull, isNull = pcall(unit.IsNull, unit)
	if okNull and isNull == true then
		return false
	end
	if not ownHero(unit) then
		return readMod(unit)
	end
	local state = unit._ohaShardRead
	if state == nil then
		state = {}
		unit._ohaShardRead = state
	end
	if state.logged then
		return true
	end
	-- Until it turns true the slots are read every READ_EVERY seconds at most (26 slot reads), the answer kept between.
	local now = DotaTime()
	if state.at ~= nil and now >= state.at and now - state.at < ShardRead.READ_EVERY then
		return state.has
	end
	state.at = now
	local orderAt = unit.ohaShardOrderAt
	local bought = orderAt ~= nil and now - orderAt >= 1
	local inSlot = holds(unit, 16)
	-- The courier is read only when it can decide the latch.
	local onCourier = true
	if not inSlot and (state.seen or bought) then
		local courier = unit.theCourier
		onCourier = courier == nil or holds(courier, 8)
	end
	local has, src = ShardRead.Step(state, readMod(unit), inSlot, onCourier, bought)
	state.has = has
	if has then
		state.logged = true
		local okName, name = pcall(unit.GetUnitName, unit)
		pcall(
			print,
			string.format(
				"[SHy-SHARD] t=%.0f %s shard-read has=true src=%s seen=%s",
				now,
				(string.gsub(okName and type(name) == "string" and name or "?", "npc_dota_hero_", "")),
				tostring(src),
				tostring(state.seen or "none")
			)
		)
	end
	return has
end

return ShardRead
