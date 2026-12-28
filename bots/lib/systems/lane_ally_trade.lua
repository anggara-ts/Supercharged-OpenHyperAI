-- An ally laner trading with enemy heroes (#71, game 189 0:40; rule: DenyRules.AllyTradeSkip). The API side, read once
-- per frame per bot: the most enemy heroes near an ally (within DenyRules.ALLY_TRADE_RADIUS of the bot) that trades.
-- A melee core's walk-in deny then waits: the deny pick (deny_timing.lua Pick) and the kept sure deny
-- (last_hit_timing.lua KeepDecided) skip it.
--   [SHy-LH] t= <hero> deny-skip why=ally-trade at=pick|keep creep-hp= dist= ally= heroes=   at most every 3 s per bot.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local DenyRules = require(GetScriptDirectory() .. "/lib/systems/deny_rules")

local X = {}

local function shortName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

-- Returns the enemy-hero count near the trading ally with the most (0 when no ally trades) and that ally's name.
function X.Read(bot)
	local now = GameTime()
	local cached = bot._allyTradeRead
	if cached ~= nil and cached.at == now then
		return cached.heroes, cached.ally
	end
	local best, bestAlly = 0, nil
	local enemies = Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}
	for _, ally in pairs(Fu.GetNearbyHeroes(bot, DenyRules.ALLY_TRADE_RADIUS, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
			local near, targeted = 0, false
			for _, enemy in pairs(enemies) do
				if
					Fu.IsValidHero(enemy)
					and not enemy:IsIllusion()
					and GetUnitToUnitDistance(enemy, ally) <= DenyRules.ALLY_TRADE_ENEMY_RADIUS
				then
					near = near + 1
					if enemy:GetAttackTarget() == ally then
						targeted = true
					end
				end
			end
			local target = ally:GetAttackTarget()
			local attacking = target ~= nil and Fu.IsValidHero(target) and target:GetTeam() ~= bot:GetTeam()
			local hit = ally:WasRecentlyDamagedByAnyHero(DenyRules.ALLY_TRADE_SECONDS)
			if DenyRules.AllyTrading(attacking, hit, targeted) and near > best then
				best, bestAlly = near, shortName(ally)
			end
		end
	end
	bot._allyTradeRead = { at = now, heroes = best, ally = bestAlly }
	return best, bestAlly
end

-- True when the bot's walk-in deny on creep waits for the ally's trade (DenyRules.AllyTradeSkip); logs it.
-- at: "pick" (not opened) or "keep" (a kept sure deny dropped).
function X.Skip(bot, creep, at)
	local attackRange = bot:GetAttackRange()
	if attackRange >= DenyRules.MELEE_RANGE then
		return false
	end
	local heroes, ally = X.Read(bot)
	if not DenyRules.AllyTradeSkip(attackRange, Fu.GetPosition(bot), true, heroes) then
		return false
	end
	local now = DotaTime()
	if now >= (bot._allyTradeLogAt or -99) then
		bot._allyTradeLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-LH] t=%.0f %s deny-skip why=ally-trade at=%s creep-hp=%d dist=%d ally=%s heroes=%d",
				now,
				shortName(bot),
				at,
				creep:GetHealth(),
				GetUnitToUnitDistance(bot, creep),
				ally or "-",
				heroes
			)
		)
	end
	return true
end

return X
