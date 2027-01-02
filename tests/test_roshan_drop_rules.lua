-- #15: bots/lib/systems/roshan_drop_rules.lua (who takes the Aegis: the core with the most kills, the offlaner when
-- the pos 1/2 is underfarmed; which item it puts aside). cand() leaves freeSlot unset: a full bag (put-aside).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_drop_rules")
end

local function cand(id, kda, pos, dist, extra)
	local c =
		{ id = id, kda = kda, kills = 0, nw = 0, pos = pos, dist = dist, alive = true, canTake = true, human = false }
	for key, value in pairs(extra or {}) do
		c[key] = value
	end
	return c
end

T.test("aegis rules: KDA is (kills + assists) / max(1, deaths)", function()
	local R = rules()
	T.near(R.Kda(4, 2, 6), 5, 1e-9, "10 / 2")
	T.near(R.Kda(3, 0, 1), 4, 1e-9, "no deaths counts as one")
	T.near(R.Kda(nil, nil, nil), 0, 1e-9, "nothing known")
end)

T.test("aegis rules: every bag full, a core first, then kills, KDA, distance", function()
	local R = rules()
	local support = cand(14, 6, 5, 300)
	local carry = cand(10, 3, 1, 2900)
	T.eq(R.AegisClaimer({ support, carry }).id, 14, "the carry is not at the pit (2900): the support at it")
	local lowerCore = cand(11, 2, 2, 700)
	local pick, why = R.AegisClaimer({ support, carry, lowerCore })
	T.eq(pick.id, 11, "a core at the pit before a support with a better KDA")
	T.eq(why, "most-kills", "why")
	T.eq(
		R.AegisClaimer({ cand(12, 4, 3, 500, { kills = 2 }), cand(10, 9, 1, 700, { kills = 1 }) }).id,
		12,
		"kills first"
	)
	T.eq(R.AegisClaimer({ cand(12, 4, 3, 500, { kills = 2 }), cand(10, 5, 1, 700, { kills = 2 }) }).id, 10, "then KDA")
	T.eq(R.AegisClaimer({ cand(12, 4, 3, 700), cand(10, 4, 1, 500) }).id, 10, "then the nearer")
	T.eq(R.AegisClaimer({ cand(13, 2, 4, 500), cand(12, 2, 4, 500) }).id, 12, "all the same: lower player ID")
end)

T.test("aegis rules: the most kills takes it, a full bag or a free slot does not matter", function()
	local R = rules()
	-- Game 133, t=2192: Visage (pos 3, 2 kills, free slot) got it over Necrophos (pos 2, 9 kills, full bag).
	local visage = cand(11, 2.5, 3, 300, { kills = 2, nw = 12000, freeSlot = true })
	local necro = cand(12, 9, 2, 350, { kills = 9, nw = 15000 })
	local pick, why = R.AegisClaimer({ visage, necro })
	T.eq(pick.id, 12, "Necrophos, the most kills")
	T.eq(why, "most-kills", "why")
	T.eq(R.Rank(necro), "most-kills", "a full bag does not demote a core")
	local support = cand(14, 20, 5, 212, { freeSlot = true, kills = 15 })
	pick = R.AegisClaimer({ support, necro })
	T.eq(pick.id, 12, "a core before a support with more kills")
	pick, why = R.AegisClaimer({ support, cand(15, 2, 4, 228, { freeSlot = true }) })
	T.eq(pick.id, 14, "supports only: the most kills")
	T.eq(why, "support-free", "why")
	pick, why = R.AegisClaimer({ cand(14, 9, 5, 212), cand(15, 2, 4, 228, { kills = 1 }) })
	T.eq(pick.id, 15, "two supports, full bags")
	T.eq(why, "put-aside", "why")
end)

T.test("aegis rules: a core with all nine slots full goes after a core with any free slot", function()
	local R = rules()
	-- Game 138, t=3685: Bex (pos 2, 15 kills, KDA 4.00, 227 away, nine slots full) claimed it over Templar Assassin
	-- (pos 1, KDA 5.00, 203 away; the maintainer saw a free backpack slot, the log has no line for her bag; her
	-- kills are not logged, 10 here) and lost her Chasm Stone (`room lost chasm_stone why=no-room`).
	local function bex(extra)
		local c = cand(12, 4, 2, 227, { kills = 15, nw = 22711, bagFull = true })
		for key, value in pairs(extra or {}) do
			c[key] = value
		end
		return c
	end
	local function ta(extra)
		local c = cand(10, 5, 1, 203, { kills = 10, nw = 26894 })
		for key, value in pairs(extra or {}) do
			c[key] = value
		end
		return c
	end
	local pick, why = R.AegisClaimer({ bex(), ta() })
	T.eq(pick.id, 10, "Templar Assassin, who has room")
	T.eq(why, "most-kills", "why")
	pick, why = R.AegisClaimer({ bex(), ta({ bagFull = true }) })
	T.eq(pick.id, 12, "both bags full: the most kills, as before")
	T.eq(why, "most-kills", "why")
	pick = R.AegisClaimer({ bex({ bagFull = false }), ta() })
	T.eq(pick.id, 12, "Bex has room: the most kills")
	pick = R.AegisClaimer({ bex(), ta({ dist = 1500 }) })
	T.eq(pick.id, 12, "Templar Assassin is not at the pit: Bex still claims")
	pick = R.AegisClaimer({ bex(), ta({ retreating = true }) })
	T.eq(pick.id, 12, "Templar Assassin is retreating: Bex still claims")
	pick, why = R.AegisClaimer({ bex(), ta() }, { current = 12 })
	T.eq(pick.id, 12, "a kept claim is not taken away for a full bag")
	T.eq(why, "kept", "why")
	pick, why = R.AegisClaimer({ bex({ dist = 1500 }), ta({ dist = 1600 }) })
	T.eq(pick.id, 10, "nobody fit: the core with room walks in first too")
	T.eq(why, "walk", "why")
	pick = R.AegisClaimer({ cand(14, 2, 5, 212, { kills = 3, bagFull = true }), cand(15, 2, 4, 228, { kills = 1 }) })
	T.eq(pick.id, 15, "supports: the one with room first too")
	-- Maintainer, 2026-12-13: every core's nine slots full -> a support with room takes it; a core with room still
	-- goes first.
	local support = cand(15, 2, 4, 228, { kills = 1, freeSlot = true })
	pick, why = R.AegisClaimer({ bex(), ta({ bagFull = true }), support })
	T.eq(pick.id, 15, "every core full: the support with room")
	T.eq(why, "support-free", "why")
	pick = R.AegisClaimer({ bex(), ta(), support })
	T.eq(pick.id, 10, "a core with room still goes before the support")
	pick = R.AegisClaimer({ bex(), ta({ bagFull = true }), cand(15, 2, 4, 228, { kills = 1, bagFull = true }) })
	T.eq(pick.id, 12, "every bag full: the core with the most kills")
	-- The underfarmed hand-over does not give it to an offlaner with nine full slots when the carry has room.
	local offlane = cand(13, 2, 3, 400, { kills = 2, nw = 30000, bagFull = true })
	pick, why = R.AegisClaimer({ bex(), ta(), offlane })
	T.eq(pick.id, 10, "the offlaner's bag is full: Templar Assassin keeps it")
	T.eq(why, "most-kills", "why")
	offlane.bagFull = nil
	pick, why = R.AegisClaimer({ bex(), ta(), offlane })
	T.eq(pick.id, 13, "the offlaner has room: the underfarmed rule as before")
	T.eq(why, "underfarmed", "why")
	pick, why = R.AegisClaimer({
		bex(),
		ta({ bagFull = true }),
		cand(13, 2, 3, 400, { kills = 2, nw = 30000, bagFull = true }),
	})
	T.eq(pick.id, 13, "every bag full: Bex first by kills, a pos 2 under the offlaner's net worth hands it over")
	T.eq(why, "underfarmed", "why")
end)

T.test("aegis rules: an underfarmed carry or mid hands it to the offlaner", function()
	local R = rules()
	local carry = cand(10, 6, 1, 300, { kills = 8, nw = 9000 })
	local offlane = cand(12, 2, 3, 600, { kills = 1, nw = 11000 })
	local pick, why, _, passed = R.AegisClaimer({ carry, offlane })
	T.eq(pick.id, 12, "the offlaner")
	T.eq(why, "underfarmed", "why")
	T.eq(passed.id, 10, "the passed core")
	pick, why = R.AegisClaimer({ cand(10, 6, 1, 300, { kills = 8, nw = 12000 }), offlane })
	T.eq(pick.id, 10, "not underfarmed: the most kills")
	T.eq(why, "most-kills", "why")
	pick, why = R.AegisClaimer({ carry, cand(12, 2, 3, 600, { nw = 11000, retreating = true }) })
	T.eq(pick.id, 10, "the offlaner has to leave: no hand-over")
	pick, why = R.AegisClaimer({ carry, cand(12, 2, 3, 5000, { nw = 11000 }) })
	T.eq(pick.id, 10, "the offlaner is not near")
	pick, why = R.AegisClaimer({ carry, offlane }, { current = 10 })
	T.eq(why, "kept", "a kept claim is not taken away")
	pick, why = R.AegisClaimer({
		cand(12, 6, 3, 300, { kills = 8, nw = 9000 }),
		cand(10, 2, 1, 600, { kills = 1, nw = 11000 }),
	})
	T.eq(pick.id, 12, "the most kills is the offlaner himself")
	T.eq(why, "most-kills", "why")
end)

T.test("aegis rules: the underfarmed hand-over only to an offlaner within 800 (2027-01-02, question 5)", function()
	local R = rules()
	T.eq(R.UNDERFARMED_DIST, 800, "the decision's distance")
	local carry = cand(10, 6, 1, 300, { kills = 8, nw = 9000 })
	local pick, why, _, passed, skipped = R.AegisClaimer({ carry, cand(12, 2, 3, 800, { nw = 11000 }) })
	T.eq(pick.id, 12, "800 away: the offlaner, as before")
	T.eq(why, "underfarmed", "why")
	T.eq(passed.id, 10, "the passed core")
	T.eq(skipped, nil, "nothing skipped")
	pick, why, _, passed, skipped = R.AegisClaimer({ carry, cand(12, 2, 3, 801, { nw = 11000 }) })
	T.eq(pick.id, 10, "801 away: the normal order, the carry")
	T.eq(why, "most-kills", "why: the carry's own rank")
	T.eq(passed, nil, "no core passed over")
	T.eq(skipped.id, 12, "the offlaner skipped for his distance")
	-- Game 398, t=2364: Kunkka (pos 3, nw 15763) 3321 from the Aegis got it over Viper (pos 1, nw 13074) at the pit,
	-- with four allies near; nobody took it.
	local viper = cand(10, 9, 1, 150, { kills = 9, nw = 13074 })
	local kunkka = cand(12, 29, 3, 3321, { kills = 11, nw = 15763 })
	pick, why, _, _, skipped = R.AegisClaimer({ viper, kunkka, cand(14, 3, 5, 200), cand(15, 2, 4, 250) })
	T.eq(pick.id, 10, "game 398: Viper at the pit")
	T.eq(why, "most-kills", "why")
	T.eq(skipped.id, 12, "Kunkka skipped")
	-- Game 407, t=4563: the same with a free main slot on Kunkka (3802 away).
	pick, why, _, _, skipped = R.AegisClaimer({
		cand(10, 13, 1, 180, { kills = 10, nw = 23468 }),
		cand(12, 10.25, 3, 3802, { kills = 10, nw = 32706, freeSlot = true }),
	})
	T.eq(pick.id, 10, "game 407: the carry at the pit")
	T.eq(skipped.id, 12, "the far offlaner skipped")
	-- Not the distance alone: no skip to report.
	pick, why, _, _, skipped = R.AegisClaimer({ carry, cand(12, 2, 3, 3000, { nw = 8000 }) })
	T.eq(pick.id, 10, "not underfarmed")
	T.eq(skipped, nil, "not underfarmed: no skip")
	pick, why, _, _, skipped = R.AegisClaimer({ carry, cand(12, 2, 3, 3000, { nw = 11000, retreating = true }) })
	T.eq(skipped, nil, "the offlaner has to leave: no skip")
	-- A contest answer drops the skip (the claim moves to the nearest that can take it).
	pick, why, _, _, skipped = R.AegisClaimer({
		cand(10, 6, 1, 700, { kills = 8, nw = 9000 }),
		cand(12, 2, 3, 3000, { nw = 11000 }),
		cand(14, 1, 5, 100, { freeSlot = true }),
	}, { contest = true })
	T.eq(pick.id, 14, "a contest: the nearest with a free slot")
	T.eq(why, "contest", "why")
	T.eq(skipped, nil, "no skip on a contest answer")
end)

T.test("aegis rules: the order applies inside a tier: a fit support beats a core not at the pit", function()
	local R = rules()
	local support = cand(14, 9, 5, 212, { freeSlot = true })
	local farCore = cand(11, 5.5, 2, 1500, { freeSlot = true })
	local pick, why = R.AegisClaimer({ support, farCore })
	T.eq(pick.id, 14, "the core is 1500 away: not fit")
	T.eq(why, "support-free", "why")
	pick, why = R.AegisClaimer({ support, cand(11, 5.5, 2, 228, { freeSlot = true }) }, { current = 14 })
	T.eq(pick.id, 14, "a support's claim is kept when a core with a free slot arrives")
	T.eq(why, "kept", "why")
end)

T.test("aegis rules: one claimer is kept until it is released", function()
	local R = rules()
	local first = cand(14, 2, 5, 800)
	local better = cand(10, 9, 1, 300)
	local pick, why = R.AegisClaimer({ first, better }, { current = 14 })
	T.eq(pick.id, 14, "a better KDA arriving does not take the claim over")
	T.eq(why, "kept", "why")
	pick = R.AegisClaimer({ cand(14, 2, 5, 800, { alive = false }), better }, { current = 14 })
	T.eq(pick.id, 10, "the claimer died: the next best")
	pick = R.AegisClaimer({ first, better }, { current = 14, excluded = { [14] = true } })
	T.eq(pick.id, 10, "a released claimer is skipped")
	pick = R.AegisClaimer({ cand(14, 2, 5, 7000), better }, { current = 14 })
	T.eq(pick.id, 10, "a claimer that walked out of range")
end)

T.test("aegis rules: nobody near that can take it, the next best by KDA does", function()
	local R = rules()
	local full = cand(10, 9, 1, 400, { canTake = false })
	local farAway = cand(11, 4, 2, 5200)
	local farther = cand(12, 1, 3, 4800)
	local pick, why = R.AegisClaimer({ full, farAway, farther })
	T.eq(pick.id, 11, "best KDA of the rest")
	T.eq(why, "far", "why")
	T.eq(R.AegisClaimer({ full, cand(13, 9, 1, 6500) }), nil, "nobody within 6000 either")
	local none, noneWhy = R.AegisClaimer({ full })
	T.eq(none, nil, "nobody at all")
	T.eq(noneWhy, "nobody", "why")
end)

T.test("aegis rules: a hero that can't stay at the pit is skipped when one that can is there", function()
	local R = rules()
	-- Game 084, 35:00: Lina (KDA 13) at 23% HP, retreating, 1091 from the Aegis; Lone Druid (KDA 10) 207 from it.
	local lina = cand(11, 13, 2, 1091, { hp = 0.23, retreating = true })
	local loneDruid = cand(12, 10, 1, 207, { hp = 0.96 })
	local pick, why = R.AegisClaimer({ lina, loneDruid })
	T.eq(pick.id, 12, "Lone Druid, who stands at it")
	T.eq(why, "most-kills", "why")
	T.eq(R.AegisClaimer({ cand(11, 13, 2, 300, { hp = 0.3 }), loneDruid }).id, 12, "under 35% HP")
	T.eq(R.AegisClaimer({ cand(11, 13, 2, 300, { retreating = true }), loneDruid }).id, 12, "retreating")
	T.eq(R.AegisClaimer({ cand(11, 13, 2, 1000), loneDruid }).id, 12, "further than 800")
	T.eq(R.AegisClaimer({ cand(11, 13, 2, 790, { hp = 0.35 }), loneDruid }).id, 11, "fit: the best KDA again")
end)

T.test("aegis rules: nobody fit, the one that can stay walks in, else the one that has to leave", function()
	local R = rules()
	local walking = cand(11, 2, 1, 1500)
	local leaving = cand(12, 9, 2, 200, { retreating = true })
	local pick, why = R.AegisClaimer({ walking, leaving })
	T.eq(pick.id, 11, "healthy and on the way beats retreating at the pit")
	T.eq(why, "walk", "why")
	pick, why = R.AegisClaimer({ leaving, cand(13, 3, 3, 400, { hp = 0.2 }) })
	T.eq(pick.id, 12, "only heroes that have to leave: still the best KDA, better than nobody")
	T.eq(why, "weak", "why")
end)

T.test("aegis rules: a claimer that has to leave hands over to a fit ally at once", function()
	local R = rules()
	local loneDruid = cand(12, 10, 1, 207, { hp = 0.96 })
	local pick, why, leaving = R.AegisClaimer(
		{ cand(11, 13, 2, 600, { retreating = true }), loneDruid, cand(13, 1, 5, 2000) },
		{ current = 11 }
	)
	T.eq(pick.id, 12, "the fit ally takes over")
	T.eq(why, "handover", "why")
	T.eq(leaving, "retreat", "the reason")
	pick, why, leaving = R.AegisClaimer({ cand(11, 13, 2, 600, { hp = 0.2 }), loneDruid }, { current = 11 })
	T.eq(pick.id, 12, "low HP")
	T.eq(why, "handover", "why")
	T.eq(leaving, "low-hp", "the reason")
	pick, why = R.AegisClaimer({ cand(11, 13, 2, 600, { hp = 0.3 }), loneDruid }, { current = 11 })
	T.eq(pick.id, 11, "hit once at the pit (30%, above 25%): kept, no flip")
	T.eq(why, "kept", "why")
	pick, why = R.AegisClaimer({ cand(11, 13, 2, 600, { retreating = true }), cand(13, 1, 5, 2000) }, { current = 11 })
	T.eq(pick.id, 11, "nobody fit to take over: kept")
	T.eq(why, "kept", "why")
	pick = R.AegisClaimer({ cand(11, 13, 2, 1500), loneDruid }, { current = 11 })
	T.eq(pick.id, 11, "a healthy claimer walking in keeps it, even with a fit ally closer")
	pick = R.AegisClaimer({ cand(11, 13, 2, 600, { retreating = true }), loneDruid }, {
		current = 11,
		excluded = { [12] = true },
	})
	T.eq(pick.id, 11, "a released ally is no successor")
end)

T.test("aegis rules: a human near gets the first go, then the bots", function()
	local R = rules()
	local human = cand(10, 1, 1, 500, { human = true })
	local bot = cand(11, 5, 2, 400)
	local pick, why = R.AegisClaimer({ human, bot }, { humanWait = true })
	T.eq(pick.id, 10, "the player first")
	T.eq(why, "human", "why")
	pick = R.AegisClaimer({ human, bot }, { humanWait = false, current = 10 })
	T.eq(pick.id, 11, "the wait is over: a bot takes it, the human claim is not kept")
end)

-- The contest (maintainer, 2026-12-25): "when an enemy hero is seen within about 1200 of the Aegis, or the claimer is
-- disabled, the nearest ally with a free slot takes it at once (the claim rule keeps deciding when nobody contests it)".
T.test("aegis contest: with an enemy hero at the Aegis the nearest ally that can take it does", function()
	local R = rules()
	-- The distances of game 245, t=2257: the claim went to Death Prophet (the most kills, 447 from the Aegis) while
	-- Earthshaker (193), Windrunner (204) and Keeper of the Light (274) stood closer.
	local function team(extra)
		return {
			cand(16, 5.25, 2, 447, { kills = 3, hp = 0.47 }),
			cand(17, 26, 3, 193, extra),
			cand(15, 4, 1, 204, { kills = 1 }),
			cand(18, 6, 5, 274),
		}
	end
	local pick, why = R.AegisClaimer(team())
	T.eq(pick.id, 16, "nobody contests it: the claim rule decides")
	T.eq(why, "most-kills", "why")
	pick, why = R.AegisClaimer(team(), { current = 16 })
	T.eq(pick.id, 16, "and the claimer keeps it, with three allies closer")
	T.eq(why, "kept", "why")
	local lost, loser
	pick, why, lost, loser = R.AegisClaimer(team(), { current = 16, contest = true })
	T.eq(pick.id, 17, "an enemy hero at the Aegis: the nearest ally takes the claim")
	T.eq(why, "contest", "a why of its own")
	T.eq(lost, "contest", "what the claimer lost it to")
	T.eq(loser.id, 16, "and who lost it")
	pick, why = R.AegisClaimer(team({ retreating = true }), { current = 16, contest = true })
	T.eq(pick.id, 15, "the nearest is retreating: the next nearest")
	T.eq(why, "contest", "why")
	pick, why, lost, loser = R.AegisClaimer(team(), { contest = true })
	T.eq(pick.id, 17, "a first claim in a contest goes to the nearest at once")
	T.eq(why, "contest", "why")
	T.eq(loser, nil, "nobody held it before")
	pick, why = R.AegisClaimer(team(), { current = 17, contest = true })
	T.eq(pick.id, 17, "the nearest keeps it")
	T.eq(why, "kept", "why")
	pick, why = R.AegisClaimer(team(), { current = 17 })
	T.eq(pick.id, 17, "and after the contest too: no way back to the first claimer")
	T.eq(why, "kept", "why")
end)

-- #119 item 9, game 374, t=2213-2214: Riki (most kills, pos 2, 184 from the Aegis, no free main slot) had the claim,
-- Beastmaster (pos 3, about as near, a free main slot) took it through Valve's item mode a second later. In a contest a
-- taker with a free main slot within CONTEST_STEP goes first (RoshanDropRules.FreeSlotFirst).
T.test("aegis contest: a taker with a free main slot goes before a claimer that has to put an item aside", function()
	local R = rules()
	local function team(beastDist)
		return {
			cand(11, 5, 2, 184, { kills = 5, hp = 0.46 }),
			cand(12, 2, 3, beastDist, { kills = 2, freeSlot = true }),
			cand(13, 1, 4, 209, { kills = 1 }),
			cand(14, 2, 1, 295, { kills = 1 }),
			cand(15, 1, 5, 277),
		}
	end
	local pick, why = R.AegisClaimer(team(171))
	T.eq(pick.id, 11, "no contest: the most kills, a room drop for it (maintainer, 2026-12-13)")
	T.eq(why, "most-kills", "why")
	T.eq(R.AegisClaimer(team(171), { current = 11 }).id, 11, "no contest: the claimer keeps it")
	for _, beastDist in ipairs({ 171, 197 }) do
		local what = string.format("Beastmaster %d from the Aegis", beastDist)
		local lost, loser
		pick, why, lost, loser = R.AegisClaimer(team(beastDist), { contest = true })
		T.eq(pick.id, 12, what .. ", a first claim in a contest: the free main slot")
		T.eq(why, "contest", what .. ": why")
		T.eq(loser, nil, what .. ": nobody held it before")
		pick, why, lost, loser = R.AegisClaimer(team(beastDist), { current = 11, contest = true })
		T.eq(pick.id, 12, what .. ": the claimer that has to put an item aside loses it")
		T.eq(why, "contest", what .. ": why")
		T.eq(lost, "contest", what .. ": what it lost it to")
		T.eq(loser.id, 11, what .. ": who lost it")
		pick, why = R.AegisClaimer(team(beastDist), { current = 12, contest = true })
		T.eq(pick.id, 12, what .. ": and keeps it")
		T.eq(why, "kept", what .. ": why")
	end
	-- More than CONTEST_STEP further: the claimer keeps it.
	pick, why = R.AegisClaimer(team(184 + 151), { current = 11, contest = true })
	T.eq(pick.id, 11, "the free main slot 151 further: kept")
	T.eq(why, "kept", "why")
	T.eq(R.AegisClaimer(team(184 + 151), { contest = true }).id, 11, "and no first claim for it either")
	-- The claimer has a free main slot too: the nearest rule as before.
	local both = team(171)
	both[1].freeSlot = true
	pick, why = R.AegisClaimer(both, { current = 11, contest = true })
	T.eq(pick.id, 11, "both have a free main slot, 13 apart: kept")
	T.eq(why, "kept", "why")
	-- A taker with a free main slot that can't take it in a contest does not count.
	local retreating = team(171)
	retreating[2].retreating = true
	T.eq(R.AegisClaimer(retreating, { current = 11, contest = true }).id, 11, "the free main slot is retreating")
	T.ok(R.FreeSlotFirst({ freeSlot = true, dist = 334 }, { dist = 184 }), "150 further still goes first")
	T.ok(not R.FreeSlotFirst({ freeSlot = true, dist = 335 }, { dist = 184 }), "151 further does not")
	T.ok(not R.FreeSlotFirst({ dist = 100 }, { dist = 184 }), "no free main slot: no")
end)

T.test("aegis contest: the claimer keeps the claim unless an ally is clearly nearer", function()
	local R = rules()
	local function ask(claimerDist, allyDist)
		return R.AegisClaimer(
			{ cand(11, 9, 1, claimerDist, { kills = 5 }), cand(12, 1, 2, allyDist) },
			{ current = 11, contest = true }
		)
	end
	T.eq(R.CONTEST_STEP, 150, "the step")
	local pick, why = ask(300, 200)
	T.eq(pick.id, 11, "100 nearer is not enough")
	T.eq(why, "kept", "why")
	T.eq(ask(300, 150).id, 11, "150 nearer: still kept")
	pick, why = ask(300, 149)
	T.eq(pick.id, 12, "more than 150 nearer: the claim moves")
	T.eq(why, "contest", "why")
	T.eq(ask(200, 300).id, 11, "the claimer is the nearest itself")
	-- Two allies at the same distance and no claimer yet: the claim rule's pick, not the lower player ID.
	pick, why = R.AegisClaimer({ cand(10, 1, 2, 300), cand(11, 9, 1, 300, { kills = 5 }) }, { contest = true })
	T.eq(pick.id, 11, "a tie leaves the claim rule's pick")
	T.eq(why, "most-kills", "why")
end)

T.test("aegis contest: who does not take it", function()
	local R = rules()
	local function ask(extra, o)
		o = o or {}
		o.current, o.contest = 11, true
		return R.AegisClaimer({ cand(11, 9, 1, 600, { kills = 5 }), cand(12, 1, 2, 100, extra) }, o)
	end
	T.eq(ask().id, 12, "an ally 500 nearer takes it")
	for name, extra in pairs({
		["retreating"] = { retreating = true },
		["disabled"] = { disabled = "stun" },
		["a human"] = { human = true },
		["dead"] = { alive = false },
		["no main slot and nothing to put aside"] = { canTake = false },
		["all nine slots full"] = { bagFull = true },
	}) do
		local pick, why = ask(extra)
		T.eq(pick.id, 11, name .. ": no taker")
		T.eq(why, "kept", name .. ": why")
	end
	T.eq(ask(nil, { excluded = { [12] = true } }).id, 11, "released before (stuck, or it had to leave): no taker")
	T.eq(ask({ hp = 0.1 }).id, 12, "low HP alone bars nobody: the decision names no HP")
	T.eq(ask({ freeSlot = true }).id, 12, "a free main slot")
	T.eq(ask({ freeSlot = false, bagFull = false }).id, 12, "a free backpack slot: the item put aside comes back")
	-- Further than NEAR nobody walks in for it.
	local pick = R.AegisClaimer(
		{ cand(11, 9, 1, 5000, { kills = 5 }), cand(12, 1, 2, 4100) },
		{ current = 11, contest = true }
	)
	T.eq(pick.id, 11, "an ally 4100 away is no taker")
	pick = R.AegisClaimer(
		{ cand(11, 9, 1, 5000, { kills = 5 }), cand(12, 1, 2, 3900) },
		{ current = 11, contest = true }
	)
	T.eq(pick.id, 12, "one within 4000 is")
end)

T.test("aegis contest: a disabled claimer loses the claim to the nearest, enemy or not", function()
	local R = rules()
	local function team(disabled, takerDist)
		return {
			cand(11, 9, 1, 100, { kills = 5, disabled = disabled }),
			cand(12, 1, 2, takerDist or 1250),
			cand(13, 1, 5, 2000),
		}
	end
	for _, state in ipairs({ "cyclone", "stun", "hex", "root", "sleep" }) do
		local pick, why, lost, loser = R.AegisClaimer(team(state), { current = 11 })
		T.eq(pick.id, 12, state .. ": the nearest that can act takes it, no enemy hero needed")
		T.eq(why, "disabled", state .. ": a why of its own")
		T.eq(lost, state, state .. ": what holds the claimer")
		T.eq(loser.id, 11, state .. ": who lost it")
	end
	local pick, why = R.AegisClaimer({ cand(11, 9, 1, 100, { disabled = "stun" }) }, { current = 11 })
	T.eq(pick.id, 11, "nobody else can take it: the claim stays")
	T.eq(why, "kept", "why")
	pick, why = R.AegisClaimer(
		{ cand(11, 9, 1, 100, { disabled = "stun" }), cand(12, 1, 2, 300, { disabled = "root" }) },
		{ current = 11 }
	)
	T.eq(pick.id, 11, "the only other ally is disabled too")
	T.eq(why, "kept", "why")
	-- A first claim: the claim rule's pick is disabled, so the line reads why=disabled at once, not two lines.
	local lost, loser
	pick, why, lost, loser = R.AegisClaimer(team("hex"))
	T.eq(pick.id, 12, "a disabled first pick is passed over")
	T.eq(why, "disabled", "why")
	T.eq(lost, "hex", "what holds it")
	T.eq(loser.id, 11, "the pick that was passed over")
	-- For CONTEST_SECONDS after it the caller keeps the contest on: free again and nearer, the claimer has it back.
	pick, why, lost, loser = R.AegisClaimer(team(nil, 900), { current = 12, contest = true })
	T.eq(pick.id, 11, "free again and 800 nearer: back to it")
	T.eq(why, "contest", "why")
	T.eq(loser.id, 12, "from the one that stepped in")
	pick, why = R.AegisClaimer(team(nil, 200), { current = 12, contest = true })
	T.eq(pick.id, 12, "the one that stepped in is about as near by then: it keeps the claim")
	T.eq(why, "kept", "why")
	pick, why = R.AegisClaimer(team(nil, 900), { current = 12 })
	T.eq(pick.id, 12, "after those seconds the claim stays where it is")
	T.eq(why, "kept", "why")
end)

T.test("aegis contest: a human's first go holds in a contest", function()
	local R = rules()
	-- The decision does not cover a human claimer: the 5 s stay (asked with that default).
	local human = cand(10, 1, 1, 500, { human = true })
	local farBot = cand(11, 5, 2, 400, { kills = 5 })
	local nearBot = cand(12, 1, 3, 100)
	local pick, why = R.AegisClaimer({ human, farBot, nearBot }, { humanWait = true, contest = true })
	T.eq(pick.id, 10, "the player first, with an enemy hero at the Aegis")
	T.eq(why, "human", "why")
	pick, why = R.AegisClaimer({ human, farBot, nearBot }, { humanWait = true, contest = true, current = 10 })
	T.eq(pick.id, 10, "and it keeps its go")
	T.eq(why, "kept", "why")
	local lost, loser
	pick, why, lost, loser = R.AegisClaimer(
		{ human, farBot, nearBot },
		{ humanWait = false, contest = true, current = 10 }
	)
	T.eq(pick.id, 12, "the wait is over: the nearest bot")
	T.eq(why, "contest", "why")
	T.eq(lost, "contest", "what it was lost to")
	T.eq(loser, nil, "the human is not named as the one that lost it")
	pick, why = R.AegisClaimer({ human, farBot, nearBot }, { humanWait = false, current = 10 })
	T.eq(pick.id, 11, "without a contest: the claim rule's bot")
	T.eq(why, "most-kills", "why")
end)

T.test("aegis contest: a claimer that has to leave still hands over, to the nearest", function()
	local R = rules()
	local function team(claimer, nearDist)
		return {
			cand(11, 13, 2, 600, claimer),
			cand(12, 10, 1, 700, { kills = 5 }),
			cand(13, 1, 3, nearDist or 200),
		}
	end
	local pick, why, leaving = R.AegisClaimer(team({ retreating = true }), { current = 11 })
	T.eq(pick.id, 12, "no contest: the claim rule's successor (the most kills)")
	T.eq(why, "handover", "why")
	pick, why, leaving = R.AegisClaimer(team({ retreating = true }), { current = 11, contest = true })
	T.eq(pick.id, 13, "a contest: the nearest takes over")
	T.eq(why, "handover", "still a handover: the caller bars the one that left")
	T.eq(leaving, "retreat", "the reason")
	pick, why, leaving = R.AegisClaimer(team({ retreating = true }, 900), { current = 11, contest = true })
	T.eq(pick.id, 12, "the successor is the nearest itself")
	T.eq(why, "handover", "why")
	T.eq(leaving, "retreat", "the reason")
	-- Low HP alone: the claimer still goes for it, so in a contest it keeps the claim while it is about the nearest.
	pick, why = R.AegisClaimer(team({ hp = 0.2 }, 500), { current = 11, contest = true })
	T.eq(pick.id, 11, "low and 100 behind the nearest: kept in a contest")
	T.eq(why, "kept", "why")
	pick, why, leaving = R.AegisClaimer(team({ hp = 0.2 }, 200), { current = 11, contest = true })
	T.eq(pick.id, 13, "low and 400 behind the nearest: handed over")
	T.eq(why, "handover", "why")
	T.eq(leaving, "low-hp", "the reason")
	pick, why = R.AegisClaimer(team({ hp = 0.2 }, 500), { current = 11 })
	T.eq(pick.id, 12, "no contest: the low claimer hands over as before")
	T.eq(why, "handover", "why")
end)

T.test("aegis contest: a claimer with nine full slots keeps the claim while no ally with room is nearer", function()
	local R = rules()
	-- Not covered by the decision ("the nearest ally with a free slot"): it still takes the Aegis by putting an item on
	-- the ground, so the claim only moves to an ally that is nearer.
	local function ask(allyDist)
		return R.AegisClaimer(
			{ cand(11, 9, 1, 100, { kills = 5, bagFull = true }), cand(12, 1, 2, allyDist, { freeSlot = true }) },
			{ current = 11, contest = true }
		)
	end
	local pick, why = ask(3900)
	T.eq(pick.id, 11, "the ally with a free slot is 3800 further away: the claim does not leave the Aegis")
	T.eq(why, "kept", "why")
	T.eq(ask(100).id, 11, "as near as the claimer: kept")
	pick, why = ask(60)
	T.eq(pick.id, 12, "nearer than the claimer: the ally with a free slot takes it")
	T.eq(why, "contest", "why")
end)

T.test("roshan room rules: the dearest items come back, what can't fit is let go", function()
	local R = rules()
	local wand, clarity = { name = "wand", cost = 460 }, { name = "clarity", cost = 50 }
	local wraith, staff = { name = "wraith", cost = 505 }, { name = "staff", cost = 900 }
	-- game 128: four items down, three backpack slots free
	local fetch, leave = R.FetchPlan({ wand, clarity, wraith, staff }, 3, {})
	T.eq(#fetch, 3, "three fit")
	T.eq(fetch[1].name .. "," .. fetch[2].name .. "," .. fetch[3].name, "staff,wraith,wand", "dearest first")
	T.eq(#leave, 1, "one is left")
	T.eq(leave[1].name, "clarity", "the cheapest")
	-- every slot full: a cheaper backpack item makes room (it is left instead), a dearer one does not
	fetch, leave = R.FetchPlan({ wand }, 0, { 50 })
	T.eq(#fetch, 1, "the Clarity in the backpack goes down for the wand")
	T.eq(#leave, 0, "nothing let go")
	fetch, leave = R.FetchPlan({ wand }, 0, { 900 })
	T.eq(#fetch, 0, "no room can be made")
	T.eq(leave[1].name, "wand", "the wand is let go")
	fetch, leave = R.FetchPlan({ wand }, 0, { 460 })
	T.eq(#leave, 1, "an equal cost keeps what is in the bag")
	fetch, leave = R.FetchPlan({}, 0, {})
	T.eq(#fetch + #leave, 0, "nothing waiting")
end)

T.test("aegis rules: the item put aside is the cheapest it can spare, a keep item only if it must", function()
	local R = rules()
	local function bag(list)
		local items = {}
		for slot, entry in ipairs(list) do
			items[#items + 1] = { slot = slot - 1, name = entry[1], cost = entry[2], keep = entry[3] }
		end
		return items
	end
	-- Maintainer: "they had cheap item like wraith band".
	local aside = R.AsideItem(bag({
		{ "item_power_treads", 1400 },
		{ "item_wraith_band", 505 },
		{ "item_black_king_bar", 4050, true },
		{ "item_octarine_core", 4800 },
		{ "item_desolator", 3500 },
		{ "item_satanic", 5050 },
	}))
	T.eq(aside.name, "item_wraith_band", "the cheapest")
	aside = R.AsideItem(bag({
		{ "item_power_treads", 1400 },
		{ "item_octarine_core", 4800 },
		{ "item_black_king_bar", 4050, true },
		{ "item_desolator", 3500 },
		{ "item_satanic", 5050 },
		{ "item_butterfly", 5450 },
	}))
	T.eq(aside.name, "item_power_treads", "even the boots")
	aside = R.AsideItem(bag({
		{ "item_eldwurms_edda", 0 },
		{ "item_black_king_bar", 4050, true },
		{ "item_gem", 900, true },
		{ "item_ward_observer", 0, true },
		{ "item_grisgris", 0 },
		{ "item_black_grimoire", 0 },
	}))
	T.eq(aside.name, "item_ward_observer", "only keep items left: the cheapest one, never an undroppable one")
	T.eq(
		R.AsideItem(bag({ { "item_eldwurms_edda", 0 }, { "item_grisgris", 0 } })),
		nil,
		"a free main slot: nothing to put aside"
	)
end)

T.test("aegis rules: aside return holds until the Aegis was held or the claim ends", function()
	-- Match 9142687804: failed drop left staff in a main slot; clearing it as picked-up lost the Aegis.
	local R = rules()
	T.eq(
		R.AsideHoldWhy({ forAegis = true, hadAegis = false, slot = 4, aegisOnGround = true, claiming = true }),
		"still-held",
		"main slot while Aegis in play"
	)
	T.eq(
		R.AsideHoldWhy({ forAegis = true, hadAegis = false, slot = -1, aegisOnGround = false, claiming = true }),
		"await-aegis",
		"claim still open"
	)
	T.eq(
		R.AsideHoldWhy({ forAegis = true, hadAegis = false, slot = 4, aegisOnGround = false, claiming = false }),
		nil,
		"claim over and Aegis gone: may clear"
	)
	T.eq(
		R.AsideHoldWhy({ forAegis = true, hadAegis = true, slot = 7, aegisOnGround = false, claiming = false }),
		nil,
		"after hadAegis: restore path may run"
	)
	T.eq(R.AsideHoldWhy({ forAegis = false, hadAegis = false, slot = 4, claiming = true }), nil, "not an Aegis aside")
end)

T.test("aegis rules: a ground item is fetched when it is the handle put down, ours, or of unknown owner", function()
	-- Game 215: Techies and Bloodseeker put down a Magic Wand each at the pit; Techies took both.
	local R = rules()
	T.eq(R.OwnDrop({ sameHandle = true, ownerPid = 7, botPid = 3 }), true, "the very handle it put down")
	T.eq(R.OwnDrop({ ownerPid = 3, botPid = 3 }), true, "owned by this bot")
	T.eq(R.OwnDrop({ ownerPid = 7, botPid = 3 }), false, "another player's Wand next to it")
	T.eq(R.OwnDrop({ ownerPid = nil, botPid = 3 }), true, "owner unknown")
	T.eq(R.OwnDrop({ ownerPid = -1, botPid = 3 }), true, "no owner")
end)

T.test("aegis rules: back in the bag counts the copies of the name", function()
	local R = rules()
	T.eq(R.BackInBag(1, 1), true, "one Wand put down, one in the bag again")
	T.eq(R.BackInBag(2, 1), false, "two before, one still on the ground")
	T.eq(R.BackInBag(2, 2), true, "both back")
	T.eq(R.BackInBag(nil, 1), true, "no count recorded: one is enough (old entries)")
	T.eq(R.BackInBag(1, 0), false, "not in the bag")
end)

T.test("aegis rules: Cheese and Shard go to a free main slot first, the Aegis holder last", function()
	-- Game 215, 77:07-77:12: Bloodseeker took the Aegis, then the Shard and the Cheese, and lost his Wand.
	local R = rules()
	T.eq(R.ConsumableTier({ mainFree = true, pos = 1 }), 1, "a core with a free main slot")
	T.eq(R.ConsumableTier({ mainFree = true, pos = 5 }), 2, "a support with one")
	T.eq(R.ConsumableTier({ mainFree = false, pos = 2 }), 3, "a full main row")
	T.eq(R.ConsumableTier({ mainFree = false, pos = 1, busy = true }), 4, "the Aegis holder with a full main row")
	T.eq(R.ConsumableTier({ mainFree = true, pos = 1, busy = true }), 1, "a free main slot still goes first")
end)

T.test("pit items: a remembered item is fetched only when safe, near and with room; gone only when seen", function()
	-- Maintainer, 2026-12-23: an item dropped in the pit was lost to a fight and never taken back or bought again.
	local R = rules()
	local onGround = { onGround = true, dist = 1200, room = true }
	T.eq(R.LostStep(onGround), "fetch", "on the ground, near, safe, room")
	T.eq(R.LostStep({ onGround = true, dist = 1200, room = true, block = "enemies" }), "wait", "enemies: wait")
	T.eq(R.LostStep({ onGround = true, dist = R.LOST_FETCH_RANGE + 1, room = true }), "wait", "too far: wait")
	T.eq(R.LostStep({ onGround = true, dist = 100, room = false }), "wait", "no free slot: wait")
	T.eq(
		R.LostStep({ onGround = true, dist = 100, room = true, fetchBlocked = true }),
		"wait",
		"a walk given up lately"
	)
	T.eq(R.LostStep({ back = true, onGround = true }), "back", "back in the bag")
	T.eq(R.LostStep({}), "wait", "not on the list, spot never seen: no guess")
	T.eq(R.LostStep({ seenMissingFor = 2 }), "wait", "seen missing for a moment (it may be on its way back)")
	T.eq(R.LostStep({ seenMissingFor = R.LOST_REBUY_WAIT }), "gone", "seen missing long enough: gone")
end)

T.test("pit items: the walk back waits for HP, no retreat, no hit and no enemy hero", function()
	local R = rules()
	local calm = { alive = true, hp = 0.8, enemiesNearBot = 0, enemiesNearSpot = 0 }
	T.eq(R.LostFetchBlock(calm), nil, "calm: go")
	T.eq(R.LostFetchBlock({ alive = false, hp = 0.8 }), "dead")
	T.eq(R.LostFetchBlock({ alive = true, hp = 0.8, retreating = true }), "retreat")
	T.eq(R.LostFetchBlock({ alive = true, hp = 0.3 }), "hp")
	T.eq(R.LostFetchBlock({ alive = true, hp = 0.8, hit = true }), "hit")
	T.eq(R.LostFetchBlock({ alive = true, hp = 0.8, enemiesNearSpot = 1 }), "enemies")
end)

T.test("pit items: what is bought again, and where it goes in the purchase list", function()
	local R = rules()
	T.eq(R.Rebuyable("item_magic_wand", 450), true, "a shop item")
	T.eq(R.Rebuyable("item_clarity", 50), false, "a consumable")
	T.eq(R.Rebuyable("item_aegis", 0), false, "no shop price")
	T.eq(R.Rebuyable("item_grisgris", 300), false, "never put down")
	T.eq(R.Rebuyable("item_claymore", 1350, true), false, "a part of the item being bought: its rebuild buys it")
	T.eq(R.RebuyIndex(3, true), 3, "below the item being bought (it is popped when bought)")
	T.eq(R.RebuyIndex(3, false), 4, "on top: bought next")
	T.eq(R.RebuyIndex(0, true), 1, "an empty list")
end)

T.test("pit items: a Cheese or Shard claim stays with the bot that made room for it", function()
	-- Live game 2026-12-24: the bot that had put an item down for a Cheese / Shard read as busy (tier 4) for that very
	-- item, a full-row ally took the claim, and the item went down again 3 s later (Primal Beast 36 times).
	local R = rules()
	T.eq(R.BusyFor({}, "item_cheese"), false, "nothing put down")
	T.eq(R.BusyFor({ "item_cheese" }, "item_cheese"), false, "put down for this very item")
	T.eq(R.BusyFor({ "item_cheese", "item_cheese" }, "item_cheese"), false, "and a refill for it")
	T.eq(R.BusyFor({ "item_aegis" }, "item_cheese"), true, "put down for the Aegis")
	T.eq(R.BusyFor({ "-" }, "item_cheese"), true, "a backpack move or a restore")
	T.eq(R.ConsumableTier({ mainFree = false, pos = 4, madeRoom = true }), 2, "made room: as a free main slot")
	T.eq(R.ConsumableTier({ mainFree = false, pos = 2, madeRoom = true }), 1, "a core that made room")
	T.eq(R.ConsumableTier({ mainFree = false, pos = 2 }), 3, "a full row that did not")
end)

T.test("pit items: nothing next to a live Roshan, and a Cheese or Shard loop gives up after two drops", function()
	-- Live game 2026-12-24, t=3837-3847: Techies put his Wand down in the pit four times while Roshan hit him.
	local R = rules()
	T.eq(R.RoshanDanger({}), nil, "no Roshan seen")
	T.eq(R.RoshanDanger({ hitAgo = 1 }), "hit", "Roshan hit the bot a second ago")
	T.eq(R.RoshanDanger({ hitAgo = 3 }), nil, "three seconds ago")
	T.eq(R.RoshanDanger({ visible = true, distBot = 900 }), "near", "in sight next to the bot")
	T.eq(R.RoshanDanger({ visible = true, distBot = 1400, distSpot = 600 }), "near", "in sight next to the item")
	T.eq(R.RoshanDanger({ visible = true, distBot = 1400, distSpot = 1400 }), nil, "in sight, far from both")
	T.eq(R.RoshanDanger({ seenAgo = 5, seenSameHalf = true, seenDistSpot = 300 }), "seen", "seen at the item")
	T.eq(R.RoshanDanger({ seenAgo = 90, seenSameHalf = true, seenDistSpot = 300 }), "seen", "still, no kill since")
	T.eq(R.RoshanDanger({ seenAgo = 90, seenSameHalf = false, seenDistSpot = 300 }), nil, "day/night changed")
	T.eq(R.RoshanDanger({ seenAgo = 5, seenSameHalf = true, seenDistSpot = 4000 }), nil, "seen at the other lair")
	T.eq(R.RoshanDanger({ seenAgo = -5, seenSameHalf = true, seenDistSpot = 300 }), nil, "from a later clock")
	T.eq(R.LoopGiveUp(0), false, "no drop yet")
	T.eq(R.LoopGiveUp(1), false, "one drop")
	T.eq(R.LoopGiveUp(R.DROP_TRIES), true, "two drops that did not get it")
	T.eq(R.LostFetchBlock({ alive = true, hp = 0.8, roshan = "near" }), "roshan", "a remembered pit item waits")
end)

T.test("pit items: the pick-up after a room drop holds above attack and push, never above retreat", function()
	-- Game 244, t=3146: Bloodseeker put his Wraith Band down at dist=0 for the Refresher Shard and was 1,400 away in
	-- Valve's attack mode (1.35) within 6 s; the Shard lay in the pit for 129 s.
	local R = rules()
	local function hold(extra)
		local o = { since = 0.5, near = true, hp = 0.55, top = 0, normal = 0.97, base = 1.02 }
		for key, value in pairs(extra or {}) do
			o[key] = value
		end
		return R.PickupHold(o)
	end
	T.near(hold(), 1.02, 1e-9, "no other mode seen: team roam's own 1.02, above attack's usual 0.95")
	T.near(hold({ top = 1.35 }), 1.40, 1e-9, "above the attack desire seen (game 244: 1.35)")
	T.near(hold({ top = 0.78 }), 1.02, 1e-9, "a strength push at 0.78: the base is enough")
	local desire, why = hold({ since = 3.5 })
	T.eq(desire, nil, "a few seconds only")
	T.eq(why, "timeout", "timeout")
	desire, why = hold({ near = false })
	T.eq(why, "done", "nothing left to pick up near")
	T.near(hold({ since = 0.4, top = 1.14 }), 1.19, 1e-9, "game 305 t=3369: Bloodseeker's hold over attack 1.14")
	desire, why = hold({ since = 1.3, near = false, onGround = true, top = 1.14 })
	T.eq(desire, nil, "game 305 t=3370: walked off the Cheese, the hold ends")
	T.eq(why, "far", "but it says the bot walked off with the Cheese still down, not done")
	desire, why = hold({ roshan = "near" })
	T.eq(why, "roshan", "never next to a live Roshan")
	desire, why = hold({ hp = 0.2 })
	T.eq(why, "hp", "not under LEAVE_HP")
	desire, why = hold({ retreating = true })
	T.eq(why, "retreat", "retreat is the active mode")
	desire, why = hold({ retreatDesire = 1.10, top = 1.35 })
	T.eq(why, "retreat", "a strong retreat (over-evasive 1.10)")
	desire, why = hold({ retreatDesire = 0.98, top = 0 })
	T.eq(why, "retreat", "a hard retreat that beats the bot's own 0.97 and no attack: retreat wins as before")
	T.near(hold({ retreatDesire = 0.98, top = 1.35 }), 1.40, 1e-9, "attack beat that retreat anyway: the hold")
	T.near(hold({ retreatDesire = 0.5 }), 1.02, 1e-9, "a weak retreat")
end)

T.test("pit items: a room drop another mode's order replaced goes down again at once", function()
	-- Headless game 305, t=3369: Bloodseeker put his Blade Mail down for the Cheese; attack mode (1.14) won one think and
	-- its chase replaced the drop, the 3 s wait issued no order, and he walked on (`room picked-up blade_mail
	-- why=still-held` at t=3371, the Cheese taken only at t=3909).
	local R = rules()
	T.eq(R.DropOrderReplaced(nil), false, "unknown: wait")
	T.eq(R.DropOrderReplaced(0), false, "standing on the drop spot: the order is on its way")
	T.eq(R.DropOrderReplaced(40), false, "a standing hero's jitter")
	T.eq(R.DropOrderReplaced(R.DROP_REPLACED_MOVE), true, "walked off: the order was replaced")
	T.eq(R.DropOrderReplaced(300), true, "game 305: beyond DROP_RANGE 0.9 s later")
	T.ok(R.DROP_REPLACED_MOVE < R.DROP_RANGE, "caught before the hold's own range ends it")
	T.eq(R.LoopGiveUp(1), false, "the re-drop after the first drop is still within the tries")
end)

T.test("pit items: a full bag with no ally to take a Cheese or Shard makes room itself", function()
	-- Game 244, t=3200: Techies passed the Refresher Shard (`room pass ... why=bag-full`), nobody took it for 75 s.
	local R = rules()
	local spare = { name = "item_clarity", cost = 50 }
	T.eq(R.SelfRoom({ takerDist = 900, spare = spare }), false, "an ally within walking range takes it")
	T.eq(select(2, R.SelfRoom({ takerDist = 900, spare = spare })), "taker", "why=taker")
	T.eq(R.SelfRoom({ takerDist = 6000, spare = spare }), true, "the one that would is too far to ever walk")
	T.eq(select(2, R.SelfRoom({ takerDist = 6000, spare = spare })), "taker-far", "why=taker-far")
	T.eq(R.SelfRoom({ spare = spare }), true, "nobody can take it")
	T.eq(select(2, R.SelfRoom({ spare = spare })), "no-taker", "why=no-taker")
	T.eq(R.SelfRoom({}), false, "nothing to leave")
	T.eq(select(2, R.SelfRoom({})), "no-spare", "why=no-spare")
	local stick = { name = "item_magic_stick", cost = 200 }
	local band = { name = "item_wraith_band", cost = 505 }
	T.eq(R.SelfRoomSpare({ band, stick }), stick, "the cheapest")
	T.eq(R.SelfRoomSpare({ { name = "item_point_booster", cost = 1200 } }), nil, "not worth more than the Shard (1000)")
	T.eq(R.SelfRoomSpare({ { name = "item_quarterstaff", cost = 1000 } }), nil, "nor as much")
	T.eq(R.SelfRoomSpare({ { name = "item_trusty_shovel", cost = 0 } }), nil, "never an item of unknown value")
	-- Maintainer (2026-12-24, #119): "lower the timeout from 15s to 5s to prevent snatching".
	T.eq(R.HUMAN_TAKER_WAIT, 5, "a human gets 5 s")
	T.eq(R.HumanFirstGo(0), true, "just dropped: the human's go")
	T.eq(R.HumanFirstGo(4.9), true, "still within 5 s")
	T.eq(R.HumanFirstGo(5), false, "5 s on: the bots take it")
	T.eq(R.SelfRoomSpare({ { name = "item_gem", cost = 900, keep = true }, band }), band, "never a keep item")
	T.eq(R.SelfRoomSpare({}), nil, "an empty backpack")
end)

-- Live game 2026-12-27 (b1e1ed2), t=2066-2089: the human Largo had the Aegis claim, the bots stepped out of the pit and
-- went farming, the team lost sight of the Aegis, `aegis-taken hero=none lost=yes` printed at t=2071 with it still in the
-- pit, and the human got a second first go at t=2078.
T.test("aegis rules: the cores (and the next taker) wait near the Aegis while a human holds the claim", function()
	local R = rules()
	local function hold(extra)
		local o = { humanGo = true, pos = 2, next = false, hp = 0.9, dist = 300 }
		for key, value in pairs(extra or {}) do
			o[key] = value
		end
		return R.HumanHold(o)
	end
	T.eq(hold(), true, "a core 300 from it waits")
	T.eq(hold({ dist = 1250 }), true, "also one that stepped out to the guard spot")
	T.eq(select(2, hold({ humanGo = false })), "no-human", "no human claim: the usual guard")
	T.eq(select(2, hold({ pos = 5 })), "not-core", "a support steps out as before")
	T.eq(hold({ pos = 5, next = true }), true, "unless it is the next taker")
	T.eq(select(2, hold({ hp = 0.2 })), "low-hp", "not under the leave HP")
	T.eq(select(2, hold({ dist = 2001 })), "far", "not from across the map")
end)

T.test("aegis rules: out of sight is not gone", function()
	local R = rules()
	T.eq(R.AegisNewClaim({ sameSpot = true, unseenFor = 10 }), false, "unseen for 10 s at the same spot: kept")
	T.eq(R.AegisNewClaim({ sameSpot = true, unseenFor = 10, reported = true }), true, "its result line printed: new")
	T.eq(R.AegisNewClaim({ sameSpot = true, unseenFor = 3, reported = true }), false, "a gap of 5 s or less: kept")
	T.eq(R.AegisNewClaim({ sameSpot = true, unseenFor = 61 }), true, "unseen for over a minute: new")
	T.eq(R.AegisNewClaim({ sameSpot = false, unseenFor = 0 }), true, "another spot: new")
	T.eq(R.AegisTakenNow({ taker = false, unseenFor = 0.2 }), nil, "seen just now")
	T.eq(R.AegisTakenNow({ taker = true, unseenFor = 0.6 }), "taken", "an ally has it")
	T.eq(R.AegisTakenNow({ taker = false, unseenFor = 2, spotVisible = true }), nil, "gone for under 3 s: wait")
	T.eq(
		R.AegisTakenNow({ taker = false, unseenFor = 3, spotVisible = true }),
		"lost",
		"spot in sight, Aegis not there"
	)
	T.eq(R.AegisTakenNow({ taker = false, unseenFor = 5, spotVisible = false }), nil, "spot out of sight: wait")
	T.eq(R.AegisTakenNow({ taker = false, unseenFor = 61, spotVisible = false }), "unseen", "out of sight too long")
end)

T.test("aegis rules: one aside record per item put down for the Aegis", function()
	-- Games 256 and 264: two items went down for one Aegis; the single record kept only the second.
	local R = rules()
	local list = R.AsideAdd(nil, "item_travel_boots", 4926)
	list = R.AsideAdd(list, "item_manta", 4926.5)
	T.eq(#list, 2, "both items kept")
	T.eq(R.AsideNewest(list).name, "item_manta", "the newest is the last put down")
	list[1].hadAegis = true
	list = R.AsideAdd(list, "item_travel_boots", 4930)
	T.eq(#list, 2, "a second drop of the same item replaces its record")
	T.eq(R.AsideNewest(list).name, "item_travel_boots", "and makes it the newest")
	T.eq(R.AsideNewest(list).hadAegis, nil, "a fresh record")
	list = R.AsideRemove(list, "item_manta")
	T.eq(#list, 1, "only that item's record ends")
	T.eq(list[1].name, "item_travel_boots", "the other one waits")
	T.eq(R.AsideRemove(list, "item_travel_boots"), nil, "nil once empty")
	T.eq(R.AsideRemove(nil, "item_manta"), nil, "nil stays nil")
	T.eq(R.AsideNewest(nil), nil, "no record")
end)

T.test("backpack move: waits while the courier carries items for the bot", function()
	local R = rules()
	-- Game 314, t=2426: Puck's Ring of Health was on the courier (courierValue=700) and took the free main slot.
	T.eq(R.BackpackMoveWait(700), "courier")
	T.eq(R.BackpackMoveWait(0), nil, "an empty courier: the move goes ahead")
	T.eq(R.BackpackMoveWait(nil), nil)
end)

T.test("backpack move: waits while a TP, a cast or a cast hold has the bot's orders", function()
	local R = rules()
	-- #119 item 40: 18 of 22 moves started within 3 s after a TP scroll did not land (why=still-held); game 341,
	-- t=2848: Io's Glimmer Cape hold sent a move every think and the drop never went down.
	T.eq(R.BackpackMoveBusy({ channeling = true }), "channel", "a TP scroll channel")
	T.eq(R.BackpackMoveBusy({ teleporting = true }), "teleport")
	T.eq(R.BackpackMoveBusy({ castHold = true }), "cast-hold", "Io's glimmer hold, Puck's Phase Shift")
	T.eq(R.BackpackMoveBusy({ casting = true }), "cast")
	T.eq(R.BackpackMoveBusy({ relocate = true }), "relocate", "Io goes back within 12 s")
	T.eq(R.BackpackMoveBusy({ channeling = true, castHold = true }), "channel", "the channel names it first")
	T.eq(R.BackpackMoveBusy({}), nil, "free: the move goes ahead")
	T.eq(R.BackpackMoveBusy(nil), nil)
end)
