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
-- A lane rim's hg-fight falls back (hg-back) when the enemies counted near the rim are at least RIM_MARGIN more than
-- our heroes at it (within RIM_ALLY_RADIUS of the rim, plus TPs, not the 2500 the rim's step counts ours out to).
-- 1, as the lane: the rim's own step already fights only with one more of ours than heroes at the rim
-- (DefendLaneRules.HighGroundStep). The review suggested 2: t=2164 reads 5 against 3 (a margin of 2), but from
-- t=2168 it reads 4 against 3, so with 2 the hold would have run out and sent the three back up to the rim before the
-- wipe at t=2173.
-- With PR #346 merged, its leash holds the rim between this and a free fight (two more of ours). RIM_ALLY_RADIUS: the
-- radius the rim's own hero count uses (defend.lua, heroesAtRim and the base-assign rims, 1600).
Rules.RIM_MARGIN = 1
Rules.RIM_ALLY_RADIUS = 1600
-- Ours at the rim also counts the allies within RIM_GROUP_RADIUS of the bot: they go up with it. Without them a
-- fall-back would latch once the T3 is down: hg-back walks to the Ancient (defend.lua homeSpot, Ancient + 300),
-- which is out of the rim's 1600 (game 243, top: the rim -6510,-3644 read toSpot=235 at ancDist=1981, toSpot=329
-- at ancDist=1736), so five grouped there would each count one and keep falling back from two. 1200: the radius of
-- the back-off count around the bot (defend.lua DefendThink, hit-outnumbered). A choice.
Rules.RIM_GROUP_RADIUS = 1200
-- The fall-back holds this long after the last outnumbered reading, so one count at the edge of a radius does not send
-- the bot back up (as DefendLaneRules.HG_STEP_HOLD, 3). A choice.
Rules.FALL_BACK_HOLD = 3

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

-- T1 / T2, no enemy hero in sight: skip the creeps and wait behind the tower? fog: Count at the tower; ours: Ours
-- there.
-- Returns skip and the margin (fog - ours).
function Rules.LaneWaveSkip(fog, ours)
	local margin = (fog or 0) - (ours or 1)
	return margin >= Rules.LANE_MARGIN, margin
end

-- A lane rim's hg-fight: fall back? enemies: the larger of Count at the rim and the rim's own hero count; allies: Ours
-- at the rim; heldUntil: the end of the bot's last fall-back hold (nil: none).
-- Returns fallBack, why ("outnumbered", "held" or nil), the margin (enemies - allies) and the new heldUntil.
function Rules.RimFallBack(enemies, allies, heldUntil, now)
	local margin = (enemies or 0) - (allies or 1)
	if margin >= Rules.RIM_MARGIN then
		return true, "outnumbered", margin, now + Rules.FALL_BACK_HOLD
	end
	if heldUntil ~= nil and now < heldUntil then
		return true, "held", margin, heldUntil
	end
	return false, nil, margin, nil
end

return Rules
