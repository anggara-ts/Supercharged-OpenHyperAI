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

-- Our heroes this close to the landing count for initiate-2 (game 138 fix): they are in the fight when he lands.
TechiesBlastRules.INITIATE2_ALLY_RADIUS = 600

-- Start a fight on two heroes without a kill. o: techiesHp, enemiesIn (enemy heroes inside the blast radius), near (our
-- other heroes within INITIATE2_ALLY_RADIUS of the landing, Techies not counted), enemies (enemy heroes within 1200 of
-- the landing). Our side, Techies included, needs more heroes there than theirs: near >= enemies. Returns ok, why.
-- Game 138: 7 of his 21 deaths came after an initiate-2: six at equal numbers counted with Techies within 1200 (2v2
-- at t=248, 3v3 at 1218, 1350, 1444 and 2456, 4v4 at 2698; e.g. t=1444 `allies=3 enemies=3`, dead at 1447) and one at
-- 4v2 counted that way (t=3343, dead at 3352).
function TechiesBlastRules.Initiate2(o)
	if o.techiesHp < TechiesBlastRules.MIN_HP then
		return false, "low-hp"
	end
	if (o.enemiesIn or 0) < 2 then
		return false, "one-hero"
	end
	if (o.near or 0) < (o.enemies or 0) then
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
-- Techies counted), lowOnly (only a low tower lifts the block, never our numbers: the initiate-2 branch). Returns true
-- when the blast must be skipped.
-- Game 138 (initiate-2): t=1443 `blast-skip why=enemy-tower towerDist=167 towerHp=1.00 allies=1`, then at t=1444 three
-- of ours within 1200 (Techies counted) lifted the block; he blasted under the full-HP Dire mid T2 and died at 1447
-- (the same at t=1349-1353, tower at 0.53 HP).
function TechiesBlastRules.TowerBlocks(o)
	if o.towerDist == nil or o.towerDist > TechiesBlastRules.TOWER_RADIUS then
		return false
	end
	if (o.towerHp or 1) < TechiesBlastRules.TOWER_LOW_HP then
		return false
	end
	if o.lowOnly then
		return true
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

-- An escape Blast Off still off cooldown 1.6 s after the order (game 138: 5 `escape-not-cast` lines with stun, hex and
-- silence all false and no reason). What the state points to, for the log only. o: alive, age (seconds since the
-- order), mana, cost (Blast Off's mana cost), disabled (stunned, hexed or silenced), otherCast (the name of another
-- ability or item he is casting, nil when none), dist (Techies to the ordered spot), range (Blast Off's cast range),
-- rooted, moving (his current action is a move or an attack, not a cast). Returns nil when the check is stale (dead,
-- or the order older than ESCAPE_STALE: game 138 t=2280 printed after his respawn, 50 s after the t=2230 order and his
-- death at t=2231), else mana | disabled | other-cast | out-of-range | rooted | replaced | unknown.
TechiesBlastRules.ESCAPE_STALE = 3.0
function TechiesBlastRules.EscapeMissWhy(o)
	if not o.alive or (o.age or 0) > TechiesBlastRules.ESCAPE_STALE then
		return nil
	end
	if (o.mana or 0) < (o.cost or 0) then
		return "mana"
	end
	if o.disabled then
		return "disabled"
	end
	if o.otherCast ~= nil then
		return "other-cast"
	end
	if (o.dist or 0) > (o.range or 0) + 50 then
		return "out-of-range"
	end
	if o.rooted then
		return "rooted"
	end
	if o.moving then
		return "replaced"
	end
	return "unknown"
end

-- The escape Blast Off lands this far inside its real cast range (games 191-192). It used the cast range plus the shared
-- 200 walk-in bonus (Fu.GetProperCastRange), so the spot was 1200 away: he walked about 200 toward it first, then stood
-- in the 1.0 s cast point while chased (`escape-not-cast why=unknown dist=991-999 range=1000`, 6 of 17 escapes in game
-- 192). Inside the range the cast starts at once.
TechiesBlastRules.ESCAPE_EDGE_MARGIN = 50
-- How far toward the fountain the escape Blast Off aims: the real cast range (game data 1000) less the margin.
function TechiesBlastRules.EscapeDistance(castRange)
	local range = (castRange ~= nil and castRange >= 100) and castRange or 1000
	return range - TechiesBlastRules.ESCAPE_EDGE_MARGIN
end

-- How long after the order a Blast Off may still start: a fight or chase spot up to 200 past the cast range is walked
-- first (about 0.7 s at 300 speed), plus the turn.
TechiesBlastRules.WALK_GRACE = 4.0
-- When he lands, so the post-blast steps (the mine decision, Sticky Bomb) count from the real landing, not from the
-- order (game 192 t=1356: ordered at 1356, the flight began about 1358.8, so the old window of 1.75 to 3.5 s after the
-- order closed before he could decide, and no mine line followed the mid-air mine). o: now, orderAt, flightAt (the
-- first think with Blast Off's cooldown running outside its cast phase, nil while unseen), cdRunning, castPoint,
-- flight. Returns the landing time, or nil while the cast may still be coming (wait).
function TechiesBlastRules.LandedAt(o)
	local flight = o.flight or 0.75
	if o.flightAt ~= nil then
		return o.flightAt + flight
	end
	if not o.cdRunning and (o.now or 0) - (o.orderAt or 0) <= TechiesBlastRules.WALK_GRACE then
		return nil
	end
	return (o.orderAt or 0) + (o.castPoint or 1.0) + flight
end

return TechiesBlastRules
