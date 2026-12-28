-- Roshan take: a hurt hitter rotates out of Roshan's hits instead of leaving a short take (#404, game 132).
-- Game 132, t=3949-3966: Radiant (4 of 5 committed) gave up Roshan at 57%. Muerta (`rosh-leave why=fight hp=0.45`,
-- Roshan 0.82), Techies (0.38, Roshan 0.61) and Lina (0.37, Roshan 0.57) each left at about 40% HP: the old rule
-- (Fu.ShouldLeaveRoshanFight) sent a hero below 45% HP out of the pit until 60% while Roshan was above 50%, and they
-- TP'd home. Visage then dropped the take as few hitters, Dire took Roshan at t=3994 and the Aegis ended the game.
-- No enemy hero was near the pit (`enemies=0`, `finish-unsafe(pit=1 foes=0)`).
-- Roshan only hits one target at a time (npc_units.txt npc_dota_roshan: melee, AttackRange 150, AttackAcquisitionRange
-- 150, AttackRate 2.0; roshan_slam radius 350), so a hurt hitter steps out of his reach while he hits it and comes
-- back when he turns to someone else. Unverified: that Roshan turns to another hitter rather than following a target
-- that steps 600 away (the game files give his ranges, not his target choice). The take is left only when an enemy hero is near, the hitter is below
-- DANGER_HP, or the team's time to kill Roshan is unknown or too long.
-- Pure rules; the game glue is bots/lib/systems/roshan_rotate.lua.
local RoshanRotateRules = {}

-- Below this HP ratio a hitter leaves the take whatever the time to kill (a design line, not game data). The same as
-- RetreatRules.CREEP_LOW_HP: below it the retreat's creep-low rule takes a hero Roshan hits out of the Roshan mode.
RoshanRotateRules.DANGER_HP = 0.25
-- Roshan HP ratio at which the team has done 40% of him: from here finishing is strongly preferred.
RoshanRotateRules.DONE_HP = 0.6
-- The longest time to kill (seconds) that still rotates; and once the team has done DONE_HP.
-- Game 132: Roshan went 0.94 -> 0.82 in t=3943-3949 (about 41s to kill) with four hitters at 65 minutes (armor 56).
RoshanRotateRules.TTK_MAX = 60
RoshanRotateRules.TTK_MAX_DONE = 120
-- Enemy heroes (seen in the last 5s, Fu.GetLastSeenEnemiesNearLoc) within this of the pit or of the hitter end it.
RoshanRotateRules.FOE_RADIUS = 1600
-- A hitter further than this from the pit is not in the take (no rotate, the old rule).
RoshanRotateRules.TAKE_RANGE = 1600
-- Seconds out of Roshan's reach per step-out; renewed while he still hits the hitter.
RoshanRotateRules.ROTATE_SECONDS = 3
-- Where a rotating hitter stands: this far from Roshan toward the fountain (out of his 150 attack range and his
-- 350 slam radius, with room for his turn).
RoshanRotateRules.ROTATE_OFFSET = 600
-- A stepped-out hitter (rotating, or a step-out stamp) still counts in the take for this many seconds after its
-- stamp ends, within GRACE_RANGE of the pit.
RoshanRotateRules.GRACE = 5
RoshanRotateRules.GRACE_RANGE = 1600
-- The pit ring the Think counts as "in the pit" (mode_roshan_generic.lua: Fu.GetAlliesNearLoc(roshanLocation, 700)).
RoshanRotateRules.PIT_RING = 700
-- Roshan HP samples: kept for RATE_WINDOW seconds, one per SAMPLE_EVERY; a newest sample older than STALE is no
-- reading. A rise of more than RESET_RISE (a new Roshan, a heal) starts a new track.
RoshanRotateRules.RATE_WINDOW = 8
RoshanRotateRules.SAMPLE_EVERY = 0.5
RoshanRotateRules.STALE = 5
RoshanRotateRules.RESET_RISE = 0.02
-- The rate needs samples this many seconds apart.
RoshanRotateRules.MIN_SPAN = 2

-- Adds a Roshan HP sample (ratio 0..1 at time now) to track (a list of { at=, hp= }, oldest first; nil starts one).
-- Returns the track.
function RoshanRotateRules.NoteHp(track, now, ratio)
	track = track or {}
	local last = track[#track]
	if last ~= nil and ratio > last.hp + RoshanRotateRules.RESET_RISE then
		track = {}
		last = nil
	end
	if last ~= nil and now - last.at < RoshanRotateRules.SAMPLE_EVERY then
		return track
	end
	track[#track + 1] = { at = now, hp = ratio }
	while #track > 1 and now - track[1].at > RoshanRotateRules.RATE_WINDOW do
		table.remove(track, 1)
	end
	return track
end

-- Roshan's last known HP ratio, or nil when there is no sample within STALE seconds.
function RoshanRotateRules.LastHp(track, now)
	local last = track and track[#track]
	if last == nil or now - last.at > RoshanRotateRules.STALE then
		return nil
	end
	return last.hp
end

-- The team's damage rate on Roshan (HP ratio per second) over the track, or nil (stale, too short).
function RoshanRotateRules.DropRate(track, now)
	if track == nil or #track < 2 then
		return nil
	end
	local first, last = track[1], track[#track]
	if now - last.at > RoshanRotateRules.STALE then
		return nil
	end
	local span = last.at - first.at
	if span < RoshanRotateRules.MIN_SPAN then
		return nil
	end
	return math.max(0, (first.hp - last.hp) / span)
end

-- Seconds to kill Roshan at that rate: nil when unknown, math.huge when he is not losing HP.
function RoshanRotateRules.TimeToKill(roshHp, rate)
	if roshHp == nil or rate == nil then
		return nil
	end
	if rate <= 0 then
		return math.huge
	end
	return roshHp / rate
end

-- A hurt hitter (below the old leave line) while Roshan is above 50%: "rotate" (stay in the take, step out of his hits)
-- or "leave". hp: the hitter's HP ratio; roshHp: Roshan's; ttk: TimeToKill; foes: enemy heroes near.
-- Returns verdict, why ("foes", "danger", "no-ttk", "slow", "short").
function RoshanRotateRules.Verdict(hp, roshHp, ttk, foes)
	if (foes or 0) > 0 then
		return "leave", "foes"
	end
	if hp < RoshanRotateRules.DANGER_HP then
		return "leave", "danger"
	end
	if ttk == nil or roshHp == nil then
		return "leave", "no-ttk"
	end
	local cap = roshHp <= RoshanRotateRules.DONE_HP and RoshanRotateRules.TTK_MAX_DONE or RoshanRotateRules.TTK_MAX
	if ttk > cap then
		return "leave", "slow"
	end
	return "rotate", "short"
end

-- Roshan unseen at the pit (game 135, t=1990: all four hitters had stepped out in turn, Roshan read -1.00, the take
-- was re-checked as a new one and dropped at Roshan 11%; the next take came 350s later). A last seen Roshan HP at or
-- below LAST_LOW_HP, not older than LAST_LOW_AGE seconds, keeps the take going: no commit-fit re-check, no
-- nobody-acked drop. Longer than the 10s of the finishing memory (roshSeenHp) so a round of step-outs fits.
RoshanRotateRules.LAST_LOW_HP = 0.5
RoshanRotateRules.LAST_LOW_AGE = 15
function RoshanRotateRules.KeepLastSeen(ratio, age)
	if ratio == nil or age == nil or age < 0 then
		return false
	end
	return ratio <= RoshanRotateRules.LAST_LOW_HP and age <= RoshanRotateRules.LAST_LOW_AGE
end

-- Does an ally count as a hitter in the take? dist: its distance to the pit; outUntil: the end of its rotate or
-- step-out stamp (nil: none). In the pit ring always; a stepped-out ally within GRACE_RANGE while its stamp runs and
-- for GRACE seconds after.
function RoshanRotateRules.CountsInTake(now, dist, outUntil)
	if dist <= RoshanRotateRules.PIT_RING then
		return true
	end
	if outUntil == nil or dist > RoshanRotateRules.GRACE_RANGE then
		return false
	end
	return now <= outUntil + RoshanRotateRules.GRACE
end

-- Take turns tanking (#591). Live game on bebd18b, t=2242-2252 (37:22-37:32): Techies stepped out at 761 HP
-- (`step-out hp=761 roshDmg3s=540`) and held out for HP only regen could bring (`step-out-hold hp=794 need=945`, 832
-- at t=2249) while Terrorblade and Magnus tanked Roshan. Maintainer (2026-12-27): "bots should take turn tanking roshan. get out of the
-- pit a second then back into the pit if there is healthy ally tanking roshan. if all team are unhealthy, retreat".
-- A hitter is healthy when its HP is above HEALTHY_FACTOR times Roshan's damage to it over 3s: the margin the
-- step-out is made at (mode_roshan_generic.lua, stepOutFactor 1.75; a design line, not game data).
RoshanRotateRules.HEALTHY_FACTOR = 1.75
-- A stepped-out hitter is out at least this many seconds before it may go back ("get out of the pit a second").
RoshanRotateRules.TURN_MIN_OUT = 1
-- It goes back only with more HP than this many times Roshan's 3s damage to it: enough to step out again when he
-- turns back to it (a design line).
RoshanRotateRules.BACK_FACTOR = 1
-- The team leaves when nobody is healthy for this many seconds (one reading can catch a heal or a lifesteal late) ...
RoshanRotateRules.LEAVE_CONFIRM = 1.5
-- ... or at once when Roshan's target is dying (Urgent): its HP is at or under URGENT_FACTOR times his 3s damage to it,
-- dead in about 3.75s. Headless game 309 t=1447-1449: every hitter was under its need from t=1447, Invoker (Roshan's
-- target, 486 HP against 489 in 3s) waited out the 1.5s and died in the pit at t=1449 (stun=true). The walk out of his
-- 150 reach and 350 slam takes 1.2-1.8s at 325 move speed, and one bash stuns 1.65s (npc_abilities.txt roshan_bash,
-- roshan_slam): 1.25 leaves that time.
RoshanRotateRules.URGENT_FACTOR = 1.25
-- Is Roshan's target (hp HP, roshDmg3s his 3s damage to it) about to die? nil damage: unknown, not urgent.
function RoshanRotateRules.Urgent(hp, roshDmg3s)
	if hp == nil or roshDmg3s == nil or roshDmg3s <= 0 then
		return false
	end
	return hp <= roshDmg3s * RoshanRotateRules.URGENT_FACTOR
end
-- ... and stays off Roshan this long once it leaves: longer than the 15s Roshan-HP memories that keep a take going
-- (KeepTake's LAST_LOW_AGE, the step-out's roshSeenHp), so a hurt group does not walk straight back in.
RoshanRotateRules.LEAVE_SECONDS = 20
-- No team leave while Roshan is about to die: at or under FINISH_HP, or a time to kill of FINISH_TTK seconds or less
-- (the step-out's own exemption is Roshan above 8%). FINISH_TTK was 6 s; the maintainer chose 10 s (2026-12-28,
-- goodnight question 17) so a near-dead Roshan is not left at a few percent.
RoshanRotateRules.FINISH_HP = 0.1
RoshanRotateRules.FINISH_TTK = 10
-- A coming tank (#591, maintainer 2026-12-28, goodnight question 11; game 265 t=1818: the team leave with Techies and
-- Io hurt at Roshan 76% also sent back Magnus at 95% HP, 4364 away, and a respawned Bloodseeker). An ally in Roshan
-- mode beyond TAKE_RANGE and within COMING_RANGE, healthy against Roshan's hits, is on his way to tank: the hurt
-- hitters stand out of Roshan's reach and wait for him instead of leaving, for at most COMING_WAIT_MAX seconds (a
-- design line: 3000 at ~300 move speed is 10 s). No wait with an enemy hero near the pit.
RoshanRotateRules.COMING_RANGE = 3000
RoshanRotateRules.COMING_WAIT_MAX = 15
-- A coming tank walks in: his distance to Roshan may grow by at most COMING_GROW_MAX between two team readings at most
-- COMING_TREND_AGE seconds apart. An ally with no such earlier reading counts (every reading notes every ally within
-- COMING_RANGE, so that is one who came from further out); waiting a reading for him would let a hurt hitter's own
-- slow / no-ttk leave (RoshanRotate.Stay) fire first. Game 294 t=4994-5000: every Dire hero dropped Roshan
-- (`why=base-threat`, Roshan mode at desire 0), and Necrophos, 295 from him, walked out to 1695 in 6 s (about 115 a
-- reading) and was named the coming tank; a hero walking in at ~300 move speed shrinks it by ~150 a reading (design
-- lines).
RoshanRotateRules.COMING_GROW_MAX = 50
RoshanRotateRules.COMING_TREND_AGE = 2

-- Is a unit with hp HP healthy against roshDmg3s (Roshan's damage to it over 3s)? nil when the damage is unknown.
function RoshanRotateRules.Healthy(hp, roshDmg3s)
	if hp == nil or roshDmg3s == nil or roshDmg3s <= 0 then
		return nil
	end
	return hp > roshDmg3s * RoshanRotateRules.HEALTHY_FACTOR
end

-- Does a stepped-out hitter go back to hit? o = { outFor = seconds out, hp =, dmg3s = (its own HP and Roshan's 3s
-- damage to it), tankAlly = Roshan's attack target is an ally other than this hitter, tankHp =, tankDmg3s =,
-- tankDecoy = that ally is an illusion or a summon (it tanks whatever its HP), foes = enemy heroes near }. Returns back (bool), why: "back", "short", "foes", "no-tank", "tank-hurt", "own-low".
function RoshanRotateRules.TurnBack(o)
	if (o.outFor or 0) < RoshanRotateRules.TURN_MIN_OUT then
		return false, "short"
	end
	if (o.foes or 0) > 0 then
		return false, "foes"
	end
	if not o.tankAlly then
		return false, "no-tank"
	end
	if not o.tankDecoy and RoshanRotateRules.Healthy(o.tankHp, o.tankDmg3s) ~= true then
		return false, "tank-hurt"
	end
	if o.hp == nil or o.dmg3s == nil or o.hp <= o.dmg3s * RoshanRotateRules.BACK_FACTOR then
		return false, "own-low"
	end
	return true, "back"
end

-- Is nobody in the take healthy enough to tank? hitters: a list of { hp =, dmg3s = } (allies in the take); roshHp:
-- Roshan's HP ratio (nil: unknown); ttk: TimeToKill (nil: unknown); decoy: Roshan is hitting an allied illusion or
-- summon (it tanks for the team). A hitter whose damage is unknown counts as healthy.
-- Returns leave (bool), why: "nobody-healthy", "healthy", "decoy", "finishing", "no-hitters".
function RoshanRotateRules.NobodyHealthy(hitters, roshHp, ttk, decoy)
	if hitters == nil or #hitters == 0 then
		return false, "no-hitters"
	end
	if decoy then
		return false, "decoy"
	end
	if roshHp ~= nil and roshHp <= RoshanRotateRules.FINISH_HP then
		return false, "finishing"
	end
	if ttk ~= nil and ttk <= RoshanRotateRules.FINISH_TTK then
		return false, "finishing"
	end
	for _, hitter in ipairs(hitters) do
		if RoshanRotateRules.Healthy(hitter.hp, hitter.dmg3s) ~= false then
			return false, "healthy"
		end
	end
	return true, "nobody-healthy"
end

-- Does an ally still want Roshan? roshanMode: its active mode is Roshan; desire: that mode's desire
-- (GetActiveModeDesire). A Roshan mode that dropped answers 0 and still runs (its Think walks the hero out of the pit:
-- `think-hold why=desire0`), so the mode alone is not a take (game 294 t=4994-5000).
function RoshanRotateRules.LiveAnswer(roshanMode, desire)
	return roshanMode == true and (desire or 0) > 0
end

-- Has an ally dropped Roshan? Its Roshan mode answers 0 (the drop). A stepped-out stamp or a last swing at Roshan
-- does not keep it in the take then (headless game 306 t=2923-2925: Radiant dropped Roshan for base-threat; Magnus,
-- stepped out at 0.42 HP, still read the take and started a team leave over himself alone,
-- list=magnataur:1082/1086). A hero in another mode (retreat while stepped out) has not dropped.
function RoshanRotateRules.Dropped(roshanMode, desire)
	return roshanMode == true and (desire or 0) <= 0
end

-- Is an ally a coming tank? dist: its distance to Roshan; roshanMode: it is in Roshan mode; hp, dmg3s: its HP and
-- Roshan's 3s damage to it (Healthy); desire: its Roshan mode's desire (LiveAnswer); lastDist, lastAge: its distance at
-- the previous team reading and that reading's age in seconds (nil: none). Only an ally beyond the take (TAKE_RANGE)
-- and within COMING_RANGE, still wanting Roshan, and walking in (COMING_GROW_MAX).
-- Returns coming (bool), why: "coming", "band", "not-roshan", "hurt", "desire0", "leaving" (the distance grew).
function RoshanRotateRules.IsComingTank(dist, roshanMode, hp, dmg3s, desire, lastDist, lastAge)
	if not roshanMode or dist == nil then
		return false, "not-roshan"
	end
	if dist <= RoshanRotateRules.TAKE_RANGE or dist > RoshanRotateRules.COMING_RANGE then
		return false, "band"
	end
	if RoshanRotateRules.Healthy(hp, dmg3s) ~= true then
		return false, "hurt"
	end
	if not RoshanRotateRules.LiveAnswer(roshanMode, desire) then
		return false, "desire0"
	end
	if
		lastDist ~= nil
		and lastAge ~= nil
		and lastAge <= RoshanRotateRules.COMING_TREND_AGE
		and dist > lastDist + RoshanRotateRules.COMING_GROW_MAX
	then
		return false, "leaving"
	end
	return true, "coming"
end

-- Does the team wait for a coming tank instead of leaving? leave: this reading's NobodyHealthy verdict; coming: the
-- number of coming tanks (IsComingTank); foes: enemy heroes near the pit; since: when this wait started (nil: none).
-- Returns wait (bool), why ("wait", "take-ok", "no-tank", "foes", "cap") and the new since. since is kept until the
-- take is healthy again (leave false), so a wait that ran out is not started again in the same take.
function RoshanRotateRules.WaitForTank(leave, coming, foes, since, now)
	if not leave then
		return false, "take-ok", nil
	end
	if (foes or 0) > 0 then
		return false, "foes", since
	end
	if (coming or 0) == 0 then
		return false, "no-tank", since
	end
	since = since or now
	if now - since > RoshanRotateRules.COMING_WAIT_MAX then
		return false, "cap", since
	end
	return true, "wait", since
end

-- One team's leave state across readings: state = { since =, untilAt = } (nil: none); leave: this reading's
-- NobodyHealthy verdict; urgent: Roshan's target is dying (Urgent). A verdict held LEAVE_CONFIRM seconds, or an urgent
-- one at once, starts a leave of LEAVE_SECONDS; a running leave is kept to its end whatever the readings. Returns the
-- new state, leaving (bool), started (bool: this reading started it).
function RoshanRotateRules.TeamLeaveStep(state, now, leave, urgent)
	state = state or {}
	if state.untilAt ~= nil and now < state.untilAt then
		return state, true, false
	end
	state.untilAt = nil
	if not leave then
		state.since = nil
		return state, false, false
	end
	state.since = state.since or now
	if urgent or now - state.since >= RoshanRotateRules.LEAVE_CONFIRM then
		state.untilAt = now + RoshanRotateRules.LEAVE_SECONDS
		state.since = nil
		return state, true, true
	end
	return state, false, false
end

-- The walk out after a team leave (#591, game 261 t=1459): Io got `rosh-leave why=nobody-healthy` 198 from Roshan,
-- moved ~100 in the next 3.5s in retreat mode and Roshan killed her, with no enemy near and no line saying why. The
-- rosh-leave-walk line follows a hitter that is within reach when it first sees the leave: every WALK_EVERY seconds
-- until it is further than ROTATE_OFFSET from Roshan (out of his 150 attack range and 350 slam radius), at most
-- WALK_MAX_LINES walk lines per leave.
RoshanRotateRules.WALK_EVERY = 1
RoshanRotateRules.WALK_MAX_LINES = 12
-- walk: this unit's walk state ({ leaveId =, startAt =, nextAt =, lines =, done = }, nil: none); leaveId: the running
-- team leave (its untilAt: a new leave starts a new walk); dist: the unit's distance to Roshan. Returns the new walk
-- state and the line to print: "start", "walk", "out" (it left his reach), "cap" (WALK_MAX_LINES reached), or nil.
function RoshanRotateRules.LeaveWalkStep(walk, leaveId, now, dist)
	local out = dist > RoshanRotateRules.ROTATE_OFFSET
	if walk == nil or walk.leaveId ~= leaveId then
		if out then
			return { leaveId = leaveId, done = true }, nil
		end
		return { leaveId = leaveId, startAt = now, nextAt = now + RoshanRotateRules.WALK_EVERY, lines = 1 }, "start"
	end
	if walk.done then
		return walk, nil
	end
	if out then
		walk.done = true
		return walk, "out"
	end
	if now < walk.nextAt then
		return walk, nil
	end
	if walk.lines >= RoshanRotateRules.WALK_MAX_LINES then
		walk.done = true
		return walk, "cap"
	end
	walk.nextAt = now + RoshanRotateRules.WALK_EVERY
	walk.lines = walk.lines + 1
	return walk, "walk"
end

-- No TP channel near Roshan during a team leave (#591, headless game 304 t=2693-2703): Puck walked out to 617
-- (rosh-leave-walk step=out), started a TP there, Roshan turned on her (roshan-aggro, tp-hold why=roshan) and she died
-- with no enemy near. Roshan moves 270 with a 150 attack range (npc_units.txt npc_dota_roshan). A TP channels 3.0s
-- (items.txt item_tpscroll AbilityChannelTime), but this one read 4.8s left on modifier_teleporting (creep-low tp-keep
-- tpLeft=4.8 at t=2697), so the range covers that channel: 270 * 4.8 + 150 = 1446. Within it the hero walks on; past
-- it the TP rule decides as before (TpHoldRules.ROSHAN_NEAR, 600, holds only a fountain TP with Roshan on the bot).
RoshanRotateRules.LEAVE_NO_TP_RANGE = 1450
-- dist: the unit's distance to Roshan (to the pit while he is out of sight) during a live team leave. True: hold its TP.
function RoshanRotateRules.LeaveHoldsTp(dist)
	return dist ~= nil and dist <= RoshanRotateRules.LEAVE_NO_TP_RANGE
end

return RoshanRotateRules
