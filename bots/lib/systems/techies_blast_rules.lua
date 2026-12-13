-- Pure rules for two Blast Off branches that need no kill (#376): saving an ally and starting a fight on two heroes.
-- Plain values in, so tests/test_techies_blast_rules.lua can check them without the bot API. Valve datafeed
-- hero_id=105 (7.42) techies_suicide: cast range 1000, radius 400, damage 200/300/400/500 magical, stun
-- 0.8/1.0/1.2/1.4, hp_cost 20 (% of current HP), cooldown 40/35/30/25, mana 100/125/150/175, does not pierce debuff
-- immunity.
local TechiesBlastRules = {}

-- Techies needs this much HP: the blast costs 20% of it and he lands among the enemies.
TechiesBlastRules.MIN_HP = 0.35
-- An ally under this HP (or disabled) and being hit is worth saving.
TechiesBlastRules.SAVE_ALLY_HP = 0.6
-- The ally must be within this of the landing spot.
TechiesBlastRules.SAVE_RADIUS = 1200
-- Never into this many more enemy heroes than our heroes at the landing.
TechiesBlastRules.MAX_OUTNUMBERED = 3

-- Save an ally. o: techiesHp, allyHp, allyDisabled (stunned, rooted, hexed ...), hitters (enemy heroes hitting or
-- chasing the ally), caught (those hitters inside the landing radius), allyDist (ally to landing), allies (our heroes
-- near the landing, Techies counted), enemies (enemy heroes near the landing). Returns ok, why.
-- Sparring game t=2065-2071: Viper rooted at 0.65 HP, hit by Beastmaster and Earthshaker, Techies at 0.87 skipped
-- the blast (no kill) and Viper died 2v2.
function TechiesBlastRules.Save(o)
	if o.techiesHp < TechiesBlastRules.MIN_HP then
		return false, "low-hp"
	end
	if (o.hitters or 0) < 1 then
		return false, "not-hit"
	end
	if o.allyHp >= TechiesBlastRules.SAVE_ALLY_HP and not o.allyDisabled then
		return false, "ally-ok"
	end
	if (o.caught or 0) < 1 then
		return false, "no-catch"
	end
	if (o.allyDist or 0) > TechiesBlastRules.SAVE_RADIUS then
		return false, "ally-far"
	end
	if (o.enemies or 0) - (o.allies or 0) >= TechiesBlastRules.MAX_OUTNUMBERED then
		return false, "outnumbered"
	end
	return true, "save"
end

-- Start a fight on two heroes without a kill. o: techiesHp, enemiesIn (enemy heroes inside the blast radius), allies
-- (our heroes near them, Techies counted), enemies (enemy heroes near them). Returns ok, why.
function TechiesBlastRules.Initiate2(o)
	if o.techiesHp < TechiesBlastRules.MIN_HP then
		return false, "low-hp"
	end
	if (o.enemiesIn or 0) < 2 then
		return false, "one-hero"
	end
	if (o.allies or 0) < (o.enemies or 0) then
		return false, "outnumbered"
	end
	return true, "initiate-2"
end

-- A landing this close to a healthy enemy tower is a lost fight (live game 2:52: "initiate-2" onto two heroes under
-- their own tower in the laning stage), unless the tower is already low or our side is big enough to take it.
TechiesBlastRules.TOWER_RADIUS = 900
TechiesBlastRules.TOWER_LOW_HP = 0.25
TechiesBlastRules.TOWER_ALLIES = 3

-- The save and initiate-2 branches skip a landing under an enemy tower. o: towerDist (landing to the nearest alive
-- enemy tower, nil when none), towerHp (that tower's HP ratio), allies (our heroes within 1200 of the landing,
-- Techies counted). Returns true when the blast must be skipped.
function TechiesBlastRules.TowerBlocks(o)
	if o.towerDist == nil or o.towerDist > TechiesBlastRules.TOWER_RADIUS then
		return false
	end
	if (o.towerHp or 1) < TechiesBlastRules.TOWER_LOW_HP then
		return false
	end
	return (o.allies or 0) < TechiesBlastRules.TOWER_ALLIES
end

-- Blast Off onto a channelling enemy hero (#376, game 132: he jumped on Keeper of the Light's farming Illuminate
-- under the Dire tower and died, and into another Illuminate 1 v 5). Maintainer decision 2026-12-13: "techies jumping
-- on illuminate channel is fine as long as the landing area is considered safe (not under enemy tower or heroes, and
-- our ally heroes can backup)", then "probably outnumbered rule is enough. nearby ally hero is optional, techies can
-- go 1v1". So any channel qualifies and the gate is the landing: no healthy enemy tower, and not outnumbered there.

-- Which kind of channel it is, for the log only (worth=tp|ult|other). A TP is read from modifier_teleporting
-- (docs/BOT_API_RUNTIME.md), not from a name. The names are the channelled ultimates of the 7.42 game data
-- (scripts/npc/heroes/*.txt, AbilityBehavior DOTA_ABILITY_BEHAVIOR_CHANNELLED and ABILITY_TYPE_ULTIMATE), Rearm left
-- out (it touches none of our heroes).
TechiesBlastRules.CHANNEL_ULTS = {
	bane_fiends_grip = true,
	crystal_maiden_freezing_field = true,
	dawnbreaker_solar_guardian = true,
	enigma_black_hole = true,
	primal_beast_pulverize = true,
	pudge_dismember = true,
	pugna_life_drain = true,
	witch_doctor_death_ward = true,
}
function TechiesBlastRules.ChannelWorth(teleporting, abilityName)
	if teleporting or abilityName == "item_tpscroll" then
		return "tp"
	end
	if TechiesBlastRules.CHANNEL_ULTS[abilityName or ""] == true then
		return "ult"
	end
	return "other"
end

-- o: towerDist / towerHp (the nearest alive enemy tower to the landing, as TowerBlocks), allies (our heroes within
-- 1200 of the landing, Techies counted), enemies (enemy heroes seen within 1200 of the landing, the channeller
-- counted), kills (the combo kills the channeller). Returns ok, why: "channel", or "channel-tower" /
-- "channel-outnumbered". A lone channeller is a 1v1 and allowed; a kill lifts only the numbers check, never the tower.
function TechiesBlastRules.Channel(o)
	if TechiesBlastRules.TowerBlocks({ towerDist = o.towerDist, towerHp = o.towerHp, allies = o.allies }) then
		return false, "channel-tower"
	end
	if (o.enemies or 0) > (o.allies or 0) and not o.kills then
		return false, "channel-outnumbered"
	end
	return true, "channel"
end

-- Post-blast mine triangle around Techies himself only when an enemy hero near him is stunned or disabled right now
-- (maintainer 2026-12-12). Returns true to plant, false to back off.
function TechiesBlastRules.PostBlastPlant(o)
	return (o.stunnedNear or 0) >= 1
end

return TechiesBlastRules
