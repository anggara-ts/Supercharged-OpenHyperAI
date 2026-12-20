-- bots/lib/systems/fog_fight_rules.lua (#330, #325): enemy heroes known near a fight but not in the duel's list.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/fog_fight_rules"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/fog_fight_rules")
end

local function at(x, y)
	return { x = x, y = y }
end

T.test("fog fight: game 213 at the Radiant bottom T3 (t=1733)", function()
	local R = rules()
	-- Sniper's target Bloodseeker at the T3; Techies in sight 900 away; Wisp and Puck last seen near it 3s ago.
	local spot = at(-3780, -6009)
	local enemies = {
		{ name = "npc_dota_hero_bloodseeker", alive = true, visible = true, loc = spot, ago = 0 },
		{ name = "npc_dota_hero_techies", alive = true, visible = true, loc = at(-3947, -6284 - 600), ago = 0 },
		{ name = "npc_dota_hero_wisp", alive = true, visible = false, loc = at(-4600, -5500), ago = 3 },
		{ name = "npc_dota_hero_puck", alive = true, visible = false, loc = at(-4300, -5300), ago = 3 },
		{ name = "npc_dota_hero_primal_beast", alive = false, visible = false, loc = spot, ago = 40 },
	}
	local out = R.Count(spot, 1733, enemies, { npc_dota_hero_bloodseeker = true })
	T.eq(out.seen, 1, "Techies in sight")
	T.eq(out.unseen, 2, "Wisp and Puck last seen near")
	T.eq(out.total, 3)
	T.eq(out.src, "seen+lastseen")
	T.eq(out.heroes, "techies:seen,wisp:lastseen,puck:lastseen")
	-- Seen 9s ago: no longer counted.
	enemies[3].ago, enemies[4].ago = 9, 9
	T.eq(R.Count(spot, 1733, enemies, { npc_dota_hero_bloodseeker = true }).unseen, 0, "9s ago: out")
	-- Last seen 1600 away: out.
	enemies[3].ago, enemies[3].loc, enemies[4].ago = 3, at(-3780 + 1600, -6009), 3
	T.eq(R.Count(spot, 1733, enemies, { npc_dota_hero_bloodseeker = true }).unseen, 1, "Wisp 1600 away: out, Puck in")
end)

T.test("fog fight: a reported cast counts in our vision and in the fog (maintainer, 2026-12-20)", function()
	local R = rules()
	local spot = at(1000, 1000)
	local e = { name = "npc_dota_hero_zuus", alive = true, visible = false, loc = at(6000, 6000), ago = 60 }
	e.cast = { at = 98, loc = at(1500, 1200), locVisible = true, castRange = 800 }
	T.eq((R.Source(spot, 100, e)), "cast-vis", "landed in our vision 540 away")
	e.cast.locVisible = false
	T.eq((R.Source(spot, 100, e)), "cast-fog", "a fogged spot counts too")
	T.eq((R.Source(spot, 106, e)), nil, "6s ago: out")
	-- A no-target cast (0,0) with the caster's position read: placed by the caster.
	e.cast = { at = 99, loc = at(0, 0), locVisible = false, casterPos = at(1100, 900) }
	T.eq((R.Source(spot, 100, e)), "cast-fog", "placed by the caster's position")
	-- Neither: unplaced, and not counted.
	e.cast = { at = 99, loc = nil, casterPos = nil }
	local source, unplaced = R.Source(spot, 100, e)
	T.eq(source, nil)
	T.eq(unplaced, true)
	local out = R.Count(spot, 100, { e })
	T.eq(out.total, 0)
	T.eq(out.unplaced, 1)
	-- A cast 1300 away: out.
	e.cast = { at = 99, loc = at(2300, 1000), locVisible = true, castRange = 800 }
	T.eq((R.Source(spot, 100, e)), nil, "1300 away: out")
end)

T.test("fog fight: a global cast's spot does not place its caster (game 216, t=1701)", function()
	local R = rules()
	-- Zeus' Nimbus (cast range 0, anywhere on the map) landed 468 from Bloodseeker's fight; Zeus unseen for 13.7s.
	local spot = at(1551 - 468, 1008)
	local e = { name = "npc_dota_hero_zuus", alive = true, visible = false, loc = at(6000, 6000), ago = 13.7 }
	e.cast = { at = 1700, spell = "zuus_cloud", loc = at(1551, 1008), locVisible = true, castRange = 0 }
	local source, unplaced, far = R.Source(spot, 1701, e)
	T.eq(source, nil, "range 0: the spot does not place Zeus")
	T.eq(unplaced, false)
	T.eq(far, true)
	local out = R.Count(spot, 1701, { e })
	T.eq(out.total, 0)
	T.eq(out.far, 1, "counted as far")
	T.eq(out.unplaced, 0, "not as unplaced")
	-- An 800-range spell at the same spot counts.
	e.cast = { at = 1700, spell = "zuus_lightning_bolt", loc = at(1551, 1008), locVisible = true, castRange = 800 }
	T.eq((R.Source(spot, 1701, e)), "cast-vis", "800 range: placed")
	-- A range over CAST_PLACE_RANGE or an unknown range: not placed.
	e.cast.castRange = 3000
	T.eq((R.Source(spot, 1701, e)), nil, "3000 range: out")
	e.cast.castRange = nil
	source, unplaced, far = R.Source(spot, 1701, e)
	T.eq(source, nil, "unknown range: out")
	T.eq(far, true)
	-- The caster's position still counts with range 0.
	e.cast = { at = 1700, spell = "zuus_cloud", loc = at(1551, 1008), castRange = 0, casterPos = at(1200, 1100) }
	T.eq((R.Source(spot, 1701, e)), "cast-fog", "placed by the caster's position")
	-- A listed global spell whose range reads small (our bot's cast-range items added by the wrapper): out.
	e.cast = { at = 1700, spell = "zuus_cloud", loc = at(1551, 1008), locVisible = true, castRange = 225 }
	T.eq((R.Source(spot, 1701, e)), nil, "a global spell: out whatever the range reads")
	T.eq(R.GLOBAL_SPELLS.sniper_assassinate, true)
	T.eq(R.SpotPlaces({ spell = "lion_impale", castRange = 1600 }), true, "the edge is in")
	T.eq(R.SpotPlaces({ spell = "lion_impale", castRange = 1601 }), false)
	T.eq(R.SpotPlaces(nil), false)
end)

T.test("fog fight: enemies gathered at the Roshan pit (game 215, t=4582)", function()
	local R = rules()
	local pit = R.PITS[2]
	local spot = at(2194, -2552) -- the game 215 fight spot, ~830 from the Dire-side pit
	local e = { name = "npc_dota_hero_puck", alive = true, visible = false, loc = at(pit.x + 300, pit.y), ago = 20 }
	T.eq((R.Source(spot, 4582, e)), "pit", "seen at the pit 20s ago")
	e.ago = 35
	T.eq((R.Source(spot, 4582, e)), nil, "35s ago: out")
	e.ago = 20
	T.eq((R.Source(at(-2000, -2000), 4582, e)), nil, "a spot far from the pit: out")
	-- Roshan killed there by the enemy 10s ago: an unseen hero not seen elsewhere in 8s counts.
	local far = { name = "npc_dota_hero_wisp", alive = true, visible = false, loc = at(-6000, -6000), ago = 20 }
	local roshan = { at = 4572, pit = pit, byEnemy = true }
	T.eq((R.Source(spot, 4582, far, { pit }, roshan)), "pit", "enemy Roshan kill, hero unseen for 20s")
	far.ago = 3
	T.eq((R.Source(spot, 4582, far, { pit }, roshan)), nil, "seen 3s ago across the map: out")
	far.ago = 20
	roshan.byEnemy = false
	T.eq((R.Source(spot, 4582, far, { pit }, roshan)), nil, "our own kill: out")
	roshan.byEnemy = true
	T.eq((R.Source(spot, 4620, far, { pit }, roshan)), nil, "48s after the kill: out")
	-- Only the pit in use is read: the other pit gives nothing.
	T.eq((R.Source(spot, 4582, e, { R.PITS[1] })), nil, "the empty pit: out")
	T.eq(R.CurrentPit(600), R.PITS[1], "before 15:00: the Radiant-side pit")
	T.eq(R.CurrentPit(1200), R.PITS[1], "day")
	T.eq(R.CurrentPit(4582), R.PITS[2], "4582 % 600 = 382: night")
	T.eq(R.Placed(at(0, 0)), false)
	T.eq(R.Placed(nil), false)
	T.eq(R.Placed(at(5, 0)), true)
end)

T.test("fog fight: the pits are utils.lua's Roshan spots", function()
	local R = rules()
	local src = T.read("bots/lib/systems/utils.lua")
	T.ok(string.find(src, "Utils.RadiantRoshanLoc = Vector(-2984, 2349", 1, true) ~= nil, "Radiant pit")
	T.ok(string.find(src, "Utils.DireRoshanLoc = Vector(2980, -2816", 1, true) ~= nil, "Dire pit")
	T.eq(R.PITS[1].x, -2984)
	T.eq(R.PITS[2].y, -2816)
end)

T.test("fog fight: the API side loads and gives an empty count with every enemy in sight", function()
	rules()
	package.loaded[GetScriptDirectory() .. "/lib/systems/fog_fight"] = nil
	local F = require(GetScriptDirectory() .. "/lib/systems/fog_fight")
	F.Tick()
	local out = F.Known(GetBot():GetLocation(), {})
	T.eq(out.unseen, 0, "the stub's last-seen time is 0: all in sight")
	-- A fogged cast of an enemy hero is kept for the count.
	F.OnCast({ spell = "zuus_thundergods_wrath", heroName = "npc_dota_hero_zuus", team = GetOpposingTeam() })
	T.ok(F.casts.npc_dota_hero_zuus ~= nil, "kept")
	T.eq(F.casts.npc_dota_hero_zuus.castRange, nil, "no ability handle: no range")
	-- The range is read from the ability handle; a failing read or a spell name gives none.
	local ability = {
		GetCastRange = function()
			return 800
		end,
	}
	F.OnCast({
		spell = "zuus_lightning_bolt",
		heroName = "npc_dota_hero_zuus",
		team = GetOpposingTeam(),
		ability = ability,
	})
	T.eq(F.casts.npc_dota_hero_zuus.castRange, 800, "read from the handle")
	local broken = {
		GetCastRange = function()
			error("null handle")
		end,
	}
	F.OnCast({ spell = "zuus_cloud", heroName = "npc_dota_hero_zuus", team = GetOpposingTeam(), ability = broken })
	T.eq(F.casts.npc_dota_hero_zuus.castRange, nil, "a failed read: none")
	F.OnCast({ spell = "zuus_cloud", heroName = "npc_dota_hero_zuus", team = GetOpposingTeam(), ability = "zuus_cloud" })
	T.eq(F.casts.npc_dota_hero_zuus.castRange, nil, "a spell name: none")
	F.OnCast({ spell = "item_tango", heroName = "npc_dota_hero_wisp", team = GetTeam() })
	T.eq(F.casts.npc_dota_hero_wisp, nil, "our own team's cast is not")
end)
