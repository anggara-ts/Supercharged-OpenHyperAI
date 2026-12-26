-- Team items (#15): one copy of each per team, given to one bot by position, and the flexible defensive slot
-- (Pipe / Crimson Guard / Lotus Orb) picked from the enemy's damage.
--
-- Every bot builds its item list on its own, so the plan only reads things that are the same for every bot: ally
-- heroes, their roster positions, which of them are bots, and the enemy lineup. Every bot then arrives at the same
-- split without sharing state.
local Strategy = {}

local Roles = require(GetScriptDirectory() .. "/lib/data/hero_roles_map").HeroRolesMap

-- Placeholder a hero build puts where its flexible defensive item goes.
Strategy.SLOT = "item_team_aura"

-- One copy per team (maintainer, after game 101 on #15: "shared ally support items like mekansm, urn of shadow, etc
-- should be taken out from all heroes item build list"). A second copy adds little (Valve datafeed itemdata,
-- 2 Dec 2026):
--   * Urn of Shadows (id 92), Spirit Vessel (267), Essence Distiller (1852): "Only the closest Spirit Vessel [Essence
--     Distiller] to the dying hero will gain a charge", so two copies split the kill charges. The Urn's own notes say
--     nothing on two Urns: unverified for that pair.
--   * Mekansm (79), Guardian Greaves (231): "Restore does not affect units that have been affected by Restore or
--     Guardian Greaves Mend within Mekansm's cooldown", "Multiple instances of Mekansm Aura do not stack".
--   * Pipe of Insight (90): "Barrier does not affect units that have been affected by Barrier within Pipe of Insight's
--     cooldown".
--   * Crimson Guard (242): "Guard does not affect units that have been affected by Guard within Crimson Guard's
--     cooldown".
-- Not on the list:
--   * Vladmir's Offering (81): the datafeed has no note on stacking (unverified), and it is a core item for some
--     heroes' own units (Visage pos 1-3 and Morphling pos 1 buy it in at least half their matches, must_have_items.lua).
--   * Lotus Orb: a personal item, several Lotus Orbs work.
-- order: the positions that may own it, first the bot at order[1]; a human there passes it to the next one.
-- insert: the family's base item, taken out of every list (the owner's too) and put back for the owner right after
-- its boots (maintainer, #15: "didn't we plan to remove team-shared from each heroes item build to let pos 4/5 build it
-- for the team?"). Game 102: Spirit Breaker pos 4 owned the Urn, but his list held only a Spirit Vessel 12th, after
-- Shadow Blade, Yasha and Kaya and Scepter, so Dire had no Urn all game. An upgrade (Spirit Vessel, Essence
-- Distiller, Guardian Greaves; they build from the base item, tools/item-builds/items.json from scripts/npc/items.txt)
-- stays in the owner's list where it was. Pipe and Crimson have no base item: an owner keeps the one its list has, and
-- the flexible slot still picks Pipe or Crimson.
-- tools/item-builds/generate.js (TEAM_FAMILIES, TEAM_BASE) takes the base items out of every position's list and the
-- rest of a family out of every other position's list; keep the two alike (tests/test_item_strategy.lua compares
-- them).
local TEAM_FAMILIES = {
	{
		key = "urn",
		items = { "item_urn_of_shadows", "item_spirit_vessel", "item_essence_distiller" },
		order = { 4, 5 },
		insert = "item_urn_of_shadows",
	},
	{ key = "mek", items = { "item_mekansm", "item_guardian_greaves" }, order = { 5, 4 }, insert = "item_mekansm" },
	{ key = "pipe", items = { "item_pipe" }, order = { 3, 4, 5 } },
	{ key = "crimson", items = { "item_crimson_guard" }, order = { 3, 4, 5 } },
}
Strategy.TEAM_FAMILIES = TEAM_FAMILIES
local FAMILY_OF = {}
for _, family in ipairs(TEAM_FAMILIES) do
	for _, item in ipairs(family.items) do
		FAMILY_OF[item] = family
	end
end
Strategy.FAMILY_OF = FAMILY_OF

-- Heroes whose build pin forbids a family (tools/item-builds/pins.json): the plan passes it to the next position.
local REFUSES = {
	npc_dota_hero_keeper_of_the_light = { mek = true },
	npc_dota_hero_night_stalker = { mek = true },
}
Strategy.REFUSES = REFUSES

-- Heroes that own a family at these positions, ahead of the family's order (a core whose build needs the item; the
-- pin in tools/item-builds/pins.json has the rest of the build). The base item then goes in right after the hero's
-- boots like any owner's, and the support at the family's order gets a filler instead.
--   * Invoker pos 1/2: Urn of Shadows right after his Power Treads, before Orchid and Bloodthorn (#592, maintainer,
--     2026-12-27: "early items -> null tallisman -> basic shoe -> power thread -> urn -> orchid -> bloodthorn"). The
--     Urn's damage ticks (25 per second for 8 s, Valve datafeed itemdata id 92) should keep re-triggering Cold Snap,
--     which freezes on damage over its damage_trigger (npc_dota_hero_invoker.txt); unverified whether an Urn tick
--     counts (#592 checks it in a game).
local CLAIMS = {
	npc_dota_hero_invoker = { urn = { 1, 2 } },
}
Strategy.CLAIMS = CLAIMS

-- The flexible slot hands these out one per team, so two flexible heroes do not both pick the same one.
local FLEX_ONE = {
	item_pipe = true,
	item_crimson_guard = true,
	item_lotus_orb = true,
}

-- Heroes with a flexible defensive slot, and the items that slot may hold.
-- Non-team items here (Halberd, Shiva's) are the fallback once the team items are taken.
local FLEX = {
	npc_dota_hero_bloodseeker = { "item_crimson_guard", "item_pipe" },
	npc_dota_hero_centaur = { "item_crimson_guard", "item_pipe", "item_lotus_orb" },
	npc_dota_hero_doom_bringer = { "item_crimson_guard", "item_pipe", "item_lotus_orb", "item_heavens_halberd" },
	npc_dota_hero_enigma = { "item_pipe", "item_lotus_orb" },
	npc_dota_hero_legion_commander = { "item_crimson_guard", "item_pipe", "item_heavens_halberd" },
	npc_dota_hero_leshrac = { "item_pipe", "item_lotus_orb", "item_crimson_guard" },
	npc_dota_hero_lycan = { "item_pipe", "item_lotus_orb", "item_heavens_halberd", "item_crimson_guard" },
	npc_dota_hero_magnataur = { "item_lotus_orb", "item_heavens_halberd" },
	npc_dota_hero_mars = { "item_pipe", "item_lotus_orb", "item_heavens_halberd", "item_crimson_guard" },
	npc_dota_hero_night_stalker = { "item_pipe", "item_lotus_orb", "item_heavens_halberd", "item_crimson_guard" },
	npc_dota_hero_omniknight = { "item_crimson_guard", "item_pipe", "item_heavens_halberd" },
	npc_dota_hero_pangolier = { "item_pipe", "item_lotus_orb", "item_heavens_halberd", "item_crimson_guard" },
	npc_dota_hero_pudge = { "item_pipe", "item_lotus_orb", "item_crimson_guard" },
	npc_dota_hero_shredder = { "item_crimson_guard", "item_pipe", "item_lotus_orb" },
	npc_dota_hero_undying = { "item_pipe", "item_lotus_orb" },
	npc_dota_hero_venomancer = { "item_pipe", "item_lotus_orb", "item_heavens_halberd" },
	npc_dota_hero_winter_wyvern = { "item_lotus_orb", "item_shivas_guard" },
}
Strategy.FLEX = FLEX

-- Heroes the role table scores wrong for damage type.
local DAMAGE_OVERRIDE = {
	npc_dota_hero_huskar = { magic = 2, physical = 1 },
	npc_dota_hero_storm_spirit = { magic = 2, physical = 1 },
	npc_dota_hero_bristleback = { magic = 0, physical = 2 },
}

-- The flexible slot: offlaner first, then supports, then mid, then carry.
local POS_ORDER = { [3] = 1, [4] = 2, [5] = 3, [2] = 4, [1] = 5 }

-- Boots a list buys; a team item an owner lacks goes in right after the first of them.
local BOOTS = {
	item_boots = true,
	item_power_treads = true,
	item_phase_boots = true,
	item_arcane_boots = true,
	item_tranquil_boots = true,
	item_travel_boots = true,
	item_boots_of_bearing = true,
	item_guardian_greaves = true,
}

-- Starting items worth keeping on their own even when they were also a part of a team item.
local KEEP_START = {
	item_tango = true,
	item_flask = true,
	item_clarity = true,
	item_enchanted_mango = true,
	item_faerie_fire = true,
	item_blood_grenade = true,
	item_branches = true,
}

local function TeamKey(team)
	return team == TEAM_RADIANT and "TEAM_RADIANT" or "TEAM_DIRE"
end

local function ShortName(name)
	return (string.gsub(tostring(name), "npc_dota_hero_", ""))
end

-- Returns magic, physical summed over the enemy lineup.
function Strategy.EnemyDamage()
	local magic, physical = 0, 0
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		local name = GetSelectedHeroName(pid)
		if name ~= nil and name ~= "" then
			local override = DAMAGE_OVERRIDE[name]
			if override ~= nil then
				magic = magic + override.magic
				physical = physical + override.physical
			else
				local heroRoles = Roles[name]
				if heroRoles ~= nil then
					magic = magic + (heroRoles.nuker or 0) + 0.25 * (heroRoles.disabler or 0)
					physical = physical + (heroRoles.carry or 0) + 0.25 * (heroRoles.pusher or 0)
				end
			end
		end
	end
	return magic, physical
end

-- Heroes whose damage comes through illusions or clones. Halberd's disarm hits only one body.
local ILLUSION_HEROES = {
	npc_dota_hero_arc_warden = true,
	npc_dota_hero_chaos_knight = true,
	npc_dota_hero_meepo = true,
	npc_dota_hero_naga_siren = true,
	npc_dota_hero_phantom_lancer = true,
	npc_dota_hero_terrorblade = true,
}

-- Heaven's Halberd is worth it: the enemy has heavy right-click damage that does not come
-- through illusions. Counts carry weight (or a physical override) over enemy heroes that
-- hit mostly with attacks (carry above nuker) and are not illusion heroes. One hard carry
-- (3) or two lesser ones is enough. Returns the answer and the heroes that counted.
function Strategy.EnemyHeavyPhysical()
	local weight, names = 0, {}
	for _, pid in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		local name = GetSelectedHeroName(pid)
		if name ~= nil and name ~= "" and not ILLUSION_HEROES[name] then
			local override = DAMAGE_OVERRIDE[name]
			local heroRoles = Roles[name]
			local physicalWeight = 0
			if override ~= nil then
				physicalWeight = override.physical > override.magic and override.physical or 0
			elseif heroRoles ~= nil and (heroRoles.carry or 0) > (heroRoles.nuker or 0) then
				physicalWeight = heroRoles.carry or 0
			end
			if physicalWeight >= 2 then
				weight = weight + physicalWeight
				names[#names + 1] = (string.gsub(name, "npc_dota_hero_", ""))
			end
		end
	end
	return weight >= 3, names
end

-- Flexible-slot items, best first, for this enemy lineup.
function Strategy.RankTeamItems()
	local magic, physical = Strategy.EnemyDamage()
	local total = magic + physical
	if total <= 0 then
		return { "item_lotus_orb", "item_crimson_guard", "item_pipe" }, "unknown"
	end
	local share = magic / total
	if share >= 0.58 then
		return { "item_pipe", "item_lotus_orb", "item_crimson_guard" }, "magic"
	elseif share <= 0.42 then
		return { "item_crimson_guard", "item_lotus_orb", "item_pipe" }, "physical"
	end
	return { "item_lotus_orb", "item_crimson_guard", "item_pipe" }, "mixed"
end

local function Has(list, item)
	for i = 1, #list do
		if list[i] == item then
			return true
		end
	end
	return false
end

-- Pure. members: { id = player ID, name =, pos =, idx = roster index, isBot = }, every ally. rank: RankTeamItems.
-- Returns player ID -> item for every bot with a flexible slot, and item -> player ID for the one-per-team picks.
function Strategy.FlexPlan(members, rank)
	local flexMembers = {}
	for _, member in ipairs(members) do
		if member.isBot and FLEX[member.name] ~= nil then
			flexMembers[#flexMembers + 1] =
				{ id = member.id, name = member.name, order = POS_ORDER[member.pos] or 9, idx = member.idx }
		end
	end
	table.sort(flexMembers, function(left, right)
		if left.order ~= right.order then
			return left.order < right.order
		end
		return left.idx < right.idx
	end)
	local plan, owner = {}, {}
	for _, member in ipairs(flexMembers) do
		local options = FLEX[member.name]
		local pick = nil
		for _, item in ipairs(rank) do
			if owner[item] == nil and Has(options, item) then
				pick = item
				break
			end
		end
		if pick == nil then
			for _, item in ipairs(options) do
				if not FLEX_ONE[item] then
					pick = item
					break
				end
			end
		end
		if pick ~= nil then
			plan[member.id] = pick
			if FLEX_ONE[pick] then
				owner[pick] = member.id
			end
		end
	end
	return plan, owner
end

-- Pure. The owner of every team-item family: family key -> player ID (nil: no bot gets it). Pipe and Crimson Guard go
-- to the flexible slot that picked them, then a bot whose hero claims the family (CLAIMS), else by position like the
-- rest. A human at a position passes the item on.
function Strategy.PlanOwners(members, flexOwner)
	local byIdx = {}
	for _, member in ipairs(members) do
		byIdx[#byIdx + 1] = member
	end
	table.sort(byIdx, function(left, right)
		return left.idx < right.idx
	end)
	local owners = {}
	for _, family in ipairs(TEAM_FAMILIES) do
		local owner = nil
		for _, item in ipairs(family.items) do
			owner = owner or (flexOwner or {})[item]
		end
		-- A bot whose hero claims the family at its position (CLAIMS) comes first.
		for _, member in ipairs(byIdx) do
			if owner ~= nil then
				break
			end
			local claim = (CLAIMS[member.name] or {})[family.key]
			if member.isBot and claim ~= nil and Has(claim, member.pos) then
				owner = member.id
			end
		end
		for _, pos in ipairs(family.order) do
			if owner ~= nil then
				break
			end
			for _, member in ipairs(byIdx) do
				if member.isBot and member.pos == pos and not (REFUSES[member.name] or {})[family.key] then
					owner = member.id
					break
				end
			end
		end
		owners[family.key] = owner
	end
	return owners
end

-- Every name in an item's part tree, the item included. partsOf(name) returns its parts, or nil for a basic item.
local function AddTree(name, out, partsOf, depth)
	if out[name] or (depth or 0) > 8 then
		return
	end
	out[name] = true
	local parts = partsOf(name)
	if type(parts) == "table" then
		for _, part in ipairs(parts) do
			AddTree(part, out, partsOf, (depth or 0) + 1)
		end
	end
end

-- "item_double_circlet" is two Circlets.
local function BaseName(name)
	local rest = string.match(name, "^item_double_(.+)$")
	return rest ~= nil and ("item_" .. rest) or name
end

-- A cheap item in the place of a stripped team item (#15, maintainer, game 102: "data picked item then. if bracer is
-- not for kotl, use magic wand"). Keeper of the Light mid went Boots, then the 2,500-gold Boots of Travel with nothing
-- in between once his Spirit Vessel was stripped. The candidates come from Stratz (bots/lib/data/team_item_fillers.lua,
-- written by tools/item-builds/generate.js --fillers): the hero's most-bought finished items under 1000 gold for the
-- position. Bracer is the fallback when the data has none, or all of them are already in the list.
Strategy.FILLER_FALLBACK = "item_bracer"
-- No filler when the list's entries before the stripped item cost more than this (a late Pipe): a cheap item there
-- does not fill a gap.
Strategy.FILLER_MAX_BEFORE = 6000

-- Pure. The filler for one list: the first candidate (then the fallback) that the list does not buy already, on its
-- own or as a part, and that is not in exclude (name -> true: the part trees of the stripped items, so a Headdress
-- does not replace the Mekansm it builds). Returns the item, or nil and why ("in-list").
function Strategy.PickFiller(list, candidates, partsOf, exclude)
	local have = {}
	for i = 1, #list do
		if partsOf ~= nil then
			AddTree(list[i], have, partsOf)
		end
		have[list[i]] = true
		have[BaseName(list[i])] = true
	end
	for name in pairs(exclude or {}) do
		have[name] = true
	end
	local options = {}
	for _, name in ipairs(candidates or {}) do
		options[#options + 1] = name
	end
	options[#options + 1] = Strategy.FILLER_FALLBACK
	for _, name in ipairs(options) do
		if not have[name] then
			return name
		end
	end
	return nil, "in-list"
end

-- Pure. A team item put in for its owner builds its own parts, so a standalone part of it listed after it would be
-- bought a second time and sit idle (#15, game 137: Dazzle pos 5's Stratz list has a Headdress as the step toward
-- its later Mekansm; with the team Mekansm moved up to right after the boots he built the Mekansm, then a second
-- Headdress that sat in his backpack). Drops, after each inserted item, one standalone entry per part the inserted
-- item consumes (Mekansm: Headdress, Ring of Regen, Chainmail, their recipes; tools/item-builds/items.json), unless
-- the entries after it still build from that part more times than the standalone copies after it supply (a Drum of
-- Endurance later in the list keeps one Headdress). A later item's part tree stops at the inserted items: Guardian
-- Greaves build from the Mekansm, not from a second Headdress. Removes from out and early in place; returns the
-- dropped names.
function Strategy.DropInsertedParts(out, early, inserted, partsOf)
	local dropped = {}
	if partsOf == nil or #inserted == 0 then
		return dropped
	end
	local stops = {}
	for _, name in ipairs(inserted) do
		stops[name] = true
	end
	-- How many entries after index i build from part (each counts once), and how many standalone copies follow.
	local function LaterNeed(i, part)
		local consumers, copies = 0, 0
		for j = i + 1, #out do
			if out[j] == part then
				copies = copies + 1
			elseif not stops[out[j]] then
				-- Seeded with the inserted items, so the walk does not go into them.
				local tree = {}
				for name in pairs(stops) do
					tree[name] = true
				end
				AddTree(out[j], tree, partsOf)
				if tree[part] then
					consumers = consumers + 1
				end
			end
		end
		return consumers, copies
	end
	for _, name in ipairs(inserted) do
		local at = nil
		for i = 1, #out do
			if out[i] == name then
				at = i
				break
			end
		end
		local consumes = {}
		AddTree(name, consumes, partsOf)
		consumes[name] = nil
		if at ~= nil then
			local i = at + 1
			while i <= #out do
				local part = out[i]
				local drop = false
				if consumes[part] then
					local consumers, copies = LaterNeed(i, part)
					drop = consumers <= copies
				end
				if drop then
					consumes[part] = nil
					dropped[#dropped + 1] = part
					table.remove(out, i)
					table.remove(early, i)
				else
					i = i + 1
				end
			end
		end
	end
	return dropped
end

-- Pure. One bot's list under the plan:
--   * a team item whose family belongs to another bot (or to no bot) comes out;
--   * the flexible placeholder becomes this bot's pick;
--   * the base item of a family this bot owns goes in right after its boots (Urn of Shadows, Mekansm), and wherever
--     the list had it comes out; an upgrade of it (Spirit Vessel, Guardian Greaves) stays where the list had it;
--   * a starting part bought before the boots only for an item that came out goes too (Keeper of the Light's Ring
--     of Protection, game 101), unless a kept entry still builds from it.
--   * filler (optional, { items = candidates, costOf = function(name) }): a stripped team item leaves a cheap item
--     in its place (Strategy.PickFiller), unless this bot got a team item put in, or the entries before it cost more
--     than FILLER_MAX_BEFORE.
--   * a standalone part of an inserted item listed after it comes out (Strategy.DropInsertedParts).
-- me: this bot's player ID, mine: its flexible pick. Returns the list, the names taken out, the names put in, the
-- filler with why= when there is none ("inserted" | "late" | "in-list"; nil when nothing was stripped), the
-- upgrades of an inserted base item the list kept, inserted item -> the entry it follows, and the parts dropped.
function Strategy.ApplyPlan(list, me, mine, owners, partsOf, filler)
	-- An empty list (the Lone Druid bear) or a PvN one: nothing to plan.
	if #list == 0 or string.find(tostring(list[1]), "^PvN_") ~= nil then
		return list, {}, {}, nil, nil, {}, {}, {}
	end
	local stripAt = nil
	local firstBoots = nil
	local upgrades = {}
	for i = 1, #list do
		if BOOTS[list[i]] then
			firstBoots = i
			break
		end
	end
	local out, early, stripped, seen = {}, {}, {}, {}
	for i = 1, #list do
		local item = list[i]
		local family = FAMILY_OF[item]
		if item == Strategy.SLOT then
			if mine ~= nil and not seen[mine] then
				out[#out + 1] = mine
				early[#out] = false
				seen[mine] = true
			end
		elseif family ~= nil and owners[family.key] ~= me then
			stripped[#stripped + 1] = item
			stripAt = stripAt or (#out + 1)
		elseif family ~= nil and item == family.insert then
			-- This bot's own base item: it goes back in right after the boots below.
			seen[item] = true
		elseif family ~= nil or FLEX_ONE[item] then
			if family ~= nil and family.insert ~= nil and not seen[item] then
				upgrades[#upgrades + 1] = item
			end
			if not seen[item] then
				out[#out + 1] = item
				early[#out] = false
				seen[item] = true
			end
		else
			out[#out + 1] = item
			-- Bought before the boots: a starting item.
			early[#out] = firstBoots == nil or i < firstBoots
		end
	end
	local inserted = {}
	local at = nil
	for i = 1, #out do
		-- Not Guardian Greaves: a Mekansm goes in before the Greaves that build from it.
		if BOOTS[out[i]] and FAMILY_OF[out[i]] == nil then
			at = i + 1
			break
		end
	end
	if at == nil then
		for i = 1, #out do
			if out[i] == "item_magic_wand" then
				at = i + 1
				break
			end
		end
	end
	for _, family in ipairs(TEAM_FAMILIES) do
		if family.insert ~= nil and owners[family.key] == me then
			local where = at or (#out + 1)
			-- Never after the upgrade that builds from it (Guardian Greaves as the list's only boots).
			for i = 1, where - 1 do
				if FAMILY_OF[out[i]] == family then
					where = i
					break
				end
			end
			table.insert(out, where, family.insert)
			table.insert(early, where, false)
			inserted[#inserted + 1] = family.insert
			if at ~= nil then
				at = at + 1
			end
		end
	end
	local partDropped = Strategy.DropInsertedParts(out, early, inserted, partsOf)
	local fillerItem, fillerWhy = nil, nil
	if filler ~= nil and stripAt ~= nil then
		local before = 0
		if filler.costOf ~= nil then
			for i = 1, stripAt - 1 do
				before = before + (filler.costOf(out[i]) or 0)
			end
		end
		if #inserted > 0 then
			-- The Urn or Mekansm put in for this bot fills the gap already (Dark Willow in game 102: Essence Distiller
			-- out, Mekansm in).
			fillerWhy = "inserted"
		elseif before > Strategy.FILLER_MAX_BEFORE then
			fillerWhy = "late"
		else
			local strippedTree = {}
			if partsOf ~= nil then
				for _, name in ipairs(stripped) do
					AddTree(name, strippedTree, partsOf)
				end
			end
			fillerItem, fillerWhy = Strategy.PickFiller(out, filler.items, partsOf, strippedTree)
			if fillerItem ~= nil then
				table.insert(out, stripAt, fillerItem)
				table.insert(early, stripAt, false)
			end
		end
	end
	if #stripped > 0 and partsOf ~= nil then
		local pool = {}
		for _, name in ipairs(stripped) do
			AddTree(name, pool, partsOf)
		end
		-- Parts some kept entry still builds from.
		local used = {}
		for i = 1, #out do
			local tree = {}
			AddTree(out[i], tree, partsOf)
			for name in pairs(tree) do
				if name ~= out[i] then
					used[name] = true
				end
			end
		end
		local kept = {}
		for i = 1, #out do
			local base = BaseName(out[i])
			if early[i] and pool[base] and not used[base] and not KEEP_START[base] then
				stripped[#stripped + 1] = out[i]
			else
				kept[#kept + 1] = out[i]
			end
		end
		out = kept
	end
	-- The entry each inserted item follows, for the log ("start" when it is first).
	local after = {}
	for _, name in ipairs(inserted) do
		for i = 1, #out do
			if out[i] == name then
				after[name] = i > 1 and out[i - 1] or "start"
				break
			end
		end
	end
	return out, stripped, inserted, fillerItem, fillerWhy, upgrades, after, partDropped
end

-- Allies as the plan sees them. Same answer in every bot.
local function TeamMembers()
	local team = GetTeam()
	local roles = require(GetScriptDirectory() .. "/lib/systems/role").RoleAssignment[TeamKey(team)] or {}
	local members = {}
	for idx, pid in pairs(GetTeamPlayers(team) or {}) do
		local name = GetSelectedHeroName(pid)
		if name ~= nil and name ~= "" then
			members[#members + 1] =
				{ id = pid, name = name, pos = roles[idx] or idx, idx = idx, isBot = IsPlayerBot(pid) }
		end
	end
	return members
end

-- Player ID -> flexible pick, item -> player ID of the flexible picks, the enemy damage kind, family -> player ID, and
-- the allies.
function Strategy.TeamPlan()
	local members = TeamMembers()
	local rank, kind = Strategy.RankTeamItems()
	local plan, flexOwner = Strategy.FlexPlan(members, rank)
	return plan, flexOwner, kind, Strategy.PlanOwners(members, flexOwner), members
end

-- heroName -> { item = true } for what the plan took out of that bot's list (Site.FarmForMustHave skips them).
local strippedFor = {}
function Strategy.WasStripped(heroName, item)
	return (strippedFor[heroName] or {})[item] == true
end

local function PartsOf(name)
	local Item = require(GetScriptDirectory() .. "/lib/systems/item")
	local parts = Item[name]
	return type(parts) == "table" and parts or nil
end

local function ShortItems(items)
	local names = {}
	for _, name in ipairs(items) do
		names[#names + 1] = (string.gsub(name, "^item_", ""))
	end
	return #names > 0 and table.concat(names, ",") or "-"
end

-- Filler candidates per hero and position (bots/lib/data/team_item_fillers.lua), loaded once per team.
local fillerData = nil
local function FillerCandidates(heroName, pos)
	if fillerData == nil then
		local ok, data = pcall(require, GetScriptDirectory() .. "/lib/data/team_item_fillers")
		fillerData = ok and type(data) == "table" and data or {}
	end
	local byPos = fillerData[ShortName(heroName)]
	return byPos ~= nil and byPos[pos] or nil
end

local function ItemCost(name)
	local ok, cost = pcall(GetItemCost, BaseName(name))
	return ok and type(cost) == "number" and cost or 0
end

-- Applies the plan to this bot's list. Called from Fu.SetUserHeroInit and the hero builder: every root script that
-- loads the hero file (three of them) gets the planned list, and the line prints once per bot (again only when the
-- plan changes).
-- [SHy-TEAMITEMS] t= <hero> plan urn= mek= pipe= crimson= enemy= pick= inserted=<items> insertedAfter=<entries>
--   upgrade= stripped=<hero>:<items>
--   filler=<item>|-:<why> pos= partDropped=<items>
function Strategy.ApplyTeamItems(bot, list)
	if bot == nil or type(list) ~= "table" then
		return list
	end
	local heroName = bot:GetUnitName()
	local myId = bot:GetPlayerID()
	local plan, _, kind, owners, members = Strategy.TeamPlan()
	-- The position whose list the hero file picked (Item.GetRoleItemsBuyList).
	local okPos, myPos = pcall(function()
		return require(GetScriptDirectory() .. "/lib/systems/role").GetPosition(bot)
	end)
	if not okPos or type(myPos) ~= "number" then
		myPos = nil
		for _, member in ipairs(members) do
			if member.id == myId then
				myPos = member.pos
			end
		end
	end
	local filler = { items = FillerCandidates(heroName, myPos), costOf = ItemCost }
	local out, stripped, inserted, fillerItem, fillerWhy, upgrades, after, partDropped =
		Strategy.ApplyPlan(list, myId, plan[myId], owners, PartsOf, filler)
	-- insertedAfter=item_phase_boots: the entry each inserted item follows, in the order of inserted= (game 103 fix;
	-- maintainer: "cheap boots first (tranquil/arcane/phase/power thread), then urn/mekansm").
	local afterText = {}
	for _, name in ipairs(inserted) do
		afterText[#afterText + 1] = tostring(after[name] or "?")
	end
	local set = {}
	for _, name in ipairs(stripped) do
		set[name] = true
	end
	strippedFor[heroName] = set
	local nameOf = {}
	for _, member in ipairs(members) do
		nameOf[member.id] = ShortName(member.name)
	end
	local function Owner(key)
		return owners[key] ~= nil and (nameOf[owners[key]] or tostring(owners[key])) or "-"
	end
	local fillerText = "-"
	if fillerItem ~= nil then
		fillerText = (string.gsub(fillerItem, "^item_", ""))
	elseif fillerWhy ~= nil then
		fillerText = "-:" .. fillerWhy
	end
	local text = string.format(
		"%s plan urn=%s mek=%s pipe=%s crimson=%s enemy=%s pick=%s inserted=%s insertedAfter=%s upgrade=%s stripped=%s:%s filler=%s pos=%s partDropped=%s",
		ShortName(heroName),
		Owner("urn"),
		Owner("mek"),
		Owner("pipe"),
		Owner("crimson"),
		tostring(kind),
		tostring(plan[myId] or "-"),
		ShortItems(inserted),
		#afterText > 0 and table.concat(afterText, ",") or "-",
		ShortItems(upgrades),
		ShortName(heroName),
		ShortItems(stripped),
		fillerText,
		tostring(myPos or "?"),
		ShortItems(partDropped or {})
	)
	-- Game 102: the line printed three times per bot at t=-90 (the hero file loads from three root scripts).
	if bot._teamItemsLine ~= text then
		bot._teamItemsLine = text
		pcall(print, string.format("[SHy-TEAMITEMS] t=%.0f %s", DotaTime(), text))
	end
	return out
end

-- True when an ally hero already carries an item of this team-item family (a human, or a bot whose plan ran with
-- another roster). Upgrading our own copy (Urn into Spirit Vessel, Mekansm into Guardian Greaves) is fine.
function Strategy.AllyOwns(bot, item)
	local family = FAMILY_OF[item]
	if family == nil then
		return false
	end
	for _, name in ipairs(family.items) do
		if name ~= item and bot:FindItemSlot(name) >= 0 then
			return false
		end
	end
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if ally ~= nil and ally ~= bot and not ally:IsIllusion() then
			for _, name in ipairs(family.items) do
				if ally:FindItemSlot(name) >= 0 then
					return true
				end
			end
		end
	end
	return false
end

return Strategy
