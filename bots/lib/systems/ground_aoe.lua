-- Step out of a lingering enemy ground area (Shrapnel, Freezing Field, Static Storm), for every bot in every mode
-- (PR #327; maintainer, live game 5037a70 63:19: "step out of sharpnel should be generic, not only this case": Primal
-- Beast and Bloodseeker stood in Sniper's Shrapnel through a push hold). Rules and game data: ground_aoe_rules.lua.
--
-- Where: called once per think from ItemUsageThink (ability_item_usage_generic.lua), next to hold_still's tick,
-- because that think runs for every bot whatever its mode, and the stand-still of #511 that it must give way to is
-- decided there too. While a step runs, bot._aoeStep.untilAt is in the future and OhaCastGuard (global_overrides.lua)
-- skips every Lua mode Think, as for #511's stand, so no mode walks the bot back in before it is out; then the mode
-- goes on. Valve's own modes (evasive maneuvers, item, watcher) are not held.
--
-- Not while the bot casts, channels, attacks an enemy hero (or chases one in attack mode), stands under #511's hold
-- (Rupture / Minefield), is Ruptured (walking costs Rupture damage: hold_still's rule decides, this one never moves a
-- Ruptured bot), retreats (the retreat already walks it away), is debuff immune, or hits an enemy building in range
-- (Rules.MayStep); the same gate ends a running step.
--
-- After the step, while the area lasts and its centre is known (a listed zone, or Crystal Maiden for Freezing Field),
-- the bot is turned back at its edge when a mode walks it in (X.KeepOutThink, Rules.KeepOut; game 235 t=807-809: the
-- push's gather spot inside a Shrapnel walked Bloodseeker back in). No mode is held for it. A step with no known
-- centre (src=caster or src=back) has no keep-out. Just past the edge of a listed area it left, with no listed zone on
-- it, a bot that is still slowed does not step out again (reason=edge, Rules.LeftArea; game 246).
--
-- Game 244 and the maintainer (2026-12-24: "it might be reasonable to get back into sharpnel, eg when the path is safer
-- or bots are chasing back enemy core that almost died. except when you can really tell the cases"; "escaping second
-- sharpnel could corner the target hero between 2 sharpnels"): the edge counts the bot's body; attack mode with an
-- enemy hero as its target goes through (reason=chase), and for 1 s after the last think of it while that hero lives
-- (reason=chase-kept, Rules.ChaseKept; game 246); a keep-out that has turned the bot back for 2 s in a row gives
-- up on that area for the rest of its life (keep-out-release: no step-out from it and no keep-out); a step-out or a
-- turn-back never goes into another listed area or nearer to a seen enemy hero (not the bot's own target), and with
-- every direction blocked the bot walks on through (reason=cornered).
--
-- Cost: the enemy lineup is read once per bot; with no enemy (or Rubick) that casts one of the areas, nothing per
-- think. With one, one HasModifier per such area per think; the rest (caster, zones, towers) only when the bot has the
-- modifier. While a stepped-out area is kept out of (up to its duration): a distance per think and one GetAvoidanceZones
-- every ZONE_CHECK_GAP.
--
-- Log (once per step, so once per area): [SHy-AOE] t= <hero> step-out why=<modifier> mode= from=x,y to=x,y
--   src=zone|last|caster-centre|caster|back radius= dist= centre=x,y|- body= again=<s since the last step-out of this
--   area>|-1 edge=<dist to the centre - radius - body>|- target=<the mode's enemy hero>|- goal=withdraw|retreat|- (the
--   walk home the step goes out toward, Rules.StepOutPoint goal) (src=zone: GetAvoidanceZones
--   listed the area; src=last: this read missed it and the bot stands in the area it last stepped out of; centre=-:
--   again= and edge= are the last area's with a known centre, while its duration runs);
--   [SHy-AOE] t= <hero> skip why=<modifier> reason= mode= at=step|keep-out (once per 5s per bot; reason=edge has its
--   own pace, the area's linger + 0.5s, and ends with again= edge=, so a review can count the step-outs it replaced;
--   reason=chase-kept has its own 5s and ends with ago=<s since the last think with a chase>);
--   [SHy-AOE] t= <hero> keep-out why=<modifier> mode= dist= radius= left= turns= src= body= (once per 3s per bot);
--   [SHy-AOE] t= <hero> keep-out-release why=<modifier> mode= held= turns= dist= radius= body= (once per area).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/ground_aoe_rules")

local X = {}

local ARRIVED = 60 -- the step is done this close to its point
local SKIP_LOG_GAP = 5
local CASTER_RADIUS = 2500 -- a caster further than this is not the area's (Shrapnel's cast range is 1800)
-- The keep-out (X.KeepOutThink): how often a listed zone is looked for again, how near its centre a zone of the same
-- ability counts as the same area, and the line's gap. Choices, not game data.
local ZONE_CHECK_GAP = 0.5
local ZONE_MATCH = 100
-- Reads in a row without the zone before a kept area counts as gone (one a ZONE_CHECK_GAP). One was too few: the engine's
-- list misses a live area now and then (game 251 t=1151: a Shrapnel listed at t=1149 and t=1154).
local ZONE_MISSES = 3
local KEEP_OUT_LOG_GAP = 3
-- A seen enemy hero this near blocks a step toward it (Rules.StepOutPoint enemies; a choice, the maintainer's plan).
local ENEMY_NEAR = 1200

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

-- The area modifiers this bot looks for (Rules.Sources on the enemy lineup), once per bot.
local function sources(bot)
	local cached = bot._aoeSources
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
	cached = Rules.Sources(names)
	bot._aoeSources = cached
	return cached
end

-- The seen enemy hero who casts this area (by name; a Rubick when the caster's own hero is not seen), or nil.
local function findCaster(bot, area)
	local rubick = nil
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(enemy) and not enemy:IsIllusion() and GetUnitToUnitDistance(bot, enemy) <= CASTER_RADIUS then
			local name = enemy:GetUnitName()
			if name == area.hero then
				return enemy
			elseif name == "npc_dota_hero_rubick" then
				rubick = enemy
			end
		end
	end
	return rubick
end

-- The area's radius: the caster's ability special when it is seen and has the ability, else the table's.
local function areaRadius(caster, area)
	if caster == nil then
		return area.radius
	end
	local ok, radius = pcall(function()
		local ability = caster:GetAbilityByName(area.ability)
		if ability == nil or ability:GetLevel() <= 0 then
			return nil
		end
		return ability:GetSpecialValueInt(area.special)
	end)
	if ok and type(radius) == "number" and radius > 0 then
		return radius
	end
	return area.radius
end

-- The listed avoidance zones (one GetAvoidanceZones read), or an empty table.
local function readZones()
	local okZ, zones = pcall(GetAvoidanceZones)
	if not okZ or type(zones) ~= "table" then
		return {}
	end
	return zones
end

-- An avoidance zone of this ability that holds the bot (GetAvoidanceZones; whether the engine lists these areas is
-- unverified, so this is a bonus: the src= field of the log shows when it does). Returns { x, y }, radius or nil.
local function findZone(bot, area, zones)
	for _, zone in pairs(zones) do
		if zone ~= nil and zone.location ~= nil and zone.ability ~= nil then
			local okN, name = pcall(zone.ability.GetName, zone.ability)
			local radius = zone.radius or area.radius
			if
				okN
				and name == area.ability
				and GetUnitToLocationDistance(bot, zone.location) <= radius + bot:GetBoundingRadius()
			then
				return { x = zone.location.x, y = zone.location.y }, radius
			end
		end
	end
	return nil
end

-- A zone cast by our own team (its caster's team, when readable). Unknown counts as an enemy's, as in hold_still.lua.
local function alliedZone(bot, zone)
	local ok, team = pcall(function()
		return zone.caster ~= nil and zone.caster:GetTeam() or nil
	end)
	return ok and team ~= nil and team == bot:GetTeam()
end

-- Every other listed area, for Rules.StepOutPoint's areas (PR #327 addendum: never step out into another Shrapnel):
-- the zones of the same read with a radius (the zone's, else Rules.AREAS' for its ability), not our own team's, and
-- not the area being left (its centre within ZONE_MATCH of centre; centre nil: none left out).
local radiusByAbility = nil
local function otherAreas(bot, zones, centre)
	if radiusByAbility == nil then
		radiusByAbility = {}
		for _, area in pairs(Rules.AREAS) do
			radiusByAbility[area.ability] = area.radius
		end
	end
	local list = {}
	for _, zone in pairs(zones) do
		if zone ~= nil and zone.location ~= nil and not alliedZone(bot, zone) then
			local radius = zone.radius
			if type(radius) ~= "number" or radius <= 0 then
				local okN, name = pcall(function()
					return zone.ability ~= nil and zone.ability:GetName() or nil
				end)
				radius = okN and name ~= nil and radiusByAbility[name] or nil
			end
			local x, y = zone.location.x, zone.location.y
			local same = centre ~= nil and (x - centre.x) ^ 2 + (y - centre.y) ^ 2 <= ZONE_MATCH * ZONE_MATCH
			if radius ~= nil and not same then
				list[#list + 1] = { x = x, y = y, radius = radius }
			end
		end
	end
	return list
end

local function enemyTowers(bot)
	local towers = {}
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			local okR, range = pcall(tower.GetAttackRange, tower)
			local reach = ((okR and type(range) == "number" and range > 0) and range or 700)
				+ tower:GetBoundingRadius()
				+ bot:GetBoundingRadius()
			local location = tower:GetLocation()
			towers[#towers + 1] = { x = location.x, y = location.y, reach = reach }
		end
	end
	return towers
end

local function attackingHero(bot)
	local target = bot:GetAttackTarget()
	return target ~= nil and Fu.IsValidHero(target) and target:GetTeam() ~= bot:GetTeam()
end

-- The mode's target when it is an enemy hero (GetTarget: the attack mode's pick, set before the first hit lands, so
-- GetAttackTarget is still nil while walking to it: game 244 t=-27, Shadow Demon toward Sniper), or nil.
local function heroTarget(bot)
	local ok, target = pcall(function()
		return bot:GetTarget()
	end)
	if ok and target ~= nil and Fu.IsValidHero(target) and target:GetTeam() ~= bot:GetTeam() then
		return target
	end
	return nil
end

-- Seen enemy heroes within ENEMY_NEAR, not the bot's own target (its mode's or its attack's), for Rules.StepOutPoint's
-- enemies: a step never goes nearer to one than the bot is now (PR #327 addendum).
local function enemyHeroes(bot)
	local list = {}
	local target, attacking = heroTarget(bot), bot:GetAttackTarget()
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, ENEMY_NEAR, true) or {}) do
		if Fu.IsValidHero(enemy) and not enemy:IsIllusion() and enemy ~= target and enemy ~= attacking then
			local location = enemy:GetLocation()
			list[#list + 1] = { x = location.x, y = location.y }
		end
	end
	return list
end

local function holdStillOn(bot, now)
	local hold = bot._holdStill
	return hold ~= nil and hold.untilAt ~= nil and now < hold.untilAt
end

-- at: "step" (a step-out not started) or "keep-out" (a turn-back not ordered). extra: more fields, or nil.
local function printSkip(bot, now, modifier, reason, at, extra)
	pcall(
		print,
		string.format(
			"[SHy-AOE] t=%.0f %s skip why=%s reason=%s mode=%s at=%s%s",
			now,
			heroName(bot),
			tostring(modifier),
			tostring(reason),
			modeName(bot:GetActiveMode()),
			tostring(at),
			extra or ""
		)
	)
end

local function logSkip(bot, now, modifier, reason, at)
	if reason == "chase-kept" then
		-- Its own gap: the reason=chase line of the second before would hide it behind the shared one.
		if now >= (bot._aoeKeptLogAt or -999) then
			bot._aoeKeptLogAt = now + SKIP_LOG_GAP
			printSkip(bot, now, modifier, reason, at, string.format(" ago=%.1f", now - bot._aoeChaseAt))
		end
		return
	end
	if now < (bot._aoeSkipLogAt or -999) then
		return
	end
	bot._aoeSkipLogAt = now + SKIP_LOG_GAP
	printSkip(bot, now, modifier, reason, at)
end

-- Not read again for wait seconds (nil: ZONE_CHECK_GAP, an area given up on or no way out): the step's reads are not
-- made every think.
local function recheckLater(bot, now, modifier, wait)
	bot._aoeAfter = bot._aoeAfter or {}
	bot._aoeAfter[modifier] = now + (wait or ZONE_CHECK_GAP)
end

-- again= and edge= for a bot no listed zone holds: seconds since its last step-out with a known centre, and how far
-- past that area's edge it stands; nil when there was none, or its duration has run.
local function lastEdge(bot, now, modifier, botLoc)
	local last = bot._aoeLast
	if last == nil then
		return nil, nil
	end
	return Rules.Repeat({
		last = last,
		now = now,
		modifier = modifier,
		centre = last,
		dist = math.sqrt((botLoc.x - last.x) ^ 2 + (botLoc.y - last.y) ^ 2),
		radius = last.radius,
		body = last.body,
	})
end

-- The centre of a kept area now (a centred area's caster moves with it).
local function keptCentre(kept)
	if kept.caster ~= nil and Fu.IsValidHero(kept.caster) then
		local location = kept.caster:GetLocation()
		return { x = location.x, y = location.y }
	end
	return { x = kept.x, y = kept.y }
end

-- The chase of a moment ago still counts (Rules.ChaseKept) while the hero it was after lives. Asked by player ID: an
-- enemy handle's IsAlive() may read false once the hero is out of sight (docs/BOT_API_RUNTIME.md).
local function chaseKept(bot, now)
	if not Rules.ChaseKept({ now = now, lastAt = bot._aoeChaseAt }) then
		return false
	end
	local okA, alive = pcall(IsHeroAlive, bot._aoeChasePid)
	return okA and alive == true
end

-- Rules.MayStep's facts. sieging: the attack target is an enemy building within attack range + 200. chasing: attack
-- mode with an enemy hero as its target (heroTarget); remembered here, where it is read, for chaseKept.
local function mayStep(bot, now, mode)
	local target = bot:GetAttackTarget()
	local sieging = false
	if target ~= nil and not target:IsNull() and target:IsBuilding() and target:GetTeam() ~= bot:GetTeam() then
		sieging = GetUnitToUnitDistance(bot, target) <= bot:GetAttackRange() + 200
	end
	local chased = mode == BOT_MODE_ATTACK and heroTarget(bot) or nil
	if chased ~= nil then
		bot._aoeChaseAt, bot._aoeChasePid = now, chased:GetPlayerID()
	end
	return Rules.MayStep({
		casting = bot:IsCastingAbility() or bot:IsUsingAbility(),
		channelling = bot:IsChanneling(),
		holdStill = holdStillOn(bot, now),
		ruptured = bot:HasModifier("modifier_bloodseeker_rupture"),
		attackingHero = attackingHero(bot),
		chasing = chased ~= nil,
		retreating = mode == BOT_MODE_RETREAT or mode == BOT_MODE_EVASIVE_MANEUVERS,
		magicImmune = bot:IsMagicImmune(),
		sieging = sieging,
		chaseKept = chased == nil and chaseKept(bot, now),
	})
end

-- The goal of a walk home (Rules.StepOutPoint goal, #87 triage: headless games 285 and 294): the farm mode's withdraw
-- walk (mode_farm_generic.lua: bot._farmWithdrawTo while bot._farmWithdrawUntil runs, the window-end walk home) or a
-- retreat (Fu.IsRetreating: our fountain). Returns loc, kind ("withdraw" | "retreat") or nil.
local function walkGoal(bot, now, mode)
	if mode == BOT_MODE_FARM and (bot._farmWithdrawUntil or -1) > now and bot._farmWithdrawTo ~= nil then
		return bot._farmWithdrawTo, "withdraw"
	end
	if Fu.IsRetreating(bot) then
		return Fu.GetTeamFountain(), "retreat"
	end
	return nil, nil
end

local function startStep(bot, now, modifier, area)
	local mode = bot:GetActiveMode()
	local ok, why = mayStep(bot, now, mode)
	if not ok then
		logSkip(bot, now, modifier, why, "step")
		return
	end
	local botLoc = bot:GetLocation()
	local body = Rules.Body(bot:GetBoundingRadius())
	local caster = findCaster(bot, area)
	local radius = areaRadius(caster, area)
	local zones = readZones()
	local centre, zoneRadius = findZone(bot, area, zones)
	local centreFrom = nil
	if centre ~= nil then
		radius = zoneRadius or radius
	elseif area.centred and caster ~= nil then
		local casterLoc = caster:GetLocation()
		centre, centreFrom = { x = casterLoc.x, y = casterLoc.y }, "caster-centre"
	end
	-- An area the keep-out gave up on (keep-out-release): no step-out from it while it lasts. The slow stays on a bot
	-- that walked through it (linger), so with no centre found it is the same area too; a listed zone of this ability
	-- with another centre is another area and is stepped out of.
	local kept = bot._aoeArea
	if
		kept ~= nil
		and kept.accepted
		and kept.modifier == modifier
		and (centre == nil or Rules.SameArea({ kept = keptCentre(kept), centre = centre, match = ZONE_MATCH }))
	then
		recheckLater(bot, now, modifier)
		logSkip(bot, now, modifier, "accepted", "step")
		return
	end
	local again, edge = nil, nil
	if centre == nil then
		again, edge = lastEdge(bot, now, modifier, botLoc)
		-- Just past the edge of the listed area the keep-out guards, only its slow left on the bot: no new step
		-- (Rules.LeftArea). The slow is not read again for the linger + 0.5s, as after a finished step (endStep).
		if
			kept ~= nil
			and kept.zone
			and kept.modifier == modifier
			and Rules.LeftArea({ edge = edge, linger = area.linger, lingered = kept.lingered })
		then
			kept.lingered = true
			recheckLater(bot, now, modifier, area.linger + 0.5)
			local extra = string.format(" again=%.1f edge=%d", again, math.floor(edge))
			printSkip(bot, now, modifier, "edge", "step", extra)
			return
		end
		-- Inside the area it last stepped out of, while that area's time runs: this read missed the zone. The step goes
		-- out from the known centre (game 251 t=1151 and t=2166: six bots inside a listed Shrapnel walked 599 back
		-- toward their fountain, src=back). Not for an area that stands on its caster, who may have moved.
		if edge ~= nil and edge < 0 and not area.centred then
			local last = bot._aoeLast
			centre, radius, centreFrom = { x = last.x, y = last.y }, last.radius, "last"
		end
	end
	local casterPoint = nil
	if centre == nil and caster ~= nil then
		local casterLoc = caster:GetLocation()
		casterPoint = { x = casterLoc.x, y = casterLoc.y }
	end
	local others = otherAreas(bot, zones, centre)
	local fountain = Fu.GetTeamFountain()
	local goal, goalKind = walkGoal(bot, now, mode)
	local x, y, src, whyNot = Rules.StepOutPoint({
		bot = { x = botLoc.x, y = botLoc.y },
		radius = radius,
		body = body,
		centre = centre,
		centreFrom = centreFrom,
		caster = casterPoint,
		back = fountain ~= nil and { x = fountain.x, y = fountain.y } or nil,
		goal = goal ~= nil and { x = goal.x, y = goal.y } or nil,
		towers = enemyTowers(bot),
		passable = function(px, py)
			return IsLocationPassable(Vector(px, py, botLoc.z))
		end,
		areas = others,
		enemies = enemyHeroes(bot),
	})
	if x == nil then
		-- cornered: another area or an enemy hero on every side, so the bot walks on through this one. A walk home with
		-- no point that brings it nearer home (Rules.GOAL_PROGRESS) is not read again every think either.
		if whyNot == "cornered" or goal ~= nil then
			recheckLater(bot, now, modifier)
		end
		logSkip(bot, now, modifier, whyNot or "no-point", "step")
		return
	end
	-- A repeat of an area (the same centre within its duration): again= and edge= (game 244: 30 of 31 repeats began
	-- 0-24 outside the drawn radius, at the body's edge). With no centre they are the last area's (lastEdge, above).
	local untilAt = now + (area.duration or 0)
	if centre ~= nil then
		-- A missed zone does not make its area last longer.
		if centreFrom == "last" then
			untilAt = bot._aoeLast.untilAt
		end
		local centreDist = math.sqrt((botLoc.x - centre.x) ^ 2 + (botLoc.y - centre.y) ^ 2)
		again, edge = Rules.Repeat({
			last = bot._aoeLast,
			now = now,
			modifier = modifier,
			centre = centre,
			dist = centreDist,
			radius = radius,
			body = body,
			match = ZONE_MATCH,
		})
		bot._aoeLast = {
			modifier = modifier,
			x = centre.x,
			y = centre.y,
			radius = radius,
			body = body,
			at = now,
			untilAt = untilAt,
		}
	end
	local target = heroTarget(bot)
	local dx, dy = x - botLoc.x, y - botLoc.y
	local distance = math.sqrt(dx * dx + dy * dy)
	bot._aoeStep = {
		modifier = modifier,
		x = x,
		y = y,
		z = botLoc.z,
		untilAt = now + Rules.StepSeconds(distance, bot:GetCurrentMovementSpeed()),
		linger = area.linger or 0,
	}
	-- The area itself, for the keep-out once the step is done (X.KeepOutThink): only with its centre known.
	if centre ~= nil then
		bot._aoeArea = {
			modifier = modifier,
			ability = area.ability,
			x = centre.x,
			y = centre.y,
			radius = radius,
			body = body,
			untilAt = untilAt,
			-- Where the centre came from (not the step's src, which may fall back to "back" when a point is blocked).
			zone = centreFrom == nil or centreFrom == "last",
			caster = centreFrom == "caster-centre" and caster or nil,
			src = centreFrom or "zone",
			checkAt = now + ZONE_CHECK_GAP,
			turns = 0,
			-- The other listed areas (Rules.StepOutPoint areas), read again every ZONE_CHECK_GAP by the keep-out.
			others = others,
		}
	end
	bot:Action_MoveToLocation(Vector(x, y, botLoc.z))
	pcall(
		print,
		string.format(
			"[SHy-AOE] t=%.0f %s step-out why=%s mode=%s from=%d,%d to=%d,%d src=%s radius=%d dist=%d centre=%s body=%d again=%s edge=%s target=%s goal=%s",
			now,
			heroName(bot),
			modifier,
			modeName(mode),
			math.floor(botLoc.x),
			math.floor(botLoc.y),
			math.floor(x),
			math.floor(y),
			src,
			math.floor(radius),
			math.floor(distance),
			centre ~= nil and string.format("%d,%d", math.floor(centre.x), math.floor(centre.y)) or "-",
			math.floor(body),
			again ~= nil and string.format("%.1f", again) or "-1",
			edge ~= nil and string.format("%d", math.floor(edge)) or "-",
			target ~= nil and heroName(target) or "-",
			goalKind or "-"
		)
	)
end

-- The listed zone of this area is still there (GetAvoidanceZones: one of its ability within ZONE_MATCH of its centre).
local function zoneStill(area, zones)
	for _, zone in pairs(zones) do
		if zone ~= nil and zone.location ~= nil and zone.ability ~= nil then
			local okN, name = pcall(zone.ability.GetName, zone.ability)
			if okN and name == area.ability then
				local dx, dy = zone.location.x - area.x, zone.location.y - area.y
				if dx * dx + dy * dy <= ZONE_MATCH * ZONE_MATCH then
					return true
				end
			end
		end
	end
	return false
end

-- After a step-out, the bot is turned back at the area's edge while the area lasts (Rules.KeepOut; PR #327 item 20,
-- game 235 t=807-809: Bloodseeker's push gather walked him back into the Shrapnel he had just left). It runs in the item
-- think, after the mode's think, so its order replaces the mode's walk in for this frame; no mode is held, so a bot
-- walking elsewhere (retreat, another lane) goes on. The area ends when its zone is not listed in ZONE_MISSES reads in a
-- row (one a ZONE_CHECK_GAP), when Crystal Maiden stops channelling Freezing Field, or after its duration from the step.
-- The step's own gate applies (Rules.MayStep: no turn-back while casting, fighting or chasing a hero, sieging,
-- retreating, ...), and so do the other areas and the enemy heroes (no turn-back into either: reason=cornered). After
-- RELEASE_HOLD s of turn-backs in a row (Rules.KeepOutRow) the area is given up on: no keep-out and no step-out from it
-- while it lasts (game 244: a mode walked bots in for 4-9 s at the edge). True when it ordered the turn-back. Lines
-- (once per KEEP_OUT_LOG_GAP per bot): [SHy-AOE] t= <hero> keep-out why= mode= dist= radius= left= turns= src= body=;
-- once per area: keep-out-release why= mode= held= turns= dist= radius= body=
function X.KeepOutThink(bot, now)
	local area = bot._aoeArea
	if area == nil then
		return false
	end
	if now >= area.untilAt then
		bot._aoeArea = nil
		return false
	end
	local cx, cy = area.x, area.y
	if area.caster ~= nil then
		local okC, channelling = pcall(function()
			return Fu.IsValidHero(area.caster) and area.caster:IsChanneling()
		end)
		if not okC or not channelling then
			bot._aoeArea = nil
			return false
		end
		local casterLoc = area.caster:GetLocation()
		cx, cy = casterLoc.x, casterLoc.y
	end
	-- One zone read every ZONE_CHECK_GAP: a listed zone still there, and the other areas for the turn-back point.
	if now >= (area.checkAt or 0) and (area.zone or not area.accepted) then
		area.checkAt = now + ZONE_CHECK_GAP
		local zones = readZones()
		if area.zone then
			area.missed = zoneStill(area, zones) and 0 or (area.missed or 0) + 1
			if area.missed >= ZONE_MISSES then
				bot._aoeArea = nil
				return false
			end
		end
		area.others = otherAreas(bot, zones, { x = cx, y = cy })
	end
	-- Given up on (keep-out-release): the bot walks in and out of it as its mode says until the area ends.
	if area.accepted then
		return false
	end
	local botLoc = bot:GetLocation()
	local dist = math.sqrt((botLoc.x - cx) ^ 2 + (botLoc.y - cy) ^ 2)
	local lastDist = area.lastDist
	area.lastDist = dist
	local body = area.body or Rules.Body(bot:GetBoundingRadius())
	if dist <= area.radius + body then
		area.lingered = nil -- inside again: the next slow at its edge is this area's once more (Rules.LeftArea)
	end
	if not Rules.KeepOut({ dist = dist, lastDist = lastDist, radius = area.radius, body = body }) then
		return false
	end
	local mode = bot:GetActiveMode()
	local okGate, why = mayStep(bot, now, mode)
	if not okGate then
		logSkip(bot, now, area.modifier, why, "keep-out")
		return false
	end
	local x, y, _, whyNot = Rules.StepOutPoint({
		bot = { x = botLoc.x, y = botLoc.y },
		radius = area.radius,
		body = body,
		centre = { x = cx, y = cy },
		towers = enemyTowers(bot),
		passable = function(px, py)
			return IsLocationPassable(Vector(px, py, botLoc.z))
		end,
		areas = area.others,
		enemies = enemyHeroes(bot),
	})
	if x == nil then
		if whyNot == "cornered" then
			logSkip(bot, now, area.modifier, "cornered", "keep-out")
		end
		return false
	end
	local since, release = Rules.KeepOutRow({ now = now, since = area.rowSince, lastAt = area.rowLastAt })
	area.rowSince, area.rowLastAt = since, now
	if release then
		area.accepted = true
		pcall(
			print,
			string.format(
				"[SHy-AOE] t=%.0f %s keep-out-release why=%s mode=%s held=%.1f turns=%d dist=%d radius=%d body=%d",
				now,
				heroName(bot),
				tostring(area.modifier),
				modeName(mode),
				now - since,
				area.turns or 0,
				math.floor(dist),
				math.floor(area.radius),
				math.floor(body)
			)
		)
		return false
	end
	bot:Action_MoveToLocation(Vector(x, y, botLoc.z))
	area.turns = (area.turns or 0) + 1
	if now >= (bot._aoeKeepOutLogAt or -999) then
		bot._aoeKeepOutLogAt = now + KEEP_OUT_LOG_GAP
		pcall(
			print,
			string.format(
				"[SHy-AOE] t=%.0f %s keep-out why=%s mode=%s dist=%d radius=%d left=%.1f turns=%d src=%s body=%d",
				now,
				heroName(bot),
				area.modifier,
				modeName(mode),
				math.floor(dist),
				math.floor(area.radius),
				area.untilAt - now,
				area.turns,
				tostring(area.src),
				math.floor(body)
			)
		)
	end
	return true
end

-- Ends a running step. done: it ran its course (arrived or timed out): the area's modifier is not read again for its
-- linger + 0.5s (the slow stays on a bot that already left the area).
local function endStep(bot, now, step, done)
	bot._aoeStep = nil
	if done then
		bot._aoeAfter = bot._aoeAfter or {}
		bot._aoeAfter[step.modifier] = now + step.linger + 0.5
	end
end

function X.Tick(bot)
	if bot == nil or not bot:IsAlive() then
		if bot ~= nil then
			bot._aoeStep = nil
			bot._aoeArea = nil
			bot._aoeLast = nil
		end
		return
	end
	local now = DotaTime()
	local step = bot._aoeStep
	if step ~= nil then
		-- The step's gate on every think (a cast, a fight, a retreat or #511's stand that starts mid-step ends it).
		if not mayStep(bot, now, bot:GetActiveMode()) then
			endStep(bot, now, step, false)
			return
		end
		if now >= step.untilAt or GetUnitToLocationDistance(bot, Vector(step.x, step.y, step.z)) <= ARRIVED then
			endStep(bot, now, step, true)
			return
		end
		bot:Action_MoveToLocation(Vector(step.x, step.y, step.z))
		return
	end
	-- Turned back at the edge of an area it stepped out of (X.KeepOutThink).
	if X.KeepOutThink(bot, now) then
		return
	end
	local list = sources(bot)
	if list == nil or #list == 0 then
		return
	end
	local after = bot._aoeAfter
	for _, modifier in ipairs(list) do
		if (after == nil or now >= (after[modifier] or -999)) and bot:HasModifier(modifier) then
			startStep(bot, now, modifier, Rules.AREAS[modifier])
			return
		end
	end
end

return X
