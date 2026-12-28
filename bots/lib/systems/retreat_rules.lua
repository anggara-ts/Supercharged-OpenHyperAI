-- Shared bot system: pure retreat rules (no bot API calls), so they can be tested with real numbers.
local RetreatRules = {}

-- Low HP and being chewed by creeps or a tower, with no hero kill to finish (mode_retreat_generic.lua, creep-low).
-- Game 062, 17:34: Weaver stood in attack mode (0.71-0.74) in a creep wave and went from 13% to 3% HP in 3.5s
-- with no enemy hero near; the only creep rule (tag 369) needs the laning phase, 4+ creeps and a chase.
-- 25%: that wave took ~3% of her HP per second (10% in 3.5s), so 25% leaves ~8s, enough to walk out of
-- creep reach (and a hero turning up) with room to spare; the file uses 25% as its low line elsewhere too
-- (the Ancient-defence and laning-regen rules).
-- Once it fires, it holds for the caller's 3s window while HP stays under 35%, whichever mode is active (the creep
-- hit flag lapses 2s after the bot steps away, and attack or push would walk it straight back in); the window is
-- renewed while creeps or a tower are still in reach. Game 064, 42:04-42:13: the hold needed retreat to be the
-- active mode and let go as soon as nothing was in reach, and push mode (0.90) walked Death Prophet back under the
-- Radiant mid T3 at 16% HP, where she died.
-- A TP home while the rule holds is the escape: retreat stays up (0.98) for the whole channel and the window is
-- renewed through it, so no other mode takes over and cancels the TP with an order (retreat's Think is Valve's; in
-- game 064 the retreat TPs it was left alone for went through, e.g. Clinkz 20:32, 32% -> 88% HP 10s later).
-- Game 064, 42:05: the rule returned false while channeling, push took over during Death Prophet's TP and the TP was
-- lost. Other channels (not a TP) drop the rule, as before.
--   hp          HP ratio
--   creepHit    damaged by a creep in the last ~2s; towerHit: by a tower
--   canFinish   the bot's target dies to its next hit and the bot lives that long (mode_retreat_generic.lua)
--   channeling  the bot is channeling; teleporting: the channel is a TP (modifier_teleporting)
--   holding     the rule fired and its window has not run out
--   creepsNear  enemy creeps or an enemy tower still in reach
-- Returns: retreat now, renew the window.
RetreatRules.CREEP_LOW_HP = 0.25
RetreatRules.CREEP_LOW_RELEASE_HP = 0.35
function RetreatRules.CreepLowRetreat(hp, creepHit, towerHit, canFinish, channeling, holding, creepsNear, teleporting)
	if channeling then
		local keepTp = holding and teleporting == true
		return keepTp, keepTp
	end
	if canFinish then
		return false, false
	end
	if hp < RetreatRules.CREEP_LOW_HP and (creepHit or towerHit) then
		return true, true
	end
	if holding and hp < RetreatRules.CREEP_LOW_RELEASE_HP then
		return true, creepHit or towerHit or creepsNear
	end
	return false, false
end

-- Does the Roshan pit-leave rule (mode_retreat_generic.lua, tag 217: 0.70 within 2500 of the pit while
-- Fu.ShouldLeaveRoshanFight) apply to this bot? Game 065, t=126 / 398 / 2609: it fired for lane bots near the pit
-- (Clinkz 15%, Dark Willow 20%) and, 0.70 being under the creep-low rule's 0.98, cut a creep-low hold; for Primal
-- Beast at 14% it fired the second Roshan died (Fu.ShouldLeaveRoshanFight reads a dead Roshan as healthy), and
-- defend 0.94 outbid it and he TP'd into a defence at 15%.
--   nearPit      within 2500 of the pit
--   roshanAlive  Fu.IsRoshanAlive
--   sinceFight   seconds since the bot was last in Roshan mode, hitting Roshan or hit by him
--   latched      the rule already fired for this fight and the bot has not healed to 60% yet (stay out, as before)
-- Returns: applies, why ("fight", "latched", "far", "rosh-dead", "not-in-fight").
RetreatRules.ROSHAN_FIGHT_MEMORY = 5
function RetreatRules.RoshanLeaveApplies(nearPit, roshanAlive, sinceFight, latched)
	if not nearPit then
		return false, "far"
	end
	if not roshanAlive then
		return false, "rosh-dead"
	end
	if latched then
		return true, "latched"
	end
	if sinceFight <= RetreatRules.ROSHAN_FIGHT_MEMORY then
		return true, "fight"
	end
	return false, "not-in-fight"
end

-- A TP home under a death-preventing buff (#375): Shallow Grave (the bot can't drop below 1 HP) or False Promise
-- (damage is held until it ends). Game 119 11:17 and the 7132d75 game 69:44: Dazzle graved himself, every retreat
-- TP gate measured his HP loss as if he could die (`tp-skip why=dies ttd=1.2` with 5s of grave left) and his TP went
-- out with ~1s of grave left, so he died in the channel. The time to die under the buff is the buff's time left.
-- Game data (scripts/npc/heroes, 2026-12-11): dazzle_shallow_grave duration 4/4.5/5/5.5 (+1 talent), cast point 0.3;
-- oracle_false_promise duration 7/8.5/10 (+1.5 talent), cast point 0.3; items.txt item_tpscroll AbilityChannelTime
-- 3.0, DOTA_ABILITY_BEHAVIOR_ROOT_DISABLES (a root stops it as well as a stun).
-- Unverified: whether a hero that TPs home under False Promise lives through the held damage when it ends (it gets
-- the fountain's regen, doubled by heal_amp_pct 100, for the time left after the channel).

-- Seconds of the buff left. ownUntil: the end the caster noted when the bot cast it on itself (DotaTime() + cast point
-- + duration, Fu.NoteSaveCast); modLeft: the modifier's remaining time (0 when unread). The caller passes these only
-- while the bot has the modifier. Both known: the smaller (a noted order may have landed later than noted).
function RetreatRules.SaveBuffLeft(now, ownUntil, modLeft)
	local own = ownUntil ~= nil and ownUntil - now or 0
	local mod = modLeft or 0
	if own > 0 and mod > 0 then
		return math.min(own, mod)
	end
	return math.max(own, mod, 0)
end

-- Who leaves under the buff (maintainer, 2026-12-13: "huskar that is committing and being graved is the good combo.
-- huskar can't die when passive bonus is max"). Only a hero that cast the save on itself, or one that was already
-- retreating when the buff landed, TPs home; a hero fighting under an ally's grave keeps fighting.
-- Retreating at the landing: retreat was the active mode, or the retreat desire was at least GRAVE_RETREAT_DESIRE
-- within GRAVE_RETREAT_WINDOW seconds before the modifier was first seen (highAt: the last time it was; nil: never).
-- Decided once when the modifier is first seen (Fu.NoteSaveLanding), so the mode change the buff causes (retreat
-- switches off under a grave) doesn't flip it.
RetreatRules.GRAVE_RETREAT_DESIRE = 0.9
RetreatRules.GRAVE_RETREAT_WINDOW = 1.0
function RetreatRules.RetreatingAtLanding(retreatActive, now, highAt)
	if retreatActive then
		return true
	end
	return highAt ~= nil and now - highAt <= RetreatRules.GRAVE_RETREAT_WINDOW
end

-- TP home now? Only while the buff covers the whole channel, so the bot can't die before it lands; then the usual
-- TP gates (enemies near, allies fighting, the HP-loss death check, retreat mode) do not apply.
--   left      seconds of the buff left (0: no buff, no answer); channel: the TP channel (3s)
--   ttd       seconds until the bot reaches 0 HP at its HP loss rate (math.huge when it is not losing HP)
--   hp        HP ratio; homeDist: distance from the fountain
--   disabled  stunned, hexed, rooted or channeling: the TP can't be cast (or would end its own channel)
--   selfCast  the bot cast the save on itself (its own note, Fu.NoteSaveCast, is still running)
--   leaving   it was retreating when the buff landed (RetreatRules.RetreatingAtLanding)
-- Returns: tp, why (nil when there is no buff).
RetreatRules.GRAVE_TP_MARGIN = 0.5
RetreatRules.GRAVE_TP_HP = 0.35
RetreatRules.GRAVE_TP_HOME = 2500
function RetreatRules.GraveTp(left, channel, ttd, hp, homeDist, disabled, selfCast, leaving)
	if left == nil or left <= 0 then
		return false, nil
	end
	if not selfCast and not leaving then
		return false, "grave-fight"
	end
	if disabled then
		return false, "grave-disabled"
	end
	if left < channel + RetreatRules.GRAVE_TP_MARGIN then
		return false, "grave-short"
	end
	if homeDist < RetreatRules.GRAVE_TP_HOME then
		return false, "grave-home"
	end
	-- Losing HP fast enough to sit at the floor before the buff ends: dead when it ends unless it leaves.
	if ttd ~= nil and ttd <= left then
		return true, "dies"
	end
	if hp <= RetreatRules.GRAVE_TP_HP then
		return true, "low-hp"
	end
	return false, "grave-safe"
end

-- Would the bot die before its finishing hit lands? Then the retreat rules give no "finish the kill" exemption.
-- Game 064, 22:23: Alchemist at 18% HP with 5 enemy heroes on him stayed in the creep wave because an enemy near him
-- was one hit from death (creep-low-skip why=finish), and died the same second.
--   hp        the bot's HP ratio; health: its HP
--   hitting   enemy heroes that damaged it in the last second (spells too)
--   incoming  what those heroes can deal to it before its hit lands (the engine's estimate, ready spells included)
-- Under 20% HP with 2+ heroes on it the estimate is not trusted (game 064: a damage estimate 2s before read one
-- attacker and 4.5s to live; 5 heroes killed him 2s later).
-- Returns: dies first, why.
RetreatRules.FINISH_DENY_HP = 0.2
function RetreatRules.DiesBeforeFinish(hp, health, hitting, incoming)
	if hp < RetreatRules.FINISH_DENY_HP and hitting >= 2 then
		return true, "low-hp"
	end
	if hitting >= 1 and incoming >= health then
		return true, "burst"
	end
	return false, nil
end

-- Is a bot that is attacking outnumbered enough to break off (mode_retreat_generic.lua, hard retreat)?
--   allies   heroes of ours near it, itself and Meepo clones included (they fight), illusions not
--   visible  enemy heroes seen near it right now
--   recent   enemy heroes last seen near it in the past few seconds (vision flickers)
--   hp       its HP ratio; hit: damaged by a hero in the last ~2s; stronger: Fu.WeAreStronger
-- Below 60% HP the recent sightings count too: being caught matters more than being sure.
-- At 60%+ only enemies it can see, two more than us, while it is being hit. Game 038: the old rule sent
-- Mirana back at full HP with no enemy within 1200 (two lane opponents last seen within 2000), and Meepo
-- with 3 bodies against 2 (his clones were not counted), 156 times in one game.
function RetreatRules.HardRetreatOutnumbered(allies, visible, recent, hp, hit, stronger)
	local pressure = math.max(visible, recent)
	if hp < 0.6 then
		return allies <= 1 and pressure >= 2 or pressure >= allies + 1 and not stronger
	end
	return hit and visible >= allies + 2 and not stronger
end

-- Meepo's weakest body (#8, hero_meepo.lua X.ConsiderWeakPoof): a body that dies takes every body with it, so a
-- weak body leaves the fight by Poof while the others keep fighting.
--   hp       this body's HP ratio; hit: damaged by a hero in the last ~2s
--   enemies  enemy heroes near it (the caller counts within 1200, and within 1600 while the rule is on)
--   bodies   Meepo bodies alive, this one included (a lone body is a normal hero: no rule)
--   holding  the rule is already on for this body
-- Starts under 40% while a hero is hitting it, or under 25% with an enemy hero near. Once on, it stays until the
-- body is back at 45% or no enemy hero is near: "being hit" stops the moment it steps out of range, and the rule
-- would hand the body back to attack mode (0.95) on the next think.
function RetreatRules.MeepoWeakBody(hp, hit, enemies, bodies, holding)
	if bodies < 2 or enemies < 1 then
		return false
	end
	if holding then
		return hp < 0.45
	end
	return hp < 0.25 or hp < 0.4 and hit
end

-- The body a weak Meepo body Poofs to (#8). candidates: one table per other body with
--   hp        its HP ratio
--   enemies   enemy heroes within 1200 of it
--   dist      its distance from the weak body
--   fountain  its distance from our fountain
-- Safe: at 50% HP or more, no enemy hero near it, and 1200 or more away (a closer body stands in the same fight).
-- Of the safe bodies, the one nearest our fountain. Returns its index in candidates, or nil.
function RetreatRules.MeepoSafeBody(candidates)
	local best, bestFountain = nil, math.huge
	for i, body in ipairs(candidates) do
		if body.hp >= 0.5 and body.enemies == 0 and body.dist >= 1200 and body.fountain < bestFountain then
			best, bestFountain = i, body.fountain
		end
	end
	return best
end

-- A weak body's Poof, one order per decision (#8, game 195: rooted, the order was refused and decided again on every
-- think, ten times in one second). hero_meepo.lua asks for the outpost mode's hold first, because the retreat a weak
-- body is in is Valve's and its move order ends the 1.5s cast point; the order goes out once that mode is active or
-- MEEPO_WEAK_POOF_WAIT has passed (mode desires are read about 3 times a second).
--   s.age        seconds since the decision          s.sinceSend  seconds since the last order (nil: none yet)
--   s.sends      orders sent so far                  s.maxAge     how long the decision may stay open
--   s.ourMode    the outpost hold is the active mode s.casting    Poof is in its cast point now
--   s.cooldown   Poof is on cooldown                 s.castable   Poof is castable (mana, cooldown)
--   s.blocked    why it can't be cast now (rooted, disabled, target gone or unsafe), or nil
-- Returns "wait", "cast" (send the order now), "done" (Poof went out) or "drop" plus why.
RetreatRules.MEEPO_WEAK_POOF_WAIT = 0.4
function RetreatRules.MeepoWeakPoofStep(s)
	if s.sends > 0 and s.cooldown and not s.casting then
		return "done"
	end
	if s.casting then
		return "wait"
	end
	if s.blocked ~= nil then
		return "drop", s.blocked
	end
	if not s.castable then
		return "drop", "uncastable"
	end
	if s.age > s.maxAge then
		return "drop", "old"
	end
	if s.sends == 0 then
		if s.ourMode or s.age >= RetreatRules.MEEPO_WEAK_POOF_WAIT then
			return "cast"
		end
		return "wait"
	end
	-- Sent and not in the cast point: give the order a moment to start, then once more, then give up.
	if (s.sinceSend or 0) < 0.3 then
		return "wait"
	end
	if s.sends < 2 then
		return "cast"
	end
	return "drop", "cut"
end

return RetreatRules
