-- The heal-trip TP home (#12; ability_item_usage_generic.lua, item_tpscroll, the heal-trip block) and why a due one
-- waits (#325).
--
-- Game 251, 6:43-7:12 and 8:33-8:54 (#325 task item): Bloodseeker stood in lane at 31-45% HP for about half a minute
-- before the heal trip, with the HP under the trip's floor all along and the scroll unused since the start
-- (t=406-421 `lane-retreat-hold desire=0.70 ... 0.23 hp=0.32 ... 0.40`, `lane-retreat-hold-end why=hp hp=0.41` at
-- t=421, laning, then `heal-trip hp=431 (0.41) bag=15 floor=610` only at t=432). No line said which condition held the
-- trip: the trip is read only inside the retreat mode, and inside it needs no enemy hero within 1600, no hero hit in
-- 3 s, the fountain more than 6000 away, not invisible, and nothing else still hitting the bot. [SHy-TP]
-- heal-trip-wait names the conditions that hold a due trip, so the next game shows which one; the trip's own rules
-- are unchanged.
local HealTripRules = {}

-- The HP part of the trip (#12, game 048: HP counts the heal in the bag, and has to be low in value too, a
-- level-based floor, not only in percent). The values are the trip's own, choices, not game data.
HealTripRules.HP_RATIO = 0.5
HealTripRules.BAG_SHARE = 0.6
HealTripRules.FLOOR_BASE = 250
HealTripRules.FLOOR_PER_LEVEL = 60
-- The trip's other gates (the same numbers as the trip block reads).
HealTripRules.FOUNTAIN_DISTANCE = 6000
HealTripRules.MIN_LEVEL = 3
-- The wait line: after the HP has been due WAIT_SECONDS, at most every LOG_EVERY seconds per bot, the HP read at most
-- every CHECK_EVERY seconds. Choices.
HealTripRules.WAIT_SECONDS = 3
HealTripRules.LOG_EVERY = 5
HealTripRules.CHECK_EVERY = 1

function HealTripRules.Floor(level)
	return HealTripRules.FLOOR_BASE + HealTripRules.FLOOR_PER_LEVEL * (level or 1)
end

-- Is the HP low enough for a heal trip? hpRatio, health, maxHealth, bagHeal (the heal in the bag), level.
function HealTripRules.HpDue(hpRatio, health, maxHealth, bagHeal, level)
	return hpRatio < HealTripRules.HP_RATIO
		and health + (bagHeal or 0) < HealTripRules.BAG_SHARE * maxHealth
		and health < HealTripRules.Floor(level)
end

-- The gates that hold a due trip, in the trip block's order, joined by "," (nil: none holds it, the line says
-- why=open; the trip itself, its 1.5 s low wait, an ally doing Roshan, HP still falling or the wipe-window hold, which
-- logs its own line, decide).
-- s: { retreat (the active mode is retreat), desireLow (its desire is under BOT_MODE_DESIRE_LOW), level, enemies (enemy
-- heroes within 1600), heroHit (hit by a hero in the last 3 s), fountainDistance, invisible, creepOrTower (hit by a
-- creep or a tower in the last 3 s) }.
function HealTripRules.WaitWhy(s)
	local why = {}
	if not s.retreat then
		why[#why + 1] = "not-retreat"
	elseif s.desireLow then
		why[#why + 1] = "retreat-low"
	end
	if (s.level or 0) < HealTripRules.MIN_LEVEL then
		why[#why + 1] = "level"
	end
	if (s.enemies or 0) > 0 then
		why[#why + 1] = "enemies"
	end
	if s.heroHit then
		why[#why + 1] = "hero-hit"
	end
	if (s.fountainDistance or 0) <= HealTripRules.FOUNTAIN_DISTANCE then
		why[#why + 1] = "fountain-near"
	end
	if s.invisible then
		why[#why + 1] = "invisible"
	end
	if s.creepOrTower then
		why[#why + 1] = "creep-or-tower"
	end
	if #why == 0 then
		return nil
	end
	return table.concat(why, ",")
end

return HealTripRules
