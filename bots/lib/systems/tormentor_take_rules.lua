-- Shared bot system: pure Tormentor rules (#495), no bot API calls, so they are tested without a game.
--
-- Our Tormentor take runs in mode_assemble_with_humans_generic.lua: that file replaces Valve's assemble-with-humans
-- mode, and its GetDesire is above zero only for the take (`bot.tormentor_state` true, reason do_tormentor) or for the
-- lone scout walk that checks whether the Tormentor is up (state still false, reason scout_go). So "doing the
-- Tormentor" is that mode active while the state is on. It used to read BOT_MODE_SIDE_SHOP / BOT_MODE_WATCHER (the
-- upstream layout, where the Tormentor ran in a side shop mode file): game 204 shows the take as
-- `modes=assemble_with_humans:0.60` and side_shop 0 times, so the Tormentor branches never fired during a take, and
-- they fired during Valve's own watcher visits instead.
local TormentorRules = {}
-- The gather's rules (ACK_SECONDS, MIN_ALLIES), read by the TP hold and the start wait below.
local GatherRules = require(GetScriptDirectory() .. "/lib/systems/tormentor_rules")

-- BOT_MODE_ASSEMBLE_WITH_HUMANS is 15 in the game's bot API (docs/BOT_API_RUNTIME.md, the [SHy-API] dump).
TormentorRules.MODE = BOT_MODE_ASSEMBLE_WITH_HUMANS or 15

-- The retreat mode's Tormentor exemption (no retreat above 20% HP, like at Roshan) only holds in the Tormentor fight:
-- the bot's target is the Tormentor and it is within this distance of the Tormentor. A take also covers the walk across
-- the map and the wait at the gather spot, and distance alone can't tell the wait from the fight: the four gather spots
-- (Fu.GetTormentorWaitingLocation, bots/lib/general_utils/map_info.lua) are ~870 to ~1360 from their Tormentor.
TormentorRules.RETREAT_EXEMPT_RADIUS = 1600

-- Is a unit in this active mode, with this Tormentor state, on our Tormentor take?
function TormentorRules.IsTake(activeMode, tormentorState)
	return tormentorState == true and activeMode == TormentorRules.MODE
end

-- Does the retreat mode's Tormentor exemption hold? targetIsTormentor: the bot's target is the Tormentor.
function TormentorRules.RetreatExempt(distanceToTormentor, targetIsTormentor)
	return targetIsTormentor == true
		and distanceToTormentor ~= nil
		and distanceToTormentor <= TormentorRules.RETREAT_EXEMPT_RADIUS
end

-- The team's level bar for a call: cores on average at this level or more, and supports at this one.
TormentorRules.CORE_LEVEL = 13
TormentorRules.SUPPORT_LEVEL = 11

-- Average core and support level of the members that exist. levels[i] and isCore[i] for i = 1..count. A group with no
-- member averages 0, so it does not pass its bar (in a normal game slots 1..5 always hold 3 cores and 2 supports).
-- Also returns the old answer (coreOld, suppOld): a running sum that went back to 0 at every member under the bar,
-- divided by 3 and 2. It depended on the member order (cores 15, 12, 14 gave 4.7 and 14, 15, 12 gave 0), so one support
-- under 11 blocked the call for the whole team (game 207: `not-ready why=supp_lvl_low suppLvl=0.0`). Only the call-ok
-- line reads the old answer, to say when the old rule would have blocked.
function TormentorRules.LevelAverages(levels, isCore, count)
	local coreSum, coreCount, suppSum, suppCount = 0, 0, 0, 0
	local coreOld, suppOld = 0, 0
	for i = 1, count or 0 do
		local level = levels[i] or 0
		if isCore[i] then
			coreSum, coreCount = coreSum + level, coreCount + 1
			coreOld = level < TormentorRules.CORE_LEVEL and 0 or coreOld + level
		else
			suppSum, suppCount = suppSum + level, suppCount + 1
			suppOld = level < TormentorRules.SUPPORT_LEVEL and 0 or suppOld + level
		end
	end
	local coreAvg = coreCount > 0 and coreSum / coreCount or 0
	local suppAvg = suppCount > 0 and suppSum / suppCount or 0
	return coreAvg, suppAvg, coreOld / 3, suppOld / 2
end

-- Do the team's levels allow a call?
function TormentorRules.LevelsReady(coreLevel, suppLevel)
	return (coreLevel or 0) >= TormentorRules.CORE_LEVEL and (suppLevel or 0) >= TormentorRules.SUPPORT_LEVEL
end

-- Late game: after 40:00 (25:00 in Turbo) a call needs a group near the Tormentor already.
function TormentorRules.IsLate(time, turbo)
	return time > (turbo and 25 or 40) * 60
end

-- A late call needs this many allied heroes who can come: alive, at this HP or more, not in a fight, and able to reach
-- the Tormentor within LATE_ALLY_ETA seconds (walk, or TP to our tower nearest it: ObjectiveTravel.Eta).
-- LATE_ALLY_RADIUS is only the call-ok line's alliesNear4000= field now: the old count (allies already within 4000)
-- never reached 3 in 44 late minutes of game 215 (85 `not-ready why=late_few_allies coresNear=0 suppsNear=0`), since
-- the team stands at a lane or the enemy base, not next to its Tormentor, until a call is made.
-- LATE_ALLY_ETA: 30s walks ~9000-10000 at 300-330 speed, and a ready TP (3s channel) counts from anywhere; a choice.
-- LATE_FIGHT_RADIUS / LATE_FIGHT_HIT: an enemy hero this close, or a hit by one this recently, is a fight; choices.
TormentorRules.LATE_ALLY_MIN = 3
TormentorRules.LATE_ALLY_HP = 0.5
TormentorRules.LATE_ALLY_RADIUS = 4000
TormentorRules.LATE_ALLY_ETA = 30
TormentorRules.LATE_FIGHT_RADIUS = 1200
TormentorRules.LATE_FIGHT_HIT = 3

-- Can this ally come to a late call? etaSeconds: its time to the Tormentor (nil: unknown, does not count). busy: its
-- mode holds it elsewhere (TormentorRules.BusyHeld; nil: not busy).
function TormentorRules.LateAllyCanCome(alive, hpRatio, inFight, etaSeconds, busy)
	return alive == true
		and (hpRatio or 0) >= TormentorRules.LATE_ALLY_HP
		and not inFight
		and not busy
		and etaSeconds ~= nil
		and etaSeconds <= TormentorRules.LATE_ALLY_ETA
end

-- Who is busy for a call (#495, game 243). All 10 of Dire's calls ended `give-up why=declined` 7-22s after the call:
-- the call's desire (BOT_MODE_DESIRE_VERYHIGH, logged as `mode=15/0.58`) lost to a push (strength push 0.78 at t=1995
-- and t=3579, push group 0.70 at t=3601), a farm (Windrunner `farm/0.75` at t=2215) or a defend (0.77-0.94 at
-- t=2905-2922), and the allies that had entered the mode for the first seconds went back to it. An ally is busy while
-- its active mode is a defend (any desire: it holds a lane the defend system gave it, and an active mode's desire reads
-- 0.00 on some frames, `mode=push_tower_bot/0.00` at t=3614) or any other mode than ours above the call's top desire
-- (TormentorRules.CallDesire). A human is never read busy (his active mode is not a bot decision). The team push groups
-- (`group-join`) raise the push mode's desire, so the ally's mode and desire read them too; a committed call holds the
-- group push for the bots on it (TormentorRules.PushHoldCap).
-- The call's top desire is the do_tormentor branch's BOT_MODE_DESIRE_VERYHIGH (0.6 as global_overrides.lua sets it),
-- read at each call rather than at load, so it is the value the call returns whatever the load order.
function TormentorRules.CallDesire()
	return BOT_MODE_DESIRE_VERYHIGH or 0.6
end
TormentorRules.DEFEND_MODES = {
	[BOT_MODE_DEFEND_TOWER_TOP or 11] = true,
	[BOT_MODE_DEFEND_TOWER_MID or 12] = true,
	[BOT_MODE_DEFEND_TOWER_BOT or 13] = true,
}
-- Short names for the call-skip and late-gate lines (the mode numbers: docs/BOT_API_RUNTIME.md).
TormentorRules.MODE_LABEL = {
	[BOT_MODE_LANING or 1] = "laning",
	[BOT_MODE_ATTACK or 2] = "attack",
	[BOT_MODE_ROAM or 3] = "roam",
	[BOT_MODE_RETREAT or 4] = "retreat",
	[BOT_MODE_RUNE or 7] = "rune",
	[BOT_MODE_PUSH_TOWER_TOP or 8] = "push_top",
	[BOT_MODE_PUSH_TOWER_MID or 9] = "push_mid",
	[BOT_MODE_PUSH_TOWER_BOT or 10] = "push_bot",
	[BOT_MODE_DEFEND_TOWER_TOP or 11] = "defend_top",
	[BOT_MODE_DEFEND_TOWER_MID or 12] = "defend_mid",
	[BOT_MODE_DEFEND_TOWER_BOT or 13] = "defend_bot",
	[BOT_MODE_TEAM_ROAM or 16] = "team_roam",
	[BOT_MODE_FARM or 17] = "farm",
	[BOT_MODE_EVASIVE_MANEUVERS or 19] = "evasive",
	[BOT_MODE_ROSHAN or 20] = "roshan",
	[BOT_MODE_WARD or 22] = "ward",
	[BOT_MODE_OUTPOST or 26] = "outpost",
}
-- The busy label for this read ("push_bot", "defend_mid", ...), or nil when the ally is free now.
function TormentorRules.BusyNow(isBot, activeMode, modeDesire)
	if not isBot or activeMode == nil or activeMode == TormentorRules.MODE then
		return nil
	end
	if TormentorRules.DEFEND_MODES[activeMode] or (modeDesire or 0) > TormentorRules.CallDesire() then
		return TormentorRules.MODE_LABEL[activeMode] or ("mode" .. tostring(activeMode))
	end
	return nil
end
-- A busy read holds BUSY_HOLD seconds: the reads flip (game 243: Earthshaker's push read 0.70 at t=3601, 0.40 at
-- t=3603 and 0.70 again at t=3612), so one low read does not free an ally. An ally in our mode is on the call and is
-- not busy. The ally's record after this read: (at, why) of its last busy read; label: TormentorRules.BusyNow's answer
-- (with the desire, for the log). BUSY_HOLD is a choice (the gather's ACK_SECONDS).
TormentorRules.BUSY_HOLD = GatherRules.ACK_SECONDS
function TormentorRules.BusyRead(prevAt, prevWhy, activeMode, label, now)
	if activeMode == TormentorRules.MODE then
		return nil, nil
	end
	if label ~= nil then
		return now, label
	end
	return prevAt, prevWhy
end
function TormentorRules.BusyHeld(busyAt, now)
	return busyAt ~= nil and now >= busyAt and now - busyAt < TormentorRules.BUSY_HOLD
end
-- The late gate closed only because of busy allies (the call-skip line): fewer than LATE_ALLY_MIN can come, and the
-- busy ones that pass every other check would make up the number. busyBlocked: those busy allies.
function TormentorRules.BusyClosed(canCome, busyBlocked)
	return (canCome or 0) < TormentorRules.LATE_ALLY_MIN
		and (canCome or 0) + (busyBlocked or 0) >= TormentorRules.LATE_ALLY_MIN
end
-- The call waits for free allies before the bots set off (#495, game 243): while its acks have not started (the first
-- frame of the call, or again after a hold gate restarted them: X.RestartAcks), fewer than the gather's MIN_ALLIES
-- allies (the bot included) are alive and not busy, and one is busy: nil to go, or "busy_allies" (a CLOCK_HOLDS wait).
-- The late gate alone does not cover it: a call that is on already passes the gate (game 243 t=2922: on since a
-- base-siege hold at t=2908, it went with the four alive in a defend at 0.77-0.94), and before 40:00 there is no gate
-- (t=2004: assumed up while all five were in a strength push at 0.78). A human's call is kept.
function TormentorRules.StartWaitWhy(acksStarted, humanCalled, freeAllies, busyAllies)
	if acksStarted or humanCalled then
		return nil
	end
	if (busyAllies or 0) > 0 and (freeAllies or 0) < GatherRules.MIN_ALLIES then
		return "busy_allies"
	end
	return nil
end
-- No TP to the Tormentor before the allies answered (#495, game 243): 5 TPs went on calls given up 6-14s later
-- (Windrunner's travel TP at t=2922 and Earthshaker's TP scroll at t=2923, call age 0-1s; Death Prophet, Earthshaker
-- and Shadow Demon at t=3604-3606, call age 3-5s), all inside the first ACK_SECONDS, when every ally still counts as
-- coming.
-- An answer is not a commitment (#495, game 244): Dire's call at t=2566 had all five in our mode from its first second,
-- so Keeper of the Light's TP at t=2571 (call age 5) passed the answer check; at t=2574 Windrunner, Death Prophet and
-- Shadow Demon went to a base defence (`base-assign lane=top`), and the call was given up `why=declined` at t=2576.
-- In the answer time every free ally enters our mode with the call, so only the time after it shows who stays: the TP
-- also waits until MIN_ALLIES allies (the bot included) have answered without a break for COMMIT_SECONDS after the
-- answer time, so the first TP comes 10s into the call (t=2576 there: the three had left at t=2574, no TP).
-- callAge: seconds since the call's acks started (nil: not started); answered: allies at the spot or in our mode, the
-- bot included; committed: those of them committed (TormentorRules.IsCommitted). Returns nil (TP allowed),
-- "waiting-answers", "few-allies" (fewer than MIN_ALLIES answered) or "commit" (fewer than MIN_ALLIES committed).
function TormentorRules.TpHoldWhy(callAge, answered, committed)
	if callAge == nil or callAge < GatherRules.ACK_SECONDS then
		return "waiting-answers"
	end
	if (answered or 0) < GatherRules.MIN_ALLIES then
		return "few-allies"
	end
	if (committed or 0) < GatherRules.MIN_ALLIES then
		return "commit"
	end
	return nil
end
-- The answer streak of one ally: since (when it started) and seenAt (its last answered read). A gap of up to
-- COMMIT_GAP keeps the streak, because the mode flips on single frames (TormentorRules.SHORT_HOLD in
-- tormentor_rules.lua has the same reason); a longer gap ends it. COMMIT_SECONDS and COMMIT_GAP are choices, not game
-- data. Returns the new since, seenAt (nil, nil: no streak).
TormentorRules.COMMIT_SECONDS = 5
TormentorRules.COMMIT_GAP = 1
-- The TP hold's and the cancel's need (the gather's MIN_ALLIES), for the logs of bots/lib/systems/tormentor_tp.lua.
TormentorRules.TP_NEED = GatherRules.MIN_ALLIES
function TormentorRules.AnswerStreak(since, seenAt, answered, now)
	local kept = since ~= nil and seenAt ~= nil and now >= seenAt and now - seenAt <= TormentorRules.COMMIT_GAP
	if answered then
		if kept then
			return since, now
		end
		return now, now
	end
	if kept then
		return since, seenAt
	end
	return nil, nil
end
-- Is an ally committed: its streak (TormentorRules.AnswerStreak) still holds and has run COMMIT_SECONDS after the
-- answer time (callAt + ACK_SECONDS)? callAt: the acks' start (nil: no call).
function TormentorRules.IsCommitted(since, seenAt, callAt, now)
	if since == nil or seenAt == nil or callAt == nil then
		return false
	end
	if now < seenAt or now - seenAt > TormentorRules.COMMIT_GAP then
		return false
	end
	return now - math.max(since, callAt + GatherRules.ACK_SECONDS) >= TormentorRules.COMMIT_SECONDS
end
-- A TP channel to the Tormentor that the call no longer needs is cancelled (#495, game 244). The TP scroll channels 3s
-- (items.txt `item_tpscroll` AbilityChannelTime 3.0). callOn: the bot's call is still on; answered: allies on the call
-- now, the bot included (nil: no fresh read); defend: the bot's own mode is a defend, or our side needs us
-- (Fu.OurLaneThreatened, the read that already stops a Tormentor TP from starting). Returns "call-off", "defend",
-- "few-allies" or nil.
function TormentorRules.TpCancelWhy(callOn, answered, defend)
	if not callOn then
		return "call-off"
	end
	if defend then
		return "defend"
	end
	if answered ~= nil and answered < GatherRules.MIN_ALLIES then
		return "few-allies"
	end
	return nil
end
-- A defend or few-allies read must hold CANCEL_HOLD seconds (the mode flips on single frames); an ended call cancels at
-- once. why: TormentorRules.TpCancelWhy's answer; since: when the reads started. Returns cancel, the new since. A
-- choice, not game data.
TormentorRules.CANCEL_HOLD = 0.6
function TormentorRules.TpCancelHeld(why, since, now)
	if why == nil then
		return false, nil
	end
	if since == nil or since > now then
		since = now
	end
	return why == "call-off" or now - since >= TormentorRules.CANCEL_HOLD, since
end
-- Defend first (maintainer, 2026-12-24, on game 244: "yes defending is more important than tormentor"): a late call
-- (TormentorRules.IsLate) waits while all our tier-2 towers are down and all five enemies are alive. Game 244: Dire's
-- last T2 fell at 41:39; the call at t=2566 lost three of its five to a base defence 8s later (t=2574) and was given up
-- at t=2576. A wait, like base_threatened (CLOCK_HOLDS): a running call is held and no new call starts. isLate:
-- TormentorRules.IsLate; t2Alive: our tier-2 towers standing (nil: no read); enemiesAlive: enemy heroes alive (nil: no
-- read). Returns "defend_first" or nil.
TormentorRules.DEFEND_FIRST_ENEMIES = 5
function TormentorRules.DefendFirstWhy(isLate, t2Alive, enemiesAlive)
	if not isLate or t2Alive == nil or enemiesAlive == nil then
		return nil
	end
	if t2Alive > 0 or enemiesAlive < TormentorRules.DEFEND_FIRST_ENEMIES then
		return nil
	end
	return "defend_first"
end
-- The call-skip why=defend-first line: once per team every DEFEND_FIRST_LOG_GAP seconds while the wait holds (one table
-- for both teams, like TormentorRules.lateLogAt). Returns true when due. A choice.
TormentorRules.DEFEND_FIRST_LOG_GAP = 60
TormentorRules.defendFirstLogAt = {}
function TormentorRules.DefendFirstLogDue(stamps, team, now)
	local last = stamps[team]
	if last ~= nil and now >= last and now - last < TormentorRules.DEFEND_FIRST_LOG_GAP then
		return false
	end
	stamps[team] = now
	return true
end

-- The human's word (#495). A team with a human goes only once the human has pinged the Tormentor or our waiting spot, and
-- nobody told them so: game 252, 37:54, Dire had everything else, said nothing, and gave the call up after 151 s.
-- Maintainer, 2026-12-25: "don't bots chat team when they are going to tormentor? you may add bot ping too". So one bot
-- asks in team chat and pings the Tormentor, at most once every INVITE_SECONDS per team; coming there within
-- ANSWER_SECONDS of that counts as a yes too, like the ping. Both numbers are choices. It asks for an unseen Tormentor
-- too, once the bots of a team without a human would assume it is up (AssumedUp): of six games with a human (243 to 252),
-- in five the human's word was all that was missing 1 to 4 minutes before anybody saw it, or nobody ever did.
TormentorRules.INVITE_SECONDS = 300
TormentorRules.ANSWER_SECONDS = 60
-- team -> { at = DotaTime() of the last invitation, there = a human stood there when it came and has not left since,
-- came = the human came, answered = the go was logged }
TormentorRules.invites = {}

-- Was the human asked within INVITE_SECONDS?
function TormentorRules.AskedLately(invite, now)
	return invite ~= nil and now >= invite.at and now - invite.at < TormentorRules.INVITE_SECONDS
end

-- Why no bot asks now, or nil to ask: only when the team could set off at once after a yes. humansAlive: living humans of
-- the team; teamHealthy: X.IsTeamHealthy, the call's own health bar; free / busy: as in StartWaitWhy; teamCall: what
-- the team is on (X.TeamCallWhy), nil: nothing. Game 253, 34:25: the question came 2 s after a strength push had
-- started.
function TormentorRules.InviteWhy(invite, now, humansAlive, teamHealthy, freeAllies, busyAllies, teamCall)
	if TormentorRules.AskedLately(invite, now) then
		return "asked"
	end
	if (humansAlive or 0) == 0 then
		return "human-dead"
	end
	if not teamHealthy then
		return "health"
	end
	return teamCall or TormentorRules.StartWaitWhy(false, false, freeAllies, busyAllies)
end

-- Did the human come after that invitation? humansNear: humans of ours within 1600 of the Tormentor or our waiting spot.
-- One who stood there already has to ping it, or to leave and come back (invite.there, cleared here): he may only be
-- farming beside it, or have sent the team away from it with an X-ping (#222) a minute before.
function TormentorRules.CameAfterInvite(invite, now, humansNear)
	if invite == nil or now < invite.at or now - invite.at > TormentorRules.ANSWER_SECONDS then
		return false
	end
	if (humansNear or 0) == 0 then
		invite.there = false
		return false
	end
	return not invite.there
end

-- The late gate (#495). nil: go on; "late_few_allies": no new call. It stops only a bot that is not part of a running
-- call (callOn false). It used to return for every bot when at most one ally stood within 900 of the Tormentor: nobody
-- stands there before a call, so after 40:00 no call could start (game 207: 106 `not-ready why=late_no_allies`), and a
-- running call stopped for every bot still on the walk. A human near the Tormentor still lets a call start.
-- healthyAlliesNear: the allies who can come (LateAllyCanCome), the bot included.
function TormentorRules.LateGateWhy(isLate, callOn, humansNear, healthyAlliesNear)
	if not isLate or callOn or (humansNear or 0) > 0 then
		return nil
	end
	if (healthyAlliesNear or 0) >= TormentorRules.LATE_ALLY_MIN then
		return nil
	end
	return "late_few_allies"
end

-- The late-gate line ([SHy-TORMENTOR] late-gate): once per team when the answer (open / closed, and the reason after
-- the gate) changes, and at most once per LATE_LOG_GAP seconds. stamps: { [team] = { key =, at = } }, one table for
-- both teams (TormentorRules.lateLogAt: `require` caches this module once for every bot). Returns true when due.
TormentorRules.LATE_LOG_GAP = 20
TormentorRules.lateLogAt = {}
-- The same stamps for the assume-wait line (X.AssumeUp).
TormentorRules.assumeLogAt = {}
function TormentorRules.LateLogDue(stamps, team, key, now)
	local last = stamps[team]
	if last ~= nil and (last.key == key or now - last.at < TormentorRules.LATE_LOG_GAP) then
		return false
	end
	stamps[team] = { key = key, at = now }
	return true
end
-- The same stamps for the call-skip line (X.LogBusy).
TormentorRules.busyLogAt = {}

-- The late-gate line's label (#495, game 243): "open" when LATE_ALLY_MIN allies can come, "human" when only a human
-- near the Tormentor opens the gate (TormentorRules.LateGateWhy), "closed" otherwise. It used to read open whenever the
-- mode's reason this frame was not late_few_allies, so a line printed right after an earlier gate answered
-- (tormentor_cooldown, tormentor_declined, base_threatened) said open with canCome 0-2: 4 of 72 open lines in game 243.
function TormentorRules.LateGateLabel(canCome, humansNear)
	if (canCome or 0) >= TormentorRules.LATE_ALLY_MIN then
		return "open"
	end
	if (humansNear or 0) > 0 then
		return "human"
	end
	return "closed"
end

-- The team's right-click damage for the first take (X.IsGoodRighClickDamage in mode_assemble_with_humans_generic.lua):
-- the sum over the cores of each one's best reading of attack damage x attack speed, weighted by its damage rank in
-- the team (TormentorRules.RankedDamage): the strongest core counts DAMAGE_WEIGHT[1], the next two DAMAGE_WEIGHT[2] and
-- [3]. The bar (500) and the three weights are the mode's own values, unchanged. The weights went by lobby position
-- until game 273 (maintainer, 2026-12-27: "sure by damage rank"): at 44:01 and 46:05 a full-HP Dire of five read 469
-- and 492 against 500, because the human Weaver, its strongest core (raw 952-1044), counted a quarter as pos 2 and
-- Necrophos (raw 248) a half as pos 1; by rank the same readings make 645 and 691. Who is a core is unchanged (pos 1-3,
-- a human by his slot). Ranking gives the biggest weight to the biggest reading, so the total never falls below the
-- position-weighted one.
TormentorRules.DAMAGE_BAR = 500
TormentorRules.DAMAGE_WEIGHT = { [1] = 0.5, [2] = 0.25, [3] = 0.25 }
-- A reading is skipped (not stored as the core's best) while one of these timed buffs raises the core's damage or
-- attack speed, so one Bloodrage or Double Damage frame does not latch into the best for the rest of the game. The
-- names and what they raise are from the game's tooltips (local/game-data/2026-12-11, abilities_english.txt,
-- DOTA_Tooltip_<name>_Description: "attack speed", "base damage", "attack damage", "base attack time"). Not on it:
-- modifier_pudge_rotten_core ("base damage increased"; whether it is timed is unverified) and buffs that are not
-- timed (auras, passives, talents). Game 216: the old check skipped a core with any timed modifier at all (a Tango, a
-- Bottle, a slow, Phase Boots), so Radiant's number stayed 408-453 for 10 minutes (Puck's view 53) and never reached
-- the bar.
TormentorRules.DAMAGE_BUFFS = {
	"modifier_bloodseeker_bloodrage",
	"modifier_troll_warlord_battle_trance",
	"modifier_item_mask_of_madness_berserk",
	"modifier_ogre_magi_bloodlust",
	"modifier_sven_gods_strength",
	"modifier_ursa_overpower",
	"modifier_item_ancient_janggo_active",
	"modifier_item_boots_of_bearing_active",
	"modifier_alchemist_chemical_rage",
	"modifier_windrunner_focusfire",
	"modifier_clinkz_strafe",
	"modifier_rune_doubledamage",
	"modifier_sniper_take_aim_bonus",
	"modifier_templar_assassin_refraction_damage",
	"modifier_wisp_overcharge",
	"modifier_primal_beast_roared_self",
}
-- Huskar's Berserker's Blood is a passive (no modifier to name): his attack speed rises as his HP falls, so a reading
-- under this HP is skipped too (the old check's rule, kept).
TormentorRules.DAMAGE_HUSKAR_HP = 0.6

-- Why a core's reading is skipped now, or nil when it counts. hasModifier(name) answers for the core.
function TormentorRules.DamageSkip(unitName, hpRatio, hasModifier)
	if unitName == "npc_dota_hero_huskar" and (hpRatio or 1) < TormentorRules.DAMAGE_HUSKAR_HP then
		return "huskar-low-hp"
	end
	for _, name in ipairs(TormentorRules.DAMAGE_BUFFS) do
		if hasModifier(name) then
			return (string.gsub(name, "^modifier_", ""))
		end
	end
	return nil
end

-- One core's reading: attack damage x attack speed (not weighted: TormentorRules.RankedDamage weighs it by rank).
function TormentorRules.CoreDamage(attackDamage, attackSpeed)
	return (attackDamage or 0) * (attackSpeed or 0)
end

-- The team's damage from the cores' readings, weighted by rank (game 273, maintainer 2026-12-27: "sure by damage
-- rank"). readings: a list of { name =, damage = } (raw CoreDamage readings). Sorted high to low (a tie by name, so
-- every bot of the team prints the same order); rank i weighs DAMAGE_WEIGHT[i], and a fourth or later reading 0 (only
-- three cores; the team's table is never pruned, so a stale fourth entry must not count at full weight). Returns the
-- total and the ranked list { { name =, damage =, weight = }, ... } (TormentorRules.RankText prints it).
function TormentorRules.RankedDamage(readings)
	local ranked = {}
	for _, reading in ipairs(readings or {}) do
		ranked[#ranked + 1] = { name = tostring(reading.name), damage = reading.damage or 0 }
	end
	table.sort(ranked, function(a, b)
		if a.damage ~= b.damage then
			return a.damage > b.damage
		end
		return a.name < b.name
	end)
	local total = 0
	for i, entry in ipairs(ranked) do
		entry.weight = TormentorRules.DAMAGE_WEIGHT[i] or 0
		total = total + entry.damage * entry.weight
	end
	return total, ranked
end

-- The log field rank=<name>:<weight>,... ("-" with no reading).
function TormentorRules.RankText(ranked)
	local parts = {}
	for _, entry in ipairs(ranked or {}) do
		parts[#parts + 1] = string.format("%s:%.2f", entry.name, entry.weight or 0)
	end
	return #parts > 0 and table.concat(parts, ",") or "-"
end

-- The damage reading is taken at most once a second (X.SampleDamage), and the damage-parts line prints once a minute
-- per team (stamps: { [team] = at }, shared by every bot), from DAMAGE_LOG_FROM minutes before the first spawn.
TormentorRules.DAMAGE_SAMPLE_GAP = 1
TormentorRules.DAMAGE_LOG_GAP = 60
TormentorRules.DAMAGE_LOG_FROM = 5
TormentorRules.damageLogAt = {}
function TormentorRules.DamageLogDue(stamps, team, now, firstSpawnMinutes)
	if now < ((firstSpawnMinutes or 20) - TormentorRules.DAMAGE_LOG_FROM) * 60 then
		return false
	end
	local last = stamps[team]
	if last ~= nil and now - last < TormentorRules.DAMAGE_LOG_GAP and now >= last then
		return false
	end
	stamps[team] = now
	return true
end

-- Assume the Tormentor is up without a sighting (#495, game 215). The call starts only once a teammate has seen it
-- alive (within 350 of the spot), and the lone scout that goes to look needs the closest bot to be free (game 215:
-- 31-39 min `not-ready why=unseen`, games 200-215: `scout=far|not-closest|none`), so it could stay unseen all game.
-- upAt: when it should be back (first spawn, or our last kill / empty sighting plus the respawn time). ASSUME_GRACE
-- seconds after that (the scout's chance to look first) it is assumed up; only an enemy take since then makes the
-- guess wrong. A wrong guess ends at the spot: the first bot there that sees no Tormentor writes the kill time, which
-- ends the call for the team (X.IsTormentorAlive). lastBlankEnd: the team's last assumed call that ended without a
-- sighting (nil: none); no new guess for ASSUME_RETRY seconds after it, so a call that times out on the walk does not
-- restart at every retry. The minutes are the mode's own values (first spawn 20, 10 in Turbo; respawn 10, 5 in Turbo;
-- unverified against the game data); ASSUME_GRACE and ASSUME_RETRY are choices.
TormentorRules.ASSUME_GRACE = 60
TormentorRules.ASSUME_RETRY = 180
function TormentorRules.AssumedUp(now, killTime, firstSpawnMinutes, respawnMinutes, lastBlankEnd)
	if lastBlankEnd ~= nil and now - lastBlankEnd < TormentorRules.ASSUME_RETRY then
		return false
	end
	local upAt = firstSpawnMinutes * 60
	if (killTime or 0) > 0 then
		upAt = math.max(upAt, killTime + respawnMinutes * 60)
	end
	return now >= upAt + TormentorRules.ASSUME_GRACE
end

-- What keeps an assumed call from starting (nil: nothing): the checks the call makes next (the mode's do_tormentor
-- branch), so a guess is not made when nobody could go, which would end in the 60s timeout:
--   levels / damage  the team level bar (TormentorRules.LevelsReady) / right-click damage (X.IsGoodRighClickDamage)
--   allies           the first take needs all 5 alive; a later one 3 alive with 2 cores (the mode's ally bar)
--   health           an alive bot under half HP (X.IsTeamHealthy)
--   human            a human ally who has not said yes yet: last, so then only his word is missing and a bot asks for it
--                    (X.AskHuman)
-- X.AssumeUp adds "busy" after these (TormentorRules.StartWaitWhy).
function TormentorRules.AssumeBlockWhy(levelsOk, damageOk, humanMissing, killTime, aliveAllies, aliveCores, teamHealthy)
	if not levelsOk then
		return "levels"
	end
	if not damageOk then
		return "damage"
	end
	if (killTime or 0) == 0 then
		if (aliveAllies or 0) < 5 then
			return "allies"
		end
	elseif (aliveAllies or 0) < 3 or (aliveCores or 0) < 2 then
		return "allies"
	end
	if not teamHealthy then
		return "health"
	end
	if humanMissing then
		return "human"
	end
	return nil
end

-- How an assumed call ended, for the assumed-end line: "taken" (a take line printed after the assumption), "seen" (a
-- bot saw the Tormentor during it, no take), "empty" (the kill time was written without a sighting: the spot was
-- empty, or a timeout) or "ended" (the call ended otherwise: a gate, a give-up).
function TormentorRules.AssumedEndWhy(assumedAt, takenAt, seen, killTime)
	if (takenAt or -math.huge) >= assumedAt then
		return "taken"
	end
	if seen then
		return "seen"
	end
	if (killTime or 0) >= assumedAt then
		return "empty"
	end
	return "ended"
end

-- The old late gate, for the call-ok line only: late, at most one ally within 900 of the Tormentor, no human near.
function TormentorRules.OldLateBlocked(isLate, alliesAtTormentor, humansNear)
	return isLate == true and (alliesAtTormentor or 0) <= 1 and (humansNear or 0) == 0
end

-- The call-ok line's why: the old rules this call passes only through the new ones, or nil (nothing to log).
function TormentorRules.CallOkWhy(oldLevelsBlocked, oldLateBlocked)
	if oldLevelsBlocked and oldLateBlocked then
		return "levels-avg,late-allies"
	end
	if oldLevelsBlocked then
		return "levels-avg"
	end
	if oldLateBlocked then
		return "late-allies"
	end
	return nil
end

-- The take (#495). Its health says nothing: the Tormentor has 1 HP behind a shield (npc_units.txt npc_dota_miniboss
-- "StatusHealth" 1, miniboss_unyielding_shield), so it reads 100% until it is dead. The take line used to ask for a
-- read under 30% and never printed in 104 games (150 to 253). Now our hits say it: ours hit it within the last
-- TAKEN_WINDOW seconds, it is gone, its spot is in vision with an ally within TAKEN_RADIUS of it, and it has not just
-- changed its corner (TormentorRules.CornerLeft).
TormentorRules.TAKEN_WINDOW = 5
TormentorRules.TAKEN_RADIUS = 900

-- What the team's last hit on the Tormentor means now. hitAt: when it was (nil: nobody hit it); alive: it is still
-- there (its handle alive, or found near the bot); alliesNearSpot: allied heroes within TAKEN_RADIUS of the spot;
-- spotVisible: the spot is in our vision; sinceChange: seconds since it last changed its corner.
-- Returns "none" (no hit kept), "wait" (keep it), "drop" (forget it: too old) or "taken".
function TormentorRules.TakeOutcome(hitAt, now, alive, alliesNearSpot, spotVisible, sinceChange)
	if hitAt == nil then
		return "none"
	end
	if now - hitAt > TormentorRules.TAKEN_WINDOW then
		return "drop"
	end
	local seesSpot = spotVisible == true and (alliesNearSpot or 0) >= 1
	if not alive and seesSpot and sinceChange > TormentorRules.TAKEN_WINDOW then
		return "taken"
	end
	return "wait"
end

-- A started group goes on (#495, game 295 t=3123-3131): the start rule's "everyone coming" bar counts the allies on
-- the call, so an ally who came back to it (Sniper, 27 s away, back in the mode at t=3124) turned a met start
-- (here=4/4 cores=2) into a wait (4/5), and the four at the spot went between go and wait until the timeout. Once the
-- rule was met in this call (latchCall: the call's start then; latchHere / latchCores: the group then), it holds while
-- at least as many allies and cores are there; one who leaves ends it, one who comes does not.
function TormentorRules.GoHolds(latchCall, call, latchHere, latchCores, here, cores)
	return latchCall ~= nil
		and (call or 0) > 0
		and latchCall == call
		and (here or 0) >= (latchHere or math.huge)
		and (cores or 0) >= (latchCores or math.huge)
end

-- Who may read the take (#495, game 289): the team's hit time is shared (any ally attacking it sets it in every bot's
-- script), but "gone" is each bot's own read: a bot farther than the 1600 search has no handle and finds nothing, so it
-- read "taken" the moment the first hit landed (t=2799: Wisp 10556 from the spot, `taken secs=0 hitters=4`; Dire saw
-- it alive at the spot 16 s later). Now only a bot that saw it during this take (sawIt: it held its handle) and is
-- within TAKE_JUDGE_RADIUS of the spot may say taken; the others wait for its kill time. 1600: the mode's search.
TormentorRules.TAKE_JUDGE_RADIUS = 1600
function TormentorRules.TakeJudge(sawIt, dist)
	return sawIt == true and (dist or math.huge) <= TormentorRules.TAKE_JUDGE_RADIUS
end

-- A failed take (#495, game 303): ours stopped hitting it (TakeOutcome "drop": no hit for TAKEN_WINDOW, and it was
-- not taken) after one of the heroes who hit it died, or with most of them under FAILED_HP. Game 303 t=1735: four
-- Radiant heroes at level 13 hit it, Techies died to it at t=1743 with no enemy near, three were at 0.24-0.49
-- (`[SHy-RETREAT] tormentor-exempt-off` 1740-1741), and the call went on: at t=1755 it aimed at the next corner and
-- three TP'd for it. Its health says nothing (the 1 HP behind the shield, above), and a death or a hurt team alone is
-- no failure: game 280 t=2161, Wisp died at the spot and the take ended 3 s later (`taken secs=13`); games 265, 280
-- and 294 had most attackers under 0.5 in the seconds before `taken`. Only the stop tells them apart. hitters: our
-- heroes who hit it in this take; hurt: those alive who were under FAILED_HP while they hit it or are now; dead: those
-- dead now. FAILED_HP: the retreat's line for a bot out of the Tormentor fight (mode_retreat_generic.lua,
-- `tormentor-exempt-off` at hp < 0.5). FAILED_HP and "most" are choices. Returns "death", "hurt" or nil.
TormentorRules.FAILED_HP = 0.5
function TormentorRules.TakeFailed(outcome, hitters, hurt, dead)
	if outcome ~= "drop" or (hitters or 0) < 1 then
		return nil
	end
	if (dead or 0) >= 1 then
		return "death"
	end
	if 2 * (hurt or 0) > hitters then
		return "hurt"
	end
	return nil
end

-- Farm holds for a call (#495; maintainer, 2026-12-28, the adviser's version): once the call is made for the bot (its
-- Tormentor state on and the call's go mark set, callOn: bot._tormentorCallOn, set by X.ReadAcks the first time the
-- call passes its start wait and cleared only when the call ends), farm starts no new camp
-- and drops a lane wave at once; a camp it is finishing ends through farm's camp finish (#333, FarmRules.FinishFloor:
-- it starts with 4 s or less left, 6 s for the last two low creeps, holds at most 5 s at 0.64). Not the state alone:
-- a call that waits for busy or dead allies before it first goes holds no farm (game 301 waited 2.5 minutes); after
-- that the hold stays through the call's stays (game 314 t=1662-1711: the acks' start, which every stay clears, was the
-- old mark, so after `stay why=enemy-at-goodguys_tower1_bot` four camp picks came on a running call). Headless 306 t=2653-2670:
-- Bloodseeker picked camps at t=2653 and 2667 and Puck an ancient camp at 2658 during the call, which was given up as
-- declined at 2670; games 297 (t=2658) and 299 (t=3052, call age 7) gave up with only farming allies declined.
function TormentorRules.FarmHoldOn(state, callOn)
	return state == true and callOn ~= nil
end
-- A bot finishing its camp under the hold (farm stamps bot._tormentorFinishAt every desire of it) is coming to the
-- call (X.ReadAcks), so the answers, the commit streak and the TP cancel's count see it. FINISH_COMING: how fresh the
-- stamp must be (farm's desire runs every frame; a choice).
TormentorRules.FINISH_COMING = 1
function TormentorRules.FinishComing(finishAt, now)
	return finishAt ~= nil and now >= finishAt and now - finishAt <= TormentorRules.FINISH_COMING
end

-- An ally that went for the call is never read as declining it (#495, headless games 314 and 315). It went when it TP'd
-- for this call (bots/lib/systems/tormentor_tp.lua M.Stamp) or stayed on it until committed (TormentorRules.IsCommitted),
-- and the ack read (X.ReadAcks) used to count it only while it stood at the spot or ran our mode. Game 314 t=3451-3466:
-- Sniper and Techies TP'd (`tpscroll why=tormentor`), enemy heroes came to our base at t=3463 and the base defence took
-- Techies (`base-desire 0.00->0.70 why=lone-hold`); the call ended `give-up why=declined` at t=3466 with Techies in
-- declined=. Game 315: four bots travelled to it at t=2209, a Roshan call (`call desire=0.96 why=team-call`) took all
-- of them at t=2223, and all four were in declined= of the give-up at t=2241. Now such an ally, once out of our mode, is:
--   "away"    not busy (TormentorRules.BusyNow: no defend, no mode above the call's desire) and out for AWAY_GRACE
--             seconds or less: it still counts for the gather (a mode flip, a short detour on the way);
--   "pulled"  busy (a defend, a Roshan call, a push above the call), or out longer: it does not count, and a give-up it
--             causes says why=pulled by=<its mode> (TormentorRules.GiveUpWhy), not declined.
-- went: the ally went for this call; busyLabel: BusyNow's answer now; awaySince: when the ally was first read out of
-- our mode since its last answer (nil: now). Returns "away", "pulled" or nil (it never went: the old read).
-- AWAY_GRACE is a choice (the commit's COMMIT_SECONDS plus the TP channel and the walk of a short detour).
TormentorRules.AWAY_GRACE = 15
function TormentorRules.WentAck(went, busyLabel, awaySince, now)
	if not went then
		return nil
	end
	if busyLabel == nil and (awaySince == nil or now - awaySince <= TormentorRules.AWAY_GRACE) then
		return "away"
	end
	return "pulled"
end
-- The give-up's reason (X.GiveUpDeclined): "pulled" when an ally that went for the call was pulled away, by= a defend
-- among their modes first, else the first one; "declined" otherwise. pulledModes: the pulled allies' mode labels.
function TormentorRules.GiveUpWhy(pulledModes)
	if pulledModes == nil or #pulledModes == 0 then
		return "declined", nil
	end
	for _, label in ipairs(pulledModes) do
		if string.find(label, "defend", 1, true) == 1 then
			return "pulled", label
		end
	end
	return "pulled", pulledModes[1]
end

-- A committed call holds the team's strength push (#495, game 306): once the call is committed (TpHoldWhy says go,
-- or a bot TP'd for it: commitAt, the latest of the two, bots/lib/systems/tormentor_tp.lua M.Commit), no strength
-- push starts and none takes a bot on the call for COMMIT_HOLD seconds, or until the call ends (callOn). Game 306
-- t=2655-2670: Dire's call was committed by t=2664 (Earthshaker and Necrophos TP'd), and at t=2668 a strength push
-- (why=lead, target the T4) took Necrophos, Bloodseeker and Puck (push_mid/0.86); at t=2670 the call was given up as
-- declined, naming Necrophos: two TPs spent. A defend is no strength push and is not held. COMMIT_HOLD is a choice.
-- The hold lasts until the latest due time of the bots on the call, COMMIT_HOLD_MAX at most (#495, maintainer
-- 2026-12-29, question A on PR #497: "the others lgtm with default answers"): game 322 t=1935-1955, three TPs at
-- t=1935-1936 (Techies `tp for=tormentor eta=30`, Magnus eta=25), the 20 s ran out at t=1955 with nobody at the spot,
-- and a Roshan call (t=1952) took them; their due times (t=1961-1965) cover it. dueAt: the latest
-- bot.tormentor_due_at of the team's bots on the call (X.TrackClock: its arrival, or the go plus its walk, plus the
-- held seconds; nil: none read). COMMIT_HOLD stays the floor, so a group already there still gets its 20 s.
TormentorRules.COMMIT_HOLD = 20
TormentorRules.COMMIT_HOLD_MAX = 60
function TormentorRules.CommitHoldUntil(commitAt, dueAt)
	local secs = TormentorRules.COMMIT_HOLD
	if dueAt ~= nil and dueAt - commitAt > secs then
		secs = math.min(dueAt - commitAt, TormentorRules.COMMIT_HOLD_MAX)
	end
	return commitAt + secs
end
function TormentorRules.CommitHolds(callOn, commitAt, now, dueAt)
	return callOn == true
		and commitAt ~= nil
		and now >= commitAt
		and now <= TormentorRules.CommitHoldUntil(commitAt, dueAt)
end

-- The same commit holds the lane push of a bot on the call (#495 item 22): the strength hold above covers only the
-- strength push, and the five-alive group push (push.lua, `[SHy-PUSH] group-join why=ahead|ahead+outer`, 0.70-0.75)
-- outbids the call's 0.60 (BOT_MODE_DESIRE_VERYHIGH, global_overrides.lua) whenever the landed bots stand at a lane
-- front: the Tormentor spots sit by our bottom and top lanes, and the TP lands at the lane's tower. Games 325-435 (the
-- commit holds on): 48 of 131 Tormentor TPs were followed within 60 s by a `give-up why=pulled` naming the TP'd bot,
-- on 30 calls; 9 of them by=push_*, 8 of those after a group-join of the pulled bots (the others: 11 a defend, not
-- held on purpose, 4 attack, 3 retreat, 1 roshan, 1 roam, 1 other). Game 328 t=1806-1811: Magnus's TP to the bottom
-- T1 (`tpscroll why=tormentor`), the strength push held (`strength-hold why=tormentor-call secs=2 hold=42`), and at
-- t=1809 four of them `group-join lane=3 why=ahead+outer desire=0.75`; the call was given up `why=pulled
-- by=push_bot` at t=1811. Games 327 (t=2955-3011), 349 (t=1762-1784) and 362 (t=3047-3064) are the same.
-- While the commit holds, a bot whose own Tormentor desire (the mode's last answer, callDesire, read at callAt) is
-- fresh and above 0 gets a push desire under it, so our mode runs and the bot is in one of the two. The game reads the
-- running mode at 1.1 times the desire it returned (docs/BOT_API_RUNTIME.md), so a bot the push already has keeps it
-- unless the cap is under callDesire / PUSH_HOLD_FACTOR (the defend split's cap, defend_split_rules.lua, the same way).
-- A call that yields itself (a push window, a stay) answers 0 and holds nothing. pushDesire: the lane's push desire.
-- Returns the capped desire, or nil (not held). PUSH_HOLD_FRESH: the mode answers every frame (a choice, like
-- GO_FRESH); PUSH_HOLD_MARGIN: a choice, like the defend split's DEFENDER_MARGIN.
TormentorRules.PUSH_HOLD_FRESH = 1
TormentorRules.PUSH_HOLD_FACTOR = 1.1
TormentorRules.PUSH_HOLD_MARGIN = 0.02
function TormentorRules.PushHoldCap(pushDesire, callDesire, callAt, now)
	if type(pushDesire) ~= "number" or type(callDesire) ~= "number" or callAt == nil or callDesire <= 0 then
		return nil
	end
	if now < callAt or now - callAt > TormentorRules.PUSH_HOLD_FRESH then
		return nil
	end
	local cap = callDesire / TormentorRules.PUSH_HOLD_FACTOR - TormentorRules.PUSH_HOLD_MARGIN
	if pushDesire <= cap then
		return nil
	end
	return math.max(0, cap)
end

-- A bot clearing a wave at our tower (farm's wave watch claim, mode_farm_generic.lua FarmMode.WaveClaimDesire, which
-- comes before farm's Tormentor hold) keeps the claim during a call and counts as away, not declined (#495, maintainer
-- 2026-12-29, question B on PR #497). Game 322 t=1784-1799: Sniper cleared a creep wave at our bottom T2 on Radiant's
-- call (`wave-claim-keep kind=core`, `wave-result cleared=yes lasted=16`) and was in declined= of the t=1799 give-up.
-- claimAt: the claim's stamp (bot._waveClaimDesireAt, every farm desire while it holds). CLAIM_FRESH: a choice, like
-- FINISH_COMING.
TormentorRules.CLAIM_FRESH = 1
function TormentorRules.WaveClaimAway(claimAt, now)
	return claimAt ~= nil and now >= claimAt and now - claimAt <= TormentorRules.CLAIM_FRESH
end

-- The same commit holds a Roshan call (#495 Q31, maintainer 2026-12-29: "a Roshan call is held for 20 s after a
-- Tormentor call commits, as the strength push already is"; the TPs are spent). Headless 315 t=2209-2241: four bots
-- travelled to the call, a Roshan call (`why=team-call` 0.96) took all four at t=2223 and Roshan died to the other team;
-- game 322 t=1935-1955: three TPs for the call, a Roshan window call at t=1952 (`why=timer`, then team-call 0.96), and
-- the call was given up `why=pulled by=roshan`. Returns "tormentor-call" when the Roshan desire is held to 0, nil when
-- it goes on: desire, the Roshan mode's answer; holds, CommitHolds for a bot of the team (TormentorTp.CommitBy);
-- humanOrder, a human's Roshan ping or `!rosh` for the team (it goes first, as for the push's Roshan-first); taking, this
-- bot's Roshan take is under way (its commit, bot._roshCommitUntil, or it hits him in the Roshan mode). A defence is
-- not the Roshan mode, so it is never held.
function TormentorRules.RoshanHoldWhy(desire, holds, humanOrder, taking)
	if type(desire) ~= "number" or desire <= 0 or not holds or humanOrder or taking then
		return nil
	end
	return "tormentor-call"
end

-- A committed call renews its hold while the group stands at the Tormentor and goes (#495 Q50, maintainer 2026-12-29:
-- "a committed Tormentor call renews its 20 s hold while 3+ bots stand at the Tormentor with order=go"). Game 322
-- t=2056-2102: three TPs for the call at t=2056 (hold to t=2076), the five gathered and set off at t=2100 (`order=go
-- here=5/5`, 997-1263 from the Tormentor, 37-416 from the waiting spot), and a strength push took all five at t=2102;
-- the call was given up `why=pulled by=push_top` at t=2110. "At the Tormentor" is the gather's ring (the waiting spot's
-- 1600 or the Tormentor's 900, X.ReadAcks' here), since the group sets off from the waiting spot; "go" is the mode's
-- whole go side (go, approach, close-in, attack, hold), so a take that has begun stays held too.
-- GoFresh: an ally's go stamp (bot._tormentorGoAt / _tormentorGoCall, TormentorTp.RenewGo) is from this call and at
-- most GO_FRESH old. CommittedThisCall: the ally's commit stamp is from this call (its go mark, bot._tormentorCallOn).
-- GoRenews: GO_RENEW_MIN or more at go, and the call was committed. GO_FRESH is a choice (every Think stamps it).
TormentorRules.GO_RENEW_MIN = 3
TormentorRules.GO_FRESH = 1
function TormentorRules.GoFresh(goAt, goCall, callOn, now)
	return goAt ~= nil and callOn ~= nil and goCall == callOn and now >= goAt and now - goAt <= TormentorRules.GO_FRESH
end
function TormentorRules.CommittedThisCall(commitAt, callOn)
	return commitAt ~= nil and callOn ~= nil and commitAt >= callOn
end
function TormentorRules.GoRenews(goCount, committed)
	return committed == true and (goCount or 0) >= TormentorRules.GO_RENEW_MIN
end

-- No TP for the Tormentor to a corner the call leaves before the bot is there (#495, game 303). The call aims at the
-- next corner once it moves within GatherRules.NEXT_CORNER seconds (GatherRules.Aim), so a TP to the corner it is in
-- has to land with that much time left. Game 303 t=1790-1797: Invoker, Wisp and Sniper used TP scrolls to the top
-- corner 10 s before it moved to the bottom (the TP-scroll rule read the time of day, not the call's corner; the call
-- had aimed at the bottom since t=1755), and Invoker TP'd again to the bottom at t=1806. aimHalf: the call's corner
-- ("day" / "night"; nil: no call read, allowed); arriveSecs: the bot's travel time (ObjectiveTravel.Best); stays: the
-- Tormentor stays where they hit it (X.AimCorner).
function TormentorRules.TpCornerOk(aimHalf, now, arriveSecs, stays)
	if stays or aimHalf == nil or aimHalf ~= GatherRules.Half(now) then
		return true
	end
	return (arriveSecs or 0) <= GatherRules.CornerLeft(now) - GatherRules.NEXT_CORNER
end

-- Is a take under way? Ours hit it within TAKEN_WINDOW, and for at most TAKE_SECONDS: its shield grows back all the
-- time, so a team that is too weak would hit it forever (a choice). Then no timeout ends the call, nobody leaves for
-- the next corner, and the others hit on when somebody leaves the group.
TormentorRules.TAKE_SECONDS = 75
function TormentorRules.TakeRuns(hitSince, hitAt, now)
	return hitAt ~= nil and now - hitAt <= TormentorRules.TAKEN_WINDOW and now - hitSince <= TormentorRules.TAKE_SECONDS
end

-- Is the human's yes still good? It is for one call: for this Tormentor (yesFor: its kill time then) and not from
-- before the team's last give-up (yesAt before retryAt, when the next call may start). Game 253: the yes of t=2069
-- started another call at t=2341, long after the first one had timed out, and it ran until t=2710.
function TormentorRules.YesHolds(yesFor, yesAt, killTime, retryAt)
	return yesFor == killTime and (yesAt or -math.huge) >= (retryAt or 0)
end

-- How long after a change of its corner an empty spot is read as empty.
TormentorRules.SETTLE = 10

-- The call's timeout clock (#495, game 242). The timeout (TormentorRules.TIMEOUT_SECONDS of tormentor_rules.lua, 60s)
-- used to count from the call, and the walk takes 30-45s: game 242's t=2427 call (late-gate canCome=3) had one bot at
-- the spot by t=2446, all five held by `stay why=defend-lane2` from t=2453 to about t=2474, and every bot gave up at
-- t=2487, exactly 60s after the call, Windrunner still 9109 from the spot. Now the 60s count from a bot's first
-- arrival at the gather (within 1600 of the waiting spot or 900 of the Tormentor, the gather line's here=). Before it
-- arrives, from the time it should have arrived: the call plus its own walk time read once at the call
-- (ObjectiveTravel.Eta, capped at WALK_MAX). The seconds it spends behind one of the CLOCK_HOLDS gates (the waits that
-- restart the gather's acks: X.RestartAcks / X.HoldCall) do not count, since the call is on hold then. That is the
-- bot's own due time; the team's clock starts at the latest due time of the allies on the call (allyDue), so the bot
-- that got there first does not give up while the others are still on the way: with the Tormentor in view its give-up
-- writes the kill time, which ends the call for the whole team (the scout who saw it is always first). The clock never
-- runs past CLOCK_CAP seconds from the call start, so a call that nobody walks to (game 242 t=1945: no bot ever entered
-- the mode) still ends: at CLOCK_CAP, or, while a hold gate returns before the timeout check, on the first frame after
-- the gate lifts. WALK_MAX and CLOCK_CAP are choices.
TormentorRules.WALK_MAX = 60
TormentorRules.CLOCK_CAP = 180
TormentorRules.CLOCK_HOLDS = {
	base_threatened = true,
	base_siege = true,
	lane_threatened = true,
	smoke = true,
	["push-window"] = true,
	team_not_healthy = true,
	-- The start wait for busy allies (TormentorRules.StartWaitWhy, #495 game 243). It returns after the timeout check,
	-- so a call that waits gives up at CLOCK_CAP.
	busy_allies = true,
	-- Defend first (TormentorRules.DefendFirstWhy, maintainer 2026-12-24).
	defend_first = true,
}

-- Where a call's clock counts from (#495, game 301): the call's first "go" (wentAt: the first frame the mode returned
-- do_tormentor, past every start wait), or the call start (callAt) while it has not gone. A call that waited for busy
-- and dead allies from t=2212 set off at t=2347 and timed out at t=2351 on the old clock (clock=ally callSecs=139
-- atSpotSecs=-1 held=36). A call that never goes still ends at CLOCK_CAP from its start; one that went gets the walk and
-- the 60 s, and CLOCK_CAP from the go.
function TormentorRules.ClockFrom(callAt, wentAt)
	if wentAt ~= nil and wentAt > (callAt or 0) then
		return wentAt
	end
	return callAt
end

-- When the timeout's seconds start, and which clock that is ("arrived", "walk", "ally" or "cap"). callAt: the bot's call
-- start (> 0); walkEta: its walk time read at the call (nil: 0); arrivedAt: its first arrival (nil: not yet); held:
-- seconds behind a CLOCK_HOLDS gate since the arrival, or since the call before it; timeout: the 60s; allyDue: the
-- latest due time the other bots on the call published (nil: none). Without allyDue it is the bot's own due time (what
-- it publishes: never the allies' one, so a due time that falls at an arrival is not held up by an old read).
-- The give-up comes once now - start > timeout (tormentor_rules.lua TimeoutGiveUp, given this start).
function TormentorRules.TimeoutStart(callAt, walkEta, arrivedAt, held, timeout, allyDue)
	local start, why
	if arrivedAt ~= nil then
		start, why = math.max(arrivedAt, callAt), "arrived"
	else
		start, why = callAt + math.min(math.max(walkEta or 0, 0), TormentorRules.WALK_MAX), "walk"
	end
	start = start + math.max(held or 0, 0)
	if allyDue ~= nil and allyDue > start then
		start, why = allyDue, "ally"
	end
	local capStart = callAt + TormentorRules.CLOCK_CAP - (timeout or 60)
	if start > capStart then
		return capStart, "cap"
	end
	return start, why
end

-- A timeout ends the call for the whole team, like a declined gather, unless an ally is hitting the Tormentor (a bot
-- that never got there does not stop a take). Game 251: one Dire call ended four times, at t=2338, 2349, 2357 and 2399
-- (`give-up why=timeout clock=cap|cap|walk|ally callSecs=203|215|165|207`): the bots had joined it 57 s apart and each
-- read its own clock, so the last one held the call a minute after the first give-up.
--   alliesAttacking  our heroes hitting the Tormentor now
function TormentorRules.TimeoutForTeam(alliesAttacking)
	return (alliesAttacking or 0) == 0
end
-- The end of a call for the team: every member's call state goes off, a dead one's too (its stale state would start the
-- call again once the retry is over), and no call starts before retryAt (each bot's GetDesireHelper copies the latest).
--   members   the team's hero handles;  retryLen  the wait RetrySeconds doubles (nil after a timeout: not doubled)
function TormentorRules.EndTeamCall(members, retryAt, retryLen)
	for _, member in pairs(members) do
		member.tormentor_state = false
		member.tormentor_team_healthy = false
		if (member.tormentor_retry_at or 0) < retryAt then
			member.tormentor_retry_at = retryAt
			member.tormentor_retry_len = retryLen
		end
	end
end

-- The spot is empty (#495, game 242): during a call, a bot within EMPTY_RADIUS of the Tormentor with the spot in our
-- vision that has not seen the Tormentor in this call, and finds none in GetNearbyNeutralCreeps(1600), for EMPTY_HOLD
-- seconds in a row, ends the call at once: it writes the kill time like X.IsTormentorAlive, which used to need a bot
-- within 350 (a ranged group stops at attack range + 50 from the spot, ~650, and waited out the timeout).
-- EMPTY_RADIUS: the take line's radius, also the atSpot= count of the assumed-end line; the 1600 search reaches 700
-- past it. EMPTY_HOLD: one frame's empty read does not end a call. Choices.
TormentorRules.EMPTY_RADIUS = 900
TormentorRules.EMPTY_HOLD = 1
-- emptySince: when this bot's empty reads began (nil: the last read was not empty, or out of range / vision).
function TormentorRules.SpotEmpty(emptySince, now)
	return emptySince ~= nil and now - emptySince >= TormentorRules.EMPTY_HOLD
end

-- Lane creeps on the way (#495, game 276). The mode's Think hit an enemy lane creep in reach of any bot 800-1800 from the
-- Tormentor during a call, ahead of the gather and the take. In game 276 (t=1717-1732, Radiant's top call) Sniper stood
-- stood about 1580 from the waiting spot, in that band with the top wave near (`[SHy-STUCK] sniper
-- mode=assemble_with_humans action=2 moved=49 path=698 at=-6560,5610`); the likely reading (from the positions, no line
-- shows his target; the order line now does) is that he hit creeps from the 1600 ring of the gather count, so the start
-- rule flipped with him (in: 4 with 3 cores, or all 5 once Wisp came; out: one core short), and the others went back
-- and forth between the waiting spot and the Tormentor (Invoker and Techies within 160 of the waiting spot, moved 294
-- and 119 over 8 s) until a lane defence took them away at t=1732. Now only a bot that still waits for the gather hits a creep, and only
-- within WAIT_CREEP_RADIUS of the waiting spot: the creep search reaches 300 past its attack range, so a bot that steps
-- out to hit stays inside the 1600 ring. A gathered team and a take hit no creeps. 1300 is a choice.
TormentorRules.WAIT_CREEP_RADIUS = 1300
--   waiting   the bot is held at the waiting spot (the gather is short, or the corner is still to come)
--   waitDist  the bot's distance to the waiting spot
function TormentorRules.WaitCreepOk(waiting, waitDist)
	return waiting == true and (waitDist or math.huge) <= TormentorRules.WAIT_CREEP_RADIUS
end

-- An unseen Tormentor at attack range (#495). Think walked to attack range + 50 of the spot and then gave no order when
-- GetNearbyNeutralCreeps found no Tormentor there (out of vision, not there yet, or gone): a ranged bot stood ~650 from
-- the spot (see EMPTY_RADIUS). Now it walks on to APPROACH_RADIUS of the spot, where the Tormentor is in sight if it is
-- there and the empty checks (X.IsTormentorAlive, 350; SpotEmpty) read the spot. 300 is a choice.
TormentorRules.APPROACH_RADIUS = 300
--   seen  a Tormentor was found near the bot this think;  dist  the bot's distance to the spot
function TormentorRules.ApproachUnseen(seen, dist)
	return not seen and (dist or 0) > TormentorRules.APPROACH_RADIUS
end

-- The order line (#495, game 276): `[SHy-TORMENTOR] order=` names the branch of the mode's Think (wait, wait-creep,
-- scout, travel, go, approach, close-in, attack, hold, hold-unseen). It prints when the branch changes, or when it went
-- away and came back (flips >= 2), and at most every ORDER_LOG_GAP seconds per bot, so a branch that flaps every think
-- prints one line per gap with its flip count. Choices.
TormentorRules.ORDER_LOG_GAP = 3
--   logged  the order the last line named (nil: none in this call);  flips  branch changes since that line
function TormentorRules.OrderLogDue(logged, order, flips, loggedAt, now)
	if now - (loggedAt or -math.huge) < TormentorRules.ORDER_LOG_GAP then
		return false
	end
	return order ~= logged or (flips or 0) >= 2
end

-- The order line's call (#495, game 287): the throttle above belongs to one call, keyed by the call's start
-- (tormentorStartTime in the mode). It was keyed by the ack clock, which a stay gate restarts (X.RestartAcks) and the
-- next frame stamps again, so each restart began a new "call" and cleared the gap: game 287 t=3039-3042, Sniper
-- printed order=wait 14 times in 4 s while Fu.OurLaneThreatened held the call (stay why=defend-lane2). A scout's walk
-- (no call on, start 0) is keyed by the team's kill time, so each new look gets its own line. The key changes only
-- with a new call or a new kill time; the gap itself is kept across a change.
--   callStart  the call's start (0: no call);  killTime  the team's last kill time
function TormentorRules.OrderCallKey(callStart, killTime)
	if (callStart or 0) > 0 then
		return callStart
	end
	return -1 - (killTime or 0)
end

-- A hold at the spot (#495, game 286): the hold and hold-unseen branches gave no order, and the item think walks a bot
-- that stood idle for 5 s to its lane front (HandleIdleBotState, global_overrides.lua). Wisp at the empty spot was
-- walked ~350 out every 9 s and came back (t=2062-2083: approach / hold-unseen). Now a holding bot steps to a point
-- HOLD_STEP from the spot every HOLD_MOVE_GAP to 2 x HOLD_MOVE_GAP seconds: inside APPROACH_RADIUS, so it does not
-- start an approach again, and inside the 350 of the mode's near empty read. Choices.
TormentorRules.HOLD_STEP = 150
TormentorRules.HOLD_MOVE_GAP = 1

-- The cores' best right-click damage readings, shared by the team's five bots (#495, game 242): each bot used to keep
-- its own best readings, so the five views differed and one bot's view could stop the call another started (t=1945
-- Earthshaker `assumed-up damage=542`, t=1981 Windrunner `not-ready why=damage`, her damage-parts total=465). One
-- table per team ({ [playerId] = best }); `require` caches this module once for every bot (see lateLogAt).
TormentorRules.teamDamage = {}
function TormentorRules.TeamDamage(team)
	local best = TormentorRules.teamDamage[team]
	if best == nil then
		best = {}
		TormentorRules.teamDamage[team] = best
	end
	return best
end

return TormentorRules
