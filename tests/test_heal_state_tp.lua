-- The hp<0.2 heal-state TP (`回复状态`) and the Rupture TP (`躲血魔大`) in bots/ability_item_usage_generic.lua go only
-- to the fountain (#12, game 121 t=1755: Viper's heal-state TP took a lane point a skipped farm TP had left in
-- `tpLocation` and went to the top lane), and the heal-state TP waits for the Aegis holder / the window hold
-- (Usage.HealStateTpSkip).
local T = ...

local function before(src, marker, span)
	local at = src:find(marker, 1, true)
	T.ok(at ~= nil, "marker not found: " .. marker)
	return src:sub(math.max(1, at - span), at)
end

T.test("heal-state TP: only to the fountain, gated by Usage.HealStateTpSkip", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	local block = before(src, 'castReason = "回复状态"', 700)
	T.ok(block:find("hEffectTarget = Fu.GetTeamFountain()", 1, true) ~= nil, "target is not the fountain")
	T.ok(block:find("hEffectTarget = tpLocation", 1, true) == nil, "still reads a possibly stale tpLocation")
	T.ok(block:find("Usage.HealStateTpSkip(bot", 1, true) ~= nil, "no Aegis / window gate")
	T.ok(src:find("function Usage.HealStateTpSkip(", 1, true) ~= nil, "helper missing")
end)

T.test("Rupture TP: only to the fountain", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	local block = before(src, 'castReason = "躲血魔大"', 200)
	T.ok(block:find("hEffectTarget = Fu.GetTeamFountain()", 1, true) ~= nil, "target is not the fountain")
	T.ok(block:find("hEffectTarget = tpLocation", 1, true) == nil, "still reads a possibly stale tpLocation")
end)
