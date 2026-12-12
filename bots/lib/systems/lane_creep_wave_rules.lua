-- Laning: a laner hit by enemy lane creeps either fights the wave back or leaves it, and holds that choice (#386,
-- maintainer live game, Templar Assassin at 5:00: "don't fight creep wave back when being chased and hit by them,
-- only running from them but sometimes stopped moving and stand still being hit"). Pure numbers; the API side is
-- lane_aggro_step.lua. Fight when the bot kills the creeps hitting it clearly faster than they kill it, else leave
-- (walk out in one move, never stand). The choice is held HOLD seconds so it does not flip each second.
local LaneCreepWaveRules = {}

-- Seconds a choice is held before it may flip to the other one.
LaneCreepWaveRules.HOLD = 2
-- The bot must kill the creeps on it in at most this share of the seconds they need to kill it.
LaneCreepWaveRules.FIGHT_SHARE = 0.7
-- Under this HP ratio it never starts a fight.
LaneCreepWaveRules.MIN_HP = 0.3
-- A held fight still ends at once when the creeps would kill the bot within this many seconds.
LaneCreepWaveRules.PANIC_SECS = 1.5
-- Armor's physical damage multiplier (Dota 2: 1 - 0.06 a / (1 + 0.06 |a|)).
function LaneCreepWaveRules.ArmorMultiplier(armor)
	armor = armor or 0
	return 1 - 0.06 * armor / (1 + 0.06 * math.abs(armor))
end

-- Seconds for the bot to kill every creep on it, one after the other: creepHps (list), damage per hit, seconds per
-- hit. math.huge when it cannot hit.
function LaneCreepWaveRules.KillSecs(creepHps, damage, secondsPerAttack)
	if (damage or 0) <= 0 or (secondsPerAttack or 0) <= 0 then
		return math.huge
	end
	local hits = 0
	for _, hp in ipairs(creepHps) do
		hits = hits + math.ceil(math.max(0, hp) / damage)
	end
	return hits * secondsPerAttack
end

-- Seconds for the creeps on the bot to kill it: its HP over their summed damage per second (attacks: list of
-- { damage, secondsPerAttack }) after its armor. math.huge when they do no damage.
function LaneCreepWaveRules.DieSecs(hp, attacks, armor)
	local dps = 0
	for _, attack in ipairs(attacks) do
		if (attack.secondsPerAttack or 0) > 0 then
			dps = dps + (attack.damage or 0) / attack.secondsPerAttack
		end
	end
	dps = dps * LaneCreepWaveRules.ArmorMultiplier(armor)
	if dps <= 0 then
		return math.huge
	end
	return (hp or 0) / dps
end

-- s: { pos, hp (ratio), attackers (enemy lane creeps on it), heroNear (an enemy hero set to punish), inReach (a creep
-- on it within its attack reach), killSecs, dieSecs }. prev: the held choice { act, at } or nil. Returns act
-- ("fight" | "leave" | nil: not a laner's fight, or no creep on it), why, held (true when the hold kept the old
-- choice against the numbers). Supports (pos 4-5) always have the normal step (act nil).
function LaneCreepWaveRules.Decide(s, prev, now)
	if (s.pos or 5) > 3 or (s.attackers or 0) < 1 then
		return nil, "none", false
	end
	local act, why
	if s.heroNear then
		act, why = "leave", "hero"
	elseif not s.inReach then
		act, why = "leave", "reach"
	elseif (s.hp or 0) < LaneCreepWaveRules.MIN_HP then
		act, why = "leave", "hp"
	elseif (s.killSecs or math.huge) <= (s.dieSecs or 0) * LaneCreepWaveRules.FIGHT_SHARE then
		act, why = "fight", "faster"
	else
		act, why = "leave", "slower"
	end
	if prev ~= nil and prev.act ~= act and now - prev.at < LaneCreepWaveRules.HOLD then
		-- The hold keeps a leave as a leave, and a fight as a fight, unless the fight cannot go on (no creep to hit,
		-- a hero set to punish, or death within PANIC_SECS).
		local cannotFight = prev.act == "fight"
			and (why == "hero" or why == "reach" or (s.dieSecs or math.huge) <= LaneCreepWaveRules.PANIC_SECS)
		if not cannotFight then
			return prev.act, "hold", true
		end
	end
	return act, why, false
end

return LaneCreepWaveRules
