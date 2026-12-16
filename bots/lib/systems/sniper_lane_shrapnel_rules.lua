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
-- Live game 184: lane casts came in pairs 1-5 s apart (t=95 / 96, 303 / 308, 545 / 549), the second on top of him while
-- the first circle (10 s) still covered his way back. One lane Shrapnel per RECAST_GAP seconds.
Rules.RECAST_GAP = 8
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
	if (s.sinceCast or math.huge) < Rules.RECAST_GAP then
		return "recent"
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

-- Maintainer, live game 184: "he also seems to cast sharpnel at the target hero instead of escape path". Before, the
-- circle went on his predicted spot (aim=lead) whenever he faced his fountain, so a hero standing or turning there got it
-- on himself, and only a hero facing away from his fountain got the escape side. Now every lane cast (and a fight cast on
-- a fleeing target) goes on the escape side: the centre is EscapeShift toward his fountain, plus his own walk toward it
-- during the cast point and damage delay (leadAlong: how far his predicted spot is along that line, from Fu.GetCorrectLoc
-- over LEAD), at most MaxLead more. He must still stand inside the circle when it is cast: the shift stays under the
-- radius less INSIDE_PAD (hero hull and a margin). Returns the shift and the aim name ("escape" or "escape-lead").
-- Fight casts on one hero (live game 184, 10:25-10:28, maintainer: "sniper run from enemy sniper illusion to hug tower
-- and spam sharpnel"): three Shrapnels in 3.2 s on the same walking target (MudBot's enemy_cast lines at t=625.5 /
-- 627.1 / 628.7, each on his spot). Now one charge per target per FIGHT_GAP seconds, unless he has left the earlier
-- circle on his escape side (past it toward his fountain), where a new one covers the rest of his way home.
--   since: seconds since the last fight cast on this target (nil: none); leftToEscape: he stands outside that circle and
--   nearer his fountain than its centre.
Rules.FIGHT_GAP = 4
function Rules.FightRecastBlocked(since, leftToEscape)
	if since == nil or since >= Rules.FIGHT_GAP then
		return false
	end
	return not leftToEscape
end

Rules.INSIDE_PAD = 60
Rules.LEAD_MIN = 50 -- a predicted walk shorter than this toward his fountain counts as standing
function Rules.EscapeAim(radius, leadAlong)
	radius = radius or 400
	local shift = Rules.EscapeShift(radius)
	local aim = "escape"
	if (leadAlong or 0) > Rules.LEAD_MIN then
		shift = shift + math.min(leadAlong, Rules.MaxLead(radius))
		aim = "escape-lead"
	end
	return math.min(shift, radius - Rules.INSIDE_PAD), aim
end

return Rules
