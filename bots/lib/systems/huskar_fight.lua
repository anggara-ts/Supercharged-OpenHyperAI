-- Huskar's fight read on the bot API (#410): the inputs of bots/lib/systems/huskar_rules.lua, its log lines, the
-- wrap around the retreat mode's desire, his hit-back order and the gates of his HP-cost spells
-- (bots/heroes/hero_huskar.lua).
--
-- Maintainer, 2026-12-12:
--   "we should test a few game for huskar 60% hp rule. early game it does make sense to leave with 60% hp, but late
--    game 60% is too big"  -> HuskarRules.EARLY_LEAVE_HP, laning stage only, `why=early-two`
--   "make mana always full but we must gate low HP rule"  -> Fu.GetMP reads 1 for a hero without a mana pool; the
--    low-HP gate is on Life Break, Inner Fire and the hit-back spear (LifeBreakGate / InnerFireGate / HitBack)
--   "make huskar's last will is to fight to death instead of running"  -> verdict=stand: no HP retreat
--    (`[SHy-RETREAT] huskar rule-skip`), he hits the hero he kills fastest in reach (HuskarFight.HitBack); the last
--    will (bots/lib/systems/last_will.lua) starts a stand for him (`[SHy-CORNERED] huskar last-will-stand`)
--   live game (build df7ed7d, about 5:00): "huskar and TA don't fight creep wave back when being chased and hit by
--    them. only running from them but sometimes stopped moving and stand still being hit"  -> the enemy lane creeps
--    on him are in the read (creeps=), and in a trade with no creep of ours near he hits back (`hit-back`)
--
-- Log lines:
--   [SHy-HUSKAR] t= huskar fight-read verdict=kill|stand|leave|trade|generic why= hp= hpr= floor= runDmg= runSecs=
--                dps= dpsMeas= regen= toDie= toKill= on= enemies= creeps= allyCreeps= idle= ms= lane= mode=
--                on a change, at most once a second (a trade at most every 5 s); idle= seconds since his last attack
--   [SHy-HUSKAR] t= huskar fight-read-result verdict=leave|stand secs= hpStart= hpEnd= died= kills= idleMax=
--                when a leave or a stand ends: did the leave get him out, did the stand get a kill, and the longest
--                time without an attack of his (a stand that stands still is the bug)
--   [SHy-RETREAT] t= huskar rule-skip rule= verdict= desire= hp= tag=      a percentage retreat rule the read
--                overruled, at most every 3 s
--   [SHy-HUSKAR] t= huskar hit-back verdict= target= kind=hero|creep spear=yes|no hp= floor= creeps= allyCreeps=
--                idle= mode=      his own attack order, on a new target and at most every 3 s
--   [SHy-HUSKAR] t= huskar life-break cast|skip why= target= hp= hpAfter= floor= entryDps= toKill= verdict=
--   [SHy-HUSKAR] t= huskar inner-fire cast|skip why= hp= cost= floor= verdict=
--   [SHy-CORNERED] t= huskar last-will-stand ttd= hp= verdict= target=       instead of `last-will-none why=no-list`
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/huskar_rules")

local HuskarFight = {}

local HUSKAR = "npc_dota_hero_huskar"
-- Enemy heroes within this radius are read (the largest radius GetNearbyHeroes is used with in this code base).
local READ_RADIUS = 1600
-- Lane creeps within this radius are read (lane_aggro_step.lua's ATTACKER_RADIUS).
local CREEP_RADIUS = 900
-- Break on him: Berserker's Blood is off. Viper Strike breaks passives (hero_viper.lua, Valve datafeed); the name
-- is the one bots/lib/systems/dispel.lua lists. Silver Edge's debuff name is not seen in a game log yet (unverified).
local BREAK_MODIFIERS = { "modifier_viper_viper_strike_slow", "modifier_silver_edge_debuff" }

local function Say(line)
	pcall(print, line)
end

-- A whole number for a %d field.
local function Int(value)
	if type(value) ~= "number" or value ~= value then
		return 0
	end
	return math.floor(math.max(-999999, math.min(999999, value)))
end

local function Short(unit)
	if unit == nil then
		return "none"
	end
	local ok, name = pcall(function()
		return (string.gsub(string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""), "npc_dota_", ""))
	end)
	return ok and name or "?"
end

local function IsBroken(bot)
	for _, modifierName in ipairs(BREAK_MODIFIERS) do
		if bot:HasModifier(modifierName) then
			return true
		end
	end
	return false
end

local function Ability(bot, name)
	local ability = bot:GetAbilityByName(name)
	if ability == nil or ability:IsNull() or not ability:IsTrained() then
		return nil
	end
	return ability
end

-- Seconds since his last attack.
local function Idle(bot)
	local last = bot:GetLastAttackTime()
	if type(last) ~= "number" or last <= 0 then
		return 99
	end
	return math.max(0, GameTime() - last)
end

-- Damage per second from one unit on another over the engine's 3 s estimate (attacks plus ready spells).
local function EstimateDps(from, to)
	return (from:GetEstimatedDamageToTarget(true, to, 3.0, DAMAGE_TYPE_ALL) or 0) / 3
end

-- Seconds for Huskar and the allies hitting `target` to kill it, after `upfront` damage (Life Break).
function HuskarFight.KillSeconds(bot, target, upfront)
	local dps = EstimateDps(bot, target)
	for _, ally in pairs(bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() and ally:GetAttackTarget() == target then
			dps = dps + EstimateDps(ally, target)
		end
	end
	return math.max(0, target:GetHealth() - (upfront or 0)) / math.max(1, dps)
end

local function Kills(bot)
	local ok, kills = pcall(function()
		return GetHeroKills(bot:GetPlayerID())
	end)
	return ok and type(kills) == "number" and kills or 0
end

-- His own HP costs since the last think, for the measured loss (HuskarRules.CostNote): a Life Break or an Inner
-- Fire whose cooldown just started, and a Burning Spear attack (autocast on, or a spear the hit-back ordered).
local function NoteCosts(bot, now, health, maxHealth)
	local costs = bot._huskarCosts
	local seen = bot._huskarCostSeen
	if seen == nil then
		seen = {}
		bot._huskarCostSeen = seen
	end
	-- Life Break pays at the end of the leap, not when its cooldown starts: the cost is noted on the think his HP
	-- drops (HuskarRules.LandedCost). Noted at the cast, a late drop read as about 200 HP a second of damage two
	-- seconds later.
	local lifeBreak = Ability(bot, "huskar_life_break")
	if lifeBreak ~= nil then
		local onCooldown = (lifeBreak:GetCooldownTimeRemaining() or 0) > 0
		if onCooldown and seen.lifeBreak == false then
			seen.pending = {
				at = now,
				share = Rules.LifeBreakShare(
					lifeBreak:GetSpecialValueFloat("health_cost_percent"),
					lifeBreak:GetLevel()
				),
			}
		end
		seen.lifeBreak = onCooldown
	end
	if seen.pending ~= nil then
		local landed, awaited = Rules.LandedCost(seen.pending, now, seen.health or health, health)
		if landed ~= nil then
			costs = Rules.CostNote(costs, now, landed)
		end
		if not awaited then
			seen.pending = nil
		end
	end
	local innerFire = Ability(bot, "huskar_inner_fire")
	if innerFire ~= nil then
		local onCooldown = (innerFire:GetCooldownTimeRemaining() or 0) > 0
		if onCooldown and seen.innerFire == false then
			costs = Rules.CostNote(costs, now, innerFire:GetSpecialValueInt("health_cost") or 0)
		end
		seen.innerFire = onCooldown
	end
	local lastAttack = bot:GetLastAttackTime()
	if type(lastAttack) == "number" and seen.attack ~= nil and lastAttack > seen.attack then
		local spear = Ability(bot, "huskar_burning_spear")
		if spear ~= nil and (spear:GetAutoCastState() == true or now < (bot._huskarSpearUntil or -999)) then
			costs = Rules.CostNote(costs, now, Rules.SPEAR_COST_SHARE * maxHealth)
		end
	end
	seen.attack = type(lastAttack) == "number" and lastAttack or seen.attack
	seen.health = health
	costs = Rules.CostNote(costs, now, nil)
	bot._huskarCosts = costs
	return costs
end

-- The end of a leave or a stand: one result line.
local function EndEpisode(bot, now, died)
	local episode = bot._huskarEpisode
	if episode == nil then
		return
	end
	bot._huskarEpisode = nil
	Say(
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar fight-read-result verdict=%s secs=%.1f hpStart=%d hpEnd=%d died=%s kills=%d idleMax=%.1f",
			now,
			episode.verdict,
			now - episode.start,
			Int(episode.hp),
			died and 0 or Int(bot:GetHealth()),
			died and "yes" or "no",
			Kills(bot) - episode.kills,
			episode.idleMax or 0
		)
	)
end

local function TrackEpisode(bot, now, read)
	local episode = bot._huskarEpisode
	local live = read.verdict == "leave" or read.verdict == "stand"
	if episode ~= nil and (not live or episode.verdict ~= read.verdict) then
		EndEpisode(bot, now, false)
		episode = nil
	end
	if episode == nil and live then
		episode = { verdict = read.verdict, start = now, hp = read.health, kills = Kills(bot), idleMax = 0 }
		bot._huskarEpisode = episode
	elseif episode ~= nil and now - episode.start >= 1 and read.canHit and (read.idle or 0) < 99 then
		-- From the second second on (the first may still be the walk the stand replaced), and only while he has
		-- somebody in reach and may attack: a stand with nobody to hit is left to the shared rules.
		episode.idleMax = math.max(episode.idleMax or 0, read.idle or 0)
	end
end

local function LogRead(bot, now, read)
	local key = read.verdict
	if read.verdict == "clear" then
		bot._huskarReadKey = key
		return
	end
	-- A trade against neutral creeps alone (farming) is no fight: not printed.
	if read.verdict == "trade" and read.onUs == 0 and (read.creeps or 0) == 0 and not read.tower then
		return
	end
	if key == bot._huskarReadKey or now < (bot._huskarReadLogAt or -999) then
		if read.verdict ~= "trade" or now < (bot._huskarTradeLogAt or -999) then
			return
		end
	end
	bot._huskarReadKey = key
	bot._huskarReadLogAt = now + 1
	bot._huskarTradeLogAt = now + 5
	Say(
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar fight-read verdict=%s why=%s hp=%d hpr=%.2f floor=%d runDmg=%d runSecs=%.1f dps=%d dpsMeas=%d regen=%.0f toDie=%.1f toKill=%.1f on=%d enemies=%d creeps=%d allyCreeps=%d idle=%.1f ms=%d lane=%s mode=%d",
			now,
			read.verdict,
			tostring(read.why),
			Int(read.health),
			read.hpRatio,
			Int(read.floor),
			Int(read.runDmg),
			read.runSecs,
			Int(read.dps),
			Int(read.measured),
			read.regen or 0,
			read.toDie,
			read.toKill or -1,
			read.onUs,
			read.near or 0,
			read.creeps or 0,
			read.allyCreeps or 0,
			read.idle or 0,
			Int(read.moveSpeed),
			tostring(read.laning),
			Int(bot:GetActiveMode() or -1)
		)
	)
end

local function Compute(bot, frame)
	local now = DotaTime()
	local health = bot:GetHealth()
	local maxHealth = math.max(1, bot:GetMaxHealth())
	local moveSpeed = bot:GetCurrentMovementSpeed() or 300
	local regen = bot:GetHealthRegen() or 0
	local laning = now < Rules.LANING_SECONDS
	-- A change of his max HP (Armlet on or off, a level, a strength steal) moves his HP without any damage: the
	-- measured loss starts over.
	if bot._huskarMaxHp ~= nil and math.abs(bot._huskarMaxHp - maxHealth) >= 1 then
		bot._huskarHp = nil
	end
	bot._huskarMaxHp = maxHealth
	bot._huskarHp = Rules.HpSample(bot._huskarHp, now, health)
	local costs = NoteCosts(bot, now, health, maxHealth)
	local heroHit = bot:WasRecentlyDamagedByAnyHero(2.0)
	local towerHit = bot:WasRecentlyDamagedByTower(2.0)
	local creepHit = bot:WasRecentlyDamagedByCreep(2.0)
	local attackReach = (bot:GetAttackRange() or 400) + Rules.REACH_BUFFER
	local enemies, near = {}, 0
	local target, targetKill = nil, nil
	for _, enemy in pairs(bot:GetNearbyHeroes(READ_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			near = near + 1
			local dist = GetUnitToUnitDistance(bot, enemy)
			local onUs = enemy:GetAttackTarget() == bot or heroHit and bot:WasRecentlyDamagedByHero(enemy, 2.0) == true
			enemies[#enemies + 1] = {
				unit = enemy,
				dist = dist,
				reach = enemy:GetAttackRange() or 150,
				moveSpeed = enemy:GetCurrentMovementSpeed() or 300,
				onUs = onUs,
				dps = EstimateDps(enemy, bot),
			}
			if dist <= attackReach and not enemy:IsAttackImmune() and not enemy:IsInvulnerable() then
				local kill = enemy:GetHealth() / math.max(1, EstimateDps(bot, enemy))
				if targetKill == nil or kill < targetKill then
					target, targetKill = enemy, kill
				end
			end
		end
	end
	-- Enemy lane creeps whose attack target he is (also one that chases and has not hit yet), and the weakest of them
	-- in his reach: the creep he hits back.
	local creeps, creepDps = 0, 0
	local creepTarget, creepTargetHp = nil, nil
	for _, creep in pairs(bot:GetNearbyLaneCreeps(CREEP_RADIUS, true) or {}) do
		if Fu.IsValid(creep) and creep:GetAttackTarget() == bot then
			creeps = creeps + 1
			creepDps = creepDps
				+ bot:GetActualIncomingDamage(creep:GetAttackDamage() or 0, DAMAGE_TYPE_PHYSICAL)
					/ math.max(0.1, creep:GetSecondsPerAttack() or 1)
			local creepHp = creep:GetHealth()
			if
				GetUnitToUnitDistance(bot, creep) <= attackReach
				and not creep:IsAttackImmune()
				and (creepTargetHp == nil or creepHp < creepTargetHp)
			then
				creepTarget, creepTargetHp = creep, creepHp
			end
		end
	end
	local allyCreeps = 0
	if creeps > 0 then
		for _, creep in pairs(bot:GetNearbyLaneCreeps(CREEP_RADIUS, false) or {}) do
			if Fu.IsValid(creep) then
				allyCreeps = allyCreeps + 1
			end
		end
	end
	local towerDps, towerSecs = 0, 0
	if towerHit then
		local tower = (bot:GetNearbyTowers(900, true) or {})[1]
		if Fu.IsValidBuilding(tower) then
			towerDps = bot:GetActualIncomingDamage(tower:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
				/ math.max(0.1, tower:GetSecondsPerAttack())
			towerSecs = math.max(
				0,
				(tower:GetAttackRange() or 700) + Rules.REACH_BUFFER - GetUnitToUnitDistance(bot, tower)
			) / math.max(1, moveSpeed)
		end
	end
	local safetySecs = nil
	if laning and (near > 0 or creeps > 0) then
		local ownTower = (bot:GetNearbyTowers(READ_RADIUS, false) or {})[1]
		if Fu.IsValidBuilding(ownTower) then
			safetySecs = math.max(0, GetUnitToUnitDistance(bot, ownTower) - Rules.SAFETY_RADIUS)
				/ math.max(1, moveSpeed)
		end
	end
	local toKill = nil
	if target ~= nil then
		toKill = HuskarFight.KillSeconds(bot, target, 0)
	end
	local read = Rules.FightRead({
		health = health,
		maxHealth = maxHealth,
		regen = regen,
		moveSpeed = moveSpeed,
		laning = laning,
		broken = IsBroken(bot),
		enemies = enemies,
		measuredLoss = (heroHit or towerHit or creepHit) and Rules.LossRate(bot._huskarHp, now, health, costs) or nil,
		towerDps = towerDps,
		towerSecs = towerSecs,
		creepDps = creepDps,
		creeps = creeps,
		safetySecs = safetySecs,
		toKill = toKill,
	})
	read.frame = frame
	read.maxHealth = maxHealth
	read.regen = regen
	read.moveSpeed = moveSpeed
	read.laning = laning
	read.near = near
	read.enemies = enemies
	read.target = target
	read.creepTarget = creepTarget
	read.allyCreeps = allyCreeps
	read.tower = towerDps > 0
	read.canHit = (target ~= nil or creepTarget ~= nil)
		and not (bot:IsStunned() or bot:IsDisarmed() or bot:IsHexed() or bot:IsNightmared())
	read.idle = Idle(bot)
	local state = bot._huskarState
	if state == nil then
		state = {}
		bot._huskarState = state
	end
	read.raw = read.verdict
	read.verdict, read.why = Rules.Settle(state, now, read, near)
	LogRead(bot, now, read)
	TrackEpisode(bot, now, read)
	return read
end

-- The read of this frame (one GameTime value), or nil when the bot is not Huskar or is dead.
function HuskarFight.Read(bot)
	if bot == nil or bot:GetUnitName() ~= HUSKAR or not bot:IsAlive() then
		return nil
	end
	local frame = GameTime()
	local cached = bot._huskarRead
	if cached ~= nil and cached.frame == frame then
		return cached
	end
	local ok, read = pcall(Compute, bot, frame)
	if not ok then
		if not bot._huskarReadErr then
			-- Once per bot: a broken read must not take the retreat desire or the spells down with it.
			bot._huskarReadErr = true
			Say(string.format("[SHy-HUSKAR] t=%.0f huskar fight-read error=%s", DotaTime(), tostring(read)))
		end
		read = { frame = frame, verdict = "clear", why = "error", health = bot:GetHealth(), floor = 0, runDmg = 0 }
	end
	bot._huskarRead = read
	return read
end

-- Does the read keep him in the fight (a percentage rule should not send him out)?
function HuskarFight.Stays(bot)
	local read = HuskarFight.Read(bot)
	return read ~= nil and (read.verdict == "stand" or read.verdict == "trade" or read.verdict == "kill")
end

-- Whom he hits back: in a stand the hero he kills fastest in reach (attack range + REACH_BUFFER, no chase), in a
-- trade a hero only inside his attack range (he does not walk up to one), else the weakest lane creep that hits him.
local function HitBackTarget(bot, read)
	local hero = read.target
	if Fu.IsValidHero(hero) and not hero:IsAttackImmune() and not hero:IsInvulnerable() then
		if read.verdict == "stand" or GetUnitToUnitDistance(bot, hero) <= (bot:GetAttackRange() or 400) + 50 then
			return hero, "hero"
		end
	end
	local creep = read.creepTarget
	if Fu.IsValid(creep) then
		return creep, "creep"
	end
	return nil, nil
end

local function RetreatDesire(bot, desire)
	local now = DotaTime()
	if not bot:IsAlive() then
		EndEpisode(bot, now, true)
		bot._huskarState, bot._huskarHp, bot._huskarRead = nil, nil, nil
		bot._huskarCosts, bot._huskarCostSeen, bot._huskarHit, bot._huskarMaxHp = nil, nil, nil, nil
		return desire
	end
	local read = HuskarFight.Read(bot)
	if read == nil then
		return desire
	end
	local tag = bot._retreatLineNow or 0
	-- A stand with nobody in his reach (a ranged hero kites him; he does not chase): there is nothing to fight, so
	-- the shared rules keep their say.
	if read.verdict == "stand" and HitBackTarget(bot, read) == nil then
		if desire > 0 and now >= (bot._huskarNoTargetLogAt or -999) then
			bot._huskarNoTargetLogAt = now + 5
			Say(
				string.format(
					"[SHy-HUSKAR] t=%.0f huskar stand-no-target desire=%.2f tag=%d hp=%d enemies=%d creeps=%d",
					now,
					desire,
					Int(tag),
					Int(read.health),
					read.near or 0,
					read.creeps or 0
				)
			)
		end
		return desire
	end
	local out, rule = Rules.RetreatDesire(read.verdict, tag, desire, read.hpRatio)
	if rule ~= nil and now >= (bot._huskarSkipLogAt or -999) then
		bot._huskarSkipLogAt = now + 3
		Say(
			string.format(
				"[SHy-RETREAT] t=%.0f huskar rule-skip rule=%s verdict=%s desire=%.2f hp=%.2f tag=%d",
				now,
				rule,
				read.verdict,
				desire,
				read.hpRatio or 0,
				Int(tag)
			)
		)
	end
	return out
end

-- Wraps the retreat mode's GetDesire (mode_retreat_generic.lua), outside its holds: a leave is LEAVE_DESIRE, and in
-- a stand / trade / kill the percentage rules (hard retreat under 60%, over-evasive, creep-low, creep-aggro, the
-- fountain line, the HP formula, a held or lifted desire) give no retreat. Every other hero passes through.
function HuskarFight.WrapRetreat(getDesire)
	if getDesire == nil then
		return getDesire
	end
	return function(...)
		local desire = getDesire(...)
		if type(desire) ~= "number" then
			return desire
		end
		local bot = GetBot()
		if bot == nil or bot:GetUnitName() ~= HUSKAR then
			return desire
		end
		local ok, out = pcall(RetreatDesire, bot, desire)
		if ok and type(out) == "number" then
			return out
		end
		if not ok and not bot._huskarWrapErr then
			bot._huskarWrapErr = true
			Say(string.format("[SHy-HUSKAR] t=%.0f huskar retreat-wrap error=%s", DotaTime(), tostring(out)))
		end
		return desire
	end
end

-- His own attack order (HuskarRules.HitsBack): in a stand, and in a trade while enemy lane creeps hit him with no
-- creep of ours near. Called every think by hero_huskar.lua and by the laning mode before its creep-aggro step (the
-- step and the wait spot would walk him off again). Burning Spear goes on the target when his HP pays for it
-- (HuskarRules.CostGate, the floor: this replaces a fixed HP share and a "no creep of ours" rule for that state).
-- Returns true while he has a target: the caller gives no other order this frame.
function HuskarFight.HitBack(bot)
	local read = HuskarFight.Read(bot)
	if read == nil or not Rules.HitsBack(read.verdict, read.creeps, read.allyCreeps) then
		return false
	end
	-- Outside a stand the order gives way to a tower that shoots him and to a retreat that is already running (the
	-- tower escape, the enemy-base run, a leave): those walk him out, and an attack order would stop the walk.
	if read.verdict ~= "stand" and (read.tower or bot:GetActiveMode() == BOT_MODE_RETREAT) then
		return false
	end
	local target, kind = HitBackTarget(bot, read)
	if target == nil then
		return false
	end
	if bot:IsChanneling() or bot:IsUsingAbility() or bot:IsCastingAbility() then
		return true
	end
	local now = DotaTime()
	local hit = bot._huskarHit
	if hit == nil then
		hit = {}
		bot._huskarHit = hit
	end
	bot:SetTarget(target)
	local spear = Ability(bot, "huskar_burning_spear")
	local useSpear = spear ~= nil
		and spear:GetAutoCastState() ~= true
		and spear:IsFullyCastable()
		and not bot:IsDisarmed()
		and not target:IsMagicImmune()
		and Rules.CostGate({
			verdict = read.verdict,
			health = read.health,
			cost = Rules.SPEAR_COST_SHARE * (read.maxHealth or 0),
			floor = read.floor,
			runDmg = read.runDmg,
		})
	local ordered = false
	if useSpear then
		-- One spear per attack: the order again once the last one is out.
		if now >= (hit.spearAt or -999) then
			hit.spearAt = now + math.max(0.4, bot:GetSecondsPerAttack() or 1)
			bot._huskarSpearUntil = now + 1.5
			bot:Action_UseAbilityOnEntity(spear, target)
			ordered = true
		end
	elseif bot:GetAttackTarget() ~= target and now >= (hit.attackAt or -999) then
		hit.attackAt = now + 0.5
		bot:Action_AttackUnit(target, false)
		ordered = true
	end
	if ordered and (hit.target ~= target or now >= (hit.logAt or -999)) then
		hit.target, hit.logAt = target, now + 3
		Say(
			string.format(
				"[SHy-HUSKAR] t=%.0f huskar hit-back verdict=%s target=%s kind=%s spear=%s hp=%d floor=%d creeps=%d allyCreeps=%d idle=%.1f mode=%d",
				now,
				read.verdict,
				Short(target),
				kind,
				useSpear and "yes" or "no",
				Int(read.health),
				Int(read.floor),
				read.creeps or 0,
				read.allyCreeps or 0,
				read.idle or 0,
				Int(bot:GetActiveMode() or -1)
			)
		)
	end
	return true
end

-- The last will of a hero with no last-will spell (bots/lib/systems/last_will.lua, `why=no-list`): Huskar is about
-- to die, so he dies fighting (maintainer, 2026-12-12). Starts a stand, kept HuskarRules.STAND_HOLD seconds; not
-- under Break (`last-will-skip why=break`: the shared rules run him). will: the last will's state ({ ttd, hp, ... }).
-- Returns true for Huskar (the line is printed here), false for every other hero.
function HuskarFight.LastWill(bot, will)
	local read = HuskarFight.Read(bot)
	if read == nil then
		return false
	end
	local now = DotaTime()
	if read.verdict == "generic" or read.why == "error" then
		if now >= (bot._huskarWillLogAt or -999) then
			bot._huskarWillLogAt = now + 3
			Say(
				string.format(
					"[SHy-CORNERED] t=%.0f huskar last-will-skip why=%s ttd=%.2f hp=%.2f",
					now,
					read.verdict == "generic" and "break" or "read-error",
					will ~= nil and will.ttd or -1,
					read.hpRatio or 0
				)
			)
		end
		return true
	end
	local state = bot._huskarState
	if state == nil then
		state = {}
		bot._huskarState = state
	end
	Rules.Stand(state, now, "last-will")
	local was = read.verdict
	if was ~= "kill" then
		read.verdict, read.why = "stand", "last-will"
		TrackEpisode(bot, now, read)
	end
	if now >= (bot._huskarWillLogAt or -999) then
		bot._huskarWillLogAt = now + 3
		Say(
			string.format(
				"[SHy-CORNERED] t=%.0f huskar last-will-stand ttd=%.2f hp=%.2f verdict=%s target=%s creeps=%d",
				now,
				will ~= nil and will.ttd or -1,
				read.hpRatio or 0,
				was,
				Short(read.target or read.creepTarget),
				read.creeps or 0
			)
		)
	end
	return true
end

-- Inner Fire (health_cost 75 / 100 / 125 / 150, datafeed hero_id=59). Returns ok, standCast:
--   ok         false: his HP does not pay for it now (HuskarRules.CostGate)
--   standCast  in a stand, an enemy hero within the radius is attacking him and can be disarmed: cast now
function HuskarFight.InnerFireGate(bot, cost, radius)
	local read = HuskarFight.Read(bot)
	if read == nil then
		return true, false
	end
	local ok, why = Rules.CostGate({
		verdict = read.verdict,
		health = read.health,
		cost = cost,
		floor = read.floor,
		runDmg = read.runDmg,
	})
	local standCast = false
	local inRadius = 0
	for _, enemy in ipairs(read.enemies or {}) do
		if enemy.dist <= (radius or 500) - 32 and Fu.IsValidHero(enemy.unit) then
			inRadius = inRadius + 1
			if
				ok
				and read.verdict == "stand"
				and enemy.unit:GetAttackTarget() == bot
				and not enemy.unit:IsDisarmed()
				and Fu.CanCastOnNonMagicImmune(enemy.unit)
			then
				standCast = true
			end
		end
	end
	if not ok and inRadius > 0 then
		local now = DotaTime()
		if now >= (bot._huskarFireSkipLogAt or -999) then
			bot._huskarFireSkipLogAt = now + 5
			Say(
				string.format(
					"[SHy-HUSKAR] t=%.0f huskar inner-fire skip why=%s hp=%d cost=%d floor=%d verdict=%s enemies=%d",
					now,
					why,
					Int(read.health),
					Int(cost),
					Int(read.floor),
					read.verdict,
					inRadius
				)
			)
		end
	end
	return ok, standCast
end

-- One line per Inner Fire cast (hero_huskar.lua calls it when it queues the cast).
function HuskarFight.LogInnerFire(bot, cost, reason)
	local read = HuskarFight.Read(bot)
	local now = DotaTime()
	if now < (bot._huskarFireLogAt or -999) then
		return
	end
	bot._huskarFireLogAt = now + 1
	Say(
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar inner-fire cast why=%s hp=%d cost=%d floor=%d verdict=%s",
			now,
			tostring(reason or "-"),
			Int(bot:GetHealth()),
			Int(cost),
			Int(read ~= nil and read.floor or 0),
			read ~= nil and read.verdict or "-"
		)
	)
end

-- Inner Fire on creeps (farm / push / defend): the HP share left after the cost (HuskarRules.SpamGate). The mana
-- rule (Fu.IsAllowedToSpam) never passed for him: he has no mana pool.
function HuskarFight.CanSpam(bot, cost)
	return Rules.SpamGate(bot:GetHealth(), bot:GetMaxHealth(), cost)
end

-- Life Break on a hero (HuskarRules.EntryGate): the cast and the stay / leave decision share one read. Returns ok.
function HuskarFight.LifeBreakGate(bot, target, ability)
	local read = HuskarFight.Read(bot)
	if read == nil or not Fu.IsValidHero(target) then
		return true
	end
	local level = ability:GetLevel()
	local costShare = Rules.LifeBreakShare(ability:GetSpecialValueFloat("health_cost_percent"), level)
	local damageShare = Rules.LifeBreakShare(ability:GetSpecialValueFloat("health_damage"), level)
	local cost = read.health * costShare
	-- Life Break deals its share of the target's current HP as magical damage (datafeed: damage 2).
	local upfront = target:GetActualIncomingDamage(target:GetHealth() * damageShare, DAMAGE_TYPE_MAGICAL)
	local toKill = HuskarFight.KillSeconds(bot, target, upfront)
	local potential, onUs = 0, 0
	for _, enemy in ipairs(read.enemies or {}) do
		if Fu.IsValidHero(enemy.unit) then
			if enemy.onUs then
				onUs = onUs + enemy.dps
			end
			if enemy.unit == target or GetUnitToUnitDistance(enemy.unit, target) <= Rules.ENTRY_RADIUS then
				potential = potential + enemy.dps
			end
		end
	end
	local ours = 1
	for _, ally in pairs(bot:GetNearbyHeroes(READ_RADIUS, false, BOT_MODE_NONE) or {}) do
		if
			ally ~= bot
			and Fu.IsValidHero(ally)
			and not ally:IsIllusion()
			and GetUnitToUnitDistance(ally, target) <= Rules.ENTRY_RADIUS + 200
		then
			ours = ours + 1
		end
	end
	local entryDps = math.max(onUs, potential / ours)
	local ok, why, floor, hpAfter = Rules.EntryGate({
		verdict = read.verdict,
		health = read.health,
		cost = cost,
		regen = read.regen,
		laning = read.laning,
		entryDps = entryDps,
		toKill = toKill,
	})
	local now = DotaTime()
	local logAt = ok and "_huskarBreakCastLogAt" or "_huskarBreakSkipLogAt"
	if now >= (bot[logAt] or -999) then
		bot[logAt] = now + (ok and 1 or 3)
		Say(
			string.format(
				"[SHy-HUSKAR] t=%.0f huskar life-break %s why=%s target=%s hp=%d hpAfter=%d floor=%d entryDps=%d toKill=%.1f verdict=%s ours=%d",
				now,
				ok and "cast" or "skip",
				why,
				Short(target),
				Int(read.health),
				Int(hpAfter),
				Int(floor),
				Int(entryDps),
				toKill,
				read.verdict,
				ours
			)
		)
	end
	return ok
end

-- Every hook is guarded: an error in one must not take his casts, the laning think or the last will with it. One
-- line per bot and hook: [SHy-HUSKAR] t= huskar <hook> error=.
local function Guarded(name, fn, fallback, fallback2)
	return function(bot, ...)
		local ok, first, second = pcall(fn, bot, ...)
		if ok then
			return first, second
		end
		if bot ~= nil then
			local seen = bot._huskarHookErr
			if seen == nil then
				seen = {}
				bot._huskarHookErr = seen
			end
			if not seen[name] then
				seen[name] = true
				Say(string.format("[SHy-HUSKAR] t=%.0f huskar %s error=%s", DotaTime(), name, tostring(first)))
			end
		end
		return fallback, fallback2
	end
end
HuskarFight.HitBack = Guarded("hit-back", HuskarFight.HitBack, false)
HuskarFight.LastWill = Guarded("last-will", HuskarFight.LastWill, false)
HuskarFight.InnerFireGate = Guarded("inner-fire-gate", HuskarFight.InnerFireGate, true, false)
HuskarFight.LogInnerFire = Guarded("inner-fire-log", HuskarFight.LogInnerFire)
HuskarFight.CanSpam = Guarded("spam-gate", HuskarFight.CanSpam, false)
HuskarFight.LifeBreakGate = Guarded("life-break-gate", HuskarFight.LifeBreakGate, true)

return HuskarFight
