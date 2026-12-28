-- GetBuybackCooldown() is a ready-at game time, not seconds left (#420, game 138): PurchaseRules.BuybackCooldownLeft.
local T = ...

T.test("buyback cooldown: the engine value is a ready-at GameTime()", function()
	local Rules = require(GetScriptDirectory() .. "/lib/systems/purchase_rules")
	T.eq(Rules.BuybackCooldownLeft(0, 2000), 0, "no buyback yet: ready")
	T.eq(Rules.BuybackCooldownLeft(nil, 2000), 0, "no reading: ready")
	-- Game 138: Necrophos bought back at t=3156 (GameTime about 3339) and read 3819 afterwards.
	T.near(Rules.BuybackCooldownLeft(3819, 3339), 480, 1e-9, "right after the buyback: the full 480 s")
	T.near(Rules.BuybackCooldownLeft(3819, 3814), 5, 1e-9, "5 s before ready: under the 10 s gate")
	T.eq(Rules.BuybackCooldownLeft(3819, 4041), 0, "t=3858 (GameTime 4041): ready again, the reserve comes back")
end)
