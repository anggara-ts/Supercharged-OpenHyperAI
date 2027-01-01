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
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

local Rules = {}

Rules.CAST_RANGE = 1800
Rules.CAST_POINT = 0.3
Rules.DAMAGE_DELAY = GameValues.Value("sniper_shrapnel", "damage_delay") or 1.2
Rules.DURATION = GameValues.Value("sniper_shrapnel", "duration") or 10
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

local LanePhaseRules = require(GetScriptDirectory() .. "/lib/systems/lane_phase_rules")
-- Why not cast (nil: cast). s: { time (DotaTime), lanePhase (his laning phase, #352; nil: the clock, LANE_END),
-- laning (laning mode), ours, theirs (lane creeps near him), dist (bot to him), charges (ChargeTracker.Count, nil when
-- unknown), manaAfter (mana ratio after the cast), targetHp (ratio), castHere (a Shrapnel already there) }.
function Rules.Block(s)
	if not s.laning then
		return "mode"
	end
	if not LanePhaseRules.Or(s.lanePhase, (s.time or 0) < Rules.LANE_END) then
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

-- The reserve for an escape (#629, live game 314): a Shrapnel on creeps or neutrals (wave clear in push, defend or
-- farm) is cast only while at least MIN_CHARGES charges are up, so one stays for the run home. Fight, chase and escape
-- casts may spend the last one. Before, two creep casts at t=1369 / 1379 used charges 2 and 1, the escape at t=1388
-- used the one that came back, and he ran from Life Stealer with none until his death at t=1405.
-- Game file npc_dota_hero_sniper.txt (client of 2026-12-11): AbilityCharges 3, AbilityChargeRestoreTime 35.
-- charges: ChargeTracker.Count (nil when unknown: blocked, as in Block). True: do not cast.
function Rules.ReserveBlocked(charges)
	return (charges or 0) < Rules.MIN_CHARGES
end

-- Roshan and the Tormentor (#629; maintainer, 2026-12-29: "yes to both. enemy can come into Tormentor too. Tormentor /
-- Roshan pit also a narrow area and sharpnel damage does not stack, so Sharpnel should be used in serial to
-- Roshan/Tormentor"). A Shrapnel there keeps one charge (ReserveBlocked), and no second one goes down while the last
-- one's area still covers the target: OBJECTIVE_COVER seconds from the order (cast point, damage_delay, then duration;
-- abilities_english.txt Note0: "Damage is dealt 11 times, immediately at spell effect then every second") and the
-- target within the radius of that centre.
-- Stacking is unverified: npc_dota_hero_sniper.txt (client of 2026-12-11) gives no modifier attributes for it, and the
-- tooltip notes say nothing about two areas on one spot; the rule rests on the maintainer's statement.
--   charges: ChargeTracker.Count (nil: unknown, blocked); since: seconds since the last Roshan / Tormentor Shrapnel order
--   (nil: none); dist: target to that cast's centre; radius: the spell's AOE radius. Returns "reserve", "covered" or nil.
Rules.OBJECTIVE_COVER = Rules.CAST_POINT + Rules.DAMAGE_DELAY + Rules.DURATION
function Rules.ObjectiveBlock(charges, since, dist, radius)
	if Rules.ReserveBlocked(charges) then
		return "reserve"
	end
	if since ~= nil and since < Rules.OBJECTIVE_COVER and (dist or 0) <= (radius or 400) then
		return "covered"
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

-- One aim for every Shrapnel on a hero (maintainer, live game 187: "why not all sharpnel aim for escape path? except
-- when there is team fight that hold enemies on place"; and 10:00: "sniper throw sharpnel behind enemy escape path, not
-- in front of it so it missed": the engage's one disable put it on his spot after the cast point only, so the 9% target
-- walked out before the damage delay). Before, the fight casts had six aims (ahead / escape / predict / toward / beyond /
-- retreat-mid) and the engage disable its own lead. Now bots/lib/systems/sniper_shrapnel_aim.lua asks AimKind, then:
--   held    he (or 2+ enemy heroes in the radius) is stunned, rooted, hexed, taunted, slept or channelling: on him, or on
--           the held heroes' centre
--   chase   he walks toward us (a chaser while we back off): along his walk, so he walks into the slow
--   escape  otherwise (fleeing or standing): EscapeAim, toward his fountain plus his walk that way
-- Creep, neutral, Roshan and Tormentor casts keep their own spots (aim=creeps).
-- s: { held (he is held), heldOthers (other held enemy heroes in the radius), moved (how far he walks in the lead time),
-- towardCos (cosine between his walk and the line to us) }.
Rules.HELD_GROUP = 2 -- held enemy heroes in the radius that make a held cluster (him included)
Rules.CHASE_COS = 0.5 -- his walk within 60 degrees of the line to us
function Rules.AimKind(s)
	local heldCount = (s.held and 1 or 0) + (s.heldOthers or 0)
	if s.held or heldCount >= Rules.HELD_GROUP then
		return "held"
	end
	if (s.moved or 0) > Rules.LEAD_MIN and (s.towardCos or -1) >= Rules.CHASE_COS then
		return "chase"
	end
	return "escape"
end

-- The largest shift s (0..shift) along the unit direction dx, dy from the target with the centre within range of the bot
-- (|target + d * s - bot| <= range, solved as s^2 + 2ps + c = 0). A target already out of range: 0 (his own spot).
function Rules.ClampShift(target, dx, dy, shift, bot, range)
	if bot == nil or range == nil then
		return shift
	end
	local tx, ty = target.x - bot.x, target.y - bot.y
	local p = dx * tx + dy * ty
	local c = tx * tx + ty * ty - range * range
	local inRange = math.huge
	if c > 0 then
		inRange = 0
	elseif p * p - c >= 0 then
		inRange = -p + math.sqrt(p * p - c)
	end
	return math.max(0, math.min(shift, inRange))
end

-- The centre from plain coordinates ({x, y}): kind (AimKind), target (where he stands), ahead (where he will be after the
-- cast point and the damage delay), fountain (his team's fountain), radius, bot and range (the centre stays in range).
-- Returns x, y, aim, shift (centre to target).
function Rules.AimCentre(kind, target, ahead, fountain, radius, bot, range)
	radius = radius or 400
	if kind == "held" then
		return target.x, target.y, "held", 0
	end
	if kind == "chase" then
		local mx, my = ahead.x - target.x, ahead.y - target.y
		local moved = math.sqrt(mx * mx + my * my)
		if moved < 1 then
			return target.x, target.y, "chase", 0
		end
		mx, my = mx / moved, my / moved
		local shift = Rules.ClampShift(target, mx, my, math.min(moved, radius - Rules.INSIDE_PAD), bot, range)
		return target.x + mx * shift, target.y + my * shift, "chase", shift
	end
	local dx, dy = fountain.x - target.x, fountain.y - target.y
	local toFountain = math.sqrt(dx * dx + dy * dy)
	if toFountain < 1 then
		return target.x, target.y, "escape", 0
	end
	dx, dy = dx / toFountain, dy / toFountain
	-- How much nearer his fountain the predicted spot is.
	local ax, ay = fountain.x - ahead.x, fountain.y - ahead.y
	local leadAlong = toFountain - math.sqrt(ax * ax + ay * ay)
	local shift, aim = Rules.EscapeAim(radius, leadAlong)
	shift = Rules.ClampShift(target, dx, dy, shift, bot, range)
	return target.x + dx * shift, target.y + dy * shift, aim, shift
end

return Rules
