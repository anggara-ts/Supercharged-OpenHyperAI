-- bots/lib/systems/strength_rules.lua (the strength push decision, lane pick and window end) and a smoke run of
-- bots/lib/systems/strength_push.lua on the stub API (#12).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	return require(GetScriptDirectory() .. "/lib/systems/strength_rules")
end

-- Game 074, ~45:00 (t=2702-2746, the per-minute CS lines of the bots): Radiant alchemist 15577 (lvl 18), puck 13446 (18),
-- spirit_breaker 11801 (16), largo 9567 (16) + the human Leshrac (no CS line; ~12000 and level 17 assumed here);
-- Dire undying 15478 (20), wisp 14006 (19), phantom_assassin 18187 (22), winter_wyvern 11583 (18), dark_willow
-- 9891 (19). Radiant was behind: the strength push must hold back there.
local RADIANT_NW = 15577 + 13446 + 11801 + 9567 + 12000
local DIRE_NW = 15478 + 14006 + 18187 + 11583 + 9891
local RADIANT_LVL = (18 + 18 + 16 + 16 + 17) / 5
local DIRE_LVL = (20 + 19 + 22 + 18 + 19) / 5

-- NONE leaves a field unset (a nil in the override table would be skipped by pairs).
local NONE = {}
local function inputs(over)
	local i = {
		laning = false,
		baseThreat = false,
		defendPing = false,
		defendDesire = 0.1,
		aliveUs = 5,
		aliveThem = 5,
		ourNw = RADIANT_NW,
		theirNw = DIRE_NW,
		ourLvl = RADIANT_LVL,
		theirLvl = DIRE_LVL,
		aegis = false,
		ultsReady = 2,
		ultsTotal = 3,
	}
	for k, v in pairs(over or {}) do
		if v == NONE then
			i[k] = nil
		else
			i[k] = v
		end
	end
	return i
end

T.test("strength: game 074 Radiant (behind 2.6 levels and 10% net worth) does not push", function()
	local R = rules()
	local ok, why = R.Decide(inputs())
	T.eq(ok, false, "no strength push")
	T.eq(why, "behind-lvl", "held back by the level deficit")
	-- The enemy net worth is a lower bound (items seen): an under-read that looks like a big lead must not open it.
	ok, why = R.Decide(inputs({ theirNw = 30000 }))
	T.eq(ok, false, "under-read enemy net worth: still no push")
	T.eq(why, "behind-lvl", "levels gate the net worth read")
	ok, why = R.Decide(inputs({ theirNw = NONE }))
	T.eq(ok, false, "net worth unknown: no push")
	T.eq(why, "behind-lvl", "levels only")
end)

T.test("strength: game 074 Dire (2.6 levels and 11% net worth ahead) pushes, by levels", function()
	local R = rules()
	local ok, lead, nwPct, lvlLead = R.Decide(inputs({
		ourNw = DIRE_NW,
		theirNw = RADIANT_NW,
		ourLvl = DIRE_LVL,
		theirLvl = RADIANT_LVL,
	}))
	T.eq(ok, true, "strength push")
	T.eq(lead, "lvl", "the level lead opens it (11% net worth is under 20%)")
	T.near(nwPct, 0.108, 0.01, "net worth lead")
	T.near(lvlLead, 2.6, 0.01, "level lead")
	local okUlts, why = R.Decide(inputs({
		ourNw = DIRE_NW,
		theirNw = RADIANT_NW,
		ourLvl = DIRE_LVL,
		theirLvl = RADIANT_LVL,
		ultsReady = 1,
		ultsTotal = 3,
	}))
	T.eq(okUlts, false, "1 of 3 core ultimates ready: no push")
	T.eq(why, "ults", "skip reason")
end)

T.test("strength: an enemy's item read is his latest, not his highest (#533, game 243)", function()
	local R = rules()
	-- Game 243, t=5102-5138: each team read the other 5-7% richer than it read itself, from the kept highest read.
	local value, peak = R.EnemyItemsRead(21000, { value = 23500, peak = 23500 })
	T.eq(value, 21000, "sold or used items: the latest read counts")
	T.eq(peak, 23500, "the highest read stays for the log")
	value, peak = R.EnemyItemsRead(0, { value = 21000, peak = 23500 })
	T.eq(value, 21000, "a read with no items keeps the earlier value")
	T.eq(peak, 23500, "peak kept")
	value, peak = R.EnemyItemsRead(5000, nil)
	T.eq(value, 5000, "first read")
	T.eq(peak, 5000, "first peak")
	value, peak = R.EnemyItemsRead(6000, { value = 5000 })
	T.eq(value, 6000, "an old entry without a peak")
	T.eq(peak, 6000, "peak from the old value")
	T.ok(
		string.find(T.read("bots/lib/systems/strength_push.lua"), "math.max(items, prev", 1, true) == nil,
		"no highest read left"
	)
end)

T.test("strength: net worth route needs 20% and a level", function()
	local R = rules()
	local ok, lead = R.Decide(inputs({ ourNw = 80000, theirNw = 65000, ourLvl = 19, theirLvl = 18 }))
	T.eq(ok, true, "23% and +1 level: push")
	T.eq(lead, "nw", "net worth route")
	local ok2, why2 = R.Decide(inputs({ ourNw = 80000, theirNw = 65000, ourLvl = 18.2, theirLvl = 18 }))
	T.eq(ok2, false, "23% but +0.2 level: no push")
	T.eq(why2, "no-lead", "skip reason")
	local ok3, why3 = R.Decide(inputs({ ourNw = 70000, theirNw = 65000, ourLvl = 19, theirLvl = 18 }))
	T.eq(ok3, false, "8% and +1 level: no push")
	T.eq(why3, "no-lead", "skip reason")
	local ok4, why4 = R.Decide(inputs({ ourNw = 60000, theirNw = 70000, ourLvl = 21, theirLvl = 18 }))
	T.eq(ok4, false, "+3 levels but 14% behind in net worth: no push")
	T.eq(why4, "behind-nw", "skip reason")
	local ok5, why5 = R.Decide(inputs({ ourNw = 60000, theirNw = NONE, ourLvl = 19.5, theirLvl = 18 }))
	T.eq(ok5, false, "net worth unknown and +1.5 levels: no push")
	T.eq(why5, "no-lead-nw-unknown", "skip reason")
end)

T.test("strength: a bigger net worth lead needs less level lead (games 191-192)", function()
	local R = rules()
	T.near(R.LvlNeedWithNw(0.2, 1), 1.0, 0.001, "20%: the full level lead")
	T.near(R.LvlNeedWithNw(0.25, 1), 0.5, 0.001, "25%: half a level")
	T.near(R.LvlNeedWithNw(0.3, 1), 0, 0.001, "30%: levels not behind is enough")
	T.near(R.LvlNeedWithNw(0.5, 1), 0, 0.001, "more: still 0")
	-- Game 191, 25:04 (t=1504): nwLead 0.28, lvlLead 0.4 was strength-skip why=no-lead.
	local ok, lead = R.Decide(inputs({ ourNw = 32800, theirNw = 25625, ourLvl = 12.4, theirLvl = 12.0 }))
	T.eq(ok, true, "game 191: 28% and +0.4 levels pushes")
	T.eq(lead, "nw", "net worth route")
	-- Game 192, 33:36 (t=2016): nwLead 0.25, lvlLead 0.8.
	ok = R.Decide(inputs({ ourNw = 50000, theirNw = 40000, ourLvl = 18.8, theirLvl = 18.0 }))
	T.eq(ok, true, "game 192: 25% and +0.8 levels pushes")
	-- Game 192, 36:46 (t=2206): nwLead 0.32, lvlLead 0.8, two of theirs dead.
	ok = R.Decide(inputs({ ourNw = 52800, theirNw = 40000, ourLvl = 19.8, theirLvl = 19.0, aliveThem = 3 }))
	T.eq(ok, true, "game 192: 32% and +0.8 levels pushes")
	-- Still held: a big net worth lead with levels behind, an even game, and a small lead with no level lead.
	local ok2, why2 = R.Decide(inputs({ ourNw = 52000, theirNw = 40000, ourLvl = 18.5, theirLvl = 19.0 }))
	T.eq(ok2, false, "30% but half a level behind: no push")
	T.eq(why2, "no-lead", "skip reason")
	local ok3 = R.Decide(inputs({ ourNw = 41000, theirNw = 40000, ourLvl = 19.0, theirLvl = 19.0 }))
	T.eq(ok3, false, "even game: no push")
	local ok4, why4 = R.Decide(inputs({ ourNw = 49000, theirNw = 40000, ourLvl = 19.2, theirLvl = 19.0 }))
	T.eq(ok4, false, "22.5% and +0.2 levels (needs 0.75): no push")
	T.eq(why4, "no-lead", "skip reason")
end)

T.test("strength: base, defend, laning and alive counts hold it back", function()
	local R = rules()
	local ahead = { ourNw = 80000, theirNw = 60000, ourLvl = 20, theirLvl = 17 }
	local function why(over)
		local i = inputs(ahead)
		for k, v in pairs(over) do
			i[k] = v
		end
		local _, reason = R.Decide(i)
		return reason
	end
	T.eq(why({ laning = true }), "laning", "laning phase")
	T.eq(why({ baseThreat = true }), "base", "enemies at our base")
	T.eq(why({ defendPing = true }), "defend-ping", "a defend ping")
	T.eq(why({ defendDesire = 0.45 }), "defend", "a lane needs defending")
	-- #388, live game 131: the defend forecast's sent bots hold their lift (DefendForecast.TeamPreDefend).
	T.eq(why({ preDefend = true }), "pre-defend", "the team pre-defends a tower")
	T.eq(why({ aliveUs = 4, aliveThem = 5 }), "alive", "fewer alive than them")
	T.eq(why({ aliveUs = 3, aliveThem = 2 }), "alive", "under 4 alive")
	local ok = R.Decide(inputs(ahead))
	T.eq(ok, true, "ahead with nothing to defend: push")
end)

T.test("strength: the scale knob and the Aegis move the thresholds", function()
	local R = rules()
	local i = inputs({ ourNw = 80000, theirNw = 65000, ourLvl = 19, theirLvl = 18 }) -- 23% and +1
	T.eq((R.Decide(i)), true, "scale 1: 23% and +1 is enough")
	T.eq(R.SetScale(1.5), 1.5, "scale set")
	T.eq((R.Decide(i)), false, "scale 1.5: 23% is under 30%")
	T.eq(R.SetScale(9), 2, "scale clamped to 2")
	T.eq(R.SetScale(0.1), 0.5, "scale clamped to 0.5")
	R.SetScale(1)
	local lvlOnly = inputs({ ourNw = NONE, theirNw = NONE, ourLvl = 19.6, theirLvl = 18 })
	T.eq((R.Decide(lvlOnly)), false, "+1.6 levels: no push")
	lvlOnly.aegis = true
	T.eq((R.Decide(lvlOnly)), true, "+1.6 levels with the Aegis (threshold 1.5): push")
end)

T.test("strength: TeamTotal counts an unread or stale hero as unknown, not 0", function()
	local R = rules()
	local ids = { 15, 16 }
	T.eq(R.TeamTotal(ids, { [15] = { value = 100, at = 0 }, [16] = { value = 50, at = 0 } }, 10, 120), 150, "sum")
	T.eq(R.TeamTotal(ids, { [15] = { value = 100, at = 0 } }, 10, 120), nil, "one unread hero")
	T.eq(R.TeamTotal(ids, { [15] = { value = 100, at = 0 }, [16] = { value = 0, at = 0 } }, 10, 120), nil, "zero")
	T.eq(R.TeamTotal(ids, { [15] = { value = 100, at = 0 }, [16] = { value = 50, at = 0 } }, 200, 120), nil, "stale")
	T.eq(R.TeamTotal(ids, { [15] = { value = 100, at = 0 }, [16] = { value = 50, at = 0 } }, 200, nil), 150, "no age")
end)

T.test("strength: TeamTotal keeps up to maxStale stale enemy reads at their last value (game 081)", function()
	local R = rules()
	local ids = { 1, 2, 3, 4, 5 }
	local reads = {}
	for _, pid in ipairs(ids) do
		reads[pid] = { value = 6000, at = 1000 }
	end
	-- One hero unseen for 3 minutes: counted with its last items, not unknown.
	reads[5].at = 820
	local total, stale = R.TeamTotal(ids, reads, 1000, 120, 2)
	T.eq(total, 30000, "one stale hero counts")
	T.eq(stale, 1, "one stale")
	reads[4].at = 800
	total, stale = R.TeamTotal(ids, reads, 1000, 120, 2)
	T.eq(total, 30000, "two stale heroes count")
	T.eq(stale, 2)
	reads[3].at = 700
	total, stale = R.TeamTotal(ids, reads, 1000, 120, 2)
	T.eq(total, nil, "three stale heroes: unknown")
	T.eq(stale, 3)
	reads[3] = nil
	T.eq(R.TeamTotal(ids, reads, 1000, 120, 2), nil, "a hero never seen: unknown")
	T.eq(R.DEFAULTS.maxStaleHeroes, 2, "default")
end)

T.test("strength: lane pick - open high ground first, else the weakest outer building", function()
	local R = rules()
	-- Game 074: Dire's mid T3 and ranged barracks down (mid target = melee barracks), top T1 at 30%.
	local pick = R.PickLane({
		{ lane = 1, tier = 1, hp = 0.3, allyDist = 3000 },
		{ lane = 2, tier = 4, hp = 1.0, allyDist = 6000 },
		{ lane = 3, tier = 2, hp = 1.0, allyDist = 4000 },
	})
	T.eq(pick.lane, 2, "the open mid high ground")
	pick = R.PickLane({
		{ lane = 1, tier = 1, hp = 0.5, allyDist = 5000 },
		{ lane = 2, tier = 2, hp = 1.0, allyDist = 3000 },
		{ lane = 3, tier = 2, hp = 0.9, allyDist = 9000 },
	})
	T.eq(pick.lane, 1, "the half-dead T1 over a full T2 nearer")
	pick = R.PickLane({
		{ lane = 1, tier = 2, hp = 1.0, allyDist = 8000 },
		{ lane = 3, tier = 2, hp = 1.0, allyDist = 2000 },
	})
	T.eq(pick.lane, 3, "same building: the lane our cores are near")
	T.eq(R.PickLane({}), nil, "no lanes")
end)

T.test("strength: a window ends on the building, the timeout, deaths, outnumbered or the lost lead", function()
	local R = rules()
	local arrived = { startedAt = 100, aliveAtStart = 5, arrivedAt = 100 }
	local ahead = {
		ourNw = 80000,
		theirNw = 60000,
		ourLvl = 20,
		theirLvl = 18.8,
		factor = R.DEFAULTS.endFactor,
		targetAlive = true,
		enemiesAtFront = 1,
		alliesAtFront = 4,
	}
	local function endWhy(now, over, state)
		local i = inputs(ahead)
		for k, v in pairs(over or {}) do
			if v == NONE then
				i[k] = nil
			else
				i[k] = v
			end
		end
		return R.EndWhy(state or arrived, now, i)
	end
	T.eq(endWhy(120), nil, "+1.2 levels / 33% at the end threshold: keeps going")
	T.eq(endWhy(120, { ultsReady = 0 }), nil, "ultimates cast in the fight: keeps going")
	T.eq(endWhy(120, { theirNw = NONE }), nil, "an enemy net worth read gone stale: keeps going")
	T.eq(endWhy(120, { targetAlive = false }), "building-down", "the building fell")
	T.eq(endWhy(140), "timeout", "40s after the arrival")
	T.eq(endWhy(150, { targetDropping = true }), nil, "the target still losing HP: extended")
	T.eq(endWhy(160, { targetDropping = true }), "timeout", "the extension is 20s at most")
	local walking = { startedAt = 100, aliveAtStart = 5 }
	T.eq(endWhy(140, nil, walking), nil, "still walking at 40s: the hold clock has not started")
	T.eq(endWhy(145, nil, walking), "no-gather", "nobody at the lane front 45s after the start")
	T.eq(endWhy(120, { aliveUs = 3, aliveThem = 3 }), "deaths", "two of ours died")
	T.eq(endWhy(120, { aliveUs = 4, aliveThem = 5 }), "deaths", "fewer alive than them")
	T.eq(endWhy(120, { enemiesAtFront = 3, alliesAtFront = 2 }), "outnumbered", "3 enemies at the front vs 2")
	T.eq(
		endWhy(120, { enemiesAtFront = 3, alliesAtFront = 0, aliveUs = 5, aliveThem = 3 }),
		nil,
		"game 098 t=3179: 5 alive against 3 at the fort, nobody at the front yet: keeps going"
	)
	T.eq(endWhy(120, { defendDesire = 0.5 }), "defend", "a lane needs defending")
	-- #405 (decision of 2026-12-25): a team pre-defend alone no longer ends a running window; the bots the forecast
	-- sent home are left out of the pushers (tests/test_strength_sent_off.lua has the cases).
	T.eq(endWhy(120, { preDefend = true }), nil, "the team pre-defends a tower: the window goes on")
	T.eq(endWhy(120, { preDefend = true, sentOff = 1 }), nil, "one bot sent home: four go on pushing")
	T.eq(
		endWhy(
			120,
			{ preDefend = true, sentOff = 3 },
			{ startedAt = 100, aliveAtStart = 5, arrivedAt = 100, kind = "late-even" }
		),
		"few-pushers",
		"a late-even window too: three sent home, two left to push"
	)
	T.eq(endWhy(120, { ourLvl = 19, theirNw = 75000 }), "no-lead", "+0.2 levels and 7%: lead lost")
	T.eq(R.Cooldown("building-down"), 5, "chain to the next building")
	T.eq(R.Cooldown("timeout"), 20, "cooldown")
end)

T.test("strength push: the team tick runs on the stub API and raises only the window's lane", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	T.stub.time = 1800
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local okTick, err = pcall(S._Tick, bot)
	T.ok(okTick, "tick: " .. tostring(err))
	T.eq(S.LaneDesire(bot, 2, 0.2), 0.2, "no window: the push desire as it was")
	local state = S.State()
	state.active, state.lane, state.startedAt, state.lastTick = true, 2, 1800, 1800
	state.targetName = "badguys_melee_rax_mid"
	bot._level = 20
	Fu.IsCore = function()
		return true
	end
	T.eq(S.LaneDesire(bot, 1, 0.2), 0.2, "another lane: unchanged")
	T.eq(S.LaneDesire(bot, 2, 0.2), S.FLOOR, "the window's lane: raised")
	T.eq(S.LaneDesire(bot, 2, 0.95), 0.95, "a higher push desire (kill window) stays")
	T.eq(S.FarmCap(bot, 0.85), S.FARM_CAP, "farm capped for a bot in the window")
	T.eq(S.FarmCap(bot, 0.5), 0.5, "a low farm desire unchanged")
	bot._retreatFinalDesire = { d = 0.6, t = 1800 }
	T.near(S.LaneDesire(bot, 2, 0.2), 0.58, 0.001, "kept under the bot's retreat desire")
	bot._retreatFinalDesire = nil
	bot._hp = bot._maxHp * 0.3
	T.eq(S.LaneDesire(bot, 2, 0.2), 0.2, "under 45% HP: not raised")
	T.stub.time = 1802
	T.eq(S.FarmCap(bot, 0.85), 0.85, "mark stale after 1s: farm as it was")
end)

T.test("strength: Roshan first - wait for the Aegis when the Roshan mode passed its safety checks", function()
	local R = rules()
	local function first(over)
		local r =
			{ aegis = false, roshAlive = true, contested = false, whys = { "timer", "timer", "timer" }, now = 100 }
		for k, v in pairs(over or {}) do
			r[k] = v
		end
		return R.RoshanFirst(r)
	end
	local function pair(got, on, why, what)
		T.eq(got[1], on, what .. " (on)")
		T.eq(got[2], why, what .. " (why)")
	end
	pair({ first() }, true, "rosh-ok", "Roshan up, our bots past the safety checks: Aegis first")
	pair({ first({ whys = { "too-early-no-kill", "team-call", "even(5v5)" } }) }, true, "rosh-ok", "2 of 3")
	pair({ first({ whys = { "timer" } }) }, true, "rosh-ok", "a single bot (humans on the team)")
	pair({ first({ aegis = true }) }, false, "have-aegis", "we hold the Aegis: push")
	pair({ first({ roshAlive = false }) }, false, "rosh-dead", "Roshan dead: push")
	pair({ first({ contested = true }) }, false, "contested", "enemies at the pit: push")
	pair({ first({ blockedUntil = 200 }) }, false, "gave-up", "recently given up: push")
	pair(
		{ first({ whys = { "even(5v5)", "even(5v5)", "timer" } }) },
		false,
		"rosh-even(5v5)",
		"the Roshan mode refuses on numbers (no take in a 5v5): push"
	)
	pair({ first({ whys = { "no-dps", "no-dps" } }) }, false, "rosh-no-dps", "the group can't kill it: push")
	pair({ first({ whys = {} }) }, false, "rosh-no-bots", "no bot reasons yet")
	T.eq(R.Cooldown("roshan-first"), 0, "a window ended for Roshan: no cooldown")
	T.ok(R.ROSH_BOOSTABLE["timer"] and not R.ROSH_BOOSTABLE["team-call"], "boost only where the mode would not call")
end)

T.test("strength: Roshan first gives up when nobody goes or it takes too long", function()
	local R = rules()
	T.eq(R.RoshanGiveUp(100, 150, 0, false), false, "50s: still waiting")
	T.eq(R.RoshanGiveUp(100, 190, 0, false), true, "90s and nobody in Roshan mode: give up")
	T.eq(R.RoshanGiveUp(100, 190, 3, false), false, "90s with three at Roshan: keep waiting")
	T.eq(R.RoshanGiveUp(100, 250, 3, false), true, "150s: give up")
	T.eq(R.RoshanGiveUp(100, 300, 3, true), false, "finishing Roshan: never")
end)

T.test("strength push: Roshan desire boost only during a Roshan first, for boostable reasons", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	T.stub.time = 1800
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local state = S.State()
	state.lastTick = 1800
	bot._level = 20
	bot._roshWhy = "timer"
	T.eq(S.RoshanDesire(bot, 0.3), 0.3, "no Roshan first: unchanged")
	state.roshanFirstOn = true
	T.eq(S.RoshanDesire(bot, 0.3), S.ROSH_BOOST, "Roshan first, timer at 0.30: raised")
	T.eq(S.FarmCap(bot, 0.85), S.FARM_CAP, "farm capped while raised")
	bot._roshWhy = "team-call"
	T.eq(S.RoshanDesire(bot, 0.3), 0.3, "an already called take: unchanged")
	bot._roshWhy = "even(5v5)"
	T.eq(S.RoshanDesire(bot, 0), 0, "a refusal: unchanged")
	bot._roshWhy = "timer"
	bot._retreatFinalDesire = { d = 0.5, t = 1800 }
	T.near(S.RoshanDesire(bot, 0.3), 0.48, 0.001, "under the bot's retreat")
	T.stub.time = 1810
	bot._retreatFinalDesire = nil
	T.eq(S.RoshanDesire(bot, 0.3), 0.3, "team tick stale: unchanged")
end)

-- Games 083 and 084 (#12): even late games farmed out from 35:00 to 50:00 (maintainer: "minute 44 no team pushes").
-- 083 at 42:00: Radiant 56.5k vs 52.9k, levels 17.6 vs 17.8. 084 at 44:00: Radiant 47.2k vs 50.8k, levels 17.2 vs 18.2.
T.test("strength: late-even push in an even late game (games 083 and 084), both teams", function()
	local R = rules()
	local function late(over)
		local i = inputs({ now = 44 * 60, teamSize = 5, ultsReadyAll = 4, ultsReady = 2, ultsTotal = 3 })
		for k, v in pairs(over) do
			i[k] = v
		end
		return { R.Decide(i) }
	end
	local cases = {
		{ "083 radiant", 56500, 52900, 17.6, 17.8 },
		{ "083 dire", 52900, 56500, 17.8, 17.6 },
		{ "084 radiant", 47200, 50800, 17.2, 18.2 },
		{ "084 dire", 50800, 47200, 18.2, 17.2 },
	}
	for _, c in ipairs(cases) do
		local d = late({ ourNw = c[2], theirNw = c[3], ourLvl = c[4], theirLvl = c[5] })
		T.eq(d[1], true, c[1] .. ": pushes")
		T.eq(d[2], "late-even", c[1] .. ": as late-even")
		T.eq(d[5], "late-even", c[1] .. ": late verdict")
	end
	local even = { ourNw = 47200, theirNw = 50800, ourLvl = 17.2, theirLvl = 18.2 }
	local function lateWhy(over)
		local i = {}
		for k, v in pairs(even) do
			i[k] = v
		end
		for k, v in pairs(over) do
			i[k] = v
		end
		local d = late(i)
		return d[1], d[2], d[5]
	end
	local ok, why, lateVerdict = lateWhy({ now = 34 * 60 })
	T.eq(ok, false, "before 35:00: no push")
	T.eq(why, "behind-lvl", "the lead reason stays the skip reason")
	T.eq(lateVerdict, "late-early", "late verdict")
	ok, _, lateVerdict = lateWhy({ aliveUs = 4, aliveThem = 4 })
	T.eq(ok, false, "4 of 5 alive: no late-even push")
	T.eq(lateVerdict, "late-alive", "late verdict")
	ok, _, lateVerdict = lateWhy({ ultsReadyAll = 2 })
	T.eq(ok, false, "2 ultimates ready: no push")
	T.eq(lateVerdict, "late-ults", "late verdict")
	ok, _, lateVerdict = lateWhy({ ourNw = 42000 })
	T.eq(ok, false, "17% behind in net worth: no push")
	T.eq(lateVerdict, "late-behind-nw", "late verdict")
	ok, _, lateVerdict = lateWhy({ ourLvl = 16.5 })
	T.eq(ok, false, "1.7 levels behind: no push")
	T.eq(lateVerdict, "late-behind-lvl", "late verdict")
	_, why = lateWhy({ defendDesire = 0.5 })
	T.eq(why, "defend", "a lane to defend comes first")
	_, why = lateWhy({ baseThreat = true })
	T.eq(why, "base", "enemies at our base come first")
	local lead = late({ ourNw = 80000, theirNw = 60000, ourLvl = 20, theirLvl = 18 })
	T.eq(lead[2], "nw", "a real lead stays a lead push")
end)

-- #533 (a trial; maintainer 2026-12-24: "#533 let's try to not counting level"). Game 243 t=5085: Radiant 102.1k vs
-- 110.5k (-8%), levels 26.4 vs 29.0 (-2.6), all five alive, 5/5 ultimates: `strength-skip why=behind-lvl
-- late=late-behind-lvl`. From 60:00 the late-even push does not count the level gap; the net worth band still blocks.
T.test("strength: from 60:00 the late-even push does not count the level gap (#533, game 243)", function()
	local R = rules()
	local function late(over)
		local i = inputs({
			now = 60 * 60,
			teamSize = 5,
			ultsReadyAll = 5,
			ourNw = 102125,
			theirNw = 110515,
			ourLvl = 26.4,
			theirLvl = 29.0,
		})
		for k, v in pairs(over or {}) do
			if v == NONE then
				i[k] = nil
			else
				i[k] = v
			end
		end
		return { R.Decide(i) }
	end
	local d = late({ now = 60 * 60 - 1 })
	T.eq(d[1], false, "59:59, 2.6 levels behind: no push")
	T.eq(d[2], "behind-lvl", "the lead reason stays the skip reason")
	T.eq(d[5], "late-behind-lvl", "59:59: the level gap still counts")
	d = late()
	T.eq(d[1], true, "60:00, 2.6 levels behind: pushes")
	T.eq(d[2], "late-even", "as a late-even window")
	T.eq(d[5], "late-even-nolvl", "the level gap was not counted")
	d = late({ now = 85 * 60 })
	T.eq(d[5], "late-even-nolvl", "85:00 (game 243 t=5085)")
	d = late({ ourLvl = 27.8 })
	T.eq(d[1], true, "1.2 levels behind: pushes")
	T.eq(d[5], "late-even", "inside the level band: the old verdict")
	d = late({ ourNw = 96000 })
	T.eq(d[1], false, "13% behind in net worth: no push")
	T.eq(d[5], "late-behind-nw", "the net worth band still blocks")
	d = late({ theirNw = NONE })
	T.eq(d[1], false, "net worth unknown: no band, so the level gap still counts")
	T.eq(d[5], "late-behind-lvl", "net worth unknown: late verdict")
	d = late({ aliveUs = 4, aliveThem = 4 })
	T.eq(d[5], "late-alive", "4 of 5 alive: no push")
	d = late({ ultsReadyAll = 2 })
	T.eq(d[5], "late-ults", "2 ultimates ready: no push")
	T.eq(R.DEFAULTS.lateEvenNoLvlTime, 60 * 60, "from 60:00")
end)

-- Game 251 t=2716: `strength-push why=late-even nw=52280/59145 nwsrc=items-stale1 nwLead=-0.12`, one Dire hero not seen
-- for over 2 minutes. Dire's own total made it -19%; the push ended after 35 s (why=deaths).
T.test("strength: a late-even push keeps 5% more room for each enemy not seen for 2 minutes (game 251)", function()
	local R = rules()
	local function late(ourNw, theirNw, nwStale)
		local i = inputs({ now = 2716, teamSize = 5, ultsReadyAll = 5, ourLvl = 18.6, theirLvl = 20.0 })
		i.ourNw, i.theirNw, i.nwStale = ourNw, theirNw, nwStale
		local ok, _, _, _, verdict = R.Decide(i)
		return ok, verdict
	end
	local ok, verdict = late(52280, 59145, 1)
	T.eq(ok, false, "12% behind on an old read: no push")
	T.eq(verdict, "late-nw-stale")
	ok, verdict = late(52280, 59145, 0)
	T.eq(ok, true, "12% behind on fresh reads: pushes as before")
	T.eq(verdict, "late-even")
	ok = late(95000, 100000, 1)
	T.eq(ok, true, "5% behind on an old read: pushes (game 243 t=4794)")
	ok, verdict = late(95000, 100000, 2)
	T.eq(ok, false, "5% behind with two of them unseen: no push")
	T.eq(verdict, "late-nw-stale")
	ok, verdict = late(80000, 100000, 1)
	T.eq(verdict, "late-behind-nw", "20% behind: the plain band")
	T.eq(ok, false)
end)

T.test("strength: a late-even window ends on a lost fight, not on the missing lead, and re-arms after 90s", function()
	local R = rules()
	local state = { startedAt = 100, aliveAtStart = 5, arrivedAt = 100, kind = "late-even" }
	local i = inputs({
		ourNw = 47200,
		theirNw = 50800,
		ourLvl = 17.2,
		theirLvl = 18.2,
		factor = R.DEFAULTS.endFactor,
		targetAlive = true,
		enemiesAtFront = 2,
		alliesAtFront = 4,
	})
	T.eq(R.EndWhy(state, 120, i), nil, "no lead: a late-even window keeps going")
	T.eq(R.EndWhy({ startedAt = 100, aliveAtStart = 5, arrivedAt = 100 }, 120, i), "behind-lvl", "a lead window ends")
	i.aliveUs, i.aliveThem = 3, 4
	T.eq(R.EndWhy(state, 120, i), "deaths", "two of ours dead: ends")
	T.eq(R.Cooldown("deaths", "late-even"), 90, "re-arms after 90s")
	T.eq(R.Cooldown("outnumbered", "late-even"), 90, "outnumbered at the front: 90s")
	T.eq(R.Cooldown("timeout", "late-even"), 60, "a timeout: 60s")
	T.eq(R.Cooldown("building-down", "late-even"), 5, "a building fell: chain to the next")
	T.eq(R.Cooldown("timeout"), 20, "lead windows unchanged")
	T.ok(R.ROSH_PAST_SAFETY["rosh-window"], "the Roshan window call is a Roshan first")
end)

T.test("strength: a late-even window takes the weakest outer tower, not an open high ground", function()
	local R = rules()
	local lanes = {
		{ lane = 1, tier = 2, hp = 0.8, allyDist = 4000 },
		{ lane = 2, tier = 4, hp = 1.0, allyDist = 3000 },
		{ lane = 3, tier = 1, hp = 1.0, allyDist = 4000 },
	}
	T.eq(R.PickLane(lanes).lane, 2, "a lead push goes up the open high ground")
	T.eq(R.PickLane(lanes, "late-even").lane, 3, "late-even: the T1 first")
	T.eq(
		R.PickLane({ { lane = 2, tier = 4, hp = 1.0, allyDist = 3000 } }, "late-even").lane,
		2,
		"only the high ground left"
	)
end)

T.test("strength: Roshan reasons with a suffix (#87 timer+pressure) count as their base reason", function()
	local R = rules()
	T.eq(R.RoshBase("timer+pressure"), "timer", "suffix dropped")
	T.eq(R.RoshBase("even(5v5)"), "even(5v5)", "no suffix")
	T.eq(R.RoshBase(nil), "", "nil")
	local on, why = R.RoshanFirst({
		aegis = false,
		roshAlive = true,
		contested = false,
		whys = { "timer+pressure", "rosh-window", "timer+pressure" },
		now = 100,
	})
	T.eq(on, true, "Roshan first with #87's timer+pressure reasons")
	T.eq(why, "rosh-ok", "reason")
end)

T.test("strength push: lane hint for an advantage window and the Aegis window (game 101)", function()
	T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	T.stub.time = 1633
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local state = S.State()
	local t4 = T.stub.newUnit({ name = "npc_dota_badguys_tower4", maxHp = 2600 })
	state.active, state.lane, state.target = false, nil, nil
	state.roshanLane, state.roshanTarget, state.roshanEndAt = nil, nil, nil
	T.eq(S.LaneHint(nil, true), nil, "nothing to hint")
	state.active, state.lane, state.target = true, 2, t4
	local lane, target, why = S.LaneHint(nil, false)
	T.eq(lane, 2, "a running window: its lane")
	T.ok(target == t4, "and its target")
	T.eq(why, "strength", "why")
	state.active = false
	state.roshanLane, state.roshanTarget, state.roshanEndAt = 2, t4, 1633
	T.stub.time = 1680
	T.eq(S.LaneHint(nil, false), nil, "not an Aegis window: no hint from the ended window")
	lane, target, why = S.LaneHint(nil, true)
	T.eq(lane, 2, "the Aegis window: the lane of the window that ended for the Aegis")
	T.eq(why, "aegis-strength", "why")
	T.stub.time = 1633 + S.ROSH_HINT_SECONDS + 1
	T.eq(S.LaneHint(nil, true), nil, "too long after")
	state.roshanLane, state.roshanTarget, state.roshanEndAt = nil, nil, nil
end)

-- #558, game 256: Dire's late-even window on goodguys_range_rax_bot (strength-keep at=start t=4807) reached the bot lane
-- front at t=4817, 12000-13000 from Radiant's Ancient (the farm lines' waveToAncient), and ended at t=4863
-- `strength-end why=no-hg-go ... front=5/0` while the five cleared Radiant's wave there.
T.test("strength push: an arrival far out on the lane gets time to push the wave up to their base", function()
	local R = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
	local i = { targetAlive = true, aliveUs = 5, aliveThem = 4 }
	local state = { kind = "late-even", startedAt = 4807, aliveAtStart = 5, arrivedAt = 4817, highGround = true }
	T.eq(R.EndWhy(state, 4863, i), nil, "t=4863: 46 s at a far front, no go: keeps pushing the wave")
	T.eq(R.EndWhy(state, 4907, i), "no-hg-go", "90 s after the far arrival and never below their base: ends")
	state.hgNearAt = 4810
	T.eq(R.EndWhy(state, 4863, i), nil, "a near front before this arrival (another lane) does not count")
	state.hgNearAt = 4880
	T.eq(R.EndWhy(state, 4907, i), nil, "below their base from t=4880: 27 s without a go, waits")
	T.eq(R.EndWhy(state, 4925, i), "no-hg-go", "45 s below their base without a go: ends, as before")
	state.hgGoAt = 4900
	T.eq(R.EndWhy(state, 4925, i), nil, "the go at t=4900: the hold clock runs from it")
end)

-- #558, game 262: Radiant's window on badguys_melee_rax_mid started at t=2435 with five of theirs alive; after the fight
-- at Roshan the close-out held from t=2466 (alive=5/1), and `strength-end why=no-gather` came at t=2481.
T.test("strength push: the close-out that first holds in a running window restarts the walk's gather clock", function()
	local R = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
	local i = { targetAlive = true, aliveUs = 5, aliveThem = 1 }
	-- kind=lead in the game (nwLead 0.44); late-even here keeps the lead check out of the clock test.
	local state = { kind = "late-even", startedAt = 2435, aliveAtStart = 5, highGround = true }
	T.eq(R.EndWhy(state, 2481, i), "no-gather", "no close-out: 46 s without a gather ends it, as before")
	state.keepFirstAt = 2466
	T.eq(R.EndWhy(state, 2481, i), nil, "the close-out from t=2466: 15 s into its walk")
	T.eq(R.EndWhy(state, 2511, i), "no-gather", "45 s after the close-out first held, still nobody at the front")
end)

-- #12, game 104 fix 6: 29:45-30:31 the five waited at the lane front for the high ground, hgMode=go came at 30:29 and
-- the window ended why=timeout at 30:31, 46s after the arrival.
T.test("strength push: a target inside their base starts its hold clock at the high-ground go", function()
	local R = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
	local i = { targetAlive = true, aliveUs = 5, aliveThem = 5 }
	-- The front they reached was below the high ground (hgNearAt = the arrival).
	local state =
		{ kind = "late-even", startedAt = 1785, aliveAtStart = 5, arrivedAt = 1790, hgNearAt = 1790, highGround = true }
	T.eq(R.EndWhy(state, 1831, i), nil, "41s at the front, no go yet: waits")
	T.eq(R.EndWhy(state, 1835, i), "no-hg-go", "no go 45s after the arrival")
	state.hgGoAt = 1823
	T.eq(R.EndWhy(state, 1835, i), nil, "the go at 1823: 12s held")
	T.eq(R.EndWhy(state, 1863, i), "timeout", "40s after the go")
	state.highGround = nil
	T.eq(R.EndWhy(state, 1831, i), "timeout", "an outer target: the clock runs from the arrival, as before")
	-- Game 105 fix A.3: a tier 3 tower counts too (t=1613 strength push on badguys_tower3_mid, go at 1637, timeout at
	-- 1658 with hgGo=21).
	T.ok(R.HighGroundTier(3), "tier 3: from the go")
	T.ok(R.HighGroundTier(4), "barracks, T4, Ancient: from the go")
	T.ok(not R.HighGroundTier(2), "tier 2: from the arrival")
	T.ok(not R.HighGroundTier(nil), "no tier: from the arrival")
	local t3 =
		{ kind = "late-even", startedAt = 1613, aliveAtStart = 5, arrivedAt = 1612, highGround = R.HighGroundTier(3) }
	t3.hgGoAt = 1637
	T.eq(R.EndWhy(t3, 1658, i), nil, "21s after the go: still held")
	T.eq(R.EndWhy(t3, 1677, i), "timeout", "40s after the go")
end)

-- #12, game 213 28:43-29:12: `advantage-end why=respawn` at t=1709, `strength-end why=building-down` at t=1718 and a new
-- lead window at t=1723 (5s re-arm) on the bottom T3 while Huskar and Pudge walked home; four of ours died 1736-1752.
T.test("strength: no new window while the walk home after an advantage window runs (game 213)", function()
	local R = rules()
	local seconds = 25 -- PushRules.WINDOW_END_WITHDRAW_SECONDS
	T.eq(R.WindowEndHold(1723, 1709, seconds, false), true, "t=1723: 14s after the advantage end, held")
	T.near(select(2, R.WindowEndHold(1723, 1709, seconds, false)), 11, 0.001, "11s left")
	T.eq(R.WindowEndHold(1735, 1709, seconds, false), false, "26s after the end: may start")
	T.eq(R.WindowEndHold(1723, nil, seconds, false), false, "no advantage window ended: as before")
	T.eq(R.WindowEndHold(1723, 1709, seconds, true), false, "the Aegis of a Roshan first starts at once")
	T.eq(R.WindowEndHold(1723, 1709, nil, false), false, "no walk length: as before")
end)

-- #12, game 213 t=1713 / t=1730: `window-end-withdraw` and `yield-group-push farm=0.70 push=0.78 why=strength` in the
-- same second (the floor lifted push's 0.25 window-end cap).
T.test("strength: the floor skips a bot on the window-end walk home (game 213)", function()
	local R = rules()
	T.eq(R.FloorSkip(true, 0.2), true, "walking, read 0.2s ago: skip")
	T.eq(R.FloorSkip(true, 1.5), false, "a stale answer: the floor as before")
	T.eq(R.FloorSkip(false, 0.2), false, "not walking")
	T.eq(R.FloorSkip(true, nil), false, "never read")
end)

T.test("strength push: no floor on a lane the high-ground gate refuses (game 251 t=3204)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_life_stealer" })
	T.stub.time = 3204
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local R = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
	T.eq(R.HgCapSkip({ [2] = 3204 }, 2, 3204.5), true, "capped half a second ago")
	T.eq(R.HgCapSkip({ [2] = 3204 }, 2, 3206), false, "an old cap")
	T.eq(R.HgCapSkip({ [1] = 3204 }, 2, 3204.5), false, "another lane's cap")
	T.eq(R.HgCapSkip(nil, 2, 3204), false, "never capped")
	local state = S.State()
	state.active, state.lane, state.startedAt, state.lastTick = true, 2, 3159, 3204
	state.kind, state.targetName = "lead", "goodguys_tower4"
	bot._level = 25
	Fu.IsCore = function()
		return true
	end
	bot._retreatFinalDesire, bot._groupPushJoin, bot._strengthPushAt = nil, nil, nil
	bot._hgCap = { [2] = 3204 }
	T.eq(S.LaneDesire(bot, 2, 0.15), 0.15, "the gate's cap stays")
	T.eq(bot._groupPushJoin, nil, "no group-join mark")
	T.eq(S.FarmCap(bot, 0.85), 0.85, "farm not capped")
	T.eq(bot._strengthJoin.lane, 2, "still a bot of the strength push: the gate may gather it")
	bot._hgCap = nil
	T.eq(S.LaneDesire(bot, 2, 0.15), S.FLOOR, "no cap: raised as before")
	state.active = false
	bot._strengthJoin, bot._groupPushJoin, bot._strengthPushAt = nil, nil, nil
end)

T.test("strength push: a bot on the window-end walk keeps its capped push, no group-join mark (game 213)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_huskar" })
	T.stub.time = 1723
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local state = S.State()
	state.active, state.lane, state.startedAt, state.lastTick = true, 3, 1723, 1723
	state.kind, state.targetName = "lead", "goodguys_tower3_bot"
	bot._level = 20
	Fu.IsCore = function()
		return true
	end
	bot._retreatFinalDesire = nil
	bot._groupPushJoin, bot._strengthPushAt = nil, nil
	bot._windowEndWithdraw = { at = 1723, active = true, why = "enemy-half", endAt = 1709 }
	T.eq(S.LaneDesire(bot, 3, 0.25), 0.25, "t=1723 Huskar: the window-end cap stays")
	T.eq(bot._groupPushJoin, nil, "no group-join mark: farm's walk is not yielded")
	T.eq(S.FarmCap(bot, 0.85), 0.85, "farm not capped for the walking bot")
	bot._windowEndWithdraw.active = false
	T.eq(S.LaneDesire(bot, 3, 0.25), S.FLOOR, "the walk over: raised as before")
	bot._windowEndWithdraw = { at = 1700, active = true, why = "enemy-half", endAt = 1690 }
	T.eq(S.LaneDesire(bot, 3, 0.25), S.FLOOR, "a stale walk answer: raised as before")
	state.active = false
	bot._windowEndWithdraw, bot._groupPushJoin, bot._strengthPushAt = nil, nil, nil
end)

T.test("strength push: the team tick holds a new window after an advantage window end (game 213)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_huskar" })
	T.stub.time = 1723
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local state = S.State()
	state.active = false
	S.NoteWindowEnd(GetTeam(), 1709, "respawn")
	T.eq(state.advEndAt, 1709, "the end noted")
	T.eq(state.advEndWhy, "respawn", "and its why")
	state.lastTick = -999
	local okTick, err = pcall(S._Tick, bot)
	T.ok(okTick, "tick: " .. tostring(err))
	T.ok(not state.active, "no window starts at t=1723")
	state.advEndAt, state.advEndWhy = nil, nil
end)
