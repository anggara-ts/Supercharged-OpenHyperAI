-- bots/lib/systems/last_hit_rules.lua: last-hit timing rules (#71): turn time, creep value, early start, wind-up
-- release / cancel.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_nevermore" })
	return require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
end

T.test("turn time: 0.03 * radians / turn rate, after the 11.5 degree tolerance", function()
	local R = rules()
	-- Liquipedia "Turn Rate": 180 degrees at 0.6 is 0.03 * pi / 0.6 = 0.157s; less the 11.5 degree tolerance.
	T.near(R.TurnTime(180, 0.6), 0.03 * math.rad(168.5) / 0.6, 1e-9, "180 at 0.6")
	T.near(R.TurnTime(180, 0.6), 0.147, 0.001, "about 0.147s")
	T.eq(R.TurnTime(11.5, 0.6), 0, "inside the tolerance")
	T.eq(R.TurnTime(5, 0.9), 0, "facing it already")
	T.ok(R.TurnTime(90, 0.9) < R.TurnTime(90, 0.6), "a faster turner turns sooner")
	T.eq(R.TurnTime(90, 0), 0, "a bad turn rate gives no time, not inf")
end)

T.test("turn angle: facing degrees against the direction to the target", function()
	local R = rules()
	T.near(R.TurnAngle(0, 100, 0), 0, 1e-9, "facing east, target east")
	T.near(R.TurnAngle(0, -100, 0), 180, 1e-9, "target behind")
	T.near(R.TurnAngle(90, 100, 0), 90, 1e-9, "facing north, target east")
	T.near(R.TurnAngle(350, 100, 0), 10, 1e-9, "wraps around 360")
	T.near(R.TurnAngle(270, 0, 100), 180, 1e-9, "facing south, target north")
	T.eq(R.TurnAngle(45, 0, 0), 0, "on top of it")
end)

T.test("turn rates from the Valve datafeed, base 0.6", function()
	local R = rules()
	T.eq(R.TurnRate("npc_dota_hero_nevermore"), 0.9, "Shadow Fiend")
	T.eq(R.TurnRate("npc_dota_hero_kez"), 1.0, "Kez")
	T.eq(R.TurnRate("npc_dota_hero_weaver"), 0.6, "not listed: base")
	T.eq(R.TurnRate("npc_dota_hero_zuus"), 0.6, "Zeus base")
end)

T.test("creep kind and value: flagbearer > siege > ranged > melee", function()
	local R = rules()
	T.eq(R.CreepKind("npc_dota_creep_goodguys_flagbearer"), "flag")
	T.eq(R.CreepKind("npc_dota_goodguys_siege"), "siege", "game 063's siege name has no 'creep'")
	T.eq(R.CreepKind("npc_dota_creep_badguys_ranged"), "ranged")
	T.eq(R.CreepKind("npc_dota_creep_badguys_melee"), "melee")
	T.ok(R.KIND_VALUE.flag > R.KIND_VALUE.siege, "flag over siege")
	T.ok(R.KIND_VALUE.siege > R.KIND_VALUE.ranged, "siege over ranged")
	T.ok(R.KIND_VALUE.ranged > R.KIND_VALUE.melee, "ranged over melee")
end)

T.test("pick: sure beats early, value beats list order, a walk-in counts less", function()
	local R = rules()
	local nearMelee = R.PickScore("melee", true, false)
	local nearRanged = R.PickScore("ranged", true, false)
	local farFlag = R.PickScore("flag", true, true)
	local nearSiege = R.PickScore("siege", true, false)
	local earlyFlag = R.PickScore("flag", false, false)
	T.ok(nearRanged > nearMelee, "ranged over melee")
	T.ok(farFlag > nearRanged, "a far flagbearer over a near ranged creep")
	T.ok(nearSiege > farFlag, "a near siege creep over a far flagbearer")
	T.ok(nearMelee > earlyFlag, "a sure melee over an early flagbearer")
	T.ok(R.BetterPick(nearMelee, 0.5, nil, nil), "first candidate")
	T.ok(R.BetterPick(nearMelee, 0.3, nearMelee, 0.5), "tie: the hit that lands first")
	T.ok(not R.BetterPick(nearMelee, 0.6, nearMelee, 0.5), "tie: later hit loses")
end)

T.test("walk slack: none in range; sure walk-in gets grace", function()
	local R = rules()
	T.eq(R.WalkSlack(false, "sure", 0.5), 0, "already in range")
	T.near(R.WalkSlack(true, "sure", 1.0), 0.15, 1e-9, "sure slack capped")
	T.eq(R.WalkSlack(true, "early", 1.0), 0, "early stays strict")
	T.ok(not R.WalkTooLate(0.5, 0.6 + R.WalkSlack(true, "sure", 0.5)), "slack opens marginal walk-in")
end)

T.test("classify: sure / early (1.5 hits) / nil", function()
	local R = rules()
	T.eq(R.Classify(40, 45, false, true), "sure", "our hit kills")
	T.eq(R.Classify(45, 45, false, true), "early", "exactly our hit: Fu.WillKillTarget needs more than the HP")
	T.eq(R.Classify(60, 45, false, true), "early", "within 1.5 hits")
	T.eq(R.Classify(70, 45, false, true), nil, "beyond 1.5 hits")
	T.eq(R.Classify(60, 45, false, false), nil, "early not allowed (a support with a core near)")
	T.eq(R.Classify(10, 45, true, true), nil, "the others kill it first")
end)

T.test("wind-up: release a kill, wait while there is time, cancel an early miss at the last look", function()
	local R = rules()
	local function decide(over)
		local s = { predictedHp = 60, ourHit = 45, incomingKills = false, remaining = 0.05, frameGap = 0.033 }
		for k, v in pairs(over) do
			s[k] = v
		end
		return R.WindupDecision(s)
	end
	T.eq(decide({ predictedHp = 30, early = true }), "release", "our hit kills: release")
	T.eq(select(2, decide({ predictedHp = 30, early = true })), "kills")
	T.eq(decide({ incomingKills = true, early = true }), "release", "others kill it first: nothing to stop")
	T.eq(decide({ early = true, remaining = 0.2 }), "wait", "time for another look")
	local decision, why = decide({ early = true })
	T.eq(decision, "cancel", "early start, survives, last look")
	T.eq(why, "survives")
	decision, why = decide({ early = false })
	T.eq(decision, "release", "a sure start is never cancelled")
	T.eq(why, "sure")
	T.eq(decide({ early = true, remaining = -0.05 }), "cancel", "late look still tries to stop it")
end)

T.test("restart after a cancel: sure at once, early a few times, then hold", function()
	local R = rules()
	T.eq(R.RestartDecision("sure", 5), "sure")
	T.eq(R.RestartDecision("early", 0), "early")
	T.eq(R.RestartDecision("early", R.MAX_EARLY_RESTARTS), "hold", "early restarts capped")
	T.eq(R.RestartDecision(nil, 0), "hold")
end)

T.test("one cancel per creep, commit when a restart cannot land in time, order lag (#71, games 188-189)", function()
	local R = rules()
	-- Game 188: 8 of Sniper's 18 misses had 1-3 cancels (t=63 cancels=2, t=244 and t=584 cancels=3).
	T.eq(R.MAX_EARLY_RESTARTS, 1, "one early restart at most")
	T.eq(R.RestartDecision("early", 1), "hold", "after one cancel: wait for the sure read")
	T.eq(R.RestartDecision("sure", 1), "sure", "a sure restart still goes")
	-- t=63: predicted hit 0.32 s, released only at 0.90 s after two cancels; the creep died at 0.97 s. A restart
	-- (lag 0.04 + wind-up 0.13 + flight 0.18 + a frame) could not land before the others' kill: keep the swing.
	T.eq(R.CommitDecision("cancel", "survives", true), "release", "restart too late: commit")
	T.eq(select(2, R.CommitDecision("cancel", "survives", true)), "commit")
	T.eq(R.CommitDecision("cancel", "survives", false), nil, "a restart can still land: the cancel stays")
	T.eq(R.CommitDecision("cancel", "core", true), nil, "a backup's cancel for its core stays")
	T.eq(R.CommitDecision("cancel", "ally-swing", true), nil, "a yield stays")
	T.eq(R.CommitDecision("release", "kills", true), nil, "a release is left alone")
	-- Measured: Sniper's launch - turn median 0.17 s against a 0.13 s wind-up; Wraith King 0.52 s against 0.47 s.
	T.near(R.ORDER_LAG, 0.04, 1e-9, "about 0.04 s after turn + wind-up")
end)

T.test("order lag: added to a fresh attack's predicted hit, not to a swing seen winding up (#71, game 188)", function()
	local src = T.read("bots/lib/general_utils/combat.lua")
	local from = src:find("function Fu.GetAttackProDelayTime", 1, true)
	local body = src:sub(from, src:find("function Fu.GetCreepAttackActivityWillRealDamage", from, true))
	T.ok(body:find("math.max(cooldownLeft * 0.98, turnTime) + LastHitRules.ORDER_LAG", 1, true) ~= nil, "fresh attack")
	T.ok(body:find("delay = 0.9 * (attackPoint - bot:GetAnimCycle()) / attackSpeed", 1, true) ~= nil, "mid-swing: none")
	local timing = T.read("bots/lib/systems/last_hit_timing.lua")
	T.ok(timing:find("cancel-skip why=commit", 1, true) ~= nil, "[SHy-LH] cancel-skip why=commit")
	T.ok(T.read("bots/lib/systems/hp_timeline.lua"):find("lag=%.2f", 1, true) ~= nil, "eta-check lag=")
end)

T.test("cancel drop: 2 cancels on a creep while lane creeps hit the bot (game 102, Sniper 7:28)", function()
	local R = rules()
	T.eq(R.CancelDrop(1, 4), false, "one cancel: keep timing it")
	T.eq(R.CancelDrop(2, 4), true, "two cancels under 4 creeps: drop")
	T.eq(R.CancelDrop(2, 1), true, "one creep on the bot is enough")
	T.eq(R.CancelDrop(5, 0), false, "no creep aggro: the hold stays (RestartDecision)")
	T.eq(R.CancelDrop(nil, nil), false)
end)

T.test("an early swing needs two looks inside the wind-up", function()
	local R = rules()
	T.ok(R.CanTimeWindup(0.21, 0.033), "Dark Willow's 0.21s wind-up at 30 looks a second")
	T.ok(not R.CanTimeWindup(0.21, 0.125), "at 8 looks a second it is too short")
end)

T.test("backup hit: lands after the core's, leaves the creep the core kills", function()
	local R = rules()
	local function decide(over)
		local b = {
			coreKillsFirst = false,
			coreState = "attacking",
			coreTooLate = false,
			coreCanKill = false,
			myDelay = 0.6,
			coreEta = 0.4,
			ourKills = true,
		}
		for k, v in pairs(over) do
			b[k] = v
		end
		return R.BackupDecision(b)
	end
	T.eq(decide({ coreKillsFirst = true }), "core", "the core's hit kills it first")
	T.eq(decide({ myDelay = 0.5 }), "wait", "ours would land under 0.15s after the core's")
	local decision, why = decide({})
	T.eq(decision, "go", "ours lands 0.2s after the core's and kills what is left")
	T.eq(why, "behind")
	T.eq(decide({ ourKills = false }), "wait", "still too healthy after the core's hit")
	T.eq(decide({ coreState = "free", coreCanKill = true }), "wait", "the core is free and its hit kills: it takes it")
	T.eq(decide({ coreState = "attacking", coreCanKill = true }), "wait", "the core holds it and its hit kills")
	-- Game 065 t=310 Dark Willow behind Clinkz: coreEta 0.93 against myEta 0.78, the creep taken first.
	T.eq(decide({ coreState = "free", myDelay = 0.78, coreEta = 0.93 }), "wait", "a free core walking in lands first")
	-- Game 065 t=634 Hoodwink behind Primal Beast (overlay hold): coreEta 0.59 against myEta 0.54.
	T.eq(decide({ myDelay = 0.54, coreEta = 0.59 }), "wait", "the core's hold counts as attacking")
	decision, why = decide({ coreState = "free", coreCanKill = true, coreTooLate = true, myDelay = 0.5, coreEta = 1.8 })
	T.eq(decision, "go", "the core's hit comes after the creep dies")
	T.eq(why, "late")
	for _, state in ipairs({ "busy", "far" }) do
		decision, why = decide({ coreState = state, coreCanKill = true, myDelay = 0.3, coreEta = 0.9 })
		T.eq(decision, "go", "the core cannot take it: " .. state)
		T.eq(why, state)
	end
	-- A core timing another creep: waits only when the core's hit kills this one too.
	T.eq(
		decide({ coreState = "elsewhere", coreCanKill = true, myDelay = 0.3, coreEta = 0.9 }),
		"wait",
		"it may take it"
	)
	decision, why = decide({ coreState = "elsewhere", coreCanKill = false, myDelay = 0.3, coreEta = 0.9 })
	T.eq(decision, "go", "its hit does not kill this one")
	T.eq(why, "elsewhere")
	decision, why = decide({ coreState = "elsewhere", coreCanKill = true, coreTooLate = true })
	T.eq(decision, "go", "too late for a core on another creep")
	T.eq(why, "late")
end)

T.test("backup: the core's hit is too late only clearly before it lands", function()
	local R = rules()
	T.ok(R.CoreTooLate(true, math.huge, 0.4), "hits already on their way kill it first")
	T.ok(R.CoreTooLate(false, 1.0, 1.8), "dies 0.8s before a walk-in lands")
	T.ok(not R.CoreTooLate(false, 0.35, 0.45), "within the margin: the core still gets the chance")
	T.ok(not R.CoreTooLate(false, math.huge, 3), "nothing hits it")
end)

T.test("backup swing: the core can still take it first", function()
	local R = rules()
	local b = { coreState = "attacking", coreTooLate = false, coreCanKill = true, myDelay = 0.54, coreEta = 0.59 }
	T.ok(R.BackupCoreNext(b), "game 065 t=634: Primal Beast's hit kills it, ours would land first")
	b.coreCanKill = false
	T.ok(not R.BackupCoreNext(b), "the core's hit does not kill it: ours goes")
	b.coreCanKill, b.coreState = true, "busy"
	T.ok(not R.BackupCoreNext(b), "a busy core does not take it")
	b.coreState = "elsewhere"
	T.ok(not R.BackupCoreNext(b), "a core timing another creep does not stop our swing")
	b.coreState, b.coreTooLate = "free", true
	T.ok(not R.BackupCoreNext(b), "too late for the core")
	local s = { predictedHp = 30, ourHit = 45, incomingKills = false, frameGap = 0.033, early = false, backup = true }
	s.coreNext, s.remaining = true, 0.3
	T.eq(R.WindupDecision(s), "wait", "another look first")
	s.remaining = 0.05
	local decision, why = R.WindupDecision(s)
	T.eq(decision, "cancel", "stopped for the core")
	T.eq(why, "core-next")
	s.coreNext = false
	T.eq(R.WindupDecision(s), "release", "the core cannot: ours kills it")
end)

T.test("backup swing: stopped when the core's hit kills first, at the last look", function()
	local R = rules()
	local s = { predictedHp = -5, ourHit = 45, incomingKills = true, frameGap = 0.033, early = false, backup = true }
	s.remaining = 0.3
	T.eq(R.WindupDecision(s), "wait", "time for another look")
	s.remaining = 0.05
	local decision, why = R.WindupDecision(s)
	T.eq(decision, "cancel", "the core's hit kills it")
	T.eq(why, "core")
	s.backup = false
	T.eq(R.WindupDecision(s), "release", "not a backup: nothing to stop")
end)

T.test("backup: no late go while the core's hit on its way kills (game 087 t=318)", function()
	local R = rules()
	-- Dark Willow behind Ringmaster: his projectile in the air, death=0.04 (it counted his projectile), coreEta 0.54
	-- (his next hit), myEta 0.42. Before: late, and she took his creep.
	T.ok(R.CoreTooLate(true, 0.04, 0.54, false), "without the hit on its way: too late (the old reading)")
	T.ok(not R.CoreTooLate(true, 0.04, 0.54, true), "the core's own hit on its way kills: never too late")
	T.ok(R.CoreOnWayKills(64, 48.8, false), "64 on a creep at 48.8 when it lands")
	T.ok(not R.CoreOnWayKills(30, 48.8, false), "a hit that leaves it alive")
	T.ok(not R.CoreOnWayKills(64, 48.8, true), "others kill it before the core's hit lands")
	T.ok(not R.CoreOnWayKills(nil, 48.8, false), "no hit on its way")
	local b = {
		coreKillsFirst = false,
		coreState = "attacking",
		coreOnWay = true,
		coreTooLate = R.CoreTooLate(true, 0.04, 0.54, true),
		coreCanKill = true,
		myDelay = 0.42,
		coreEta = 0.54,
		ourKills = true,
	}
	local decision, why = R.BackupDecision(b)
	T.eq(decision, "wait", "the support leaves it to the core's hit in the air")
	T.eq(why, "on-way")
	for _, state in ipairs({ "busy", "far", "free" }) do
		b.coreState = state
		T.eq(R.BackupDecision(b), "wait", "whatever the core does now: " .. state)
		T.eq(R.BackupNextWhy(b), "core-on-way", "a backup swing stops for it: " .. state)
	end
	b.coreKillsFirst = true
	T.eq(R.BackupDecision(b), "core", "it lands before ours: the core-first answer")
	b.coreKillsFirst, b.coreOnWay, b.coreTooLate = false, false, true
	decision, why = R.BackupDecision(b)
	T.eq(decision, "go", "no hit on its way and the creep dies before the core's next: late")
	T.eq(why, "late")
end)

T.test("backup: a core holding the creep after stopping its swing keeps it (games 081 / 083 / 085)", function()
	local R = rules()
	local b = {
		coreKillsFirst = false,
		coreState = "attacking",
		coreHolding = true,
		coreTooLate = false,
		coreCanKill = false,
		myDelay = 0.6,
		coreEta = 0.4,
		ourKills = true,
	}
	local decision, why = R.BackupDecision(b)
	T.eq(decision, "wait", "before: go behind (its hit alone does not kill); now it waits for the core's next swing")
	T.eq(why, "core-hold")
	T.eq(R.BackupNextWhy(b), "core-hold", "a released backup swing stops at its last look")
	T.ok(R.RECHECK_CANCEL["core-hold"] and R.RECHECK_CANCEL["core-on-way"], "a decided release may stop for both")
	b.coreTooLate = true
	decision, why = R.BackupDecision(b)
	T.eq(decision, "go", "the creep dies before the core's next hit: the backup takes it")
	T.eq(why, "late")
	T.eq(R.BackupNextWhy(b), nil, "and its swing is not stopped")
	b.coreHolding, b.coreTooLate = false, false
	T.eq(select(2, R.BackupDecision(b)), "behind", "no hold: the old behind rule")
	local s = { predictedHp = 30, ourHit = 45, incomingKills = false, frameGap = 0.033, early = false, backup = true }
	s.coreNext, s.coreNextWhy, s.remaining = true, "core-hold", 0.05
	decision, why = R.WindupDecision(s)
	T.eq(decision, "cancel")
	T.eq(why, "core-hold", "the cancel names it")
end)

T.test("walk-in too late: the hit lands after the creep's estimated death", function()
	local R = rules()
	-- Game 064 t=61 Abaddon: creep 53 HP, expect=2.47, took=0.93. Two melee creeps at ~19 a hit per second: 1.39s.
	T.near(R.DeathEta(53, 38), 53 / 38, 1e-9, "HP over damage per second")
	T.eq(R.DeathEta(0, 38), 0, "already dead")
	T.eq(R.DeathEta(53, 0), math.huge, "nothing hits it")
	T.ok(R.WalkTooLate(2.47, R.DeathEta(53, 38)), "Abaddon's walk-in is not opened")
	T.ok(not R.WalkTooLate(0.8, R.DeathEta(53, 38)), "a hit that lands first still goes")
	T.ok(not R.WalkTooLate(5, R.DeathEta(300, 0)), "a creep nothing hits waits for us")
end)

T.test("deny over a timed last hit: only a more valuable creep", function()
	local R = rules()
	T.ok(not R.DenyBeatsTimedHit("melee", "melee"), "same kind: keep the last hit (our gold)")
	T.ok(not R.DenyBeatsTimedHit("melee", "ranged"), "a melee deny does not stop a ranged last hit")
	T.ok(R.DenyBeatsTimedHit("flag", "melee"), "a flagbearer deny beats a melee last hit")
	T.ok(R.DenyBeatsTimedHit("siege", "ranged"), "a siege deny beats a ranged last hit")
end)

T.test("ally swing: time left to the attack point, none past it or in the backswing", function()
	local R = rules()
	-- Puck in the [SHy-LH] probe: attackPoint 0.5 at attack speed 1.18 (0.424s wind-up).
	T.near(R.SwingRemaining(0.5, 1.18, 0, nil, nil), 0.5 / 1.18, 1e-9, "a swing just started: the whole wind-up")
	T.near(R.SwingRemaining(0.5, 1.18, 0.2, 5, 1.441), 0.3 / 1.18, 1e-9, "the open part, as the bot's own swing")
	T.eq(R.SwingRemaining(0.5, 1.18, 0.5, 5, 1.441), nil, "at the attack point: the hit is out")
	T.eq(R.SwingRemaining(0.4, 1.15, 0.69, 5, 1.45), nil, "game 074 Leshrac cycle 0.69: the backswing")
	-- Released 0.1s ago: the backswing of that attack, whatever the cycle says.
	T.eq(R.SwingRemaining(0.5, 1.18, 0.3, 0.1, 1.441), nil, "just released: not a new wind-up")
	T.near(R.SwingRemaining(0.5, 1.18, 0.1, 1.2, 1.441), 0.4 / 1.18, 1e-9, "after the cooldown: a new wind-up")
	T.eq(R.SwingRemaining(0.5, 1.18, nil, 5, 1.441), nil, "no cycle: not counted")
end)

T.test("ally swing: only the swings landing before our hit count", function()
	local R = rules()
	local swings = { { eta = 0.3, damage = 50 }, { eta = 0.2, damage = 30 }, { eta = 0.6, damage = 40 } }
	local total, first = R.SwingDamage(swings, 0.5)
	T.eq(total, 80, "0.3 and 0.2 land before 0.5")
	T.eq(first.eta, 0.2, "the first to land")
	total, first = R.SwingDamage(swings, 0.2)
	T.eq(total, 0, "strictly before: a tie does not count (two swings never both yield)")
	T.eq(first, nil)
	T.eq((R.SwingDamage({}, 1)), 0, "no swings")
end)

T.test("ally swing: others kill it, and whether only with the allied swing", function()
	local R = rules()
	local kills, bySwing = R.OthersKill(41, 10, 50)
	T.ok(kills and bySwing, "40 HP: creeps 10 + the ally's 50")
	kills, bySwing = R.OthersKill(41, 45, 0)
	T.ok(kills and not bySwing, "the creeps alone kill it")
	kills, bySwing = R.OthersKill(41, 45, 50)
	T.ok(kills and not bySwing, "the creeps kill it anyway: not the ally's")
	kills, bySwing = R.OthersKill(100, 10, 50)
	T.ok(not kills and not bySwing, "alive after both")
end)

T.test("ally swing: yield reasons", function()
	local R = rules()
	T.eq(R.YieldReason({ class = nil, swingKill = true }), "ally-swing", "the ally's hit kills it first")
	local s = { class = "sure", swingKill = false, support = true, coreSwing = true, ownSwing = false }
	T.eq(R.YieldReason(s), "core-swing", "a support leaves the core's creep even when its own hit kills")
	s.support = false
	T.eq(R.YieldReason(s), nil, "a core does not yield to another core's swing that does not kill")
	s.support, s.ownSwing = true, true
	T.eq(R.YieldReason(s), nil, "our own swing already winding up: the wind-up watch decides")
	s.ownSwing, s.coreSwing = false, false
	T.eq(R.YieldReason(s), nil, "no core swinging")
	s.coreSwing, s.class = true, nil
	T.eq(R.YieldReason(s), nil, "not taken anyway: nothing to yield")
end)

T.test("wind-up yield: who stops for whom", function()
	local R = rules()
	T.eq(R.WindupYield(2, 1, true), "ally-swing", "position 2 for position 1, whose hit kills first")
	T.eq(R.WindupYield(1, 2, true), nil, "never for a higher position number: only one of the two stops")
	T.eq(R.WindupYield(2, 1, false), nil, "a core keeps its swing when the other core's hit does not kill")
	T.eq(R.WindupYield(5, 1, false), "core-swing", "a support never steals a core's creep")
	T.eq(R.WindupYield(5, 4, false), nil, "a support's swing that does not kill: no yield")
	T.eq(R.WindupYield(5, 4, true), "ally-swing", "the other support's hit kills first")
	T.eq(R.WindupYield(4, 5, true), nil)
	T.eq(R.WindupYield(3, 3, true), nil, "the same position (a human read as 2): nobody stops")
	T.eq(R.WindupYield(5, nil, true), nil)
end)

T.test("wind-up yield: wait to the last look, then stop; decided swings only for these reasons", function()
	local R = rules()
	local s = { predictedHp = 30, ourHit = 45, incomingKills = false, remaining = 0.3, frameGap = 0.033, early = false }
	T.eq((R.WindupDecision(s)), "release", "no yield: our hit kills, released")
	s.yield = "core-swing"
	T.eq((R.WindupDecision(s)), "wait", "an ally to yield to: keep looking")
	s.remaining = 0.05
	local decision, why = R.WindupDecision(s)
	T.eq(decision, "cancel")
	T.eq(why, "core-swing")
	-- A backup whose core kills it first: its own reason first.
	s.backup, s.incomingKills = true, true
	T.eq(select(2, R.WindupDecision(s)), "core")
	T.ok(
		R.LastLook(0.32, 0.2) and not R.LastLook(0.33, 0.2),
		"0.2s gap: the last look is 0.32s or less before the point"
	)
	T.ok(R.RECHECK_CANCEL["ally-swing"] and R.RECHECK_CANCEL["core-swing"] and R.RECHECK_CANCEL.core)
	T.ok(
		R.RECHECK_CANCEL["core-next"] and not R.RECHECK_CANCEL.survives,
		"a decided release is never stopped for survives"
	)
end)

T.test("pick yield (#309, game 095): only a lower position's swing counts at the pick", function()
	local R = rules()
	T.eq(R.PickCountsSwing(1, 5), false, "Weaver (pos 1) does not yield to Dark Willow (pos 5)")
	T.eq(R.PickCountsSwing(5, 1), true, "the support leaves it to the core")
	T.eq(R.PickCountsSwing(3, 4), false)
	T.eq(R.PickCountsSwing(2, 1), true)
	T.eq(R.PickCountsSwing(nil, 5), true, "unknown position: counted, as before")
	T.eq(R.PickCountsSwing(1, nil), true)
end)

T.test("low roll: a flat 1, the average roll less rounding (live game 185)", function()
	local R = rules()
	T.eq(R.LowRoll(46, 3), 1, "Sniper (datafeed 40-46): the average less 1, not the spread (game 185)")
	T.eq(R.LowRoll(65, 1), 1)
	T.eq(R.LowRoll(60, 9), 1, "a wide spread takes the same 1")
	T.eq(R.LowRoll(46, nil), 1, "unread")
end)

T.test("tower shots: every shot of our tower that lands before our hit counts (#71, game 183)", function()
	local R = rules()
	-- A T1 fires every 0.82 s. Wraith King 5:14: hit at 2.52 s, the next shot lands in 0.3 s: three shots.
	T.eq(R.TowerShotsBefore(0.3, 0.82, 2.52), 3, "three shots in a 2.5 s walk-in")
	T.eq(R.TowerShotsBefore(0.3, 0.82, 0.5), 1, "one shot before a short hit")
	T.eq(R.TowerShotsBefore(0.6, 0.82, 0.5), 0, "the next shot lands after our hit")
	T.eq(R.TowerShotsBefore(0.0, 0.82, 1.64), 2, "a shot landing exactly with our hit is not counted")
	T.eq(R.TowerShotsBefore(0.1, 0.2, 3.0), R.TOWER_SHOTS_MAX, "capped")
	T.eq(R.TowerShotsBefore(nil, 0.82, 1.0), 0, "no read")
end)

T.test("contested early start: only an enemy ranged hero already in range (#71, games 187-188)", function()
	local R = rules()
	-- Game 187: Sniper's hit 56, last-hit orders on creeps at 79-208 HP, MudBot's Sniper near the creep.
	T.eq(R.EarlyContested(208, 56, { -300 }), true, "208 HP (3.7 hits), the hero in range")
	T.eq(R.EarlyContested(72, 56, { -300 }), false, "72 HP is within 1.3 of our hit: the early swing stays")
	T.eq(R.EarlyContested(120, 56, {}), false, "no ranged enemy hero")
	-- Game 188: the gate counted a hero up to 150 outside his range (t=159 gap=26); now in range only.
	T.eq(R.EarlyContested(111, 58, { 26 }), false, "game 188 t=159: the hero 26 outside his range is not a contest")
	T.eq(R.EarlyContested(79, 56, { 50 }), false, "50 outside his range: not a contest any more")
	T.eq(R.EarlyContested(114, 45, { -150 }), true, "game 188 t=25: 114 HP (2.53 hits), the hero 150 inside his range")
	T.eq(R.EarlyContested(74, 45, { 0 }), false, "exactly at his range edge: not yet in range")
	local Deny = require(GetScriptDirectory() .. "/lib/systems/deny_rules")
	T.eq(Deny.CONTEST_HITS, R.CONTEST_HITS, "the deny rule keeps the shared value")
	T.eq(Deny.CONTEST_GAP, R.CONTEST_GAP, "and the shared gap")
end)

T.test("contested early start: pre-position at 2+ hits, skip closer to a sure read (#71, game 188)", function()
	local R = rules()
	-- Game 188 Sniper samples (hit 45 at t=25, 51 at t=50, 58 at t=173).
	T.eq(R.ContestAct(114, 45), "prepos", "t=25: 2.53 hits, walk to the attack spot now")
	T.eq(R.ContestAct(103, 51), "prepos", "t=50: 2.02 hits (he was 991 away, too late for the walk later)")
	T.eq(R.ContestAct(102, 51), "prepos", "exactly 2 hits: pre-position")
	T.eq(R.ContestAct(101, 51), "skip", "just under 2 hits: skip, the sure pick times it")
	T.eq(R.ContestAct(72, 51), "skip", "t=173: 1.41 hits")
	T.eq(R.ContestAct(100, 0), "skip", "no hit read")
	T.eq(R.ContestAct(nil, 51), "skip", "no HP read")
end)

T.test("contested early start: the pick wiring, and denies no longer gated (#71, games 187-188)", function()
	local laning = T.read("bots/mode_laning_generic.lua")
	T.ok(laning:find("lib/systems/lane_contest", 1, true) ~= nil, "the last-hit pick reads the contest")
	T.ok(laning:find("allowEarly = earlyOk,", 1, true) ~= nil, "a contested sure pick is armed with no early swing")
	T.ok(laning:find("LastHitRules.ContestAct(", 1, true) ~= nil, "the pick asks prepos or skip")
	T.ok(laning:find("contest.Prepos(bot, attackRange, 600)", 1, true) ~= nil, "Think walks to the prepos spot")
	local deny = T.read("bots/lib/systems/deny_timing.lua")
	T.ok(deny:find("lane_contest", 1, true) == nil, "the deny pick does not read the contest")
	T.ok(deny:find("sureOnly", 1, true) == nil, "no sure-only deny")
	local contest = T.read("bots/lib/systems/lane_contest.lua")
	T.ok(contest:find("lh-skip why=%s", 1, true) ~= nil, "the log line carries why=contested|prepos")
end)

T.test("contested early start: the pre-position candidate lives one frame (#71, game 188)", function()
	local Contest = require(GetScriptDirectory() .. "/lib/systems/lane_contest")
	local bot = {}
	Contest.NotePrepos(bot, { hits = 2.53 })
	T.ok(bot._lhPrepos ~= nil and bot._lhPrepos.at == GameTime(), "stamped with this frame")
	Contest.NotePrepos(bot, nil)
	T.eq(bot._lhPrepos, nil, "cleared when a creep was picked")
	T.eq(Contest.Prepos(bot, 550, 600), nil, "no candidate: nothing to walk to")
end)

T.test("race lost: an enemy ranged hero's next hit kills it 0.15 s or more before ours (#71, game 189)", function()
	local R = rules()
	-- Game 189 t=47: creep 40 HP, Sniper's hit 51 expected at 0.39 s, the creep dead at 0.27 s (MudBot's Sniper).
	local lost, rival = R.RaceLost(40, 0.39, { { eta = 0.22, hit = 51 } })
	T.ok(lost, "0.22 s against our 0.39 s, his hit kills it")
	T.eq(rival.eta, 0.22, "the rival returned")
	-- t=351: expected 0.38, dead at 0.33 (0.05 s): within the margin, the swing stays.
	T.eq(R.RaceLost(83, 0.38, { { eta = 0.33, hit = 85 } }), false, "0.05 s ahead is no lost race")
	T.eq(R.RaceLost(40, 0.39, { { eta = 0.22, hit = 30 } }), false, "his hit does not kill it yet")
	T.eq(R.RaceLost(40, 0.39, {}), false, "no rival")
	T.eq(R.RaceLost(40, 0.39, nil), false, "no list")
	T.eq(R.RaceLost(40, 0.39, { { eta = 0.30, hit = 60 }, { eta = 0.20, hit = 60 } }), true, "any rival that wins")
	T.eq(R.RACE_MARGIN, 0.15, "margin")
	T.eq(R.RACE_REACH, 100, "reach past its range")
end)

T.test("race lost: the laning pick holds instead of swinging (#71, game 189; source)", function()
	local laning = T.read("bots/mode_laning_generic.lua")
	T.ok(laning:find("contest.RaceLost(enemies, creep, attackDelay)", 1, true) ~= nil, "pick reads the race")
	T.ok(laning:find('" race=%.2f/%.2f"', 1, true) ~= nil, "logged as why=prepos act=hold race=")
	local contest = T.read("bots/lib/systems/lane_contest.lua")
	T.ok(contest:find("(target == nil or target == creep)", 1, true) ~= nil, "a hero hitting another unit is no rival")
end)
