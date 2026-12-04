-- #15: bots/lib/systems/buy_rules.lua (a second pair of plain Boots nothing in the build uses).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_nevermore" })
	return require(GetScriptDirectory() .. "/lib/systems/buy_rules")
end

-- Basic parts as Item.GetBasicItems lists them with nothing owned.
local PARTS = {
	item_travel_boots = { "item_boots", "item_recipe_travel_boots" },
	item_travel_boots_2 = { "item_boots", "item_recipe_travel_boots", "item_recipe_travel_boots_2" },
	item_power_treads = { "item_boots", "item_gloves", "item_belt_of_strength" },
	item_yasha_and_kaya = { "item_blade_of_alacrity", "item_boots_of_elves", "item_recipe_yasha" },
	item_blink = { "item_blink" },
}
local function partsOf(name)
	return PARTS[name] or { name }
end

T.test("buy rules: Shadow Fiend's second Boots (game 063) is extra", function()
	local R = rules()
	-- His build after Boots: Blink, Yasha and Kaya, Boots of Travel. One pair goes into the Boots of Travel.
	local extra, needed = R.ExtraBoots(2, { "item_travel_boots", "item_yasha_and_kaya", "item_blink" }, partsOf)
	T.eq(extra, 1, "one pair extra")
	T.eq(needed, 1, "Boots of Travel needs one")
end)

T.test("buy rules: Boots the build still uses are kept", function()
	local R = rules()
	T.eq(R.ExtraBoots(1, { "item_travel_boots" }, partsOf), 0, "one pair held")
	-- Nothing left uses Boots: the pair on the feet stays.
	T.eq(R.ExtraBoots(1, { "item_blink" }, partsOf), 0, "the only pair")
	T.eq(R.ExtraBoots(2, { "item_blink" }, partsOf), 1, "two pairs, no upgrade left")
	-- Power Treads and Boots of Travel each take a pair.
	T.eq(R.ExtraBoots(2, { "item_travel_boots", "item_power_treads" }, partsOf), 0, "treads then travel")
	-- Boots of Travel 2 is made from the Boots of Travel before it, not from a new pair.
	local extra, needed = R.ExtraBoots(2, { "item_travel_boots_2", "item_travel_boots" }, partsOf)
	T.eq(needed, 1, "travel 2 after travel needs one pair")
	T.eq(extra, 1, "so the second pair is extra")
	T.eq(R.ExtraBoots(0, {}, partsOf), 0, "no boots")
end)

-- Gives the stub bot these items in slots 0.. and a FindItemSlot that finds them.
local function hold(bot, names)
	for i, name in ipairs(names) do
		bot._items[i - 1] = T.stub.newAbility(name, bot)
	end
	bot.FindItemSlot = function(self, name)
		for slot = 0, 16 do
			local it = self._items[slot]
			if it ~= nil and it:GetName() == name then
				return slot
			end
		end
		return -1
	end
end

local function counts(list)
	local c = {}
	for _, name in ipairs(list) do
		c[name] = (c[name] or 0) + 1
	end
	return c
end

-- The rebuild of a stuck buy: the held recipe's missing parts first, then what the whole item still needs (#15).
local function rebuild(R, Item, target, queued)
	local wanted = Item.GetBasicItems({ target })
	local list = {}
	for i, part in ipairs(queued) do
		list[i] = part
	end
	for _, part in ipairs(R.BeyondQueued(list, wanted)) do
		table.insert(list, 1, part)
	end
	return list
end

T.test("buy rules: Dark Willow's Urn for the Essence Distiller is queued once (game 065)", function()
	local R = rules()
	local bot = T.stub.bot
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	-- 40:45: Chainmail, Wizard Hat and the Distiller recipe held, the Urn gone.
	hold(bot, { "item_chainmail", "item_wizard_hat", "item_recipe_essence_distiller" })
	-- The held-recipe step queued the Urn's parts (Item.PartsToBuy, recipe first in the list, bought last).
	local urnParts = Item.PartsToBuy("item_urn_of_shadows")
	local queued = {}
	for _, part in ipairs(urnParts) do
		table.insert(queued, 1, part)
	end
	local list = rebuild(R, Item, "item_essence_distiller", queued)
	local c = counts(list)
	T.eq(#list, 4, "four parts for one Urn: " .. table.concat(list, ","))
	T.eq(c.item_sobi_mask, 1, "one Sobi Mask")
	T.eq(c.item_ring_of_protection, 1, "one Ring of Protection")
	T.eq(c.item_circlet, 1, "one Circlet")
	T.eq(c.item_recipe_urn_of_shadows, 1, "one Urn recipe")
	T.eq(c.item_recipe_essence_distiller, nil, "the held Distiller recipe is not bought again")
end)

T.test("buy rules: a held Urn is not broken into parts again, only the missing Chainmail is queued", function()
	local R = rules()
	local bot = T.stub.bot
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	hold(bot, { "item_urn_of_shadows", "item_wizard_hat", "item_recipe_essence_distiller" })
	local list = rebuild(R, Item, "item_essence_distiller", { "item_chainmail" })
	T.eq(table.concat(list, ","), "item_chainmail", "Chainmail only")
	-- The old step (ref list less held items) queued the Urn's four parts here as well.
end)

T.test("buy rules: a held Wand recipe, Stick and one Branch still buys one Branch (#38 case)", function()
	local R = rules()
	local bot = T.stub.bot
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	hold(bot, { "item_magic_stick", "item_branches", "item_recipe_magic_wand" })
	-- The held-recipe step queued the second Branch.
	local list = rebuild(R, Item, "item_magic_wand", { "item_branches" })
	T.eq(table.concat(list, ","), "item_branches", "one Branch, not two")
	-- With nothing queued by that step the whole-item step adds it.
	T.eq(table.concat(rebuild(R, Item, "item_magic_wand", {}), ","), "item_branches", "the Branch from the item")
end)

T.test("buy rules: BeyondQueued counts per name", function()
	local R = rules()
	local add = R.BeyondQueued({ "a", "b" }, { "a", "a", "b", "c" })
	T.eq(table.concat(add, ","), "a,c", "one more a and the c")
	T.eq(#R.BeyondQueued({}, {}), 0, "nothing")
	T.eq(table.concat(R.BeyondQueued(nil, { "x" }), ","), "x", "nil queue")
end)

T.test("buy rules: IsPartOf sees built parts (an Urn inside the Essence Distiller)", function()
	local R = rules()
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	local function direct(name)
		return type(Item[name]) == "table" and Item[name] or nil
	end
	T.ok(R.IsPartOf("item_essence_distiller", "item_urn_of_shadows", direct), "the Urn")
	T.ok(R.IsPartOf("item_essence_distiller", "item_circlet", direct), "the Urn's Circlet")
	T.ok(R.IsPartOf("item_circlet", "item_circlet", direct), "the item itself")
	T.ok(not R.IsPartOf("item_essence_distiller", "item_magic_wand", direct), "not a Wand")
	T.ok(not R.IsPartOf("item_blink", "item_circlet", direct), "a basic item has no parts")
end)

-- #15, maintainer after game 106: "wand only sold when need a room".
T.test("buy rules: the full-inventory rule sells the Magic Wand only for room", function()
	local R = rules()
	-- Game 106 t=1863 Dark Willow and t=2146 Earth Spirit: one slot free, nothing bought or carried.
	T.eq(R.WandSellWhyNot(1, 0, 0), "free-slot", "a slot free")
	T.eq(R.WandSellWhyNot(1, 1, 0), "free-slot", "a slot free takes the stash item")
	T.eq(R.WandSellWhyNot(0, 0, 0), "nothing-arriving", "full, nothing arriving")
	T.eq(R.WandSellWhyNot(0, 1, 0), nil, "full, an item in the stash")
	T.eq(R.WandSellWhyNot(0, 0, 2000), nil, "full, an item on the courier")
	T.eq(R.WandSellWhyNot(nil, nil, nil), "nothing-arriving", "nil reads as nothing")
end)

T.test("buy rules: no sell pair sells the Magic Wand (shared and every hero list, every position)", function()
	local R = rules()
	T.ok(R.PAIR_NEVER_SELLS.item_magic_wand, "the guard in the pair sales")
	local problems = {}
	local function scan(list, where)
		for index = 2, #(list or {}), 2 do
			if list[index] == "item_magic_wand" then
				problems[#problems + 1] = where .. ": " .. tostring(list[index - 1]) .. " sells the Magic Wand"
			end
		end
	end
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	scan(Item.sSellList, "Item.sSellList")
	local checked = 0
	for _, path in ipairs(T.files("^bots/heroes/hero_[%w_]+%.lua$")) do
		local file = string.match(path, "^bots/heroes/(hero_[%w_]+)%.lua$")
		for slot = 1, 5 do
			T.stub.reset({ hero = "npc_dota_" .. file, slot = slot })
			local ok, result = T.stub.load("bots/heroes/" .. file)
			if ok and type(result) == "table" then
				scan(result.sSellList, file .. " pos " .. slot)
				checked = checked + 1
			end
		end
	end
	T.ok(checked >= 500, "hero lists read (" .. checked .. ")")
	if #problems > 0 then
		error(table.concat(problems, "\n      "), 0)
	end
end)

-- #15, game 110: 9 of 54 TP restocks came while the last scroll was still on the courier.
T.test("buy rules: no TP restock while the courier carries one", function()
	local R = rules()
	-- Dark Willow: bought 2 at 26:32 (t=1592), the courier took them at 26:51, she bought 2 more at 27:02 (t=1622).
	T.eq(R.TpRestockWhyNot(true, 100, 30, false), "on-courier", "the 27:02 rebuy waits for the delivery")
	T.eq(R.TpRestockWhyNot(true, 100, 400, false), "on-courier", "a scroll on the courier holds however long")
	T.eq(R.TpRestockWhyNot(false, 0, 30, false), nil, "delivered and used: buy again")
	T.eq(R.TpRestockWhyNot(true, 100, 10, false), "recent-buy", "the old 30 s hold stays")
	T.eq(R.TpRestockWhyNot(nil, 0, 10, true), "recent-buy", "even at the fountain")
	T.eq(R.TpRestockWhyNot(true, 100, 60, true), nil, "at the fountain the buy goes straight into the inventory")
	-- The courier slots can't be read: wait out a delivery after a restock, not forever.
	T.eq(R.TpRestockWhyNot(nil, 0, 60, false), "courier-busy", "unreadable courier, recent restock")
	T.eq(R.TpRestockWhyNot(nil, 0, R.TP_DELIVERY_WAIT + 1, false), nil, "unreadable courier, long after the restock")
	-- Read as no TP, but the courier carries something soon after a restock (in case the slot read misses it).
	T.eq(R.TpRestockWhyNot(false, 100, 60, false), "courier-busy", "courier busy after a restock")
	T.eq(R.TpRestockWhyNot(false, 900, R.TP_DELIVERY_WAIT + 1, false), nil, "courier busy, restock long ago")
	-- No restock yet this game.
	T.eq(R.TpRestockWhyNot(nil, 300, nil, false), nil, "never bought: buy")
	T.eq(R.TpRestockWhyNot(false, 0, math.huge, false), nil, "never bought (math.huge): buy")
end)
