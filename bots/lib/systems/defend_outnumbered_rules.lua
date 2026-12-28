-- Pure rules for a defence that counts the enemy heroes it cannot see (#294, game 243 34:05-38:50). No bot API calls,
-- so tests/test_defend_outnumbered_rules.lua drives them with the game's numbers.
-- bots/lib/systems/defend_outnumbered.lua reads the team's danger map and calls these.
--
-- Game 243 (build e2219b5): three fights at our own towers in five minutes, three bots dead each time.
--   * t=2054, top T2: `hg-step step=lane-wave why=creeps-at-building ... heroes=0 allies=4` for all four bots, while
--     the forecast read `forecast-lane lane=top tier=2 enemies=5 seenAge=0 why=group-near` (t=2045 and t=2056). The
--     four walked to the wave in front of the tower; Techies, Io and Puck died t=2059-2067, 600-1150 in front of it.
--   * t=2164, top rim: `hg-fight-leash act=hold enemies=5 allies=4` and `hg-step step=hg-fight order=attack-move` for
--     Puck, Techies and Io (the fourth "ally" was counted out to 2500). From t=2168 the count was four (Death Prophet
--     had TP'd away at t=2158: `hg-fight-leash ... enemies=4 allies=4 heroesAtRim=2..4` t=2168-2170, `base-assign ...
--     heroesSeen=4` t=2173), still against the same three; all three died at t=2173 (Echo Slam).
--   * t=2314, mid T2: Primal Beast, Techies and Io took `lane-wave` (`heroes=0 allies=3`) with the forecast at 4
--     (t=2306), then 5 (t=2316); Techies and Primal Beast died t=2325-2326, Puck at t=2330.
-- The lane defence read heroes only in sight within 1600 of the tower, so with the five just outside that circle or in
-- the fog it went straight to the creep steps.
--
-- Game 244 (build 36f2112): each bot read its own verdict, and the readings split the team.
--   * t=2848-2866, Dire mid rim: the 4-5 defenders switched every second between `hg-fight-leash act=fall-back` and
--     `act=free`, and the mid range barracks fell at t=2864. The fall-back counted ours within 1600 of the rim plus
--     1200 around each bot (allies=2-3); PR #346's leash counted 2500 around the rim (allies=4-5) in the same seconds.
--   * The lane wait let go for 2-3 s at a time: 6 of 19 `lane-wave-skip` lines were followed within 2 s by a
--     `lane-wave` / `lane-creep` step of the same bot (t=947 three Dire bots skip with fog=5, all four step to the wave
--     at t=949; t=1087 Bloodseeker skips and steps to a creep in the same second, as an ally walks in).
-- So each spot now has one verdict per team (a rim, a T1 / T2), counted around the spot, not around the asking bot,
-- and held (RimVerdict, LaneWait).
local Rules = {}

-- The enemy count at a spot: heroes whose last-seen spot is within FOG_RADIUS of it, seen in the last FOG_SEEN
-- seconds. These are the defend forecast's own numbers (#388, defend_forecast_rules.lua NEAR_RADIUS 2500 / SEEN_AGE
-- 10), so this count agrees with the `forecast-lane enemies=` line. Map-scale choices, not game data.
Rules.FOG_RADIUS = 2500
Rules.FOG_SEEN = 10
-- Allies TPing to within this of the spot count as ours (as defend.lua DefendTpHold and Utils.ConsiderTPToTarget).
Rules.TP_RADIUS = 2500
-- T1 / T2 with no enemy hero in sight: the bot waits behind the tower when the enemies counted there are at least
-- LANE_MARGIN more than ours. 1, the margin the in-sight rule already backs off at (defend.lua LaneDefendThink: even =
-- allies >= enemies). The review suggested 2 ("outnumber us by 2+"), but each game 243 case had a margin of 1 at the
-- step (5 against 4 at t=2054, 4 against 3 at t=2314), so 2 would not have stopped one of them. Waiting costs little:
-- the tower hits the creeps, and a ranged bot still hits those in its range.
Rules.LANE_MARGIN = 1
-- The wait: HOLD_BACK behind the tower on the fountain side, the spot the in-sight rule backs off to (lane-back
-- outnumbered, 400), so the bot does not walk again when the heroes come into sight. Inside the tower's attack range
-- (GameValues.Tower[1..4].AttackRange 700, scripts/npc/npc_units.txt), so a hero who dives for the bot takes tower
-- hits. HOLD_ARRIVE: within this of the spot it is there and may hit a creep in its own range. Choices.
Rules.HOLD_BACK = 400
Rules.HOLD_ARRIVE = 200
-- The lane wait holds this long after the last read that fired it, so one read with fewer enemies (a hero stepping
-- out past 2500, an ally walking in) does not send the defenders to the wave (game 244: the waits let go for 2-3 s).
-- As the in-sight rule's own hold after a lane-back (DefendLaneRules.LANE_BACK_SECONDS, 4). A choice.
Rules.LANE_WAIT_HOLD = 4
-- A lane rim's hg-fight falls back (hg-back) when the enemies counted near the rim are at least RIM_MARGIN more than
-- our heroes at it (within RIM_ALLY_RADIUS of the rim, plus TPs).
-- 1, as the lane: the rim's own step already fights only with one more of ours than heroes at the rim
-- (DefendLaneRules.HighGroundStep). The review suggested 2: t=2164 reads 5 against 4 (a margin of 1).
-- With PR #346 merged, its leash holds the rim between this and a free fight (two more of ours).
-- RIM_ALLY_RADIUS: 2500, the radius the rim's own step and PR #346's leash count ours out to (defend.lua alliesAtRim),
-- so the three read one number (game 244 t=2848-2866: this rule at 1600 read 2-3 while the leash read 4-5, and the
-- defenders went back and forth). It also covers the spot hg-back walks to: the Ancient is about 1700-2000 from a lane
-- rim (game 243 top: toSpot=329 at ancDist=1736, toSpot=235 at ancDist=1981), so a team that fell back there still
-- counts and goes up together. The cost (game 243 t=2168-2173): Bloodseeker (the human), about 2200 north of the top
-- rim, counts, though only three of ours stood at it. So from t=2168 this rule reads 4 against 4 and its hold ends at
-- about t=2170 (at 1600 it read 4 against 3 to the wipe at t=2173). After that the three are probably back in the rim
-- fight before the wipe: the rim's own step picks hg-fight whenever fewer than four heroes stand at the rim
-- (HighGroundStep, ours >= heroes + 1; `hg-step step=hg-fight heroes=2 allies=4` at t=2169). A choice; see the
-- maintainer question on PR #566.
Rules.RIM_MARGIN = 1
Rules.RIM_ALLY_RADIUS = 2500
-- A rim verdict stands FALL_BACK_HOLD seconds, both ways, so one count at the edge of a radius does not flip it (as
-- DefendLaneRules.HG_STEP_HOLD, 3). A fall-back holds that long after the last outnumbered read; once it ends, the
-- free verdict holds that long too, unless a read is RIM_BREAK_MARGIN or more above ours (a real change, not one count
-- at an edge). The cost: a fall-back by one can come up to 3 s late after a fall-back just ended. Choices.
Rules.FALL_BACK_HOLD = 3
Rules.RIM_BREAK_MARGIN = 2

-- Enemies whose last-seen spot is within radius of (x, y), seen at most maxUnseen seconds ago. enemies: the danger
-- map's entries { x =, y =, unseen = seconds since seen } (danger_map.lua: the dead are left out, a respawned hero sits
-- at its fountain).
function Rules.Count(enemies, x, y, radius, maxUnseen)
	local count, radius2 = 0, radius * radius
	for _, e in ipairs(enemies or {}) do
		local dx, dy = (e.x or 0) - x, (e.y or 0) - y
		if (e.unseen or 0) <= maxUnseen and dx * dx + dy * dy <= radius2 then
			count = count + 1
		end
	end
	return count
end

-- Our heroes at a spot: the player ids near it (nearIds), the bot itself once (it may still be walking in), and the
-- allies TPing there (tpIds) not counted yet. Returns the count and how many of it came from TPs.
function Rules.Ours(nearIds, tpIds, botId)
	local counted, ours, tp = {}, 0, 0
	for _, id in ipairs(nearIds or {}) do
		if not counted[id] then
			counted[id], ours = true, ours + 1
		end
	end
	if botId ~= nil and not counted[botId] then
		counted[botId], ours = true, ours + 1
	end
	for _, id in ipairs(tpIds or {}) do
		if not counted[id] then
			counted[id], ours, tp = true, ours + 1, tp + 1
		end
	end
	return ours, tp
end

-- Ours at a spot for the team's verdict there: the player ids near the spot and the TPs, without the asking bot (a bot
-- outside the radius would read one more than a bot inside it), but at least one: the defender who asks.
-- Returns the count and how many of it came from TPs.
function Rules.TeamOurs(nearIds, tpIds)
	local ours, tp = Rules.Ours(nearIds, tpIds, nil)
	return math.max(ours, 1), tp
end

-- T1 / T2, no enemy hero in sight: skip the creeps and wait behind the tower? fog: Count at the tower; ours: Ours
-- there.
-- Returns skip and the margin (fog - ours).
function Rules.LaneWaveSkip(fog, ours)
	local margin = (fog or 0) - (ours or 1)
	return margin >= Rules.LANE_MARGIN, margin
end

-- A verdict read earlier than its own read (a new game clock, the tests' reset) is no verdict.
local function Current(prev, now)
	if prev == nil or prev.readAt == nil or now < prev.readAt then
		return nil
	end
	return prev
end

-- The team's wait at a T1 / T2: on at a LaneWaveSkip read, and kept LANE_WAIT_HOLD seconds after the last such read,
-- so it ends only once the count has stayed under the margin that long, not on one read with fewer.
--   prev  the tower's last wait (nil: none) { on =, untilAt =, readAt = }; fog, ours: this read
-- Returns the wait { on =, why = "fog-outnumbered" (this read) | "fog-held" (an even read inside the hold) | nil,
-- margin =, untilAt =, readAt = now }.
function Rules.LaneWait(prev, fog, ours, now)
	prev = Current(prev, now)
	local skip, margin = Rules.LaneWaveSkip(fog, ours)
	if skip then
		return {
			on = true,
			why = "fog-outnumbered",
			margin = margin,
			untilAt = now + Rules.LANE_WAIT_HOLD,
			readAt = now,
		}
	end
	if prev ~= nil and prev.on and now < prev.untilAt then
		return { on = true, why = "fog-held", margin = margin, untilAt = prev.untilAt, readAt = now }
	end
	return { on = false, margin = margin, readAt = now }
end

-- The team's verdict at a lane rim: "fall-back" or "free", each held FALL_BACK_HOLD seconds (see there).
--   prev     the rim's last verdict (nil: none) { act =, untilAt =, readAt = }. Read more than FALL_BACK_HOLD ago (no
--            defender read the rim since), no hold is left in it.
--   enemies  the larger of Count at the rim and the rim's own hero count; allies: TeamOurs at the rim
-- Returns the verdict { act =, why =, margin = enemies - allies, untilAt = the end of its hold (nil: none), readAt =,
-- changed = the act differs from prev's (no verdict reads as free) }. why:
--   fall-back  "outnumbered": this read is RIM_MARGIN or more above ours; "held": a read under that inside the hold
--   free       "even": not outnumbered (or the fall-back hold ran out); "free-held": outnumbered by less than
--              RIM_BREAK_MARGIN inside the free hold that follows a fall-back
function Rules.RimVerdict(prev, enemies, allies, now)
	prev = Current(prev, now)
	local lastAct = prev ~= nil and prev.act or "free"
	if prev ~= nil and now - prev.readAt > Rules.FALL_BACK_HOLD then
		prev = nil
	end
	local margin = (enemies or 0) - (allies or 1)
	local wasBack = prev ~= nil and prev.act == "fall-back"
	local held = prev ~= nil and prev.untilAt ~= nil and now < prev.untilAt
	local function verdict(act, why, untilAt)
		return {
			act = act,
			why = why,
			margin = margin,
			untilAt = untilAt,
			readAt = now,
			changed = act ~= lastAct,
		}
	end
	if margin >= Rules.RIM_MARGIN then
		if wasBack or not held or margin >= Rules.RIM_BREAK_MARGIN then
			return verdict("fall-back", "outnumbered", now + Rules.FALL_BACK_HOLD)
		end
		return verdict("free", "free-held", prev.untilAt)
	end
	if wasBack and held then
		return verdict("fall-back", "held", prev.untilAt)
	end
	if wasBack then
		return verdict("free", "even", now + Rules.FALL_BACK_HOLD)
	end
	return verdict("free", "even", held and prev.untilAt or nil)
end

return Rules
