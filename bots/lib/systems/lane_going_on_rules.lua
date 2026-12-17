-- Pure rules for the laning mode's "going-on" hand-over (#469). No API calls: bots/lib/systems/lane_going_on.lua passes
-- plain numbers, so tests/test_lane_going_on_rules.lua can check them.
--
-- The laning mode gives a lane hero to the attack mode (`[SHy-LANE] desire-zero why=going-on`, laning desire 0.1) when
-- the nearest enemy hero within 1000 is under 60% HP and the bot was hit in the last 2 s or is going on someone. The rule
-- looked at the enemy's HP only. Game 183 (maintainer: "why'd CM and WK offside again on the first minute?"), 0:48-0:56:
-- a 2v2 first-wave trade with MudBot's Mars and Lion. `[SHy-FIGHT] crystal_maiden duel-lane-stay target=mars hp=0.62
-- targetHp=0.66 toKill=15.2 toDie=11.7` (she loses the duel), then `desire-zero why=going-on enemy=mars enemyHp=0.58` at
-- 0:50 for Crystal Maiden and 0:51 for Wraith King: both chased past our wave, Crystal Maiden fell to 21% HP by 0:54.
-- Now the hand-over needs all of: our HP, the hero count, a won race (we kill before we die) and no enemy tower.
local Rules = {}

-- Our HP share must be at least this ...
Rules.MIN_HP = 0.5
-- ... and at least the target's HP share plus this.
Rules.HP_EDGE = 0.1
-- Heroes are counted within this of the bot (ours includes the bot).
Rules.COUNT_RADIUS = 1200
-- The damage estimates are over this many seconds (GetEstimatedDamageToTarget's duration).
Rules.DAMAGE_SECS = 5
-- No chase onto a target this close to an enemy tower (tower attack range 700, scripts/npc/npc_units.txt, plus 200).
Rules.TOWER_RADIUS = 900
-- Skip lines at most this often per bot (seconds).
Rules.LOG_GAP = 5

-- Seconds to take `health` at `damage` per DAMAGE_SECS (math.huge when there is no damage).
function Rules.SecondsToKill(health, damage)
	if (damage or 0) <= 0 then
		return math.huge
	end
	return (health or 0) / (damage / Rules.DAMAGE_SECS)
end

-- s: { hp, targetHp (HP shares), ours, theirs (visible heroes within COUNT_RADIUS, ours with the bot), ourDamage (our
-- heroes' damage on the target over DAMAGE_SECS), theirDamage (their heroes' damage on the bot over DAMAGE_SECS),
-- targetHealth, health (the bot's HP), targetNearTower }. Returns true (hand over to the attack mode), or false and
-- why ("hp" | "count" | "duel" | "tower"), plus toKill and toDie in seconds.
function Rules.Decide(s)
	local toKill = Rules.SecondsToKill(s.targetHealth, s.ourDamage)
	local toDie = Rules.SecondsToKill(s.health, s.theirDamage)
	local hp, targetHp = s.hp or 0, s.targetHp or 1
	if hp < Rules.MIN_HP or hp < targetHp + Rules.HP_EDGE then
		return false, "hp", toKill, toDie
	end
	if (s.ours or 1) < (s.theirs or 0) then
		return false, "count", toKill, toDie
	end
	if s.targetNearTower then
		return false, "tower", toKill, toDie
	end
	if toKill >= toDie then
		return false, "duel", toKill, toDie
	end
	return true, nil, toKill, toDie
end

return Rules
