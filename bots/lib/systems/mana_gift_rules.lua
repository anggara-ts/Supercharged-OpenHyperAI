-- Lion gives mana (#48, from game 249): Mana Drain on an ally fills the ally's mana. Pure rules;
-- bots/heroes/hero_lion.lua reads the units, gives the order and logs it ([SHy-LION] mana-gift / mana-gift-end).
--
-- Game file npc_dota_hero_lion.txt (2026-12-11), lion_mana_drain: ally_pct 50 of mana_per_second 20 / 40 / 60 / 120,
-- duration 5, AbilityCastRange 850, break_distance 1100. The same file lists only enemies as the spell's target team,
-- so whether the game takes a bot's order on an ally is unverified until a game shows it. MAX_FAILS is the guard: a
-- refused order would otherwise be sent again on every think and hold him in place.
local ManaGiftRules = {}

-- Choices, not game data.
ManaGiftRules.MIN_OWN = 0.8 -- his own mana share: he gives what he does not need
ManaGiftRules.MAX_ALLY = 0.5 -- the ally's mana share
ManaGiftRules.MIN_AMOUNT = 100 -- mana of one whole channel (level 1 gives 50 for 5 s of standing still)
ManaGiftRules.STOP_RANGE = 1200 -- a real enemy hero this near ends a gift
ManaGiftRules.FULL = 0.95 -- the ally needs no more
ManaGiftRules.START_SECONDS = 1.5 -- an order without a channel by then failed (cast point 0.3 s, and the turn)
ManaGiftRules.FAIL_ORDERS = 5 -- fewer orders than this in that time: something else took over, not a refusal
ManaGiftRules.RETRY_SECONDS = 20 -- the pause after a gift that never channelled
ManaGiftRules.MAX_FAILS = 2 -- refused gifts after which he stops for the game

-- The mana one whole channel gives an ally.
function ManaGiftRules.Amount(manaPerSecond, allyPct, duration)
	return (manaPerSecond or 0) * (allyPct or 0) / 100 * (duration or 0)
end

-- Why he gives nothing now, or nil. o:
--   fails       refused gifts this game (ManaGiftRules.Refused)
--   wait        seconds left of the pause after a gift that never channelled
--   own         his mana share
--   amount      ManaGiftRules.Amount
--   retreating  he is in retreat
--   hurt        a hero, tower or creep hit him in the last 2 s
--   fight       a team fight near him
--   enemies     enemy heroes within 1600, towers: enemy towers within 1000
function ManaGiftRules.SkipWhy(o)
	if (o.fails or 0) >= ManaGiftRules.MAX_FAILS then
		return "refused"
	end
	if (o.wait or 0) > 0 then
		return "wait"
	end
	if (o.own or 0) < ManaGiftRules.MIN_OWN then
		return "own-mana"
	end
	if (o.amount or 0) < ManaGiftRules.MIN_AMOUNT then
		return "small"
	end
	if o.retreating or o.hurt or o.fight then
		return "danger"
	end
	if (o.enemies or 0) > 0 or (o.towers or 0) > 0 then
		return "enemy"
	end
	return nil
end

-- The index of the ally to give to, or nil: the lowest mana share under MAX_ALLY whose empty part holds the whole gift.
-- allies: a list of { mana, maxMana, ready } (ready: in cast range, standing, not at the fountain, not channelling).
function ManaGiftRules.Pick(allies, amount)
	local best, bestShare = nil, ManaGiftRules.MAX_ALLY
	for index, ally in ipairs(allies or {}) do
		local maxMana = ally.maxMana or 0
		if ally.ready and maxMana > 0 and maxMana - (ally.mana or 0) >= (amount or 0) then
			local share = (ally.mana or 0) / maxMana
			if share < bestShare then
				best, bestShare = index, share
			end
		end
	end
	return best
end

-- Whether a gift that never channelled was refused by the game: he kept ordering it and nothing of ours called it off.
-- o: orders (sent for this gift), stopWhy (why we dropped it, or nil).
function ManaGiftRules.Refused(o)
	return o.stopWhy == nil and (o.orders or 0) >= ManaGiftRules.FAIL_ORDERS
end

-- Why a running gift ends early, or nil. o: retreating, enemyNear (a real enemy hero within STOP_RANGE), allyAlive,
-- allyShare (the ally's mana share now).
function ManaGiftRules.StopWhy(o)
	if o.retreating then
		return "retreat"
	end
	if o.enemyNear then
		return "enemy"
	end
	if not o.allyAlive then
		return "ally-gone"
	end
	if (o.allyShare or 0) >= ManaGiftRules.FULL then
		return "full"
	end
	return nil
end

return ManaGiftRules
