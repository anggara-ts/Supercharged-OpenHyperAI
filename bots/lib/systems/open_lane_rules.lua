-- Pure rules for the open-lane switch and the high-ground wait (#614). No bot API calls: tests/test_open_lane_rules.lua
-- feeds them plain values; bots/lib/systems/open_lane.lua reads the game.
--
-- Maintainer decisions (2026-12-28, goodnight report):
-- - Question 16: "please also check the case where a team pushed into enemy high ground and destroy a lane barracks.
--   they can switch to destroy other lane t3/barracks if the t2 on that lane is already down, even if on that lane our
--   creep wave is not there yet. as long as we have creeps in high ground then the towers backdoor protection will be
--   inactive."
-- - Narrowed the same day: "only to the lane near to it. if the case is bottom lane barracks down and mid lane t2 is not
--   down yet, do not cross to top lane t3. back off instead and do other things". A switch goes only to the
--   neighbouring lane (top or bot to mid, mid to top or bot), never top to bot or bot to top.
-- - Question 8 ("others lgtm" to the default): while the high-ground go waits for a far ally (hg-not-ready), first
--   switch to an open lane if there is one (the neighbour rule above), else wait about 1600 back from the rim, off the
--   high ground, on the lane's own path below the ramp, until the group is together, then go.
--
-- Game 276 (build 6a2016c): Radiant's bot tier 3 and barracks fell at 41:12 and 43:07-43:12, the top tier 3 at 42:23,
-- and the top barracks stood open, yet at 43:27 the strength push took the mid tier 3 and at 41:03 / 43:58 the group
-- waited packed at the mid rim for a far ally (`hg-ready-hold why=hg-not-ready ... far=1`) until Magnus's Blink +
-- Reverse Polarity caught it.
--
-- Game files (npc_abilities.txt 2026-12-11): tier 3 towers, tier 4 towers and barracks carry
-- `backdoor_protection_in_base` (radius 900, activation_time 15, regen_rate 90). How the base area works is the
-- maintainer's (CREEP_BASE_RADIUS below). The switch also reads the engine's own modifiers on the target building
-- (open_lane.lua OpenLane.ProtectionRead) and logs every read.
local OpenLaneRules = {}

-- At least this many of our living heroes within HG_RADIUS of the enemy fountain: the team "pushed into their high
-- ground". The radius is push.lua's own for their high ground (isNearEnemyFountain, HgGatherSpot: 5000 from the
-- fountain); the T3 rims are inside it.
OpenLaneRules.MIN_AT_HG = 2
OpenLaneRules.HG_RADIUS = 5000
-- Backdoor protection (maintainer, 2026-12-28): "each team has 4 backdoor protection areas: 1 for each t2 tower with
-- radius of 900, and 1 for the ancient with radius of 4000. lane creep presence in that area disables respective
-- backdoor protection in that area". So one lane creep of ours within 4000 of their Ancient, from any lane, turns the
-- base area's protection (and its regen) off for every base building. npc_abilities.txt (2026-12-11)
-- backdoor_protection_in_base gives radius 900 (activation_time 15, regen_rate 90), which does not match the shared base
-- area; the maintainer's description is used. Our lane creeps, of any lane, within CREEP_BASE_RADIUS of their Ancient
-- count as "creeps in their base" (creepsHg=; a lane-done switch to a T3 with no creep of ours at it needs one:
-- OpenLaneRules.Candidate "no-creeps-in-base"); with no Ancient read, within CREEP_HG_RADIUS of their fountain. The
-- count comes from the reader's one creep pass per second (open_lane.lua OpenLane.Read), no new scan.
OpenLaneRules.CREEP_BASE_RADIUS = 4000
OpenLaneRules.CREEP_HG_RADIUS = 5000
-- A current target seen at or under this HP ratio is being finished: no switch away from it (a choice).
OpenLaneRules.FINISH_HP = 0.5
-- After a switch no other switch for KEEP_SECONDS (about the walk from one lane's base buildings to the next; a
-- choice), so bots that read the answer in different seconds do not send the team two ways.
OpenLaneRules.KEEP_SECONDS = 30
-- A switch sends bots to its building for at most this long (a choice): an advantage window's switch has no end of its
-- own, and a strength window ends its switch when it ends (strength_push.lua EndWindow).
OpenLaneRules.MAX_SECONDS = 60
-- At most this many switches in one strength window (a choice): each switch restarts the window's hold clock.
OpenLaneRules.MAX_PER_WINDOW = 2
-- The high-ground wait spot: this far back from the rim along the lane (question 8's default: an enemy Blink, 1200,
-- plus a Reverse Polarity, 410, from the rim). The rim is read as the lane's T3 spot (a choice: the ramps end there).
OpenLaneRules.WAIT_BACK = 1600
-- A bot this close to the wait spot holds there (a choice).
OpenLaneRules.WAIT_NEAR = 250
-- A bot on their high ground farther than this from the switch's building walks straight to it (open_lane.lua
-- OpenLane.WalkThink); within it the push's own steps take over, with the switch's building as the target
-- (OpenLaneRules.NearTarget). A choice.
OpenLaneRules.WALK_NEAR = 1600

-- Is the switch's building the push target of a bot on its lane? Within WALK_NEAR of it, while the switch is live
-- (OpenLaneRules.Live) and the building can be hit: the push's own target pick (push.lua pickPushTarget, the cheapest
-- building in reach) took the nearer T4 there instead. Game 294 (build 84615b8): t=4650 the wipe window switched 2 -> 3
-- to the bot T3 (dist 1607 from the group; Primal Beast at t=4660 stood about 1100 from a T4); Puck and Primal Beast walked to it
-- (open-lane-walk dist 1931 / 1846), and once within 1600 (Puck about 1570 at t=4670) their pick took goodguys_tower4
-- (base-target-pick why=t4-only, t4-direct-hit 4672), walked back out past 1600 (open-lane-walk 1604 / 1605 / 1854) and
-- in again; the T3 took no hit until the window ended at 4685. s: live, attackable, dist (bot to the building).
function OpenLaneRules.NearTarget(s)
	return s ~= nil and s.live == true and s.attackable == true and s.dist ~= nil and s.dist <= OpenLaneRules.WALK_NEAR
end

-- The neighbouring lanes (lanes 1 top, 2 mid, 3 bot): mid is next to both, top and bot only to mid.
function OpenLaneRules.IsNeighbour(from, to)
	if from == nil or to == nil or from == to then
		return false
	end
	return from == 2 or to == 2
end

-- Why the current lane may hand the push to another lane, or nil.
--   "lane-done"  the current lane's barracks are both down (its next target is a T4 or the Ancient);
--   "t3-stands"  the current lane's T3 stands while a neighbouring lane is open (its T3 down, a barracks standing).
-- s: currentDone, currentT3 (the current lane's T3 stands), neighbourOpen.
function OpenLaneRules.Trigger(s)
	if s == nil then
		return nil
	end
	if s.currentDone then
		return "lane-done"
	end
	if s.currentT3 and s.neighbourOpen then
		return "t3-stands"
	end
	return nil
end

-- Can a lane take the push from `current`? info: t2Down, kind ("t3": its T3 stands; "rax": T3 down, a barracks
-- stands; nil: none), seen (the target building is in sight now), protected (its backdoor protection read on,
-- not the Glyph; only a seen read counts: HasModifier on an unseen unit reads false, global_overrides.lua). trigger:
-- OpenLaneRules.Trigger. creepsHg: our lane creeps in their base, any lane (OpenLaneRules.CREEP_BASE_RADIUS; nil: not
-- read). info.creeps900: our lane creeps within 900 of the target (nil: not read); info.take: the T3 take read
-- (OpenLaneRules.T3TakeOk; nil: not read). Returns ok, why ("ok", "not-neighbour", "no-target", "t2-up", "t3-not-open",
-- "unseen", "protected", "no-creeps-in-base", "t3-no-creeps-damage").
function OpenLaneRules.Candidate(current, lane, info, trigger, creepsHg)
	if not OpenLaneRules.IsNeighbour(current, lane) then
		return false, "not-neighbour"
	end
	if info == nil or info.kind == nil then
		return false, "no-target"
	end
	if not info.t2Down then
		return false, "t2-up"
	end
	-- With the current T3 standing only an open lane (its T3 down) is worth the walk: another T3 is the same step.
	if info.kind == "t3" and trigger ~= "lane-done" then
		return false, "t3-not-open"
	end
	if not info.seen then
		return false, "unseen"
	end
	if info.protected then
		return false, "protected"
	end
	-- A lane-done switch to a T3 with no creep of ours near it (creeps900 = 0) needs two things (the maintainer,
	-- 2026-12-28): a creep of ours in their base, from any lane ("as long as our creeps in enemy base, even if the creeps
	-- is from different lane"; none: no switch, the push stays), and the group able to take it with no creep to deflect
	-- its hits ("agree to your idea for creepless t3": OpenLaneRules.T3TakeOk; fails: "t3-no-creeps-damage", a back-off
	-- reason, unless the T4 dead window holds first, OpenLaneRules.Pick). Game 301 t=3181: creeps900=0, creepsHg=1. With
	-- our creeps near the T3 it goes as before. These come after unseen and protected, which still answer first (both
	-- back off). A barracks lane is not affected (a barracks does not shoot).
	if info.kind == "t3" and trigger == "lane-done" and info.creeps900 == 0 then
		if creepsHg ~= nil and creepsHg < 1 then
			return false, "no-creeps-in-base"
		end
		if info.take ~= nil and not OpenLaneRules.T3TakeOk(info.take) then
			return false, "t3-no-creeps-damage"
		end
	end
	return true, "ok"
end

-- The lane to switch to, or nil. s: current (lane), trigger, atHg (our heroes on their high ground), targetHp (the
-- current target's seen HP ratio, nil: unseen or none), lanes = { [lane] = info (OpenLaneRules.Candidate) plus dist
-- (from the group to the target) }. A barracks lane comes before a T3 lane (one step closer to the Ancient), then the
-- nearest. Returns lane, why: why "ok", or the reason for nil ("no-trigger", "not-at-hg", "finishing", "fort",
-- "t4-dead-window", or the most telling blocked reason of the neighbours: "protected", then "unseen",
-- "no-creeps-in-base", "t3-no-creeps-damage", "t3-not-open", "t2-up", "no-target", "t4-refused"). enemyT4: an enemy T4 stands (false: both down; nil: not
-- read). creepsHg: OpenLaneRules.Candidate. t4Window: the T4 dead-window read (OpenLaneRules.T4DeadWindow; nil: not read).
local BLOCK_ORDER = {
	protected = 1,
	unseen = 2,
	["no-creeps-in-base"] = 3,
	["t3-no-creeps-damage"] = 4,
	["t3-not-open"] = 5,
	["t2-up"] = 6,
	["no-target"] = 7,
}
function OpenLaneRules.Pick(s)
	if s == nil or s.trigger == nil then
		return nil, "no-trigger"
	end
	if (s.atHg or 0) < OpenLaneRules.MIN_AT_HG then
		return nil, "not-at-hg"
	end
	if s.targetHp ~= nil and s.targetHp <= OpenLaneRules.FINISH_HP then
		return nil, "finishing"
	end
	-- Both their T4s down: the Ancient is open and is the push's target (OpenLaneRules.Live "fort").
	if s.enemyT4 == false then
		return nil, "fort"
	end
	-- A done lane goes on to the T4s instead only while enough of them are dead long enough (OpenLaneRules.T4DeadWindow).
	if s.trigger == "lane-done" and s.t4Window ~= nil and s.t4Window.stay then
		return nil, "t4-dead-window"
	end
	local best, bestRax, bestDist = nil, false, math.huge
	local blocked, blockedRank = "no-target", math.huge
	for lane = 1, 3 do
		local info = s.lanes ~= nil and s.lanes[lane] or nil
		local ok, why = OpenLaneRules.Candidate(s.current, lane, info, s.trigger, s.creepsHg)
		if ok then
			local rax = info.kind == "rax"
			local dist = info.dist or math.huge
			if best == nil or (rax and not bestRax) or (rax == bestRax and dist < bestDist) then
				best, bestRax, bestDist = lane, rax, dist
			end
		elseif BLOCK_ORDER[why] ~= nil and BLOCK_ORDER[why] < blockedRank then
			blocked, blockedRank = why, BLOCK_ORDER[why]
		end
	end
	if best ~= nil then
		return best, "ok"
	end
	-- A done lane with no building next to it and no creep of ours in their base has nothing it can take there (the
	-- T4s keep their backdoor protection): the same back-off as no-creeps-in-base (OpenLaneRules.BackOff).
	if blocked == "no-target" and s.trigger == "lane-done" and s.creepsHg ~= nil and s.creepsHg < 1 then
		return nil, "no-creeps-in-base"
	end
	-- Only the T4s are left and the dead window does not cover them (the stay above): nothing it may take there, a
	-- back-off too ("we can go t4 if 4 enemies down and death timer is enough to bring towers down"; OpenLaneRules.T4Target).
	-- A group finishing a T4 keeps it (open_lane.lua OpenLane.Pick reads finishing-t4 before any back-off).
	if blocked == "no-target" and s.trigger == "lane-done" and s.t4Window ~= nil and not s.t4Window.stay then
		return nil, "t4-refused"
	end
	return nil, blocked
end

-- Does a running advantage window follow a switch that left its lane? An advantage window picks its lane only when
-- its target falls (push.lua WindowLane: the strength window's lane first, then this file's switch, then where the
-- bots stand), so a switch the strength window (or a held go) makes from the window's lane while the window's target
-- stands would otherwise split the two: game 290 (build f8ada09) t=3104 the dead3 window's melee barracks fell, the
-- bot T3 was unseen (open-lane-skip why=unseen) and the window took the mid T4; t=3106 the strength window switched
-- 2 -> 3 to the bot T3 (seen, dist 1933, atHg 4, 2 of them alive), the window held the group on the T4 (t4-window-skip
-- 3106-3134, T4 HP 2275 -> 0.35, never fell), the first hit on the T3 came at 3145 and the strength window timed out
-- at 3155 with the T3 at 0.37. The window follows, as the strength window follows the window's switch (strength_push.lua
-- OpenLaneStep "follow"), except while its own target is being finished (FINISH_HP, as Pick) or is base-first's T4
-- (push.lua WindowBaseFirstT4: picked because it fits the window).
-- s: current (the window's lane), recordFrom / recordLane (the switch), live (its building still takes the push,
-- OpenLaneRules.Live), targetHp (the window's target, seen HP ratio; nil unseen), baseFirst. Returns ok, why ("ok",
-- "none", "other-lane", "finishing", "base-first").
function OpenLaneRules.WindowFollow(s)
	if s == nil or not s.live or s.recordLane == nil then
		return false, "none"
	end
	if s.recordFrom ~= s.current or s.recordLane == s.current then
		return false, "other-lane"
	end
	if s.targetHp ~= nil and s.targetHp <= OpenLaneRules.FINISH_HP then
		return false, "finishing"
	end
	if s.baseFirst then
		return false, "base-first"
	end
	return true, "ok"
end

-- Can the group take a T3 with no creep of ours near it (no creep to deflect its hits)? The tower damage check the
-- maintainer kept for switch or back off (#327's LaneSwitchRules.TowerDamageOk, the no-creep window's HP rule): the
-- heroes that would go bring it down in fallSecs; the tower's hits over that time, shared over them, stay under
-- T3_HP_SHARE of their mean HP: fallSecs = towerHp / groupDps. No backdoor regen is counted: the check runs only with a
-- creep of ours in their base, which keeps the base area's protection off (CREEP_BASE_RADIUS above). The walk over is
-- not counted (the T3 does not hit them on the way). Game data for scale (npc_units.txt 2026-12-11): a T3 has 2500 HP, armour 16, 170-174 damage every
-- 0.9 s. s: towerHp, groupDps (the group's hits after its armour, per second), heroes, towerDps (its damage per second
-- on our heroes after their armour, their mean), health (their mean HP). Returns ok, fallSecs (nil: it does not fall),
-- taken (per hero).
OpenLaneRules.T3_HP_SHARE = 0.6 -- #327's PushRules.TOWER_NO_CREEP_HP_SHARE
function OpenLaneRules.T3TakeOk(s)
	if s == nil or (s.heroes or 0) <= 0 or (s.groupDps or 0) <= 0 then
		return false, nil, nil
	end
	local fallSecs = (s.towerHp or 0) / s.groupDps
	local taken = (s.towerDps or 0) * fallSecs / s.heroes
	return taken <= OpenLaneRules.T3_HP_SHARE * (s.health or 0), fallSecs, taken
end

-- Is our group finishing an enemy T4 it can take safely? Then no switch of any source (the maintainer, 2026-12-28,
-- asked whether a group hitting a T4 below about 30% should finish it first: "if the group can bring t4 down safely,
-- then continue before switching"; no fixed HP line). Headless game 305 t=3110: four of ours at the lane-2 T4 at 883
-- of 2600 HP (finish-tower-check dmg5s=4275 allies=4, two on step=hit-target) when a held go (hg-ready-hold far=1, a
-- fifth 3214 away) switched them to the bottom ranged barracks; that T4 stood until t=3717. s: hp, allies (ours at it),
-- hitting (ours attacking it now), estimate5s (their estimated damage over 5 s), real5s (the HP it really lost over 5 s;
-- nil or 0: not measured yet, the estimate is used), enemiesComing (the finish rule's own refusal: every enemy alive
-- and about as many coming, PushRules.FinishArmHgBlocked). It falls in hp / (damage / 5) seconds, the smaller of the
-- two reads once both are in; "safely": at most FINISH_T4_SECS and no enemies coming, with 2+ of ours at it and one
-- hitting. Returns finishing, fallSecs (nil: no damage read).
OpenLaneRules.FINISH_T4_SECS = 10 -- a choice: a few volleys, well inside a switch's 30 s hold
function OpenLaneRules.FinishT4(s)
	if s == nil or (s.hp or 0) <= 0 or (s.allies or 0) < 2 or (s.hitting or 0) < 1 then
		return false, nil
	end
	local damage5s = s.estimate5s or 0
	if s.real5s ~= nil and s.real5s > 0 then
		damage5s = math.min(damage5s, s.real5s)
	end
	if damage5s <= 0 then
		return false, nil
	end
	local fallSecs = s.hp / (damage5s / 5)
	return fallSecs <= OpenLaneRules.FINISH_T4_SECS and s.enemiesComing ~= true, fallSecs
end

-- A done lane (its barracks both down: the T4s are open) goes on to the T4s instead of switching to the next lane's T3 or
-- barracks only in a dead window that covers them. The maintainer, 2026-12-28 (answer to the t3-no-creeps question):
-- "bringing down t4s is harder than t3+barracks. we can go t4 if 4 enemies down and death timer is enough to bring
-- towers down". So the switch goes (with a creep of ours in their base: OpenLaneRules.Candidate), unless at least
-- STAY_DEAD of them are dead and the STAY_DEAD-th longest respawn left covers the time to take the standing T4s. Game 301
-- t=3181: 2 dead (window=dead2+aegis): the switch goes.
-- s: dead (enemies dead with more than 5 s left, kill_window.lua DeadCounts), nthLeft (seconds while STAY_DEAD or
-- more stay dead: KillWindow.NthLongestLeft(STAY_DEAD), nil when fewer are dead; an enemy's respawn time is learned
-- from our own deaths per level, the API gives none for an enemy: docs/BOT_API_RUNTIME.md), t4Hp (the standing T4s'
-- HP together), dps (the team's building damage per second, push.lua Push.BaseFirstFit's dmg5s / 5: measured on a T4
-- while hit, else the heroes' estimate), covered (our lane creeps in their base, creepsHg: they keep the T4s'
-- backdoor protection off, CREEP_BASE_RADIUS; nil: not read). t4Secs = t4Hp / dps + TempoRules.BASE_FIRST_WALK (6 s); it fits when
-- t4Secs <= TempoRules.BASE_FIRST_MARGIN (0.75) * nthLeft, the margin base-first uses for the same kind of read. With
-- no creep of ours in their base (covered 0) it never fits, as base-first's "backdoor": the T4s regenerate 90 HP/s
-- (npc_abilities.txt backdoor_protection_in_base regen_rate, 2026-12-11) and the estimate does not count it.
-- Returns { stay, why ("ok", "few-dead", "no-damage", "backdoor", "short"), dead, nthLeft, t4Secs }.
OpenLaneRules.STAY_DEAD = 4
OpenLaneRules.T4_WALK = 6 -- TempoRules.BASE_FIRST_WALK
OpenLaneRules.T4_MARGIN = 0.75 -- TempoRules.BASE_FIRST_MARGIN
function OpenLaneRules.T4DeadWindow(s)
	local out =
		{ stay = false, why = "few-dead", dead = s ~= nil and s.dead or 0, nthLeft = s ~= nil and s.nthLeft or nil }
	if s == nil or (s.dead or 0) < OpenLaneRules.STAY_DEAD or s.nthLeft == nil then
		return out
	end
	if s.dps == nil or s.dps <= 0 or s.t4Hp == nil then
		out.why = "no-damage"
		return out
	end
	out.t4Secs = s.t4Hp / s.dps + OpenLaneRules.T4_WALK
	if s.covered ~= nil and s.covered < 1 then
		out.why = "backdoor"
		return out
	end
	if out.t4Secs <= OpenLaneRules.T4_MARGIN * s.nthLeft then
		out.stay, out.why = true, "ok"
	else
		out.why = "short"
	end
	return out
end

-- May a push take an enemy T4 as its target? The same rule as the lane-done switch above, for the pushes that pick a
-- T4 themselves: a strength push's lane pick (strength_push.lua LaneEntries) and the Aegis window's hint from it
-- (StrengthPush.LaneHint). A dead2 / dead3 window's own pick is push.lua's dead-window gate, which PRs #87 / #327
-- rewrite; they can ask OpenLane.T4Allowed. The maintainer, 2026-12-28 (#615): "bringing down t4s is harder than t3+barracks. we
-- can go t4 if 4 enemies down and death timer is enough to bring towers down", and "if the group can bring t4 down
-- safely, then continue before switching". Headless game 306 (build 2a21de7): Dire opened 9 strength pushes on
-- goodguys_tower4 (t=2635 alive 5/5, 2668 5/5, 3160 5/5, 3303 5/5, ...); the first 8 ended outnumbered or on deaths
-- with the T4 at 1.00 / 0.88, while the bottom T3 (its T2 down at 3028) was never the target. Game 307: Radiant 5
-- strength pushes and 4 window picks on badguys_tower4, none hit it, the mid T3 beside it open.
-- deadWindow: OpenLaneRules.T4DeadWindow's read (covered nil: our creeps are not read for a pick away from their
-- base); finishing: OpenLaneRules.FinishT4. Returns ok, why ("dead-window", "finishing", or the dead-window read's
-- why: "few-dead", "short", "no-damage", "backdoor").
function OpenLaneRules.T4Target(deadWindow, finishing)
	if deadWindow ~= nil and deadWindow.stay then
		return true, "dead-window"
	end
	if finishing then
		return true, "finishing"
	end
	return false, deadWindow ~= nil and deadWindow.why or "few-dead"
end

-- A switch is held: written at most KEEP_SECONDS ago.
function OpenLaneRules.Held(record, now)
	if record == nil or record.at == nil or now == nil then
		return false
	end
	local age = now - record.at
	return age >= 0 and age <= OpenLaneRules.KEEP_SECONDS
end

-- Does a switch still send bots to its target? It does for MAX_SECONDS while the target stands, an enemy T4 stands and
-- no seen read shows its protection back on (an unseen target keeps the last answer: the walk to it is in fog until the
-- group sees it). enemyT4 false: both their T4s are down, the Ancient is open and is every window's target (push.lua
-- window-target why=no-t4); the switch ends ("fort"). Game 302 (build f78b641): the switch to the bot T3 at t=4217, the
-- last T4 fell at 4218.8 and the window read the fort, but the switch stood: 3-5 bots alternated open-lane-walk
-- (1612-2357 from the T3) and fort-window-skip for 40 s, the Ancient only went 1.00 -> 0.36 with 2-3 of them alive, and
-- the strength window on lane 3 timed out at 4257. enemyT4 nil: not read. Returns ok, why ("ok", "none", "timeout",
-- "down", "fort", "protected").
function OpenLaneRules.Live(record, alive, seen, protected, now, enemyT4)
	if record == nil then
		return false, "none"
	end
	if now ~= nil and record.at ~= nil and now - record.at > OpenLaneRules.MAX_SECONDS then
		return false, "timeout"
	end
	if not alive then
		return false, "down"
	end
	if enemyT4 == false then
		return false, "fort"
	end
	if seen and protected then
		return false, "protected"
	end
	return true, "ok"
end

-- A running strength window on a lane whose last barracks just fell (trigger "lane-done") while a neighbouring lane
-- still has a base building it cannot take (its T2 up, or the building protected or unseen): it ends ("back off
-- instead and do other things"). With no base building left next to it ("no-target") the window ends as any fallen
-- building and the next one may take the T4s. pickWhy: OpenLaneRules.Pick's why.
-- s (optional): aliveThem (enemy heroes alive), windowOn (our advantage window runs: dead2, dead3, wipe, aegis). The
-- push has a reason to stay (OpenLaneRules.BackOffStay): no back-off, the window ends as a fallen building and the next
-- one chains on (game 284, build be2e58c: both back-offs came with the enemy mostly or all dead, t=2969 alive=5/2 in a
-- dead3 window and t=3703 alive=5/0 in a dead2 window, and the push rightly went on to the T4s; Dire won at t=3727).
-- The next window takes a T4 only by OpenLaneRules.T4Target (4 dead covering the T4s, or a group finishing one); else
-- another lane's building, or no window.
-- Returns true when it should end, and why ("back-off", or the stay reason).
-- The reasons that leave a done lane nothing it can take in their base: it backs off at once instead of waiting on
-- their high ground (the maintainer, 2026-12-28: "'otherwise back off' is when the team has noting to do in enemy base.
-- do not wait, back off. the wait made them caught by magnus or group damager"). Not a back-off, as the group keeps a
-- live target: "no-target" with our creeps in their base (the T4s, only when no T4 read refused them: "t4-refused" is a
-- back-off), "fort", "finishing", "t4-dead-window",
-- "finishing-t4" (open_lane.lua OpenLane.Pick reads it before a back-off reason too), and the stays below.
local BACK_OFF_WHY = {
	protected = true,
	unseen = true,
	["t2-up"] = true,
	["t3-not-open"] = true,
	["t3-no-creeps-damage"] = true,
	["no-creeps-in-base"] = true,
	["t4-refused"] = true,
}
-- Would OpenLaneRules.BackOff back off on this answer (before its stays)?
function OpenLaneRules.BackOffWhy(trigger, pickWhy)
	return trigger == "lane-done" and BACK_OFF_WHY[pickWhy] == true
end
function OpenLaneRules.BackOff(trigger, pickWhy, s)
	if trigger ~= "lane-done" or BACK_OFF_WHY[pickWhy] ~= true then
		return false, nil
	end
	local stay = OpenLaneRules.BackOffStay(s)
	if stay ~= nil then
		return false, stay
	end
	return true, "back-off"
end

-- At or under this many enemy heroes alive the push stays on their high ground (a choice from game 284: 2 alive cannot
-- hold a base against our 5; the strength push's own "deaths" end compares the alive counts).
OpenLaneRules.STAY_ALIVE = 2
-- A back-off walks the bots on their high ground to the lane's wait spot for this long (the item's 15 s; under the
-- strength window's 20 s cooldown, strength_rules.lua D.cooldown, so no new window opens during it).
OpenLaneRules.BACK_OFF_SECONDS = 15

-- Why the push stays on their high ground, or nil. s: aliveThem, windowOn (see OpenLaneRules.BackOff).
--   "enemy-few"  STAY_ALIVE or fewer enemy heroes alive;
--   "window"     our advantage window runs (it has its own gate and end: push.lua ReadAdvantage).
function OpenLaneRules.BackOffStay(s)
	if s == nil then
		return nil
	end
	if s.aliveThem ~= nil and s.aliveThem <= OpenLaneRules.STAY_ALIVE then
		return "enemy-few"
	end
	if s.windowOn then
		return "window"
	end
	return nil
end

-- Does a running back-off still walk our bots off their high ground? s: age (seconds since it started), aliveThem,
-- windowOn. Returns ok, why ("ok", "timeout", or a stay reason: the push may go on again).
function OpenLaneRules.BackOffLive(s)
	if s == nil or s.age == nil then
		return false, "none"
	end
	if s.age > OpenLaneRules.BACK_OFF_SECONDS then
		return false, "timeout"
	end
	local stay = OpenLaneRules.BackOffStay(s)
	if stay ~= nil then
		return false, stay
	end
	return true, "ok"
end

-- What a bot on a lane whose high-ground go is held does (question 8). s: holding (the team's hg-ready read on this lane
-- is not ok), far (allies away from the group, the read's far=), switched (OpenLane.Pick gave a lane). Returns
-- "switch" (take the open lane), "back" (walk to / hold at the wait spot), or nil (nothing here: a hold for HP, or
-- no hold). Once the group is together (far 0) the go is the push's own again.
function OpenLaneRules.HgWait(s)
	if s == nil or not s.holding or (s.far or 0) <= 0 then
		return nil
	end
	if s.switched then
		return "switch"
	end
	return "back"
end

return OpenLaneRules
