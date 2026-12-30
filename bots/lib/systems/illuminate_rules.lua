-- Pure rules for Keeper of the Light's Illuminate, Spirit Form and fight Blinding Light (#378): plain numbers and
-- { x, y } points in, so tests/test_illuminate_rules.lua and tests/test_keeper_of_the_light.lua check them without
-- the bot API. The API side is bots/heroes/hero_keeper_of_the_light.lua.
--
-- Game data (Valve datafeed, herodata hero_id=90, 7.42):
--   Illuminate: channel up to max_channel_time 3s, then a wave goes range 1550 at speed 900, radius 400 wide; it deals
--     total_damage 185/290/395/500 scaled by the time charged; cast point 0, mana 100/125/150/175, cooldown 13.
--   Spirit Form: duration 40/45/50s, cooldown 85/80/75, mana 75/125/175, +100/150/200 cast range; "allows Illuminate
--     to be channeled by a separate spirit and heal allies" (illuminate_heal 60), so Keeper moves and casts freely.
local IlluminateRules = {}

-- Spirit Form for a fight: this many visible enemy heroes within SPIRIT_FIGHT_RANGE and a fight, defend or push on.
IlluminateRules.SPIRIT_FIGHT_ENEMIES = 2
IlluminateRules.SPIRIT_FIGHT_RANGE = 1600
-- Spirit Form for a wave clear: a push or defend with this many enemy lane creeps near, and this share of mana left
-- after the cast.
IlluminateRules.SPIRIT_WAVE_CREEPS = 4
IlluminateRules.SPIRIT_WAVE_MANA = 0.4
-- How far ahead a wave clear predicts a creep: a creep walking 3s (the full channel) covers ~1000, and a wave walking
-- at Keeper would be predicted behind him; within 1.5s it meets his creeps or him and stops.
IlluminateRules.WAVE_PREDICT_SECS = 1.5
-- Where a wave clear looks for creeps: 1200 in a push, lane or farm. A defend looks up to the wave's reach (range 1550,
-- radius 400, datafeed hero 90, less a margin for the creeps' walk during the cast = 1600), so a wave meeting our
-- creeps past the rim is aimed at (maintainer, game 124, 37:00: Keeper waited behind the tower, no Illuminate in 17s).
-- It needs no visible enemy hero within DEFEND_WAVE_SAFE of Keeper or the aim.
IlluminateRules.WAVE_SEARCH_RANGE = 1200
IlluminateRules.DEFEND_WAVE_RANGE = 1600
IlluminateRules.DEFEND_WAVE_SAFE = 1200

function IlluminateRules.WaveSearchRange(defending)
	if defending then
		return IlluminateRules.DEFEND_WAVE_RANGE
	end
	return IlluminateRules.WAVE_SEARCH_RANGE
end
-- Hold first, cast a moment later (the Puck / Ringmaster pattern): the outpost hold is read about 3 times a second.
IlluminateRules.HOLD_WAIT = 0.4
-- An engage wave charges at least this long before a "leaving" release: a release at ~0s does almost no damage
-- (game 121: 19 of 30 engage waves went out in 0.3s or less).
IlluminateRules.ENGAGE_MIN_SECS = 1.0
-- A wave cast releases once the damage so far kills this share of the creeps in the path.
IlluminateRules.WAVE_KILL_SHARE = 0.5
-- A wave or engage release only before this point: past it the channel ends by itself anyway.
IlluminateRules.RELEASE_EDGE = 50

-- Distance from (px, py) to the segment a-b (x / y only).
function IlluminateRules.SegmentDistance(ax, ay, bx, by, px, py)
	local dx, dy = bx - ax, by - ay
	local lengthSq = dx * dx + dy * dy
	local t = 0
	if lengthSq > 0 then
		t = math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy) / lengthSq))
	end
	local cx, cy = ax + t * dx - px, ay + t * dy - py
	return math.sqrt(cx * cx + cy * cy)
end

-- The far end of a wave from origin toward aim, length long (an aim on the origin: the origin itself).
function IlluminateRules.WaveEnd(origin, aim, length)
	local dx, dy = aim.x - origin.x, aim.y - origin.y
	local dist = math.sqrt(dx * dx + dy * dy)
	if dist < 1 then
		return { x = origin.x, y = origin.y }
	end
	return { x = origin.x + dx / dist * length, y = origin.y + dy / dist * length }
end

-- Is the point p in the path of a wave from origin toward aim, length long and radius wide?
function IlluminateRules.InWave(p, origin, aim, length, radius)
	local e = IlluminateRules.WaveEnd(origin, aim, length)
	return IlluminateRules.SegmentDistance(origin.x, origin.y, e.x, e.y, p.x, p.y) <= radius
end

-- Points a wave from origin toward aim passes over.
function IlluminateRules.CountInWave(points, origin, aim, length, radius)
	local count = 0
	for _, p in ipairs(points) do
		if IlluminateRules.InWave(p, origin, aim, length, radius) then
			count = count + 1
		end
	end
	return count
end

-- Where to aim or centre a spell: each point, and the middle of each pair of points.
function IlluminateRules.AimCandidates(points)
	local candidates = {}
	for i, p in ipairs(points) do
		candidates[#candidates + 1] = p
		for j = i + 1, #points do
			candidates[#candidates + 1] = { x = (p.x + points[j].x) / 2, y = (p.y + points[j].y) / 2 }
		end
	end
	return candidates
end

-- The aim for a wave clear (#378 game 122: a marching wave never got one, the old rule wanted a creep standing
-- still). units: list of { now = {x, y}, later = {x, y} }, where later is the creep's predicted spot when the wave
-- reaches it. Each candidate aim (every point and pair middle, now and later, within length) scores the creeps it
-- covers now plus those it covers later, so a wave that stops to fight and one that marches on both stay in the path.
-- A tie goes to the aim covering more creeps now (a wave walking at Keeper must not be aimed behind him).
-- Returns aim, the creeps covered later, the score and the creeps covered now; nil when nothing is in reach.
function IlluminateRules.BestWaveAim(units, origin, length, radius)
	local nowPoints, laterPoints, all = {}, {}, {}
	for _, unit in ipairs(units) do
		nowPoints[#nowPoints + 1] = unit.now
		laterPoints[#laterPoints + 1] = unit.later
		all[#all + 1] = unit.now
		all[#all + 1] = unit.later
	end
	local bestAim, bestLater, bestScore, bestNow = nil, 0, 0, 0
	for _, aim in ipairs(IlluminateRules.AimCandidates(all)) do
		local dx, dy = aim.x - origin.x, aim.y - origin.y
		if dx * dx + dy * dy <= length * length and dx * dx + dy * dy >= 1 then
			local inNow = IlluminateRules.CountInWave(nowPoints, origin, aim, length, radius)
			local inLater = IlluminateRules.CountInWave(laterPoints, origin, aim, length, radius)
			if inNow + inLater > bestScore or inNow + inLater == bestScore and inNow > bestNow then
				bestAim, bestLater, bestScore, bestNow = aim, inLater, inNow + inLater, inNow
			end
		end
	end
	return bestAim, bestLater, bestScore, bestNow
end

-- Damage the wave would deal if released now: total_damage scaled by the share of the channel done.
function IlluminateRules.DamageSoFar(elapsed, maxChannel, totalDamage)
	if maxChannel <= 0 then
		return totalDamage
	end
	return totalDamage * math.max(0, math.min(1, elapsed / maxChannel))
end

-- Why a wave clear releases early, or nil to keep charging. s: elapsed, maxChannel, inPath (creeps in the path now),
-- kills (of those, killed by the damage so far), leavingSoon (creeps in the path now that will be out of it when a
-- wave released now reaches them), coming (creeps not in the path yet that walk into it before a full release).
--   kills: the damage so far kills at least WAVE_KILL_SHARE of the creeps in the path.
--   leaving: most of the creeps in the path are about to walk out of it.
--   empty: nothing is left in the path or coming into it (killed by others, or walked off) after half a second.
function IlluminateRules.WaveReleaseWhy(s)
	if s.elapsed >= s.maxChannel - 0.1 then
		return nil
	end
	if s.inPath == 0 then
		if (s.coming or 0) == 0 and s.elapsed >= 0.5 then
			return "empty"
		end
		return nil
	end
	if s.kills >= 1 and s.kills >= math.ceil(s.inPath * IlluminateRules.WAVE_KILL_SHARE) then
		return "kills"
	end
	if s.leavingSoon >= 1 and s.leavingSoon * 2 > s.inPath then
		return "leaving"
	end
	return nil
end

-- Why an engage wave releases early, or nil. s: elapsed, maxChannel, valid (the target is alive and seen), killable
-- (the damage so far kills it), sideSoon (its predicted distance from the path line when a wave released now reaches
-- it), alongSoon (its predicted distance from the origin then), radius, length.
--   kill: the damage so far kills the target (at once, no minimum).
--   gone: the target died or vanished (after ENGAGE_MIN_SECS).
--   leaving: the target is about to step out of the path or past its end (after ENGAGE_MIN_SECS).
function IlluminateRules.EngageReleaseWhy(s)
	if s.elapsed >= s.maxChannel - 0.1 then
		return nil
	end
	if s.valid and s.killable then
		return "kill"
	end
	if s.elapsed < IlluminateRules.ENGAGE_MIN_SECS then
		return nil
	end
	if not s.valid then
		return "gone"
	end
	if s.sideSoon > s.radius - IlluminateRules.RELEASE_EDGE or s.alongSoon > s.length then
		return "leaving"
	end
	return nil
end

-- Spirit Form, or nil. s: enemies (visible enemy heroes within SPIRIT_FIGHT_RANGE), fight (a fight, defend or push
-- with them), pushDefend (a push or defend), laneCreeps (enemy lane creeps near), mana, maxMana, spiritCost,
-- illuminateCost. Mana for one Illuminate is always kept after the cast.
--   fight: SPIRIT_FIGHT_ENEMIES+ enemy heroes near and a fight on.
--   wave: a push or defend with SPIRIT_WAVE_CREEPS+ lane creeps and SPIRIT_WAVE_MANA of mana left after the cast.
function IlluminateRules.SpiritFormWhy(s)
	local manaAfter = s.mana - s.spiritCost
	if manaAfter < s.illuminateCost then
		return nil
	end
	if s.enemies >= IlluminateRules.SPIRIT_FIGHT_ENEMIES and s.fight then
		return "fight"
	end
	if
		s.pushDefend
		and s.laneCreeps >= IlluminateRules.SPIRIT_WAVE_CREEPS
		and manaAfter / math.max(1, s.maxMana) > IlluminateRules.SPIRIT_WAVE_MANA
	then
		return "wave"
	end
	return nil
end

-- Base defend (#378 game 122, 36:16-36:54: Radiant's five at our top high ground, Keeper at full mana cast nothing
-- for 38s, group-skip why=no-branch mode=retreat): a defend, or a retreat near our high ground, with enemy heroes in
-- one wave path and none close to Keeper.
IlluminateRules.BASE_DEFEND_HEROES = 2
-- No enemy hero this close to Keeper while he channels it himself (not in Spirit Form).
IlluminateRules.BASE_DEFEND_SAFE = 700
-- A retreat counts as a base defend this close to our Ancient or a tier-3 tower.
IlluminateRules.BASE_DEFEND_NEAR_BASE = 2500

-- Is this a base-defend spot? s: defending, retreating, baseDist (to our Ancient or nearest tier-3 tower), closest
-- (distance of the nearest visible enemy hero to Keeper), spirit (in Spirit Form: the spirit channels, he can walk).
function IlluminateRules.BaseDefendOn(s)
	if not s.defending and not (s.retreating and s.baseDist <= IlluminateRules.BASE_DEFEND_NEAR_BASE) then
		return false
	end
	return s.spirit or s.closest > IlluminateRules.BASE_DEFEND_SAFE
end

-- The aim through the most enemy heroes, creeps as the tie-break: aim, heroes and creeps covered; nil when fewer
-- than minHeroes are covered. Candidates are each hero and the middle of each pair within length.
function IlluminateRules.BestHeroAim(heroes, creeps, origin, length, radius, minHeroes)
	local bestAim, bestHeroes, bestCreeps = nil, 0, 0
	for _, aim in ipairs(IlluminateRules.AimCandidates(heroes)) do
		local dx, dy = aim.x - origin.x, aim.y - origin.y
		if dx * dx + dy * dy <= length * length and dx * dx + dy * dy >= 1 then
			local inHeroes = IlluminateRules.CountInWave(heroes, origin, aim, length, radius)
			local inCreeps = IlluminateRules.CountInWave(creeps, origin, aim, length, radius)
			if inHeroes > bestHeroes or inHeroes == bestHeroes and inCreeps > bestCreeps then
				bestAim, bestHeroes, bestCreeps = aim, inHeroes, inCreeps
			end
		end
	end
	if bestAim == nil or bestHeroes < minHeroes then
		return nil, bestHeroes, bestCreeps
	end
	return bestAim, bestHeroes, bestCreeps
end

-- Lane harass (#378, maintainer game 124, ~4:30: "he's still seems to cast on enemy creep though but not harassing
-- enemy enough using illuminate from safe distance"): in lane, an enemy hero in reach of the wave, Keeper out of
-- everyone's reach. Range 1450 keeps the hero well inside the wave's 1550 (datafeed hero 90).
IlluminateRules.LANE_HARASS_RANGE = 1450
IlluminateRules.LANE_HARASS_HP = 0.5
-- High mana casts freely; below it the mana after the cast must stay this share of the maximum.
IlluminateRules.LANE_HARASS_MANA_HIGH = 0.7
IlluminateRules.LANE_HARASS_MANA_AFTER = 0.35
-- Lane harass allowed? s: targetDist (to the enemy hero), hp (Keeper's HP ratio), margin (the smallest of
-- distance - (attack range + 300) over the visible enemy heroes; <= 0 means one can reach him), underTower, mana,
-- maxMana, cost (Illuminate), keepCost (Blinding Light + Chakra Magic he has, 0 when none), heroHit (an enemy hero hit
-- him within CAST_HIT_WINDOW: the release's "hit" rule would end the channel at once, #378 game 130). Returns true, or
-- false and "hit" when only the hit stops it.
function IlluminateRules.LaneHarassOn(s)
	if s.targetDist > IlluminateRules.LANE_HARASS_RANGE or s.hp < IlluminateRules.LANE_HARASS_HP then
		return false
	end
	if s.margin <= 0 or s.underTower then
		return false
	end
	local left = s.mana - s.cost
	if left < s.keepCost then
		return false
	end
	local maxMana = math.max(1, s.maxMana)
	if
		s.mana / maxMana < IlluminateRules.LANE_HARASS_MANA_HIGH
		and left / maxMana < IlluminateRules.LANE_HARASS_MANA_AFTER
	then
		return false
	end
	-- Checked last, so "hit" names a harass that was otherwise on (the illuminate-skip line).
	if s.heroHit then
		return false, "hit"
	end
	return true
end

-- Why a lane-harass wave releases early, or nil. The wave is launched when the channel ends and only then travels at
-- speed 900 (nothing is in flight while he channels), and its damage grows with the channel (datafeed hero 90:
-- 185-500 over max_channel_time 3), so it charges the full channel while Keeper is safe. s: elapsed, maxChannel,
-- engageWhy (EngageReleaseWhy: kill, or after 1s gone / leaving = the target is out of the 1550 x 400 path when a wave
-- released now arrives). Keeper being hit or reachable is a release in the hero file (ChannelAbortWhy).
-- A wave clear once the hero leaves (#378, maintainer game 335, 12:53 / 13:00: "he could have hold to clear wave
-- instead"; both released at 1.0s for 166 of 500 with 3-4 enemy creeps in the path): when the target is leaving and
-- creeps of the cast are still in the path, the wave turns into a wave clear and from then on releases by
-- WaveReleaseWhy (kills / leaving / empty, else the full charge). switched (it turned already), creepsInPath (the
-- cast's creeps in the path now) and waveWhy (WaveReleaseWhy on them) come from the hero file; left out, the rule is
-- the old one. Returns why (nil: keep charging) and true when the wave turns now.
-- A target that died or vanished (engageWhy "gone") turns it too (maintainer 2026-12-30, PR #389: "why not? if the
-- enemy hero walk back into the path then they will hit by illuminate"): the wave hits every enemy unit in its path,
-- so a hero who comes back into it is still hit, and the creeps get the full charge instead of the 1s floor.
function IlluminateRules.LaneHarassReleaseWhy(s)
	if s.elapsed >= s.maxChannel - 0.1 then
		return nil
	end
	if s.engageWhy == "kill" then
		return "kill"
	end
	if s.switched then
		return s.waveWhy
	end
	if (s.engageWhy == "leaving" or s.engageWhy == "gone") and (s.creepsInPath or 0) >= 1 then
		return s.waveWhy, true
	end
	return s.engageWhy
end

-- The illuminate-switch line's reason: why the hero part of a lane harass ended. engageWhy "leaving" stays; "gone"
-- is "dead" (the target is not alive) or "unseen" (alive, out of sight). nil for anything else.
function IlluminateRules.SwitchCause(engageWhy, alive)
	if engageWhy == "leaving" then
		return "leaving"
	end
	if engageWhy == "gone" then
		return alive and "unseen" or "dead"
	end
	return nil
end

-- Why a base-defend wave releases early: as a wave clear (WaveReleaseWhy on the heroes), but only "kills" before
-- ENGAGE_MIN_SECS, so it is not sent with almost no damage.
function IlluminateRules.GroupReleaseWhy(s)
	local why = IlluminateRules.WaveReleaseWhy(s)
	if why ~= "kills" and s.elapsed < IlluminateRules.ENGAGE_MIN_SECS then
		return nil
	end
	return why
end

-- Danger while Keeper channels it himself (#378 game 122, 15:33-15:38 and 32:58-33:02, 2 of his 5 deaths): the
-- outpost hold kept him in place at 1.5 while three heroes took him from 0.99 to 0.07 HP. The channel is released
-- (Illuminate End), the hold dropped and a new self-channel not started when an enemy hero hit him in the last second
-- and either
--   ttd: he dies (LastWillRules.SecondsToDie, the fastest loss over the last second) before the channel ends, with
--        DANGER_MARGIN to spare, after 2+ HP drops (one nuke at high HP reads as a fast loss for a second), or
--   hp:  he is under DANGER_HP.
IlluminateRules.DANGER_HP = 0.5
IlluminateRules.DANGER_MARGIN = 0.5
IlluminateRules.DANGER_DROPS = 2
-- Under this HP ratio with an enemy hero seen near, a channel is dangerous even with no hit in the last second.
IlluminateRules.DANGER_LOW_HP = 0.2
-- Spirit Form heal (#378 game 133, t=2467: asked from retreat at 0.14 HP with heroes near; he died at t=2471). Game
-- data (abilities_english.txt, keeper_of_the_light_spirit_form_Description): "allows Illuminate to be channeled by a
-- separate spirit", so his body is not held by the channel; the hold keeps only the cast point.
IlluminateRules.SPIRIT_HEAL_LOW_HP = 0.3
IlluminateRules.SPIRIT_HEAL_RETREAT_HP = 0.4
IlluminateRules.ENEMY_NEAR_RANGE = 1200

-- Why a Spirit Form heal is not started, or nil. s: hp (ratio), enemyNear (enemy hero seen within ENEMY_NEAR_RANGE),
-- retreat (the active mode is retreat).
function IlluminateRules.SpiritHealSkipWhy(s)
	if s.enemyNear and s.hp < IlluminateRules.SPIRIT_HEAL_LOW_HP then
		return "low-near"
	end
	if s.retreat and s.hp < IlluminateRules.SPIRIT_HEAL_RETREAT_HP then
		return "retreat"
	end
	return nil
end

-- Seconds of the channel left: maxChannel minus the time since castAt (nil: not started, the whole channel).
function IlluminateRules.ChannelLeft(castAt, now, maxChannel)
	if castAt == nil then
		return maxChannel
	end
	return math.max(0, maxChannel - (now - castAt))
end

-- Why the channel (or a cast about to start one) is too dangerous, or nil. s: heroHit (an enemy hero hit him in the
-- last second), hp (HP ratio), ttd (seconds to die; nil when not losing HP or not sampled), drops (HP drops over the
-- last second), remaining (seconds of channel left).
function IlluminateRules.DangerWhy(s)
	-- #378 game 133 (t=2471): at 0.04 HP with one hero near the hold kept him, because no hit landed in the last second.
	if s.enemyNear and s.hp < IlluminateRules.DANGER_LOW_HP then
		return "low-near"
	end
	if not s.heroHit then
		return nil
	end
	if s.hp < IlluminateRules.DANGER_HP then
		return "hp"
	end
	if
		s.ttd ~= nil
		and (s.drops or 0) >= IlluminateRules.DANGER_DROPS
		and s.ttd < s.remaining + IlluminateRules.DANGER_MARGIN
	then
		return "ttd"
	end
	return nil
end

-- #378 game 240 (t=2775-2783): the outpost hold also keeps him in a TP channel (a TP for Roshan from the Radiant
-- base); three heroes took him from 0.95 to 0.56 during it and he died at t=2783. A TP is his way out, so only the
-- ttd branch of DangerWhy applies: an enemy hero hit him in the last second, DANGER_DROPS HP drops, and he dies
-- (LastWillRules.SecondsToDie) before the TP lands, the test of LastWillRules.TpBreak. No DANGER_MARGIN: a landed TP
-- takes him out of the fight. The hp and low-near branches would cut a TP home at low HP that lands in time.
-- s: heroHit, ttd (nil: not losing HP; the caller raises it to a Shallow Grave's time left), drops, tpLeft (seconds of
-- the TP left, the modifier_teleporting read; 0 or less: unknown), moveCosts (true: moving costs him HP, hold_still.lua
-- bot._holdStill: Rupture or a Minefield Sign). Returns "ttd" (cut it) or nil; nil, "move-costs" when it would cut but
-- moving costs him HP.
-- Game 243 (t=2410, t=3817): both cuts were his TP out of Bloodseeker's Rupture. The ttd came from the HP he lost
-- walking (t=3817: no enemy hero within 1200, hp 0.84), a TP is a stand (maintainer, #510: stand still under Rupture),
-- and a walk home would have cost him more: at t=2410 the TP landed with him at 0.06 HP. So no cut while moving costs
-- HP ("move-costs").
function IlluminateRules.TpAbortWhy(s)
	if not s.heroHit or s.ttd == nil or s.tpLeft == nil or s.tpLeft <= 0 then
		return nil
	end
	if (s.drops or 0) >= IlluminateRules.DANGER_DROPS and s.ttd < s.tpLeft then
		if s.moveCosts then
			return nil, "move-costs"
		end
		return "ttd"
	end
	return nil
end

-- #378 game 130: a cast is checked with a longer hit window than the release. The release asks "hit in the last
-- second" (WasRecentlyDamagedByAnyHero(1.0)); an attacker hitting about once a second lets that window lapse between
-- two hits, so a cast went out in the gap and was released on the next frame (t=3671: skip why=danger at t=3670,
-- cast at t=3671, released at secs=0.0 reason=danger). With 2s at the cast, a hit inside the release's 1s window
-- always came after the cast. 2s covers one attack of a hero with base attack time 1.7 at 100 attack speed (game
-- files 2026-12-11, npc_dota_hero_*.txt AttackRate: lina 1.6, visage, muerta, shadow_demon, earth_spirit 1.7).
IlluminateRules.CAST_HIT_WINDOW = 2.0

-- His HP ratio when a channel of remaining seconds ends, losing HP at the rate behind ttd (hp / ttd per second; ttd
-- nil: not losing HP).
function IlluminateRules.HpAtChannelEnd(hp, ttd, remaining)
	if ttd == nil then
		return hp
	end
	if ttd <= 0 then
		return 0
	end
	return hp * (1 - remaining / ttd)
end

-- Why a cast of his own channel is skipped, or nil (#378 game 130: casts released at secs=0.0 by the same rules).
-- s: castWhy, heroHit (an enemy hero hit him within CAST_HIT_WINDOW) and DangerWhy's enemyNear, hp, ttd, drops,
-- remaining. Returns "danger" and DangerWhy's why (or "falling"), or "hit" for a lane-harass cast (its release has a
-- "hit" rule).
--   falling (#378 game 136, t=1398): an enemy hero near and his HP, at the rate he is losing it from any source
--     (towers and creeps too), would be under DANGER_HP before the channel ends. The cast went out at 0.59 HP under a
--     tower with Visage and Necrophos 700 away and no hero hit yet; their first hit made the release's "hp" rule end
--     it at 0.0s (0.49 HP), and he died 6s later.
function IlluminateRules.CastSkipWhy(s)
	local dangerWhy = IlluminateRules.DangerWhy(s)
	if dangerWhy ~= nil then
		return "danger", dangerWhy
	end
	if
		s.enemyNear
		and s.ttd ~= nil
		and IlluminateRules.HpAtChannelEnd(s.hp, s.ttd, s.remaining) < IlluminateRules.DANGER_HP
	then
		return "danger", "falling"
	end
	if s.castWhy == "lane-harass" and s.heroHit then
		return "hit"
	end
	return nil
end

-- The window a release's "hit" rule looks back: the last second, but never back past the cast (a hit before it is
-- the cast's business, CastSkipWhy). nil when the channel has not run yet.
function IlluminateRules.ReleaseHitWindow(sinceCast)
	if sinceCast == nil or sinceCast <= 0 then
		return nil
	end
	return math.min(1.0, sinceCast)
end

-- A held Illuminate's step: ourMode = the active mode's Think is ours (the outpost hold is on, or another of our
-- modes, which give no order while he channels); age = seconds since the ask. "wait", "cast" (the hold is on, or
-- maxWait is over: cast anyway) or "drop" (too old).
function IlluminateRules.HoldStep(ourMode, age, maxWait)
	if age > maxWait + 0.3 then
		return "drop"
	end
	if ourMode or age >= maxWait then
		return "cast"
	end
	return "wait"
end

-- Fight Blinding Light (#378, maintainer 2026-12-13: "do kotl use blinding light on team fights?", then "start
-- now"). Game data (Valve datafeed, herodata hero_id=90, keeper_of_the_light_blinding_light): miss_rate 45% (talent
-- +40) for 4s, radius 425/450/475/500, knockback_distance 175 to the area's edge over 0.6s, damage 90/140/190/240
-- (talent +90), cast range 500/575/650/725, cast point 0.3, cooldown 24/21/18/15, mana 120/130/140/150. The knockback
-- pushes each enemy away from the centre, so the centre goes between the attackers and our heroes: their centroid
-- moved FIGHT_BLIND_SHIFT of the radius toward our heroes, and they are knocked away from us, not into us.
IlluminateRules.FIGHT_BLIND_ATTACKERS = 2
-- Shares of the radius tried in turn: the first that keeps every attacker of the group inside wins.
IlluminateRules.FIGHT_BLIND_SHIFTS = { 0.4, 0.2, 0 }

-- Centroid of a list of { x, y } points.
function IlluminateRules.Centroid(points)
	local x, y = 0, 0
	for _, p in ipairs(points) do
		x, y = x + p.x, y + p.y
	end
	return { x = x / #points, y = y / #points }
end

local function withinRadius(p, centre, radius)
	local dx, dy = p.x - centre.x, p.y - centre.y
	return dx * dx + dy * dy <= radius * radius
end

-- The fight-blind centre for group (enemy { x, y } points), moved toward the centroid of toward ({ x, y } points of
-- our heroes): the largest FIGHT_BLIND_SHIFTS step (never past that centroid) that keeps every group point inside
-- radius, with the centre pulled in to castRange of origin when it lands past it. nil when no step does.
function IlluminateRules.FightBlindCentre(group, toward, origin, castRange, radius)
	local base = IlluminateRules.Centroid(group)
	local goal = #toward > 0 and IlluminateRules.Centroid(toward) or origin
	local dx, dy = goal.x - base.x, goal.y - base.y
	local dist = math.sqrt(dx * dx + dy * dy)
	for _, shift in ipairs(IlluminateRules.FIGHT_BLIND_SHIFTS) do
		local centre = base
		if dist >= 1 then
			local step = math.min(shift * radius, dist)
			centre = { x = base.x + dx / dist * step, y = base.y + dy / dist * step }
		end
		-- Past the cast range: pulled in to it, toward Keeper (who stands with our heroes), if they all still fit.
		local ox, oy = centre.x - origin.x, centre.y - origin.y
		local originDist = math.sqrt(ox * ox + oy * oy)
		if originDist > castRange then
			centre = { x = origin.x + ox / originDist * castRange, y = origin.y + oy / originDist * castRange }
		end
		local fits = true
		for _, p in ipairs(group) do
			fits = fits and withinRadius(p, centre, radius)
		end
		if fits then
			return centre
		end
	end
	return nil
end

-- Where to cast Blinding Light in a fight, or nil and why not. s:
--   fight (a fight Keeper's team takes), origin (Keeper), castRange, radius, mana, cost (Blinding Light),
--   illuminateCost (0 when Illuminate is not trained: mana for one Illuminate is kept, as Spirit Form does),
--   enemies: { x, y, attacking, hitsAlly, core, name, target = { x, y } of the ally it hits } for the enemy heroes
--     that can be blinded (visible, not magic immune, not disabled, not blinded already),
--   allies: { x, y } of our heroes near (Keeper included).
-- Rules, the first that holds:
--   group: FIGHT_BLIND_ATTACKERS+ attacking enemies inside one radius (the most attackers, then the most heroes);
--   core: an enemy core attacking our hero within cast range, the centre moved toward that hero.
-- Returns { x, y, heroesIn, attackers, core (name or nil), rule }.
function IlluminateRules.FightBlindChoice(s)
	if not s.fight then
		return nil, "no-fight"
	end
	if s.mana - s.cost < (s.illuminateCost or 0) then
		return nil, "mana"
	end
	local attackers = {}
	for _, enemy in ipairs(s.enemies) do
		if enemy.attacking then
			attackers[#attackers + 1] = enemy
		end
	end
	local function choice(centre, rule)
		local heroesIn, attackersIn, core = 0, 0, nil
		for _, enemy in ipairs(s.enemies) do
			if withinRadius(enemy, centre, s.radius) then
				heroesIn = heroesIn + 1
				if enemy.attacking then
					attackersIn = attackersIn + 1
				end
				if core == nil and enemy.core and enemy.hitsAlly then
					core = enemy.name
				end
			end
		end
		return { x = centre.x, y = centre.y, heroesIn = heroesIn, attackers = attackersIn, core = core, rule = rule }
	end
	local best = nil
	for _, candidate in ipairs(IlluminateRules.AimCandidates(attackers)) do
		local group = {}
		for _, enemy in ipairs(attackers) do
			if withinRadius(enemy, candidate, s.radius) then
				group[#group + 1] = enemy
			end
		end
		if #group >= IlluminateRules.FIGHT_BLIND_ATTACKERS then
			local centre = IlluminateRules.FightBlindCentre(group, s.allies, s.origin, s.castRange, s.radius)
			if centre ~= nil then
				local option = choice(centre, "group")
				if
					best == nil
					or option.attackers > best.attackers
					or option.attackers == best.attackers and option.heroesIn > best.heroesIn
				then
					best = option
				end
			end
		end
	end
	if best ~= nil then
		return best
	end
	for _, enemy in ipairs(s.enemies) do
		if enemy.core and enemy.hitsAlly and withinRadius(enemy, s.origin, s.castRange) then
			local toward = enemy.target ~= nil and { enemy.target } or s.allies
			local centre = IlluminateRules.FightBlindCentre({ enemy }, toward, s.origin, s.castRange, s.radius)
			if centre ~= nil then
				local option = choice(centre, "core")
				option.core = enemy.name
				if best == nil or option.heroesIn > best.heroesIn then
					best = option
				end
			end
		end
	end
	if best ~= nil then
		return best
	end
	return nil, "no-group"
end

return IlluminateRules
