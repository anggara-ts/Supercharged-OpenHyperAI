-- Blood Rite: the aim on an enemy hero, and what each ring caught (#428). Rules and values:
-- bots/lib/systems/blood_rite_rules.lua. Users: bots/heroes/hero_bloodseeker.lua and, for the aim only,
-- bots/lib/hero/rubick_hero/bloodseeker.lua.
-- Log, one pair per ring on heroes:
--   [SHy-BLOODSEEKER] t= <hero> rite why=kill|chase|fight|retreat target= dist= path= stab= fleeing= lead= inside=
--   [SHy-BLOODSEEKER] t= <hero> rite-result why= target= hit=yes|no|dead|unseen moved= inside= now= half= full=
-- inside: enemy heroes in the ring when it is drawn, and when it hits. moved: how far the target got from where he
-- stood at the order. now / half / full: would a ring on him, half the way or all the way ahead (the old aim) have hit
-- him.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/blood_rite_rules")

local BloodRite = {}

-- An order that did not become a cast in this time was replaced by another one.
BloodRite.ORDER_SECONDS = 2
-- A result read later than this says nothing (the bot was dead or disabled).
BloodRite.LATE_SECONDS = 0.5

local function Value(read, fallback)
	if type(read) == "number" and read > 0 then
		return read
	end
	return fallback
end

local function Timing(ability)
	return Value(ability:GetCastPoint(), Rules.CAST_POINT), Value(ability:GetSpecialValueFloat("delay"), Rules.DELAY)
end

local function Radius(ability)
	return Value(ability:GetSpecialValueInt("radius"), Rules.RADIUS)
end

-- A target handle can go stale between the order and the cast (an illusion that dies: games 254 and 255, "Invalid
-- object passed to GetUnitName" in Bloodseeker's SkillsComplement): it reads "gone".
local function Short(unit)
	if unit:IsNull() then
		return "gone"
	end
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

local function Dist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

local function Say(text, ...)
	pcall(print, string.format("[SHy-BLOODSEEKER] t=%.0f " .. text, DotaTime(), ...))
end

-- Real enemy heroes we see in the ring.
local function Inside(loc, radius)
	local count = 0
	for _, hero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(hero) and not Fu.IsSuspiciousIllusion(hero) and Dist(hero:GetLocation(), loc) <= radius then
			count = count + 1
		end
	end
	return count
end

-- Where to cast on this hero: a location and the facts for the log (BloodRite.Ordered); nil: no cast.
function BloodRite.Aim(bot, target, ability, why)
	local castPoint, delay = Timing(ability)
	local at, ahead = target:GetLocation(), target:GetExtrapolatedLocation(castPoint + delay)
	local stability = target:GetMovementDirectionStability()
	local facts = {
		us = bot:GetLocation(),
		target = at,
		ahead = ahead,
		stability = stability,
		-- In lane he runs to his tower and stops there.
		fleeing = stability >= Rules.FLEE_STEADY and not Fu.IsInLaningPhase() and Fu.IsChasingTarget(bot, target),
		castRange = ability:GetCastRange(),
		radius = Radius(ability),
		drawnAt = castPoint / (castPoint + delay),
	}
	local x, y, lead, path = Rules.Centre(facts)
	if x == nil then
		return nil
	end
	facts.why, facts.unit, facts.lead, facts.path = why, target, lead, path
	return Vector(x, y, at.z), facts
end

-- The order went out. facts: from BloodRite.Aim, or { why = } for a ring that is not about one hero.
function BloodRite.Ordered(bot, loc, facts)
	bot._riteOrder = { at = DotaTime(), loc = loc, facts = facts }
end

local function LogCast(bot, order, radius)
	local f = order.facts
	Say(
		"%s rite why=%s target=%s dist=%.0f path=%.0f stab=%.2f fleeing=%s lead=%.0f inside=%d",
		Short(bot),
		f.why,
		f.unit ~= nil and Short(f.unit) or "-",
		f.unit ~= nil and Dist(f.us, f.target) or Dist(bot:GetLocation(), order.loc),
		f.path or -1,
		f.stability or -1,
		f.fleeing and "yes" or "no",
		f.lead or -1,
		Inside(order.loc, radius)
	)
end

local function LogResult(bot, cast)
	local f, radius = cast.facts, cast.radius
	local hit, moved, now, half, full = "-", -1, "-", "-", "-"
	if f.unit ~= nil then
		if f.unit:IsNull() or not f.unit:CanBeSeen() then
			hit = "unseen"
		elseif not f.unit:IsAlive() then
			hit = "dead"
		else
			local at = f.unit:GetLocation()
			local function caught(loc)
				return Dist(at, loc) <= radius and "in" or "out"
			end
			hit = caught(cast.loc) == "in" and "yes" or "no"
			moved = Dist(at, f.target)
			now, full = caught(f.target), caught(f.ahead)
			half = caught({ x = (f.target.x + f.ahead.x) / 2, y = (f.target.y + f.ahead.y) / 2 })
		end
	end
	Say(
		"%s rite-result why=%s target=%s hit=%s moved=%.0f inside=%d now=%s half=%s full=%s",
		Short(bot),
		f.why,
		cast.name,
		hit,
		moved,
		Inside(cast.loc, radius),
		now,
		half,
		full
	)
end

-- Every think of the hero, before anything returns: the cast is out once the spell is on cooldown; the ring hits after
-- its delay.
function BloodRite.Watch(bot, ability)
	local now = DotaTime()
	local order = bot._riteOrder
	if order ~= nil then
		if ability:GetCooldownTimeRemaining() > 0 then
			local _, delay = Timing(ability)
			local radius = Radius(ability)
			local unit = order.facts.unit
			bot._riteOrder = nil
			bot._riteCast = {
				landAt = now + delay,
				loc = order.loc,
				facts = order.facts,
				radius = radius,
				name = unit ~= nil and Short(unit) or "-",
			}
			LogCast(bot, order, radius)
		elseif now - order.at > BloodRite.ORDER_SECONDS then
			bot._riteOrder = nil
		end
	end
	local cast = bot._riteCast
	if cast ~= nil and now >= cast.landAt then
		bot._riteCast = nil
		if now - cast.landAt <= BloodRite.LATE_SECONDS then
			LogResult(bot, cast)
		end
	end
end

return BloodRite
