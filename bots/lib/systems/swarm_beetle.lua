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
--     + 100, neither of those read in the last 2 s, no hero damage in the last 2 s (Rules.HeroDamageUnsafe), not under
--     0.35 HP while retreat wants the bot out, no tower hit in the last 2 s, no teamfight, no fight on an enemy hero
--     within 1200, the bot not invisible;
--   - team roam (X.RoamDesire) asks Rules.DESIRE (0.93) for it after its hero rules (lane cover, help core / ally) and
--     before the last-hit snipe, unscaled and uncut, only under its outnumbered cap (never above retreat);
--   - the laning, farm and push modes' Think (X.ModeThink) hit it first when they run (not outnumbered); in push after
--     its tower step-out and Glyph wait, before the wave on the bot when no enemy hero is within 1200, else after its
--     hero hit, before the creeps and buildings (bots/lib/systems/push.lua);
--   - a beetle on one of our creeps is left alone (the old rule hit those too).
-- X.Tick (every think, from team roam's GetDesire) follows the beetles to their end, keeps the 2 s unsafe memory and the
-- bot's HP over the last 2 s, and prints the outbid line.
-- Logs:
-- [SHy-ROAM] t= <hero> swarm act=hit|skip why= host= hits-left= hp=<hp>/<max> dist= enemies= heroDmg=y|n loss=
--   mode=<active> by=roam|laning|farm|push_top|push_mid|push_bot desire= : act=hit only when that mode gave the attack
--   order (again at most every Rules.ORDER_GAP); act=skip the reason not to. On a change of act / why / beetle, else
--   at most every 3 s per bot and caller (by).
-- [SHy-ROAM] t= <hero> swarm act=pick why=outbid outbid=<mode>:<desire> ... by=roam: team roam wanted the beetle and
--   another mode ran on the next think (its desire as GetActiveModeDesire reads it, 1.1 x what it returned).
-- [SHy-ROAM] t= <hero> swarm act=skip why=no-host nearest= dist= latch=: a beetle in reach on none of our heroes.
-- [SHy-ROAM] t= <hero> swarm act=gone why=killed|expired|unknown|host-dead after=<s seen> host=
--   hits=<first>-><last> orders= hitters= enemies=: a beetle the team saw on a host is gone (Rules.GoneWhy), one line
--   per beetle; orders / hitters = the team's attack orders on it and the bots that gave them, enemies = enemy heroes
--   within 1600 of the bot that saw it last.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/swarm_beetle_rules")
local RoamRules = require(GetScriptDirectory() .. "/lib/systems/team_roam_rules")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")

local X = {}

local BEETLE = "npc_dota_weaver_swarm"
-- Heroes that cast The Swarm: Weaver, and Rubick with a stolen one.
local CASTERS = { npc_dota_hero_weaver = true, npc_dota_hero_rubick = true }
-- When a beetle was first seen on a host, shared by the bots of the team (weak keys: a removed beetle goes). Game 273:
-- two bots' gone lines for one beetle gave the same after=, so one beetle is one key across the bots.
local firstSeen = setmetatable({}, { __mode = "k" })
-- [team] = { at = DotaTime of the check, yes = an enemy caster picked }
local casterTeams = {}
-- [team] = the beetles the team saw on a host, followed by X.Tick until they go (one gone line each).
local teamSeen = {}
-- [team] = GameTime of the last X.Tick pass over teamSeen (once per frame per team).
local teamTickAt = {}
-- The bot's HP samples for the hero-damage test: one every HP_SAMPLE_GAP s, kept HP_SAMPLE_KEEP s.
local HP_SAMPLE_GAP = 0.25
local HP_SAMPLE_KEEP = 3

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

local function hitsLeft(beetle)
	return Rules.HitsLeft(beetle:GetHealth())
end

-- The allied hero the beetle rides on (the bot first), whether it is the bot, and the distance from the beetle to the
-- nearest allied hero (the bot too) for the no-host line. Rules.LATCH_RANGE: game 273 read latched beetles 33-140 from
-- their host.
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

local function countKeys(set)
	local n = 0
	for _ in pairs(set) do
		n = n + 1
	end
	return n
end

-- Once per frame per team: refresh each seen beetle's hits left and last-seen time, and print the gone line of the ones
-- gone since (judged from when it was last seen alive).
local function tickSeen(bot, now)
	local team = GetTeam()
	local seen = teamSeen[team]
	if seen == nil or #seen == 0 then
		return
	end
	local frame = GameTime()
	if teamTickAt[team] == frame then
		return
	end
	teamTickAt[team] = frame
	for i = #seen, 1, -1 do
		local entry = seen[i]
		if alive(entry.unit) then
			entry.lastAt = now
			local ok, hits = pcall(hitsLeft, entry.unit)
			if ok and hits ~= nil then
				entry.lastHits = hits
			end
		else
			table.remove(seen, i)
			local age = entry.lastAt - entry.firstAt
			print(
				string.format(
					"[SHy-ROAM] t=%.0f %s swarm act=gone why=%s after=%.1f host=%s hits=%d->%d orders=%d hitters=%d enemies=%d",
					now,
					shortName(bot),
					Rules.GoneWhy(age, alive(entry.host), entry.lastHits),
					age,
					entry.hostName,
					entry.firstHits,
					entry.lastHits,
					entry.orders,
					countKeys(entry.hitters),
					entry.enemies
				)
			)
		end
	end
end

local function track(cand, enemies, now)
	local team = GetTeam()
	teamSeen[team] = teamSeen[team] or {}
	local seen = teamSeen[team]
	local hits = hitsLeft(cand.unit)
	for _, entry in ipairs(seen) do
		if entry.unit == cand.unit then
			entry.enemies = enemies
			entry.lastHits = hits
			entry.lastAt = now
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
		lastAt = now,
		firstHits = hits,
		lastHits = hits,
		orders = 0,
		hitters = {},
		enemies = enemies,
	}
	-- 12 beetles a cast (an enemy Rubick's stolen one too): the oldest goes past 16.
	if #seen >= 16 then
		table.remove(seen, 1)
	end
	seen[#seen + 1] = entry
	return entry
end

-- The bot's HP lost over the last Rules.UNSAFE_MEMORY seconds (0 when it gained).
local function hpLoss(bot, now)
	local samples = bot._swarmHp
	if samples == nil or #samples == 0 then
		return 0
	end
	local hpNow = bot:GetHealth()
	for _, sample in ipairs(samples) do
		if sample.t >= now - Rules.UNSAFE_MEMORY then
			return math.max(0, sample.hp - hpNow)
		end
	end
	return 0
end

local function sampleHp(bot, now)
	bot._swarmHp = bot._swarmHp or {}
	local samples = bot._swarmHp
	local last = samples[#samples]
	if last ~= nil and now - last.t < HP_SAMPLE_GAP then
		return
	end
	samples[#samples + 1] = { t = now, hp = bot:GetHealth() }
	while #samples > 0 and samples[1].t < now - HP_SAMPLE_KEEP do
		table.remove(samples, 1)
	end
end

-- This frame's enemy heroes within 1600 and whether one attacks the bot / stands in reach. A read of either is kept
-- for Rules.UNSAFE_MEMORY (bot._swarmUnsafeAt).
local function threatRead(bot, now)
	local frame = GameTime()
	local cached = bot._swarmThreat
	if cached ~= nil and cached.frame == frame then
		return cached
	end
	local enemies = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}
	local attackRange = bot:GetAttackRange()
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
	if attacked or inRange then
		bot._swarmUnsafeAt = now
	end
	local read = { frame = frame, enemies = #enemies, attacked = attacked, inRange = inRange }
	bot._swarmThreat = read
	return read
end

-- [SHy-ROAM] swarm act=pick why=outbid: team roam picked a beetle on an earlier think and another mode runs now.
local logDecision
local function checkOutbid(bot)
	local pick = bot._swarmPick
	if pick == nil or pick.frame == GameTime() then
		return
	end
	bot._swarmPick = nil
	local mode = bot:GetActiveMode()
	if pick.thought or mode == BOT_MODE_TEAM_ROAM or not alive(pick.cand.unit) then
		return
	end
	local outbid = string.format("%s:%.2f", RoamStats.ModeName(mode), bot:GetActiveModeDesire() or -1)
	logDecision(bot, "pick", "outbid", pick.cand, pick.ctx, "roam", pick.desire, outbid)
end

-- Team roam's GetDesire, every think and before its early returns: the beetles' end, the unsafe memory, the HP samples
-- and the outbid line. Cheap without a Weaver / Rubick or a beetle.
local function tick(bot)
	if not X.EnemyCanSwarm() then
		return
	end
	local now = DotaTime()
	tickSeen(bot, now)
	checkOutbid(bot)
	if not bot:IsAlive() then
		bot._swarmHp = nil
		return
	end
	sampleHp(bot, now)
	local seen = teamSeen[GetTeam()]
	if seen ~= nil and #seen > 0 then
		threatRead(bot, now)
	end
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

-- Retreat's desire from its last think (mode_retreat_generic.lua publishes it), or nil.
local function retreatDesireNow(bot)
	local last = bot._retreatFinalDesire
	if last == nil or DotaTime() - last.t > 1 then
		return nil
	end
	return last.d
end

-- This frame's beetle and why not to hit it (nil: hit it), with the log context. Kept for the frame only.
local function decide(bot)
	local now = DotaTime()
	local frame = GameTime()
	local cached = bot._swarmFrame
	if cached ~= nil and cached.frame == frame then
		return cached.cand, cached.why, cached.ctx
	end
	tickSeen(bot, now)
	local result = { frame = frame }
	bot._swarmFrame = result
	if not bot:IsAlive() or bot:IsDisarmed() or Fu.CanNotUseAction(bot) then
		return nil
	end
	local attackRange = bot:GetAttackRange()
	local best
	local cands = {}
	local selfBeetles = 0
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMIES) or {}) do
		if unit ~= nil and not unit:IsNull() and unit:GetUnitName() == BEETLE and Fu.CanBeAttacked(unit) then
			local dist = GetUnitToUnitDistance(bot, unit)
			if Rules.InReach(dist, attackRange) then
				local host, isSelf, nearest = X.Host(bot, unit)
				if host ~= nil then
					local cand = { unit = unit, host = host, self = isSelf, dist = dist }
					cands[#cands + 1] = cand
					if isSelf then
						selfBeetles = selfBeetles + 1
					end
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
	local threat = threatRead(bot, now)
	-- Every beetle in reach on a host is followed to its end (the act=gone line), not only the one picked.
	local entry
	for _, cand in ipairs(cands) do
		local tracked = track(cand, threat.enemies, now)
		if cand == best then
			entry = tracked
		end
	end
	local heroDamaged = bot:WasRecentlyDamagedByAnyHero(Rules.UNSAFE_MEMORY) == true
	local loss = hpLoss(bot, now)
	-- The bite budget counts the most beetles on the bot in the last UNSAFE_MEMORY: one just killed still bit inside the
	-- window the loss covers.
	local held = bot._swarmSelfMax
	if held == nil or selfBeetles >= held.n or now - held.at > Rules.UNSAFE_MEMORY then
		held = { n = selfBeetles, at = now }
		bot._swarmSelfMax = held
	end
	local budgetBeetles = math.max(selfBeetles, held.n)
	local why = Rules.SkipWhy({
		attacked = threat.attacked,
		inRange = threat.inRange,
		heroDamage = Rules.HeroDamageUnsafe(heroDamaged, budgetBeetles, loss),
		recent = Rules.Recent(now, bot._swarmUnsafeAt),
		lowHp = Rules.LowHpRetreat(Fu.GetHP(bot), retreatDesireNow(bot)),
		tower = bot:WasRecentlyDamagedByTower(Rules.UNSAFE_MEMORY),
		teamfight = Fu.IsInTeamFight(bot, 1200),
		fight = onEnemyHero(bot),
	})
	if why == nil and bot:IsInvisible() then
		why = "invisible"
	end
	local ctx = { enemies = threat.enemies, entry = entry, heroDamaged = heroDamaged, loss = loss }
	result.cand, result.why, result.ctx = best, why, ctx
	return best, why, ctx
end

-- Throttled per caller (by) and per side (the decision, or the attack order): team roam's GetDesire, its Think and the
-- laning / farm / push Think all decide in one frame, so one shared key would flip between them and print every think.
logDecision = function(bot, act, why, cand, ctx, by, desire, outbid)
	local now = DotaTime()
	local key = act .. "/" .. why
	local slot = by .. (act == "hit" and "/hit" or "")
	bot._swarmLog = bot._swarmLog or {}
	local last = bot._swarmLog[slot]
	if last ~= nil and not Rules.LogDue(now, last.at, key, last.key) and last.unit == cand.unit then
		return
	end
	bot._swarmLog[slot] = { at = now, key = key, unit = cand.unit }
	local beetle = cand.unit
	if not alive(beetle) then
		return
	end
	print(
		string.format(
			"[SHy-ROAM] t=%.0f %s swarm act=%s why=%s%s host=%s hits-left=%d hp=%d/%d dist=%d enemies=%d heroDmg=%s loss=%d mode=%s by=%s desire=%.2f",
			now,
			shortName(bot),
			act,
			why,
			outbid ~= nil and (" outbid=" .. outbid) or "",
			cand.self and "self" or shortName(cand.host),
			hitsLeft(beetle),
			beetle:GetHealth(),
			beetle:GetMaxHealth(),
			cand.dist,
			ctx.enemies,
			ctx.heroDamaged and "y" or "n",
			ctx.loss or 0,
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

function X.Tick(bot)
	local ok, err = pcall(tick, bot)
	if not ok then
		logError(bot, "tick", err)
	end
end

-- The attack order on the beetle, again only after Rules.ORDER_GAP while the bot already attacks it. True when this
-- think gave the order (the act=hit line).
local function attack(bot, beetle)
	local now = DotaTime()
	local attacking = bot:GetAttackTarget() == beetle and bot._swarmOrderUnit == beetle
	if not Rules.OrderDue(now, bot._swarmOrderAt, attacking) then
		return false
	end
	bot._swarmOrderAt, bot._swarmOrderUnit = now, beetle
	bot:Action_AttackUnit(beetle, false)
	local botName = shortName(bot)
	for _, entry in ipairs(teamSeen[GetTeam()] or {}) do
		if entry.unit == beetle then
			entry.orders = entry.orders + 1
			entry.hitters[botName] = true
		end
	end
	return true
end

-- Team roam's desire (its GetDesireHelper): Rules.DESIRE under its outnumbered cap, and the beetle; 0 when there is
-- none or it is not safe. allies / enemies: team roam's alliesNear / enemiesNear counts; retreatDesire: retreat's
-- last desire (nil when unknown). Sets bot._swarmBeetle (nil when there is no hit) for team roam's Think and its
-- desire caps, and bot._swarmPick for the hit / outbid line.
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
	bot._swarmPick = {
		frame = GameTime(),
		cand = cand,
		ctx = ctx,
		desire = desire,
		why = cut and "capped" or "safe",
	}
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

-- Team roam's Think on the beetle it picked: the attack order, and the act=hit by=roam line when it was given.
local function roamThink(bot, beetle)
	local pick = bot._swarmPick
	if pick ~= nil then
		pick.thought = true
	end
	if attack(bot, beetle) and pick ~= nil and pick.cand.unit == beetle then
		logDecision(bot, "hit", pick.why, pick.cand, pick.ctx, "roam", pick.desire)
	end
end
function X.RoamThink(bot, beetle)
	local ok, err = pcall(roamThink, bot, beetle)
	if not ok then
		logError(bot, "roam-think", err)
	end
end

-- The laning / farm / push mode's Think: hit the beetle first when it is safe and we are not outnumbered (team roam's
-- alliesNear 2200 / enemiesNear 2000). Returns true when this think is on the beetle (the order given now, or the bot
-- already hitting it under Rules.ORDER_GAP): the caller gives no other order.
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
	if attack(bot, cand.unit) then
		logDecision(bot, "hit", "safe", cand, ctx, by, -1)
	end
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
