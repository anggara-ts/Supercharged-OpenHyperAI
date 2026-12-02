-- Pure rules for the laning harass (#71). No API calls: the laning mode passes plain numbers, so tests/ can check them.
local LaneHarassRules = {}

-- Heroes with an attack range above this are ranged (the laning mode's own melee / ranged split: LastHitRisk and
-- LaneStandOff use 326). Game files 7.42: the shortest ranged hero attacks are Luna 330, Morphling 350, Gyrocopter
-- 365 and Zeus 380.
LaneHarassRules.RANGED_ABOVE = 326

-- Harass and reset (#71): with fresh enemy creeps near (a hit on their hero turns them on us), a ranged bot still takes
-- one hit and then steps back toward its fountain so they lose it. Returns nil when the reset may go, else the first
-- gate that stops it, for [SHy-HARASS] noreset=:
--   melee     not a ranged hero
--   hp        HP 60% or less
--   fresh     more than 2 fresh creeps near
--   hitting   a creep is already hitting us
--   tower     the target or the bot is by the enemy T1
--   cooldown  a reset ran less than 6s ago
-- Game 059: Zeus (range 365 by the API) skipped it twice (fresh=1, hitting=0, HP 88% and 94%) because the gate wanted
-- range 400 or more.
function LaneHarassRules.ResetBlock(attackRange, hpRatio, fresh, hitting, safeTarget, cooldownReady)
	if attackRange <= LaneHarassRules.RANGED_ABOVE then
		return "melee"
	end
	if hpRatio <= 0.6 then
		return "hp"
	end
	if fresh > 2 then
		return "fresh"
	end
	if hitting > 0 then
		return "hitting"
	end
	if not safeTarget then
		return "tower"
	end
	if not cooldownReady then
		return "cooldown"
	end
	return nil
end

-- Wave-won engage (#71, maintainer game 103: "when laning, can bot engage when ally creeps won the wave and many
-- remaining near enemy heroes?"). Our lane wave has killed theirs and our creeps stand near an enemy laner: the bot
-- walks in and attacks him, so our creeps (no enemy creep left to hit) turn on him too. The thresholds are the
-- proposal on the card; none of them is a game-data value.
LaneHarassRules.ENGAGE_MIN_TIME = 30 -- not in the first 0:30 (creeps meet at about 0:20)
LaneHarassRules.ENGAGE_HP = 0.6 -- start at this HP ratio or more
LaneHarassRules.ENGAGE_END_HP = 0.45 -- stop under this
LaneHarassRules.ENGAGE_CREEPS = 3 -- our lane creeps within ENGAGE_CREEP_RADIUS of the target to start
LaneHarassRules.ENGAGE_END_CREEPS = 2 -- stop when fewer stay near him or the bot
LaneHarassRules.ENGAGE_CREEP_RADIUS = 700
-- The creeps stop waits for our first attack on the target or this many seconds (game 106 fix): the start needs 3
-- creeps by him, so one creep death or his step back ended 11 of 28 engages why=creeps in 0.7-4.6 s, most before a hit.
LaneHarassRules.ENGAGE_CREEPS_GRACE = 2
LaneHarassRules.ENGAGE_ENEMY_CREEPS = 1 -- at most this many enemy lane creeps within 800 of the bot to start
-- A new enemy wave ends the engage (game 105 fix): the enemy lane creeps within ENGAGE_WAVE_RADIUS of the target rose
-- by ENGAGE_WAVE_RISE or more over the fewest seen since the start. Before: 3 within 800 of the bot, so the walk to a
-- target behind his creeps counted them (game 105: 19 why=wave ends 0.2-2.7 s after the start, 1 hit=yes in 28 ends).
-- A wave is 3 or more creeps, so a rise of 2 is half of it in and one straggler does not end it.
LaneHarassRules.ENGAGE_WAVE_RADIUS = 800
LaneHarassRules.ENGAGE_WAVE_RISE = 2
LaneHarassRules.ENGAGE_MAX_WALK = 500 -- start only on a hero at most this far past our attack range
LaneHarassRules.ENGAGE_END_WALK = 800 -- stop when he got this far past it (ran away)
LaneHarassRules.ENGAGE_MAX_TIME = 10 -- one engage lasts at most this long; a new one may start after the cooldown
LaneHarassRules.ENGAGE_COOLDOWN = 5 -- seconds after an engage ends before the next may start

-- The wave part of the engage gate alone (cheap: the laning mode checks it first for each enemy hero, before the tower
-- reads). nil when our wave has won next to this hero, else early / creeps / enemy-creeps.
function LaneHarassRules.WaveWonBlock(time, allyCreeps, enemyCreeps)
	if time < LaneHarassRules.ENGAGE_MIN_TIME then
		return "early"
	end
	if allyCreeps < LaneHarassRules.ENGAGE_CREEPS then
		return "creeps"
	end
	if enemyCreeps > LaneHarassRules.ENGAGE_ENEMY_CREEPS then
		return "enemy-creeps"
	end
	return nil
end

-- Whether a wave-won engage may start on one enemy hero. Returns nil when it may, else the first gate that stops it
-- (for [SHy-HARASS] engage-skip why=). The wave gates come first, so a caller can tell "our wave has not won" (early,
-- creeps, enemy-creeps) from "the wave won but something else stops it" (the rest). s fields:
--   time          DotaTime()
--   allyCreeps    our lane creeps within ENGAGE_CREEP_RADIUS of the target
--   enemyCreeps   enemy lane creeps within 800 of the bot
--   hp            the bot's HP ratio
--   enemies       enemy heroes near (visible, not illusions); allies: our heroes near, the bot included
--   safeTarget    false when the bot or the target is by the enemy T1 or a deep tower (the harass's SafeToHarassHero)
--   underOurTower the target stands inside our tower's range (the tower-punish rule owns that case)
--   walk          how far the target is past the bot's attack range (0 when in range)
--   timedHit      a last hit is being timed (the per-frame last-hit timing holds one)
--   cooldownReady the last engage ended ENGAGE_COOLDOWN or more seconds ago
-- Gates: early, creeps, enemy-creeps, hp, outnumbered, tower, own-tower, far, last-hit, cooldown.
function LaneHarassRules.EngageBlock(s)
	local waveBlock = LaneHarassRules.WaveWonBlock(s.time, s.allyCreeps, s.enemyCreeps)
	if waveBlock ~= nil then
		return waveBlock
	end
	if s.hp < LaneHarassRules.ENGAGE_HP then
		return "hp"
	end
	if s.enemies > s.allies then
		return "outnumbered"
	end
	if not s.safeTarget then
		return "tower"
	end
	if s.underOurTower then
		return "own-tower"
	end
	if s.walk > LaneHarassRules.ENGAGE_MAX_WALK then
		return "far"
	end
	if s.timedHit then
		return "last-hit"
	end
	if not s.cooldownReady then
		return "cooldown"
	end
	return nil
end

-- Where the creeps that keep an engage going stand (src= on [SHy-HARASS] engage-end, game 106 fix). nearTarget and
-- nearBot: our lane creeps within ENGAGE_CREEP_RADIUS of the target / of the bot; either: within it of one or the other
-- (each creep once). target: enough by him alone (the old count); bot: only by the bot; split: only the two together;
-- none: too few either way.
function LaneHarassRules.EngageCreepSource(nearTarget, nearBot, either)
	local need = LaneHarassRules.ENGAGE_END_CREEPS
	if nearTarget >= need then
		return "target"
	end
	if nearBot >= need then
		return "bot"
	end
	if either >= need then
		return "split"
	end
	return "none"
end

-- Whether a running wave-won engage stops now. Returns nil to go on, else why= for [SHy-HARASS] engage-end. s fields as
-- EngageBlock, except:
--   allyCreeps      our lane creeps within ENGAGE_CREEP_RADIUS of the target or of the bot (game 106 fix: before, of
--                   the target only)
--   hits            our attacks released on the target since the start
--   enemyCreeps     enemy lane creeps within ENGAGE_WAVE_RADIUS of the target now (game 105 fix: not of the bot)
--   enemyCreepsLow  the fewest of them seen since the start (the start count at first)
--   targetOk        the target is still a valid, visible, attackable hero
--   elapsed         seconds since the engage started
-- Gates: target, hp, creeps, wave, outnumbered, tower, far, time. The creeps gate waits for our first attack on the
-- target or ENGAGE_CREEPS_GRACE seconds (game 106 fix).
function LaneHarassRules.EngageStop(s)
	if not s.targetOk then
		return "target"
	end
	if s.hp < LaneHarassRules.ENGAGE_END_HP then
		return "hp"
	end
	if
		s.allyCreeps < LaneHarassRules.ENGAGE_END_CREEPS
		and ((s.hits or 0) >= 1 or s.elapsed >= LaneHarassRules.ENGAGE_CREEPS_GRACE)
	then
		return "creeps"
	end
	if (s.enemyCreeps or 0) - (s.enemyCreepsLow or 0) >= LaneHarassRules.ENGAGE_WAVE_RISE then
		return "wave"
	end
	if s.enemies > s.allies then
		return "outnumbered"
	end
	if not s.safeTarget then
		return "tower"
	end
	if s.walk > LaneHarassRules.ENGAGE_END_WALK then
		return "far"
	end
	if s.elapsed > LaneHarassRules.ENGAGE_MAX_TIME then
		return "time"
	end
	return nil
end

return LaneHarassRules
