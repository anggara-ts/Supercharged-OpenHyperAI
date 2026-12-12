-- Pure rules for Bex & Bogg (#406, new in client 7029, 2026-12-11): plain numbers in, so tests/test_bex.lua can check
-- them without the bot API. bots/heroes/hero_bex.lua and Rubick's bots/lib/hero/rubick_hero/bex.lua read the handles
-- and pass plain values in.
--
-- Game data: client 7029 scripts/npc/heroes/npc_dota_hero_bex.txt (local/game-data/2026-12-11) and the Valve datafeed
-- (https://www.dota2.com/datafeed/herodata?language=english&hero_id=150, read 2026-12-12; the cooldowns, mana costs,
-- cast ranges and target teams agree with the file). Tooltips: abilities_english.txt of the same client.
local BexRules = {}

-- bex_shriek: AbilityCastRange 1100, projectile_width_start 80, projectile_width_end 300, AbilityChannelTime 4.0. How
-- far a projectile flies is not in the file: the cast range is used as the cone's length (unverified).
BexRules.SHRIEK_LENGTH = 1100
BexRules.SHRIEK_WIDTH_START = 80
BexRules.SHRIEK_WIDTH_END = 300
-- Stop the channel (bex_shriek_stop) after this long with no enemy hero in the cone, so Bex is not disarmed for
-- nothing. A short grace: the cone turns slowly ("can turn slowly", tooltip) and a hero may step back in.
BexRules.SHRIEK_EMPTY_STOP = 0.6
-- Stop the channel when Bex is under this HP and a hero damaged her in the last second: she is disarmed and stands
-- still while channelling.
BexRules.SHRIEK_STOP_HP = 0.3

-- Is the point (px, py) in the Shriek cone from (ox, oy) aimed at (ax, ay)? The cone is a trapezoid: width wStart at
-- Bex, growing linearly to wEnd at `length`. A point counts with `margin` (a hero's hull) added to the half-width.
function BexRules.InCone(ox, oy, ax, ay, px, py, length, wStart, wEnd, margin)
	length = length or BexRules.SHRIEK_LENGTH
	wStart = wStart or BexRules.SHRIEK_WIDTH_START
	wEnd = wEnd or BexRules.SHRIEK_WIDTH_END
	margin = margin or 0
	local dx, dy = ax - ox, ay - oy
	local aimLength = math.sqrt(dx * dx + dy * dy)
	if aimLength < 1 then
		return false
	end
	local ux, uy = dx / aimLength, dy / aimLength
	local rx, ry = px - ox, py - oy
	local along = rx * ux + ry * uy
	if along < 0 or along > length + margin then
		return false
	end
	local side = math.abs(rx * uy - ry * ux)
	local halfWidth = (wStart + (wEnd - wStart) * math.min(along, length) / length) / 2
	return side <= halfWidth + margin
end

-- One think while Bex channels Shriek. o: emptyFor (seconds with no enemy hero in the cone), hp (0..1),
-- hurtByHero (a hero damaged her in the last second), inMass (The Howling Mass is up: the shriek is radial then, and
-- the cone check is not used). Returns stop (bool), why ("empty" / "low-hp").
function BexRules.ShriekStop(o)
	if o.hp < BexRules.SHRIEK_STOP_HP and o.hurtByHero then
		return true, "low-hp"
	end
	if not o.inMass and (o.emptyFor or 0) >= BexRules.SHRIEK_EMPTY_STOP then
		return true, "empty"
	end
	return false, nil
end

-- Eldritch Grasp (bex_eldritch_grasp): cast on an allied unit or building ("AbilityUnitTargetTeam"
-- DOTA_UNIT_TARGET_TEAM_FRIENDLY; types hero, basic, building, other); tentacles grab every enemy within tentacle_range
-- (425 / 475 / 525 / 575) of it, slow them (slow_pct 25-40), and after duration 3.0 pull them to the ally
-- (tentacle_pull_to_range 150). Score of one ally as the anchor. c: kind ("tower", "hero", "self", "creep"),
-- heroes (enemy heroes the tentacles would grab), targetIn (the bot's fight target is one of them), allyHp (0..1),
-- allyRetreating (that ally hero runs away: pulling enemies onto him is a gift to them), anchorEnemies (enemy heroes
-- within 500 of the anchor already, who would not be moved much). Returns a score; 0 or less: not this one.
function BexRules.GraspScore(c)
	if (c.heroes or 0) < 1 then
		return 0
	end
	if c.kind == "hero" and (c.allyRetreating or (c.allyHp or 1) < 0.35) then
		return 0
	end
	-- Each grabbed hero counts more than the anchor: two heroes into a creep wave beat one under a tower.
	local score = c.heroes * 15
	if c.targetIn then
		score = score + 15
	end
	-- An allied tower pulls them under its fire; an allied hero who is fighting pulls them into his reach.
	if c.kind == "tower" then
		score = score + 12
	elseif c.kind == "hero" then
		score = score + 6
	elseif c.kind == "self" then
		-- On Bex herself: unverified that the game allows it (bex_grasp self-refused in the log says no).
		score = score + 2
	end
	return score
end

-- The Howling Mass (bex_howling_mass, ultimate): barrier shield_base 600 / 1200 / 1800, duration 12 / 13 / 14,
-- damage_radius 250 at 100 / 140 / 180 per second, slow_resistance 100, free pathing. AbilityCastPoint 1.0: a long
-- wind-up, so it is a fight or a save, never a chase. o: heroesNear (enemy heroes within 600), alliesNear (allied
-- heroes within 1200, Bex not counted), hp (0..1), hurtByHero (a hero damaged her in the last 2 s), teamFight,
-- engaging, targetNear (the fight target within 400). Returns cast (bool), why ("save" / "teamfight" / "engage").
function BexRules.HowlingMass(o)
	if (o.heroesNear or 0) < 1 then
		return false, nil
	end
	if o.hp < 0.4 and o.hurtByHero then
		return true, "save"
	end
	if o.teamFight and o.heroesNear >= 2 and o.hp >= 0.3 then
		return true, "teamfight"
	end
	if o.engaging and o.targetNear and (o.alliesNear or 0) >= 1 and o.hp >= 0.5 then
		return true, "engage"
	end
	return false, nil
end

-- Engorge (bex_engorge, only during The Howling Mass): swallows every enemy within radius 350 for engorge_duration 2.0,
-- "disabled and invulnerable", then ejects them for engorge_damage 150 / 225 / 300. The 2 s of invulnerability can
-- save a hero our team is about to kill, so: two or more heroes, or one hero with no ally hero of ours near him (alone
-- with Bex, nothing of ours is lost). o: heroesIn (enemy heroes within the radius), alliesNearThem (allied heroes,
-- Bex not counted, within 800 of the nearest swallowed hero). Returns cast (bool), why ("group" / "alone").
function BexRules.Engorge(o)
	local heroes = o.heroesIn or 0
	if heroes >= 2 then
		return true, "group"
	end
	if heroes == 1 and (o.alliesNearThem or 0) == 0 then
		return true, "alone"
	end
	return false, nil
end

-- Where the Scepter Tendril (bex_tendril, cast range 900, attack_range 800) goes: on the way from Bex to the enemy,
-- `share` of the distance, at most castRange away. Returns x, y.
function BexRules.TendrilPoint(bx, by, ex, ey, castRange, share)
	share = share or 0.5
	local dx, dy = ex - bx, ey - by
	local dist = math.sqrt(dx * dx + dy * dy)
	if dist < 1 then
		return bx, by
	end
	local step = math.min(dist * share, castRange or 900)
	return bx + dx / dist * step, by + dy / dist * step
end

return BexRules
