-- Pure rules for covering an engaged lane ally in the laning phase (#228). No API calls: bots/lib/systems/lane_cover.lua
-- passes plain numbers, so tests/test_lane_cover_rules.lua can check them.
-- Maintainer (live game 176): "when nearby ally is engaged, we should cover them". Game 176 1:43-1:53: MudBot's Wraith
-- King and Crystal Maiden chased our Lion (57% HP) at our top T1 while Mars stood still about 1500 away
-- (`wait-still kind=wait why=left enemy=1557`). Team roam's help-core / help-ally rules only run after the laning phase,
-- and Valve's defend_ally rarely wins (a handful of [SHy-FLIP] lines per game).
local CoverRules = {}

-- An ally this close to the bot can be covered.
CoverRules.ALLY_RADIUS = 1200
-- Enemy heroes this close to the ally count as the ones engaging it (and as "theirs").
CoverRules.ENGAGE_RADIUS = 700
-- Our heroes this close to the ally count as "ours" (the bot itself always counts).
CoverRules.OURS_RADIUS = 1000
-- Our tower this close to the ally makes an even-or-worse fight worth it (the tower hits the chasers).
CoverRules.TOWER_RADIUS = 900
-- The ally took hero damage this recently: engaged.
CoverRules.HIT_SECS = 2
-- The bot needs this much HP to start, and keeps covering above END_HP.
CoverRules.MIN_HP = 0.5
CoverRules.END_HP = 0.4
-- Team roam's desire while covering: above laning (0.30-0.56 next to enemy heroes), below retreat.
CoverRules.DESIRE = 0.6
-- The cover ends when the ally has not been engaged (CoverRules.Engaged) for this long.
CoverRules.SAFE_SECS = 2
-- After a cover ends, the bot starts no new one for this long (a side lane has enemy heroes next to the ally most
-- of the time: without it a cover that ended on the cap or on the safe timer would start again at once).
CoverRules.REARM_SECS = 6
-- No cover into the enemy tower: the bot or the enemy hero it would attack within this of an enemy tower (tower
-- attack range 700: scripts/npc/npc_units.txt, npc_dota_goodguys_tower1_top "AttackRange" "700", 7.42; plus a step).
CoverRules.DIVE_RADIUS = 900
-- And at the latest after this long (a new start may follow at once if the ally is still engaged).
CoverRules.MAX_SECS = 12
-- While covering, the ally may move this far from the bot before the cover ends (it runs, the bot follows).
CoverRules.KEEP_RADIUS = 1600
-- Too late: the ally is below LATE_HP and the bot needs more than LATE_SECS to reach a chaser.
CoverRules.LATE_HP = 0.15
CoverRules.LATE_SECS = 1.5

-- s: { hp (the bot's HP share), retreating, burstBack (#448's step out runs), allyDist (bot to ally), allyAlive,
-- engaged (an enemy hero near the ally attacks or targets it, or hit it within HIT_SECS), ours (our heroes near the
-- ally, the bot counted), theirs (enemy heroes near the ally), towerNear (our tower within TOWER_RADIUS of the ally),
-- allyHp (its HP share), arriveSecs (the bot's time to reach a chaser), dive (the bot or that enemy hero within
-- DIVE_RADIUS of an enemy tower) }.
-- Returns true, or false and why: hp | retreat | far | dead | calm | tower | outnumbered | late.
function CoverRules.Start(s)
	if not s.allyAlive then
		return false, "dead"
	end
	if (s.allyDist or math.huge) > CoverRules.ALLY_RADIUS then
		return false, "far"
	end
	if not s.engaged or (s.theirs or 0) < 1 then
		return false, "calm"
	end
	if s.retreating or s.burstBack then
		return false, "retreat"
	end
	if (s.hp or 0) < CoverRules.MIN_HP then
		return false, "hp"
	end
	if s.dive then
		return false, "tower"
	end
	if (s.theirs or 0) > (s.ours or 0) and not s.towerNear then
		return false, "outnumbered"
	end
	if (s.allyHp or 0) < CoverRules.LATE_HP and (s.arriveSecs or 0) > CoverRules.LATE_SECS then
		return false, "late"
	end
	return true
end

-- While covering. s as Start, plus since (seconds since the start) and safeFor (seconds the ally has not been engaged,
-- 0 while it is). Returns nil to keep, or why to end: dead | safe | tower | outnumbered | hp | retreat | far | cap.
function CoverRules.Keep(s)
	if not s.allyAlive then
		return "dead"
	end
	if s.retreating or s.burstBack then
		return "retreat"
	end
	if (s.hp or 0) < CoverRules.END_HP then
		return "hp"
	end
	if (s.allyDist or math.huge) > CoverRules.KEEP_RADIUS then
		return "far"
	end
	if (s.safeFor or 0) >= CoverRules.SAFE_SECS then
		return "safe"
	end
	if s.dive then
		return "tower"
	end
	if (s.theirs or 0) > (s.ours or 0) and not s.towerNear then
		return "outnumbered"
	end
	if (s.since or 0) >= CoverRules.MAX_SECS then
		return "cap"
	end
	return nil
end

-- The ally is engaged: an enemy hero near it attacks or targets it, or it took hero damage within HIT_SECS and is not
-- at full HP (the hit came from someone near it: enemiesNear >= 1).
function CoverRules.Engaged(targeted, recentlyHit, allyHp, enemiesNear)
	if (enemiesNear or 0) < 1 then
		return false
	end
	if targeted then
		return true
	end
	return recentlyHit == true and (allyHp or 1) < 1
end

return CoverRules
