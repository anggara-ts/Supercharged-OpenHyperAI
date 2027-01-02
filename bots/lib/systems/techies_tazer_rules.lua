-- Pure rules for Techies' Reactive Tazer on allies (#376): plain values in, so tests/test_techies_tazer_rules.lua can
-- check them without the bot API. Valve datafeed hero_id=105 (7.42): techies_reactive_tazer mana 60, cooldown
-- 26/22/18/14, cast range 600, unit target; techies_suicide (Blast Off) mana 100/125/150/175.
local TechiesTazerRules = {}

-- Ally flee casts: below this HP with any threat ...
TechiesTazerRules.FLEE_HP = 0.5
-- ... or below this HP with at least PRESSED_THREATS enemy heroes chasing or hitting the ally.
TechiesTazerRules.PRESSED_HP = 0.7
TechiesTazerRules.PRESSED_THREATS = 2
-- No ally cast while an enemy hero is this close to Techies: he keeps the Tazer for himself.
TechiesTazerRules.SELF_THREAT_RADIUS = 900
-- The same target ordered again within this many seconds is a re-send of one decision, not a new cast.
TechiesTazerRules.RESEND_WINDOW = 2.0
-- After this many silent re-sends the order is reported once as not cast.
TechiesTazerRules.RESEND_REPORT = 5

-- Why an ally needs the Tazer to get away, or nil. o: hp (0..1), retreating (retreat or evasive mode and hit by a hero
-- in the last 3s), beingHit (hit by a hero in the last 2s or a hero attacking it), threats (enemy heroes chasing or
-- attacking it). A reason alone is not enough: HP < 0.5, or HP < 0.7 with 2+ threats. Game 122: casts at 0.78 and
-- 0.94 HP on a Viper in evasive maneuvers, and at 1.00 on a laning Death Prophet with two enemies near.
function TechiesTazerRules.AllyFleeWhy(o)
	local why = nil
	if o.retreating then
		why = "flee-retreat"
	elseif o.beingHit then
		why = "flee-hit"
	elseif (o.threats or 0) >= 1 then
		why = "flee-chased"
	end
	if why == nil then
		return nil
	end
	if o.hp < TechiesTazerRules.FLEE_HP then
		return why
	end
	if o.hp < TechiesTazerRules.PRESSED_HP and (o.threats or 0) >= TechiesTazerRules.PRESSED_THREATS then
		return why
	end
	return nil
end

-- Mana kept after an ally cast: one Blast Off (0 when not trained) and his own next Tazer.
function TechiesTazerRules.Reserve(tazerCost, blastCost)
	return (tazerCost or 0) + (blastCost or 0)
end

-- May the Tazer go on an ally? o: mana (current), tazerCost, blastCost (0 when not trained), enemiesNearSelf (enemy
-- heroes within SELF_THREAT_RADIUS of Techies). Returns ok, why (ok | enemy-near | reserve), spare (mana after the
-- cast minus the reserve), reserve.
function TechiesTazerRules.AllyCastGate(o)
	local reserve = TechiesTazerRules.Reserve(o.tazerCost, o.blastCost)
	local spare = o.mana - (o.tazerCost or 0) - reserve
	if (o.enemiesNearSelf or 0) > 0 then
		return false, "enemy-near", spare, reserve
	end
	if spare < 0 then
		return false, "reserve", spare, reserve
	end
	return true, "ok", spare, reserve
end

-- One cast decision, one log line. o: sameTarget (the last order went to this target), age (seconds since that
-- order), resends (silent re-sends of it so far). Returns "new" (log and order), "resend" (order again, no log) or
-- "report" (order again and print one not-cast line). Game 122 t=1294-1295: three tazer lines on Sniper in one second.
function TechiesTazerRules.OrderStep(o)
	if not o.sameTarget or o.age == nil or o.age >= TechiesTazerRules.RESEND_WINDOW then
		return "new"
	end
	if (o.resends or 0) + 1 == TechiesTazerRules.RESEND_REPORT then
		return "report"
	end
	return "resend"
end

return TechiesTazerRules
