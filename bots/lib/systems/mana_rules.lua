-- Mana rules for buying mana items (#15, game 101).
-- Huskar bought ten Clarities through the low-mana rule (item_purchase_generic.lua). Two causes:
--   * Fu.GetMP gives Huskar his health share (math_helper.lua: other callers treat his HP as his mana), so the rule
--     fired whenever he was under 30% health;
--   * none of his abilities costs mana (Valve datafeed herodata hero_id=59: Inner Fire, Burning Spear, Berserker's
--     Blood, Blood Magic and Life Break all list mana_costs 0), so a Clarity never helps him.
-- The rule reads the real mana pool, and only for a hero with a trained ability that costs mana.
local ManaRules = {}

-- Under this share of the mana pool a hero with mana spells buys a Clarity (the old rule's 0.3).
ManaRules.LOW_MANA = 0.3

-- Pure. costs: the mana cost of each trained ability. True when any of them costs mana.
function ManaRules.AnyManaCost(costs)
	for _, cost in ipairs(costs or {}) do
		if (cost or 0) > 0 then
			return true
		end
	end
	return false
end

-- Pure. mana, maxMana: the raw pool; costs: as in AnyManaCost.
function ManaRules.WantsClarity(mana, maxMana, costs)
	if (maxMana or 0) <= 0 then
		return false
	end
	return mana / maxMana < ManaRules.LOW_MANA and ManaRules.AnyManaCost(costs)
end

-- The mana costs of the hero's trained abilities (talents left out).
function ManaRules.TrainedCosts(bot)
	local costs = {}
	for slot = 0, 23 do
		local ability = bot:GetAbilityInSlot(slot)
		if ability ~= nil and not ability:IsNull() and not ability:IsTalent() and ability:GetLevel() > 0 then
			costs[#costs + 1] = ability:GetManaCost()
		end
	end
	return costs
end

-- The low-mana Clarity rule for this bot. The ability scan runs at most once every 10 s per bot (abilities only
-- change on a level up) and only while the pool is low.
-- [SHy-BUY] t= <hero> clarity-skip why=no-mana-spell|hp-not-mana mana= hp= : once per bot, the first time the old rule
-- (Fu.GetMP < 0.3: Huskar's health share) would have bought a Clarity and this one does not.
function ManaRules.LowManaClarity(bot)
	local maxMana = bot:GetMaxMana()
	local manaShare = maxMana > 0 and bot:GetMana() / maxMana or 1
	local wants = false
	if manaShare < ManaRules.LOW_MANA then
		local now = DotaTime()
		if bot._manaCostsAt == nil or now - bot._manaCostsAt > 10 then
			bot._manaCostsAt = now
			bot._manaCosts = ManaRules.TrainedCosts(bot)
		end
		wants = ManaRules.WantsClarity(bot:GetMana(), maxMana, bot._manaCosts)
	end
	if not wants and not bot._claritySkipLogged then
		local name = bot:GetUnitName()
		local hpShare = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
		local oldShare = name == "npc_dota_hero_huskar" and hpShare or manaShare
		if oldShare < ManaRules.LOW_MANA then
			bot._claritySkipLogged = true
			pcall(
				print,
				string.format(
					"[SHy-BUY] t=%.0f %s clarity-skip why=%s mana=%.2f hp=%.2f",
					DotaTime(),
					(string.gsub(name, "npc_dota_hero_", "")),
					manaShare < ManaRules.LOW_MANA and "no-mana-spell" or "hp-not-mana",
					manaShare,
					hpShare
				)
			)
		end
	end
	return wants
end

-- Wave-clear spells while defending (#400, maintainer 2026-12-07: "when pushing or defending, always hit enemy creeps
-- or use skills to clear wave"). Fu.IsAllowedToSpam, the shared mana gate of the heroes' push / defend / farm AoE
-- branches, wants 39% of the pool left after the cast; a defender at our building with a wave on it now also passes
-- when the mana left after the cast still pays for the hero's dearest spell (one fight spell kept). It only adds a
-- yes to the old rule, never a no. s:
--   defending    the bot is in a defend mode
--   creeps       enemy lane creeps within 1200 of the bot
--   atBuilding   one of our towers, barracks or the Ancient within 1600 of the bot
--   mana, cost   the bot's mana now, and the cost the caller passed (some callers pass a share of the real cost)
--   reserve      the dearest trained spell's mana cost (FightReserve)
ManaRules.DEFEND_WAVE_CREEPS = 3
function ManaRules.DefendWaveSpam(s)
	return s.defending == true
		and s.atBuilding == true
		and (s.creeps or 0) >= ManaRules.DEFEND_WAVE_CREEPS
		and (s.mana or 0) - (s.cost or 0) >= (s.reserve or 0)
end

-- Wave / jungle clear while pushing or farming (maintainer 2026-12-14: "pushing / farming use short cooldown
-- skills to clear faster"). Same reserve as DefendWaveSpam: keep the dearest spell. Only adds a yes to the 39%
-- rule. s: pushing, farming, creeps (enemy lane creeps or neutrals within 1200), mana, cost, reserve.
ManaRules.PUSH_FARM_CREEPS = 3
function ManaRules.PushFarmSpam(s)
	return (s.pushing == true or s.farming == true)
		and (s.creeps or 0) >= ManaRules.PUSH_FARM_CREEPS
		and (s.mana or 0) - (s.cost or 0) >= (s.reserve or 0)
end

-- Pure. costs: as in AnyManaCost. The dearest one (0 without any).
function ManaRules.FightReserve(costs)
	local reserve = 0
	for _, cost in ipairs(costs or {}) do
		if (cost or 0) > reserve then
			reserve = cost
		end
	end
	return reserve
end

return ManaRules
