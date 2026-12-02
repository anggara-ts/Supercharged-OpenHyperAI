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

return TormentorRules
