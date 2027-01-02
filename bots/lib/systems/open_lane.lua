-- The open-lane switch and the high-ground wait on the enemy high ground (#614; the maintainer's decisions and game 276
-- are quoted in bots/lib/systems/open_lane_rules.lua). Reads the game for those rules and keeps one record per team:
-- the lane and the building the push switched to.
-- - bots/lib/systems/strength_push.lua (a running strength push) and bots/lib/systems/push.lua (an advantage window
--   whose target fell, and a held high-ground go) ask OpenLane.Pick. A running advantage window whose lane a switch
--   left follows it (push.lua Push.OpenLaneFollow, OpenLaneRules.WindowFollow: `window-lane why=open-lane-follow`, or
--   `window-open-lane-stay why=finishing|base-first` once per switch).
-- - push.lua's PushThink walks a bot on the record's lane straight to the record's building (OpenLane.WalkThink), not to
--   that lane's front: there is no creep wave of ours on that lane to walk to. While the go on its lane waits for a far
--   ally and no lane can be taken, it waits back from the rim (OpenLane.WaitBackThink).
--
-- The backdoor protection is read from the engine on the building (`modifier_backdoor_protection`,
-- `modifier_backdoor_protection_in_base`, `modifier_backdoor_protection_active`; the Glyph is logged, not counted:
-- OpenLane.ProtectionRead), only while we see it: HasModifier on an unseen unit reads false (global_overrides.lua), so
-- an unseen building is "unknown" and never a switch target. Lines (per team unless said):
--   [SHy-PUSH] open-lane-read lane= building= seen= on= bp= inBase= active= glyph= creeps900= nearCreep= creepsHg= dist=
--     per base building of a lane whose T2 is down, when a switch is asked with 2+ of ours on their high ground: on a
--     change of the read, else every READ_LOG_SECONDS. It settles which modifier flips and whether our creeps anywhere
--     on their high ground turn the protection off (the maintainer's "as long as we have creeps in high ground",
--     unverified).
--   [SHy-PUSH] open-lane-switch lane= was= src= trigger= target= kind= dist= atHg= creepsHg= creeps900= enemyT4= dead=
--     t4Win= take= from=   (t4Win: the T4 dead-window read of a lane-done switch, OpenLaneRules.T4DeadWindow; take:
--     fallSecs/taken of a T3 with no creep of ours at it, OpenLaneRules.T3TakeOk; "-" otherwise)
--   [SHy-PUSH] open-lane-skip why= trigger= lane= src= from=   (on a change of why, else every SKIP_LOG_SECONDS; why
--     t4-dead-window adds dead= respawnMin= t4Secs=, why finishing-t4 adds fall= hp= tower= allies= hitting=, why no-creeps-in-base adds creepsHg=, why t3-no-creeps-damage adds
--     to= tower= towerHp= groupDps= heroes= towerDps= health= fallSecs= taken=: OpenLaneRules.T3TakeOk)
--   [SHy-PUSH] open-lane-end why=down|protected|timeout|window-end lane= target= held= from=   (once per record)
--   [SHy-PUSH] open-lane-walk lane= target= dist=   (per bot, every 5s while it walks to the record's building)
--   [SHy-PUSH] hg-wait-back lane= far= n= dist= rimDist= spot=   (per bot, every 5s while it waits back)
--   [SHy-PUSH] hg-wait-switch lane= to= far= n= target=   (per bot, every 5s while a held go sends it to the new lane)
--   [SHy-PUSH] open-lane-back-off / open-lane-back-walk / open-lane-back-off-end   (the back-off: OpenLane.StartBackOff)
local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
local Rules = require(GetScriptDirectory() .. "/lib/systems/open_lane_rules")
local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local Tower = Dota.Tower
local Barracks = Dota.Barracks

local OpenLane = {}
OpenLane.Rules = Rules

local READ_SECONDS = 1
local READ_LOG_SECONDS = 15
local SKIP_LOG_SECONDS = 15
local BOT_LOG_SECONDS = 5
local WALK_NEAR = Rules.WALK_NEAR
local BACKDOOR_RADIUS = 900 -- npc_abilities.txt backdoor_protection_in_base radius (2026-12-11)

local LANE_T2 = { Tower.Top2, Tower.Mid2, Tower.Bot2 }
local LANE_T3 = { Tower.Top3, Tower.Mid3, Tower.Bot3 }
local LANE_BARRACKS = {
	{ Barracks.TopRanged, Barracks.TopMelee },
	{ Barracks.MidRanged, Barracks.MidMelee },
	{ Barracks.BotRanged, Barracks.BotMelee },
}

local teams = {}
local function TeamState(team)
	local state = teams[team]
	if state == nil then
		state =
			{ readAt = -999, read = nil, record = nil, skipWhy = nil, skipLogAt = -999, readLog = {}, waitSpots = {} }
		teams[team] = state
	end
	return state
end
-- The enemy T3 spots per enemy team and lane, kept from the reads while they stand (the wait spot's rim).
local t3Spots = {}
local function TeamName(team)
	return team == TEAM_DIRE and "dire" or "radiant"
end
local function ShortName(unit)
	if unit == nil or unit:IsNull() then
		return "-"
	end
	return (string.gsub(unit:GetUnitName() or "-", "^npc_dota_hero_", ""))
end
local function BuildingName(unit)
	if unit == nil or unit:IsNull() then
		return "-"
	end
	return (string.gsub(unit:GetUnitName() or "-", "^npc_dota_", ""))
end
local function Alive(unit)
	return unit ~= nil and not unit:IsNull() and unit:IsAlive()
end
local function YesNo(value)
	return value and "yes" or "no"
end
local function Dist2(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end
-- Their fountain (push.lua's high-ground reads measure from it).
local function EnemyFountain()
	return GetTeam() == TEAM_RADIANT and Utils.DireFountainTpPoint or Utils.RadiantFountainTpPoint
end
local function IsLaneCreep(name)
	return string.find(name, "creep_goodguys", 1, true) ~= nil
		or string.find(name, "creep_badguys", 1, true) ~= nil
		or string.find(name, "goodguys_siege", 1, true) ~= nil
		or string.find(name, "badguys_siege", 1, true) ~= nil
end

-- The lane's base target: its T3, else its first standing barracks (ranged first); kind "t3" / "rax" / nil.
function OpenLane.LaneTarget(lane)
	local enemyTeam = GetOpposingTeam()
	local t3 = GetTower(enemyTeam, LANE_T3[lane])
	if Alive(t3) then
		t3Spots[enemyTeam] = t3Spots[enemyTeam] or {}
		t3Spots[enemyTeam][lane] = t3:GetLocation()
		return t3, "t3"
	end
	for _, id in ipairs(LANE_BARRACKS[lane] or {}) do
		local barracks = GetBarracks(enemyTeam, id)
		if Alive(barracks) then
			return barracks, "rax"
		end
	end
	return nil, nil
end

-- The engine's protection read on a building: seen, on (any of the three backdoor modifiers), and each one, with the
-- Glyph (glyph). A Glyph is not "on": it lasts seconds and the push waits it out (push.lua glyph-wait), so it neither
-- ends a switch nor refuses one (headless game 305 t=3113: Sniper's Glyph ended the switch to goodguys_range_rax_bot
-- 3 s after it was made, open-lane-end why=protected, and the strength window with it). The backdoor reads seldom fire:
-- of 451 seen reads in headless games 280-305, active=yes once (game 290, top T3, creepsHg=0), bp= and inBase= never
-- (no extra read is added for it; the path stays as it is).
function OpenLane.ProtectionRead(building)
	local read = { seen = false, on = false, bp = false, inBase = false, active = false, glyph = false }
	if not Alive(building) or not building:CanBeSeen() then
		return read
	end
	read.seen = true
	read.bp = building:HasModifier("modifier_backdoor_protection")
	read.inBase = building:HasModifier("modifier_backdoor_protection_in_base")
	read.active = building:HasModifier("modifier_backdoor_protection_active")
	read.glyph = building:HasModifier("modifier_fountain_glyph")
	read.on = read.bp or read.inBase or read.active
	return read
end

-- One read per team per READ_SECONDS: our heroes on their high ground (atHg), our lane creeps there (creepsHg), and per
-- lane { t2Down, kind, target, seen, protected, read, creeps900, dist (the high-ground group's average to the target) }.
function OpenLane.Read(team, now)
	local state = TeamState(team)
	if state.read ~= nil and now - state.readAt < READ_SECONDS and now >= state.readAt then
		return state.read
	end
	local enemyTeam = GetOpposingTeam()
	local read = { atHg = 0, creepsHg = 0, lanes = {} }
	local fountain = EnemyFountain()
	local group = {}
	if fountain ~= nil then
		for slot = 1, #(GetTeamPlayers(team) or {}) do
			local member = GetTeamMember(slot)
			if
				member ~= nil
				and not member:IsNull()
				and member:IsAlive()
				and not member:IsIllusion()
				and GetUnitToLocationDistance(member, fountain) <= Rules.HG_RADIUS
			then
				group[#group + 1] = member
			end
		end
	end
	read.atHg = #group
	for lane = 1, 3 do
		local t2 = GetTower(enemyTeam, LANE_T2[lane])
		local target, kind = OpenLane.LaneTarget(lane)
		local info = {
			t2Down = not Alive(t2),
			kind = kind,
			target = target,
			creeps900 = 0,
			nearCreep = math.huge,
			dist = math.huge,
		}
		if target ~= nil then
			info.read = OpenLane.ProtectionRead(target)
			info.seen, info.protected = info.read.seen, info.read.on
			if #group > 0 then
				local total = 0
				for _, member in ipairs(group) do
					total = total + GetUnitToUnitDistance(member, target)
				end
				info.dist = total / #group
			end
			-- The take read of a seen T3 (OpenLaneRules.T3TakeOk), for a lane-done switch with no creep of ours at it.
			if kind == "t3" and info.seen and #group >= Rules.MIN_AT_HG then
				info.take = OpenLane.TakeRead(group, target)
			end
		end
		read.lanes[lane] = info
	end
	if fountain ~= nil and read.atHg >= Rules.MIN_AT_HG then
		-- creepsHg: around their Ancient (OpenLaneRules.CREEP_BASE_RADIUS), else the fountain's high-ground radius.
		local ancient = GetAncient(enemyTeam)
		local baseLoc = Alive(ancient) and ancient:GetLocation() or fountain
		local baseRadius = Alive(ancient) and Rules.CREEP_BASE_RADIUS or Rules.CREEP_HG_RADIUS
		for _, creep in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
			if creep ~= nil and not creep:IsNull() and creep:IsAlive() and IsLaneCreep(creep:GetUnitName() or "") then
				if GetUnitToLocationDistance(creep, baseLoc) <= baseRadius then
					read.creepsHg = read.creepsHg + 1
				end
				for lane = 1, 3 do
					local info = read.lanes[lane]
					if info.target ~= nil then
						local dist = GetUnitToUnitDistance(creep, info.target)
						info.nearCreep = math.min(info.nearCreep, dist)
						if dist <= BACKDOOR_RADIUS then
							info.creeps900 = info.creeps900 + 1
						end
					end
				end
			end
		end
	end
	state.read, state.readAt = read, now
	return read
end

-- The T3 take read for OpenLaneRules.T3TakeOk: the high-ground group's hits on `target` after its armour (the
-- engine's GetActualIncomingDamage, else the armour formula, as #327's Push.NoCreepWindowDps) per second, and the
-- tower's hits on each of them after their armour per second, their mean, with their mean HP.
function OpenLane.TakeRead(group, target)
	local take = { towerHp = target:GetHealth(), groupDps = 0, heroes = 0, towerDps = 0, health = 0 }
	-- Without a read: npc_units.txt (2026-12-11) tier 3: AttackDamageMin/Max 170/174, AttackRate 0.9.
	local okRaw, towerRaw = pcall(function()
		return target:GetAttackDamage()
	end)
	if not okRaw or type(towerRaw) ~= "number" or towerRaw <= 0 then
		towerRaw = 172
	end
	local okRate, towerRate = pcall(function()
		return target:GetSecondsPerAttack()
	end)
	if not okRate or type(towerRate) ~= "number" or towerRate <= 0 then
		towerRate = 0.9
	end
	for _, member in ipairs(group) do
		local ok, perSecond = pcall(function()
			local raw = member:GetAttackDamage() or 0
			local reduced = target:GetActualIncomingDamage(raw, DAMAGE_TYPE_PHYSICAL)
			if type(reduced) ~= "number" or reduced <= 0 then
				local armor = target:GetArmor() or 0
				reduced = raw * (1 - 0.06 * armor / (1 + 0.06 * math.abs(armor)))
			end
			return reduced / math.max(0.1, member:GetSecondsPerAttack() or 1)
		end)
		if ok and type(perSecond) == "number" and perSecond > 0 then
			take.groupDps = take.groupDps + perSecond
			take.heroes = take.heroes + 1
			take.health = take.health + member:GetHealth()
			local okIn, incoming = pcall(function()
				return member:GetActualIncomingDamage(towerRaw, DAMAGE_TYPE_PHYSICAL) / towerRate
			end)
			take.towerDps = take.towerDps + ((okIn and type(incoming) == "number") and incoming or 0)
		end
	end
	if take.heroes > 0 then
		take.health = take.health / take.heroes
		take.towerDps = take.towerDps / take.heroes
	end
	return take
end

-- The switch line's take=: fallSecs/taken of a T3 with no creep of ours at it (OpenLaneRules.T3TakeOk), else "-".
function OpenLane.TakeText(info)
	if info.kind ~= "t3" or info.creeps900 ~= 0 or info.take == nil then
		return "-"
	end
	local _, fallSecs, taken = Rules.T3TakeOk(info.take)
	local fallText = fallSecs ~= nil and string.format("%.1f", fallSecs) or "-"
	return fallText .. "/" .. (taken ~= nil and string.format("%.0f", taken) or "-")
end

-- The numbers of the first T3 that failed its take read (open-lane-skip why=t3-no-creeps-damage).
function OpenLane.TakeSkipText(read)
	for lane = 1, 3 do
		local info = read.lanes[lane]
		if info.kind == "t3" and info.creeps900 == 0 and info.take ~= nil then
			local take = info.take
			local ok, fallSecs, taken = Rules.T3TakeOk(take)
			if not ok then
				return string.format(
					" to=%d tower=%s towerHp=%d groupDps=%.0f heroes=%d towerDps=%.0f health=%.0f fallSecs=%s taken=%s",
					lane,
					BuildingName(info.target),
					take.towerHp or 0,
					take.groupDps or 0,
					take.heroes or 0,
					take.towerDps or 0,
					take.health or 0,
					fallSecs ~= nil and string.format("%.1f", fallSecs) or "-",
					taken ~= nil and string.format("%.0f", taken) or "-"
				)
			end
		end
	end
	return nil
end

-- [SHy-PUSH] open-lane-read, per base building of a lane whose T2 is down (see the top of the file).
local function LogReads(state, team, read, now, bot)
	if read.atHg < Rules.MIN_AT_HG then
		return
	end
	for lane = 1, 3 do
		local info = read.lanes[lane]
		if info.t2Down and info.target ~= nil and info.read ~= nil then
			local r = info.read
			local name = BuildingName(info.target)
			local key = YesNo(r.seen)
				.. YesNo(r.on)
				.. YesNo(r.bp)
				.. YesNo(r.inBase)
				.. YesNo(r.active)
				.. YesNo(r.glyph)
				.. YesNo(info.creeps900 > 0)
				.. YesNo(read.creepsHg > 0)
			local last = state.readLog[name]
			if last == nil or last.key ~= key or now - last.at >= READ_LOG_SECONDS or now < last.at then
				state.readLog[name] = { key = key, at = now }
				print(
					string.format(
						"[SHy-PUSH] t=%.0f %s open-lane-read lane=%d building=%s seen=%s on=%s bp=%s inBase=%s active=%s glyph=%s creeps900=%d nearCreep=%.0f creepsHg=%d dist=%.0f from=%s",
						now,
						TeamName(team),
						lane,
						name,
						YesNo(r.seen),
						r.seen and YesNo(r.on) or "-",
						YesNo(r.bp),
						YesNo(r.inBase),
						YesNo(r.active),
						YesNo(r.glyph),
						info.creeps900,
						info.nearCreep < math.huge and info.nearCreep or -1,
						read.creepsHg,
						info.dist < math.huge and info.dist or -1,
						ShortName(bot)
					)
				)
			end
		end
	end
end

local function LogSkip(state, team, why, trigger, current, src, now, bot, extra)
	if why == state.skipWhy and now - state.skipLogAt < SKIP_LOG_SECONDS and now >= state.skipLogAt then
		return
	end
	state.skipWhy, state.skipLogAt = why, now
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s open-lane-skip why=%s trigger=%s lane=%s src=%s%s from=%s",
			now,
			TeamName(team),
			tostring(why),
			tostring(trigger or "-"),
			tostring(current),
			tostring(src),
			extra or "",
			ShortName(bot)
		)
	)
end

-- The finishing-T4 read (push.lua Push.OpenLaneFinishT4Read, OpenLaneRules.FinishT4), kept READ_SECONDS per team.
-- Returns the read (nil: none), finishing, fallSecs.
function OpenLane.FinishT4Read(state, now)
	if state.finishAt == nil or now - state.finishAt >= READ_SECONDS or now < state.finishAt then
		local read = nil
		local ok, Push = pcall(require, GetScriptDirectory() .. "/lib/systems/push")
		if ok and type(Push) == "table" and Push.OpenLaneFinishT4Read ~= nil then
			local okRead, value = pcall(Push.OpenLaneFinishT4Read)
			read = okRead and value or nil
		end
		local finishing, fallSecs = Rules.FinishT4(read)
		state.finish = { read = read, finishing = finishing, fallSecs = fallSecs }
		state.finishAt = now
	end
	return state.finish.read, state.finish.finishing, state.finish.fallSecs
end

-- The T4 dead-window read of a lane-done switch (OpenLaneRules.T4DeadWindow). Respawn: kill_window.lua, which learns
-- the respawn time per level from our own deaths and applies it to an enemy of that level (GetRespawnTime never
-- answers for an enemy hero: docs/BOT_API_RUNTIME.md); the advantage window reads the same (advantage-push dead=
-- respawnLeft=). The T4s' HP and the team's building damage: push.lua's base-first read (Push.BaseFirstFit, once per
-- frame per team; its dmg5s is measured on a hit T4, else the heroes' estimate; a raw read is unknown), asked only
-- with STAY_DEAD or more dead. creepsHg: our lane creeps in their base (OpenLane.Read), which keep the T4s' backdoor
-- protection off (OpenLaneRules.CREEP_BASE_RADIUS).
function OpenLane.T4WindowRead(bot, creepsHg)
	local dead = KillWindow.DeadCounts()
	local s = { dead = dead, nthLeft = KillWindow.NthLongestLeft(Rules.STAY_DEAD), covered = creepsHg }
	if dead >= Rules.STAY_DEAD and s.nthLeft ~= nil then
		local ok, Push = pcall(require, GetScriptDirectory() .. "/lib/systems/push")
		if ok and type(Push) == "table" and Push.BaseFirstFit ~= nil then
			local _, cache = Push.BaseFirstFit(bot)
			if cache ~= nil then
				s.t4Hp = (cache.hpLeft or 0) - (cache.ancientHp or 0)
				s.dps = cache.src ~= "estimate-raw" and cache.dmg5s ~= nil and cache.dmg5s / 5 or nil
			end
		end
		-- No damage read: base-first counts only our heroes within 4000 of their Ancient (Push.EstimateBaseDamage), so a
		-- push picked from mid-map read dmg5s=0 (headless game 306 t=2989: heroesNear=0). Then our alive heroes' attacks
		-- on a T4's armour (OpenLane.TeamT4Dps), once a second at most and only with STAY_DEAD or more dead.
		if s.t4Hp ~= nil and (s.dps == nil or s.dps <= 0) then
			s.dps = OpenLane.TeamT4Dps()
		end
	end
	return Rules.T4DeadWindow(s)
end

-- Our alive heroes' attack damage per second on an enemy T4 after its armour (game_values.lua Tower[4].ArmorPhysical,
-- npc_units.txt 2026-12-11: 21), for the T4 read away from their base (OpenLane.T4WindowRead).
function OpenLane.TeamT4Dps()
	local armor = GameValues.Tower[4] ~= nil and GameValues.Tower[4].ArmorPhysical or 0
	local multiplier = 1 - 0.06 * armor / (1 + 0.06 * math.abs(armor))
	local perSecond = 0
	for slot = 1, #(GetTeamPlayers(GetTeam()) or {}) do
		local member = GetTeamMember(slot)
		if member ~= nil and not member:IsNull() and member:IsAlive() and not member:IsIllusion() then
			perSecond = perSecond
				+ (member:GetAttackDamage() or 0) * multiplier / math.max(0.1, member:GetSecondsPerAttack() or 1)
		end
	end
	return perSecond
end

-- May a push pick an enemy T4 as its target (OpenLaneRules.T4Target)? The dead-window read above (no creep read:
-- covered nil, a pick is made away from their base), then the finishing-T4 read only when that fails. Once per
-- READ_SECONDS per team; asked only when a T4 is a candidate (strength_push.lua LaneEntries and LaneHint).
-- Returns ok, why, read ({ win = the dead-window read, finish, fallSecs }).
function OpenLane.T4Allowed(bot)
	local team = GetTeam()
	local state = TeamState(team)
	local now = DotaTime()
	local cached = state.t4Allow
	if cached ~= nil and now - cached.at < READ_SECONDS and now >= cached.at then
		return cached.ok, cached.why, cached
	end
	local win = OpenLane.T4WindowRead(bot, nil)
	local finishRead, finishing, fallSecs = nil, false, nil
	if not win.stay then
		finishRead, finishing, fallSecs = OpenLane.FinishT4Read(state, now)
	end
	local ok, why = Rules.T4Target(win, finishing)
	cached = { at = now, ok = ok, why = why, win = win, finish = finishRead, fallSecs = fallSecs }
	state.t4Allow = cached
	return ok, why, cached
end

-- The line of a T4 pick (OpenLane.T4Allowed's answer), per team and src, on a change of the answer or the target, else
-- every SKIP_LOG_SECONDS: [SHy-PUSH] t4-skip why=dead-window read=few-dead|short|no-damage src=strength|aegis dead=
-- alive= respawnMin= t4Secs= target= to= from=, or t4-take why=dead-window (dead= respawnMin= t4Secs=) | why=finishing
-- (fall= hp= allies=) src= target= from=. to=: the target picked instead (- none: no push).
function OpenLane.LogT4(src, ok, why, read, target, to, bot)
	local team = GetTeam()
	local state = TeamState(team)
	local now = DotaTime()
	state.t4Log = state.t4Log or {}
	local key = tostring(ok) .. why .. BuildingName(target) .. BuildingName(to)
	local last = state.t4Log[src]
	if last ~= nil and last.key == key and now - last.at < SKIP_LOG_SECONDS and now >= last.at then
		return
	end
	state.t4Log[src] = { key = key, at = now }
	local win = read ~= nil and read.win or {}
	local fields
	if ok and why == "finishing" then
		local finish = read ~= nil and read.finish or {}
		fields = string.format(
			"fall=%.1f hp=%d allies=%d",
			read ~= nil and read.fallSecs or -1,
			finish.hp or 0,
			finish.allies or 0
		)
	else
		fields = string.format(
			"dead=%d alive=%d respawnMin=%.0f t4Secs=%.0f",
			win.dead or 0,
			OpenLane.EnemiesAlive(),
			win.nthLeft or -1,
			win.t4Secs or -1
		)
	end
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s %s why=%s src=%s %s target=%s to=%s from=%s",
			now,
			TeamName(team),
			ok and "t4-take" or "t4-skip",
			ok and why or "dead-window read=" .. why,
			src,
			fields,
			BuildingName(target),
			BuildingName(to),
			ShortName(bot)
		)
	)
end

-- The team's record: { lane, from, target, targetName, kind, at, src, ended, endWhy } or nil.
function OpenLane.Record(team)
	return TeamState(team).record
end

-- An enemy T4 stands (both down: their Ancient is open).
function OpenLane.EnemyT4()
	local enemyTeam = GetOpposingTeam()
	return Alive(GetTower(enemyTeam, Tower.Base1)) or Alive(GetTower(enemyTeam, Tower.Base2))
end

-- The record's building for this team and lane while it still takes the push (OpenLaneRules.Live), else nil. A record
-- that ends (its building down, or seen protected again) prints open-lane-end once.
function OpenLane.Target(lane, bot)
	local team = GetTeam()
	local record = TeamState(team).record
	if record == nil or record.ended or record.lane ~= lane then
		return nil
	end
	local target = record.target
	local alive = Alive(target)
	local read = alive and OpenLane.ProtectionRead(target) or nil
	local now = DotaTime()
	local live, why =
		Rules.Live(record, alive, read ~= nil and read.seen, read ~= nil and read.on, now, OpenLane.EnemyT4())
	if live then
		return target
	end
	OpenLane.EndRecord(team, lane, why, bot)
	return nil
end

-- Ends the team's record on `lane` (a running one only) and prints open-lane-end once. why: "down", "protected",
-- "timeout", "fort" (OpenLaneRules.Live), "window-end" (the strength window that took it ended).
function OpenLane.EndRecord(team, lane, why, bot)
	local record = TeamState(team).record
	if record == nil or record.ended or record.lane ~= lane then
		return
	end
	record.ended, record.endWhy = true, why
	local now = DotaTime()
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s open-lane-end why=%s lane=%d target=%s held=%.0f from=%s",
			now,
			TeamName(team),
			why,
			lane,
			record.targetName or "-",
			now - (record.at or now),
			ShortName(bot)
		)
	)
end

-- Should the push on `current` switch lanes? targetHp: the current target's seen HP ratio (nil: unseen or none); src:
-- who asks ("strength", "window", "hg-wait"). Returns lane, target, kind, trigger, why: lane, target and kind of a new
-- switch (then also the team's record), else nil with the trigger and why (OpenLaneRules.Trigger / Pick). A switch held
-- (OpenLaneRules.Held) answers nil, why "held", to everyone else: one switch per team at a time.
function OpenLane.Pick(bot, current, targetHp, src)
	local team = GetTeam()
	local now = DotaTime()
	local state = TeamState(team)
	if current == nil or current < 1 or current > 3 then
		return nil, nil, nil, nil, "no-lane"
	end
	if state.record ~= nil and not state.record.ended and Rules.Held(state.record, now) then
		return nil, nil, nil, nil, "held"
	end
	local read = OpenLane.Read(team, now)
	local neighbourOpen = false
	for lane = 1, 3 do
		if Rules.IsNeighbour(current, lane) and read.lanes[lane].kind == "rax" then
			neighbourOpen = true
		end
	end
	local currentInfo = read.lanes[current]
	local trigger = Rules.Trigger({
		currentDone = currentInfo.kind == nil,
		currentT3 = currentInfo.kind == "t3",
		neighbourOpen = neighbourOpen,
	})
	-- Every read with 2+ of ours on their high ground is logged, a switch asked or not: the evidence for the backdoor.
	LogReads(state, team, read, now, bot)
	if trigger == nil then
		return nil, nil, nil, nil, "no-trigger"
	end
	local enemyT4 = OpenLane.EnemyT4()
	-- A done lane may go on to the T4s instead (OpenLaneRules.T4DeadWindow); read only for that trigger, on their high
	-- ground, with a T4 standing.
	local t4Window = nil
	if trigger == "lane-done" and enemyT4 and read.atHg >= Rules.MIN_AT_HG then
		t4Window = OpenLane.T4WindowRead(bot, read.creepsHg)
	end
	local lane, why = Rules.Pick({
		current = current,
		trigger = trigger,
		atHg = read.atHg,
		targetHp = targetHp,
		lanes = read.lanes,
		enemyT4 = enemyT4,
		creepsHg = read.creepsHg,
		t4Window = t4Window,
	})
	-- The group is finishing an enemy T4 it can take safely: no switch and no back-off, it keeps that target
	-- (OpenLaneRules.FinishT4). Read only when a switch or a back-off would be made, at most once a second per team.
	if lane ~= nil or Rules.BackOffWhy(trigger, why) then
		local finishRead, finishing, fallSecs = OpenLane.FinishT4Read(state, now)
		if finishing then
			LogSkip(
				state,
				team,
				"finishing-t4",
				trigger,
				current,
				src,
				now,
				bot,
				string.format(
					" fall=%.1f hp=%d tower=%s allies=%d hitting=%d",
					fallSecs or -1,
					finishRead.hp or 0,
					tostring(finishRead.tower),
					finishRead.allies or 0,
					finishRead.hitting or 0
				)
			)
			return nil, nil, nil, trigger, "finishing-t4"
		end
	end
	if lane == nil then
		-- Not on their high ground is the usual answer outside a base push: not logged.
		if why ~= "not-at-hg" then
			local extra = nil
			if (why == "t4-dead-window" or why == "t4-refused") and t4Window ~= nil then
				extra = string.format(
					" dead=%d respawnMin=%.0f t4Secs=%.0f",
					t4Window.dead or 0,
					t4Window.nthLeft or -1,
					t4Window.t4Secs or -1
				)
			elseif why == "no-creeps-in-base" then
				extra = string.format(" creepsHg=%d", read.creepsHg)
			elseif why == "t3-no-creeps-damage" then
				extra = OpenLane.TakeSkipText(read)
			end
			LogSkip(state, team, why, trigger, current, src, now, bot, extra)
		end
		return nil, nil, nil, trigger, why
	end
	local info = read.lanes[lane]
	state.record = {
		lane = lane,
		from = current,
		target = info.target,
		targetName = BuildingName(info.target),
		kind = info.kind,
		at = now,
		src = src,
	}
	state.skipWhy = nil
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s open-lane-switch lane=%d was=%d src=%s trigger=%s target=%s kind=%s dist=%.0f atHg=%d creepsHg=%d creeps900=%d enemyT4=%s dead=%s t4Win=%s take=%s from=%s",
			now,
			TeamName(team),
			lane,
			current,
			tostring(src),
			trigger,
			state.record.targetName,
			tostring(info.kind),
			info.dist < math.huge and info.dist or -1,
			read.atHg,
			read.creepsHg,
			info.creeps900,
			YesNo(enemyT4),
			t4Window ~= nil and tostring(t4Window.dead) or "-",
			t4Window ~= nil and t4Window.why or "-",
			OpenLane.TakeText(info),
			ShortName(bot)
		)
	)
	return lane, info.target, info.kind, trigger, "ok"
end

-- PushThink on the record's lane: walk to the record's building while farther than WALK_NEAR from it (the lane's own
-- front has no wave of ours: the walk there would leave their high ground), for a bot on their high ground. Within
-- WALK_NEAR the push's own steps take over (OpenLane.NearTarget), with the record's building as the target (push.lua
-- pickPushTarget, OpenLaneRules.NearTarget; `[SHy-PUSH] open-lane-target`). Returns true when it gave the move.
function OpenLane.WalkThink(bot, lane)
	local target = OpenLane.Target(lane, bot)
	if target == nil then
		return false
	end
	-- Only a bot already on their high ground: a joiner from across the map walks the usual way (the lane front).
	if GetUnitToLocationDistance(bot, EnemyFountain()) > Rules.HG_RADIUS then
		return false
	end
	local dist = GetUnitToUnitDistance(bot, target)
	if dist <= WALK_NEAR then
		return false
	end
	local now = DotaTime()
	if now >= (bot._openLaneWalkLogAt or -999) then
		bot._openLaneWalkLogAt = now + BOT_LOG_SECONDS
		print(
			string.format(
				"[SHy-PUSH] t=%.0f %s open-lane-walk lane=%d target=%s dist=%.0f",
				now,
				ShortName(bot),
				lane,
				BuildingName(target),
				dist
			)
		)
	end
	bot:Action_MoveToLocation(target:GetLocation())
	return true
end

-- True while this lane is the record's and its building is within WALK_NEAR: PushThink then skips the walk back to the
-- lane's own front.
function OpenLane.NearTarget(bot, lane)
	local target = OpenLane.Target(lane, bot)
	return target ~= nil and GetUnitToUnitDistance(bot, target) <= WALK_NEAR
end

-- The wait spot on `lane` (question 8): WAIT_BACK from the rim (the lane's enemy T3 spot, kept while it stood; the
-- lane front when it was never read) along the lane's own path toward our side. Per team and lane, every 3s. Returns
-- spot, anchor (nil, nil when the lane path gives no point).
function OpenLane.WaitSpot(team, lane)
	local state = TeamState(team)
	local now = DotaTime()
	local cached = state.waitSpots[lane]
	if cached ~= nil and now - cached.at < 3 and now >= cached.at then
		return cached.spot, cached.anchor
	end
	OpenLane.LaneTarget(lane)
	local enemyTeam = GetOpposingTeam()
	local anchor = t3Spots[enemyTeam] ~= nil and t3Spots[enemyTeam][lane] or GetLaneFrontLocation(team, lane, 0)
	local ancient = GetAncient(enemyTeam)
	local spot = nil
	local along = anchor ~= nil and GetAmountAlongLane(lane, anchor) or nil
	if along ~= nil and along.amount ~= nil and ancient ~= nil and not ancient:IsNull() then
		local ancientLoc = ancient:GetLocation()
		-- Back is the direction along the lane away from their Ancient.
		local ahead = GetLocationAlongLane(lane, math.min(1, along.amount + 0.05))
		local behind = GetLocationAlongLane(lane, math.max(0, along.amount - 0.05))
		local step = Dist2(ahead, ancientLoc) > Dist2(behind, ancientLoc) and 0.005 or -0.005
		for k = 1, 120 do
			local amount = along.amount + step * k
			if amount < 0 or amount > 1 then
				break
			end
			local location = GetLocationAlongLane(lane, amount)
			if Dist2(location, anchor) >= Rules.WAIT_BACK then
				spot = location
				break
			end
		end
	end
	state.waitSpots[lane] = { at = now, spot = spot, anchor = anchor }
	return spot, anchor
end

-- A bot whose high-ground go on `lane` is held for a far ally (OpenLaneRules.HgWait). read: the team's hg-ready read
-- on this lane (push.lua Push.hgReadyByTeam). First the open-lane switch (OpenLane.Pick, src "hg-wait"; a switch the
-- team already made from this lane counts too): the bot walks to its building. Else it walks to the wait spot and holds
-- there. Returns true when it gave the order.
function OpenLane.HgWaitThink(bot, lane, read)
	local team = GetTeam()
	local now = DotaTime()
	local switchLane = OpenLane.Pick(bot, lane, nil, "hg-wait")
	local record = TeamState(team).record
	if switchLane == nil and record ~= nil and not record.ended and record.from == lane and record.lane ~= lane then
		switchLane = record.lane
	end
	local switchTarget = switchLane ~= nil and OpenLane.Target(switchLane, bot) or nil
	local act =
		Rules.HgWait({ holding = read ~= nil and not read.ok, far = read and read.far, switched = switchTarget ~= nil })
	if act == nil then
		return false
	end
	local logDue = now >= (bot._hgWaitLogAt or -999)
	if act == "switch" then
		if logDue then
			bot._hgWaitLogAt = now + BOT_LOG_SECONDS
			print(
				string.format(
					"[SHy-PUSH] t=%.0f %s hg-wait-switch lane=%d to=%d far=%d n=%d target=%s dist=%.0f",
					now,
					ShortName(bot),
					lane,
					switchLane,
					read.far or 0,
					read.n or 0,
					BuildingName(switchTarget),
					GetUnitToUnitDistance(bot, switchTarget)
				)
			)
		end
		-- Until the push takes the new lane (the strength window follows the record within its 2.5s tick): hit the
		-- building when in reach, else walk to it.
		if GetUnitToUnitDistance(bot, switchTarget) <= bot:GetAttackRange() + 150 then
			bot:Action_AttackUnit(switchTarget, true)
		else
			bot:Action_MoveToLocation(switchTarget:GetLocation())
		end
		return true
	end
	local spot, anchor = OpenLane.WaitSpot(team, lane)
	if spot == nil then
		return false
	end
	local dist = GetUnitToLocationDistance(bot, spot)
	if logDue then
		bot._hgWaitLogAt = now + BOT_LOG_SECONDS
		print(
			string.format(
				"[SHy-PUSH] t=%.0f %s hg-wait-back lane=%d far=%d n=%d dist=%.0f rimDist=%.0f spot=%.0f,%.0f",
				now,
				ShortName(bot),
				lane,
				read.far or 0,
				read.n or 0,
				dist,
				anchor ~= nil and GetUnitToLocationDistance(bot, anchor) or -1,
				spot.x,
				spot.y
			)
		)
	end
	if dist > Rules.WAIT_NEAR then
		bot:Action_MoveToLocation(spot)
	end
	return true
end

-- Enemy heroes alive now (dead ones included in the players list; an alive count is not a visible count).
function OpenLane.EnemiesAlive()
	local alive = 0
	for _, pid in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if IsHeroAlive(pid) then
			alive = alive + 1
		end
	end
	return alive
end

-- The back-off (OpenLaneRules.BackOff, from the strength window in strength_push.lua): for BACK_OFF_SECONDS our bots on
-- their high ground walk off it, to the back-off spot (OpenLane.BackOffSpot) and hold there, and the lane's push desire
-- is at least BACK_OFF_DESIRE for them (strength_push.lua StrengthPush.LaneDesire), so the walk runs in the push mode.
-- It ends early when the push has a reason to stay again (OpenLaneRules.BackOffLive: 2 or fewer of them alive, our advantage window).
-- Lines: [SHy-PUSH] open-lane-back-off lane= pick= alive= onHg= from= (team, at the start);
-- open-lane-back-walk lane= dist= hgDist= to= (per bot, every 5s while it walks); open-lane-back-off-end why= lane=
-- held= alive= onHg= (team, once: onHg= is how many of ours are still on their high ground).
OpenLane.BACK_OFF_DESIRE = 0.8 -- as push_rules.lua HG_PULL_OUT_DESIRE (a lone bot's pull-out from a gather)
function OpenLane.StartBackOff(team, lane, pickWhy, aliveThem, bot)
	local state = TeamState(team)
	local now = DotaTime()
	state.backOff = { lane = lane, at = now, ended = false }
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s open-lane-back-off lane=%d pick=%s alive=%d onHg=%d from=%s",
			now,
			TeamName(team),
			lane,
			tostring(pickWhy),
			aliveThem or -1,
			OpenLane.Read(team, now).atHg,
			ShortName(bot)
		)
	)
end

-- The team's running back-off record { lane, at }, or nil; ends it (one open-lane-back-off-end line) once
-- OpenLaneRules.BackOffLive says so. windowOn: our advantage window runs (push.lua Push.AdvantageActive).
function OpenLane.BackOff(windowOn)
	local team = GetTeam()
	local state = TeamState(team)
	local record = state.backOff
	if record == nil or record.ended then
		return nil
	end
	local now = DotaTime()
	local aliveThem = OpenLane.EnemiesAlive()
	local live, why = Rules.BackOffLive({ age = now - record.at, aliveThem = aliveThem, windowOn = windowOn })
	if live then
		return record
	end
	record.ended = true
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s open-lane-back-off-end why=%s lane=%d held=%.0f alive=%d onHg=%d",
			now,
			TeamName(team),
			why,
			record.lane,
			now - record.at,
			aliveThem,
			OpenLane.Read(team, now).atHg
		)
	)
	return nil
end

-- A back-off record is open (not yet ended) for the team: the cheap check before OpenLane.BackingOff's reads.
function OpenLane.BackOffRunning(team)
	local record = TeamState(team).backOff
	return record ~= nil and not record.ended
end

-- Where a back-off on `lane` walks to (per team and lane, every 3s): the lane's wait spot (OpenLane.WaitSpot), moved
-- further back along the lane's path until it is BACK_OFF_MARGIN past their high ground (HG_RADIUS from their
-- fountain): a wait spot is 1600 back from the rim, and on a lane whose rim is deep in their base that is still on it
-- (game 284's mid wait spot read about 5200 from their fountain). Returns spot, why ("spot", "lane": moved back, "home":
-- the lane path gave no point, our fountain).
local BACK_OFF_MARGIN = 400 -- a choice: a few steps past the line, so a bot at the spot does not stand on it
function OpenLane.BackOffSpot(team, lane)
	local state = TeamState(team)
	local now = DotaTime()
	state.backOffSpots = state.backOffSpots or {}
	local cached = state.backOffSpots[lane]
	if cached ~= nil and now - cached.at < 3 and now >= cached.at then
		return cached.spot, cached.why
	end
	local fountain = EnemyFountain()
	local need = Rules.HG_RADIUS + BACK_OFF_MARGIN
	local spot, why = OpenLane.WaitSpot(team, lane), "spot"
	if spot ~= nil and Dist2(spot, fountain) < need then
		local along = GetAmountAlongLane(lane, spot)
		local found = nil
		if along ~= nil and along.amount ~= nil then
			-- Back is the direction along the lane away from their fountain.
			local ahead = GetLocationAlongLane(lane, math.min(1, along.amount + 0.05))
			local behind = GetLocationAlongLane(lane, math.max(0, along.amount - 0.05))
			local step = Dist2(ahead, fountain) > Dist2(behind, fountain) and 0.005 or -0.005
			for k = 1, 200 do
				local amount = along.amount + step * k
				if amount < 0 or amount > 1 then
					break
				end
				local location = GetLocationAlongLane(lane, amount)
				if Dist2(location, fountain) >= need then
					found = location
					break
				end
			end
		end
		spot, why = found, "lane"
	end
	if spot == nil then
		spot, why = team == TEAM_RADIANT and Utils.RadiantFountainTpPoint or Utils.DireFountainTpPoint, "home"
	end
	state.backOffSpots[lane] = { at = now, spot = spot, why = why }
	return spot, why
end

-- A bot that walks off during a back-off (OpenLane.BackOff): the back-off record, else nil. A bot on their high ground
-- (HG_RADIUS from their fountain) starts the walk; once started (bot._openLaneBackAt = the record's start) it keeps
-- walking until it is within WAIT_NEAR of the back-off spot (OpenLane.BackOffSpot), then holds there while the
-- back-off runs, so it neither stops on the line nor walks back up. A bot that was never on it is left alone.
function OpenLane.BackingOff(bot, windowOn)
	local record = TeamState(GetTeam()).backOff
	if record == nil or record.ended then
		return nil
	end
	-- The end is checked first, so it prints (with onHg=) once the bots are off as well.
	record = OpenLane.BackOff(windowOn)
	if record == nil or not bot:IsAlive() then
		return nil
	end
	if bot._openLaneBackAt ~= record.at then
		if GetUnitToLocationDistance(bot, EnemyFountain()) > Rules.HG_RADIUS then
			return nil
		end
		bot._openLaneBackAt = record.at
	end
	return record
end

-- PushThink (any lane) during a back-off: a bot that walks off (OpenLane.BackingOff) moves to the back-off spot, and
-- holds there once within WAIT_NEAR. Returns true when it gave the order.
function OpenLane.BackOffThink(bot, windowOn)
	local record = OpenLane.BackingOff(bot, windowOn)
	if record == nil then
		return false
	end
	local spot, to = OpenLane.BackOffSpot(GetTeam(), record.lane)
	local dist = GetUnitToLocationDistance(bot, spot)
	local now = DotaTime()
	if now >= (bot._openLaneBackLogAt or -999) then
		bot._openLaneBackLogAt = now + BOT_LOG_SECONDS
		print(
			string.format(
				"[SHy-PUSH] t=%.0f %s open-lane-back-walk lane=%d dist=%.0f hgDist=%.0f to=%s",
				now,
				ShortName(bot),
				record.lane,
				dist,
				GetUnitToLocationDistance(bot, EnemyFountain()),
				to
			)
		)
	end
	if dist > Rules.WAIT_NEAR then
		bot:Action_MoveToLocation(spot)
	end
	return true
end

return OpenLane
