-- Pure rules for how far the laning mode looks for enemy lane creeps to last-hit (#71, live game 184). No API calls:
-- tests/test_lane_lh_scan_rules.lua checks them.
-- The maintainer, live game 184: "sniper still won't reach ranged enemy creep, probably out of range detection for last
-- hit". The last-hit pick only saw enemy lane creeps within 800 of the bot (mode_laning_generic.lua enemyLaneCreeps),
-- while the deny pick sees our creeps within 1200. Sniper's `[SHy-LANE] lh-prep kind=lh` spots topped out at dist=793
-- while his deny orders reached 1142: the enemy ranged creeps stand behind their melee line, often 800+ from his wait
-- spot, and never became candidates. The pick's own walk-in checks (walk-in penalty, WalkInTooLate) judge a far creep.
local LhScanRules = {}

-- The old radius, and the floor: a melee hero keeps it (attack range 150 + PAD is under it).
LhScanRules.BASE = 800
-- The cap, the same radius as the allied (deny) list.
LhScanRules.CAP = 1200
-- How far past the bot's attack range a creep is still a candidate.
LhScanRules.PAD = 450

-- The radius for the last-hit candidates: max(BASE, attackRange + PAD), at most CAP.
function LhScanRules.Radius(attackRange)
	local radius = (tonumber(attackRange) or 0) + LhScanRules.PAD
	if radius < LhScanRules.BASE then
		return LhScanRules.BASE
	end
	if radius > LhScanRules.CAP then
		return LhScanRules.CAP
	end
	return radius
end

-- dists: distances from the bot to the candidates; how many lie beyond BASE (the ones the old scan missed).
function LhScanRules.FarCount(dists)
	local n = 0
	for _, dist in ipairs(dists or {}) do
		if dist > LhScanRules.BASE then
			n = n + 1
		end
	end
	return n
end

return LhScanRules
