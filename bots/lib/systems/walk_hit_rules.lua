-- Passing hits while walking (#392, maintainer, live game 122: "can she attack kiting (attack then walk while waiting
-- for next attack backswing) while walking to the shrine? it applies to all heroes"). Pure rules for
-- bots/lib/systems/walk_hit.lua: which walks may take a hit, the target in front of the walk, the hold from the attack
-- order to the attack point, and the trip deadlines that forbid a hit. tests/test_walk_hit_rules.lua.
local Rules = {}

-- Modes that walk somewhere and whose Think honours the walk-hit hold (OhaCastGuard, or the check at the top of the
-- wisdom shrine and lotus pool Thinks). Names as RoamStats.ModeName. Not laning (its own last-hit and creep-aggro
-- rules), retreat, evasive, attack (it hits on its own), Roshan, outpost.
Rules.MODES = {
	rune = true,
	wisdom_shrine = true,
	lotus_pool = true,
	ward = true,
	assemble = true,
	secret_shop = true,
	farm = true,
	team_roam = true,
	defend_tower_top = true,
	defend_tower_mid = true,
	defend_tower_bot = true,
	push_tower_top = true,
	push_tower_mid = true,
	push_tower_bot = true,
}

-- The target lies within this angle of the walk direction, so the turn is short.
Rules.MAX_TURN = 60
-- Attack range at or under this: a melee hero.
Rules.MELEE_RANGE = 300
-- A melee hero's target is at most this far off the walk line.
Rules.MELEE_OFF_PATH = 100
-- No hit with a visible enemy hero this close (a stop next to an enemy hero; #190's path-fight uses the same 1200).
Rules.HERO_RADIUS = 1200
-- No hit on a creep, or from a spot, within an enemy tower's attack range (700, as LaneTowerRules.TOWER_RANGE) plus
-- this slack for the hull sizes.
Rules.TOWER_RANGE = 700
Rules.TOWER_SLACK = 150
-- Walking: the bot moved at least this fast over the last location samples (units per second).
Rules.MIN_SPEED = 150
-- The hold ends this long after the wind-up should have ended (the turn, a late order), at most HOLD_MAX.
Rules.HOLD_SLACK = 0.35
Rules.HOLD_MAX = 1.0
-- After a hold that ended without a hit (cap, chase), no new walk-hit for this long: no order / cap / order loop.
Rules.RETRY_COOLDOWN = 1.5
-- A deadline needs this much spare time on top of the hit's cost (seconds).
Rules.DEADLINE_MARGIN = 1.5
-- Rune trips: our rune mode times its spawns on a 120 s grid (mode_rune_generic.lua, `now % 120`). No hit in the last
-- RUNE_LEAD seconds before a spawn or the first RUNE_AFTER seconds after it (the race for the rune).
Rules.RUNE_INTERVAL = 120
Rules.RUNE_LEAD = 20
Rules.RUNE_AFTER = 10
-- Defend: no hit when the defended tower is being hit and the bot is this many seconds of walk from it.
Rules.DEFEND_ETA = 5

-- Why the bot cannot take a passing hit this frame, or nil. Cheap checks only (no unit scans): s =
--   mode          RoamStats.ModeName of the active mode
--   hold          another hit or hold owns the bot (the last-hit overlay, a hero file's cast hold)
--   busy          channeling, casting, a queued order, disarmed, hexed, unable to act
--   invisible     invisible (a hit reveals the bot)
--   moving        the current order is a move with no attack target, and the bot moves (WalkDir)
--   ready         the next swing can start now (AttackReady)
--   cooldownUntil no retry before this (GameTime) after a hold without a hit; now: GameTime
function Rules.SkipWhy(s)
	if not Rules.MODES[s.mode or ""] then
		return "mode"
	end
	if s.hold then
		return "hold"
	end
	if s.busy then
		return "busy"
	end
	if s.invisible then
		return "invisible"
	end
	if not s.moving then
		return "still"
	end
	if not s.ready then
		return "cooldown"
	end
	if s.cooldownUntil ~= nil and s.now ~= nil and s.now < s.cooldownUntil then
		return "retry"
	end
	return nil
end

-- The wind-up in seconds: attack point (seconds at 1.0 attack speed, docs/BOT_API_RUNTIME.md "Attack timing") over
-- the attack speed.
function Rules.Windup(attackPoint, attackSpeed)
	return (attackPoint or 0) / math.max(attackSpeed or 1, 0.1)
end

-- The next swing can start now. GetLastAttackTime moves at the release (the attack point, last_hit_timing.lua), so the
-- next release is lastAttack + secondsPerAttack and its wind-up starts one wind-up earlier.
function Rules.AttackReady(now, lastAttack, secondsPerAttack, windup)
	if lastAttack == nil or secondsPerAttack == nil then
		return false
	end
	return now >= lastAttack + secondsPerAttack - (windup or 0)
end

-- The walk direction from two location samples (x, y at time t): unit vector and speed, or nil when the bot did not
-- move at least MIN_SPEED.
function Rules.WalkDir(prevX, prevY, prevT, x, y, t)
	if prevT == nil or t == nil or t - prevT <= 0 then
		return nil
	end
	local dx, dy = x - prevX, y - prevY
	local len = math.sqrt(dx * dx + dy * dy)
	local speed = len / (t - prevT)
	if speed < Rules.MIN_SPEED or len <= 0 then
		return nil
	end
	return dx / len, dy / len, speed
end

-- The angle in degrees between the walk direction (ux, uy, a unit vector) and the offset (dx, dy) to a target.
function Rules.TurnAngle(ux, uy, dx, dy)
	local len = math.sqrt(dx * dx + dy * dy)
	if len <= 0 then
		return 0
	end
	local cos = (ux * dx + uy * dy) / len
	cos = math.max(-1, math.min(1, cos))
	return math.deg(math.acos(cos))
end

-- The target among candidates c = { dx, dy (from the bot), reach (bot attack range + target hull), hp, hit (one hit's
-- damage after armour), tower (within an enemy tower's range) }, for a walk along (ux, uy). In attack range now,
-- within MAX_TURN of the walk, a melee hero's target within MELEE_OFF_PATH of the walk line, not by an enemy tower.
-- A target the hit kills first (the lowest HP of those), else the lowest HP. Returns index, turn (degrees), kill.
function Rules.Pick(ux, uy, candidates, melee)
	local best, bestTurn, bestKill, bestHp = nil, nil, false, nil
	for i, c in ipairs(candidates) do
		local dist = math.sqrt(c.dx * c.dx + c.dy * c.dy)
		if not c.tower and dist <= c.reach then
			local turn = Rules.TurnAngle(ux, uy, c.dx, c.dy)
			local offPath = math.abs(ux * c.dy - uy * c.dx)
			if turn <= Rules.MAX_TURN and (not melee or offPath <= Rules.MELEE_OFF_PATH) then
				local kill = c.hp <= (c.hit or 0)
				local better = best == nil or (kill and not bestKill) or (kill == bestKill and c.hp < bestHp)
				if better then
					best, bestTurn, bestKill, bestHp = i, turn, kill, c.hp
				end
			end
		end
	end
	return best, bestTurn, bestKill
end

-- How long the hold may last: the wind-up plus HOLD_SLACK, at most HOLD_MAX.
function Rules.HoldCap(windup)
	return math.min(Rules.HOLD_MAX, (windup or 0) + Rules.HOLD_SLACK)
end

-- Why the hold ends this frame, or nil to keep it. o =
--   alive       the target lives
--   modeOk      the active mode is still a walk mode (Rules.MODES)
--   lastAttack  GetLastAttackTime now; ownAttack: its value at the order (a later value: our swing released)
--   inRange     the target is still within attack range (else the attack order would chase it)
--   now, since  GameTime now and at the order; cap: HoldCap
-- "hit" is the attack point: the projectile or the melee hit is out, the mode's move goes on during the backswing.
-- The release is checked first: a melee hit that kills lands on the frame GetLastAttackTime moves, and is a hit.
function Rules.HoldWhy(o)
	if o.lastAttack ~= nil and o.ownAttack ~= nil and o.lastAttack > o.ownAttack then
		return "hit"
	end
	if not o.alive then
		return "dead"
	end
	if not o.modeOk then
		return "mode"
	end
	if not o.inRange then
		return "chase"
	end
	if o.now - o.since >= (o.cap or Rules.HOLD_MAX) then
		return "cap"
	end
	return nil
end

-- A hold older than this when it ends was left over (the bot died during it, a think that did not run): no stats.
function Rules.Stale(lost)
	return lost > Rules.HOLD_MAX + 0.5
end

-- A hold that ended without a swing starts the retry cooldown.
function Rules.NeedsCooldown(why)
	return why == "cap" or why == "chase" or why == "mode"
end

-- An objective at a clock mark (wisdom shrine, lotus pool). The trip's own budget (map_objectives.lua): the window
-- closes stayAfter seconds after the mark (8 for the shrine, 6 for the lotus pool) and a walk that cannot arrive by
-- then is given up. toNext = seconds to the next mark, interval = the mark interval, travel = seconds of walk left,
-- cost = the hit's seconds. True = skip: with the hit the bot would arrive less than DEADLINE_MARGIN before the window
-- closes.
function Rules.MarkSkip(toNext, interval, stayAfter, travel, cost)
	if toNext == nil or interval == nil then
		return false
	end
	stayAfter = stayAfter or 0
	local sinceLast = interval - toNext
	local closeIn = sinceLast <= stayAfter and (stayAfter - sinceLast) or (toNext + stayAfter)
	return closeIn - (travel or 0) < (cost or 0) + Rules.DEADLINE_MARGIN
end

-- A rune trip around a spawn (now = DotaTime): true = skip.
function Rules.RuneSkip(now)
	if now == nil or now < 0 then
		return true
	end
	local since = now % Rules.RUNE_INTERVAL
	local toNext = Rules.RUNE_INTERVAL - since
	return toNext <= Rules.RUNE_LEAD or since <= Rules.RUNE_AFTER
end

-- A defend walk: the defended tower is being hit and the bot is DEFEND_ETA seconds away or less. True = skip.
function Rules.DefendSkip(eta, towerHit)
	return towerHit == true and eta ~= nil and eta < Rules.DEFEND_ETA
end

-- Is a building being hit? Its HP drop between reads stands in for WasRecentlyDamagedByCreep, which the engine refuses
-- on a unit that is not a bot ("isn't a bot!" warning, #348, docs/BOT_API_RUNTIME.md; live game 2026-12-13 on
-- npc_dota_badguys_tower2_mid), and the WasRecentlyDamagedByAnyHero wrapper returns nil for a building.
-- seen: the stored { hp, dropAt } or nil (first read: no hit known). Returns the new record and whether the HP dropped
-- within window seconds.
function Rules.TowerHpHit(seen, hp, now, window)
	local dropAt = seen ~= nil and seen.dropAt or nil
	if seen ~= nil and type(hp) == "number" and type(seen.hp) == "number" and hp < seen.hp then
		dropAt = now
	end
	local hit = dropAt ~= nil and now - dropAt <= (window or Rules.TOWER_HIT_WINDOW)
	return { hp = hp, dropAt = dropAt }, hit
end
Rules.TOWER_HIT_WINDOW = 2

-- [SHy-ROAM] walk-hit-stat: once a minute per bot after its first hit.
function Rules.StatDue(now, lastAt, hits)
	return (hits or 0) > 0 and now >= (lastAt or -99) + 60
end

return Rules
