-- Stand still under Bloodseeker's Rupture or inside an active Techies Minefield Sign area, when standing costs less
-- than moving (#510; maintainer, live game 1c4f294 at 42:00: "should have been standing still when possible like under
-- rupture, ofcourse unless when it is more dangerous when standing still like in a team fight or under tower attack").
-- Rules and game data: hold_still_rules.lua. Called once per think from ItemUsageThink (ability_item_usage_generic.lua).
--
-- A standing bot acts as if rooted (maintainer, game 227: "they could, just like being rooted. just make sure not to
-- cast skills that move the unit (charge, force staff, dawnbreaker 1st or 2nd skills, etc). they can TP when needed").
-- While it stands, bot._holdStill.untilAt is in the future and:
-- * OhaCastGuard (global_overrides.lua) skips every Lua mode Think, so no mode orders a move;
-- * the retreat GetDesire (mode_retreat_generic.lua) returns 0, because Valve's own retreat Think (we have none) would
--   walk the bot home and cannot be held;
-- * the walking steps of ItemUsageThink (kite, last-hit timing, deaggro, deflect walks, glyph / maze / snake walk-outs,
--   tower deny, the roam last hit) return at once (Rules.Standing at the top of each), so items and the hero's spells
--   run every think, and the idle nudge (HandleIdleBotState) waits;
-- * the cast guards (global_overrides.lua) ask X.CastBlocked: a cast that moves the caster (Rules.MOVES_CASTER, from the
--   game's ROOT_DISABLES flag) or would walk into cast range does not go out; teleports do (Rules.TELEPORTS); a Blink
--   Dagger may leave a no-escape stand when its jump costs less than standing (maintainer, 2026-12-31);
--   Action_AttackUnit asks X.AttackBlocked: an attack that would walk into attack range does not go out;
-- * this file stops the bot once (Action_ClearActions(true)), again only when it is seen moving, and attacks an enemy in
--   attack reach (heroes first; the range from both hulls' edges, Rules.AttackInReach) on a target change. Nothing is ordered while the bot casts or channels (a TP home), nor
--   CAST_GRACE seconds after a cast order (the turn before the cast point).
-- Valve's evasive-maneuvers mode can still move the bot (no hold reaches it): the end line counts the re-stops.
-- A Blink Dagger while the hold is on, standing or moving, asks X.JumpCheck (ability_item_usage_generic.lua): it stays
-- in the bag when its Rupture / minefield cost would leave the bot under the walk margin or is more than what the hold
-- chose (standing's threat, or the walk of a move). Live game a1bff8d at 45:13: the hold had turned to a move for Puck
-- (jump-probe act=move; most likely the walk out of a Blood Rite 388 away, reason not logged), the retreat Blink jumped
-- 1199 instead of that short walk and Rupture took 661 HP. In the hold's move window the cast guard prices every other
-- caster-moving cast the same way (X.CastBlocked: Force Staff / Pike pushes, leaps by their game-value distance or their
-- target's, Puck's Ethereal Jaunt by the distance to her flying Orb, which hero_puck.lua registers on her as
-- bot._castJumpDist), held when dearer than the walk; one whose distance is not known goes.
--
-- Cost: without an enemy Bloodseeker / Rubick / Techies, a field read per think. With one, one HasModifier per debuff
-- per think; with an enemy Techies also a 1 s enemy-unit scan for the sign (the probe and the fallback check). While
-- ruptured, also a position and an HP read per think (the jump probe). X.JumpCheck: one field read without a debuff;
-- with one, only when a Blink is about to go out, an enemy-hero list read at most once a second (the Rupture level).
--
-- Logs (on change only):
-- [SHy-HOLDSTILL] t= <hero> why=rupture|minefield act=stand|move
--   reason=cheaper|no-escape|tower|zone|danger|fight|grave|ending|cap left= enemies= hp= cost= threat= walk= mode= grave=
--   cost: walking the time left; walk: the walk the decision weighed (its debuff damage, the chasers' and the tower's
--   hits on the way; -1: none); walkHp: walk as a share of the bot's HP (a move needs it under 0.85, except
--   reason=grave); grave: Shallow Grave seconds left (-1: none; #375: a ruptured no-escape walks under it)
-- [SHy-HOLDSTILL] t= <hero> why= end stood= moved= hpLost= walkCost= restops= casts= hits= skips= acted=yes|no died=0|1
--   stood: seconds stood; moved: distance moved while standing (single-think jumps over JUMP, a TP, left out); hpLost:
--   HP lost while standing; walkCost: what walking at the bot's speed for the stood seconds would have cost
--   (Rules.MoveCost); casts: cast orders that went out (one per spell per CAST_COUNT_GAP); hits: attack orders that went
--   out (one per target per HIT_COUNT_GAP); skips: casts and attacks held back. died=1: the bot died standing. No think
--   runs while a bot is dead, so that line prints at the respawn (respawned=) and carries t= of its last think alive.
-- [SHy-HOLDSTILL] t= <hero> cast-skip why=moves|range spell=<name> (on a change of why or spell)
-- [SHy-HOLDSTILL] t= <hero> cast-skip why=jump-cost | cast-go why=rupture-escape|jump-cheap spell= cost= threat= hp= dist=
--   rule= alt= share= act= reason= (a priced jump held, a Blink let out of a no-escape stand, or a move-window jump that
--   costs less than the walk and goes), cast-free why=no-distance spell=
--   act= reason= (a move-window jump whose distance is not known); each on a change of what, spell or rule
-- [SHy-HOLDSTILL] t= <hero> probe sign=<dist> heroMods=<names> signMods=<names> (an enemy Minefield Sign within 1100,
--   or sign=-1 signMods=unseen: a "minefield" modifier on the hero and no sign found; at most PROBE_MAX lines per bot
--   per game, when the names change)
-- [SHy-HOLDSTILL] t= <hero> attack target=<name> hero=yes|no dist= range= reach= (the stand's attack order, on a change
--   of target; range: GetAttackRange(), reach: range plus both hull radii, Rules.AttackInReach)
-- [SHy-HOLDSTILL] t= <hero> jump-probe dist= hpBefore= hpJump= hpAfter= lost= ability= castAgo= act= secs= died=
--   (diagnostic: a ruptured bot moved more than JUMP in one think; t= is the jump, the line prints PROBE_WAIT later)
-- [SHy-HOLDSTILL] t= <hero> error=<message> (the first 3 tick errors)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/hold_still_rules")
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

local X = {}

local FACTS_GAP = 0.2 -- seconds between fact refreshes while a debuff is on
local SIGN_SCAN_GAP = 1.0 -- seconds between enemy Minefield Sign scans (enemy Techies only)
local PROBE_MAX = 3
local MOVING_SPEED = 40 -- velocity above this while standing: something moved the bot, stop it again
local RESTOP_GAP = 0.1
local ATTACK_RETRY = 1.0 -- seconds before an attack on the same target is ordered again
local CAST_GRACE = 0.4 -- seconds after a cast order with no stop or attack order (the turn before the cast point)
local JUMP = 300 -- a move above this between two thinks is a teleport, not a walk
local CAST_COUNT_GAP = 0.5
local HIT_COUNT_GAP = 1.0

local modeNames = nil
local function modeName(mode)
	if modeNames == nil then
		modeNames = {}
		for name, id in pairs(_G) do
			if
				type(name) == "string"
				and type(id) == "number"
				and string.sub(name, 1, 9) == "BOT_MODE_"
				and string.sub(name, 1, 16) ~= "BOT_MODE_DESIRE_"
			then
				modeNames[id] = string.lower(string.sub(name, 10))
			end
		end
	end
	return modeNames[mode] or tostring(mode)
end

local function heroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

-- The enemy lineup's debuff sources, once per bot (heroes are fixed after the draft).
local function sources(bot)
	local cached = bot._holdStillFoes
	if cached ~= nil then
		return cached
	end
	local names = {}
	local okT, players = pcall(GetTeamPlayers, GetOpposingTeam())
	if okT and type(players) == "table" then
		for _, pid in ipairs(players) do
			local okN, name = pcall(GetSelectedHeroName, pid)
			if okN and type(name) == "string" and name ~= "" then
				names[#names + 1] = name
			end
		end
	end
	if #names == 0 then
		return nil
	end
	local rupture, minefield = Rules.Sources(names)
	cached = { rupture = rupture, minefield = minefield }
	bot._holdStillFoes = cached
	return cached
end

local function modifierNames(unit, filter)
	local names = {}
	local okC, count = pcall(unit.NumModifiers, unit)
	if not okC or type(count) ~= "number" then
		return "?"
	end
	for i = 0, count - 1 do
		local okM, name = pcall(unit.GetModifierName, unit, i)
		if okM and type(name) == "string" and (filter == nil or string.find(name, filter, 1, true)) then
			names[#names + 1] = name
		end
	end
	return #names > 0 and table.concat(names, ",") or "none"
end

-- The probe line, at most PROBE_MAX per bot per game, when the names change. sign: the sign's distance (-1: the hero
-- has a minefield modifier but no enemy sign is in the list).
function X.Probe(bot, now, state, sign, heroMods, signMods)
	if state.probes >= PROBE_MAX then
		return
	end
	local key = heroMods .. "|" .. signMods
	if key == state.lastProbe then
		return
	end
	state.lastProbe = key
	state.probes = state.probes + 1
	pcall(
		print,
		string.format(
			"[SHy-HOLDSTILL] t=%.0f %s probe sign=%d heroMods=%s signMods=%s",
			now,
			heroName(bot),
			sign,
			heroMods,
			signMods
		)
	)
end

-- Enemy Minefield Sign within reach: the probe (which modifiers do the hero and the sign show?) and the fallback
-- check (the sign shows its active-minefield modifier and the bot stands in its aura). Returns true when the fallback
-- says the bot is in an active minefield; state.signDist is the nearest sign's distance (nil: none seen).
local function scanSign(bot, now)
	local state = bot._holdStillSign
	if state == nil then
		state = { at = -999, probes = 0, active = false }
		bot._holdStillSign = state
	end
	if now - state.at < SIGN_SCAN_GAP then
		return state.active
	end
	state.at = now
	state.active = false
	state.signDist = nil
	-- The hero's own modifiers with "minefield" in the name: logged even when the sign unit is never found.
	local heroMinefieldMods = modifierNames(bot, "minefield")
	local signFound = false
	local okU, units = pcall(GetUnitList, UNIT_LIST_ENEMIES)
	for _, unit in pairs(okU and type(units) == "table" and units or {}) do
		if unit ~= nil and not unit:IsNull() and unit:IsAlive() and unit:GetUnitName() == Rules.MINEFIELD_SIGN_UNIT then
			local dist = GetUnitToUnitDistance(bot, unit)
			if dist <= Rules.MINEFIELD_AURA_RADIUS + 100 then
				signFound = true
				if state.signDist == nil or dist < state.signDist then
					state.signDist = dist
				end
				if dist <= Rules.MINEFIELD_AURA_RADIUS and unit:HasModifier(Rules.MINEFIELD_SIGN_MODIFIER) then
					state.active = true
				end
				X.Probe(bot, now, state, math.floor(dist), modifierNames(bot, nil), modifierNames(unit, nil))
			end
		end
	end
	if not signFound and heroMinefieldMods ~= "none" then
		X.Probe(bot, now, state, -1, modifierNames(bot, nil), "unseen")
	end
	return state.active
end

-- An enemy tower that hits the bot (its attack target, or the bot was hit by a tower in the last 2 s: a tower hits every
-- 0.9 s, npc_units.txt AttackRate, plus the projectile's flight) with the bot
-- in its reach: true, its damage per second on the bot, and the walk out of its reach.
local function towerFacts(bot)
	local hit, dps, out = false, 0, 0
	local hitByTower = bot:WasRecentlyDamagedByTower(2.0)
	for _, tower in pairs(bot:GetNearbyTowers(1000, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			local reach = (tower:GetAttackRange() or 700) + tower:GetBoundingRadius() + bot:GetBoundingRadius()
			local dist = GetUnitToUnitDistance(bot, tower)
			local okA, towerTarget = pcall(tower.GetAttackTarget, tower)
			if dist <= reach + 50 and (hitByTower or (okA and towerTarget == bot)) then
				hit = true
				out = math.max(out, reach - dist + Rules.EXIT_PAD)
				local okD, damage = pcall(tower.GetEstimatedDamageToTarget, tower, true, bot, 1.0, DAMAGE_TYPE_PHYSICAL)
				if not okD or type(damage) ~= "number" or damage <= 0 then
					damage = (tower:GetAttackDamage() or 0) / math.max(0.5, tower:GetSecondsPerAttack() or 1) -- armour not counted
				end
				dps = math.max(dps, damage)
			end
		end
	end
	return hit, dps, out
end

-- An enemy ground effect on the bot (the minefield itself is not one: it is the reason to stand): true and the walk
-- out of it.
local function enemyZone(bot)
	local okZ, zones = pcall(GetAvoidanceZones)
	if not okZ or type(zones) ~= "table" then
		return false, 0
	end
	local team = bot:GetTeam()
	for _, zone in pairs(zones) do
		local reach = zone ~= nil and zone.location ~= nil and (zone.radius or 0) + bot:GetBoundingRadius() or 0
		local dist = zone ~= nil and zone.location ~= nil and GetUnitToLocationDistance(bot, zone.location) or nil
		if dist ~= nil and dist <= reach then
			local abilityName = ""
			if zone.ability ~= nil then
				local okN, name = pcall(zone.ability.GetName, zone.ability)
				abilityName = okN and tostring(name) or ""
			end
			-- Whose zone: the caster's team, else the player id, else (as the retreat's evasive log does, the API's
			-- fields are not verified) the ability name against our heroes' names; unknown counts as an enemy's.
			local enemy = nil
			local caster = zone.caster
			if caster ~= nil and caster.GetTeam ~= nil then
				local okT, casterTeam = pcall(caster.GetTeam, caster)
				if okT and casterTeam ~= nil then
					enemy = casterTeam ~= team
				end
			end
			local playerId = zone.playerid or zone.player
			if enemy == nil and type(playerId) == "number" and playerId >= 0 then
				enemy = GetTeamForPlayer(playerId) ~= team
			end
			if enemy == nil then
				enemy = true
				for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
					if Fu.IsValid(ally) then
						local short = string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")
						if string.sub(abilityName, 1, #short + 1) == short .. "_" then
							enemy = false
							break
						end
					end
				end
			end
			if enemy and not string.find(abilityName, "minefield", 1, true) then
				return true, reach - dist + Rules.EXIT_PAD
			end
		end
	end
	return false, 0
end

local function facts(bot, why, left)
	local enemies = {}
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, Rules.THREAT_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			enemies[#enemies + 1] = enemy
		end
	end
	local allies = 0
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, Rules.THREAT_RADIUS, false, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(ally) and not Fu.IsSuspiciousIllusion(ally) then
			allies = allies + 1
		end
	end
	local speed = bot:GetCurrentMovementSpeed()
	local magicResist = bot:GetMagicResist()
	local damage5s = Fu.GetTotalEstimatedDamageToTarget(enemies, bot)
	local towerHit, towerDps, towerOut = towerFacts(bot)
	local inZone, zoneOut = enemyZone(bot)
	local exitDist = nil
	local sign = bot._holdStillSign
	if why == "minefield" and sign ~= nil and type(sign.signDist) == "number" then
		exitDist = math.max(0, Rules.MINEFIELD_AURA_RADIUS - sign.signDist) + Rules.EXIT_PAD
	end
	-- #375: Shallow Grave left (Rules.GraveWalk); one HasModifier per fact refresh, under Rupture only.
	local graveLeft = nil
	if why == "rupture" and bot:HasModifier(Rules.GRAVE_MODIFIER) then
		graveLeft = Fu.GetModifierTime(bot, Rules.GRAVE_MODIFIER)
	end
	return {
		why = why,
		left = left,
		health = bot:GetHealth(),
		damage5s = damage5s,
		threat = Rules.Threat(damage5s, left),
		enemies = #enemies,
		allies = math.max(1, allies),
		recentlyHit = bot:WasRecentlyDamagedByAnyHero(1.5),
		towerHit = towerHit,
		towerDps = towerDps,
		towerOut = towerOut,
		inZone = inZone,
		zoneOut = zoneOut,
		exitDist = exitDist,
		cost = Rules.MoveCost(why, speed, left, magicResist),
		speed = speed,
		magicResist = magicResist,
		graveLeft = graveLeft,
	}
end

local function logDecision(bot, now, hold, s, walk)
	pcall(
		print,
		string.format(
			"[SHy-HOLDSTILL] t=%.0f %s why=%s act=%s reason=%s left=%.1f enemies=%d hp=%.2f cost=%d threat=%d walk=%d walkHp=%.2f mode=%s grave=%.1f",
			now,
			heroName(bot),
			hold.why,
			hold.act,
			hold.reason,
			s.left or 0,
			s.enemies or 0,
			Fu.GetHP(bot),
			math.floor(s.cost or 0),
			math.floor(s.threat or 0),
			walk ~= nil and math.floor(walk) or -1,
			walk ~= nil and walk / math.max(1, s.health or 1) or -1,
			modeName(bot:GetActiveMode()),
			type(s.graveLeft) == "number" and s.graveLeft or -1
		)
	)
end

-- Ends the stand (debuff gone, death, or a move decision): the end line, once per stand. at: the time the stand ended
-- (the last think alive after a death); died: the bot died standing; respawnedAt: the think that saw the death.
local function endStand(bot, at, hold, died, respawnedAt)
	if hold.standAt == nil then
		return
	end
	local stood = math.max(0, at - hold.standAt)
	local hpNow = (not died and bot:IsAlive()) and bot:GetHealth() or 0
	local casts, hits = hold.casts or 0, hold.hits or 0
	pcall(
		print,
		string.format(
			"[SHy-HOLDSTILL] t=%.0f %s why=%s end stood=%.1f moved=%d hpLost=%d walkCost=%d restops=%d casts=%d hits=%d skips=%d acted=%s died=%d%s",
			at,
			heroName(bot),
			hold.why,
			stood,
			math.floor(hold.moved or 0),
			math.floor(math.max(0, (hold.standHealth or 0) - hpNow)),
			math.floor(Rules.MoveCost(hold.why, hold.speed or 0, stood, hold.magicResist or 0)),
			hold.restops or 0,
			casts,
			hits,
			hold.skips or 0,
			(casts + hits) > 0 and "yes" or "no",
			died and 1 or 0,
			respawnedAt ~= nil and string.format(" respawned=%.0f", respawnedAt) or ""
		)
	)
	hold.standAt = nil
	hold.untilAt = nil
end

-- Is unit within the bot's attack reach (Rules.AttackInReach: the range from both hulls' edges)? Also its distance and
-- its hull radius.
local function inReach(bot, unit, range, ownRadius)
	local okB, radius = pcall(unit.GetBoundingRadius, unit)
	radius = okB and type(radius) == "number" and radius or 0
	local dist = GetUnitToUnitDistance(bot, unit)
	return Rules.AttackInReach(dist, range, ownRadius, radius), dist, radius
end

-- An enemy in attack reach (heroes first), or nil; also its distance and the reach to it. The game's attack range
-- counts both hulls (#510, live game 86ce16f at 11:53: Bloodseeker next to Earthshaker read out of a 150 centre-to-centre
-- range, so the stand hit a creep). The scan reaches REACH_SCAN_PAD past range + the bot's hull, room for the target's
-- hull; then each unit is checked with its own. Strict reach, no margin: an attack on a target at the edge would chase.
local REACH_SCAN_PAD = 100
local function attackTarget(bot)
	local range = bot:GetAttackRange() or 0
	local okO, ownRadius = pcall(bot.GetBoundingRadius, bot)
	ownRadius = okO and type(ownRadius) == "number" and ownRadius or 0
	local scan = math.min(1600, range + ownRadius + REACH_SCAN_PAD)
	local best, bestDist, bestReach = nil, nil, nil
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, scan, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and Fu.CanBeAttacked(enemy) then
			local reach, dist, radius = inReach(bot, enemy, range, ownRadius)
			if reach and (best == nil or enemy:GetHealth() < best:GetHealth()) then
				best, bestDist, bestReach = enemy, dist, range + ownRadius + radius
			end
		end
	end
	if best ~= nil then
		return best, bestDist, bestReach
	end
	for _, creep in pairs(bot:GetNearbyCreeps(scan, true) or {}) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
			local reach, dist, radius = inReach(bot, creep, range, ownRadius)
			if reach and (best == nil or creep:GetHealth() < best:GetHealth()) then
				best, bestDist, bestReach = creep, dist, range + ownRadius + radius
			end
		end
	end
	return best, bestDist, bestReach
end

-- The stand's attack line, on a change of target only (hold.loggedTarget: a re-stop clears hold.attackTarget, and game
-- 335 had 15 re-stops in one 6.8 s stand).
local function logAttack(bot, now, hold, target, dist, reach)
	if target == hold.loggedTarget then
		return
	end
	hold.loggedTarget = target
	local okN, name = pcall(target.GetUnitName, target)
	name = okN and type(name) == "string" and string.gsub(string.gsub(name, "npc_dota_hero_", ""), "npc_dota_", "")
		or "?"
	pcall(
		print,
		string.format(
			"[SHy-HOLDSTILL] t=%.0f %s attack target=%s hero=%s dist=%d range=%d reach=%d",
			now,
			heroName(bot),
			name,
			target:IsHero() and "yes" or "no",
			math.floor(dist or -1),
			math.floor(bot:GetAttackRange() or 0),
			math.floor(reach or 0)
		)
	)
end

-- The stand's orders for this think: stop once, stop again only when moving, attack in place on a target change.
local function standOrders(bot, now, hold)
	local location = bot:GetLocation()
	if hold.lastLoc ~= nil then
		local dx, dy = location.x - hold.lastLoc.x, location.y - hold.lastLoc.y
		local step = math.sqrt(dx * dx + dy * dy)
		-- A TP home (game 227: Pudge's moved=11460 in a 6.8 s stand) is no walk.
		if step <= JUMP then
			hold.moved = (hold.moved or 0) + step
		end
	end
	hold.lastLoc = location
	if bot:IsCastingAbility() or bot:IsChanneling() then
		return
	end
	-- A cast order just went out: the bot turns before its cast point, and a stop or an attack would replace it.
	if type(bot._lastCastAt) == "number" and now - bot._lastCastAt < CAST_GRACE then
		return
	end
	if not hold.stopped then
		hold.stopped = true
		hold.stopAt = now
		bot:Action_ClearActions(true)
	else
		local velocity = bot:GetVelocity()
		local speed = velocity ~= nil and math.sqrt(velocity.x * velocity.x + velocity.y * velocity.y) or 0
		if speed > MOVING_SPEED and now - (hold.stopAt or -999) >= RESTOP_GAP then
			hold.stopAt = now
			hold.restops = (hold.restops or 0) + 1
			hold.attackTarget = nil
			bot:Action_ClearActions(true)
			return
		end
	end
	local target, dist, reach = attackTarget(bot)
	if target == nil then
		return
	end
	if target ~= hold.attackTarget or now - (hold.attackAt or -999) >= ATTACK_RETRY then
		if bot:GetAttackTarget() ~= target then
			hold.attackTarget = target
			hold.attackAt = now
			logAttack(bot, now, hold, target, dist, reach)
			bot:Action_AttackUnit(target, true)
		end
	end
end

-- Diagnostic (#510, live game 86ce16f at 40:40: does Rupture damage an instant move, such as Puck's Ethereal Jaunt?).
-- While the bot is ruptured, standing or not, its position and HP are kept every think; a step over JUMP in one think
-- (a blink, a jaunt, a TP) is noted, and PROBE_WAIT seconds later (or when the Rupture ends or the bot dies) one line
-- prints: hpBefore (the think before the jump), hpJump (the think that saw it) and hpAfter. A second jump inside the
-- wait is left out. ability: the last cast order and its age (castAgo; "-": none in PROBE_CAST_AGE seconds).
local PROBE_WAIT = 0.5
local PROBE_CAST_AGE = 5
local function flushJump(bot, now, hold, hpAfter, died)
	local jump = hold.jump
	if jump == nil then
		return
	end
	hold.jump = nil
	pcall(
		print,
		string.format(
			"[SHy-HOLDSTILL] t=%.0f %s jump-probe dist=%d hpBefore=%d hpJump=%d hpAfter=%d lost=%d ability=%s castAgo=%.1f act=%s secs=%.1f died=%d",
			jump.at,
			heroName(bot),
			math.floor(jump.dist),
			math.floor(jump.hpBefore or -1),
			math.floor(jump.hpJump or -1),
			math.floor(hpAfter or -1),
			math.floor((jump.hpBefore or 0) - (hpAfter or 0)),
			jump.ability,
			jump.castAgo,
			jump.act or "-",
			math.max(0, now - jump.at),
			died and 1 or 0
		)
	)
end

-- The jump line when the Rupture ends: a think gap over a second means the bot was dead in between (no think runs
-- then; the HP now is the respawn's), so it prints died=1 at the last think alive.
local function endJump(bot, now, hold)
	if hold.jump == nil then
		return
	end
	if now - (hold.seenAt or now) > 1 then
		flushJump(bot, hold.seenAt, hold, 0, true)
	else
		flushJump(bot, now, hold, bot:GetHealth(), false)
	end
end

local function jumpProbe(bot, now, hold)
	local location, health = bot:GetLocation(), bot:GetHealth()
	if hold.jump ~= nil and now - hold.jump.at >= PROBE_WAIT then
		flushJump(bot, now, hold, health, false)
	end
	local last = hold.probeLoc
	if last ~= nil and hold.jump == nil then
		local dx, dy = location.x - last.x, location.y - last.y
		local step = math.sqrt(dx * dx + dy * dy)
		if step > JUMP then
			local ability, castAgo = "-", -1
			local cast, castAt = bot._lastCastAbility, bot._lastCastAt
			if cast ~= nil and type(castAt) == "number" and now - castAt <= PROBE_CAST_AGE then
				local okN, name = pcall(cast.GetName, cast)
				ability = okN and type(name) == "string" and name or "?"
				castAgo = now - castAt
			end
			hold.jump = {
				at = now,
				dist = step,
				hpBefore = hold.probeHp,
				hpJump = health,
				ability = ability,
				castAgo = castAgo,
				act = hold.act,
			}
		end
	end
	hold.probeLoc, hold.probeHp = location, health
end

local function deathCount(bot)
	local okP, pid = pcall(bot.GetPlayerID, bot)
	if not okP or type(pid) ~= "number" then
		return nil
	end
	local okD, deaths = pcall(GetHeroDeaths, pid)
	return okD and type(deaths) == "number" and deaths or nil
end

local function tick(bot)
	if bot == nil then
		return
	end
	local hold = bot._holdStill
	-- No think runs while the bot is dead: a death during the stand shows at the first think after it (a higher death
	-- count), and the end line carries t= of the last think alive.
	if hold ~= nil and hold.standAt ~= nil and hold.deaths ~= nil then
		local deaths = deathCount(bot)
		if deaths ~= nil and deaths > hold.deaths then
			endStand(bot, hold.seenAt or hold.standAt, hold, true, DotaTime())
			flushJump(bot, hold.seenAt or hold.standAt, hold, 0, true)
			bot._holdStill = nil
			Rules.STANDERS[bot] = nil
			hold = nil
		end
	end
	if not bot:IsAlive() then
		if hold ~= nil then
			if hold.standAt ~= nil then
				endStand(bot, hold.seenAt or DotaTime(), hold, true)
			end
			flushJump(bot, hold.seenAt or DotaTime(), hold, 0, true)
			bot._holdStill = nil
			Rules.STANDERS[bot] = nil
		end
		return
	end
	local foes = bot._holdStillFoes or sources(bot)
	if foes == nil or not (foes.rupture or foes.minefield) then
		return
	end
	local now = DotaTime()
	local why = nil
	if foes.rupture and bot:HasModifier(Rules.RUPTURE_MODIFIER) then
		why = "rupture"
	elseif foes.minefield then
		local signActive = scanSign(bot, now)
		if bot:HasModifier(Rules.MINEFIELD_HERO_MODIFIER) or signActive then
			why = "minefield"
		end
	end
	if why == nil then
		if hold ~= nil then
			endStand(bot, now, hold)
			endJump(bot, now, hold)
			bot._holdStill = nil
			Rules.STANDERS[bot] = nil
		end
		return
	end
	if hold == nil or hold.why ~= why then
		if hold ~= nil then
			endStand(bot, now, hold)
			endJump(bot, now, hold)
		end
		hold = { why = why, startAt = now }
		bot._holdStill = hold
	end
	hold.seenAt = now
	-- The jump probe: every think while ruptured, standing or not, before the fact refresh gate (a position and an HP
	-- read).
	if why == "rupture" then
		jumpProbe(bot, now, hold)
	end
	if now - (hold.factsAt or -999) >= FACTS_GAP then
		hold.factsAt = now
		local left
		if why == "rupture" then
			left = Fu.GetModifierTime(bot, Rules.RUPTURE_MODIFIER)
			if Rules.Refreshed(hold.lastLeft, left) then
				hold.startAt = now
			end
		else
			left = Rules.MinefieldLeft(Fu.GetModifierTime(bot, Rules.MINEFIELD_HERO_MODIFIER), hold.startAt, now)
		end
		hold.lastLeft = left
		local s = facts(bot, why, left)
		s.channelling = bot:IsCastingAbility() or bot:IsChanneling()
		local act, reason, walk = Rules.Decide(s)
		if act ~= nil and now - hold.startAt > Rules.MaxStand(why) then
			act, reason, walk = "move", "cap", nil
		end
		if act ~= nil then
			local settled = Rules.Settle(hold.act, hold.actAt, act, now, hold.reason, reason)
			if settled ~= act then
				act, reason = settled, hold.reason
			end
			if act ~= hold.act or reason ~= hold.reason then
				if act ~= hold.act then
					hold.actAt = now
				end
				hold.act, hold.reason = act, reason
				logDecision(bot, now, hold, s, walk)
			end
			-- What the hold weighed, for a Blink's cost (X.JumpCheck): standing's threat, and the walk of a move.
			-- Standing's cost: the enemy heroes' threat, and the tower's hits for the time left while it hits the bot.
			hold.standCost = s.threat + (s.towerHit and (s.towerDps or 0) * (s.left or 0) or 0)
			hold.health = s.health
			hold.walkCost = act == "move" and walk or nil
			if act == "stand" and hold.standAt == nil then
				hold.standAt, hold.standHealth = now, bot:GetHealth()
				hold.speed, hold.magicResist = s.speed, s.magicResist
				hold.moved, hold.restops, hold.lastLoc, hold.stopped = 0, 0, nil, false
				hold.casts, hold.hits, hold.skips = 0, 0, 0
				hold.deaths = deathCount(bot)
			elseif act == "move" then
				endStand(bot, now, hold)
			end
		end
	end
	if hold.act == "stand" and hold.standAt ~= nil then
		hold.untilAt = now + 0.5
		Rules.STANDERS[bot] = true
		standOrders(bot, now, hold)
	else
		hold.untilAt = nil
		Rules.STANDERS[bot] = nil
	end
end

-- The tick runs under pcall in ItemUsageThink, which would hide an error: the first ERROR_MAX print here.
local ERROR_MAX = 3
local errors = 0
function X.Tick(bot)
	local ok, err = pcall(tick, bot)
	if not ok and errors < ERROR_MAX then
		errors = errors + 1
		local okName, name = pcall(heroName, bot)
		pcall(
			print,
			string.format(
				"[SHy-HOLDSTILL] t=%.0f %s error=%s",
				DotaTime(),
				okName and name or "?",
				(string.gsub(tostring(err), "\n", " | "))
			)
		)
	end
end

-- Is the bot standing still now (Rules.Standing; OhaCastGuard, the idle nudge and the retreat GetDesire read
-- bot._holdStill themselves)?
function X.Holding(bot, now)
	return Rules.Standing(bot, now)
end

local function standingHold(unit)
	local hold = unit ~= nil and unit._holdStill or nil
	if hold ~= nil and hold.untilAt ~= nil and DotaTime() < hold.untilAt then
		return hold
	end
	return nil
end

local function logSkip(unit, hold, why, name)
	hold.skips = (hold.skips or 0) + 1
	local key = why .. "|" .. name
	if key == hold.lastSkip then
		return
	end
	hold.lastSkip = key
	pcall(
		print,
		string.format("[SHy-HOLDSTILL] t=%.0f %s cast-skip why=%s spell=%s", DotaTime(), heroName(unit), why, name)
	)
end

-- A jump's line, on a change of what, spell or rule: cast-skip why=jump-cost (priced and held), cast-go why=rupture-escape
-- (a Blink let out of a no-escape stand), cast-go why=jump-cheap (a priced move-window cast that goes), cast-free
-- why=no-distance (a move-window cast whose distance is not known).
local function logJump(unit, hold, what, name, price)
	local key = what .. "|" .. name .. "|" .. tostring(price ~= nil and price.rule or "-")
	if key == hold.lastJumpLog then
		return
	end
	hold.lastJumpLog = key
	local text
	if price == nil then
		text = string.format("%s spell=%s act=%s reason=%s", what, name, hold.act or "-", hold.reason or "-")
	else
		text = string.format(
			"%s spell=%s cost=%d threat=%d hp=%d dist=%d rule=%s alt=%d share=%.2f act=%s reason=%s",
			what,
			name,
			math.floor(price.cost),
			math.floor(price.threat),
			math.floor(price.hp),
			math.floor(price.dist),
			price.rule or "-",
			math.floor(price.alt),
			price.share,
			price.act,
			price.reason
		)
	end
	pcall(print, string.format("[SHy-HOLDSTILL] t=%.0f %s %s", DotaTime(), heroName(unit), text))
end

-- How far a caster-moving cast takes the caster (Rules.CastJumpDist): the target's distance (to the cast range for a
-- point), else a game value: an item's push (items.txt push_length on self, Hurricane Pike's enemy_length on an
-- enemy), or a no-target leap's distance (Rules.JUMP_KEYS at the ability's level). nil: not known.
-- A jump whose length only the hero file knows is read from the unit's own registry, unit._castJumpDist[name] =
-- function(unit) -> distance or nil (headless game 347, t=2681: Puck's Ethereal Jaunt goes to her flying Illusory Orb,
-- and it went out unpriced, cast-free why=no-distance, then jump-probe dist=529 lost=754 died=1). hero_puck.lua
-- registers it; this file requires no hero file. nil (no Orb in flight) falls back to the game values.
local function registeredDist(unit, name)
	local registry = unit._castJumpDist
	local distFn = type(registry) == "table" and registry[name] or nil
	if type(distFn) ~= "function" then
		return nil
	end
	local okD, dist = pcall(distFn, unit)
	return okD and type(dist) == "number" and dist or nil
end
local function jumpDist(unit, ability, name, target, kind, onSelf, onEnemy)
	local targetDist = nil
	if kind == "entity" and not onSelf and target ~= nil then
		targetDist = GetUnitToUnitDistance(unit, target)
	elseif kind == "location" and target ~= nil then
		targetDist = GetUnitToLocationDistance(unit, target)
	elseif kind == "tree" and target ~= nil then
		local okL, treeLoc = pcall(GetTreeLocation, target)
		if okL and treeLoc ~= nil then
			targetDist = GetUnitToLocationDistance(unit, treeLoc)
		end
	end
	local fixed = registeredDist(unit, name)
	local item = GameValues.Item[name]
	if fixed == nil and item ~= nil then
		fixed = (onEnemy and item.enemy_length) or (onSelf and item.push_length) or nil
	elseif fixed == nil and kind == "none" then
		local okL, level = pcall(ability.GetLevel, ability)
		level = okL and type(level) == "number" and level > 0 and level or nil
		for _, key in ipairs(Rules.JUMP_KEYS) do
			fixed = GameValues.Get(name, key, level)
			if type(fixed) == "number" then
				break
			end
		end
	end
	local okR, castRange = pcall(ability.GetCastRange, ability)
	return Rules.CastJumpDist(kind, targetDist, okR and castRange or nil, fixed), targetDist
end

-- A cast order while the bot is ruptured or in a minefield (the cast guards in global_overrides.lua, before the order
-- goes out). kind: "none", "entity", "location" or "tree". Returns true when it must not go out. Teleports always go out.
-- * Standing: a cast that moves the caster (Rules.CastMoves) or whose target is past the cast range (the bot would walk)
--   is held. Except (maintainer, 2026-12-31) a Blink Dagger out of a no-escape stand whose jump costs less than standing
--   and leaves 15% HP (Rules.StandLetsOut, X.JumpPrice).
-- * The hold's move window (act=move: out of a tower's reach or a ground effect, a fight, the debuff ending): a cast
--   that moves the caster is priced like a Blink (X.JumpPrice at jumpDist) and held when it costs more than the hold's
--   choice or leaves the bot under the walk margin; one whose distance is not known goes (cast-free why=no-distance).
function X.CastBlocked(unit, ability, target, kind)
	local hold = unit ~= nil and unit._holdStill or nil
	if hold == nil or ability == nil then
		return false
	end
	local okN, name = pcall(ability.GetName, ability)
	name = okN and type(name) == "string" and name or "?"
	if Rules.IsTeleport(name) then
		return false
	end
	local standing = standingHold(unit) ~= nil
	local onSelf = kind == "entity" and target == unit
	local onEnemy = false
	if kind == "entity" and not onSelf and target ~= nil then
		local okT, team = pcall(target.GetTeam, target)
		onEnemy = okT and team ~= nil and team ~= unit:GetTeam()
	end
	local moves = Rules.CastMoves(name, onSelf, onEnemy)
	if not standing then
		if not moves then
			return false
		end
		local dist = jumpDist(unit, ability, name, target, kind, onSelf, onEnemy)
		local price = dist ~= nil and X.JumpPrice(unit, dist) or nil
		if price == nil then
			logJump(unit, hold, "cast-free why=no-distance", name, nil)
			return false
		end
		if price.rule ~= nil then
			hold.skips = (hold.skips or 0) + 1
			logJump(unit, hold, "cast-skip why=jump-cost", name, price)
			return true
		end
		logJump(unit, hold, "cast-go why=jump-cheap", name, price)
		return false
	end
	if moves then
		if Rules.StandLetsOut(name, hold.reason) then
			local dist = jumpDist(unit, ability, name, target, kind, onSelf, onEnemy)
			local price = dist ~= nil and X.JumpPrice(unit, dist) or nil
			if price ~= nil and price.rule == nil then
				logJump(unit, hold, "cast-go why=rupture-escape", name, price)
				return false
			end
			hold.skips = (hold.skips or 0) + 1
			if price ~= nil then
				logJump(unit, hold, "cast-skip why=jump-cost", name, price)
			end
			return true
		end
		logSkip(unit, hold, "moves", name)
		return true
	end
	local _, dist = jumpDist(unit, ability, name, target, kind, onSelf, onEnemy)
	if dist ~= nil then
		local okR, castRange = pcall(ability.GetCastRange, ability)
		if okR and Rules.OutOfRange(dist, castRange) then
			logSkip(unit, hold, "range", name)
			return true
		end
	end
	return false
end

-- A cast order that goes out while the bot stands (the cast guards, right before the engine call): counted for the end
-- line's casts=, once per spell per CAST_COUNT_GAP.
function X.CastSent(unit, ability)
	local hold = standingHold(unit)
	if hold == nil or ability == nil then
		return
	end
	local okN, name = pcall(ability.GetName, ability)
	name = okN and type(name) == "string" and name or "?"
	local now = DotaTime()
	if name ~= hold.lastCastName or now - (hold.lastCastCountAt or -999) >= CAST_COUNT_GAP then
		hold.casts = (hold.casts or 0) + 1
		hold.lastCastName, hold.lastCastCountAt = name, now
	end
end

-- An attack order while the bot stands (Action_AttackUnit in global_overrides.lua). Returns true when the target is
-- out of attack range (the bot would walk to it).
function X.AttackBlocked(unit, target)
	local hold = standingHold(unit)
	if hold == nil or target == nil then
		return false
	end
	local dist = GetUnitToUnitDistance(unit, target)
	local okB, targetRadius = pcall(target.GetBoundingRadius, target)
	if Rules.AttackOutOfRange(dist, unit:GetAttackRange(), unit:GetBoundingRadius(), okB and targetRadius or 0) then
		logSkip(unit, hold, "range", "attack")
		return true
	end
	local now = DotaTime()
	if target ~= hold.lastHitTarget or now - (hold.lastHitAt or -999) >= HIT_COUNT_GAP then
		hold.hits = (hold.hits or 0) + 1
		hold.lastHitTarget, hold.lastHitAt = target, now
	end
	return false
end

-- Rupture's share of the distance (Rules.RuptureShare) for the highest Rupture level among the visible enemy heroes that
-- have one (Bloodseeker, a Rubick's steal), else the highest level's. Read again at most once a second per bot.
local SHARE_GAP = 1.0
local function ruptureShare(bot, now)
	local cached = bot._holdStillShare
	if cached ~= nil and now - cached.at < SHARE_GAP then
		return cached.share
	end
	local level = 0
	local okL, enemies = pcall(GetUnitList, UNIT_LIST_ENEMY_HEROES)
	for _, enemy in pairs(okL and type(enemies) == "table" and enemies or {}) do
		local okA, rupture = pcall(function()
			local name = enemy:GetUnitName()
			if name ~= "npc_dota_hero_bloodseeker" and name ~= "npc_dota_hero_rubick" then
				return nil
			end
			return enemy:GetAbilityByName("bloodseeker_rupture")
		end)
		if okA and rupture ~= nil then
			local okV, value = pcall(rupture.GetLevel, rupture)
			if okV and type(value) == "number" and value > level then
				level = value
			end
		end
	end
	local pct = level > 0 and GameValues.Value("bloodseeker_rupture", "movement_damage_pct", level) or nil
	local share = Rules.RuptureShare(pct)
	bot._holdStillShare = { at = now, share = share }
	return share
end

-- The price of a jump of `dist` units under the bot's debuff, whatever the verdict: why, rule (nil: it may go), cost, hp,
-- dist, alt (the cost of the hold's choice), threat (standing's cost), share, act. nil without a debuff hold.
function X.JumpPrice(bot, dist)
	local hold = bot ~= nil and bot._holdStill or nil
	if hold == nil or type(dist) ~= "number" or hold.why == nil then
		return nil
	end
	local share = hold.why == "rupture" and ruptureShare(bot, DotaTime()) or nil
	local cost = Rules.JumpCost(hold.why, dist, share, hold.magicResist or bot:GetMagicResist())
	local health = bot:GetHealth()
	local rule = Rules.JumpSkip({
		cost = cost,
		health = health,
		act = hold.act,
		standCost = hold.standCost,
		walkCost = hold.walkCost,
	})
	local alt = (hold.act == "move" and type(hold.walkCost) == "number") and hold.walkCost or (hold.standCost or 0)
	return {
		why = hold.why,
		rule = rule,
		cost = cost,
		hp = health,
		dist = dist,
		alt = alt,
		threat = hold.standCost or 0,
		share = share or 0,
		act = hold.act or "-",
		reason = hold.reason or "-",
	}
end

-- A Blink (or another move skill the caller checks) to `point` while the bot is ruptured or in a minefield (#510). nil
-- when nothing holds it: no debuff on the bot (one field read), or the jump costs less than what the hold chose.
-- Else a table: why (rupture | minefield), rule (Rules.JumpSkip: hp | stand | walk), cost, hp, dist, alt (the cost of the
-- hold's choice), share, act. The hold's own facts (threat, walk) are those of its last refresh (FACTS_GAP).
function X.JumpCheck(bot, point)
	if bot == nil or bot._holdStill == nil or point == nil then
		return nil
	end
	local price = X.JumpPrice(bot, GetUnitToLocationDistance(bot, point))
	if price == nil or price.rule == nil then
		return nil
	end
	return price
end

return X
