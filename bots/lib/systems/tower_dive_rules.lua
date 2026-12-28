-- Chasing a nearly dead enemy hero under an enemy tower (#12). Pure rules (no bot API calls), so
-- tests/test_tower_dive.lua drives them with plain numbers; tower_dive.lua reads the game and calls them.
--
-- Maintainer, 2026-12-25: "tower dives, healthy bot may chase nearly dead hero under towers if their hp can tank the
-- tower damage (fixed damage, refer to lookup table) and no enemy backup seen".
-- Game 251, 12:02-12:12: Bloodseeker at 0.90 HP chased a lone Sniper at 0.19 HP to Dire's bottom T1 and was called off by
-- three rules in 3 s (`pick-off-end why=tower` t=726, `going-on-skip why=tower` t=727, `tower-entry-stop
-- why=not-killable` t=728); one tower shot did 45 to him. Each place that ends a chase at a tower asks this one rule, so
-- they agree.
--
-- The numbers below are choices, not game data. The tower's damage is (GameValues.Tower, scripts/npc/npc_units.txt).
local TowerDiveRules = {}
-- Our HP to start ("healthy"; the same 0.6 as the tower hold's healthy ally, maintainer's D9 on #159).
TowerDiveRules.START_HP = 0.6
-- The target's HP share that counts as nearly dead, and the seconds of our own hits it may still take.
TowerDiveRules.TARGET_HP = 0.35
TowerDiveRules.MAX_KILL = 6
-- The longest time under the tower: the walk to the target inside its range, the kill and the walk out.
TowerDiveRules.MAX_SECONDS = 10
-- Our HP share left after that time of tower hits and the target's own damage.
TowerDiveRules.LEFT_HP = 0.25
-- A dive that runs keeps going on a looser read, so a small swing at the edge does not turn the bot around under the
-- tower: the target may heal to KEEP_TARGET_HP, the HP left may fall to KEEP_LEFT_HP. It ends after RUN_SECONDS.
TowerDiveRules.KEEP_TARGET_HP = 0.5
TowerDiveRules.KEEP_LEFT_HP = 0.15
TowerDiveRules.RUN_SECONDS = 12
-- A go holds this long without a new question: the gates ask at their own pace, not every think.
TowerDiveRules.HOLD_SECONDS = 1.5
-- Another enemy hero this near to the target or the bot, seen now or within the last 5 s (Fu.GetLastSeenEnemiesNearLoc),
-- is backup: the pick-off's LONE_RADIUS.
TowerDiveRules.BACKUP_RADIUS = 1500
-- The window of GetEstimatedDamageToTarget, seconds.
TowerDiveRules.ESTIMATE_SECONDS = 3
-- Slower than this (units per second) the bot does not catch a running target.
TowerDiveRules.MIN_CLOSING = 40

-- Seconds to take the target's HP once in reach. estimate: our damage over ESTIMATE_SECONDS, ready spells included (the
-- engine's estimate); attackDps: our attack damage per second on it. The spells land once, the rest goes at attack speed
-- (the pick-off's read, #350: a burst spread over the whole fight had made 0 kills in 15).
function TowerDiveRules.KillSeconds(health, estimate, attackDps)
	local window = TowerDiveRules.ESTIMATE_SECONDS
	health = health or 0
	estimate = math.max(0, estimate or 0)
	attackDps = math.max(0, attackDps or 0)
	local inWindow = health / math.max(1, estimate / window)
	if estimate >= health then
		return inWindow
	end
	local burst = math.max(0, estimate - attackDps * window)
	return math.max(inWindow, (health - burst) / math.max(1, attackDps))
end

-- Seconds until the target is in attack range. gap: the walk still missing for that (the distance less our attack range and
-- both hulls); running: the target walks away from us (then we close at the difference of the speeds). math.huge: we do
-- not catch it.
function TowerDiveRules.ReachSeconds(gap, speed, targetSpeed, running)
	if (gap or 0) <= 0 then
		return 0
	end
	local closing = (speed or 0) - (running and (targetSpeed or 0) or 0)
	if closing < TowerDiveRules.MIN_CLOSING then
		return math.huge
	end
	return gap / closing
end

-- May the bot chase this target under this tower? s:
--   tier                 the tower's tier (1-4; nil: not a tower)
--   early                before 12:00 (Fu.IsEarlyGame)
--   hp, maxHp            the bot's HP
--   towerDps             the tower's damage per second on the bot after its armour (GameValues.TowerDps)
--   targetHp, targetMaxHp
--   reach                seconds until the target is in attack range (ReachSeconds)
--   enter                seconds until the bot is inside the tower's range (0: it is)
--   kill                 seconds to kill it from there (KillSeconds)
--   exit                 seconds to walk out of the tower's range after the kill
--   targetDps            the target's damage per second on the bot
--   running              the target runs from us (it hits back only once we are on it)
--   backup               other enemy heroes near the target or the bot
--   on                   a dive on this target already runs; age: for how many seconds
-- Returns go, why, the seconds under the tower and the HP share left (both nil when an earlier check answered).
-- Tier 2 and up before 12:00 stays closed (maintainer, 2026-11-25: "just dont dive t2 early game, the damage is too
-- big"), and tiers 3 and 4 are base fights, which have their own rules.
function TowerDiveRules.Decide(s)
	if s.tier == nil then
		return false, "no-tower"
	end
	if s.tier >= 3 then
		return false, "base-tower"
	end
	if s.early and s.tier >= 2 then
		return false, "tier2-early"
	end
	local maxHp = math.max(1, s.maxHp or 1)
	local targetShare = (s.targetHp or 0) / math.max(1, s.targetMaxHp or 1)
	if targetShare > (s.on and TowerDiveRules.KEEP_TARGET_HP or TowerDiveRules.TARGET_HP) then
		return false, "target-hp"
	end
	if (s.backup or 0) > 0 then
		return false, "backup"
	end
	if not s.on and (s.hp or 0) / maxHp < TowerDiveRules.START_HP then
		return false, "hp"
	end
	if s.on and (s.age or 0) > TowerDiveRules.RUN_SECONDS then
		return false, "timeout"
	end
	if (s.reach or math.huge) == math.huge then
		return false, "cant-catch"
	end
	if (s.kill or math.huge) > TowerDiveRules.MAX_KILL then
		return false, "slow-kill"
	end
	local under = math.max(0, s.reach - (s.enter or 0)) + s.kill + (s.exit or 0)
	local hitBack = s.running and s.kill or s.reach + s.kill
	local left = ((s.hp or 0) - (s.towerDps or 0) * under - (s.targetDps or 0) * hitBack) / maxHp
	if under > TowerDiveRules.MAX_SECONDS then
		return false, "long", under, left
	end
	if left < (s.on and TowerDiveRules.KEEP_LEFT_HP or TowerDiveRules.LEFT_HP) then
		return false, "tank", under, left
	end
	return true, "tank", under, left
end

return TowerDiveRules
