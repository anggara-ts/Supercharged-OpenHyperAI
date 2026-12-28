-- #333 (game 243 second review, t=1302-1315): every wave claim skips the farm desire's push / defend / frequency
-- scaling in mode_farm_generic.lua's GetDesire, not only a kind=push claim. Io's support claim (0.9) was cut to about
-- 0.2 by the team's mid push at 0.75, under his ward mode, and the wave hit our top T1.
local T = ...

T.test("farm: every wave claim skips GetDesire's push and defend scaling (game 243 t=1302)", function()
	local src = T.read("bots/mode_farm_generic.lua")
	local claimAt = string.find(src, "bot._waveClaimDesireAt = DotaTime()", 1, true)
	T.ok(claimAt ~= nil, "WaveClaimDesire marks the claim's frame")
	local claimFn = string.find(src, "function FarmMode.WaveClaimDesire()", 1, true)
	T.ok(claimFn ~= nil and claimAt > claimFn, "inside WaveClaimDesire")
	local keep =
		string.find(src, "if bot._waveClaimDesireAt == DotaTime() and desire > 0 and BaseSiege() == nil then", 1, true)
	T.ok(keep ~= nil, "GetDesire returns the claim's desire before the scaling")
	local scaling = string.find(src, "desire = desire * RemapValClamped(maxPushDesire, 0.35, 0.75, 1, 0.35)", 1, true)
	T.ok(scaling ~= nil and keep < scaling, "the keep comes before the push scaling")
	local pushSpare =
		string.find(src, "if bot._pushSpareClaimAt == DotaTime() and desire > 0 and BaseSiege() == nil then", 1, true)
	T.ok(pushSpare ~= nil and pushSpare < keep, "the kind=push skip stays first")
	T.ok(
		string.find(src, "wave-claim-keep kind=%s lane=%s desire=%.2f push=%.2f defend=%.2f", 1, true) ~= nil,
		"the log line"
	)
end)
