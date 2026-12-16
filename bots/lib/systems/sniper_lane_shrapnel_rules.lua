-- Pure rules for Sniper's lane Shrapnel (hero_sniper.lua X.ConsiderQ). No API calls, so
-- tests/test_sniper_lane_shrapnel_rules.lua can check them.
-- Maintainer, live game 173: "never use sharpnel when ally creep wave is winning". Before, lane Shrapnel came only
-- from the wave-won engage's one disable (#447), and that engage was blocked by its target-wave gate 15 times in game
-- 173 before 9:10 (2 casts); X.ConsiderQ itself had no laning branch.
-- Now, in laning mode before LANE_END, Sniper casts Shrapnel on the enemy laner when our wave is winning by him:
-- our lane creeps near him at least his + WAVE_LEAD, or his at most 1 while ours are 2+. It keeps one charge
-- (MIN_CHARGES 2) and half its mana after the cast (or the target is under TARGET_LOW HP), and never on a spot it
-- already Shrapnelled.
-- Values: installed game files, scripts/npc/heroes/npc_dota_hero_sniper.txt (client of 2026-12-11), sniper_shrapnel:
-- AbilityCastRange 1800, AbilityCastPoint 0.3, AbilityManaCost 75, AbilityCharges 3 (restore 35 s), damage_delay 1.2
-- (0.8 with the Scattershot facet), radius 400 / 425 / 450 / 475, duration 10, slow 10-25%.
local Rules = {}

Rules.CAST_RANGE = 1800
Rules.CAST_POINT = 0.3
Rules.DAMAGE_DELAY = 1.2
Rules.LANE_END = 600 -- s: the lane branch stops here
Rules.WAVE_LEAD = 2
Rules.NEAR = 700 -- lane creeps this close to the enemy laner are "near him"
Rules.MIN_CHARGES = 2
Rules.MANA_KEEP = 0.5
Rules.TARGET_LOW = 0.6
-- Aim: his spot after the cast point and the damage delay, but at most this share of the radius away from where he
-- stands (the area slows for 10 s, so a hero that turns back still walks into it).
Rules.LEAD = Rules.CAST_POINT + Rules.DAMAGE_DELAY
Rules.LEAD_SHARE = 0.75

-- Our wave is winning next to him.
function Rules.Winning(ours, theirs)
	ours, theirs = ours or 0, theirs or 0
	if ours >= theirs + Rules.WAVE_LEAD then
		return true
	end
	return theirs <= 1 and ours >= 2
end

-- Why not cast (nil: cast). s: { time (DotaTime), laning (laning mode), ours, theirs (lane creeps near him), dist (bot to
-- him), charges (ChargeTracker.Count, nil when unknown), manaAfter (mana ratio after the cast), targetHp (ratio),
-- castHere (a Shrapnel already there) }.
function Rules.Block(s)
	if not s.laning then
		return "mode"
	end
	if (s.time or 0) >= Rules.LANE_END then
		return "time"
	end
	if not Rules.Winning(s.ours, s.theirs) then
		return "wave"
	end
	if (s.dist or math.huge) > Rules.CAST_RANGE then
		return "range"
	end
	if (s.charges or 0) < Rules.MIN_CHARGES then
		return "charges"
	end
	if (s.manaAfter or 0) < Rules.MANA_KEEP and (s.targetHp or 1) >= Rules.TARGET_LOW then
		return "mana"
	end
	if s.castHere then
		return "spot"
	end
	return nil
end

-- How far ahead of him to aim (radius: the spell's AOE radius).
function Rules.MaxLead(radius)
	return (radius or 400) * Rules.LEAD_SHARE
end

-- Escape side (maintainer, live game 176: "cast sharpnel behind the target on their escape path"): the circle's centre
-- goes this share of the radius from him toward his fountain, so he stands inside it and backing off walks him through
-- the rest of it (the area slows for 10 s). Used when he is not already walking that way (then the lead above does it).
Rules.ESCAPE_SHARE = 0.45
function Rules.EscapeShift(radius)
	return (radius or 400) * Rules.ESCAPE_SHARE
end

return Rules
