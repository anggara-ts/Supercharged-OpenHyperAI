-- Shared bot system: pure rules for a secret shop trip (#609). No bot API calls, so they can be tested with plain
-- numbers. Used by bots/mode_secret_shop_generic.lua (GetDesireHelper, after it has a trip desire).
--
-- Game 276, 48:42-48:54: after a Roshan drop, Radiant Techies went ward -> secret shop (0.70) -> farm -> secret shop
-- (0.80) and walked to the Dire-side shop at 4014,-1946 next to the enemy Weaver (seen 912 away at t=2929) while our
-- base was hit by a creep wave (`[SHy-DEFEND] ... mode=secret_shop/0.79 ... creeps=2 heroes=0 hg=0 t4=2`). The old
-- check only stopped the trip for two enemies within 1600, one stronger enemy, or enemy heroes at our Ancient or on our
-- high ground. Techies died alone at 48:54; our two T4s fell 40 s later.
local SecretShopRules = {}

-- An enemy hero within this range of the bot or of the shop stops the trip.
SecretShopRules.ENEMY_RADIUS = 1600
-- An enemy hero counts while it was seen within this many seconds (an invisible Weaver after Shukuchi).
SecretShopRules.LAST_SEEN_MAX = 5
-- A secret-skip line repeats at most this often while the reason stays the same.
SecretShopRules.SKIP_LOG_GAP = 5
-- A secret-go line prints at most this often per bot (game 276: shop -> farm -> shop inside 7 s).
SecretShopRules.GO_LOG_GAP = 10

local function distance2d(a, b)
	local dx = (a.x or 0) - (b.x or 0)
	local dy = (a.y or 0) - (b.y or 0)
	return math.sqrt(dx * dx + dy * dy)
end

-- Counts the enemies in `seen` (a list of { location = <x,y>, age = <seconds since seen> }, living heroes only)
-- that were seen within maxAge seconds and radius of loc.
function SecretShopRules.CountNear(seen, loc, radius, maxAge)
	if loc == nil or seen == nil then
		return 0
	end
	radius = radius or SecretShopRules.ENEMY_RADIUS
	maxAge = maxAge or SecretShopRules.LAST_SEEN_MAX
	local count = 0
	for _, entry in ipairs(seen) do
		if entry.location ~= nil and (entry.age or 0) <= maxAge and distance2d(entry.location, loc) <= radius then
			count = count + 1
		end
	end
	return count
end

-- Why a trip that has a desire is cancelled, or nil when the bot may go.
-- read = { base = <our base is being hit>, nearBot = <enemies near the bot>, nearShop = <enemies near the shop> }.
function SecretShopRules.SkipWhy(read)
	if read == nil then
		return nil
	end
	if read.base then
		return "base"
	end
	if (read.nearBot or 0) >= 1 then
		return "enemy-near-bot"
	end
	if (read.nearShop or 0) >= 1 then
		return "enemy-near-shop"
	end
	return nil
end

-- Whether a secret-skip line prints now: when the reason changed since the last one, or the gap has passed.
-- state is a per-bot table; it is updated when the line prints.
function SecretShopRules.ShouldLogSkip(state, now, why)
	if why == nil then
		return false
	end
	if state.skipWhy ~= why or now >= (state.skipAt or -999) then
		state.skipWhy = why
		state.skipAt = now + SecretShopRules.SKIP_LOG_GAP
		return true
	end
	return false
end

-- Whether a secret-go line prints now (the mode just started).
function SecretShopRules.ShouldLogGo(state, now)
	if now >= (state.goAt or -999) then
		state.goAt = now + SecretShopRules.GO_LOG_GAP
		return true
	end
	return false
end

return SecretShopRules
