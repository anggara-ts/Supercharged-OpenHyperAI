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
-- How long defend.lua keeps a bot's plan (seconds).
Rules.PLAN_SECONDS = 0.3
-- Allies within this of the hold spot are grouped (their damage counts for a kill).
Rules.GROUP_RADIUS = 1600
-- The seconds of our grouped allies' damage a kill may take (GetEstimatedDamageToTarget with what is ready now).
Rules.KILL_SECONDS = 3
-- Below this Ancient HP nobody waits: all in (the siege group-up already stops below 0.4, `ancientLow`).
Rules.ANCIENT_LOW = 0.4
-- A buyback that saves fewer seconds than this is not worth it.
Rules.BUYBACK_MIN_LEFT = 5
-- Enemy heroes this close to the Ancient (its T4s included, not the T3 rims ~1800-2100 out) call the buyback.
Rules.BUYBACK_RADIUS = 1600

-- s = {
--   enemyCount  enemy heroes at our Ancient, seen or last seen (fog included)
--   enemies     the visible, attackable ones: { dist = to the bot, killable = bool, reach = bool }
--   alliesNear  our alive heroes within GROUP_RADIUS of the hold spot (the bot included when it is there)
--   alliesAlive our alive heroes (the bot included)
--   ancientHp   0..1
-- }
-- Returns step, why, index of the target in s.enemies (or nil):
--   "commit" (today's fight: attack mode, the nearest hero): why = "even" (no longer outnumbered), "ancient-low",
--            or "kill" (a front-line enemy our grouped allies can kill; the target is the closest such);
--   "gather" (outnumbered, allies still on their way): hold behind the Ancient, hit only the closest in reach;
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
	local target = closest ~= nil and enemies[closest].reach and closest or nil
	if (s.alliesNear or 0) < (s.alliesAlive or 0) then
		return "gather", "allies-coming", target
	end
	return "chip", "outnumbered", target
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

return Rules
