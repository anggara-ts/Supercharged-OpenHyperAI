-- Hero hit and creep aggro (live game 187, #325). An attack order on an enemy hero turns the enemy lane creeps near the
-- attacker onto it (Dota 2 wiki, "Creeps": creeps within 500 of a hero that attacks an enemy hero switch to it; not read
-- from the game files, unverified). Live game 187, 1:09-1:26: mid Sniper, held by the rune mode near the lane
-- (`[SHy-RUNE] sniper/r t=83.5 do=harass`), hit MudBot's Sniper with 4 enemy creeps around him and fell from 92% to 43%
-- (`duel-lane-leave why=burst drop=0.25 creeps=4`), mostly to the creeps. The maintainer: "he is harassing enemy when
-- there are enemy creeps around him, triggering aggro and attacked by creeps".
-- A hero hit is not taken while MIN_CREEPS or more enemy lane creeps are within RADIUS of the attacker, unless the
-- target dies to KILL_HITS of our hits, or our creeps there outnumber theirs by OUTNUMBER or more (they hold the aggro).
local X = {}

X.RADIUS = 500
X.MIN_CREEPS = 2
X.KILL_HITS = 2
X.OUTNUMBER = 3

-- enemyCreeps / ourCreeps: lane creeps within RADIUS of the attacker; targetHp: the target's HP; hitDamage: one of our
-- hits on it after armor. Returns true when the hit would draw the creeps and should not be taken.
function X.HitDrawsAggro(enemyCreeps, ourCreeps, targetHp, hitDamage)
	if (enemyCreeps or 0) < X.MIN_CREEPS then
		return false
	end
	if (hitDamage or 0) > 0 and (targetHp or math.huge) <= hitDamage * X.KILL_HITS then
		return false
	end
	if (ourCreeps or 0) - enemyCreeps >= X.OUTNUMBER then
		return false
	end
	return true
end

return X
