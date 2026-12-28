-- Shared bot system: the objective hold (#388; maintainer 2026-12-28, Q18 / Q25). A creep wave with no visible enemy
-- hero at our base does not pull a bot off the Tormentor (the base assignment) or out of the Roshan / Tormentor mode
-- (the lone pick) when the objective dies before the wave takes a building. The rules are in
-- bots/lib/systems/defend_forecast_rules.lua (CreepKind, WaveCostTime, ObjectiveKillTime, ObjectiveHold); this file
-- reads the game for them, once a second for the team per objective and per wave.
--
-- Game 279 at 37:04 (t=2224): all five Radiant bots on the Tormentor call, a 10-creep wave with no hero at our mid T3;
-- the base assignment gave the rim to Magnus (`base-desire ... 0.00->0.85 why=base-assign was=roshan-tormentor`), he
-- TP'd home, Sniper and Invoker were given it the next two seconds, and the take fell apart.
--
-- Hooks:
--   ObjectiveHold.ForRims  defend.lua basePushWindow.Skip (through DefendForecast.ObjectiveHoldRims): a Tormentor bot is
--                          left out of the base assignment (`base-assign-skip why=objective`). A Roshan bot is already
--                          left out there (DefendLaneRules.BaseAssignSkip why=roshan), so it is not read here.
--   ObjectiveHold.ForSpot  defend_forecast.lua LonePickRead: the objectives whose bots the lone pick leaves out
--                          (DefendForecastRules.LoneObjectivePool).
--
-- Game values: the Tormentor's shield (npc_abilities.txt miniboss_unyielding_shield damage_absorb 4000,
-- regen_per_second 20) through GameValues.Value; the Tormentor has 1 HP behind it (npc_units.txt npc_dota_miniboss
-- StatusHealth 1), so its HP says nothing and the full shield is the pool (an upper bound: a take under way has less
-- left; the shield's bonus per interval is not added, unverified what the interval is). Roshan: his HP when seen (or
-- the team's last read within 10 s), his regeneration, armor and the share of right-clicks that lands from
-- RoshanRules (as the Roshan mode's own kill estimate). Creeps, towers and buildings: the engine's own numbers
-- (GetHealth, GetAttackDamage, GetSecondsPerAttack, GetActualIncomingDamage against the armor of the unit hit), so the
-- creeps' upgrades over the game count. GetActualIncomingDamage is given no attacker, so a siege creep's bonus against
-- buildings, if the engine has one, is not in it (unverified).
--
-- Log: [SHy-DEFEND] t= <team> objective-hold obj=roshan|tormentor at=<rim-lane | lone spot> verdict=hold|pull
-- why=hold|no-wave|heroes|unknown|slow-take|wave-first kill= pool= src=seen|last-seen|shield|unseen regen= dps= hitters=
-- arrive= cost= walk= melee= ranged= siege= super= mega= heroes= creepHp= waveDps= building= bHp= towerDps= ours=
-- oursHp= who=, on a verdict change and every 5 s while it holds. kill= is the time compared: for the Tormentor, while
-- held, the time left to the finish stamped when the hold started (DefendForecastRules.HoldKill). A Tormentor dps=0
-- (kill=inf why=slow-take on every read) would mean GetActualIncomingDamage reads nothing on the shielded 1-HP unit.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/defend_forecast_rules")
local DefendLaneRules = require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
local RoshanRules = require(GetScriptDirectory() .. "/lib/systems/roshan_rules")
local RoshanSpells = require(GetScriptDirectory() .. "/lib/systems/roshan_spells")
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

local ObjectiveHold = {}

-- Our Tormentor mode (mode_assemble_with_humans_generic.lua, BOT_MODE_ASSEMBLE_WITH_HUMANS 15).
local TORMENTOR_MODE = BOT_MODE_ASSEMBLE_WITH_HUMANS or 15
local SHIELD = "miniboss_unyielding_shield"
-- Map-scale choices: a hitter this close to the objective walks no more (its attack range is added); the Tormentor
-- handle is looked for this close to its spot; our lane creeps this close to the building fight the wave; our towers
-- this close to it shoot the wave (the two T4s stand within it); a lone-pick spot's wave is the enemy creeps this close
-- to it (Utils.HG_WAVE_RADIUS, the high-ground creep read's radius); enemy heroes this close to the wave are with it.
local HIT_REACH = 300
local TORMENTOR_FIND = 1600
local OURS_RADIUS = 1200
local TOWER_REACH = 1000
local SPOT_RADIUS = 2600
local HERO_RADIUS = 1600
-- An "early" rim's next wave: the enemy creeps this close to its enemy lane front (defend.lua WAVE_FRONT_RADIUS).
local FRONT_RADIUS = 1200
-- A hold is "held" on the next read while it is this fresh (ObjectiveHold's latch); its line repeats this often.
local HELD_FRESH = 2.5
local LOG_EVERY = 5
local LANE_LABEL = { [LANE_TOP or 1] = "top", [LANE_MID or 2] = "mid", [LANE_BOT or 3] = "bot", base = "base" }

local teams = {}
local function State()
	local team = GetTeam()
	local st = teams[team]
	if st == nil then
		st = { objectives = {}, waves = {}, holds = {}, roshMax = nil }
		teams[team] = st
	end
	return st
end

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

local function TeamName()
	return GetTeam() == TEAM_DIRE and "dire" or "radiant"
end

local function Num(value)
	if value == nil then
		return "-"
	end
	if value == math.huge then
		return "inf"
	end
	return string.format("%.0f", value)
end

-- The objective a bot is on: "roshan" (the Roshan mode, or its live team call: mode_roshan_generic.lua publishes the
-- bot's desire each think), "tormentor" (our Tormentor mode), or nil.
function ObjectiveHold.Kind(member)
	local mode = member:GetActiveMode()
	if mode == BOT_MODE_ROSHAN then
		return "roshan"
	end
	if mode == TORMENTOR_MODE then
		return "tormentor"
	end
	if
		DotaTime() - (member._roshDesireAt or -999) <= 1
		and (member._roshDesireNow or 0) >= Rules.LONE_COMMIT_DESIRE
	then
		return "roshan"
	end
	return nil
end

local function SecondsPerAttack(unit)
	local spa = unit:GetSecondsPerAttack()
	if spa == nil or spa <= 0 then
		return nil
	end
	return spa
end

local function FindTormentor(loc)
	for _, unit in pairs(GetUnitList(UNIT_LIST_NEUTRAL_CREEPS) or {}) do
		if
			Fu.IsValid(unit)
			and unit:IsAlive()
			and string.find(unit:GetUnitName() or "", "miniboss", 1, true) ~= nil
			and GetUnitToLocationDistance(unit, loc) <= TORMENTOR_FIND
		then
			return unit
		end
	end
	return nil
end

-- The objective's kill read for the team, once a second: { kill (nil: unknown), pool, src, regen, dps, hitters, arrive,
-- who }.
local function ObjectiveRead(kind)
	local st = State()
	local now = DotaTime()
	local cached = st.objectives[kind]
	if cached ~= nil and now - cached.at < 1 then
		return cached
	end
	local read = { at = now, kind = kind, dps = 0, hitters = 0, arrive = 0, who = {} }
	local unit, loc, pool, regen, src = nil, nil, nil, 0, "unseen"
	local states = Fu.Utils.GameStates or {}
	if kind == "roshan" then
		loc = Fu.GetCurrentRoshanLocation()
		local rosh = states.roshHandle
		if Fu.IsValid(rosh) and rosh:IsAlive() and rosh:CanBeSeen() then
			unit, loc, src = rosh, rosh:GetLocation(), "seen"
			pool = rosh:GetHealth()
			st.roshMax = rosh:GetMaxHealth()
		else
			local seen = states.roshSeenHp ~= nil and states.roshSeenHp[GetTeam()] or nil
			if seen ~= nil and now - (seen.at or -999) <= 10 and st.roshMax ~= nil then
				pool, src = (seen.ratio or 1) * st.roshMax, "last-seen"
			end
		end
		regen = RoshanRules.REGEN
	else
		loc = Fu.GetTormentorLocation(GetTeam())
		unit = loc ~= nil and FindTormentor(loc) or nil
		if unit ~= nil then
			pool, src = GameValues.Value(SHIELD, "damage_absorb"), "shield"
			regen = GameValues.Value(SHIELD, "regen_per_second") or 0
		end
	end
	local hitters = {}
	if loc ~= nil then
		-- Team slots (GetTeamMember takes a slot 1..5, not a player ID).
		for i = 1, #GetTeamPlayers(GetTeam()) do
			local member = GetTeamMember(i)
			if member ~= nil and Fu.IsValid(member) and member:IsAlive() and not member:IsIllusion() then
				local dist = GetUnitToLocationDistance(member, loc)
				local reach = math.max(member:GetAttackRange() or 0, 0) + HIT_REACH
				local on
				if IsPlayerBot(member:GetPlayerID()) then
					on = ObjectiveHold.Kind(member) == kind
				else
					-- A human counts while at the objective.
					on = dist <= reach
				end
				-- No damage read while the pool is unknown (no kill time then): only the names.
				local spa = pool ~= nil and SecondsPerAttack(member) or nil
				if on and spa == nil then
					read.who[#read.who + 1] = ShortName(member)
				elseif on then
					local damage = member:GetAttackDamage() or 0
					local dps
					if kind == "roshan" then
						dps = damage / spa * RoshanRules.ARMOR_THROUGH * RoshanRules.HIT_SHARE
							+ (RoshanSpells.SpellDps(member) or 0)
					elseif unit ~= nil then
						dps = (unit:GetActualIncomingDamage(damage, DAMAGE_TYPE_PHYSICAL) or 0) / spa
					else
						dps = 0
					end
					local eta = math.max(0, dist - reach) / math.max(100, member:GetCurrentMovementSpeed() or 300)
					hitters[#hitters + 1] = { eta = eta, dps = dps }
					read.dps = read.dps + dps
					read.arrive = math.max(read.arrive, eta)
					read.who[#read.who + 1] = ShortName(member)
				end
			end
		end
	end
	read.hitters = #hitters
	read.pool, read.src, read.regen = pool, src, regen
	if pool ~= nil and #hitters > 0 then
		read.kill = Rules.ObjectiveKillTime(pool, regen, hitters)
	end
	st.objectives[kind] = read
	return read
end

local function IsLaneCreep(unit)
	local name = unit:GetUnitName() or ""
	return string.find(name, "creep_", 1, true) ~= nil or string.find(name, "siege", 1, true) ~= nil
end

-- Our building the wave walks at: the nearest alive one to the wave's middle (a tower, a barracks, a filler or the
-- Ancient; not a shrine or another building) that can be hit (not invulnerable).
local function TargetBuilding(center)
	local best, bestDist = nil, math.huge
	for _, building in pairs(GetUnitList(UNIT_LIST_ALLIED_BUILDINGS) or {}) do
		if Fu.IsValid(building) and building:IsAlive() and not building:IsInvulnerable() then
			local name = building:GetUnitName() or ""
			if
				building:IsTower()
				or building:IsFort()
				or string.find(name, "_rax_", 1, true) ~= nil
				or string.find(name, "fillers", 1, true) ~= nil
			then
				local dist = GetUnitToLocationDistance(building, center)
				if dist < bestDist then
					best, bestDist = building, dist
				end
			end
		end
	end
	return best
end

-- The wave read for key (a rim, a lone spot), once a second: its creeps by kind, HP and damage, visible enemy heroes with
-- it, the building it walks at and what defends that (our towers in reach, our lane creeps there), and cost
-- (DefendForecastRules.WaveCostTime). units: the wave's enemy creeps.
local function WaveRead(key, units)
	local st = State()
	local now = DotaTime()
	local cached = st.waves[key]
	if cached ~= nil and now - cached.at < 1 then
		return cached
	end
	local read = {
		at = now,
		kinds = { melee = 0, ranged = 0, siege = 0, super = 0, mega = 0 },
		creeps = {},
		creepHp = 0,
		rawDps = 0,
		buildingDps = 0,
		walk = 0,
		towerDps = 0,
		ours = 0,
		oursHp = 0,
		oursDps = 0,
		heroes = 0,
		cost = math.huge,
	}
	local sx, sy = 0, 0
	for _, unit in ipairs(units or {}) do
		if Fu.IsValid(unit) and unit:IsAlive() then
			read.creeps[#read.creeps + 1] = unit
			local loc = unit:GetLocation()
			sx, sy = sx + loc.x, sy + loc.y
		end
	end
	if #read.creeps == 0 then
		st.waves[key] = read
		return read
	end
	local center = Vector(sx / #read.creeps, sy / #read.creeps, 0)
	read.heroes = #(Fu.GetLastSeenEnemiesNearLoc(center, HERO_RADIUS) or {})
	local building = TargetBuilding(center)
	read.building = building
	local walkSum = 0
	for _, unit in ipairs(read.creeps) do
		local kind = Rules.CreepKind(unit:GetUnitName())
		read.kinds[kind] = read.kinds[kind] + 1
		read.creepHp = read.creepHp + (unit:GetHealth() or 0)
		local spa = SecondsPerAttack(unit)
		if spa ~= nil then
			local damage = unit:GetAttackDamage() or 0
			read.rawDps = read.rawDps + damage / spa
			if building ~= nil then
				read.buildingDps = read.buildingDps
					+ (building:GetActualIncomingDamage(damage, DAMAGE_TYPE_PHYSICAL) or 0) / spa
			end
		end
		if building ~= nil then
			local gap = GetUnitToUnitDistance(unit, building)
				- (unit:GetAttackRange() or 0)
				- (building:GetBoundingRadius() or 0)
			walkSum = walkSum + math.max(0, gap) / DefendLaneRules.CREEP_SPEED
		end
	end
	read.walk = walkSum / #read.creeps
	if building ~= nil then
		local sample = read.creeps[1]
		for _, tower in pairs(GetUnitList(UNIT_LIST_ALLIED_BUILDINGS) or {}) do
			if
				Fu.IsValid(tower)
				and tower:IsAlive()
				and tower:IsTower()
				and GetUnitToUnitDistance(tower, building) <= TOWER_REACH
			then
				local spa = SecondsPerAttack(tower)
				if spa ~= nil then
					read.towerDps = read.towerDps
						+ (sample:GetActualIncomingDamage(tower:GetAttackDamage() or 0, DAMAGE_TYPE_PHYSICAL) or 0)
							/ spa
				end
			end
		end
		for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
			if
				Fu.IsValid(unit)
				and unit:IsAlive()
				and IsLaneCreep(unit)
				and GetUnitToUnitDistance(unit, building) <= OURS_RADIUS
			then
				read.ours = read.ours + 1
				read.oursHp = read.oursHp + (unit:GetHealth() or 0)
				local spa = SecondsPerAttack(unit)
				if spa ~= nil then
					read.oursDps = read.oursDps + (unit:GetAttackDamage() or 0) / spa
				end
			end
		end
		read.buildingHp = building:GetHealth()
		read.cost = Rules.WaveCostTime({
			walk = read.walk,
			creepHp = read.creepHp,
			buildingDps = read.buildingDps,
			rawDps = read.rawDps,
			buildingHp = read.buildingHp,
			towerDps = read.towerDps,
			oursHp = read.oursHp,
			oursDps = read.oursDps,
		})
	end
	st.waves[key] = read
	return read
end

-- The hold for objective kind against the wave at key, once a second; logs on a verdict change and every LOG_EVERY s
-- while it holds. Returns hold.
local function Decide(kind, key, label, units)
	local st = State()
	local now = DotaTime()
	local holdKey = kind .. "|" .. key
	local last = st.holds[holdKey]
	if last ~= nil and last.at == now then
		return last.hold
	end
	local objective = ObjectiveRead(kind)
	local wave = WaveRead(key, units)
	local held = last ~= nil and last.hold and now - last.at <= HELD_FRESH
	-- The Tormentor's pool is its full shield on every read: a held take keeps the finish time it was held with
	-- (DefendForecastRules.HoldKill). Roshan's HP read counts down by itself.
	local kill, finishAt = objective.kill, nil
	if objective.src == "shield" then
		kill, finishAt = Rules.HoldKill(objective.kill, objective.hitters, now, held and last or nil)
	end
	local hold, why = Rules.ObjectiveHold({
		heroes = wave.heroes,
		creeps = #wave.creeps,
		kill = kill,
		cost = wave.cost,
		held = held,
	})
	local logAt = last ~= nil and last.logAt or -999
	local changed = last == nil or last.why ~= why or last.hold ~= hold
	if changed or hold and now - logAt >= LOG_EVERY then
		logAt = now
		pcall(
			print,
			string.format(
				"[SHy-DEFEND] t=%.0f %s objective-hold obj=%s at=%s verdict=%s why=%s kill=%s pool=%s src=%s regen=%s dps=%s hitters=%d arrive=%s cost=%s walk=%s melee=%d ranged=%d siege=%d super=%d mega=%d heroes=%d creepHp=%s waveDps=%s building=%s bHp=%s towerDps=%s ours=%d oursHp=%s who=%s",
				now,
				TeamName(),
				kind,
				label,
				hold and "hold" or "pull",
				why,
				Num(kill),
				Num(objective.pool),
				objective.src,
				Num(objective.regen),
				Num(objective.dps),
				objective.hitters,
				Num(objective.arrive),
				Num(wave.cost),
				Num(wave.walk),
				wave.kinds.melee,
				wave.kinds.ranged,
				wave.kinds.siege,
				wave.kinds.super,
				wave.kinds.mega,
				wave.heroes,
				Num(wave.creepHp),
				Num(wave.buildingDps),
				wave.building ~= nil and (string.gsub(wave.building:GetUnitName() or "?", "npc_dota_", "")) or "-",
				Num(wave.buildingHp),
				Num(wave.towerDps),
				wave.ours,
				Num(wave.oursHp),
				#objective.who > 0 and table.concat(objective.who, ",") or "-"
			)
		)
	end
	st.holds[holdKey] = {
		at = now,
		hold = hold,
		why = why,
		logAt = logAt,
		finishAt = hold and finishAt or nil,
		hitters = objective.hitters,
	}
	return hold
end

local function Guard(fn, ...)
	local ok, result = pcall(fn, ...)
	if ok then
		return result
	end
	if not ObjectiveHold._errorLogged then
		ObjectiveHold._errorLogged = true
		print(string.format("[SHy-ERROR] t=%.0f objective-hold: %s", DotaTime(), tostring(result)))
	end
	return nil
end

-- The enemy lane creeps within radius of loc.
local function CreepsNear(loc, radius)
	local units = {}
	if loc == nil then
		return units
	end
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMY_CREEPS) or {}) do
		if
			Fu.IsValid(unit)
			and unit:IsAlive()
			and IsLaneCreep(unit)
			and GetUnitToLocationDistance(unit, loc) <= radius
		then
			units[#units + 1] = unit
		end
	end
	return units
end

-- The base assignment (defend.lua BaseAssignment, before AssignRims): does the hold keep member off every threatened
-- rim? rims: the assignment's rims, each with why (DefendLaneRules.RimThreat), lane, loc (the rim spot) and front
-- (its enemy lane front: the next wave, for an "early" rim). The wave is read here from those spots (the creeps within
-- the rim's wave radius, else those at its front), so the assignment itself is not changed. A rim with enemy heroes or
-- the Ancient losing HP pulls everyone (BaseAssignSkip): no hold, and no objective-hold line for it.
local function RimsRead(member, rims)
	local kind = ObjectiveHold.Kind(member)
	if kind ~= "tormentor" then
		return false
	end
	for _, rim in ipairs(rims or {}) do
		if rim.why == "heroes" or rim.why == "ancient-hit" then
			return false
		end
	end
	local any = false
	for _, rim in ipairs(rims or {}) do
		if rim.why ~= nil then
			local units = CreepsNear(rim.loc, DefendLaneRules.HIGH_GROUND_RADIUS)
			if #units == 0 then
				units = CreepsNear(rim.front, FRONT_RADIUS)
			end
			if
				not Decide(
					kind,
					"rim:" .. tostring(rim.lane),
					"rim-" .. tostring(LANE_LABEL[rim.lane] or rim.lane),
					units
				)
			then
				return false
			end
			any = true
		end
	end
	return any
end
function ObjectiveHold.ForRims(member, rims)
	return Guard(RimsRead, member, rims) == true
end

-- The lone pick at loc (a building: our T3 / T4 / Ancient), tag its kind ("hg-creeps", "ancient-creeps"); kinds: the
-- objectives the pick's bots are on ({ [kind] = true }). Returns { [kind] = true } for each one the hold keeps.
local function SpotRead(loc, tag, kinds)
	local held = {}
	local units = CreepsNear(loc, SPOT_RADIUS)
	local key = "spot:" .. tostring(tag) .. ":" .. math.floor(loc.x / 400) .. ":" .. math.floor(loc.y / 400)
	for kind in pairs(kinds or {}) do
		if Decide(kind, key, tostring(tag), units) then
			held[kind] = true
		end
	end
	return held
end
function ObjectiveHold.ForSpot(loc, tag, kinds)
	return Guard(SpotRead, loc, tag, kinds) or {}
end

return ObjectiveHold
