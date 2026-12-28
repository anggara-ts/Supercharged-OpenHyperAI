-- Pure rules for Dark Willow's Bramble Maze mana (#203, game 101, maintainer: "willow also seems to be aggressive to
-- use bramble early games. what was the mana threshold?"). There was none: the zone cast went out in every lane with
-- two enemy heroes in range, every 22s cooldown (t=32, 54, 77, 99, 188, 231, 330, 374, 396), mostly on full-HP
-- heroes with no kill after it, and she sat at 12-13% mana when the lane turned on her (t=137-149), with neither
-- Shadow Realm nor Cursed Crown castable.
-- Datafeed hero 119 (https://www.dota2.com/datafeed/herodata?language=english&hero_id=119, read 2026-12-02): Bramble
-- Maze mana 100/120/140/160, cooldown 22; Shadow Realm mana 80/90/100/110; Cursed Crown mana 80/90/100/110. The costs
-- are read from the abilities in game (GetManaCost), not from here.
local BrambleRules = {}

-- Before minute 10 a cast needs a real fight.
BrambleRules.LANE_UNTIL = 600
-- A target under this HP share makes it a real fight.
BrambleRules.LOW_TARGET_HP = 0.5

-- o: now (DotaTime), interrupt (an enemy hero in the zone is channeling, casting or teleporting: the root cancels
-- it), retreating (the escape cast), teamFight (AbilityContext isTeamFight), allyOnTarget (an allied hero's attack
-- target is an enemy hero in the zone), lowTarget (an enemy hero in the zone is under LOW_TARGET_HP), mana (hers now),
-- cost (this cast), realmCost (Shadow Realm's cost, 0 when not learned), crownCost (Cursed Crown's, 0 when not
-- learned).
-- Returns nil (cast) or why not: "lane-no-fight" | "mana"; and the mana reserve.
-- Interrupts and the retreat cast always go out. Outside a real fight the cast keeps the mana for Shadow Realm (her
-- escape) plus Cursed Crown. Which cast branch fired is not known here (#166 adds the zone and engage casts): both
-- count as "not an interrupt, not a retreat".
function BrambleRules.Skip(o)
	local reserve = (o.realmCost or 0) + (o.crownCost or 0)
	if o.interrupt or o.retreating then
		return nil, reserve
	end
	local realFight = o.teamFight or o.allyOnTarget or o.lowTarget
	if realFight then
		return nil, reserve
	end
	if o.now < BrambleRules.LANE_UNTIL then
		return "lane-no-fight", reserve
	end
	if (o.mana or 0) - (o.cost or 0) < reserve then
		return "mana", reserve
	end
	return nil, reserve
end

return BrambleRules
