-- Weaver's Swarm beetles on our heroes (#602). Maintainer, 2026-12-27 (live game 089efa0): "bots don't kill the swarm
-- when safe (not being engaged), prioritize below heroes but on top of creeps". The rules and the game data are in
-- swarm_beetle_rules.lua.
--
-- Before: team roam's special-unit loop (bots/lib/hero/special_units.lua) took any beetle within 1600 at 0.8-0.96,
-- also next to an enemy hero not hitting the bot, and team roam then scaled it by HP and cut it in the laning phase
-- (0.96 -> 0.72) and while pushing (-> 0.5), so the laning (0.79) and farm (0.9) modes kept the bot on creeps.
-- Now:
--   - a beetle on this bot, or on an allied hero within the bot's attack range + 200;
--   - only when safe: no enemy hero attacking the bot, none within the larger of its own and the bot's attack range
--     + 100, no teamfight, no fight on an enemy hero within 1200, the bot not invisible;
--   - team roam (X.RoamDesire) asks Rules.DESIRE (0.93) for it after its hero rules (lane cover, help core / ally) and
--     before the last-hit snipe, unscaled and uncut, only under its outnumbered cap (never above retreat);
--   - the laning and farm modes' Think (X.ModeThink) hit it first when they still run (not outnumbered);
--   - a beetle on one of our creeps is left alone (the old rule hit those too).
-- Logs:
-- [SHy-ROAM] t= <hero> swarm act=hit|skip why= host= hits-left= hp=<hp>/<max> dist= enemies= mode=<active> by=
--   roam|laning|farm desire= : the decision, on a change of act / why / beetle, else at most every 3 s per bot and
--   caller (by).
-- [SHy-ROAM] t= <hero> swarm act=skip why=no-host nearest= dist= latch=: a beetle in reach on none of our heroes.
-- [SHy-ROAM] t= <hero> swarm act=gone why=killed|expired|unknown|host-dead after=<s since first seen> host=
--   hits=<first>-><last> orders= enemies=: a beetle this bot saw on a host is gone (Rules.GoneWhy); orders = this bot's
--   attack orders on it, enemies = enemy heroes within 1600 of the bot the last time it saw it.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/swarm_beetle_rules")
local RoamRules = require(GetScriptDirectory() .. "/lib/systems/team_roam_rules")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")

local X = {}

local BEETLE = "npc_dota_weaver_swarm"
-- Heroes that cast The Swarm: Weaver, and Rubick with a stolen one.
local CASTERS = { npc_dota_hero_weaver = true, npc_dota_hero_rubick = true }
-- When a beetle was first seen on a host, shared by the bots of the team (weak keys: a removed beetle goes).
local firstSeen = setmetatable({}, { __mode = "k" })
-- [team] = { at = DotaTime of the check, yes = an enemy caster picked }
local casterTeams = {}

local function shortName(unit)
	local ok, name = pcall(function()
		return unit:GetUnitName()
	end)
	if not ok or name == nil then
		return "?"
	end
	return (string.gsub(name, "^npc_dota_hero_", ""))
end

-- An enemy Weaver or Rubick in the game (re-checked every 30 s until one is found; picks end before 0:00).
function X.EnemyCanSwarm()
	local team = GetTeam()
	local cached = casterTeams[team]
	local now = DotaTime()
	if cached ~= nil and (cached.yes or now < cached.at + 30) then
		return cached.yes
	end
	local yes = false
	for _, playerId in ipairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if CASTERS[GetSelectedHeroName(playerId) or ""] then
			yes = true
		end
	end
	casterTeams[team] = { at = now, yes = yes }
	return yes
end

-- A beetle handle still alive (a removed unit's handle may throw instead of reading dead).
local function alive(unit)
	local ok, isAlive = pcall(function()
		return unit ~= nil and not unit:IsNull() and unit:IsAlive()
	end)
	return ok and isAlive == true
end

-- The allied hero the beetle rides on (the bot first), whether it is the bot, and the distance from the beetle to the
-- nearest allied hero (the bot too) for the no-host line. Rules.LATCH_RANGE is unverified in game: a latched beetle's
-- distance to its host shows on that line when it does not fit.
function X.Host(bot, beetle)
	local selfDist = GetUnitToUnitDistance(bot, beetle)
	if selfDist <= Rules.LATCH_RANGE then
		return bot, true, selfDist
	end
	local best, bestDist, nearest = nil, Rules.LATCH_RANGE, selfDist
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
			local dist = GetUnitToUnitDistance(ally, beetle)
			nearest = math.min(nearest, dist)
			if dist <= bestDist then
				best, bestDist = ally, dist
			end
		end
	end
	return best, false, nearest
end

-- [SHy-ROAM] t= <hero> swarm act=skip why=no-host nearest= dist=: a beetle in reach rides on none of our heroes by
-- Rules.LATCH_RANGE (flying, on a creep, or the range is wrong), at most every 5 s per bot.
local function logNoHost(bot, nearest, dist)
	local now = DotaTime()
	if now < (bot._swarmNoHostAt or -99) + 5 then
		return
	end
	bot._swarmNoHostAt = now
	print(
		string.format(
			"[SHy-ROAM] t=%.0f %s swarm act=skip why=no-host nearest=%d dist=%d latch=%d",
			now,
			shortName(bot),
			nearest,
			dist,
			Rules.LATCH_RANGE
		)
	)
end

-- Beetles this bot saw on a host: the ones gone since print their act=gone line.
local function trackGone(bot, now)
	local seen = bot._swarmSeen
	if seen == nil then
		return
	end
	for i = #seen, 1, -1 do
		local entry = seen[i]
		if not alive(entry.unit) then
			table.remove(seen, i)
			print(
				string.format(
					"[SHy-ROAM] t=%.0f %s swarm act=gone why=%s after=%.1f host=%s hits=%d->%d orders=%d enemies=%d",
					now,
					shortName(bot),
					Rules.GoneWhy(now - entry.firstAt, alive(entry.host), entry.firstHits, entry.lastHits),
					now - entry.firstAt,
					entry.hostName,
					entry.firstHits,
					entry.lastHits,
					entry.orders,
					entry.enemies
				)
			)
		end
	end
end

local function hitsLeft(beetle)
	return Rules.HitsLeft(beetle:GetHealth(), beetle:GetMaxHealth())
end

local function track(bot, cand, enemies, now)
	bot._swarmSeen = bot._swarmSeen or {}
	local seen = bot._swarmSeen
	local hits = hitsLeft(cand.unit)
	for _, entry in ipairs(seen) do
		if entry.unit == cand.unit then
			entry.enemies = enemies
			entry.lastHits = hits
			return entry
		end
	end
	if firstSeen[cand.unit] == nil then
		firstSeen[cand.unit] = now
	end
	local entry = {
		unit = cand.unit,
		host = cand.host,
		hostName = shortName(cand.host),
		firstAt = firstSeen[cand.unit],
		firstHits = hits,
		lastHits = hits,
		orders = 0,
		enemies = enemies,
	}
	-- A few at most: 12 beetles a cast, the ones in reach of one bot are fewer.
	if #seen >= 6 then
		table.remove(seen, 1)
	end
	seen[#seen + 1] = entry
	return entry
end

-- Is the bot on an enemy hero: its attack target, or the target of attack / roam / defend-ally, within FIGHT_REACH.
local function onEnemyHero(bot)
	local team = bot:GetTeam()
	local function enemyNear(target)
		return Fu.IsValidHero(target)
			and target:GetTeam() ~= team
			and GetUnitToUnitDistance(bot, target) <= Rules.FIGHT_REACH
	end
	if enemyNear(bot:GetAttackTarget()) then
		return true
	end
	local mode = bot:GetActiveMode()
	if mode == BOT_MODE_ATTACK or mode == BOT_MODE_ROAM or mode == BOT_MODE_DEFEND_ALLY then
		return enemyNear(bot:GetTarget())
	end
	return false
end

-- This frame's beetle and why not to hit it (nil: hit it), with the log context. Kept for the frame only.
local function decide(bot)
	local now = DotaTime()
	local frame = GameTime()
	local cached = bot._swarmFrame
	if cached ~= nil and cached.frame == frame then
		return cached.cand, cached.why, cached.ctx
	end
	trackGone(bot, now)
	local result = { frame = frame }
	bot._swarmFrame = result
	if not bot:IsAlive() or bot:IsDisarmed() or Fu.CanNotUseAction(bot) then
		return nil
	end
	local attackRange = bot:GetAttackRange()
	local best
	local cands = {}
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMIES) or {}) do
		if unit ~= nil and not unit:IsNull() and unit:GetUnitName() == BEETLE and Fu.CanBeAttacked(unit) then
			local dist = GetUnitToUnitDistance(bot, unit)
			if Rules.InReach(dist, attackRange) then
				local host, isSelf, nearest = X.Host(bot, unit)
				if host ~= nil then
					local cand = { unit = unit, host = host, self = isSelf, dist = dist }
					cands[#cands + 1] = cand
					if Rules.Better(cand, best) then
						best = cand
					end
				else
					logNoHost(bot, nearest, dist)
				end
			end
		end
	end
	if best == nil then
		return nil
	end
	local enemies = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}
	-- Every beetle in reach on a host is followed to its end (the act=gone line), not only the one picked.
	local entry
	for _, cand in ipairs(cands) do
		local tracked = track(bot, cand, #enemies, now)
		if cand == best then
			entry = tracked
		end
	end
	local attacked, inRange = false, false
	for _, enemy in pairs(enemies) do
		if Fu.IsValidHero(enemy) then
			if enemy:GetAttackTarget() == bot then
				attacked = true
			end
			if Rules.EnemyInRange(GetUnitToUnitDistance(bot, enemy), enemy:GetAttackRange(), attackRange) then
				inRange = true
			end
		end
	end
	local why = Rules.SkipWhy({
		attacked = attacked,
		inRange = inRange,
		teamfight = Fu.IsInTeamFight(bot, 1200),
		fight = onEnemyHero(bot),
	})
	if why == nil and bot:IsInvisible() then
		why = "invisible"
	end
	local ctx = { enemies = #enemies, entry = entry }
	result.cand, result.why, result.ctx = best, why, ctx
	return best, why, ctx
end

-- Throttled per caller (by): team roam's GetDesire and the laning / farm Think both decide in one frame, so one shared
-- key would flip between them and print every think.
local function logDecision(bot, act, why, cand, ctx, by, desire)
	local now = DotaTime()
	local key = act .. "/" .. why
	bot._swarmLog = bot._swarmLog or {}
	local last = bot._swarmLog[by]
	if last ~= nil and not Rules.LogDue(now, last.at, key, last.key) and last.unit == cand.unit then
		return
	end
	bot._swarmLog[by] = { at = now, key = key, unit = cand.unit }
	local beetle = cand.unit
	print(
		string.format(
			"[SHy-ROAM] t=%.0f %s swarm act=%s why=%s host=%s hits-left=%d hp=%d/%d dist=%d enemies=%d mode=%s by=%s desire=%.2f",
			now,
			shortName(bot),
			act,
			why,
			cand.self and "self" or shortName(cand.host),
			hitsLeft(beetle),
			beetle:GetHealth(),
			beetle:GetMaxHealth(),
			cand.dist,
			ctx.enemies,
			RoamStats.ModeName(bot:GetActiveMode()),
			by,
			desire
		)
	)
end

local function logError(bot, where, err)
	bot._swarmErrs = bot._swarmErrs or {}
	local key = where .. ":" .. tostring(err)
	if bot._swarmErrs[key] or (bot._swarmErrCount or 0) >= 3 then
		return
	end
	bot._swarmErrs[key] = true
	bot._swarmErrCount = (bot._swarmErrCount or 0) + 1
	print(string.format("[SHy-ERROR] t=%.0f %s swarm %s: %s", DotaTime(), shortName(bot), where, tostring(err)))
end

-- The attack order on the beetle, again only after Rules.ORDER_GAP while the bot already attacks it.
function X.Attack(bot, beetle)
	local now = DotaTime()
	local attacking = bot:GetAttackTarget() == beetle and bot._swarmOrderUnit == beetle
	if not Rules.OrderDue(now, bot._swarmOrderAt, attacking) then
		return
	end
	bot._swarmOrderAt, bot._swarmOrderUnit = now, beetle
	bot:Action_AttackUnit(beetle, false)
	for _, entry in ipairs(bot._swarmSeen or {}) do
		if entry.unit == beetle then
			entry.orders = entry.orders + 1
		end
	end
end

-- Team roam's desire (its GetDesireHelper): Rules.DESIRE under its outnumbered cap, and the beetle; 0 when there is
-- none or it is not safe. allies / enemies: team roam's alliesNear / enemiesNear counts; retreatDesire: retreat's
-- last desire (nil when unknown). Sets bot._swarmBeetle (nil when there is no hit) for team roam's Think and its
-- desire caps.
local function roamDesire(bot, allies, enemies, retreatDesire)
	bot._swarmBeetle = nil
	if not X.EnemyCanSwarm() then
		return 0
	end
	local cand, why, ctx = decide(bot)
	if cand == nil then
		return 0
	end
	if why ~= nil then
		logDecision(bot, "skip", why, cand, ctx, "roam", 0)
		return 0
	end
	local desire, cut = RoamRules.SpecialUnitCap(Rules.DESIRE, allies, enemies, retreatDesire, false)
	if desire <= 0 then
		logDecision(bot, "skip", "outnumbered", cand, ctx, "roam", 0)
		return 0
	end
	bot._swarmBeetle = cand.unit
	logDecision(bot, "hit", cut and "capped" or "safe", cand, ctx, "roam", desire)
	return desire, cand.unit
end
function X.RoamDesire(bot, allies, enemies, retreatDesire)
	local ok, desire, beetle = pcall(roamDesire, bot, allies, enemies, retreatDesire)
	if not ok then
		bot._swarmBeetle = nil
		logError(bot, "roam", desire)
		return 0
	end
	return desire, beetle
end

-- The laning / farm mode's Think: hit the beetle first when it is safe and we are not outnumbered (team roam's
-- alliesNear 2200 / enemiesNear 2000). Returns true when this think's order is the beetle.
local function modeThink(bot, by)
	if not X.EnemyCanSwarm() then
		return false
	end
	local cand, why, ctx = decide(bot)
	if cand == nil then
		return false
	end
	if why == nil then
		local location = bot:GetLocation()
		if #Fu.GetAlliesNearLoc(location, 2200) < #Fu.GetEnemiesNearLoc(location, 2000) then
			why = "outnumbered"
		end
	end
	if why ~= nil then
		logDecision(bot, "skip", why, cand, ctx, by, -1)
		return false
	end
	X.Attack(bot, cand.unit)
	logDecision(bot, "hit", "safe", cand, ctx, by, -1)
	return true
end
function X.ModeThink(bot, by)
	local ok, hit = pcall(modeThink, bot, by)
	if not ok then
		logError(bot, by, hit)
		return false
	end
	return hit == true
end

return X
