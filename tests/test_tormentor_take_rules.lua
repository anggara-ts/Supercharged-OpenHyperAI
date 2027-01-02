-- bots/lib/systems/tormentor_take_rules.lua and Fu.IsDoingTormentor (#495). Our Tormentor take runs in
-- mode_assemble_with_humans_generic.lua (BOT_MODE_ASSEMBLE_WITH_HUMANS, `bot.tormentor_state`); Fu.IsDoingTormentor read
-- the side shop / watcher modes, so in game 204 (take logged as `modes=assemble_with_humans:0.60`, side_shop 0 times)
-- no Tormentor branch fired during a take, and they fired during Valve's watcher visits instead.
local T = ...
local Stub = T.stub

local WATCHER = BOT_MODE_WATCHER or 28

local function load()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 1500 })
	local R = require(GetScriptDirectory() .. "/lib/systems/tormentor_take_rules")
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	return bot, R, Fu
end

local function setMode(unit, mode)
	unit.GetActiveMode = function()
		return mode
	end
end

local function doingLines()
	local found = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "[SHy-TORMENTOR]", 1, true) and string.find(line, "doing-tormentor", 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

T.test("tormentor rules: the take is the assemble-with-humans mode with the Tormentor state on", function()
	local _, R = load()
	T.eq(R.MODE, 15, "BOT_MODE_ASSEMBLE_WITH_HUMANS (docs/BOT_API_RUNTIME.md)")
	T.ok(R.IsTake(15, true), "our mode, state on")
	T.ok(not R.IsTake(15, false), "our mode, state off: the scout walk (scout_go)")
	T.ok(not R.IsTake(15, nil), "our mode, state never set")
	T.ok(not R.IsTake(WATCHER, true), "Valve's watcher mode is not a take")
	T.ok(not R.IsTake(BOT_MODE_SIDE_SHOP, true), "side shop mode is not a take")
	T.ok(not R.IsTake(BOT_MODE_ROSHAN, true), "another mode while the state is on")
end)

T.test("tormentor rules: the retreat exemption holds only in the Tormentor fight", function()
	local _, R = load()
	T.ok(R.RetreatExempt(300, true), "hitting the Tormentor")
	T.ok(R.RetreatExempt(R.RETREAT_EXEMPT_RADIUS, true), "target is the Tormentor, at the edge")
	T.ok(not R.RetreatExempt(R.RETREAT_EXEMPT_RADIUS + 1, true), "past it")
	-- The gather spots are ~870 to ~1360 from their Tormentor (map_info.lua): waiting there is not the fight.
	T.ok(not R.RetreatExempt(870, false), "waiting at the Dire day gather spot")
	T.ok(not R.RetreatExempt(1360, false), "waiting at the Radiant day gather spot")
	T.ok(not R.RetreatExempt(6000, false), "on the walk")
	T.ok(not R.RetreatExempt(nil, true), "no distance")
end)

T.test("Fu.IsDoingTormentor: watcher and side shop trips are not the Tormentor", function()
	local bot, _, Fu = load()
	bot.tormentor_state = true
	setMode(bot, WATCHER)
	T.ok(not Fu.IsDoingTormentor(bot), "watcher mode")
	setMode(bot, BOT_MODE_SIDE_SHOP)
	T.ok(not Fu.IsDoingTormentor(bot), "side shop mode")
	bot.tormentor_state = false
	setMode(bot, BOT_MODE_ASSEMBLE_WITH_HUMANS)
	T.ok(not Fu.IsDoingTormentor(bot), "our mode with the state off (scout walk)")
	T.eq(#doingLines(), 0, "no doing-tormentor line")
end)

T.test("Fu.IsDoingTormentor: true on our take, logged once per take", function()
	local bot, _, Fu = load()
	bot.tormentor_state = true
	setMode(bot, BOT_MODE_ASSEMBLE_WITH_HUMANS)
	T.ok(Fu.IsDoingTormentor(bot), "take on")
	T.ok(Fu.IsDoingTormentor(bot), "still on")
	T.eq(#doingLines(), 1, "one line for the take")
	local line = doingLines()[1]
	T.ok(string.find(line, "lich", 1, true) ~= nil and string.find(line, "t=", 1, true) ~= nil, "names the hero and t=")
	-- Another mode wins for a moment inside the take: no second line when ours comes back.
	setMode(bot, BOT_MODE_RETREAT)
	T.ok(not Fu.IsDoingTormentor(bot), "retreat active")
	setMode(bot, BOT_MODE_ASSEMBLE_WITH_HUMANS)
	T.ok(Fu.IsDoingTormentor(bot), "back on")
	T.eq(#doingLines(), 1, "same take, still one line")
	-- The take ends (state off) and a new one starts: a new line.
	bot.tormentor_state = false
	T.ok(not Fu.IsDoingTormentor(bot), "take over")
	bot.tormentor_state = true
	T.ok(Fu.IsDoingTormentor(bot), "next take")
	T.eq(#doingLines(), 2, "a line for the next take")
end)

-- The team's level bar (#495, game 207: `not-ready why=supp_lvl_low suppLvl=0.0`). The old running sums went back to 0
-- at every member under the bar, so the answer depended on the member order.
local function levels(rows)
	local lv, core = {}, {}
	for i, row in ipairs(rows) do
		lv[i], core[i] = row[1], row[2]
	end
	return lv, core, #rows
end

T.test("tormentor rules: level averages do not depend on the member order", function()
	local _, R = load()
	-- Cores 15, 12, 14 and 14, 15, 12; supports 12, 12.
	local coreAvg, suppAvg, coreOld, suppOld =
		R.LevelAverages(levels({ { 15, true }, { 12, true }, { 14, true }, { 12, false }, { 12, false } }))
	T.near(coreAvg, 41 / 3, 1e-9, "cores 15, 12, 14 average")
	T.near(suppAvg, 12, 1e-9, "supports average")
	T.near(coreOld, 14 / 3, 1e-9, "old sum: 4.7")
	T.near(suppOld, 12, 1e-9, "old supports")
	T.ok(R.LevelsReady(coreAvg, suppAvg), "averages pass")
	T.ok(not R.LevelsReady(coreOld, suppOld), "the old sums blocked")
	local coreAvg2, _, coreOld2 =
		R.LevelAverages(levels({ { 14, true }, { 15, true }, { 12, true }, { 12, false }, { 12, false } }))
	T.near(coreAvg2, coreAvg, 1e-9, "same average in the other order")
	T.eq(coreOld2, 0, "old sum: 0 in this order")
end)

T.test("tormentor rules: one support under 11 no longer blocks the team", function()
	local _, R = load()
	local coreAvg, suppAvg, _, suppOld =
		R.LevelAverages(levels({ { 16, true }, { 15, false }, { 14, true }, { 10, false }, { 15, true } }))
	T.near(suppAvg, 12.5, 1e-9, "supports 15 and 10")
	T.eq(suppOld, 0, "old: the support at 10 came last and reset the sum")
	T.ok(R.LevelsReady(coreAvg, suppAvg), "the team goes")
	-- The bars themselves are the same: on average under 13 / 11 still blocks.
	local c, s = R.LevelAverages(levels({ { 13, true }, { 12, true }, { 13, true }, { 11, false }, { 11, false } }))
	T.ok(not R.LevelsReady(c, s), "cores average 12.7")
	c, s = R.LevelAverages(levels({ { 13, true }, { 13, true }, { 13, true }, { 11, false }, { 10, false } }))
	T.ok(not R.LevelsReady(c, s), "supports average 10.5")
	c, s = R.LevelAverages(levels({ { 13, true }, { 13, true }, { 13, true }, { 11, false }, { 11, false } }))
	T.ok(R.LevelsReady(c, s), "exactly at the bars")
	-- coreLevelSum holds 3x the average and is divided by 3 in the mode: the bar still holds exactly.
	T.ok(c * 3 / 3 >= R.CORE_LEVEL and s * 2 / 2 >= R.SUPPORT_LEVEL, "scaled and divided back")
end)

T.test("tormentor rules: only the members that exist count; an empty group averages 0", function()
	local _, R = load()
	local c, s = R.LevelAverages(levels({ { 14, true }, { 14, true }, { 12, false } }))
	T.near(c, 14, 1e-9, "two cores")
	T.near(s, 12, 1e-9, "one support")
	T.ok(R.LevelsReady(c, s), "four members missing a core and a support still go")
	c, s = R.LevelAverages(levels({ { 20, true }, { 20, true }, { 20, true } }))
	T.eq(s, 0, "no support: 0, not NaN")
	T.ok(not R.LevelsReady(c, s), "an empty group does not pass its bar")
	c, s = R.LevelAverages({}, {}, 0)
	T.eq(c, 0, "no member")
	T.eq(s, 0, "no member")
	T.ok(not R.LevelsReady(nil, nil), "nil levels")
end)

T.test("tormentor rules: the late gate stops a new call, not a running one", function()
	local _, R = load()
	T.ok(not R.IsLate(40 * 60, false), "40:00 is not late yet")
	T.ok(R.IsLate(40 * 60 + 1, false), "after 40:00")
	T.ok(not R.IsLate(25 * 60, true), "Turbo 25:00")
	T.ok(R.IsLate(25 * 60 + 1, true), "Turbo after 25:00")
	-- Before 40:00 nothing changes: no gate.
	T.eq(R.LateGateWhy(false, false, 0, 0), nil, "early, nobody near")
	-- After 40:00, no call yet.
	T.eq(R.LateGateWhy(true, false, 0, 0), "late_few_allies", "nobody near")
	T.eq(R.LateGateWhy(true, false, 0, 2), "late_few_allies", "two healthy allies near")
	T.eq(R.LateGateWhy(true, false, 0, 3), nil, "three healthy allies near: a call may start")
	T.eq(R.LateGateWhy(true, false, 1, 0), nil, "a human near the Tormentor")
	-- A running call goes on for every bot, also the ones still on the walk.
	T.eq(R.LateGateWhy(true, true, 0, 0), nil, "call running")
	T.eq(R.LateGateWhy(true, true, 0, 1), nil, "call running, one ally near")
end)

T.test("tormentor rules: the call-ok why names the old gate the call passes", function()
	local _, R = load()
	T.ok(R.OldLateBlocked(true, 1, 0), "old: late, one ally at the Tormentor")
	T.ok(not R.OldLateBlocked(true, 2, 0), "old: two allies at the Tormentor")
	T.ok(not R.OldLateBlocked(true, 0, 1), "old: a human near")
	T.ok(not R.OldLateBlocked(false, 0, 0), "old: not late")
	T.eq(R.CallOkWhy(false, false), nil, "nothing new: no line")
	T.eq(R.CallOkWhy(true, false), "levels-avg")
	T.eq(R.CallOkWhy(false, true), "late-allies")
	T.eq(R.CallOkWhy(true, true), "levels-avg,late-allies")
end)

T.test("tormentor rules: a take is ours hitting it, then the Tormentor gone in vision with an ally near", function()
	local _, R = load()
	local now, hitAt = 1600, 1599.9
	T.eq(R.TakeOutcome(nil, now, false, 3, true, 100), "none", "nobody hit it")
	T.eq(R.TakeOutcome(hitAt, now, false, 3, true, 100), "taken", "hit, gone next frame (it has 1 HP: no low read)")
	T.eq(R.TakeOutcome(hitAt, now, true, 3, true, 100), "wait", "still alive")
	T.eq(R.TakeOutcome(hitAt, now, false, 0, true, 100), "wait", "nobody near the spot")
	T.eq(R.TakeOutcome(hitAt, now, false, 3, false, 100), "wait", "spot out of vision")
	T.eq(R.TakeOutcome(hitAt, now, false, 3, true, 2), "wait", "it changed its corner 2 s ago: moved, not dead")
	T.eq(R.TakeOutcome(now - R.TAKEN_WINDOW - 0.1, now, false, 3, true, 100), "drop", "the last hit is too old")
	T.eq(R.TakeRuns(1590, 1597, now), true, "hit 3 s ago: the take goes on")
	T.eq(R.TakeRuns(1590, 1594, now), false, "nobody hits it any more")
	T.eq(R.TakeRuns(now - R.TAKE_SECONDS - 1, now, now), false, "too weak: over a minute without a kill")
	T.eq(R.TakeRuns(nil, nil, now), false, "no hit at all")
end)

T.test("tormentor rules: a yes is for one call (game 253: the yes of t=2069 started a call at t=2341)", function()
	local _, R = load()
	T.eq(R.YesHolds(0, 2069, 0, nil), true, "34:29: the call it started")
	T.eq(R.YesHolds(0, 2240, 0, nil), true, "as long as that call runs")
	T.eq(R.YesHolds(0, 2240, 0, 2339), false, "given up at t=2249, the next one from t=2339: ask again")
	T.eq(R.YesHolds(0, 2345, 0, 2339), true, "a new yes")
	T.eq(R.YesHolds(0, 2345, 2400, 2339), false, "it was taken since")
	T.eq(R.YesHolds(nil, nil, 0, nil), false, "nobody said yes")
end)

-- Game 215: after 40:00 the team never had 3 healthy allies within 4000 of the Tormentor before a call (85
-- `not-ready why=late_few_allies coresNear=0 suppsNear=0`). The gate now counts the allies who can come soon.
T.test("tormentor rules: a late call counts the allies who can come, not the ones already near", function()
	local _, R = load()
	T.ok(R.LateAllyCanCome(true, 0.9, false, 12), "healthy, free, 12s away")
	T.ok(R.LateAllyCanCome(true, R.LATE_ALLY_HP, false, R.LATE_ALLY_ETA), "at both bars exactly")
	T.ok(not R.LateAllyCanCome(false, 0.9, false, 12), "dead")
	T.ok(not R.LateAllyCanCome(true, 0.3, false, 12), "hurt")
	T.ok(not R.LateAllyCanCome(true, 0.9, true, 12), "in a fight")
	T.ok(not R.LateAllyCanCome(true, 0.9, false, R.LATE_ALLY_ETA + 1), "too far to come soon")
	T.ok(not R.LateAllyCanCome(true, 0.9, false, nil), "no time known")
	-- Across the map with a TP (3s channel + walk from our nearest tower) is soon; walking 9000 at 300 speed is 30s.
	T.ok(R.LateAllyCanCome(true, 0.9, false, 3 + 1 + 2500 / 300), "TP to the nearest tower")
	T.ok(R.LateAllyCanCome(true, 0.9, false, 9000 / 300), "walk 9000")
	T.ok(not R.LateAllyCanCome(true, 0.9, false, 12000 / 300), "walk 12000")
end)

T.test("tormentor rules: an unseen Tormentor is assumed up a grace minute after it should be back", function()
	local _, R = load()
	local grace = R.ASSUME_GRACE
	-- No kill yet: up at 20:00, assumed up a grace after (Turbo: up at 10:00).
	T.ok(not R.AssumedUp(20 * 60, 0, 20, 10), "20:00, never seen: the scout looks first")
	T.ok(not R.AssumedUp(20 * 60 + grace - 1, 0, 20, 10), "just before the grace ends")
	T.ok(R.AssumedUp(20 * 60 + grace, 0, 20, 10), "the grace is over")
	T.ok(not R.AssumedUp(10 * 60, 0, 10, 5), "Turbo 10:00")
	T.ok(R.AssumedUp(10 * 60 + grace, 0, 10, 5), "Turbo after the grace")
	-- Our last kill (or the spot seen empty) at 35:00: back at 45:00, assumed up a grace after.
	T.ok(not R.AssumedUp(45 * 60, 35 * 60, 20, 10), "45:00 after a kill at 35:00")
	T.ok(R.AssumedUp(45 * 60 + grace, 35 * 60, 20, 10), "after the grace, kill at 35:00")
	T.ok(not R.AssumedUp(31 * 60, 22 * 60, 20, 10), "31:00 after the spot was empty at 22:00")
	-- An assumed call that ended without a sighting: no new guess for ASSUME_RETRY seconds.
	local now = 50 * 60
	T.ok(not R.AssumedUp(now, 0, 20, 10, now - R.ASSUME_RETRY + 1), "a blank guess just ended")
	T.ok(R.AssumedUp(now, 0, 20, 10, now - R.ASSUME_RETRY), "the retry wait is over")
end)

T.test("tormentor rules: no guess when the call could not start", function()
	local _, R = load()
	T.eq(R.AssumeBlockWhy(true, true, false, 0, 5, 3, true), nil, "first take: all ready")
	T.eq(R.AssumeBlockWhy(false, true, false, 0, 5, 3, true), "levels")
	T.eq(R.AssumeBlockWhy(true, false, false, 0, 5, 3, true), "damage", "game 215, 31-39 min: damage=false")
	T.eq(R.AssumeBlockWhy(true, true, true, 0, 5, 3, true), "human", "only the human's yes is missing: a bot asks")
	T.eq(R.AssumeBlockWhy(true, true, true, 0, 4, 3, true), "allies", "no question while one is dead")
	T.eq(R.AssumeBlockWhy(true, true, true, 0, 5, 3, false), "health", "nor while one is hurt")
	T.eq(R.AssumeBlockWhy(true, true, false, 0, 4, 3, true), "allies", "first take needs all 5 alive")
	T.eq(R.AssumeBlockWhy(true, true, false, 2400, 3, 2, true), nil, "a later take: 3 alive with 2 cores")
	T.eq(R.AssumeBlockWhy(true, true, false, 2400, 3, 1, true), "allies", "a later take: one core alive")
	T.eq(R.AssumeBlockWhy(true, true, false, 2400, 2, 2, true), "allies", "a later take: 2 alive")
	T.eq(R.AssumeBlockWhy(true, true, false, 0, 5, 3, false), "health", "a bot under half HP")
end)

T.test("tormentor rules: an assumed call names how it ended", function()
	local _, R = load()
	local at = 1800
	T.eq(R.AssumedEndWhy(at, at + 40, true, at + 41), "taken", "take line after the assumption")
	T.eq(R.AssumedEndWhy(at, at - 600, true, 0), "seen", "seen, an older take does not count")
	T.eq(R.AssumedEndWhy(at, nil, false, at + 30), "empty", "kill time written, nothing seen")
	T.eq(R.AssumedEndWhy(at, nil, false, 0), "ended", "a gate or a give-up")
end)

T.test("tormentor rules: the late-gate line prints when the answer changes, at most every 20s per team", function()
	local _, R = load()
	local stamps = {}
	T.ok(R.LateLogDue(stamps, 2, "closed:late_few_allies", 2401), "first line")
	T.ok(not R.LateLogDue(stamps, 2, "closed:late_few_allies", 2500), "same answer: no line")
	T.ok(not R.LateLogDue(stamps, 2, "open:base_threatened", 2410), "changed within 20s: no line")
	T.ok(R.LateLogDue(stamps, 2, "open:base_threatened", 2421), "changed after 20s")
	T.ok(R.LateLogDue(stamps, 3, "closed:late_few_allies", 2421), "the other team has its own stamp")
end)

T.test("tormentor rules: a damage reading is skipped only for a damage or attack-speed buff (game 216)", function()
	local _, R = load()
	local function has(set)
		return function(name)
			return set[name] == true
		end
	end
	T.eq(R.DamageSkip("npc_dota_hero_bloodseeker", 0.9, has({})), nil, "no modifier: counts")
	T.eq(
		R.DamageSkip(
			"npc_dota_hero_bloodseeker",
			0.9,
			has({ modifier_tango_heal = true, modifier_item_phase_boots_active = true })
		),
		nil,
		"a Tango or Phase Boots no longer skips the core"
	)
	T.eq(
		R.DamageSkip("npc_dota_hero_bloodseeker", 0.9, has({ modifier_bloodseeker_bloodrage = true })),
		"bloodseeker_bloodrage",
		"Bloodrage skips"
	)
	T.eq(R.DamageSkip("npc_dota_hero_sven", 0.9, has({ modifier_rune_doubledamage = true })), "rune_doubledamage")
	T.eq(R.DamageSkip("npc_dota_hero_huskar", 0.5, has({})), "huskar-low-hp", "Berserker's Blood is a passive")
	T.eq(R.DamageSkip("npc_dota_hero_huskar", 0.7, has({})), nil, "a healthy Huskar counts")
end)

T.test("tormentor rules: the cores' raw readings are weighted by damage rank (game 273)", function()
	local _, R = load()
	T.near(R.CoreDamage(200, 2), 400, 1e-9, "attack damage x attack speed, not weighted")
	T.near(R.CoreDamage(nil, 2), 0, 1e-9, "no reading")
	-- Game 273, 44:01 (t=2641): Dire's cores by position read weaver p2 238, necrolyte p1 124, puck p3 107 (469 < 500),
	-- the raw readings 952, 248 and 428. By rank the human Weaver, the strongest, counts a half: 476 + 107 + 62 = 645.
	local total, ranked = R.RankedDamage({
		{ name = "necrolyt", damage = 248 },
		{ name = "puck", damage = 428 },
		{ name = "weaver", damage = 952 },
	})
	T.near(total, 645, 1e-9, "t=2641: 645, over the bar")
	T.ok(total >= R.DAMAGE_BAR, "the full-HP five go")
	T.eq(ranked[1].name, "weaver", "the strongest core first")
	T.near(ranked[1].weight, 0.5, 1e-9, "a half")
	T.eq(ranked[2].name, "puck", "then Puck")
	T.near(ranked[3].weight, 0.25, 1e-9, "Necrophos a quarter")
	T.eq(R.RankText(ranked), "weaver:0.50,puck:0.25,necrolyt:0.25", "the rank= field")
	-- 46:05 (t=2765): weaver 261 (raw 1044) -> 522 + 107 + 62 = 691 (it read 492).
	T.near(
		R.RankedDamage({
			{ name = "weaver", damage = 1044 },
			{ name = "puck", damage = 428 },
			{ name = "n", damage = 248 },
		}),
		691,
		1e-9,
		"t=2765: 691"
	)
	-- Never below the position weights: Radiant t=2706 invoker p2 391, magnataur p3 281, sniper p1 530 (1203).
	T.ok(
		R.RankedDamage({ { name = "i", damage = 1564 }, { name = "m", damage = 1124 }, { name = "s", damage = 1060 } })
			>= 1203,
		"Radiant: not lower"
	)
	T.near(R.RankedDamage({}), 0, 1e-9, "no reading: 0")
	T.eq(R.RankText({}), "-", "no reading: -")
	local fourTotal, four = R.RankedDamage({
		{ name = "a", damage = 400 },
		{ name = "b", damage = 400 },
		{ name = "c", damage = 400 },
		{ name = "d", damage = 400 },
	})
	T.near(fourTotal, 400, 1e-9, "a fourth reading counts 0")
	T.eq(R.RankText(four), "a:0.50,b:0.25,c:0.25,d:0.00", "a tie goes by name")
end)

T.test(
	"tormentor rules: the damage-parts line prints once a minute per team, from 5 min before the first spawn",
	function()
		local _, R = load()
		local stamps = {}
		T.ok(not R.DamageLogDue(stamps, 2, 899, 20), "before 15:00: no line")
		T.ok(R.DamageLogDue(stamps, 2, 900, 20), "15:00: first line")
		T.ok(not R.DamageLogDue(stamps, 2, 950, 20), "within a minute: no line")
		T.ok(R.DamageLogDue(stamps, 3, 950, 20), "the other team has its own stamp")
		T.ok(R.DamageLogDue(stamps, 2, 960, 20), "a minute later")
		T.ok(R.DamageLogDue({}, 2, 300, 10), "Turbo: from 5:00")
	end
)

local function loadClock()
	local _, R = load()
	local Gather = require(GetScriptDirectory() .. "/lib/systems/tormentor_rules")
	return R, Gather
end

T.test("tormentor rules: the timeout counts from the arrival, not from the call (game 242)", function()
	local R, Gather = loadClock()
	local timeout = Gather.TIMEOUT_SECONDS
	-- Game 242 t=2427 call: Windrunner's walk read 28s (late-gate allies=windrunn:28); all five held by
	-- `stay why=defend-lane2` from t=2453 to about t=2478 (25s); the old clock gave up at t=2487, 60s after the call.
	local start, why = R.TimeoutStart(2427, 28, nil, 25, timeout)
	T.near(start, 2480, 1e-9, "call + walk + held")
	T.eq(why, "walk")
	T.eq((Gather.TimeoutGiveUp(true, start, 2487, nil)), false, "no give-up at the old time")
	T.eq((Gather.TimeoutGiveUp(true, start, 2540, nil)), false, "60s after the start: not yet")
	T.eq((Gather.TimeoutGiveUp(true, start, 2541, nil)), true, "past 60s")
	-- The bot at the spot (here=1 at t=2442): its 60s count from its arrival, and the hold after it.
	start, why = R.TimeoutStart(2427, 14, 2440, 0, timeout)
	T.near(start, 2440, 1e-9, "arrival")
	T.eq(why, "arrived")
	start = R.TimeoutStart(2427, 14, 2440, 20, timeout)
	T.near(start, 2460, 1e-9, "arrival + held after it")
	-- An arrival earlier than the walk read is the arrival; one later than it too (the walk read is only the
	-- deadline of a bot that has not arrived).
	T.near((R.TimeoutStart(2427, 28, 2435, 0, timeout)), 2435, 1e-9, "early arrival")
	T.near((R.TimeoutStart(2427, 28, 2470, 0, timeout)), 2470, 1e-9, "late arrival")
end)

T.test("tormentor rules: the team's clock waits for the last ally's due time", function()
	local R, Gather = loadClock()
	local timeout = Gather.TIMEOUT_SECONDS
	-- The scout saw the Tormentor at t=2000 and is at the spot; the farthest ally's walk read 45s. The scout used to
	-- give up 60s after the call with the Tormentor in view, which writes the kill time and ends the team's call.
	local start, why = R.TimeoutStart(2000, 0, 2000, 0, timeout, 2045)
	T.near(start, 2045, 1e-9, "the last ally's due time")
	T.eq(why, "ally")
	T.eq((Gather.TimeoutGiveUp(true, start, 2061, 1.0)), false, "no give-up at the old time")
	T.eq((Gather.TimeoutGiveUp(true, start, 2106, 1.0)), true, "60s after the last one was due")
	start, why = R.TimeoutStart(2000, 0, 2000, 0, timeout, 1990)
	T.near(start, 2000, 1e-9, "an earlier ally due time does not move it")
	T.eq(why, "arrived")
	start, why = R.TimeoutStart(2000, 0, 2000, 0, timeout, 2500)
	T.near(start, 2000 + R.CLOCK_CAP - timeout, 1e-9, "an ally held for long: the cap")
	T.eq(why, "cap")
end)

T.test("tormentor rules: the timeout clock's walk read and the cap from the call", function()
	local R, Gather = loadClock()
	local timeout = Gather.TIMEOUT_SECONDS
	T.near((R.TimeoutStart(1945, 500, nil, 0, timeout)), 1945 + R.WALK_MAX, 1e-9, "a far walk counts WALK_MAX")
	T.near((R.TimeoutStart(1945, nil, nil, 0, timeout)), 1945, 1e-9, "no walk read: the call")
	T.near((R.TimeoutStart(1945, -5, nil, 0, timeout)), 1945, 1e-9, "a negative read counts 0")
	-- Game 242 t=1945: nobody entered the mode; smoke, push-window and defend-lane holds came after. The call ends by
	-- CLOCK_CAP from its start at the latest.
	local start, why = R.TimeoutStart(1945, 40, nil, 300, timeout)
	T.near(start, 1945 + R.CLOCK_CAP - timeout, 1e-9, "capped")
	T.eq(why, "cap")
	T.eq((Gather.TimeoutGiveUp(true, start, 1945 + R.CLOCK_CAP + 1, nil)), true, "gives up past the cap")
	start, why = R.TimeoutStart(1945, 40, 2000, 500, timeout)
	T.eq(why, "cap", "an arrived bot is capped too")
	T.ok(start + timeout <= 1945 + R.CLOCK_CAP, "never past the cap")
end)

T.test("tormentor rules: the clock holds are the gather's waits, not its declines", function()
	local R = loadClock()
	for _, reason in ipairs({
		"base_threatened",
		"base_siege",
		"lane_threatened",
		"smoke",
		"push-window",
		"team_not_healthy",
	}) do
		T.ok(R.CLOCK_HOLDS[reason], reason .. " holds the clock")
	end
	for _, reason in ipairs({ "do_tormentor", "near_enemy_ancient_or_rosh", "state_false_or_conditions_unmet" }) do
		T.ok(not R.CLOCK_HOLDS[reason], reason .. " does not")
	end
	T.ok(R.CLOCK_HOLDS[nil] == nil, "no reason")
end)

-- Game 251: `give-up why=timeout` of one Dire call at t=2338 lion, 2349 silencer, 2357 life_stealer, 2399 earthshaker.
T.test("tormentor rules: the first timeout ends the call for the team (game 251)", function()
	local _, R = load()
	T.eq(R.TimeoutForTeam(0), true, "nobody hits it: everyone's call is over")
	T.eq(R.TimeoutForTeam(nil), true)
	T.eq(R.TimeoutForTeam(1), false, "an ally hits it: only this bot gives up")
	local lion = { tormentor_state = true, tormentor_team_healthy = true }
	local silencer = { tormentor_state = true, tormentor_retry_at = 1500, tormentor_retry_len = 180 }
	local later = { tormentor_state = true, tormentor_retry_at = 2500, tormentor_retry_len = 180 }
	R.EndTeamCall({ lion, silencer, later }, 2428, nil)
	T.eq(lion.tormentor_state, false)
	T.eq(lion.tormentor_team_healthy, false)
	T.eq(lion.tormentor_retry_at, 2428)
	T.eq(silencer.tormentor_state, false)
	T.eq(silencer.tormentor_retry_at, 2428, "no call for 90 s")
	T.eq(silencer.tormentor_retry_len, nil, "a timeout does not double the next wait")
	T.eq(later.tormentor_retry_at, 2500, "a later retry stays")
	T.eq(later.tormentor_retry_len, 180)
	R.EndTeamCall({ lion }, 2600, 90)
	T.eq(lion.tormentor_retry_len, 90, "a declined gather keeps its wait")
end)

T.test("tormentor rules: the spot is empty after EMPTY_HOLD seconds of empty reads", function()
	local R = loadClock()
	T.ok(not R.SpotEmpty(nil, 2000), "no empty read")
	T.ok(not R.SpotEmpty(2000, 2000.5), "one short read")
	T.ok(R.SpotEmpty(2000, 2000 + R.EMPTY_HOLD), "held")
	T.eq(R.EMPTY_RADIUS, R.TAKEN_RADIUS, "the take line's radius (atSpot=)")
end)

T.test("tormentor rules: the team's damage readings are one table per team (game 242)", function()
	local R = loadClock()
	local radiant = R.TeamDamage(TEAM_RADIANT or 2)
	radiant[3] = 542
	T.eq(R.TeamDamage(TEAM_RADIANT or 2)[3], 542, "every bot of a team reads the same table")
	T.eq(R.TeamDamage(TEAM_DIRE or 3)[3], nil, "the other team has its own")
end)

-- Game 243: all 10 of Dire's calls ended `give-up why=declined` 7-22s after the call. The call's desire (0.6, logged
-- `mode=15/0.58`) lost to a push (strength push 0.78, push group 0.70), a farm (0.75) or a defend (0.77-0.94).
T.test("tormentor rules: an ally held by a defend, or by a mode above the call's desire, is busy (game 243)", function()
	local _, R = load()
	local push, defendMid, defendBot = BOT_MODE_PUSH_TOWER_BOT, BOT_MODE_DEFEND_TOWER_MID, BOT_MODE_DEFEND_TOWER_BOT
	local farm = BOT_MODE_FARM or 17
	T.near(R.CallDesire(), 0.6, 1e-9, "the call's top desire")
	T.eq(R.BusyNow(true, push, 0.78), "push_bot", "t=3579: strength push")
	T.eq(R.BusyNow(true, push, 0.70), "push_bot", "t=3601: push group")
	T.eq(R.BusyNow(true, push, 0.41), nil, "t=3601: lock-capped push, the call wins")
	T.eq(R.BusyNow(true, push, R.CallDesire()), nil, "at the call's desire exactly: not above it")
	T.eq(R.BusyNow(true, defendMid, 0.77), "defend_mid", "t=2922: defend")
	T.eq(R.BusyNow(true, defendBot, 0.0), "defend_bot", "a defend whose desire reads 0.00 this frame")
	T.eq(R.BusyNow(true, farm, 0.75), "farm", "t=2215: Windrunner farm/0.75")
	T.eq(R.BusyNow(true, farm, 0.39), nil, "a farm under the call")
	T.eq(R.BusyNow(true, R.MODE, 0.58), nil, "on the call")
	T.eq(R.BusyNow(false, push, 0.9), nil, "a human is never read busy")
	T.eq(R.BusyNow(true, nil, 0.9), nil, "no mode read")
	T.eq(R.BusyNow(true, 99, 0.9), "mode99", "a mode without a label")
end)

T.test("tormentor rules: a busy read holds BUSY_HOLD seconds, and the call's mode clears it", function()
	local _, R = load()
	local push = BOT_MODE_PUSH_TOWER_BOT
	-- Earthshaker, game 243: push 0.70 at t=3601, lock-capped 0.40 at t=3603, 0.70 again at t=3612.
	local at, why = R.BusyRead(nil, nil, push, "push_bot/0.70", 3601)
	T.eq(at, 3601, "a busy read stamps the time")
	T.eq(why, "push_bot/0.70")
	at, why = R.BusyRead(at, why, push, nil, 3603)
	T.eq(at, 3601, "a free read keeps the last busy one")
	T.ok(R.BusyHeld(at, 3603), "t=3603: still busy")
	T.ok(not R.BusyHeld(at, 3601 + R.BUSY_HOLD), "free once BUSY_HOLD has passed")
	T.ok(not R.BusyHeld(at, 3600), "a stamp in the future (a clock jump) is not busy")
	T.ok(not R.BusyHeld(nil, 3603), "never busy")
	at, why = R.BusyRead(3601, "push_bot/0.70", R.MODE, nil, 3602)
	T.eq(at, nil, "an ally that entered our mode is on the call")
	T.eq(why, nil)
end)

T.test("tormentor rules: a late call does not count busy allies (game 243)", function()
	local _, R = load()
	T.ok(not R.LateAllyCanCome(true, 0.9, false, 12, true), "busy")
	T.ok(R.LateAllyCanCome(true, 0.9, false, 12, false), "free")
	T.ok(R.LateAllyCanCome(true, 0.9, false, 12, nil), "no busy read: counts, as before")
	-- t=3600 (late-gate open canCome=5 next=push-window): all five were in the strength push at 0.78.
	T.ok(R.BusyClosed(0, 5), "t=3600: only busy allies kept the gate closed")
	T.ok(R.BusyClosed(2, 1), "two can come, one more is busy")
	T.ok(not R.BusyClosed(3, 2), "enough can come: the gate is open")
	T.ok(not R.BusyClosed(1, 1), "short even with the busy one")
	T.ok(not R.BusyClosed(nil, nil), "no read")
end)

T.test("tormentor rules: a call waits for free allies before the bots set off (game 243)", function()
	local R, Gather = loadClock()
	T.eq(Gather.MIN_ALLIES, 3, "the smallest group the gather starts with")
	-- t=2922: the call was on since a base-siege hold; the four alive were in a defend at 0.77-0.94.
	T.eq(R.StartWaitWhy(false, false, 0, 4), "busy_allies", "t=2922")
	-- t=3601: Windrunner and Keeper lock-capped (0.41, free), the other three in the push group at 0.70.
	T.eq(R.StartWaitWhy(false, false, 2, 3), "busy_allies", "t=3601")
	T.eq(R.StartWaitWhy(false, false, 3, 2), nil, "three free: the call goes")
	T.eq(R.StartWaitWhy(true, false, 0, 5), nil, "the acks started: the declined give-up takes over")
	T.eq(R.StartWaitWhy(false, true, 0, 5), nil, "a human's call is kept")
	T.eq(R.StartWaitWhy(false, false, 2, 0), nil, "short of allies but none busy: the call's other bars decide")
	T.ok(R.CLOCK_HOLDS.busy_allies, "the wait holds the timeout clock, like the other waits")
end)

T.test("tormentor rules: no TP before 3 allies answered (game 243)", function()
	local R, Gather = loadClock()
	T.eq(R.TpHoldWhy(nil, 5), "waiting-answers", "the acks have not started")
	T.eq(R.TpHoldWhy(1, 4), "waiting-answers", "t=2923: Earthshaker's TP at call age 1")
	T.eq(R.TpHoldWhy(3, 5), "waiting-answers", "t=3604: Death Prophet's TP at call age 3")
	T.eq(R.TpHoldWhy(Gather.ACK_SECONDS - 0.1, 5), "waiting-answers", "just before ACK_SECONDS")
	T.eq(R.TpHoldWhy(Gather.ACK_SECONDS, 3, 3), nil, "after ACK_SECONDS with 3 answered and committed")
	T.eq(R.TpHoldWhy(Gather.ACK_SECONDS, 2), "few-allies", "two answered: the old coming < 2")
	T.eq(R.TpHoldWhy(6, 1), "few-allies", "t=2927: here=0/1, the rest declined")
end)

-- Game 244 (Dire, t=2566-2576): the call at t=2566 had all five in our mode at once; Keeper of the Light TP'd at
-- t=2571 (call age 5); Windrunner, Death Prophet and Shadow Demon went to a base defence at t=2574; the call was given
-- up why=declined at t=2576. Replays the five allies' answers frame by frame (1/30 s) and returns the hold of each
-- frame. leaveAt: slot -> the time that ally stops answering (nil: it stays); gaps: slot -> { from, to } of a break.
local function replayCommit(R, callAt, toTime, leaveAt, gaps)
	local since, seen = {}, {}
	local holds = {}
	-- k / 30 is exact on whole seconds, so the replay lands on t=2576 and t=2585 exactly.
	local k = 0
	local now = callAt
	while now <= toTime + 1e-9 do
		local answered, committed = 0, 0
		for slot = 1, 5 do
			local isAnswer = leaveAt[slot] == nil or now < leaveAt[slot]
			local gap = gaps ~= nil and gaps[slot] or nil
			if gap ~= nil and now >= gap[1] and now < gap[2] then
				isAnswer = false
			end
			since[slot], seen[slot] = R.AnswerStreak(since[slot], seen[slot], isAnswer, now)
			if isAnswer then
				answered = answered + 1
				if R.IsCommitted(since[slot], seen[slot], callAt, now) then
					committed = committed + 1
				end
			end
		end
		holds[#holds + 1] = { now = now, why = R.TpHoldWhy(now - callAt, answered, committed), committed = committed }
		k = k + 1
		now = callAt + k / 30
	end
	return holds
end

local function firstAllowed(holds)
	for _, row in ipairs(holds) do
		if row.why == nil then
			return row.now
		end
	end
	return nil
end

T.test("tormentor rules: no TP before the allies committed (game 244, t=2571)", function()
	local R, Gather = loadClock()
	-- Keeper's TP: call age 5, five answered, all since the call's first second: only the answer time has passed.
	T.ok(not R.IsCommitted(2566, 2571, 2566, 2571), "in our mode since the call: not committed at age 5")
	T.eq(R.TpHoldWhy(5, 5, 0), "commit", "t=2571: Keeper's TP waits")
	-- The game: slots 1-3 (Windrunner, Death Prophet, Shadow Demon) leave at t=2574; no frame lets a TP through before
	-- the give-up at t=2576.
	local holds = replayCommit(R, 2566, 2576, { [1] = 2574, [2] = 2574, [3] = 2574 })
	T.eq(firstAllowed(holds), nil, "no TP from t=2566 to the give-up at t=2576")
	T.eq(holds[#holds].why, "few-allies", "t=2576: two left on the call")
	-- The same call with all five staying: the first TP comes once the answer time and the commit time have run.
	holds = replayCommit(R, 2566, 2580, {})
	local first = firstAllowed(holds)
	T.ok(first ~= nil, "a call that holds gets its TP")
	T.near(first, 2566 + Gather.ACK_SECONDS + R.COMMIT_SECONDS, 0.05, "first TP 10s into the call")
	-- Game 243's TPs stay held (call age 0-5).
	T.eq(R.TpHoldWhy(1, 4, 0), "waiting-answers", "t=2923: Earthshaker's TP at call age 1")
	T.eq(R.TpHoldWhy(Gather.ACK_SECONDS, 5, 2), "commit", "two committed")
	T.eq(R.TP_NEED, Gather.MIN_ALLIES, "the hold and the cancel need the gather's MIN_ALLIES")
end)

T.test("tormentor rules: a short break keeps an ally's answer streak (game 244)", function()
	local R = loadClock()
	-- One frame out of our mode (the mode flips on single frames) keeps the streak.
	local since, seen = R.AnswerStreak(nil, nil, true, 100)
	T.eq(since, 100, "a streak starts")
	since, seen = R.AnswerStreak(since, seen, false, 100.5)
	T.eq(since, 100, "a break under COMMIT_GAP keeps it")
	T.eq(seen, 100, "the last answered read stays")
	since, seen = R.AnswerStreak(since, seen, true, 100.6)
	T.eq(since, 100, "back on the call: the same streak")
	T.eq(seen, 100.6)
	-- A break longer than COMMIT_GAP ends it; the next answer starts a new one.
	since, seen = R.AnswerStreak(since, seen, false, 100.6 + R.COMMIT_GAP + 0.1)
	T.eq(since, nil, "a long break ends the streak")
	T.eq(seen, nil)
	since, seen = R.AnswerStreak(since, seen, true, 102)
	T.eq(since, 102, "a new streak")
	-- A clock jump back starts a new streak.
	since = R.AnswerStreak(100, 101, true, 99)
	T.eq(since, 99, "a read before the last one starts again")
	-- A committed ally that is in a break is not counted after COMMIT_GAP.
	T.ok(R.IsCommitted(100, 110, 100, 110.5), "committed, in a short break")
	T.ok(not R.IsCommitted(100, 110, 100, 110 + R.COMMIT_GAP + 0.1), "a long break")
	T.ok(not R.IsCommitted(nil, nil, 100, 110), "no streak")
	T.ok(not R.IsCommitted(100, 110, nil, 110), "no call")
	-- The replay: Earthshaker (slot 4) out for 0.3s at t=2572 still commits with the others at age 10; a 2s break
	-- puts his commit 5s after his return.
	local holds = replayCommit(R, 2566, 2580, {}, { [4] = { 2572, 2572.3 } })
	T.near(firstAllowed(holds), 2576, 0.05, "a short break does not delay the TP")
	holds = replayCommit(R, 2566, 2587, {}, { [1] = { 2572, 2580 }, [2] = { 2572, 2580 }, [4] = { 2572, 2580 } })
	T.near(firstAllowed(holds), 2585, 0.05, "three allies back at t=2580 commit at t=2585")
end)

T.test("tormentor rules: a TP channel the call no longer needs is cancelled (game 244)", function()
	local R = loadClock()
	T.eq(R.TpCancelWhy(true, 5, false), nil, "the call goes on")
	T.eq(R.TpCancelWhy(true, nil, false), nil, "no fresh ack read: no few-allies cancel")
	T.eq(R.TpCancelWhy(false, 5, false), "call-off", "the call was given up")
	T.eq(R.TpCancelWhy(true, 5, true), "defend", "a defence started")
	-- t=2574: Windrunner, Death Prophet and Shadow Demon left for the base defence: two on the call.
	T.eq(R.TpCancelWhy(true, 2, false), "few-allies", "t=2574")
	T.eq(R.TpCancelWhy(true, 3, false), nil, "three still on the call")
	-- The hold: an ended call cancels at once; a defend or few-allies read must last CANCEL_HOLD.
	local cancel, since = R.TpCancelHeld("call-off", nil, 2574)
	T.ok(cancel, "call-off: at once")
	cancel, since = R.TpCancelHeld("few-allies", nil, 2574)
	T.ok(not cancel, "few-allies: the first read waits")
	T.eq(since, 2574)
	cancel, since = R.TpCancelHeld("defend", since, 2574 + R.CANCEL_HOLD - 0.1)
	T.ok(not cancel, "still inside CANCEL_HOLD")
	cancel, since = R.TpCancelHeld("few-allies", since, 2574 + R.CANCEL_HOLD + 0.01)
	T.ok(cancel, "held CANCEL_HOLD: cancel")
	cancel, since = R.TpCancelHeld(nil, since, 2575)
	T.ok(not cancel, "a clear read")
	T.eq(since, nil, "a clear read resets the hold")
	cancel, since = R.TpCancelHeld("defend", 2580, 2575)
	T.ok(not cancel, "a start in the future (a clock jump) starts again")
	T.eq(since, 2575)
end)

T.test("tormentor rules: the late-gate label is the gate's own answer (game 243)", function()
	local _, R = load()
	T.eq(R.LateGateLabel(3, 0), "open", "three can come")
	T.eq(R.LateGateLabel(5, 1), "open", "five can come, a human near too")
	T.eq(R.LateGateLabel(2, 1), "human", "a human near opens it")
	-- t=3026 `late-gate open canCome=2 ... next=tormentor_cooldown`: an earlier gate answered, the label said open.
	T.eq(R.LateGateLabel(2, 0), "closed", "t=3026")
	T.eq(R.LateGateLabel(0, 0), "closed", "t=4709: canCome=0 next=base_threatened")
	T.eq(R.LateGateLabel(nil, nil), "closed", "no read")
	-- The label matches the gate.
	for _, row in ipairs({ { 3, 0 }, { 2, 1 }, { 2, 0 }, { 0, 0 } }) do
		local open = R.LateGateWhy(true, false, row[2], row[1]) == nil
		T.eq(R.LateGateLabel(row[1], row[2]) ~= "closed", open, "canCome=" .. row[1] .. " humans=" .. row[2])
	end
end)

T.test("tormentor tp: the shared ack read and the tp-hold throttle (game 244)", function()
	load()
	local Tp = require(GetScriptDirectory() .. "/lib/systems/tormentor_tp")
	local reader = { _tormentorAckAt = 100, _tormentorCallAt = 95, _tormentorAnswered = 4, _tormentorCommitted = 2 }
	local answered, committed = Tp.AckRead(reader, 100.5)
	T.eq(answered, 4, "a fresh read")
	T.eq(committed, 2)
	T.eq(Tp.AckRead(reader, 100 + Tp.READ_FRESH + 0.1), nil, "a stale read (the mode stopped reading the acks)")
	T.eq(Tp.AckRead(reader, 99), nil, "a read from the future")
	reader._tormentorCallAt = nil
	T.eq(Tp.AckRead(reader, 100.5), nil, "a hold restarted the acks")
	local logger = {}
	T.ok(Tp.HoldLogDue(logger, "waiting-answers", 2566), "the first line")
	T.ok(not Tp.HoldLogDue(logger, "waiting-answers", 2570), "the same reason within 10s")
	T.ok(Tp.HoldLogDue(logger, "commit", 2571), "t=2571: why=commit prints although waiting-answers just did")
	T.ok(Tp.HoldLogDue(logger, "waiting-answers", 2576), "10s later")
end)

T.test("tormentor tp: the channel watch cancels a TP the call no longer needs (game 244)", function()
	local bot, R = load()
	local Tp = require(GetScriptDirectory() .. "/lib/systems/tormentor_tp")
	local teleporting = false
	local cleared, moved = 0, 0
	bot.HasModifier = function(_, name)
		return name == "modifier_teleporting" and teleporting
	end
	bot.Action_ClearActions = function()
		cleared = cleared + 1
	end
	bot.Action_MoveToLocation = function()
		moved = moved + 1
	end
	setMode(bot, R.MODE)
	bot.tormentor_state = true
	bot._tormentorCallAt = 2566
	local function ackRead(answered, committed)
		bot._tormentorAckAt, bot._tormentorAnswered, bot._tormentorCommitted = Stub.time, answered, committed
	end
	local function printed(pattern)
		for _, line in ipairs(Stub.printed) do
			if string.find(line, pattern, 1, true) then
				return line
			end
		end
		return nil
	end
	-- Keeper's TP at t=2571 (with the commit hold it would come at t=2576 at the earliest; the watch is the same).
	Stub.time = 2571
	ackRead(5, 3)
	Tp.Stamp(bot)
	teleporting = true
	Stub.time = 2571.1
	Tp.Tick(bot)
	T.eq(cleared, 0, "the call goes on: the channel goes on")
	-- t=2574: Windrunner, Death Prophet and Shadow Demon left for the base defence; two on the call.
	Stub.time = 2574
	ackRead(2, 2)
	Tp.Tick(bot)
	T.eq(cleared, 0, "the first few-allies read waits")
	Stub.time = 2574.3
	ackRead(2, 2)
	Tp.Tick(bot)
	T.eq(cleared, 0, "inside CANCEL_HOLD")
	Stub.time = 2574.7
	ackRead(2, 2)
	Tp.Tick(bot)
	T.eq(cleared, 1, "cancelled: the actions are cleared")
	T.eq(moved, 1, "and the bot moves off")
	T.ok(printed("tp-cancel why=few-allies answered=2 need=3") ~= nil, "the tp-cancel line")
	teleporting = false
	Stub.time = 2575.3
	Tp.Tick(bot)
	T.ok(printed("tp-cancel-result stopped=yes") ~= nil, "the result line")
	T.eq(bot._tormentorTpAt, nil, "the watch is done")
	-- A given-up call cancels at once.
	Stub.time = 2580
	ackRead(5, 5)
	Tp.Stamp(bot)
	teleporting = true
	bot.tormentor_state = false
	Stub.time = 2580.1
	Tp.Tick(bot)
	T.eq(cleared, 2, "call-off: at once")
	T.ok(printed("tp-cancel why=call-off") ~= nil, "the call-off line")
	-- A channel that lands is left alone, and a cast that never channels ends the watch.
	bot.tormentor_state = true
	Stub.time = 2590
	ackRead(5, 5)
	Tp.Stamp(bot)
	teleporting = true
	Stub.time = 2590.1
	Tp.Tick(bot)
	teleporting = false
	Stub.time = 2593.2
	Tp.Tick(bot)
	T.eq(bot._tormentorTpAt, nil, "landed: the watch is done")
	T.eq(cleared, 2, "no cancel on a call that held")
	Stub.time = 2600
	Tp.Stamp(bot)
	Stub.time = 2600 + Tp.START_WAIT + 0.1
	Tp.Tick(bot)
	T.eq(bot._tormentorTpAt, nil, "no channel within START_WAIT: the watch ends")
	T.eq(cleared, 2)
end)

-- Maintainer, 2026-12-24, on game 244: "yes defending is more important than tormentor".
T.test("tormentor rules: a late call waits while our T2s are down and all five enemies live (game 244)", function()
	local R = loadClock()
	-- Game 244: Dire's last T2 fell at 41:39, the call came at t=2566 with all five Radiant heroes alive.
	T.ok(R.IsLate(2566, false), "t=2566 is a late call")
	T.eq(R.DefendFirstWhy(R.IsLate(2566, false), 0, 5), "defend_first", "t=2566: the call waits")
	T.eq(R.DefendFirstWhy(true, 1, 5), nil, "a T2 still stands")
	T.eq(R.DefendFirstWhy(true, 0, 4), nil, "an enemy is dead")
	T.eq(R.DefendFirstWhy(false, 0, 5), nil, "before 40:00")
	T.eq(R.DefendFirstWhy(R.IsLate(24 * 60, true), 0, 5), nil, "Turbo before 25:00")
	T.eq(R.DefendFirstWhy(R.IsLate(26 * 60, true), 0, 5), "defend_first", "Turbo after 25:00")
	T.eq(R.DefendFirstWhy(true, nil, 5), nil, "no tower read")
	T.eq(R.DefendFirstWhy(true, 0, nil), nil, "no alive read")
	T.ok(R.CLOCK_HOLDS.defend_first, "the wait holds the timeout clock, like base_threatened")
	-- The line: once per team a minute.
	local stamps = {}
	T.ok(R.DefendFirstLogDue(stamps, 3, 2566), "the first line")
	T.ok(not R.DefendFirstLogDue(stamps, 3, 2600), "the same team within a minute")
	T.ok(R.DefendFirstLogDue(stamps, 2, 2600), "the other team")
	T.ok(R.DefendFirstLogDue(stamps, 3, 2566 + R.DEFEND_FIRST_LOG_GAP), "a minute later")
	T.ok(R.DefendFirstLogDue(stamps, 3, 100), "a clock jump back prints")
end)

-- Game 252, 37:54: Dire had the levels, the damage and all five alive, only the human's ping was missing. No bot said so,
-- and the call ran out after 151 s. Maintainer, 2026-12-25: "don't bots chat team when they are going to tormentor? you
-- may add bot ping too".
T.test("tormentor rules: when a bot asks the human, and what counts as a yes (game 252)", function()
	local R = loadClock()
	T.eq(R.InviteWhy(nil, 2274, 1, true, 5, 0), nil, "37:54: ask")
	T.eq(R.InviteWhy({ at = 2274 }, 2400, 1, true, 5, 0), "asked", "126 s later: not again")
	T.eq(R.InviteWhy({ at = 2274 }, 2274 + R.INVITE_SECONDS, 1, true, 5, 0), nil, "five minutes later")
	T.eq(R.InviteWhy({ at = 2274 }, 100, 1, true, 5, 0), nil, "a clock jump back")
	T.eq(R.InviteWhy(nil, 2274, 0, true, 4, 0), "human-dead")
	T.eq(R.InviteWhy(nil, 2274, 1, false, 5, 0), "health", "a hurt team would go home first")
	T.eq(R.InviteWhy(nil, 2274, 1, true, 2, 3), "busy_allies", "three bots defend: the call would wait anyway")
	T.eq(R.InviteWhy(nil, 2065, 1, true, 5, 0, "push"), "push", "game 253, 34:25: a push has just started")
	T.eq(R.CameAfterInvite({ at = 2274 }, 2300, 1), true, "there 26 s later")
	T.eq(R.CameAfterInvite({ at = 2274 }, 2300, 0), false, "not there")
	T.eq(R.CameAfterInvite({ at = 2274 }, 2340, 1), false, "66 s later: only passing by")
	T.eq(R.CameAfterInvite(nil, 2300, 1), false, "nobody asked")
	local invite = { at = 2274, there = true }
	T.eq(R.CameAfterInvite(invite, 2275, 1), false, "he stood there already: he has to ping it")
	T.eq(R.CameAfterInvite(invite, 2290, 0), false, "he leaves")
	T.eq(R.CameAfterInvite(invite, 2300, 1), true, "and comes back")
end)

-- Our five at level 20 with a human in slot 5 and the first Tormentor dead at t=100; seen: somebody sees the next one.
local function atTormentor(time, seen)
	local bot = Stub.reset({ hero = "npc_dota_hero_juggernaut", time = time })
	local human = GetTeamMember(5)
	T.ok(human ~= bot, "the human is another hero")
	human.IsBot = function()
		return false
	end
	human.ping = { time = -100, location = Vector(0, 0, 0), normal_ping = true }
	-- The human order tick reads every ping first in the game (#576: until then a fresh ping is undecided, no "go",
	-- Rules.PingUndecided); here nothing runs that tick, so each read counts as read by it.
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	human.GetMostRecentPing = function()
		Orders.state.lastPingTime = human.ping.time
		return human.ping
	end
	local function team(state, killTime)
		for slot = 1, 5 do
			local member = GetTeamMember(slot)
			member._level = 20
			member.tormentor_state = state
			member.tormentor_kill_time = killTime
		end
	end
	team(seen, 100)
	for _, id in ipairs({ TOWER_TOP_3, TOWER_MID_3, TOWER_BOT_3 }) do
		Stub.towers[TEAM_RADIANT][id] =
			Stub.newUnit({ name = "npc_dota_goodguys_tower3_mid", team = TEAM_RADIANT, hero = false })
	end
	local said, pinged = {}, {}
	bot.ActionImmediate_Chat = function(_, text, allChat)
		said[#said + 1] = { text = text, allChat = allChat }
	end
	bot.ActionImmediate_Ping = function(_, x, y, normal)
		pinged[#pinged + 1] = { x = x, y = y, normal = normal }
	end
	local ok, err = Stub.load("mode_assemble_with_humans_generic")
	T.ok(ok, tostring(err))
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local function reason()
		local _, why = GetDesireHelper()
		return why
	end
	return human, reason, said, pinged, Fu.GetTormentorLocation(GetTeam()), team
end

T.test("tormentor mode: with only the human's word missing one bot asks once; coming there is a yes", function()
	local human, reason, said, pinged, spot, team = atTormentor(1300, true)
	local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
	T.eq(reason(), "state_false_or_conditions_unmet", "it waits for the human")
	T.eq(#said, 1, "one question")
	T.eq(said[1].text, Localization.Get("say_tormentor_ask"))
	T.eq(said[1].allChat, false, "in team chat")
	T.eq(#pinged, 1, "and a ping")
	T.eq(pinged[1].x, spot.x)
	T.eq(pinged[1].y, spot.y)
	T.eq(pinged[1].normal, true)
	Stub.time = 1310
	T.eq(reason(), "state_false_or_conditions_unmet", "no answer yet")
	T.eq(#said, 1, "not asked again")
	-- The human walks there.
	human._loc = Vector(spot.x * 0.9, spot.y * 0.9, 0)
	Stub.time = 1320
	T.eq(reason(), "do_tormentor", "the team goes")
	local go = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "human-go by=came after=20", 1, true) then
			go = go + 1
		end
	end
	T.eq(go, 1, "[SHy-TORMENTOR] human-go by=came")
	-- Leaving the spot does not take the yes back.
	human._loc = Vector(0, 0, 0)
	Stub.time = 1330
	T.eq(reason(), "do_tormentor", "still on")
	-- It is dead. The next one gets its own question.
	team(false, 1340)
	Stub.time = 1340 + 600 + 61
	T.eq(reason(), "state_false_or_conditions_unmet", "the old yes does not count")
	T.eq(#said, 2, "asked again")
end)

T.test(
	"tormentor mode: nobody has seen the Tormentor, but it should be up: a bot asks, the ping starts the call",
	function()
		local human, reason, said, pinged, spot = atTormentor(1300, false)
		T.eq(reason(), "state_false_or_conditions_unmet", "no guess without the human")
		T.eq(#said, 1, "one question")
		T.eq(#pinged, 1, "and a ping")
		Stub.time = 1310
		human.ping = { time = GameTime(), location = Vector(spot.x + 300, spot.y, 0), normal_ping = true }
		T.eq(reason(), "do_tormentor", "the human pings it: go")
		T.eq(#said, 1, "not asked again")
	end
)

T.test("tormentor mode: the next call needs a new yes, and no bot asks during a push (game 253)", function()
	local human, reason, said, _, spot, team = atTormentor(1210, true)
	local push = require(GetScriptDirectory() .. "/lib/systems/strength_push").State(GetTeam())
	push.active, push.lastTick = true, 1210
	T.eq(reason(), "state_false_or_conditions_unmet", "it waits for the human")
	T.eq(#said, 0, "no question in a push")
	push.active = false
	Stub.time = 1215
	reason()
	T.eq(#said, 1, "after it")
	Stub.time = 1220
	human.ping = { time = GameTime(), location = spot, normal_ping = true }
	T.eq(reason(), "do_tormentor", "the human says yes")
	-- The call times out for the whole team at t=1290: no new one before t=1380.
	Stub.time = 1290
	team(false, 100)
	for slot = 1, 5 do
		GetTeamMember(slot).tormentor_retry_at = 1380
	end
	T.eq(reason(), "tormentor_cooldown", "given up")
	team(true, 100)
	Stub.time = 1385
	T.eq(reason(), "state_false_or_conditions_unmet", "somebody sees it again: the old yes does not start a call")
	human.ping = { time = GameTime(), location = spot, normal_ping = true }
	T.eq(reason(), "do_tormentor", "a new one does")
end)

-- The Tormentor's corners in the day and the night half (map_info.lua).
local BOTTOM, TOP = { x = 7714, y = -6016 }, { x = -7678, y = 6337 }
T.test("tormentor mode: shortly before it changes its corner the team is asked for the next one", function()
	local human, reason, said, pinged = atTormentor(1470, true)
	local bot = GetTeamMember(1)
	T.eq(reason(), "state_false_or_conditions_unmet")
	T.eq(#said, 1, "one question")
	T.eq(pinged[1].x, TOP.x, "30 s before the change the ping is at the top")
	T.eq(pinged[1].y, TOP.y)
	Stub.time = 1475
	human.ping = { time = GameTime(), location = Vector(TOP.x, TOP.y, 0), normal_ping = true }
	T.eq(reason(), "do_tormentor", "the human pings it there: go")
	-- The first bot is there early: the empty spot is no kill yet.
	bot._loc = Vector(TOP.x + 100, TOP.y, 0)
	Stub.time = 1495
	reason()
	T.eq(bot.tormentor_kill_time, 100, "5 s before the change")
	Stub.time = 1505
	reason()
	T.eq(bot.tormentor_kill_time, 100, "5 s after it")
	Stub.time = 1511
	reason()
	T.eq(bot.tormentor_kill_time, 1511, "11 s after it: somebody else took it")
	-- With time enough it is the corner it is in.
	local _, laterReason, _, laterPinged = atTormentor(1300, true)
	laterReason()
	T.eq(laterPinged[1].x, BOTTOM.x, "200 s before the change")
end)

T.test("tormentor mode: hits on it and then an empty spot are a take", function()
	atTormentor(1300, true)
	local bot = GetTeamMember(1)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local loc = Vector(BOTTOM.x, BOTTOM.y, 0)
	local tormentor = Stub.newUnit({ name = "npc_dota_miniboss", team = TEAM_NEUTRAL, loc = loc, hero = false })
	bot._loc = Vector(BOTTOM.x - 200, BOTTOM.y, 0)
	bot.GetNearbyNeutralCreeps = function()
		return tormentor._alive and { tormentor } or {}
	end
	bot.GetAttackTarget = function()
		return tormentor
	end
	Fu.IsAttacking = function(unit)
		return unit == bot
	end
	GetDesire()
	Stub.time = 1304
	GetDesire()
	T.eq(bot.tormentor_kill_time, 100, "it lives")
	tormentor._alive = false
	Stub.time = 1305
	GetDesire()
	T.eq(bot.tormentor_kill_time, 1305, "it is dead")
	T.eq(bot.tormentor_state, false, "the call is over")
	local taken = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "juggernaut taken secs=5 hitters=1 by=radiant", 1, true) then
			taken = taken + 1
		end
	end
	T.eq(taken, 1, "[SHy-TORMENTOR] taken")
end)

T.test("tormentor rules: only a bot that saw it near the spot reads a take (game 289)", function()
	local _, R = load()
	T.ok(R.TakeJudge(true, 291), "Sniper hitting it")
	T.ok(not R.TakeJudge(false, 10556), "Wisp far away, never saw it")
	T.ok(not R.TakeJudge(true, 10556), "saw it, but walked off")
	T.ok(not R.TakeJudge(false, 200), "at the spot, but never saw it")
	T.ok(R.TakeJudge(true, R.TAKE_JUDGE_RADIUS), "the radius itself")
end)

T.test("tormentor mode: a far bot does not read an ally's first hit as a take (game 289)", function()
	atTormentor(1300, true)
	local bot, mate = GetTeamMember(1), GetTeamMember(2)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local loc = Vector(BOTTOM.x, BOTTOM.y, 0)
	local tormentor = Stub.newUnit({ name = "npc_dota_miniboss", team = TEAM_NEUTRAL, loc = loc, hero = false })
	bot._loc = Vector(0, 0, 0)
	mate._loc = Vector(BOTTOM.x + 100, BOTTOM.y, 0)
	bot.GetNearbyNeutralCreeps = function()
		return {}
	end
	mate.GetNearbyNeutralCreeps = function()
		return { tormentor }
	end
	mate.GetAttackTarget = function()
		return tormentor
	end
	Fu.IsAttacking = function(unit)
		return unit == mate
	end
	Stub.printed = {}
	GetDesire()
	Stub.time = 1301
	GetDesire()
	Stub.time = 1302
	GetDesire()
	T.eq(bot.tormentor_kill_time, 100, "no kill time from the far bot")
	local taken = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "taken secs=", 1, true) then
			taken = taken + 1
		end
	end
	T.eq(taken, 0, "no [SHy-TORMENTOR] taken line")
end)

T.test("tormentor mode: a take goes on while two of ours are left there", function()
	atTormentor(1300, true)
	local bot, mate = GetTeamMember(1), GetTeamMember(2)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local loc = Vector(BOTTOM.x, BOTTOM.y, 0)
	local tormentor = Stub.newUnit({ name = "npc_dota_miniboss", team = TEAM_NEUTRAL, loc = loc, hero = false })
	bot._loc, mate._loc = Vector(BOTTOM.x - 100, BOTTOM.y, 0), Vector(BOTTOM.x + 100, BOTTOM.y, 0)
	local hits = 0
	for _, member in ipairs({ bot, mate }) do
		member.GetNearbyNeutralCreeps = function()
			return { tormentor }
		end
		member.GetAttackTarget = function()
			return tormentor
		end
	end
	bot.GetAttackRange = function()
		return 150
	end
	bot.Action_AttackUnit = function(_, target)
		hits = hits + (target == tormentor and 1 or 0)
	end
	local attacking = false
	Fu.IsAttacking = function()
		return attacking
	end
	GetDesire()
	Think()
	T.eq(hits, 0, "two alone do not start it")
	attacking = true
	Stub.time = 1302
	GetDesire()
	Think()
	T.eq(hits, 1, "started with more, two are left: they hit on")
	mate._loc = Vector(-4900, -4950, 0)
	Stub.time = 1304
	GetDesire()
	Think()
	T.eq(hits, 1, "one alone stops")
end)

T.test("tormentor take: the chat line about a bot that won't defend names it in every language", function()
	-- "I'm %s, not defending." (mode_farm_generic.lua) takes its words from the bot's active mode. Ours for the Tormentor is
	-- the assemble-with-humans mode; until #495 only Valve's side shop and watcher modes said "doing Tormentor".
	local code = T.read("bots/mode_farm_generic.lua")
	T.ok(code:find('[BOT_MODE_ASSEMBLE_WITH_HUMANS or 15] = "mode_tormentor"', 1, true) ~= nil, "our mode")
	local _, count = code:gsub('"mode_tormentor"', "")
	T.eq(count, 1, "and no other mode")
	T.ok(code:find("FarmMode.GetModeLocaleKey(bot:GetActiveMode())", 1, true) ~= nil, "the line asks the active mode")
	load()
	local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
	-- The same module name localization.lua uses when GetScriptDirectory() is "bots".
	local CustomLoader = require("bots.lib.systems.custom_loader")
	local saved = CustomLoader.Localization
	for locale, word in pairs({
		en = "Tormentor",
		zh = "魔方",
		ru = "мучителя",
		ja = "トーメンター",
		id = "Tormentor",
	}) do
		CustomLoader.Localization = locale
		local line = string.format(Localization.Get("say_not_defending"), Localization.Get("mode_tormentor"))
		T.ok(line:find(word, 1, true) ~= nil, locale .. ": " .. line)
	end
	CustomLoader.Localization = saved
end)

-- Game 276 (t=1717-1732): Radiant's top call gathered 4/4, then stood 15 s. Sniper stood on the edge of the
-- 1600 gather ring (`[SHy-STUCK] sniper ... at=-6560,5610`), likely hitting the top wave (inferred from the positions),
-- so the start rule flipped with him and the others went back and forth between the waiting spot and the Tormentor.
local TOP_WAIT, BOTTOM_WAIT = { x = -8130, y = 5450 }, { x = 7090, y = -7220 }
local function dist2(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

T.test("tormentor rules: lane creeps only for a bot that waits inside the gather ring (game 276)", function()
	local _, R = load()
	local sniper, invoker = { x = -6560, y = 5610 }, { x = -8128, y = 5362 }
	T.ok(dist2(sniper, TOP_WAIT) > 1500 and dist2(sniper, TOP_WAIT) < 1600, "Sniper stood on the ring's edge")
	T.ok(not R.WaitCreepOk(true, dist2(sniper, TOP_WAIT)), "so he walks in instead of shooting the wave")
	T.ok(R.WaitCreepOk(true, dist2(invoker, TOP_WAIT)), "Invoker at the waiting spot may hit a creep")
	T.ok(R.WaitCreepOk(true, R.WAIT_CREEP_RADIUS), "the radius itself")
	T.ok(not R.WaitCreepOk(false, 0), "a gathered team or a take hits no creeps")
	T.ok(not R.WaitCreepOk(true, nil), "no distance read")
	T.eq(R.WAIT_CREEP_RADIUS + 300, 1600, "a step of 300 to the creep stays inside the 1600 ring")
end)

T.test("tormentor rules: an unseen Tormentor at attack range is walked to, not stood at", function()
	local _, R = load()
	T.ok(R.ApproachUnseen(false, 650), "a ranged bot at attack range + 50 walks on")
	T.ok(not R.ApproachUnseen(false, 250), "within 300 it holds: the empty checks read the spot")
	T.ok(not R.ApproachUnseen(true, 650), "seen: it hits it from where it is")
end)

T.test("tormentor rules: the order line prints on a change or a flap, at most every 3 s", function()
	local _, R = load()
	T.ok(R.OrderLogDue(nil, "wait", 1, nil, 100), "the first order of a call")
	T.ok(not R.OrderLogDue("wait", "go", 1, 100, 102), "a change within 3 s waits")
	T.ok(R.OrderLogDue("wait", "go", 1, 100, 103), "and prints after it")
	T.ok(not R.OrderLogDue("wait", "wait", 0, 100, 110), "the same order is quiet")
	T.ok(not R.OrderLogDue("wait", "wait", 1, 100, 110), "one change that is still on its way is quiet")
	T.ok(R.OrderLogDue("wait", "wait", 2, 100, 110), "away and back: a flap prints with its count")
end)

T.test("tormentor mode: a bot at attack range of a spot it cannot see walks on to it", function()
	atTormentor(1300, true)
	local bot = GetTeamMember(1)
	for slot = 1, 5 do
		GetTeamMember(slot)._loc = Vector(BOTTOM.x - 600, BOTTOM.y + slot * 10, 0)
	end
	bot._loc = Vector(BOTTOM.x - 600, BOTTOM.y, 0)
	bot.GetAttackRange = function()
		return 600
	end
	bot.GetNearbyNeutralCreeps = function()
		return {}
	end
	local moves, attacks = {}, 0
	bot.Action_MoveToLocation = function(_, loc)
		moves[#moves + 1] = loc
	end
	bot.Action_AttackUnit = function()
		attacks = attacks + 1
	end
	GetDesire()
	bot.tormentor_state = true
	Think()
	T.eq(#moves, 1, "it walks")
	T.near(moves[1].x, BOTTOM.x, 1, "to the spot")
	T.near(moves[1].y, BOTTOM.y, 1)
	Stub.time = 1300.1
	Think()
	T.eq(#moves, 2, "and on")
	local approach, order = 0, 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "juggernaut approach why=unseen dist=600", 1, true) then
			approach = approach + 1
		end
		if string.find(line, "juggernaut order=approach", 1, true) then
			order = order + 1
		end
	end
	T.eq(approach, 1, "[SHy-TORMENTOR] approach once per call")
	T.eq(order, 1, "[SHy-TORMENTOR] order=approach once")
	-- Within 300 it holds: the spot is in sight there. The hold steps inside the spot now and then (TakeRules.HOLD_STEP),
	-- so the item think's idle nudge does not walk it out (game 286, Wisp t=2062-2083).
	local R = require(GetScriptDirectory() .. "/lib/systems/tormentor_take_rules")
	bot._loc = Vector(BOTTOM.x - 200, BOTTOM.y, 0)
	Stub.time = 1300.2
	Think()
	T.eq(#moves, 3, "one hold step")
	T.ok(dist2(moves[3], BOTTOM) <= R.HOLD_STEP + 1, "inside the spot")
	T.ok(R.HOLD_STEP < R.APPROACH_RADIUS, "so the next think holds again, no approach")
	Stub.time = 1300.6
	Think()
	T.eq(#moves, 3, "no step before HOLD_MOVE_GAP")
	Stub.time = 1300.2 + 2 * R.HOLD_MOVE_GAP + 0.1
	Think()
	T.eq(#moves, 4, "and the next one after it")
	T.eq(attacks, 0, "and nothing to hit")
	local approaches = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "juggernaut order=approach", 1, true) then
			approaches = approaches + 1
		end
	end
	T.eq(approaches, 1, "no approach again after the hold")
end)

T.test("tormentor rules: the order line's call is the call's start, not the ack clock (game 287)", function()
	local _, R = load()
	T.eq(R.OrderCallKey(3023, 0), 3023, "a call: its start")
	T.eq(R.OrderCallKey(3023, 1500), 3023, "whatever the kill time")
	T.ok(R.OrderCallKey(0, 0) ~= R.OrderCallKey(0, 1500), "a scout's look: one per kill time")
	T.ok(R.OrderCallKey(0, 0) < 0 and R.OrderCallKey(nil, nil) < 0, "never a call's start")
end)

T.test("tormentor mode: a stay gate restarting the acks does not reset the order line's gap (game 287)", function()
	atTormentor(1300, true)
	local bot = GetTeamMember(1)
	-- Two at the spot: the gather is short, so the bot waits at the waiting spot; the mate there is the scout.
	for slot = 3, 5 do
		GetTeamMember(slot)._loc = Vector(0, 0, 0)
	end
	GetTeamMember(2)._loc = Vector(BOTTOM.x, BOTTOM.y, 0)
	bot._loc = Vector(BOTTOM_WAIT.x, BOTTOM_WAIT.y, 0)
	bot.Action_MoveToLocation = function() end
	GetDesire()
	bot.tormentor_state = true
	Stub.printed = {}
	-- Game 287 t=3039-3042: 14 thinks in 4 s, each with a new ack clock (X.RestartAcks, then X.ReadAcks).
	for i = 1, 14 do
		Stub.time = 1300 + i * 0.28
		bot._tormentorCallAt = (i % 2 == 0) and Stub.time or nil
		Think()
	end
	local waits = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "juggernaut order=wait", 1, true) then
			waits = waits + 1
		end
	end
	T.eq(waits, 1, "one order=wait line, not one per think")
end)

T.test("tormentor mode: a scout waits for a corner the Tormentor has not reached yet (game 286)", function()
	-- 25 s before day turns to night (1475 % 600 = 275): the call aims the night corner (top), where the Tormentor
	-- is not yet.
	atTormentor(1475, false)
	local bot = GetTeamMember(1)
	for slot = 2, 5 do
		GetTeamMember(slot)._loc = Vector(0, 0, 0)
	end
	-- At the empty spot, where it used to approach and hold by turns.
	bot._loc = Vector(TOP.x - 200, TOP.y, 0)
	bot.GetNearbyNeutralCreeps = function()
		return {}
	end
	local moves = {}
	bot.Action_MoveToLocation = function(_, loc)
		moves[#moves + 1] = loc
	end
	Stub.printed = {}
	GetDesire()
	for slot = 1, 5 do
		GetTeamMember(slot).tormentor_state = false
	end
	Think()
	T.eq(#moves, 1, "it walks")
	T.ok(dist2(moves[1], TOP_WAIT) <= 300 + 1, "to the waiting spot")
	local waits, holds, empty = 0, 0, 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "juggernaut order=wait", 1, true) then
			waits = waits + 1
		end
		if string.find(line, "order=hold", 1, true) or string.find(line, "order=approach", 1, true) then
			holds = holds + 1
		end
		if string.find(line, "seen-empty", 1, true) then
			empty = empty + 1
		end
	end
	T.eq(waits, 1, "[SHy-TORMENTOR] order=wait")
	T.eq(holds, 0, "no hold or approach at the empty spot")
	T.eq(empty, 0, "and no empty read: it is not there yet")
end)

T.test(
	"tormentor mode: a waiting bot on the gather ring's edge walks in instead of hitting the wave (game 276)",
	function()
		atTormentor(1300, true)
		local bot = GetTeamMember(1)
		-- Two at the spot: the gather is short, so the bot waits. The mate at the Tormentor is the closest, so the bot is
		-- not the scout who walks up to look.
		for slot = 3, 5 do
			GetTeamMember(slot)._loc = Vector(0, 0, 0)
		end
		GetTeamMember(2)._loc = Vector(BOTTOM.x, BOTTOM.y, 0)
		bot._loc = Vector(BOTTOM_WAIT.x + 1550, BOTTOM_WAIT.y, 0)
		local here = { x = bot._loc.x, y = bot._loc.y }
		T.ok(dist2(here, BOTTOM) > 800 and dist2(here, BOTTOM) < 1800, "in the old lane-creep band")
		local creep = Stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, hero = false })
		bot.GetNearbyLaneCreeps = function()
			return { creep }
		end
		local moves, attacks = {}, 0
		bot.Action_MoveToLocation = function(_, loc)
			moves[#moves + 1] = loc
		end
		bot.Action_AttackUnit = function()
			attacks = attacks + 1
		end
		GetDesire()
		bot.tormentor_state = true
		Think()
		T.eq(attacks, 0, "no creep from the ring's edge")
		T.eq(#moves, 1, "it walks to the waiting spot")
		T.ok(dist2(moves[1], BOTTOM_WAIT) <= 300 + 1, "around it")
		-- Inside the ring it may hit the creep while it waits.
		bot._loc = Vector(BOTTOM_WAIT.x + 1000, BOTTOM_WAIT.y, 0)
		Stub.time = 1300.5
		Think()
		T.eq(attacks, 1, "a creep in reach from inside the ring")
	end
)

T.test("tormentor rules: a started group goes on when an ally comes back to the call (game 295)", function()
	local _, R = load()
	T.ok(R.GoHolds(2955, 2955, 4, 2, 4, 2), "the four at the spot, Sniper on his way again: go on")
	T.ok(R.GoHolds(2955, 2955, 4, 2, 5, 3), "more there: go on")
	T.ok(not R.GoHolds(2955, 2955, 4, 2, 3, 2), "one left: the start rule again")
	T.ok(not R.GoHolds(2955, 2955, 4, 2, 4, 1), "a core left")
	T.ok(not R.GoHolds(2843, 2955, 4, 2, 4, 2), "an earlier call's start")
	T.ok(not R.GoHolds(nil, 2955, nil, nil, 4, 2), "never met")
	T.ok(not R.GoHolds(0, 0, 4, 2, 4, 2), "no call")
end)

T.test("tormentor mode: four gathered do not wait again for an ally who comes back (game 295)", function()
	atTormentor(1300, true)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local bot, mate, far, human = GetTeamMember(1), GetTeamMember(2), GetTeamMember(4), GetTeamMember(5)
	for slot = 1, 5 do
		GetTeamMember(slot).tormentor_kill_time = 0
	end
	-- Two cores and two supports at the waiting spot (the human too); the mate nearest the Tormentor is the scout.
	Fu.IsCore = function(unit)
		return unit == bot or unit == mate
	end
	bot._loc = Vector(BOTTOM_WAIT.x, BOTTOM_WAIT.y, 0)
	GetTeamMember(3)._loc = Vector(BOTTOM_WAIT.x + 50, BOTTOM_WAIT.y, 0)
	human._loc = Vector(BOTTOM_WAIT.x - 50, BOTTOM_WAIT.y, 0)
	mate._loc = Vector(BOTTOM.x - 500, BOTTOM.y, 0)
	far._loc = Vector(0, 0, 0)
	bot.Action_MoveToLocation = function() end
	GetDesire()
	Think()
	-- After the acks' first seconds the far bot has not answered: four are everyone coming, so they go.
	Stub.time = 1306
	Think()
	-- He comes back to the call: five are coming now, four are there.
	far.GetActiveMode = function()
		return BOT_MODE_ASSEMBLE_WITH_HUMANS or 15
	end
	Stub.time = 1310
	Think()
	local orders, held = {}, 0
	for _, line in ipairs(Stub.printed) do
		local order = string.match(line, "juggernaut order=([%w-]+)")
		if order ~= nil then
			orders[#orders + 1] = order
		end
		if string.find(line, "juggernaut go-held", 1, true) then
			held = held + 1
		end
	end
	T.eq(orders[#orders], "go", "they go: " .. table.concat(orders, ","))
	T.eq(held, 1, "[SHy-TORMENTOR] go-held once")
end)

T.test("tormentor rules: a call's clock counts from its first go, not from its start wait (game 301)", function()
	local _, R = load()
	local Rules = require(GetScriptDirectory() .. "/lib/systems/tormentor_rules")
	T.eq(R.ClockFrom(2212, nil), 2212, "still waiting: the call start (CLOCK_CAP holds)")
	T.eq(R.ClockFrom(2212, 2347), 2347, "it went at t=2347")
	T.eq(R.ClockFrom(2347, 2347), 2347, "went on its first frame")
	-- Game 301, Invoker: walk 24 s, 36 s held; the allies' old due time was before t=2291 (callSecs=139 at t=2351).
	local old = R.TimeoutStart(2212, 24, nil, 36, 60, 2289)
	T.ok(2351 - old > 60, "the old clock gave up at t=2351")
	local new = R.TimeoutStart(R.ClockFrom(2212, 2347), 24, nil, 0, 60, nil)
	T.ok(2351 - new <= 60, "the new one gives the bots their walk")
	local giveUp = Rules.TimeoutGiveUp(true, new, 2351, nil)
	T.ok(not giveUp, "no timeout 4 s after they set off")
	T.ok(Rules.TimeoutGiveUp(true, new, new + 61, nil), "and the 60 s still run after the walk")
	T.ok(
		not R.CLOCK_HOLDS.state_false_or_conditions_unmet,
		"the not-ready wait stays unheld: before the go it no longer counts anyway"
	)
end)

T.test("tormentor rules: a take that stops after a death or with most of ours hurt failed (game 303)", function()
	local _, R = load()
	-- Game 303 t=1743: four hit it, Techies died, three were under 0.5; then nobody hit it.
	T.eq(R.TakeFailed("drop", 4, 3, 1), "death", "the stop after Techies' death")
	T.eq(R.TakeFailed("wait", 4, 3, 1), nil, "not while they still hit it")
	-- Game 280 t=2161: Wisp died at the spot, the take ended 3 s later.
	T.eq(R.TakeFailed("taken", 3, 2, 1), nil, "a death and then the take")
	T.eq(R.TakeFailed("drop", 4, 3, 0), "hurt", "three of four hurt")
	T.eq(R.TakeFailed("drop", 4, 2, 0), nil, "half is not most")
	T.eq(R.TakeFailed("drop", 2, 0, 0), nil, "a stop with everybody healthy")
	T.eq(R.TakeFailed("drop", 0, 0, 0), nil, "nobody hit it")
	T.eq(R.FAILED_HP, 0.5, "the retreat's exempt-off line (hp < 0.5)")
end)

T.test("tormentor rules: no TP to a corner the call leaves before the bot is there (game 303)", function()
	local _, R = load()
	local Rules = require(GetScriptDirectory() .. "/lib/systems/tormentor_rules")
	-- Game 303 t=1790: the night half (top), 10 s before it moves to the bottom; the call aims at the bottom.
	T.eq(Rules.Half(1790), "night")
	T.eq(Rules.CornerLeft(1790), 10)
	T.ok(not R.TpCornerOk("night", 1790, 25, false), "the TP scrolls to the top corner")
	T.ok(R.TpCornerOk("day", 1790, 25, false), "to the call's corner, the next one")
	T.ok(R.TpCornerOk("night", 1700, 25, false), "100 s left: lands with 75 s to spare")
	T.ok(not R.TpCornerOk("night", 1740, 25, false), "60 s left: the call aims elsewhere before it lands")
	T.ok(R.TpCornerOk("night", 1790, 25, true), "they hit it there: it stays")
	T.ok(R.TpCornerOk(nil, 1790, 25, false), "no call read")
end)

T.test("tormentor tp: the TP-scroll rule reads the call's corner (game 303)", function()
	local bot = load()
	local TormentorTp = require(GetScriptDirectory() .. "/lib/systems/tormentor_tp")
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	bot._tormentorHalf = "day"
	local spot = TormentorTp.Spot(bot)
	T.eq(spot.x, Fu.GetTormentorLocation(GetTeam(), "day").x, "the call's corner")
	T.eq(TormentorTp.CornerHold(bot, 1790, 25), nil, "a TP to the next corner goes")
	bot._tormentorHalf = "night"
	T.eq(TormentorTp.CornerHold(bot, 1790, 25), 10, "one to the corner it leaves in 10 s waits")
	bot._tormentorStays = true
	T.eq(TormentorTp.CornerHold(bot, 1790, 25), nil, "unless they hit it there")
end)

T.test("tormentor mode: the call's corner is on the bot for the TP-scroll rule (game 303)", function()
	atTormentor(1760, true)
	local bot = GetTeamMember(1)
	GetDesire()
	T.eq(bot._tormentorHalf, "day", "40 s before the change it aims at the next corner")
	T.eq(bot._tormentorStays, false)
end)

-- Game 303 t=1735-1743 in the stub: two of ours hit it, then they stop. opts: start / finish (the seconds played, default
-- 1300 to 1310, the day corner), spot (default BOTTOM), changeAt (the death or the hurt, default start + 3), healAt
-- (the hurt are back to full HP).
local function failedTake(dies, hurtHp, hitOnUntil, killAt, opts)
	opts = opts or {}
	local start, finish, spot = opts.start or 1300, opts.finish or 1310, opts.spot or BOTTOM
	local changeAt = opts.changeAt or start + 3
	atTormentor(start, true)
	local bot, mate, human = GetTeamMember(1), GetTeamMember(2), GetTeamMember(5)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local loc = Vector(spot.x, spot.y, 0)
	local tormentor = Stub.newUnit({ name = "npc_dota_miniboss", team = TEAM_NEUTRAL, loc = loc, hero = false })
	human._loc = Vector(0, 0, 0)
	bot._loc, mate._loc = Vector(spot.x - 200, spot.y, 0), Vector(spot.x + 200, spot.y, 0)
	for _, member in ipairs({ bot, mate }) do
		member.GetNearbyNeutralCreeps = function()
			return tormentor._alive and { tormentor } or {}
		end
		member.GetAttackTarget = function()
			return tormentor
		end
	end
	Fu.IsAttacking = function(unit)
		return (unit == bot or unit == mate and mate._alive) and Stub.time <= hitOnUntil
	end
	Stub.printed = {}
	for time = start, finish do
		Stub.time = time
		if time == changeAt then
			if dies then
				mate._alive = false
			end
			if hurtHp ~= nil then
				bot._hp, mate._hp = bot._maxHp * hurtHp, mate._maxHp * hurtHp
			end
		end
		if opts.healAt ~= nil and time == opts.healAt then
			bot._hp, mate._hp = bot._maxHp, mate._maxHp
		end
		if killAt ~= nil and time == killAt then
			tormentor._alive = false
		end
		GetDesire()
	end
	local lines = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "give-up why=failed-take", 1, true) then
			lines[#lines + 1] = line
		end
	end
	return bot, mate, lines
end

T.test("tormentor mode: the call ends when the take stops after a death at the spot (game 303)", function()
	local bot, mate, lines = failedTake(true, nil, 1302, nil)
	T.eq(#lines, 1, "one give-up line")
	T.ok(string.find(lines[1] or "", "by=death hitters=2 hurt=0 dead=1", 1, true) ~= nil, lines[1])
	T.eq(bot.tormentor_state, false, "the call is over")
	T.ok((mate.tormentor_retry_at or 0) > 1308, "for the team, with a retry time")
	T.eq(bot.tormentor_kill_time, 100, "the kill time stays")
end)

T.test("tormentor mode: most of ours hurt when the take stops ends the call too (game 303)", function()
	local bot, _, lines = failedTake(false, 0.3, 1302, nil, { changeAt = 1302, healAt = 1306 })
	T.eq(#lines, 1, "one give-up line")
	T.ok(string.find(lines[1] or "", "by=hurt hitters=2 hurt=2 dead=0", 1, true) ~= nil, lines[1])
	T.eq(bot.tormentor_state, false, "hurt while they hit it, though healed when they stopped")
end)

T.test("tormentor mode: a take that stops as the call turns to the next corner is still judged (game 303)", function()
	-- The night half (top): hits until t=1749, so the stop (t=1755, 6 s on) and the turn (45 s left) are one frame.
	local bot, mate, lines = failedTake(true, nil, 1749, nil, { start = 1745, finish = 1758, spot = TOP })
	T.eq(#lines, 1, "one give-up line")
	T.ok(string.find(lines[1] or "", "by=death hitters=2 hurt=0 dead=1", 1, true) ~= nil, lines[1])
	T.ok(string.find(lines[1] or "", "t=1755", 1, true) ~= nil, "in the frame of the turn")
	T.eq(bot.tormentor_state, false, "the call is over, not on its way to the next corner")
	T.ok((mate.tormentor_retry_at or 0) > 1755)
end)

T.test("tormentor mode: a stop with everybody healthy, or a death and then the take, is no failed take", function()
	local bot, _, lines = failedTake(false, nil, 1302, nil)
	T.eq(#lines, 0, "healthy: no give-up")
	T.eq(bot.tormentor_state, true, "the call goes on")
	-- Game 280 t=2161: Wisp died at the spot and the take ended 3 s later.
	local killer, _, killLines = failedTake(true, nil, 1310, 1306)
	T.eq(#killLines, 0, "no failed take")
	T.eq(killer.tormentor_kill_time, 1306, "taken")
end)

T.test("tormentor mode: the seen-alive line names the bot that saw it (game 307)", function()
	atTormentor(1300, false)
	local bot, mate = GetTeamMember(1), GetTeamMember(2)
	local loc = Vector(BOTTOM.x, BOTTOM.y, 0)
	local tormentor = Stub.newUnit({ name = "npc_dota_miniboss", team = TEAM_NEUTRAL, loc = loc, hero = false })
	-- Game 307 t=1921: Sniper 13764 away printed it; Wisp's look at 261 had seen it.
	bot._loc = Vector(0, 0, 0)
	mate._loc = Vector(BOTTOM.x + 261, BOTTOM.y, 0)
	mate.tormentor_assume_blank_end = 1290 -- no guess (TakeRules.ASSUME_RETRY): only the look starts it
	bot.GetNearbyNeutralCreeps = function()
		return {}
	end
	mate.GetNearbyNeutralCreeps = function()
		return { tormentor }
	end
	Stub.printed = {}
	GetDesire()
	local line = nil
	for _, printed in ipairs(Stub.printed) do
		if string.find(printed, "seen-alive", 1, true) then
			line = printed
		end
	end
	local mateName = (string.gsub(mate:GetUnitName(), "npc_dota_hero_", ""))
	T.ok(line ~= nil, "[SHy-TORMENTOR] seen-alive")
	T.ok(string.find(line or "", "by=" .. mateName .. " byDist=261", 1, true) ~= nil, line)
	T.ok(string.find(line or "", "dist=9", 1, true) ~= nil, "dist= is the printer's own: " .. tostring(line))
	T.eq(bot.tormentor_state, true, "the look started the call")
end)

T.test("tormentor rules: a committed call holds the strength push for 20 s or until it ends (game 306)", function()
	local _, R = load()
	-- Game 306: committed by t=2664 (two TPs), the strength push came at t=2668, the give-up at t=2670.
	T.ok(R.CommitHolds(true, 2664, 2668), "4 s after the TPs: held")
	T.ok(not R.CommitHolds(false, 2664, 2670), "the call ended: free")
	T.ok(R.CommitHolds(true, 2664, 2664 + R.COMMIT_HOLD), "the last second")
	T.ok(not R.CommitHolds(true, 2664, 2664 + R.COMMIT_HOLD + 1), "20 s on")
	T.ok(not R.CommitHolds(true, nil, 2668), "never committed")
end)

T.test("strength push: a TP for a committed call holds the push and its joins (game 306)", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 2664 })
	local TormentorTp = require(GetScriptDirectory() .. "/lib/systems/tormentor_tp")
	local StrengthPush = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local mate = GetTeamMember(2)
	T.ok(mate ~= bot, "another hero")
	mate.tormentor_state = true
	TormentorTp.Stamp(mate)
	Stub.time = 2668
	local by, secs = TormentorTp.CommitBy(2668)
	T.eq(by, mate, "the bot that TP'd")
	T.eq(secs, 4)
	local state = StrengthPush.State(GetTeam())
	Stub.printed = {}
	TormentorTp.holdLogAt = {}
	T.ok(TormentorTp.StrengthHold(GetTeam(), 2668, "start"), "no window starts")
	local mateName = (string.gsub(mate:GetUnitName(), "npc_dota_hero_", ""))
	local logged = false
	for _, line in ipairs(Stub.printed) do
		if
			string.find(line, "strength-hold why=tormentor-call at=start", 1, true)
			and string.find(line, "secs=4", 1, true)
		then
			logged = true
		end
	end
	T.ok(logged, "[SHy-PUSH] strength-hold line naming " .. mateName)
	mate.tormentor_state = false
	T.ok(not TormentorTp.StrengthHold(GetTeam(), 2670, "start"), "the call ended at t=2670: free")
	-- A window that is on already takes no bot on the call.
	state.active, state.lane, state.kind, state.lastTick, state.startedAt = true, 2, "late-even", 2668, 2600
	bot._level = 20 -- a joiner is level 6+ (Joins)
	TormentorTp.Commit(bot, 2666)
	T.eq(StrengthPush.LaneDesire(bot, 2, 0.3), StrengthPush.FLOOR, "off the call it joins")
	bot.tormentor_state = true
	T.eq(StrengthPush.LaneDesire(bot, 2, 0.3), 0.3, "on the committed call it keeps its own push desire")
end)

T.test("tormentor rules: farm holds once the call is made for the bot, and a finishing bot is coming", function()
	local _, R = load()
	-- Headless 306 t=2653-2670: Bloodseeker and Puck picked camps on a running call.
	T.ok(R.FarmHoldOn(true, 2653), "the call is on and its acks run")
	T.ok(not R.FarmHoldOn(true, nil), "a call that waits for busy or dead allies holds no farm")
	T.ok(not R.FarmHoldOn(false, 2653), "no call")
	T.ok(R.FinishComing(2667, 2667.5), "finishing its camp now")
	T.ok(not R.FinishComing(2667, 2667 + R.FINISH_COMING + 0.5), "a stale stamp")
	T.ok(not R.FinishComing(nil, 2667), "never finished one")
end)

T.test("farm: the Tormentor hold goes through the camp finish, not the hard exits (game 306)", function()
	local FarmRules = require(GetScriptDirectory() .. "/lib/systems/farm_rules")
	T.ok(not FarmRules.FINISH_HARD_EXIT.tormentor_call, "its own exit reason, not early_exit")
	local quick = { n = 1, hp = 300, maxHp = 1000, dps = 150, botHp = 0.9, dist = 200, laning = false }
	quick.desire = BOT_MODE_DESIRE_VERYLOW
	T.eq(FarmRules.FinishFloor(quick), FarmRules.FINISH_FLOOR, "the hold's low desire: a 2 s camp is finished")
	quick.desire = 0
	T.eq(FarmRules.FinishFloor(quick), nil, "desire 0 would be a hard stop (the trap)")
	local src = T.read("bots/mode_farm_generic.lua")
	local dead = string.find(src, 'bot._farmExitReason = "dead"', 1, true)
	local hold = string.find(src, 'bot._farmExitReason = "tormentor_call"', 1, true)
	T.ok(dead ~= nil and hold ~= nil and hold > dead, "after the hard exits")
	-- The 3 s farm lock (0.7 of the last farm desire, in GetDesire after this helper) would lift the low desire back.
	local block = string.sub(src, hold or 1, (hold or 1) + 300)
	T.ok(string.find(block, "bot._farmCommitFloor = nil", 1, true) ~= nil, "the hold clears the 3 s farm lock")
	T.ok(
		string.find(
			src,
			"#alliesAtTormentor >= 2 and bot.tormentor_state == true and bot._tormentorCallOn == nil",
			1,
			true
		) ~= nil,
		"the early exit no longer cuts a finish on a running call"
	)
	T.ok(string.find(src, "farm-hold act=%s why=%s left=%.1f", 1, true) ~= nil, "the log line")
end)

T.test("tormentor mode: an ally finishing its camp for the call counts as coming (game 306)", function()
	local human, reason, _, _, spot = atTormentor(1300, true)
	local mate = GetTeamMember(2)
	human.ping = { time = GameTime(), location = spot, normal_ping = true }
	T.eq(reason(), "do_tormentor", "the call goes")
	local bot = GetTeamMember(1)
	local before = bot._tormentorAnswered
	Stub.time = 1301
	mate._tormentorFinishAt = 1301
	reason()
	T.eq(bot._tormentorAnswered, before + 1, "the finishing ally answers")
	Stub.time = 1303
	reason()
	T.eq(bot._tormentorAnswered, before, "not with an old stamp")
end)

T.test("tormentor mode: farm's hold follows the call through its stays, not the acks (game 314)", function()
	local human, reason, _, _, spot = atTormentor(1300, true)
	local R = require(GetScriptDirectory() .. "/lib/systems/tormentor_take_rules")
	local bot = GetTeamMember(1)
	T.eq(bot._tormentorCallOn, nil, "no go mark before the call goes")
	human.ping = { time = GameTime(), location = spot, normal_ping = true }
	T.eq(reason(), "do_tormentor", "the call goes")
	T.eq(bot._tormentorCallOn, 1300, "the go mark")
	-- Game 314 t=1699: a stay (X.RestartAcks) clears the acks' start; the call is still on.
	bot._tormentorCallAt = nil
	T.ok(R.FarmHoldOn(bot.tormentor_state, bot._tormentorCallOn), "farm still holds")
	local src = T.read("bots/mode_assemble_with_humans_generic.lua")
	local restartAt = string.find(src, "function X.RestartAcks()", 1, true)
	local restart = string.sub(src, restartAt or 1, (restartAt or 1) + 200)
	T.ok(string.find(restart, "_tormentorCallOn", 1, true) == nil, "a stay does not clear the go mark")
	-- The call ends: the mark goes with it.
	for slot = 1, 5 do
		GetTeamMember(slot).tormentor_state = false
		GetTeamMember(slot).tormentor_retry_at = 1400 -- given up: no new call in this frame
	end
	Stub.time = 1302
	reason()
	T.eq(bot._tormentorCallOn, nil, "cleared with the call")
	T.ok(not R.FarmHoldOn(bot.tormentor_state, bot._tormentorCallOn))
end)

T.test("farm: a held farm without a finish returns no desire and logs each act once per call (game 314)", function()
	local src = T.read("bots/mode_farm_generic.lua")
	local noteAt = string.find(src, "function FarmMode.TormentorHoldNote(desire, floored)", 1, true)
	T.ok(noteAt ~= nil, "the note")
	local note = string.sub(src, noteAt or 1, (noteAt or 1) + 1800)
	T.ok(
		string.find(note, 'local final = act == "finish" and floored or BOT_MODE_DESIRE_NONE', 1, true) ~= nil,
		"no desire unless the camp finish floors it: farm's Think picks no camp"
	)
	T.ok(
		string.find(note, "act == bot._farmHoldAct and bot._tormentorCallOn == bot._farmHoldCall", 1, true) ~= nil,
		"the line once per act and call"
	)
	T.ok(string.find(src, "return FarmMode.TormentorHoldNote(desire, floored)", 1, true) ~= nil, "GetDesire returns it")
end)

-- Headless 314 t=3451-3466: Sniper and Techies TP'd for the call, the base defence took Techies at t=3463 and the call
-- ended `give-up why=declined` with Techies in declined=. Headless 315: four bots travelled at t=2209, a Roshan call
-- took them at t=2223, and all four were in declined= at t=2241.
T.test(
	"tormentor rules: an ally that went for the call is away or pulled, never declined (headless 314, 315)",
	function()
		local _, R = load()
		T.eq(R.WentAck(false, nil, 3463, 3466), nil, "never went: the old read")
		T.eq(R.WentAck(false, "defend_mid", 3463, 3466), nil, "never went, in a defence: the old read")
		T.eq(R.WentAck(true, nil, 3463, 3466), "away", "a mode flip on the way: it still counts")
		T.eq(R.WentAck(true, nil, nil, 3466), "away", "just left")
		T.eq(R.WentAck(true, nil, 3466 - R.AWAY_GRACE, 3466), "away", "out for AWAY_GRACE")
		T.eq(R.WentAck(true, nil, 3466 - R.AWAY_GRACE - 1, 3466), "pulled", "out longer")
		T.eq(R.WentAck(true, "defend_mid", 3463, 3466), "pulled", "game 314: Techies in the base defence")
		T.eq(R.WentAck(true, "roshan", 2223, 2241), "pulled", "game 315: the Roshan call above the call's desire")
		T.eq(R.GiveUpWhy({}), "declined", "nobody who went was pulled")
		T.eq(R.GiveUpWhy(nil), "declined")
		local why, by = R.GiveUpWhy({ "defend_mid" })
		T.eq(why, "pulled", "game 314")
		T.eq(by, "defend_mid")
		why, by = R.GiveUpWhy({ "roshan", "roshan", "roshan", "roshan" })
		T.eq(why, "pulled", "game 315")
		T.eq(by, "roshan")
		why, by = R.GiveUpWhy({ "farm", "defend_bot" })
		T.eq(by, "defend_bot", "a defence names the pull first")
	end
)

T.test(
	"tormentor mode: a bot that TP'd for the call shows as away or pulled in the gather line (headless 314)",
	function()
		atTormentor(1300, true)
		local bot = GetTeamMember(1)
		for slot = 3, 5 do
			GetTeamMember(slot)._loc = Vector(0, 0, 0)
		end
		GetTeamMember(2)._loc = Vector(BOTTOM.x, BOTTOM.y, 0)
		bot._loc = Vector(BOTTOM_WAIT.x, BOTTOM_WAIT.y, 0)
		bot.Action_MoveToLocation = function() end
		GetDesire()
		bot.tormentor_state = true
		bot._tormentorCallAt = 1300
		local function name(slot)
			return (string.gsub(GetTeamMember(slot):GetUnitName(), "npc_dota_hero_", ""))
		end
		-- Slot 3 TP'd for the call and went to a base defence; slot 4 TP'd and is in farm at a low desire.
		local defender, farmer = GetTeamMember(3), GetTeamMember(4)
		for _, member in ipairs({ defender, farmer }) do
			member._tormentorCallOn, member._tormentorTpCall = 1290, 1290
		end
		setMode(defender, BOT_MODE_DEFEND_TOWER_MID or 12)
		setMode(farmer, BOT_MODE_FARM or 17)
		farmer.GetActiveModeDesire = function()
			return 0.2
		end
		local function gatherLine()
			bot._tormentorAckLogAt = nil
			Stub.printed = {}
			Think()
			for _, line in ipairs(Stub.printed) do
				if string.find(line, "juggernaut gather ", 1, true) then
					return line
				end
			end
			return ""
		end
		Stub.time = 1307
		local line = gatherLine()
		T.ok(
			string.find(line, "pulled=" .. name(3) .. ":defend_mid", 1, true) ~= nil,
			"the defender is pulled: " .. line
		)
		T.ok(string.find(line, "away=" .. name(4) .. ":farm", 1, true) ~= nil, "the farmer still counts: " .. line)
		local declined = string.match(line, "declined=(%S+)") or ""
		T.ok(string.find(declined, name(3), 1, true) == nil, "the defender is not declined")
		T.ok(string.find(declined, name(4), 1, true) == nil, "nor the farmer")
		-- Out of our mode longer than AWAY_GRACE: the farmer is pulled too.
		local R = require(GetScriptDirectory() .. "/lib/systems/tormentor_take_rules")
		Stub.time = 1307 + R.AWAY_GRACE + 1
		line = gatherLine()
		T.ok(string.find(line, name(4) .. ":farm", 1, true) ~= nil, "still named with its mode: " .. line)
		T.ok(string.find(line, "away=-", 1, true) ~= nil, "no longer counted: " .. line)
		-- A TP for an older call does not count.
		farmer._tormentorTpCall = 1100
		bot._tormentorWent = nil
		line = gatherLine()
		T.ok(string.find(string.match(line, "declined=(%S+)") or "", name(4), 1, true) ~= nil, "old TP: declined")
	end
)

T.test("tormentor mode: the give-up names the pull, and the TP stamp keeps its call (headless 314)", function()
	local src = T.read("bots/mode_assemble_with_humans_generic.lua")
	T.ok(string.find(src, "give-up why=%s by=%s", 1, true) ~= nil, "the give-up line")
	T.ok(string.find(src, "return BOT_MODE_DESIRE_NONE, X.GiveUpDeclined(acks)", 1, true) ~= nil, "its own reason")
	T.ok(string.find(src, '"tormentor_pulled"', 1, true) ~= nil, "tormentor_pulled")
	local tp = T.read("bots/lib/systems/tormentor_tp.lua")
	T.ok(string.find(tp, "bot._tormentorTpCall = bot._tormentorCallOn", 1, true) ~= nil, "the stamp names the call")
	local clearAt = string.find(tp, "local function Clear(bot)", 1, true)
	local clear = string.sub(tp, clearAt or 1, (clearAt or 1) + 200)
	T.ok(string.find(clear, "_tormentorTpCall", 1, true) == nil, "the channel watch keeps it")
end)

-- #495 Q31 (maintainer 2026-12-29): a Roshan call waits 20 s after a Tormentor call commits. Game 322 t=1935-1955: three
-- TPs for Radiant's call at t=1935-1936, a Roshan window call at t=1952 and team-call 0.96 at t=1953 took all four,
-- `give-up why=pulled by=roshan` at t=1955.
T.test("tormentor rules: a Roshan call waits for a committed Tormentor call (Q31, game 322)", function()
	local _, R = load()
	T.eq(R.RoshanHoldWhy(0.96, true, false, false), "tormentor-call", "t=1953: team-call 0.96, 17 s after the TPs")
	T.eq(R.RoshanHoldWhy(0.96, false, false, false), nil, "no commit holds")
	T.eq(R.RoshanHoldWhy(0, true, false, false), nil, "no Roshan desire")
	T.eq(R.RoshanHoldWhy(nil, true, false, false), nil, "no answer")
	T.eq(R.RoshanHoldWhy(0.96, true, "ping", false), nil, "a human's Roshan order goes first")
	T.eq(R.RoshanHoldWhy(0.96, true, false, true), nil, "a committed Roshan take goes on")
end)

-- #495 Q50 (maintainer 2026-12-29): a committed call renews its 20 s hold while 3+ bots stand at the Tormentor with
-- order=go. Game 322 t=2056-2110: three TPs at t=2056 (hold to t=2076), `order=go here=5/5` at t=2100 (997-1263 from the
-- Tormentor, 37-416 from the waiting spot), strength push at t=2102, `give-up why=pulled by=push_top` at t=2110.
T.test("tormentor rules: the group at go renews the commit (Q50, game 322 t=2100)", function()
	local _, R = load()
	T.ok(R.GoFresh(2100, 2045, 2045, 2100.5), "this call, fresh")
	T.ok(not R.GoFresh(2100, 1925, 2045, 2100.5), "a go of the call before")
	T.ok(not R.GoFresh(2100, 2045, 2045, 2100 + R.GO_FRESH + 0.1), "stale")
	T.ok(not R.GoFresh(nil, 2045, 2045, 2100), "never at go")
	T.ok(not R.GoFresh(2100, nil, nil, 2100), "no call")
	T.ok(R.CommittedThisCall(2056, 2045), "t=2056: the TPs for this call")
	T.ok(not R.CommittedThisCall(1935, 2045), "the TPs of the call before")
	T.ok(not R.CommittedThisCall(nil, 2045), "never committed")
	T.ok(R.GoRenews(5, true), "t=2100: five at go")
	T.ok(R.GoRenews(3, true), "three")
	T.ok(not R.GoRenews(2, true), "two")
	T.ok(not R.GoRenews(5, false), "a call that never committed")
	T.ok(not R.CommitHolds(true, 2056, 2102), "the TPs' commit alone ran out at t=2076")
	T.ok(R.CommitHolds(true, 2100, 2102), "renewed at t=2100, it holds the t=2102 push")
end)

T.test("tormentor tp: three bots at go renew the hold, and the Roshan call waits (Q31 / Q50, game 322)", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 2056 })
	local Tp = require(GetScriptDirectory() .. "/lib/systems/tormentor_tp")
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		member.tormentor_state = true
		member._tormentorCallOn = 2045
	end
	local mate = GetTeamMember(2)
	Tp.Stamp(mate)
	local function lines(pattern)
		local found = {}
		for _, line in ipairs(Stub.printed) do
			if string.find(line, pattern, 1, true) then
				found[#found + 1] = line
			end
		end
		return found
	end
	Stub.printed = {}
	Stub.time = 2070
	T.eq(Tp.RoshanHold(bot, 2070, 0.96), 0, "14 s after the TPs: the Roshan call is held")
	T.eq(#lines("tormentor-hold why=tormentor-call"), 1, "[SHy-ROSH] tormentor-hold")
	T.ok(string.find(lines("tormentor-hold")[1] or "", "secs=14", 1, true) ~= nil, "secs since the commit")
	T.eq(Tp.RoshanHold(bot, 2071, 0.96), 0, "still held")
	T.eq(#lines("tormentor-hold"), 1, "one line in 10 s per team")
	T.eq(Tp.RoshanHold(bot, 2071, 0), 0, "no desire: nothing to hold")
	bot._roshCommitUntil = 2075
	T.eq(Tp.RoshanHold(bot, 2071, 0.96), 0.96, "a committed Roshan take goes on")
	bot._roshCommitUntil = nil
	-- Mid-take with the commit run out (an enemy near, one hitter): in the Roshan mode hitting him, it goes on.
	bot._attackTarget = Stub.newUnit({ name = "npc_dota_roshan", team = TEAM_NEUTRAL, hero = false })
	setMode(bot, BOT_MODE_ROSHAN)
	T.eq(Tp.RoshanHold(bot, 2071, 0.96), 0.96, "a bot hitting Roshan in the Roshan mode goes on")
	setMode(bot, BOT_MODE_FARM or 17)
	T.eq(Tp.RoshanHold(bot, 2071, 0.96), 0, "Roshan as a target outside the Roshan mode does not count")
	bot._attackTarget = nil
	local HumanOrders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local teamRoshCall = HumanOrders.TeamRoshCall
	HumanOrders.TeamRoshCall = function()
		return "ping"
	end
	local ok, held = pcall(Tp.RoshanHold, bot, 2071, 0.96)
	HumanOrders.TeamRoshCall = teamRoshCall
	T.ok(ok, tostring(held))
	T.eq(held, 0.96, "a human's Roshan ping goes first")
	Stub.time = 2080
	T.eq(Tp.RoshanHold(bot, 2080, 0.96), 0.96, "24 s after the TPs the hold ran out")
	-- t=2100: two at go renew nothing; the third does.
	Stub.time = 2100
	T.ok(not Tp.RenewGo(GetTeamMember(1), 2100), "one at go")
	T.ok(not Tp.RenewGo(GetTeamMember(3), 2100), "two at go")
	T.ok(Tp.RenewGo(GetTeamMember(4), 2100), "three at go: renewed")
	local renew = lines("commit-renew")
	T.eq(#renew, 1, "[SHy-TORMENTOR] commit-renew")
	T.ok(string.find(renew[1] or "", "go=3 since=44", 1, true) ~= nil, "since the TPs at t=2056: " .. (renew[1] or ""))
	T.eq(Tp.RoshanHold(bot, 2102, 0.96), 0, "t=2102: held again")
	T.ok(Tp.CommitBy(2102) ~= nil, "the strength push reads the same commit")
	-- A go of the call before, or the call's end, renews nothing.
	local other = Stub.reset({ hero = "npc_dota_hero_lich", time = 2200 })
	Tp = require(GetScriptDirectory() .. "/lib/systems/tormentor_tp")
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		member.tormentor_state = true
		member._tormentorCallOn = 2190
		member._tormentorGoAt, member._tormentorGoCall = 2200, 2190
	end
	T.ok(not Tp.RenewGo(other, 2200), "five at go, but the call never committed")
	GetTeamMember(2)._tormentorCommitAt = 2100
	other._tormentorRenewCheckAt = nil
	T.ok(not Tp.RenewGo(other, 2200), "a commit of an older call")
	other.tormentor_state = false
	other._tormentorRenewCheckAt = nil
	T.ok(not Tp.RenewGo(other, 2200), "no call")
end)

T.test("tormentor mode: the wait near their Ancient or at Roshan restarts the acks and the away clock (Q32)", function()
	local src = T.read("bots/mode_assemble_with_humans_generic.lua")
	local gate = string.find(src, 'return BOT_MODE_DESIRE_NONE, "near_enemy_ancient_or_rosh"', 1, true)
	T.ok(gate ~= nil, "the wait")
	local before = string.sub(src, (gate or 1) - 120, gate or 1)
	T.ok(string.find(before, "X.RestartAcks()", 1, true) ~= nil, "restarts the acks like the other stays")
	T.ok(string.find(src, "stay why=%s restart=yes", 1, true) ~= nil, "its stay line")
	local restartAt = string.find(src, "function X.RestartAcks()", 1, true)
	local restart = string.sub(src, restartAt or 1, (restartAt or 1) + 400)
	T.ok(string.find(restart, "wentRead.awayAt[i] = nil", 1, true) ~= nil, "the away clock starts again")
	T.ok(string.find(src, "X.TormentorTp.RenewGo(bot, DotaTime())", 1, true) ~= nil, "Think's go side renews (Q50)")
	local rosh = T.read("bots/mode_roshan_generic.lua")
	local holdAt = string.find(rosh, "TormentorTp.RoshanHold(bot, DotaTime(), desire)", 1, true)
	local finalAt = string.find(rosh, "bot._roshFinal = type(desire)", 1, true)
	T.ok(holdAt ~= nil and finalAt ~= nil and holdAt < finalAt, "the Roshan hold wraps inside the final answer (Q31)")
end)

T.test("farm: no camp pick while the Tormentor call holds farm (#497 item 58, game 322)", function()
	local src = T.read("bots/mode_farm_generic.lua")
	-- The guard is in the pick's wrapper, so every path of the pick sits out (the desire's top pick ran before the hold).
	local wrapAt = string.find(src, "PickCamp = function(camps, why)", 1, true)
	local wrap = string.sub(src, wrapAt or 1, (wrapAt or 1) + 2000)
	local guard = string.find(wrap, "if FarmMode.TormentorPickHeld() then", 1, true)
	local base = string.find(wrap, "pcall(BasePickCamp, camps, why)", 1, true)
	T.ok(wrapAt ~= nil and guard ~= nil, "the pick's wrapper asks the hold")
	T.ok(base ~= nil and guard < base, "before the pick itself")
	T.ok(string.find(wrap, "return preferredCamp", 1, true) ~= nil, "a camp being finished keeps its pick")
	local fnAt = string.find(src, "function FarmMode.TormentorPickHeld()", 1, true)
	local fn = string.sub(src, fnAt or 1, (fnAt or 1) + 500)
	T.ok(string.find(fn, "FarmHoldOn(bot.tormentor_state, bot._tormentorCallOn)", 1, true) ~= nil, "the hold's rule")
	T.ok(string.find(fn, "farm-hold act=no-pick why=call", 1, true) ~= nil, "its line")
end)

-- PR #497 question A (maintainer 2026-12-29, "the others lgtm with default answers"): the hold lasts until the latest
-- due time of the bots on the call, at most 60 s. Game 322's 32:15 call: TPs at t=1935-1936 (Techies `tp for=tormentor
-- eta=30`, Magnus eta=25), a Roshan window call at t=1952, team-call at t=1953, `give-up why=pulled by=roshan` at t=1955.
T.test("tormentor rules: the hold lasts until the bots on the call are due, at most 60 s (game 322 32:15)", function()
	local _, R = load()
	local due = 1935 + 30
	T.eq(R.CommitHoldUntil(1935, due), 1965, "until Techies is due")
	T.ok(R.CommitHolds(true, 1935, 1956, due), "t=1956: the 20 s alone ran out, the due time holds")
	T.ok(R.CommitHolds(true, 1935, 1965, due), "the due second")
	T.ok(not R.CommitHolds(true, 1935, 1966, due), "after it")
	T.eq(R.CommitHoldUntil(1935, 1935 + 200), 1935 + R.COMMIT_HOLD_MAX, "at most 60 s")
	T.eq(R.CommitHoldUntil(1935, 1930), 1935 + R.COMMIT_HOLD, "all there already: the 20 s floor")
	T.eq(R.CommitHoldUntil(1935, nil), 1935 + R.COMMIT_HOLD, "no due time read: 20 s")
	T.ok(not R.CommitHolds(false, 1935, 1950, due), "the call ended")
end)

T.test("tormentor tp: the commit's hold reads the latest due time of the living bots on the call", function()
	Stub.reset({ hero = "npc_dota_hero_lich", time = 1935 })
	local Tp = require(GetScriptDirectory() .. "/lib/systems/tormentor_tp")
	for slot = 1, 5 do
		GetTeamMember(slot).tormentor_state = true
		GetTeamMember(slot)._tormentorCallOn = 1925
	end
	local techies, magnus = GetTeamMember(3), GetTeamMember(4)
	techies.tormentor_due_at, magnus.tormentor_due_at = 1965, 1961
	Tp.Commit(GetTeamMember(2), 1935)
	T.eq(Tp.LatestDue(), 1965, "the latest one")
	local by, secs, untilAt = Tp.CommitBy(1956)
	T.eq(by, GetTeamMember(2), "held at t=1956")
	T.eq(secs, 21)
	T.eq(untilAt, 1965)
	T.ok(Tp.RoshanHold(Stub.bot, 1956, 0.96) == 0, "the t=1953 Roshan call is still held at t=1956")
	techies.tormentor_state = false
	T.eq(Tp.LatestDue(), 1961, "a bot off the call does not count")
	T.eq(Tp.CommitBy(1963), nil, "after Magnus's due time")
end)

-- PR #497 question B: a bot clearing a wave at our tower keeps the claim and counts as away. Game 322 t=1784-1799:
-- Sniper's claim at our bottom T2 (`wave-claim-keep kind=core`) and `declined=sniper` at t=1799.
T.test("tormentor rules: a wave claim at our tower is away, not declined (game 322 t=1790)", function()
	local _, R = load()
	T.ok(R.WaveClaimAway(1790, 1790), "the claim's frame")
	T.ok(R.WaveClaimAway(1790, 1790 + R.CLAIM_FRESH), "within the stamp's second")
	T.ok(not R.WaveClaimAway(1790, 1790 + R.CLAIM_FRESH + 0.1), "the claim ended")
	T.ok(not R.WaveClaimAway(nil, 1790), "no claim")
	T.ok(not R.WaveClaimAway(1791, 1790), "a stamp from the future")
	local src = T.read("bots/mode_assemble_with_humans_generic.lua")
	T.ok(string.find(src, "X.TakeRules.WaveClaimAway(member._waveClaimDesireAt, now)", 1, true) ~= nil, "the ack read")
	T.ok(string.find(src, '.. ":wave-claim"', 1, true) ~= nil, "named in away=")
	local farm = T.read("bots/mode_farm_generic.lua")
	T.ok(string.find(farm, "farm-hold act=wave-claim why=tower kind=%s lane=%s", 1, true) ~= nil, "the claim's line")
end)

-- #495 item 22: a committed call holds the group push of the bots on it. Game 328 t=1806-1811: Magnus TP'd to the bottom
-- T1 for the call, and at t=1809 four of the call's bots `group-join lane=3 why=ahead+outer desire=0.75` (the call
-- answers 0.60); `give-up why=pulled by=push_bot` at t=1811.
T.test("tormentor rules: the push is held under the bot's own call desire (item 22, game 328 t=1809)", function()
	local _, R = load()
	local cap = 0.6 / R.PUSH_HOLD_FACTOR - R.PUSH_HOLD_MARGIN
	T.eq(R.PushHoldCap(0.75, 0.6, 1809, 1809), cap, "t=1809: the group-join under the call")
	T.ok(cap * 1.1 < 0.6, "a push that runs already (read at 1.1 times) loses too")
	T.eq(R.PushHoldCap(0.55, 0.6, 1809, 1809), cap, "a running push just under the call is held as well")
	T.eq(R.PushHoldCap(0.4, 0.6, 1809, 1809), nil, "a push under the cap is left as it is")
	T.eq(R.PushHoldCap(0.75, 0, 1809, 1809), nil, "a call that yields (push window, a stay) holds nothing")
	T.eq(R.PushHoldCap(0.75, 0.6, 1807, 1809), nil, "a stale call desire holds nothing")
	T.eq(R.PushHoldCap(0.75, 0.6, nil, 1809), nil, "never read")
	T.eq(R.PushHoldCap(nil, 0.6, 1809, 1809), nil, "no push desire")
	T.eq(R.PushHoldCap(0.75, 0.02, 1809, 1809), 0, "never under 0")
end)

T.test("tormentor tp: a bot on a committed call keeps off the group push (item 22, game 328)", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 1806 })
	local Tp = require(GetScriptDirectory() .. "/lib/systems/tormentor_tp")
	local StrengthPush = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		member.tormentor_state = true
		member._tormentorCallOn = 1791
	end
	local mate = GetTeamMember(2)
	T.ok(mate ~= bot, "another hero")
	Tp.Stamp(mate)
	Stub.time = 1809
	bot._tormentorDesireNow, bot._tormentorDesireAt = 0.6, 1809
	Stub.printed = {}
	local desire, held = Tp.PushHold(bot, 3, 0.75)
	T.ok(held, "held 3 s after the TP")
	local R = require(GetScriptDirectory() .. "/lib/systems/tormentor_take_rules")
	local cap = 0.6 / R.PUSH_HOLD_FACTOR - R.PUSH_HOLD_MARGIN
	T.eq(desire, cap, "under the call's desire")
	local lines = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "push-hold why=tormentor-call lane=3", 1, true) then
			lines[#lines + 1] = line
		end
	end
	T.eq(#lines, 1, "[SHy-PUSH] push-hold line")
	T.ok(string.find(lines[1] or "", "was=0.75", 1, true) ~= nil, "with the push desire it held")
	T.eq(StrengthPush.LaneDesire(bot, 3, 0.75), cap, "every push mode's desire goes through it")
	Tp.PushHold(bot, 3, 0.75)
	local count = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "push-hold", 1, true) then
			count = count + 1
		end
	end
	T.eq(count, 1, "one line in 5 s per bot")
	T.eq(select(2, Tp.PushHold(bot, 3, 0.4)), false, "a push under the cap is not held")
	bot._tormentorDesireNow = 0
	T.eq(select(2, Tp.PushHold(bot, 3, 0.75)), false, "the call yields: the push goes")
	bot._tormentorDesireNow = 0.6
	bot.tormentor_state = false
	T.eq(select(2, Tp.PushHold(bot, 3, 0.75)), false, "off the call")
	bot.tormentor_state = true
	Stub.time = 1806 + 61
	bot._tormentorDesireAt = Stub.time
	T.eq(select(2, Tp.PushHold(bot, 3, 0.75)), false, "the commit's hold ran out")
	local src = T.read("bots/mode_assemble_with_humans_generic.lua")
	T.ok(
		string.find(src, "bot._tormentorDesireNow = RemapValClamped(Fu.GetHP(bot), 0, 0.8, 0, desire)", 1, true) ~= nil,
		"the mode publishes the answer the engine gets"
	)
end)
