-- bots/lib/systems/ld_handoff_rules.lua (#341): the Lone Druid -> Spirit Bear item hand-off.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_lone_druid" })
	return require(GetScriptDirectory() .. "/lib/systems/ld_handoff_rules")
end

local bearItems = { item_phase_boots = true, item_diffusal_blade = true }

T.test("ld handoff: Lone Druid leaves a dropped bear item for a living bear", function()
	local R = load()
	T.eq(R.LeaveForBear("item_phase_boots", bearItems, true, false, 0), true, "just dropped")
	T.eq(R.LeaveForBear("item_phase_boots", bearItems, true, false, nil), true, "not timed yet")
	T.eq(R.LeaveForBear("item_phase_boots", bearItems, true, false, R.GIVE_UP_SECS - 1), true, "still waiting")
end)

T.test("ld handoff: Lone Druid may take it back when the bear cannot", function()
	local R = load()
	T.eq(R.LeaveForBear("item_phase_boots", bearItems, false, false, 5), false, "bear dead")
	T.eq(R.LeaveForBear("item_phase_boots", bearItems, true, true, 5), false, "bear already has one")
	T.eq(R.LeaveForBear("item_phase_boots", bearItems, true, false, R.GIVE_UP_SECS), false, "bear never came")
	T.eq(R.LeaveForBear("item_magic_wand", bearItems, true, false, 0), false, "not a bear item")
	T.eq(R.LeaveForBear(nil, bearItems, true, false, 0), false, "no item")
	T.eq(R.LeaveForBear("item_phase_boots", nil, true, false, 0), false, "no bear item list")
end)

T.test("ld handoff: the bear goes for a near item with room and HP", function()
	local R = load()
	T.eq(R.BearGoes(0, false, true, 1.0), true, "at the item")
	T.eq(R.BearGoes(R.BEAR_REACH, false, true, 0.5), true, "at the edge of reach")
	T.eq(R.BearGoes(R.BEAR_REACH + 1, false, true, 1.0), false, "too far: team roam walks it to Lone Druid")
	T.eq(R.BearGoes(100, true, true, 1.0), false, "already holds one")
	T.eq(R.BearGoes(100, false, false, 1.0), false, "no free slot: it would stand on the item")
	T.eq(R.BearGoes(100, false, true, 0.3), false, "low HP")
	T.eq(R.BearGoes(nil, false, true, 1.0), false, "no distance")
end)

T.test("ld handoff: outcome of a marked hand-off", function()
	local R = load()
	T.eq(R.Outcome(true, false, true, false, 10), "pickup", "the bear holds it")
	T.eq(R.Outcome(false, false, true, false, 1), "pickup", "picked before the watch saw it on the ground")
	T.eq(R.Outcome(true, true, false, false, 10), nil, "still on the ground")
	T.eq(R.Outcome(true, false, false, true, 10), "repick", "game 121: back in Lone Druid's slots")
	T.eq(R.Outcome(true, false, false, false, 10), "gone", "on the ground before, held by neither")
	T.eq(R.Outcome(false, false, false, true, 5), nil, "drop order not done yet")
	T.eq(R.Outcome(false, false, false, true, R.UNDROPPED_SECS), "forget", "the drop never happened")
end)

T.test("ld handoff: Utils.IsBear is true for the bear only", function()
	T.stub.reset({ hero = "npc_dota_hero_lone_druid" })
	local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
	local function unit(name)
		return {
			GetUnitName = function()
				return name
			end,
		}
	end
	-- Game 121: it was true for every unit, so the bear's pickup ran for Lone Druid and took his drop back.
	T.eq(Utils.IsBear(unit("npc_dota_hero_lone_druid")), false, "Lone Druid")
	T.eq(Utils.IsBear(unit("npc_dota_hero_lion")), false, "another hero")
	T.eq(Utils.IsBear(unit("npc_dota_hero_lone_druid_bear")), true, "the bear (script name)")
	T.eq(Utils.IsBear(unit("npc_dota_lone_druid_bear1")), true, "the bear (engine name)")
end)
