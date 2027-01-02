-- Pure rules for the team's push lane switch (PR #327 item 23, maintainer 2026-12-24: "use your default answers"; no
-- bot API calls, so tests/test_lane_switch_rules.lua feeds them plain values). bots/lib/systems/push.lua writes the
-- record from the high-ground no-creep hold (Push.NoCreepLeaveHighGround, act=switch-lane) and moves the advantage
-- window to it; bots/lib/systems/strength_push.lua moves a running strength push to it (StrengthPush.FollowLaneSwitch).
--
-- Game 216 (build 3a97834): at t=2039 the window went to lane 1 (`window-lane lane=1 why=hg-gate`), the bots held at the
-- mid T3 with no creeps picked `act=switch-lane lane=3` at t=2040-2041, the window was not on their lane so it did not
-- follow, the strength push stayed on lane 2, and the window ended at t=2045 (the bot T3 was first hit at t=2469). At
-- t=2220-2221 the hold picked `switch-lane lane=1` inside a lane-2 strength push with no window: the strength push
-- stayed on lane 2. Now one record per team (lane, time) is the switch the window and the strength push both take.
local LaneSwitchRules = {}

-- How long a switch stays the team's lane: about the walk from one T3 to the next (a choice, not game data). The first
-- switch holds this long, so bots held at different towers in the same second do not send the team two ways.
LaneSwitchRules.KEEP_SECONDS = 30

-- Maintainer (2026-12-28, #614): "only to the lane near to it. if the case is bottom lane barracks down and mid lane t2
-- is not down yet, do not cross to top lane t3. back off instead and do other things", and earlier the same day "they can
-- switch to destroy other lane t3/barracks if the t2 on that lane is already down, even if on that lane our creep wave
-- is not there yet". A switch goes only to a neighbouring lane (lanes 1 top, 2 mid, 3 bot: top or bot to mid, mid to top
-- or bot, never top to bot), only when that lane's T2 is down, and only to a T3 whose backdoor protection the engine
-- reads off (push.lua Push.NoCreepSwitchLanes: Push.HasBackdoorProtect on a seen T3; an unseen one counts as not open).
-- PR #615 (open_lane_rules.lua) has the same neighbour rule for its own switch; this copy keeps the branches apart.
function LaneSwitchRules.IsNeighbour(from, to)
	if from == nil or to == nil or from == to then
		return false
	end
	return from == 2 or to == 2
end

-- Can the switch from lane `current` go to `lane`? info: t2Down, t3Standing, seen (its T3 is in sight now), protected
-- (a seen read of its backdoor protection or Glyph). Returns ok, why: "ok", or the refusal "same", "not-neighbour",
-- "no-t3" (no T3 standing there), "t2-up", "unseen", "protected".
function LaneSwitchRules.Candidate(current, lane, info)
	if lane == current then
		return false, "same"
	end
	if not LaneSwitchRules.IsNeighbour(current, lane) then
		return false, "not-neighbour"
	end
	if info == nil or not info.t3Standing then
		return false, "no-t3"
	end
	if not info.t2Down then
		return false, "t2-up"
	end
	if not info.seen then
		return false, "unseen"
	end
	if info.protected then
		return false, "protected"
	end
	return true, "ok"
end

-- The record is fresh: written at most KEEP_SECONDS ago.
function LaneSwitchRules.Fresh(record, now)
	if record == nil or record.at == nil or now == nil then
		return false
	end
	local age = now - record.at
	return age >= 0 and age <= LaneSwitchRules.KEEP_SECONDS
end

-- A bot of the team picked a switch (the high-ground no-creep hold). s: now, from (the lane of the tower it is held
-- at), to (the switch lane), windowLane (the running advantage window's lane, nil: none), strengthLane (the running
-- strength push's lane, nil: none), standing (the current record's T3 stands). Returns the record to keep and why:
--   "new"        a new record { lane = to, from =, at = now };
--   "held"       a fresh record whose T3 stands is kept, whichever lane this bot picked (the first switch holds);
--   "not-team"   the held tower is on neither the window's nor the strength push's lane: a bot alone on another lane
--                does not move the team's push;
--   "not-neighbour" the switch crosses from top to bot or back (#614 decision): never a record;
--   "none"       no switch to note (no lane, or the same lane).
function LaneSwitchRules.Note(record, s)
	if s.to == nil or s.to == s.from then
		return record, "none"
	end
	if s.from ~= nil and not LaneSwitchRules.IsNeighbour(s.from, s.to) then
		return record, "not-neighbour"
	end
	if LaneSwitchRules.Fresh(record, s.now) and s.standing then
		return record, "held"
	end
	if s.from == nil or (s.from ~= s.windowLane and s.from ~= s.strengthLane) then
		return record, "not-team"
	end
	return { lane = s.to, from = s.from, at = s.now }, "new"
end

-- The lane a reader takes from the record, or nil. s: record, now, lane (the reader's lane now, nil: none yet), seen
-- (the record's at that this reader already took, nil: none), standing (the record's T3 stands). A fresh record whose
-- T3 stands moves a reader on another lane, once per record (seen): a later re-pick of that reader by its own rules is
-- not undone. A reader on a lane that is not next to the record's (top and bot, #614 decision) stays: nil,
-- "not-neighbour" (a reader with no lane yet may take it). The second value is the why of a nil: "not-neighbour" only.
function LaneSwitchRules.Follow(s)
	local record = s.record
	if not LaneSwitchRules.Fresh(record, s.now) or not s.standing then
		return nil
	end
	if record.lane == nil or record.lane == s.lane or (s.seen ~= nil and s.seen == record.at) then
		return nil
	end
	if s.lane ~= nil and not LaneSwitchRules.IsNeighbour(s.lane, record.lane) then
		return nil, "not-neighbour"
	end
	return record.lane
end

-- The tower damage check of a switch (maintainer 2026-12-28, #614: "keep the tower damage check for the decision whether
-- to switch lane or back off"): the no-creep window's HP rule (PushRules.TowerNoCreepWindowGo) for the switch's T3. The
-- heroes that would go bring it down in towerHp / groupDps seconds; the tower's hits over that time, shared over them,
-- must stay under hpShare of this bot's HP. The T3 is open (its protection read off), so the damage is not cut for the
-- backdoor, and the walk over is not counted (the tower does not hit them on the way). s: towerHp, groupDps, heroes,
-- towerDps (the T3's damage per second on this bot), health, hpShare. Returns ok, fallSecs (nil: no damage read), taken.
function LaneSwitchRules.TowerDamageOk(s)
	if (s.groupDps or 0) <= 0 or (s.heroes or 0) <= 0 then
		return false, nil, nil
	end
	local fallSecs = (s.towerHp or 0) / s.groupDps
	local taken = (s.towerDps or 0) * fallSecs / s.heroes
	return taken <= (s.hpShare or 0) * (s.health or 0), fallSecs, taken
end

-- Does the no-creep hold let a bot go at the team's switch target (#614 decision: "switch to destroy other lane t3 ...
-- even if on that lane our creep wave is not there yet")? Without this the hold at the new T3, with no creeps and no
-- way back (just-left), walked the group off the high ground. s: record, now, lane (the bot's push lane), isTarget (the
-- held tower is the record's target), seen, protected (a seen read). An unseen target keeps the switch's answer (it was
-- seen open when it was picked). Returns ok, why ("ok", "none", "other", "protected").
function LaneSwitchRules.Go(s)
	if not LaneSwitchRules.Fresh(s.record, s.now) then
		return false, "none"
	end
	if not s.isTarget or s.record.lane ~= s.lane then
		return false, "other"
	end
	if s.seen and s.protected then
		return false, "protected"
	end
	return true, "ok"
end

-- Headless game 291 (build f8ada09) t=2546-2567: Bloodseeker's switch 3->2 sent four of ours (5 enemies dead but one,
-- Aegis) at the Radiant mid T3 with no creeps, `lane-switch-go towerHp=1822` on all 16 go lines: the T3 took no damage.
-- Three things kept them off it while the switch was fresh, and the T3 fell only at t=2759:
--   1. the tower-deflect walk-out (ability_item_usage_generic.lua Usage.BackOffTower, `tower-deflect-walk
--      from=no-creep`): with no creep of ours the T3 shoots a hero, and each hero it shot walked out (Bloodseeker at HP
--      0.86-0.95 t=2547, 2551, 2555; Necrophos at 1.00 t=2550, right after his one `step=hit-target`);
--   2. the team's step-out note (`front-hold` / `hit-unit-skip why=group-step-out`): Puck (0.57) and Earthshaker (0.33)
--      stepped out on their own HP, and that held the healthy two out of reach too;
--   3. the team's push lane: the window that restarted at t=2553 kept lane 1 (`window-lane why=restart-kept`), and at
--      t=2566 the lane pick by the lane fronts (Push.WhichLaneToPush: our mid wave had died) took another lane, so
--      `push-gate lane=2 why=not-team-lane / lock-other-lane` sent them to-front elsewhere at age 20 of KEEP_SECONDS.
-- GoHolds answers 1 and 2, TeamLane answers 3.

-- The team's push lane while a switch is fresh and its T3 stands, or nil (the window's lane or the lane pick then).
function LaneSwitchRules.TeamLane(record, now, standing)
	if not LaneSwitchRules.Fresh(record, now) or not standing or record.lane == nil then
		return nil
	end
	return record.lane
end

-- Does the fresh switch's go keep this bot at its T3, over the team's step-out note and the tower-deflect walk-out?
-- s: Go's fields, plus damageOk: this bot's own tower damage check read now (TowerDamageOk on the heroes at the T3,
-- maintainer 2026-12-28: "keep the tower damage check for the decision whether to switch lane or back off"; nil: not
-- read, the T3 unseen, the switch's answer is kept). A bot that fails it backs off as before; so does one that stepped
-- out on its own HP (the push's own step-out is not asked). Returns ok, why ("ok", Go's refusals, "tower-damage").
function LaneSwitchRules.GoHolds(s)
	local ok, why = LaneSwitchRules.Go(s)
	if not ok then
		return false, why
	end
	if s.damageOk == false then
		return false, "tower-damage"
	end
	return true, "ok"
end

-- No lane switch while the base is the push's (headless game 296, build d0675bf, t=3739-3743: four Dire bots printed
-- `tower-no-creep-hold tower=goodguys_tower3_bot act=switch-lane lane=3 pick=own` 1700-2300 from the bottom T3 while
-- they finished the last T4 at 1202-1298 HP, `finish-tower-check dmg5s=4949`; the switch's move walks them out of the
-- T3's reach, off the T4; and `team-lane-switch lane=3 from=2` fired the second the T4 fell, with the Ancient open).
-- s: heldT4 (the held tower is itself a T4: the hold's old answers stay), finishT4 (this bot's finish hold is on a
-- standing T4), t4Dist (the nearest standing enemy T4 to the bot, nil: none), windowBase (the window's target is a T4
-- or the Ancient), fortOpen (no T4 stands and the Ancient can be hit). Returns the block's why or nil:
-- "t4-finish", "t4-near" (a T4 within BASE_T4_NEAR: the group is at the T4s, not at the T3), "base-window", "fort-open".
-- BASE_T4_NEAR is a choice, not game data: the Radiant mid T3 (-4640,-4144) stands about 1290 from the T4 at
-- (-5712,-4864), positions from the game 291 and 296 lines, and the bots that hit the T4 in game 296 stood 290-850 from it.
LaneSwitchRules.BASE_T4_NEAR = 1200
function LaneSwitchRules.BaseBlock(s)
	if s.heldT4 then
		return nil
	end
	if s.finishT4 then
		return "t4-finish"
	end
	if s.t4Dist ~= nil and s.t4Dist <= LaneSwitchRules.BASE_T4_NEAR then
		return "t4-near"
	end
	if s.windowBase then
		return "base-window"
	end
	if s.fortOpen then
		return "fort-open"
	end
	return nil
end

-- The switch's go is read only near its T3 (headless game 296 t=3743-3769: Earthshaker printed `lane-switch-yield
-- ok=0 reason=tower-damage heroes=1` seven times at dist=11215-16306). The farthest reader is the walk to it from the
-- tower the team left (PushRules.FrontWalkHold "switch-walk"; headless game 299 t=2522-2528: 2181-4285 from the new T3,
-- the neighbouring T3s stand about 3000-4200 apart); the others are within FRONT_HOLD_RANGE (2000) or the tower's reach.
-- A choice, not game data.
LaneSwitchRules.GO_NEAR = 6000
function LaneSwitchRules.GoNear(dist)
	return dist ~= nil and dist <= LaneSwitchRules.GO_NEAR
end

-- No switch away from a tower the group is finishing (headless game 299, build b65fefa, t=2522: Earthshaker's hold at the
-- Radiant mid T3 read `towerHp=2413 groupDps=367 fallSecs=6.6` and picked `act=switch-lane lane=3` to the bottom T3
-- 3093 away; Necrophos followed at fallSecs=6.3; the mid T3 fell at 49:46, the bottom T3 at 60:06). The tower damage
-- check (maintainer 2026-12-28: "keep the tower damage check for the decision whether to switch lane or back off") reads
-- the held tower first. s: holdFallSecs (the hold's own kill read: towerHp over the hits the bots at the tower land in
-- 5 s, nil: none there), damageOk (TowerDamageOk on the held tower), arriveSecs (this bot's walk to the tower's reach:
-- (dist - reach) / move speed, 0 in reach). True: the bot stays and hits the held tower when it passes the check, the
-- hold's read takes it within STAY_FALL_SECONDS and the bot gets there before it falls. The stay comes before the out /
-- hold band (headless game 304, build 46143ff, t=2338-2345: `act=finish-here holdFall=3.7-6.7` walked bots into reach
-- and the band walked them out, `act=out turn=in-reach`; the mid T3 stayed at 1896 HP and fell at t=2571). Only the
-- hold's own read counts: the check's estimate (checkFallSecs) assumes the group hits, and with nobody at the tower it
-- was 20x off (headless game 303, build
-- f78b641: t=2955 four bots 1889-2011 from the Radiant mid T3 and t=3675 Puck 2244 from the bottom T3 printed
-- `towerHp=2500 groupDps=0 holdFall=- checkFall=3.5-4.3 act=finish-here`, nobody hit it, Puck's own read 3 s later was
-- `groupDps=29 fallSecs=84.5`; t=2965 Earthshaker at dist=5488, `checkFall=8.0`, while the window withdrew).
-- STAY_FALL_SECONDS is a choice (about the walk to a neighbouring T3), not game data.
-- The hold's read counts every bot near the tower at its full hit rate, so a tower nobody hit read 8.7-9.3 s (headless
-- game 307, build 2a21de7: t=1884 Sniper, Techies and Invoker at badguys_tower3_mid `towerHp=2500 holdFall=8.7-9.3
-- real5s=-`, all out of reach, 6 s into a window-end walk; t=3063 at badguys_tower4 `towerHp=2600 holdFall=8.7`). So
-- the tower must be hit already: hpRatio (its HP share) under STAY_DAMAGED_HP or real5s (its measured loss over 5 s)
-- above 0. STAY_DAMAGED_HP is a choice.
LaneSwitchRules.STAY_FALL_SECONDS = 10
LaneSwitchRules.STAY_DAMAGED_HP = 0.9
function LaneSwitchRules.StayHere(s)
	if not s.damageOk or s.holdFallSecs == nil or s.holdFallSecs > LaneSwitchRules.STAY_FALL_SECONDS then
		return false
	end
	if (s.hpRatio or 1) >= LaneSwitchRules.STAY_DAMAGED_HP and (s.real5s or 0) <= 0 then
		return false
	end
	return s.arriveSecs == nil or s.arriveSecs <= s.holdFallSecs
end

-- The stay's check on hits that land (maintainer on #615, 2026-12-28: finish the T4 before a switch "if the group can
-- bring t4 down safely"). The hold's read is a 5 s projection of the bots at the tower (headless game 304 t=2338-2345:
-- `holdFall=3.7-6.7` while the T3 lost nothing at 1896 HP), so a stay ends when the bot has stood in reach for
-- STAY_REAL_AFTER seconds and the tower's measured loss (Push.TowerRealDamage5s, its HP over the last 3 s) is 0. While
-- the tower has the Glyph the stay waits it out out of reach and the count starts again after it. s: glyph,
-- inReachSecs (nil: not in reach), real5s (nil: under 2 s of samples). Returns "glyph-wait", "no-real-damage" (the
-- stay ends; no stay at that tower for STAY_END_SECONDS) or "stay". Choices, not game data.
-- A lane the hg-many hold caps (hg_many.lua: up their high ground against four or five living only when far ahead)
-- does not gate the other lanes as the team's lane or the lock (headless game 307, build 2a21de7, t=3060-3086: the lock
-- on lane 2 capped at 0.15, `lock-capped lane=2 why=cap src=hg-many hgMode=hold`, `hg-many ok=false lane=2 t3=up` and
-- `ok=true lane=3 t3=down`; three bots on lane 3 got `push-gate lane=3 why=not-team-lane` / `lock-other-lane
-- was=0.58` and nobody pushed for about 20 s). s: heldAt (the last time the cap held that lane, nil: never), now,
-- otherAllowed (hg-many lets this lane go). True: that lane does not gate this one.
LaneSwitchRules.HG_MANY_HELD_FRESH = 2
function LaneSwitchRules.HgManyFrees(s)
	if s.heldAt == nil or s.now == nil or s.now < s.heldAt then
		return false
	end
	return s.now - s.heldAt <= LaneSwitchRules.HG_MANY_HELD_FRESH and s.otherAllowed == true
end

LaneSwitchRules.STAY_REAL_AFTER = 3
LaneSwitchRules.STAY_END_SECONDS = 10
function LaneSwitchRules.StayReal(s)
	if s.glyph then
		return "glyph-wait"
	end
	if
		s.inReachSecs ~= nil
		and s.inReachSecs >= LaneSwitchRules.STAY_REAL_AFTER
		and s.real5s ~= nil
		and s.real5s <= 0
	then
		return "no-real-damage"
	end
	return "stay"
end

-- The tower back-off walk-out (ability_item_usage_generic.lua Usage.BackOffTower: no creep of ours to click while the
-- tower shoots the bot) yields to this bot's stay on that tower (#327 item 62). In the 55 games of 346-434 with a stay,
-- 133 of 297 `act=finish-here` lines were followed within 3 s by that bot's `tower-deflect-walk
-- from=no-creep|siege-only`, and only 44 were printed in reach (past<=0); headless game 359
-- t=2599-2616: Magnus and Invoker at the Dire mid T3 (2232 HP) walked out on every tower shot, the tower lost 87-137
-- per 5 s and fell 568 s later. The stay already passed the tower damage check for this bot (StayHere: the maintainer's
-- "keep the tower damage check for the decision whether to switch lane or back off", as the switch's yield), and
-- StayReal ends it after 3 s in reach with no real damage. s: stayTower, stayAt (the bot's last finish-here answer),
-- tower, now. True while that answer is on this tower and at most STAY_DEFLECT_FRESH s old (the item think runs before
-- the mode's Think, so the answer is the last frame's). A choice, not game data.
LaneSwitchRules.STAY_DEFLECT_FRESH = 1.5
function LaneSwitchRules.StayDeflectYields(s)
	if s.stayTower == nil or s.stayTower ~= s.tower or s.stayAt == nil or s.now == nil then
		return false
	end
	local age = s.now - s.stayAt
	return age >= 0 and age <= LaneSwitchRules.STAY_DEFLECT_FRESH
end

-- The lane the high-ground no-creep hold switches to from `current`, or nil and why. lanes: [lane] = { t2Down,
-- t3Standing, seen, protected, dist (from the held tower) } (LaneSwitchRules.Candidate); avoid: a lane not to go back to
-- (the fresh team record's from, while the team is on the record's lane: without the old own-creeps gate a bot at the
-- new T3 with no creeps would pick the lane it just left). The nearest open lane wins. A nil carries the most telling
-- refusal of the other lanes: "protected", "unseen", "t2-up", "just-left", "not-neighbour", "no-t3".
local REFUSE_ORDER =
	{ protected = 1, unseen = 2, ["t2-up"] = 3, ["just-left"] = 4, ["not-neighbour"] = 5, ["no-t3"] = 6 }
function LaneSwitchRules.Pick(current, lanes, avoid)
	local best, bestDist = nil, math.huge
	local refused, refusedRank = "no-t3", math.huge
	for lane = 1, 3 do
		local info = lanes ~= nil and lanes[lane] or nil
		local ok, why = LaneSwitchRules.Candidate(current, lane, info)
		if ok and lane == avoid then
			ok, why = false, "just-left"
		end
		if ok then
			local dist = info.dist or math.huge
			if best == nil or dist < bestDist then
				best, bestDist = lane, dist
			end
		elseif REFUSE_ORDER[why] ~= nil and REFUSE_ORDER[why] < refusedRank then
			refused, refusedRank = why, REFUSE_ORDER[why]
		end
	end
	if best ~= nil then
		return best, "ok"
	end
	return nil, refused
end

return LaneSwitchRules
