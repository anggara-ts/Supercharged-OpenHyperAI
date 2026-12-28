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
	T.eq(R.GLOBAL_SPELLS.sniper_assassinate, nil, "Assassinate is a reach spell (live game 216)")
	T.eq(R.GLOBAL_SPELLS.spectre_haunt, nil, "Haunt is a reach spell (live game 216)")
	T.eq(R.SpotPlaces({ spell = "lion_impale", castRange = 1600 }), true, "the edge is in")
	T.eq(R.SpotPlaces({ spell = "lion_impale", castRange = 1601 }), false)
	T.eq(R.SpotPlaces(nil), false)
end)

T.test("fog fight: Haunt, Assassinate and the teleports bring their caster (maintainer, live game 216)", function()
	local R = rules()
	for spell, kind in pairs(R.REACH_SPELLS) do
		T.eq(R.GLOBAL_SPELLS[spell], nil, spell .. " is not also a global spell (" .. kind .. ")")
	end
	T.eq(R.HAUNT_SECONDS, 6, "Haunt's duration, datafeed hero 67")
	local spot = at(1000, 1000)
	-- Haunt: Spectre counts toward any spot for its 6 s, with no spot of its own, and not after.
	local spectre = { name = "npc_dota_hero_spectre", alive = true, visible = false, loc = at(-6000, -6000), ago = 30 }
	spectre.reach = { at = 100, spell = "spectre_haunt" }
	T.eq((R.Source(spot, 105.9, spectre)), "cast-haunt", "5.9 s after Haunt")
	T.eq((R.Source(at(-5000, 5000), 103, spectre)), "cast-haunt", "any spot")
	local source, unplaced, far = R.Source(spot, 106.1, spectre)
	T.eq(source, nil, "6.1 s after Haunt: out")
	T.eq(unplaced, false, "a Haunt with no spot is not unplaced")
	T.eq(far, false)
	-- A later ordinary cast (kept in e.cast) does not hide the Haunt.
	spectre.cast = { at = 102, spell = "spectre_spectral_dagger", loc = at(-6000, -5500), castRange = 1800 }
	T.eq((R.Source(spot, 104, spectre)), "cast-haunt", "a Dagger after the Haunt")
	-- In sight far away, Haunt still counts; without it she does not.
	spectre.visible, spectre.ago, spectre.cast = true, 0, nil
	T.eq((R.Source(spot, 104, spectre)), "cast-haunt", "in sight far away, haunting")
	spectre.reach = nil
	T.eq((R.Source(spot, 104, spectre)), nil, "in sight far away, no Haunt")
	-- Assassinate: by its spot (the target's position) within CAST_RADIUS.
	local sniper = { name = "npc_dota_hero_sniper", alive = true, visible = false, loc = at(-6000, 6000), ago = 30 }
	sniper.reach = { at = 100, spell = "sniper_assassinate", loc = at(1900, 1000) }
	T.eq((R.Source(spot, 102, sniper)), "cast-reach", "spot 900 from the fight")
	sniper.reach.loc = at(3000, 1000)
	T.eq((R.Source(spot, 102, sniper)), nil, "spot 2000 from the fight: out")
	sniper.reach.loc = at(1900, 1000)
	T.eq((R.Source(spot, 105.5, sniper)), nil, "after CAST_SECONDS: out")
	sniper.reach.loc = nil
	source, unplaced = R.Source(spot, 102, sniper)
	T.eq(source, nil, "no spot")
	T.eq(unplaced, true, "no spot: unplaced")
	-- The same cast in e.cast (no e.reach) is not read by range: no far.
	sniper.reach = nil
	sniper.cast = { at = 100, spell = "sniper_assassinate", loc = at(1900, 1000), castRange = 3000 }
	source, unplaced, far = R.Source(spot, 102, sniper)
	T.eq(source, nil)
	T.eq(far, false, "a reach spell is never far")
	-- Teleportation / Relocate: the arrival spot, for ARRIVE_SECONDS.
	local furion = { name = "npc_dota_hero_furion", alive = true, visible = false, loc = at(-6000, 6000), ago = 30 }
	furion.reach = { at = 100, spell = "furion_teleportation", loc = at(1300, 1300) }
	T.eq((R.Source(spot, 102, furion)), "cast-arrive", "lands 424 from the fight")
	T.eq((R.Source(spot, 100 + R.ARRIVE_SECONDS - 0.1, furion)), "cast-arrive", "landed, still there")
	T.eq((R.Source(spot, 100 + R.ARRIVE_SECONDS + 0.1, furion)), nil, "after ARRIVE_SECONDS: out")
	local wisp = { name = "npc_dota_hero_wisp", alive = true, visible = false, loc = at(-6000, 6000), ago = 30 }
	wisp.reach = { at = 100, spell = "wisp_relocate", loc = at(-6272, 3748) }
	T.eq((R.Source(spot, 102, wisp)), nil, "Relocate to another spot: out")
	-- Count: the sources by name.
	spectre.visible, spectre.ago, spectre.reach = false, 30, { at = 100, spell = "spectre_haunt" }
	sniper.cast, sniper.reach = nil, { at = 100, spell = "sniper_assassinate", loc = at(1900, 1000) }
	local out = R.Count(spot, 102, { spectre, sniper, furion, wisp })
	T.eq(out.unseen, 3)
	T.eq(out.src, "cast-haunt+cast-reach+cast-arrive")
	-- Nimbus is still far.
	local zeus = { name = "npc_dota_hero_zuus", alive = true, visible = false, loc = at(6000, 6000), ago = 13.7 }
	zeus.cast = { at = 101, spell = "zuus_cloud", loc = at(1468, 1000), locVisible = true, castRange = 0 }
	out = R.Count(spot, 102, { zeus })
	T.eq(out.total, 0)
	T.eq(out.far, 1, "Nimbus: far=1")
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
	T.eq(F.casts.npc_dota_hero_zuus.castRange, nil, "a global spell with no cast range in the game files: none")
	-- A fogged caster's ability is never asked for GetCastRange (the engine refuses it and returns -1): the range comes
	-- from the game files by spell name, at the highest level (game 231: all 518 [SHy-FOGCAST] lines read range=-).
	local ability = {
		GetCastRange = function()
			error("unseen caster: the engine would refuse this read")
		end,
	}
	F.OnCast({
		spell = "zuus_lightning_bolt",
		heroName = "npc_dota_hero_zuus",
		team = GetOpposingTeam(),
		ability = ability,
	})
	T.eq(F.casts.npc_dota_hero_zuus.castRange, 850, "Lightning Bolt from the game files (700-850), no engine read")
	local broken = {
		GetCastRange = function()
			error("null handle")
		end,
	}
	F.OnCast({ spell = "zuus_cloud", heroName = "npc_dota_hero_zuus", team = GetOpposingTeam(), ability = broken })
	T.eq(F.casts.npc_dota_hero_zuus.castRange, nil, "Nimbus lists cast range 0 (global): none")
	F.OnCast({ spell = "zuus_cloud", heroName = "npc_dota_hero_zuus", team = GetOpposingTeam(), ability = "zuus_cloud" })
	T.eq(F.casts.npc_dota_hero_zuus.castRange, nil, "a spell name handle: none either")
	F.OnCast({ spell = "item_tango", heroName = "npc_dota_hero_wisp", team = GetTeam() })
	T.eq(F.casts.npc_dota_hero_wisp, nil, "our own team's cast is not")
	-- A reach cast is kept apart, in sight too, and a later cast does not replace it.
	local inSight = {
		IsNull = function()
			return false
		end,
		GetLocation = function()
			return Vector(-6000, -6000, 0)
		end,
		CanBeSeen = function()
			return true
		end,
	}
	local enemy = GetOpposingTeam()
	F.OnCast({ spell = "spectre_haunt", heroName = "npc_dota_hero_spectre", team = enemy, caster = inSight })
	T.eq(F.reach.npc_dota_hero_spectre.spell, "spectre_haunt", "a Haunt in sight is kept")
	T.eq(F.casts.npc_dota_hero_spectre, nil, "not as an ordinary cast")
	F.OnCast({ spell = "spectre_spectral_dagger", heroName = "npc_dota_hero_spectre", team = enemy })
	T.eq(F.reach.npc_dota_hero_spectre.spell, "spectre_haunt", "a later Dagger does not replace it")
	T.eq(F.casts.npc_dota_hero_spectre.spell, "spectre_spectral_dagger")
	F.OnCast({
		spell = "sniper_assassinate",
		heroName = "npc_dota_hero_sniper",
		team = enemy,
		location = Vector(1900, 1000, 0),
	})
	T.eq(F.reach.npc_dota_hero_sniper.loc.x, 1900, "Assassinate keeps its spot")
	F.OnCast({ spell = "wisp_relocate", heroName = "npc_dota_hero_wisp", team = GetTeam() })
	T.eq(F.reach.npc_dota_hero_wisp, nil, "our own team's reach cast is not kept")
end)

T.test("fog fight: a lastseen hero that was leaving does not count (game 216, t=1361)", function()
	local R = rules()
	-- Primal Beast on Pudge (0.12 HP); Templar Assassin (0.41 HP, running off) and Sniper (0.23 HP) had just left that
	-- fight; Riki last seen near with no sample (invisible).
	local spot, from = at(-2000, -1500), at(-2400, -1700)
	local now = 1361
	local ta =
		{ name = "npc_dota_hero_templar_assassin", alive = true, visible = false, loc = at(-1500, -1200), ago = 2 }
	ta.track = { at = now - 2.2, hp = 0.41, loc = at(-1500, -1200), prevLoc = at(-1700, -1350) }
	local sniper = { name = "npc_dota_hero_sniper", alive = true, visible = false, loc = at(-1300, -1000), ago = 3 }
	sniper.track = { at = now - 3, hp = 0.23, loc = at(-1300, -1000) }
	local riki = { name = "npc_dota_hero_riki", alive = true, visible = false, loc = at(-1800, -1300), ago = 4 }
	local pudge = { name = "npc_dota_hero_pudge", alive = true, visible = true, loc = spot, ago = 0 }
	local enemies = { pudge, ta, sniper, riki }
	local out = R.Count(spot, now, enemies, { npc_dota_hero_pudge = true }, nil, nil, from)
	T.eq(out.unseen, 1, "only Riki counts")
	T.eq(out.heroes, "riki:lastseen")
	T.eq(out.dropped, "templar_assassin:away,sniper:low")
	-- The duel read at t=1361 (toKill 3.8, toDie 7.4, allies 1): fog-outnumbered before, no verdict now.
	package.loaded[GetScriptDirectory() .. "/lib/systems/duel_rules"] = nil
	local D = require(GetScriptDirectory() .. "/lib/systems/duel_rules")
	local s = { enemiesNear = 1, myHealth = 740, enemyDps = 100, enemyHealth = 380, myDps = 100, allies = 1, hp = 0.51 }
	s.fogOthers = 3
	T.eq(select(2, D.Verdict(s)), "fog-outnumbered", "as logged")
	s.fogOthers = out.total
	local verdict, why = D.Verdict(s)
	T.eq(verdict, nil, "no leave")
	T.eq(why, "fog-even")
	-- Not leaving: counted as before.
	ta.track.prevLoc = at(-1400, -1150)
	T.eq((R.Source(spot, now, ta, nil, nil, from)), "lastseen", "coming toward us")
	ta.track = { at = now - 2.2, hp = 0.41, loc = at(-1500, -1200) }
	T.eq((R.Source(spot, now, ta, nil, nil, from)), "lastseen", "one sample: counts")
	-- A sample from an older sighting (2.2 s apart from the last sighting's age): counts as before.
	sniper.track.at = now - 6
	T.eq((R.Source(spot, now, sniper)), "lastseen", "an older sample")
	sniper.track.at = now - 3
	-- A record with no HP read counts as before.
	sniper.track.hp = nil
	T.eq((R.Source(spot, now, sniper)), "lastseen", "no HP read")
	sniper.track.hp = 0.23
	-- A dropped Sniper still counts by his Assassinate on the fight.
	sniper.reach = { at = now - 1, spell = "sniper_assassinate", loc = at(-2100, -1500) }
	T.eq((R.Source(spot, now, sniper)), "cast-reach", "Assassinate from the fog")
	sniper.reach = nil
	-- ... and not as gathered at the pit.
	local pitSpot = R.PITS[1]
	local atPit = { name = "npc_dota_hero_sniper", alive = true, visible = false, loc = at(-2900, 2300), ago = 3 }
	atPit.track = { at = now - 3, hp = 0.23, loc = at(-2900, 2300) }
	local source, _, _, dropped = R.Source(at(pitSpot.x + 300, pitSpot.y), now, atPit, { pitSpot })
	T.eq(source, nil, "a fled hero is not counted at the pit")
	T.eq(dropped, "low")
	atPit.track.hp = 0.9
	T.eq((R.Source(at(pitSpot.x + 300, pitSpot.y), now, atPit, { pitSpot })), "lastseen", "a healthy one is")
	-- The away test uses the spot when there is no from.
	ta.track = { at = now - 2.2, hp = 0.9, loc = at(-1500, -1200), prevLoc = at(-1700, -1350) }
	T.eq(R.Leaving(now, ta, spot), "away", "away from the spot")
end)

T.test("fog fight: a no-target cast gives no spot (game 216, t=2746)", function()
	local R = rules()
	T.eq(R.NoTarget(4), true, "no target")
	T.eq(R.NoTarget(4 + 512 + 256), true, "a toggled no-target item (Power Treads)")
	T.eq(R.NoTarget(0), true, "no target bit at all")
	T.eq(R.NoTarget(8), false, "unit target")
	T.eq(R.NoTarget(16 + 32), false, "point AOE")
	T.eq(R.NoTarget(4 + 8192), false, "optional unit target")
	T.eq(R.NoTarget(4 + 16384), false, "optional point")
	T.eq(R.NoTarget(2 ^ 34 + 16), false, "a high bit set: the low bits still read")
	T.eq(R.NoTarget(nil), nil, "no read")
	package.loaded[GetScriptDirectory() .. "/lib/systems/fog_fight"] = nil
	local F = require(GetScriptDirectory() .. "/lib/systems/fog_fight")
	F.Ensure()
	local function ability(behavior)
		return {
			GetBehavior = function()
				if behavior == "err" then
					error("null handle")
				end
				return behavior
			end,
			GetCastRange = function()
				return 0
			end,
		}
	end
	local enemy = GetOpposingTeam()
	-- Puck's Power Treads at the spot of a watcher lit long before.
	local cast = { spell = "item_power_treads", heroName = "npc_dota_hero_puck", team = enemy }
	cast.location, cast.ability = Vector(-3484, 34, 0), ability(4 + 512)
	F.OnCast(cast)
	T.eq(F.casts.npc_dota_hero_puck.loc, nil, "no-target: the stale spot is dropped")
	cast.spell, cast.ability = "puck_illusory_orb", ability(16)
	F.OnCast(cast)
	T.eq(F.casts.npc_dota_hero_puck.loc.x, -3484, "a point spell keeps its spot")
	cast.spell, cast.ability = "item_power_treads", ability("err")
	F.OnCast(cast)
	T.eq(F.casts.npc_dota_hero_puck.loc.x, -3484, "an unreadable behaviour keeps the spot (and the range gate)")
	local src = T.read("bots/lib/systems/fog_fight.lua")
	T.ok(string.find(src, "skipped=%d range=%s beh=%s", 1, true) ~= nil, "the behaviour read is logged")
end)

T.test("fog fight: the enemy heroes in sight are sampled for the leaving read", function()
	rules()
	package.loaded[GetScriptDirectory() .. "/lib/systems/fog_fight"] = nil
	local F = require(GetScriptDirectory() .. "/lib/systems/fog_fight")
	local enemies = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	T.ok(#enemies > 0, "the stub has enemy heroes")
	local enemy = enemies[1]
	local name = enemy:GetUnitName()
	F.Sample(100)
	T.ok(F.track[name] ~= nil, "sampled")
	T.eq(F.track[name].prevLoc, nil, "one sample: no spot before")
	local first = F.track[name].loc
	F.Sample(100.5)
	T.eq(F.track[name].prevLoc.x, first.x, "the spot before is kept")
	F.Sample(103)
	T.eq(F.track[name].prevLoc, nil, "a gap over TRACK_GAP_MAX: no spot before")
	T.near(F.track[name].hp, enemy:GetHealth() / enemy:GetMaxHealth(), 1e-6, "the HP share")
	local record = nil
	for _, e in ipairs(F.Enemies()) do
		if e.name == name then
			record = e
		end
	end
	T.ok(record ~= nil and record.track == F.track[name], "the count's record carries the sample")
end)

T.test("fog fight: each counted hero weighs its HP share (maintainer, 2026-12-27; live game bebd18b t=1768)", function()
	local R = rules()
	-- Terrorblade on Dazzle: Earthshaker in sight past the duel radius at 0.77, Naga Siren last seen 4 s ago at 0.09
	-- (Shallow Grave on her at t=1761, then a TP out).
	local spot, now = at(5000, -500), 1768
	local es = { name = "npc_dota_hero_earthshaker", alive = true, visible = true, loc = at(5900, -500), ago = 0 }
	es.track = { at = now - 0.2, hp = 0.77, loc = at(5900, -500) }
	local naga = { name = "npc_dota_hero_naga_siren", alive = true, visible = false, loc = at(4400, -300), ago = 4 }
	naga.track = { at = now - 4.3, hp = 0.09, loc = at(4400, -300) }
	local dazzle = { name = "npc_dota_hero_dazzle", alive = true, visible = true, loc = spot, ago = 0 }
	-- Her own sample (0.09, from her last sighting): dropped as low, Earthshaker weighs 0.77.
	local out = R.Count(spot, now, { dazzle, es, naga }, { npc_dota_hero_dazzle = true })
	T.eq(out.total, 1, "Earthshaker only")
	T.eq(out.dropped, "naga_siren:low")
	T.near(out.weight, 0.77, 1e-6)
	T.eq(out.hps, "earthshaker:0.77")
	-- A lastseen hero over the drop line weighs its HP.
	naga.track.hp = 0.45
	out = R.Count(spot, now, { dazzle, es, naga }, { npc_dota_hero_dazzle = true })
	T.eq(out.total, 2, "two heads")
	T.near(out.weight, 1.22, 1e-6, "0.77 + 0.45")
	T.eq(out.hps, "earthshaker:0.77,naga_siren:0.45")
	-- A sample from an older sighting (the Leaving gate; what the log showed at t=1768: counted, not dropped): the
	-- whole hero.
	naga.track = { at = now - 7, hp = 0.09, loc = at(4400, -300) }
	T.eq(select(2, R.HpWeight(now, naga, "lastseen")), false, "not read")
	T.eq((R.HpWeight(now, naga, "lastseen")), 1, "an unread hero counts full")
	out = R.Count(spot, now, { dazzle, es, naga }, { npc_dota_hero_dazzle = true })
	T.near(out.weight, 1.77, 1e-6, "0.77 + 1")
	T.eq(out.hps, "earthshaker:0.77,naga_siren:1?")
	naga.track.at = now - 4.3
	-- A cast or the pit does not read the sample.
	T.eq((R.HpWeight(now, naga, "cast-vis")), 1, "cast: whole")
	T.eq((R.HpWeight(now, naga, "pit")), 1, "pit: whole")
	T.eq((R.HpWeight(now, { name = "x", ago = 0 }, "seen")), 1, "no sample: whole")
	-- The count with no sample at all: weight = heads, "1?" per hero.
	local out2 =
		R.Count(spot, now, { { name = "npc_dota_hero_axe", alive = true, visible = true, loc = spot, ago = 0 } })
	T.eq(out2.weight, 1)
	T.eq(out2.hps, "axe:1?")
	T.eq(R.Count(spot, now, {}).weight, 0, "none: 0")
	T.eq(R.Count(spot, now, {}).hps, "-")
end)

T.test("fog fight: whole heroes from a weight sum", function()
	local R = rules()
	T.eq(R.Heads(nil), 0)
	T.eq(R.Heads(0), 0)
	T.eq(R.Heads(0.3), 0, "a hero at 30%: under the 0.4 line")
	T.eq(R.Heads(0.4), 1, "0.4: a hero")
	T.eq(R.Heads(0.86), 1, "Earthshaker 0.77 + Naga 0.09")
	T.eq(R.Heads(1), 1, "whole numbers stay")
	T.eq(R.Heads(1.39), 1)
	T.eq(R.Heads(1.4), 2)
	T.eq(R.Heads(2), 2)
	T.eq(R.Heads(3), 3)
end)

T.test("fog fight: the sample of a hero with an illusion beside it (live game bebd18b t=1754)", function()
	local R = rules()
	T.eq(R.PickTrack({}, at(0, 0)), nil, "none")
	local cands = { { hp = 0.47, loc = at(900, 0) }, { hp = 0.28, loc = at(100, 0) } }
	T.eq(R.PickTrack(cands, at(0, 0)), 2, "the unit at the last-seen spot")
	T.eq(R.PickTrack(cands, nil), 1, "no last-seen spot: the one with more HP")
	-- The API side: Naga at 0.28 and a Mirror Image at 0.47 the illusion checks miss, sampled after her.
	package.loaded[GetScriptDirectory() .. "/lib/systems/fog_fight"] = nil
	local F = require(GetScriptDirectory() .. "/lib/systems/fog_fight")
	local enemyTeam = GetOpposingTeam()
	local real = T.stub.teams[enemyTeam][1]
	real._hp = real._maxHp * 0.28
	local image = T.stub.newUnit({
		name = real._name,
		team = real._team,
		pid = real._pid,
		level = real._level,
		maxHp = real._maxHp,
		hp = real._maxHp * 0.47,
		loc = real._loc + Vector(800, 0, 0),
	})
	T.stub.teams[enemyTeam][#T.stub.teams[enemyTeam] + 1] = image
	F.Sample(200)
	T.near(F.track[real._name].hp, 0.28, 1e-6, "the real hero's HP, not the image's")
	-- 0.3 s after she left sight (a TP out), only the image is in view: no sample, the last one stays hers.
	real.CanBeSeen = function()
		return false
	end
	_G.GetHeroLastSeenInfo = function(pid)
		local unit = nil
		for _, u in ipairs(T.stub.teams[enemyTeam]) do
			if u._pid == pid and unit == nil then
				unit = u
			end
		end
		local ago = unit == real and 0.3 or 0
		return { { location = unit ~= nil and unit._loc or Vector(0, 0, 0), time_since_seen = ago } }
	end
	F.Sample(200.5)
	T.eq(F.track[real._name].at, 200, "the image is not sampled as her")
	T.near(F.track[real._name].hp, 0.28, 1e-6, "still her own HP")
	T.ok(
		string.find(T.read("bots/lib/systems/fog_fight.lua"), "track-pick hero=%s why=%s units=%d", 1, true) ~= nil,
		"logged"
	)
end)

T.test("fog fight: the hard retreat's others by HP (live game bebd18b t=1768)", function()
	local R = rules()
	local from, now = at(5094, -512), 1768
	local dazzle = { name = "npc_dota_hero_dazzle", alive = true, visible = true, loc = at(5300, -500), ago = 0 }
	local es = { name = "npc_dota_hero_earthshaker", alive = true, visible = true, loc = at(5700, -400), ago = 0 }
	es.track = { at = now - 0.3, hp = 0.77, loc = es.loc }
	local naga = { name = "npc_dota_hero_naga_siren", alive = true, visible = false, loc = at(4400, -300), ago = 4 }
	naga.track = { at = now - 4.2, hp = 0.09, loc = naga.loc }
	local far = { name = "npc_dota_hero_wisp", alive = true, visible = false, loc = at(9000, 0), ago = 1 }
	local old = { name = "npc_dota_hero_magnataur", alive = true, visible = false, loc = from, ago = 6 }
	local dead = { name = "npc_dota_hero_axe", alive = false, visible = false, loc = from, ago = 1 }
	local enemies = { dazzle, es, naga, far, old, dead }
	local weight, n, hps = R.OthersWeight(now, enemies, from, 2000, 5.0, { npc_dota_hero_dazzle = true })
	T.eq(n, 2, "Earthshaker and Naga: the target, a far one, an old sighting and a dead one are not")
	T.near(weight, 0.86, 1e-6)
	T.eq(hps, "earthshaker:0.77,naga_siren:0.09")
	naga.track = nil
	T.near((R.OthersWeight(now, enemies, from, 2000, 5.0, { npc_dota_hero_dazzle = true })), 1.77, 1e-6, "unread: 1")
	T.eq((R.OthersWeight(now, enemies, nil, 2000, 5.0)), 0, "no spot")
end)

T.test("fog fight: a lone unit in sight counts through the last sighting's lag (#330 item 113, game 276)", function()
	local R = rules()
	local lag, bound, far = R.SAMPLE_SEEN_SECONDS + 0.2, R.VISIBLE_SECONDS, R.SAMPLE_LAG_DIST
	local function check(what, wantSeen, wantReason, ...)
		local seen, reason = R.SampleSeen(...)
		T.eq(seen, wantSeen, what .. " (seen)")
		T.eq(reason, wantReason, what .. " (reason)")
	end
	check("no last sighting: as before", true, "no-read", nil, 1, nil, nil)
	check("fresh: any unit count", true, "fresh", 0.05, 3, nil, nil)
	check("the fresh bound is in", true, "fresh", R.SAMPLE_SEEN_SECONDS, 1, true, nil)
	-- Game 276: techies, wisp, magnataur, undying, necrolyte and sniper read ago=0.1-0.4 on one visible unit.
	check("a lone visible unit near the last-seen spot", true, "lag", lag, 1, false, 120)
	check("both bounds are in", true, "lag", bound, 1, false, far)
	check("two units: the 0.1 s image guard stays", false, "images", lag, 2, false, 120)
	-- Game 276: Weaver in Shukuchi, Invoker in Ghost Walk (ago=38.0), listed and seen while invisible.
	check("an invisible hero stays unseen", false, "invisible", lag, 1, true, 50)
	check("no invisible read: the 0.1 s bound", false, "no-invis-read", lag, 1, nil, 50)
	check("past VISIBLE_SECONDS", false, "old", bound + 0.1, 1, false, 50)
	check("necrolyte ago=22.6: no bound covers it", false, "old", 22.6, 1, false, 50)
	check("an image away from her last spot", false, "far", lag, 1, false, far + 1)
	check("no last-seen spot: not through the lag", false, "far", lag, 1, false, nil)

	-- The API side: one enemy hero in sight, its last sighting 0.3 s old.
	package.loaded[GetScriptDirectory() .. "/lib/systems/fog_fight"] = nil
	local F = require(GetScriptDirectory() .. "/lib/systems/fog_fight")
	local enemyTeam = GetOpposingTeam()
	local hero = T.stub.teams[enemyTeam][1]
	local name = hero._name
	local ago, spotShift = 0.3, Vector(100, 0, 0)
	local savedLastSeen = _G.GetHeroLastSeenInfo
	_G.GetHeroLastSeenInfo = function(pid)
		for _, u in ipairs(T.stub.teams[enemyTeam]) do
			if u._pid == pid then
				return {
					{
						location = u._loc + (u == hero and spotShift or Vector(0, 0, 0)),
						time_since_seen = u == hero and ago or 0,
					},
				}
			end
		end
		return {}
	end
	F.Sample(300)
	T.ok(F.track[name] ~= nil and F.track[name].at == 300, "sampled through the lag")
	hero.IsInvisible = function()
		return true
	end
	F.Sample(300.5)
	T.eq(F.track[name].at, 300, "invisible: no sample")
	hero.IsInvisible = function()
		return false
	end
	hero.HasModifier = function(_, modifier)
		return modifier == "modifier_weaver_shukuchi"
	end
	F.Sample(301)
	T.eq(F.track[name].at, 300, "an invisibility modifier: no sample")
	hero.HasModifier = function()
		return false
	end
	hero.IsInvisible = function()
		error("not a teammate")
	end
	F.Sample(301.5)
	T.eq(F.track[name].at, 300, "no invisible read: the 0.1 s bound")
	hero.IsInvisible = nil
	ago = 0.6
	F.Sample(302)
	T.eq(F.track[name].at, 300, "past VISIBLE_SECONDS: no sample")
	ago, spotShift = 0.3, Vector(far + 100, 0, 0)
	F.Sample(302.5)
	T.eq(F.track[name].at, 300, "far from the last-seen spot: no sample")
	spotShift = Vector(100, 0, 0)
	F.Sample(303)
	T.eq(F.track[name].at, 303, "back near: sampled")
	hero.HasModifier = nil
	_G.GetHeroLastSeenInfo = savedLastSeen
	local src = T.read("bots/lib/systems/fog_fight.lua")
	T.ok(string.find(src, "ago=%s reason=%s invis=%s", 1, true) ~= nil, "the reason and the invisible read are logged")
end)

T.test("fog fight: the invisible read names what read it (#330 item 113, games 279-283)", function()
	rules()
	package.loaded[GetScriptDirectory() .. "/lib/systems/fog_fight"] = nil
	local F = require(GetScriptDirectory() .. "/lib/systems/fog_fight")
	local function unit(invisible, modifiers)
		return {
			IsInvisible = function()
				if invisible == "error" then
					error("not a teammate")
				end
				return invisible
			end,
			HasModifier = function(_, name)
				return modifiers[name] == true
			end,
		}
	end
	local Fu = {
		IsUnitWillGoInvisible = function(u)
			return u:HasModifier("modifier_item_glimmer_cape") or u:HasModifier("modifier_item_glimmer_cape_fade")
		end,
	}
	local function check(what, u, wantInvisible, wantBy)
		local invisible, by = F.InvisibleRead(u, Fu)
		T.eq(invisible, wantInvisible, what .. " (invisible)")
		T.eq(by, wantBy, what .. " (by)")
	end
	check("no unit", nil, nil, "-")
	check("the API says so", unit(true, {}), true, "api")
	check("nothing reads", unit(false, {}), false, "-")
	check("no API read, no modifier", unit("error", {}), nil, "-")
	check("Ghost Walk", unit(false, { modifier_invoker_ghost_walk_self = true }), true, "invoker_ghost_walk_self")
	-- The active buff is named before the held item's bare name.
	check(
		"Glimmer Cape cast",
		unit(false, { modifier_item_glimmer_cape_fade = true, modifier_item_glimmer_cape = true }),
		true,
		"item_glimmer_cape_fade"
	)
	check("the bare item name alone", unit("error", { modifier_item_glimmer_cape = true }), true, "item_glimmer_cape")
	-- Every name of the reveal code's list is one INVIS_BY can name.
	local named = {}
	for _, name in ipairs(F.INVIS_BY) do
		named[name] = true
	end
	local src = T.read("bots/lib/general_utils/hero_state.lua")
	local body = string.match(src, "function Fu%.IsUnitWillGoInvisible%(unit%)(.-)\n\tend\n")
	T.ok(body ~= nil, "the reveal code's list is found")
	for name in string.gmatch(body or "", '"(modifier_[%w_]+)"') do
		T.ok(named[name] == true, name .. " is in FogFight.INVIS_BY")
	end
	T.ok(
		string.find(T.read("bots/lib/systems/fog_fight.lua"), "invis=%s invisBy=%s", 1, true) ~= nil,
		"invisBy= is logged"
	)
end)
