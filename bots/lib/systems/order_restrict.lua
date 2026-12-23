-- Orders of a unit whose commands the engine restricts (#348, game 138). While Bex has swallowed a unit (Engorge),
-- the engine refuses every move, attack and cast order it is given: the server console prints
-- "tried to execute invalid order (74). Unit can't perform command, unit has commands restricted." for each one
-- (game 138: 342 such lines, 210 of them from 1 s before to 6 s after an Engorge, at 18-22 a second). The bots' own
-- thinks keep sending them, so the order wrappers drop them here instead: the engine would refuse them anyway, so no
-- decision changes, and Bex's own orders are not touched (she is never swallowed).
--
-- Modifier names, read on the unit itself through the engine's HasModifier (the HasModifier wrapper in
-- global_overrides.lua answers false for a unit that can't be seen, and a swallowed unit is out of the world):
--   - Engorge (orders dropped): the server console prints "Adding buff modifier_bex_engorge_victim from
--     npc_dota_hero_bex on npc_dota_hero_shadow_demon" (game 138); abilities_english.txt (game files 2026-12-11) has
--     the tooltip under modifier_bex_howling_mass_victim ("Engorged! Out of world and invulnerable inside of Bex &
--     Bogg"). Both are read.
--   - Madness (orders counted, not dropped): modifier_bex_madness_debuff ("MADNESS: Attacking a nearby allied hero -
--     or yourself."; bex_madness: "Mad heroes ... automatically attack the nearest allied hero, or themselves",
--     debuff_duration 2.5, +1 talent). The tooltip reads like a forced attack, but game 138 does not show the engine
--     refusing a Mad hero's orders: in the three windows where Bex saw a hero Mad with no Engorge near, 3 refusals in
--     all, where a swallowed hero gives 10-25 a second. Dropping them could cost a Mad hero his BKB or escape, so
--     they go through and the watch line counts them (sent=), to set against the console's refusals in that window.
-- Only in a game with Bex in it (either team): once the game clock passed 0 with no Bex picked, the wrappers only
-- read a flag.
--
-- Logs, once per restriction and unit (not per order):
--   [SHy-THINK] t= <hero> skip why=engorged method=<first dropped order> seen= invulnerable=
--   [SHy-THINK] t= <hero> skip-end why=engorged secs=<first to last dropped order> dropped=<orders dropped>
--   [SHy-THINK] t= <hero> watch why=mad method=<first order> seen= invulnerable=
--   [SHy-THINK] t= <hero> watch-end why=mad secs=<first to last order> sent=<orders sent to the engine>
-- seen= / invulnerable= are CanBeSeen and IsInvulnerable (through its wrapper, as ShouldSkipBotThink reads it) on the
-- unit at the first order: they show whether the mode thinks of a swallowed hero were already skipped.
local OrderRestrict = {}

-- { modifier, why, drop }: drop false only watches (counts the orders, lets them through).
OrderRestrict.MODIFIERS = {
	{ "modifier_bex_engorge_victim", "engorged", true },
	{ "modifier_bex_howling_mass_victim", "engorged", true },
	{ "modifier_bex_madness_debuff", "mad", false },
}
-- Heroes that apply them: Rubick can only steal The Howling Mass when Bex is in the game.
OrderRestrict.HEROES = { npc_dota_hero_bex = true }
-- The engine's unit orders (docs/BOT_API_RUNTIME.md). Not the ActionImmediate_* calls (buy, chat, glyph, courier,
-- level-up, item swap), not *_Delay (script-side only) and not Action_ClearActions (it also empties the script's
-- own action queue, which the code after the restriction expects).
OrderRestrict.METHODS = {}
for _, prefix in ipairs({ "Action_", "ActionPush_", "ActionQueue_" }) do
	for _, order in ipairs({
		"AttackMove",
		"AttackUnit",
		"DropItem",
		"MoveDirectly",
		"MovePath",
		"MoveToLocation",
		"MoveToUnit",
		"PickUpItem",
		"PickUpRune",
		"UseAbility",
		"UseAbilityOnEntity",
		"UseAbilityOnLocation",
		"UseAbilityOnTree",
		"UseShrine",
	}) do
		OrderRestrict.METHODS[#OrderRestrict.METHODS + 1] = prefix .. order
	end
end

local RECHECK_PRESENT = 30 -- game seconds between looks for a Bex before the clock passes 0 (picks still running)

-- The engine's HasModifier (Install sets it; the class method until then).
local rawHasModifier = nil
local present = false
local absent = false -- no Bex once the clock passed 0: no more looks this game
local presentCheckedAt = nil

-- Pure: the restriction a unit is under, given a HasModifier(unit, name) read: why and whether its orders are
-- dropped; nil when none.
function OrderRestrict.WhyFrom(hasModifier, unit)
	for _, entry in ipairs(OrderRestrict.MODIFIERS) do
		if hasModifier(unit, entry[1]) then
			return entry[2], entry[3]
		end
	end
	return nil, false
end

-- True when a hero that restricts orders was picked on either team.
function OrderRestrict.Present()
	if present then
		return true
	end
	if absent then
		return false
	end
	local now = DotaTime()
	if presentCheckedAt ~= nil and now - presentCheckedAt < RECHECK_PRESENT and now <= 0 then
		return false
	end
	presentCheckedAt = now
	for _, team in ipairs({ TEAM_RADIANT, TEAM_DIRE }) do
		for _, playerId in ipairs(GetTeamPlayers(team) or {}) do
			if OrderRestrict.HEROES[GetSelectedHeroName(playerId)] then
				present = true
				return true
			end
		end
	end
	absent = now > 0
	return false
end

-- The unit's restriction this frame (kept on the handle until GameTime() changes; never longer): why, drop.
function OrderRestrict.Why(unit)
	local frame = GameTime()
	if unit._orderRestrictFrame ~= frame then
		local why, drop = OrderRestrict.WhyFrom(rawHasModifier or CDOTA_Bot_Script.HasModifier, unit)
		unit._orderRestrictFrame = frame
		unit._orderRestrictWhy = why or false
		unit._orderRestrictDrop = drop
	end
	return unit._orderRestrictWhy or nil, unit._orderRestrictDrop
end

local function UnitName(unit)
	local ok, name = pcall(function()
		return unit:GetUnitName()
	end)
	return ok and (string.gsub(tostring(name), "npc_dota_hero_", "")) or "?"
end

local function EngineRead(unit, method)
	local ok, value = pcall(function()
		return CDOTA_Bot_Script[method](unit)
	end)
	return ok and tostring(value) or "?"
end

local function LogEnd(unit, state)
	print(
		string.format(
			"[SHy-THINK] t=%.0f %s %s why=%s secs=%.1f %s=%d",
			DotaTime(),
			UnitName(unit),
			state.drop and "skip-end" or "watch-end",
			state.why,
			state.lastAt - state.since,
			state.drop and "dropped" or "sent",
			state.orders
		)
	)
end

-- Called by every wrapped order: true when the order is to be dropped.
function OrderRestrict.Drop(unit, method)
	if not OrderRestrict.Present() then
		return false
	end
	local why, drop = OrderRestrict.Why(unit)
	local state = unit._orderRestrict
	if why == nil then
		if state ~= nil then
			unit._orderRestrict = nil
			LogEnd(unit, state)
		end
		return false
	end
	local now = DotaTime()
	if state == nil or state.why ~= why then
		if state ~= nil then
			LogEnd(unit, state)
		end
		state = { why = why, drop = drop, since = now, lastAt = now, orders = 0 }
		unit._orderRestrict = state
		print(
			string.format(
				"[SHy-THINK] t=%.0f %s %s why=%s method=%s seen=%s invulnerable=%s",
				now,
				UnitName(unit),
				drop and "skip" or "watch",
				why,
				method,
				EngineRead(unit, "CanBeSeen"),
				EngineRead(unit, "IsInvulnerable")
			)
		)
	end
	state.orders = state.orders + 1
	state.lastAt = now
	return drop
end

-- Wraps the unit orders of CDOTA_Bot_Script. Install it after every other order wrapper (global_overrides.lua, at
-- its end), so a dropped order does not reach their bookkeeping. hasModifier: the engine's own HasModifier.
function OrderRestrict.Install(hasModifier)
	if OrderRestrict.installed then
		return
	end
	OrderRestrict.installed = true
	local UnitClass = CDOTA_Bot_Script
	if UnitClass == nil then
		return
	end
	rawHasModifier = hasModifier or UnitClass.HasModifier
	for _, method in ipairs(OrderRestrict.METHODS) do
		local original = UnitClass[method]
		if original ~= nil then
			UnitClass[method] = function(self, ...)
				if self ~= nil then
					local ok, drop = pcall(OrderRestrict.Drop, self, method)
					if ok and drop then
						return nil
					end
				end
				return original(self, ...)
			end
		end
	end
end

return OrderRestrict
