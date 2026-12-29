-- Laning: step up to a dying creep (#386 item 2, maintainer live game 122). A laner waiting at the stand-off spot walked
-- in for its last hits and denies too late (game 122: 178 of 216 [SHy-LH] missed lines had walk=1). Now, with no last
-- hit or deny to take this think, the bot stands just inside the attack range (50 in; live game 170, at least both hulls
-- + 60 from the creep for melee: lane_lh_prep_rules.lua SpotDist) of the nearest lane creep under 50% HP (an
-- enemy one for the last hit, one of ours for the deny), on its own side, as long as every visible enemy hero stays
-- farther from that spot than his attack range + 100 (150 before live game 180; a melee hero counts as range 350). When the
-- spot is not safe it first takes a safe point around the creep still in range (safe=arc), else the safe point on the
-- line toward it, else it keeps the stand-off spot. Not by an enemy tower (750), into the
-- tower-exit zone or a deep tower's reach, under 45% HP (LaneTowerRules.STANDOFF_HP) or with 2+ creeps hitting it.
-- The API side only; the rules are in lane_lh_prep_rules.lua (tests/test_lane_lh_prep_rules.lua).
-- Sparring game vs mudbot (#386, t=397 / 408): Sniper walked to deny our siege creep among the enemy wave (safe=yes,
-- nearest=-1) and the enemy creeps took him. safe= now also keeps the spot out of the acquisition range (+50) of every
-- enemy lane creep that would target him there (no target, the bot, or the creep he goes for), the 2-creep gate counts
-- the creeps on him within 900 (as the creep-aggro step) instead of 500, and a bot standing past the creep (farther from
-- our fountain) gets its spot on our side of the creep.
-- Live game 178 (maintainer, 11:36): the pick is the candidate that dies soonest, not the nearest (lane_lh_prep_rules.lua
-- PickSoonest: a deny needs to die DENY_MARGIN s sooner than the best last hit; a creep nobody hits is left while another
-- one takes damage), and a second candidate within COVER_DIST of it pulls the spot toward it (CoverSpot).
-- [SHy-LANE] t= <hero> lh-prep creep= kind=lh|deny hp= dist= safe=yes|arc|part nearest= creeps= pad= pick= death= cover=
--   front= pinned=0|1
--   on a change of creep (or safe=), at most every 3 s per bot; hp: the creep's HP share, dist: bot to creep,
--   nearest: the nearest visible enemy hero's distance to the spot (-1: none); creeps: enemy lane creeps that would
--   target the bot at the edge spot itself (safe=part when it was moved back for them or a hero); pad: the margin kept
--   past each enemy hero's attack range (0 for a melee last hit at 60%+ HP, else 100); front: the bot's distance to our
--   lane front (GetLaneFrontLocation)
-- Live game 206 (maintainer, 6:26): Sniper held our untouched siege creep's spot by our tower for 37 s. The held creep is
-- now dropped when it is dead, its spot is far behind our lane front, or it was held 4 s with no hit
-- (lane_lh_prep_rules.lua Drop):
-- [SHy-LANE] t= <hero> prep-drop why=dead|behind|stale creep= secs= front= behind= pinned=0|1
--   once per drop (behind: on a new creep, at most every 3 s per bot); secs: how long the creep was held, front: the bot to our lane front,
--   behind: how far the creep's spot is behind that front, pinned=1: that front is our front-most creep, the engine's
--   being pinned far from our creeps (lane_front.lua, #448 Q48); the lh-prep line's pinned= the same
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local DeepTower = require(GetScriptDirectory() .. "/lib/systems/deep_tower")
local LaneFront = require(GetScriptDirectory() .. "/lib/systems/lane_front")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
local Rules = require(GetScriptDirectory() .. "/lib/systems/lane_lh_prep_rules")
local WaitStill = require(GetScriptDirectory() .. "/lib/systems/lane_wait_still")

local X = {}

-- Enemy lane creeps on the bot are counted this far out (lane_aggro_step.lua's ATTACKER_RADIUS); creeps that would
-- target it at the spot are looked for this far from the bot (the spot can be ~1200 away, a siege creep acquires at 800).
local ON_BOT_RADIUS = 900
local CREEP_SCAN = 1600
-- The held creep's stale clock starts again when lh-prep was not run for this long: another laning rule (a last hit, a
-- deny, a harass) had the think. lh-prep runs every think it has the bot (~0.03-0.1 s apart).
local HOLD_GAP = 1
-- Creeps dropped as stale, kept to skip in the pick (a few at most: one per held creep).
local STALE_KEEP = 4
-- A prep-drop why=behind line at most this often per bot (two behind candidates can alternate between thinks).
local BEHIND_LOG_GAP = 3

local function shortName(name)
	name = string.gsub(name or "", "npc_dota_hero_", "")
	name = string.gsub(name, "npc_dota_", "")
	return name
end

local function alive(unit)
	return Fu.IsValid(unit) and unit:IsAlive()
end

-- Our lane front (GetLaneFrontLocation of our team, or our front-most creep near the bot when that is pinned far from
-- them: lane_front.lua, #448 Q48), its distance to our fountain and whether it is the pinned fallback. lane: the laning
-- mode's lane, nil: the assigned one; creeps: our lane creeps near the bot (nil: no pinned check); enemyCreeps: theirs
-- (counted on the front-pinned line).
function X.Front(bot, lane, creeps, enemyCreeps)
	local front, pinned = LaneFront.Get(bot, lane or bot:GetAssignedLane(), creeps, enemyCreeps)
	return front, (front - Fu.GetTeamFountain()):Length2D(), pinned
end

local function logDrop(bot, now, why, creepName, secs, front, behind, pinned)
	pcall(
		print,
		string.format(
			"[SHy-LANE] t=%.0f %s prep-drop why=%s creep=%s secs=%.1f front=%d behind=%d pinned=%d",
			now,
			shortName(bot:GetUnitName()),
			why,
			creepName or "-",
			secs or 0,
			front ~= nil and math.floor(GetUnitToLocationDistance(bot, front)) or -1,
			behind ~= nil and math.floor(behind) or 0,
			pinned and 1 or 0
		)
	)
end

local function isStale(bot, creep)
	for _, entry in ipairs(bot._lhPrepStale or {}) do
		if entry == creep then
			return true
		end
	end
	return false
end

local function setStale(bot, creep, on)
	local kept = {}
	for _, entry in ipairs(bot._lhPrepStale or {}) do
		if entry ~= creep and alive(entry) then
			kept[#kept + 1] = entry
		end
	end
	if on then
		kept[#kept + 1] = creep
		if #kept > STALE_KEEP then
			table.remove(kept, 1)
		end
	end
	bot._lhPrepStale = kept
end

-- The held creep is let go: the still wait on its spot ends too (lane_wait_still.lua End), so the wait spot or the
-- follow-front runs from a fresh start.
local function release(bot, why)
	bot._lhPrepHold = nil
	bot._lhPrepCreep = nil
	WaitStill.End(bot, why)
end

-- The units hitting something near the bot, once per think: { target, dps } (attack damage over seconds per attack;
-- armor left out, the same for every candidate of one kind). Lane creeps of both sides, the enemy heroes near and the
-- towers within TOWER_SCAN. Compared by == with each candidate (unit handles are not used as table keys).
local TOWER_SCAN = 1200
local function attackers(bot, ctx)
	local list = {}
	local function add(unit)
		if Fu.IsValid(unit) then
			local target = unit:GetAttackTarget()
			if target ~= nil and Fu.IsValid(target) then
				list[#list + 1] =
					{ target = target, dps = unit:GetAttackDamage() / math.max(0.1, unit:GetSecondsPerAttack()) }
			end
		end
	end
	for _, unit in pairs(ctx.allyCreeps or {}) do
		add(unit)
	end
	for _, unit in pairs(ctx.enemyCreeps or {}) do
		add(unit)
	end
	for _, unit in pairs(ctx.enemies or {}) do
		add(unit)
	end
	for _, unit in pairs(bot:GetNearbyTowers(TOWER_SCAN, false) or {}) do
		add(unit)
	end
	for _, unit in pairs(bot:GetNearbyTowers(TOWER_SCAN, true) or {}) do
		add(unit)
	end
	return list
end

local function dpsOn(creep, hitters)
	local dps = 0
	for _, hit in ipairs(hitters) do
		if hit.target == creep then
			dps = dps + hit.dps
		end
	end
	return dps
end

local function addCreeps(list, units, bot, creeps, kind, attackRange, enemyTower, inExitZone, hitters)
	local fountain = Fu.GetTeamFountain()
	local botToFountain = GetUnitToLocationDistance(bot, fountain)
	for _, creep in pairs(creeps or {}) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
			local anchor = bot:GetLocation()
			if Rules.Anchor(botToFountain, GetUnitToLocationDistance(creep, fountain)) == "fountain" then
				anchor = fountain
			end
			local spot = Fu.GetXUnitsTowardsLocation2(
				creep:GetLocation(),
				anchor,
				Rules.SpotDist(attackRange, creep:GetBoundingRadius(), bot:GetBoundingRadius())
			)
			units[#units + 1] = { creep = creep, spot = spot }
			local loc = creep:GetLocation()
			list[#list + 1] = {
				kind = kind,
				x = loc.x,
				y = loc.y,
				-- Only a creep under half HP (or a short-range bot's last hit) can be picked: the others skip the scan.
				dps = (Fu.GetHP(creep) < Rules.PREP_HP or kind == "lh") and dpsOn(creep, hitters) or 0,
				hp = creep:GetHealth(),
				hpShare = Fu.GetHP(creep),
				dist = GetUnitToUnitDistance(bot, creep),
				nearTower = enemyTower ~= nil and GetUnitToUnitDistance(creep, enemyTower) < Rules.TOWER_DIST,
				-- The exit zone and deep towers are looked up only for a creep that could be picked (below).
				blocked = false,
				spotFn = function()
					return (inExitZone ~= nil and inExitZone(spot)) or DeepTower.InReach(spot) ~= nil
				end,
			}
		end
	end
end

-- Enemy lane creeps near the bot, once per think: { creep, x, y, acquire, target (its attack target now) }.
local function scanCreeps(bot)
	local scan = {}
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(CREEP_SCAN, true) or {}) do
		if Fu.IsValid(creep) then
			local loc = creep:GetLocation()
			scan[#scan + 1] = {
				creep = creep,
				x = loc.x,
				y = loc.y,
				acquire = LaneTowerRules.AggroAcquire(LastHitRules.CreepKind(creep:GetUnitName())),
				target = creep:GetAttackTarget(),
			}
		end
	end
	return scan
end

-- Of those, the ones that would target the bot at the spot (not the creep it goes for): no target now, the bot, or
-- the creep it goes for (when that one dies they take a new target; that they take the nearest unit is unverified).
local function creepThreats(bot, scan, goFor)
	local threats = {}
	for _, entry in ipairs(scan) do
		local target = entry.target
		if entry.creep ~= goFor and (target == nil or target == bot or target == goFor or not Fu.IsValid(target)) then
			threats[#threats + 1] = entry
		end
	end
	return threats
end

local function creepsOnBot(bot)
	local count = 0
	for _, creep in ipairs(bot:GetNearbyLaneCreeps(ON_BOT_RADIUS, true) or {}) do
		if Fu.IsValid(creep) and creep:GetAttackTarget() == bot then
			count = count + 1
		end
	end
	return count
end

-- From the laning Think, where the old short-range wait spot was (after the last hits, denies, harass and aggro pull,
-- before the wait spot). ctx: { attackRange, damage (the bot's attack damage), enemyCreeps, allyCreeps (lane creeps near
-- the bot), enemyTower (the nearest enemy tower within 1200, may be nil), enemies (enemy heroes near), inExitZone
-- (function), onBot (enemy lane creeps hitting the bot), lane (the laning mode's lane, nil: the assigned one) }.
-- Returns true when it handled the think (moving to the spot or standing on it).
function X.Think(bot, ctx)
	local now = DotaTime()
	-- The lane the wait-still line measures front= on (lane_wait_still.lua), the same as this line's.
	bot._lhPrepLane = ctx.lane
	-- The held creep (live game 206): a gap in the lh-prep thinks, or an attack order now, was another rule's last hit,
	-- deny or harass, so the stale clock starts again. A dead or gone creep ends the wait on its spot.
	local hold = bot._lhPrepHold
	if hold ~= nil then
		local gap = now - hold.seenAt
		if not alive(hold.creep) then
			if gap <= HOLD_GAP then
				local deadFront, _, deadPinned = X.Front(bot, ctx.lane, ctx.allyCreeps, ctx.enemyCreeps)
				logDrop(bot, now, "dead", hold.name, now - hold.since, deadFront, nil, deadPinned)
			end
			release(bot, "prep-dead")
			hold = nil
		elseif gap > HOLD_GAP or bot:GetCurrentActionType() == BOT_ACTION_TYPE_ATTACK then
			hold.since = now
		end
	end
	local okGate = Rules.Gate(Fu.GetHP(bot), LaneTowerRules.STANDOFF_HP, math.max(ctx.onBot or 0, creepsOnBot(bot)))
	if not okGate then
		bot._lhPrepCreep = nil
		return false
	end
	local enemyTower = ctx.enemyTower
	if enemyTower ~= nil and (not Fu.IsValidBuilding(enemyTower) or not enemyTower:IsAlive()) then
		enemyTower = nil
	end
	local list, units = {}, {}
	local hitters = attackers(bot, ctx)
	addCreeps(list, units, bot, ctx.enemyCreeps, "lh", ctx.attackRange, enemyTower, ctx.inExitZone, hitters)
	addCreeps(list, units, bot, ctx.allyCreeps, "deny", ctx.attackRange, enemyTower, ctx.inExitZone, hitters)
	local s = { shortRange = LaneTowerRules.IsShortRange(ctx.attackRange), damage = ctx.damage }
	-- A creep dropped as stale stays out of the pick until it dies soon (live game 206, Rules.StaleCleared).
	for i, entry in ipairs(list) do
		local creep = units[i].creep
		if isStale(bot, creep) then
			if Rules.StaleCleared(Rules.Death(entry)) then
				setStale(bot, creep, false)
			else
				entry.blocked = true
			end
		end
	end
	local fountain = Fu.GetTeamFountain()
	local front, frontToFountain, pinned = X.Front(bot, ctx.lane, ctx.allyCreeps, ctx.enemyCreeps)
	local heroes = {}
	local nearest = nil
	for _, enemyHero in pairs(ctx.enemies or {}) do
		if Fu.IsValidHero(enemyHero) and enemyHero:CanBeSeen() and not Fu.IsSuspiciousIllusion(enemyHero) then
			local loc = enemyHero:GetLocation()
			heroes[#heroes + 1] = { x = loc.x, y = loc.y, range = enemyHero:GetAttackRange() }
		end
	end
	local botLoc = bot:GetLocation()
	local botPoint = { x = botLoc.x, y = botLoc.y }
	-- A pick whose spot is blocked, or has no safe point (enemy heroes or creeps, #386), is dropped and the next one
	-- tried (a few creeps at most): a deny next to the creep fight must not cancel the step-up to a last hit.
	local scan = nil
	local index, target, creeps, edge, place, heroPad = nil, nil, nil, nil, nil, nil
	local pickWhy, pickDeath, cover = nil, nil, "no"
	while true do
		index, pickWhy, pickDeath = Rules.PickSoonest(list, s)
		if index == nil then
			if bot._lhPrepHold ~= nil then
				release(bot, "prep-end")
			end
			bot._lhPrepCreep = nil
			return false
		end
		-- Not a spot far behind our lane front for a creep that does not die soon (live game 206, Rules.Drop).
		local candidate = units[index].creep
		local behind = Rules.BehindFront((units[index].spot - fountain):Length2D(), frontToFountain)
		local dropWhy = Rules.Drop({ behind = behind, range = ctx.attackRange, death = Rules.Death(list[index]) })
		if
			dropWhy == "behind"
			and bot._lhPrepBehindLogged ~= candidate
			and now >= (bot._lhPrepBehindLogAt or -math.huge)
		then
			bot._lhPrepBehindLogged, bot._lhPrepBehindLogAt = candidate, now + BEHIND_LOG_GAP
			local held = bot._lhPrepHold
			local secs = (held ~= nil and held.creep == candidate) and (now - held.since) or 0
			logDrop(bot, now, "behind", shortName(candidate:GetUnitName()), secs, front, behind, pinned)
		end
		if dropWhy ~= "behind" and not list[index].spotFn() then
			target = units[index]
			scan = scan or scanCreeps(bot)
			creeps = creepThreats(bot, scan, target.creep)
			edge = { x = target.spot.x, y = target.spot.y }
			cover = "no"
			-- A second candidate next to it: stand where both are in reach (game 178: the melee clash line).
			local other = Rules.Partner(list, index, s)
			if other ~= nil then
				local picked = list[index]
				edge = Rules.CoverSpot(
					edge,
					{ x = picked.x, y = picked.y },
					{ x = list[other].x, y = list[other].y },
					(ctx.attackRange or 0) + Rules.COVER_REACH_PAD
				)
				cover = "yes"
			end
			heroPad = Rules.HeroPad(ctx.attackRange, list[index].kind, Fu.GetHP(bot))
			-- An unsafe edge spot first looks around the creep, still in range (live game 180; Rules.ArcSpot).
			local picked = list[index]
			local creepUnit = target.creep
			local maxR = math.sqrt((target.spot.x - picked.x) ^ 2 + (target.spot.y - picked.y) ^ 2)
			local minR = maxR
			if Fu.IsValid(creepUnit) then
				minR = creepUnit:GetBoundingRadius() + bot:GetBoundingRadius() + Rules.MIN_GAP
			end
			place = Rules.SafeSpot(
				botPoint,
				edge,
				heroes,
				creeps,
				heroPad,
				{ x = picked.x, y = picked.y, max = maxR, min = minR }
			)
			if place ~= nil then
				break
			end
		end
		list[index].blocked = true
	end
	local spot = Vector(place.x, place.y, botLoc.z)
	for _, hero in ipairs(heroes) do
		local d = math.sqrt((hero.x - place.x) ^ 2 + (hero.y - place.y) ^ 2)
		if nearest == nil or d < nearest then
			nearest = d
		end
	end
	-- Held with no last-hit or deny order for STALE_SECS, and it does not die soon: let it go (live game 206).
	hold = bot._lhPrepHold
	if hold == nil or hold.creep ~= target.creep then
		hold = { creep = target.creep, name = shortName(target.creep:GetUnitName()), since = now, seenAt = now }
		bot._lhPrepHold = hold
	end
	hold.seenAt = now
	local heldFor = now - hold.since
	if Rules.Drop({ held = heldFor, death = Rules.Death(list[index]) }) == "stale" then
		local behind = Rules.BehindFront((spot - fountain):Length2D(), frontToFountain)
		logDrop(bot, now, "stale", hold.name, heldFor, front, behind, pinned)
		setStale(bot, target.creep, true)
		release(bot, "prep-stale")
		return false
	end
	-- changed: against the last creep printed, so a change inside the log gap still prints once the gap ends.
	local changed = bot._lhPrepLogged ~= target.creep or bot._lhPrepLoggedSafe ~= place.safe
	bot._lhPrepCreep = target.creep
	if Rules.ShouldLog(changed, now, bot._lhPrepLogAt) then
		bot._lhPrepLogAt = now + Rules.LOG_GAP
		bot._lhPrepLogged, bot._lhPrepLoggedSafe = target.creep, place.safe
		local creep = list[index]
		pcall(
			print,
			string.format(
				"[SHy-LANE] t=%.0f %s lh-prep creep=%s kind=%s hp=%.2f dist=%d safe=%s nearest=%d creeps=%d pad=%d pick=%s death=%.1f cover=%s front=%d pinned=%d",
				now,
				shortName(bot:GetUnitName()),
				shortName(target.creep:GetUnitName()),
				creep.kind,
				creep.hpShare,
				math.floor(creep.dist),
				place.safe,
				nearest ~= nil and math.floor(nearest) or -1,
				Rules.CreepsAt(edge, creeps),
				heroPad or Rules.SAFE_PAD,
				pickWhy or "-",
				pickDeath or -1,
				cover,
				math.floor(GetUnitToLocationDistance(bot, front)),
				pinned and 1 or 0
			)
		)
	end
	-- Stand still once there, no move while melded (#386 item 3, lane_wait_still.lua).
	WaitStill.Wait(bot, spot, "prep", nil, true)
	return true
end

return X
