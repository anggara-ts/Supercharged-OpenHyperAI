-- Enemy heroes the team knows are near a fight spot but cannot see in its hero list (#330, #325; games 213 and 215).
--
-- Game 213 t=1723-1741: Riki, Sniper and Warlock pushed Radiant's bottom T3. Their 1-v-1 read (duel_rules.lua) counts
-- one visible enemy hero near the bot: Sniper t=1733 `duel-team-stay target=bloodseeker toDie=4.7 allies=3` while all
-- five Radiant heroes were alive and four were in sight two seconds later; Riki went 0.69 -> 0.16 HP in a second and
-- all three died by t=1741. Game 215 t=4582-4658: Dire walked by the Roshan pit while Radiant's five were there;
-- Pudge `duel-take why=team-wins` 2 against 5 and Riki `duel-team-stay`, both died.
--
-- Rule (maintainer, 2026-12-20: "bots don't need to use fair rule, they are already in disadvantage because of engine
-- limitation"): an enemy hero counts toward the fight near `spot` when it is alive and not in the duel's own list and
--   seen      it is in sight now, within SEEN_RADIUS of the spot (outside the bot's duel radius, so not in its list)
--   lastseen  it is out of sight, last seen (GetHeroLastSeenInfo) within LASTSEEN_RADIUS of the spot in the last
--             LASTSEEN_SECONDS
--   cast-vis  out of sight, and a cast of it (the cast callback) landed in our vision within CAST_RADIUS of the spot in
--             the last CAST_SECONDS
--   cast-fog  the same with the cast's spot (or the caster's position, when its handle read one) out of our vision:
--             the callback reports casts in the fog too (docs/BOT_API_RUNTIME.md), and the decision above lets the
--             bots use it
--   pit       out of sight, the spot within PIT_RADIUS of Roshan's pit (the one in use now, FogFightRules.CurrentPit),
--             and either last seen within PIT_GATHER_RADIUS of it in the last PIT_SECONDS, or Roshan was killed there
--             by the enemy in the last PIT_SECONDS (roshan.byEnemy: none of our heroes near the pit when the kill was
--             read) and the hero was not seen elsewhere in the last LASTSEEN_SECONDS
-- A cast's spot places its caster only when the spell's cast range is short (game 216 t=1701: Zeus' Nimbus, cast
-- range 0 = anywhere on the map, landed 468 from Bloodseeker's fight and counted Zeus there, unseen for 13.7 s; the
-- duel left Sniper at 0.32 HP). The spot counts when the spell is not in GLOBAL_SPELLS and its cast range (read with
-- the cast) is a number in (0, CAST_PLACE_RANGE]. A range of 0 (global), a longer range or an unknown one does not
-- place the caster by the spot; its position (casterPos, when the handle read one) still does.
-- A recent cast that is not placed does not count: far=N when its spot was disqualified by the range, unplaced=N when
-- there was no spot at all (nil or 0,0: a no-target spell) and no caster position.
-- Some long-range or global spells bring their caster into the fight all the same (maintainer, live game 216: "haunt
-- and assassinate still threatening though"). REACH_SPELLS are kept apart from the other casts (e.reach: a later cast
-- does not replace them) and are read whether the caster is in sight or not, after seen and lastseen:
--   cast-haunt   Spectre's Haunt: an illusion on every one of our heroes, and Reality teleports her to any of them,
--                so she counts toward every spot for HAUNT_SECONDS after the cast
--   cast-reach   Sniper's Assassinate: its spot (the target's position, game 216 [SHy-FOGCAST] nearOurs=0) within
--                CAST_RADIUS in the last CAST_SECONDS; he is within its range and his shot does the damage from there
--   cast-arrive  Nature's Prophet's Teleportation, Io's Relocate: the spot is where they arrive, within CAST_RADIUS in
--                the last ARRIVE_SECONDS
-- A lastseen hero that was leaving does not count (game 216 t=1361: Primal Beast left Pudge at 0.12 HP on
-- templar_assassin:lastseen,sniper:lastseen though both had just left that fight themselves at 0.40 and 0.23 HP;
-- t=1168 the same with Puck): its last sample in sight (e.track, FogFight's samples of the enemy heroes in sight) read
--   low    HP under LASTSEEN_LOW_HP
--   away   its distance from our hero (from, else the spot) grew by AWAY_MIN or more between its last two samples
--          (the target may flee with it, so the spot is not the reference)
-- Skipped, not counted at its HP (HpWeight below): the duel reads whole heroes from the weight, and a hero that
-- fled at low HP does not come back inside the leave's hold. It still counts by a later cast (cast-reach / cast-vis /
-- cast-fog: Sniper's Assassinate from the fog), not by the pit. A record with no sample (or a sample from an older
-- sighting, TRACK_MATCH_SECONDS) counts as before. dropped= on the duel lines names them.
-- A no-target cast (behaviour with no point and no unit target, FogFightRules.NoTarget) gives no spot (game 216: 3 of
-- 459 no-target item casts carried a stale one, t=2746 Puck's Power Treads at a watcher Techies lit at t=8).
-- Each hero counts once, with the first source that fits, in the order above. The radii and times are choices, not
-- game data, unless a comment names the source.
-- Each counted hero also has a weight, its HP share (#330, maintainer 2026-12-27: "1 vs 3 low HP enemies should be
-- triple kill. should we not check by head count but also average/total health?"; FogFightRules.HpWeight): a seen or
-- lastseen hero weighs its last sample's HP share when that sample is from its last sighting (the Leaving gate), any
-- other source or a hero with no such sample weighs 1 (a whole hero: unknown HP counts full). Count sums them
-- (out.weight) and DuelRules.Verdict reads whole heroes from that sum (FogFightRules.Heads). Live game bebd18b t=1768:
-- Terrorblade left Dazzle (45%, toKill 2.1 against toDie 15.4) on earthshaker:seen (0.77) and naga_siren:lastseen
-- (under 0.3, Shallow Grave on her at t=1761) as two whole heroes.
local FogFightRules = {}

FogFightRules.VISIBLE_SECONDS = 0.5 -- time_since_seen up to this: in sight (the duel's lane-missing read uses 0.5 too)
FogFightRules.SEEN_RADIUS = 1500
FogFightRules.LASTSEEN_RADIUS = 1500
FogFightRules.LASTSEEN_SECONDS = 8
FogFightRules.CAST_RADIUS = 1200
FogFightRules.CAST_SECONDS = 5
-- A cast spot places its caster up to this cast range: normal spells plus a cast-range bonus the caster may carry
-- (a choice, not game data).
FogFightRules.CAST_PLACE_RANGE = 1600
-- Spells whose spot never places the caster, whatever the range reads: the read goes through global_overrides.lua's
-- GetCastRange, which adds the cast-range items of our own bot (GetBot()), so a range-0 spell can read as a small
-- positive number. Valve datafeed (herodata, 2026-12-20) cast range: 0 for zuus_cloud, zuus_thundergods_wrath (hero
-- 22), invoker_sun_strike (74), ancient_apparition_ice_blast (68), silencer_global_silence (75),
-- furion_wrath_of_nature (53). These land anywhere while the caster stays away.
FogFightRules.GLOBAL_SPELLS = {
	zuus_cloud = true,
	zuus_thundergods_wrath = true,
	invoker_sun_strike = true,
	ancient_apparition_ice_blast = true,
	silencer_global_silence = true,
	furion_wrath_of_nature = true,
}
-- Long-range or global spells that bring their caster into the fight (see the header), spell -> kind. Valve datafeed
-- (herodata, 2026-12-20): spectre_haunt (hero 67) cast range 0, "haunt all enemy Heroes ... The Reality sub-ability
-- may be used to teleport to the illusion"; sniper_assassinate (35) cast range 3000; furion_teleportation (53) cast
-- range 0, "Teleports to any point on the map"; wisp_relocate (91) cast range 0, "Teleports Io and a tethered ally to
-- any location". What the cast callback's location holds for Haunt and Teleportation is unverified (no such cast in
-- game 216); Assassinate's is the target's position and Relocate's a real spot (game 216 [SHy-FOGCAST]).
FogFightRules.REACH_SPELLS = {
	spectre_haunt = "haunt",
	sniper_assassinate = "reach",
	furion_teleportation = "arrive",
	wisp_relocate = "arrive",
}
-- Haunt's duration: 6 s (datafeed, hero 67, special value duration).
FogFightRules.HAUNT_SECONDS = 6
-- An arrival counts this long after the cast: the longest delay before it (Relocate's cast_delay 3.5 s at level 1,
-- Teleportation's cast point 3 s; datafeed heroes 91 and 53) plus CAST_SECONDS. Whether the callback fires at the
-- start of that delay or at the arrival is unverified.
FogFightRules.ARRIVE_SECONDS = 8.5
-- A lastseen hero leaving (see the header): its last sample under this HP, or AWAY_MIN farther from our hero than the
-- sample before (two samples at most TRACK_GAP_MAX apart; a hero runs 150 in about half a second). The sample must be
-- from the last sighting: its age within TRACK_MATCH_SECONDS of time_since_seen. Choices, not game data.
FogFightRules.LASTSEEN_LOW_HP = 0.4
FogFightRules.AWAY_MIN = 150
FogFightRules.TRACK_GAP_MAX = 1.6
FogFightRules.TRACK_MATCH_SECONDS = 1.5
-- A unit in sight is sampled as its hero while the hero's own last sighting (GetHeroLastSeenInfo) is this fresh
-- (FogFight.Sample, FogFightRules.SampleSeen): a looser bound for every unit (VISIBLE_SECONDS, the sample step) let one
-- sample land on an image in the half second after the hero left sight, and that sample matches its last sighting.
FogFightRules.SAMPLE_SEEN_SECONDS = 0.1
-- The last sighting lags a hero in sight (#330 item 113): games 272 and 276 printed track-pick why=unseen on a lone,
-- visible unit at ago=0.1-0.4 (game 276: 13 lines on techies, wisp, magnataur, undying, necrolyte, sniper). And an
-- invisible enemy (Shukuchi, Ghost Walk) is still listed with CanBeSeen() true and its HP read while its last
-- sighting stops (game 276: invoker ago=38.0 inside his Ghost Walk; 22 of the 49 Weaver lines within 2 s of a
-- sentry or dust line on him). So a lone unit (no second unit with its name) whose invisible read is false counts as
-- the hero up to VISIBLE_SECONDS, when it stands within SAMPLE_LAG_DIST of the last-seen spot: an image left behind
-- by a hero that went out of sight stands where the image is, not where she was. 300: the 550 move speed cap for
-- 0.5 s plus a little (unverified against game data). Choices, not game data. Longer ages on heroes with no
-- invisibility (necrolyte ago=22.6 at t=1305 while targeted at t=1307) stay unseen: no bound the logs support
-- covers them.
FogFightRules.SAMPLE_LAG_DIST = 300

-- Whether a unit in sight with a hero's name is sampled as that hero (FogFight.Sample). ago: the hero's own last
-- sighting (nil when unread); units: how many units in sight carry its name; invisible: the unit's invisible read
-- (true, false, or nil when it did not read); dist: from the unit (the one PickTrack picks) to the last-seen spot (nil
-- when unread). Returns seen, reason: "no-read" | "fresh" | "lag" (seen), "images" | "invisible" | "no-invis-read" |
-- "old" | "far" (not seen).
function FogFightRules.SampleSeen(ago, units, invisible, dist)
	if ago == nil then
		return true, "no-read"
	end
	if ago <= FogFightRules.SAMPLE_SEEN_SECONDS then
		return true, "fresh"
	end
	if (units or 0) ~= 1 then
		return false, "images"
	end
	if invisible == true then
		return false, "invisible"
	end
	if invisible == nil then
		return false, "no-invis-read"
	end
	if ago > FogFightRules.VISIBLE_SECONDS then
		return false, "old"
	end
	if dist == nil or dist > FogFightRules.SAMPLE_LAG_DIST then
		return false, "far"
	end
	return true, "lag"
end
-- Ability behaviour bits: a spell with any of them targets a unit or a point. The values of the engine's
-- ABILITY_BEHAVIOR_UNIT_TARGET, _POINT, _OPTIONAL_UNIT_TARGET and _OPTIONAL_POINT (docs/BOT_API_RUNTIME.md enum dump),
-- written out: the tests' stub gives unknown constants made-up values.
FogFightRules.TARGET_BITS = { 8, 16, 8192, 16384 }
FogFightRules.PIT_RADIUS = 2500
FogFightRules.PIT_GATHER_RADIUS = 1200
FogFightRules.PIT_SECONDS = 30
-- Roshan's pits: Utils.RadiantRoshanLoc / Utils.DireRoshanLoc (bots/lib/systems/utils.lua).
FogFightRules.PITS = { { x = -2984, y = 2349 }, { x = 2980, y = -2816 } }

-- The pit Roshan is in at DotaTime() `now`: Fu.GetCurrentRoshanLocation's rule (map_info.lua): the Radiant-side pit
-- before 15:00 and by day (the first 300 s of each 600 s cycle, Fu.CheckTimeOfDay), else the Dire-side pit.
function FogFightRules.CurrentPit(now)
	if now < 15 * 60 or now % 600 < 300 then
		return FogFightRules.PITS[1]
	end
	return FogFightRules.PITS[2]
end

local function Dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

-- A spot that can be placed: x and y numbers, not 0,0 (what a no-target cast may report).
function FogFightRules.Placed(loc)
	if loc == nil or type(loc.x) ~= "number" or type(loc.y) ~= "number" then
		return false
	end
	return math.abs(loc.x) >= 1 or math.abs(loc.y) >= 1
end

-- Whether a behaviour (GetBehavior()) has no unit and no point target: true / false, nil when it is not a number. The
-- flags are low bits, so bit.band on the low 32 bits reads them.
function FogFightRules.NoTarget(behavior)
	if type(behavior) ~= "number" then
		return nil
	end
	for _, flag in ipairs(FogFightRules.TARGET_BITS) do
		if bit.band(behavior, flag) ~= 0 then
			return false
		end
	end
	return true
end

-- Why a lastseen enemy is not counted ("low" | "away"), nil when it counts (see the header). e.track: { at (DotaTime of
-- the sample), hp, loc, prevLoc (the sample before, nil when none within TRACK_GAP_MAX) }; from: our hero's spot.
function FogFightRules.Leaving(now, e, spot, from)
	local track = e.track
	if track == nil or track.at == nil or e.ago == nil then
		return nil
	end
	if math.abs((now - track.at) - e.ago) > FogFightRules.TRACK_MATCH_SECONDS then
		return nil
	end
	if type(track.hp) == "number" and track.hp < FogFightRules.LASTSEEN_LOW_HP then
		return "low"
	end
	local ref = from or spot
	if track.loc ~= nil and track.prevLoc ~= nil and ref ~= nil then
		if Dist(track.loc, ref) - Dist(track.prevLoc, ref) >= FogFightRules.AWAY_MIN then
			return "away"
		end
	end
	return nil
end

-- The weight of one counted enemy (see the header): its HP share, 0..1, from e.track when the sample is from its last
-- sighting (TRACK_MATCH_SECONDS, as Leaving), else 1. source: the source it was counted by (FogFightRules.Source);
-- only "seen" and "lastseen" read the sample (a cast or the pit may come long after it). Returns the weight and
-- whether the HP was read (false: the whole hero).
function FogFightRules.HpWeight(now, e, source)
	if source ~= "seen" and source ~= "lastseen" then
		return 1, false
	end
	local track = e ~= nil and e.track or nil
	if track == nil or track.at == nil or type(track.hp) ~= "number" then
		return 1, false
	end
	if math.abs((now - track.at) - (e.ago or 0)) > FogFightRules.TRACK_MATCH_SECONDS then
		return 1, false
	end
	return math.max(0, math.min(1, track.hp)), true
end

-- Whole heroes from a weight sum (Count's out.weight): the part of a hero left over counts as one when it is
-- LASTSEEN_LOW_HP (0.4) or more, the HP under which a lastseen hero is already not counted (Leaving). Whole numbers
-- stay as they are, so a count with no HP read gives the old head count. 0.86 (0.77 + 0.09) -> 1, 0.3 -> 0, 1.4 -> 2.
function FogFightRules.Heads(weight)
	if weight == nil or weight <= 0 then
		return 0
	end
	return math.floor(weight + 1 - FogFightRules.LASTSEEN_LOW_HP + 1e-9)
end

-- The unit to sample when several enemy units in sight share one hero name (Naga Siren's Mirror Image, other
-- illusions the illusion checks miss: live game bebd18b, t=1754 `[SHy-DAZZLE] grave-skip why=illusion on=naga_siren
-- hp=0.47` while Naga herself was at 0.28, and t=1768 she still counted as lastseen, not as low). cands: { loc, hp };
-- lastLoc: the hero's last-seen spot (GetHeroLastSeenInfo, the player's own hero; nil when unread). Returns the index of
-- the candidate nearest lastLoc, or, with no lastLoc, the one with the most HP (an unknown pick counts the hero more,
-- not less). nil for an empty list.
function FogFightRules.PickTrack(cands, lastLoc)
	local best, bestKey = nil, nil
	for i, c in ipairs(cands or {}) do
		local key = nil
		if lastLoc ~= nil and c.loc ~= nil then
			key = Dist(c.loc, lastLoc)
		else
			key = -(c.hp or 0)
		end
		if bestKey == nil or key < bestKey then
			best, bestKey = i, key
		end
	end
	return best
end

-- Whether a cast's spot places its caster: a short cast range (see the header), not a global spell.
function FogFightRules.SpotPlaces(cast)
	if cast == nil or (cast.spell ~= nil and FogFightRules.GLOBAL_SPELLS[cast.spell]) then
		return false
	end
	local range = cast.castRange
	return type(range) == "number" and range > 0 and range <= FogFightRules.CAST_PLACE_RANGE
end

-- The source a reach cast (e.reach, see REACH_SPELLS) gives toward `spot` (nil: none), and whether it had no spot.
-- reach: { at, spell, loc }.
function FogFightRules.ReachSource(spot, now, reach)
	if reach == nil or reach.at == nil then
		return nil, false
	end
	local kind = FogFightRules.REACH_SPELLS[reach.spell]
	if kind == "haunt" then
		if now - reach.at <= FogFightRules.HAUNT_SECONDS then
			return "cast-haunt", false
		end
		return nil, false
	end
	local seconds = kind == "arrive" and FogFightRules.ARRIVE_SECONDS or FogFightRules.CAST_SECONDS
	if kind == nil or now - reach.at > seconds then
		return nil, false
	end
	if not FogFightRules.Placed(reach.loc) then
		return nil, true
	end
	if Dist(reach.loc, spot) <= FogFightRules.CAST_RADIUS then
		return kind == "arrive" and "cast-arrive" or "cast-reach", false
	end
	return nil, false
end

-- The source that counts one enemy toward `spot` (nil: it does not count), whether a recent cast of it could not be
-- placed (no spot, no caster position), whether its spot was not used because of the spell's range (far), and why a
-- lastseen hero was dropped (FogFightRules.Leaving: "low" | "away", nil when not).
-- e: { name, alive, visible, loc (last seen spot), ago (seconds since seen), cast = { at, spell, loc, locVisible,
-- casterPos, castRange } (its last cast while out of sight that is not a reach spell, nil when none), reach = { at,
-- spell, loc } (its last REACH_SPELLS cast, in sight or not, nil when none), track (FogFightRules.Leaving) }. pits: the
-- pits to read (default both); roshan: { at, pit, byEnemy } the last Roshan kill (nil when none); from: our hero's
-- spot (FogFightRules.Leaving; default the spot).
function FogFightRules.Source(spot, now, e, pits, roshan, from)
	if not e.alive then
		return nil, false, false
	end
	local dropped = nil
	if e.visible then
		if e.loc ~= nil and Dist(e.loc, spot) <= FogFightRules.SEEN_RADIUS then
			return "seen", false, false
		end
		-- In sight far away: only a reach cast brings it here.
		return (FogFightRules.ReachSource(spot, now, e.reach)), false, false
	end
	if
		e.loc ~= nil
		and e.ago ~= nil
		and e.ago <= FogFightRules.LASTSEEN_SECONDS
		and Dist(e.loc, spot) <= FogFightRules.LASTSEEN_RADIUS
	then
		dropped = FogFightRules.Leaving(now, e, spot, from)
		if dropped == nil then
			return "lastseen", false, false
		end
	end
	local reachSource, unplaced = FogFightRules.ReachSource(spot, now, e.reach)
	if reachSource ~= nil then
		return reachSource, false, false
	end
	local far = false
	local cast = e.cast
	if
		cast ~= nil
		and cast.at ~= nil
		and now - cast.at <= FogFightRules.CAST_SECONDS
		and not (cast.spell ~= nil and FogFightRules.REACH_SPELLS[cast.spell])
	then
		local place, visible = nil, false
		local spotPlaced = FogFightRules.Placed(cast.loc)
		if spotPlaced and FogFightRules.SpotPlaces(cast) then
			place, visible = cast.loc, cast.locVisible == true
		elseif FogFightRules.Placed(cast.casterPos) then
			place = cast.casterPos
		end
		if place == nil then
			if spotPlaced then
				far = true
			else
				unplaced = true
			end
		elseif Dist(place, spot) <= FogFightRules.CAST_RADIUS then
			return visible and "cast-vis" or "cast-fog", false, false
		end
	end
	-- A hero dropped as leaving does not come back as gathered at the pit.
	if dropped ~= nil then
		return nil, unplaced, far, dropped
	end
	if
		roshan ~= nil
		and roshan.byEnemy
		and roshan.at ~= nil
		and roshan.pit ~= nil
		and now - roshan.at <= FogFightRules.PIT_SECONDS
		and Dist(spot, roshan.pit) <= FogFightRules.PIT_RADIUS
		and (
			e.loc == nil
			or e.ago == nil
			or e.ago > FogFightRules.LASTSEEN_SECONDS
			or Dist(e.loc, roshan.pit) <= FogFightRules.PIT_GATHER_RADIUS
		)
	then
		return "pit", false, false
	end
	if e.loc ~= nil and e.ago ~= nil and e.ago <= FogFightRules.PIT_SECONDS then
		for _, pit in ipairs(pits or FogFightRules.PITS) do
			if Dist(spot, pit) <= FogFightRules.PIT_RADIUS and Dist(e.loc, pit) <= FogFightRules.PIT_GATHER_RADIUS then
				return "pit", false, false
			end
		end
	end
	return nil, unplaced, far
end

-- Counts the enemies near `spot`. enemies: a list of records as FogFightRules.Source takes; exclude: a set of hero
-- names already counted by the caller (the duel's target); pits, roshan, from: as Source. Returns { seen, unseen,
-- total, unplaced, far, src, heroes, dropped }: seen / unseen the counts by source kind, unplaced / far the recent
-- casts not placed (see the header), src the distinct sources joined with "+" ("-" when none), heroes
-- "name:source,..." ("-" when none), dropped the lastseen heroes left out as leaving, "name:low|away,..." ("-" when
-- none). weight: the counted heroes' HpWeight sum (0 when none); hps: "name:0.77,..." per counted hero, "name:1?"
-- when its HP was not read ("-" when none).
function FogFightRules.Count(spot, now, enemies, exclude, pits, roshan, from)
	local out = { seen = 0, unseen = 0, total = 0, unplaced = 0, far = 0, src = "-", heroes = "-", dropped = "-" }
	out.weight, out.hps = 0, "-"
	if spot == nil then
		return out
	end
	local sources, heroes, used, dropped, hps = {}, {}, {}, {}, {}
	for _, e in ipairs(enemies or {}) do
		if e ~= nil and not (exclude ~= nil and e.name ~= nil and exclude[e.name]) then
			local source, unplaced, far, leaving = FogFightRules.Source(spot, now, e, pits, roshan, from)
			if leaving ~= nil then
				dropped[#dropped + 1] = (string.gsub(tostring(e.name), "npc_dota_hero_", "")) .. ":" .. leaving
			end
			if source == "seen" then
				out.seen = out.seen + 1
			elseif source ~= nil then
				out.unseen = out.unseen + 1
			elseif unplaced then
				out.unplaced = out.unplaced + 1
			elseif far then
				out.far = out.far + 1
			end
			if source ~= nil then
				if not used[source] then
					used[source] = true
					sources[#sources + 1] = source
				end
				heroes[#heroes + 1] = (string.gsub(tostring(e.name), "npc_dota_hero_", "")) .. ":" .. source
				local weight, read = FogFightRules.HpWeight(now, e, source)
				out.weight = out.weight + weight
				hps[#hps + 1] = (string.gsub(tostring(e.name), "npc_dota_hero_", ""))
					.. ":"
					.. (read and string.format("%.2f", weight) or "1?")
			end
		end
	end
	out.total = out.seen + out.unseen
	if #sources > 0 then
		out.src = table.concat(sources, "+")
		out.heroes = table.concat(heroes, ",")
		out.hps = table.concat(hps, ",")
	end
	if #dropped > 0 then
		out.dropped = table.concat(dropped, ",")
	end
	return out
end

-- The enemy heroes the hard retreat counts as pressure (mode_retreat_generic.lua: last seen within `radius` of `from`
-- in the last `maxAgo` seconds, in sight or not; Fu.GetLastSeenEnemiesNearLoc's read), other than `exclude` (a set of
-- hero names: the bot's target), each by its HpWeight (in sight: "seen", else "lastseen"). enemies: records as Count
-- takes. Returns the weight sum, the heroes counted and "name:0.77,..." ("name:1?" unread, "-" when none).
function FogFightRules.OthersWeight(now, enemies, from, radius, maxAgo, exclude)
	local weight, n, hps = 0, 0, {}
	if from == nil then
		return weight, n, "-"
	end
	for _, e in ipairs(enemies or {}) do
		if
			e ~= nil
			and e.alive
			and not (exclude ~= nil and e.name ~= nil and exclude[e.name])
			and e.loc ~= nil
			and e.ago ~= nil
			and e.ago < maxAgo
			and Dist(e.loc, from) <= radius
		then
			local w, read = FogFightRules.HpWeight(now, e, e.visible and "seen" or "lastseen")
			weight, n = weight + w, n + 1
			hps[#hps + 1] = (string.gsub(tostring(e.name), "npc_dota_hero_", ""))
				.. ":"
				.. (read and string.format("%.2f", w) or "1?")
		end
	end
	return weight, n, #hps > 0 and table.concat(hps, ",") or "-"
end

return FogFightRules
