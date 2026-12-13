-- Shared bot system: how often ItemPurchaseThink runs its logic (#52). Pure: tests/test_purchase_parts.lua.
--
-- The engine calls ItemPurchaseThink on every frame. Its logic used to run on every frame until 0:30 and once a second
-- after. Maintainer, 2026-12-13: "why first 30 seconds run every tick? can we throttle them to 1 second too?", then
-- "so first 5 seconds of the game can use full ticks, after that throttle to 1 second".
--   - Every frame for FULL_TICKS seconds from the bot's own first think (bots load at different times: pick order,
--     ARDM, a reconnect), where the opening kit is bought: each entry of the buy list takes about 4 thinks (pick the
--     entry, pick its part, buy, finish), and game 129's bots bought 4-6 entries at -88/-87.
--   - Then every OPENING_PERIOD seconds while the opening shop is not done before 0:00. Rune mode holds a bot at the
--     fountain until the shop is done or -70 (mode_rune_generic.lua "pre-shop"); a kit that ran past the 5 s (game
--     129: Keeper of the Light's failed Blood Grenade buy, his last three items at -83 to -81) would need about 4 s
--     per entry at 1 s and reach the fountain hold's end.
--   - Otherwise every PERIOD seconds.
local PurchaseRules = {}

PurchaseRules.FULL_TICKS = 5
PurchaseRules.OPENING_PERIOD = 0.25
PurchaseRules.PERIOD = 1

-- Seconds between two runs. now: DotaTime(); firstAt: the bot's first think (DotaTime()); openingDone: the bot's
-- _openingShopDone.
function PurchaseRules.Period(now, firstAt, openingDone)
	if firstAt ~= nil and now - firstAt < PurchaseRules.FULL_TICKS then
		return 0
	end
	if now < 0 and openingDone ~= true then
		return PurchaseRules.OPENING_PERIOD
	end
	return PurchaseRules.PERIOD
end

-- True when the think stops at its gate on this frame. lastRunAt: the last run (nil before the first). A clock that
-- went back (the pregame clock starting below the time of the first think) runs at once.
function PurchaseRules.Waits(lastRunAt, now, firstAt, openingDone)
	return lastRunAt ~= nil and now >= lastRunAt and now - lastRunAt < PurchaseRules.Period(now, firstAt, openingDone)
end

-- The bot's first think, kept as the lowest DotaTime() seen (a clock that went back starts it again).
function PurchaseRules.FirstThink(firstAt, now)
	if firstAt == nil or now < firstAt then
		return now
	end
	return firstAt
end

-- Seconds until a buyback is ready. GetBuybackCooldown() is not seconds left: it reads 0 before a hero's first
-- buyback and afterwards stays at one game-clock time, the moment the buyback is ready again (game 138: Necrophos
-- bought back at t=3156 and read 3819 on every later line, = 3156 + 480 s cooldown + 183 s GameTime() ahead of
-- DotaTime()). Read as seconds left it never fell under 10 again, so a core kept no buyback gold after its first
-- buyback (#420). raw is GetBuybackCooldown(), now is GameTime().
function PurchaseRules.BuybackCooldownLeft(raw, now)
	raw = tonumber(raw) or 0
	if raw <= 0 then
		return 0
	end
	return math.max(0, raw - (tonumber(now) or 0))
end

return PurchaseRules
