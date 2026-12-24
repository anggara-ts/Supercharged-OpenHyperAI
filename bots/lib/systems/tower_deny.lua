-- Deny our own low tower from any mode, when the bot is already near it (#521; maintainer, live game 213: "all towers
-- can be denied when low HP, and t1 can be denied if <5% even no enemy nearby to focus defending other tower. and bot
-- should not intentionally TP just to deny, only when they are nearby"). Before, only push mode denied (within 700,
-- tiers 1-2). Rules: tower_deny_rules.lua. Called once per think from ItemUsageThink (ability_item_usage_generic.lua)
-- and from push mode's Fu.TryDenyTower.
--
-- Cost: the team's own towers are read once per LIST_GAP (11 GetTower reads, shared by the team's bots); with none
-- below the deny threshold the tick returns at once. With one, each bot checks its distance every CHECK_GAP.
--
-- While a deny runs, bot._towerDenyUntil is in the future and OhaCastGuard (global_overrides.lua) skips every Lua mode
-- Think, so no mode replaces the attack order. Spells and items still run; the attack is ordered again (at most every
-- REORDER_GAP) when something else took the bot off the tower. Valve's own mode Thinks (attack for most heroes,
-- retreat, evasive maneuvers) cannot be held, so no deny starts in them (Rules.ModeHoldable) and one ends when the
-- bot switches to them.
--
-- Logs:
-- [SHy-DENY] t= <hero> tower-deny tower= hp= dist= mode= why=low|t1-free
-- [SHy-DENY] t= <hero> deny-skip tower= hp= dist= mode= why=<Rules.Decide reason> (on change, at most every 3 s)
-- [SHy-DENY] t= <hero> deny-end tower= result=dead|timeout|refused|death|<skip reason> held= orders= hits=
--   hp= denies=  (hits: attacks landed on the tower; denies: the change of the bot's deny count, GetDenies, while held)
-- [SHy-DENY] t= <hero> error=<message> (the first 3 tick errors)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/tower_deny_rules")

local X = {}

local LIST_GAP = 0.5 -- seconds between reads of the team's tower HP
local CHECK_GAP = 0.25 -- seconds between one bot's deny checks (and its hold re-checks)
local REORDER_GAP = 0.4 -- seconds before the attack on the tower is ordered again
local HOLD_AHEAD = 0.5 -- the mode-Think hold runs this far ahead of the last tick
local SKIP_LOG_GAP = 3
local ENEMY_NEAR_BOT = 900
local HIT_WINDOW = 2.0 -- the tower counts as hit when its HP fell in the last seconds
local CREEPS_AT_TOWER = 900 -- enemy lane creeps this close to the tower are at it

-- The active mode's name for Rules.ModeHoldable and the logs, from the BOT_MODE_* constants (a constant the API lacks
-- reads as nil and is skipped).
local modeNames = nil
local function modeName(mode)
	if modeNames == nil then
		modeNames = {}
		for _, pair in ipairs({
			{ BOT_MODE_NONE, "none" },
			{ BOT_MODE_LANING, "laning" },
			{ BOT_MODE_ATTACK, "attack" },
			{ BOT_MODE_ROAM, "roam" },
			{ BOT_MODE_RETREAT, "retreat" },
			{ BOT_MODE_SECRET_SHOP, "secret_shop" },
			{ BOT_MODE_SIDE_SHOP, "side_shop" },
			{ BOT_MODE_RUNE, "rune" },
			{ BOT_MODE_PUSH_TOWER_TOP, "push_tower_top" },
			{ BOT_MODE_PUSH_TOWER_MID, "push_tower_mid" },
			{ BOT_MODE_PUSH_TOWER_BOT, "push_tower_bot" },
			{ BOT_MODE_DEFEND_TOWER_TOP, "defend_tower_top" },
			{ BOT_MODE_DEFEND_TOWER_MID, "defend_tower_mid" },
			{ BOT_MODE_DEFEND_TOWER_BOT, "defend_tower_bot" },
			{ BOT_MODE_ASSEMBLE, "assemble" },
			{ BOT_MODE_TEAM_ROAM, "team_roam" },
			{ BOT_MODE_FARM, "farm" },
			{ BOT_MODE_DEFEND_ALLY, "defend_ally" },
			{ BOT_MODE_EVASIVE_MANEUVERS, "evasive_maneuvers" },
			{ BOT_MODE_ROSHAN, "roshan" },
			{ BOT_MODE_ITEM, "item" },
			{ BOT_MODE_WARD, "ward" },
			{ BOT_MODE_OUTPOST, "outpost" },
		}) do
			if pair[1] ~= nil then
				modeNames[pair[1]] = pair[2]
			end
		end
	end
	return modeNames[mode] or tostring(mode)
end

local function heroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function towerName(tower)
	local okN, name = pcall(tower.GetUnitName, tower)
	return okN and (string.gsub(tostring(name), "npc_dota_", "")) or "?"
end

local function towerAlive(tower)
	return tower ~= nil and not tower:IsNull() and tower:IsAlive()
end

local function towerHp(tower)
	local maxHp = tower:GetMaxHealth()
	if maxHp == nil or maxHp <= 0 then
		return 1
	end
	return tower:GetHealth() / maxHp
end

-- The team's own towers below the deny threshold, read once per LIST_GAP for the whole team (the team's bots share
-- this module). "Hit" is the tower's own HP falling between two reads: no damage-history read on a building is used in
-- this repo, and global_overrides.lua makes WasRecentlyDamagedByAnyHero return nil for a unit that is not a hero.
local teamLists = {}
local teamHp = {}
local function lowTowers(team, now)
	local cached = teamLists[team]
	if cached ~= nil and now - cached.at < LIST_GAP then
		return cached.list
	end
	local history = teamHp[team]
	if history == nil then
		history = {}
		teamHp[team] = history
	end
	local list = {}
	for towerId = 0, 10 do
		local tower = GetTower(team, towerId)
		if towerAlive(tower) then
			local health = tower:GetHealth()
			local seen = history[towerId]
			if seen == nil or seen.tower ~= tower then
				seen = { tower = tower, hp = health, dropAt = -99 }
				history[towerId] = seen
			elseif health < seen.hp then
				seen.dropAt = now
			end
			seen.hp = health
			if Rules.IsLow(towerHp(tower)) then
				list[#list + 1] = { tower = tower, id = towerId, tier = Rules.Tier(towerId) }
			end
		else
			history[towerId] = nil
		end
	end
	teamLists[team] = { at = now, list = list }
	return list
end

-- Did the tower lose HP in the last HIT_WINDOW seconds (seen by the list reads)?
local function towerHit(team, towerId, now)
	local seen = teamHp[team] ~= nil and teamHp[team][towerId] or nil
	return seen ~= nil and now - seen.dropAt <= HIT_WINDOW
end

-- Enemy lane creeps at the tower (backdoor protection is off while they are there).
local function creepsAtTower(bot, tower)
	for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
		if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, tower) <= CREEPS_AT_TOWER then
			return true
		end
	end
	return false
end

local function facts(bot, tower, towerId, tier, dist, reach, now)
	local range = bot:GetAttackRange()
	local backdoor = tower:HasModifier("modifier_backdoor_protection")
		or tower:HasModifier("modifier_backdoor_protection_in_base")
	local threatened = towerHit(bot:GetTeam(), towerId, now)
		or #Fu.GetEnemiesNearLoc(tower:GetLocation(), Rules.ENEMY_NEAR_TOWER) > 0
	local enemiesNearBot = 0
	for _, enemy in pairs(Fu.GetNearbyHeroes(bot, ENEMY_NEAR_BOT, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			enemiesNearBot = enemiesNearBot + 1
		end
	end
	return {
		tier = tier,
		hp = towerHp(tower),
		dist = dist,
		reach = reach,
		inRange = dist <= range + tower:GetBoundingRadius() + bot:GetBoundingRadius(),
		attackable = Fu.CanBeAttacked(tower),
		backdoor = backdoor,
		-- Only read when it matters (backdoor protection on).
		creepHit = backdoor and creepsAtTower(bot, tower),
		threatened = threatened,
		botHp = Fu.GetHP(bot),
		enemiesNearBot = enemiesNearBot,
		busy = bot:IsCastingAbility() or bot:IsChanneling() or bot:IsUsingAbility(),
		holdable = Rules.ModeHoldable(modeName(bot:GetActiveMode()), bot._ohaAttackOverride),
	}
end

local function logLine(bot, now, what, tower, dist, why)
	pcall(
		print,
		string.format(
			"[SHy-DENY] t=%.0f %s %s tower=%s hp=%.3f dist=%d mode=%s why=%s",
			now,
			heroName(bot),
			what,
			towerName(tower),
			towerHp(tower),
			math.floor(dist),
			modeName(bot:GetActiveMode()),
			why
		)
	)
end

local function logSkip(bot, now, tower, dist, why)
	local key = towerName(tower) .. "|" .. why
	if key == bot._towerDenySkipKey and now - (bot._towerDenySkipAt or -99) < 30 then
		return
	end
	if now - (bot._towerDenySkipAt or -99) < SKIP_LOG_GAP then
		return
	end
	bot._towerDenySkipKey = key
	bot._towerDenySkipAt = now
	logLine(bot, now, "deny-skip", tower, dist, why)
end

local function denies(bot)
	local okD, count = pcall(bot.GetDenies, bot)
	return okD and type(count) == "number" and count or 0
end

local function order(bot, now, h)
	h.orderAt = now
	h.orders = h.orders + 1
	bot:Action_AttackUnit(h.tower, true)
end

local function endHold(bot, now, h, result)
	local tower = h.tower
	local alive = towerAlive(tower)
	pcall(
		print,
		string.format(
			"[SHy-DENY] t=%.0f %s deny-end tower=%s result=%s held=%.1f orders=%d hits=%d hp=%.3f denies=%d",
			now,
			heroName(bot),
			h.name,
			result,
			now - h.startAt,
			h.orders,
			h.hits,
			alive and towerHp(tower) or 0,
			denies(bot) - h.denies
		)
	)
	bot._towerDeny = nil
	bot._towerDenyUntil = nil
	local cooldown = Rules.Cooldown(result)
	if cooldown > 0 then
		bot._towerDenyCd = bot._towerDenyCd or {}
		bot._towerDenyCd[h.id] = now + cooldown
	end
end

-- A running deny: count the hits, re-check the facts every CHECK_GAP, order the attack again when the bot left it.
local function holdTick(bot, now, h)
	local tower = h.tower
	local alive = towerAlive(tower)
	if alive then
		local onTower = bot:GetAttackTarget() == tower
		local lastAttack = bot:GetLastAttackTime()
		if onTower and lastAttack > h.lastAttack then
			h.hits = h.hits + 1
		end
		h.lastAttack = lastAttack
		-- "Attacked": the engine took the order (the bot's attack target is the tower) or a hit landed. Our own order
		-- sets the action type whether or not the engine accepts it, so that is not used.
		if onTower or h.hits > 0 then
			h.attacked = true
		end
	end
	if not alive or now - h.checkAt >= CHECK_GAP then
		h.checkAt = now
		local why, skip = nil, nil
		if alive then
			-- Keeps the team's HP reads (the "hit" history) going while every bot near it holds.
			lowTowers(bot:GetTeam(), now)
			local dist = GetUnitToUnitDistance(bot, tower)
			local s = facts(bot, tower, h.id, h.tier, dist, Rules.Reach(bot:GetAttackRange()), now)
			if s.inRange and h.inRangeAt == nil then
				h.inRangeAt = now
			end
			-- A spell cast during the deny pauses it (no re-order below), it does not end it.
			s.busy = false
			why, skip = Rules.Decide(s)
		end
		local result = Rules.HoldEnd(h, now, alive, why, skip)
		if result ~= nil then
			endHold(bot, now, h, result)
			return false
		end
	end
	bot._towerDenyUntil = now + HOLD_AHEAD
	if
		bot:GetAttackTarget() ~= tower
		and now - h.orderAt >= REORDER_GAP
		and not bot:IsCastingAbility()
		and not bot:IsChanneling()
		and not bot:IsUsingAbility()
	then
		order(bot, now, h)
		return true
	end
	return false
end

local function tick(bot)
	if bot == nil then
		return false
	end
	local now = DotaTime()
	local h = bot._towerDeny
	if not bot:IsAlive() then
		if h ~= nil then
			endHold(bot, now, h, "death")
		end
		return false
	end
	if h ~= nil then
		return holdTick(bot, now, h)
	end
	local list = lowTowers(bot:GetTeam(), now)
	if #list == 0 then
		return false
	end
	if now - (bot._towerDenyCheckAt or -99) < CHECK_GAP then
		return false
	end
	bot._towerDenyCheckAt = now
	if bot:IsIllusion() or not bot:IsHero() or bot:IsInvulnerable() then
		return false
	end
	local reach = Rules.Reach(bot:GetAttackRange())
	for _, entry in ipairs(list) do
		local tower = entry.tower
		local cooldownAt = bot._towerDenyCd ~= nil and bot._towerDenyCd[entry.id] or nil
		if towerAlive(tower) and (cooldownAt == nil or now >= cooldownAt) then
			local dist = GetUnitToUnitDistance(bot, tower)
			if dist <= reach then
				local s = facts(bot, tower, entry.id, entry.tier, dist, reach, now)
				local why, skip = Rules.Decide(s)
				if why ~= nil then
					h = {
						tower = tower,
						id = entry.id,
						tier = entry.tier,
						name = towerName(tower),
						why = why,
						startAt = now,
						checkAt = now,
						orderAt = -99,
						orders = 0,
						hits = 0,
						attacked = false,
						inRangeAt = s.inRange and now or nil,
						lastAttack = bot:GetLastAttackTime(),
						denies = denies(bot),
					}
					bot._towerDeny = h
					bot._towerDenyUntil = now + HOLD_AHEAD
					logLine(bot, now, "tower-deny", tower, dist, why)
					order(bot, now, h)
					return true
				end
				logSkip(bot, now, tower, dist, skip)
			end
		end
	end
	return false
end

-- The tick runs under pcall in ItemUsageThink, which would hide an error: the first ERROR_MAX print here.
-- Returns true when it ordered the attack this think (the caller gives the frame to it).
local ERROR_MAX = 3
local errors = 0
function X.Tick(bot)
	-- #510: no walking step while the bot stands still under Rupture / in a minefield (hold_still.lua).
	if require(GetScriptDirectory() .. "/lib/systems/hold_still_rules").Standing(bot) then
		return false
	end
	local ok, result = pcall(tick, bot)
	if ok then
		return result == true
	end
	if errors < ERROR_MAX then
		errors = errors + 1
		local okName, name = pcall(heroName, bot)
		pcall(
			print,
			string.format(
				"[SHy-DENY] t=%.0f %s error=%s",
				DotaTime(),
				okName and name or "?",
				(string.gsub(tostring(result), "\n", " | "))
			)
		)
	end
	-- A broken hold must not keep the mode Thinks skipped.
	if bot ~= nil then
		bot._towerDeny = nil
		bot._towerDenyUntil = nil
	end
	return false
end

-- Is a deny holding the mode Thinks now (read by OhaCastGuard through bot._towerDenyUntil)?
function X.Holding(bot, now)
	local untilAt = bot ~= nil and bot._towerDenyUntil or nil
	return untilAt ~= nil and (now or DotaTime()) < untilAt
end

return X
