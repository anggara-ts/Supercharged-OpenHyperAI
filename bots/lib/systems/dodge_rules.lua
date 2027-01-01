-- Shared bot system: pure projectile-dodge rules (no bot API calls), so they can be tested with real numbers (#134).
-- Used by the dodge items in ability_item_usage_generic.lua (Blink, Eul's / Wind Waker, BKB, Lotus Orb, Linken's)
-- through the projectile readers in bots/lib/general_utils/projectile.lua.
local DodgeRules = {}

-- Seconds from "the item think decides" to "the item works": one server tick for the order (~0.033s,
-- THINK_SAMPLE_FRAME in ability_item_usage_generic.lua) plus a margin for the projectile moving while the order
-- goes out. An estimate, not game data; the [SHy-DODGE] result lines (hit=) show whether it is enough.
DodgeRules.LATENCY = 0.1
-- The item think does not run every tick: ShouldThrottleHeavyThink (ability_item_usage_generic.lua) skips up to
-- 3 ticks * Customize ThinkLess while the bot is locked on a safe target or in a calm frame (no danger, no enemy hero
-- within 1600: #543), and an earlier item in the same think can take the frame. A dodge fires when the projectile
-- lands within this much time after the reaction time, so one skipped think does not turn "too early" into "too
-- late".
DodgeRules.SLACK = 0.35
-- A tracking projectile seen for the first time has no measured speed; the spell's speed value is used when it
-- has one, this otherwise (the tti= in the log then carries src=default).
DodgeRules.DEFAULT_SPEED = 1000
-- A unit's own radius for the will-hit test when unit:GetBoundingRadius() gives none (an estimate, not game data).
DodgeRules.HERO_HULL = 30

-- (#621, headless game 294) A tracking projectile from a passive proc (no cast) is not worth a dodge item or spell.
-- Invoker's Rattlecage (items.txt 2026-12-11 item_rattlecage: DOTA_ABILITY_BEHAVIOR_PASSIVE; after 220 damage taken
-- it fires at 2 enemies within 600: projectile_damage 110, slow 100 for slow_duration 0.2) drew Bloodseeker's BKB,
-- Earthshaker's Eul's / Wind Waker, Puck's Linken's on allies and Phase Shift. The names seen as dodged in match logs
-- (passive in the 2026-12-11 files): item_rattlecage (114 dodge lines over the logs, 4 Manta dodges),
-- luna_moon_glaive (a Blink), troll_warlord_berserkers_rage (a BKB). Any ability whose handle says passive is skipped
-- (PASSIVE_BIT: ABILITY_BEHAVIOR_PASSIVE = 2, docs/BOT_API_RUNTIME.md); the list is the floor when the handle does not
-- answer. The handle is read first, so by= on the skip line tells which read works in game.
DodgeRules.PASSIVE_PROC = {
	item_rattlecage = true,
	luna_moon_glaive = true,
	troll_warlord_berserkers_rage = true,
}
DodgeRules.PASSIVE_BIT = 2
-- Is the projectile's ability a passive proc? name: its GetName(); passive: its IsPassive() (nil: no answer);
-- behavior: its GetBehavior() (nil: no answer). Returns true and by= "list" | "passive" | "behavior", or false.
function DodgeRules.PassiveProc(name, passive, behavior)
	if passive == true then
		return true, "passive"
	end
	if type(behavior) == "number" and bit.band(behavior, DodgeRules.PASSIVE_BIT) ~= 0 then
		return true, "behavior"
	end
	if name ~= nil and DodgeRules.PASSIVE_PROC[name] then
		return true, "list"
	end
	return false
end

-- Dangerous linear skillshots: a dodge item is worth spending on them. Values from Valve's datafeed
-- (https://www.dota2.com/datafeed/herodata?language=english&hero_id=N, read 2026-11-21):
--   radius  the projectile's width value (the API's own radius field is used first when it has one)
--   speed   its speed value (the API's velocity, or the measured speed, is used first)
--   range   how far it flies from the caster (max level); a caster farther than this cannot hit
--   bkb     BKB blocks it (datafeed immunity 4 = does not pierce debuff immunity; 3 = pierces)
--   nuke    damage only (no disable): dodged only when the bot is hurt (NukeHpRatio)
-- Seen as linear projectiles in OHA match logs ([SHy-EVASIVE] linear=): mirana_arrow, lion_impale,
-- hoodwink_sharpshooter. The others are expected to be linear projectiles from their datafeed behaviour, not yet
-- seen in a log: the [SHy-DODGE] kind=linear line shows them when they are.
DodgeRules.LINEAR = {
	-- hero_id 9: arrow_speed 900, arrow_width 115, arrow_range 3000, stun up to 2.3/3.2/4.1/5s, immunity 4.
	mirana_arrow = { radius = 115, speed = 900, range = 3000, bkb = true, why = "stun" },
	-- hero_id 14: hook_speed 1600, hook_width 100, cast range 1300, 150-360 damage and a pull, immunity 3.
	pudge_meat_hook = { radius = 100, speed = 1600, range = 1300, bkb = false, why = "hook" },
	-- hero_id 123: arrow_speed 2200, arrow_width 125, arrow_range 3000, max_damage 550/875/1200, immunity 4.
	hoodwink_sharpshooter = { radius = 125, speed = 2200, range = 3000, bkb = true, why = "nuke", nuke = true },
	-- hero_id 26: speed 2800, width 140, cast range 650 + length_buffer 275, stun 1.3-2.2s, immunity 4.
	lion_impale = { radius = 140, speed = 2800, range = 925, bkb = true, why = "stun" },
	-- hero_id 88: speed 1600, width 140, length 750, stun 1.25-2s, immunity 4.
	nyx_assassin_impale = { radius = 140, speed = 1600, range = 750, bkb = true, why = "stun" },
	-- hero_id 51: speed 4000/5000/6000, latch_radius 125, range 2000/2500/3000, stun 1.2-1.6s, immunity 3.
	rattletrap_hookshot = { radius = 125, speed = 4000, range = 3000, bkb = false, why = "stun" },
	-- hero_id 129: spear_speed 1400, spear_width 125, spear_range 900-1200, stun 1.3-2.2s when pinned, immunity 4.
	mars_spear = { radius = 125, speed = 1400, range = 1200, bkb = true, why = "stun" },
	-- hero_id 74: travel_speed 1000, area_of_effect 200, travel_distance up to 3900, lift 1.2-2.8s, immunity 4.
	invoker_tornado = { radius = 200, speed = 1000, range = 3900, bkb = true, why = "disable" },
	-- hero_id 39: speed 900, starting_aoe 100 to final_aoe 450 over distance 900, 325-585 damage, immunity 3.
	-- The width grows along the way: the middle (275) is used when the API gives no radius.
	queenofpain_sonic_wave = { radius = 275, speed = 900, range = 900, bkb = false, why = "nuke", nuke = true },
}
-- Below this HP ratio a damage-only skillshot is worth a dodge item.
DodgeRules.NukeHpRatio = 0.6

-- Can this dodge tool answer this linear spell? tool: "blink" | "cyclone" | "bkb".
-- Blink steps out of the line; Eul's / Wind Waker makes the bot invulnerable (the projectile passes); BKB only
-- for spells that do not pierce debuff immunity. Lotus Orb and Linken's work on targeted spells only (Valve
-- item text: "re-casts most targeted spells", "Blocks most targeted spells"), so they never answer a skillshot.
function DodgeRules.ToolAnswers(spec, tool)
	if spec == nil then
		return false
	end
	if tool == "bkb" then
		return spec.bkb == true
	end
	return tool == "blink" or tool == "cyclone"
end

-- Is this linear spell worth a dodge item for a bot at this HP ratio?
function DodgeRules.WorthDodging(spec, hpRatio)
	if spec == nil then
		return false
	end
	if spec.nuke then
		return (hpRatio or 1) < DodgeRules.NukeHpRatio
	end
	return true
end

-- Seconds until a projectile `distance` away at `speed` arrives; nil without a speed.
function DodgeRules.TimeToImpact(distance, speed)
	if speed == nil or speed <= 0 or distance == nil then
		return nil
	end
	return math.max(0, distance) / speed
end

-- The time a dodge tool needs from the decision: its cast point plus the order latency.
function DodgeRules.ReactTime(castPoint)
	return math.max(0, castPoint or 0) + DodgeRules.LATENCY
end

-- When to dodge a projectile `tti` seconds away with a tool of this cast point:
--   "now"   it lands within the reaction time plus SLACK: dodge in this think
--   "wait"  it is still far: dodging now would end the cyclone / waste the BKB time / blink too early
--   "late"  it lands before the tool can work: don't spend the item
function DodgeRules.Window(tti, castPoint)
	if tti == nil then
		return "wait"
	end
	local react = DodgeRules.ReactTime(castPoint)
	if tti < react then
		return "late"
	end
	if tti <= react + DodgeRules.SLACK then
		return "now"
	end
	return "wait"
end

-- Will a linear projectile at (px, py) moving (vx, vy) units per second hit a unit at (bx, by)?
-- radius: the projectile's half-width; hull: the unit's. Returns hit, tti, miss:
--   hit   true when the line passes within radius + hull of the unit and the projectile has not passed it yet
--   tti   seconds until the projectile's edge reaches the unit (nil when it moves away or does not move)
--   miss  the closest the projectile's centre line passes to the unit
function DodgeRules.LinearImpact(px, py, vx, vy, bx, by, radius, hull)
	local speed2 = vx * vx + vy * vy
	if speed2 < 1 then
		return false, nil, nil
	end
	local dx, dy = bx - px, by - py
	local along = (dx * vx + dy * vy) / speed2 -- seconds until the closest approach
	local cx, cy = px + vx * along - bx, py + vy * along - by
	local miss = math.sqrt(cx * cx + cy * cy)
	local reach = (radius or 0) + (hull or 0)
	if along < 0 then
		-- Behind the projectile: only a hit when it already overlaps the unit.
		local overlap = math.sqrt(dx * dx + dy * dy) <= reach
		return overlap, overlap and 0 or nil, miss
	end
	if miss > reach then
		return false, along, miss
	end
	local inside = math.sqrt(math.max(0, reach * reach - miss * miss)) / math.sqrt(speed2)
	return true, math.max(0, along - inside), miss
end

-- Where to Blink to leave a linear projectile's path: `dist` to the side of its line (perpendicular to (vx, vy)),
-- on the side of (hx, hy) (the bot's base), plus the part of the way home that runs along the line (it does not
-- bring the bot back into the path), capped at `along`. Returns x, y.
function DodgeRules.SideStep(vx, vy, bx, by, dist, hx, hy, along)
	local len = math.sqrt(vx * vx + vy * vy)
	if len < 1 then
		return bx, by
	end
	local ux, uy = vx / len, vy / len
	local nx, ny = -uy, ux
	local tx, ty = hx - bx, hy - by
	local side = (tx * nx + ty * ny) >= 0 and 1 or -1
	local home = tx * ux + ty * uy
	local cap = along or 0
	home = math.max(-cap, math.min(cap, home))
	return bx + nx * side * dist + ux * home, by + ny * side * dist + uy * home
end

-- Speed from two samples of a distance (closing speed for a tracking projectile) or nil when they can't tell.
function DodgeRules.ClosingSpeed(prevDistance, prevTime, distance, time)
	if prevDistance == nil or prevTime == nil then
		return nil
	end
	local dt = time - prevTime
	if dt < 0.02 or dt > 0.5 then
		return nil
	end
	local speed = (prevDistance - distance) / dt
	if speed <= 50 then
		return nil
	end
	return speed
end

-- The speed to time a tracking projectile with: the speed measured from two samples (ClosingSpeed), else the
-- spell's own projectile_speed value (one sample so far), else DEFAULT_SPEED. Returns speed, src
-- ("measured" | "ability" | "default"). Live game 5037a70, t=673: Sniper's Assassinate (projectile_speed 2500,
-- local/game-data/2026-12-11 npc_dota_hero_sniper.txt) had no time to hit at 400 and hit Puck first.
function DodgeRules.TrackingSpeed(measured, abilitySpeed)
	if measured ~= nil and measured > 0 then
		return measured, "measured"
	end
	if type(abilitySpeed) == "number" and abilitySpeed > 0 then
		return abilitySpeed, "ability"
	end
	return DodgeRules.DEFAULT_SPEED, "default"
end

-- DOTA_UNIT_TARGET_TEAM_FRIENDLY (the game's enum value 1; the global may be nil in the bot VM, see rubick.lua).
DodgeRules.TARGET_TEAM_FRIENDLY = 1
-- Live game 213, t=946 and t=1279: Puck spent Phase Shift on her ally Io's Tether
-- (`[SHy-PUCK] phase dodge spell=wisp_tether ... why=dodge-projectile`): the projectile had no caster, and a
-- projectile without a caster passed the "enemy caster" filter. Tether is AbilityUnitTargetTeam
-- DOTA_UNIT_TARGET_TEAM_FRIENDLY (local/game-data/2026-12-11/scripts/npc/heroes/npc_dota_hero_wisp.txt), so it can
-- only ever fly at an ally of its caster. Is a tracking projectile a friendly spell, not a threat? Returns
-- true, by ("target-team" | "caster" | "name"), else false.
--   targetTeam  the ability's GetTargetTeam() (nil or 0: unknown). Only exactly FRIENDLY counts: BOTH (3) spells
--               such as Mist Coil can be cast by an enemy at us.
--   casterTeam  the caster's team (the projectile's caster, else the ability's GetCaster()), nil when unknown
--   unitTeam    the team of the unit the projectile flies at
--   allyByName  the spell is on the ally-only name list (Skill.sAllyUnitAbilityIndex), the fallback when the API
--               answers neither (whether GetTargetTeam / GetCaster answer on a projectile's ability is unverified)
function DodgeRules.FriendlySpellProjectile(targetTeam, casterTeam, unitTeam, allyByName)
	if targetTeam == DodgeRules.TARGET_TEAM_FRIENDLY then
		return true, "target-team"
	end
	if casterTeam ~= nil and unitTeam ~= nil and casterTeam == unitTeam then
		return true, "caster"
	end
	if allyByName == true then
		return true, "name"
	end
	return false
end

return DodgeRules
