-- Pure team roam rules (no bot API calls), so tests/test_team_roam_rules.lua drives them with plain numbers (#165,
-- mode flip-flops). mode_team_roam_generic.lua and bots/lib/systems/last_hit_overlay.lua call them.
local Rules = {}

-- Team roam's cut on its own desire (adjustDesire): above 0.6 -> 0.5 while pushing, above 0.9 -> 0.72 in the laning
-- phase. The last-hit overlay uses the same cut, so a last hit still loses to the modes it lost to as a mode.
function Rules.AdjustDesire(desire, isPushing, inLaningPhase)
	if isPushing and desire > 0.6 then
		return 0.5
	end
	if inLaningPhase and desire > 0.9 then
		return 0.72
	end
	return desire
end

-- Help-core (ConsiderHelpWhenCoreIsTargeted): may it run while the bot is "going on someone" (attack, roam, team
-- roam, defend ally)? Not in another fight mode (it would pull the bot off its own target), but yes in team roam
-- itself: help-core's own mode. Game 188 (t=1326-1331, Sniper, Lion, Mars, CM; WK t=654, Mars t=809): team roam won
-- with help-core (raw 0.81, cut to 0.5 under the push cap, above push_tower_bot 0.41); once team roam ran, the
-- "going on someone" gate switched help-core off, its desire fell under the push, the push won back, and help-core
-- came back on the next think: 15 changes in 5 s, at 0 s dwell (67 push <> team_roam [SHy-FLIP] windows).
function Rules.HelpCoreAllowed(goingOnSomeone, inTeamRoam)
	return not goingOnSomeone or inTeamRoam == true
end

-- Help-core against the whole enemy group (#228, game 237 t=2742-2748): all five Radiant printed
-- `help-core-keep target=zuus` (0.83-0.85) at Dire's mid T1 while Io's own duel rule left the same fight
-- (`duel-leave why=fog-outnumbered allies=4 seen=4`); Puck, Techies and Io died at t=2746, Bloodseeker at t=2748, Dire
-- lost nobody. Help-core only compared the heroes in sight near the core (enemies > allies + 1 = skip), so one fewer
-- and five against five went on whatever the fight read. It now counts like the duel's fog count (#330's
-- fog_fight_rules.lua: SEEN_RADIUS / LASTSEEN_RADIUS 1500, LASTSEEN_SECONDS 8, VISIBLE_SECONDS 0.5; a parallel read
-- with main's API reads until #330 merges, without its cast sources). f:
--   ours     our heroes within HELP_CORE_ALLY_RADIUS of the target that are not retreating (the bot counted)
--   near     enemy heroes in sight within HELP_CORE_FOG_RADIUS of the target (the target counted)
--   missing  enemy heroes out of sight, last seen within HELP_CORE_FOG_RADIUS of the target in the last
--            HELP_CORE_FOG_SECONDS
--   stronger the fight read around the core (Fu.WeAreStronger)
-- Like DuelRules.Verdict's fog block: a lone target (no other enemy known near) has no verdict here, two or more
-- fewer is a skip whatever the read, one fewer or as many is a skip when the read is lost. Returns the why
-- ("fog-outnumbered" | "fog-loses") or nil to help. The radii and times are choices, not game data.
Rules.HELP_CORE_ALLY_RADIUS = 1200
Rules.HELP_CORE_FOG_RADIUS = 1500
Rules.HELP_CORE_FOG_SECONDS = 8
Rules.HELP_CORE_VISIBLE_SECONDS = 0.5
function Rules.HelpCoreFogSkipWhy(f)
	local foes = (f.near or 0) + (f.missing or 0)
	if foes <= 1 then
		return nil
	end
	local ours = f.ours or 1
	if ours < foes - 1 or ours == foes - 1 and not f.stronger then
		return "fog-outnumbered"
	end
	if ours == foes and not f.stronger then
		return "fog-loses"
	end
	return nil
end

-- The hunt's targets that still need team roam as a mode: an enemy hero or a courier (a chase). Every other hunt
-- target (lane creep, deny, neutral, tower, an ally to deny) is one hit on a unit next to the bot, done by the
-- overlay without a mode change. kind = HuntKind's word in mode_team_roam_generic.lua.
function Rules.HuntNeedsMode(kind)
	return kind == "hero" or kind == "courier"
end

-- How far a running hunt may drift before it stops: 1.5x the snipe's reach (attack range + 300), or 1.5x the distance
-- the hunt started at, whichever is longer (the hero hunt starts at up to 1600: a melee hero's 675 would end it on
-- its first think, the same self-off flip under another name).
function Rules.HuntKeepRange(attackRange, startDist)
	return math.max(1.5 * ((attackRange or 0) + 300), 1.5 * (startDist or 0))
end

-- A hunt that won team roam keeps the mode while team roam is active (the mode gate used to switch it off on its
-- first think, game 063: 71% of hunts). Why it stops, or nil to keep it:
--   valid       the hunt's target is alive, visible and attackable
--   dist        bot to target
--   keepRange   HuntKeepRange(attack range)
--   allies, enemies   heroes near the bot (team roam's alliesNear / enemiesNear)
-- HP is not here: the hunt's desire already scales down to 0 below 40% HP.
function Rules.HuntExitWhy(valid, dist, keepRange, allies, enemies)
	if not valid then
		return "lost"
	end
	if dist > keepRange then
		return "range"
	end
	if allies < enemies then
		return "outnumbered"
	end
	return nil
end

-- The last-hit overlay: a last hit (team roam's snipe, or a hunt on a creep) issued from the per-think hook while
-- the bot stays in its mode. Why it does not fire this think, or nil to fire. s:
--   desire, modeDesire   the overlay's desire (after AdjustDesire) and the active mode's desire: the overlay only
--                        fires where team roam would have won the mode
--   retreat, evasive     active mode is retreat (any desire) / evasive maneuvers (dodging)
--   invisible            invisible and not a hero that attacks out of it (Riki, PA, TA, Bounty Hunter)
--   charging             Spirit Breaker's Charge, or a hunting spell's [SHy-HUNT] trace is open (from the cast to
--                        its end line, up to HuntTrace.KILL_WINDOW after the reveal)
--   heroFight            attack / team roam is on an enemy hero in attack range: the hit belongs to the hero
--   channeling, busy     channeling / casting, using an ability or a queued order
--   valveMode            the active mode's Think is Valve's (ModeHoldable): it cannot be held, team roam should not
--                        have offered (the mode changed after its GetDesire)
--   creepAggro           enemy lane creeps are hitting the bot (CreepAggroOn): no hit held while they do
--   withdrawTower        farm's withdraw walks the bot home and the unit is inside an enemy tower's range (#12, game
--                        132 t=1762: Visage hit a flagbearer by Dire's mid T2 during the walk and died there, t=1769)
function Rules.OverlaySkipWhy(s)
	if s.retreat then
		return "retreat"
	end
	if s.evasive then
		return "evasive"
	end
	if s.invisible then
		return "invisible"
	end
	if s.charging then
		return "charging"
	end
	if s.heroFight then
		return "fight"
	end
	if s.channeling then
		return "channel"
	end
	if s.busy then
		return "busy"
	end
	if s.valveMode then
		return "valve"
	end
	if s.desire == nil or s.modeDesire == nil or s.desire <= s.modeDesire then
		return "mode"
	end
	-- After the mode check, like creep-aggro: a skip is only counted where the hit would have gone.
	if s.withdrawTower then
		return "withdraw-tower"
	end
	-- Last, so a creep-aggro skip is only counted where the hit would have gone.
	if s.creepAggro then
		return "creep-aggro"
	end
	return nil
end

-- Modes whose Think is ours (Lua) for every hero: the last-hit overlay can hold them while it owns a hit
-- (OhaCastGuard skips their Think). Item, side shop, roam, defend ally and evasive maneuvers are Valve's (no Think in
-- our files), and so is attack for the heroes not on Utils.BuggyHeroesDueToValveTooLazy. Lotus and wisdom shrine have
-- a Lua Think that does not call the guard. Names as RoamStats.ModeName.
-- #165 (games 306-318): the three defend modes have had our Think since #196 (mode_defend_tower_*_generic.lua, wrapped
-- as DEFEND_TOWER_*_Think, so OhaCastGuard skips it), one day after this list called defend Valve's. Left out here, a
-- snipe in defend still won team roam as a mode for one hit: team_roam:1.50(snipe) <> defend_tower_* 0.75 made ~210
-- [SHy-FLIP] steps in those games, with 460 `snipe-path path=mode mode=defend_tower_*` lines. tower_deny_rules.lua
-- already holds the defend modes.
local HOLDABLE_MODES = {
	laning = true,
	farm = true,
	push_tower_top = true,
	push_tower_mid = true,
	push_tower_bot = true,
	defend_tower_top = true,
	defend_tower_mid = true,
	defend_tower_bot = true,
	assemble = true,
	rune = true,
	secret_shop = true,
	ward = true,
	roshan = true,
	outpost = true,
	team_roam = true,
}
-- attackOverride: the bot runs our attack mode (mode_attack_generic.lua sets bot._ohaAttackOverride).
function Rules.ModeHoldable(modeName, attackOverride)
	if modeName == "attack" then
		return attackOverride == true
	end
	return HOLDABLE_MODES[modeName] == true
end

-- How team roam takes its snipe this think:
--   "overlay"  offer it to the last-hit overlay (the bot stays in its mode; the overlay holds the mode's Think)
--   "mode"     win team roam as a mode, as before #165: the active mode is Valve's and cannot be held from Lua, or
--              team roam already won the mode with the snipe (keep it until the creep is gone, no flip back)
--   "none"     no snipe: a hunting spell's trace is open, or attack / team roam is on an enemy hero in range
function Rules.SnipePath(holdable, heroFight, hunting, modeWinRunning)
	if heroFight or hunting then
		return "none"
	end
	if modeWinRunning then
		return "mode"
	end
	if holdable then
		return "overlay"
	end
	return "mode"
end

-- The overlay owns a hit from its first attack order on the unit; the mode Thinks are held meanwhile. Why it lets
-- go, or nil to keep holding. o (GameTime seconds):
--   now, since       now, and when the hold started
--   alive            the unit is alive
--   lastAttack       bot:GetLastAttackTime() now; ownAttack: the same when the hold started
--   windup           the bot's attack point in seconds (GetAttackPoint / GetAttackSpeed): the hit counts as released
--                    only once lastAttack + windup has passed, as it is not known whether GetLastAttackTime is the
--                    start of the attack or its release (special_units.lua's kiting assumes the same)
--   free             the active mode is retreat or evasive maneuvers: never held
--   creepAggro       enemy lane creeps are hitting the bot (CreepAggroOn): the mode's Think and the kite step get it back
-- HOLD_CAP ends a hold whose hit never comes (the unit walked off, an item or spell order replaced the attack).
local HOLD_CAP = 1.0
Rules.HOLD_CAP = HOLD_CAP
function Rules.OverlayHoldWhy(o)
	if not o.alive then
		return "dead"
	end
	if o.free then
		return "free"
	end
	if o.creepAggro then
		return "creep-aggro"
	end
	if o.lastAttack ~= nil and o.ownAttack ~= nil and o.lastAttack > o.ownAttack then
		if o.now >= o.lastAttack + (o.windup or 0) then
			return "hit"
		end
	end
	if o.now - o.since >= HOLD_CAP then
		return "cap"
	end
	return nil
end

-- Special units (wards, Weaver beetles, cogs, ...) when the enemy outnumbers us near the bot: never above retreat.
-- Game 063, 15:38: Zeus went from a hard retreat (4 enemies, no ally near) to team roam 0.96 on a special unit and
-- died 3.5s later. Returns the desire to use and whether it was cut.
--   retreatDesire   retreat's last desire (nil when unknown); exempt: the serpent ward escape (itself an escape)
function Rules.SpecialUnitCap(desire, allies, enemies, retreatDesire, exempt)
	if exempt or allies >= enemies or retreatDesire == nil or retreatDesire <= 0 then
		return desire, false
	end
	local cap = math.max(0, retreatDesire - 0.05)
	if desire > cap then
		return cap, true
	end
	return desire, false
end

-- Diagnostic (#410, game 126 t=2015): why the cap above did not cut a special unit that wins at SPECIAL_UNCUT_LOG_MIN or
-- more with an enemy hero near. Huskar (hp 0.03) died in team_roam/1.00 on a Techies land mine (a mine in attack range
-- is 1, at any HP) one frame after `special-unit-capped ... allies=2 enemies=3 retreat=0.98`; the same in games 265,
-- 283, 296 and 307 (team_roam/1.00 at death, a capped mine line 0-3 s before). The cap stays off in four cases, and the
-- logs do not tell which one won: "exempt" (serpent ward escape, nearly dead Tombstone), "retreat-unknown" (retreat's
-- desire older than 1 s), "retreat-zero" (retreat published 0, e.g. while hold_still.lua stands the bot still: game 265
-- Naga Siren, `[SHy-HOLDSTILL] why=rupture act=stand` at t=3650, died t=3651) and "even" (team roam counts as many of
-- ours: allies within 2200, enemies within 2000, and the desire beats retreat). nil: none of these (cut, or under
-- retreat). final: after the cap and team roam's own cut (adjustDesire); the rest as for SpecialUnitCap. Log only.
Rules.SPECIAL_UNCUT_LOG_MIN = 0.9
function Rules.SpecialUnitUncutWhy(final, allies, enemies, retreatDesire, exempt)
	if (final or 0) < Rules.SPECIAL_UNCUT_LOG_MIN or (enemies or 0) < 1 then
		return nil
	end
	if exempt then
		return "exempt"
	end
	if retreatDesire == nil then
		return "retreat-unknown"
	end
	if retreatDesire <= 0 then
		return "retreat-zero"
	end
	if allies >= enemies and final > retreatDesire then
		return "even"
	end
	return nil
end

-- An enemy ward (bot._specialUnitWhy == "ward": the deward pick or its fallback) in team roam (#165, game 276
-- 29:21-29:25): the ward's 0.95-1.25 used to skip the HP remap that every special unit under 0.95 gets, and the
-- outnumbered cap above let it through at 4 v 4, so Techies (hp 0.13-0.30, retreat 0.70) went retreat -> team roam
-- 1.15 on a Dire sentry and died; Io the same second. Now a ward is 0 while retreat wants WARD_RETREAT_OFF or more,
-- and otherwise always takes the HP remap (hp 0.1 -> 0, hp 0.8 and up -> the full desire). Returns the desire and
-- why it is 0 ("retreat" | "low-hp") or nil. retreatDesire: retreat's last desire (nil when unknown).
-- WARD_RETREAT_OFF is a choice (BOT_MODE_DESIRE_MODERATE), under the 0.70 Techies' retreat read at t=1761.
Rules.WARD_RETREAT_OFF = 0.5
Rules.WARD_HP_ZERO = 0.1
Rules.WARD_HP_FULL = 0.8
function Rules.WardDesire(desire, hp, retreatDesire)
	if retreatDesire ~= nil and retreatDesire >= Rules.WARD_RETREAT_OFF then
		return 0, "retreat"
	end
	local scale = ((hp or 0) - Rules.WARD_HP_ZERO) / (Rules.WARD_HP_FULL - Rules.WARD_HP_ZERO)
	scale = math.max(0, math.min(1, scale))
	local scaled = (desire or 0) * scale
	if scaled <= 0 then
		return 0, "low-hp"
	end
	return scaled, nil
end

-- Which special units the outnumbered cap above leaves alone, or nil to cap. specialWhy: bot._specialUnitWhy;
-- tombstonePriority: bot._tombstonePriority (#185 / PR #188); hp: the bot's HP ratio; hitsLeft: the Tombstone's hits
-- left (bot._tombstoneHitsLeft, nil when unknown).
--   "serpent-escape"  the serpent ward escape (itself an escape)
--   "tombstone"       a priority Tombstone TOMBSTONE_EXEMPT_HITS hits or fewer from dying, while the bot is above
--                     TOMBSTONE_EXEMPT_HP. Game 067: the cap cut a Tombstone's 0.98 to 0.12-0.65 and those were never
--                     hit. Game 068: an exemption by retreat's desire (under 0.5) flickered off after ~1s; a 2s hold
--                     followed, and game 069 37:39-37:49 showed it too wide: Axe stayed 4s on a full Tombstone (8 -> 5
--                     hits) with 3 allies vs 4 enemies and three of them died. Now only a nearly dead one.
Rules.TOMBSTONE_EXEMPT_HP = 0.4
Rules.TOMBSTONE_EXEMPT_HITS = 3
function Rules.SpecialUnitCapExempt(specialWhy, tombstonePriority, hp, hitsLeft)
	if specialWhy == "serpent-escape" then
		return "serpent-escape"
	end
	if
		tombstonePriority == true
		and (hp or 0) > Rules.TOMBSTONE_EXEMPT_HP
		and hitsLeft ~= nil
		and hitsLeft <= Rules.TOMBSTONE_EXEMPT_HITS
	then
		return "tombstone"
	end
	return nil
end

-- Help-core after a push window (#12, game 131 t=710-716: Lina's help-core at 0.50-0.77 took her back to Dire's
-- bottom T1 after `advantage-end why=respawn`, while Muerta retreated; she died 1v3 at t=727). While push.lua's
-- window-end withdraw walks this bot home (s.withdraw), help-core does not take it deeper into their half: only when
-- the target is no deeper than the bot (s.deeper false: not nearer their Ancient) or the core fights within
-- HELP_CORE_FIGHT_RADIUS of the bot (s.coreDist, s.coreFights: hit by or hitting an enemy hero) and the fight read wins
-- (s.stronger). Returns help, why: no-withdraw / not-deeper / core-wins, or enemy-half-after-window.
Rules.HELP_CORE_FIGHT_RADIUS = 1200
function Rules.HelpCoreAfterWindow(s)
	if not s.withdraw then
		return true, "no-withdraw"
	end
	if not s.deeper then
		return true, "not-deeper"
	end
	if (s.coreDist or math.huge) <= Rules.HELP_CORE_FIGHT_RADIUS and s.coreFights and s.stronger then
		return true, "core-wins"
	end
	return false, "enemy-half-after-window"
end

-- Courier hunt (#165, game 067: Vengeful Spirit walked to the top power-rune spot past a visible enemy courier). Before,
-- the hunt was off in the laning phase and only looked within attack range + 2x level + 20 (680 for an attack range of
-- 650 at level 5). In the laning phase it now looks within attack range + COURIER_LANE_EXTRA when no enemy hero is within
-- COURIER_LANE_SAFE of the courier. Why the bot leaves the courier, or nil to hunt it. c:
--   dist, attackRange, level   bot to courier, the bot's attack range (team roam's, +50) and level
--   laning, pushing            in the laning phase / pushing a tower
--   enemiesNearCourier         enemy heroes within COURIER_LANE_SAFE of the courier (used in the laning phase)
--   towerNearCourier           an enemy tower within COURIER_LANE_SAFE of the courier (used in the laning phase)
--   retreating, onRune, hp     retreat mode, holding a rune (rune mode within 400 of a rune spot), HP ratio
Rules.COURIER_LANE_EXTRA = 400
Rules.COURIER_LANE_SAFE = 800
function Rules.CourierRange(attackRange, level, laning)
	if laning then
		return attackRange + Rules.COURIER_LANE_EXTRA
	end
	return attackRange + level * 2 + 20
end
function Rules.CourierSkipWhy(c)
	if c.pushing then
		return "pushing"
	end
	if c.retreating then
		return "retreat"
	end
	if c.hp <= 0.3 then
		return "hp"
	end
	if c.onRune then
		return "rune"
	end
	if c.dist > Rules.CourierRange(c.attackRange, c.level, c.laning) then
		return "range"
	end
	if c.laning and c.enemiesNearCourier > 0 then
		return "enemies"
	end
	if c.laning and c.towerNearCourier then
		return "tower"
	end
	return nil
end

-- A new overlay hit (the overlay doesn't own this unit yet): why it isn't started, or nil to start it.
--   rule      the offer's rule ("snipe", "hunt-carry/lane", ...)
--   gap       distance to the unit minus the bot's attack range (the walk before the swing)
--   allyGaps  the same gap for each allied core hero within ALLY_FIRST_RADIUS of the unit
-- far: a hunt-* hit more than HUNT_GAP_MAX away. Game 067 review: hunt-* misses walked avg 453 in push modes, drops
--   590 (up to 1345), hits 72.
-- ally-first: a snipe the bot has to walk to while an allied core is closer to its swing. Games 063-067: 37 of 41
--   snipe misses in push modes had an allied hero within 700 of the creep (hits: 20 of 30); in farm, tries with an
--   ally went 11 hit / 19 miss against 261 / 24 alone. In range already (gap <= 0) it still swings.
-- laning-owns: a snipe the bot has to walk to while the laning mode runs its own last-hit order (laningOwns). Game 182:
--   6 of Wraith King's 12 laning walk-ins that never swung before 10:00 ended `walk-end why=overlay` when a snipe took
--   the bot to another creep (`overlay-hit rule=snipe ... gap=165..298`), and those snipes missed too
--   (`overlay-try result=miss`). The laning timing counts the walk, other hitters and the swing; the snipe has no walk
--   model. In range (gap <= 0) the snipe still swings.
-- laner (optional) = { laning (the laning mode is active), ranged (attack range above RANGED_LANER), backingOff (the
--   no-wave back-off walks it out of the enemy creeps' reach: bot._noWave of lane_no_wave.lua, #387) }.
-- no-wave-back: no snipe while the back-off runs (#71, game 186 8:19: Sniper's `no-wave-back wave=none` at t=493, then
--   `overlay-hit rule=snipe ... gap=-181` at t=494 put him back on the enemy wave; dead at t=499).
-- ranged-laner: no snipe at all for a ranged laner while LanerActive (the laning mode, or near its lane front in the
--   laning phase), in range too (#71, game 186: 6 of the 15 Sniper
--   orders before 10:00 that started more than 250 inside his range came right after an `overlay-hit rule=snipe`, gap
--   -181..-418: the snipe hits from wherever he stands, the laning last-hit picks keep him at the range edge). The
--   laning mode's own scan and timing take that creep.
Rules.HUNT_GAP_MAX = 300
Rules.ALLY_FIRST_RADIUS = 700
Rules.RANGED_LANER = 300
-- Whether the laner skips count this think (laner.laning). The laning mode, or any other mode (rune, team roam, ...)
-- in the laning phase while the bot is within LANER_FRONT_RADIUS of its lane front. Live game 187 at 1:20: Sniper in
-- the rune mode, still in his lane, took `overlay-hit rule=snipe ... mode=rune dist=132 gap=-419`.
Rules.LANER_FRONT_RADIUS = 1600
function Rules.LanerActive(laningMode, laningPhase, frontDist)
	if laningMode then
		return true
	end
	return laningPhase == true and frontDist ~= nil and frontDist <= Rules.LANER_FRONT_RADIUS
end
function Rules.NewHitSkipWhy(rule, gap, allyGaps, laningOwns, laner)
	if type(rule) == "string" and string.sub(rule, 1, 5) == "hunt-" and gap > Rules.HUNT_GAP_MAX then
		return "far"
	end
	if rule == "snipe" and laner ~= nil and laner.backingOff then
		return "no-wave-back"
	end
	if rule == "snipe" and laner ~= nil and laner.laning and laner.ranged then
		return "ranged-laner"
	end
	if rule == "snipe" and gap > 0 and laningOwns then
		return "laning-owns"
	end
	if rule == "snipe" and gap > 0 then
		for _, allyGap in ipairs(allyGaps or {}) do
			if allyGap < gap then
				return "ally-first"
			end
		end
	end
	return nil
end

-- Push modes (#400, maintainer 2026-12-07: "make bots wait for last hit only for early game when laning. when pushing
-- or defending, always hit enemy creeps or use skills to clear wave"). The overlay used to hold a pushing bot for a
-- last hit or a deny (game vs mudbot, build 499d4dd: t=614 Death Prophet held 1.1 s in push_tower_mid on a deny of our
-- own melee creep, t=618 a 1.3 s hold on a lane creep 297 away that missed). In a push mode it now starts only a hit
-- that lands now: an enemy unit already in attack range (gap <= 0) that our next hit kills. Anything else stays with
-- the push Think, which keeps hitting the wave (lowest-HP creep in range first, push.lua). Returns "push" and the
-- detail ("deny", "walk", "wait"), or nil. modeName as RoamStats.ModeName; killsNow is asked only when it matters
-- (a function, so the caller's damage read runs only for an in-range enemy unit).
Rules.PUSH_MODES = { push_tower_top = true, push_tower_mid = true, push_tower_bot = true }
function Rules.PushHitSkipWhy(modeName, deny, gap, killsNow)
	if not Rules.PUSH_MODES[modeName] then
		return nil
	end
	if deny then
		return "push", "deny"
	end
	if gap > 0 then
		return "push", "walk"
	end
	if not killsNow() then
		return "push", "wait"
	end
	return nil
end

-- Creep aggro (#165, game 078 14:30-14:51): Winter Wyvern farmed beside Radiant lane creeps; the overlay held her on
-- snipes (`overlay-try ... release=cap`, twice) while 2 creeps hit her, and the kite step was skipped
-- (`kite-skip why=overlay-owns`); she fell to 38% HP. While enemy lane creeps hit the bot, the overlay holds no hit and
-- team roam offers no snipe, so the active mode's Think and the kite step act. No "fight back" order: in lane, hitting
-- the creeps pushes the wave, and the laning mode's aggro tricks draw and drop aggro on purpose without the overlay.
-- Neutral creeps don't count: a bot farming a camp always has them on it, and its farm mode attacks them anyway.
--   attackers   enemy lane creeps whose attack target is the bot
--   loss        HP the bot lost in the last second while only creeps damaged it (no hero, no tower)
--   hp          the bot's current HP (not max: the lower it is, the sooner a creep's hits count)
-- "attackers": AGGRO_ATTACKERS or more on the bot; "damage": at least one, and loss would take more than
-- AGGRO_HP_SHARE of hp within AGGRO_HORIZON seconds. nil: no aggro.
Rules.AGGRO_ATTACKERS = 2
Rules.AGGRO_HP_SHARE = 0.15
Rules.AGGRO_HORIZON = 3
function Rules.CreepAggroWhy(attackers, loss, hp)
	if attackers >= Rules.AGGRO_ATTACKERS then
		return "attackers"
	end
	if attackers >= 1 and hp > 0 and loss * Rules.AGGRO_HORIZON > Rules.AGGRO_HP_SHARE * hp then
		return "damage"
	end
	return nil
end

-- The aggro stays on AGGRO_LATCH seconds after CreepAggroWhy last fired (lastAt), so a snipe doesn't pull the bot back
-- between two creep swings, in the middle of a kite step.
Rules.AGGRO_LATCH = 2
function Rules.CreepAggroOn(now, lastAt)
	return lastAt ~= nil and now - lastAt < Rules.AGGRO_LATCH
end

-- HP lost in the last LOSS_WINDOW seconds from samples { t, hp } (oldest first), the newest being now: the highest HP
-- in the window minus the HP now (0 when it rose). Samples older than the window are ignored.
Rules.LOSS_WINDOW = 1.0
function Rules.RecentLoss(samples, now)
	local last = samples[#samples]
	if last == nil then
		return 0
	end
	local top = last.hp
	for _, sample in ipairs(samples) do
		if now - sample.t <= Rules.LOSS_WINDOW and sample.hp > top then
			top = sample.hp
		end
	end
	return top - last.hp
end

return Rules
