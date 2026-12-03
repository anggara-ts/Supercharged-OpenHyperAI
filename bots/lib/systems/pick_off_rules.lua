-- Pick-off (#350): a core leaves its jungle camp (or a cleared lane) for a lone enemy hero it beats in a 1-v-1.
-- Pure rules (no bot API calls), so tests/test_pick_off_rules.lua drives them with plain numbers.
-- mode_team_roam_generic.lua (TeamRoam.PickOff) reads the game and calls them.
--
-- Maintainer decision (2026-12-03, after game 106): "clear lane wave before 1v1, but prioritize 1v1 over jungle farm".
-- Game 106: only Spirit Breaker hunted (17 hunts); no core ever went for a hero from its farm ([SHy-ROAMSTAT]).
--
-- The duel read is the one of DuelRules.Verdict (#330, bots/lib/systems/duel_rules.lua on that PR's branch; not on
-- main yet, so it is not required here): each side's estimated damage over 3s
-- (GetEstimatedDamageToTarget(true, target, 3.0, DAMAGE_TYPE_ALL) / 3), toKill = the target's HP / our damage per
-- second, toDie = our HP / its damage per second. DuelRules takes a fight at toKill <= 0.75 x toDie; a pick-off walks
-- up to WALK_RANGE to the fight, so it asks for a clearer win (START_MARGIN) and a short fight (MAX_TO_KILL).
--
-- Judgement values (not game data; tune from the [SHy-ROAM] pick-off lines):
local Rules = {}
-- How far a core walks for a pick-off (the maintainer's "within a reasonable walk"): about 7-8s at 400 move speed.
Rules.WALK_RANGE = 3000
-- No other enemy hero within this of the target or of the bot (visible, or last seen there within UNSEEN_SECONDS).
Rules.LONE_RADIUS = 1500
-- An unseen enemy hero last seen within LONE_RADIUS this recently counts as backup (the same 5s as
-- Fu.GetLastSeenEnemiesNearLoc).
Rules.UNSEEN_SECONDS = 5
-- The target within this of an enemy tower (attack range 700 plus a margin; the same 900 as the duel read's
-- towerOnUs) is under its tower: no pick-off, and a running one ends.
Rules.TOWER_RADIUS = 900
-- Start: toKill at most START_MARGIN x toDie, and at most MAX_TO_KILL seconds.
Rules.START_MARGIN = 0.6
Rules.MAX_TO_KILL = 8
-- Keep (a running pick-off): a looser read, so a small swing does not end it (no flip at the edge).
Rules.KEEP_MARGIN = 0.9
Rules.KEEP_MAX_TO_KILL = 12
Rules.KEEP_RANGE = 3600
-- Our HP: at least START_HP to start; a running pick-off ends under KEEP_HP (retreat's job from there).
Rules.START_HP = 0.5
Rules.KEEP_HP = 0.35
-- A running pick-off ends after MAX_SECONDS (a chase that does not land).
Rules.MAX_SECONDS = 25
-- After an end that was not a kill, no new pick-off for COOLDOWN seconds (no start / end flip on the same hero).
Rules.COOLDOWN = 5
-- Team roam's desire for a pick-off: over farm's camp desire (BOT_MODE_DESIRE_ABSOLUTE 0.7, global_overrides.lua)
-- and its 3s commit floor, under Valve's attack mode (0.95) that takes the fight once in range, and under a real
-- retreat. Team roam's own hero hunt is clamped to 0.64 and loses to a camp, which is why no core hunted.
Rules.DESIRE = 0.75
-- Wave first: enemy lane creeps within WAVE_RADIUS of the bot, on our half of the map (pushing our towers), are
-- cleared before a pick-off starts (the farm mode's own wave radius is 1600 too). A running pick-off is not
-- interrupted by a wave (that would be a flip mid-chase).
Rules.WAVE_RADIUS = 1600
-- A target within TARGET_AT_WAVE of those creeps stands at the wave: the farm mode does not take a wave with an enemy
-- hero within 1600 of it (mode_farm_generic.lua, Fu.GetEnemiesNearLoc(wave centre, 1600)), so the bot would wait for a
-- wave it never clears. Then the 1-v-1 is fought at the wave.
Rules.TARGET_AT_WAVE = 1600
-- The start scan runs at most every SCAN_SECONDS per bot.
Rules.SCAN_SECONDS = 0.3

-- toKill, toDie in seconds (DuelRules.Verdict's formula). Health and damage per second as numbers (nil reads 0).
function Rules.Read(myHealth, enemyHealth, myDps, enemyDps)
	local toKill = (enemyHealth or 0) / math.max(1, myDps or 0)
	local toDie = (myHealth or 0) / math.max(1, enemyDps or 0)
	return toKill, toDie
end

-- Where the pick-off starts from, or nil and why not:
--   modeName      "farm" | "laning" | anything else (no pick-off from push, defend, roshan, ...: team jobs)
--   farmOnCamp    the farm mode is on a jungle camp (walking to it or clearing it), not on a lane wave
--   laningPhase   still in the laning phase: only a core already in the jungle may go
-- Returns "farm" (from a camp) or "lane" (farm on a lane wave, or the laning mode after the laning phase).
function Rules.From(modeName, farmOnCamp, laningPhase)
	local from
	if modeName == "farm" then
		from = farmOnCamp and "farm" or "lane"
	elseif modeName == "laning" then
		from = "lane"
	else
		return nil, "mode"
	end
	if laningPhase and from ~= "farm" then
		return nil, "laning-phase"
	end
	return from, nil
end

-- The bot itself: nil when it may go, else why not. s: { core, hp, retreating, cooldown (seconds left) }.
function Rules.BotSkipWhy(s)
	if not s.core then
		return "role"
	end
	if (s.cooldown or 0) > 0 then
		return "cooldown"
	end
	if s.retreating then
		return "retreat"
	end
	if (s.hp or 0) < Rules.START_HP then
		return "hp"
	end
	return nil
end

-- One candidate hero, before the duel read (cheap checks first): nil when it may be picked, else why not.
-- c: { dist, othersNearTarget, othersNearBot (visible enemy heroes besides the target), unseenNear (unseen enemy
-- heroes last seen near the target or the bot within UNSEEN_SECONDS), underTower }.
function Rules.PlaceSkipWhy(c)
	if (c.dist or math.huge) > Rules.WALK_RANGE then
		return "range"
	end
	if (c.othersNearTarget or 0) > 0 or (c.othersNearBot or 0) > 0 then
		return "backup"
	end
	if (c.unseenNear or 0) > 0 then
		return "unseen-risk"
	end
	if c.underTower then
		return "tower"
	end
	return nil
end

-- The duel read starts a pick-off: we kill it clearly first, and soon.
function Rules.Beats(toKill, toDie)
	return toKill ~= nil and toDie ~= nil and toKill <= Rules.MAX_TO_KILL and toKill <= toDie * Rules.START_MARGIN
end

-- Wave first (the maintainer's "clear lane wave before 1v1"): our-half enemy lane creeps near the bot, unless the
-- target stands at them (targetToWave: its distance to the nearest of them; nil reads as far).
function Rules.WaveFirst(waveCreeps, targetToWave)
	return (waveCreeps or 0) > 0 and (targetToWave or math.huge) > Rules.TARGET_AT_WAVE
end

-- A running pick-off: nil to keep it, else why it ends. k:
--   targetDead, botDied   the target's player is dead (IsHeroAlive; checked first, so a trade counts as the kill) /
--                         our bot died since the start
--   visible               the target is seen now (an unseen target cannot be attacked: Think has nothing to do)
--   attackable            seen and attackable (false: invulnerable or attack immune, e.g. Eul's, Ghost Scepter)
--   dist, othersNearTarget, othersNearBot, unseenNear, underTower   as PlaceSkipWhy
--   toKill, toDie         this think's read (nil when not visible)
--   hp, retreating        our HP ratio, the retreat mode is active
--   age                   seconds since the start
function Rules.KeepWhy(k)
	if k.targetDead then
		return "kill"
	end
	if k.botDied then
		return "died"
	end
	if (k.hp or 0) < Rules.KEEP_HP then
		return "hp"
	end
	if k.retreating then
		return "retreat"
	end
	if not k.visible then
		return "unseen"
	end
	if k.attackable == false then
		return "immune"
	end
	if (k.dist or math.huge) > Rules.KEEP_RANGE then
		return "range"
	end
	if (k.othersNearTarget or 0) > 0 or (k.othersNearBot or 0) > 0 or (k.unseenNear or 0) > 0 then
		return "backup"
	end
	if k.underTower then
		return "tower"
	end
	if
		k.toKill == nil
		or k.toDie == nil
		or k.toKill > Rules.KEEP_MAX_TO_KILL
		or k.toKill > k.toDie * Rules.KEEP_MARGIN
	then
		return "duel"
	end
	if (k.age or 0) > Rules.MAX_SECONDS then
		return "timeout"
	end
	return nil
end

-- The result word on the end line: kill (the target died), lost (we died, or our HP / the retreat ended it), leave
-- (the hero got away, backup came, it reached its tower, the read turned, or time ran out).
function Rules.Result(why)
	if why == "kill" then
		return "kill"
	end
	if why == "died" or why == "hp" or why == "retreat" then
		return "lost"
	end
	return "leave"
end

return Rules
