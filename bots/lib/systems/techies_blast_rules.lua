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

-- Post-blast mine triangle around Techies himself only when an enemy hero near him is stunned or disabled right now
-- (maintainer 2026-12-12). Returns true to plant, false to back off.
function TechiesBlastRules.PostBlastPlant(o)
	return (o.stunnedNear or 0) >= 1
end

return TechiesBlastRules
