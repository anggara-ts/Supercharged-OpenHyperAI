-- bots/lib/systems/ground_aoe_rules.lua Rules.KeepOut and ground_aoe.lua X.KeepOutThink (PR #327 item 20, game 235
-- t=800-809): after a step-out of a listed area the bot is turned back at its edge while the area lasts.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/ground_aoe_rules")
end

T.test("ground aoe keep-out: turned back at the edge while walking in (game 235 t=808)", function()
	local R = rules()
	-- Bloodseeker's Shrapnel: `src=zone radius=475`, centre about -576,-398; the step put him 575 from it.
	T.ok(not R.KeepOut({ dist = 575, radius = 475 }), "at the step-out point: nothing")
	T.ok(not R.KeepOut({ dist = 560, lastDist = 560, radius = 475 }), "standing at the edge: nothing")
	T.ok(R.KeepOut({ dist = 560, lastDist = 575, radius = 475 }), "walking in at the edge: turned back")
	T.ok(not R.KeepOut({ dist = 560, lastDist = 545, radius = 475 }), "walking out: nothing")
	-- t=808: at -389,-468, about 200 from the centre (`gather-act act=wait why=spot spotDist=60`).
	T.ok(R.KeepOut({ dist = 200, radius = 475 }), "inside: out")
	T.ok(not R.KeepOut({ dist = 700, lastDist = 800, radius = 475 }), "past the edge band: the mode walks")
	T.eq(R.AREAS.modifier_sniper_shrapnel_slow.duration, 10, "Shrapnel duration 10.0 (game data 2026-12-11)")
	T.eq(R.AREAS.modifier_disruptor_static_storm.duration, 6, "Static Storm duration 6.0")
	T.eq(R.AREAS.modifier_crystal_maiden_freezing_field_slow.duration, 10, "Freezing Field AbilityChannelTime 10")
end)

T.test("ground aoe keep-out on the stub: inside a kept area the bot is walked out; a gone zone ends it", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_bloodseeker", time = 808 })
	local GroundAoe = require(GetScriptDirectory() .. "/lib/systems/ground_aoe")
	bot._loc = Vector(-389, -468, 0)
	bot._aoeArea = {
		modifier = "modifier_sniper_shrapnel_slow",
		ability = "sniper_shrapnel",
		x = -576,
		y = -398,
		radius = 475,
		untilAt = 815,
		zone = false,
		src = "zone",
		checkAt = 0,
		turns = 0,
	}
	T.ok(GroundAoe.KeepOutThink(bot, 808), "inside: turned back")
	T.eq(bot._aoeArea.turns, 1)
	-- The stub lists no avoidance zone: after three reads in a row (game 251: one read missed a live one) it is gone.
	bot._aoeArea.zone = true
	T.ok(GroundAoe.KeepOutThink(bot, 808.5), "one missed read: still turned back")
	T.ok(GroundAoe.KeepOutThink(bot, 808.7), "no new read yet")
	T.ok(GroundAoe.KeepOutThink(bot, 809), "two missed reads")
	T.ok(not GroundAoe.KeepOutThink(bot, 809.5), "three: the keep-out ends")
	T.eq(bot._aoeArea, nil)
	bot._aoeArea = { x = 0, y = 0, radius = 475, untilAt = 800, zone = false, checkAt = 0, turns = 0 }
	T.ok(not GroundAoe.KeepOutThink(bot, 808), "past the area's duration: over")
	T.eq(bot._aoeArea, nil)
end)
