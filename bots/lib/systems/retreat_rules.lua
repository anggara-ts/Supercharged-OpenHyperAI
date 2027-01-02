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
--   opts        optional, game 099 (#294, #12):
--     secondsToDie  HP / the HP lost per second over the last ~2s (RetreatRules.SecondsToDie), nil when no loss
--     heroHit       damaged by an enemy hero in the last 2s: then the loss rate is a fight's, and the hero rules
--                   (hard retreat, duel) decide; the rate start applies only to creep / tower damage
--     releaseHp     the hold's release line when it started above the usual one (CreepLowReleaseHp)
--     towerNear     an enemy tower within 900 (the log's tower=)
--     tpLeft        seconds left on the TP channel
--     tpDropWhy     the why of a TP drop made earlier in this channel: the drop is kept
--     chipSeconds   seconds of the creep chip window (CreepLossTrack); chipLost: HP ratio lost in it
-- Game 099, 32:30-32:38 (#294): Dark Willow lost ~10% HP per second to 9 creeps on Radiant's bottom T3
-- (0.96 -> 0.71 -> 0.47 -> 0.30 in 7s, no enemy hero) and the rule only fires under 25%, about 2.5s from death at
-- that rate. Now it also starts when the creeps / tower kill the bot within CREEP_LOW_DIE_SECONDS; 25% stays the
-- floor. Game 099, 23:16 (#12): Dark Willow at 13% kept a TP home under 4 creeps with a tower on her
-- (creep-low tp-keep ... tower=true) and died 1s into the 3s channel: the TP is now dropped (walk out) when a
-- tower is on the bot or the HP loss rate kills it before the channel ends (RetreatRules.TpBreak).
-- Returns: retreat now, renew the window, why ("low", "fast", "chip", "hold", "tp-keep", "tp-drop-tower",
-- "tp-drop-dies", or nil when it does not fire).
RetreatRules.CREEP_LOW_HP = 0.25
RetreatRules.CREEP_LOW_RELEASE_HP = 0.35
-- 4.5s: game 062's Weaver wave (3% of HP per second) started the rule at 25% with ~8s to live, enough to walk out
-- of creep reach; game 099's base wave (~10%/s) left 2.5s at 25%. 4.5s is about a 700-range walk-out (creeps' own
-- reach, GetNearbyCreeps(700) in the caller) at 300 move speed with a turn, plus a hit or two on the way.
RetreatRules.CREEP_LOW_DIE_SECONDS = 4.5
-- A hold that started on the rate keeps until this much HP above where it started (or the window runs out, 3s
-- after the creeps are out of reach): otherwise it let go at the next think once the loss stopped and the defend
-- mode (0.94) walked the bot straight back into the wave.
RetreatRules.CREEP_LOW_RELEASE_GAIN = 0.1
RetreatRules.CREEP_LOW_RELEASE_MAX = 0.6
function RetreatRules.CreepLowReleaseHp(startHp)
	return math.min(
		RetreatRules.CREEP_LOW_RELEASE_MAX,
		math.max(RetreatRules.CREEP_LOW_RELEASE_HP, (startHp or 0) + RetreatRules.CREEP_LOW_RELEASE_GAIN)
	)
end
-- Steady creep chip (game 100, 4:00-4:26, #325 comment): Dark Willow lost HP to the Dire lane creeps from 98% to
-- 25% in 25s (about 3% per second, 14-28s to die at each read, far above the 4.5s "fast" line) and the rule only
-- started at 25%. Now it also starts under CREEP_CHIP_HP when the creeps / tower took at least CREEP_CHIP_LOST of
-- max HP over the last CREEP_CHIP_SECONDS or more of creep hits with no hero hit (RetreatRules.CreepLossTrack;
-- the caller passes it only with enemy lane creeps near, so a jungle camp does not start it). opts.chipSeconds,
-- opts.chipLost.
RetreatRules.CREEP_CHIP_HP = 0.5
RetreatRules.CREEP_CHIP_SECONDS = 5
RetreatRules.CREEP_CHIP_LOST = 0.1
-- The chip window: stamp { t, hp, seen } (hp a ratio) started at the first creep hit with no hero hit; restarted after
-- a hero hit, a gap of over a second between reads, or HP back over the start (a heal: counted from the new top).
-- Returns the new stamp (nil: no window), seconds in it, HP lost in it.
function RetreatRules.CreepLossTrack(stamp, now, creepHit, heroHit, hp)
	if not creepHit or heroHit then
		return nil, 0, 0
	end
	if stamp == nil or now < stamp.t or now - stamp.seen > 1 or hp > stamp.hp then
		return { t = now, hp = hp, seen = now }, 0, 0
	end
	stamp.seen = now
	return stamp, now - stamp.t, stamp.hp - hp
end
function RetreatRules.CreepLowRetreat(
	hp,
	creepHit,
	towerHit,
	canFinish,
	channeling,
	holding,
	creepsNear,
	teleporting,
	opts
)
	opts = opts or {}
	if channeling then
		if not (holding and teleporting == true) then
			return false, false, nil
		end
		-- A drop is kept for the rest of the channel (game 100, death_prophet t=2558 tp-drop why=dies, t=2559
		-- tp-keep at a slightly slower loss rate, and the TP went through): opts.tpDropWhy is the earlier drop's why.
		if opts.tpDropWhy ~= nil then
			return true, true, "tp-drop-" .. opts.tpDropWhy
		end
		local breakWhy = RetreatRules.TpBreak(towerHit or opts.towerNear, opts.secondsToDie, opts.tpLeft)
		return true, true, breakWhy ~= nil and "tp-drop-" .. breakWhy or "tp-keep"
	end
	if canFinish then
		return false, false, nil
	end
	if creepHit or towerHit then
		if hp < RetreatRules.CREEP_LOW_HP then
			return true, true, "low"
		end
		if not opts.heroHit and opts.secondsToDie ~= nil and opts.secondsToDie < RetreatRules.CREEP_LOW_DIE_SECONDS then
			return true, true, "fast"
		end
		if
			not opts.heroHit
			and hp < RetreatRules.CREEP_CHIP_HP
			and (opts.chipSeconds or 0) >= RetreatRules.CREEP_CHIP_SECONDS
			and (opts.chipLost or 0) >= RetreatRules.CREEP_CHIP_LOST
		then
			return true, true, "chip"
		end
	end
	local release = math.max(RetreatRules.CREEP_LOW_RELEASE_HP, opts.releaseHp or 0)
	if holding and hp < release then
		return true, creepHit or towerHit or creepsNear, "hold"
	end
	return false, false, nil
end

-- Should a bot in the creep-low rule drop (or not start) a TP home and walk out instead (game 099, 23:16, #12)?
--   towerOn       an enemy tower hit it in the last 2s or stands within 900: a tower shot or two ends a low-HP
--                 channel (Dark Willow, 13%, tower=true, dead 1s into the channel)
--   secondsToDie  RetreatRules.SecondsToDie (nil: no HP loss)
--   tpLeft        seconds left on the channel (nil: a full one, TP_CHANNEL)
-- Returns why ("tower", "dies") or nil (the TP is fine).
-- 3.0s: item_tpscroll's channel (game data, cited on #12 for the TP-worth rule); the caller reads the real time
-- left from modifier_teleporting when it can. The margin covers the hit that lands as the channel ends.
RetreatRules.TP_CHANNEL = 3.0
RetreatRules.TP_DIE_MARGIN = 0.5
function RetreatRules.TpBreak(towerOn, secondsToDie, tpLeft)
	if towerOn then
		return "tower"
	end
	if secondsToDie ~= nil and secondsToDie < (tpLeft or RetreatRules.TP_CHANNEL) + RetreatRules.TP_DIE_MARGIN then
		return "dies"
	end
	return nil
end

-- HP samples for the loss rate (game 099, #294): samples is a list of { t, hp } (oldest first) the caller keeps on
-- the bot; one sample every HP_SAMPLE_STEP, kept for HP_RATE_WINDOW. Returns the list.
RetreatRules.HP_RATE_WINDOW = 2.0
RetreatRules.HP_RATE_MIN_SPAN = 0.6
RetreatRules.HP_SAMPLE_STEP = 0.2
function RetreatRules.HpSample(samples, now, health)
	samples = samples or {}
	local last = samples[#samples]
	if last ~= nil and now < last.t then
		samples = {}
		last = nil
	end
	if last == nil or now - last.t >= RetreatRules.HP_SAMPLE_STEP then
		samples[#samples + 1] = { t = now, hp = health }
	end
	while #samples > 1 and now - samples[1].t > RetreatRules.HP_RATE_WINDOW do
		table.remove(samples, 1)
	end
	return samples
end

-- Seconds until death at the HP loss rate of the samples (HP / HP lost per second since the oldest one). nil when
-- the span is under HP_RATE_MIN_SPAN (too few samples, or a gap left only the new one) or no HP was lost.
function RetreatRules.SecondsToDie(samples, now, health)
	local first = samples ~= nil and samples[1] or nil
	if first == nil then
		return nil
	end
	local span = now - first.t
	if span < RetreatRules.HP_RATE_MIN_SPAN or span > RetreatRules.HP_RATE_WINDOW + RetreatRules.HP_SAMPLE_STEP then
		return nil
	end
	local lost = first.hp - health
	if lost <= 0 then
		return nil
	end
	return health / (lost / span)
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
-- switches off under a grave for a hero that fights on, RetreatRules.SaveBuffRetreatOff) doesn't flip it.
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

-- Does retreat switch off under the buff (#375, game 120 review)? Under a grave a hero can't die, so retreat lets go
-- while more than SAVE_BUFF_OFF seconds are left and the hero fights on (maintainer, 2026-12-13: "huskar that is
-- committing and being graved is the good combo"). But a hero that leaves under it (the same rule as the TP home:
-- it cast the save on itself, or it was retreating when the buff landed) kept losing its walk out: with retreat off,
-- Valve's evasive mode held it. Game 256, t=3230-3235: Dazzle graved himself at 26% HP, both death samples
-- `mode=evasive/1.00` at the same spot -2797,-3548, dead as the 5s grave ended; game 257 t=1302-1308: graved himself
-- at 43% HP, `before: mode=evasive/1.00`, dead at the end of it. A leaving hero keeps retreat on and walks home.
--   left      seconds left of the Shallow Grave / False Promise modifier (0 without one)
--   tping     it is channelling a TP, or the grave TP has just been ordered (Usage.GraveTp, bot._graveTpUntil)
--   selfCast, leaving: as in RetreatRules.GraveTp
-- Returns: off (retreat returns NONE), why: nil (no buff or too little left) | "tp" | "leave" | "fight".
RetreatRules.SAVE_BUFF_OFF = 3
function RetreatRules.SaveBuffRetreatOff(left, tping, selfCast, leaving)
	if left == nil or left <= RetreatRules.SAVE_BUFF_OFF then
		return false, nil
	end
	if tping then
		return false, "tp"
	end
	if selfCast or leaving then
		return false, "leave"
	end
	return true, "fight"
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

-- A healthy bot that HardRetreatOutnumbered says is outnumbered: break off above the attack mode, or stay for a kill?
-- Game 099, 34:01-34:08 (#159 item 5): Templar Assassin, full HP, 2 allies against 5 visible enemy heroes in
-- Radiant's jungle with Dire 2 of 5 alive, printed hard-retreat healthy-outnumbered (0.70); Valve's attack mode
-- (0.95) kept her in the fight and she died 7s later. In that game 14 of the 39 healthy-outnumbered lines were
-- followed by the bot's death within 10s, almost all in retreat (too late).
--   toKill  seconds for the bot and its allies near to kill its hero target (target HP / their estimated damage
--           per second over 3s); nil when it has no hero target in reach
--   toDie   seconds for the visible enemy heroes near to kill the bot (same estimate)
-- Stay (the old 0.70, under attack) only for a kill in reach: the target dies within OUTNUMBERED_KILL_SECONDS and
-- before the bot does. Otherwise leave at 0.98, over attack.
-- Deep in their side (game 216 fix, t=2751): Templar Assassin at full HP by the Radiant T4 printed
-- `hard-retreat healthy-outnumbered allies=1 visible=3 leave=false why=kill-in-reach toKill=0.9 toDie=2.4` and died
-- 2 s later to four heroes; Techies lived (the toKill read on him was wrong). deep: { enemyHalf (nearer their Ancient
-- than ours), inBase (within DEEP_BASE_RADIUS of their Ancient), visible, allies } (nil: the old rule). With visible
-- at allies + DEEP_MORE or more:
--   deep-base  inside their base: no stay (the plan's half-of-toDie bar alone would still stay at 0.9 / 2.4), unless the
--              kill is sure (why=sure-kill): toKill at most DEEP_SURE_KILL_SECONDS and under DEEP_SURE_KILL_SHARE of toDie.
--              Headless game 286 (2026-12-28 decision, #330 item 93: "yes we can try bots to finish the kill if it is
--              guaranteed"): Bloodseeker left `why=deep-base toKill=0.7 toDie=6.3` (t=4060, Magnus) and `toKill=0.7
--              toDie=6.2` (t=4362, Io), visible=3 allies=1, and both targets died 0-1 s later anyway. The target's HP
--              plays no part here; TA's 0.9 / 2.4 (over a quarter) still leaves.
--   deep-slow  in their half: the stay needs toKill under DEEP_KILL_SHARE of toDie, unless the target is under
--              DEEP_FINISH_HP (a finish: live game 236, 11:20, Bloodseeker left a ruptured Windranger at 13% HP with
--              toKill=1.5 toDie=1.9, visible=3 allies=1, and died 5 s later on the way out with no kill)
-- 3000 from the Ancient holds the T3s, T4s and barracks (TA died about 1980 from Site.radiant_ancient); the radius
-- and the share are choices, not game data.
-- Returns: leave, why ("kill-in-reach", "sure-kill", "no-target", "dies-first", "slow-kill", "deep-base", "deep-slow").
RetreatRules.OUTNUMBERED_KILL_SECONDS = 2.5
RetreatRules.OUTNUMBERED_LEAVE_DESIRE = 0.98
RetreatRules.DEEP_MORE = 2
RetreatRules.DEEP_KILL_SHARE = 0.5
RetreatRules.DEEP_FINISH_HP = 0.2
RetreatRules.DEEP_BASE_RADIUS = 3000
RetreatRules.DEEP_SURE_KILL_SECONDS = 1.0
RetreatRules.DEEP_SURE_KILL_SHARE = 0.25
-- deep.targetHp: the target's HP ratio (nil: unknown, no finish exception).
function RetreatRules.OutnumberedLeave(toKill, toDie, deep)
	if toKill == nil then
		return true, "no-target"
	end
	if toDie ~= nil and toKill >= toDie then
		return true, "dies-first"
	end
	if toKill > RetreatRules.OUTNUMBERED_KILL_SECONDS then
		return true, "slow-kill"
	end
	if deep ~= nil and (deep.visible or 0) >= (deep.allies or 1) + RetreatRules.DEEP_MORE then
		if deep.inBase then
			if
				toDie ~= nil
				and toKill <= RetreatRules.DEEP_SURE_KILL_SECONDS
				and toKill < toDie * RetreatRules.DEEP_SURE_KILL_SHARE
			then
				return false, "sure-kill"
			end
			return true, "deep-base"
		end
		local finish = deep.targetHp ~= nil and deep.targetHp < RetreatRules.DEEP_FINISH_HP
		if deep.enemyHalf and not finish and toDie ~= nil and toKill >= toDie * RetreatRules.DEEP_KILL_SHARE then
			return true, "deep-slow"
		end
	end
	return false, "kill-in-reach"
end

-- The deep-base sure-kill stay (OutnumberedLeave why=sure-kill) and what came of it within DEEP_STAY_RESULT_SECONDS
-- (logged by Retreat.DeepStayOpen / DeepStaySettle in mode_retreat_generic.lua). The kill counts whoever lands it and
-- wins over the bot's own death (a trade is result=kill with diedIn set).
RetreatRules.DEEP_STAY_RESULT_SECONDS = 6
-- stay: { at, killAt, diedAt }; botAlive / targetAlive: read this think. Returns the result once the window is over.
function RetreatRules.DeepStayResult(stay, now, botAlive, targetAlive)
	if stay.killAt == nil and targetAlive == false then
		stay.killAt = now
	end
	if stay.diedAt == nil and botAlive == false then
		stay.diedAt = now
	end
	if now - stay.at < RetreatRules.DEEP_STAY_RESULT_SECONDS then
		return nil
	end
	if stay.killAt ~= nil then
		return "kill"
	end
	return stay.diedAt ~= nil and "died" or "neither"
end

-- Leave before the first hit (game 103 fix, PR #330 item 5): of game 103's 15 healthy-outnumbered leave=true lines, 5
-- ended in the bot's death within 10s, with toDie 1.3-2.3s at the leave: the healthy rule waits for a hero hit, and by
-- then the bot is in reach of all of them. A bot that attacks (the caller's gate) at PRE_HIT_HP or more also leaves when
-- it sees enemy heroes >= allies + PRE_HIT_MORE within PRE_HIT_RADIUS before any hero hit, unless our side is
-- stronger (Fu.WeAreStronger); the caller then asks OutnumberedLeave, so a kill in reach still stays.
--   hp        the bot's HP ratio
--   hit       damaged by a hero in the last 2s (then the healthy rule decides)
--   visible   enemy heroes seen within PRE_HIT_RADIUS
--   allies    our heroes near, the bot counted (as HardRetreatOutnumbered)
--   stronger  Fu.WeAreStronger
-- Game 104 fix (#330 item 30): PRE_HIT_RADIUS 1200 -> 1600. Of game 104's 21 leave=true lines, 8 ended in the bot's
-- death within 10s, the pre-hit ones at toDie 1.4-2.2s: 1200 is inside the reach of Sniper and Lina, who hit from
-- outside the count. 1600 is the radius the code base uses as the largest for GetNearbyHeroes (the engine caps the
-- search there; unverified); the line is a choice.
RetreatRules.PRE_HIT_HP = 0.6
RetreatRules.PRE_HIT_RADIUS = 1600
RetreatRules.PRE_HIT_MORE = 2
function RetreatRules.PreHitLeave(hp, hit, visible, allies, stronger)
	return (hp or 0) >= RetreatRules.PRE_HIT_HP
		and not hit
		and not stronger
		and (visible or 0) >= (allies or 1) + RetreatRules.PRE_HIT_MORE
end

-- #317 diagnostic (game 096, 9:06-9:38): Zeus and Alchemist each stood alone in the top lane at full HP against Earth
-- Spirit, Dawnbreaker and Lich and died (`before: mode=laning hp=1.00`). The pre-hit leave (PreHitLeave) is asked only
-- for an attacking bot, and the healthy rule waits for a hero hit, so a laning bot at full HP is not walked out before
-- it is hit. This names that case so a game shows how often it happens: in the laning mode before LANE_LONE_UNTIL, no
-- ally near (allies counts the bot), not hit yet, and 3+ enemy heroes in sight or seen lately near it (pressure, the
-- hard retreat's max of the two counts).
RetreatRules.LANE_LONE_UNTIL = 600
RetreatRules.LANE_LONE_ENEMIES = 3
function RetreatRules.LaneLoneThree(laning, time, allies, pressure, hit)
	return laning == true
		and (time or math.huge) < RetreatRules.LANE_LONE_UNTIL
		and (allies or 1) <= 1
		and not hit
		and (pressure or 0) >= RetreatRules.LANE_LONE_ENEMIES
end

-- Leave on the time to die (game 104 fix, PR #330 items 5 and 30): the healthy rule and the pre-hit rule both wait for
-- two more enemy heroes than ours, and in game 104 the bot read toDie 0.8-2.2s by then (8 of 21 leave=true lines dead
-- within 10s). An attacking bot at PRE_HIT_HP or more, hit or not, now also leaves when the visible enemy heroes
-- within 1400 (the radius ours are counted in) outnumber ours by FAST_DEATH_MORE and their estimated damage
-- (GetEstimatedDamageToTarget over 3s, the same estimate as OutnumberedLeave's toDie) kills it in under
-- FAST_DEATH_SECONDS, unless our side is stronger. The caller then asks OutnumberedLeave, so a kill in reach still
-- stays. 4s is the plan's line, a choice.
--   toDie     seconds for those enemy heroes to kill the bot
RetreatRules.FAST_DEATH_SECONDS = 4
RetreatRules.FAST_DEATH_MORE = 1
-- The counts alone, before the caller pays for the damage estimate.
function RetreatRules.FastDeathCounts(hp, visible, allies, stronger)
	return (hp or 0) >= RetreatRules.PRE_HIT_HP
		and not stronger
		and (visible or 0) >= (allies or 1) + RetreatRules.FAST_DEATH_MORE
end
function RetreatRules.FastDeathLeave(hp, toDie, visible, allies, stronger)
	return RetreatRules.FastDeathCounts(hp, visible, allies, stronger)
		and toDie ~= nil
		and toDie < RetreatRules.FAST_DEATH_SECONDS
end

-- The outnumbered leave's hold (mode_retreat_generic.lua: OUTNUMBERED_LEAVE_DESIRE for 3s, a hero hit renews it).
-- Game 104, 18:36: Spirit Breaker left (why=pre-hit, 3 of ours against 5), the 3s ran out with the five still there,
-- and at 18:39 he attacked again (attack 0.95). Now, once the 3s are over, the hold goes on in LEAVE_RENEW steps while
-- the enemy heroes (seen, or last seen: vision flickers) still outnumber ours and our side is not stronger, up to
-- LEAVE_HOLD_MAX seconds from the leave, so a 2 v 3 at our own tower does not pin a bot in retreat. Choices.
--   untilAt   the hold's end; startedAt: when the leave started (nil: unknown, no extension)
--   freeKill  the finish exemption; pressure: max(seen, last seen) enemy heroes; allies: ours, the bot counted
--   hit       damaged by a hero in the last 2s
-- Returns keep, the new untilAt, and why ("held", "extended"; nil when dropped).
RetreatRules.LEAVE_HOLD = 3
RetreatRules.LEAVE_RENEW = 1
RetreatRules.LEAVE_HOLD_MAX = 9
-- Game 105 fix (#330): inside the first 3s an even count keeps the hold too (Huskar 30:35 left with 3 of ours against
-- 4, backed into a fourth ally, and the hold dropped at 4 against 4 about 2s in: defend 0.60 at 30:37, attack 0.95 at
-- 30:38, a new leave at 30:39 against 5). Only our side ahead ends it early; a hit renews it only while outnumbered.
-- A drop returns its why: "free-kill", "duel-take", "ahead" (inside the 3s), "even" / "stronger" / "cap" (past them),
-- "no-start".
-- Game 241 fix (PR #330, 33:31): Bloodseeker's hold from a 1 v 3 at t=1995 kept him walking off Keeper of the Light at
-- 27% HP (t=2008 `duel-take why=wins target=keeper_of_the_light toKill=1.8 toDie=4.3`): the last-seen count still
-- held Earthshaker (low, out of sight) and Windrunner, and Keeper's Blinding Light hit renewed the 3s, so the hold ran
-- to 16.6s while attack and retreat flipped 9 times. Two more arguments, at the end so older callers keep the old
-- behaviour:
--   visible  enemy heroes in sight (nil: the old reads, pressure only)
--   duel     the bot's own duel read: { take = true, age =, toKill =, toDie =, inReach = } (nil: none); see
--            RetreatRules.DuelTakeEndsHold
-- A clear duel take with no more enemies in sight than our heroes ends the hold ("duel-take"), and with visible given a
-- hit renews the hold only while the enemies in sight outnumber us (the target of a won duel hitting back is not a
-- reason to keep walking away; last-seen enemies still count for keeping the hold, not for renewing it).
function RetreatRules.LeaveHoldKeep(now, untilAt, startedAt, freeKill, stronger, pressure, allies, hit, visible, duel)
	if untilAt == nil then
		return false, nil, nil
	end
	if freeKill then
		return false, nil, "free-kill"
	end
	pressure, allies = pressure or 0, allies or 1
	if RetreatRules.DuelTakeEndsHold(duel, visible, allies) then
		return false, nil, "duel-take"
	end
	if now < untilAt then
		if pressure < allies then
			return false, nil, "ahead"
		end
		if hit and (visible or pressure) > allies then
			untilAt = math.max(untilAt, now + RetreatRules.LEAVE_HOLD)
		end
		return true, untilAt, "held"
	end
	if pressure <= allies then
		return false, nil, "even"
	end
	if stronger then
		return false, nil, "stronger"
	end
	if startedAt == nil then
		return false, nil, "no-start"
	end
	if now - startedAt >= RetreatRules.LEAVE_HOLD_MAX then
		return false, nil, "cap"
	end
	return true, now + RetreatRules.LEAVE_RENEW, "extended"
end

-- A duel read that ends the leave hold (game 241 fix, above): a take (bot._duelHeld, duel_rules.lua) read in the last
-- DUEL_END_AGE seconds, a kill in DUEL_END_TO_KILL seconds or less while we last DUEL_END_DIE_RATIO times that, the target
-- within the bot's attack range + 300 (inReach, read by the caller), and no more enemy heroes in sight than ours
-- (visible nil: no visible count, no end). duel: { take, age, toKill, toDie, inReach }.
RetreatRules.DUEL_END_AGE = 1
RetreatRules.DUEL_END_TO_KILL = 2.5
RetreatRules.DUEL_END_DIE_RATIO = 2
function RetreatRules.DuelTakeEndsHold(duel, visible, allies)
	if duel == nil or not duel.take or visible == nil then
		return false
	end
	if visible > (allies or 1) then
		return false
	end
	if (duel.age or math.huge) > RetreatRules.DUEL_END_AGE or not duel.inReach then
		return false
	end
	local toKill, toDie = duel.toKill, duel.toDie
	if toKill == nil or toDie == nil or toKill < 0 or toKill > RetreatRules.DUEL_END_TO_KILL then
		return false
	end
	return toDie >= RetreatRules.DUEL_END_DIE_RATIO * toKill
end

-- The laning creep-aggro retreat (mode_retreat_generic.lua tag 369: in the laning phase, going on a hero with 4+ enemy
-- creeps within 600 and a creep hit in 3s, retreat 0.6) cancels itself: once retreat is active the bot is no longer
-- "going on someone", so the next think drops it and attack wins back. Game 103, 8:39-8:57: Dark Willow swapped attack
-- 0.65 / retreat 0.60 (tag 369) 14 times (#330 item 1; the review called it a low-mana retreat, her mana was 0.02, but
-- the tag is this rule). Now it is kept CREEP_AGGRO_HOLD seconds from its start, whatever the mode.
-- holdUntil: the hold's end (nil: none). start: the rule's own conditions this think. Returns fire, the new holdUntil,
-- and whether it started now.
RetreatRules.CREEP_AGGRO_HOLD = 2
function RetreatRules.CreepAggroHold(now, holdUntil, start)
	if holdUntil ~= nil and now < holdUntil and now >= holdUntil - RetreatRules.CREEP_AGGRO_HOLD then
		return true, holdUntil, false
	end
	if start then
		return true, now + RetreatRules.CREEP_AGGRO_HOLD, true
	end
	return false, nil, false
end

-- The Ancient stay (mode_retreat_generic.lua tags 243 / 246; from the first commit, unchanged): while enemy units are
-- within 3200 of our Ancient and the bot within 4000 of it, retreat returns 0 (243: 2+ of us alive) or the low desire
-- (246: 1), so the bot is left to the base defence, unless they have 2+ more heroes alive than we do. It ran down to
-- 15% / 25% HP. Game 092, 37:45-37:58 (#140): Puck stood 10 s at 23% HP with every mode at 0, ~3500 from our Ancient
-- with Dire creeps on our high ground, while defend had just said base-not-needed. Maintainer (2026-12-29): "why would
-- they keep near ancient when low HP instead of healing in the fountain that is close?"; our default (not yet
-- confirmed by the maintainer): the stay holds only for a bot that is not hurt. hurt: the last stand's hurt line
-- (LastStandRules.Hurt: under 35%, held to 45%), so retreat and the last stand call the same bots hurt, and a healing
-- bot does not turn back at the line.
-- A hurt bot falls through to the other retreat rules (under 60% within 4000 of the fountain: 0.6, tag 350; the HP
-- formula otherwise); the last stand's own hurt hold (0.9) still keeps it in a defence that needs it.
-- Returns the tag that applies now (nil: none) and the tag the rule gave before #140 (for the log).
RetreatRules.ANCIENT_STAY_HP_BEFORE = { [243] = 0.15, [246] = 0.25 }
function RetreatRules.AncientStay(hp, hurt, aliveAllies, aliveEnemies)
	if aliveEnemies > aliveAllies + 1 then
		return nil, nil
	end
	local before = nil
	if aliveAllies >= 2 and hp > RetreatRules.ANCIENT_STAY_HP_BEFORE[243] then
		before = 243
	elseif aliveAllies >= 1 and hp > RetreatRules.ANCIENT_STAY_HP_BEFORE[246] then
		before = 246
	end
	if hurt then
		return nil, before
	end
	return before, before
end

-- Huskar's HP rewrite (mode_retreat_generic.lua, Berserker's Blood level 3+): HP above 0.2 with HP regen above 30 reads
-- as full HP ("regen"), and HP under 0.3 with an Armlet and no enemy hero within 1600 too ("armlet"). Game 105, 22:49-
-- 22:54: Huskar's retreat read desire 0.00 at hp 0.25 (the full-HP formula's answer) right after a duel leave and a
-- retreat hold, he went back to push mid at hp 0.27 and 0.09 with no enemy hero within 1600, and Sniper's Assassinate
-- killed him from 1877 away. Now no rewrite for HUSKAR_REWRITE_WAIT seconds after a retreat or a leave, nor while an
-- enemy hero was seen within HUSKAR_REWRITE_SEEN in the last HUSKAR_REWRITE_WAIT seconds. Both numbers are the game
-- 105 review's choice. The enemy-seen block applies only outside the attack mode (the lead's choice, pending the
-- maintainer): low HP is when Berserker's Blood is strongest, so a fight Huskar is in keeps the full-HP read, while the
-- game 105 death (push mode) is still covered. The after-retreat wait applies in every mode.
--   hp, regen      the HP ratio and HP regen per second; armlet: he holds item_armlet
--   enemiesNear    enemy heroes within 1600 (the retreat mode's count)
--   sinceRetreat   seconds since the last retreat or leave (nil: none); seenNear: enemy heroes seen within 2000 in 5s
--   attacking      the bot's active mode is BOT_MODE_ATTACK (no enemy-seen block then)
-- Returns rewrite (true: read as full HP), why ("regen", "armlet"; nil: the rule does not apply), block (nil, or
-- "recent-retreat", "enemy-seen").
RetreatRules.HUSKAR_REWRITE_WAIT = 5
RetreatRules.HUSKAR_REWRITE_SEEN = 2000
function RetreatRules.HuskarHpRewrite(hp, regen, armlet, enemiesNear, sinceRetreat, seenNear, attacking)
	local why = nil
	if (hp or 0) > 0.2 and (regen or 0) > 30 then
		why = "regen"
	elseif (hp or 1) < 0.3 and (enemiesNear or 0) == 0 and armlet then
		why = "armlet"
	end
	if why == nil then
		return false, nil, nil
	end
	if sinceRetreat ~= nil and sinceRetreat < RetreatRules.HUSKAR_REWRITE_WAIT then
		return false, why, "recent-retreat"
	end
	if (seenNear or 0) > 0 and not attacking then
		return false, why, "enemy-seen"
	end
	return true, why, nil
end

-- The Aegis carrier stays (game 103 fix, #330): at 35:12-35:18 Death Prophet held the Aegis in a window with three
-- Radiant heroes dead and the creep-low retreat walked her out from under our T4's hits; the Aegis expired unused at
-- about 39:09. While the bot holds item_aegis and its HP ratio is above AEGIS_STAY_HP, the creep / tower low retreat
-- does not fire (a death costs the Aegis, not the hero). 0.15 is the lead's line, a choice. No window check: the
-- Aegis alone is the reason, and #87's window is not on main.
RetreatRules.AEGIS_STAY_HP = 0.15
function RetreatRules.AegisStay(hasAegis, hp)
	return hasAegis == true and (hp or 0) > RetreatRules.AEGIS_STAY_HP
end

-- The Aegis carrier's second life in a fight (#503). Live game 5282e6b, 45:37: Dire's Sniper held the Aegis at 96% HP
-- and left (`hard-retreat healthy-outnumbered ... allies=4 visible=5 why=fast-death toKill=2.2 toDie=2.2`), and four of
-- his allies died in the next 4s; 70:10-70:25 Radiant's Bloodseeker left with it twice (`why=fast-death toKill=3.5
-- toDie=2.9`, then `duel-leave why=loses toKill=4.0 toDie=3.7`). Maintainer: "when a hero is holding aegis, we need to
-- tune desire to escape ... running away wasted the opportunity to win the fight".
-- item_aegis (Valve datafeed, itemdata item_id=117: reincarnate_time 5, "full health and mana ... at the location where
-- you died"): the holder comes back AEGIS_REVIVE_SECONDS after dying, at the death spot, with full HP and mana. So
-- while the bot holds it, its time to die is about two lives plus the wait (the enemies are still there when it comes
-- back): toDie x 2 + 5.
RetreatRules.AEGIS_REVIVE_SECONDS = 5
function RetreatRules.AegisToDie(toDie)
	if toDie == nil then
		return nil
	end
	return toDie * 2 + RetreatRules.AEGIS_REVIVE_SECONDS
end

-- Does the Aegis carrier stay in a fight a leave rule (the healthy-outnumbered leave, the lost duel) would walk it out
-- of? Only while it holds the Aegis (the caller asks). It stays when its side kills the target within the Aegis time
-- to die, and it is not alone against AEGIS_ALONE_ENEMIES or more enemy heroes.
--   toKill   seconds for the bot (and its allies near) to kill its hero target; nil or <= 0: unknown, no stay
--   toDie    seconds for the enemy heroes near to kill the bot (one life); nil: unknown, no stay
--   allies   our heroes near, the bot counted (as HardRetreatOutnumbered); enemies: enemy heroes near
-- Returns stay, why ("fits"; "no-target", "no-read", "alone", "lost"), and the Aegis time to die (nil when unknown).
RetreatRules.AEGIS_ALONE_ENEMIES = 3
function RetreatRules.AegisFight(toKill, toDie, allies, enemies)
	local toDieAegis = RetreatRules.AegisToDie(toDie)
	if toKill == nil or toKill <= 0 then
		return false, "no-target", toDieAegis
	end
	if toDieAegis == nil then
		return false, "no-read", nil
	end
	if (allies or 1) < 2 and (enemies or 0) >= RetreatRules.AEGIS_ALONE_ENEMIES then
		return false, "alone", toDieAegis
	end
	if toKill >= toDieAegis then
		return false, "lost", toDieAegis
	end
	return true, "fits", toDieAegis
end

-- [SHy-RETREAT] aegis-fight: one line per changed decision, at most every AEGIS_FIGHT_LOG_SECONDS per bot (the time is
-- kept on the bot table as _aegisFightLogAt). rule: the leave it replaced (fast-death, pre-hit, dies-first, slow-kill,
-- no-target, duel-loses). Returns whether it printed.
RetreatRules.AEGIS_FIGHT_LOG_SECONDS = 3
function RetreatRules.LogAegisFight(bot, now, name, rule, toKill, toDie, toDieAegis, allies, enemies, hp)
	if now < (bot._aegisFightLogAt or -999) then
		return false
	end
	bot._aegisFightLogAt = now + RetreatRules.AEGIS_FIGHT_LOG_SECONDS
	pcall(
		print,
		string.format(
			"[SHy-RETREAT] t=%.0f %s aegis-fight why=%s toKill=%.1f toDie=%.1f toDieAegis=%.1f allies=%d enemies=%d hp=%.2f",
			now,
			name or "?",
			tostring(rule),
			toKill or -1,
			toDie or -1,
			toDieAegis or -1,
			allies or -1,
			enemies or -1,
			hp or -1
		)
	)
	return true
end

-- The high-ground bonus (mode_retreat_generic.lua: +0.15, and +0.05 per enemy hero on our high ground over our alive
-- count, while enemy heroes stand on our high ground and we are not stronger) is skipped for a healthy defender with
-- an ally beside it. Game 102: Keeper of the Light, 84-94% HP with allies near, read retreat 0.54-0.55 (that bonus
-- on top) against defend 0.55, and swapped defend / retreat / attack 11 times in t=1209-1225; at t=1366-1376 Keeper
-- (69-73% HP) and Huskar (86-88%) swapped defend 0.60 with retreat 0.41-0.52 at our top T3, 13 and 11 changes.
--   hp           the bot's own HP ratio (GetHealth / GetMaxHealth, not the retreat's regen-padded hpRatio)
--   defendAgo    seconds since the bot was last in a defend-tower mode (nil: never): the skip holds HG_DEFEND_MEMORY
--                seconds after defend lost a frame, so one retreat frame does not bring the bonus back at once
--   alliesNear   allied heroes within HG_DEFEND_ALLY_RADIUS, the bot itself not counted
--   hgEnemies    enemy heroes on our high ground (nil: not counted, the skip as before)
-- Game 103 fix (PR #330 item 24): 36 skips, all with one ally; Keeper of the Light died at 31:43 (skip at 31:33, 5 on
-- our high ground), Templar Assassin at 31:50 (skip at 31:48, 3) and Keeper at 35:07 (skip at 35:03, 3). No skip when
-- they outnumber us, the bot counted: hgEnemies >= alliesNear + 2 (2 of ours against 3). The plan's +3 (3 against 2
-- still skipped) would have kept two of those three skips.
-- HG_DEFEND_HP is 0.65, under the plan's 0.7: Keeper read 0.69 at t=1372 in that window. Choices, not game data.
RetreatRules.HG_DEFEND_HP = 0.65
RetreatRules.HG_DEFEND_MEMORY = 2
RetreatRules.HG_DEFEND_ALLY_RADIUS = 1200
-- The skip also drops the duel retreat hold (duel_rules.lua RetreatHold), but only a held desire under this: the duel
-- leave lift (DuelRules.LEAVE_DESIRE 0.75), the team-dying and lane danger lifts (0.96) and the outnumbered leave
-- (0.98) keep theirs.
-- Keeper's game 102 holds were 0.52-0.63.
RetreatRules.HG_DEFEND_HOLD_MAX = 0.75
RetreatRules.HG_OUTNUMBERED_BY = 2
function RetreatRules.SkipHighGroundBonus(hp, defendAgo, alliesNear, hgEnemies)
	if hgEnemies ~= nil and hgEnemies >= (alliesNear or 0) + RetreatRules.HG_OUTNUMBERED_BY then
		return false, "outnumbered"
	end
	return (hp or 0) >= RetreatRules.HG_DEFEND_HP
		and defendAgo ~= nil
		and defendAgo <= RetreatRules.HG_DEFEND_MEMORY
		and (alliesNear or 0) >= 1
end

-- A clear take (#330, maintainer 2026-12-27: "1 vs 3 low HP enemies should be triple kill"): the target dies in
-- CLEAR_TAKE_SECONDS or less and the bot lasts CLEAR_TAKE_RATIO times that or more. The numbers are the PR #330
-- suggestion of 2026-12-27 (live game bebd18b t=1768: Terrorblade's toKill 2.1 against toDie 15.4), a choice, not game
-- data. Read by DuelRules.FogClearTake and RetreatRules.ClearTakeStays.
RetreatRules.CLEAR_TAKE_SECONDS = 3
RetreatRules.CLEAR_TAKE_RATIO = 3
function RetreatRules.ClearTake(toKill, toDie)
	if toKill == nil or toDie == nil or toKill < 0 or toKill > RetreatRules.CLEAR_TAKE_SECONDS then
		return false
	end
	return toDie >= RetreatRules.CLEAR_TAKE_RATIO * toKill
end

-- The hurt hard retreat (HardRetreatOutnumbered under 60% HP, mode_retreat_generic.lua tag 201 over-attack / 202 hold)
-- counts heads: Terrorblade at 55% (live game bebd18b t=1768, `hard-retreat over-attack allies=1 pressure=3`) went
-- home from Dazzle at 45% with Earthshaker (0.77) and Naga Siren (under 0.3, in the fog) as the other two. It stays
-- instead when
--   - the bot's hero target is in reach and a clear take (ClearTake) on toKill (the target's HP over the damage of the
--     bot and its allies near, 3 s estimate) and toDie (the bot's HP over the damage of every enemy hero in sight
--     within 1400, 3 s estimate: the others in sight are in it), and
--   - the others (every pressure hero but the target, OthersWeight: each by its HP share, unread ones whole) weigh
--     less than our heroes near (othersWeight < allies): one full-HP other against a lone bot still leaves.
-- Returns stay and why ("clear-take" | "slow-kill" | "heavy" | "no-target").
function RetreatRules.ClearTakeStays(toKill, toDie, othersWeight, allies)
	if toKill == nil then
		return false, "no-target"
	end
	if not RetreatRules.ClearTake(toKill, toDie) then
		return false, "slow-kill"
	end
	if othersWeight == nil or othersWeight >= (allies or 1) then
		return false, "heavy"
	end
	return true, "clear-take"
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

return RetreatRules
