-- Team-wide kill advantage for push and Roshan.
-- A dead enemy raises both. An early return to the fountain (buyback) drops push.
local KillWindow = {}

local enemies = {}
local pushLockUntil = -999
local pushLogged = {}
local roshLogged = {}
local heldLogged = {}
local LOCK_SECONDS = 20
local KillWindowRules = require(GetScriptDirectory() .. "/lib/systems/kill_window_rules")
-- Reincarnation reads per enemy player ID (KillWindow.CountedAlive, #405).
local reincarnation = {}

local function Now()
	return DotaTime()
end

local function TeamLabel()
	if GetTeam() == TEAM_DIRE then
		return "dire"
	end
	return "radiant"
end

local function ShouldLog()
	local me = GetBot()
	if me == nil or me.IsBot == nil or not me:IsBot() then
		return false
	end
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil and member.IsBot ~= nil and member:IsBot() then
			return member == me
		end
	end
	return false
end

local function ShortName(name)
	if type(name) ~= "string" or name == "" then
		return "?"
	end
	return string.gsub(name, "npc_dota_hero_", "")
end

local function HeroName(pid)
	local ok, name = pcall(GetSelectedHeroName, pid)
	if ok then
		return ShortName(name)
	end
	return tostring(pid)
end

local function Fountain(team)
	if team == TEAM_RADIANT then
		return Vector(-7172, -6652, 384)
	end
	return Vector(6982, 6422, 392)
end

local function Dist(posA, posB)
	if posA == nil or posB == nil or posA.x == nil or posB.x == nil then
		return 99999
	end
	local dx = posA.x - posB.x
	local dy = posA.y - posB.y
	return math.sqrt(dx * dx + dy * dy)
end

local function LastSeen(pid)
	local info = GetHeroLastSeenInfo(pid)
	if info == nil then
		return nil
	end
	return info[1]
end

local function FindEnemy(pid)
	local list = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	if list == nil then
		return nil
	end
	for _, hero in pairs(list) do
		if
			hero ~= nil
			and hero.IsHero ~= nil
			and hero:IsHero()
			and hero.GetPlayerID ~= nil
			and hero:GetPlayerID() == pid
		then
			local illusion = false
			if hero.IsIllusion ~= nil then
				local ok, value = pcall(function()
					return hero:IsIllusion()
				end)
				illusion = ok and value == true
			end
			if not illusion then
				return hero
			end
		end
	end
	return nil
end

local function RespawnOf(pid)
	local hero = FindEnemy(pid)
	if hero ~= nil and hero.GetRespawnTime ~= nil then
		local ok, respawnTime = pcall(function()
			return hero:GetRespawnTime()
		end)
		if ok and type(respawnTime) == "number" and respawnTime > 5 and respawnTime < 140 then
			return respawnTime, true
		end
	end
	return 30, false
end

local function Print(line)
	pcall(print, line)
end

-- Does a visible enemy hold the Aegis? Unverified for enemy heroes: the modifier name is not in the game files we
-- have (a hidden modifier has no tooltip), and an enemy's items may not read (docs/BOT_API_RUNTIME.md). Both are
-- tried; the aegis-seen line names the read that answered (src=modifier|item), so a game settles it.
local function AegisRead(hero)
	local okModifier, hasModifier = pcall(function()
		return hero:HasModifier("modifier_item_aegis")
	end)
	if okModifier and hasModifier == true then
		return true, "modifier"
	end
	local okItem, slot = pcall(function()
		return hero:FindItemSlot("item_aegis")
	end)
	if okItem and type(slot) == "number" and slot >= 0 then
		return true, "item"
	end
	return false, nil
end

-- IsHeroAlive through the reincarnation hold (KillWindowRules.Step, #405 game 138 74:00): an enemy last seen with the
-- Aegis, or a Wraith King whose Reincarnation is not known to be on cooldown, still counts alive for the delay after
-- he falls. Returns the alive value TickRaw counts, and the time he fell when a held death has just run out (the death
-- then counts from that time). Lines are queued and printed by the logging bot, so none is lost to another bot's tick.
function KillWindow.CountedAlive(pid, apiAlive, now)
	local state = reincarnation[pid]
	if state == nil then
		local name = HeroName(pid)
		state = { name = name, wraithKing = name == "skeleton_king", lines = {} }
		reincarnation[pid] = state
	end
	if apiAlive and now >= (state.scanAt or -999) then
		state.scanAt = now + KillWindowRules.SCAN_EVERY
		local hero = FindEnemy(pid)
		-- Only a hero we see: an unseen handle answers placeholders (docs/BOT_API_RUNTIME.md, "Calls the engine refuses").
		local okSeen, seen = pcall(function()
			return hero ~= nil and hero:IsAlive() and hero:CanBeSeen()
		end)
		if okSeen and seen == true then
			local hasAegis, source = AegisRead(hero)
			local okLevel, level = pcall(function()
				return hero:GetLevel()
			end)
			if KillWindowRules.NoteSighting(state, now, hasAegis, okLevel and level or nil) and hasAegis then
				state.lines[#state.lines + 1] =
					string.format("[SHy-FIGHT] t=%.0f %s aegis-seen %s src=%s", now, TeamLabel(), state.name, source)
			end
		end
	end
	local alive, event, downFor = KillWindowRules.Step(state, now, apiAlive, state.wraithKing)
	local heldDownAt = nil
	if event == "hold" then
		state.lines[#state.lines + 1] = string.format(
			"[SHy-FIGHT] t=%.0f %s death %s aegis-pending=yes via=%s hold=%.1fs counted=no",
			now,
			TeamLabel(),
			state.name,
			state.holdVia,
			state.holdUntil - now
		)
	elseif event == "back" then
		-- The line the alive-again check prints for an Aegis it did not foresee, plus held=yes.
		state.lines[#state.lines + 1] = string.format(
			"[SHy-FIGHT] t=%.0f %s %s %s deadFor=%.0fs push stays held=yes",
			now,
			TeamLabel(),
			state.holdVia == "wk" and "reincarnation" or "aegis",
			state.name,
			downFor or 0
		)
	elseif event == "expired" then
		heldDownAt = state.downAt
		state.lines[#state.lines + 1] = string.format(
			"[SHy-FIGHT] t=%.0f %s death-held %s via=%s heldFor=%.1fs counted=yes",
			now,
			TeamLabel(),
			state.name,
			state.holdVia or "?",
			downFor or 0
		)
	end
	if #state.lines > 0 and ShouldLog() then
		for _, line in ipairs(state.lines) do
			Print(line)
		end
		state.lines = {}
	end
	return alive, heldDownAt
end

local function Empty()
	return { fresh = 0, buyback = false, lockLeft = 0, names = "" }
end

local function TickRaw()
	local now = Now()
	local enemyTeam = GetOpposingTeam()
	local fountain = Fountain(enemyTeam)
	local fresh = 0
	local names = {}
	for _, pid in pairs(GetTeamPlayers(enemyTeam)) do
		local alive = IsHeroAlive(pid)
		local heldDownAt
		alive, heldDownAt = KillWindow.CountedAlive(pid, alive, now)
		local slot = enemies[pid]
		if slot == nil then
			enemies[pid] = { alive = alive, name = HeroName(pid) }
		else
			if slot.name == nil then
				slot.name = HeroName(pid)
			end
			if slot.alive and not alive then
				local seen = LastSeen(pid)
				local respawnFor, known = RespawnOf(pid)
				slot.alive = false
				slot.deathAt = now
				slot.respawnFor = respawnFor
				slot.respawnKnown = known
				slot.deathLoc = seen and seen.location or nil
				slot.pending = false
				pushLockUntil = -999
				if ShouldLog() then
					Print(
						string.format(
							"[SHy-FIGHT] t=%.0f %s death %s respawn=%.0fs known=%s push+rosh up",
							now,
							TeamLabel(),
							slot.name,
							respawnFor,
							tostring(known)
						)
					)
				end
			elseif not slot.alive and alive then
				slot.alive = true
				slot.backAt = now
				slot.pending = true
			end
			if slot.alive and slot.pending and slot.backAt ~= nil and now <= slot.backAt + 8 then
				local elapsed = slot.deathAt and (slot.backAt - slot.deathAt) or 999
				local seen = LastSeen(pid)
				local seenFresh = seen ~= nil and seen.time_since_seen ~= nil and seen.time_since_seen < 2
				local atFountain = seenFresh and Dist(seen.location, fountain) < 2500
				local atDeath = seenFresh and slot.deathLoc ~= nil and Dist(seen.location, slot.deathLoc) < 1500
				local earlyByTimer = slot.respawnKnown and elapsed + 6 < (slot.respawnFor or 30)
				local earlyByFountain = atFountain and elapsed < 10
				if earlyByTimer or earlyByFountain or (atDeath and elapsed < 8) then
					local kind = "buyback"
					if atDeath and not atFountain and not earlyByFountain then
						kind = "aegis"
					elseif not atFountain and not earlyByTimer then
						kind = "early-respawn"
					end
					-- Aegis means the kill did not stick, so the push raise is over.
					-- Only a fountain return (or a timer-proven early respawn) is a buyback.
					if kind ~= "aegis" then
						pushLockUntil = now + LOCK_SECONDS
						if ShouldLog() then
							Print(
								string.format(
									"[SHy-FIGHT] t=%.0f %s %s %s deadFor=%.0fs push down %ds",
									now,
									TeamLabel(),
									kind,
									slot.name,
									elapsed,
									LOCK_SECONDS
								)
							)
						end
					elseif ShouldLog() then
						Print(
							string.format(
								"[SHy-FIGHT] t=%.0f %s aegis %s deadFor=%.0fs push stays",
								now,
								TeamLabel(),
								slot.name,
								elapsed
							)
						)
					end
					slot.pending = false
				elseif seenFresh then
					slot.pending = false
				end
			elseif slot.pending and slot.backAt ~= nil and now > slot.backAt + 8 then
				slot.pending = false
			end
			-- A held death that ran out counts from when he fell, not from the end of the hold.
			if heldDownAt ~= nil and not slot.alive and slot.deathAt == now then
				slot.deathAt = heldDownAt
			end
			if not slot.alive and slot.deathAt ~= nil and now < slot.deathAt + (slot.respawnFor or 30) then
				fresh = fresh + 1
				names[#names + 1] = slot.name
			end
		end
	end
	local buyback = now < pushLockUntil
	return {
		fresh = fresh,
		buyback = buyback,
		lockLeft = buyback and (pushLockUntil - now) or 0,
		names = table.concat(names, ","),
	}
end

-- Seconds until the first dead enemy respawns, or nil when none is dead.
-- Dead enemies that will be back within `seconds` (respawn timer only).
function KillWindow.RespawningWithin(seconds)
	local now = Now()
	local count = 0
	for _, slot in pairs(enemies) do
		if not slot.alive and slot.deathAt ~= nil then
			local rest = slot.deathAt + (slot.respawnFor or 30) - now
			if rest <= seconds then
				count = count + 1
			end
		end
	end
	return count
end
function KillWindow.WindowLeft()
	local now = Now()
	local left = nil
	for _, slot in pairs(enemies) do
		if not slot.alive and slot.deathAt ~= nil then
			local rest = slot.deathAt + (slot.respawnFor or 30) - now
			if rest > 0 and (left == nil or rest < left) then
				left = rest
			end
		end
	end
	return left
end

-- Seconds a respawned enemy needs to reach `loc` from its fountain, counting a TP to a
-- tower on the way. Kept between 8 and 20.
function KillWindow.TransitGrace(loc)
	local distance = Dist(Fountain(GetOpposingTeam()), loc)
	if distance >= 99999 then
		return 10
	end
	return math.max(8, math.min(20, distance / 450))
end

-- Enemies that respawned less than `grace` seconds ago and have not been seen away from
-- their fountain. They are alive but cannot contest a far objective yet.
function KillWindow.EnemiesInTransit(grace)
	local now = Now()
	local fountain = Fountain(GetOpposingTeam())
	local count = 0
	for pid, slot in pairs(enemies) do
		if slot.alive and slot.backAt ~= nil and now - slot.backAt < (grace or 15) then
			local seen = LastSeen(pid)
			local away = seen ~= nil
				and seen.time_since_seen ~= nil
				and seen.time_since_seen < 3
				and Dist(seen.location, fountain) > 3500
			if not away then
				count = count + 1
			end
		end
	end
	return count
end

function KillWindow.Tick()
	local ok, snap = pcall(TickRaw)
	if not ok or type(snap) ~= "table" then
		return Empty()
	end
	return snap
end

function KillWindow.LogPush(bot, lane, was, floor, snap, hp, allies, enemiesAlive)
	if bot == nil or bot.GetPlayerID == nil then
		return
	end
	local now = Now()
	local id = bot:GetPlayerID()
	if pushLogged[id] ~= nil and now < pushLogged[id] then
		return
	end
	pushLogged[id] = now + 4
	Print(
		string.format(
			"[SHy-FIGHT] t=%.0f %s push %s lane=%s was=%.2f floor=%.2f dead=%d (%s) allies=%d enemies=%d hp=%.2f",
			now,
			TeamLabel(),
			ShortName(bot:GetUnitName()),
			tostring(lane),
			was,
			floor,
			snap.fresh or 0,
			snap.names or "",
			allies or 0,
			enemiesAlive or 0,
			hp or 0
		)
	)
end

-- A kill window is open but the push floor is held because our base is being hit.
function KillWindow.LogPushHeld(bot, lane, snap, why)
	if bot == nil or bot.GetPlayerID == nil then
		return
	end
	local now = Now()
	local id = bot:GetPlayerID()
	if heldLogged[id] ~= nil and now < heldLogged[id] then
		return
	end
	heldLogged[id] = now + 4
	Print(
		string.format(
			"[SHy-FIGHT] t=%.0f %s push-held %s lane=%s dead=%d (%s) why=%s",
			now,
			TeamLabel(),
			ShortName(bot:GetUnitName()),
			tostring(lane),
			snap.fresh or 0,
			snap.names or "",
			(why ~= nil and why ~= "") and why or "?"
		)
	)
end

function KillWindow.LogRosh(bot, was, floor, snap)
	if bot == nil or bot.GetPlayerID == nil then
		return
	end
	local now = Now()
	local id = bot:GetPlayerID()
	if roshLogged[id] ~= nil and now < roshLogged[id] then
		return
	end
	roshLogged[id] = now + 4
	Print(
		string.format(
			"[SHy-FIGHT] t=%.0f %s rosh %s was=%.2f floor=%.2f dead=%d (%s)",
			now,
			TeamLabel(),
			ShortName(bot:GetUnitName()),
			was,
			floor,
			snap.fresh or 0,
			snap.names or ""
		)
	)
end

return KillWindow
