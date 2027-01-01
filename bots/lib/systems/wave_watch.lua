-- Wave watch (#333): an enemy lane wave walking to our outermost T1/T2 with nobody on it is claimed by one bot of the
-- team before it hits the tower. Game 099: Radiant mid T2 hit at t=1203 by `creeps=9 heroes=0`, bottom T1 at t=1224;
-- the defend mode only reacts once the building is hit.
-- One state per team, rebuilt at most every REFRESH seconds by whichever bot of that team asks first (every bot runs
-- in one Lua state and `require` caches this module once, like bots/lib/systems/danger_map.lua). The rules are in
-- bots/lib/systems/wave_watch_rules.lua (pure, tested).
--   WaveWatch.Update()          rebuild the team's waves and claims when due (farm GetDesire calls it)
--   WaveWatch.ClaimFor(bot)     the claim this bot holds (it takes it by asking): { lane, tier, loc, how, tpTo, ... }
--   WaveWatch.EnemyCreepsNear(loc, radius)   enemy lane creeps seen near loc in the last scan
--   WaveWatch.BaseDepth(loc, lane)           a lane wave's distance to our Ancient, and whether it is deep (2026-12-24)
--   WaveWatch.NoteLaneFarm / PickLaneFarm / LaneFarmBy   which bot has a lane's wave (2026-12-24, game 245)
--   WaveWatch.WalkClaim(bot)                 the claim that keeps the bot walking: no creeps, camp or rune on the way
--   WaveWatch.FountainTower(bot, own)        the tower a bot leaving the fountain should land at (2026-12-26); it
--                                            makes his wave claim there (kind=fountain, game 257)
-- Logs: [SHy-FARM] wave-claim (the claimer took it), wave-result (the claim ended), wave-skip (a threat nobody takes),
-- wave-claim-resume (the claimer is back after another mode), wave-gather-keep (a Roshan gather bot kept: the fit),
-- wave-claim-skip why=fog|danger (a TP claim refused by the danger read at its target; at=recheck: asked again on the
-- walk), wave-claim-tp-recheck (the refused TP is allowed now), wave-skip why=split-send (the split defence sent a bot).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local DangerMap = require(GetScriptDirectory() .. "/lib/systems/danger_map")
local Rules = require(GetScriptDirectory() .. "/lib/systems/wave_watch_rules")
-- The Roshan take's group fit (#87's bots/lib/systems/roshan_rules.lua). Optional: a build without it keeps the count
-- rule of Rules.RoshanSpare. Asked once.
local roshanRulesLoaded, RoshanRules = false, nil
local function GetRoshanRules()
	if not roshanRulesLoaded then
		roshanRulesLoaded = true
		local ok, module = pcall(require, GetScriptDirectory() .. "/lib/systems/roshan_rules")
		if ok and type(module) == "table" and type(module.GroupFit) == "function" then
			RoshanRules = module
		end
	end
	return RoshanRules
end

local WaveWatch = { byTeam = {}, REFRESH = 1, Rules = Rules }

local WAVE_RADIUS = 1200 -- creeps this close to the enemy lane front are one wave
local OWN_RADIUS = 900 -- our creeps this close to the wave fight it
local LANE_NAMES = { [1] = "top", [2] = "mid", [3] = "bot" }
local LANE_TOWERS = nil

local function LaneName(lane)
	return LANE_NAMES[lane] or tostring(lane)
end

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

local function IsLaneCreepName(name)
	return name ~= nil
		and (
			string.find(name, "creep_goodguys", 1, true) ~= nil
			or string.find(name, "creep_badguys", 1, true) ~= nil
			or string.find(name, "goodguys_siege", 1, true) ~= nil
			or string.find(name, "badguys_siege", 1, true) ~= nil
		)
end

local function Dist(ax, ay, bx, by)
	local dx, dy = ax - bx, ay - by
	return math.sqrt(dx * dx + dy * dy)
end

-- Our outermost living lane tower among T1 and T2 on lane: the tower and its tier (nil: both are down).
local function OuterTower(team, lane)
	LANE_TOWERS = LANE_TOWERS
		or {
			[LANE_TOP] = { TOWER_TOP_1, TOWER_TOP_2 },
			[LANE_MID] = { TOWER_MID_1, TOWER_MID_2 },
			[LANE_BOT] = { TOWER_BOT_1, TOWER_BOT_2 },
		}
	for tier, id in ipairs(LANE_TOWERS[lane] or {}) do
		local tower = id ~= nil and GetTower(team, id) or nil
		if tower ~= nil and tower:IsAlive() then
			return tower, tier
		end
	end
	return nil, nil
end

-- Visible lane creeps of a unit list as { x =, y =, siege =, speed = }.
local function LaneCreeps(listId)
	local list = {}
	for _, unit in pairs(GetUnitList(listId) or {}) do
		if unit ~= nil and unit:IsAlive() then
			local name = unit:GetUnitName()
			if IsLaneCreepName(name) then
				local loc = unit:GetLocation()
				list[#list + 1] = {
					x = loc.x,
					y = loc.y,
					siege = string.find(name, "siege", 1, true) ~= nil,
					speed = unit:GetCurrentMovementSpeed() or 0,
				}
			end
		end
	end
	return list
end

local function CountNear(list, x, y, radius)
	local n = 0
	for _, c in ipairs(list) do
		if Dist(c.x, c.y, x, y) <= radius then
			n = n + 1
		end
	end
	return n
end

-- The enemy wave on lane: the visible enemy lane creeps within WAVE_RADIUS of the enemy's lane front.
local function LaneWave(creeps, lane)
	local front = GetLaneFrontLocation(GetOpposingTeam(), lane, 0)
	if front == nil then
		return nil
	end
	local n, sx, sy, siege, speed = 0, 0, 0, false, nil
	for _, c in ipairs(creeps) do
		if Dist(c.x, c.y, front.x, front.y) <= WAVE_RADIUS then
			n = n + 1
			sx, sy = sx + c.x, sy + c.y
			siege = siege or c.siege
			if c.speed > 0 and (speed == nil or c.speed < speed) then
				speed = c.speed
			end
		end
	end
	if n == 0 then
		return nil
	end
	return { n = n, x = sx / n, y = sy / n, siege = siege, speed = speed }
end

local function AlliesNear(allies, x, y, radius, except)
	local n = 0
	for _, ally in ipairs(allies) do
		if ally.unit ~= except and Dist(ally.x, ally.y, x, y) <= radius then
			n = n + 1
		end
	end
	return n
end

local function SeenNear(loc)
	return #Fu.GetLastSeenEnemiesNearLoc(loc, 1600) + DangerMap.SeenDanger(loc)
end

local PUSH_MODES = nil
local function PushModeLane(mode)
	PUSH_MODES = PUSH_MODES
		or {
			[BOT_MODE_PUSH_TOWER_TOP] = LANE_TOP,
			[BOT_MODE_PUSH_TOWER_MID] = LANE_MID,
			[BOT_MODE_PUSH_TOWER_BOT] = LANE_BOT,
		}
	return PUSH_MODES[mode]
end

-- Is this allied bot in the team's push group: in a push mode, or raised into a group push in the last 2s (the strength
-- push's join, bot._strengthPushAt; #87's advantage windows and group pushes, bot._groupPushJoin)?
local function InPushGroup(unit, now)
	if PushModeLane(unit:GetActiveMode()) ~= nil then
		return true
	end
	if now - (unit._strengthPushAt or -999) <= 2 then
		return true
	end
	local join = unit._groupPushJoin
	return join ~= nil and now - (join.at or -999) <= 2
end

-- The team's push: { active = Rules.PUSH_GROUP or more allied bots in the push group, size, names = { [unitName] =
-- true }, lane = the lane most of them push (push modes), tier = the enemy's outermost living tower tier on it (4: none
-- left, the base) }.
local ENEMY_LANE_TOWERS = nil
local function PushGroupState(team, now)
	local push = { active = false, size = 0, names = {}, lane = nil, tier = nil }
	local laneCount = {}
	local group, others = {}, {}
	for i = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(i)
		if
			member ~= nil
			and not member:IsNull()
			and member:IsAlive()
			and member:IsBot()
			and not member:IsIllusion()
			and not Fu.IsMeepoClone(member)
		then
			local loc = member:GetLocation()
			if InPushGroup(member, now) then
				push.size = push.size + 1
				push.names[member:GetUnitName()] = true
				group[#group + 1] = { x = loc.x, y = loc.y }
				local lane = PushModeLane(member:GetActiveMode())
				if lane ~= nil then
					laneCount[lane] = (laneCount[lane] or 0) + 1
					if push.lane == nil or laneCount[lane] > laneCount[push.lane] then
						push.lane = lane
					end
				end
			else
				others[#others + 1] = { name = member:GetUnitName(), x = loc.x, y = loc.y }
			end
		end
	end
	-- A bot standing with 2+ of the group (in farm mode next to the push) is in it too (Rules.NearPushGroup).
	for _, other in ipairs(others) do
		if Rules.NearPushGroup(other.x, other.y, group) then
			push.size = push.size + 1
			push.names[other.name] = true
		end
	end
	push.active = push.size >= Rules.PUSH_GROUP
	if push.active and push.lane ~= nil then
		ENEMY_LANE_TOWERS = ENEMY_LANE_TOWERS
			or {
				[LANE_TOP] = { TOWER_TOP_1, TOWER_TOP_2, TOWER_TOP_3 },
				[LANE_MID] = { TOWER_MID_1, TOWER_MID_2, TOWER_MID_3 },
				[LANE_BOT] = { TOWER_BOT_1, TOWER_BOT_2, TOWER_BOT_3 },
			}
		push.tier = 4
		for tier, id in ipairs(ENEMY_LANE_TOWERS[push.lane] or {}) do
			local tower = GetTower(GetOpposingTeam(), id)
			if tower ~= nil and tower:IsAlive() then
				push.tier = tier
				break
			end
		end
	end
	return push
end

-- A module of bots/lib/systems another script has loaded (nil: not loaded). Read from package.loaded, not required: the
-- push mode files load push.lua and kill_window.lua, and their windows exist only once those run.
local function Loaded(name)
	local path = GetScriptDirectory() .. "/lib/systems/" .. name
	local pkg = rawget(_G, "package")
	if type(pkg) == "table" and type(pkg.loaded) == "table" then
		return pkg.loaded[path]
	end
	-- No package table in this Lua state (unverified for the game's): require, which returns the cached module.
	local ok, module = pcall(require, path)
	return ok and module or nil
end
-- The team's advantage / wipe / Aegis window (#333, game 103), for Rules.BaseWindow. #87's Push.AdvantageWindow when
-- the build has it: its why, and whether its target is a T4 or the Ancient. Without it: 2+ enemy heroes dead
-- (KillWindow) or our team holds the Aegis (a choice; main has no window of its own). Returns the window's name (nil:
-- none) and baseTarget.
local function TeamWindow(team)
	local Push = Loaded("push")
	if type(Push) == "table" and type(Push.AdvantageWindow) == "function" then
		local ok, why, _, _, baseTarget = pcall(Push.AdvantageWindow, team)
		if ok and why ~= nil then
			return "adv:" .. tostring(why), baseTarget == true
		end
		return nil, false
	end
	local dead = 0
	local KillWindow = Loaded("kill_window")
	if type(KillWindow) == "table" and type(KillWindow.RespawningWithin) == "function" then
		local okDead, n = pcall(KillWindow.RespawningWithin, math.huge)
		dead = okDead and tonumber(n) or 0
	end
	if dead >= 2 then
		return "dead" .. dead, false
	end
	local okAegis, aegis = pcall(Fu.DoesTeamHaveAegis)
	if okAegis and aegis == true then
		return "aegis", false
	end
	return nil, false
end

-- [SHy-FARM] wave-claim-skip why=base-window (#333, game 103): a push-group bot kept in a base window, at the pick
-- (held=0, by= the support the push tier would have sent) or on a claim it held (held=1). Once per lane per 20s.
local function LogBaseWindowSkip(state, lane, tier, eta, now, push, byName, held)
	local key = lane .. "base-window" .. (held and "held" or "")
	if now < (state.skipLogAt[key] or -999) then
		return
	end
	state.skipLogAt[key] = now + 20
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s wave-claim-skip why=base-window lane=%s tier=%d eta=%.0f held=%d window=%s pushTier=%s baseTarget=%s push=%d team=%d",
			now,
			tostring(byName),
			LaneName(lane),
			tier or 0,
			eta or -1,
			held and 1 or 0,
			tostring(push.window),
			tostring(push.tier or "-"),
			tostring(push.baseTarget == true),
			push.size or 0,
			GetTeam()
		)
	)
end

-- The bot the split defence keeps on an open creep-only lane (defend_split.lua SentTo; nil: none). #333, game 245
-- t=2191-2193: Windrunner was sent to our top T1, then this watch claimed the same creeps for Keeper of the Light. The
-- split already counts a claim as the lane's defender; this is the other way round.
local function SplitSent(team, lane)
	local split = Loaded("defend_split")
	if type(split) ~= "table" or type(split.SentTo) ~= "function" then
		return nil
	end
	local ok, name = pcall(split.SentTo, team, lane)
	return ok and name or nil
end

local function OnJob(unit, lane)
	local mode = unit:GetActiveMode()
	if mode == BOT_MODE_FARM then
		return true
	end
	return lane == LANE_TOP and mode == BOT_MODE_DEFEND_TOWER_TOP
		or lane == LANE_MID and mode == BOT_MODE_DEFEND_TOWER_MID
		or lane == LANE_BOT and mode == BOT_MODE_DEFEND_TOWER_BOT
end

local FREE_MODES = nil
local function IsFree(unit)
	FREE_MODES = FREE_MODES
		or { [BOT_MODE_FARM] = true, [BOT_MODE_NONE] = true, [BOT_MODE_LANING] = true, [BOT_MODE_ITEM] = true }
	return FREE_MODES[unit:GetActiveMode()] == true
end

local function TpReady(unit)
	local tp = Fu.Utils.GetItemFromFullInventory(unit, "item_tpscroll")
	return tp ~= nil and tp:IsFullyCastable()
end

local function EndClaim(state, lane, claim, why, now)
	state.claims[lane] = nil
	if why == "no-ack" or why == "busy" or why == "heroes" or why == "late" or why == "fog" or why == "danger" then
		state.skip[lane] = state.skip[lane] or {}
		state.skip[lane][claim.unitName] = now + Rules.SKIP_SECONDS
	end
	if not claim.acked then
		-- The picked bot never got to the claim (laning phase, enemy near it, another mode's exit): once per lane per 20s.
		local key = lane .. "drop"
		if now >= (state.skipLogAt[key] or -999) then
			state.skipLogAt[key] = now + 20
			pcall(
				print,
				string.format(
					"[SHy-FARM] t=%.0f %s wave-claim-drop lane=%s tier=%d why=%s mode=%s",
					now,
					claim.byName,
					LaneName(lane),
					claim.tier,
					why,
					claim.unit ~= nil and not claim.unit:IsNull() and tostring(claim.unit:GetActiveMode()) or "-"
				)
			)
		end
		return
	end
	local hpLost = 0
	if claim.towerHp ~= nil then
		hpLost = math.max(0, claim.towerHp - (claim.towerHpMin or claim.towerHp))
	end
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s wave-result lane=%s tier=%d cleared=%s towerHit=%d why=%s lasted=%.0f how=%s kind=%s busyMode=%s arrived=%.0f travelLimit=%.0f atWave=%d inTime=%s",
			now,
			claim.byName,
			LaneName(lane),
			claim.tier,
			why == "cleared" and "yes" or "no",
			math.floor(hpLost),
			why,
			now - claim.at,
			claim.how,
			tostring(claim.kind),
			why == "busy" and tostring(claim.busyMode) or "-",
			-- Seconds from the claim to the arrival at the wave (-1: never got there).
			claim.arrivedAt ~= nil and claim.arrivedAt - claim.at or -1,
			Rules.TravelLimit(claim.secs),
			math.floor(math.min(claim.lastAtWave or 99999, 99999)),
			-- #333, 2026-12-24 live: "tower" marks a claim made under Rules.TowerWait.
			tostring(claim.inTime or "-")
		)
	)
end

-- Ends or updates the team's claims (one per lane).
local function TickClaims(state, waves, enemyCreeps, now)
	for lane, claim in pairs(state.claims) do
		local unit = claim.unit
		local alive = unit ~= nil and not unit:IsNull() and unit:IsAlive()
		local towerAlive = claim.tower ~= nil and not claim.tower:IsNull() and claim.tower:IsAlive()
		-- The claimed wave moves along the lane; a wave far from it is the next one, not this.
		local wave = waves[lane]
		if wave ~= nil and Dist(wave.x, wave.y, claim.loc.x, claim.loc.y) <= 1500 then
			claim.loc = Vector(wave.x, wave.y, 0)
		end
		local creepsLeft = CountNear(enemyCreeps, claim.loc.x, claim.loc.y, WAVE_RADIUS)
		if towerAlive then
			local hp = claim.tower:GetHealth()
			claim.towerHpMin = math.min(claim.towerHpMin or hp, hp)
		end
		local atWave = alive and GetUnitToLocationDistance(unit, claim.loc) or math.huge
		claim.lastAtWave = atWave
		-- The time limit at the wave starts on arrival (#333, game 102); before that the travel limit runs.
		if claim.arrivedAt == nil and claim.acked and atWave <= Rules.AT_WAVE then
			claim.arrivedAt = now
		end
		local onJob = alive and OnJob(unit, lane)
		-- A short other mode keeps the claim with this bot (Rules.BUSY_SECONDS, 10s): its farm desire asks for it
		-- again, and `wave-claim-resume` shows the bot came back (#333, game 101 item 2).
		if onJob then
			if claim.busySince ~= nil and claim.acked and now >= (claim.resumeLogAt or -999) then
				claim.resumeLogAt = now + 5
				pcall(
					print,
					string.format(
						"[SHy-FARM] t=%.0f %s wave-claim-resume lane=%s tier=%d away=%.1f busyMode=%s atWave=%d",
						now,
						claim.byName,
						LaneName(lane),
						claim.tier,
						now - claim.busySince,
						tostring(claim.busyMode),
						math.floor(atWave)
					)
				)
			end
			claim.busySince = nil
		elseif claim.busySince == nil and claim.acked then
			claim.busySince = now
			claim.busyMode = alive and unit:GetActiveMode() or nil
		end
		local why = Rules.ClaimEnd({
			age = now - claim.at,
			arrivedFor = claim.arrivedAt ~= nil and now - claim.arrivedAt or nil,
			travelLimit = Rules.TravelLimit(claim.secs),
			acked = claim.acked,
			alive = alive,
			onJob = onJob,
			busyFor = claim.busySince ~= nil and now - claim.busySince or 0,
			atWave = atWave,
			creepsLeft = creepsLeft,
			towerAlive = towerAlive,
			visible = IsLocationVisible(claim.loc),
			seen = SeenNear(claim.loc),
			fountain = claim.kind == "fountain",
			-- The heroes themselves, once each (SeenNear adds DangerMap.SeenDanger, which counts them again).
			fountainSeen = claim.kind == "fountain" and #Fu.GetLastSeenEnemiesNearLoc(claim.loc, 1600) or 0,
		})
		if why ~= nil then
			EndClaim(state, lane, claim, why, now)
		end
	end
end

-- The team's Roshan gather as Rules.RoshanSpare reads it: bots in the Roshan mode, how many of them are at the pit,
-- the gather's minimum and whether Roshan has been hit. nil: no bot in the Roshan mode.
local function RoshanGatherState(team)
	local pit = Fu.GetCurrentRoshanLocation()
	if pit == nil then
		return nil
	end
	local inRoshan, grouped = 0, 0
	local members = {}
	for i = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(i)
		if
			member ~= nil
			and not member:IsNull()
			and member:IsAlive()
			and member:IsBot()
			and member:GetActiveMode() == BOT_MODE_ROSHAN
		then
			inRoshan = inRoshan + 1
			if GetUnitToLocationDistance(member, pit) <= Rules.GATHER_RING then
				grouped = grouped + 1
			end
			members[#members + 1] = member
		end
	end
	if inRoshan == 0 then
		return nil
	end
	local roshan = Fu.Utils.GameStates ~= nil and Fu.Utils.GameStates.roshHandle or nil
	local hit = roshan ~= nil and Fu.Utils.IsValidUnit(roshan) and roshan:GetHealth() < roshan:GetMaxHealth()
	-- The gather's minimum, the rule mode_roshan_generic.lua's GatherMinimum uses (RoshanTakeRules.GatherMinimum): 2 late,
	-- 3 mid, 4 early game; late with every enemy alive, their living number up to 4 (#404 Q42).
	local min = require(GetScriptDirectory() .. "/lib/systems/roshan_take_rules").GatherMinimum(
		Fu.IsLateGame() and "late" or (Fu.IsMidGame() and "mid" or "early"),
		Fu.GetNumOfAliveHeroes(true),
		#(GetTeamPlayers(GetOpposingTeam()) or {})
	)
	return {
		pit = pit,
		inRoshan = inRoshan,
		grouped = grouped,
		min = min,
		hit = hit,
		members = members,
		roshan = roshan,
	}
end

-- The Roshan take's group fit (RoshanRules.GroupFit, #87) of the bots in the Roshan mode without `except`, with the
-- inputs mode_roshan_generic.lua's GroupFitAt gives it: each member's HP, Roshan's damage on them (the last seen
-- estimate, GameStates.roshDpsSeen, else RoshanRules.FALLBACK_DPS), their right-click damage per second, and Roshan's
-- HP (seen, else 6000 + 130 per minute as there). Returns ok (nil: no fit model in this build) and the why.
local function RoshanFitWithout(gather, except)
	local roshanRules = GetRoshanRules()
	if roshanRules == nil then
		return nil, "no-fit-model"
	end
	local states = Fu.Utils.GameStates or {}
	local members, groupDps = {}, 0
	for _, member in ipairs(gather.members or {}) do
		if member ~= except and member:GetUnitName() ~= except:GetUnitName() then
			local secondsPerAttack = member:GetSecondsPerAttack()
			if secondsPerAttack ~= nil and secondsPerAttack > 0 then
				groupDps = groupDps + member:GetAttackDamage() / secondsPerAttack
			end
			members[#members + 1] = {
				hp = member:GetHealth(),
				maxHp = member:GetMaxHealth(),
				roshDps = states.roshDpsSeen or roshanRules.FALLBACK_DPS,
			}
		end
	end
	local roshMax = 6000 + 130 * math.max(0, DotaTime() / 60)
	local roshHp = roshMax
	local roshan = gather.roshan
	if roshan ~= nil and Fu.Utils.IsValidUnit(roshan) and roshan:CanBeSeen() then
		roshHp, roshMax = roshan:GetHealth(), roshan:GetMaxHealth()
	end
	local ok, why = roshanRules.GroupFit({ members = members, groupDps = groupDps, roshHp = roshHp, roshMax = roshMax })
	return ok == true, why
end

-- Candidates for a wave at (x, y) on lane: allied bots out of the laning phase, over half HP, no enemy hero near them,
-- not holding another claim and not skipped for this lane. A bot in a Roshan gather is one only while the gather can
-- spare it (Rules.RoshanSpare). eta: the wave's seconds to the tower (travel may take the TP to make it in time).
-- push: PushGroupState (inPush marks a bot of the team's push group, Rules.PickClaimer).
local function Candidates(state, team, lane, x, y, tower, now, eta, push)
	local list = {}
	local loc = Vector(x, y, 0)
	local towerToWave = GetUnitToLocationDistance(tower, loc)
	local gather = RoshanGatherState(team)
	for i = 1, #(GetTeamPlayers(team) or {}) do
		local member = GetTeamMember(i)
		local skipUntil = member ~= nil and state.skip[lane] ~= nil and state.skip[lane][member:GetUnitName()] or nil
		if
			member ~= nil
			and not member:IsNull()
			and member:IsAlive()
			and member:IsBot()
			and not member:IsIllusion()
			and member.isInLanePhase ~= true
			and not Fu.IsMeepoClone(member)
			and WaveWatch.Holds(state, member:GetUnitName()) == nil
			and (skipUntil == nil or now >= skipUntil)
			and Fu.GetHP(member) > 0.5
			and #(member:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) == 0
		then
			local walkDist = GetUnitToLocationDistance(member, loc)
			local secs, how = Rules.Travel(
				walkDist,
				member:GetCurrentMovementSpeed(),
				TpReady(member),
				towerToWave,
				eta + Rules.ARRIVE_SLACK
			)
			local spare, fitWhy = false, nil
			if gather ~= nil and member:GetActiveMode() == BOT_MODE_ROSHAN then
				local g = {
					inRoshan = gather.inRoshan,
					grouped = gather.grouped,
					min = gather.min,
					atPit = GetUnitToLocationDistance(member, gather.pit) <= Rules.GATHER_RING,
					hit = gather.hit,
				}
				-- The fit only when the count would let it go (#333, game 101 t=1596-1613: the spare broke the take's
				-- tank check).
				if Rules.RoshanSpare(g) then
					g.fitWithout, fitWhy = RoshanFitWithout(gather, member)
					spare = Rules.RoshanSpare(g)
					local key = lane .. "gather-fit"
					if not spare and now >= (state.skipLogAt[key] or -999) then
						state.skipLogAt[key] = now + 20
						pcall(
							print,
							string.format(
								"[SHy-FARM] t=%.0f %s wave-gather-keep lane=%s inRoshan=%d min=%d why=%s",
								now,
								ShortName(member),
								LaneName(lane),
								gather.inRoshan,
								gather.min,
								tostring(fitWhy)
							)
						)
					end
				end
			end
			list[#list + 1] = {
				unit = member,
				core = Fu.IsCore(member),
				farming = member:GetActiveMode() == BOT_MODE_FARM,
				free = IsFree(member),
				gather = spare,
				fitWhy = fitWhy,
				inPush = push ~= nil and push.names[member:GetUnitName()] == true,
				secs = secs,
				how = how,
				-- The walk's seconds, for a refused TP at a wave at the tower (Rules.WalkersOnly's walkTp).
				walkSecs = Rules.Travel(walkDist, member:GetCurrentMovementSpeed(), false, 0),
			}
		end
	end
	return list
end

-- extra: more key=value fields for the line (nil: none).
local function LogSkip(state, lane, tier, eta, why, now, extra)
	local key = lane .. why
	if now < (state.skipLogAt[key] or -999) then
		return
	end
	state.skipLogAt[key] = now + 20
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f team=%d wave-skip lane=%s tier=%d eta=%.0f why=%s%s",
			now,
			GetTeam(),
			LaneName(lane),
			tier,
			eta,
			why,
			extra ~= nil and (" " .. extra) or ""
		)
	)
end

-- The danger read before a TP claim (Rules.TpClaimCheck; #333, game 120): at the TP spot (our tower) and at the wave.
-- Returns ok, why ("fog" | "danger") and the numbers for the log.
local function TpCheck(tier, tower, waveLoc, bot)
	local towerLoc = tower:GetLocation()
	local info = {
		missing = DangerMap.Missing(),
		-- The fog rule counts only the missing that could reach the tower or the wave (#333, 2026-12-24 live t=1870).
		missingNear = Rules.MissingNear(DangerMap.Enemies(), { towerLoc, waveLoc }),
		riverSide = Rules.RiverSide(tier, DangerMap.FarSide(waveLoc)),
		dangerTower = DangerMap.Danger(towerLoc),
		dangerWave = DangerMap.Danger(waveLoc),
		strength = 1 + DangerMap.AlliesNear(towerLoc, DangerMap.Rules.ALLY_RADIUS, bot),
		strictness = DangerMap.Strictness,
	}
	info.danger = math.max(info.dangerTower, info.dangerWave)
	local ok, why = Rules.TpClaimCheck(info)
	return ok, why, info
end

-- [SHy-FARM] wave-claim-skip why=fog|danger (#333, game 120): a TP claim refused at the pick (at=pick, once per lane
-- and reason per 20s) or at the TP cast (at=cast, the claim ends with it).
local function LogTpSkip(state, lane, tier, why, at, byName, kind, info, now)
	local key = lane .. "tp-" .. why .. at
	if now < (state.skipLogAt[key] or -999) then
		return
	end
	state.skipLogAt[key] = now + 20
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s wave-claim-skip why=%s lane=%s tier=%d how=tp at=%s kind=%s missing=%d missingNear=%d riverSide=%s danger=%d dangerTower=%d dangerWave=%d strength=%d",
			now,
			tostring(byName),
			why,
			LaneName(lane),
			tier or 0,
			at,
			tostring(kind),
			info.missing or 0,
			info.missingNear or -1,
			tostring(info.riverSide == true),
			info.danger or 0,
			info.dangerTower or 0,
			info.dangerWave or 0,
			info.strength or 0
		)
	)
end

-- [SHy-FARM] tp-fog-pass (#333, 2026-12-24 live): the near count let a TP through (at the pick or the cast) that the
-- whole missing count would refuse (Rules.TpFogPass). At most once per 10s per bot.
local function LogFogPass(state, lane, tier, bot, info, now)
	if not Rules.TpFogPass(info) then
		return
	end
	local name = ShortName(bot)
	state.fogPassLogAt = state.fogPassLogAt or {}
	if now < (state.fogPassLogAt[name] or -999) then
		return
	end
	state.fogPassLogAt[name] = now + 10
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s tp-fog-pass lane=%s tier=%d missing=%d missingNear=%d danger=%d strength=%d",
			now,
			name,
			LaneName(lane),
			tier or 0,
			info.missing or 0,
			info.missingNear or 0,
			info.danger or 0,
			info.strength or 0
		)
	)
end

-- The fastest candidate's travel for the wave-skip line: "fastest=<name>:<secs>s:<how> n=<candidates>".
local function FastestText(candidates)
	local best = nil
	for _, c in ipairs(candidates) do
		if best == nil or c.secs < best.secs then
			best = c
		end
	end
	if best == nil then
		return "n=0"
	end
	return string.format("fastest=%s:%.0fs:%s n=%d", ShortName(best.unit), best.secs, best.how, #candidates)
end

-- Is the tower being hit? Its HP lower than at the last scan (Rules.PushPickWorth). Updates the stored HP on every
-- scan. WasRecentlyDamagedByCreep can't answer for a tower: the engine refuses it on a unit that is not a bot
-- ("isn't a bot!" warning, #348; docs/BOT_API_RUNTIME.md).
-- The third value is the tower's HP lost per second over the last few scans (Rules.TowerRate; nil: no earlier scan),
-- for the wave-skip / wave-claim towerSecs= estimate.
local function TowerHitNow(state, lane, tower, now)
	state.towerHp = state.towerHp or {}
	local hp = tower:GetHealth()
	local last = state.towerHp[lane]
	local same = last ~= nil and last.name == tower:GetUnitName()
	local samples = same and last.samples or {}
	state.towerHp[lane] = { hp = hp, name = tower:GetUnitName(), samples = samples }
	local rate = Rules.TowerRate(samples, hp, now)
	if same and hp < last.hp then
		return true, "hp", rate
	end
	return false, nil, rate
end

-- The tower's estimate for the logs: " towerHp= towerRate= towerSecs= wait=" (HP share, HP lost per second, seconds
-- left at that rate, and Rules.TowerWait's limit; -1: none).
local function TowerText(towerHp, rate, hp, wait)
	return string.format(
		" towerHp=%.2f towerRate=%.0f towerSecs=%.0f wait=%.0f",
		towerHp,
		rate or -1,
		(rate ~= nil and rate > 0) and hp / rate or -1,
		wait or -1
	)
end

-- Our Ancient and lane towers for the farm's lane-wave depth (#333, 2026-12-24 decision; WaveWatch.BaseDepth), read
-- with every scan. state.towers[lane][tier] = { x, y, alive } for T1-T3. A spot is kept after the tower falls (GetTower
-- gives nil then), so "past our T2" still reads where the T2 stood.
local BASE_TOWERS = nil
local function ReadTowers(state, team)
	BASE_TOWERS = BASE_TOWERS
		or {
			[LANE_TOP] = { TOWER_TOP_1, TOWER_TOP_2, TOWER_TOP_3 },
			[LANE_MID] = { TOWER_MID_1, TOWER_MID_2, TOWER_MID_3 },
			[LANE_BOT] = { TOWER_BOT_1, TOWER_BOT_2, TOWER_BOT_3 },
		}
	if state.ancient == nil then
		local ancient = GetAncient(team)
		if ancient ~= nil then
			local loc = ancient:GetLocation()
			state.ancient = { x = loc.x, y = loc.y }
		end
	end
	state.towers = state.towers or {}
	for lane, ids in pairs(BASE_TOWERS) do
		local spots = state.towers[lane] or {}
		state.towers[lane] = spots
		for tier, id in ipairs(ids) do
			local tower = id ~= nil and GetTower(team, id) or nil
			if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
				local loc = tower:GetLocation()
				spots[tier] = { x = loc.x, y = loc.y, alive = true }
			elseif spots[tier] ~= nil then
				spots[tier].alive = false
			end
		end
	end
end

local function Rebuild(state, team, now)
	local enemyCreeps = LaneCreeps(UNIT_LIST_ENEMY_CREEPS)
	local ownCreeps = LaneCreeps(UNIT_LIST_ALLIED_CREEPS)
	state.enemyCreeps, state.ownCreeps = enemyCreeps, ownCreeps
	state.hitAt = state.hitAt or {}
	local allies = {}
	for _, hero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if hero ~= nil and hero:IsAlive() and not hero:IsIllusion() then
			local loc = hero:GetLocation()
			allies[#allies + 1] = { unit = hero, x = loc.x, y = loc.y }
		end
	end
	local waves = {}
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		waves[lane] = LaneWave(enemyCreeps, lane)
	end
	TickClaims(state, waves, enemyCreeps, now)
	local push = PushGroupState(team, now)
	-- A base window keeps the push group together: no claim for its bots, and a claim one of them holds ends
	-- (Rules.BaseWindow, Rules.BaseWindowDrops; #333, game 103).
	if push.active then
		push.window, push.baseTarget = TeamWindow(team)
	end
	push.base = Rules.BaseWindow({
		active = push.active,
		window = push.window,
		pushTier = push.tier,
		baseTarget = push.baseTarget,
	})
	if push.base then
		for lane, claim in pairs(state.claims) do
			if
				Rules.BaseWindowDrops({
					base = true,
					kind = claim.kind,
					inGroup = push.names[claim.unitName] == true,
					towerTier = claim.tier,
				})
			then
				LogBaseWindowSkip(state, lane, claim.tier, claim.eta, now, push, claim.byName, true)
				EndClaim(state, lane, claim, "base-window", now)
			end
		end
	end
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local wave = waves[lane]
		local tower, tier = OuterTower(team, lane)
		local towerHit, towerHitHow, towerRate = false, nil, nil
		if tower ~= nil then
			towerHit, towerHitHow, towerRate = TowerHitNow(state, lane, tower, now)
			-- For WaveWatch.FountainTower: when this tower last lost health.
			if towerHit then
				state.hitAt[lane] = { name = tower:GetUnitName(), at = now }
			end
		end
		if wave ~= nil and tower ~= nil and state.claims[lane] == nil then
			local loc = Vector(wave.x, wave.y, 0)
			local eta = Rules.Eta(GetUnitToLocationDistance(tower, loc), wave.speed)
			local threat, why = Rules.WaveThreat({
				creeps = wave.n,
				siege = wave.siege,
				own = CountNear(ownCreeps, wave.x, wave.y, OWN_RADIUS),
				eta = eta,
				allies = AlliesNear(allies, wave.x, wave.y, Rules.ALLY_RADIUS, nil),
				seen = SeenNear(loc),
				-- The farm's own danger skip for a lane wave there (our tower's cover counts only the seen enemies).
				danger = DangerMap.FarmSkip(GetBot(), loc, false, true),
				farSide = DangerMap.FarSide(loc),
			})
			local towerHp = tower:GetHealth() / math.max(1, tower:GetMaxHealth())
			local sent = threat and SplitSent(team, lane) or nil
			if sent ~= nil then
				LogSkip(state, lane, tier, eta, "split-send", now, "by=" .. tostring(sent))
			elseif threat and Rules.PushDeepSkip(tier, towerHp, push.active and push.tier or nil) then
				-- #333, game 101: a healthy T1 holds its wave while the team pushes a T3 or deeper.
				LogSkip(
					state,
					lane,
					tier,
					eta,
					"push-deep",
					now,
					string.format("towerHp=%.2f pushLane=%s pushTier=%d", towerHp, LaneName(push.lane), push.tier)
				)
			elseif threat then
				local candidates = Candidates(state, team, lane, wave.x, wave.y, tower, now, eta, push)
				-- Nobody who arrives within eta + Rules.ARRIVE_SLACK: the wave is left to the defend mode (why=nobody-in-time).
				-- A wave at the tower waits longer for a free bot (Rules.TowerWait; #333, 2026-12-24 live, t=1336): the
				-- defend mode cuts a creep-only push, so nobody else comes. The Travel limit stays eta + ARRIVE_SLACK, so
				-- a bot with a faster TP still takes it.
				local towerWait = Rules.TowerWait(eta, towerHit, towerHp)
				local pick, kind, blocked, inTime = Rules.PickClaimer(candidates, eta, push, towerWait)
				-- A TP claim re-reads the danger at its target first (#333, game 120); refused, the walkers may take it.
				-- Passed, its read goes on the wave-claim line (tpDanger=, tpMissing=).
				local tpRead = nil
				if pick ~= nil and candidates[pick].how == "tp" then
					local okTp, tpWhy, tpInfo = TpCheck(tier, tower, loc, candidates[pick].unit)
					if okTp then
						tpRead = tpInfo
					else
						LogTpSkip(state, lane, tier, tpWhy, "pick", ShortName(candidates[pick].unit), kind, tpInfo, now)
						-- At the tower a refused TP bot may still walk in within the tower's wait (towerWait).
						candidates = Rules.WalkersOnly(candidates, towerWait ~= nil)
						pick, kind, blocked, inTime = Rules.PickClaimer(candidates, eta, push, towerWait)
					end
				end
				if pick == nil and kind == "base-window" then
					-- The push support stays in the base window (#333, game 103); the defend mode has the tower. Logged
					-- only where the push pick would have gone (Rules.PushPickWorth), so the line means a kept pusher.
					if Rules.PushPickWorth(eta, towerHit) then
						LogBaseWindowSkip(state, lane, tier, eta, now, push, ShortName(candidates[blocked].unit), false)
					end
				-- A support out of the push group only for a wave that hurts the tower now (#333, game 102).
				elseif kind == "push" and not Rules.PushPickWorth(eta, towerHit) then
					LogSkip(
						state,
						lane,
						tier,
						eta,
						"push-no-hit",
						now,
						string.format(
							"towerHit=%s pickEta<=%d push=%d by=%s",
							tostring(towerHitHow or false),
							Rules.PUSH_PICK_ETA,
							push.size,
							ShortName(candidates[pick].unit)
						)
					)
				elseif pick == nil then
					LogSkip(
						state,
						lane,
						tier,
						eta,
						kind,
						now,
						FastestText(candidates)
							.. (push.active and string.format(" push=%d", push.size) or "")
							.. TowerText(towerHp, towerRate, tower:GetHealth(), towerWait)
					)
				else
					local c = candidates[pick]
					local claim = {
						lane = lane,
						tier = tier,
						tower = tower,
						towerHp = tower:GetHealth(),
						loc = loc,
						eta = eta,
						creeps = wave.n,
						siege = wave.siege,
						unit = c.unit,
						unitName = c.unit:GetUnitName(),
						byName = ShortName(c.unit),
						kind = kind,
						-- A support out of a push group (kind=push): its farm desire beats the push, and the push yields
						-- (mode_farm_generic.lua FarmMode.WaveClaimDesire, StrengthPush.LaneDesire).
						pushSize = push.active and push.size or 0,
						fitWhy = c.fitWhy,
						how = c.how,
						secs = c.secs,
						tpTo = c.how == "tp" and tower:GetLocation() or nil,
						-- The tower-hit read at the pick (creep | hp | false), for wave-claim (#333, game 102).
						towerHitHow = towerHitHow or false,
						-- The TP check's read at the pick (#333, game 120; nil: a walk), for wave-claim.
						tpRead = c.how == "tp" and tpRead or nil,
						-- It walks because its TP was refused: WaveWatch.RecheckTp asks again on the way.
						tpRefused = c.tpRefused,
						-- Why it counted as in time (#333, 2026-12-24 live): "eta" (eta + ARRIVE_SLACK) or "tower"
						-- (Rules.TowerWait), its limit and the tower's estimate, for wave-claim and wave-result.
						inTime = inTime,
						inTimeLimit = inTime == "tower" and towerWait or eta + Rules.ARRIVE_SLACK,
						towerText = TowerText(towerHp, towerRate, tower:GetHealth(), towerWait),
						at = now,
						acked = false,
					}
					state.claims[lane] = claim
					if claim.tpRead ~= nil then
						LogFogPass(state, lane, tier, c.unit, claim.tpRead, now)
					end
				end
			elseif why == "heroes" or why == "danger" then
				LogSkip(state, lane, tier, eta, why, now)
			end
		end
	end
end

-- The claim held by the hero named unitName (nil: none). By name, not by handle: the picker runs in another bot's
-- think.
function WaveWatch.Holds(state, unitName)
	for _, claim in pairs(state.claims) do
		if claim.unitName == unitName then
			return claim
		end
	end
	return nil
end

-- The claim the hero holds, taken or not yet (nil: none). For other modes that step aside for a claim (the Roshan
-- gather, mode_roshan_generic.lua); it does not take the claim.
function WaveWatch.HeldBy(bot)
	local state = WaveWatch.byTeam[GetTeam()]
	if state == nil or bot == nil then
		return nil
	end
	return WaveWatch.Holds(state, bot:GetUnitName())
end

-- The team's state, rebuilt when older than REFRESH (only for the asking bot's own team).
function WaveWatch.Update()
	local team = GetTeam()
	local now = DotaTime()
	local state = WaveWatch.byTeam[team]
	if state ~= nil and now >= state.at and now - state.at < WaveWatch.REFRESH then
		return state
	end
	state = state or { claims = {}, skip = {}, skipLogAt = {}, enemyCreeps = {} }
	WaveWatch.byTeam[team] = state
	state.at = now
	pcall(ReadTowers, state, team)
	local ok, err = pcall(Rebuild, state, team, now)
	if not ok and now >= (WaveWatch.errorLogAt or -math.huge) then
		WaveWatch.errorLogAt = now + 30
		pcall(print, string.format("[SHy-FARM] t=%.0f team=%d wave-watch-error %s", now, team, tostring(err)))
	end
	return state
end

-- Defends, pushes or goes for Roshan: the team counts on it there.
local TEAM_JOBS = nil
local function OnTeamJob(mode)
	TEAM_JOBS = TEAM_JOBS
		or {
			[BOT_MODE_DEFEND_TOWER_TOP] = true,
			[BOT_MODE_DEFEND_TOWER_MID] = true,
			[BOT_MODE_DEFEND_TOWER_BOT] = true,
			[BOT_MODE_ROSHAN] = true,
		}
	return TEAM_JOBS[mode] == true or PushModeLane(mode) ~= nil
end
-- The hold after a fountain TP to a tower (#333, game 257): Techies logged fountain-tower lane=top creeps=7 at t=1967
-- and landed at our top T2, then a camp pick (t=1968) and the defend forecast (pre-defend lane=bot, t=1974) took him
-- away while three creeps went on hitting the tower (tower-undefended lane=top creeps=3 heroes=0 at t=1977). The TP now
-- makes him the lane's wave claim (kind=fountain): the farm mode keeps him on the wave (FarmMode.WaveClaimDesire,
-- 0.9, over the forecast's 0.75 lift), the split defence counts the lane as held, and the claim ends as any claim does
-- (Rules.ClaimEnd: cleared, tower-lost, dead, busy) or when an enemy group comes to the wave (heroes) or after
-- Rules.FOUNTAIN_MAX seconds there (timeout). Lines: [SHy-FARM] wave-claim kind=fountain (the hold starts, on the
-- farm desire's first ask) and wave-result kind=fountain why= (it ends).
local function FountainClaim(state, bot, pick, now)
	local n, sx, sy, siege = 0, 0, 0, false
	for _, c in ipairs(state.enemyCreeps or {}) do
		if Dist(c.x, c.y, pick.loc.x, pick.loc.y) <= OWN_RADIUS then
			n = n + 1
			sx, sy = sx + c.x, sy + c.y
			siege = siege or c.siege
		end
	end
	local tower = pick.tower
	return {
		lane = pick.lane,
		tier = pick.tier,
		tower = tower,
		towerHp = tower:GetHealth(),
		loc = n > 0 and Vector(sx / n, sy / n, 0) or pick.loc,
		eta = 0,
		creeps = n,
		siege = siege,
		unit = bot,
		unitName = bot:GetUnitName(),
		byName = ShortName(bot),
		kind = "fountain",
		pushSize = 0,
		how = "tp",
		secs = Rules.TP_SECONDS,
		tpTo = tower:GetLocation(),
		towerHitHow = "creep",
		tpRead = pick.info,
		inTime = "fountain",
		inTimeLimit = Rules.TP_SECONDS + Rules.ARRIVE_SLACK,
		towerText = string.format(" towerHp=%.2f", pick.towerHp or 0),
		at = now,
		acked = false,
	}
end
-- Our outer tower that creeps alone are hitting, for a bot about to leave the fountain by TP (Rules.FountainTowerWhy,
-- #333; ability_item_usage_generic.lua). own: the lane it would take. Returns the tower's location, or nil. Line, at
-- most every 5 s per bot: [SHy-TP] fountain-tower lane= own= tier= towerHp= creeps= hitAgo= danger= missing=
-- hold=new|own (new: the TP made the lane's wave claim, FountainClaim; own: he already holds it).
function WaveWatch.FountainTower(bot, own)
	if Fu.IsMeepoClone(bot) or OnTeamJob(bot:GetActiveMode()) then
		return nil
	end
	local state = WaveWatch.Update()
	local team, now = GetTeam(), DotaTime()
	local towers = {}
	for _, lane in ipairs({ LANE_TOP, LANE_MID, LANE_BOT }) do
		local tower, tier = OuterTower(team, lane)
		local hit = state.hitAt ~= nil and state.hitAt[lane] or nil
		if tower ~= nil and hit ~= nil and hit.name == tower:GetUnitName() and now - hit.at <= Rules.FOUNTAIN_HIT then
			local loc, claim = tower:GetLocation(), state.claims[lane]
			local tpOk, _, info = TpCheck(tier, tower, loc, bot)
			towers[#towers + 1] = {
				lane = lane,
				tier = tier,
				loc = loc,
				towerHp = tower:GetHealth() / math.max(1, tower:GetMaxHealth()),
				hitAgo = now - hit.at,
				creeps = CountNear(state.enemyCreeps, loc.x, loc.y, OWN_RADIUS),
				own = CountNear(state.ownCreeps or {}, loc.x, loc.y, OWN_RADIUS),
				taken = claim ~= nil and claim.unitName ~= bot:GetUnitName() or SplitSent(team, lane) ~= nil,
				allies = DangerMap.AlliesNear(loc, Rules.ALLY_RADIUS, bot),
				seen = SeenNear(loc),
				tpOk = tpOk,
				danger = info.danger,
				missing = info.missing,
				tower = tower,
				info = info,
			}
		end
	end
	local index = Rules.FountainTower(towers)
	if index == nil then
		return nil
	end
	local pick = towers[index]
	-- A claim on another lane is the bot's job: no second one.
	local held = WaveWatch.Holds(state, bot:GetUnitName())
	if held ~= nil and held.lane ~= pick.lane then
		return nil
	end
	local hold = "own"
	if held == nil then
		hold = "new"
		state.claims[pick.lane] = FountainClaim(state, bot, pick, now)
	end
	if now >= (bot._fountainTowerLogAt or -math.huge) then
		bot._fountainTowerLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-TP] t=%.0f %s fountain-tower lane=%s own=%s tier=%d towerHp=%.2f creeps=%d hitAgo=%.0f danger=%d missing=%d hold=%s",
				now,
				ShortName(bot),
				LaneName(pick.lane),
				LaneName(own),
				pick.tier,
				pick.towerHp,
				pick.creeps,
				pick.hitAgo,
				pick.danger or 0,
				pick.missing or 0,
				hold
			)
		)
	end
	return pick.loc
end

-- The claim bot holds (nil: none). Asking takes it: the first time prints [SHy-FARM] wave-claim.
function WaveWatch.ClaimFor(bot)
	local state = WaveWatch.byTeam[GetTeam()]
	if state == nil or Fu.IsMeepoClone(bot) then
		return nil
	end
	local claim = WaveWatch.Holds(state, bot:GetUnitName())
	if claim == nil then
		return nil
	end
	if not claim.acked then
		claim.acked = true
		claim.ackAt = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-FARM] t=%.0f %s wave-claim lane=%s tier=%d eta=%.0f by=%s how=%s creeps=%d siege=%s dist=%d kind=%s push=%d fit=%s towerHit=%s tpDanger=%d tpMissing=%d inTime=%s limit=%.0f secs=%.0f%s",
				DotaTime(),
				claim.byName,
				LaneName(claim.lane),
				claim.tier,
				claim.eta,
				claim.byName,
				claim.how,
				claim.creeps,
				tostring(claim.siege),
				math.floor(GetUnitToLocationDistance(bot, claim.loc)),
				claim.kind,
				claim.pushSize or 0,
				tostring(claim.fitWhy or "-"),
				tostring(claim.towerHitHow),
				-- -1: a walk claim (no TP read).
				claim.tpRead ~= nil and (claim.tpRead.danger or 0) or -1,
				claim.tpRead ~= nil and (claim.tpRead.missing or 0) or -1,
				-- #333, 2026-12-24 live: why it counted as in time, the limit, the claimer's travel seconds, the tower.
				tostring(claim.inTime or "-"),
				claim.inTimeLimit or -1,
				claim.secs or -1,
				claim.towerText or ""
			)
		)
	end
	return claim
end

-- The TP-cast re-read of a held TP claim (#333, game 120): false when the danger at its target says no; the claim
-- then ends (wave-claim-skip at=cast, wave-result why=fog|danger). mode_farm_generic.lua asks it every desire while
-- the bot is still far from the TP spot and not channelling, so the TP rule never casts on a refused claim.
function WaveWatch.TpStillSafe(bot, claim)
	local state = WaveWatch.byTeam[GetTeam()]
	if state == nil or claim == nil or claim.tower == nil or claim.tower:IsNull() or not claim.tower:IsAlive() then
		return true
	end
	local ok, why, info = TpCheck(claim.tier, claim.tower, claim.loc, bot)
	if ok then
		LogFogPass(state, claim.lane, claim.tier, bot, info, DotaTime())
		return true
	end
	local now = DotaTime()
	LogTpSkip(state, claim.lane, claim.tier, why, "cast", claim.byName, claim.kind, info, now)
	-- A claim that began as a walk (WaveWatch.RecheckTp) walks on instead of ending.
	if claim.tpRefused then
		claim.how, claim.tpTo = "walk", nil
		claim.tpRecheckAt = now + Rules.TP_RECHECK
		return true
	end
	if state.claims[claim.lane] == claim then
		EndClaim(state, claim.lane, claim, why, now)
	end
	return false
end

-- A claim that walks because its TP was refused at the pick asks the danger read again every Rules.TP_RECHECK seconds
-- (#333, game 245 t=1162). Allowed, with the TP ready and still worth it (the pick's own rule, Rules.Travel): the claim
-- becomes a TP claim, and the item_tpscroll rule casts it. mode_farm_generic.lua asks it every desire of the claim.
-- Logs: [SHy-FARM] wave-claim-tp-recheck when it is allowed, wave-claim-skip at=recheck when it is refused again.
function WaveWatch.RecheckTp(bot, claim)
	local state = WaveWatch.byTeam[GetTeam()]
	local now = DotaTime()
	if state == nil or not Rules.TpRecheckDue(claim, now) then
		return false
	end
	claim.tpRecheckAt = now + Rules.TP_RECHECK
	local tower = claim.tower
	if tower == nil or tower:IsNull() or not tower:IsAlive() or not TpReady(bot) then
		return false
	end
	local walkDist = GetUnitToLocationDistance(bot, claim.loc)
	local secs, how = Rules.Travel(
		walkDist,
		bot:GetCurrentMovementSpeed(),
		true,
		GetUnitToLocationDistance(tower, claim.loc),
		Rules.ARRIVE_SLACK
	)
	if how ~= "tp" or GetUnitToLocationDistance(bot, tower:GetLocation()) <= Rules.TP_MIN_DIST then
		return false
	end
	local ok, why, info = TpCheck(claim.tier, tower, claim.loc, bot)
	if not ok then
		LogTpSkip(state, claim.lane, claim.tier, why, "recheck", claim.byName, claim.kind, info, now)
		return false
	end
	claim.how, claim.tpTo, claim.tpRead = "tp", tower:GetLocation(), info
	pcall(
		print,
		string.format(
			"[SHy-FARM] t=%.0f %s wave-claim-tp-recheck lane=%s tier=%d age=%.0f dist=%d secs=%.0f missingNear=%d danger=%d strength=%d",
			now,
			claim.byName,
			LaneName(claim.lane),
			claim.tier,
			now - claim.at,
			math.floor(walkDist),
			secs,
			info.missingNear or -1,
			info.danger or 0,
			info.strength or 0
		)
	)
	return true
end

-- The claim that keeps bot walking to its wave (Rules.ClaimWalks; nil: none), and the bot's distance to the wave.
-- mode_farm_generic.lua Think walks past lane creeps and camps for it, mode_rune_generic.lua leaves the runes.
function WaveWatch.WalkClaim(bot)
	local claim = WaveWatch.HeldBy(bot)
	if not Rules.ClaimWalks(claim) or Fu.IsMeepoClone(bot) then
		return nil, nil
	end
	local dist = GetUnitToLocationDistance(bot, claim.loc)
	if dist <= Rules.AT_WAVE then
		return nil, nil
	end
	return claim, dist
end

-- Enemy lane creeps seen within radius of loc in the team's last scan.
function WaveWatch.EnemyCreepsNear(loc, radius)
	local state = WaveWatch.byTeam[GetTeam()]
	if state == nil or loc == nil then
		return 0
	end
	return CountNear(state.enemyCreeps or {}, loc.x, loc.y, radius)
end

-- How deep a lane wave at loc is on our side (#333, 2026-12-24 decision). Returns its distance to our Ancient, and
-- Rules.WaveDeep: past our T2 on its lane, or in a living tower's range there. lane is 1-3; for 0 or nil, the lane whose
-- tower spots are nearest is used. It reads the team's last scan (ReadTowers), with no engine call. Before the first
-- scan it returns nil and false.
function WaveWatch.BaseDepth(loc, lane)
	local state = WaveWatch.byTeam[GetTeam()]
	if state == nil or state.ancient == nil or state.towers == nil or loc == nil then
		return nil, false, nil
	end
	local depth = Dist(loc.x, loc.y, state.ancient.x, state.ancient.y)
	local towers = lane ~= nil and state.towers[lane] or nil
	if towers == nil then
		local best = math.huge
		for _, spots in pairs(state.towers) do
			for _, spot in pairs(spots) do
				local d = Dist(loc.x, loc.y, spot.x, spot.y)
				if d < best then
					best, towers = d, spots
				end
			end
		end
	end
	towers = towers or {}
	local atTower = false
	for _, spot in pairs(towers) do
		if spot.alive and Dist(loc.x, loc.y, spot.x, spot.y) <= Rules.TOWER_RANGE then
			atTower = true
		end
	end
	local t2 = towers[2]
	local t2Depth = t2 ~= nil and Dist(t2.x, t2.y, state.ancient.x, state.ancient.y) or nil
	local deep, why = Rules.WaveDeep(depth, t2Depth, atTower)
	return depth, deep, why
end

-- The farm's lane waves (#333, 2026-12-24 decision): a bot that walks to a lane wave in its farm mode notes it every
-- think (mode_farm_generic.lua Think), so the other bots of the team pick another wave or a camp instead of all walking
-- to the one nearest our base. Only a bot whose active mode is farm notes: farm's desire runs every think in any mode,
-- and a bot that pushes or roams must not hold a lane it never walks to.
-- dist: the bot's distance to the wave (the nearer of two bots that pick in the same second keeps it, game 245). claim:
-- the bot walks there for the wave watch's claim.
local function NoteLane(bot, lane, dist, claim)
	local state = WaveWatch.byTeam[GetTeam()]
	if state == nil or bot == nil or lane == nil or lane < 1 then
		return
	end
	state.laneFarm = state.laneFarm or {}
	local now = DotaTime()
	local old = state.laneFarm[lane]
	local me = {
		name = bot:GetUnitName(),
		dist = dist,
		farming = bot:GetActiveMode() == BOT_MODE_FARM,
		claim = claim == true,
		at = now,
		since = now,
	}
	if Rules.LaneNoteHolds(old, me, now) then
		return
	end
	if
		old ~= nil
		and old.name == me.name
		and old.farming == me.farming
		and now - (old.at or -999) <= Rules.LANE_GOING
	then
		me.since = old.since
	end
	state.laneFarm[lane] = me
end

function WaveWatch.NoteLaneFarm(bot, lane, dist, claim)
	if bot ~= nil and bot:GetActiveMode() == BOT_MODE_FARM then
		NoteLane(bot, lane, dist, claim)
	end
end

-- The farm desire's pick of a lane wave, noted in the same frame (#333, game 245), so the next bot's desire sees it. In
-- any mode; a pick from another mode than farm doesn't hold against a farming bot (Rules.LaneNoteHolds).
function WaveWatch.PickLaneFarm(bot, lane, dist)
	NoteLane(bot, lane, dist, false)
end

-- The other bot that has the lane's wave (nil: none, bot itself, or bot may take it: Rules.LaneNoteHolds). dist: bot's
-- distance to the wave (nil: not known).
function WaveWatch.LaneFarmBy(lane, bot, dist)
	local state = WaveWatch.byTeam[GetTeam()]
	local note = state ~= nil and state.laneFarm ~= nil and state.laneFarm[lane] or nil
	if note == nil or bot == nil then
		return nil
	end
	local me = { name = bot:GetUnitName(), dist = dist, farming = bot:GetActiveMode() == BOT_MODE_FARM }
	return Rules.LaneNoteHolds(note, me, DotaTime()) and note.name or nil
end

return WaveWatch
