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
-- After a standby swap (StandbyNext why=swap) the hero file's older slot swap (X.ConsiderPreInvoke: slot 3 on
-- cooldown, slot 4 castable) waits this long or until both pair spells are on the slots, so the two do not undo each
-- other. A swap given up (STANDBY_SWAP_LAND) is not ordered again for the same spell before this long after its first
-- order.
Rules.STANDBY_SWAP_HOLD = 10
-- A swap that has not shown on slot 3 this long after its first order is given up. Longer than the slowest landing
-- seen (game 284: ordered at t=286, landed at t=292 on the sixth order; game 285: t=550 to 554, the fifth), the
-- difficulty skip hold (1.0 s, PR #234) and the standby's 1 s think; below STANDBY_SWAP_HOLD.
Rules.STANDBY_SWAP_LAND = 7
-- No standby Invoke with an enemy hero this close.
Rules.STANDBY_CLEAR_RADIUS = 1600
-- ... except in the laning stage at this HP share or more (#592 round 3: a 1v1 lane always has a hero near).
Rules.STANDBY_LANE_HP = 0.6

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
		-- Quas-Wex: Tornado until Exort is trained, then Alacrity (the Cold Snap -> Alacrity chain; #592 round 3).
		if e >= 1 then
			return { "ColdSnap", "Alacrity" }
		end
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
-- slot 4 whatever it is), slot4Recent (slot 4's spell was cast or invoked within STANDBY_KEEP_SECS), slot3Recent (the
-- same for slot 3's) }
-- An Invoke puts the new spell on slot 3 and pushes slot 3's to slot 4; slot 4's is dropped.
-- The swap (PR #593, game 276 fix; maintainer, 2026-12-28: "Invoker can reorder or swap the skill slot 1/2 by invoking
-- the last skill, then they will be swapped and Invoke will not go cooldown"): when the pair's held spell sits on slot
-- 4, the next Invoke would drop it (game 276: 19 of 115 standby invokes did, 42:52 Tornado pushed Chaos Meteor off).
-- So that spell is invoked again first: it moves to slot 3, slot 3's to slot 4, and the missing one follows on a later
-- think. Not while slot 3's spell is recent (the follow-up Invoke would drop it then).
-- Returns the key to invoke now (nil: none) and why: held | keep-recent | swap | missing.
function Rules.StandbyNext(s)
	local pair = s.pair or {}
	local missing = nil
	local slot4InPair = false
	for _, key in ipairs(pair) do
		if key ~= s.slot3 and key ~= s.slot4 then
			missing = missing or key
		end
		if s.slot4 ~= nil and key == s.slot4 then
			slot4InPair = true
		end
	end
	if missing == nil then
		return nil, "held"
	end
	if slot4InPair then
		if s.slot3Recent and s.slot3 ~= nil then
			return nil, "keep-recent"
		end
		return s.slot4, "swap"
	end
	if s.slot4Recent and s.slot4Key ~= nil then
		return nil, "keep-recent"
	end
	return missing, "missing"
end

-- One standby swap, from its first order until it ends (headless games 284/285 fix). Game 284: the t=276 Cold Snap
-- swap showed at t=277 and the hold ended when the missing Alacrity was ordered, not when it landed; it did not land,
-- Cold Snap was on cooldown (cast t=263, cooldown 19) with Tornado castable on slot 4, so the older slot swap invoked
-- Tornado back to slot 3 at once. At t=286-290 one swap that never showed was logged as five swaps (moved=no each),
-- and the hold ended with each of them. Now one episode per swap:
--   ep = nil or { key, startAt, orderAt, tries, moved, ended, why }
-- Rules.StandbySwapOrder(ep, key, now), when StandbyNext says swap. Returns the episode to keep and:
--   "new"   a new swap: order it;
--   "retry" this spell's swap has not shown on slot 3 yet (the order was cut or dropped): order it again, tries + 1;
--   "wait"  this spell's swap was given up (why=cap) less than STANDBY_SWAP_HOLD ago: no order.
-- A swap that landed and later reads swap again (the spell went back to slot 4) is a new episode.
function Rules.StandbySwapOrder(ep, key, now)
	if ep ~= nil and ep.key == key and now - ep.startAt <= Rules.STANDBY_SWAP_HOLD then
		if ep.ended and ep.why == "cap" then
			return ep, "wait"
		end
		if not ep.ended and not ep.moved then
			ep.tries = (ep.tries or 1) + 1
			ep.orderAt = now
			return ep, "retry"
		end
	end
	return { key = key, startAt = now, orderAt = now, tries = 1, moved = false, ended = false }, "new"
end

-- One think of a running swap: slot3 / slot4 (the keys on the slots now), pairHeld (StandbyNext reads held). Returns
-- nil (nothing new) or the event:
--   "moved"   the spell shows on slot 3 (the swap line prints); the hold stays until the pair is complete;
--   "cap"     STANDBY_SWAP_LAND passed with no move: given up (the swap line prints moved=no why=cap);
--   "release" the hold ends: both pair spells are on the slots, the spell left both slots, or STANDBY_SWAP_HOLD passed.
function Rules.StandbySwapStep(ep, now, slot3, slot4, pairHeld)
	if ep == nil or ep.ended then
		return nil
	end
	if not ep.moved then
		if slot3 == ep.key then
			ep.moved = true
			return "moved"
		end
		if now - ep.startAt > Rules.STANDBY_SWAP_LAND then
			ep.ended, ep.why = true, "cap"
			return "cap"
		end
		return nil
	end
	if pairHeld or (slot3 ~= ep.key and slot4 ~= ep.key) or now - ep.startAt > Rules.STANDBY_SWAP_HOLD then
		ep.ended, ep.why = true, "release"
		return "release"
	end
	return nil
end

-- The older slot swap waits while this is true.
function Rules.StandbySwapHolds(ep, now)
	return ep ~= nil and not ep.ended and now - ep.startAt <= Rules.STANDBY_SWAP_HOLD
end

-- Cold Snap in lane (#592 round 3) ----------------------------------------------------------------------------------
-- Maintainer, live game on test/next 089efa0: "he often cast cold snap without follow up damages like auto attack or
-- forge spirit hit nearby. or even his ally creep wave". t=141 there: a Cold Snap on Weaver from about 950 away while he
-- was denying a creep, and no hit on her until t=191: 100 mana for one 28-damage freeze.
-- Cold Snap (npc_dota_hero_invoker.txt 2026-12-11, invoker_cold_snap; the datafeed, hero 74, agrees): a freeze on the
-- cast, then one more for each damage instance over damage_trigger 10, at most once per freeze_cooldown, for duration
-- (duration 3.0-6.2, freeze_cooldown 0.80-0.56, freeze_damage 28-92 by Quas level; freeze_duration 0.4). So a Cold Snap
-- pays by the hits that land on the target inside its duration.

-- The freeze itself has no Cold Snap modifier of its own (game 276 fix): the game files name only
-- modifier_invoker_cold_snap (abilities_english.txt 2026-12-11, DOTA_Tooltip_modifier_invoker_cold_snap; no
-- modifier_invoker_cold_snap_freeze anywhere), and game 276's modifier probe shows the frozen target with
-- modifier_stunned next to modifier_invoker_cold_snap ([SHy-HOLDSTILL] t=3022 earthshaker probe heroMods=...). The old
-- check read the missing name, so all 71 snap end lines of games 240-276 said freezes=0.
Rules.SNAP_FREEZE_MODIFIER = "modifier_stunned"
-- One think of the snap in flight: hasSnap (modifier_invoker_cold_snap on the target), stunned (modifier_stunned on
-- it), wasFrozen (the last think's answer). Returns frozen, and true when this think starts a new freeze (a rising
-- edge). A freeze lasts freeze_duration 0.4 and the next comes after freeze_cooldown 0.56-0.80, so every freeze is its
-- own edge at the bot's think rate. Another hero's stun inside the snap counts as one freeze too, and a long stun hides
-- the freezes under it: the count is close, not exact.
function Rules.SnapFreezeEdge(wasFrozen, hasSnap, stunned)
	local frozen = hasSnap == true and stunned == true
	return frozen, frozen and wasFrozen ~= true
end

-- The snap tracker's end (live game 314 fix). His think does not run while he is dead, so a snap cast just before his
-- death was read again only at his respawn: `snap act=end ... dur=34.6 ... why=gone` at t=1035 for a t=1000 cast (he
-- died at t=1005), while Cold Snap lasts at most 6.2 s (the duration row above). Games 300-310 had seven lines of
-- 49 s or more (the two checked, games 300 and 301, end on an Invoker respawn).
-- Seconds past the Cold Snap's duration (the generated table, his Quas level) the tracker still reads the target: one
-- think's lag for the debuff to read gone.
Rules.SNAP_END_SLACK = 0.3
-- A think further apart than this from the last one is a gap (he was dead, or another early return held his think).
Rules.SNAP_THINK_GAP = 1.0
-- A stun seen on for longer than freeze_duration plus this is not only a Cold Snap freeze (another hero's stun inside
-- the snap; two freezes merged by a missed think can read up to about 1 s too).
Rules.SNAP_FREEZE_SLACK = 0.25

-- True while the Cold Snap can still be on the target: within its duration (plus the slack) from startAt, the think
-- the debuff first read on (the cast order before that: the debuff lands after the walk, the turn and the cast point,
-- up to about 1 s later; games 306-314: 10 of 100 why=ended lines ran past duration + 0.3 from the order). Freezes and
-- the Urn read count only inside it.
function Rules.SnapInWindow(now, startAt, duration)
	return now - startAt <= (duration or 0) + Rules.SNAP_END_SLACK
end

-- Why the snap tracker ends this think, or nil to keep it. s = { now, at (the cast order), seenAt (the debuff's first
-- read, nil before), lastTick (the last think it read), duration, alive (the target is seen and alive), seen (the
-- debuff read on once), has (the debuff reads on now) }.
-- think-gap: his think came back after a gap past the snap's end, so the target read now says nothing about this snap.
function Rules.SnapEnd(s)
	local inWindow = Rules.SnapInWindow(s.now, s.seenAt or s.at, s.duration)
	if s.lastTick ~= nil and s.now - s.lastTick > Rules.SNAP_THINK_GAP and not inWindow then
		return "think-gap"
	end
	if not s.alive then
		return "gone"
	end
	if s.seen and not s.has then
		return "ended"
	end
	if not s.seen and s.now - s.at > 1.5 then
		return "no-debuff"
	end
	if not inWindow then
		return "timeout"
	end
	return nil
end

-- The snap's length for the end line: from the debuff's first read (startAt) to the last think it read on (0 when it
-- never did), never past its duration. Not the end think's time: after a gap that is his respawn.
function Rules.SnapDuration(startAt, lastHasAt, duration)
	local dur = (lastHasAt or startAt) - startAt
	if duration ~= nil and duration > 0 and dur > duration then
		return duration
	end
	return math.max(0, dur)
end

-- True when a freeze span, seen frozen from riseAt to lastFrozenAt, is longer than one freeze (freeze_duration 0.4).
function Rules.SnapLongStun(riseAt, lastFrozenAt, freezeDuration)
	return lastFrozenAt - riseAt > (freezeDuration or 0) + Rules.SNAP_FREEZE_SLACK
end

-- A lane Cold Snap needs at least this many freezes (the cast's own and two more), or a kill.
Rules.SNAP_MIN_PROCS = 3
-- Seconds the target cannot walk off at the start: the cast's freeze and the first hit's freeze (freeze_duration 0.4
-- each).
Rules.SNAP_HELD_SECS = 0.8
-- When he may step after the target, he closes this share of his own speed (he stops to attack).
Rules.SNAP_CHASE_SHARE = 0.6
-- A spirit that needs more than this many seconds to walk into its attack range is not counted.
Rules.SNAP_SPIRIT_WALK_SECS = 1
-- Each allied hero hitting the target counts for this many hits.
Rules.SNAP_ALLY_HITS = 2

-- The follow-up hits that land on the target inside the Cold Snap, and the freezes they make. s = {
--   duration, freezeCd                -- Cold Snap at his Quas level (the generated table)
--   dist, attackRange                 -- Invoker to the target, his attack range
--   windUp, interval, projectile      -- his attack point / attack speed, seconds per attack, projectile speed
--   targetSpeed, ownSpeed             -- move speeds
--   chase                             -- he may step after the target (HP, creeps, tower and hero counts, the caller)
--   noDrift                           -- the target is mid swing or facing him: he does not walk off
--   spirits                           -- { dist, ... }: his Forged Spirits' distances to the target
--   spiritRange, spiritMove, spiritRate, spiritPoint -- spirit attack range (Quas), move speed, attack rate and point
--   allies                            -- allied heroes attacking the target
--   creeps                            -- our melee creeps hitting him for more than damage_trigger
--   dots                              -- damage over time on him ticking each second (Urn, Spirit Vessel, Chaos Meteor burn)
-- }
-- Returns procs, own (his own hits), spiritHits, allyHits, creepHits (creeps and damage over time).
function Rules.SnapHits(s)
	local duration = s.duration or 0
	local drift = 0
	if not s.noDrift then
		drift = math.max(0, (s.targetSpeed or 0) - Rules.SNAP_CHASE_SHARE * (s.ownSpeed or 0) * (s.chase and 1 or 0))
	end
	local dist, range = s.dist or math.huge, s.attackRange or 0
	local windUp, interval = s.windUp or 0, s.interval or math.huge
	local own = 0
	for k = 1, 20 do
		local at = windUp + (k - 1) * interval
		local gap = dist + math.max(0, at - Rules.SNAP_HELD_SECS) * drift
		local land = at + (s.projectile and s.projectile > 0 and gap / s.projectile or 0)
		if land > duration or gap > range then
			break
		end
		own = k
	end
	local spiritHits = 0
	for _, spiritDist in ipairs(s.spirits or {}) do
		local walk = math.max(0, spiritDist - (s.spiritRange or 0)) / math.max(1, s.spiritMove or 1)
		if walk <= Rules.SNAP_SPIRIT_WALK_SECS and (s.spiritRate or 0) > 0 then
			spiritHits = spiritHits
				+ math.max(0, 1 + math.floor((duration - walk - (s.spiritPoint or 0)) / s.spiritRate))
		end
	end
	local allyHits = (s.allies or 0) * Rules.SNAP_ALLY_HITS
	local creepHits = ((s.creeps or 0) + (s.dots or 0)) * math.floor(duration)
	local followUps = own + spiritHits + allyHits + creepHits
	local cap = (s.freezeCd or 0) > 0 and math.floor(duration / s.freezeCd) or 0
	return 1 + math.min(followUps, cap), own, spiritHits, allyHits, creepHits
end

-- Forge Spirit opens a lane trade with the enemy hero this close (no spirit alive).
Rules.FORGE_OPEN_RANGE = 700
-- A lane Forge Spirit or Alacrity on a creep swing only at this mana share or more.
Rules.LANE_SWING_MANA = 0.7
-- Alacrity after a lane Cold Snap: his own hits counted in it, and Exort or Wex at this level.
Rules.ALACRITY_MIN_OWN_HITS = 2
Rules.ALACRITY_ORB_LEVEL = 3

-- Mana kept after a lane Cold Snap: a Ghost Walk's once Wex is trained, else a second Cold Snap's (the costs are the API's
-- GetManaCost reads: 175 and 100 in the game file). The file's old 280 made Forge Spirit + Cold Snap cost 455.
function Rules.SnapReserve(wexTrained, ghostWalkCost, coldSnapCost)
	if wexTrained then
		return ghostWalkCost or 0
	end
	return coldSnapCost or 0
end

-- A lane Cold Snap. s = { procs, kills (the freezes plus his own hits kill), mana, cost, reserve, lastHitting (a timed
-- last hit or deny is his), escape (the target is in an escape, or has one that may be ready), towerBlocked (hitting the
-- target draws an enemy tower) }. Returns go, why: lane | kill | lasthit | escape | tower | mana | no-followup.
function Rules.SnapCast(s)
	if s.lastHitting then
		return false, "lasthit"
	end
	if s.escape then
		return false, "escape"
	end
	if s.kills then
		return true, "kill"
	end
	if s.towerBlocked then
		return false, "tower"
	end
	if (s.mana or 0) - (s.cost or 0) < (s.reserve or 0) then
		return false, "mana"
	end
	if (s.procs or 0) < Rules.SNAP_MIN_PROCS then
		return false, "no-followup"
	end
	return true, "lane"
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

-- Spirit Vessel against healers (PR #593 round 4) -------------------------------------------------------------------
-- Maintainer, 2026-12-27 ("agree to both"): a mid Invoker upgrades his Urn of Shadows to Spirit Vessel right after
-- Bloodthorn, only when the enemy team has a hero that heals or regenerates a lot (bots/lib/data/healer_heroes.lua);
-- otherwise the Urn stays and is sold for the Refresher Orb's slot. Spirit Vessel (items.txt, 2026-12-11): Urn of
-- Shadows + Diadem + recipe 850, ItemCost 2725, bonus_all_stats 10, enemy_hp_drain 4 (% current HP per second),
-- restoration_reduction_enemy 70.

-- enemyNames: the enemy heroes' unit names ("" or nil: not picked yet). healers: unit name -> ability.
-- Returns the short names of the enemy healers, in draft order, and how many enemy names were known.
function Rules.VesselHealers(enemyNames, healers)
	local found, known = {}, 0
	for _, name in ipairs(enemyNames or {}) do
		if name ~= nil and name ~= "" then
			known = known + 1
			if (healers or {})[name] ~= nil then
				found[#found + 1] = (string.gsub(name, "^npc_dota_hero_", ""))
			end
		end
	end
	return found, known
end

-- A copy of the buy list with item_spirit_vessel right after item_bloodthorn. Returns the list and true, or the list
-- itself and false when it has no Bloodthorn or already has a Vessel.
function Rules.AddVessel(list)
	local at = nil
	for i, name in ipairs(list or {}) do
		if name == "item_spirit_vessel" then
			return list, false
		end
		if name == "item_bloodthorn" and at == nil then
			at = i
		end
	end
	if at == nil then
		return list, false
	end
	local out = {}
	for i, name in ipairs(list) do
		out[#out + 1] = name
		if i == at then
			out[#out + 1] = "item_spirit_vessel"
		end
	end
	return out, true
end

-- The Vessel's target once the Urn's attack rule took his target. s = { healer (the target is on the healer list),
-- snapped (it has Cold Snap on it), healers (how many other enemy heroes on the list are in range and castable) }.
-- Returns "target" or "healer" (the nearest such healer), and why: a target that heals keeps it, a Cold Snapped one
-- too (the Urn's Cold Snap chain, #592; unverified whether a tick re-triggers the freeze), else a healer in range comes
-- first.
function Rules.VesselTarget(s)
	if s.healer then
		return "target", "healer-target"
	end
	if s.snapped then
		return "target", "cold-snap"
	end
	if (s.healers or 0) > 0 then
		return "healer", "healer"
	end
	return "target", "target"
end

-- Idle orbs ---------------------------------------------------------------------------------------------------------

-- The three orbs he holds between casts, checked once a second (X.ConsiderPreInvoke). An orb press has no target, no
-- cast point and no cooldown (invoker_quas / _wex / _exort: AbilityCooldown 0, DOTA_ABILITY_BEHAVIOR_NO_TARGET |
-- IMMEDIATE, npc_dota_hero_invoker.txt 2026-12-11). Under 60% HP: Wex while retreating, else Quas (regen); otherwise
-- Wex while Wex is the higher orb (or Exort unlearned), else Exort.
-- s = { hp (share), retreating, q, w, e (orb levels, 0 = unlearned), quas, wex, exort (he holds at least one of that
-- orb), pending (an order is still waiting: an Invoke pushed this think must get its own orbs) }.
-- Returns "quas" / "wex" / "exort" (press it three times) or nil, and why.
-- The old chain (initial commit) flipped every second between three Wex and three Exort when Wex was the higher orb
-- (three Wex fell through to the Exort branch) and between Wex and Quas when retreating under 60%.
function Rules.IdleOrb(s)
	if s.pending then
		return nil, "pending"
	end
	local q, w, e = s.q or 0, s.w or 0, s.e or 0
	local want
	if (s.hp or 1) < 0.6 then
		if w > 0 and s.retreating then
			want = "wex"
		elseif q > 0 then
			want = "quas"
		end
	elseif w > 0 and (e == 0 or w >= e) then
		want = "wex"
	elseif e > 0 then
		want = "exort"
	end
	if want == nil then
		return nil, "none"
	end
	-- Already three of it: nothing to press.
	local other = false
	for _, orb in ipairs({ "quas", "wex", "exort" }) do
		if orb ~= want and s[orb] then
			other = true
		end
	end
	if not other then
		return nil, "held"
	end
	return want, (s.hp or 1) < 0.6 and "low-hp" or "level"
end

return Rules
