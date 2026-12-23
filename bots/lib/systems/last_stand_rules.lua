-- Pure rules for the last stand at our Ancient (#294). The v0.14 Workshop game, 44:10-44:40: five Dire heroes at the
-- Radiant Ancient; Wraith King and Anti-Mage walked out to hit Broodmother (`hg-step step=ancient-heroes ... order=attack
-- target=hero_broodmother`) while Windranger was still 1169 away and Techies 1300 away, Wraith King died 3 s later,
-- Windranger came in after him, Anti-Mage died at 44:38 and Techies arrived at 44:39: four heroes fed one or two at a
-- time into five.
-- Maintainer decision (2026-12-23): "wait for group up, and keep chipping. aiming for killable hero that is behind other
-- enemy front line is suicidal, so aiming the closest does make sense but only chip when they can not kill any enemy";
-- and "when chipping, stand behind the ancient so bots can back off to fountain faster. when there is no hero, bots
-- can pull enemy creep wave to fountain like as is"; and "always buyback".
local Rules = {}

-- Enemies no further than the closest one + this are the same front line; one further back is behind it.
Rules.FRONT_MARGIN = 300
-- The hold's defend desire: above Valve's attack mode (it reads 0.95: `mode=attack/0.95` in that game) and team roam's
-- 0.96 follow, below a human's danger ping (0.97) and the hard / creep-low retreats (0.98).
Rules.HOLD_DESIRE = 0.965
-- A holding bot hits an enemy within its attack range + REACH_EXTRA of it, while it stands within LEASH of the hold
-- spot (behind the Ancient, on the fountain side); further out it walks back instead of chasing.
Rules.REACH_EXTRA = 200
Rules.LEASH = 800
-- The hold spot: this far from the Ancient toward our fountain (the base-rim hold's homeSpot). Closer than AT_SPOT is
-- standing on it.
Rules.HOLD_BEHIND = 300
Rules.AT_SPOT = 250
-- Enemy heroes this close to the Ancient are at it (the desire helper's enemiesAtAncient radius, defend.lua).
Rules.ANCIENT_RADIUS = 2200
-- How long defend.lua keeps the team's plan (seconds): one plan for the whole team, so every bot holds or commits
-- together (a bot that commits alone is the 44:23 pattern again).
Rules.PLAN_SECONDS = 0.3
-- Allies within this of the hold spot are grouped (they count against the enemies).
Rules.GROUP_RADIUS = 1600
-- A kill counts an ally's damage only when it stands within its attack range + REACH_EXTRA of the enemy and is not
-- disabled (like Fu.IsOtherAllyCanKill: no damage from allies who would have to walk in), over KILL_SECONDS of what
-- it has ready now (GetEstimatedDamageToTarget).
Rules.KILL_SECONDS = 2
-- A commit holds this long (seconds) before the team may hold again: no defend 0.965 / attack 0.95 flip each plan
-- when a target sits on the kill line or an ally on the group edge.
Rules.COMMIT_HOLD = 3
-- Below this Ancient HP nobody waits: all in (the siege group-up already stops below 0.4, `ancientLow`).
Rules.ANCIENT_LOW = 0.4
-- A buyback that saves fewer seconds than this is not worth it.
Rules.BUYBACK_MIN_LEFT = 5
-- Enemy heroes this close to the Ancient (its T4s included, not the T3 rims ~1800-2100 out) call the buyback.
Rules.BUYBACK_RADIUS = 1600

-- s = {
--   enemyCount  enemy heroes at our Ancient, seen or last seen (fog included)
--   enemies     the visible, attackable ones: { dist = to the hold spot, killable = bool }
--   alliesNear  our alive heroes within GROUP_RADIUS of the hold spot
--   alliesAlive our alive heroes
--   ancientHp   0..1
-- }
-- The front line is measured from the hold spot, so every bot of the team reads the same step and target.
-- Returns step, why, index of the target in s.enemies (or nil):
--   "commit" (today's fight: attack mode): why = "even" (no longer outnumbered), "ancient-low",
--            or "kill" (a front-line enemy our allies in reach can kill; the target is the closest such);
--   "gather" (outnumbered, allies still on their way): hold behind the Ancient; the target is the closest enemy, hit
--            by a bot only when it is in that bot's reach (defend.lua);
--   "chip"   (outnumbered, everyone alive is here, nothing killable): the same hold.
-- nil when no enemy hero is at the Ancient (creeps only: today's wave defence).
function Rules.Plan(s)
	if (s.enemyCount or 0) <= 0 then
		return nil
	end
	local enemies = s.enemies or {}
	local closest, closestDist = nil, math.huge
	for i, enemy in ipairs(enemies) do
		if enemy.dist < closestDist then
			closest, closestDist = i, enemy.dist
		end
	end
	local count = math.max(s.enemyCount, #enemies)
	if (s.ancientHp or 1) < Rules.ANCIENT_LOW then
		return "commit", "ancient-low", closest
	end
	if count <= (s.alliesNear or 0) then
		return "commit", "even", closest
	end
	local kill, killDist = nil, math.huge
	for i, enemy in ipairs(enemies) do
		if enemy.killable and enemy.dist <= closestDist + Rules.FRONT_MARGIN and enemy.dist < killDist then
			kill, killDist = i, enemy.dist
		end
	end
	if kill ~= nil then
		return "commit", "kill", kill
	end
	if (s.alliesNear or 0) < (s.alliesAlive or 0) then
		return "gather", "allies-coming", closest
	end
	return "chip", "outnumbered", closest
end

-- The commit latch. state: one table per team, kept by defend.lua ({ commitUntil, why }). A commit (re)starts the
-- latch; a hold inside it stays a commit (why= the commit's, "+held"). A plan with no enemy hero ends it.
-- Returns step, why.
function Rules.Latch(state, now, step, why)
	if step == nil then
		state.commitUntil, state.why = nil, nil
		return nil, why
	end
	if step == "commit" then
		state.commitUntil, state.why = now + Rules.COMMIT_HOLD, why
		return step, why
	end
	if state.commitUntil ~= nil and now < state.commitUntil then
		return "commit", tostring(state.why) .. "+held"
	end
	state.commitUntil, state.why = nil, nil
	return step, why
end

-- Whether a holding bot may hit its target: it stands within LEASH of the hold spot.
function Rules.MayHit(distToSpot)
	return distToSpot <= Rules.LEASH
end

-- "always buyback" (maintainer, 2026-12-23): while enemy heroes are at our Ancient (its T4s included), a dead hero with
-- buyback buys back at any level and position, unless it respawns within BUYBACK_MIN_LEFT anyway.
function Rules.AncientBuyback(heroesAtAncient, remaining)
	return (heroesAtAncient or 0) >= 1 and (remaining or 0) > Rules.BUYBACK_MIN_LEFT
end

-- No buyback while the hero reincarnates (the Aegis, or Wraith King's Reincarnation ready when he fell): the gold
-- would buy nothing. The v0.14 game, 44:26-44:29: Wraith King (Reincarnation level 3 since 43:20) bought back 2 s
-- after he fell (`buyback why=enemies-at-base remaining=65`), and the enemy log read him up again 3 s after the fall;
-- whether that was the Reincarnation or the buyback is unverified (no death line for him). delay: the reincarnation
-- delay read while he was alive (nil: none ready); the delays are KillWindowRules' (game data). Returns true to wait.
Rules.REINCARNATE_MARGIN = 0.5
function Rules.Reincarnating(delay, sinceDeath)
	return delay ~= nil and (sinceDeath or 0) < delay + Rules.REINCARNATE_MARGIN
end

return Rules
