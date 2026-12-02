-- Pure rules for laning next to an enemy tower and for the creep / tower aggro tricks (#71). No API calls: the modes
-- pass plain numbers and booleans, so tests/ can check them.
local LaneTowerRules = {}

-- Tower attack range. Game data: scripts/npc/npc_units.txt in pak01_dir.vpk (7.42), every lane tower
-- (npc_dota_goodguys_tower1_top ... tower4) has "AttackRange" "700" and "BoundsHullName" "DOTA_HULL_SIZE_TOWER"; the
-- hull size itself is not in the file. Attack range counts edge to edge, so the centre-to-centre reach is 700 + the
-- tower's radius + the target's radius, both read with GetBoundingRadius() at runtime (as push.lua does: game 040
-- printed `[SHy-PUSH] wait-outside-tower range=868` for a hero, so 168 for both radii together).
LaneTowerRules.TOWER_RANGE = 700
-- Inside an enemy tower's range "plus a margin": a step out goes this much past the edge first.
LaneTowerRules.EXIT_MARGIN = 100
-- The exit spot lies this far beyond reach + margin, so the next think starts outside the zone.
LaneTowerRules.EXIT_STEP = 150
-- Staying inside is allowed only while the tower shoots a creep and the bot has at least this much HP...
LaneTowerRules.STAY_HP = 0.7
-- ... and no enemy hero is closer than his own attack range + this (he could hit the bot after a short step).
LaneTowerRules.ENEMY_REACH_PAD = 200
-- Hit inside an enemy tower's range under this HP: retreat beats Valve's evasive mode (game 071, Largo at 58%).
LaneTowerRules.ESCAPE_HP = 0.6
-- Aggro pull: an enemy hero within this distance of the bot is the preferred bait.
LaneTowerRules.BAIT_NEAR = 1000

-- Centre-to-centre distance at which a tower with this attack range reaches a unit (missing values: 700, no radius).
function LaneTowerRules.Reach(range, towerRadius, unitRadius)
	local base = (type(range) == "number" and range > 0) and range or LaneTowerRules.TOWER_RANGE
	return base + (towerRadius or 0) + (unitRadius or 0)
end

-- Is the bot inside the tower's reach plus the exit margin?
function LaneTowerRules.InZone(dist, reach)
	return dist <= reach + LaneTowerRules.EXIT_MARGIN
end

-- A laning bot inside an enemy tower's range (plus the margin) with an enemy hero near: why it steps out, or nil when
-- it may stay. It stays only while the tower shoots a creep, its HP is STAY_HP or more and no enemy hero is within
-- that hero's own attack range + ENEMY_REACH_PAD of it.
--   towerOnMe     the tower's attack target is the bot
--   towerOnCreep  the tower's attack target is a creep
--   hp            the bot's HP ratio
--   reachGap      smallest (distance - enemy hero's attack range) over the enemy heroes near; nil: none near
-- Returns "tower-on-me", "tower-free" (the tower shoots nothing or a hero), "hp", "hero-reach" or nil.
function LaneTowerRules.ExitReason(towerOnMe, towerOnCreep, hp, reachGap)
	if reachGap == nil then
		return nil
	end
	if towerOnMe then
		return "tower-on-me"
	end
	if not towerOnCreep then
		return "tower-free"
	end
	if hp < LaneTowerRules.STAY_HP then
		return "hp"
	end
	if reachGap <= LaneTowerRules.ENEMY_REACH_PAD then
		return "hero-reach"
	end
	return nil
end

-- Retreat over Valve's evasive mode by an enemy tower (game 071 5:47-5:55: Largo at 58% HP, inside Dire's T1 range, hit
-- by Phantom Assassin; evasive at 0.60 held him there until he died). Returns "start", "hold" or nil.
--   evasive   the active mode is evasive maneuvers
--   holding   the tower escape already won the last think (retreat is the active mode)
--   inZone    inside an enemy tower's reach + EXIT_MARGIN
--   hp        HP ratio
--   hit       the tower shoots the bot, or a hero damaged it in the last 1.5s
-- The hold ends once the bot is out of the zone or at ESCAPE_HP or more, so a support at 58% does not walk home.
function LaneTowerRules.TowerEscape(evasive, holding, inZone, hp, hit)
	if not inZone or hp >= LaneTowerRules.ESCAPE_HP then
		return nil
	end
	if evasive and hit then
		return "start"
	end
	if holding then
		return "hold"
	end
	return nil
end

-- [SHy-AGGRO] tower-deflect result: what became of one attempt, checked ~0.8s after it.
--   died       the bot died since the attempt (its death count went up) or is dead now
--   left-range the bot is out of the tower's reach, or the tower is gone
--   switched   the tower shoots something else
--   still-on-me
function LaneTowerRules.DeflectResult(died, towerValid, dist, reach, towerOnMe)
	if died then
		return "died"
	end
	if not towerValid or dist > reach then
		return "left-range"
	end
	if towerOnMe then
		return "still-on-me"
	end
	return "switched"
end

-- Seconds until health reaches 0 at this damage per second. nil when health or the damage is unknown.
-- math.huge when the damage does not reduce health: the unit does not die from it.
function LaneTowerRules.SecondsUntilDead(health, damagePerSecond)
	if type(health) ~= "number" then
		return nil
	end
	if health <= 0 then
		return 0
	end
	if type(damagePerSecond) ~= "number" then
		return nil
	end
	if damagePerSecond <= 0 then
		return math.huge
	end
	return health / damagePerSecond
end

-- The target dies strictly before the bot. Unknown times are not "dies first" (leave instead).
function LaneTowerRules.DiesFirst(targetSeconds, botSeconds)
	if type(targetSeconds) ~= "number" or type(botSeconds) ~= "number" then
		return false
	end
	return targetSeconds < botSeconds
end

-- The walk-out direction from a Glyphed tower (#12 game 100 t=700-706, Sniper beyond the Dire mid T1: the old blend
-- of the raw tower->bot and tower->fountain vectors was almost all fountain, so the stand-off spot lay on our side of
-- the tower and the walk to it crossed the tower; 621 -> 366, dead at t=706). (ax, ay): tower -> bot, (hx, hy):
-- tower -> our fountain. Both are made unit length. On our side (they point the same way): their sum. Beyond the
-- tower: away from it, bent toward our side only sideways (the part of the fountain direction across the away line,
-- at half weight), so the walk never comes closer to the tower. Returns a unit vector.
function LaneTowerRules.GlyphExitDir(ax, ay, hx, hy)
	local function unit(x, y)
		local length = math.sqrt(x * x + y * y)
		if length < 1e-6 then
			return nil, nil
		end
		return x / length, y / length
	end
	local awayX, awayY = unit(ax or 0, ay or 0)
	local homeX, homeY = unit(hx or 0, hy or 0)
	if awayX == nil then
		if homeX == nil then
			return 1, 0
		end
		return homeX, homeY
	end
	if homeX == nil then
		return awayX, awayY
	end
	local along = awayX * homeX + awayY * homeY
	local dx, dy
	if along >= 0 then
		dx, dy = awayX + homeX, awayY + homeY
	else
		dx, dy = awayX + 0.5 * (homeX - along * awayX), awayY + 0.5 * (homeY - along * awayY)
	end
	local outX, outY = unit(dx, dy)
	if outX == nil then
		return awayX, awayY
	end
	return outX, outY
end

-- A walk-out that started holds for the Glyph's duration (#12 game 100 t=703-706: Sniper's glyph-leave in farm mode,
-- then the farm withdraw and evasive mode walked him back inside; the leave was re-decided from scratch on every
-- think). Returns "walk" (inside reach + EXIT_MARGIN: keep walking to the same stand-off spot, whatever the mode),
-- "out" (outside: the mode acts, the hold stays for a walk back in) or nil (the Glyph ended, or the bot is
-- GLYPH_HOLD_FAR away: the hold ends).
LaneTowerRules.GLYPH_HOLD_FAR = 2000
function LaneTowerRules.GlyphLeaveHold(glyphed, dist, reach)
	if glyphed ~= true or type(dist) ~= "number" or dist > LaneTowerRules.GLYPH_HOLD_FAR then
		return nil
	end
	if dist <= (reach or 0) + LaneTowerRules.EXIT_MARGIN then
		return "walk"
	end
	return "out"
end

-- A walk-out that gains nothing (#12 game 104 t=949-952, Death Prophet: glyph-leave hold at 725 of 868 for 3 s in
-- retreat mode, her position unchanged, dead at hp 0.07 with no enemy hero near). progress: one table per hold.
-- Stalled when the bot got less than GLYPH_STALL_GAIN farther from the tower in GLYPH_STALL_SECS; a gap between
-- checks of more than twice that (a stun, a mode that kept the think) starts a new window. True once per window.
LaneTowerRules.GLYPH_STALL_SECS = 1.0
LaneTowerRules.GLYPH_STALL_GAIN = 50
function LaneTowerRules.GlyphHoldStalled(progress, dist, now)
	if type(progress) ~= "table" or type(dist) ~= "number" or type(now) ~= "number" then
		return false
	end
	if progress.at == nil or now - (progress.seen or progress.at) > 2 * LaneTowerRules.GLYPH_STALL_SECS then
		progress.at, progress.dist, progress.seen = now, dist, now
		return false
	end
	progress.seen = now
	if now - progress.at < LaneTowerRules.GLYPH_STALL_SECS then
		return false
	end
	local gained = dist - progress.dist
	progress.at, progress.dist = now, dist
	return gained < LaneTowerRules.GLYPH_STALL_GAIN
end

-- How the hold walks after `stalls` stalled windows: "path" (a pathed move to the stand-off spot), "away" after the
-- first (a pathed move to a spot straight away from the tower), "direct" from the second (a move straight away with
-- no path: the pathed walk stood still twice).
function LaneTowerRules.GlyphHoldMove(stalls)
	stalls = stalls or 0
	if stalls >= 2 then
		return "direct"
	end
	if stalls >= 1 then
		return "away"
	end
	return "path"
end

-- The stalls a new walk-out starts with, from the push's Glyph wait on the same tower (#87's push.lua bot._glyphWait,
-- read only when it is there): its exit stalled (exit.stalled) and it re-pathed `repaths` times (stalls and tower
-- hits together). Game 104 t=947-949, Death Prophet: push repaths n=1 stalled, n=2 tower-hit, n=3 stalled at 725, then
-- the retreat's walk-out started from scratch. Stalled with 2+ repaths: 2 (a direct move at once); stalled: 1.
function LaneTowerRules.GlyphHoldSeed(pushStalled, pushRepaths)
	if pushStalled ~= true then
		return 0
	end
	if (pushRepaths or 0) >= 2 then
		return 2
	end
	return 1
end

-- Push mode walks out with its own code, so a push ends the walk-out hold, except under GLYPH_HOLD_PUSH_HP (#12 game
-- 104 t=947, Earth Spirit: glyph-leave-end why=push at hp 0.29 after 1 s, still at 401 of 868 under the multishot;
-- the push's low-hp wait kept him there and he died at t=950).
LaneTowerRules.GLYPH_HOLD_PUSH_HP = 0.4
function LaneTowerRules.GlyphHoldKeepInPush(hp)
	return type(hp) == "number" and hp < LaneTowerRules.GLYPH_HOLD_PUSH_HP
end

-- Outside push mode, under a Glyphed tower (#12, game 092: the deflect skip runs in every mode, and the walk-out
-- lived only in push, so heroes in attack mode stood in the multishot and died).
--   inPush          a push-tower mode; that mode walks out on its own
--   botInZone       the bot is inside the tower's reach plus EXIT_MARGIN
--   targetInReach   the unit the bot is attacking stands inside the tower's attack reach
--   targetDiesFirst that unit's time to die is shorter than the bot's under the tower
-- Returns "leave" (walk out, and do not attack a unit inside), "finish" (keep the attack) or nil.
function LaneTowerRules.GlyphLeave(inPush, botInZone, targetInReach, targetDiesFirst)
	if inPush then
		return nil
	end
	if targetInReach and targetDiesFirst then
		return "finish"
	end
	if botInZone or targetInReach then
		return "leave"
	end
	return nil
end

-- The aggro pull's bait: the nearest enemy hero within BAIT_NEAR of the bot, else the first one (any distance; the
-- pull-result line shows whether a far bait still turns the creeps). dists: distances in list order. Returns the
-- index, or nil for an empty list.
function LaneTowerRules.PickBait(dists)
	local best, bestDist = nil, math.huge
	for i, dist in ipairs(dists or {}) do
		if dist <= LaneTowerRules.BAIT_NEAR and dist < bestDist then
			best, bestDist = i, dist
		end
	end
	if best ~= nil then
		return best
	end
	if dists ~= nil and #dists > 0 then
		return 1
	end
	return nil
end

return LaneTowerRules
