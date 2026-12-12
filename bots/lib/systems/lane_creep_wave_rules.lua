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

-- A support alone in the lane plays it like a core (#386, maintainer live game on build 7132d75, 7:00-8:00: "dazzle is chased by
-- enemy creep wave and followed him into the jungle. he's still hesitate to last hit or hit creeps even when there are
-- no ally core nearby"). Dazzle (pos 5, HP 0.67-0.93) printed creep-aggro-step attackers=1..3 to=away|tower and
-- creep-aggro-end again and again from t=422 to t=459, never hit a creep back, and got 0 last hits that minute
-- ([SHy-LH] minute got=0): the fight / leave choice below was for cores only. A support (pos 4-5) with no allied core
-- within SUPPORT_CORE_RADIUS, no enemy hero within SUPPORT_HERO_RADIUS now or in the last SUPPORT_HERO_MEMORY seconds,
-- and HP at least SUPPORT_HP_START now gets the core's choice (fight the creeps on it when it kills them clearly
-- faster, else leave). It starts only with no core within SUPPORT_CORE_RADIUS + SUPPORT_CORE_START_PAD and keeps going
-- down to SUPPORT_HP_KEEP, so a core walking at the edge or HP regen at the line does not flip it every second. A core
-- back within SUPPORT_CORE_RADIUS ends it at once and the yields to the core come back (the last-hit backup and
-- yields look for a core within 1000: mode_laning_generic.lua LaneCoreNear).
LaneCreepWaveRules.SUPPORT_CORE_RADIUS = 1200
LaneCreepWaveRules.SUPPORT_CORE_START_PAD = 200
LaneCreepWaveRules.SUPPORT_HERO_RADIUS = 1000
LaneCreepWaveRules.SUPPORT_HERO_MEMORY = 3
LaneCreepWaveRules.SUPPORT_HP_START = 0.5
LaneCreepWaveRules.SUPPORT_HP_KEEP = 0.45

-- s: { pos, hp (ratio), coreDist (nearest allied core, nil: none seen), heroDist (nearest visible enemy hero, nil:
-- none), heroSeenAgo (seconds since an enemy hero was last within SUPPORT_HERO_RADIUS, nil: not seen), on (it was on
-- at the last look) }. Returns on, why ("no-core" when on; else "core-role" | "core" | "hero" | "hp").
function LaneCreepWaveRules.SupportFarm(s)
	if (s.pos or 1) <= 3 then
		return false, "core-role"
	end
	local coreRadius = LaneCreepWaveRules.SUPPORT_CORE_RADIUS
	if not s.on then
		coreRadius = coreRadius + LaneCreepWaveRules.SUPPORT_CORE_START_PAD
	end
	if s.coreDist ~= nil and s.coreDist <= coreRadius then
		return false, "core"
	end
	if s.heroDist ~= nil and s.heroDist <= LaneCreepWaveRules.SUPPORT_HERO_RADIUS then
		return false, "hero"
	end
	if s.heroSeenAgo ~= nil and s.heroSeenAgo < LaneCreepWaveRules.SUPPORT_HERO_MEMORY then
		return false, "hero"
	end
	local hpNeed = s.on and LaneCreepWaveRules.SUPPORT_HP_KEEP or LaneCreepWaveRules.SUPPORT_HP_START
	if (s.hp or 0) < hpNeed then
		return false, "hp"
	end
	return true, "no-core"
end

-- s: { pos, hp (ratio), attackers (enemy lane creeps on it), heroNear (an enemy hero set to punish), inReach (a creep
-- on it within its attack reach), killSecs, dieSecs, supportFarm (a support alone in the lane: SupportFarm) }. prev:
-- the held choice { act, at } or nil. Returns act ("fight" | "leave" | nil: not a laner's fight, or no creep on it),
-- why, held (true when the hold kept the old choice against the numbers). Supports (pos 4-5) keep the normal step
-- (act nil) unless supportFarm.
function LaneCreepWaveRules.Decide(s, prev, now)
	if ((s.pos or 5) > 3 and not s.supportFarm) or (s.attackers or 0) < 1 then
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
