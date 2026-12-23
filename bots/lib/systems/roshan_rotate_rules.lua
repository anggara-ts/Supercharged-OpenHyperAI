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

return RoshanRotateRules
