-- bots/lib/systems/human_order_rules.lua (#222): what a human's ping or chat command means, request checks,
-- insist, responder pick.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	return require(GetScriptDirectory() .. "/lib/systems/human_order_rules")
end

T.test("human orders: chat commands parse, other commands do not", function()
	local R = rules()
	T.eq(R.ParseChat("!push top").kind, "push", "!push top")
	T.eq(R.ParseChat("!push top").lane, "top", "!push top lane")
	T.eq(R.ParseChat("  !PUSH Mid ").lane, "mid", "case and spaces")
	T.eq(R.ParseChat("!push b").lane, "bot", "short lane")
	T.eq(R.ParseChat("!push").kind, "push", "!push without a lane")
	T.eq(R.ParseChat("!push").lane, nil, "no lane: the bots ask which")
	T.eq(R.ParseChat("!push river").lane, nil, "unknown lane")
	T.eq(R.ParseChat("!def bot").kind, "defend", "!def")
	T.eq(R.ParseChat("!defend top").lane, "top", "!defend")
	T.eq(R.ParseChat("!rosh").kind, "rosh", "!rosh")
	T.eq(R.ParseChat("!group").kind, "group", "!group")
	T.eq(R.ParseChat("!stop").kind, "stop", "!stop")
	T.eq(R.ParseChat("!no"), nil, '!no is gone (maintainer, 2026-11-24: "replace !no with !stop")')
	T.eq(R.ParseChat("!rosh now"), nil, "extra words on !rosh")
	-- Maintainer 2026-11-23: a chat command is FORCE NEAR, "all" makes it FORCE ALL.
	T.eq(R.ParseChat("!push bot").all, false, "!push bot: force near")
	T.eq(R.ParseChat("!push bot all").all, true, "!push bot all: force all")
	T.eq(R.ParseChat("!push bot all").lane, "bot", "!push bot all keeps its lane")
	T.eq(R.ParseChat("!push all top").lane, "top", "all first")
	T.eq(R.ParseChat("!def mid all").kind, "defend", "!def mid all")
	T.eq(R.ParseChat("!rosh all").all, true, "!rosh all")
	T.eq(R.ParseChat("!group all").kind, "group", "!group all")
	T.eq(R.ParseChat("!push all").lane, nil, "!push all without a lane: which lane")
	T.eq(R.ParseChat("!push top mid").lane, nil, "two lanes: which lane")
	T.eq(R.ParseChat("!stop all"), nil, "!stop takes no words")
	-- The other commands stay theirs (#210 !pos, #215 !about, the draft's !pick / !ban, !sp, !chatty); the removed
	-- !debug / !verbose are no order either.
	for _, text in ipairs({
		"!pos",
		"!pos 2",
		"!3pos 5",
		"!about",
		"!pick axe",
		"!ban axe",
		"!sp en",
		"!speak ru",
		"!debug",
		"!verbose",
		"!chatty",
		"push top",
		"gg",
	}) do
		T.eq(R.ParseChat(text), nil, text)
	end
	T.eq(R.ParseChat(nil), nil, "nil text")
end)

T.test("human orders: the same ping again within 3s is an insist", function()
	local R = rules()
	local first = { time = 100, x = 4825, y = -3676 }
	T.eq(R.IsInsist(nil, first), false, "no previous ping")
	T.eq(R.IsInsist(first, first), false, "the same ping read twice")
	T.eq(R.IsInsist(first, { time = 101.5, x = 4900, y = -3700 }), true, "79 away, 1.5s later")
	T.eq(R.IsInsist(first, { time = 103, x = 4900, y = -3700 }), true, "3s later: still an insist (game 078)")
	T.eq(R.IsInsist(first, { time = 103.5, x = 4900, y = -3700 }), false, "3.5s later: too slow for an insist")
	T.eq(R.IsInsist(first, { time = 106, x = 4825, y = -3676 }), false, "6s later")
	T.eq(R.IsInsist(first, { time = 101, x = 5300, y = -3676 }), true, "475 away: within the 600 radius")
	T.eq(R.IsInsist(first, { time = 101, x = 5525, y = -3676 }), false, "700 away")
	local onHero = { time = 100, x = 0, y = 0, targetKey = "hero15" }
	T.eq(R.IsInsist(onHero, { time = 101.8, x = 900, y = 0, targetKey = "hero15" }), true, "same hero, moved")
	T.eq(
		R.IsInsist({ time = 100, x = 0, y = 0, normal = true }, { time = 101, x = 100, y = 0, normal = false }),
		false,
		"a normal ping then an X-ping on the same spot"
	)
end)

-- Game 077 (23:18-23:23): quick pings around our bottom tower landed 590-620 apart and only reached count=2.
T.test("human orders: push / defend pings chain by kind and lane, wherever they land", function()
	local R = rules()
	local pings = {
		{ time = 1398.1, x = -259, y = -5959 },
		{ time = 1400.4, x = -196, y = -6578 },
		{ time = 1401.9, x = -195, y = -6579 },
		{ time = 1403.0, x = 295, y = -6239 },
	}
	local prev, counts = nil, {}
	for i, ping in ipairs(pings) do
		ping.kind, ping.lane, ping.normal = "defend", "bot", true
		ping.count = R.PingCount(prev, ping)
		counts[i] = ping.count
		prev = ping
	end
	T.eq(counts[2], 2, "2.3s after the first: chains with the 3s window")
	T.eq(counts[3], 3, "the same spot 1.5s later: force all")
	T.eq(counts[4], 4, "590 away on the same lane 1.1s later: still force all")
	T.eq(R.Tier(counts[3]), "force-all", "the game 077 pings force everyone from the third")
	local push = { time = 100, x = 0, y = 0, kind = "push", lane = "top", normal = false }
	T.eq(
		R.IsInsist(push, { time = 101, x = 1500, y = 0, kind = "push", lane = "top", normal = true }),
		true,
		"a push on the same lane 1500 away, X-ping then normal ping"
	)
	T.eq(
		R.IsInsist(push, { time = 101, x = 1500, y = 0, kind = "push", lane = "mid", normal = false }),
		false,
		"another lane"
	)
	T.eq(
		R.IsInsist(push, { time = 101, x = 1500, y = 0, kind = "defend", lane = "top", normal = false }),
		false,
		"another kind on the same lane"
	)
	T.eq(
		R.IsInsist(push, { time = 103.5, x = 0, y = 0, kind = "push", lane = "top", normal = false }),
		false,
		"the same lane 3.5s later"
	)
	T.eq(
		R.IsInsist({ time = 100, x = 0, y = 0, kind = "move" }, { time = 101, x = 1500, y = 0, kind = "move" }),
		false,
		"other kinds still need the spot"
	)
end)

-- Game 078, maintainer: "how does ping count works? i think i need to ping 5+ to make it work for 2 pings". The pings
-- of 24:07-24:13 reached the scripts at these times (the [SHy-PING] trace); with a 2s window they counted 1, 2, 1, 2.
T.test("human orders: the game 078 camp pings chain with the 3s window", function()
	local R = rules()
	local prev, counts = nil, {}
	for i, time in ipairs({ 1447.1, 1448.7, 1451.5, 1453.1 }) do
		local ping = { time = time, x = -800, y = 4850, targetKey = "camp", normal = true }
		ping.count = R.PingCount(prev, ping)
		counts[i] = ping.count
		prev = ping
	end
	T.eq(R.INSIST_SECONDS, 3, "3s between pings")
	T.eq(counts[2], 2, "1.6s: force near")
	T.eq(counts[3], 3, "2.8s (the insist-miss of game 078): force all")
	T.eq(counts[4], 4, "1.6s: still force all")
end)

-- Maintainer 2026-11-23: "1 ping = ask / 2 ping = force ally nearby ping / 3+ ping = force all ally accross map".
T.test("human orders: ping tiers by count, each ping within 3s of the one before", function()
	local R = rules()
	local function chain(times, xs, key)
		local prev, count = nil, 0
		for i, time in ipairs(times) do
			local ping = { time = time, x = xs and xs[i] or 0, y = 0, targetKey = key }
			count = R.PingCount(prev, ping)
			ping.count = count
			prev = ping
		end
		return count, R.Tier(count)
	end
	T.eq(select(2, chain({ 100 })), "ask", "1 ping: ask")
	T.eq(select(2, chain({ 100, 101.5 })), "force-near", "2 pings 1.5s apart: force near")
	T.eq(select(2, chain({ 100, 101.5, 103 })), "force-all", "3 pings 1.5s apart: force all")
	T.eq(chain({ 100, 101.5, 103, 104.5 }), 4, "4 pings: count 4")
	T.eq(select(2, chain({ 100, 101.5, 103, 104.5 })), "force-all", "4 pings: still force all")
	T.eq(select(2, chain({ 100, 103.5 })), "ask", "2 pings 3.5s apart: two asks")
	T.eq(select(2, chain({ 100, 101.5, 105 })), "ask", "the third 3.5s late starts a new chain")
	T.eq(select(2, chain({ 100, 103.5, 105 })), "force-near", "a late second ping, then 1.5s: force near")
	T.eq(select(2, chain({ 100, 102.5 })), "force-near", "2 pings 2.5s apart: force near (was two asks with 2s)")
	-- The chain is per gap, not from the first ping: 3 pings 1.5s apart span 3s and still count.
	T.eq(select(2, chain({ 100, 101.5, 103 }, { 0, 100, 200 })), "force-all", "small moves within 600")
	T.eq(select(2, chain({ 100, 101.5 }, { 0, 400 })), "force-near", "400 away: within the 600 radius")
	T.eq(select(2, chain({ 100, 101.5 }, { 0, 700 })), "ask", "700 away: another spot")
	-- The same target moved: a hero ping follows the hero.
	T.eq(select(2, chain({ 100, 101.5, 103 }, { 0, 900, 1800 }, "hero15")), "force-all", "same hero, moved")
	T.eq(R.Tier(nil), "ask", "no count: ask")
end)

T.test("human orders: building names give lane and tier", function()
	local R = rules()
	local lane, tier = R.BuildingInfo("npc_dota_badguys_tower2_top")
	T.eq(lane, "top", "T2 top lane")
	T.eq(tier, 2, "T2 tier")
	lane, tier = R.BuildingInfo("npc_dota_goodguys_melee_rax_bot")
	T.eq(lane, "bot", "rax lane")
	T.eq(tier, 3, "rax tier")
	lane, tier = R.BuildingInfo("npc_dota_badguys_tower4")
	T.eq(lane, "mid", "T4: mid")
	T.eq(tier, 4, "T4 tier")
	lane, tier = R.BuildingInfo("npc_dota_goodguys_fort")
	T.eq(tier, 5, "Ancient")
	T.eq(R.BuildingInfo("npc_dota_goodguys_fillers"), nil, "fillers")
	T.eq(R.BuildingInfo("npc_dota_hero_axe"), nil, "not a building")
end)

-- Game 074, 7:12: the human (Leshrac) pinged a neutral camp near Alchemist to send him to farm it
-- ([SHy-PING] 4825 -3676 0 normal=true t=432.3); the camp spot is 4649,-3699 ([SHy-CAMP] survey idx=1 type=large).
T.test("human orders: game 074 camp ping is a farm order, not refused before 5:00 rules", function()
	local R = rules()
	local camps = { { x = -4824, y = 3915 }, { x = 4649, y = -3699 } }
	local index, dist = R.NearestCamp(camps, 4825, -3676)
	T.eq(index, 2, "the large camp")
	T.near(dist, 177.5, 1, "177 from the camp spot")
	T.eq(R.NearestCamp(camps, 0, 0), nil, "no camp near the middle")
	local kind = R.Classify({ normal = true, visible = true, campDist = dist })
	T.eq(kind, "farm", "camp ping")
	local verdict, why = R.Check("farm", "ask", { now = 432, aliveAllies = 5, available = 4, enemiesNear = 0 })
	T.eq(verdict, "go", "farm at 7:12 goes")
	T.eq(why, "agree", "agreed")
	T.eq(R.Need("farm", {}), 1, "one bot farms it")
	-- Alchemist (core, 900 away) gets it over a support 700 away; a fighting bot waits.
	local obey = R.PickResponders("farm", {
		{ id = 10, dist = 700, state = "ok", core = false },
		{ id = 11, dist = 900, state = "ok", core = true },
		{ id = 12, dist = 300, state = "fight", core = true },
	}, 1)
	T.eq(obey[1], 11, "the core goes")
	T.eq(#obey, 1, "only one")
end)

T.test("human orders: what a ping is on", function()
	local R = rules()
	T.eq(R.Classify({ normal = false, visible = true }), "danger", "X-ping in the open: back off")
	T.eq(R.Classify({ normal = false, visible = false }), "danger", "X-ping in the fog: back off")
	T.eq(R.Classify({ normal = false, visible = false, recentEnemySeen = true }), "danger", "X-ping, hero seen: danger")
	T.eq(R.Classify({ normal = false, visible = true, enemyBuildingDist = 300 }), "push", "a ping on their tower")
	T.eq(R.Classify({ normal = false, visible = true, ourBuildingDist = 300 }), "defend", "X-ping on our tower")
	T.eq(R.Classify({ normal = false, visible = true, enemyHero = true }), "gank", "a ping on an enemy hero")
	T.eq(R.Classify({ normal = false, roshan = true }), "rosh", "a ping on Roshan")
	T.eq(R.Classify({ normal = false, visible = true, campDist = 150 }), "farm", "a ping on a camp")
	-- Maintainer decision (2026-12-23): "yes X-ping should win over creep fight". A non-normal ping near an enemy wave
	-- (no building, camp, hero or Roshan under it) is a danger ping, not a push / defend.
	T.eq(R.Classify({ normal = false, visible = true, waveSide = "theirs" }), "danger", "an X-ping by their wave")
	T.eq(R.Classify({ normal = false, visible = true, waveSide = "ours" }), "danger", "an X-ping by a wave at ours")
	T.eq(R.Classify({ normal = true, enemyHero = true, enemyHeroInFight = true }), "focus", "hero in a fight")
	T.eq(R.Classify({ normal = true, enemyHero = true }), "gank", "hero alone")
	T.eq(R.Classify({ normal = true, roshan = true, visible = false }), "rosh", "Roshan pit")
	T.eq(R.Classify({ normal = true, visible = true, enemyBuildingDist = 300 }), "push", "enemy tower")
	T.eq(R.Classify({ normal = true, visible = true, ourBuildingDist = 300 }), "defend", "our tower")
	T.eq(R.Classify({ normal = true, visible = true, waveSide = "theirs" }), "push", "wave at their tower")
	T.eq(R.Classify({ normal = true, visible = true, waveSide = "ours" }), "defend", "wave coming to ours")
	T.eq(R.Classify({ normal = true, visible = true, campDist = 200, ourBuildingDist = 600 }), "farm", "camp nearer")
	T.eq(R.Classify({ normal = true, visible = true, campDist = 550, ourBuildingDist = 200 }), "defend", "tower nearer")
	T.eq(R.Classify({ normal = true, visible = false, recentEnemySeen = true }), "chase", "fog, hero seen there")
	T.eq(R.Classify({ normal = true, visible = false }), "fog", "fog, nothing seen")
	T.eq(R.Classify({ normal = true, visible = true }), "move", "an empty visible spot")
end)

-- Game 075: pings clicked on a target come through as non-normal pings, and every one was read as danger and
-- refused (`order kind=danger ... verdict=refuse why=nobody-free`).
T.test("human orders: game 075 pings on a tower and on a hero are read by their target", function()
	local R = rules()
	-- t=111.5 `6279 -2150 0 normal=false`: the Dire bottom T1 is at 6269,-2240 (the !push bot order's at=).
	local dx, dy = 6279 - 6269, -2150 - -2240
	local towerDist = math.sqrt(dx * dx + dy * dy)
	T.near(towerDist, 90.6, 1, "91 from the tower")
	T.ok(towerDist <= R.ENEMY_BUILDING_RADIUS, "within the building radius")
	T.eq(R.Classify({ normal = false, visible = true, enemyBuildingDist = towerDist }), "push", "t=111 tower ping")
	-- t=12.0 `763 904` and t=43.7 `883 950`: the Dire mid T1 is at 832,848 (order id=8 at=).
	T.eq(R.Classify({ normal = false, visible = true, enemyBuildingDist = 89 }), "push", "t=12 mid tower ping")
	T.eq(R.Classify({ normal = false, visible = true, enemyBuildingDist = 114 }), "push", "t=44 mid tower ping")
	-- t=80.4 `6283 -4364 normal=false` on Winter Wyvern, nobody fighting her: a gank, not danger.
	T.eq(R.Classify({ normal = false, visible = true, enemyHero = true }), "gank", "t=80 Winter Wyvern")
	T.eq(R.Classify({ normal = false, enemyHero = true, enemyHeroInFight = true }), "focus", "hero in a fight")
	-- A push ping before 5:00 is still a request the bots refuse with a reason (insist to make them go).
	local verdict, why = R.Check("push", "ask", { now = 111, aliveAllies = 5, available = 3, tier = 1 })
	T.eq(verdict, "refuse", "t=111 push request")
	T.eq(why, "too-early", "too early, ping again to insist")
	T.eq(R.Check("push", "force-near", { now = 111, aliveAllies = 5, available = 3, tier = 1 }), "go", "insist")
end)

T.test("human orders: a danger ping needs no responders", function()
	local R = rules()
	T.eq(R.Check("danger", "ask", { available = 0 }), "go", "nobody near: still a warning")
	T.eq(R.Verdict("go", 0, 0, "danger"), "go", "never refuse why=nobody-free")
	T.eq(R.Verdict("go", 0, 0, "gank"), "refuse", "other kinds still need someone")
	local obey, _, _, decisions = R.PickResponders("danger", {
		{ id = 1, dist = 900, state = "ok" },
		{ id = 2, dist = 1300, state = "ok" },
		{ id = 3, dist = 600, state = "fight" },
	}, R.Need("danger", {}))
	T.eq(#obey, 1, "only the bot within 1200 backs off")
	T.eq(obey[1], 1, "the bot 900 away")
	T.eq(decisions[3].answer, "far", "1300 away: not affected")
	T.eq(R.DANGER_RADIUS, 1200, "maintainer: ~1200")
	T.ok(R.DANGER_SAFE > R.DANGER_RADIUS, "backs off past the radius")
	T.eq(#R.ReplyPlan("danger", "go", "agree", nil, {}), 0, "nothing planned at the start (Rules.DangerReply answers)")
	-- Three X-pings stay a danger ping: never forced (no team TP onto the danger spot).
	obey = R.PickResponders("danger", {
		{ id = 1, dist = 900, state = "ok" },
		{ id = 2, dist = 3000, state = "ok" },
	}, R.Need("danger", {}), { tier = "force-all" })
	T.eq(#obey, 1, "force tier ignored for danger")
end)

-- Game 075, t=60: `!push bot` picked Puck (mid, 6689) and Largo (top, 14016) while Alchemist was in the bottom
-- lane, harassed by Undying (`[SHy-RETREAT] t=58 undying anti-dive why=tower target=alchemist`): his "fight" state
-- made him queue behind free bots anywhere on the map, and the T1 needs only 2.
T.test("human orders: game 075 !push bot asks the bottom laners first", function()
	local R = rules()
	local cands = {
		{ id = 9, dist = 900, state = "fight", core = true, lane = "bot" }, -- alchemist
		{ id = 7, dist = 6689, state = "ok", core = true, lane = "mid" }, -- puck
		{ id = 8, dist = 14016, state = "ok", core = false, lane = "top" }, -- largo
		{ id = 6, dist = 13000, state = "fight", core = true, lane = "top" }, -- spirit_breaker
	}
	local need = R.Need("push", { tier = 1, enemiesNear = 0 })
	T.eq(need, 2, "T1: two")
	local obey, queue, _, decisions = R.PickResponders("push", cands, need, { lane = "bot", now = 60 })
	T.eq(obey[1], 9, "Alchemist, in the bottom lane, first")
	T.eq(#obey, 1, "a single ping: only the bots in range (game 079); the rest come on force all")
	T.eq(#queue, 0, "nobody queued")
	T.eq(decisions[1].answer, "obey", "Alchemist obeys while trading in his lane")
	local largo = nil
	for _, d in ipairs(decisions) do
		if d.id == 8 then
			largo = d
		end
	end
	T.eq(largo.answer, "far", "before 10:00 no support from across the map")
	local names = { [9] = "alchemist", [7] = "puck", [8] = "largo", [6] = "spirit_breaker" }
	T.eq(
		R.CandsText(decisions, function(id)
			return names[id]
		end),
		"alchemist:obey/fight:900,puck:far:6689,spirit_breaker:far/fight:13000,largo:far:14016",
		"every candidate on the order line"
	)
	T.eq(R.Available(decisions), 1, "far bots do not count as available")
	-- After 10:00 a far bot still does not come on a single ping (game 079); force all brings it.
	obey = R.PickResponders("push", cands, 3, { lane = "bot", now = 900 })
	T.eq(#obey, 1, "15:00, one ping: only Alchemist, within 2000 of the target")
	obey = R.PickResponders("push", cands, 3, { lane = "bot", now = 900, tier = "force-all" })
	T.eq(#obey, 4, "force all: every bot, fighting or not")
	-- A bot's own lane only counts in the laning stage: at 15:00 a bottom laner far away is not first.
	obey = R.PickResponders("push", {
		{ id = 1, dist = 9000, state = "ok", core = true, lane = "bot" },
		{ id = 2, dist = 3000, state = "ok", core = true, lane = "mid" },
	}, 1, { lane = "bot", now = 900 })
	T.eq(obey[1], 2, "15:00: the nearest")
	obey = R.PickResponders("push", {
		{ id = 1, dist = 9000, state = "ok", core = true, lane = "bot" },
		{ id = 2, dist = 3000, state = "ok", core = true, lane = "mid" },
	}, 1, { lane = "bot", now = 60 })
	T.eq(obey[1], 1, "1:00: the bottom laner")
	-- A dead bot prints "-" for its distance.
	T.eq(
		R.CandsText({ { id = 1, state = "dead", dist = math.huge, answer = "ignore" } }, function()
			return "zeus"
		end),
		"zeus:ignore/dead:-",
		"dead"
	)
end)

-- Maintainer 2026-11-23: "response 'on my way' only when acknowledging. no reply for 'cant do'".
T.test(
	"human orders: replies - each bot that goes says it at its first obey, a reason only when nobody goes",
	function()
		local R = rules()
		-- Someone goes: no line when the order is made (game 078: Largo said "Clearing the camp" when picked and never
		-- went); each bot says its line at its first obey (Rules.ShouldAck), once per ping chain.
		T.eq(#R.ReplyPlan("push", "go", "forced", { id = 3, key = "retreat" }, { now = 500 }), 0, "go: nothing planned")
		T.eq(R.ShouldAck("push", {}, 9), true, "first obey: says it")
		T.eq(R.ShouldAck("push", { [9] = true }, 9), false, "said it for this chain already")
		T.eq(R.ShouldAck("push", { [9] = true }, 7), true, "another bot of the chain")
		T.eq(R.ShouldAck("push", nil, 7), true, "no acked table yet")
		T.eq(R.ShouldAck("danger", {}, 7), false, "a danger ping: no line per bot (one reply per ping, DangerReply)")
		-- Everyone joins later (fighting / dead): nothing now, each says its line at its first obey.
		T.eq(#R.ReplyPlan("push", "queue", "forced", nil, { now = 500 }), 0, "queue: no reply")
		-- Nobody goes: one short reason, said after the 3s a repeated ping has to force the order.
		local plan = R.ReplyPlan("push", "refuse", "too-early", nil, { now = 200 })
		T.eq(#plan, 1, "a refused request: one reason")
		T.eq(plan[1].key, "too-early", "the reason")
		T.eq(plan[1].id, nil, "said by the bot that read it")
		T.eq(plan[1].delay, R.INSIST_SECONDS, "held for the insist window")
		plan = R.ReplyPlan("gank", "refuse", "nobody-free", { id = 4, key = "dead", seconds = 20 }, { now = 900 })
		T.eq(plan[1].key, "dead", "nobody free: the nearest says why")
		T.eq(plan[1].seconds, 20, "with the respawn time")
		T.eq(plan[1].id, 4, "that bot says it")
		T.eq(R.ReplyPlan("gank", "refuse", "nobody-free", nil, { now = 900 })[1].key, "busy", "nobody at all")
		-- Game 078: the nearest bot was held by the Roshan gather; it says so, a push / defend with its own lane.
		plan = R.ReplyPlan("farm", "refuse", "nobody-free", { id = 4, key = R.BusyKey("busy:roshan") }, { now = 900 })
		T.eq(plan[1].key, "busy-roshan", "busy with Roshan")
		plan = R.ReplyPlan("farm", "refuse", "nobody-free", { id = 4, key = "busy-push", lane = "top" }, { now = 900 })
		T.eq(plan[1].lane, "top", "its own push lane")
		T.eq(R.BusyKey("busy:push-top"), "busy-push", "push")
		T.eq(R.BusyKey("busy:defend-mid"), "busy-defend", "defend")
		T.eq(R.BusyKey("busy:farm"), "busy", "farm: can't now")
		T.eq(R.BusyKey("fight"), "busy", "not a busy state")
		T.ok(R.IsRefusalKey("busy-roshan") and R.IsRefusalKey("busy-push"), "busy lines are reasons")
		-- At most one reason per 30s per team.
		T.eq(
			#R.ReplyPlan("push", "refuse", "outnumbered", nil, { now = 920, lastRefusalAt = 900 }),
			0,
			"20s later: quiet"
		)
		T.eq(#R.ReplyPlan("push", "refuse", "outnumbered", nil, { now = 930, lastRefusalAt = 900 }), 1, "30s later")
		T.ok(R.RefusalAllowed(0, nil), "the first one")
		T.ok(R.IsRefusalKey("too-early") and R.IsRefusalKey("busy"), "reasons")
		T.ok(not R.IsRefusalKey("on-my-way") and not R.IsRefusalKey("which_lane"), "not reasons")
		for key in pairs(R.ACK_KEYS) do
			T.ok(not R.IsRefusalKey(key), key .. " is not a reason")
		end
		T.eq(R.REPLY_GAP_SECONDS, 0.5, "replies ~0.5s apart")
	end
)

-- Maintainer, game 077: "instead of generic 'on my way', change to 'pushing bot', 'on my way' (when checking fog),
-- 'attacking medusa'".
T.test("human orders: each order kind has its own reply line", function()
	local R = rules()
	T.eq(R.AckKey("push", "bot", false), "pushing", "push")
	T.eq(R.AckKey("defend", "mid", false), "defending", "defend")
	T.eq(R.AckKey("push", nil, false), "on-my-way", "push without a lane")
	T.eq(R.AckKey("gank", nil, true), "attacking", "gank on a hero")
	T.eq(R.AckKey("focus", nil, true), "attacking", "focus on a hero")
	T.eq(R.AckKey("chase", nil, true), "attacking", "chase a hero")
	T.eq(R.AckKey("chase", nil, false), "on-my-way", "chase without a target")
	T.eq(R.AckKey("farm", nil, false), "clearing-camp", "camp")
	T.eq(R.AckKey("rosh", nil, false), "going-roshan", "roshan")
	T.eq(R.AckKey("group", nil, false), "grouping", "group")
	T.eq(R.AckKey("fog", nil, false), "on-my-way", "fog")
	T.eq(R.AckKey("move", nil, false), "on-my-way", "move")
	T.eq(R.AckKey("scout", nil, false), "on-my-way", "anything else")
	T.eq(R.AckKey("danger", nil, false), "backing-off", "an X-ping: backing off (2026-12-24)")
	for _, kind in ipairs({ "push", "defend", "gank", "farm", "rosh", "group", "fog", "danger" }) do
		T.ok(R.ACK_KEYS[R.AckKey(kind, "top", true)], kind .. " gives a known reply key")
	end
end)

-- Maintainer 2026-11-23: 2 pings (or a chat command) = every bot within ~4000 or at that lane, whatever the checks
-- say; 3+ pings (or "all") = every bot. Dead, channelling and very low bots queue and join later.
T.test("human orders: force near takes every bot within 4000 or at the lane, force all every bot", function()
	local R = rules()
	local cands = {
		{ id = 1, dist = 1500, state = "ok", hp = 0.9, core = true, lane = "mid" },
		{ id = 2, dist = 3900, state = "retreat", hp = 0.5, core = false, lane = "top" },
		{ id = 3, dist = 4100, state = "ok", hp = 0.9, core = true, lane = "top" },
		{ id = 4, dist = 9000, state = "fight", hp = 0.8, core = true, lane = "bot" },
		{ id = 5, dist = math.huge, state = "dead", hp = 0, core = false, lane = "bot" },
	}
	-- A gank (max 6000, need 2 on a request).
	local obey, queue = R.PickResponders("gank", cands, 2, { now = 900, tier = "ask" })
	T.eq(#obey, 1, "ask: only the free bot within 4000 (4100 is out of range)")
	obey, queue = R.PickResponders("gank", cands, 2, { now = 900, tier = "force-near" })
	T.eq(#obey, 2, "force near: the two within 4000, the retreating one too")
	T.eq(obey[1], 1, "nearest first")
	T.eq(obey[2], 2, "the retreating bot obeys a force")
	T.eq(#queue, 0, "the dead bot is not near anything")
	obey, queue = R.PickResponders("gank", cands, 2, { now = 900, tier = "force-all" })
	T.eq(#obey, 4, "force all: every living bot, fighting or 9000 away")
	T.eq(#queue, 1, "the dead bot queues")
	T.eq(queue[1], 5, "and joins on respawn")
	-- A focus (max 2000 on a request) is widened to 4000 by force near.
	obey = R.PickResponders("focus", cands, 5, { now = 900, tier = "force-near" })
	T.eq(#obey, 2, "focus force near: 4000, not 2000")
	-- Force near on a lane order: a bot standing on that lane goes even when it is farther than 4000.
	local laneCands = {
		{ id = 1, dist = 6000, state = "ok", hp = 0.9, core = true, lane = "mid", onLane = true },
		{ id = 2, dist = 6000, state = "ok", hp = 0.9, core = true, lane = "mid", onLane = false },
		{ id = 3, dist = 7000, state = "ok", hp = 0.9, core = false, lane = "bot" },
	}
	obey = R.PickResponders("push", laneCands, 2, { lane = "bot", now = 900, tier = "force-near" })
	T.eq(#obey, 1, "15:00: only the bot on the bottom lane")
	T.eq(obey[1], 1, "on the lane")
	obey = R.PickResponders("push", laneCands, 2, { lane = "bot", now = 60, tier = "force-near" })
	T.eq(#obey, 2, "1:00: the bottom laner too (its own lane), not the mid bot off the lane")
	-- A camp still takes one bot under a force.
	obey = R.PickResponders("farm", cands, 1, { now = 900, tier = "force-all" })
	T.eq(#obey, 1, "a forced camp: one bot")
	-- The checks don't stop a force.
	local facts = { now = 200, aliveAllies = 2, available = 3, enemiesNear = 5, tier = 2 }
	T.eq(R.Check("push", "ask", facts), "refuse", "a request is refused")
	T.eq(R.Check("push", "force-near", facts), "go", "force near goes")
	T.eq(R.Check("push", "force-all", facts), "go", "force all goes")
	-- A forced order lasts until the farthest bot can be there.
	T.eq(R.OrderSeconds("push", "ask", 50), R.ORDER_SECONDS, "a request: 25s")
	T.eq(R.OrderSeconds("push", "force-all", 30), 45, "ETA 30 + 15")
	T.eq(R.OrderSeconds("push", "force-all", 2), R.ORDER_SECONDS, "at least 25s")
	T.eq(R.OrderSeconds("push", "force-all", 200), R.FORCE_MAX_SECONDS, "at most 60s")
	T.eq(R.OrderSeconds("danger", "force-all", 30), R.DANGER_SECONDS, "danger: 6s")
end)

T.test("human orders: a force skips dead, channelling and very low bots, they join when back", function()
	local R = rules()
	T.eq(R.ForceAnswer({ state = "ok", hp = 0.9 }), "obey", "healthy")
	T.eq(R.ForceAnswer({ state = "low-hp", hp = 0.25 }), "obey", "25%: a force still takes it")
	T.eq(R.ForceAnswer({ state = "fight", hp = 0.6 }), "obey", "fighting: goes")
	T.eq(R.ForceAnswer({ state = "base", hp = 0.9 }), "obey", "holding the base: goes")
	local answer, why = R.ForceAnswer({ state = "low-hp", hp = 0.15 })
	T.eq(answer, "queue", "15%: queued")
	T.eq(why, "low-hp", "why=low-hp")
	answer, why = R.ForceAnswer({ state = "dead", hp = 0 })
	T.eq(why, "dead", "why=dead")
	answer, why = R.ForceAnswer({ state = "ok", hp = 0.9, channeling = true })
	T.eq(answer, "queue", "a TP in progress: queued")
	T.eq(why, "channel", "why=channel")
	local cands = {
		{ id = 1, dist = 800, state = "low-hp", hp = 0.15 },
		{ id = 2, dist = 1200, state = "ok", hp = 0.9, channeling = true },
		{ id = 3, dist = 2000, state = "ok", hp = 0.8 },
	}
	local obey, queue, _, decisions = R.PickResponders("gank", cands, 2, { now = 900, tier = "force-near" })
	T.eq(#obey, 1, "one goes now")
	T.eq(obey[1], 3, "the healthy bot")
	T.eq(#queue, 2, "two queue")
	T.eq(decisions[1].why, "low-hp", "low bot: why")
	T.eq(decisions[2].why, "channel", "channelling bot: why")
	T.eq(
		R.CandsText(decisions, function(id)
			return "hero" .. id
		end),
		"hero1:queue/low-hp:800,hero2:queue/channel:1200,hero3:obey:2000",
		"the order line shows why each bot waits"
	)
	T.eq(R.Verdict("go", 0, 2, "gank"), "queue", "everyone queued: the order waits for them")
	-- Rejoin: a respawned bot at once, a low one when healed to 50%, a channelling one when the channel ends.
	T.eq(R.ForceRejoin("dead", { state = "dead", hp = 0 }), false, "still dead")
	T.eq(R.ForceRejoin("dead", { state = "ok", hp = 1 }), true, "respawned")
	T.eq(R.ForceRejoin("low-hp", { state = "ok", hp = 0.3 }), false, "30%: not healed yet")
	T.eq(R.ForceRejoin("low-hp", { state = "ok", hp = 0.55 }), true, "55%: healed")
	T.eq(R.ForceRejoin("channel", { state = "ok", hp = 0.9, channeling = true }), false, "still channelling")
	T.eq(R.ForceRejoin("channel", { state = "ok", hp = 0.9 }), true, "channel over")
end)

T.test("human orders: a ping is a request, insist and chat are orders", function()
	local R = rules()
	local facts = { now = 200, aliveAllies = 5, available = 4, enemiesNear = 0, tier = 1, ourCreepsNear = true }
	T.eq(R.Check("push", "ask", facts), "refuse", "push at 3:20")
	T.eq(select(2, R.Check("push", "ask", facts)), "too-early", "why")
	T.eq(R.Check("push", "force-near", facts), "go", "insist goes")
	T.eq(R.Check("push", "force-all", facts), "go", "!push goes")
	facts.now = 900
	T.eq(R.Check("push", "ask", facts), "go", "push at 15:00")
	facts.tier = 2
	facts.ourCreepsNear = false
	T.eq(select(2, R.Check("push", "ask", facts)), "no-creeps", "T2 without our creeps")
	facts.tier, facts.ourCreepsNear = 1, true
	facts.enemiesNear = 5
	T.eq(select(2, R.Check("push", "ask", facts)), "outnumbered", "5 enemies, 4 of us")
	facts.enemiesNear, facts.baseUnderAttack = 0, true
	T.eq(select(2, R.Check("gank", "ask", facts)), "base-under-attack", "base under attack")
	T.eq(R.Check("defend", "ask", facts), "go", "a defence is never refused")
	facts.baseUnderAttack, facts.aliveAllies = false, 2
	T.eq(select(2, R.Check("push", "ask", facts)), "too-few-alive", "2 alive")
	T.eq(select(2, R.Check("rosh", "force-near", { roshanAlive = false, available = 3 })), "roshan-dead", "!rosh, dead")
	-- Game 082: killed at 852 (14:12), `!rosh` at 1445 (24:05), 9:53 later: maybe up, so not refused.
	T.eq(R.RoshanSurelyDead(852, 1445, false), false, "9:53 after the kill: maybe up")
	T.eq(R.RoshanSurelyDead(852, 852 + 7 * 60, false), true, "7 min after the kill: surely dead")
	T.eq(R.RoshanSurelyDead(0, 1445, false), false, "never killed")
	T.eq(R.RoshanSurelyDead(852, 852 + 5 * 60, true), false, "turbo: 4 min wait")
	T.eq(select(2, R.Check("push", "force-all", { available = 0 })), "nobody-free", "nobody can go")
	T.eq(R.Check("danger", "ask", { available = 0 }), "go", "danger needs nobody")
end)

T.test("human orders: who answers", function()
	local R = rules()
	T.eq(R.BotState({ alive = false }), "dead", "dead")
	T.eq(R.BotState({ alive = true, hp = 0.9, retreating = true }), "retreat", "retreating")
	T.eq(R.BotState({ alive = true, hp = 0.2 }), "low-hp", "low")
	T.eq(R.BotState({ alive = true, hp = 0.9, holdingBase = true }), "base", "holding the base")
	T.eq(R.BotState({ alive = true, hp = 0.9, inFight = true }), "fight", "fighting")
	T.eq(R.BotState({ alive = true, hp = 0.9, inFight = true, losing = true }), "losing", "losing")
	T.eq(R.BotState({ alive = true, hp = 0.9, busy = "roshan" }), "busy:roshan", "held by a team call")
	T.eq(R.BotState({ alive = true, hp = 0.9, inFight = true, busy = "roshan" }), "fight", "a fight comes first")
	T.eq(R.Answer("farm", "busy:roshan"), "ignore", "a request skips a busy bot")
	T.eq(R.ForceAnswer({ state = "busy:roshan", hp = 0.9 }), "obey", "a forced order takes it")
	T.eq(R.Answer("push", "fight"), "queue", "a fight first, then the push")
	T.eq(R.Answer("push", "losing"), "obey", "a lost fight may be left")
	T.eq(R.Answer("focus", "fight"), "obey", "focus is about the fight")
	T.eq(R.Answer("danger", "fight"), "ignore", "danger does not pull a bot out of a fight")
	T.eq(R.Answer("push", "retreat"), "ignore", "retreating bots stay out")
	local cands = {
		{ id = 1, dist = 3000, state = "ok" },
		{ id = 2, dist = 1000, state = "ok" },
		{ id = 3, dist = 500, state = "fight" },
		{ id = 4, dist = 200, state = "retreat" },
		{ id = 5, dist = 6000, state = "ok" },
	}
	local obey, queue, ignore = R.PickResponders("push", cands, 3)
	T.eq(#obey, 2, "two free bots in range; the one 6000 away is far")
	T.eq(obey[1], 2, "nearest first")
	T.eq(queue[1], 3, "the fighter fills the third place after its fight")
	obey, queue = R.PickResponders("push", cands, 4)
	T.eq(queue[1], 3, "a fourth place: the fighter goes after its fight")
	T.eq(#ignore, 1, "the retreating bot")
	T.eq(ignore[1].why, "retreat", "why")
	obey = R.PickResponders("focus", cands, 5)
	T.eq(#obey, 2, "focus: only bots within 2000")
	T.eq(R.Verdict("go", 0, 1), "queue", "everyone fighting: after this fight")
	T.eq(R.Verdict("go", 0, 0), "refuse", "nobody")
	T.eq(R.Verdict("refuse", 3, 0), "refuse", "the check said no")
	T.eq(R.Verdict("go", 2, 0), "go", "go")
	T.eq(R.Need("push", { tier = 3, enemiesNear = 0 }), 5, "high ground: everyone")
	T.eq(R.Need("push", { tier = 1, enemiesNear = 0 }), 2, "T1: two")
	T.eq(R.Need("gank", { enemiesNear = 1 }), 2, "gank one: two")
end)

T.test("human orders: reply lines per language", function()
	T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	T.eq(Lines.Get("en", "dead", "Leshrac", 12.7), "Dead, back in 12s", "dead line")
	T.eq(Lines.Get("en", "outnumbered", "Leshrac"), "They outnumber us there", "a short reason")
	T.eq(Lines.Get("xx", "too-early", "Leshrac"), "Too early", "unknown locale: English")
	T.eq(Lines.Get("en", "nonsense", "Leshrac"), "Can't now", "unknown key")
	T.eq(Lines.Get("en", "which_lane", "Leshrac"), "Leshrac, which lane? !push top / mid / bot", "a command reply")
	-- Game 080, maintainer: "sending !def asked confirm 'which lane? !push top/mid/bot'".
	local R = require(GetScriptDirectory() .. "/lib/systems/human_order_rules")
	local def = R.ParseChat("!def")
	T.eq(def.cmd, "!def", "the typed command word")
	T.eq(R.ParseChat("!DEFEND").cmd, "!defend", "lower case")
	T.eq(
		Lines.Get("en", "which_lane", "Leshrac", nil, { cmd = def.cmd }),
		"Leshrac, which lane? !def top / mid / bot",
		"!def is asked with !def"
	)
	T.eq(
		Lines.Get("en", "which_lane", "Leshrac", nil, { cmd = R.ParseChat("!push").cmd }),
		"Leshrac, which lane? !push top / mid / bot",
		"!push with !push"
	)
	for _, locale in ipairs({ "zh", "ru", "ja", "id" }) do
		local line = Lines.Get(locale, "which_lane", "Leshrac", nil, { cmd = "!def" })
		T.ok(line:find("!def", 1, true) ~= nil and line:find("!push", 1, true) == nil, locale .. " names !def")
		T.ok(line:find("{cmd}", 1, true) == nil, locale .. " fills {cmd}")
	end
	for _, locale in ipairs({ "en", "zh", "ru", "ja", "id" }) do
		for key in pairs(Lines.en) do
			T.ok(Lines[locale][key] ~= nil, locale .. " has " .. key)
		end
	end
	-- Game 077: what the bot does, not a generic "Coming!".
	T.eq(Lines.Get("en", "pushing", "Meepo", nil, { lane = "bot" }), "Pushing bot", "pushing bot")
	T.eq(Lines.Get("en", "defending", "Meepo", nil, { lane = "mid" }), "Defending mid", "defending mid")
	T.eq(Lines.Get("en", "attacking", "Meepo", nil, { target = "Medusa" }), "Attacking Medusa", "attacking medusa")
	T.eq(Lines.Get("en", "on-my-way", "Meepo"), "On my way", "on my way")
	T.eq(Lines.Get("en", "clearing-camp", "Meepo"), "Clearing the camp", "camp")
	T.eq(Lines.Get("en", "going-roshan", "Meepo"), "Going Roshan", "roshan")
	T.eq(Lines.Get("en", "grouping", "Meepo"), "Grouping up", "group")
	T.eq(Lines.Get("zh", "pushing", "Meepo", nil, { lane = "top" }), "去推上路", "the lane word of the language")
	T.eq(Lines.Get("xx", "pushing", "Meepo", nil, { lane = "top" }), "Pushing top", "unknown locale: English")
	T.eq(Lines.Get("en", "attacking", "Meepo", nil, { target = "100%" }), "Attacking 100", "a % in a name is dropped")
	local R = rules()
	for key in pairs(R.ACK_KEYS) do
		T.ok(Lines.en[key] ~= nil, "a line for " .. key)
	end
	for _, line in pairs(Lines.en) do
		T.ok(not line:find("Coming", 1, true), 'no "Coming!" line')
	end
end)

T.test("human orders: the runtime loads and a tick without humans does nothing", function()
	T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	Orders.Tick(GetBot())
	T.eq(Orders.state.order, nil, "no order")
	T.eq(Orders.OnChat({ string = "gg", player_id = 10 }), false, "plain chat is not a command")
	T.eq(Orders.AssembleDesire(GetBot()), nil, "no assemble desire")
	T.eq(Orders.PushDesire(GetBot(), LANE_TOP), nil, "no push desire")
	T.eq(Orders.FocusTarget(GetBot(), 600), nil, "no focus target")
end)

T.test("human orders: a ping in our own fountain area is not an order", function()
	local R = rules()
	local fountain = { x = -7172, y = -6652 }
	T.eq(R.InOwnFountainArea({ x = -7000, y = -6500 }, fountain), true, "next to the fountain")
	T.eq(R.InOwnFountainArea({ x = -6000, y = -6000 }, fountain), false, "1300 away")
	T.eq(R.InOwnFountainArea(nil, fountain), false, "no location")
	-- Game 077: a ping on the fountain building (-7518,-6870) is ~1040 from the spawn point (-6619,-6336).
	local spawn, building = { x = -6619, y = -6336 }, { x = -7480, y = -6900 }
	local onBuilding = { x = -7518, y = -6870 }
	T.eq(R.InOwnFountainArea(onBuilding, spawn), false, "the spawn point alone misses the building")
	local inside, near = R.InOwnFountainArea(onBuilding, spawn, building)
	T.eq(inside, true, "on the fountain building")
	T.eq(near, "building", "counted by the building")
	T.eq(select(2, R.InOwnFountainArea({ x = -6700, y = -6300 }, spawn, building)), "spawn", "by the spawn point")
	T.eq(R.InOwnFountainArea({ x = -5000, y = -5000 }, spawn, building), false, "far from both")
	T.eq(R.InOwnFountainArea(onBuilding, nil, building), true, "the building without a spawn point")
end)

-- Game 078 (24:11): a forced camp order at 0.75 lost to the team's Roshan gather (0.96). Maintainer: the human
-- insisting outranks the team's own calls, not survival.
T.test("human orders: a forced order's desire beats the team's calls, not a strong retreat", function()
	local R = rules()
	T.near(R.OrderDesire("ask", 1), 0.75, 1e-9, "a request at full HP")
	T.near(R.OrderDesire("force-near", 1), 0.97, 1e-9, "a forced order at full HP")
	T.ok(R.OrderDesire("force-all", 1) > 0.96, "above the Roshan gather (0.96)")
	T.ok(R.OrderDesire("force-all", 1) < 0.98, "below the hard retreat (0.98)")
	T.near(R.OrderDesire("force-near", 0.2), 0.97 * 0.6, 1e-9, "fades to 60% at FORCE_MIN_HP")
	T.near(R.OrderDesire("ask", 0.3), 0.75 * 0.6, 1e-9, "a request fades to 60% at LEAVE_HP")
	T.near(R.OrderDesire("force-near", 1, 0.5), 0.97, 1e-9, "a mild retreat desire does not cut it")
	T.near(R.OrderDesire("force-near", 1, 0.9), 0.88, 1e-9, "a 0.9 retreat rule wins")
	T.near(R.OrderDesire("force-near", 1, 0.98), 0.96, 1e-9, "under the hard retreat")
	T.near(R.OrderDesire("ask", 1, 0.98), 0.75, 1e-9, "a request is already under it")
	-- #225: a dodge always wins. Valve's evasive mode reads 0.90-0.96 at times; a 0.97 order must not take the bot back.
	local forced = R.OrderDesire("force-all", 1)
	local cut, yielded = R.YieldToDodge(forced, 0.93)
	T.eq(yielded, true, "a forced order yields to a dodge at 0.93")
	T.ok(cut < 0.93 - 0.05, "and stays clearly under it")
	T.ok(select(1, R.YieldToDodge(forced, 1.0)) < 1.0, "under a dodge at 1.00")
	T.eq(select(2, R.YieldToDodge(forced, nil)), false, "no dodge: the order keeps its desire")
	T.near(R.YieldToDodge(forced, nil), forced, 1e-9, "unchanged without a dodge")
	T.eq(select(2, R.YieldToDodge(forced, 0)), false, "a 0.00 evasive read is a finished dodge")
	T.ok(select(1, R.YieldToDodge(R.OrderDesire("ask", 1), 0.6)) < 0.6, "a request yields to a 0.60 dodge too")
	T.eq(select(2, R.YieldToDodge(0.3, 1.0)), false, "an order already under the dodge is left alone")
	T.ok(select(1, R.YieldToDodge(forced, R.EVASIVE_ACTIVE)) >= 0, "never below 0")
	T.eq(R.IsBusy("roshan", 0.96, 0.75), true, "the Roshan gather holds a bot from a request")
	T.eq(R.IsBusy("farm", 0.6, 0.75), false, "farm does not")
	T.eq(R.IsBusy(nil, 0.95, 0.75), false, "attack, retreat, evasive: not busy")
	-- Largo had obeyed the camp ping (id=31) when the gather took him: on the order, but not in its mode.
	T.eq(R.IsBusy("roshan", 0.96, 0.75, "farm"), true, "obeying a camp order, held by the Roshan gather: busy")
	T.eq(R.IsBusy("farm", 0.97, 0.75, "farm"), false, "in the mode of its own forced order: not busy")
	T.eq(R.BusyKey("busy:ally-defend"), "busy", "defending an ally: can't now, no lane")
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	T.eq(Lines.Get("en", "busy-roshan", "Leshrac"), "Going Roshan", "busy with Roshan")
	T.eq(Lines.Get("en", "busy-push", "Leshrac", nil, { lane = "top" }), "Pushing top", "busy pushing top")
	T.eq(Lines.Get("en", "busy-defend", "Leshrac", nil, { lane = "mid" }), "Defending mid", "busy defending mid")
end)

-- Game 079, 5:50 (maintainer: "i only ping mid tower once but alchemist on bottom lane answer it"): one ping on the
-- mid T1 took Puck (1608) and Alchemist (bottom lane, 7509) because the T1 needs 2.
T.test("human orders: a single ping takes only bots in the force-near range", function()
	local R = rules()
	local cands = {
		{ id = 1, dist = 1608, state = "ok", core = true, lane = "mid" }, -- puck
		{ id = 2, dist = 7509, state = "ok", core = true, lane = "bot" }, -- alchemist
	}
	local obey, _, _, decisions = R.PickResponders("push", cands, 2, { lane = "mid", now = 351 })
	T.eq(#obey, 1, "only Puck")
	T.eq(obey[1], 1, "Puck")
	T.eq(decisions[2].answer, "far", "Alchemist is far")
	T.eq(#R.PickResponders("push", cands, 2, { lane = "mid", now = 351, tier = "force-all" }), 2, "force all: both")
	-- A bot on the ordered lane outside 4000 is in range, as for force near.
	obey = R.PickResponders("push", {
		{ id = 3, dist = 5000, state = "ok", core = true, lane = "top", onLane = true },
	}, 2, { lane = "mid", now = 900 })
	T.eq(#obey, 1, "on the lane: asked")
	-- A Roshan ping still asks the whole team.
	obey = R.PickResponders("rosh", { { id = 4, dist = 9000, state = "ok" } }, 5, { now = 1500 })
	T.eq(#obey, 1, "Roshan: from anywhere")
end)

-- Live game 1207f6c, 67:10: `!rosh` (force near) while the team pushed mid ~6900 from the pit was refused
-- (nobody-free); one ask ping on the pit 3 s later went. A Roshan order asks the whole team under force near too.
T.test("human orders: a chat Roshan order (force near) takes every living bot, wherever it is", function()
	local R = rules()
	local cands = {
		{ id = 1, dist = 6900, state = "busy:push-mid", hp = 0.9, core = true, lane = "mid" },
		{ id = 2, dist = 6950, state = "fight", hp = 0.7, core = true, lane = "mid" },
		{ id = 3, dist = 7100, state = "ok", hp = 0.8, core = false, lane = "mid" },
		{ id = 4, dist = 7000, state = "retreat", hp = 0.5, core = false, lane = "mid" },
		{ id = 5, dist = math.huge, state = "dead", hp = 0, core = true, lane = "top" },
	}
	local obey, queue, _, decisions =
		R.PickResponders("rosh", cands, R.Need("rosh", {}), { now = 4020, tier = "force-near" })
	T.eq(#obey, 4, "every living bot obeys, 6900+ away, busy, fighting or retreating")
	T.eq(#queue, 0, "a dead bot is not waited for")
	T.eq(R.Available(decisions), 4, "so the check sees four free bots, not nobody-free")
	T.eq(R.Check("rosh", "force-near", { now = 4020, available = R.Available(decisions), roshanAlive = true }), "go")
	T.eq(R.Verdict("go", #obey, #queue, "rosh"), "go", "the order goes")
	-- Other kinds keep the 4000 radius under force near.
	obey = R.PickResponders("gank", cands, 5, { now = 4020, tier = "force-near" })
	T.eq(#obey, 0, "a forced gank 6900 away: nobody")
end)

-- Maintainer, 2026-12-27: "all roshan ping should not wait for dead bots. reject if current living power not enough".
T.test("human orders: a Roshan order never waits for a dead bot, in any tier", function()
	local R = rules()
	local cands = {
		{ id = 1, dist = 3000, state = "ok", hp = 0.9 },
		{ id = 2, dist = 5000, state = "ok", hp = 0.8 },
		{ id = 3, dist = math.huge, state = "dead", hp = 0 },
	}
	local function has(list, id)
		for _, other in ipairs(list) do
			if other == id then
				return true
			end
		end
		return false
	end
	for _, tier in ipairs({ "ask", "force-near", "force-all" }) do
		local obey, queue, _, decisions = R.PickResponders("rosh", cands, 5, { now = 2400, tier = tier })
		T.eq(#obey, 2, tier .. ": both living bots go")
		T.ok(not has(obey, 3) and not has(queue, 3), tier .. ": the dead bot is in neither obey nor queue")
		T.eq(R.Available(decisions), 2, tier .. ": only the living count as available")
	end
	-- Other kinds keep their rule: three pings on a push still queue the dead bot for its respawn.
	local _, queue = R.PickResponders("push", cands, 5, { now = 2400, tier = "force-all" })
	T.ok(has(queue, 3), "force all on a push: the dead bot joins on respawn")
end)

T.test("human orders: a Roshan order the living team is too weak for is refused, forced too", function()
	local R = rules()
	T.eq(R.RoshanPower({ known = true, dpsOk = true, fitOk = true }), true, "damage and fit: strong enough")
	T.eq(select(2, R.RoshanPower({ known = true, dpsOk = false, fitOk = true })), "dps", "too little damage")
	T.eq(R.RoshanPower({ known = true, dpsOk = true, fitOk = false }), false, "cannot tank him to half")
	T.eq(R.RoshanPower({ known = false, dpsOk = false, fitOk = false }), nil, "nothing read: not checked")
	T.eq(
		select(2, R.RoshanPower({ known = true, running = true, dpsOk = false, fitOk = false })),
		"take-running",
		"a take that runs is left to the pit's own fit"
	)
	local base = { now = 2400, available = 3, aliveAllies = 4, roshanAlive = true }
	for _, tier in ipairs({ "ask", "force-near", "force-all" }) do
		local f = {}
		for key, value in pairs(base) do
			f[key] = value
		end
		f.roshPower = false
		local verdict, why = R.Check("rosh", tier, f)
		T.eq(verdict, "refuse", tier .. ": refused")
		T.eq(why, "too-weak-roshan", tier .. ": why=too-weak-roshan")
		f.roshPower = true
		T.eq(R.Check("rosh", tier, f), "go", tier .. ": strong enough goes")
		f.roshPower = nil
		T.eq(R.Check("rosh", tier, f), "go", tier .. ": not checked goes as before")
	end
	-- Other kinds never read it.
	T.eq(R.Check("push", "force-near", { now = 2400, available = 3, roshPower = false }), "go", "a push ignores it")
	-- The reply is the Roshan mode's own "Too weak for Roshan".
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	local plan = R.ReplyPlan("rosh", "refuse", "too-weak-roshan", nil, { now = 2400 })
	T.eq(plan[1] and plan[1].key, "too-weak-roshan", "the reply line")
	T.eq(Lines.Get("en", "too-weak-roshan", "Lion"), "Too weak for Roshan", "in English")
end)

-- The runtime: `!rosh` (force near) with a team whose damage reads far too low is refused at once, with the numbers.
T.test("human orders: Orders.Start refuses a forced Roshan order the living team cannot do", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 1500 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	for slot = 1, 5 do
		GetTeamMember(slot).GetAttackDamage = function()
			return 1
		end
	end
	local _, verdict, why =
		Orders.Start("rosh", "chat", human, Vector(-2984, 2349, 0), {}, GetTeamMember(1), "force-near", 1)
	T.eq(verdict, "refuse", "refused")
	T.eq(why, "too-weak-roshan", "why=too-weak-roshan")
	T.eq(Orders.state.order, nil, "no order runs")
	local power = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "human-order-power ok=no why=dps via=chat tier=force-near", 1, true) then
			power = power + 1
		end
	end
	T.eq(power, 1, "[SHy-ROSH] human-order-power ok=no, once")
	local function printed(text)
		local count = 0
		for _, line in ipairs(T.stub.printed) do
			if string.find(line, text, 1, true) then
				count = count + 1
			end
		end
		return count
	end
	-- A Roshan order that runs already, the team on its way (live game 86ce16f, 26:03): a new ping checks the take's
	-- real group instead of skipping (`ok=skip why=take-running` said "Going Roshan" for a take that was failing).
	local function running()
		Orders.state.order = {
			id = 41,
			kind = "rosh",
			tier = "force-near",
			loc = Vector(-2984, 2349, 0),
			bots = {},
			acked = {},
			untilAt = 99999,
			startedAt = 1500,
		}
	end
	running()
	local goer = GetTeamMember(2)
	Orders.state.order.bots[goer:GetPlayerID()] = { state = "obey", unit = goer }
	Orders.state.replies = { { key = "going-roshan", orderId = 41, kind = "rosh", speakerId = 2, at = 1500 } }
	local RoshanWindow = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
	T.eq(RoshanWindow.TeamDropLeft(GetTeam()), 0, "no drop hold yet")
	_, verdict, why = Orders.Start("rosh", "ping", human, Vector(-2984, 2349, 0), {}, GetTeamMember(1), "ask", 1)
	T.eq(why, "too-weak-roshan", "the take's group is too weak: refused at the ping")
	T.eq(printed("human-order-power ok=no why=dps via=ping tier=ask"), 1, "checked, not skipped")
	T.eq(printed(" order=rosh group=take "), 1, "the running take's group")
	-- The running order ends with it (maintainer, 2026-12-30: "yes reset running roshan order"), and its take drops.
	T.eq(Orders.state.order, nil, "the running order is over: the reply and the bots agree")
	T.eq(printed("refused-again id=41 by="), 1, "[SHy-PING] refused-again")
	T.eq(printed("done id=41 kind=rosh why=refused-again"), 1, "its bot's part ends")
	T.eq(printed("- drop id=41 reply=going-roshan why=refused-again"), 1, "its unsaid Going Roshan goes")
	T.eq(RoshanWindow.TeamDropLeft(GetTeam()), 30, "the team holds its Roshan calls for 30 s (the take drops)")
	T.eq(printed("team-drop-hold why=refused-again"), 1, "[SHy-ROSH] team-drop-hold why=refused-again")
	-- Roshan is being hit already: the pit's own fit decides, the ping is not checked.
	running()
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.Utils.GameStates.roshHandle = T.stub.newUnit({
		name = "npc_dota_roshan",
		team = TEAM_NEUTRAL,
		loc = Vector(-2984, 2349, 0),
		hero = false,
		maxHp = 10000,
		hp = 6000,
	})
	T.stub.time = 1510
	_, verdict, why = Orders.Start("rosh", "ping", human, Vector(-2984, 2349, 0), {}, GetTeamMember(1), "ask", 1)
	T.ok(why ~= "too-weak-roshan", "a take that hits him: not refused as too weak")
	T.eq(printed("human-order-power ok=skip why=take-running via=ping"), 1, "[SHy-ROSH] ok=skip why=take-running")
	-- His order ran out and the take carries on (the Roshan mode's timeout carry, or a commit made under the order):
	-- a refusal drops that take too (maintainer, 2026-12-30, agreed default).
	Fu.Utils.GameStates.roshHandle = nil
	Orders.state.order = nil
	T.stub.time = 1540
	local carrier = GetTeamMember(3)
	carrier._roshCarryUntil = 1542
	GetTeamMember(4)._roshOrderCommit, GetTeamMember(4)._roshCommitUntil = true, 1550
	_, verdict, why = Orders.Start("rosh", "chat", human, Vector(-2984, 2349, 0), {}, GetTeamMember(1), "force-near", 1)
	T.eq(why, "too-weak-roshan", "refused")
	T.eq(printed("refused-again id=- by="), 1, "[SHy-PING] refused-again id=- ... carry=yes")
	T.eq(printed("carry=yes who=" .. string.gsub(carrier:GetUnitName(), "npc_dota_hero_", "")), 1, "names the carriers")
	T.eq(RoshanWindow.TeamDropLeft(GetTeam()), 30, "the team holds its Roshan calls again for 30 s")
	T.eq(printed("team-drop-hold why=refused-again"), 2, "a new hold line")
	-- Nothing carries: a refusal is only a refusal.
	carrier._roshCarryUntil, GetTeamMember(4)._roshOrderCommit = nil, nil
	T.stub.time = 1580
	Orders.Start("rosh", "chat", human, Vector(-2984, 2349, 0), {}, GetTeamMember(1), "force-near", 1)
	T.eq(printed("refused-again id=- by="), 1, "no take, no drop")
end)

-- Live game 86ce16f, 26:03: a second Roshan ping queued "Going Roshan" in the tick the pit's fit dropped the take, and
-- the human read "Too weak for Roshan" and "Going Roshan" together.
T.test("human orders: a dropped Roshan take drops the unsaid Going Roshan lines (game 86ce16f)", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 1563 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	Orders.state.replies = {
		{ key = "going-roshan", orderId = 23, kind = "rosh", speakerId = 1, at = 1563 },
		{ key = "busy-push", orderId = 24, kind = "push", speakerId = 2, at = 1563 },
	}
	Orders.DropGoingRoshan("take-dropped")
	T.eq(#Orders.state.replies, 1, "one line left")
	T.eq(Orders.state.replies[1].key, "busy-push", "another order's line stays")
	local dropped = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "- drop id=23 reply=going-roshan why=take-dropped", 1, true) then
			dropped = dropped + 1
		end
	end
	T.eq(dropped, 1, "[SHy-PING] - drop id=23 reply=going-roshan why=take-dropped")
	-- The three drops of the Roshan mode call it (once per drop key).
	local mode = T.read("bots/mode_roshan_generic.lua")
	local _, calls = string.gsub(mode, 'pcall%(HumanOrders%.DropGoingRoshan, "take%-dropped"%)', "")
	T.eq(calls, 3, "nobody-acked, weak-group and commit-fit")
end)

-- #576's KeepTormentor asks again when a bot is back after low HP (live game 86ce16f, 33:24): the running order does
-- not skip that read.
T.test("human orders: Orders.RecheckPower reads a running Tormentor order again (game 86ce16f)", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 2004 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	T.eq(Orders.RecheckPower({ kind = "rosh" }, GetTeamMember(1)), nil, "only a Tormentor order")
	-- A damage the read can see (the stub's reads 0: "unknown"): TormentorCoreDamage uses damage and attack speed.
	for slot = 1, 5 do
		GetTeamMember(slot).GetAttackDamage = function()
			return 1
		end
		GetTeamMember(slot).GetAttackSpeed = function()
			return 2
		end
	end
	local order = { id = 36, kind = "tormentor", tier = "ask", from = human, loc = Vector(7090, -7220, 0), bots = {} }
	Orders.state.order = order
	local ok, why = Orders.RecheckPower(order, GetTeamMember(1))
	T.eq(ok, false, "checked although the order runs: " .. tostring(why))
	T.ok(why ~= "take-running", "not skipped as a running take")
	local line = 0
	for _, printed in ipairs(T.stub.printed) do
		if string.find(printed, "human-order-power ok=", 1, true) and string.find(printed, "via=rejoin", 1, true) then
			line = line + 1
		end
	end
	T.eq(line, 1, "[SHy-TORMENTOR] human-order-power ... via=rejoin")
end)

-- Live game 86ce16f, 25:54: the ping's power read counted all five (n=5), two bots went, and the pit's fit dropped the
-- take 9 s later (tank-short n=2). The read counts the bots that go and the human, not the whole team.
T.test("human orders: the Roshan power read counts only the bots that go (game 86ce16f)", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 1554 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	-- Bots 3 and 4 push far away and do not answer a single ping.
	for slot = 3, 4 do
		GetTeamMember(slot)._loc = Vector(6000, -6000, 0)
		GetTeamMember(slot).GetActiveMode = function()
			return BOT_MODE_PUSH_TOWER_BOT
		end
		GetTeamMember(slot).GetActiveModeDesire = function()
			return 0.9
		end
	end
	-- Bot 4 takes a rune instead: a short errand still counts as coming (round 9, maintainer 2026-12-28).
	GetTeamMember(4).GetActiveMode = function()
		return BOT_MODE_RUNE
	end
	Orders.Start("rosh", "ping", human, Vector(-2984, 2349, 0), {}, GetTeamMember(1), "ask", 1)
	local line = ""
	for _, printed in ipairs(T.stub.printed) do
		if string.find(printed, "human-order-power", 1, true) then
			line = printed
		end
	end
	T.ok(line ~= "", "[SHy-ROSH] human-order-power printed")
	T.ok(string.find(line, " n=4 ", 1, true) ~= nil, "bots 1, 2, the rune bot and the human, not the pusher: " .. line)
	T.ok(string.find(line, ":rune", 1, true) ~= nil, "errand= names the rune bot: " .. line)
	T.ok(string.find(line, " group=goers ", 1, true) ~= nil, "group=goers: " .. line)
end)

-- #306 round 9 (maintainer, 2026-12-28: count a bot on a short errand as coming in the Roshan power read). Game 276
-- t=1707: the read said n=4 without Puck, who took a rune 2 s later; he was out by the 45% HP rule (0.28 at t=1691, 0.48
-- at t=1719), not by the rune. The read counts a bot on an errand, and its line names it.
T.test("human orders: the Roshan power read counts a bot on a short errand and names it", function()
	local R = rules()
	T.ok(R.IsErrand("rune") and R.IsErrand("ward") and R.IsErrand("item") and R.IsErrand("shop"), "the four errands")
	T.ok(not R.IsErrand("farm") and not R.IsErrand("push-mid") and not R.IsErrand(nil), "a farm or push is not one")
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 1500 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	for slot = 1, 5 do
		GetTeamMember(slot).GetAttackDamage = function()
			return 1
		end
	end
	GetTeamMember(2).GetActiveMode = function()
		return BOT_MODE_RUNE
	end
	Orders.Start("rosh", "chat", human, Vector(-2984, 2349, 0), {}, GetTeamMember(1), "force-near", 1)
	local line = nil
	for _, printed in ipairs(T.stub.printed) do
		if string.find(printed, "human-order-power", 1, true) then
			line = printed
		end
	end
	T.ok(line ~= nil, "[SHy-ROSH] human-order-power printed")
	T.ok(string.find(line or "", " n=5 ", 1, true) ~= nil, "every living hero counted, the rune bot too")
	T.ok(string.find(line or "", "errand=lina:rune", 1, true) ~= nil, "errand= names the rune bot")
end)

-- Maintainer, 2026-12-27: "is there any power calculation for tormentor like roshan? they may reject if too weak
-- (excluding the dead ones)". Game 272, 42:09: a Tormentor ping went with two cores dead and timed out after 95 s.
T.test("human orders: a Tormentor order never waits for a dead bot, in any tier", function()
	local R = rules()
	-- Within the force-near radius, so the forced tiers take every living bot with or without the whole-team rule.
	local cands = {
		{ id = 1, dist = 1500, state = "ok", hp = 0.9 },
		{ id = 2, dist = 2500, state = "ok", hp = 0.8 },
		{ id = 3, dist = math.huge, state = "dead", hp = 0 },
	}
	local function has(list, id)
		for _, other in ipairs(list) do
			if other == id then
				return true
			end
		end
		return false
	end
	for _, tier in ipairs({ "ask", "force-near", "force-all" }) do
		local obey, queue, _, decisions = R.PickResponders("tormentor", cands, 5, { now = 2529, tier = tier })
		T.ok(not has(obey, 3) and not has(queue, 3), tier .. ": the dead bot is in neither obey nor queue")
		if tier ~= "ask" then
			T.eq(#obey, 2, tier .. ": both living bots go")
			T.eq(R.Available(decisions), 2, tier .. ": only the living count as available")
		end
	end
end)

T.test("human orders: a Tormentor order the living team is too weak for is refused, forced too", function()
	local R = rules()
	local strong = { known = true, damage = 650, n = 4, cores = 2, firstTake = false }
	T.eq(R.TormentorPower(strong), true, "damage over the bar, four with two cores: strong enough")
	local function with(changes)
		local p = {}
		for key, value in pairs(strong) do
			p[key] = value
		end
		for key, value in pairs(changes) do
			p[key] = value
		end
		return p
	end
	-- Game 272, t=2529: the human (Weaver) and Terrorblade dead; the one living core, Primal Beast (p3), read 70.
	local ok, why = R.TormentorPower(with({ damage = 70, n = 3, cores = 1 }))
	T.eq(ok, false, "game 272: 70 damage without the dead cores: too weak")
	T.eq(why, "damage", "why=damage")
	T.eq(select(2, R.TormentorPower(with({ n = 2 }))), "allies", "two after a take: too few")
	T.eq(R.TormentorPower(with({ n = 3, cores = 1 })), true, "three with a core after a take: the mode's later bar")
	T.eq(R.TormentorPower(with({ n = 4, cores = 0, damage = 650 })), false, "no core: too weak")
	T.eq(R.TormentorPower(with({ firstTake = true })), true, "first take: four with two cores")
	T.eq(R.TormentorPower(with({ firstTake = true, cores = 1 })), false, "first take: four with one core is not")
	T.eq(R.TormentorPower(with({ firstTake = true, n = 5, cores = 1 })), true, "first take: five with any core")
	T.eq(R.TormentorPower(with({ known = false })), nil, "nothing read: not checked")
	T.eq(select(2, R.TormentorPower(with({ running = true, damage = 0 }))), "take-running", "a take that runs")
	T.near(R.TormentorCoreDamage(200, 2), 400, 0.001, "a core's reading is raw")
	-- Game 273, t=2641 (44:01): refused at dmg=469 (weaver p2 238, necrolyte p1 124, puck p3 107, by position). The raw
	-- readings 952, 248 and 428 by damage rank: the human Weaver counts a half, 476 + 107 + 62 = 645, over the bar.
	local ranked645, ranked = R.TormentorRankedDamage({
		{ name = "necrolyte", damage = 248 },
		{ name = "puck", damage = 428 },
		{ name = "weaver", damage = 952 },
	})
	T.near(ranked645, 645, 0.001, "t=2641 by rank: 645")
	T.eq(R.TormentorRankText(ranked), "weaver:0.50,puck:0.25,necrolyte:0.25", "rank=: Weaver, the top core, a half")
	local game273 = with({ damage = ranked645, n = 5, cores = 3, firstTake = true })
	T.eq(R.TormentorPower(game273), true, "the full-HP five of game 273 go")
	-- t=2765 (46:05, dmg=492): weaver raw 1044 -> 522 + 107 + 62 = 691.
	local ranked691 = R.TormentorRankedDamage({
		{ name = "weaver", damage = 1044 },
		{ name = "necrolyte", damage = 248 },
		{ name = "puck", damage = 428 },
	})
	T.near(ranked691, 691, 0.001, "t=2765 by rank: 691")
	local fourTotal = R.TormentorRankedDamage({
		{ name = "a", damage = 400 },
		{ name = "b", damage = 400 },
		{ name = "c", damage = 400 },
		{ name = "d", damage = 400 },
	})
	T.near(fourTotal, 400, 0.001, "a fourth core counts 0")
	T.near(R.TormentorRankedDamage({}), 0, 0.001, "no core: 0")
	T.eq(R.TormentorRankText({}), "-", "no core: rank=-")
	local base = { now = 2529, available = 3, aliveAllies = 4 }
	for _, tier in ipairs({ "ask", "force-near", "force-all" }) do
		local f = {}
		for key, value in pairs(base) do
			f[key] = value
		end
		f.tormentorPower = false
		local verdict, checkWhy = R.Check("tormentor", tier, f)
		T.eq(verdict, "refuse", tier .. ": refused")
		T.eq(checkWhy, "too-weak-tormentor", tier .. ": why=too-weak-tormentor")
		f.tormentorPower = true
		T.eq(R.Check("tormentor", tier, f), "go", tier .. ": strong enough goes")
		f.tormentorPower = nil
		T.eq(R.Check("tormentor", tier, f), "go", tier .. ": not checked goes as before")
	end
	T.eq(
		R.Check("rosh", "force-near", { now = 2529, available = 3, tormentorPower = false }),
		"go",
		"Roshan ignores it"
	)
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	local plan = R.ReplyPlan("tormentor", "refuse", "too-weak-tormentor", nil, { now = 2529 })
	T.eq(plan[1] and plan[1].key, "too-weak-tormentor", "the reply line")
	T.eq(Lines.Get("en", "too-weak-tormentor", "Lion"), "Too weak for the Tormentor", "in English")
	for _, locale in ipairs({ "zh", "ru", "ja", "id" }) do
		T.ok(Lines[locale]["too-weak-tormentor"] ~= nil, locale .. ": its own line")
	end
end)

-- The runtime: the living joiners' damage now, a dead core left out; a forced order refused at once with the numbers.
T.test("human orders: the Tormentor power read counts only the living, and Orders.Start refuses", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 2529 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local R = require(GetScriptDirectory() .. "/lib/systems/human_order_rules")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	local loc = Vector(7835, -6078, 0)
	local cores, best = {}, nil
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		member.GetAttackDamage = function()
			return 400
		end
		member.GetAttackSpeed = function()
			return 2
		end
		member.tormentor_kill_time = 1735
		if Fu.IsCore(member) then
			cores[#cores + 1] = member
			if best == nil then
				best = { unit = member }
			end
		end
	end
	-- Every core reads 400 x 2 = 800: weighted by rank 0.5, 0.25, 0.25 over the living cores.
	local function rankedOf(units)
		local readings = {}
		for _, unit in ipairs(units) do
			if unit._alive ~= false then
				readings[#readings + 1] = { name = tostring(unit), damage = R.TormentorCoreDamage(400, 2) }
			end
		end
		return (R.TormentorRankedDamage(readings))
	end
	local total = rankedOf(cores)
	local ok, why, info = Orders.TormentorPower(human, GetTeamMember(1), loc)
	T.ok(#cores >= 1, "the stub team has a core")
	T.near(info.damage, total, 0.001, "every living core's damage, weighted by rank")
	T.eq(ok == true or why == "damage", true, "strong, or too little damage: never unknown")
	-- The strongest core dies: its damage and its place leave the read.
	best.unit._alive = false
	_, _, info = Orders.TormentorPower(human, GetTeamMember(1), loc)
	T.near(info.damage, rankedOf(cores), 0.001, "the dead core's damage is left out, the rest ranked again")
	T.ok(#cores < 2 or info.damage < total, "less than with him")
	T.eq(info.n, 4, "four living joiners")
	best.unit._alive = true
	-- Too weak: the order is refused at once, force all too, with one power line.
	for slot = 1, 5 do
		GetTeamMember(slot).GetAttackDamage = function()
			return 1
		end
	end
	local _, verdict, startWhy = Orders.Start("tormentor", "insist", human, loc, {}, GetTeamMember(1), "force-all", 3)
	T.eq(verdict, "refuse", "refused")
	T.eq(startWhy, "too-weak-tormentor", "why=too-weak-tormentor")
	T.eq(Orders.state.order, nil, "no order runs")
	local power = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "human-order-power ok=no why=damage via=insist tier=force-all", 1, true) then
			power = power + 1
		end
	end
	T.eq(power, 1, "[SHy-TORMENTOR] human-order-power ok=no, once")
	-- A Tormentor order that runs: a new order is not refused as too weak.
	Orders.state.order =
		{ id = 12, kind = "tormentor", tier = "force-all", loc = loc, bots = {}, acked = {}, untilAt = 99999 }
	_, verdict, startWhy = Orders.Start("tormentor", "ping", human, loc, {}, GetTeamMember(1), "force-all", 3)
	T.ok(startWhy ~= "too-weak-tormentor", "a running Tormentor order: not refused as too weak")
	local skipped = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "human-order-power ok=skip why=take-running via=ping", 1, true) then
			skipped = skipped + 1
		end
	end
	T.eq(skipped, 1, "[SHy-TORMENTOR] human-order-power ok=skip why=take-running")
end)

T.test("human orders: a forced walk stops before enemy heroes on its way (#307, game 095 t=3641)", function()
	local R = rules()
	T.eq(R.WalkBlocked(4, 1), true, "Dawnbreaker alone, four Dire heroes ahead")
	T.eq(R.WalkBlocked(2, 1), false, "two heroes: walk on")
	T.eq(R.WalkBlocked(3, 3), false, "as many of ours with the bot")
	T.eq(R.WalkBlocked(4, 3), true, "outnumbered by more than the group")
	T.eq(R.WalkBlocked(nil, nil), false, "nothing seen")
end)

-- #222: an X-ping never moved a bot. Game 080 t=2094-2101: the danger orders printed `affected=-` and Largo, 793-1404
-- from the spot and pushing mid, was `ignore/busy:push-mid`; the back-off's desire (at most 0.85) was under that push.
T.test("human orders: a danger ping moves the bots busy near it, at a desire above their team call", function()
	local R = rules()
	T.eq(R.Answer("danger", "busy:push-mid"), "obey", "a pushing bot backs off")
	T.eq(R.Answer("danger", "busy:farm"), "obey", "a farming bot backs off")
	T.eq(R.Answer("danger", "fight"), "ignore", "a fight is not left for an X-ping")
	T.eq(R.Answer("danger", "losing"), "ignore", "nor a losing fight (its retreat decides)")
	T.eq(R.Answer("danger", "retreat"), "ignore", "a retreat moves it away anyway")
	T.eq(R.Answer("danger", "base"), "ignore", "a base defence stays")
	T.eq(R.Answer("danger", "dead"), "ignore", "dead")
	T.eq(R.Answer("farm", "busy:roshan"), "ignore", "a request still skips a busy bot")
	local obey, _, _, decisions = R.PickResponders("danger", {
		{ id = 1, dist = 1753, state = "busy:push-bot" },
		{ id = 2, dist = 793, state = "busy:push-mid" },
	}, R.Need("danger", {}))
	T.eq(#obey, 1, "the bot within the radius")
	T.eq(obey[1], 2, "Largo, 793 away, pushing mid")
	T.eq(decisions[2].answer, "far", "1753 away: not affected")
	T.eq(R.DangerDesire(nil), R.DANGER_DESIRE, "no retreat read")
	T.ok(R.DangerDesire(nil) > 0.96, "above the Roshan gather (0.96) and a defend last stand (0.9)")
	T.ok(R.DangerDesire(nil) > R.ASK_DESIRE + 0.05, "above the old back-off (a request + 0.05)")
	T.ok(R.DangerDesire(nil) <= R.FORCED_DESIRE, "not above a forced order")
	T.eq(R.DangerDesire(0.5), R.DANGER_DESIRE, "a weak retreat does not cut it")
	T.near(R.DangerDesire(0.98), 0.96, 1e-9, "under a strong retreat")
end)

-- Maintainer decisions (2026-12-23): "X ping interrupt chase, farming, and roshan even already fight. human may see
-- danger that may compromise the whole team" and "X-ping do not take off defend".
T.test("human orders: an X-ping interrupts a chase, farming and a Roshan take, not a tower defence", function()
	local R = rules()
	-- Who joins the back-off.
	T.eq(R.Answer("danger", "fight", false, true), "obey", "a chasing bot backs off")
	T.eq(R.Answer("danger", "losing", false, true), "obey", "a chase it is losing too")
	T.eq(R.Answer("danger", "fight", false, false), "ignore", "a bot trading hits stays in its fight")
	T.eq(R.Answer("danger", "losing", false, false), "ignore", "a losing trade: its retreat decides")
	T.eq(R.Answer("danger", "busy:roshan"), "obey", "a Roshan take backs off")
	T.eq(R.Answer("danger", "busy:farm"), "obey", "farming backs off")
	T.eq(R.Answer("danger", "busy:ally-defend"), "obey", "going on the hero that hits an ally is a chase")
	T.eq(R.Answer("danger", "busy:defend-mid"), "ignore", "a tower defence keeps defending")
	T.eq(R.Answer("danger", "busy:defend-top"), "ignore", "any lane")
	T.ok(R.IsDefendState("busy:defend-bot"), "defend-bot is a tower defence")
	T.ok(not R.IsDefendState("busy:ally-defend"), "ally-defend is not")
	T.ok(not R.IsDefendState(nil), "nil is not")
	-- Every other kind treats a chase as the fight it is.
	T.eq(R.Answer("push", "fight", false, true), "queue", "a push waits for the chase")
	T.eq(R.Answer("push", "losing", false, true), "obey", "a lost one may be left, as before")
	T.eq(R.Answer("focus", "fight", false, true), "obey", "focus, as before")
	T.eq(R.Answer("farm", "fight", false, true), "queue", "a camp waits")
	local obey = R.PickResponders("danger", {
		{ id = 1, dist = 600, state = "fight", chasing = true },
		{ id = 2, dist = 500, state = "fight", chasing = false },
		{ id = 3, dist = 700, state = "busy:defend-mid" },
		{ id = 4, dist = 800, state = "busy:roshan" },
	}, R.Need("danger", {}))
	T.eq(#obey, 2, "the chaser and the Roshan bot")
	T.eq(obey[1], 1, "the chaser (600)")
	T.eq(obey[2], 4, "the Roshan bot (800)")
	-- Winning the desire race: game 236 had Valve's attack mode at 1.22, Roshan finishing at 1.00, team roam at 1.02.
	local latch = R.DangerLatch(nil, "attack", 1.22)
	T.ok(R.DangerDesire(nil, latch) > 1.22, "above Valve's attack mode")
	T.ok(R.DangerDesire(nil, R.DangerLatch(nil, "roshan", 1.0)) > 1.0, "above a Roshan take that is finishing")
	T.ok(R.DangerDesire(nil, R.DangerLatch(nil, "team-roam", 1.02)) > 1.02, "above team roam")
	T.eq(R.DangerLatch(nil, "defend-mid", 1.0), nil, "a tower defence is never outbid")
	T.eq(R.DangerLatch(nil, "push-mid", 0.99), nil, "a push is capped instead (Orders.CapForOrder)")
	T.eq(R.DangerDesire(nil, R.DangerLatch(nil, "farm", 0.5)), R.DANGER_DESIRE, "a low mode: the flat back-off")
	T.eq(R.DangerLatch(latch, "roshan", 0.9), latch, "the outbid only goes up during one back-off")
	T.near(R.DangerLatch(1.0, "roshan", 1.05), 1.07, 1e-9, "a rising Roshan desire raises it")
	T.near(R.DangerDesire(0.98, latch), 0.96, 1e-9, "a strong retreat still wins")
	T.eq(R.DangerDesire(0.5, latch), latch, "a weak retreat does not cut it")
end)

-- #222: with two humans on the team, every reader takes the newest ping of either, not the first human's.
T.test("human orders: the newest ping among all the team's humans is read", function()
	T.stub.reset({ hero = "npc_dota_hero_alchemist", time = 600 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local bot = GetBot()
	local humans = {}
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if member ~= nil and member ~= bot and #humans < 2 then
			humans[#humans + 1] = member
			member.IsBot = function()
				return false
			end
		end
	end
	T.eq(#humans, 2, "two humans in the stub team")
	local times = { 590, 595 }
	for i, human in ipairs(humans) do
		human.GetMostRecentPing = function()
			return { time = times[i], location = Vector(100 * i, 0, 0), normal_ping = true }
		end
	end
	local who, ping = Fu.GetHumanPing()
	T.ok(who == humans[2], "Fu: the second human pinged last")
	T.eq(ping.time, 595, "Fu: the newest ping")
	who, ping = Fu.Utils.GetHumanPing()
	T.ok(who == humans[2], "Utils: the second human pinged last")
	T.eq(ping.time, 595, "Utils: the newest ping")
	who, ping = Orders.NewestHumanPing()
	T.ok(who == humans[2], "orders: the second human pinged last")
	T.eq(ping.time, 595, "orders: the newest ping")
	times[1] = 599
	who = Orders.NewestHumanPing()
	T.ok(who == humans[1], "the first human pings again: his ping is read")
end)

-- Maintainer, 2026-12-24: "make bot reply when X-pinged". One reply per ping chain: the nearest bot it moved says
-- "Backing off"; with none moved, the nearest tower defender says its busy line; nobody near: nothing.
T.test("human orders: an X-ping gets one reply, from the nearest bot it moved", function()
	local R = rules()
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	-- Two bots backed off: the nearer one answers.
	local reply, why = R.DangerReply({
		moved = { { id = 13, dist = 900 }, { id = 11, dist = 400 } },
		pending = 0,
		now = 100.2,
		firstMoveAt = 100,
	})
	T.eq(why, "moved", "the ping moved bots")
	T.eq(reply.id, 11, "the bot nearest the spot (400)")
	T.eq(reply.key, "backing-off", "its back-off line")
	T.eq(Lines.Get("en", reply.key, "Lina"), "Backing off", "what the player reads")
	T.ok(R.ACK_KEYS[reply.key] and not R.IsRefusalKey(reply.key), "an ack: no refusal limit, no insist drop")
	-- An asked bot has not moved yet: wait a moment, so the nearest of the bots moving at once speaks.
	local settling = { moved = { { id = 13, dist = 900 } }, pending = 1, now = 100.2, firstMoveAt = 100 }
	T.eq(R.DangerReply(settling), "wait", "settling")
	settling.now = 100 + R.DANGER_REPLY_SETTLE
	T.eq(R.DangerReply(settling).id, 13, "after the settle time the bot that moved answers")
	T.eq(R.DangerReply({ moved = {}, pending = 2, now = 100 }), "wait", "nobody moved yet")
	-- The same X-ping again within 3 s (a chain): answered already.
	reply, why = R.DangerReply({ moved = { { id = 11, dist = 400 } }, chainReplied = true, now = 100 })
	T.eq(reply, nil, "no second reply in a chain")
	T.eq(why, "chain", "why: chain")
	-- Nobody moved, tower defenders near the spot: the nearest says its busy line, with its lane.
	local defenders = {
		{ id = 12, dist = 1100, state = "busy:defend-top" },
		{ id = 14, dist = 700, state = "busy:defend-mid" },
	}
	reply, why = R.DangerReply({ moved = {}, pending = 0, defenders = defenders, now = 900 })
	T.eq(why, "busy", "kept by a tower defence")
	T.eq(reply.id, 14, "the nearest defender")
	T.eq(reply.key, "busy-defend", "Rules.BusyKey")
	T.eq(reply.lane, "mid", "its lane")
	T.eq(Lines.Get("en", reply.key, "Lina", nil, { lane = reply.lane }), "Defending mid", "what the player reads")
	-- A bot it moved beats a defender: still one reply.
	reply = R.DangerReply({ moved = { { id = 11, dist = 1000 } }, pending = 0, defenders = defenders, now = 900 })
	T.eq(reply.key, "backing-off", "the bot it moved answers")
	-- Asked bots still pending: no busy line yet; once the back-off is over it comes.
	T.eq(R.DangerReply({ moved = {}, pending = 1, defenders = defenders, now = 900 }), "wait", "wait for the asked bot")
	reply = R.DangerReply({ moved = {}, pending = 1, defenders = defenders, now = 906, ended = true })
	T.eq(reply.id, 14, "the back-off ended without a move: the defender")
	-- The busy line is a reason: the team's 30 s limit applies.
	reply, why = R.DangerReply({ moved = {}, pending = 0, defenders = defenders, now = 900, lastRefusalAt = 890 })
	T.eq(reply, nil, "a reason 10 s ago: quiet")
	T.eq(why, "limit", "why: limit")
	-- Nobody moved and nobody defends near the spot: no reply.
	reply, why = R.DangerReply({ moved = {}, pending = 0, defenders = {}, now = 900 })
	T.eq(reply, nil, "nobody near: nothing")
	T.eq(why, "nobody", "why: nobody")
	T.eq(select(2, R.DangerReply({ now = 900 })), "nobody", "empty input")
end)

-- The runtime of the reply above: the bots back off (the assemble mode's think), the next order tick picks the speaker
-- and the reply queue says it, once.
T.test("human orders: an X-ping is answered once, through the reply queue", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 900 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	local bots = {}
	for slot = 1, 4 do
		bots[slot] = GetTeamMember(slot)
	end
	-- 300 from slot 1; slot 3 is the nearest (about 141 away).
	local loc = Vector(-4600, -4950, 0)
	local order = Orders.Start("danger", "ping", human, loc, {}, bots[1], "ask", 1, nil)
	T.eq(Orders.state.danger, order, "the back-off runs")
	T.eq(#Orders.state.replies, 0, "nothing said before a bot moves")
	for slot = 1, 4 do
		T.ok(Orders.AssembleThink(bots[slot]), "slot " .. slot .. " backs off")
	end
	T.stub.time = 900.6
	Orders.Tick(bots[1])
	T.eq(#Orders.state.replies, 1, "one reply for the ping")
	local reply = Orders.state.replies[1]
	T.eq(reply.key, "backing-off", "the back-off line")
	T.eq(reply.kind, "danger", "for the danger ping")
	T.eq(reply.speakerId, bots[3]:GetPlayerID(), "said by the bot nearest the spot")
	Orders.Tick(bots[3])
	T.eq(#Orders.state.replies, 0, "said")
	local said = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "said id=" .. order.id .. " kind=danger reply=backing-off", 1, true) then
			said = said + 1
		end
	end
	T.eq(said, 1, "[SHy-PING] said ... kind=danger reply=backing-off, once")
	T.stub.time = 901.2
	Orders.Tick(bots[1])
	T.eq(#Orders.state.replies, 0, "no second reply on later ticks")
	-- The same X-ping again (a chain): answered already.
	local again = Orders.Start("danger", "insist", human, loc, {}, bots[1], "ask", 2, order.acked)
	for slot = 1, 4 do
		Orders.AssembleThink(bots[slot])
	end
	T.stub.time = 901.8
	Orders.Tick(bots[1])
	T.eq(again.reply, "none", "the chain's second ping: no reply")
	T.eq(#Orders.state.replies, 0, "nothing queued")
end)

T.test("human orders: an X-ping that moves nobody gets one tower defender's busy line", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 900 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	local bots = {}
	for slot = 1, 4 do
		local member = GetTeamMember(slot)
		member.GetActiveMode = function()
			return BOT_MODE_DEFEND_TOWER_TOP
		end
		member.GetActiveModeDesire = function()
			return 0.9
		end
		bots[slot] = member
	end
	local loc = Vector(-4600, -4950, 0)
	local order = Orders.Start("danger", "ping", human, loc, {}, bots[1], "ask", 1, nil)
	T.eq(Orders.state.danger, nil, "nobody backs off")
	T.eq(order.reply, "busy-defend", "decided at the start")
	T.eq(#Orders.state.replies, 1, "one reply")
	T.eq(Orders.state.replies[1].speakerId, bots[3]:GetPlayerID(), "the defender nearest the spot")
	-- Another X-ping 10 s later: the team's refusal limit keeps it quiet.
	T.stub.time = 910
	local second = Orders.Start("danger", "ping", human, loc, {}, bots[1], "ask", 1, nil)
	T.eq(second.reply, "none", "no second busy line within 30 s")
	T.eq(#Orders.state.replies, 1, "only the first one queued")
end)

-- Live game 36f2112, 48:32-48:36: the human alt-clicked ("Attack <hero>") Shadow Demon three times. The third click,
-- right after he died, landed on empty ground where he had stood and read as an X-ping (order kind=danger count=3),
-- so all four bots left the kill spot. A ping there within 3 s of the death is dropped.
T.test("human orders: a ping where the order's hero just died is dropped, not read as danger", function()
	local R = rules()
	-- Times are GameTime() (a ping's clock); the order saw him dead at 2915.7.
	local death = { x = 3250, y = 2600, at = 2915.7 }
	local skip, dist, age = R.OnTargetDeathSpot(death, { x = 3265, y = 2608, time = 2915.8 }, false)
	T.eq(skip, true, "t=2916: the third click, 17 from his last spot, is dropped")
	T.near(dist, 17, 1, "its distance from the spot")
	T.near(age, 0.1, 0.01, "its age after the death")
	T.eq(
		R.OnTargetDeathSpot(death, { x = 3265, y = 2608, time = 2915.5 }, false),
		true,
		"a click made just before the order saw the death is the same click"
	)
	T.eq(R.OnTargetDeathSpot(death, { x = 3265, y = 2608, time = 2918.6 }, false), true, "2.9 s after: still dropped")
	-- 4 s after the death the same X-ping reads as danger, as before.
	T.eq(R.OnTargetDeathSpot(death, { x = 3265, y = 2608, time = 2919.7 }, false), false, "4 s after: not dropped")
	T.eq(R.Classify({ normal = false, visible = true }), "danger", "an X-ping on empty ground is danger")
	-- The radius: HERO_RADIUS (500) plus 300.
	T.eq(R.TARGET_DEAD_SPOT_RADIUS, R.HERO_RADIUS + 300, "the radius")
	T.eq(R.OnTargetDeathSpot(death, { x = 3250 + 790, y = 2600, time = 2916 }, false), true, "790 away: dropped")
	T.eq(R.OnTargetDeathSpot(death, { x = 3250 + 810, y = 2600, time = 2916 }, false), false, "810 away: read")
	-- A living enemy hero on the spot: the ping is an order on him, as before. Any ping type counts.
	T.eq(R.OnTargetDeathSpot(death, { x = 3265, y = 2608, time = 2915.8 }, true), false, "a living hero there: read")
	T.eq(R.OnTargetDeathSpot(nil, { x = 3265, y = 2608, time = 2915.8 }, false), false, "no death: read")
	T.eq(R.OnTargetDeathSpot(death, nil, false), false, "no ping")
end)

-- The runtime of the rule above: the click comes on the same think as the death, before the order tick saw it.
T.test("human orders: the click right after the order's hero dies is skipped (skip why=target-dead-spot)", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 2915 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	local bot = GetTeamMember(1)
	local enemies = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	local enemy = enemies[1]
	enemy._loc = Vector(3250, 2600, 0)
	Orders.state.order = {
		id = 29,
		kind = "gank",
		tier = "force-near",
		target = enemy,
		targetId = enemy:GetPlayerID(),
		loc = Vector(3149, 2554, 0),
		bots = {},
		untilAt = 99999,
		startedAt = 2915,
	}
	Orders.Tick(bot)
	T.ok(Orders.state.order ~= nil, "he is alive: the gank runs")
	T.eq(Orders.state.order.targetLoc.x, 3250, "his spot is kept while he is seen")
	-- He dies; the next click lands where he stood, before the order's next tick.
	enemy._alive = false
	T.stub.time = 2915.1
	local pingTime = T.stub.time + 90
	human.GetMostRecentPing = function()
		return { time = pingTime, location = Vector(3265, 2608, 0), normal_ping = false }
	end
	Orders.Tick(bot)
	T.eq(Orders.state.order, nil, "the gank ended: target-dead")
	T.eq(Orders.state.danger, nil, "no danger back-off")
	T.eq(Orders.state.targetDeath.src, "seen", "his last seen spot")
	local function skips()
		local count = 0
		for _, line in ipairs(T.stub.printed) do
			if string.find(line, "skip why=target-dead-spot target=", 1, true) then
				count = count + 1
			end
		end
		return count
	end
	T.eq(skips(), 1, "[SHy-PING] skip why=target-dead-spot, once")
	T.stub.time = 2915.4
	Orders.Tick(bot)
	T.eq(skips(), 1, "the same ping is not read again")
	-- A click 1 s later: dropped too.
	T.stub.time = 2916.1
	pingTime = T.stub.time + 90
	Orders.Tick(bot)
	T.eq(skips(), 2, "the next click: one more skip line")
	T.eq(Orders.state.danger, nil, "still no back-off")
	-- A living enemy hero on the spot: an order on him, not dropped.
	local other = enemies[2]
	local otherLoc = other._loc
	other._loc = Vector(3300, 2650, 0)
	local ping = { time = T.stub.time + 90, location = Vector(3265, 2608, 0), normal_ping = false }
	T.eq(Orders.SkipTargetDeathSpot(bot, ping), false, "a living hero there: read as usual")
	other._loc = otherLoc
	-- 4 s after the death: read as usual (an X-ping there is danger again).
	T.stub.time = 2919.2
	ping = { time = T.stub.time + 90, location = Vector(3265, 2608, 0), normal_ping = false }
	T.eq(Orders.SkipTargetDeathSpot(bot, ping), false, "4 s after: not dropped")
end)
