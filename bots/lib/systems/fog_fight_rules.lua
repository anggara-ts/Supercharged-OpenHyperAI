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
-- A recent cast whose spot reads nil (or 0,0: a no-target spell) and whose caster position is unknown cannot be
-- placed: it does not count (unplaced=N). Each hero counts once, with the first source that fits, in the order above.
-- The radii and times are choices, not game data.
local FogFightRules = {}

FogFightRules.VISIBLE_SECONDS = 0.5 -- time_since_seen up to this: in sight (the duel's lane-missing read uses 0.5 too)
FogFightRules.SEEN_RADIUS = 1500
FogFightRules.LASTSEEN_RADIUS = 1500
FogFightRules.LASTSEEN_SECONDS = 8
FogFightRules.CAST_RADIUS = 1200
FogFightRules.CAST_SECONDS = 5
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

-- The source that counts one enemy toward `spot` (nil: it does not count), and whether a recent cast of it could not
-- be placed. e: { name, alive, visible, loc (last seen spot), ago (seconds since seen), cast = { at, loc, locVisible,
-- casterPos } (its last cast while out of sight, nil when none) }. pits: the pits to read (default both);
-- roshan: { at, pit, byEnemy } the last Roshan kill (nil when none).
function FogFightRules.Source(spot, now, e, pits, roshan)
	if not e.alive then
		return nil, false
	end
	if e.visible then
		if e.loc ~= nil and Dist(e.loc, spot) <= FogFightRules.SEEN_RADIUS then
			return "seen", false
		end
		return nil, false
	end
	if
		e.loc ~= nil
		and e.ago ~= nil
		and e.ago <= FogFightRules.LASTSEEN_SECONDS
		and Dist(e.loc, spot) <= FogFightRules.LASTSEEN_RADIUS
	then
		return "lastseen", false
	end
	local unplaced = false
	local cast = e.cast
	if cast ~= nil and cast.at ~= nil and now - cast.at <= FogFightRules.CAST_SECONDS then
		local place, visible = nil, false
		if FogFightRules.Placed(cast.loc) then
			place, visible = cast.loc, cast.locVisible == true
		elseif FogFightRules.Placed(cast.casterPos) then
			place = cast.casterPos
		end
		if place == nil then
			unplaced = true
		elseif Dist(place, spot) <= FogFightRules.CAST_RADIUS then
			return visible and "cast-vis" or "cast-fog", false
		end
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
		return "pit", false
	end
	if e.loc ~= nil and e.ago ~= nil and e.ago <= FogFightRules.PIT_SECONDS then
		for _, pit in ipairs(pits or FogFightRules.PITS) do
			if Dist(spot, pit) <= FogFightRules.PIT_RADIUS and Dist(e.loc, pit) <= FogFightRules.PIT_GATHER_RADIUS then
				return "pit", false
			end
		end
	end
	return nil, unplaced
end

-- Counts the enemies near `spot`. enemies: a list of records as FogFightRules.Source takes; exclude: a set of hero
-- names already counted by the caller (the duel's target); pits, roshan: as Source. Returns { seen, unseen, total, unplaced, src, heroes }:
-- seen / unseen the counts by source kind, src the distinct sources joined with "+" ("-" when none), heroes
-- "name:source,..." ("-" when none).
function FogFightRules.Count(spot, now, enemies, exclude, pits, roshan)
	local out = { seen = 0, unseen = 0, total = 0, unplaced = 0, src = "-", heroes = "-" }
	if spot == nil then
		return out
	end
	local sources, heroes, used = {}, {}, {}
	for _, e in ipairs(enemies or {}) do
		if e ~= nil and not (exclude ~= nil and e.name ~= nil and exclude[e.name]) then
			local source, unplaced = FogFightRules.Source(spot, now, e, pits, roshan)
			if source == "seen" then
				out.seen = out.seen + 1
			elseif source ~= nil then
				out.unseen = out.unseen + 1
			elseif unplaced then
				out.unplaced = out.unplaced + 1
			end
			if source ~= nil then
				if not used[source] then
					used[source] = true
					sources[#sources + 1] = source
				end
				heroes[#heroes + 1] = (string.gsub(tostring(e.name), "npc_dota_hero_", "")) .. ":" .. source
			end
		end
	end
	out.total = out.seen + out.unseen
	if #sources > 0 then
		out.src = table.concat(sources, "+")
		out.heroes = table.concat(heroes, ",")
	end
	return out
end

return FogFightRules
