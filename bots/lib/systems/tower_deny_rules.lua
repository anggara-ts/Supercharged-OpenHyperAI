-- Pure rules for denying our own low tower from any mode (#521). The engine side (the team's low-tower list, the
-- attack order, the hold, logs) is bots/lib/systems/tower_deny.lua; tests: tests/test_tower_deny_rules.lua.
--
-- Maintainer (live game 213): "all towers can be denied when low HP, and t1 can be denied if <5% even no enemy nearby
-- to focus defending other tower. and bot should not intentionally TP just to deny, only when they are nearby".
-- Narrowed (maintainer, 2026-12-27, live game 1207f6c: "bots should not deny t2/t3/t4, or other buildings"; #600): only a
-- tier 1 is denied. Maintainer's reason: "tower deny does not give enemy gold. but you would lose lane control since
-- the enemy will focus to other lane when it's down. moreover, there is no tower defending barracks if t3 is down". A
-- deny only ends our tower sooner: the tower kept shooting would hold the lane and the barracks longer. It also took a
-- bot out of the fight around its tower (Io held a tier 3 deny 9.6 s with no hit before the enemy took it). Barracks
-- and other buildings were never denied here (towers only).
-- Read as (game 213, before #600): any tier is denied below the deny threshold while the enemy is at it (an enemy hero near it, or it was hit
-- in the last seconds); a tier 1 below 5% is denied even when nobody is at it (it is lost anyway). Never a TP or a long
-- walk: only a bot already within its attack range plus a short walk.
local Rules = {}

-- Below this share of its max HP our tower can be denied. Unverified: the engine's deny threshold for buildings is not
-- in the game files (scripts/npc); the usual rule is "below 10%". 7% is the old push-mode value (Fu.TryDenyTower), kept
-- so no deny order is refused. tower_deny.lua logs result=refused if the game rejects the order.
Rules.DENY_PCT = 0.07
-- A tier 1 below this is denied with no enemy at it (maintainer, live game 213).
Rules.T1_FREE_PCT = 0.05
-- How far a bot walks to deny: its attack range plus this, at least MIN_REACH (the old push-mode value), at most
-- MAX_REACH (a long-range hero still only denies a tower close by).
Rules.WALK = 400
Rules.MIN_REACH = 700
Rules.MAX_REACH = 1100
-- An enemy hero this close to the tower means the enemy is at it.
Rules.ENEMY_NEAR_TOWER = 1200
-- Bot HP below this: no deny (the bot has its own life to save).
Rules.LOW_HP = 0.25
-- A deny that needs a walk is skipped when this many enemy heroes are near the bot and its HP is below WALK_HP.
Rules.WALK_DANGER_ENEMIES = 2
Rules.WALK_HP = 0.5
-- The hold: a deny attempt ends after MAX_HOLD seconds; with no attack on the tower REFUSE_AFTER seconds after the bot
-- came within attack range of it, it counts as refused (the game would not take the order).
Rules.MAX_HOLD = 5
Rules.REFUSE_AFTER = 1.5
Rules.COOLDOWN = 8
Rules.REFUSED_COOLDOWN = 20

-- Tower id to tier 1..4. The ids go by lane (bots/lib/dota/enums.lua: TOWER_TOP_1..3 = 0..2, TOWER_MID_1..3 = 3..5,
-- TOWER_BOT_1..3 = 6..8, TOWER_BASE_1..2 = 9..10), so the tier is the place in the lane. Game 272: grouping the ids by
-- thirds refused badguys_tower1_bot as a tier 3 and let goodguys_tower2_top through as a tier 1.
function Rules.Tier(towerId)
	if towerId >= 9 then
		return 4
	end
	return towerId % 3 + 1
end

function Rules.Reach(attackRange)
	return math.min(Rules.MAX_REACH, math.max(Rules.MIN_REACH, (attackRange or 0) + Rules.WALK))
end

-- Is the tower low enough to be on the team's list?
function Rules.IsLow(hpRatio)
	return hpRatio ~= nil and hpRatio > 0 and hpRatio < Rules.DENY_PCT
end

-- Modes whose Think is ours and skipped by OhaCastGuard, so the attack order is not replaced. Valve's own attack (most
-- heroes), retreat, evasive maneuvers, item, side shop, roam, defend ally and watcher modes cannot be held: a deny there
-- would flip between their order and ours. Names: BOT_MODE_<NAME> lowercased without the prefix.
local HOLDABLE_MODES = {
	none = true,
	laning = true,
	farm = true,
	push_tower_top = true,
	push_tower_mid = true,
	push_tower_bot = true,
	defend_tower_top = true,
	defend_tower_mid = true,
	defend_tower_bot = true,
	assemble = true,
	rune = true,
	secret_shop = true,
	ward = true,
	roshan = true,
	outpost = true,
	team_roam = true,
}
function Rules.ModeHoldable(modeName, attackOverride)
	if modeName == "attack" then
		return attackOverride == true
	end
	return HOLDABLE_MODES[modeName] == true
end

-- s: the facts for one bot and one low tower.
--   tier 1..4, hp (tower HP share), dist (bot to tower), reach (Rules.Reach), inRange (dist within the attack range),
--   attackable (the tower takes an attack now: no Glyph, not invulnerable), backdoor (backdoor protection on),
--   creepHit (enemy creeps hit it in the last seconds), threatened (an enemy hero within ENEMY_NEAR_TOWER, or it was hit
--   in the last seconds), botHp, enemiesNearBot (enemy heroes near the bot), busy (casting or channelling),
--   holdable (Rules.ModeHoldable for the active mode)
-- Returns why ("low" | "t1-free") to deny, or nil and the skip reason ("tier": a tier 2-4 tower, never denied, #600).
function Rules.Decide(s)
	-- Tier 1 only (#600).
	if s.tier ~= 1 then
		return nil, "tier"
	end
	if not Rules.IsLow(s.hp) then
		return nil, "hp"
	end
	if s.dist > s.reach then
		return nil, "far"
	end
	if not s.attackable then
		return nil, "immune"
	end
	if s.busy then
		return nil, "busy"
	end
	if not s.holdable then
		return nil, "mode"
	end
	if s.botHp < Rules.LOW_HP then
		return nil, "low-hp"
	end
	if not s.inRange and s.enemiesNearBot >= Rules.WALK_DANGER_ENEMIES and s.botHp < Rules.WALK_HP then
		return nil, "walk-danger"
	end
	-- Backdoor protection (no enemy creeps at the tower): kept from the old push-mode rule.
	if s.backdoor and not s.creepHit then
		return nil, "backdoor"
	end
	if s.threatened then
		return "low", nil
	end
	if s.tier == 1 and s.hp < Rules.T1_FREE_PCT then
		return "t1-free", nil
	end
	return nil, "safe"
end

-- How a running deny ends this think, or nil to keep it: "dead" (the tower fell), "timeout", "refused" (no attack on
-- the tower REFUSE_AFTER s after the bot came within attack range), or the skip reason of Rules.Decide (the facts
-- changed).
--   h: { startAt, attacked (the engine took the attack, or a hit landed), inRangeAt (first time within attack range,
--   nil while walking) }; towerAlive; decideWhy, skipWhy from Decide
function Rules.HoldEnd(h, now, towerAlive, decideWhy, skipWhy)
	if not towerAlive then
		return "dead"
	end
	if now - h.startAt > Rules.MAX_HOLD then
		return "timeout"
	end
	if not h.attacked and h.inRangeAt ~= nil and now - h.inRangeAt > Rules.REFUSE_AFTER then
		return "refused"
	end
	if decideWhy == nil then
		return skipWhy or "skip"
	end
	return nil
end

-- Cooldown after a deny ends (seconds before this bot tries the same tower again).
function Rules.Cooldown(result)
	if result == "dead" then
		return 0
	elseif result == "refused" then
		return Rules.REFUSED_COOLDOWN
	end
	return Rules.COOLDOWN
end

return Rules
