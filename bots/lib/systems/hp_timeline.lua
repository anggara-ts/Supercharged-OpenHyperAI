-- The game side of the one HP timeline (hp_timeline_rules.lua; docs/LANING_LH_DENY_IMPROVEMENT.md, "Design: one
-- formula for last hit and deny", plan step 1). Changes no decision: it only logs.
--
-- X.Note: when the laning mode orders a last hit or a deny, or skips a walk-in as too late, the creep's timeline is
-- built once (early and late bound) and frozen with today's decision. X.Tick (every frame, from LastHitTiming.Tick)
-- reads the creep's HP at the first frame past our planned landing and the time it died, then prints one line per
-- creep:
--   [SHy-LH] t=<s> <hero> eta-check kind=lh|deny at=order|skip old=<today's decision> new=<the timeline's> ...
-- The cost is bounded by construction: a timeline is built only at a Note (one per creep per bot, at most MAX_OPEN
-- open, laning phase only), not per creep per look, so it needs no PerfAb measurement (design section 8).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/hp_timeline_rules")
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
local DenyRules = require(GetScriptDirectory() .. "/lib/systems/deny_rules")

local X = {}

local MAX_OPEN = 6
-- A longer gap between two of this bot's frames: the death time is not known (real=-2).
local FRAME_GAP_MAX = 0.4
local SEARCH = 1600

local function heroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function flightTime(unit, creep)
	local speed = unit:GetAttackProjectileSpeed()
	if (unit:IsTower() or unit:GetAttackRange() > 320) and type(speed) == "number" and speed > 0 then
		return GetUnitToUnitDistance(unit, creep) / speed
	end
	return 0
end

-- Every hit coming to creep from others than bot, as hp_timeline_rules hitters. attackersEnemy: the lane creeps and
-- towers that hit it are the enemy's (a deny: our creep) or ours (a last hit: false). Heroes of both teams attacking it
-- count (an ally's last hit and an enemy's deny take the creep as well). late: the late bound (Rules.HitterFirst).
-- Returns the hitters and how many of them are heroes.
function X.Hitters(bot, creep, attackersEnemy, late)
	local now = GameTime()
	local hitters = {}
	local heroes = 0
	for _, projectile in pairs(creep:GetIncomingTrackingProjectiles() or {}) do
		local caster = projectile.caster
		if projectile.is_attack and caster ~= nil and not caster:IsNull() and caster ~= bot and projectile.location then
			local speed = caster:GetAttackProjectileSpeed()
			hitters[#hitters + 1] = {
				-- A tower's damage from the game files (#348); any other caster's from the engine.
				hit = creep:GetActualIncomingDamage(Fu.TowerValues.UnitDamage(caster), DAMAGE_TYPE_PHYSICAL),
				first = (type(speed) == "number" and speed > 0)
						and GetUnitToLocationDistance(creep, projectile.location) / speed
					or 0,
				kind = "flight",
			}
		end
	end
	local function add(unit, kind)
		if Fu.IsValid(unit) and unit ~= bot and unit:GetAttackTarget() == creep then
			hitters[#hitters + 1] = {
				hit = creep:GetActualIncomingDamage(Fu.TowerValues.UnitDamage(unit), DAMAGE_TYPE_PHYSICAL),
				first = Rules.HitterFirst(
					now,
					unit:GetLastAttackTime(),
					Fu.TowerValues.UnitSecondsPerAttack(unit),
					flightTime(unit, creep),
					late
				),
				interval = Fu.TowerValues.UnitSecondsPerAttack(unit),
				kind = kind,
			}
			return true
		end
		return false
	end
	for _, unit in pairs(bot:GetNearbyLaneCreeps(SEARCH, attackersEnemy) or {}) do
		add(unit, "creep")
	end
	for _, tower in pairs(bot:GetNearbyTowers(SEARCH, attackersEnemy) or {}) do
		add(tower, "tower")
	end
	for _, enemy in ipairs({ true, false }) do
		for _, hero in pairs(Fu.GetNearbyHeroes(bot, SEARCH, enemy, BOT_MODE_NONE) or {}) do
			if add(hero, "hero") then
				heroes = heroes + 1
			end
		end
	end
	return hitters, heroes
end

-- The allied heroes' last hits (a last hit) or denies (a deny), the bot left out: who took a creep the bot lost
-- (by=ally). GetTeamMember takes a team slot 1..5.
local function alliesTaken(bot, deny)
	local total = 0
	for slot = 1, 5 do
		local ally = GetTeamMember(slot)
		if ally ~= nil and ally ~= bot and not ally:IsNull() then
			total = total + (deny and ally:GetDenies() or ally:GetLastHits())
		end
	end
	return total
end

local function inRange(bot, creep)
	local range = bot:GetAttackRange()
	local ranged = range > 320 or bot:GetUnitName() == "npc_dota_hero_templar_assassin"
	return Rules.InRange(
		GetUnitToUnitDistance(bot, creep),
		range,
		ranged,
		bot:GetPrimaryAttribute() == ATTRIBUTE_INTELLECT
	)
end

-- A probe on creep. info = { kind = "lh" | "deny", at = "order" | "skip", T = seconds until our hit lands, damage = our
-- attack damage before armour, old = today's decision ("sure", "early", or the skip reason), oldDeath = today's death
-- estimate (a skip) or nil, walk = a walk-in }. Once per creep per bot; laning phase only.
function X.Note(bot, creep, info)
	if not Fu.IsInLaningPhase() or not Fu.IsValid(creep) or type(info.T) ~= "number" then
		return
	end
	local open = bot._etaProbes
	if open == nil then
		open = {}
		bot._etaProbes = open
	end
	if #open >= MAX_OPEN then
		return
	end
	for _, rec in ipairs(open) do
		if rec.creep == creep then
			return
		end
	end
	local deny = info.kind == "deny"
	local hp = creep:GetHealth()
	local regen = creep:GetHealthRegen()
	local A = creep:GetActualIncomingDamage(info.damage or bot:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
	local early, heroes = X.Hitters(bot, creep, deny, false)
	local late = X.Hitters(bot, creep, deny, true)
	local De, hpTe = Rules.Run(hp, regen, early, info.T)
	local Dl, hpTl = Rules.Run(hp, regen, late, info.T)
	local margin = (deny and info.walk) and DenyRules.WALK_MARGIN or 0
	open[#open + 1] = {
		creep = creep,
		kind = deny and "deny" or "lh",
		at = info.at or "order",
		t0 = GameTime(),
		T = info.T,
		A = A,
		hp = hp,
		De = De,
		Dl = Dl,
		hpTe = hpTe,
		hpTl = hpTl,
		old = info.old or "-",
		oldDeath = info.oldDeath,
		new = Rules.Decide(De, hpTe, hpTl, info.T, A, margin, LastHitRules.EARLY_HITS, #early > 0),
		walk = info.walk and 1 or 0,
		hitters = #early,
		heroes = heroes,
		dist = GetUnitToUnitDistance(bot, creep),
		range = bot:GetAttackRange(),
		inRange = inRange(bot, creep) and 1 or 0,
		count0 = deny and bot:GetDenies() or bot:GetLastHits(),
		allies0 = alliesTaken(bot, deny),
	}
end

local function finite(x)
	return (x == nil or x == math.huge) and 99 or x
end

-- by=: who took the creep: self, ally (an allied hero's last hit or deny), other (an enemy hero, a creep or a tower:
-- the bot API reads no enemy last hits), or - (it lived past the horizon).
local function report(bot, rec, real)
	local ours = 0
	local by = "-"
	if real ~= -1 then
		local deny = rec.kind == "deny"
		local now = deny and bot:GetDenies() or bot:GetLastHits()
		ours = now > rec.count0 and 1 or 0
		if ours == 1 then
			by = "self"
		elseif alliesTaken(bot, deny) > rec.allies0 then
			by = "ally"
		else
			by = "other"
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-LH] t=%.0f %s eta-check kind=%s at=%s old=%s new=%s walk=%d T=%.2f De=%.2f Dl=%.2f old-death=%.2f real=%.2f ours=%d by=%s hp=%d A=%d hpTe=%d hpTl=%d hpTreal=%d hitters=%d heroes=%d dist=%d range=%d inrange=%d walkBias=%.2f lag=%.2f",
			DotaTime(),
			heroName(bot),
			rec.kind,
			rec.at,
			rec.old,
			rec.new,
			rec.walk,
			rec.T,
			finite(rec.De),
			finite(rec.Dl),
			rec.oldDeath ~= nil and finite(rec.oldDeath) or -1,
			real,
			ours,
			by,
			rec.hp,
			rec.A,
			rec.hpTe,
			rec.hpTl,
			rec.hpTreal or -1,
			rec.hitters,
			rec.heroes,
			rec.dist,
			rec.range,
			rec.inRange,
			bot._lhWalkBias or 0,
			LastHitRules.ORDER_LAG
		)
	)
end

-- Every frame: the open probes. The creep's HP is read at the first frame past T (0 once dead); the death time at the
-- first frame the creep is gone (one frame of resolution). A probe whose creep lives past the horizon prints real=-1;
-- one whose death fell in a gap of this bot's frames (dead, no ItemUsageThink) prints real=-2.
function X.Tick(bot)
	local open = bot._etaProbes
	if open == nil or #open == 0 then
		return
	end
	local now = GameTime()
	for i = #open, 1, -1 do
		local rec = open[i]
		local creep = rec.creep
		local age = now - rec.t0
		local dead = creep == nil or creep:IsNull() or not creep:IsAlive()
		local watched = now - (rec.seenAt or rec.t0) <= FRAME_GAP_MAX
		rec.seenAt = now
		if dead then
			if rec.hpTreal == nil then
				rec.hpTreal = 0
			end
			report(bot, rec, watched and age or -2)
			table.remove(open, i)
		else
			if rec.hpTreal == nil and age >= rec.T then
				rec.hpTreal = creep:GetHealth()
			end
			if age > Rules.HORIZON then
				report(bot, rec, -1)
				table.remove(open, i)
			end
		end
	end
end

return X
