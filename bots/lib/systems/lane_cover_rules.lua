-- Pure rules for covering an engaged lane ally in the laning phase (#228). No API calls: bots/lib/systems/lane_cover.lua
-- passes plain numbers, so tests/test_lane_cover_rules.lua can check them.
-- Maintainer (live game 176): "when nearby ally is engaged, we should cover them". Game 176 1:43-1:53: MudBot's Wraith
-- King and Crystal Maiden chased our Lion (57% HP) at our top T1 while Mars stood still about 1500 away
-- (`wait-still kind=wait why=left enemy=1557`). Team roam's help-core / help-ally rules only run after the laning phase,
-- and Valve's defend_ally rarely wins (a handful of [SHy-FLIP] lines per game).
local CoverRules = {}

-- Game 177 (8671a4c): 28 covers, 137 s before 10:00 (Crystal Maiden 9, Lion 7, Mars 6, Wraith King 6); team last hits
-- 77 against 92 in game 176 (Mars 25 against 39) and 4 laning deaths against 2. Most covers ended why=safe after a
-- short harass trade; Wraith King covered Crystal Maiden from 0:35 at 54% HP, 1100 away; Mars covered Lion at 60% HP
-- (4:58) and Lion died anyway. So a cover now needs a real fight (Fight below), a healthier helper, a shorter walk, and
-- the safelane carry covers only a save.
-- An ally this close to the bot can be covered (was 1200).
CoverRules.ALLY_RADIUS = 1000
-- Enemy heroes this close to the ally count as the ones on it (attacking it, or near it when it was hit).
CoverRules.ENGAGE_RADIUS = 700
-- Enemy heroes this close to the ally count as "theirs" (game 177: two MudBot heroes were often near while
-- theirs=1 printed with 700).
CoverRules.THEIRS_RADIUS = 1200
-- A real fight, not a harass trade: the ally below this HP share, or disabled, or FIGHT_HEROES enemy heroes on it.
CoverRules.FIGHT_ALLY_HP = 0.6
CoverRules.FIGHT_HEROES = 2
-- Position 1 (the safelane carry) covers only a save: the ally below CARRY_ALLY_HP or disabled with an enemy hero on
-- it, the carry at CARRY_MIN_HP or more and within CARRY_RADIUS of the ally.
CoverRules.CARRY_ALLY_HP = 0.45
CoverRules.CARRY_MIN_HP = 0.8
CoverRules.CARRY_RADIUS = 800
-- Our heroes this close to the ally count as "ours" (the bot itself always counts).
CoverRules.OURS_RADIUS = 1000
-- Our tower this close to the ally makes an even-or-worse fight worth it (the tower hits the chasers).
CoverRules.TOWER_RADIUS = 900
-- The ally took hero damage this recently: engaged.
CoverRules.HIT_SECS = 2
-- The bot needs this much HP to start, and keeps covering above END_HP (were 0.5 / 0.4 before game 177).
CoverRules.MIN_HP = 0.7
CoverRules.END_HP = 0.5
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
-- Game 184 9:10-9:22: Crystal Maiden (full HP) covered Wraith King at 40% HP, stunned, with MudBot's Mars and Lion on
-- him (`lane-cover ally=skeleton_king allyHp=0.40 ours=2 theirs=2 disabled=true`, 828 away). He died 5 s later
-- (Finger of Death: `burst-back ... burst=830 lion:552`), the cover ended why=dead, and she died 7 s after that, alone
-- against both. "ours=2" counted the dying ally. Now an ally that is lost (AllyLost: under LOST_HP, or its time to die
-- under LOST_SECS from the enemies' estimated damage) is not counted as a helper: the cover needs our other heroes
-- (the bot included) to match the enemy heroes there, or our tower.
CoverRules.LOST_HP = 0.45
CoverRules.LOST_SECS = 3
-- Too late as well: the ally dies (its time to die) before the bot reaches a chaser plus this margin (a hit or a
-- disable needs a moment after arriving).
CoverRules.LATE_MARGIN = 1

-- s: { hp (the bot's HP share), retreating, burstBack (#448's step out runs), allyDist (bot to ally), allyAlive,
-- engaged (an enemy hero near the ally attacks or targets it, or hit it within HIT_SECS), fight (CoverRules.Fight),
-- disabled (the ally is stunned / rooted / hexed), carry (the bot plays position 1), ours (our heroes near the
-- ally, the bot counted), theirs (enemy heroes within THEIRS_RADIUS of the ally), towerNear (our tower within
-- TOWER_RADIUS of the ally), allyHp (its HP share), arriveSecs (the bot's time to reach a chaser), dive (the bot or
-- that enemy hero within DIVE_RADIUS of an enemy tower), allyTtd (the ally's time to die from the enemy heroes' estimated
-- damage near it, or nil when unread) }.
-- Returns true, or false and why: hp | retreat | far | dead | calm | trade | carry | tower | outnumbered | late.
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
	if not s.fight then
		return false, "trade"
	end
	if s.retreating or s.burstBack then
		return false, "retreat"
	end
	if (s.hp or 0) < CoverRules.MIN_HP then
		return false, "hp"
	end
	if s.carry then
		if (s.allyDist or math.huge) > CoverRules.CARRY_RADIUS then
			return false, "far"
		end
		local save = (s.allyHp or 1) < CoverRules.CARRY_ALLY_HP or s.disabled == true
		if not save or (s.hp or 0) < CoverRules.CARRY_MIN_HP then
			return false, "carry"
		end
	end
	if s.dive then
		return false, "tower"
	end
	if CoverRules.Outnumbered(s) then
		return false, "outnumbered"
	end
	if (s.allyHp or 0) < CoverRules.LATE_HP and (s.arriveSecs or 0) > CoverRules.LATE_SECS then
		return false, "late"
	end
	if s.allyTtd ~= nil and s.allyTtd < (s.arriveSecs or 0) + CoverRules.LATE_MARGIN then
		return false, "late"
	end
	return true
end

-- The ally is lost: under LOST_HP, or its time to die (allyTtd, nil: unread) at most LOST_SECS.
function CoverRules.AllyLost(allyHp, allyTtd)
	if (allyHp or 1) < CoverRules.LOST_HP then
		return true
	end
	return allyTtd ~= nil and allyTtd <= CoverRules.LOST_SECS
end

-- The enemy heroes there outnumber ours (the bot counted) away from our tower; a lost ally (AllyLost) is not counted
-- as ours (game 184 9:10).
function CoverRules.Outnumbered(s)
	if s.towerNear then
		return false
	end
	local ours = s.ours or 0
	if CoverRules.AllyLost(s.allyHp, s.allyTtd) then
		ours = ours - 1
	end
	return (s.theirs or 0) > ours
end

-- While covering. s as Start, plus since (seconds since the start) and safeFor (seconds the ally has not been engaged,
-- 0 while it is). Returns nil to keep, or why to end: ally-dead | safe | tower | outnumbered | hp | retreat | far | cap.
-- outnumbered also when the ally is lost (AllyLost) and the enemy heroes outnumber the rest of us: the bot leaves
-- before he dies, not after (game 184: the cover ended why=dead at 9:15 and the retreat came too late).
function CoverRules.Keep(s)
	if not s.allyAlive then
		return "ally-dead"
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
	if CoverRules.Outnumbered(s) then
		return "outnumbered"
	end
	if (s.since or 0) >= CoverRules.MAX_SECS then
		return "cap"
	end
	return nil
end

-- A real fight on the ally, not a harass trade: it is engaged (Engaged) and it is below FIGHT_ALLY_HP, or disabled,
-- or FIGHT_HEROES enemy heroes are on it (onAlly: enemy heroes within ENGAGE_RADIUS attacking it, or near it while it
-- was hit).
function CoverRules.Fight(engaged, allyHp, disabled, onAlly)
	if not engaged then
		return false
	end
	if (allyHp or 1) < CoverRules.FIGHT_ALLY_HP or disabled == true then
		return true
	end
	return (onAlly or 0) >= CoverRules.FIGHT_HEROES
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
