-- bots/lib/systems/shard_read.lua (#47, headless game 420): the bot API does not show the Shard buff, so the read
-- latches once the Shard was held (or ordered) and is gone from the hero's slots and courier.
local T = ...

local function load()
	package.loaded[GetScriptDirectory() .. "/lib/systems/shard_read"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/shard_read")
end

local function count(text)
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			n = n + 1
		end
	end
	return n
end

local function shardItem()
	return {
		GetName = function()
			return "item_aghanims_shard"
		end,
	}
end

local function newCourier()
	return {
		_items = {},
		GetItemInSlot = function(self, slot)
			return self._items[slot]
		end,
	}
end

T.test("shard read: stash, courier, consumed latches once and stays true (#47)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_antimage", time = 1665 })
	local ShardRead = load()
	local courier = newCourier()
	bot.theCourier = courier
	T.eq(ShardRead.Has(bot), false, "no Shard yet")
	bot._items[10] = shardItem()
	T.stub.time = 1666
	T.eq(ShardRead.Has(bot), false, "in the stash: not consumed yet")
	bot._items[10] = nil
	courier._items[0] = shardItem()
	T.stub.time = 1682
	T.eq(ShardRead.Has(bot), false, "on the courier: not consumed yet")
	courier._items[0] = nil
	T.stub.time = 1700
	T.eq(ShardRead.Has(bot), true, "gone from slots and courier: consumed")
	T.eq(count("[SHy-SHARD] t=1700 antimage shard-read has=true src=latch seen=slot"), 1, "one line")
	T.stub.time = 1800
	T.eq(ShardRead.Has(bot), true, "stays true")
	T.eq(count("[SHy-SHARD]"), 1, "printed once per hero")
end)

T.test("shard read: a Shard bought at the fountain latches from our own order (#47)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_witch_doctor", time = 2264 })
	local ShardRead = load()
	bot.theCourier = newCourier()
	bot.ohaShardOrderAt = 2264
	T.eq(ShardRead.Has(bot), false, "not in the same second as the order")
	T.stub.time = 2266
	T.eq(ShardRead.Has(bot), true, "1 s after the order, in no slot: consumed")
	T.eq(count("witch_doctor shard-read has=true src=latch seen=order"), 1, "names the order as the source")
end)

T.test("shard read: the buff, no courier, enemies, nil (#47)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_huskar", time = 900 })
	local ShardRead = load()
	T.eq(ShardRead.Has(nil), false, "nil is safe")
	bot.ohaShardOrderAt = 800
	T.eq(ShardRead.Has(bot), false, "no known courier: no latch")
	bot.HasModifier = function(_, name)
		return name == "modifier_item_aghanims_shard"
	end
	T.stub.time = 901
	T.eq(ShardRead.Has(bot), true, "the buff answers when the engine shows it")
	T.eq(count("huskar shard-read has=true src=mod"), 1, "src=mod")
	local enemy = T.stub.teams[GetOpposingTeam()][1]
	enemy._items[0] = shardItem()
	T.eq(ShardRead.Has(enemy), false, "an enemy is read by the buff only")
	T.eq(count("[SHy-SHARD]"), 1, "no line for the enemy")
end)

T.test("shard read: Fu.HasAghanimsShard uses the shared read (#47)", function()
	T.ok(string.find(T.read("bots/lib/general_utils/item_ability.lua"), "return ShardRead.Has(unit)", 1, true) ~= nil)
	for _, path in ipairs({
		"bots/heroes/hero_antimage.lua",
		"bots/heroes/hero_witch_doctor.lua",
		"bots/heroes/hero_lone_druid.lua",
		"bots/lib/systems/charge_tracker.lua",
	}) do
		T.ok(
			string.find(T.read(path), 'HasModifier("modifier_item_aghanims_shard")', 1, true) == nil,
			path .. " reads the Shard through the shared read"
		)
	end
end)
