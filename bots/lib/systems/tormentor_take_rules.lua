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

-- Can this ally come to a late call? etaSeconds: its time to the Tormentor (nil: unknown, does not count).
function TormentorRules.LateAllyCanCome(alive, hpRatio, inFight, etaSeconds)
	return alive == true
		and (hpRatio or 0) >= TormentorRules.LATE_ALLY_HP
		and not inFight
		and etaSeconds ~= nil
		and etaSeconds <= TormentorRules.LATE_ALLY_ETA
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

-- The team's right-click damage for the first take (X.IsGoodRighClickDamage in mode_assemble_with_humans_generic.lua):
-- the sum over the cores of each one's best reading of attack damage x attack speed, weighted by position. The bar
-- (500) and the weights are the mode's own values, unchanged; the maintainer picks the bar from the next game's numbers.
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

-- One core's weighted reading: attack damage x attack speed, times the position's weight (1 for any other position).
function TormentorRules.CoreDamage(attackDamage, attackSpeed, position)
	return (attackDamage or 0) * (attackSpeed or 0) * (TormentorRules.DAMAGE_WEIGHT[position] or 1)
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
--   human            a human ally: the call waits for his ping or his sighting, so nothing is assumed for his team
--   allies           the first take needs all 5 alive; a later one 3 alive with 2 cores (the mode's ally bar)
--   health           an alive bot under half HP (X.IsTeamHealthy)
function TormentorRules.AssumeBlockWhy(levelsOk, damageOk, humanAlly, killTime, aliveAllies, aliveCores, teamHealthy)
	if not levelsOk then
		return "levels"
	end
	if not damageOk then
		return "damage"
	end
	if humanAlly then
		return "human"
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

-- The take line (#495): a bot that saw the Tormentor under this HP during a call, and sees it gone within TAKEN_WINDOW
-- seconds while an ally stands within TAKEN_RADIUS of the spot and the spot is in vision, logs the take. No line said
-- the Tormentor died before (the engine's end-of-game `tormentor_kills:` matched the Roshan kills in games 200-207).
TormentorRules.TAKEN_HP = 0.30
TormentorRules.TAKEN_WINDOW = 5
TormentorRules.TAKEN_RADIUS = 900

-- What a bot's last sight of the Tormentor means now. lastHp / lastSeenAt: its last read during a call (nil: none);
-- alive: the Tormentor is still there (its handle alive, or found near the bot); alliesNearSpot: allied heroes within
-- TAKEN_RADIUS of the spot; spotVisible: the spot is in our vision.
-- Returns "none" (nothing kept), "wait" (keep the read), "drop" (forget it: too old, or it was not low) or "taken".
function TormentorRules.TakeOutcome(lastHp, lastSeenAt, now, alive, alliesNearSpot, spotVisible)
	if lastHp == nil or lastSeenAt == nil then
		return "none"
	end
	if now - lastSeenAt > TormentorRules.TAKEN_WINDOW then
		return "drop"
	end
	if alive then
		return "wait"
	end
	if lastHp < TormentorRules.TAKEN_HP and (alliesNearSpot or 0) >= 1 and spotVisible == true then
		return "taken"
	end
	-- Gone at high HP (out of vision, or a stale handle), or nobody near to see it: wait for the window to pass.
	return "wait"
end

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
}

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
