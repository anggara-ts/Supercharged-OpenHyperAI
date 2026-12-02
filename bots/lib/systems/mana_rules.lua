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
function ManaRules.LowManaClarity(bot)
	local maxMana = bot:GetMaxMana()
	if maxMana <= 0 or bot:GetMana() / maxMana >= ManaRules.LOW_MANA then
		return false
	end
	local now = DotaTime()
	if bot._manaCostsAt == nil or now - bot._manaCostsAt > 10 then
		bot._manaCostsAt = now
		bot._manaCosts = ManaRules.TrainedCosts(bot)
	end
	return ManaRules.WantsClarity(bot:GetMana(), maxMana, bot._manaCosts)
end

return ManaRules
