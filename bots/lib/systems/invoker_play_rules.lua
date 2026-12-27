-- Pure rules for Invoker's Forged Spirits, the two spells he keeps invoked between fights and the Ghost Walk walk to a
-- lone enemy hero (PR #593, round 2; maintainer, 2026-12-27, after game 271). No API calls:
-- bots/heroes/hero_invoker.lua passes plain values, so tests/test_invoker_play_rules.lua can check them.
--
-- Game data (scripts/npc/heroes/npc_dota_hero_invoker.txt, 2026-12-11; the datafeed, hero 74, agrees):
--   invoker_invoke: AbilityCooldown 7, cooldown_reduction_per_orb 0.3, max_invoked_spells 2.
--   invoker_forge_spirit: cd 27, mana 75; spirit_hp 300-1100 and spirit_attack_range 305-745 by Quas level,
--     spirit_duration 24-72 by Quas level.
--   invoker_ghost_walk: cd 40, mana 175, duration 50, self_slow "-20 -15 -10 -5 0 5 10 15 20" by Wex level.
local Rules = {}

-- Forged Spirits ----------------------------------------------------------------------------------------------------

-- Under this HP share and hit (any source) a spirit steps back behind Invoker.
Rules.SPIRIT_LOW_HP = 0.35
-- It comes back above this share, or when nothing hit it for SPIRIT_QUIET_SECS.
Rules.SPIRIT_BACK_UNTIL_HP = 0.5
Rules.SPIRIT_QUIET_SECS = 2
-- "Hit now": the HP dropped within this many seconds (the minion think runs every 0.3 s, bot_generic.lua).
Rules.SPIRIT_HIT_SECS = 1
-- With no hero target the spirits hit the nearest enemy lane creep within this of Invoker.
Rules.SPIRIT_CREEP_RADIUS = 800
-- With nothing to hit they stay within this of Invoker.
Rules.SPIRIT_FOLLOW_RANGE = 500

-- s = { hp (share), hitAgo (seconds since its HP last dropped, nil: never), backing (it is stepping back now) }
-- Returns true while the spirit should step back.
function Rules.SpiritBack(s)
	local hp = s.hp or 1
	local hitAgo = s.hitAgo
	if s.backing then
		return hp < Rules.SPIRIT_BACK_UNTIL_HP and hitAgo ~= nil and hitAgo < Rules.SPIRIT_QUIET_SECS
	end
	return hp < Rules.SPIRIT_LOW_HP and hitAgo ~= nil and hitAgo <= Rules.SPIRIT_HIT_SECS
end

-- s = { back, hero (Invoker has a hero target the spirits may hit), creep (an enemy lane creep they may hit), tower (an
-- enemy tower our creeps tank), far (farther than SPIRIT_FOLLOW_RANGE from Invoker) }
-- Returns the act: back | hero | creep | tower | follow | stay.
function Rules.SpiritAct(s)
	if s.back then
		return "back"
	end
	if s.hero then
		return "hero"
	end
	if s.creep then
		return "creep"
	end
	if s.tower then
		return "tower"
	end
	if s.far then
		return "follow"
	end
	return "stay"
end

-- The standby pair ---------------------------------------------------------------------------------------------------

-- The orb levels the hero file's own gates use: Tornado and EMP need Wex 4 outside a combo chain, Chaos Meteor and
-- Deafening Blast need Exort 4 (X.SkillsComplement).
Rules.WEX_SPELLS_LEVEL = 4
Rules.EXORT_SPELLS_LEVEL = 4
-- A spell on a slot that was cast or invoked this recently is not pushed off by the standby.
Rules.STANDBY_KEEP_SECS = 8
-- No standby Invoke with an enemy hero this close.
Rules.STANDBY_CLEAR_RADIUS = 1600

-- The two spells to keep on slots 3 and 4 between fights, from the combos X.SkillsComplement chains after a cast:
--   Cold Snap -> Forge Spirit / Alacrity (and back), Cold Snap -> Chaos Meteor / Tornado, Tornado -> Chaos Meteor.
-- q, w, e: Quas, Wex, Exort levels. Returns a list of 0-2 spell keys (the hero file's lastCastTime keys).
function Rules.StandbyPair(q, w, e)
	q, w, e = q or 0, w or 0, e or 0
	if e >= Rules.EXORT_SPELLS_LEVEL and w >= 1 then
		-- Chaos Meteor is in the hero file's main order now.
		if w >= Rules.WEX_SPELLS_LEVEL and q >= 1 then
			return { "Tornado", "ChaosMeteor" }
		end
		if q >= 1 then
			return { "ColdSnap", "ChaosMeteor" }
		end
		return { "ChaosMeteor" }
	end
	if q >= 1 and e >= 1 and e >= w then
		-- Quas-Exort before Wex catches up (the maintainer's example).
		return { "ColdSnap", "ForgeSpirit" }
	end
	if q >= 1 and w >= 1 then
		return { "ColdSnap", "Tornado" }
	end
	if q >= 1 and e >= 1 then
		return { "ColdSnap", "ForgeSpirit" }
	end
	if q >= 1 then
		return { "ColdSnap" }
	end
	return {}
end

-- s = { pair (StandbyPair), slot3, slot4 (the keys on the slots, nil: empty or another spell), slot4Key (the key on
-- slot 4 whatever it is), slot4Recent (slot 4's spell was cast or invoked within STANDBY_KEEP_SECS) }
-- An Invoke puts the new spell on slot 3 and pushes slot 3's to slot 4; slot 4's is dropped.
-- Returns the key to invoke now (nil: none) and why: held | keep-recent | missing.
function Rules.StandbyNext(s)
	local pair = s.pair or {}
	local missing = nil
	for _, key in ipairs(pair) do
		if key ~= s.slot3 and key ~= s.slot4 then
			missing = key
			break
		end
	end
	if missing == nil then
		return nil, "held"
	end
	if s.slot4Recent and s.slot4Key ~= nil then
		return nil, "keep-recent"
	end
	return missing, "missing"
end

-- The hunt under Ghost Walk ------------------------------------------------------------------------------------------

-- Not before 10:00 game time.
Rules.HUNT_FROM = 600
-- The walk to the target is longer than this.
Rules.HUNT_MIN_DIST = 1500
-- Ghost Walk is kept until this close; then he opens.
Rules.HUNT_OPEN_DIST = 450
-- The target is alone: no other enemy hero within this of him.
Rules.HUNT_ALLY_RADIUS = 1200
-- Ghost Walk's own speed change (self_slow, %) at least this: no slower than walking. The game file gives -5 at Wex 4
-- and 0 at Wex 5.
Rules.HUNT_MIN_SELF_SLOW = 0

-- s = { now, targetAllies (other visible enemy heroes within HUNT_ALLY_RADIUS of the target), targetAtTower, selfSlow,
-- mana, manaNeed, dist, targetVision, speed (his move speed under Ghost Walk), duration (Ghost Walk), gwReady }
-- Returns go, why: go | early | allies | tower | self-slow | mana | near | seen | too-far | gw-not-ready.
function Rules.HuntStart(s)
	if (s.now or 0) < Rules.HUNT_FROM then
		return false, "early"
	end
	if (s.targetAllies or 0) > 0 then
		return false, "allies"
	end
	if s.targetAtTower then
		return false, "tower"
	end
	if type(s.selfSlow) ~= "number" or s.selfSlow < Rules.HUNT_MIN_SELF_SLOW then
		return false, "self-slow"
	end
	if (s.mana or 0) < (s.manaNeed or math.huge) then
		return false, "mana"
	end
	local dist = s.dist or 0
	if dist <= Rules.HUNT_MIN_DIST then
		return false, "near"
	end
	if s.targetVision ~= nil and dist <= s.targetVision then
		return false, "seen"
	end
	local speed = s.speed or 0
	if speed <= 0 or (dist - Rules.HUNT_OPEN_DIST) / speed > (s.duration or 0) then
		return false, "too-far"
	end
	if not s.gwReady then
		return false, "gw-not-ready"
	end
	return true, "go"
end

-- While walking under Ghost Walk: s = { dist, targetAllies, targetAtTower, timeLeft (Ghost Walk), speed, invisible }
-- Returns the act and why: hold (keep walking, no spell) | open (near, or the walk broke) | drop.
function Rules.HuntKeep(s)
	if not s.invisible then
		return "open", "broken"
	end
	local dist = s.dist or 0
	if dist <= Rules.HUNT_OPEN_DIST then
		return "open", "near"
	end
	if (s.targetAllies or 0) > 0 then
		return "drop", "allies"
	end
	if s.targetAtTower then
		return "drop", "tower"
	end
	local speed = s.speed or 0
	if speed <= 0 or (dist - Rules.HUNT_OPEN_DIST) / speed > (s.timeLeft or 0) then
		return "drop", "too-far"
	end
	return "hold", "walk"
end

return Rules
