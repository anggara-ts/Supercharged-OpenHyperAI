-- bots/lib/systems/duel_rules.lua (#325, maintainer's decisions of 2026-12-29): Q35, a pos 4 / 5 leaves a lane trade
-- against two that the estimate says he loses; Q36, a clear take holds 2 s against the fog count.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/duel_rules"] = nil
	return require(GetScriptDirectory() .. "/lib/systems/duel_rules")
end

-- Q35 ---------------------------------------------------------------------------------------------------------------

T.test("duel Q35: a support above half HP leaves two heroes on a short estimate (game 254 Io)", function()
	local R = rules()
	local function gang(hp, toKill, toDie, toDieMeas, support)
		return R.LaneGang({ hp = hp, toKill = toKill, toDie = toDie, toDieMeas = toDieMeas, support = support })
	end
	-- Game 254: Io at 82% and 68%, estimates 4.5 and 3.6 s, the kill 15 s.
	local verdict, why, toDie, rule = gang(0.82, 15, 4.5, nil, true)
	T.eq(verdict, "leave", "82%: 4.5 s against 15")
	T.eq(why, "lane-gang", "the why the lane leaves and the lift key on")
	T.near(toDie, 4.5, 1e-6, "the estimate is the time used")
	T.eq(rule, "support")
	T.eq((gang(0.68, 15, 3.6, nil, true)), "leave", "68%: 3.6 s against 15")
	-- A core keeps the 2026-12-25 rule: above half HP only the measured loss counts.
	T.eq(select(2, gang(0.82, 15, 4.5, nil, false)), "trade", "a core trades")
	T.eq(select(2, gang(0.82, 15, 4.5)), "trade", "support unknown: trade")
	-- The limits: 4.5 s or less, and a kill at least twice that.
	T.eq(select(2, gang(0.82, 15, 4.6, nil, true)), "trade", "4.6 s: no danger yet")
	T.eq((gang(0.82, 9, 4.5, nil, true)), "leave", "the kill exactly twice the estimate")
	T.eq(select(2, gang(0.82, 8.9, 4.5, nil, true)), "trade", "the kill under twice the estimate: a trade")
	T.eq(select(2, gang(0.82, 15, nil, nil, true)), "trade", "none of them reaches him")
	T.eq(select(2, gang(0.82, nil, 3, nil, true)), "trade", "no kill read")
	-- Under half HP and a measured danger the old rule decides, with no support tag.
	verdict, why, toDie, rule = gang(0.40, 20, 3.5, nil, true)
	T.eq(verdict, "leave")
	T.eq(rule, nil, "under half HP: the old rule")
	T.eq(select(4, gang(0.65, 13, 4, 3.1, true)), nil, "a measured danger: the old rule")
	T.eq(select(2, gang(0.65, 2.5, 4, 3.1, true)), "kill", "his kill first still stays")
	-- The pure gate.
	T.ok(R.LaneGangSupport(0.5, 4.5, 9), "half HP counts")
	T.ok(not R.LaneGangSupport(0.49, 3, 20), "under half: the low rule's business")
	T.ok(not R.LaneGangSupport(0.9, 0, 20), "no estimate")
	-- The leave is lifted like the other lane leaves.
	local lift = R.LeaveLift({ verdict = "leave", why = "lane-gang", now = 93, hp = 0.82, toKill = 15, toDie = 4.5 })
	T.eq(lift, 0.96, "over Valve's attack 0.95")
end)

T.test("duel Q35: the two-hero lane read of a pos 5 Io above half HP leaves, a pos 1 stays", function()
	local Stub = T.stub
	local function scene(position)
		local bot = Stub.reset({ hero = "npc_dota_hero_wisp", team = TEAM_RADIANT, time = 93 })
		package.loaded[GetScriptDirectory() .. "/lib/systems/duel_rules"] = nil
		local R = require(GetScriptDirectory() .. "/lib/systems/duel_rules")
		R.BotPosition = function()
			return position
		end
		local ours, theirs = Stub.teams[TEAM_RADIANT], Stub.teams[TEAM_DIRE]
		for i = 1, 5 do
			ours[i]._loc = Vector(-6000 + 100 * i, -6000, 0)
			theirs[i]._loc = Vector(6000, 6000 + 100 * i, 0)
		end
		-- 450 of 600 HP (75%); two heroes at 100 a second each: 2.25 s by the estimate. Our 20 a second: 35 s.
		bot._loc, bot._hp, bot._maxHp = Vector(0, 0, 0), 450, 600
		theirs[1]._loc, theirs[2]._loc = Vector(200, 0, 0), Vector(300, 100, 0)
		bot.WasRecentlyDamagedByAnyHero = function()
			return true
		end
		bot.GetEstimatedDamageToTarget = function()
			return 60
		end
		for i = 1, 2 do
			theirs[i]._hp, theirs[i]._maxHp = 700, 700
			theirs[i].GetEstimatedDamageToTarget = function()
				return 300
			end
		end
		return bot, R
	end
	local bot, R = scene(5)
	local verdict, _, why = R.Read(bot)
	T.eq(verdict, "leave", "pos 5: 2.25 s against 35")
	T.eq(why, "lane-gang")
	local found = false
	for _, line in ipairs(Stub.printed) do
		found = found or string.find(line, "lane-gang-support act=leave pos=5", 1, true) ~= nil
	end
	T.ok(found, "the lane-gang-support line")
	bot, R = scene(1)
	T.eq((R.Read(bot)), nil, "pos 1: a lane trade, as before")
	for _, line in ipairs(Stub.printed) do
		T.ok(string.find(line, "lane-gang-support", 1, true) == nil, "no support line for a core")
	end
end)

-- Q36 ---------------------------------------------------------------------------------------------------------------

T.test("duel Q36: the fog count's hero names", function()
	local R = rules()
	local names = R.FogNames("naga_siren:lastseen,earthshaker:seen")
	T.ok(names.naga_siren and names.earthshaker, "both names")
	T.eq(next(R.FogNames("-")), nil, "none")
	T.eq(next(R.FogNames(nil)), nil, "no fog read")
	T.eq(R.FogNewHero(names, "earthshaker:seen,naga_siren:cast-vis"), nil, "the same heroes by other sources")
	T.eq(R.FogNewHero(names, "earthshaker:seen,magnataur:seen"), "magnataur", "a new hero")
	T.eq(R.FogNewHero({}, "magnataur:lastseen"), "magnataur", "no hero at the mark: any is new")
	T.eq(R.FogNewHero(nil, "magnataur:lastseen"), nil, "no mark")
end)

T.test("duel Q36: a clear take holds 2 s against a fog leave, unless a new hero or 0.2 HP", function()
	local R = rules()
	local function marked()
		return {
			verdict = "take",
			at = 1107,
			since = 1107,
			hp = 0.8,
			target = "techies",
			why = "wins",
			toKill = 1.5,
			toDie = 9,
			clearAt = 1107,
			fogNames = R.FogNames("magnataur:lastseen"),
		}
	end
	local held = marked()
	local kept, wasHeld, revisit, clearHold =
		R.Keep(held, 1108, 0.78, "leave", "techies", "fog-outnumbered", 1.6, 4, nil)
	T.eq(kept, "take", "held 1 s in")
	T.ok(wasHeld, "the held take")
	T.eq(revisit, nil)
	T.eq(clearHold, "hold")
	T.eq(select(4, R.Keep(held, 1109, 0.78, "leave", "techies", "fog-loses", 1.6, 4)), "hold", "fog-loses too, at 2 s")
	-- A fog-even read would end the take, and the fog leave a moment later would find nothing to hold.
	T.eq((R.Keep(held, 1108, 0.78, nil, "techies", "fog-even", 1.6, 4)), "take", "fog-even held too")
	-- The ends.
	kept, wasHeld, revisit, clearHold = R.Keep(held, 1109.2, 0.78, "leave", "techies", "fog-outnumbered", 1.6, 4)
	T.eq(kept, "leave", "past 2 s")
	T.ok(not wasHeld)
	T.eq(revisit, "fog-outnumbered", "the revisit names the fog read, as before")
	T.eq(clearHold, "expired")
	-- Game 272 t=3397 shape: a hero the take did not know (Magnus seen at full HP is new here).
	held = marked()
	held.fogNames = R.FogNames("-")
	kept, _, _, clearHold = R.Keep(held, 1108, 0.8, "leave", "techies", "fog-outnumbered", 1.6, 4, "magnataur")
	T.eq(kept, "leave", "a new fog hero")
	T.eq(clearHold, "new-fog")
	-- Game 272 t=1107 shape: Undying 0.75 -> 0.53.
	held = marked()
	held.hp = 0.75
	kept, _, _, clearHold = R.Keep(held, 1108, 0.53, "leave", "techies", "fog-outnumbered", 1.6, 4)
	T.eq(kept, "leave", "our HP fell 0.22")
	T.eq(clearHold, "hp")
	T.eq(select(4, R.Keep(held, 1108, 0.56, "leave", "techies", "fog-outnumbered", 1.6, 4)), "hold", "0.19: held")
	-- Another target ends it as before.
	held = marked()
	T.eq(select(4, R.Keep(held, 1108, 0.8, "leave", "lion", "fog-outnumbered", 1.6, 4)), "target")
	-- A dying leave still ends any take at once.
	held = marked()
	kept, _, revisit, clearHold = R.Keep(held, 1107.5, 0.8, "leave", "techies", "team-dying", 1.6, 1.5)
	T.eq(kept, "leave", "team-dying")
	T.eq(revisit, "team-dying")
	T.eq(clearHold, nil, "no clear hold for a dying leave")
	-- A take with no mark: the game 213 / 215 rule, a fog leave ends it at once.
	held = marked()
	held.clearAt, held.fogNames = nil, nil
	kept, _, revisit, clearHold = R.Keep(held, 1107.5, 0.8, "leave", "techies", "fog-outnumbered", 1.6, 4)
	T.eq(kept, "leave", "not a clear take")
	T.eq(revisit, "fog-outnumbered")
	T.eq(clearHold, nil)
	-- A held leave is not a take: nothing to hold.
	T.eq(R.ClearHold({ verdict = "leave", clearAt = 1107, hp = 0.8, target = "techies" }, 1108, 0.8, "techies"), nil)
end)

T.test("duel Q36: Read marks a clear take and logs the hold", function()
	local src = T.read("bots/lib/systems/duel_rules.lua")
	T.ok(string.find(src, "and RetreatRules.ClearTake(toKill, toDie)", 1, true) ~= nil, "the mark reads the clear take")
	T.ok(
		string.find(src, "clearHeld.fogNames = DuelRules.FogNames(fog ~= nil and fog.heroes or nil)", 1, true) ~= nil,
		"the fog heroes at the mark"
	)
	T.ok(string.find(src, "toKill, toDie, newFog)", 1, true) ~= nil, "Read passes the new fog hero to Keep")
	T.ok(string.find(src, "duel-clear-hold act=%s why=%s", 1, true) ~= nil, "the duel-clear-hold line")
	T.ok(string.find(src, "lane-gang-support act=leave pos=%d", 1, true) ~= nil, "the lane-gang-support line")
end)
