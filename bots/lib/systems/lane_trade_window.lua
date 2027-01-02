-- A lane trade window (#592 round 3; maintainer, 2026-12-27: "yes agree for cold snap"): after a spell that pays per hit
-- (Invoker's lane Cold Snap: a freeze per damage instance), the hero file sets bot._laneTrade and the laning mode's
-- Think (mode_laning_generic.lua, before the wave-won engage) keeps AttackUnit on the target until the window ends. While
-- it holds, the Think returns at once: no last hit, deny, creep-aggro step or harass reset takes the frame. Only a bot
-- whose hero file sets bot._laneTrade gets it, so no other hero's laning changes.
--
-- bot._laneTrade = { target, untilTime (the debuff's end), modifier (the debuff: the window ends when it is gone),
--   chase (the hero file's count let him step after the target), src (for the line) }
-- Lines: [SHy-HARASS] t= <hero> trade-window act=start|end why= target= dur= hits=
local Window = {}

-- The window ends under this HP share.
Window.END_HP = 0.45
-- ... with this many enemy lane creeps hitting him.
Window.END_CREEPS = 3
-- ... with the target this far past his attack range when he may not step after it.
Window.RANGE_PAD = 150
-- A debuff that does not read within this long after the window opened ends it (the cast did not land).
Window.DEBUFF_GRACE = 0.5

-- s = { valid (the target is a living, attackable enemy hero), hp, towerBlocked (hitting him draws an enemy tower),
--   creepsOnHim, dist, attackRange, chase, timeLeft (untilTime - now), debuffOn (nil: no debuff to watch), age }
-- Returns hold, why: hold | gone | time | debuff | hp | tower | creeps | range.
function Window.Verdict(s)
	if not s.valid then
		return false, "gone"
	end
	if (s.timeLeft or 0) <= 0 then
		return false, "time"
	end
	if s.debuffOn == false and (s.age or 0) > Window.DEBUFF_GRACE then
		return false, "debuff"
	end
	if (s.hp or 0) < Window.END_HP then
		return false, "hp"
	end
	if s.towerBlocked then
		return false, "tower"
	end
	if (s.creepsOnHim or 0) >= Window.END_CREEPS then
		return false, "creeps"
	end
	if not s.chase and (s.dist or 0) > (s.attackRange or 0) + Window.RANGE_PAD then
		return false, "range"
	end
	return true, "hold"
end

local function ShortName(unit)
	if unit == nil or unit:IsNull() then
		return "-"
	end
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

local function Log(bot, trade, act, why)
	print(
		string.format(
			"[SHy-HARASS] t=%.0f %s trade-window act=%s why=%s target=%s dur=%.1f hits=%d src=%s",
			DotaTime(),
			ShortName(bot),
			act,
			why,
			trade.name or "-",
			DotaTime() - (trade.openedAt or DotaTime()),
			trade.hits or 0,
			tostring(trade.src)
		)
	)
end

-- Every laning Think while bot._laneTrade is set. Returns true while the window holds (the Think returns).
function Window.Think(bot, attackRange)
	local trade = bot._laneTrade
	if type(trade) ~= "table" then
		bot._laneTrade = nil
		return false
	end
	local now = DotaTime()
	local target = trade.target
	if trade.openedAt == nil and (trade.untilTime or now) <= now then
		-- Expired before the laning Think ran (another mode held the bot): dropped with no lines.
		bot._laneTrade = nil
		return false
	end
	if trade.openedAt == nil then
		trade.openedAt, trade.hits, trade.lastAttack = now, 0, bot:GetLastAttackTime()
		trade.name = ShortName(target)
		Log(bot, trade, "start", "open")
	end
	local valid = target ~= nil
		and not target:IsNull()
		and target:IsAlive()
		and target:CanBeSeen()
		and not target:IsInvulnerable()
		and not target:IsAttackImmune()
	local dist, creepsOnHim, towerBlocked, debuffOn = 0, 0, false, nil
	if valid then
		dist = GetUnitToUnitDistance(bot, target)
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(800, true) or {}) do
			if creep ~= nil and not creep:IsNull() and creep:IsAlive() and creep:GetAttackTarget() == bot then
				creepsOnHim = creepsOnHim + 1
			end
		end
		local TowerReach = require(GetScriptDirectory() .. "/lib/systems/lane_tower_reach")
		towerBlocked = TowerReach.HeroAttackBlocked(bot, target, attackRange) == true
		if trade.modifier ~= nil then
			debuffOn = target:HasModifier(trade.modifier)
		end
	end
	local hold, why = Window.Verdict({
		valid = valid,
		hp = bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
		towerBlocked = towerBlocked,
		creepsOnHim = creepsOnHim,
		dist = dist,
		attackRange = attackRange,
		chase = trade.chase == true,
		timeLeft = (trade.untilTime or now) - now,
		debuffOn = debuffOn,
		age = now - trade.openedAt,
	})
	-- His attacks released at the target (GetLastAttackTime moves at each release, docs/BOT_API_RUNTIME.md).
	local lastAttack = bot:GetLastAttackTime()
	if lastAttack ~= trade.lastAttack then
		trade.lastAttack = lastAttack
		if valid and bot:GetAttackTarget() == target then
			trade.hits = trade.hits + 1
		end
	end
	if not hold then
		bot._laneTrade = nil
		Log(bot, trade, "end", why)
		return false
	end
	if bot:GetAttackTarget() ~= target then
		bot:Action_AttackUnit(target, true)
	end
	return true
end

return Window
