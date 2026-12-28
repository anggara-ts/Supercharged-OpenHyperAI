-- bots/lib/systems/retreat_rules.lua: when an attacking bot is outnumbered enough to hard-retreat.
-- Arguments: allies, visible enemies, recently seen enemies, hp ratio, hit by a hero, we are stronger.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/retreat_rules")
end

-- Arguments: hp, creep hit, tower hit, can finish a hero, channeling, holding, creeps/tower still in reach.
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

-- RetreatRules.MeepoWeakBody(hp, hit by a hero, enemy heroes within 1200, Meepo bodies alive, rule already on).
T.test("meepo weak body: the cases from games 044-047 leave the fight", function()
	local R = rules()
	-- Game 046, 9:14: 14% HP in attack mode beside a full-HP body, Undying and Clinkz on him.
	T.eq(R.MeepoWeakBody(0.14, true, 2, 2, false), true, "game 046 t=554")
	-- Game 047, 31:28: 8% HP in attack mode, only Puck near, three bodies.
	T.eq(R.MeepoWeakBody(0.08, true, 1, 3, false), true, "game 047 t=1888")
	-- Game 047, 37:37: 34% HP in attack mode against five.
	T.eq(R.MeepoWeakBody(0.34, true, 5, 3, false), true, "game 047 t=2257")
	-- Under 25% with an enemy hero near, not hit in the last 2s: still leaves.
	T.eq(R.MeepoWeakBody(0.20, false, 1, 2, false), true, "20%, enemy near, not hit")
end)

T.test("meepo weak body: healthy, alone or safe bodies keep their mode", function()
	local R = rules()
	T.eq(R.MeepoWeakBody(0.55, true, 3, 3, false), false, "55% and hit: fight on")
	T.eq(R.MeepoWeakBody(0.35, false, 2, 3, false), false, "35%, nobody hitting it: not yet")
	T.eq(R.MeepoWeakBody(0.10, true, 0, 3, false), false, "no enemy hero within 1200")
	-- One body (before Divided We Stand): a normal hero, the usual retreat rules decide.
	T.eq(R.MeepoWeakBody(0.14, true, 2, 1, false), false, "lone body")
end)

T.test("meepo weak body: once on, it holds until 45% or no enemy near", function()
	local R = rules()
	-- Stepped out of range (no hit), 38%: without the hold it would go back to attack.
	T.eq(R.MeepoWeakBody(0.38, false, 1, 2, false), false, "38% not hit, rule off: does not start")
	T.eq(R.MeepoWeakBody(0.38, false, 1, 2, true), true, "38% not hit, rule on: holds")
	T.eq(R.MeepoWeakBody(0.44, false, 2, 3, true), true, "44%: holds")
	T.eq(R.MeepoWeakBody(0.46, true, 2, 3, true), false, "46%: released")
	T.eq(R.MeepoWeakBody(0.30, false, 0, 3, true), false, "enemies gone: released")
end)

T.test("meepo weak body: Poofs to the safe body nearest our fountain", function()
	local R = rules()
	local safeFar = { hp = 0.9, enemies = 0, dist = 3000, fountain = 6000 }
	local safeHome = { hp = 0.7, enemies = 0, dist = 5000, fountain = 2000 }
	T.eq(R.MeepoSafeBody({ safeFar, safeHome }), 2, "two safe bodies: the one nearer home")
	T.eq(R.MeepoSafeBody({ safeFar }), 1, "one safe body")
	T.eq(R.MeepoSafeBody({ { hp = 0.9, enemies = 1, dist = 3000, fountain = 2000 } }), nil, "enemy hero near it")
	T.eq(R.MeepoSafeBody({ { hp = 0.4, enemies = 0, dist = 3000, fountain = 2000 } }), nil, "under half HP")
	T.eq(R.MeepoSafeBody({ { hp = 0.9, enemies = 0, dist = 800, fountain = 2000 } }), nil, "in the same fight")
	T.eq(R.MeepoSafeBody({}), nil, "no other body")
end)

-- RetreatRules.MeepoWeakPoofStep: one weak-body Poof order per decision (#8, game 195).
local function poofStep(fields)
	local s = {
		age = 0,
		sinceSend = nil,
		sends = 0,
		maxAge = 2.5,
		ourMode = false,
		casting = false,
		cooldown = false,
		castable = true,
		blocked = nil,
	}
	for key, value in pairs(fields) do
		s[key] = value
	end
	return rules().MeepoWeakPoofStep(s)
end

T.test("meepo weak poof: game 195, rooted, no order and no new decision every think", function()
	-- t=1799-1800: the weak clone was rooted (source not logged; it fought back at Underlord). Poof has ROOT_DISABLES
	-- and the server refused the order twelve times.
	local step, why = poofStep({ blocked = "rooted" })
	T.eq(step, "drop", "rooted: dropped, not sent")
	T.eq(why, "rooted", "why=rooted")
	-- A root that lands after the order, before the cast point starts: dropped, not sent again.
	step, why = poofStep({ age = 0.5, sends = 1, sinceSend = 0.1, blocked = "rooted" })
	T.eq(step, "drop", "rooted after the order")
	T.eq(why, "rooted", "why=rooted after the order")
end)

T.test("meepo weak poof: waits for the outpost hold, then casts once", function()
	-- Valve's retreat is the active mode: wait for the hold, at most 0.4s.
	T.eq(poofStep({ age = 0.1 }), "wait", "retreat mode, 0.1s: wait for the hold")
	T.eq(poofStep({ age = 0.1, ourMode = true }), "cast", "the hold is on: cast")
	T.eq(poofStep({ age = 0.4 }), "cast", "0.4s and no hold: cast anyway")
	-- Sent: the cast point runs; no second order meanwhile.
	T.eq(poofStep({ age = 0.3, sends = 1, sinceSend = 0.05 }), "wait", "just sent")
	T.eq(poofStep({ age = 1.2, sends = 1, sinceSend = 0.9, casting = true }), "wait", "in the cast point")
	-- Poof went out: on cooldown, not casting.
	T.eq(poofStep({ age = 2.0, sends = 1, sinceSend = 1.7, cooldown = true, castable = false }), "done", "out")
end)

T.test("meepo weak poof: a cut cast is sent once more, then dropped", function()
	T.eq(poofStep({ age = 0.8, sends = 1, sinceSend = 0.4 }), "cast", "cut before the cast point: once more")
	local step, why = poofStep({ age = 1.2, sends = 2, sinceSend = 0.4 })
	T.eq(step, "drop", "cut twice")
	T.eq(why, "cut", "why=cut")
	step, why = poofStep({ age = 2.6, sends = 1, sinceSend = 0.2 })
	T.eq(step, "drop", "past maxAge and not casting: dropped")
	T.eq(why, "old", "why=old after an order")
	step, why = poofStep({ age = 2.6, sends = 0 })
	T.eq(step, "drop", "never sent and too old")
	T.eq(why, "old", "why=old")
	step, why = poofStep({ age = 0.2, castable = false })
	T.eq(step, "drop", "no mana or cooldown before the order")
	T.eq(why, "uncastable", "why=uncastable")
	step, why = poofStep({ age = 0.2, blocked = "target-unsafe" })
	T.eq(step, "drop", "the safe body is not safe any more")
	T.eq(why, "target-unsafe", "why=target-unsafe")
end)
