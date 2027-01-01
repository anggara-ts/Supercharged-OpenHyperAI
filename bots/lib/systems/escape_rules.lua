-- Pure rules for escape jumps (#36, Puck): plain numbers in, so tests/test_escape_rules.lua can check them without
-- the bot API.
local EscapeRules = {}

-- Death Prophet's Spirit Siphon breaks beyond cast range + siphon_buffer (datafeed hero 43, 7.42:
-- AbilityCastRange 500, siphon_buffer 250).
EscapeRules.SIPHON_BREAK = 500 + 250

-- Unit vector for an escape jump from (bx, by): away from the enemies (each weighted by 1 / distance, so the
-- nearest counts most) and toward home (hx, hy, our fountain). Game 064, 43:23: Puck's escapes aimed at our
-- Ancient (Fu.GetEscapeLoc) and she died moving away from the fountain (4200 -> 5180 in 3.5s). enemies: a list of
-- { x, y }. homeWeight: share of the home direction (default 0.4). With no enemy, straight home.
function EscapeRules.Direction(bx, by, enemies, hx, hy, homeWeight)
	homeWeight = homeWeight or 0.4
	local awayX, awayY = 0, 0
	for _, enemy in ipairs(enemies or {}) do
		local dx, dy = bx - enemy.x, by - enemy.y
		local dist = math.sqrt(dx * dx + dy * dy)
		if dist < 1 then
			dist = 1
		end
		-- (dx, dy) / dist is the unit vector, another / dist weights it.
		awayX, awayY = awayX + dx / (dist * dist), awayY + dy / (dist * dist)
	end
	local homeX, homeY = hx - bx, hy - by
	local homeLen = math.sqrt(homeX * homeX + homeY * homeY)
	if homeLen > 1 then
		homeX, homeY = homeX / homeLen, homeY / homeLen
	else
		homeX, homeY = 0, 0
	end
	local awayLen = math.sqrt(awayX * awayX + awayY * awayY)
	if awayLen <= 0 then
		return homeX, homeY
	end
	awayX, awayY = awayX / awayLen, awayY / awayLen
	local x = awayX * (1 - homeWeight) + homeX * homeWeight
	local y = awayY * (1 - homeWeight) + homeY * homeWeight
	local len = math.sqrt(x * x + y * y)
	if len < 0.01 then
		-- Enemies straight between her and home: sideways (any perpendicular beats a step into them).
		return -awayY, awayX
	end
	return x / len, y / len
end

-- The escape direction from (bx, by) for a jump of `length` toward safety (sx, sy: the nearest standing allied tower
-- or our fountain), bent away from the threats only inside that (#36, game 071, 34:06: the exit Orb went away from
-- Undying 106 away but 547 farther from home, toward the Dire top T2, and the Jaunt to it never came).
-- Candidates every BEND_STEP degrees off the safe direction, up to MAX_BEND (any of them still brings her closer to
-- safety); a candidate is out when its path comes closer to an enemy than min(PASS_RADIUS, how near that enemy is now)
-- (she may not walk into or past a threat). Among the rest: the best cos(bend) + AWAY_BEND x (the share pointing away
-- from the enemies, each weighted 1 / distance). Only when every candidate in the cone passes a threat, the whole
-- circle is tried ("away": it may take her farther from home); when that fails too, EscapeRules.Direction
-- ("fallback"). enemies: a list of { x, y }. Returns dx, dy, how ("safe" | "bent" | "away" | "fallback").
EscapeRules.MAX_BEND = 75
EscapeRules.BEND_STEP = 15
EscapeRules.PASS_RADIUS = 350
EscapeRules.AWAY_BEND = 0.5
local function ClosestOnSegment(bx, by, dx, dy, length, px, py)
	local t = (px - bx) * dx + (py - by) * dy
	t = math.max(0, math.min(length, t))
	local cx, cy = bx + dx * t, by + dy * t
	return math.sqrt((px - cx) * (px - cx) + (py - cy) * (py - cy))
end
function EscapeRules.SafeDirection(bx, by, enemies, sx, sy, length)
	enemies = enemies or {}
	length = length or 1000
	local hx, hy = sx - bx, sy - by
	local hLen = math.sqrt(hx * hx + hy * hy)
	if hLen < 1 then
		local x, y = EscapeRules.Direction(bx, by, enemies, sx, sy)
		return x, y, "fallback"
	end
	hx, hy = hx / hLen, hy / hLen
	local ax, ay = 0, 0
	for _, enemy in ipairs(enemies) do
		local ex, ey = bx - enemy.x, by - enemy.y
		local dist = math.max(1, math.sqrt(ex * ex + ey * ey))
		ax, ay = ax + ex / (dist * dist), ay + ey / (dist * dist)
	end
	local aLen = math.sqrt(ax * ax + ay * ay)
	if aLen > 0 then
		ax, ay = ax / aLen, ay / aLen
	end
	local function clear(dx, dy)
		for _, enemy in ipairs(enemies) do
			local nowDist = math.sqrt((enemy.x - bx) * (enemy.x - bx) + (enemy.y - by) * (enemy.y - by))
			local limit = math.min(EscapeRules.PASS_RADIUS, nowDist) - 1
			if ClosestOnSegment(bx, by, dx, dy, length, enemy.x, enemy.y) < limit then
				return false
			end
		end
		return true
	end
	local function best(maxBend)
		local bestX, bestY, bestScore, bestBend = nil, nil, nil, nil
		for bend = -maxBend, maxBend, EscapeRules.BEND_STEP do
			local rad = math.rad(bend)
			local dx = hx * math.cos(rad) - hy * math.sin(rad)
			local dy = hx * math.sin(rad) + hy * math.cos(rad)
			if clear(dx, dy) then
				local score = math.cos(rad) + EscapeRules.AWAY_BEND * (dx * ax + dy * ay)
				if bestScore == nil or score > bestScore + 1e-9 then
					bestX, bestY, bestScore, bestBend = dx, dy, score, bend
				end
			end
		end
		return bestX, bestY, bestBend
	end
	local x, y, bend = best(EscapeRules.MAX_BEND)
	if x ~= nil then
		return x, y, bend == 0 and "safe" or "bent"
	end
	x, y = best(180)
	if x ~= nil then
		return x, y, "away"
	end
	x, y = EscapeRules.Direction(bx, by, enemies, sx, sy)
	return x, y, "fallback"
end

-- An escape Waning Rift (its move: max_distance 350, cast range 0, cast point 0.1, cooldown 15/14/13/12; silence
-- 2-3.5s in radius 400; datafeed hero 13, 7.42) when she is under RIFT_ESCAPE_HP with an enemy hero on her or at
-- least RIFT_ESCAPE_UNITS creeps / zombies / summons attacking her, and no Jaunt to an Orb gets her out now (#36,
-- game 071, 34:04-34:15: Orb down, a 14-17 creep wave and zombies on her, no escape Rift at any point).
EscapeRules.RIFT_ESCAPE_HP = 0.35
EscapeRules.RIFT_ESCAPE_UNITS = 2
function EscapeRules.EscapeRiftNow(hp, heroOnHer, unitAttackers, exitJauntReady)
	if exitJauntReady == true or (hp or 1) >= EscapeRules.RIFT_ESCAPE_HP then
		return false
	end
	return heroOnHer == true or (unitAttackers or 0) >= EscapeRules.RIFT_ESCAPE_UNITS
end

-- One escape-low Rift, step by step (#191, game 091 t=1594-1595: the Rift was ordered about 36 times in 1.5s in
-- Valve's retreat mode, whose Think moves her every think and so cut every order inside the 0.1s cast point; she
-- never Rifted and died at 2% HP). Like the Phase Shift: the outpost mode's hold is asked for first, the Rift is
-- ordered once that hold is the active mode or after LOW_RIFT_WAIT, and then no other order for holdFor (the cast
-- point + CAST_ORDER_SLACK + a turn). age: seconds since the escape started; sinceWanted: since the escape Rift was
-- last wanted; orderedAgo: since the last Rift order (nil: none yet). Returns "cast" (its cooldown started),
-- "stale" (an escape left open past LOW_RIFT_STALE, e.g. she died and the think did not run until the respawn),
-- "hold" (an order in its cast point), "timeout" / "lapsed" (no Rift: give up / no longer wanted), "order" or "wait".
EscapeRules.LOW_RIFT_WAIT = 0.4
EscapeRules.LOW_RIFT_GIVEUP = 1.2
EscapeRules.LOW_RIFT_LAPSE = 0.5
-- After a give-up the escape-low Rift is skipped this long, so the walk or a Phase Shift goes out instead.
EscapeRules.LOW_RIFT_SKIP = 1.0
EscapeRules.LOW_RIFT_STALE = 3.0
function EscapeRules.EscapeRiftStep(age, sinceWanted, holdUp, orderedAgo, holdFor, onCooldown)
	if (age or 0) >= EscapeRules.LOW_RIFT_STALE then
		return "stale"
	end
	if onCooldown == true then
		return "cast"
	end
	if orderedAgo ~= nil and orderedAgo < (holdFor or 0) then
		return "hold"
	end
	if (age or 0) >= EscapeRules.LOW_RIFT_GIVEUP then
		return "timeout"
	end
	if (sinceWanted or 0) > EscapeRules.LOW_RIFT_LAPSE then
		return "lapsed"
	end
	if holdUp == true or (age or 0) >= EscapeRules.LOW_RIFT_WAIT then
		return "order"
	end
	return "wait"
end
-- Issue the escape-low Rift from the top of the think (X.LowRiftTick), once EscapeRiftStep says "order"
-- and she can cast. ConsiderWaningRift, which used to be the only place that ordered it, runs last in
-- SkillsComplement, so a think that returns earlier (a Phase Shift wait) never re-read the want and the
-- escape lapsed at LOW_RIFT_LAPSE with orders=0 (game 092, after=0.60). The tick passes the real hold
-- and a refreshed want, so "order" is the hold being up, or the 0.4s wait having run out.
function EscapeRules.LowRiftIssueFromTick(step, canCast)
	return step == "order" and canCast == true
end

-- A low-HP shift against units only (no hero hit in the last 1.5s, no stun or projectile due) only delays the death
-- inside a creep wave or among zombies (game 071, t=2051: a second shift in place at 5% HP among 14-17 creeps, dead
-- at 2055). When she can move out (a Rift, or a Jaunt to an Orb that gets her out), she does that instead; a shift is
-- for hero damage or a stun. With no way to move, the shift stays.
function EscapeRules.MoveOutInsteadOfShift(why, heroHit, threatDue, canMoveOut)
	return why == "low-hp-units" and heroHit ~= true and threatDue ~= true and canMoveOut == true
end
-- Out of an enemy tower's range when it is hitting her (#36, game 072, 19:56-20:05: the Dire mid T2 hit her alone
-- for 8s, HP 0.70 -> 0.26, she started a TP inside its range, Bramble rooted her, dead at 20:05; her escape rules
-- reacted to heroes and creeps only). towerOnHer: the tower targets her, or it hit her in the last second with no
-- allied creep or other hero in its range to take the shots. Only when her HP is under TOWER_ESCAPE_HP or fell more
-- than TOWER_ESCAPE_LOSS in the last second. outDist: how far she has to move to leave its range (+ a margin). The
-- fastest way: walk when she is within TOWER_WALK_EDGE of the edge, a Rift (max_distance 350, datafeed hero 13)
-- when it gets her out, else the Orb toward safety and a Jaunt once it is out of range, else walk. No Rift that
-- lands her still inside (game 087, t=740: out=455 against a 340 jump; the Rift was ordered three times, she walked
-- anyway and lost 0.76 -> 0.57 HP). Returns nil | "walk" | "rift" | "orb-jaunt".
EscapeRules.TOWER_ESCAPE_HP = 0.65
EscapeRules.TOWER_ESCAPE_LOSS = 0.10
EscapeRules.TOWER_WALK_EDGE = 200
function EscapeRules.TowerEscape(towerOnHer, hp, loss, outDist, orbJauntReady, riftReady, riftDistance)
	if towerOnHer ~= true then
		return nil
	end
	if (hp or 1) >= EscapeRules.TOWER_ESCAPE_HP and (loss or 0) <= EscapeRules.TOWER_ESCAPE_LOSS then
		return nil
	end
	outDist = outDist or 0
	if outDist <= EscapeRules.TOWER_WALK_EDGE then
		return "walk"
	end
	if riftReady == true and outDist <= (riftDistance or 350) then
		return "rift"
	end
	if orbJauntReady == true then
		return "orb-jaunt"
	end
	return "walk"
end
-- A Rift or Orb of hers not out yet (#36, game 087, t=740-741): in its cast point the bot can't cast (canCast is
-- false), so the tower escape fell back to a walk order, which cancelled the Rift; three Rift orders, none went out.
-- No new order while the spell is in its ability phase, or while her own order is younger than the cast point +
-- CAST_ORDER_SLACK and the spell is not on cooldown yet (the order is taken a think later). A spell that never
-- starts (a held or dropped order) stops holding after that window; hero_puck.lua then skips that spell for 1s
-- (X.TowerCastSkipped, tower-escape via=skip-cast), so the walk goes out instead of the same order again.
EscapeRules.CAST_ORDER_SLACK = 0.2
function EscapeRules.CastPending(inPhase, orderAge, castPoint, onCooldown)
	if inPhase == true then
		return true
	end
	if orderAge == nil or onCooldown == true then
		return false
	end
	return orderAge < (castPoint or 0) + EscapeRules.CAST_ORDER_SLACK
end
-- The Jaunt to a tower-escape Orb before it clears the tower's range (#36, game 088 t=1486-1487: the Orb flew 294,
-- she waited for it to leave the Dire mid T2's range while 3 heroes hit her, HP 0.29 -> 0.11, dead at 1487). Only
-- with an enemy hero on her, the Orb at least TOWER_JAUNT_MIN from her (an estimate: past a melee hero's 150 attack
-- range) and farther from the nearest enemy hero than she is (orbSafer); then when her HP is under TOWER_JAUNT_HP,
-- or when at the last second's loss she would be dead before the Orb clears the range (clearIn) and the Jaunt is
-- out (jauntDelay: its cast point + a think). Returns nil | "low-hp" | "burst".
-- (#36, game 227 t=38-43) The tower's own hits count too (towerOnHer: it hit her in the last second): she went 1.00
-- -> 0.31 from tower hits alone with her hop Orb out, and the rule above only asked about heroes.
EscapeRules.TOWER_JAUNT_HP = 0.15
EscapeRules.TOWER_JAUNT_MIN = 200
function EscapeRules.TowerJauntNow(heroOnHer, hp, loss, orbFromHer, orbSafer, clearIn, jauntDelay, towerOnHer)
	if heroOnHer ~= true and towerOnHer ~= true then
		return nil
	end
	if orbSafer ~= true or (orbFromHer or 0) < EscapeRules.TOWER_JAUNT_MIN then
		return nil
	end
	hp = hp or 1
	if hp < EscapeRules.TOWER_JAUNT_HP then
		return "low-hp"
	end
	if (loss or 0) * ((clearIn or 0) + (jauntDelay or 0)) >= hp then
		return "burst"
	end
	return nil
end
-- A hop Orb with her already inside the tower's range, or the tower hitting her (#36, game 227 t=38-43): the hop went
-- out at 645 from the Dire mid T1 (range 700), and the Jaunt waited for the Orb to clear range + TOWER_MARGIN and to
-- pass the tower (tower-jaunt-skip why=in-range, orbTower=645 -> 585 -> 814 of clear=850) while the tower took her
-- 1.00 -> 0.65; then she could not cast until the Orb was gone (0.31 at t=43). Waiting outside the range costs
-- nothing; inside it every second is a tower hit. There she Jaunts once the Orb is farther from the tower than she
-- is (herToTower) and at least TOWER_JAUNT_MIN from her (a Jaunt of a few units ends the hop for nothing). The
-- caller keeps the "closer to home than she is" check. Only for a hop: the escape Orb of a tower hit flies straight
-- away from the tower, so it is farther than she is at once and the old wait for range + margin is right there.
function EscapeRules.HopJauntEarly(herToTower, orbToTower, range, towerOnHer, orbFromHer)
	if herToTower == nil or orbToTower == nil then
		return false
	end
	if herToTower > (range or 700) and towerOnHer ~= true then
		return false
	end
	return orbToTower > herToTower and (orbFromHer or 0) >= EscapeRules.TOWER_JAUNT_MIN
end
-- Behind an enemy tower on the way home (#36, game 072, 19:56-20:05: after the team's dive past Dire's mid T2 and
-- the kill, her walk home crossed the T2's range and the tower hit her alone): hop over its range with the Orb and a
-- Jaunt instead of walking through. behind: she is farther from home than the tower; the line home passes within
-- range + TOWER_MARGIN of it; she is within TOWER_HOP_NEAR of its range (about to cross: the Orb flies max_distance
-- 1950, datafeed hero 13, so from the edge it clears the 2 x (range + margin) = 1700 across a 700 range tower); she
-- is heading home.
EscapeRules.TOWER_MARGIN = 150
EscapeRules.TOWER_HOP_NEAR = 300
function EscapeRules.TowerHopWanted(botHome, towerHome, pathToTower, towerDist, range, headingHome)
	if headingHome ~= true or botHome <= towerHome then
		return false
	end
	local clear = (range or 700) + EscapeRules.TOWER_MARGIN
	return pathToTower < clear and towerDist < clear + EscapeRules.TOWER_HOP_NEAR
end
-- The Orb's line for a hop: candidates every 15 degrees up to 60 off the home direction (closest to home first); on
-- each, the first point within orbReach that is closer to home than the tower and outside its range +
-- TOWER_MARGIN is where she Jaunts. Returns dx, dy, hopAt (the distance along the line) or nil when no line clears.
function EscapeRules.HopDirection(bx, by, tx, ty, range, hx, hy, orbReach)
	local ux, uy = hx - bx, hy - by
	local uLen = math.sqrt(ux * ux + uy * uy)
	if uLen < 1 then
		return nil
	end
	ux, uy = ux / uLen, uy / uLen
	local clear = (range or 700) + EscapeRules.TOWER_MARGIN
	local towerHome = math.sqrt((hx - tx) * (hx - tx) + (hy - ty) * (hy - ty))
	for _, bend in ipairs({ 0, 15, -15, 30, -30, 45, -45, 60, -60 }) do
		local rad = math.rad(bend)
		local dx = ux * math.cos(rad) - uy * math.sin(rad)
		local dy = ux * math.sin(rad) + uy * math.cos(rad)
		for along = 100, orbReach or 1950, 50 do
			local px, py = bx + dx * along, by + dy * along
			local toTower = math.sqrt((px - tx) * (px - tx) + (py - ty) * (py - ty))
			local toHome = math.sqrt((hx - px) * (hx - px) + (hy - py) * (hy - py))
			if toHome < towerHome and toTower > clear then
				return dx, dy, along
			end
		end
	end
	return nil
end
-- Is a point (px, py) on the escape side of (bx, by) for the direction (dx, dy)? For a Jaunt to the orb: it must
-- take her the way the escape goes (game 064, t=2600: a danger Jaunt to an orb flying away from base).
function EscapeRules.IsOnEscapeSide(bx, by, px, py, dx, dy)
	return (px - bx) * dx + (py - by) * dy > 0
end

-- Spare mana for an Illusory Orb harass in lane (#36, game 064: 3 orbs in 5 minutes of lane). After the orb, mana
-- for Waning Rift stays (Phase Shift costs no mana, datafeed hero 13), and either the pool is nearly full or the
-- regen over the orb's cooldown pays the orb back.
function EscapeRules.SpareManaOrb(mana, maxMana, regen, orbCost, riftCost, orbCooldown)
	if mana - orbCost < riftCost or maxMana <= 0 then
		return false
	end
	return mana / maxMana >= 0.9 or regen * orbCooldown >= orbCost
end

-- Lane Orb harass keeps the Orb + Jaunt escape when it may be needed (#36, game 067, 3:55: she threw her only Orb
-- at Death Prophet 895 away at about 70% HP; Spirit Siphon caught her at 4:01 with the Orb on cooldown, and she
-- died at 4:08). No harass below HARASS_MIN_HP, or with a real enemy hero (not disabled) closer than
-- HARASS_THREAT_RANGE: the Orb's cooldown (12-9s, datafeed hero 13) is longer than any hero needs to walk 900.
-- nearestDist: the nearest such enemy hero, nil when none. Returns safe, why ("hp" | "threat" | nil).
EscapeRules.HARASS_THREAT_RANGE = 900
EscapeRules.HARASS_MIN_HP = 0.7
function EscapeRules.OrbHarassSafe(hp, nearestDist)
	if hp < EscapeRules.HARASS_MIN_HP then
		return false, "hp"
	end
	if nearestDist ~= nil and nearestDist < EscapeRules.HARASS_THREAT_RANGE then
		return false, "threat"
	end
	return true, nil
end

-- No TP channel (3s, 7.42 items_all.txt item_tpscroll AbilityChannelTime) while Spirit Siphon drains her or an
-- enemy hero that hit her in the last 2s stands within TP_HOLD_RANGE (#36, game 067, 4:05: TP at 23% HP with Death
-- Prophet 82 away, dead at 4:08 inside the channel). Damage does not stop a channel, so the hitter just keeps
-- hitting for the 3s. 750 = the Siphon's break distance.
-- units (#191, optional): the non-hero threats, a table with
--   exitOrb: her exit Orb is in flight and the Jaunt is ready (a Jaunt gets her out at once; game 073 t=2379 and 074
--     t=6323: a TP at 0.09 / 0.14 HP the think after the shift, with the exit Orb out);
--   roshan: Roshan next to her is on her (game 073 t=2379: TP in the pit, dead in the channel);
--   towerAge / unitAge: seconds since an enemy tower / creeps last hit her, the Phase Shift's time not counted
--     (EscapeRules.HitAge); creeps hold only under TP_HOLD_UNIT_HP (game 074 t=6323: 0.14 -> 0.02 in the channel
--     among 4 creeps), a tower at any HP;
--   hp: her HP share.
-- Returns hold, why ("siphoned" | "hit-near" | "exit-orb" | "roshan" | "tower" | "units" | nil).
EscapeRules.TP_HOLD_RANGE = EscapeRules.SIPHON_BREAK
EscapeRules.TP_HOLD_HIT_AGE = 1.5
EscapeRules.TP_HOLD_UNIT_HP = 0.5
function EscapeRules.HoldTp(siphoned, hitterDist, units)
	if siphoned then
		return true, "siphoned"
	end
	if hitterDist ~= nil and hitterDist <= EscapeRules.TP_HOLD_RANGE then
		return true, "hit-near"
	end
	units = units or {}
	if units.exitOrb == true then
		return true, "exit-orb"
	end
	if units.roshan == true then
		return true, "roshan"
	end
	if units.towerAge ~= nil and units.towerAge <= EscapeRules.TP_HOLD_HIT_AGE then
		return true, "tower"
	end
	if
		units.unitAge ~= nil
		and units.unitAge <= EscapeRules.TP_HOLD_HIT_AGE
		and (units.hp or 1) < EscapeRules.TP_HOLD_UNIT_HP
	then
		return true, "units"
	end
	return false, nil
end
-- How long ago a hit was, not counting a Phase Shift that started after it (#191). Inside the shift nothing can hit
-- her, so a plain "hit in the last 1.5s" is false exactly when the shift ends and the TP rule looks again (games 073
-- and 074: both TPs came the think after a full shift). hitAt: the last hit (nil: none); shiftAt / shiftEnd: the
-- last shift's order time and its end (nil: no shift). The shift counts when it started at most TP_HOLD_HIT_AGE
-- after the hit, and for a hit stamped inside the shift (the stamp runs every think and the damage read looks 0.5s
-- back, so it can land after the shift order): then the age starts at the shift's end. Returns the age in seconds,
-- or nil.
function EscapeRules.HitAge(now, hitAt, shiftAt, shiftEnd)
	if hitAt == nil then
		return nil
	end
	if shiftAt ~= nil and shiftEnd ~= nil and hitAt <= shiftEnd and shiftAt - hitAt <= EscapeRules.TP_HOLD_HIT_AGE then
		return math.max(0, shiftAt - hitAt) + math.max(0, now - math.max(shiftEnd, hitAt))
	end
	return now - hitAt
end

-- Phase Shift at low HP while being hit (#36, game 067, 42:07-42:16: Tombstone zombies held her at 1-6% HP for 9s
-- with Phase Shift ready; every Phase rule reacted to heroes or projectiles). Under LOW_HP_PHASE and being hit:
-- "low-hp-units" when a creep hit her in the last second or a unit is attacking her, "low-hp-hit" when only her HP
-- is falling (hpLoss: the drop over the last second, a share of max HP; any source, a single hero too). Game 068:
-- the HP clause fired on hero damage only at t=2656 and t=2666 (one enemy near, so the outnumbered rule could not
-- fire); both shifts held 2.5s and she lived. It is kept, under its own name. nil: no low-HP shift.
EscapeRules.LOW_HP_PHASE = 0.2
EscapeRules.LOW_HP_LOSS = 0.02
function EscapeRules.LowHpPhase(hp, hpLoss, hitByCreep, attackers)
	if hp >= EscapeRules.LOW_HP_PHASE then
		return nil
	end
	if hitByCreep == true or (attackers or 0) >= 1 then
		return "low-hp-units"
	end
	if (hpLoss or 0) >= EscapeRules.LOW_HP_LOSS then
		return "low-hp-hit"
	end
	return nil
end
function EscapeRules.IsLowHpWhy(why)
	return why == "low-hp-units" or why == "low-hp-hit" or why == "low-hp-cornered"
end
-- The outnumbered shift (2+ enemy heroes within 800, more than her side, a hero hit her in the last 1.5s) only when it
-- is needed (#36, game 242): at t=746 it went out at 92% HP (hp 0.97 -> 0.92 that second), so Phase Shift was on
-- cooldown when Keeper of the Light's Illuminate took her 0.84 -> 0.36 four seconds later, and she died at t=758.
-- Game 234, t=1272 and t=1492: the same rule at 0.77 and 0.75 HP. Now only under OUTNUMBERED_PHASE_HP ("hero-hurt")
-- or with a burst on her ("hero-burst": ttd, her HP over the drop of the last second, at most OUTNUMBERED_BURST_TTD;
-- nil: not losing HP). nil: keep the shift.
EscapeRules.OUTNUMBERED_PHASE_HP = 0.6
EscapeRules.OUTNUMBERED_BURST_TTD = 3.0
function EscapeRules.OutnumberedPhase(hp, ttd)
	if (hp or 1) < EscapeRules.OUTNUMBERED_PHASE_HP then
		return "hero-hurt"
	end
	if ttd ~= nil and ttd <= EscapeRules.OUTNUMBERED_BURST_TTD then
		return "hero-burst"
	end
	return nil
end
-- The cornered shift (#36, game 242, t=755-758): at 17-19% HP with Death Prophet near and Phase Shift ready no rule
-- fired, and she died at t=758 (`[SHy-CORNERED] t=755 ttd=0.56`). Under CORNERED_PHASE_HP, a visible enemy hero within
-- his attack range + CORNERED_REACH_PAD of her (heroInReach), and dead within CORNERED_PHASE_TTD at the fastest HP loss
-- of the last second (the CORNERED line's ttd; nil: not losing HP, no shift): "low-hp-cornered", an escape shift like
-- the other low-HP ones (IsLowHpWhy). "slow": the HP and the hero are there but she is not dying that fast (logged
-- as a skip, so a game shows how often she sits low next to a hero with flat HP). nil otherwise.
EscapeRules.CORNERED_PHASE_HP = 0.35
EscapeRules.CORNERED_PHASE_TTD = 1.5
EscapeRules.CORNERED_REACH_PAD = 200
function EscapeRules.CorneredPhase(hp, ttd, heroInReach)
	if (hp or 1) >= EscapeRules.CORNERED_PHASE_HP or heroInReach ~= true then
		return nil
	end
	if ttd ~= nil and ttd < EscapeRules.CORNERED_PHASE_TTD then
		return "low-hp-cornered"
	end
	return "slow"
end

-- How long a Phase Shift waits for the outpost hold (the mode whose Think gives no order, so the shift's channel is
-- not replaced by a move) before it goes out anyway. A dodge can't wait (0.2s; a close one casts at once,
-- PhaseDodgeNow). A low-HP shift waits only 0.2s while Valve's retreat mode is active from the start of the wait to
-- the cast (game 068: t=810 and t=1204 held the full shift from mode 4); anywhere else it takes the hold first
-- (game 068, t=3499: the 0.2s cast went out in defend mode 12 before the hold, broke after 0.13s, dead at 3501).
-- Every other shift waits up to 0.4s.
EscapeRules.PHASE_WAIT_DODGE = 0.2
EscapeRules.PHASE_WAIT_HOLD = 0.4
function EscapeRules.PhaseMaxWait(why, retreatModeThroughout)
	why = tostring(why)
	if string.sub(why, 1, 5) == "dodge" then
		return EscapeRules.PHASE_WAIT_DODGE
	end
	if EscapeRules.IsLowHpWhy(why) and retreatModeThroughout == true then
		return EscapeRules.PHASE_WAIT_DODGE
	end
	return EscapeRules.PHASE_WAIT_HOLD
end
-- Is a wait (age: seconds since it started) still the one for this cast? A wait is kept for its cap + 0.3s; an
-- older one is from an earlier decision and its fields (escape, Orb first) must not be read (game 068, t=2453: a
-- close dodge cast with waited=3.77, from a retreat wait that never cast). nil age: no wait.
function EscapeRules.PhaseWantFresh(age, maxWait)
	return age ~= nil and age <= (maxWait or EscapeRules.PHASE_WAIT_HOLD) + 0.3
end

-- An escape shift: one she uses to get away, not a dodge in a fight she stays in. Low-HP, Siphon and Roshan shifts
-- always; any other non-dodge shift when she was retreating as the wait started (Valve's retreat mode or a hard
-- retreat) or is under ESCAPE_HP. Game 068: 7 of her 10 deaths came 1-3s after a shift in place (t=2079, 2193,
-- 2330, 2458, 2684, 2791, 3383), with no Orb out to Jaunt to when it ended.
EscapeRules.ESCAPE_HP = 0.5
function EscapeRules.IsEscapeShift(why, retreating, hp)
	why = tostring(why)
	if string.sub(why, 1, 5) == "dodge" then
		return false
	end
	if EscapeRules.IsLowHpWhy(why) or why == "siphon" or why == "roshan" then
		return true
	end
	return retreating == true or (hp or 1) < EscapeRules.ESCAPE_HP
end
-- A Phase Shift taken while her own Orb is already flying, her HP is falling and the enemies are at
-- least one more than the allies (allies includes her) is an escape shift too, so the phase-end Jaunt
-- is checked, including when=orb-end. The Orb flies max_distance / orb_speed = 1950 / 750 = 2.6s
-- (datafeed hero 13, fetched 2026-11-28: orb_speed 750, max_distance 1950, cast range 1950). hpLoss:
-- the drop over the last second, a share of max HP; falling means at least LOW_HP_LOSS.
function EscapeRules.OrbFlightEscapeShift(orbInFlight, hpLoss, enemies, allies)
	if orbInFlight ~= true or (hpLoss or 0) < EscapeRules.LOW_HP_LOSS then
		return false
	end
	return (enemies or 0) >= (allies or 0) + 1
end

-- Throw the Orb toward the escape point first, during the wait for the hold (dead time), so she can Jaunt to it as
-- the shift ends: an escape shift, the Orb ready, Jaunt usable (not rooted: Jaunt is ROOT_DISABLES, game files) and
-- no Orb already out. Game 068, t=2326-2330: a shift in place, the Orb only after it ended, dead at 2330.
-- Not when she is dying faster than the Orb can leave (ttd: her HP over the fastest loss of the last second, the
-- CORNERED read; nil: not losing HP): under PHASE_FIRST_TTD the shift goes first ("urgent") and the Orb is thrown
-- from the shift's end (ORB_EXIT_BEFORE_END). Game files 2026-12-11 (npc_dota_hero_puck.txt): Illusory Orb's
-- AbilityCastPoint is 0.1 and Phase Shift's 0.01, but the shift order waits until the Orb has left (up to its cast
-- point + 0.3 for the turn), counted from the same start as the hold wait (PhaseMaxWait, 0.2 or 0.4s): the Orb adds
-- up to 0.3s when the hold comes early, and an Orb that never leaves holds the shift for the whole 0.4s. Headless
-- games 288 and 289 (#36): ttd=0.40 (t=1588), 0.34 (t=2835) and 0.64 (t=2858), the Orb thrown first, dead within 1s
-- with no shift.
-- Returns "thrown" or why not: urgent | rooted | orb-out | orb-down | jaunt-down | - (not an escape shift).
EscapeRules.PHASE_FIRST_TTD = 1.0
function EscapeRules.PhaseOrbFirstWhy(escapeShift, orbReady, jauntReady, rooted, orbOut, ttd)
	if escapeShift ~= true then
		return "-"
	end
	if ttd ~= nil and ttd < EscapeRules.PHASE_FIRST_TTD then
		return "urgent"
	end
	if rooted == true then
		return "rooted"
	end
	if orbOut == true then
		return "orb-out"
	end
	if orbReady ~= true then
		return "orb-down"
	end
	if jauntReady ~= true then
		return "jaunt-down"
	end
	return "thrown"
end
function EscapeRules.PhaseOrbFirst(escapeShift, orbReady, jauntReady, rooted, orbOut, ttd)
	return EscapeRules.PhaseOrbFirstWhy(escapeShift, orbReady, jauntReady, rooted, orbOut, ttd) == "thrown"
end

-- The team Jaunt (she goes on someone, her target is out of her range next to her Orb, 2+ allies near the Orb) is
-- not taken to an Orb inside an enemy tower's reach (its attack range plus both hulls, as in push.lua's TowerReach)
-- while the tower is Glyphed ("glyph": her allies wait the Glyph out, so she lands alone under it) or nothing of
-- ours is under it for the tower to hit ("untanked": no allied lane creep within its reach, and its attack target is
-- not one of our units). Headless game 291, t=2316-2318: a push Orb from -2474,-2267 to -3445,-2964 into Radiant's mid
-- T2 (reach 868) while it was Glyphed (glyph-wait left=6.9, her allies waiting at its edge); she Jaunted 826 -> 175
-- from the tower and died to Sniper, Magnus and Io. orbToTower nil: no enemy tower near the Orb.
function EscapeRules.TeamJauntTowerBlock(orbToTower, reach, glyphed, alliedCreeps, tankingAlly)
	if orbToTower == nil or reach == nil or orbToTower > reach then
		return nil
	end
	if glyphed == true then
		return "glyph"
	end
	if (alliedCreeps or 0) <= 0 and tankingAlly ~= true then
		return "untanked"
	end
	return nil
end
-- The team Jaunt's enemy count (#36, game 344 fix; maintainer decision 2027-01-01: "the team Jaunt counts the enemies
-- at the landing within 1200 (the retreat's count), last-seen heroes included, not 700"). 4 of 14 team Jaunts came 2-8 s
-- before her death with enemies=1-2 inside 700 of the Orb and 4 inside 1200 of her a second later (t=1051, t=2090,
-- t=2971). The allies are still counted within 700 of the Orb; the enemies within TEAM_JAUNT_ENEMY_RADIUS of it, seen
-- or last seen (the larger count, not the sum). Returns "outnumbered" when her allies there are fewer, else nil.
EscapeRules.TEAM_JAUNT_ENEMY_RADIUS = 1200
function EscapeRules.TeamJauntCountBlock(allies, enemiesWide)
	if (allies or 0) < (enemiesWide or 0) then
		return "outnumbered"
	end
	return nil
end

-- What came of a low-HP Phase Shift decision (EscapeRules.IsLowHpWhy), for the [SHy-PUCK] phase low-hp-outcome line:
-- "shift" once the shift started (EscapeRules.PhaseOrderStarted), "dead" when she died first, "no-shift" when
-- LOW_HP_OUTCOME_AFTER passed with neither (the line's last= names what held the shift on her last think), nil while
-- still open. Headless 288/289 (#36): 5 of 14 cornered decisions had no cast line after them, and the log did not say
-- why. LOW_HP_OUTCOME_AFTER covers the Orb-first and hold waits (0.4s, from one start) and the order check (0.15s).
EscapeRules.LOW_HP_OUTCOME_AFTER = 1.5
EscapeRules.LOW_HP_OUTCOME_LOG_EVERY = 3
function EscapeRules.LowHpPhaseOutcome(age, started, died)
	if started == true then
		return "shift"
	end
	if died == true then
		return "dead"
	end
	if (age or 0) >= EscapeRules.LOW_HP_OUTCOME_AFTER then
		return "no-shift"
	end
	return nil
end

-- When to Jaunt to the Orb out of an escape shift. "early": once the shift has covered the damage on the way, after
-- EARLY_JAUNT_AFTER, or from EARLY_JAUNT_MIN when no stun or projectile is due at her (threatDue false); the Jaunt
-- ends the shift but gets her out sooner, and the spot must pass ExitJauntOk. "end": the shift's last
-- JAUNT_BEFORE_END seconds. "orb-end": before the Orb ends; it flies max_distance / orb_speed (1950 / 750 = 2.6s,
-- datafeed hero 13), less than a rank 3-4 shift (2.5 / 3.25s). sinceOrb / orbFlight nil: Orb time unknown.
-- Returns now, when ("early" | "end" | "orb-end" | nil).
EscapeRules.JAUNT_BEFORE_END = 0.2
EscapeRules.JAUNT_ORB_MARGIN = 0.3
EscapeRules.EARLY_JAUNT_MIN = 0.15
EscapeRules.EARLY_JAUNT_AFTER = 0.5
-- With no Orb out at an escape shift's end, the Orb ready again is thrown home in the shift's last 0.15s (its cast
-- point 0.1, datafeed hero 13, ends about with the shift).
EscapeRules.ORB_EXIT_BEFORE_END = 0.15
function EscapeRules.ShiftJauntNow(sinceOrder, duration, sinceOrb, orbFlight, threatDue)
	if sinceOrder >= duration - EscapeRules.JAUNT_BEFORE_END then
		return true, "end"
	end
	if sinceOrb ~= nil and orbFlight ~= nil and sinceOrb >= orbFlight - EscapeRules.JAUNT_ORB_MARGIN then
		return true, "orb-end"
	end
	if
		sinceOrder >= EscapeRules.EARLY_JAUNT_AFTER
		or sinceOrder >= EscapeRules.EARLY_JAUNT_MIN and threatDue ~= true
	then
		return true, "early"
	end
	return false, nil
end

-- No offensive Waning Rift (the "group" and "target" jumps into enemies) when she is under ESCAPE_HP with an enemy
-- hero near, or the enemy heroes outnumber her side (allies counts her), at any time; and for RIFT_BLOCK seconds
-- after an escape shift ends. Game 068: t=2329 (escape shift, Rift why=group, dead at 2330), t=2456 (2 enemies near
-- and no ally), t=2788 (26% HP, Rift why=target). Game 069: group / target Rifts outside the 2s block at about
-- 50-70% HP into 2-4 heroes (t=909, 2091, 2255). sinceEnd nil: no shift yet. Returns blocked, why
-- ("hurt" | "outnumbered" | "after-shift" | nil).
EscapeRules.RIFT_BLOCK = 2.0
function EscapeRules.OffensiveRiftBlocked(sinceEnd, escapeShift, hp, enemies, allies)
	enemies = enemies or 0
	if (hp or 1) < EscapeRules.ESCAPE_HP and enemies >= 1 then
		return true, "hurt"
	end
	if enemies > (allies or 0) then
		return true, "outnumbered"
	end
	if escapeShift == true and sinceEnd ~= nil and sinceEnd >= 0 and sinceEnd <= EscapeRules.RIFT_BLOCK then
		return true, "after-shift"
	end
	return false, nil
end

-- The Orb stays for the escape (Orb + Jaunt) under ESCAPE_HP with an enemy hero within KEEP_ORB_RANGE: no kill,
-- fight, push, farm or lane Orb then, only the escape Orbs (#36, game 069: at 6 of 6 escape shifts the Orb was
-- already out as a fight Orb or on cooldown, so no Orb was there to Jaunt to).
EscapeRules.KEEP_ORB_RANGE = 1200
function EscapeRules.KeepOrbForEscape(hp, enemiesNear)
	return (hp or 1) < EscapeRules.ESCAPE_HP and (enemiesNear or 0) >= 1
end
-- Keep one escape when she is alone against a crowd (game 092, 10:36-10:41: a target Rift, a Dream Coil
-- and a damage Orb, then a dodge shift, and nothing left to leave with). 3+ enemy heroes within
-- SAVE_ESCAPE_RANGE and no ally there (alliesNear includes her, so 1 means she is alone). A damage Orb
-- whose point is closer to home than she is still goes: that Orb is also the way out. Escape Orbs are not
-- damage Orbs. A target Rift needs no rule of its own: OffensiveRiftBlocked already blocks it whenever the enemy
-- heroes within 1200 outnumber her side, which 3+ against her alone always does.
-- An open escape-low Rift waits for a dodge Phase Shift (cursor review of #191): Waning Rift has a 0.1s cast point
-- and moves her at most 350 (datafeed hero 13: AbilityCastPoint 0.1, max_distance 350); whether that teleport
-- takes her out of a line stun is unverified. Phase Shift (cast point 0.01) makes her immune from harm. So the Rift
-- waits while a dodge is wanted (dodgeWantAge: seconds since the dodge want started, nil: none; fresh for
-- DODGE_WANT_FRESH, the dodge's own expiry), or while a skillshot the shift answers lands within the Rift's cast
-- point plus LOW_RIFT_DODGE_SLACK (a think and the order delay; a judgement value) and Phase Shift is ready.
EscapeRules.LOW_RIFT_DODGE_SLACK = 0.3
EscapeRules.DODGE_WANT_FRESH = 0.6
function EscapeRules.LowRiftYieldsToDodge(dodgeWantAge, threatTti, phaseReady, riftCastPoint)
	if dodgeWantAge ~= nil and dodgeWantAge >= 0 and dodgeWantAge <= EscapeRules.DODGE_WANT_FRESH then
		return true
	end
	return phaseReady == true
		and threatTti ~= nil
		and threatTti <= (riftCastPoint or 0.1) + EscapeRules.LOW_RIFT_DODGE_SLACK
end
EscapeRules.SAVE_ESCAPE_ENEMIES = 3
EscapeRules.SAVE_ESCAPE_RANGE = 1200
function EscapeRules.SaveOneEscape(enemiesNear, alliesNear)
	return (enemiesNear or 0) >= EscapeRules.SAVE_ESCAPE_ENEMIES and alliesNear ~= nil and alliesNear <= 1
end
function EscapeRules.DamageOrbBlocked(saveEscape, towardHome)
	return saveEscape == true and towardHome ~= true
end

-- How far the Orb must be for an exit Jaunt: what it can have reached. EXIT_PATH_SHARE of the path it has flown
-- (orb_speed x time since it left; the curve makes the straight line shorter than the path), capped at
-- EXIT_JAUNT_MIN and at least EXIT_JAUNT_FLOOR. A fixed 900 could never pass at Phase Shift rank 1: an Orb thrown
-- with the shift has flown about 750 x 1.05 = 790 of path when the 1.0s shift ends (datafeed hero 13: orb_speed 750,
-- Phase Shift 1 / 1.75 / 2.5 / 3.25s). pathFlown nil (Orb time unknown): EXIT_JAUNT_MIN.
EscapeRules.EXIT_JAUNT_MIN = 900
EscapeRules.EXIT_JAUNT_FLOOR = 400
EscapeRules.EXIT_PATH_SHARE = 0.75
function EscapeRules.ExitJauntNeed(pathFlown)
	if pathFlown == nil then
		return EscapeRules.EXIT_JAUNT_MIN
	end
	return math.max(
		EscapeRules.EXIT_JAUNT_FLOOR,
		math.min(EscapeRules.EXIT_JAUNT_MIN, EscapeRules.EXIT_PATH_SHARE * pathFlown)
	)
end
-- An exit Jaunt goes to an Orb on the escape side, at least `need` away (ExitJauntNeed), with fewer enemy heroes
-- within 700 of it than within 700 of her, and a real gain against the nearest enemy hero: the Orb is at least
-- EXIT_GAIN farther from that hero than she is, and outside its attack range + EXIT_RANGE_MARGIN (#36, game 069
-- t=2547: a Jaunt to an Orb 532 away, 282 closer to home, Io 320 -> 628 away, dead 2s later). meToEnemy /
-- orbToEnemy / enemyRange nil: no enemy hero near, no gain test. Returns ok, why ("wrong-side" | "near" | "crowded"
-- | "no-gain" | "in-range" | nil), gain (orbToEnemy - meToEnemy, or nil).
EscapeRules.EXIT_GAIN = 400
EscapeRules.EXIT_RANGE_MARGIN = 200
function EscapeRules.ExitJauntOk(dist, need, escapeSide, enemiesAtOrb, enemiesHere, meToEnemy, orbToEnemy, enemyRange)
	local gain = meToEnemy ~= nil and orbToEnemy ~= nil and orbToEnemy - meToEnemy or nil
	if escapeSide ~= true then
		return false, "wrong-side", gain
	end
	if (dist or 0) < (need or EscapeRules.EXIT_JAUNT_MIN) then
		return false, "near", gain
	end
	if (enemiesAtOrb or 0) >= math.max(1, enemiesHere or 0) then
		return false, "crowded", gain
	end
	if gain ~= nil then
		if gain < EscapeRules.EXIT_GAIN then
			return false, "no-gain", gain
		end
		if orbToEnemy < (enemyRange or 0) + EscapeRules.EXIT_RANGE_MARGIN then
			return false, "in-range", gain
		end
	end
	return true, nil, gain
end

-- A dodge Phase Shift goes out in the same think when the outpost hold is the active mode (held), or when the hit is
-- due in under PHASE_LAST_CALL (no time left to wait). Otherwise it waits a think for the hold, which was asked for
-- when the stun was first seen (X.AskDodgeHold). Game 069, t=761 (tti 0.20) and t=830 (tti 0.30): cast at once in
-- attack mode, the hold not up (hold-left after=0.03 mode=2 hold-desire=0.00), the shift broke at 0.10s and Impale
-- landed. PHASE_LAST_CALL: the dodge's reaction time 0.11 (DodgeRules.LATENCY 0.1 + cast point 0.01, datafeed hero 13)
-- plus about three frames. tti nil (unknown): keep the wait.
EscapeRules.PHASE_NOW_TTI = 0.35
EscapeRules.PHASE_LAST_CALL = 0.22
function EscapeRules.PhaseDodgeNow(tti, held)
	if tti == nil or tti >= EscapeRules.PHASE_NOW_TTI then
		return false
	end
	return held == true or tti < EscapeRules.PHASE_LAST_CALL
end
-- Ask for the outpost hold before a dodge: an enemy hero is casting a linear stun at her (its cast point, Impale
-- 0.3s, datafeed hero 88), or a linear stun is flying at her with tti under DODGE_HOLD_TTI. The hold then has time
-- to be the active mode when the dodge casts.
EscapeRules.DODGE_HOLD_TTI = 1.0
function EscapeRules.AskDodgeHold(castingAtHer, tti)
	return castingAtHer == true or (tti ~= nil and tti < EscapeRules.DODGE_HOLD_TTI)
end
-- The linear spells (DodgeRules.LINEAR why=) whose dodge asks for the hold first: stuns, and Pudge's Meat Hook (why=hook,
-- a pull into his team). Game 215: t=4897 and t=4960, two hook dodges cast at once with no hold asked (asked=-1.00),
-- broken after 0.03-0.07s in farm and attack mode; only why=stun asked before.
EscapeRules.HOLD_ASK_KINDS = { stun = true, hook = true }
function EscapeRules.AsksDodgeHold(why)
	return EscapeRules.HOLD_ASK_KINDS[why] == true
end
-- How long one think of a wait keeps the hold asked for: past the next desire read (about every 0.33s, game 085
-- [SHy-PERFSUM]: 961 outpost.GetDesire calls in 300s).
EscapeRules.PHASE_WANT_ASK = 0.5
-- Read a Phase Shift wait's retreat reasons (Blink on its damage lockout, her own Orb within 300) under the hold it
-- asked for too, once that hold is the active mode (game 215: t=3366, 3871, 4974). The reasons are checked again.
-- A why=hero shift wanted in Valve's retreat mode (her own Orb within 300, or Blink on its damage lockout) reads
-- Fu.IsRetreating, which only Valve's retreat mode makes true. The hold took the frame, the reason went off, nothing
-- cast; the ask ran out, the retreat mode came back and the wait's timeout cast the shift there (waited=0.57-0.67,
-- via=timeout), which the retreat Think broke after 0.03-0.10s. A dodge or low-HP want reads the threat or her HP,
-- not the mode, so it needs no keeping.
function EscapeRules.KeepPhaseWant(wantWhy, wantMode, retreatMode, fresh, holdActive)
	return fresh == true and holdActive == true and tostring(wantWhy) == "hero" and wantMode == retreatMode
end
-- Did the Phase Shift order start? Its cooldown runs from the cast (cast point 0.01, datafeed hero 13), and she is
-- invulnerable or channelling inside it. Game 215, t=3695: the dodge printed result=cast at the order, but 0.3s later
-- cd=0.0 invuln=false with Riki's Smoke Screen on her (it silenced her after the order), and she died 4s later.
EscapeRules.PHASE_CONFIRM_AFTER = 0.15
function EscapeRules.PhaseOrderStarted(cooldownLeft, invulnerable, shifted)
	return (cooldownLeft or 0) > 0 or invulnerable == true or shifted == true
end
-- Why an order that did not start failed: silenced, stunned, hexed or other (replaced by another order).
function EscapeRules.PhaseOrderFailWhy(silenced, stunned, hexed)
	if silenced == true then
		return "silenced"
	end
	if stunned == true then
		return "stunned"
	end
	if hexed == true then
		return "hexed"
	end
	return "other"
end
-- cast: the order went out before the hit time (or the time was unknown); late: after it. Printed once the order is
-- seen to start (EscapeRules.PhaseOrderStarted); an order that did not start prints result=failed.
function EscapeRules.PhaseDodgeResult(waited, tti)
	if tti == nil or waited < tti then
		return "cast"
	end
	return "late"
end

-- Sniper's Assassinate on her (game 213, PR #191): Phase Shift is kept for the shot only while she lives until it
-- lands. Game data (local/game-data/2026-12-11, npc_dota_hero_sniper.txt, sniper_assassinate): AbilityCastPoint 2
-- (scepter_cast_point 0.5, read as the cast point with the scepter: unverified whether it replaces the 2 or is taken
-- off it), projectile_speed 2500, AbilityCastRange 3000 + AbilityCastRangeBuffer 600 (the farthest
-- Sniper she can't see). Game 213, t=776: Sniper's own line said dist=2965 delay=3.19 (2 + 2965 / 2500); she was at
-- 16% HP losing 16% a second, held the Phase Shift for the shot and died at t=778, before it landed.
EscapeRules.ASSASSINATE_CAST_POINT = 2.0
EscapeRules.ASSASSINATE_SCEPTER_CAST_POINT = 0.5
EscapeRules.ASSASSINATE_SPEED = 2500
EscapeRules.ASSASSINATE_UNSEEN_DIST = 3000 + 600
-- She must live this much longer than the shot's time left for the hold (a hit or two of the HP loss estimate).
EscapeRules.ASSASSINATE_HOLD_MARGIN = 0.5
-- The hold stays this long after the shot's estimated landing (Puck walking away makes the flight longer).
EscapeRules.ASSASSINATE_HOLD_GRACE = 0.5
-- Seconds until the shot lands: elapsed since the mark appeared on her, the cast point, Sniper's distance (nil: not
-- seen, ASSASSINATE_UNSEEN_DIST) and the projectile speed. Below 0 once it should have landed (by that much).
function EscapeRules.AssassinateShotLeft(elapsed, castPoint, dist, speed)
	castPoint = castPoint or EscapeRules.ASSASSINATE_CAST_POINT
	speed = (speed ~= nil and speed > 0) and speed or EscapeRules.ASSASSINATE_SPEED
	return castPoint + (dist or EscapeRules.ASSASSINATE_UNSEEN_DIST) / speed - math.max(0, elapsed or 0)
end
-- Hold the Phase Shift for the shot? hp: her HP share; loss: the share lost over the last second (a rate per
-- second); left: AssassinateShotLeft (below 0 after the landing). Returns hold, why, ttd:
-- why "survives" (hold), "dies-first" (she dies before the shot lands: let the other shift go), "landed" (the shot
-- should have landed ASSASSINATE_HOLD_GRACE ago). ttd: seconds to die at that loss (math.huge with no loss).
function EscapeRules.HoldPhaseForShot(hp, loss, left)
	local ttd = (loss or 0) > 0 and (hp or 0) / loss or math.huge
	if left ~= nil and left + EscapeRules.ASSASSINATE_HOLD_GRACE <= 0 then
		return false, "landed", ttd
	end
	if ttd <= math.max(0, left or 0) + EscapeRules.ASSASSINATE_HOLD_MARGIN then
		return false, "dies-first", ttd
	end
	return true, "survives", ttd
end
-- The timed Assassinate shift (game 216, t=880-882): the hold said left=1.97 with Sniper at 423, so the shot flew
-- 423 / 2500 = 0.17s, and the projectile dodge (seen in flight) first saw it at tti=0.06, in Valve's retreat mode
-- with no hold. The mark tells when the shot lands (AssassinateShotLeft), so the shift goes by that time instead:
-- "cast" once left is ASSASSINATE_SHIFT_LEAD or less (any mode), or PHASE_NOW_TTI or less with the outpost hold up;
-- "ask" (ask for the hold) from ASSASSINATE_ASK_AHEAD before that, about one outpost desire read (every ~0.33s);
-- nil otherwise. known: Sniper is seen (his distance is read) and the cast point is the plain 2s. With Aghanim's
-- Scepter the game files give scepter_cast_point 0.5 (npc_dota_hero_sniper.txt, 2026-12-11) without saying whether
-- it replaces the 2s or comes off it; a wrong guess would shift a second early and a rank 1 shift (1s) would end
-- before the shot, so a Scepter Sniper keeps the projectile dodge only. A shift lasts 1 / 1.75 / 2.5 / 3.25s
-- (datafeed hero 13), so a 0.25-0.35s lead is covered at every rank. Nothing once the shot should have landed
-- (ASSASSINATE_HOLD_GRACE ago).
EscapeRules.ASSASSINATE_SHIFT_LEAD = 0.25
EscapeRules.ASSASSINATE_ASK_AHEAD = 0.5
function EscapeRules.AssassinateShift(left, known, held)
	if known ~= true or left == nil or left + EscapeRules.ASSASSINATE_HOLD_GRACE <= 0 then
		return nil
	end
	if left <= EscapeRules.ASSASSINATE_SHIFT_LEAD or (held == true and left <= EscapeRules.PHASE_NOW_TTI) then
		return "cast"
	end
	if left <= EscapeRules.ASSASSINATE_SHIFT_LEAD + EscapeRules.ASSASSINATE_ASK_AHEAD then
		return "ask"
	end
	return nil
end
-- A Phase Shift order's confirm (hero_puck.lua X.ConfirmPhaseOrder) that is older than PHASE_CONFIRM_AFTER + this is
-- from before a death (her think does not run while she is dead): dropped, not read as a failed order. Game 216,
-- t=1863: the order went out, she died to Roshan in that second, and at t=1916 (respawned) the confirm printed
-- `order-failed why=other after=53.17`.
EscapeRules.PHASE_CONFIRM_STALE = 1.0
function EscapeRules.PhaseConfirmStale(age, alive)
	return alive == false or (age or 0) > EscapeRules.PHASE_CONFIRM_AFTER + EscapeRules.PHASE_CONFIRM_STALE
end
-- A Phase Shift order the difficulty wrapper refused (bots/lib/systems/difficulty_hooks.lua, #232/#234, not in every
-- build). Headless games 302 / 303 (t=3473-3474): the refused order read as `order-failed why=other`, the hold was
-- released and the next think ordered it again, three times in a second. The wrapper writes unit._ohaDiffRefused =
-- { at, name, why, episode, untilAt } inside the order call (why = reactive | cast | gate); the order and its refusal
-- share a frame. rec: that record (nil without #234); at: the order's game time. Returns the record's why, else nil.
-- The same test as the difficulty module's D.OrderRefused, inlined so it works without that module.
EscapeRules.PHASE_REFUSED_SAME_ORDER = 0.01
function EscapeRules.PhaseOrderRefused(rec, at)
	if type(rec) ~= "table" or rec.name ~= "puck_phase_shift" or type(rec.at) ~= "number" or type(at) ~= "number" then
		return nil
	end
	if math.abs(rec.at - at) > EscapeRules.PHASE_REFUSED_SAME_ORDER then
		return nil
	end
	return type(rec.why) == "string" and rec.why or "refused"
end
-- Whether a new Phase Shift decision is not ordered because the wrapper would refuse it again. refused: Puck's copy
-- of the last refusal { why, episode, untilAt, castWhy } (castWhy: the refused order's own why); roll: the danger
-- episode's reactive roll (hero_puck.lua X.DifficultyRoll: ok | fail | -); episodeId: the current episode's id; now;
-- why: the new decision's why. Returns "reactive" | "cast" | nil (order it).
-- reactive: the failed roll holds for the whole episode (D.ReactiveStep), so every reactive order of that episode is
--   refused: no new order while the roll is still fail and the episode is the refused one.
-- cast: a failed cast roll is held until untilAt (D.SKIP_HOLD), but only on the wrapper's non-reactive path. Game 302,
--   t=3383: `hero-hurt` was refused as kind=cast; under a second later `low-hp-cornered` was reactive, rolled ok and
--   shifted her at hp 0.35. So only the same why waits: a changed decision gets its own try (and waits if refused too).
function EscapeRules.PhaseRefusedSkip(refused, roll, episodeId, now, why)
	if type(refused) ~= "table" then
		return nil
	end
	if refused.why == "reactive" then
		if roll == "fail" and refused.episode ~= nil and refused.episode == episodeId then
			return "reactive"
		end
		return nil
	end
	if refused.why == "cast" then
		if
			type(refused.untilAt) == "number"
			and (now or 0) < refused.untilAt
			and tostring(why) == tostring(refused.castWhy)
		then
			return "cast"
		end
	end
	return nil
end

-- The chase Jaunt into the fog (#36; maintainer, 2026-12-23: "jaunt if the chased enemy visible in the last few
-- seconds, same rule with chasing hero into the fog. with risk of team kiting luring puck"). Live game 236, 14:00:
-- she threw the Orb at Keeper of the Light at 11% HP, Keeper stepped into the fog while it flew, and the only chase
-- Jaunt (attack mode, target in sight) was never asked. Keeper lived.
-- The chase-into-fog rule is the attack mode's (bots/lib/systems/override_generic/mode_attack_generic.lua, the
-- `#enemiesNearby == 0` block): the target out of sight for more than 0.5 s and less than 5 s, kept as a chase.
-- FOG_CHASE_VISIBLE / FOG_CHASE_SEEN are those two numbers. A target still in sight is the old chase Jaunt's.
-- Where he is: his last-seen spot moved on along his last velocity in sight for at most the time unseen, capped at
-- KiteRules.CHASE_HORIZON (1 s: GetExtrapolatedLocation over seconds goes wrong, game 064). FogChaseSpot.
EscapeRules.FOG_CHASE_VISIBLE = 0.5
EscapeRules.FOG_CHASE_SEEN = 5.0
EscapeRules.FOG_CHASE_LEAD = 1.0
function EscapeRules.FogChaseSpot(x, y, vx, vy, sinceSeen)
	local lead = math.max(0, math.min(sinceSeen or 0, EscapeRules.FOG_CHASE_LEAD))
	return x + (vx or 0) * lead, y + (vy or 0) * lead
end
-- Whether to Jaunt to the chase Orb now. c (plain numbers and flags):
--   sinceSeen   seconds since the target was in sight (GetHeroLastSeenInfo)
--   orbToSpot   the Orb's distance to his spot (FogChaseSpot); prevOrbToSpot the same one read earlier (nil: none)
--   herToSpot   her distance to that spot
--   land        how close the Orb must come: her attack range x 1.15, the old chase Jaunt's test
--   ending      the Orb is in its last moments (it vanishes before it passes him)
--   hp          her HP ratio; outnumbered (KiteRules.ChaseOutnumbered at the Orb), tower (an enemy tower at the Orb)
--   rooted, escaping (a retreat or an escape shift), saveEscape (EscapeRules.SaveOneEscape)
-- The Jaunt goes at the Orb's closest pass: within `land`, and no longer getting closer (or ending, or within half of
-- `land`). The lure checks (the maintainer's "risk of team kiting luring puck") are the ones the chase rules already
-- use: not outnumbered where she lands (KiteRules.ChaseOutnumbered, the chase step's gate, #72), no enemy tower
-- there (the old chase Jaunt's 700), and the Orb kept for her own escape under ESCAPE_HP (KeepOrbForEscape).
-- The fight must still be on (game 344 fix; maintainer decision 2027-01-01): c.fight is EscapeRules.FogChaseFight's
-- answer, nil gives "fight-off". It is read after the Orb's pass checks, so a fight-off skip line names a Jaunt that
-- would otherwise have gone.
-- Returns ok, why: "visible" | "seen-long" | "rooted" | "escaping" | "save-escape" | "self-hp" | "far" | "no-gain" |
-- "closing" | "fight-off" | "outnumbered" | "tower" | nil. FOG_CHASE_GAIN: she must land at least this much closer to
-- him than she stands (the exit Jaunt's EXIT_GAIN), and he must be out of her reach now (herToSpot > land).
EscapeRules.FOG_CHASE_GAIN = EscapeRules.EXIT_GAIN
-- Is the fight the chase Orb was cast for still on (#36, game 344 t=573-577)? Primal Beast read `duel-take
-- why=team-wins target=wisp`, Io stepped back into the fog, Primal Beast left the fight (`duel-gap why=none-near`, then
-- retreat and lane), and Puck still Jaunted to the Orb at Io (`jaunt why=fog-chase hpAtOrb=1.00 allies=2`), landed
-- alone, lost the duel (`duel-lane-stay toKill=18.7 toDie=15.1`) and did not hit him. Maintainer decision 2027-01-01:
-- the Jaunt needs her duel read on the chased hero to say take (takeHeld: her held take on that hero is still on,
-- DuelRules.HeldTake), or that hero under FOG_CHASE_LOW_HP (targetHp: his HP when last in sight; game 236's Keeper of
-- the Light was at 11%). Returns "take" | "hp" | nil (the fight is off).
EscapeRules.FOG_CHASE_LOW_HP = 0.5
function EscapeRules.FogChaseFight(takeHeld, targetHp)
	if takeHeld then
		return "take"
	end
	if targetHp ~= nil and targetHp < EscapeRules.FOG_CHASE_LOW_HP then
		return "hp"
	end
	return nil
end
-- An ally counts toward the landing's numbers only while he is on that fight (same decision): in the attack mode, or
-- with his own held take on the chased hero while not retreating. Game 344 t=576: Primal Beast's take on Io was still
-- held (cleared at t=579) but he was in the retreat mode since t=574, so he was not on it. Standing near the Orb is not
-- enough.
function EscapeRules.FogChaseAllyOn(attackMode, takeHeld, retreating)
	if attackMode then
		return true
	end
	return takeHeld == true and not retreating
end
function EscapeRules.FogChaseJaunt(c)
	local since = c.sinceSeen or 99
	if since <= EscapeRules.FOG_CHASE_VISIBLE then
		return false, "visible"
	end
	if since >= EscapeRules.FOG_CHASE_SEEN then
		return false, "seen-long"
	end
	if c.rooted then
		return false, "rooted"
	end
	if c.escaping then
		return false, "escaping"
	end
	if c.saveEscape then
		return false, "save-escape"
	end
	if (c.hp or 1) < EscapeRules.ESCAPE_HP then
		return false, "self-hp"
	end
	local land = c.land or 0
	local orbToSpot = c.orbToSpot or 99999
	if orbToSpot > land then
		return false, "far"
	end
	if (c.herToSpot or 0) <= land or (c.herToSpot or 0) - orbToSpot < EscapeRules.FOG_CHASE_GAIN then
		return false, "no-gain"
	end
	local closing = c.prevOrbToSpot ~= nil and orbToSpot < c.prevOrbToSpot
	if closing and not c.ending and orbToSpot > land * 0.5 then
		return false, "closing"
	end
	if c.fight == nil then
		return false, "fight-off"
	end
	if c.outnumbered then
		return false, "outnumbered"
	end
	if c.tower then
		return false, "tower"
	end
	return true, nil
end

return EscapeRules
