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
-- 0.96 follow, below a human's forced order (0.97) and the hard / creep-low retreats (0.98). A bot whose attack mode
-- reads above it gets the raised hold instead (Rules.OverAttack).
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

-- A hurt bot in the last stand (game 237, 57:17-57:33: Primal Beast at 32% and Bloodseeker at 30-34% printed
-- `base-desire 0.12->0.00 why=base-not-needed was=hg-outnumbered` while the Ancient fell 0.99 -> 0.27 in 30 s; the
-- last stand left out every bot under 30% HP). It stays in the defence: it holds further back, on the line from the
-- Ancient to our fountain, and hits only what it reaches from there while no enemy hero is hitting it.
-- Under HURT_HP a bot is hurt; it stays hurt until HURT_RELEASE (no flip between the two spots at the line). 0.35: every
-- bot #12's hurt-and-hit release (SafetyRules.DefendLowHpRelease, under 35% while a hero hits it) lets go is hurt here,
-- so the keep below never lifts a released bot to the 0.965 hold (game 237: those releases read 0.30-0.34).
Rules.HURT_HP = 0.35
Rules.HURT_RELEASE = 0.45
-- The hurt spot: this far from the Ancient toward our fountain (map-scale choice. Radiant: game 237's base-rim spot
-- -6093,-5595, 300 from the Ancient toward the fountain, is 909 from the fountain at -6619,-6336 (map_info.lua), so the
-- Ancient is about 1210 from it and the spot about 410 short of it, inside the fountain's AttackRange 1200
-- (npc_units.txt dota_fountain). Dire's distance is unverified, taken as the same).
Rules.HURT_BEHIND = 800
-- Hit by an enemy hero within this many seconds: not safe, walk into the fountain instead of hitting back.
Rules.HURT_SAFE_SECONDS = 2
-- The hurt hold's desire: the last stand's plain 0.90, under the retreats that fire on a hurt bot (0.93-0.98 in game
-- 237), so a retreat still takes it out of a fight (#12, game 067: Primal Beast held at his base at 29% died 732 from
-- the fountain); above farm, push and the 0.12 a hurt bot read before.
Rules.HURT_DESIRE = 0.9

-- Whether this bot counts as hurt. wasHurt: its last reading (the hysteresis).
function Rules.Hurt(wasHurt, hp)
	return hp < Rules.HURT_HP or wasHurt == true and hp < Rules.HURT_RELEASE
end

-- The desire the last stand puts on this bot's base lane, or nil for today's desire. Not hurt: HOLD_DESIRE while the
-- team gathers or chips (a commit fights through attack mode). Hurt: HURT_DESIRE on every step but a low Ancient
-- (all in, today's fight); a commit's "+held" latch counts as its commit.
-- STAND_DESIRE: the last stand's own desire (the desire helper's lastStandDesire), what a cut bot reads back on a step
-- with no hold (a commit, a low Ancient), so attack mode (0.95) fights it and nothing below 0.90 takes it away.
Rules.STAND_DESIRE = 0.9
function Rules.HoldDesire(step, why, hurt)
	if step == nil then
		return nil
	end
	if hurt then
		if string.find(tostring(why), "ancient-low", 1, true) == 1 then
			return nil
		end
		return Rules.HURT_DESIRE
	end
	if step == "gather" or step == "chip" then
		return Rules.HOLD_DESIRE
	end
	return nil
end

-- The raised hold: above the bot's attack desire (maintainer 2026-12-24, on #553: "use your default answers"; the
-- default was to return the hold above the attack desire while the plan says gather or chip). Game 240, the chip window
-- t=3407-3439: Bloodseeker's Valve attack mode read 1.08, 1.37, 1.24, 1.14 and 1.42 over the 0.965 hold (`mode=attack/
-- 1.08`), and he went from 0.99 to 0.57 HP in 5 s. Over games 230-242 only Bloodseeker's attack mode read above 1, up to
-- 1.60 (game 237 t=2819); every other hero's tops at 0.95, under HOLD_DESIRE, so for them nothing changes.
-- Once the bot's attack mode is read at or above the hold, the hold returns the larger of OVER_ATTACK_FLOOR (the outpost
-- hero holds' BOT_DESIRE_OVERRIDE * 1.5, mode_outpost_generic.lua) and the highest attack desire read + OVER_ATTACK_MARGIN,
-- for as long as the hold lasts: a raise that lasted only while attack is the active mode would hand the bot back to
-- attack on the next think (game 240: [SHy-FLIP] changes=6 by t=3426). The floor leaves one attack think per stand in
-- most games (7 of the 3964 attack readings in the mode, FLIP and death lines of games 230-242 were above 1.45).
-- The raised hold outbids the retreats under 1 (the hard and creep-low retreats, 0.98) and Valve's evasive mode (1.00)
-- for the whole hold; attack did only while its desire stayed above them (game 240 t=3412: the creep-low retreat took
-- Bloodseeker out at 0.57 HP, with this raise he stays on the spot until HURT_HP). It stays under a retreat override (RETREAT_OVERRIDE and up, the bot's own retreat desire of this
-- think: the 1.10 run from Medusa's Stone Gaze or under 20% HP, the 1.25 over-evasive, the 1.50 item combine, Weaver's
-- 2.0), so those win as they did over a lower attack. A human's forced order (0.97): defend.lua skips the raise while one
-- runs. The hurt line (HURT_HP) takes a raised bot off it, to HURT_DESIRE.
-- The record ends when no hold was asked for OVER_ATTACK_GAP seconds (a commit, a death, the end of the stand).
Rules.OVER_ATTACK_FLOOR = 1.5
Rules.OVER_ATTACK_MARGIN = 0.05
Rules.OVER_ATTACK_GAP = 5
Rules.RETREAT_OVERRIDE = 1
-- state: the bot's own record ({ attack, at }); now: game time; hold: HoldDesire's answer for a fit bot on gather /
-- chip; attack: its attack mode's desire when attack is its active mode now, else nil; retreat: its retreat desire of
-- this think, else nil.
-- Returns the desire to return, and the attack desire it beats (nil: no raise, the desire is the hold).
function Rules.OverAttack(state, now, hold, attack, retreat)
	if state.at == nil or now - state.at > Rules.OVER_ATTACK_GAP then
		state.attack = nil
	end
	state.at = now
	if attack ~= nil and attack >= hold and attack > (state.attack or 0) then
		state.attack = attack
	end
	if state.attack == nil then
		return hold, nil
	end
	local raised = math.max(Rules.OVER_ATTACK_FLOOR, state.attack + Rules.OVER_ATTACK_MARGIN)
	if retreat ~= nil and retreat >= Rules.RETREAT_OVERRIDE then
		raised = math.max(hold, math.min(raised, retreat - 0.01))
	end
	return raised, state.attack
end

-- The cuts a bot inside the last stand never takes on its base lane: the base assignment's "no rim needs you", the high
-- ground's outnumbered cut, and the hurt-and-hit release (#12's SafetyRules.DefendLowHpRelease, `low-hp-hit`); the
-- hurt hold's own steps take it to the fountain instead. A human's order or ping, Roshan / Tormentor and the other-lane
-- zeros keep their reading.
Rules.KEEP_OVER = { ["base-not-needed"] = true, ["hg-outnumbered"] = true, ["low-hp-hit"] = true }
function Rules.KeepOver(why)
	return Rules.KEEP_OVER[why or ""] == true
end

-- A hurt bot's order. s = { step, why, heroHit (an enemy hero hit it within HURT_SAFE_SECONDS), spotDist (to the hurt
-- spot), targetDist (to the plan's target, nil: none), range (its attack range), creepInRange (a lane creep within
-- its attack range) }.
-- Returns "fountain" (hit by a hero: into the fountain), "kill" (the team's kill and this bot is in reach: it was
-- counted), "hit" (the target, in its attack range from the spot), "creep", or "spot" (walk to / stay on the hurt spot).
function Rules.HurtAct(s)
	if s.heroHit then
		return "fountain"
	end
	local inReach = s.targetDist ~= nil and s.targetDist <= (s.range or 0) + Rules.REACH_EXTRA
	if s.step == "commit" and string.find(tostring(s.why), "kill", 1, true) == 1 and inReach then
		return "kill"
	end
	if s.spotDist > Rules.LEASH then
		return "spot"
	end
	if s.targetDist ~= nil and s.targetDist <= (s.range or 0) then
		return "hit"
	end
	if s.spotDist <= Rules.AT_SPOT and s.creepInRange then
		return "creep"
	end
	return "spot"
end

-- "always buyback" (maintainer, 2026-12-23): while enemy heroes are at our Ancient (its T4s included), a dead hero with
-- buyback buys back at any level and position, unless it respawns within BUYBACK_MIN_LEFT anyway.
function Rules.AncientBuyback(heroesAtAncient, remaining)
	return (heroesAtAncient or 0) >= 1 and (remaining or 0) > Rules.BUYBACK_MIN_LEFT
end

-- An ancient-stand buyback keeps the stand (2026-12-24 review of game 243). t=3884 Techies bought back
-- (`buyback why=ancient-stand anc=1.00 base=1`, the base siege on since t=3883), and at t=3892, at full HP, the
-- retreat mode's hard retreat took him out (`hard-retreat healthy-outnumbered hp=1.00 allies=2 visible=3`, 0.98)
-- with an escape Blast Off; at t=3897 the siege cleared (`base-siege-clear why=left`), Earthshaker at 0.24 and Shadow
-- Demon at 0.40 leaving. The retreat mode's own last stand had not started: it needs the Ancient under 95% or both T4s
-- down, and the Ancient was at 1.00 with both T4s up. The buyback asks for less (an enemy hero within BUYBACK_RADIUS).
-- So the bought-back bot keeps the retreat's last stand (no hard retreat, its healthy-HP holds included) while
-- the base siege lasts, until its HP falls under HURT_HP (the hurt line above), or BUYBACK_STAND_SECONDS pass.
Rules.BUYBACK_STAND_SECONDS = 30
-- The base siege record's age limit: defend.lua's BASE_SIEGE_HOLD (Defend.GetBaseSiege), the one its readers use.
Rules.SIEGE_HOLD = 10
-- boughtAt: the buyback's game time; now; siegeAge: seconds since the base siege record was refreshed (nil: no record,
-- or cleared by base-siege-clear); hp: 0..1 (the caller passes 0 for a death since its last reading).
-- Returns hold (true while the stand lasts), why it ended ("siege-clear", "hp" or "timeout"; nil while it holds), and the
-- seconds left of BUYBACK_STAND_SECONDS.
function Rules.BuybackStand(boughtAt, now, siegeAge, hp)
	local left = math.max(0, Rules.BUYBACK_STAND_SECONDS - (now - boughtAt))
	if siegeAge == nil or siegeAge > Rules.SIEGE_HOLD then
		return false, "siege-clear", left
	end
	if (hp or 0) < Rules.HURT_HP then
		return false, "hp", left
	end
	if left <= 0 then
		return false, "timeout", left
	end
	return true, nil, left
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
