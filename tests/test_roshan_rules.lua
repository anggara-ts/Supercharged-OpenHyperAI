-- bots/lib/systems/roshan_rules.lua: can the group that comes tank Roshan to half HP (#12, game 068: 3 of 4 committed
-- tries failed; the kill time ignored Roshan's damage on the group).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_rules")
end

-- HP ratios from the game 068 log at the call; max HP and right-click damage per second are rough values for the
-- heroes' levels (not in the log).
local function member(ratio, maxHp)
	return { hp = ratio * maxHp, maxHp = maxHp, roshDps = 170 }
end

T.test("game 068 Dire 41:24 (5/5, killed in 20s): fits", function()
	local R = rules()
	local ok, why = R.GroupFit({
		members = {
			member(0.64, 2000), -- clinkz
			member(0.52, 2400), -- nyx_assassin
			member(1.00, 2000), -- wisp
			member(1.00, 1800), -- dark_willow
			member(0.90, 2800), -- undying
		},
		-- He died in 20s: 11330 HP in 20s needs 566 off his HP per second, about 2350 right-click through the model
		-- (the old 5 x 170 here was a guess; no model kills him in 20s with it).
		groupDps = 5 * 470,
		roshHp = 6000 + 130 * 41,
		roshMax = 6000 + 130 * 41,
	})
	T.ok(ok, why)
end)

T.test("game 068 Radiant 25:51 (left Roshan at 60%): tank-short", function()
	local R = rules()
	-- At the call all five were 6000-6300 from the pit at 0.68-0.92 HP (average 0.78), so all five count.
	local ok, why = R.GroupFit({
		members = {
			member(0.68, 1500), -- alchemist
			member(0.74, 1100), -- puck
			member(0.70, 1200), -- vengefulspirit
			member(0.86, 1400), -- ember_spirit
			member(0.92, 1000), -- zuus
		},
		groupDps = 5 * 110,
		roshHp = 6000 + 130 * 26,
		roshMax = 6000 + 130 * 26,
	})
	T.ok(not ok, "two heroes can't tank Roshan to half")
	T.ok(string.find(why, "tank-short", 1, true) ~= nil, why)
end)

T.test("game 068 Radiant 37:08 (2/3, left at 78%): tank-short", function()
	local R = rules()
	local ok, why = R.GroupFit({
		members = {
			member(1.00, 2000), -- alchemist
			member(0.92, 1400), -- puck
			member(0.60, 1700), -- ember_spirit
		},
		groupDps = 3 * 150,
		roshHp = 6000 + 130 * 37,
		roshMax = 6000 + 130 * 37,
	})
	T.ok(not ok, why)
end)

T.test("a hurt group is not sent (average under 70%)", function()
	local R = rules()
	local ok, why, numbers = R.GroupFit({
		members = { member(0.5, 2000), member(0.6, 2000), member(0.9, 2000), member(0.55, 2000) },
		groupDps = 2000,
		roshHp = 5000,
		roshMax = 10000,
	})
	T.ok(not ok, "hurt")
	T.ok(string.find(why, "group-hurt", 1, true) ~= nil, why)
	T.near(numbers.avg, 0.6375, 1e-9, "average")
	-- Roshan already at half: nothing to tank, a healthy group goes.
	T.ok(
		R.GroupFit({
			members = { member(0.9, 2000), member(0.9, 2000) },
			groupDps = 300,
			roshHp = 5000,
			roshMax = 10000,
		}),
		"Roshan at half"
	)
	T.ok(not R.GroupFit({ members = {} }), "nobody coming")
end)

T.test("time to half: right-click through armor 30, 70% of it lands, minus his regeneration", function()
	local R = rules()
	T.eq(R.HALF_CREDIT, 0.75, "credit (game 091 retune)")
	T.near(R.ArmorThrough(30), 1 / 2.8, 1e-9, "armor 30 lets 35.7% through")
	T.near(R.ArmorThrough(0), 1, 1e-9, "no armor")
	-- 1000 right-click: 1000 / 2.8 * 0.7 = 250 lands, 20 regenerates.
	T.near(R.HitDps(1000), 230, 1e-6, "1000 right-click")
	T.eq(R.HitDps(50), 0, "his regeneration outheals 50")
	T.near(R.HalfTime(10000, 10000, 1000), 5000 / 230, 1e-6, "full Roshan")
	T.eq(R.HalfTime(4000, 10000, 1000), 0, "already under half")
	T.near(R.HalfTime(10000, 10000, 0), 5000, 1e-9, "no damage: never")
end)

T.test("full-HP groups at 31:00: 5 carries' worth of right-click fit, 4 supports do not", function()
	local R = rules()
	local function group(n, maxHp, dps, minute)
		local members = {}
		for i = 1, n do
			members[i] = member(1.0, maxHp)
		end
		local roshHp = 6000 + 130 * minute
		return R.GroupFit({ members = members, groupDps = n * dps, roshHp = roshHp, roshMax = roshHp })
	end
	-- 5 x 2000 HP, 5 x 160 right-click: tank 5500 / 205 = 26.8s; half 5015 / (800 / 2.8 * 0.7 - 20) = 27.9s.
	local ok, why, numbers = group(5, 2000, 160, 31)
	T.ok(ok, "5 at 31:00 " .. why)
	T.near(numbers.tank, 5500 / 205, 1e-9, "tank")
	T.near(numbers.half, 5015 / (800 / 2.8 * 0.7 - 20), 1e-6, "half")
	T.ok(
		string.find(why, "dps=800,hit=180,spellDps=0)", 1, true) ~= nil,
		"the line names the right-click and what lands: " .. why
	)
	-- 4 x 1500 HP, 4 x 130: tank 3300 / 198 = 16.7s; half 5015 / (520 / 2.8 * 0.7 - 20) = 45.6s.
	ok, why = group(4, 1500, 130, 31)
	T.ok(not ok, "4 at 31:00 " .. why)
	T.ok(string.find(why, "tank-short", 1, true) ~= nil, why)
end)

-- Every committed take with recorded fit numbers (#12). { name, game second, tank, half }: tank / half are the
-- group(tank=,half=) seconds of the log, from the old model (half = Roshan's HP above half / half the right-click).
-- Games 088-091 print them on the commit line; older games only on the call lines before it (the call counts everyone
-- coming, often a minute or more before the commit), so those are an approximation. The logs round to whole seconds.
-- Logged(...) rebuilds the GroupFit input: Roshan's HP at that minute (6000 + 130 per minute, full), the right-click that
-- gave the logged half (roshMax / half), and five full-HP members whose pool gives the logged tank.
local function Logged(R, take)
	local minute, tank, half = take[2] / 60, take[3], take[4]
	local roshMax = 6000 + 130 * minute
	local pool = tank * (170 + R.SLAM_DPS * 5)
	local members = {}
	for i = 1, 5 do
		members[i] = member(1.0, pool / 5 / (1 - R.LEAVE_HP))
	end
	return R.GroupFit({ members = members, groupDps = roshMax / half, roshHp = roshMax, roshMax = roshMax })
end
-- Commits that passed the old check and failed (games 088-091: every commit line with fit=; 091's two lines are one
-- take, so six takes), then older failed takes from call-line fits.
local FAILED = {
	{ "091 dire 5/5 (Roshan 76% after 16s, four left under 45%, Radiant took him)", 1885, 21, 14 },
	{ "091 dire 4/5 (the same take, the first commit line)", 1885, 17, 17 },
	{ "088 radiant 4/4 (left Roshan at 34%)", 1297, 16, 19 },
	{ "088 dire 4/4 (left him at 18%)", 1681, 14, 18 },
	{ "089 dire 5/5 (left at 82% after 19s)", 1594, 17, 17 },
	{ "089 dire 5/5 (left at 94% after 15s)", 2069, 18, 14 },
	{ "089 dire 4/5 (left at 75% after 20s)", 2199, 18, 17 },
	{ "087 radiant 4/4 (left at 90%)", 1048, 11, 12 },
	{ "083 dire 4/5 (left at 51%)", 1963, 13, 16 },
	{ "083 dire 4/4 (left at 51%)", 2034, 12, 16 },
	{ "081 dire 5/5 (left at 83%)", 1572, 13, 15 },
	{ "069 radiant 3/5 (left at 66%)", 1116, 14, 16 },
	{ "069 dire 3/4 (left at 28%)", 1403, 14, 15 },
}
-- Kills (games 074-087, call-line fits) that still pass: a fast group.
local KILLED = {
	{ "074 dire (died t=4252)", 4216, 37, 10 },
	{ "083 radiant (Aegis t=3275)", 3246, 34, 8 },
	{ "084 radiant (died t=3793)", 3742, 38, 8 },
	{ "085 dire (Aegis t=2001)", 1963, 24, 10 },
	{ "085 dire (Aegis t=2677)", 2637, 30, 9 },
	{ "085 dire (Aegis t=3569)", 3488, 24, 12 },
	{ "087 dire (died t=1647; a human on the team took the Aegis)", 1622, 17, 10 },
}
-- Kills that the new check drops (the cost of the retune; a slower group, call-line fits only).
local KILLED_DROPPED = {
	{ "074 radiant (died t=2486)", 2455, 26, 16 },
	{ "078 radiant (died t=1497)", 1457, 17, 13 },
	{ "081 dire (died t=2011)", 1981, 14, 11 },
	{ "082 radiant (died t=851)", 809, 18, 16 },
	{ "082 radiant (died t=1952; a human took the Aegis)", 1917, 12, 12 },
	{ "085 radiant (died t=1261)", 1240, 14, 14 },
}
-- Takes that failed with the check passing: the cause was not the tank model (enemies came, the group split).
local FAILED_BUT_FIT = {
	{ "087 radiant 3/5 by=window (left at 60%)", 1337, 22, 10 },
	{ "087 dire 4/4 (left at 48%; the next take killed him)", 1535, 17, 10 },
}

T.test("recorded takes: every failed commit of games 088-091 drops, the fast kills still pass", function()
	local R = rules()
	for _, take in ipairs(FAILED) do
		local ok, why, numbers = Logged(R, take)
		T.near(numbers.tank, take[3], 1e-6, "rebuilt tank: " .. take[1])
		T.ok(not ok, "failed, dropped now: " .. take[1] .. " " .. why)
	end
	for _, take in ipairs(KILLED) do
		local ok, why = Logged(R, take)
		T.ok(ok, "killed, still passes: " .. take[1] .. " " .. why)
	end
	for _, take in ipairs(KILLED_DROPPED) do
		local ok, why = Logged(R, take)
		T.ok(not ok, "killed, dropped now: " .. take[1] .. " " .. why)
	end
	for _, take in ipairs(FAILED_BUT_FIT) do
		local ok, why = Logged(R, take)
		T.ok(ok, "still passes (not a tank-model failure): " .. take[1] .. " " .. why)
	end
end)

T.test("the fit line names the weakest member's seconds to the leave line (low=)", function()
	local R = rules()
	-- The 95% hero (2000 HP): 1900 - 900 = 1000 above the 45% line, 1000 / (170 + 7) = 5.6s;
	-- the 50% hero: margin 100, 100 / 177 = 0.6s.
	local ok, why, numbers = R.GroupFit({
		members = { member(0.95, 2000), member(0.5, 2000), member(1.0, 2000) },
		groupDps = 600,
		roshHp = 5000,
		roshMax = 10000,
	})
	T.ok(ok, why)
	T.near(numbers.low, 100 / 177, 1e-9, "low")
	T.ok(string.find(why, "low=1,", 1, true) ~= nil, why)
end)

T.test("finish clear: under 36% with no foe near the pit", function()
	local R = rules()
	T.ok(R.FinishClear(0.18, 0), "game 088 Dire t=1724 (18%, foes=0)")
	T.ok(R.FinishClear(0.34, 0), "game 088 Radiant t=1347 (34%, foes=0)")
	T.ok(R.FinishClear(0.355, 0), "game 088 Radiant t=1352 (printed 0.35)")
	T.ok(not R.FinishClear(0.18, 1), "a foe near the pit")
	T.ok(not R.FinishClear(0.5, 0), "Roshan at half")
	T.ok(not R.FinishClear(nil, 0), "Roshan's HP unknown")
	-- The stepped-out heroes stood 1618-2014 from the pit in game 088.
	T.ok(R.FINISH_HITTER_RANGE >= 2014, "hitter range covers them")
end)

T.test("a human who has not pinged is not in the take, and the walk has to fit the window (game 092)", function()
	local R = rules()
	T.ok(not R.CountsForTake({ human = true, pinged = false, acked = false, onTheWay = false }), "human, no ping")
	T.ok(R.CountsForTake({ human = true, pinged = true, acked = false, onTheWay = false }), "human pinged")
	T.ok(R.CountsForTake({ human = true, pinged = false, acked = true, onTheWay = false }), "human already coming")
	T.ok(R.CountsForTake({ human = false, pinged = false, acked = false, onTheWay = true }), "bot the call asks")
	T.ok(not R.CountsForTake({ human = false, pinged = false, acked = false, onTheWay = false }), "bot not coming")
	-- Game 092 t=1743: need=30 left=34, then the walk used the window. 20s walk + 16s kill does not fit 34.
	T.ok(not R.WalkFitsWindow(20, 16, 34), "walk plus kill over the window")
	T.ok(R.WalkFitsWindow(10, 16, 34), "walk plus kill inside the window")
	T.ok(R.WalkFitsWindow(40, 20, nil), "no kill window")
	T.near(R.WalkSeconds(900, 300), 3, 1e-9, "900 at 300")
	T.near(R.WalkSeconds(900, 0), 3, 1e-9, "missing speed uses 300")
end)

-- Game 273 t=3435-3501 (#306): Weaver pinged Roshan, the order's power read counted him (`human-order-power ok=yes
-- n=5`), and the gather dropped the take as `weak-group coming=4 declined=weaver` three times.
T.test("the human who ordered Roshan acks the gather, as the order's power read counts him (game 273)", function()
	local R = rules()
	-- The power read's rule (human_orders.lua RoshanPower).
	T.ok(R.HumanCounts(true, false), "the ordering human, far from the pit")
	T.ok(R.HumanCounts(false, true), "another human at the pit")
	T.ok(not R.HumanCounts(false, false), "another human away from the pit")
	-- The gather's member set (mode_roshan_generic.lua RoshanGather): the same human rule.
	local far = { human = true, ordered = true, atPit = false }
	T.ok(R.GatherAcked(far), "ordering human 9500 away: acked, waited for and counted")
	T.ok(R.GatherAcked({ human = true, ordered = false, atPit = true }), "a human at the pit")
	T.ok(not R.GatherAcked({ human = true, ordered = false, atPit = false }), "a human with no order, away: declined")
	-- A human's active mode is no answer (cursor review fix A.6).
	T.ok(not R.GatherAcked({ human = true, roshMode = true }), "a human's Roshan mode alone")
	T.ok(R.GatherAcked({ self = true }), "the bot itself")
	T.ok(R.GatherAcked({ human = false, roshMode = true }), "a bot in Roshan mode")
	T.ok(not R.GatherAcked({ human = false, roshMode = false }), "a bot in another mode")
	-- Same answers for the gather and the power read, whatever the inputs.
	for _, ordered in ipairs({ true, false }) do
		for _, atPit in ipairs({ true, false }) do
			T.eq(
				R.GatherAcked({ human = true, ordered = ordered, atPit = atPit }),
				R.HumanCounts(ordered, atPit),
				string.format("ordered=%s atPit=%s", tostring(ordered), tostring(atPit))
			)
		end
	end
end)

T.test("the team's Roshan order names its human (RoshanGather reads him, game 273)", function()
	T.stub.reset({ hero = "npc_dota_hero_puck", time = 3435 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	Orders.state.order = nil
	T.eq(Orders.TeamRoshCall(), false, "no order")
	Orders.state.order = {
		id = 14,
		kind = "rosh",
		tier = "force-near",
		from = human,
		bots = {},
		acked = {},
		untilAt = 99999,
		startedAt = 3435,
	}
	local call, from = Orders.TeamRoshCall()
	T.eq(call, "order", "a forced Roshan order")
	T.eq(from, human, "its human")
	Orders.state.order.tier = "ask"
	call, from = Orders.TeamRoshCall()
	T.eq(call, "ping", "an asked Roshan ping")
	T.eq(from, human, "its human")
	Orders.state.order = nil
end)

T.test("walk budget: walk + kill + 3 like the gather's straggler wait (cursor review A.2, A.3, A.5)", function()
	local R = rules()
	-- The gather's windowTight is window < walk + kill + 3: 15 + 16 + 3 = 34 still fits a window of 34, 35 does not.
	T.ok(R.WalkFitsWindow(15, 16, 34), "15 + 16 + 3 fits 34")
	T.ok(not R.WalkFitsWindow(16, 16, 34), "16 + 16 + 3 is over 34")
	T.ok(not R.WalkFitsWindow(17, 16, 34), "fits without the margin (33), not with it")
	-- The walk the gather waits for is the GatherMinimum-th shortest, not the farthest member's (who may TP).
	local members = { { walk = 40 }, { walk = 8 }, { walk = 12 }, { walk = 10 } }
	T.eq(R.GatherWalk(members, 3), 12, "third shortest")
	T.eq(R.GatherWalk(members, 2), 10, "second shortest")
	T.eq(R.GatherWalk(members, 9), 40, "more than the members: the longest")
	T.eq(R.GatherWalk({}, 3), 0, "no members")
	T.eq(members[1].walk, 40, "members are not re-sorted")
	-- A late kill window: the farthest walk (40) would drop the call as walk-long; the gather's group (12) fits.
	T.ok(not R.WalkFitsWindow(40, 16, 34) and R.WalkFitsWindow(R.GatherWalk(members, 3), 16, 34), "far ally no veto")
	T.ok(R.COMMIT_RANGE > R.GATHER_OUTSIDE, "the commit range reaches past the gather spot")
end)

T.test("team drop hold: one bot's drop holds the team's calls (game 099 43:16-44:05)", function()
	local R = rules()
	-- Game 099: Templar Assassin dropped nobody-acked at 2596 (30s), Zeus and Spirit Breaker at 2604, Keeper of the
	-- Light at 2612; the calls at 2614, 2628-2629 and 2634 came in between.
	local untilAt = R.TeamDropUntil(nil, 2596, 30)
	T.eq(untilAt, 2626, "first drop")
	T.ok(2614 < untilAt, "the 2614 window call is held")
	untilAt = R.TeamDropUntil(untilAt, 2604, 30)
	T.eq(untilAt, 2634, "a later drop moves the end")
	T.eq(R.TeamDropUntil(untilAt, 2610, 20), 2634, "a shorter commit-fit hold does not cut it")
end)

T.test("team drop hold ends a commit unless 2+ hit Roshan; a kill-window call yields to a window (game 100)", function()
	local R = rules()
	-- Game 100 t=2264: Death Prophet and Dark Willow committed, nobody hitting, under Lina's hold.
	T.ok(not R.TeamDropKeepsCommit(true, 0), "committed, nobody hitting: held")
	T.ok(not R.TeamDropKeepsCommit(true, 1), "one hitter: held")
	T.ok(R.TeamDropKeepsCommit(true, 2), "two hitting: the take goes on")
	T.ok(not R.TeamDropKeepsCommit(false, 3), "not committed: held")
	-- t=2265-2272: 4 Dire dead, advantage window running, 2 of ours near the pit.
	T.ok(R.KillWindowYieldsToAdvantage(true, 2), "window running, 2 at the pit: stay on the push")
	T.ok(not R.KillWindowYieldsToAdvantage(true, 3), "3 already at the pit: take him")
	T.ok(not R.KillWindowYieldsToAdvantage(false, 0), "no window: the call goes")
end)

T.test("pit held: their team seen at the pit lately makes the gather unsafe", function()
	local R = rules()
	T.ok(R.PitHeld(5, 0), "all five there, none of ours")
	T.ok(R.PitHeld(3, 3), "three against three")
	T.ok(not R.PitHeld(3, 4), "we have more there")
	T.ok(not R.PitHeld(2, 0), "two are not their team")
	T.ok(not R.PitHeld(nil, nil), "nothing known")
end)

-- #12, game 103 fix 6 (maintainer: "for roshan, count spell damage too"). npc_units "npc_dota_roshan"
-- MagicalResistance 55, ArmorPhysical 30.
T.test("spell damage on Roshan: resistances and cooldowns (game 103 fix 6)", function()
	local R = rules()
	T.eq(R.MAGIC_RESIST, 0.55)
	-- 300 magical every 10s: 300 * 0.45 / 10 = 13.5 per second.
	T.near(R.SpellDps({ { damage = 300, cooldown = 10, damageType = "magical" } }), 13.5, 1e-9, "magical")
	T.near(R.SpellDps({ { damage = 200, cooldown = 8, damageType = "pure" } }), 25, 1e-9, "pure stays as is")
	T.near(
		R.SpellDps({ { damage = 280, cooldown = 4, damageType = "physical" } }),
		70 / 2.8,
		1e-9,
		"physical: his armor"
	)
	T.near(
		R.SpellDps({ { damage = 100, cooldown = 0.5, damageType = "pure" } }),
		100,
		1e-9,
		"a cooldown under 1s counts 1s"
	)
	T.eq(R.SpellDps({ { damage = 0, cooldown = 5 } }), 0, "no damage value")
	T.eq(R.SpellDps(nil), 0, "no spells")
	-- Added after the right-click: 1000 right-click (230 after regeneration) and 100 spell damage.
	T.near(R.HitDps(1000, 100), 330, 1e-6, "right-click and spells")
	T.near(R.HitDps(1000), 230, 1e-6, "no spells: as before")
	T.near(R.HalfTime(10000, 10000, 1000, 100), 5000 / 330, 1e-6, "spells shorten the time to half")
end)

T.test("the group fit counts spell damage and logs it (game 103 25:00 tank=22 half=31)", function()
	local R = rules()
	local members = {}
	for _ = 1, 5 do
		members[#members + 1] = { hp = 2000, maxHp = 2000, roshDps = 170 }
	end
	local s = { members = members, groupDps = 1000, roshHp = 9000, roshMax = 9000 }
	local _, _, plain = R.GroupFit(s)
	s.spellDps = 150
	local _, why, withSpells = R.GroupFit(s)
	T.ok(withSpells.half < plain.half, "spells shorten the half")
	T.eq(withSpells.spellDps, 150)
	T.ok(string.find(why, "spellDps=150", 1, true) ~= nil, why)
end)

-- #12, game 103 fix 7 (maintainer: "can bot cast cheap single unit target spell first for roshan to break the spell
-- block?"). npc_abilities "roshan_spell_block": passive, AbilityCooldown 15.
T.test("spell block: the cheapest ready short-cooldown spell pops it (game 103 fix 7)", function()
	local R = rules()
	local pick = R.SpellBlockPopper({
		{ id = 3, mana = 120, cooldown = 12, ready = true },
		{ id = 1, mana = 90, cooldown = 8, ready = true },
		{ id = 2, mana = 50, cooldown = 100, ready = true, ultimate = true },
		{ id = 4, mana = 40, cooldown = 30, ready = true },
		{ id = 5, mana = 30, cooldown = 10, ready = true, channel = true },
		{ id = 6, mana = 20, cooldown = 10, ready = false },
	})
	T.eq(pick.id, 1, "90 mana, 8s: no ultimate, no 30s cooldown, no channel, not one on cooldown")
	T.eq(
		R.SpellBlockPopper({
			{ id = 4, mana = 90, ready = true, cooldown = 5 },
			{ id = 2, mana = 90, ready = true, cooldown = 5 },
		}).id,
		2,
		"a tie: the lower id"
	)
	T.eq(R.SpellBlockPopper({}), nil, "nobody")
end)

-- #12, game 104 fix 1: the block always read mod=yes abilityCd=-1.0, so the pop's time is the only clock.
-- npc_abilities.txt "roshan_spell_block" AbilityCooldown 15.0.
T.test("spell block timer: hold after the pop, then free until the block is back (game 104 fix 1)", function()
	local R = rules()
	T.eq(R.SPELL_BLOCK_CD, 15)
	local backAt = R.SpellBlockBackAt(100, 0.3)
	T.near(backAt, 114.3, 1e-9, "15s after the spell lands, less the margin")
	T.eq(R.SpellBlockCast({ now = 99 }), false, "no pop: the block is up")
	local cast, why = R.SpellBlockCast({ now = 100.2, popAt = 100, backAt = backAt })
	T.eq(cast, false, "right after the pop order: held")
	T.eq(why, "held")
	cast, why = R.SpellBlockCast({ now = 100.6, popAt = 100, backAt = backAt })
	T.eq(cast, true, "0.5s after the pop: free")
	T.eq(why, "down")
	T.eq(R.SpellBlockCast({ now = 114, popAt = 100, backAt = backAt }), true, "still down at 14s")
	T.eq(R.SpellBlockCast({ now = 114.3, popAt = 100, backAt = backAt }), false, "back up")
end)

T.test("spell block pop: the cast seen from the mana spent (game 104: Spirit Siphon cd=0)", function()
	local R = rules()
	T.eq(R.PopCast(500, 441, 60), "yes", "60 spent, a little regeneration")
	T.eq(R.PopCast(500, 503, 60), "no", "nothing spent")
	T.eq(R.PopCast(500, 500, 0), "unknown", "a free spell")
	T.eq(R.PopCast(500, nil, 60), "unknown", "no read")
end)

T.test("spell damage keys: Lina's nukes (game 104 fix 2)", function()
	local R = rules()
	local function has(keys, key)
		for _, k in ipairs(keys) do
			if k == key then
				return true
			end
		end
		return false
	end
	local slave = R.DamageKeys("lina_dragon_slave")
	T.eq(slave[1], "damage", "the plain name first")
	T.eq(slave[2], "dragon_slave_damage", "npc_dota_hero_lina.txt")
	T.ok(has(R.DamageKeys("lina_light_strike_array"), "light_strike_array_damage"), "npc_dota_hero_lina.txt")
	T.ok(has(R.DamageKeys("vengefulspirit_magic_missile"), "magic_missile_damage"), "a one-word hero prefix")
	T.ok(has(R.DamageKeys("crystal_maiden_crystal_nova"), "crystal_nova_damage"), "a two-word hero prefix")
	T.ok(not has(R.DamageKeys("lina_dragon_slave"), "bonus_damage"), "no buff values")
	T.ok(not has(R.DamageKeys("lina_dragon_slave"), "damage_per_second"), "no damage over time")
end)

-- #12, game 105 fix A.1: at t=1200 the clock pit flipped to the other side under a group hitting Roshan at 60%.
T.test("Roshan take location: seen Roshan, then the commit's pit, then the clock pit", function()
	local R = rules()
	local loc, src = R.TakeLocation("roshan", 0, "commit", "clock")
	T.eq(loc, "roshan", "seen now: his own location")
	T.eq(src, "seen", "src")
	loc, src = R.TakeLocation("roshan", 3, "commit", "clock")
	T.eq(src, "seen", "seen 3s ago still counts")
	loc, src = R.TakeLocation("roshan", 3.5, "commit", "clock")
	T.eq(loc, "commit", "not seen for 3.5s: the commit's pit")
	T.eq(src, "commit", "src")
	loc, src = R.TakeLocation(nil, nil, nil, "clock")
	T.eq(loc, "clock", "no sighting, no commit: the clock pit")
	T.eq(src, "pit", "src")
end)

T.test("Roshan pit switch: seconds to the change and the take gate (game 105 t=1171 and t=1184)", function()
	local R = rules()
	T.eq(R.PitSwitchLeft(600), 300, "before 15:00 the first change is at 15:00")
	T.eq(R.PitSwitchLeft(1171), 29, "29s to 20:00")
	T.eq(R.PitSwitchLeft(1184), 16, "16s to 20:00")
	T.eq(R.PitSwitchLeft(1200), 300, "just changed")
	T.ok(R.PitSwitchBlocks(35, 29, nil), "t=1171 call: need 35 with 29 left, Roshan unseen")
	T.ok(R.PitSwitchBlocks(30, 16, 1.0), "t=1184 commit: kill 30 with 16 left")
	T.ok(not R.PitSwitchBlocks(30, 16, 0.35), "Roshan under 40%: goes")
	T.ok(not R.PitSwitchBlocks(20, 29, 1.0), "fits before the change")
	T.ok(not R.PitSwitchBlocks(999, 29, 1.0), "nobody counted (999): the other checks decide")
end)

T.test("spell block pop: only for a follow-up caster (game 105: four pops, no single-target cast)", function()
	local R = rules()
	T.ok(not R.PopHasFollowUp({}, 3, 100), "nobody asked")
	T.ok(not R.PopHasFollowUp({ [3] = 100 }, 3, 100), "only the popper asked")
	T.ok(R.PopHasFollowUp({ [3] = 100, [4] = 98 }, 3, 100), "another bot asked 2s ago")
	T.ok(not R.PopHasFollowUp({ [4] = 96 }, 3, 100), "the ask is 4s old")
end)

T.test("spell block pop: the popper's own ask counts with a second spell (game 106 fix A.7)", function()
	local R = rules()
	T.ok(not R.PopHasFollowUp({ [3] = 100 }, 3, 100, false), "only the pop spell: its ask is about the pop")
	T.ok(R.PopHasFollowUp({ [3] = 100 }, 3, 100, true), "a second single-target spell: its own ask counts")
	T.ok(not R.PopHasFollowUp({ [3] = 96 }, 3, 100, true), "the ask is 4s old")
end)

T.test("rosh peek: not alone into enemies unseen for 10s (game 106 fix A.6, 30:10)", function()
	local R = rules()
	T.ok(R.PeekUnseenBlocks(4, false), "Dark Willow alone, 4 Dire unseen")
	T.ok(not R.PeekUnseenBlocks(4, true), "an ally within 1200: goes")
	T.ok(not R.PeekUnseenBlocks(2, false), "two unseen: goes")
	T.eq(R.PEEK_UNSEEN_SECONDS, 10, "unseen for 10s")
end)

-- #306 round 9 (maintainer, 2026-12-28: "bots can go without human confirmation if they can fit 4 and no urgency for
-- other mode"). Game 276: the human pinged Roshan at t=2721, the gather read his distance as pending= 4150 (t=2740),
-- 4088 (t=2741), 4565 (t=2745), 5399 (t=2750), 7401 (t=2762) while four bots waited at the rally.
T.test("human away: the ordering human not closer for 10 s outside the ring is away", function()
	local R = rules()
	local ring = 2100
	local track = R.HumanAwayTrack(nil, 4524, 2728)
	T.eq(R.HumanAway(track, 4524, 2728, ring), false, "a new track is not away")
	-- Every think updates the one team track (here once a second; a gap over HUMAN_AWAY_STALE starts a new one). He
	-- comes in from 4524 (t=2728) to 4150 (t=2740), 34 a second.
	for t = 2729, 2740 do
		track = R.HumanAwayTrack(track, 4524 - (t - 2728) * 34, t)
	end
	T.ok(track.best < 4524 - R.HUMAN_AWAY_STEP, "came closer: best moves")
	T.ok(track.at > 2728, "and the clock starts again")
	local closest = track.at
	T.eq(R.HumanAway(track, 4150, 2740, ring), false, "still coming: not away")
	-- Then he walks off: 4088 at t=2741 (62 closer, not a step), 4565 at t=2745, 5399 at t=2750, 7401 at t=2762.
	track = R.HumanAwayTrack(track, 4088, 2741)
	T.eq(track.at, closest, "62 closer is not a step (HUMAN_AWAY_STEP)")
	for t = 2742, 2762 do
		track = R.HumanAwayTrack(track, 4088 + (t - 2741) * 146, t)
	end
	T.eq(track.at, closest, "walking away: the clock runs from his last step in")
	T.eq(R.HumanAway(track, 7401, closest + R.HUMAN_AWAY_SECONDS - 1, ring), false, "9 s: not yet")
	T.eq(R.HumanAway(track, 7401, closest + R.HUMAN_AWAY_SECONDS, ring), true, "10 s not closer: away")
	T.eq(R.HumanAway(track, 2000, 2762, ring), false, "inside the ring he is there")
	-- He turns round and comes: the wait starts again.
	track = R.HumanAwayTrack(track, 3800, 2763)
	T.eq(R.HumanAway(track, 3800, 2763, ring), false, "coming closer again: not away")
	-- Every bot of the gather updates the same track: the same second twice changes nothing.
	track = R.HumanAwayTrack(track, 3800, 2763)
	T.eq(track.at, 2763, "same update again")
	-- No gather counted him for more than HUMAN_AWAY_STALE seconds: a new track.
	local later = 2763 + R.HUMAN_AWAY_STALE + 1
	local fresh = R.HumanAwayTrack(track, 9000, later)
	T.eq(fresh.best, 9000, "a stale track starts again")
	T.eq(R.HumanAway(fresh, 9000, later, ring), false, "and is not away at once")
end)

T.test("human away: the bots go without him only when they fit and nothing is urgent", function()
	local R = rules()
	T.eq(R.GoWithoutHuman(true, nil), true, "fit, nothing urgent: go")
	T.eq(select(2, R.GoWithoutHuman(true, nil)), "fit", "why=fit")
	T.eq(R.GoWithoutHuman(false, nil), false, "the four do not fit: keep the old wait")
	T.eq(select(2, R.GoWithoutHuman(false, nil)), "no-fit", "why=no-fit")
	T.eq(R.GoWithoutHuman(true, "defend"), false, "a base defence is urgent: no")
	T.eq(select(2, R.GoWithoutHuman(true, "base")), "urgent", "why=urgent")
	-- Game 276 t=2725: the four bots read fit=tank-short(tank=16,half=35,n=4) without him; only the n=5 read with him
	-- passed (tank=22, half=19). The rule would not have taken Roshan without him there.
	T.eq(R.TankCovers(16, 35), false, "game 276: tank 16 against a half of 35 does not cover")
	T.eq(R.TankCovers(22, 19), true, "with him (n=5): covers")
end)
