-- Shared bot system: pure rules that keep an even game moving (#12, no bot API calls, tested with plain numbers in
-- tests/test_tempo_rules.lua). Maintainer, 2026-11-25 (game 084): "the bot farms too long is the most users reported
-- and boring". The callers: bots/lib/systems/push.lua (lane-front gate), bots/mode_retreat_generic.lua (early-game
-- anti-dive), bots/lib/systems/roshan_window.lua (Roshan in the respawn window), bots/lib/systems/deep_tower.lua
-- (early-game deep tower), bots/ability_item_usage_generic.lua (lane / farm TP away from a fight).
local TempoRules = {}

-- Lane-front push gate. Before: 2+ enemy heroes within 2200 of the lane front cancelled every push on that lane,
-- whatever our numbers (game 084, 43:52-43:59: Leshrac, Weaver and Ringmaster dropped a push on 2 enemies; 15
-- `push-gate lane=2 why=lane-front-enemies` from 40:00). Now it blocks only when they outnumber us there:
--   enemies  enemy heroes seen within 2200 of the lane front
--   allies   our heroes within 2200 of it, plus ours in that lane's push mode within 4000 (walking in)
--   aliveUs / aliveThem  heroes alive on each side
-- Blocks when enemies >= 2 and enemies >= allies + 1, or when we have fewer alive. Equal numbers keep pushing: the
-- same line the strength push ends a window on (StrengthRules.EndWhy "outnumbered": enemies > allies), so both push
-- systems agree; the defenders' tower is why a 3v2 stays blocked. Returns blocked, why ("outnumbered" / "fewer-alive"
-- when blocked, "outnumber" when 2+ enemies are there and we keep pushing, nil with under 2 enemies).
TempoRules.LANE_FRONT_MIN_ENEMIES = 2
TempoRules.ALIVE_LEAD = 2
function TempoRules.LaneFrontBlocks(enemies, allies, aliveUs, aliveThem)
	enemies, allies = enemies or 0, allies or 0
	if enemies < TempoRules.LANE_FRONT_MIN_ENEMIES then
		return false, nil
	end
	if (aliveUs or 0) < (aliveThem or 0) then
		return true, "fewer-alive"
	end
	if enemies >= allies + 1 then
		-- Game 098, 52:28-54:31 (t=3148-3271): both Dire T4s fell at 51:39-52:02 and Radiant, 5 alive against 2-3
		-- with the Aegis, logged `push-gate why=lane-front-enemies gate=outnumbered lane=2 enemies=2 allies=1
		-- alive=5/2`: allies count only ours already at the front or in the mid push mode, which this gate keeps
		-- them out of. The Ancient fell 149s after the second T4. With ALIVE_LEAD more of us alive the gate lets
		-- the push gather.
		if (aliveUs or 0) >= (aliveThem or 0) + TempoRules.ALIVE_LEAD then
			return false, "alive-lead"
		end
		return true, "outnumbered"
	end
	return false, "outnumber"
end

-- Early-game anti-dive (mode_retreat_generic.lua, before 12:00). A dive into an enemy tower's range is let through
-- when the target dies to our ~3s damage (killable) or is under 25% HP while the tower is busy (lowTarget). Game 084,
-- 1:21-1:34: Underlord chased a 5% Spirit Bear under Dire's top T2 with the T1 up, was shot to 7% and died on the
-- way home. Maintainer, 2026-11-25: "there was ally (tusk) and chasing bear is plausible. just dont dive t2 early
-- game, the damage is too big". So the exceptions stay for a tier-1 tower only; tier 2+ always stops the dive.
-- tier: 1-4 (nil when unknown: treated as tier 1, the old rule). Returns allowed, why.
function TempoRules.EarlyDiveAllowed(tier, killable, lowTarget)
	if (tier or 1) >= 2 then
		return false, "tower-tier2"
	end
	if killable then
		return true, "killable"
	end
	if lowTarget then
		return true, "low-target"
	end
	return false, "tower"
end

-- A tower's tier from its unit name (npc_dota_goodguys_tower2_top, npc_dota_badguys_tower4): 1-4, nil if none.
function TempoRules.TowerTier(unitName)
	local tier = type(unitName) == "string" and unitName:match("tower(%d)") or nil
	return tier ~= nil and tonumber(tier) or nil
end

-- Early-game deep tower (#12, game 087 0:26-0:31): Puck, Largo and a third Radiant hero harassed Marci from past
-- Dire's mid T1 into the mid T2's range (`[SHy-HARASS] t=26 puck hit target=marci`), and the T2 shot Puck from 0.82
-- to 0.06 HP in 3.5s. The laning harass only knew the lane's T1, and the anti-dive above never saw the T2: a T2 is
-- invulnerable while its T1 stands, and Fu.IsValidBuilding (so every tower list the checks read) skips invulnerable
-- units. In the early game (Fu.IsEarlyGame: before 12:00, 7:00 in Turbo) no harass, last hit or dive inside a tier-2+
-- enemy tower's range: its attack range (700 when unknown, the fallback the other tower checks use) plus
-- DEEP_TOWER_SLACK, the margin of the anti-dive's tower test. A tier-1 tower keeps its own rules.
-- tier: 1-4 (nil: not a tower, never blocks); dist: from the tower to the spot; early: Fu.IsEarlyGame().
TempoRules.DEEP_TOWER_SLACK = 200
function TempoRules.DeepTowerBlocks(tier, dist, range, early)
	if not early or tier == nil or tier < 2 or dist == nil then
		return false
	end
	return dist < (range or 700) + TempoRules.DEEP_TOWER_SLACK
end

-- Lane / farm TP away from a fight (#12, game 087 11:42-11:50): Zeus TP'd from mid to his bot lane at full HP with
-- an enemy and an ally next to him (`tpscroll why=出去发育 ... foes=1 allies=1`), and Lion and Puck ganked the
-- maintainer there. The laning TP and the farm TP from the fountain wait while a visible enemy hero is within 1600 of
-- the bot or of an allied hero within 1600 of it (enemies), or enemy heroes hit our tower within 1600 of the bot
-- (towerHit). Returns blocked.
TempoRules.TP_DANGER_RADIUS = 1600
function TempoRules.LaneTpBlocked(enemies, towerHit)
	return (enemies or 0) >= 1 or towerHit == true
end

-- The push TP's desire floor (#388, live game 131, second-opinion review): Huskar spent his TP on the top T2 at t=2251
-- in a push mode at 0.21 (`push-gate lane=1 why=alone-join desire=0.21`), the plain push left over because his mid
-- defence was refused (0.00), while the mid T2 fell. The push TP needed only BOT_MODE_DESIRE_LOW (0.175 at runtime,
-- docs/BOT_API_RUNTIME.md). In game 130 the alone-join push desires were 0.40-0.86 for most bots (175 of 196 lines at
-- 0.3 or more; avg 0.55), and Visage's 0.16 at t=776 was followed by a push TP at t=777. A push under PUSH_TP_MIN_DESIRE
-- is a mode that won by default, not a push worth a TP: the bot walks. A choice from those numbers, not game data.
TempoRules.PUSH_TP_MIN_DESIRE = 0.3
function TempoRules.PushTpLow(desire)
	return (desire or 0) < TempoRules.PUSH_TP_MIN_DESIRE
end

-- Roshan respawn window. Roshan respawns 8-11 minutes after his death (turbo: half; the commonly cited respawn time,
-- as in human_order_rules.lua ROSHAN_MIN_RESPAWN, not read from game data). Fu.IsRoshanAlive answers "alive" only
-- after 11 minutes or once one of our units sees him; nobody looked (game 084: killed 35:04, the first Dire call at
-- 49:12, desire 0.30).
TempoRules.ROSH_MIN_RESPAWN = 8 * 60
TempoRules.ROSH_MAX_RESPAWN = 11 * 60
-- Phase of the respawn: "never" (no kill yet), "dead" (surely dead), "window" (may be up), "up" (surely up).
function TempoRules.RoshanPhase(sinceKill, turbo)
	if sinceKill == nil then
		return "never"
	end
	local scale = turbo and 0.5 or 1
	if sinceKill < TempoRules.ROSH_MIN_RESPAWN * scale then
		return "dead"
	end
	if sinceKill < TempoRules.ROSH_MAX_RESPAWN * scale then
		return "window"
	end
	return "up"
end

-- A peek trip: someone walks to see the pit (or wards it) while Roshan may be up and nobody has seen him, at most one
-- trip every PEEK_INTERVAL seconds. p = { phase, seen (Roshan seen alive since the kill), pitVisible (our team sees
-- the pit now: a ward or a hero there), tripActive, lastTripEnd, now, siege (nil, or why the team is busy at the enemy
-- base: "strength", "advantage" or "their-hg"; or at our own: "our-base") }. Returns due, why.
-- No peek during a siege (#12, game 087 35:27: Ringmaster, pos 1, was sent 7251 away from the Dire base push and the
-- trip timed out after 44s).
TempoRules.PEEK_INTERVAL = 60
function TempoRules.PeekDue(p)
	if p.phase ~= "window" then
		return false, "phase-" .. tostring(p.phase)
	end
	if p.siege ~= nil then
		return false, "siege-" .. tostring(p.siege)
	end
	if p.seen then
		return false, "seen"
	end
	if p.tripActive then
		return false, "trip-active"
	end
	if p.pitVisible then
		return false, "pit-visible"
	end
	if (p.now or 0) - (p.lastTripEnd or -math.huge) < TempoRules.PEEK_INTERVAL then
		return false, "interval"
	end
	return true, "due"
end

-- Our own base before the peek (#388, game 251 39:46-40:17): Io went to look with three allies dead and eight creeps on
-- the bottom high ground that nobody was assigned to, kept the Roshan desire over the lone pick and died alone. While a
-- peek runs the bot is left out of the base assignment, so the open entrance stays open. baseWhy: the split defence's
-- read of our base entrances (defend_split_rules.lua BaseCovered: "open" one under creeps with nobody assigned,
-- "heroes" enemy heroes at one, "covered", "no-rim"). Returns "our-base", else nil. Over games 240-251, 5 of 70 peeks
-- began with an entrance short of defenders.
function TempoRules.PeekHomeWhy(baseWhy)
	if baseWhy == "open" or baseWhy == "heroes" then
		return "our-base"
	end
	return nil
end

-- Who peeks: candidates = list of { id, support (bool), dist (to the pit), ok (alive bot, HP 60%+, not hit by a
-- hero, not defending or at Roshan) }. The nearest healthy support, else the nearest healthy bot. Returns the
-- candidate or nil.
function TempoRules.PickPeeker(candidates)
	local bestSupport, bestAny = nil, nil
	for _, c in ipairs(candidates or {}) do
		if c.ok then
			if c.support and (bestSupport == nil or c.dist < bestSupport.dist) then
				bestSupport = c
			end
			if bestAny == nil or c.dist < bestAny.dist then
				bestAny = c
			end
		end
	end
	return bestSupport or bestAny
end

-- The team's Roshan window call: Roshan up (seen, or past the longest respawn), the late game, all of us alive, nothing
-- to defend and no lead push running (the game is even: a team that leads pushes with the strength push instead).
-- c = { roshAlive, now, aliveUs, teamSize, aliveThem, defendDesire, defendPing, baseThreat, leadPush, active (the
-- call is already on) }. A running call keeps going with 4+ alive and at least their number (one death in the pit
-- fight doesn't drop it). Returns ok, why.
TempoRules.CALL_TIME = 30 * 60
TempoRules.CALL_DEFEND = 0.4
function TempoRules.RoshanCallOk(c)
	if not c.roshAlive then
		return false, "rosh-dead"
	end
	if (c.now or 0) < TempoRules.CALL_TIME then
		return false, "early"
	end
	if c.baseThreat then
		return false, "base"
	end
	if c.defendPing or (c.defendDesire or 0) >= TempoRules.CALL_DEFEND then
		return false, "defend"
	end
	if c.leadPush then
		return false, "lead-push"
	end
	local aliveUs, aliveThem = c.aliveUs or 0, c.aliveThem or 0
	if c.active then
		if aliveUs < 4 or aliveUs < aliveThem then
			return false, "alive"
		end
	elseif aliveUs < (c.teamSize or 5) then
		return false, "alive"
	end
	return true, "ok"
end
-- A call that hasn't killed Roshan after CALL_MAX seconds gives up for CALL_BLOCK seconds.
TempoRules.CALL_MAX = 150
TempoRules.CALL_BLOCK = 180

-- Base towers before barracks once the enemy can't defend (game 096, 30:30-30:57: four Dire heroes dead, `alive=5/1`,
-- the Radiant bots hit the bottom melee and ranged barracks, touched a T4 for 6s and went back to the barracks; the
-- T4s stood until 36:37). The push target cost (push.lua getBuildingCost) put barracks at 0-0.1 and the base towers
-- and Ancient at 1.8, whatever the enemy count. Now with BASE_FIRST_ALIVE or fewer enemy heroes alive the base towers
-- and the Ancient cost BASE_FIRST_COST, under the barracks: the game ends while the defenders are dead. A T4 is only
-- picked once it can be attacked (a T3 down); the Ancient once both T4s are down. -0.6 beats a locked barracks (the
-- 0.25 switch margin) up to about 1000 farther away.
-- Game 099 (40:25, `alive=5/2`, three Dire heroes dead for 35s more): the bots left a T4 630-990 away for the top melee
-- barracks 1700 away, and the T4 stood at 744 HP when Dire respawned. So two alive (three or more dead) counts too: a
-- 5v2 at the T4 is a won fight, and the barracks do not end the game.
-- Not for a hurt hero (hp under BASE_FIRST_HP, #324's window keeps him on the push at 20%+): the T4 shoots him, the
-- barracks don't, so he keeps the usual order. Not when we are not more alive than them (a 2v2 is no wipe).
-- hp and alliesAlive may be nil (not checked).
TempoRules.BASE_FIRST_ALIVE = 2
TempoRules.BASE_FIRST_COST = -0.6
TempoRules.BASE_FIRST_HP = 0.4
-- fits: TempoRules.BaseFirstFits's answer (nil: not checked); false keeps the usual order (barracks first).
function TempoRules.BaseTowerCost(normalCost, enemiesAlive, hp, alliesAlive, fits)
	if enemiesAlive == nil or enemiesAlive > TempoRules.BASE_FIRST_ALIVE then
		return normalCost
	end
	if fits == false then
		return normalCost
	end
	if hp ~= nil and hp < TempoRules.BASE_FIRST_HP then
		return normalCost
	end
	if alliesAlive ~= nil and alliesAlive <= enemiesAlive then
		return normalCost
	end
	return TempoRules.BASE_FIRST_COST
end

-- Base-first only when the window lets it end in a building that matters (#316, game 100 35:21-36:08): with four
-- Dire heroes dead (`alive=1`) the bots left `badguys_melee_rax_top`, hit from t=2098 to 2106, for a T4 at t=2121;
-- the T4 read `hp=1299 dmg5s=1011` at 2157, the window ended at 2168 with both T4s standing, and the barracks stood
-- 7 more minutes. The Ancient needs both T4s, so one T4 taken in a window gains nothing a barracks would not.
--   hpLeft     HP of the base-first targets left: the alive T4s and the Ancient (#501), or the Ancient once both are
--              down
--   dmg5s      the team's damage to the T4s over 5s: measured while a T4 has been hit for 5s, otherwise the heroes'
--              estimate (TempoRules.HeroBuildingDmg5s) (nil or 0: none)
--   windowLeft seconds until the next enemy hero respawns (KillWindow.WindowLeft; nil: none dead)
--   barracksHit an enemy barracks has taken hits (HP under its maximum)
-- Returns fits (true: base-first may go on), the seconds needed (nil when not measured) and why:
-- fits | short (the window is too short) | unmeasured / no-window (no damage read or no window: base-first only while
-- no barracks has taken hits, so a hit barracks is kept).
-- BASE_FIRST_WALK: seconds for the walk between the two T4s and onto the first one (about 1000 apart; a choice, not
-- game data).
-- BASE_FIRST_MARGIN (#335, game 101 18:29): the time needed must fit in three quarters of the window, not all of it.
-- At t=1109 `need=11-14 window=16` went, then the read fell to `need=25` two seconds later and neither T4 fell; a
-- respawned hero, a Glyph or a hero who stops to fight eats the rest of the window. A choice, not game data.
-- raw (#335, game 102 t=1574-1575): the estimate took the heroes' raw attack because the T4 read no damage after its
-- armor (src=estimate-raw: `dmg5s=3433` one second, `953` the next with the same hpLeft). That read is unknown, never
-- "fits": false, why "raw" (the usual order, barracks first), and not the unmeasured rule, which goes base-first when no
-- barracks is hit (t=1594).
TempoRules.BASE_FIRST_WALK = 6
TempoRules.BASE_FIRST_MARGIN = 0.75
-- Backdoor protection on the T4s (#501, live game 5282e6b 60:14): with no enemy creep within `radius` for
-- `activation_time` seconds a base building regenerates `regen_rate` HP per second (npc_abilities.txt
-- `backdoor_protection_in_base`: radius 900, regen_rate 90, activation_time 15; npc_units.txt gives it to the T3s,
-- the T4s and the Ancient). Whether it also cuts the damage taken is unverified (the ability lists no such value), so
-- the estimate may still err high. The check read `need=19 window=41 dmg5s=1964 hpLeft=5200` with no Radiant creep at
-- the T4s, and the group took 1201 HP off them in 19s.
TempoRules.BACKDOOR_RADIUS = 900
TempoRules.BACKDOOR_REGEN = 90
TempoRules.BACKDOOR_ACTIVATION = 15
-- Is a T4's backdoor protection off? creepsNow: our lane creeps within BACKDOOR_RADIUS of it now; secondsSinceCreep:
-- since one was last seen there (nil: never). It stays off for BACKDOOR_ACTIVATION seconds after the last creep, so a
-- wave that dies does not flip the answer at once.
function TempoRules.BackdoorOff(creepsNow, secondsSinceCreep)
	if (creepsNow or 0) > 0 then
		return true
	end
	return secondsSinceCreep ~= nil and secondsSinceCreep < TempoRules.BACKDOOR_ACTIVATION
end

-- Seconds the team needs for the live T4s and then the Ancient, the walk left out (#501). towers: one entry per live
-- T4, { hp = its HP, covered = TempoRules.BackdoorOff }; ancientHp: the Ancient's HP; dps: the team's damage per
-- second; measured: dps is the T4s' measured HP loss, which already has the regen in it. A T4 with its protection on
-- takes BACKDOOR_REGEN less per second while it is hit (the T4s are hit one after the other). The Ancient's own
-- protection is left out (#501 asks for the T4s). Returns nil when there is no damage or a T4's regen is not below the
-- team's damage (it never falls).
function TempoRules.BaseFallSeconds(towers, ancientHp, dps, measured)
	if dps == nil or dps <= 0 then
		return nil
	end
	local seconds = 0
	for _, tower in ipairs(towers or {}) do
		local rate = dps
		if not measured and not tower.covered then
			rate = dps - TempoRules.BACKDOOR_REGEN
		end
		if rate <= 0 then
			return nil
		end
		seconds = seconds + (tower.hp or 0) / rate
	end
	return seconds + (ancientHp or 0) / dps
end

-- base (#501; nil: not checked, the answers above). The maintainer's rule (live game 5282e6b 60:30: "i'd prefer go to
-- barracks first than t4. mega creep will help the team push the lane and the team can focus other lane or that lane
-- easier"): barracks first; a T4 first only when the window can end the game (both T4s and the Ancient: hpLeft then
-- holds all three) with our creeps at a T4, or when no enemy barracks stands.
--   towers / ancientHp / measured  TempoRules.BaseFallSeconds's input
--   covered           live T4s with their protection off (TempoRules.BackdoorOff)
--   barracksStanding  an enemy barracks is alive
-- New why values: backdoor (a barracks stands and no live T4 has our creeps near: each regenerates) and no-end (a
-- barracks stands and no damage read or no window shows the game ending; unmeasured and no-window keep their old
-- answers only when no barracks stands). short also covers a T4 that regenerates as fast as the team hits it (need
-- nil).
function TempoRules.BaseFirstFits(hpLeft, dmg5s, windowLeft, barracksHit, raw, base)
	if (hpLeft or 0) <= 0 then
		return true, 0, "fits"
	end
	if raw then
		return false, nil, "raw"
	end
	local standing = base ~= nil and base.barracksStanding == true
	if standing and #(base.towers or {}) > 0 and (base.covered or 0) <= 0 then
		return false, nil, "backdoor"
	end
	if dmg5s == nil or dmg5s <= 0 then
		if standing then
			return false, nil, "no-end"
		end
		return not barracksHit, nil, "unmeasured"
	end
	local need
	if base ~= nil then
		local seconds = TempoRules.BaseFallSeconds(base.towers, base.ancientHp, dmg5s / 5, base.measured)
		if seconds == nil then
			return false, nil, "short"
		end
		need = seconds + TempoRules.BASE_FIRST_WALK
	else
		need = hpLeft / (dmg5s / 5) + TempoRules.BASE_FIRST_WALK
	end
	if windowLeft == nil then
		if standing then
			return false, need, "no-end"
		end
		return not barracksHit, need, "no-window"
	end
	if need <= TempoRules.BASE_FIRST_MARGIN * windowLeft then
		return true, need, "fits"
	end
	return false, need, "short"
end

-- What a base-first window may hit (#335, game 103 31:50-32:14): base-first fit (`need=23 window=36`) and the window's
-- target became `badguys_tower4` (#87's window-target why=base-first), but its T4 filter lets through any barracks below
-- full HP, so Lina and Death Prophet hit `badguys_melee_rax_top` for 20s and only Lina touched the T4. While the
-- window's target came from base-first: a T4, the Ancient, or a barracks under BASE_FIRST_RAX_HP (one the group nearly
-- has). name: the building's unit name; hpRatio its HP / max HP. Read by #87's push.lua (Push.T4WindowAllowsUnit) when
-- both PRs are in the build. Returns allowed and why: t4 | fort | rax-low | base-first (skipped).
-- BASE_FIRST_RAX_HP: a choice, not game data (a 30% barracks falls in a few seconds to the group at it).
TempoRules.BASE_FIRST_RAX_HP = 0.3
function TempoRules.BaseFirstWindowAllows(name, hpRatio)
	if type(name) ~= "string" then
		return false, "base-first"
	end
	if string.find(name, "tower4", 1, true) ~= nil then
		return true, "t4"
	end
	if string.find(name, "_fort", 1, true) ~= nil then
		return true, "fort"
	end
	if string.find(name, "rax", 1, true) ~= nil and (hpRatio or 1) < TempoRules.BASE_FIRST_RAX_HP then
		return true, "rax-low"
	end
	return false, "base-first"
end

-- The team's damage to a T4 over 5s while no T4 is being hit (#335, game 101 18:29): the read then came from the mid
-- barracks (`dmg5s=3265`, spells and creeps on a barracks), and the T4s took far less once the bots got there.
-- hits: one entry per allied hero near the enemy base, { damage = one attack on the T4 after its armor (the engine's
-- GetActualIncomingDamage), secondsPerAttack = GetSecondsPerAttack() }. Right-clicks only: spells and creeps are left
-- out, so the estimate errs low. Returns the HP the T4 would lose in 5s (0: nobody near).
function TempoRules.HeroBuildingDmg5s(hits)
	local perSecond = 0
	for _, hit in ipairs(hits or {}) do
		if (hit.damage or 0) > 0 then
			perSecond = perSecond + hit.damage / math.max(0.1, hit.secondsPerAttack or 1)
		end
	end
	return perSecond * 5
end

-- Which damage read the base-first check uses (#335). The measured T4 HP loss only while the team really hits a T4:
-- at least BASE_MEASURE_HITTERS allies, and half of the heroes near the base, have had a T4 (or the Ancient) as their
-- attack target for BASE_MEASURE_SECONDS. Otherwise the heroes' estimate: creeps chipping a T4 while the team hits a
-- barracks (game 101 t=1835-1912: the T4s lost about 13 HP/s with no base-first target) would read as a slow team.
--   measured   the T4s' HP loss over the last 5s;  hitters / hittersFor  allies attacking a T4 now / for how long
--   heroesNear allies near the enemy base;  estimate  TempoRules.HeroBuildingDmg5s
-- Returns dmg5s and the source: measured | estimate.
TempoRules.BASE_MEASURE_HITTERS = 2
TempoRules.BASE_MEASURE_SECONDS = 5
function TempoRules.BaseDamageSource(measured, hitters, hittersFor, heroesNear, estimate)
	local enough = math.max(TempoRules.BASE_MEASURE_HITTERS, math.ceil((heroesNear or 0) / 2))
	if (hitters or 0) >= enough and (hittersFor or 0) >= TempoRules.BASE_MEASURE_SECONDS and (measured or 0) > 0 then
		return measured, "measured"
	end
	return estimate or 0, "estimate"
end

-- The fillers (npc_dota_<team>_fillers, the small base buildings) come after every tower, barracks and the Ancient,
-- and never while a T4 stands (#316, game 099 t=2688-2717: with the last T4 Glyphed or 2549 away, the push cost a
-- filler 663 away at 2.12 and the T4 at 2.25, and Death Prophet hit the fillers for 12s while the T4 stood; the
-- fillers' default cost was 2, the T4's 1.8, and the distance term flipped them). FILLER_COST is above the Ancient's
-- worst case (1.8 + 0.35 * 2600 / 2000 + the target-location term), so a filler is only picked when no other building
-- is in range. t4Standing: either enemy T4 alive, attackable or not (a Glyphed T4 can't be attacked for a few seconds
-- and must not hand the push to the fillers). Returns math.huge (never) while one stands.
TempoRules.FILLER_COST = 5
function TempoRules.FillerCost(t4Standing)
	if t4Standing then
		return math.huge
	end
	return TempoRules.FILLER_COST
end

return TempoRules
