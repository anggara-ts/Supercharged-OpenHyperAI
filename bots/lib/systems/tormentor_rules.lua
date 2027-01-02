-- Pure rules for the Tormentor gather (mode_assemble_with_humans_generic.lua, #12). No engine calls: the mode reads
-- the game and passes plain values, so tests/test_tormentor_rules.lua can check each case.
local TormentorRules = {}

-- The acks (game 101, 33:15-34:35): every ally counts for ACK_SECONDS after the call; after that only allies at the
-- gather spot or in Tormentor mode count. When those are under MIN_ALLIES, or hold no core, for SHORT_HOLD seconds in
-- a row, the gather gives up at once and retries after RETRY_SECONDS. Dark Willow smoked for a push at t=1995, then
-- waited alone (`gather here=1/1 cores=0/1 declined=lina,sniper,death_prophet,earth_spirit`) until the 60s timeout at
-- t=2075 and missed the 4-dead push window at t=2038. MIN_ALLIES matches the smallest group the gather starts with
-- (X.IsEnoughAllies: three at the spot). SHORT_HOLD: the mode flips on single frames, so one short read does not end
-- it. All four are choices, not game data.
TormentorRules.ACK_SECONDS = 5
TormentorRules.MIN_ALLIES = 3
TormentorRules.SHORT_HOLD = 2
TormentorRules.RETRY_SECONDS = 90

-- Is the gather short of allies? callAge: seconds since the acks started (nil: no call). avail / availCores: allies
-- (the bot included) and cores among them who count. humanCalled: a human pinged the Tormentor or stands at it; his
-- call is kept.
function TormentorRules.GatherShort(callAge, avail, availCores, humanCalled)
	if humanCalled then
		return false
	end
	if callAge == nil or callAge < TormentorRules.ACK_SECONDS then
		return false
	end
	return (avail or 0) < TormentorRules.MIN_ALLIES or (availCores or 0) < 1
end

-- Give up once the gather has been short for SHORT_HOLD seconds in a row. Returns giveUp and the new shortSince (nil
-- once the gather is not short).
function TormentorRules.DeclinedGiveUp(short, shortSince, now)
	if not short then
		return false, nil
	end
	shortSince = shortSince or now
	return now - shortSince >= TormentorRules.SHORT_HOLD, shortSince
end

-- How long a declined gather waits before the next call. The scout walks back and calls again once it is over, so a
-- gather declined again within RETRY_REPEAT seconds of the last retry's end doubles the wait, up to RETRY_MAX (the
-- timeout give-up blocks a whole respawn interval instead). lastGiveUpAt / lastRetry: the team's previous declined
-- give-up (nil: none). Choices, not game data.
TormentorRules.RETRY_REPEAT = 60
TormentorRules.RETRY_MAX = 360
function TormentorRules.RetrySeconds(lastGiveUpAt, lastRetry, now)
	if lastGiveUpAt ~= nil and lastRetry ~= nil and now - lastGiveUpAt <= lastRetry + TormentorRules.RETRY_REPEAT then
		return math.min(lastRetry * 2, TormentorRules.RETRY_MAX)
	end
	return TormentorRules.RETRY_SECONDS
end

-- The 60s timeout of an attempt (game 110, 37:06-38:26): ES, DP, Sniper and Viper gave up `why=timeout
-- tormentorHp=-1.00` long after Dark Willow's team give-up, and each wrote the kill time as if the Tormentor had died,
-- which blocked the next call for a respawn interval. The clock was stale: it runs only while the bot's own call is on
-- (state), and a team give-up clears it. tormentorHp: the Tormentor's HP read by this bot now (nil: not in its view).
-- Returns giveUp, writeKillTime: the kill time is written only when this bot has the Tormentor in view (a failed
-- attempt on a live Tormentor blocks a respawn interval, as before); a bot that never got there just retries later.
-- Its HP reads 1.00 as long as it lives (1 HP behind a shield), so TIMEOUT_KEEP_HP never holds in a game; a take that
-- is under way is kept by the hits on it (tormentor_take_rules.lua TakeRuns).
TormentorRules.TIMEOUT_SECONDS = 60
TormentorRules.TIMEOUT_KEEP_HP = 0.3
function TormentorRules.TimeoutGiveUp(state, startTime, now, tormentorHp)
	if not state or (startTime or 0) <= 0 or now - startTime <= TormentorRules.TIMEOUT_SECONDS then
		return false, false
	end
	if tormentorHp ~= nil and tormentorHp <= TormentorRules.TIMEOUT_KEEP_HP then
		return false, false
	end
	return true, tormentorHp ~= nil
end

-- Stay away from the Tormentor (game 101): returns "smoke", "push-window" or nil.
--   smoke: our smoke is on the bot; it was smoked for a gank or a push, and the Tormentor is the other way.
--   push-window: enemy heroes are dead (killFresh), no buyback, and more of us alive than them. The same window the
--   push uses (push.lua killOpen): the dead heroes are worth towers, the Tormentor stays.
-- Neither when two allies already hit the Tormentor (alliesAttacking): a started kill is finished.
function TormentorRules.StayWhy(smoked, killFresh, buyback, alliesAlive, enemiesAlive, alliesAttacking)
	if (alliesAttacking or 0) >= 2 then
		return nil
	end
	if smoked then
		return "smoke"
	end
	if (killFresh or 0) >= 1 and not buyback and (alliesAlive or 0) > (enemiesAlive or 0) then
		return "push-window"
	end
	return nil
end

-- Spawn times: the first one at 15 minutes (Valve's patch notes, 7.38: "Tormentor now spawns for the first time at
-- 15:00"; it was 20 here), and back 10 minutes after a kill. Turbo (10 and 5) and the respawn: the values the mode has
-- always used, not checked against the game data (unverified).
TormentorRules.FIRST_SPAWN_MINUTES = 15
TormentorRules.FIRST_SPAWN_MINUTES_TURBO = 10
TormentorRules.RESPAWN_MINUTES = 10
TormentorRules.RESPAWN_MINUTES_TURBO = 5
function TormentorRules.FirstSpawnMinutes(turbo)
	return turbo and TormentorRules.FIRST_SPAWN_MINUTES_TURBO or TormentorRules.FIRST_SPAWN_MINUTES
end
function TormentorRules.RespawnMinutes(turbo)
	return turbo and TormentorRules.RESPAWN_MINUTES_TURBO or TormentorRules.RESPAWN_MINUTES
end

-- Should the Tormentor be up now? killTime: the team's last kill (0: none yet).
function TormentorRules.SpawnUp(now, turbo, killTime)
	return now >= TormentorRules.FirstSpawnMinutes(turbo) * 60
		and now - (killTime or 0) >= TormentorRules.RespawnMinutes(turbo) * 60
end

-- Which corner it is in. Valve's patch notes: one Tormentor at a time, "dependent on the day and night cycle" and
-- always on the side where Roshan is not (7.38; 7.41 switched the two sides). A day and a night are 300 s each
-- (Fu.CheckTimeOfDay); Fu.GetTormentorLocation(team, half) has both corners. Game 253: the team asked for it at 34:25,
-- the human pinged it at 34:29, and at 35:00 it was in the other corner.
TormentorRules.HALF_SECONDS = 300
-- The half it is at `now`, "day" or "night".
function TormentorRules.Half(now)
	return now % (2 * TormentorRules.HALF_SECONDS) < TormentorRules.HALF_SECONDS and "day" or "night"
end
-- Seconds until it changes its corner.
function TormentorRules.CornerLeft(now)
	return TormentorRules.HALF_SECONDS - now % TormentorRules.HALF_SECONDS
end
-- The corner a call goes to, "day" or "night": the one it is in, or the next one when it moves there within NEXT_CORNER
-- seconds (a gather and a kill take longer), with MIN_ALLIES of ours here already only within NEXT_CORNER_GATHERED. A
-- call that goes to the next corner stays with it, and nobody leaves a Tormentor they are hitting. Both numbers are
-- choices. `aimed`: the call's corner so far (nil: a new call); `gathered`: ours at that corner; `hitting`: they are
-- hitting it now.
TormentorRules.NEXT_CORNER = 45
TormentorRules.NEXT_CORNER_GATHERED = 20
function TormentorRules.Aim(aimed, now, gathered, hitting)
	if hitting and aimed ~= nil then
		return aimed
	end
	local half, left = TormentorRules.Half(now), TormentorRules.CornerLeft(now)
	local other = half == "day" and "night" or "day"
	if aimed == other and left <= TormentorRules.NEXT_CORNER then
		return aimed
	end
	local lead = gathered >= TormentorRules.MIN_ALLIES and TormentorRules.NEXT_CORNER_GATHERED
		or TormentorRules.NEXT_CORNER
	return left <= lead and other or half
end

-- The first gate of the gather that is not met (the mode's last check before "do_tormentor"), for the not-ready line:
--   unseen      nobody has seen the Tormentor alive yet (the scout did not go: see the line's scout= field)
--   damage      the team's right-click damage is too low (X.IsGoodRighClickDamage)
--   core-lvl    the cores' level read is under 13
--   supp-lvl    the supports' level read is under 11
--   human-ping  a human ally is in the game and has not pinged or gone to the Tormentor
--   allies      too few allies alive, or too few cores near it (the kill-time rules)
function TormentorRules.NotReadyWhy(state, damage, coreLvl, suppLvl, humanOk)
	if not state then
		return "unseen"
	end
	if not damage then
		return "damage"
	end
	if (coreLvl or 0) < 13 then
		return "core-lvl"
	end
	if (suppLvl or 0) < 11 then
		return "supp-lvl"
	end
	if not humanOk then
		return "human-ping"
	end
	return "allies"
end

-- The not-ready line (game 102: the Tormentor was never taken and no Tormentor line printed; the mode's reasons print
-- only under IsDebug). Once per NOT_READY_EVERY seconds per team. stamps: { [team] = next time }; one table for both
-- teams (TormentorRules.notReadyLogAt: `require` caches this module once for every bot). Returns true when due.
TormentorRules.NOT_READY_EVERY = 60
TormentorRules.notReadyLogAt = {}
function TormentorRules.LogDue(stamps, team, now)
	if now < (stamps[team] or -math.huge) then
		return false
	end
	stamps[team] = now + TormentorRules.NOT_READY_EVERY
	return true
end

return TormentorRules
