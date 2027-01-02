-- bots/lib/systems/retreat_rules.lua: when an attacking bot is outnumbered enough to hard-retreat.
-- Arguments: allies, visible enemies, recently seen enemies, hp ratio, hit by a hero, we are stronger.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/retreat_rules")
end

-- Arguments: hp, creep hit, tower hit, can finish a hero, channeling, holding, creeps/tower still in reach,
-- teleporting, opts (secondsToDie, heroHit, releaseHp, towerNear, tpLeft).
T.test("creep-low: game 062 Weaver leaves the creep wave", function()
	local R = rules()
	-- t=1050: 13% HP, creeps hitting her, no enemy hero near.
	T.eq(R.CreepLowRetreat(0.13, true, false, false, false, false, true), true, "Weaver 13%, creep hit")
	-- A tower alone counts too.
	T.eq(R.CreepLowRetreat(0.20, false, true, false, false, false, true), true, "20%, tower hit")
end)

T.test("creep-low: stays when it should", function()
	local R = rules()
	-- Not hit by creeps or a tower: other rules decide.
	T.eq(R.CreepLowRetreat(0.10, false, false, false, false, false, true), false, "10%, not hit")
	-- Healthy enough: 30% (the rule starts under 25%).
	T.eq(R.CreepLowRetreat(0.30, true, false, false, false, false, true), false, "30%, creep hit")
	-- A hero in reach dies to the next hit: finish it.
	T.eq(R.CreepLowRetreat(0.15, true, false, true, false, false, true), false, "15%, kill to finish")
	-- Channeling (a TP home): don't cancel it.
	T.eq(R.CreepLowRetreat(0.15, true, false, false, true, false, true), false, "15%, channeling")
end)

T.test("creep-low: hold after it fired", function()
	local R = rules()
	-- Stepped away: the creep hit flag lapsed, creeps still in reach, 28%: keep retreating.
	T.eq(R.CreepLowRetreat(0.28, false, false, false, false, true, true), true, "held at 28%, creeps near")
	-- Out of creep reach: keep the rest of the window (game 064, push walked Death Prophet back in), don't renew it.
	local fire, renew = R.CreepLowRetreat(0.28, false, false, false, false, true, false)
	T.eq(fire, true, "held, nothing in reach: rest of the window")
	T.eq(renew, false, "held, nothing in reach: window not renewed")
	local _, renewNear = R.CreepLowRetreat(0.28, false, false, false, false, true, true)
	T.eq(renewNear, true, "held, creeps near: window renewed")
	-- Window over (holding false) and nothing hitting: let go.
	T.eq(R.CreepLowRetreat(0.28, false, false, false, false, false, false), false, "window over")
	-- Healed past the release line (35%): let go.
	T.eq(R.CreepLowRetreat(0.40, true, false, false, false, true, true), false, "held, healed to 40%")
end)

T.test("creep-low: a TP home keeps retreat up (game 064, Death Prophet 42:05)", function()
	local R = rules()
	-- t=2525: 24% HP, the rule fired at t=2524 (holding), TP channel started, tower still near: keep, renew.
	local fire, renew = R.CreepLowRetreat(0.24, false, true, false, true, true, true, true)
	T.eq(fire, true, "TP channel while held: keep retreat")
	T.eq(renew, true, "TP channel while held: renew the window")
	-- The same channel with no hold (the rule never fired): other rules decide.
	T.eq(R.CreepLowRetreat(0.24, false, true, false, true, false, true, true), false, "TP, rule not fired")
	-- A channel that is not a TP (a channelled spell): drop the rule, as before.
	T.eq(R.CreepLowRetreat(0.24, true, false, false, true, true, true, false), false, "other channel")
end)

-- Game 099 (#294, #12, #159): the creep-low rule on the HP loss rate, the TP drop, the healthy outnumbered leave.
T.test("hp loss rate: seconds to die from the samples", function()
	local R = rules()
	local samples = R.HpSample(nil, 100.0, 1000)
	T.eq(R.SecondsToDie(samples, 100.0, 1000), nil, "one sample: no rate")
	-- 1000 -> 800 HP in 1s: 200 per second, 4s to live.
	for i = 1, 5 do
		samples = R.HpSample(samples, 100.0 + i * 0.2, 1000 - i * 40)
	end
	T.near(R.SecondsToDie(samples, 101.0, 800), 4.0, 0.01, "200 HP/s at 800 HP")
	-- No loss (regen, a heal): no rate.
	T.eq(R.SecondsToDie(samples, 101.0, 1000), nil, "no loss")
	-- Kept for 2s: older samples go.
	for i = 1, 20 do
		samples = R.HpSample(samples, 101.0 + i * 0.2, 800)
	end
	T.ok(105.0 - samples[1].t <= R.HP_RATE_WINDOW + 1e-6, "window trimmed")
	-- A gap (dead, not thinking): the old samples go, no rate from them.
	samples = R.HpSample(samples, 130.0, 300)
	T.eq(#samples, 1, "gap leaves the new sample only")
	T.eq(R.SecondsToDie(samples, 130.0, 300), nil, "gap: no rate")
end)

T.test("creep-low: starts on the loss rate (game 099, 32:37 Dark Willow on the bottom T3 wave)", function()
	local R = rules()
	-- Max HP taken as 1600 (estimate): t=1955 at 47%, t=1957 at 30%, 9 creeps, no enemy hero. Old rule: 30% is over
	-- the 25% line, no retreat; she died at t=1958.
	local samples = R.HpSample(nil, 1955.0, 752)
	samples = R.HpSample(samples, 1956.0, 616)
	local ttd = R.SecondsToDie(samples, 1957.0, 480)
	T.ok(ttd ~= nil and ttd < R.CREEP_LOW_DIE_SECONDS, "about 3.5s to live: " .. tostring(ttd))
	local fire, renew, why =
		R.CreepLowRetreat(0.30, true, false, false, false, false, true, false, { secondsToDie = ttd })
	T.eq(fire, true, "fires at 30%")
	T.eq(renew, true, "window starts")
	T.eq(why, "fast", "why=fast")
	-- A slow wave (game 062 Weaver, ~8s to live at 25%) does not start it above 25%.
	T.eq(R.CreepLowRetreat(0.40, true, false, false, false, false, true, false, { secondsToDie = 12 }), false, "slow")
	-- An enemy hero hit it too: the hero rules decide, not the rate.
	T.eq(
		R.CreepLowRetreat(0.40, true, false, false, false, false, true, false, { secondsToDie = 2, heroHit = true }),
		false,
		"hero hit: no rate start"
	)
	-- The 25% floor stays, hero hit or not.
	T.eq(R.CreepLowRetreat(0.20, true, false, false, false, false, true, false, { heroHit = true }), true, "floor")
	-- A kill to finish still comes first.
	T.eq(R.CreepLowRetreat(0.40, true, false, true, false, false, true, false, { secondsToDie = 2 }), false, "finish")
end)

T.test("creep-low: a hold that started on the rate keeps above 35%", function()
	local R = rules()
	-- Started at 45%: holds until 55% (or the window ends), not 35%.
	local release = R.CreepLowReleaseHp(0.45)
	T.near(release, 0.55, 1e-9, "release 10% above the start")
	T.eq(R.CreepLowRetreat(0.45, false, false, false, false, true, true, false, { releaseHp = release }), true, "held")
	-- Never above 60%; never under 35%.
	T.near(R.CreepLowReleaseHp(0.58), 0.6, 1e-9, "capped at 60%")
	T.near(R.CreepLowReleaseHp(0.10), 0.35, 1e-9, "35% floor")
	-- Without a release line (a 25% start) it lets go at 35% as before.
	T.eq(R.CreepLowRetreat(0.40, true, false, false, false, true, true, false, {}), false, "old release")
end)

T.test("creep-low: a TP that a tower or the creeps end is dropped (game 099, 23:16 Dark Willow)", function()
	local R = rules()
	-- t=1396: 13% HP, 4 creeps, tower=true, holding, TP channel: it was kept and she died at t=1397.
	local fire, renew, why = R.CreepLowRetreat(0.13, true, true, false, true, true, true, true, { tpLeft = 2.5 })
	T.eq(fire, true, "retreat stays up")
	T.eq(renew, true, "window renewed")
	T.eq(why, "tp-drop-tower", "dropped: tower")
	-- Tower within 900 but not hit yet counts too (the log's tower=).
	why = select(
		3,
		R.CreepLowRetreat(0.13, true, false, false, true, true, true, true, { towerNear = true, tpLeft = 2.5 })
	)
	T.eq(why, "tp-drop-tower", "tower near")
	-- No tower, but the creeps kill it before the channel ends.
	why = select(
		3,
		R.CreepLowRetreat(0.13, true, false, false, true, true, true, true, { secondsToDie = 1.5, tpLeft = 2.5 })
	)
	T.eq(why, "tp-drop-dies", "dies before it lands")
	-- No tower and time to spare: keep the TP (game 064 Clinkz 20:32 went through).
	why = select(
		3,
		R.CreepLowRetreat(0.20, true, false, false, true, true, true, true, { secondsToDie = 8, tpLeft = 2.5 })
	)
	T.eq(why, "tp-keep", "safe TP kept")
	why = select(3, R.CreepLowRetreat(0.20, true, false, false, true, true, true, true, { tpLeft = 1.0 }))
	T.eq(why, "tp-keep", "no loss: kept")
	-- The same check before a TP starts (no time left given: a full 3s channel).
	T.eq(R.TpBreak(false, 3.2, nil), "dies", "3.2s to live < 3s channel + 0.5")
	T.eq(R.TpBreak(false, 4.0, nil), nil, "4s to live: TP fine")
	T.eq(R.TpBreak(true, nil, nil), "tower", "tower")
	-- The retreat file breaks the channel with an order and keeps the TP rule off.
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, "bot:Action_MoveToLocation(Fu.GetTeamFountain())", 1, true) ~= nil, "move order")
	T.ok(string.find(src, "bot._noTpUntil = math.max(", 1, true) ~= nil, "TP rule off")
end)

T.test("creep-low: a TP drop is kept for the channel (game 100, death_prophet t=2558)", function()
	local R = rules()
	-- t=2558 tp-drop why=dies; t=2559 the loss rate read 2.6s with 1.9s left (2.4 with the margin): kept before.
	local why = select(
		3,
		R.CreepLowRetreat(0.15, true, false, false, true, true, true, true, { secondsToDie = 2.6, tpLeft = 1.9 })
	)
	T.eq(why, "tp-keep", "re-decided: kept (the old behaviour)")
	why = select(
		3,
		R.CreepLowRetreat(
			0.15,
			true,
			false,
			false,
			true,
			true,
			true,
			true,
			{ secondsToDie = 2.6, tpLeft = 1.9, tpDropWhy = "dies" }
		)
	)
	T.eq(why, "tp-drop-dies", "an earlier drop stays")
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, "tp-drop-result channelEnded=", 1, true) ~= nil, "result line")
end)

T.test("creep-low: starts on a steady creep chip under 50% (game 100, 4:00-4:26 Dark Willow)", function()
	local R = rules()
	-- 98% -> 25% in 25s, about 3% per second.
	local stamp, seconds, lost = R.CreepLossTrack(nil, 250, true, false, 0.62)
	T.eq(seconds, 0, "window starts")
	for i = 1, 30 do
		stamp, seconds, lost = R.CreepLossTrack(stamp, 250 + i * 0.2, true, false, 0.62 - i * 0.006)
	end
	T.near(seconds, 6, 1e-6, "6s of creep hits")
	T.near(lost, 0.18, 1e-6, "18% lost")
	local fire, renew, why = R.CreepLowRetreat(
		0.44,
		true,
		false,
		false,
		false,
		false,
		true,
		false,
		{ secondsToDie = 14, chipSeconds = seconds, chipLost = lost }
	)
	T.eq(fire, true, "fires at 44%")
	T.eq(renew, true)
	T.eq(why, "chip", "why=chip")
	-- Over 50%, too short, too little lost, or a hero hit: no chip start.
	local function chip(hp, secs, lostHp, heroHit)
		return (
			R.CreepLowRetreat(
				hp,
				true,
				false,
				false,
				false,
				false,
				true,
				false,
				{ secondsToDie = 14, chipSeconds = secs, chipLost = lostHp, heroHit = heroHit }
			)
		)
	end
	T.eq(chip(0.55, 6, 0.18), false, "55%: no")
	T.eq(chip(0.44, 4, 0.18), false, "4s: no")
	T.eq(chip(0.44, 6, 0.05), false, "5% lost: no")
	T.eq(chip(0.44, 6, 0.18, true), false, "hero hit: no")
	-- The window: a hero hit or no creep hit ends it, a gap or a heal restarts it.
	T.eq((R.CreepLossTrack(stamp, 256.2, true, true, 0.4)), nil, "hero hit")
	T.eq((R.CreepLossTrack(stamp, 256.2, false, false, 0.4)), nil, "no creep hit")
	stamp = { t = 250, hp = 0.6, seen = 255 }
	T.eq(select(2, R.CreepLossTrack(stamp, 257, true, false, 0.4)), 0, "gap: restart")
	stamp = { t = 250, hp = 0.6, seen = 255 }
	T.eq(select(2, R.CreepLossTrack(stamp, 255.2, true, false, 0.7)), 0, "healed over the start: restart")
end)

T.test("hard retreat: outnumbered leaves over attack unless a kill is in reach (game 099, 34:01)", function()
	local R = rules()
	-- The attack mode reads 0.95: the leave must beat it.
	T.ok(R.OUTNUMBERED_LEAVE_DESIRE > 0.95, "above attack")
	-- Templar Assassin t=2041: 1580 HP, the enemy estimate 2591 over 1.3s (finish-denied line), so ~0.8s to die;
	-- her target Dark Willow at ~60% (~900 HP, estimate) to her and one ally: well over 0.8s. Leave.
	local leave, why = R.OutnumberedLeave(2.2, 0.8)
	T.eq(leave, true, "TA t=2041 leaves")
	T.eq(why, "dies-first", "why=dies-first")
	-- No hero target in reach: leave.
	leave, why = R.OutnumberedLeave(nil, 6)
	T.eq(leave, true, "no target")
	T.eq(why, "no-target", "why=no-target")
	-- The kill takes too long even if the bot would live: leave.
	leave, why = R.OutnumberedLeave(4, 10)
	T.eq(leave, true, "slow kill")
	T.eq(why, "slow-kill", "why=slow-kill")
	-- A kill in reach before the bot dies: stay (the old 0.70, under attack).
	leave, why = R.OutnumberedLeave(1.0, 5)
	T.eq(leave, false, "kill in reach")
	T.eq(why, "kill-in-reach", "why=kill-in-reach")
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, "return RetreatRules.OUTNUMBERED_LEAVE_DESIRE, 201", 1, true) ~= nil, "leave returns 0.98")
end)

T.test("outnumbered: no kill-in-reach stay deep in their side (game 216 fix, t=2751)", function()
	local R = rules()
	-- Templar Assassin by the Radiant T4: allies=1 visible=3 toKill=0.9 toDie=2.4, dead 2 s later.
	local deep = { enemyHalf = true, inBase = true, visible = 3, allies = 1 }
	local leave, why = R.OutnumberedLeave(0.9, 2.4, deep)
	T.eq(leave, true, "TA t=2751 leaves")
	T.eq(why, "deep-base")
	-- In their half outside the base: the stay needs toKill under half of toDie.
	deep.inBase = false
	leave, why = R.OutnumberedLeave(0.9, 2.4, deep)
	T.eq(leave, false, "0.9 under 1.2: stays")
	T.eq(why, "kill-in-reach")
	leave, why = R.OutnumberedLeave(1.3, 2.4, deep)
	T.eq(leave, true, "1.3 over 1.2: leaves")
	T.eq(why, "deep-slow")
	-- Only two more of them than us; one more stays.
	deep.inBase, deep.visible = true, 2
	T.eq((R.OutnumberedLeave(0.9, 2.4, deep)), false, "visible 2 against 1: the old rule")
	-- Our half: the old rule.
	T.eq((R.OutnumberedLeave(1.3, 2.4, { enemyHalf = false, inBase = false, visible = 3, allies = 1 })), false)
	-- No deep read: the old rule.
	T.eq((R.OutnumberedLeave(0.9, 2.4)), false)
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(
		string.find(src, "RetreatRules.OutnumberedLeave(toKill, toDie, deep)", 1, true) ~= nil,
		"the retreat passes deep"
	)
end)

T.test("outnumbered: a low target in their half is finished, not left (live game 236, 11:20)", function()
	local R = rules()
	-- Bloodseeker on a ruptured Windranger at 13%: allies=1 visible=3 toKill=1.5 toDie=1.9 in their half.
	local deep = { enemyHalf = true, inBase = false, visible = 3, allies = 1, targetHp = 0.13 }
	local leave, why = R.OutnumberedLeave(1.5, 1.9, deep)
	T.eq(leave, false, "finish the 13% target")
	T.eq(why, "kill-in-reach")
	-- A healthy target: the deep-slow bar still holds.
	deep.targetHp = 0.5
	leave, why = R.OutnumberedLeave(1.5, 1.9, deep)
	T.eq(leave, true)
	T.eq(why, "deep-slow")
	-- Inside their base: no finish exception.
	deep.inBase, deep.targetHp = true, 0.1
	T.eq(select(2, R.OutnumberedLeave(0.9, 2.4, deep)), "deep-base")
	-- The bot dies first: leaves whatever the target's HP.
	deep.inBase = false
	T.eq(select(2, R.OutnumberedLeave(2.0, 1.9, deep)), "dies-first")
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(
		string.find(src, "targetHp = toKill ~= nil and Fu.GetHP(target) or nil", 1, true) ~= nil,
		"the retreat passes it"
	)
	T.ok(string.find(src, "why=%s rule=%s", 1, true) ~= nil, "the line names the leave rule")
end)

T.test("outnumbered: a sure kill inside their base stays (headless game 286, #330 item 93)", function()
	local R = rules()
	-- Bloodseeker by the Radiant T4, allies=1 visible=3: Magnus t=4060 (0.7 / 6.3) and Io t=4362 (0.7 / 6.2) died 0-1 s
	-- after he left.
	local deep = { enemyHalf = true, inBase = true, visible = 3, allies = 1 }
	local leave, why = R.OutnumberedLeave(0.7, 6.3, deep)
	T.eq(leave, false, "Magnus t=4060 stays")
	T.eq(why, "sure-kill")
	leave, why = R.OutnumberedLeave(0.7, 6.2, deep)
	T.eq(leave, false, "Io t=4362 stays")
	T.eq(why, "sure-kill")
	-- Templar Assassin's 0.9 / 2.4 (game 216): 0.9 is over a quarter of 2.4, still leaves.
	T.eq(select(2, R.OutnumberedLeave(0.9, 2.4, deep)), "deep-base", "TA t=2751 leaves")
	-- Over 1 s to kill: leaves however long the bot lives.
	T.eq(select(2, R.OutnumberedLeave(1.2, 10, deep)), "deep-base", "1.2 s is not sure")
	-- Exactly a quarter is not under it.
	T.eq(select(2, R.OutnumberedLeave(1.0, 4.0, deep)), "deep-base", "1.0 / 4.0 leaves")
	T.eq(select(2, R.OutnumberedLeave(1.0, 4.1, deep)), "sure-kill", "1.0 / 4.1 stays")
	-- HP plays no part: a 5% target at 1.5 s still leaves.
	deep.targetHp = 0.05
	T.eq(select(2, R.OutnumberedLeave(1.5, 10, deep)), "deep-base", "low HP alone is no stay")
	-- No toDie read: no sure kill.
	T.eq(select(2, R.OutnumberedLeave(0.5, nil, deep)), "deep-base", "no toDie")
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, 'if leaveWhy == "sure-kill" then', 1, true) ~= nil, "the retreat opens the stay")
	T.ok(string.find(src, "Retreat.DeepStaySettle(now)", 1, true) ~= nil, "GetDesire settles it")
end)

T.test("deep-base stay result: kill / died / neither after 6 s (#330 item 93)", function()
	local R = rules()
	-- The target dies 0.8 s in and the bot lives: kill, reported only at 6 s.
	local stay = { at = 4060 }
	T.eq(R.DeepStayResult(stay, 4060.8, true, false), nil, "not before 6 s")
	T.near(stay.killAt - stay.at, 0.8, 1e-6, "killIn")
	T.eq(R.DeepStayResult(stay, 4066, true, false), "kill")
	-- A trade: the kill wins, the death is kept.
	stay = { at = 100 }
	R.DeepStayResult(stay, 100.5, true, false)
	R.DeepStayResult(stay, 102, false, false)
	T.eq(R.DeepStayResult(stay, 106, false, false), "kill")
	T.near(stay.diedAt - stay.at, 2, 1e-6, "diedIn kept")
	-- The bot dies with no kill.
	stay = { at = 100 }
	R.DeepStayResult(stay, 103, false, true)
	T.eq(R.DeepStayResult(stay, 106, false, true), "died")
	-- Neither; an unknown target (nil) is no kill.
	stay = { at = 100 }
	T.eq(R.DeepStayResult(stay, 106, true, nil), "neither")
end)

T.test("bloodseeker: a solo Rupture on a target running from him", function()
	local src = T.read("bots/heroes/hero_bloodseeker.lua")
	T.ok(string.find(src, "local fleeing = Fu.IsChasingTarget(bot, botTarget)", 1, true) ~= nil)
	T.ok(string.find(src, "(Fu.GetHP(botTarget) < 0.5 or fleeing)", 1, true) ~= nil)
end)

T.test("finish exemption: no finish when the bot dies first (game 064, Alchemist 22:23)", function()
	local R = rules()
	-- t=1343: 18% HP, 5 enemy heroes hitting him: no exemption, whatever the damage estimate says.
	T.eq(R.DiesBeforeFinish(0.18, 400, 5, 0), true, "18%, 5 heroes on him")
	T.eq(select(2, R.DiesBeforeFinish(0.18, 400, 5, 0)), "low-hp", "why=low-hp")
	-- One hero on him at 18% with a small estimate: the finish can go ahead.
	T.eq(R.DiesBeforeFinish(0.18, 400, 1, 150), false, "18%, one hero, 150 incoming")
	-- Healthier, but the heroes on him deal more than his HP before his hit lands: no exemption.
	T.eq(R.DiesBeforeFinish(0.40, 900, 2, 950), true, "40%, 950 incoming vs 900 HP")
	T.eq(select(2, R.DiesBeforeFinish(0.40, 900, 2, 950)), "burst", "why=burst")
	-- Nobody hitting him: finish it.
	T.eq(R.DiesBeforeFinish(0.10, 200, 0, 0), false, "10%, nobody hitting")
	-- The retreat file uses the target-only check, not Fu.ShouldFinishCommittedKill, for both exemptions.
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, 'local freeKill = FinishKillExempt("hard-retreat")', 1, true) ~= nil, "hard retreat")
	T.ok(string.find(src, 'FinishKillExempt("creep-low")', 1, true) ~= nil, "creep-low")
end)

T.test("creep-low: Roshan counts as a creep (game 063, Earth Spirit and Alchemist died in Roshan mode)", function()
	local R = rules()
	-- Alchemist t=2755: 18% HP, Roshan hitting him (a creep hit), out of the exemption now.
	T.eq(R.CreepLowRetreat(0.18, true, false, false, false, false, true), true, "Roshan hit at 18%")
	-- Held near the pit (the caller passes "within 2500 of the pit" as in reach): Roshan mode can't call him back.
	T.eq(R.CreepLowRetreat(0.20, false, false, false, false, true, true), true, "held near the pit at 20%")
	-- The retreat file runs the rule inside the Roshan / Tormentor exemption, before its NONE (tag 232).
	local src = T.read("bots/mode_retreat_generic.lua")
	local ruleAt = string.find(src, "CreepLowDesire(true)", 1, true)
	local exemptAt = string.find(src, "RetreatTag(232, BOT_MODE_DESIRE_NONE)", 1, true)
	T.ok(ruleAt ~= nil and exemptAt ~= nil and ruleAt < exemptAt, "creep-low before the Roshan exemption")
end)

-- #375: a TP home under Shallow Grave / False Promise. Live game 7132d75, 69:44: Dazzle graved himself at t=4184
-- (6s buff), at t=4185 ttd=1.2 hp=0.32 and the TP was refused (`tp-skip why=dies`); it went out at t=4189 and he died.
T.test("grave tp: Dazzle 69:44 TPs at once, not with 2s left (#375)", function()
	local R = rules()
	-- Noted on the cast: t=4184 + 6s; the modifier unread (0) or reading 5.1s at t=4185.
	local graveUntil = 4184 + 6
	T.near(R.SaveBuffLeft(4185, graveUntil, 0), 5, 1e-9, "own note alone")
	T.near(R.SaveBuffLeft(4185, graveUntil, 5.1), 5, 1e-9, "both: the smaller")
	T.near(R.SaveBuffLeft(4185, nil, 4.4), 4.4, 1e-9, "ally-cast grave: the modifier")
	T.near(R.SaveBuffLeft(4185, 4180, 0), 0, 1e-9, "a stale note and no modifier time")
	-- Self-graved (last-will self-cast). t=4185: 5s left covers the 3s channel + 0.5s; ttd 1.2 <= 5: TP now.
	local tp, why = R.GraveTp(R.SaveBuffLeft(4185, graveUntil, 0), 3.0, 1.2, 0.32, 11860, false, true, false)
	T.eq(tp, true, "TP at t=4185")
	T.eq(why, "dies", "why at t=4185")
	-- t=4188: 2s left: the channel would outlast the grave.
	tp, why = R.GraveTp(R.SaveBuffLeft(4188, graveUntil, 0), 3.0, 1.2, 0.32, 11860, false, true, false)
	T.eq(tp, false, "no TP with 2s left")
	T.eq(why, "grave-short", "why with 2s left")
	-- At the 1 HP floor the loss rate reads 0: low HP still sends him home.
	T.eq(R.GraveTp(4.0, 3.0, math.huge, 0.0, 11860, false, true, false), true, "at the floor")
	-- A disable or being home stops it; no buff gives no answer.
	T.eq(select(2, R.GraveTp(5, 3.0, 1.2, 0.32, 11860, true, true, false)), "grave-disabled", "stunned")
	T.eq(select(2, R.GraveTp(5, 3.0, 1.2, 0.32, 1500, false, true, false)), "grave-home", "next to the fountain")
	T.eq(select(2, R.GraveTp(5, 3.0, math.huge, 0.9, 11860, false, true, false)), "grave-safe", "healthy, not hit")
	T.eq(select(2, R.GraveTp(0, 3.0, 1.2, 0.32, 11860, false, true, false)), nil, "no buff")
	-- The grave TP wraps every other TP wrapper (so the HP-loss death check never sees it), inside the throttle.
	local src = T.read("bots/ability_item_usage_generic.lua")
	local graveAt = string.find(src, "pcall(Usage.GraveTp, item)", 1, true)
	local noTpAt = string.find(src, "local tpRuleNoTp =", 1, true)
	local throttleAt = string.find(src, "-- TP rule throttle (#52", 1, true)
	T.ok(graveAt ~= nil and noTpAt ~= nil and throttleAt ~= nil, "wrappers found")
	T.ok(noTpAt < graveAt and graveAt < throttleAt, "grave TP outside the other wrappers, inside the throttle")
end)

-- Maintainer, 2026-12-13: "huskar that is committing and being graved is the good combo. huskar can't die when
-- passive bonus is max". Only a self-cast save or a hero already retreating when the buff landed TPs home.
T.test("grave tp: an ally's grave keeps a fighting hero in, a retreating one goes home (#375)", function()
	local R = rules()
	-- Huskar in attack mode (Life Break commit, retreat desire low), Dazzle graves him at t=1000: 20% HP, losing HP.
	local leaving = R.RetreatingAtLanding(false, 1000, nil)
	T.eq(leaving, false, "Huskar was not retreating")
	local tp, why = R.GraveTp(4.5, 3.0, 0.8, 0.20, 9000, false, false, leaving)
	T.eq(tp, false, "no TP for the committed Huskar")
	T.eq(why, "grave-fight", "why for Huskar")
	-- A retreat desire of 0.95 two seconds before the landing is too old.
	T.eq(R.RetreatingAtLanding(false, 1000, 998), false, "retreat 2s before")
	-- An ally graved while it was retreating (retreat desire 0.95 at t=999.5, retreat mode active): TP.
	T.eq(R.RetreatingAtLanding(false, 1000, 999.5), true, "retreat desire 0.5s before")
	leaving = R.RetreatingAtLanding(true, 1000, nil)
	T.eq(leaving, true, "retreat mode active")
	tp, why = R.GraveTp(4.5, 3.0, 0.8, 0.20, 9000, false, false, leaving)
	T.eq(tp, true, "TP for the retreating ally")
	T.eq(why, "dies", "why for the retreating ally")
	-- The snapshot is taken at the landing from the final retreat desire (mode_retreat_generic.lua).
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, "Fu.NoteSaveLanding, bot, desire", 1, true) ~= nil, "retreat notes the landing")
end)

-- #375 (game 120 review): retreat let go under every grave with more than 3s left. Game 256 t=3230-3235: Dazzle graved
-- himself at 26% HP and stood in Valve's evasive mode at -2797,-3548 until the 5s grave ended and he died.
T.test("grave retreat: a hero leaving under its grave keeps retreat, a fighter loses it (#375)", function()
	local R = rules()
	-- Dazzle's own grave (5s, self-cast note running), no TP: retreat stays on and walks him home.
	local off, why = R.SaveBuffRetreatOff(4.6, false, true, false)
	T.eq(off, false, "self-graved Dazzle keeps retreat")
	T.eq(why, "leave", "why for the self-cast")
	-- An ally graved while retreating: the same.
	off, why = R.SaveBuffRetreatOff(4.0, false, false, true)
	T.eq(off, false, "retreating ally keeps retreat")
	T.eq(why, "leave", "why for the retreating ally")
	-- Huskar committing under an ally's grave (maintainer, 2026-12-13): retreat lets go, he fights on.
	off, why = R.SaveBuffRetreatOff(4.0, false, false, false)
	T.eq(off, true, "committed Huskar fights")
	T.eq(why, "fight", "why for Huskar")
	-- The grave TP's channel keeps retreat up whoever cast it.
	T.eq(select(2, R.SaveBuffRetreatOff(4.0, true, false, false)), "tp", "TP channel")
	-- 3s or less left, or no buff: the usual retreat decides.
	T.eq(select(2, R.SaveBuffRetreatOff(3.0, false, false, false)), nil, "3s left")
	T.eq(select(2, R.SaveBuffRetreatOff(0, false, false, false)), nil, "no buff")
	T.eq(R.SaveBuffRetreatOff(0, false, false, false), false, "no buff: not off")
	-- The retreat gate asks the rule.
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, "or Retreat.SaveBuffOff()", 1, true) ~= nil, "retreat's early NONE asks SaveBuffOff")
	T.ok(string.find(src, "RetreatRules.SaveBuffRetreatOff(", 1, true) ~= nil, "SaveBuffOff uses the rule")
end)

-- #375, games 319/320 (build ad5ef20): on the think a grave landed, SaveBuffOff read bot._saveLanding before the note
-- at the end of retreat's desire took it, so a retreating hero got `keep=off why=fight leaving=false` (retreat 0) and
-- only 0.2-0.4 s later `keep=on why=leave leaving=true`. Game 320 t=1805: beastmaster `[SHy-AOE] ...
-- mode=evasive_maneuvers` in that gap; t=2241: `defend_tower_bot:0.06@2241(retreat-left:d=0.00)`.
T.test("grave retreat: the landing think already reads the landing (#375, games 319/320)", function()
	T.stub.reset({ hero = "npc_dota_hero_beastmaster", time = 1805 })
	local bot = GetBot()
	local ok, err = T.stub.load("mode_retreat_generic")
	T.ok(ok, tostring(err))
	if not ok then
		return
	end
	-- Retreating (the active mode) when an ally's grave lands: 4.5 s left, not self-cast, no TP.
	local graveLeft = 4.5
	bot.GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	bot.HasModifier = function(_, name)
		return name == "modifier_dazzle_shallow_grave"
	end
	bot.NumModifiers = function()
		return 1
	end
	bot.GetModifierName = function(_, i)
		return i == 0 and "modifier_dazzle_shallow_grave" or ""
	end
	bot.GetModifierRemainingDuration = function(_, i)
		return i == 0 and graveLeft or 0
	end
	T.eq(bot._saveLanding, nil, "no note before the landing think")
	GetDesire()
	local lines = {}
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "grave-retreat keep=", 1, true) ~= nil then
			lines[#lines + 1] = line
		end
	end
	T.eq(#lines, 1, "one grave-retreat line on the landing think")
	T.ok(
		lines[1] ~= nil and string.find(lines[1], "keep=on why=leave", 1, true) ~= nil,
		"the landing think keeps retreat: " .. tostring(lines[1])
	)
	T.ok(lines[1] ~= nil and string.find(lines[1], "leaving=true", 1, true) ~= nil, "leaving on the landing think")
	T.ok(lines[1] ~= nil and string.find(lines[1], "was=nil", 1, true) ~= nil, "the grave's first line")
	T.ok(bot._saveLanding ~= nil and bot._saveLanding.at == 1805, "the note is taken on the landing think")
	T.eq(bot._saveLanding and bot._saveLanding.leaving, true, "noted as leaving")
	-- The next think keeps the same note (no second line: why did not change).
	T.stub.time, graveLeft = 1805.3, 4.2
	GetDesire()
	local count = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "grave-retreat keep=", 1, true) ~= nil then
			count = count + 1
		end
	end
	T.eq(count, 1, "no flip on the next think")
	T.eq(bot._saveLanding.at, 1805, "the landing note is kept")
	-- Both readers ask Fu.SaveLandingLeaving; nobody reads the note's field before it exists.
	for _, file in ipairs({ "bots/mode_retreat_generic.lua", "bots/ability_item_usage_generic.lua" }) do
		local src = T.read(file)
		T.ok(string.find(src, "Fu.SaveLandingLeaving(bot)", 1, true) ~= nil, file .. " asks SaveLandingLeaving")
		T.ok(string.find(src, "_saveLanding.leaving", 1, true) == nil, file .. " reads no raw note")
	end
end)

T.test(
	"hard retreat: a clear take stays against light others (maintainer, 2026-12-27; live game bebd18b t=1768)",
	function()
		local R = rules()
		T.ok(R.ClearTake(2.1, 15.4), "Terrorblade on Dazzle")
		T.ok(R.ClearTake(3, 9), "the edges")
		T.ok(not R.ClearTake(3.1, 30), "over 3 s")
		T.ok(not R.ClearTake(2, 5.9), "under 3 times")
		T.ok(not R.ClearTake(nil, 10), "no kill read")
		T.ok(not R.ClearTake(-1, 10), "a bad read")
		-- Terrorblade at 55%, alone: the head count said hard retreat (pressure 3).
		T.eq(R.HardRetreatOutnumbered(1, 2, 3, 0.55, true, false), true, "by heads")
		-- Dazzle the target; Earthshaker 0.77 and Naga 0.09 the others (0.86): stay.
		local stay, why = R.ClearTakeStays(2.1, 7.5, 0.86, 1)
		T.eq(stay, true, "0.86 against one of ours")
		T.eq(why, "clear-take")
		-- Naga unread: 1.77, a full hero more: leave.
		T.eq(select(2, R.ClearTakeStays(2.1, 7.5, 1.77, 1)), "heavy")
		-- One full other against a lone bot: leave; with an ally: stay.
		T.eq(select(2, R.ClearTakeStays(2.1, 7.5, 1, 1)), "heavy")
		T.eq((R.ClearTakeStays(2.1, 7.5, 1, 2)), true, "two of ours")
		-- 1 against 3 low ones (the decision's case): target plus two at 30%.
		T.eq((R.ClearTakeStays(1.5, 6, 0.6, 1)), true, "triple kill")
		-- The kill is not clear: leave.
		T.eq(select(2, R.ClearTakeStays(4, 30, 0.2, 1)), "slow-kill")
		T.eq(select(2, R.ClearTakeStays(2, 5, 0.2, 1)), "slow-kill", "they kill the bot too fast")
		T.eq(select(2, R.ClearTakeStays(nil, 5, 0.2, 1)), "no-target")
		T.eq(select(2, R.ClearTakeStays(2, 15, nil, 1)), "heavy", "no weight read")
		local src = T.read("bots/mode_retreat_generic.lua")
		T.ok(string.find(src, "hard-retreat-clear stay=%s why=%s", 1, true) ~= nil, "logged")
		T.ok(
			string.find(
				src,
				"RetreatRules.ClearTakeStays(clearToKill, clearToDie, othersWeight, alliesNearby)",
				1,
				true
			) ~= nil
		)
	end
)

T.test("pit leave: only for a bot in a Roshan fight (game 065, tag 217)", function()
	local R = rules()
	-- Clinkz t=126 / Dark Willow t=398: low in a lane near the pit, never in the Roshan fight: other rules decide.
	local applies, why = R.RoshanLeaveApplies(true, true, 999, false)
	T.eq(applies, false, "lane bot near the pit")
	T.eq(why, "not-in-fight", "lane bot near the pit: why")
	-- Primal Beast t=2609: hit Roshan a second before, but Roshan just died: no pit leave, creep-low keeps its 0.98.
	applies, why = R.RoshanLeaveApplies(true, false, 1, false)
	T.eq(applies, false, "Roshan dead")
	T.eq(why, "rosh-dead", "Roshan dead: why")
	-- In the fight (hit by Roshan 1s ago), or already sent out and not healed yet: leave.
	T.eq(R.RoshanLeaveApplies(true, true, 1, false), true, "in the fight")
	T.eq(R.RoshanLeaveApplies(true, true, 30, true), true, "sent out, still under 60%")
	-- Far from the pit: never.
	T.eq(R.RoshanLeaveApplies(false, true, 0, true), false, "far from the pit")
	-- The retreat file asks the creep-low rule first inside the pit leave (0.98 is not cut to 0.70).
	local src = T.read("bots/mode_retreat_generic.lua")
	local creepAt = string.find(src, "local roshanLow = CreepLowDesire(true)", 1, true)
	local tagAt = string.find(src, "RetreatTag(217, leaveDesire)", 1, true)
	T.ok(creepAt ~= nil and tagAt ~= nil and creepAt < tagAt, "creep-low before the pit-leave return")
end)

-- Game 103 fix (#330): the Aegis carrier is not walked out by the creep / tower low retreat.
T.test("creep-low: the Aegis carrier stays above 15% (game 103, Death Prophet 35:12-35:18)", function()
	local R = rules()
	T.eq(R.AegisStay(true, 0.40), true, "Death Prophet with the Aegis under our T4's hits")
	T.eq(R.AegisStay(true, 0.16), true, "just above the line")
	T.eq(R.AegisStay(true, 0.15), false, "at 15%: the retreat decides")
	T.eq(R.AegisStay(false, 0.40), false, "no Aegis")
	T.eq(R.AegisStay(nil, 0.40), false, "unknown")
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, "aegis-stay why=creep-low hp=%.2f", 1, true) ~= nil, "logged")
	-- Checked before the creep-low rule decides.
	local stayAt = string.find(src, "RetreatRules.AegisStay(Fu.IsHaveAegis(bot), Fu.GetHP(bot))", 1, true)
	local ruleAt = string.find(src, "RetreatRules.CreepLowRetreat(", 1, true)
	T.ok(stayAt ~= nil and ruleAt ~= nil and stayAt < ruleAt, "before the rule")
end)

-- Game 103 fix (#330 item 24): the skip is off while the enemy heroes on our high ground outnumber us.
T.test(
	"hg bonus: no skip when outnumbered on our high ground (game 103, Keeper 31:33, TA 31:48, Keeper 35:03)",
	function()
		local R = rules()
		-- hp, defendAgo, alliesNear (the bot not counted), hgEnemies
		T.eq(R.SkipHighGroundBonus(0.90, 0, 1, 5), false, "Keeper t=1893: 2 of ours against 5")
		T.eq(R.SkipHighGroundBonus(0.90, 0, 1, 3), false, "TA t=1908 and Keeper t=2103: 2 of ours against 3")
		T.eq(select(2, R.SkipHighGroundBonus(0.90, 0, 1, 3)), "outnumbered", "why")
		T.eq(R.SkipHighGroundBonus(0.90, 0, 1, 2), true, "2 against 2: still skipped")
		T.eq(R.SkipHighGroundBonus(0.90, 0, 2, 3), true, "3 against 3: still skipped")
		T.eq(R.SkipHighGroundBonus(0.90, 0, 1, nil), true, "not counted: as before")
		local src = T.read("bots/mode_retreat_generic.lua")
		T.ok(string.find(src, "hg-bonus-keep why=outnumbered", 1, true) ~= nil, "logged")
		T.ok(
			string.find(
				src,
				"RetreatRules.SkipHighGroundBonus(ownHp, defendAgo, alliesNear, enemiesOnHighGround)",
				1,
				true
			) ~= nil,
			"the count is passed"
		)
	end
)

-- Game 103 fix (#330 item 5): an attacking bot leaves before the first hit when it sees allies + 2 enemy heroes.
T.test("hard retreat: leaves before the first hit when it sees two more (game 103)", function()
	local R = rules()
	-- hp, hit, visible within PRE_HIT_RADIUS (1600 since game 104), allies (the bot counted), stronger
	T.eq(R.PRE_HIT_RADIUS, 1600, "Sniper and Lina hit from outside 1200 (game 104)")
	T.eq(R.PreHitLeave(0.95, false, 3, 1), true, "alone against 3")
	T.eq(R.PreHitLeave(0.95, false, 4, 2), true, "2 against 4")
	T.eq(R.PreHitLeave(0.95, false, 3, 2), false, "2 against 3: not yet")
	T.eq(R.PreHitLeave(0.95, true, 4, 2), false, "hit: the healthy rule decides")
	T.eq(R.PreHitLeave(0.95, false, 4, 2, true), false, "our side stronger")
	T.eq(R.PreHitLeave(0.55, false, 4, 2), false, "under 60%: the hurt rule decides")
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, 'leaveWhy = fastDeath and "fast-death" or "pre-hit"', 1, true) ~= nil, "why=pre-hit")
	-- A kill in reach (OutnumberedLeave stays) keeps the fight.
	T.ok(string.find(src, "if preHit or fastDeath then", 1, true) ~= nil, "asks OutnumberedLeave first")
end)

-- Game 104 fix (#330 item 30): 8 of 21 leave=true lines died within 10s, at toDie 0.8-2.2s.
T.test("hard retreat: leaves on a short time to die when outnumbered by one, hit or not (game 104)", function()
	local R = rules()
	-- hp, toDie, visible within 1400 (as our heroes), allies (the bot counted), stronger
	T.eq(R.FastDeathLeave(0.93, 3.5, 3, 2), true, "2 against 3, dead in 3.5s")
	T.eq(R.FastDeathLeave(1.00, 1.4, 2, 1), true, "alone against 2")
	T.eq(R.FastDeathLeave(0.93, 4.5, 3, 2), false, "4.5s to live: not this rule")
	T.eq(R.FastDeathLeave(0.93, 2.0, 2, 2), false, "2 against 2: even")
	T.eq(R.FastDeathLeave(0.93, 2.0, 3, 2, true), false, "our side stronger")
	T.eq(R.FastDeathLeave(0.55, 2.0, 3, 2), false, "under 60%: the hurt rule decides")
	T.eq(R.FastDeathLeave(0.93, nil, 3, 2), false, "no estimate")
	-- The counts are asked before the damage estimate is paid for.
	T.eq(R.FastDeathCounts(0.93, 3, 2), true)
	T.eq(R.FastDeathCounts(0.93, 2, 2), false)
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(
		string.find(src, "RetreatRules.FastDeathCounts(hpRatio, enemiesNearby, alliesNearby, stronger)", 1, true) ~= nil,
		"the estimate waits for the counts"
	)
	T.ok(
		string.find(
			src,
			"RetreatRules.FastDeathLeave(hpRatio, fastToDie, enemiesNearby, alliesNearby, stronger)",
			1,
			true
		) ~= nil,
		"the mode asks"
	)
end)

-- Game 104 fix (#330 item 30): Spirit Breaker left at 18:36 and attacked again at 18:39, the five still there.
T.test("hard retreat: the leave hold goes on while they outnumber us, up to 9s (game 104, 18:36)", function()
	local R = rules()
	-- now, untilAt, startedAt, freeKill, stronger, pressure, allies, hit
	local keep, untilAt, why = R.LeaveHoldKeep(101, 103, 100, false, false, 5, 3, false)
	T.eq(keep, true, "inside the 3s")
	T.eq(untilAt, 103)
	T.eq(why, "held")
	T.eq(select(2, R.LeaveHoldKeep(101, 103, 100, false, false, 5, 3, true)), 104, "a hit renews the 3s")
	keep, untilAt, why = R.LeaveHoldKeep(103, 103, 100, false, false, 5, 3, false)
	T.eq(keep, true, "SB at 18:39: the five still there, the hold goes on")
	T.eq(untilAt, 104)
	T.eq(why, "extended")
	T.eq((R.LeaveHoldKeep(109, 109, 100, false, false, 5, 3, false)), false, "9s from the leave: dropped")
	T.eq((R.LeaveHoldKeep(103, 103, 100, false, true, 5, 3, false)), false, "our side stronger: no extension")
	-- Game 105 fix: inside the 3s an even count keeps the hold; only our side ahead ends it early.
	keep, untilAt, why = R.LeaveHoldKeep(101, 103, 100, false, false, 3, 3, false)
	T.eq(keep, true, "Huskar 30:37: 4 against 4 inside the 3s, the hold stays")
	T.eq(why, "held")
	T.eq(
		select(2, R.LeaveHoldKeep(101, 103, 100, false, false, 3, 3, true)),
		103,
		"an even count: a hit does not renew"
	)
	keep, untilAt, why = R.LeaveHoldKeep(101, 103, 100, false, false, 2, 3, false)
	T.eq(keep, false, "our side ahead inside the 3s: dropped")
	T.eq(why, "ahead")
	T.eq(select(3, R.LeaveHoldKeep(103, 103, 100, false, false, 3, 3, false)), "even", "past the 3s, even: dropped")
	T.eq(select(3, R.LeaveHoldKeep(103, 103, 100, false, true, 5, 3, false)), "stronger")
	T.eq(select(3, R.LeaveHoldKeep(109, 109, 100, false, false, 5, 3, false)), "cap")
	T.eq((R.LeaveHoldKeep(101, 103, 100, true, false, 5, 3, false)), false, "a free kill")
	T.eq(select(3, R.LeaveHoldKeep(101, 103, 100, true, false, 5, 3, false)), "free-kill")
	T.eq((R.LeaveHoldKeep(103, 103, nil, false, false, 5, 3, false)), false, "start unknown: no extension")
	T.eq((R.LeaveHoldKeep(101, nil, 100, false, false, 5, 3, false)), false, "no hold")
	-- Game 241 fix (33:31): a clear duel take ends the hold; with the visible count, only a visible outnumber renews.
	local take = { take = true, age = 0.2, toKill = 1.8, toDie = 4.3, inReach = true }
	keep, untilAt, why = R.LeaveHoldKeep(101, 103, 100, false, false, 2, 1, true, 1, take)
	T.eq(keep, false, "Bloodseeker on Keeper at 27%: the take ends the hold")
	T.eq(why, "duel-take")
	T.eq(select(3, R.LeaveHoldKeep(103, 103, 100, false, false, 3, 1, false, 1, take)), "duel-take", "past the 3s too")
	T.eq(
		select(3, R.LeaveHoldKeep(101, 103, 100, false, false, 3, 1, false, 2, take)),
		"held",
		"two in sight against one: the hold stays"
	)
	T.eq(
		select(2, R.LeaveHoldKeep(101, 103, 100, false, false, 2, 1, true, 1, nil)),
		103,
		"only the target in sight: its hit does not renew the hold"
	)
	T.eq(
		select(2, R.LeaveHoldKeep(101, 103, 100, false, false, 2, 1, true, 2, nil)),
		104,
		"two in sight against one: a hit renews"
	)
	T.eq(
		select(2, R.LeaveHoldKeep(101, 103, 100, false, false, 5, 3, true)),
		104,
		"older callers (no visible count): renewal by pressure as before"
	)
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, "bot._outnumberedLeaveAt = now", 1, true) ~= nil, "the leave start is kept")
	T.ok(string.find(src, "leave-hold-extend", 1, true) ~= nil, "logged")
	T.ok(string.find(src, "leave-hold-end why=%s", 1, true) ~= nil, "the end is logged with its why")
end)

-- Game 105 fix (#330): Huskar's retreat read 0.00 at hp 0.25 after a leave and pushed on to his death at 22:54.
T.test("retreat: Huskar's Berserker's Blood HP rewrite waits after a retreat and near enemies (game 105)", function()
	local R = rules()
	-- hp, regen, armlet, enemiesNear, sinceRetreat, seenNear
	local rewrite, why, block = R.HuskarHpRewrite(0.27, 35, true, 0, 2, 0)
	T.eq(rewrite, false, "22:51: 2s after the retreat hold, no rewrite")
	T.eq(why, "regen")
	T.eq(block, "recent-retreat")
	rewrite, why, block = R.HuskarHpRewrite(0.09, 10, true, 0, 4, 0)
	T.eq(rewrite, false, "22:53 at hp 0.09: the armlet rewrite waits too")
	T.eq(why, "armlet")
	T.eq(block, "recent-retreat")
	rewrite, why, block = R.HuskarHpRewrite(0.25, 35, false, 0, 10, 1)
	T.eq(why, "regen")
	T.eq(rewrite, false, "Sniper seen within 2000 in the last 5s: no rewrite")
	T.eq(block, "enemy-seen")
	rewrite, why, block = R.HuskarHpRewrite(0.25, 35, false, 1, 10, 2, true)
	T.eq(rewrite, true, "attack mode with enemies seen: the fight he is in keeps the full-HP read")
	T.eq(block, nil)
	T.eq(select(3, R.HuskarHpRewrite(0.25, 35, false, 0, 10, 1, false)), "enemy-seen", "push mode: blocked")
	T.eq(
		select(3, R.HuskarHpRewrite(0.25, 35, false, 1, 2, 2, true)),
		"recent-retreat",
		"the wait applies in attack too"
	)
	T.eq((R.HuskarHpRewrite(0.25, 35, false, 0, 10, 0)), true, "long after a retreat, no enemy seen: rewrite")
	T.eq((R.HuskarHpRewrite(0.25, 35, false, 0, nil, 0)), true, "no retreat yet: rewrite")
	T.eq((R.HuskarHpRewrite(0.25, 35, false, 0, 5, 0)), true, "5s after: rewrite")
	rewrite, why = R.HuskarHpRewrite(0.15, 35, false, 0, nil, 0)
	T.eq(rewrite, false, "hp 0.15 without an Armlet: the rule does not apply")
	T.eq(why, nil)
	T.eq(select(2, R.HuskarHpRewrite(0.25, 20, true, 1, nil, 0)), nil, "armlet branch needs no enemy within 1600")
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, "RetreatRules.HuskarHpRewrite(", 1, true) ~= nil, "the mode asks")
	-- The hold fields are cleared when their hold ends: the last live time is kept on every think, before any return.
	local stampAt = string.find(src, "bot._bbRewriteHoldAt = now", 1, true)
	local skipAt = string.find(src, "if ShouldSkipBotThink(GetBot()) then", 1, true)
	T.ok(stampAt ~= nil and skipAt ~= nil and stampAt < skipAt, "kept in GetDesire ahead of its early returns")
	T.ok(string.find(src, "local lastRetreat = bot._bbRewriteHoldAt or -999", 1, true) ~= nil, "read by the rule")
	T.ok(string.find(src, "seenNear,%s*activeMode == BOT_MODE_ATTACK") ~= nil, "the caller passes the attack mode")
	T.ok(string.find(src, "bb-rewrite why=%s apply=%s block=%s", 1, true) ~= nil, "logged with regen= and why=")
end)

-- Game 103 fix (#330 item 1): the laning creep-aggro retreat (tag 369) is held 2s from its start.
T.test("creep aggro: tag 369 is held 2s (game 103, Dark Willow 8:39-8:57)", function()
	local R = rules()
	local fire, untilAt, started = R.CreepAggroHold(519, nil, true)
	T.eq(fire, true, "starts")
	T.eq(started, true)
	T.eq(untilAt, 521)
	-- Retreat active: no longer going on a hero, the start conditions fail, the hold keeps it.
	fire, untilAt, started = R.CreepAggroHold(520, untilAt, false)
	T.eq(fire, true, "held at 1s")
	T.eq(started, false)
	T.eq(untilAt, 521, "not renewed")
	fire, untilAt = R.CreepAggroHold(521.2, untilAt, false)
	T.eq(fire, false, "released after 2s")
	T.eq(untilAt, nil)
	-- A clock that went back (a reload): starts over.
	T.eq((R.CreepAggroHold(100, 521, false)), false, "old hold ignored")
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, "creep-aggro-hold start creeps=%d", 1, true) ~= nil, "logged")
	-- The held seconds are a floor at the end, after the run rules (374 / 383).
	local floorAt = string.find(src, "if creepAggroHeld and desire < BOT_MODE_DESIRE_VERYHIGH then", 1, true)
	local runAt = string.find(src, "return RetreatTag(383, BOT_DESIRE_OVERRIDE * 1.1)", 1, true)
	T.ok(floorAt ~= nil and runAt ~= nil and floorAt > runAt, "floor after the run rule")
end)

-- #140: the Ancient stay (tags 243 / 246) holds only for a bot that is not hurt (LastStandRules.Hurt: under 35%, held
-- to 45%). Arguments: hp, hurt, our heroes alive, theirs alive. Returns the tag now and the tag before #140.
T.test("ancient stay: a hurt bot heals in the fountain (game 092, Puck 23% near our Ancient)", function()
	local R = rules()
	local Stand = require(GetScriptDirectory() .. "/lib/systems/last_stand_rules")
	-- Game 092 t=2266-2276: Puck at 23%, five of us alive, four of them, Dire creeps on our high ground. Before: 243.
	local hurt = Stand.Hurt(false, 0.23)
	T.eq(hurt, true, "23% is hurt")
	local now, before = R.AncientStay(0.23, hurt, 5, 4)
	T.eq(now, nil, "no stay at 23%")
	T.eq(before, 243, "the old rule held her at retreat 0")
	-- 25-35% with only the bot alive: tag 246 (the low desire) held before, not now.
	now, before = R.AncientStay(0.30, Stand.Hurt(false, 0.30), 1, 1)
	T.eq(now, nil, "alone at 30%")
	T.eq(before, 246, "246 before")
	-- Under 15% the old rule let go too.
	now, before = R.AncientStay(0.10, true, 5, 5)
	T.eq(now, nil, "10%")
	T.eq(before, nil, "10%: nothing before either")
end)

T.test("ancient stay: a fit bot is still left to the base defence", function()
	local R = rules()
	local Stand = require(GetScriptDirectory() .. "/lib/systems/last_stand_rules")
	T.eq((R.AncientStay(0.80, Stand.Hurt(false, 0.80), 5, 5)), 243, "80%, 5 v 5")
	T.eq((R.AncientStay(0.35, Stand.Hurt(false, 0.35), 3, 2)), 243, "at the 35% line")
	T.eq((R.AncientStay(0.60, Stand.Hurt(false, 0.60), 1, 2)), 246, "alone at 60%, 1 v 2")
	-- Two more of them alive: no stay, as before.
	T.eq((R.AncientStay(0.90, false, 2, 4)), nil, "2 v 4")
	-- Healing: still out of the stay below 45%, back in from 45% (no turn at the 35% line).
	T.eq((R.AncientStay(0.40, Stand.Hurt(true, 0.40), 5, 5)), nil, "healing at 40%")
	T.eq((R.AncientStay(0.45, Stand.Hurt(true, 0.45), 5, 5)), 243, "healed at 45%")
	-- Never hurt: 40% stays as before.
	T.eq((R.AncientStay(0.40, Stand.Hurt(false, 0.40), 5, 5)), 243, "40%, not hurt before")
end)

-- Game 102: Keeper of the Light and Huskar swapped defend / retreat at our high ground at 69-94% HP with allies near.
T.test("hg bonus: skipped for a healthy defender with an ally beside it (game 102)", function()
	local R = rules()
	-- hp, defendAgo, alliesNear
	T.eq(R.SkipHighGroundBonus(0.84, 0, 1), true, "Keeper t=1205: defending, 84%, an ally near")
	T.eq(R.SkipHighGroundBonus(0.69, 0, 2), true, "Keeper t=1372: 69%")
	T.eq(R.SkipHighGroundBonus(0.88, 1.5, 2), true, "a retreat frame 1.5s after defend: still skipped")
	T.eq(R.SkipHighGroundBonus(0.88, 2.5, 2), false, "out of defend 2.5s: the bonus is back")
	T.eq(R.SkipHighGroundBonus(0.88, nil, 2), false, "never defended")
	T.eq(R.SkipHighGroundBonus(0.60, 0, 2), false, "under 65%: the bonus stays")
	T.eq(R.SkipHighGroundBonus(0.95, 0, 0), false, "alone: the bonus stays")
	-- The retreat mode stamps the defend time and clears the duel hold on a skip.
	local src = T.read("bots/mode_retreat_generic.lua")
	T.ok(string.find(src, "bot._retreatDefendAt = DotaTime()", 1, true) ~= nil, "defend stamp")
	T.ok(string.find(src, "hg-bonus-skip", 1, true) ~= nil, "skip line")
end)

T.test("hard retreat: healthy cases from game 038 keep fighting", function()
	local R = rules()
	-- Mirana t=29: alone, nobody within 1200, two lane opponents last seen within 2000, full HP.
	T.eq(R.HardRetreatOutnumbered(1, 0, 2, 1.00, false, false), false, "Mirana t=29")
	-- Meepo t=1115: three bodies (clones counted now) against two, full HP.
	T.eq(R.HardRetreatOutnumbered(3, 2, 2, 1.00, true, false), false, "Meepo t=1115")
	-- Healthy, one more enemy than us and being hit: still fight (not two more).
	T.eq(R.HardRetreatOutnumbered(2, 3, 3, 0.85, true, false), false, "2 vs 3 at 85%")
end)

T.test("hard retreat: still breaks off when it should", function()
	local R = rules()
	-- Healthy but alone against three that it can see, and being hit.
	T.eq(R.HardRetreatOutnumbered(1, 3, 3, 0.90, true, false), true, "1 vs 3 at 90%, hit")
	-- Same but not being hit yet: hold (the fight may not be on us).
	T.eq(R.HardRetreatOutnumbered(1, 3, 3, 0.90, false, false), false, "1 vs 3 at 90%, not hit")
	-- Hurt: stale sightings count, as before.
	T.eq(R.HardRetreatOutnumbered(1, 0, 2, 0.45, false, false), true, "alone at 45%, two last seen")
	T.eq(R.HardRetreatOutnumbered(2, 3, 3, 0.50, false, false), true, "2 vs 3 at 50%")
	-- Hurt but our side is stronger (Fu.WeAreStronger): keep fighting unless alone.
	T.eq(R.HardRetreatOutnumbered(2, 3, 3, 0.50, false, true), false, "2 vs 3 at 50%, stronger")
end)
