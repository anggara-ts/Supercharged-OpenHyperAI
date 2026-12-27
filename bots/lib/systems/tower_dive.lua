-- The game reads for tower_dive_rules.lua (#12): may this bot chase this nearly dead hero under that enemy tower? One
-- answer per bot, target and frame, so every rule that ends a chase at a tower (the pick-off, the duel read, the chase
-- stop, the early anti-dive, attack mode's reckless check) gets the same one. Nothing calls it on its own.
--
-- The tower's damage comes from GameValues.Tower (scripts/npc/npc_units.txt), never from the engine: an enemy tower in
-- fog refuses GetAttackDamage, and a tower's attack is the same for its tier all game.
--
-- State on the bot's handle: bot._towerDive = { pid, name, tower, at, lastGo } while a dive runs.
-- Lines ([SHy-DIVE], per bot):
--   tower-dive act=go|no why= target= tower= gate= hp= targetHp= targetHpAbs= reach= kill= under= towerDps= targetDps=
--     left= backup= dist= towerDist=   on a change of act / why / target, else every LOG_SECONDS. A target that is not
--     nearly dead and a base tower print nothing.
--   tower-dive-end why=killed|over|died|<the no that ended it> target= tower= secs= hp=   once per dive (Settle, or a no)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
local TempoRules = require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
local Rules = require(GetScriptDirectory() .. "/lib/systems/tower_dive_rules")

local TowerDive = {}
TowerDive.Rules = Rules

local LOG_SECONDS = 3
-- The tower a target stands at: its reach from centre to centre (700 + 144 + 24, LaneTowerRules.Reach) plus a margin (the
-- pick-off's and the duel read's 900).
local TOWER_RADIUS = 900
-- Answers that say nothing about the dive itself.
local QUIET = { ["target-hp"] = true, ["base-tower"] = true, ["no-tower"] = true }

local function Short(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

-- The standing enemy tower nearest to a unit within TOWER_RADIUS, or nil. By tower id: the building lists skip a tower
-- that is invulnerable (a T2 behind its standing T1), which still shoots.
function TowerDive.TowerBy(unit)
	local best, bestDist = nil, TOWER_RADIUS
	for id = 0, 10 do
		local tower = GetTower(GetOpposingTeam(), id)
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			local dist = GetUnitToUnitDistance(tower, unit)
			if dist <= bestDist then
				best, bestDist = tower, dist
			end
		end
	end
	return best
end

local function EndDive(bot, dive, why)
	bot._towerDive = nil
	pcall(
		print,
		string.format(
			"[SHy-DIVE] t=%.0f %s tower-dive-end why=%s target=%s tower=%s secs=%.1f hp=%.2f",
			DotaTime(),
			Short(bot),
			why,
			dive.name,
			dive.tower,
			DotaTime() - dive.at,
			Fu.GetHP(bot)
		)
	)
end

-- Closes a dive nobody asked about for HOLD_SECONDS: the target died, we died, or the chase went elsewhere. Cheap
-- without a dive; one mode calls it every think (mode_retreat_generic.lua).
function TowerDive.Settle(bot)
	local dive = bot._towerDive
	if dive == nil then
		return
	end
	if not bot:IsAlive() then
		return EndDive(bot, dive, "died")
	end
	if not IsHeroAlive(dive.pid) then
		return EndDive(bot, dive, "killed")
	end
	if DotaTime() - dive.lastGo > Rules.HOLD_SECONDS then
		return EndDive(bot, dive, "over")
	end
end

-- Other enemy heroes near the target or the bot, seen now or in the last 5 s. On the module table: the chase stop
-- (mode_retreat_generic.lua, DiveRules.TowerChaseDecision's backup) asks the same count, for any target HP. One count
-- per bot, target and frame (bot._towerDiveBackup), so the chase stop and the read in the same think agree.
function TowerDive.Backup(bot, target, targetId)
	local frame = GameTime()
	local kept = bot._towerDiveBackup
	if kept ~= nil and kept.frame == frame and kept.pid == targetId then
		return kept.count
	end
	local count, seen = 0, {}
	for _, unit in ipairs({ target, bot }) do
		for _, playerId in ipairs(Fu.GetLastSeenEnemiesNearLoc(unit:GetLocation(), Rules.BACKUP_RADIUS)) do
			if playerId ~= targetId and not seen[playerId] then
				seen[playerId] = true
				count = count + 1
			end
		end
	end
	if kept == nil then
		bot._towerDiveBackup = { frame = frame, pid = targetId, count = count }
	else
		kept.frame, kept.pid, kept.count = frame, targetId, count
	end
	return count
end

-- What Rules.Decide needs, or nil when the target or the tower cannot be read.
function TowerDive.Read(bot, target, tower)
	if
		not Fu.IsValidHero(target)
		or not target:CanBeSeen()
		or not Fu.CanBeAttacked(target)
		or Fu.IsSuspiciousIllusion(target)
	then
		return nil
	end
	local tier = tower ~= nil and TempoRules.TowerTier(tower:GetUnitName()) or nil
	local values = tier ~= nil and GameValues.Tower[tier] or nil
	if values == nil then
		return nil
	end
	local speed = math.max(1, bot:GetCurrentMovementSpeed())
	local dist = GetUnitToUnitDistance(bot, target)
	local towerDist = GetUnitToUnitDistance(bot, tower)
	-- Attack ranges count from hull to hull. An unseen tower's radius is answered from the table in global_overrides.lua.
	local towerReach = LaneTowerRules.Reach(values.AttackRange, tower:GetBoundingRadius(), bot:GetBoundingRadius())
	local gap = dist - bot:GetAttackRange() - bot:GetBoundingRadius() - target:GetBoundingRadius()
	local running = not Fu.IsDisabled(target)
		and Fu.IsRunning(target)
		and not target:IsFacingLocation(bot:GetLocation(), 90)
	local window = Rules.ESTIMATE_SECONDS
	local attackDps = (target:GetActualIncomingDamage(bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL) or 0)
		/ math.max(0.1, bot:GetSecondsPerAttack())
	return {
		tier = tier,
		early = Fu.IsEarlyGame(),
		hp = bot:GetHealth(),
		maxHp = bot:GetMaxHealth(),
		towerDps = bot:GetActualIncomingDamage(GameValues.TowerDps(tier), DAMAGE_TYPE_PHYSICAL) or 0,
		targetHp = target:GetHealth(),
		targetMaxHp = target:GetMaxHealth(),
		reach = Rules.ReachSeconds(gap, speed, target:GetCurrentMovementSpeed(), running),
		enter = math.max(0, towerDist - towerReach) / speed,
		kill = Rules.KillSeconds(
			target:GetHealth(),
			bot:GetEstimatedDamageToTarget(true, target, window, DAMAGE_TYPE_ALL),
			attackDps
		),
		-- From the tower's foot, the longest way out: the target may die there.
		exit = towerReach / speed,
		targetDps = (target:GetEstimatedDamageToTarget(true, bot, window, DAMAGE_TYPE_ALL) or 0) / window,
		running = running,
		backup = TowerDive.Backup(bot, target, target:GetPlayerID()),
		dist = dist,
		towerDist = towerDist,
	}
end

local function Log(bot, target, tower, gate, s, go, why, under, left)
	local now = DotaTime()
	local key = tostring(go) .. "|" .. why .. "|" .. target:GetUnitName()
	if QUIET[why] or (key == bot._towerDiveLogKey and now < (bot._towerDiveLogAt or -999)) then
		return
	end
	-- A read that swings between two answers prints at most once a second.
	if now < (bot._towerDiveLogAt or -999) - LOG_SECONDS + 1 then
		return
	end
	bot._towerDiveLogKey, bot._towerDiveLogAt = key, now + LOG_SECONDS
	pcall(
		print,
		string.format(
			"[SHy-DIVE] t=%.0f %s tower-dive act=%s why=%s target=%s tower=%s gate=%s hp=%.2f targetHp=%.2f targetHpAbs=%d reach=%.1f kill=%.1f under=%.1f towerDps=%d targetDps=%d left=%.2f backup=%d dist=%d towerDist=%d",
			now,
			Short(bot),
			go and "go" or "no",
			why,
			Short(target),
			(string.gsub(tower:GetUnitName(), "npc_dota_", "")),
			gate or "-",
			s.hp / math.max(1, s.maxHp),
			s.targetHp / math.max(1, s.targetMaxHp),
			math.floor(s.targetHp),
			math.min(99, s.reach),
			math.min(99, s.kill),
			under or -1,
			math.floor(s.towerDps),
			math.floor(s.targetDps),
			left or -1,
			s.backup,
			math.floor(s.dist),
			math.floor(s.towerDist)
		)
	)
end

-- May the bot chase this target under this tower now? tower: the enemy tower the caller looks at, or nil for the one
-- nearest to the target (none: false, "no-tower"). gate: the caller's name for the line. Returns go and why.
function TowerDive.Allows(bot, target, tower, gate)
	if bot == nil or not Fu.IsValidHero(target) then
		return false, "no-target"
	end
	tower = tower or TowerDive.TowerBy(target)
	if tower == nil then
		return false, "no-tower"
	end
	-- The usual case at a tower, answered without a read: the target is not nearly dead and no dive runs.
	if bot._towerDive == nil and Fu.GetHP(target) > Rules.TARGET_HP then
		return false, "target-hp"
	end
	local pid, frame = target:GetPlayerID(), GameTime()
	local kept = bot._towerDiveRead
	if kept ~= nil and kept.frame == frame and kept.pid == pid and kept.tower == tower then
		return kept.go, kept.why
	end
	local s = TowerDive.Read(bot, target, tower)
	if s == nil then
		return false, "no-read"
	end
	local now = DotaTime()
	local dive = bot._towerDive
	if dive ~= nil and (dive.pid ~= pid or now - dive.lastGo > Rules.HOLD_SECONDS) then
		TowerDive.Settle(bot)
		if bot._towerDive ~= nil then
			EndDive(bot, dive, "over")
		end
		dive = nil
	end
	s.on, s.age = dive ~= nil, dive ~= nil and now - dive.at or 0
	local go, why, under, left = Rules.Decide(s)
	bot._towerDiveRead = { frame = frame, pid = pid, tower = tower, go = go, why = why }
	Log(bot, target, tower, gate, s, go, why, under, left)
	if go then
		if dive == nil then
			bot._towerDive = {
				pid = pid,
				name = Short(target),
				tower = (string.gsub(tower:GetUnitName(), "npc_dota_", "")),
				at = now,
				lastGo = now,
			}
		else
			dive.lastGo = now
		end
	elseif dive ~= nil then
		EndDive(bot, dive, why)
	end
	return go, why
end

return TowerDive
