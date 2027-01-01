-- bots/lib/systems/human_order_rules.lua (#222): what a human's ping or chat command means, request checks,
-- insist, responder pick.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_alchemist" })
	return require(GetScriptDirectory() .. "/lib/systems/human_order_rules")
end

-- How many printed lines hold `text`.
local function Printed(text)
	local count = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, text, 1, true) then
			count = count + 1
		end
	end
	return count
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
	-- Maintainer, 2026-12-27: "no need `!rosh all`": a Roshan command is FORCE NEAR whatever it says; the pit's group fit
	-- (alive allies only) decides whether the team is strong enough. "all" stays for the other commands.
	T.eq(R.ChatTier(R.ParseChat("!rosh all")), "force-near", "!rosh all: force near")
	T.eq(R.ChatTier(R.ParseChat("!rosh")), "force-near", "!rosh: force near")
	T.eq(R.ChatTier(R.ParseChat("!roshan all")), "force-near", "!roshan all: force near")
	T.eq(R.ChatTier(R.ParseChat("!push bot all")), "force-all", "!push bot all: force all")
	T.eq(R.ChatTier(R.ParseChat("!group all")), "force-all", "!group all: force all")
	T.eq(R.ChatTier(R.ParseChat("!def mid")), "force-near", "!def mid: force near")
	-- So a forced Roshan order still reaches every living bot, far from the pit too, and never waits for a dead one.
	local roshObey, roshQueue = R.PickResponders("rosh", {
		{ id = 1, dist = 6900, state = "busy:push-mid", hp = 0.9 },
		{ id = 2, dist = 7100, state = "ok", hp = 0.8 },
		{ id = 3, dist = math.huge, state = "dead", hp = 0 },
	}, 5, { now = 2400, tier = R.ChatTier(R.ParseChat("!rosh all")) })
	T.eq(#roshObey, 2, "!rosh all: both living bots, 6900+ from the pit")
	T.eq(#roshQueue, 0, "!rosh all: the dead bot is not waited for")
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
	T.eq(R.Classify({ normal = false, visible = true, enemyHero = true }), "gank", "a ping on an enemy hero")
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
	T.eq(R.Classify({ normal = true, visible = true, campDist = 150 }), "farm", "a camp")
	T.eq(R.Classify({ normal = true, visible = true, campDist = 200, ourBuildingDist = 600 }), "farm", "camp nearer")
	T.eq(R.Classify({ normal = true, visible = true, campDist = 550, ourBuildingDist = 200 }), "defend", "tower nearer")
	T.eq(R.Classify({ normal = true, visible = false, recentEnemySeen = true }), "chase", "fog, hero seen there")
	T.eq(R.Classify({ normal = true, visible = false }), "fog", "fog, nothing seen")
	T.eq(R.Classify({ normal = true, visible = true }), "move", "an empty visible spot")
end)

-- Game 251, t=3249: four bots were hitting Roshan, and the human's X-ping to send them away, 540-725 from them and 592
-- from the pit, was read as a Roshan call (`order kind=rosh`, "Going Roshan"). A click on a unit and the X-ping on the
-- ground both arrive as non-normal pings; only the distance to the target tells them apart.
T.test("human orders: a non-normal ping is about Roshan or a building only when clicked on it (game 251)", function()
	local R = rules()
	T.eq(R.DIRECT_CLICK_RADIUS, 250, "the radius of a click")
	for _, dist in ipairs({ 540, 592, 725 }) do
		local spot = { normal = false, visible = true, roshan = dist <= R.ROSHAN_RADIUS, roshanDist = dist }
		T.eq(R.Classify(spot), "danger", dist .. " from Roshan: go away")
	end
	T.eq(R.Classify({ normal = false, visible = true, roshan = true, roshanDist = 100 }), "rosh", "a click on Roshan")
	T.eq(R.Classify({ normal = false, visible = true, roshanDist = 250 }), "rosh", "250 from him: still a click")
	T.eq(R.Classify({ normal = false, visible = true, roshan = true, roshanDist = 251 }), "danger", "251: beside him")
	-- An unseen Roshan can't be clicked.
	T.eq(R.Classify({ normal = false, visible = false, roshan = true }), "danger", "the pit, Roshan not seen")
	T.eq(R.Classify({ normal = false, visible = true, roshan = true }), "danger", "the pit seen, he is not")
	-- A building of either team.
	T.eq(R.Classify({ normal = false, visible = true, enemyBuildingDist = 200 }), "push", "a click on their tower")
	T.eq(R.Classify({ normal = false, visible = true, enemyBuildingDist = 351 }), "danger", "351 from their tower")
	T.eq(R.Classify({ normal = false, visible = true, ourBuildingDist = 200 }), "defend", "a click on our tower")
	T.eq(R.Classify({ normal = false, visible = true, ourBuildingDist = 351 }), "danger", "351 from our tower")
	T.eq(R.Classify({ normal = false, enemyBuildingDist = 600, ourBuildingDist = 100 }), "defend", "the nearer one")
	-- The Ancient is bigger: four clicks on the enemy's in game 096 (t=2156-2160), 222 to 272 from its centre.
	for _, dist in ipairs({ 222, 262, 272, 350 }) do
		local spot = { normal = false, visible = true, enemyBuildingDist = dist, enemyIsAncient = true }
		T.eq(R.Classify(spot), "push", dist .. " from their Ancient: a click on it")
		spot = { normal = false, visible = true, ourBuildingDist = dist, ourIsAncient = true }
		T.eq(R.Classify(spot), "defend", dist .. " from ours")
	end
	local beside = { normal = false, visible = true, enemyBuildingDist = 351, enemyIsAncient = true }
	T.eq(R.Classify(beside), "danger", "351 from their Ancient: beside it")
	-- The nearer building decides, and with its own radius.
	local ourTower = { normal = false, ourBuildingDist = 360, enemyBuildingDist = 370, enemyIsAncient = true }
	T.eq(R.Classify(ourTower), "danger", "360 from a tower of ours, their Ancient farther off")
	-- A camp is no unit: always danger, unless a building beside it was clicked.
	T.eq(R.Classify({ normal = false, visible = true, campDist = 20 }), "danger", "on a camp")
	T.eq(R.Classify({ normal = false, campDist = 100, ourBuildingDist = 200 }), "defend", "our tower by a camp")
	-- An enemy hero near the spot keeps his meaning, at the pit too.
	T.eq(R.Classify({ normal = false, enemyHero = true, roshan = true, roshanDist = 400 }), "gank", "a hero at the pit")
	-- Clicked on something nearer than he is: about that (game 254 t=1488, Magnus by the tower).
	local function near(heroDist, over)
		over.enemyHero, over.heroDist = true, heroDist
		over.normal = over.normal or false
		return R.Classify(over)
	end
	T.eq(near(462, { enemyBuildingDist = 25 }), "push", "on the tower")
	T.eq(near(462, { ourBuildingDist = 25 }), "defend", "on ours")
	T.eq(near(300, { roshanDist = 80 }), "rosh", "on Roshan")
	T.eq(near(90, { enemyBuildingDist = 200 }), "gank", "on him, beside the tower")
	T.eq(near(462, { enemyBuildingDist = 360 }), "gank", "on neither: about him, as before")
	T.eq(near(462, { enemyBuildingDist = 25, normal = true }), "gank", "a normal ping: as before")
	-- Normal pings at the same distances: as before.
	T.eq(R.Classify({ normal = true, visible = true, roshan = true, roshanDist = 592 }), "rosh", "normal, at the pit")
	T.eq(R.Classify({ normal = true, visible = true, enemyBuildingDist = 650 }), "push", "normal, 650 from their tower")
	T.eq(R.Classify({ normal = true, visible = true, ourBuildingDist = 750 }), "defend", "normal, 750 from our tower")
end)

-- Live game 86ce16f (2026-12-30): five clicks on T2 towers 260-298 from the centre were read as X-pings ("Noted").
-- Game 343 (t=3458): a click on Dire's mid T3 at 320.x read as danger (radius 320), so the radius is 350 now.
T.test("human orders: a tower or barracks click counts up to 350, Roshan's stays 250 (games 86ce16f, 343)", function()
	local R = rules()
	T.eq(R.BUILDING_CLICK_RADIUS, 350, "a tower's or a barracks' click radius")
	T.eq(R.BuildingClickRadius(false), 350, "a tower")
	T.eq(R.BuildingClickRadius(true), 350, "the Ancient keeps its own")
	for _, dist in ipairs({ 260, 279, 288, 296, 298, 320, 320.4, 350 }) do
		T.eq(R.Classify({ normal = false, visible = true, enemyBuildingDist = dist }), "push", dist .. " from theirs")
		T.eq(R.Classify({ normal = false, visible = true, ourBuildingDist = dist }), "defend", dist .. " from ours")
	end
	T.eq(R.Classify({ normal = false, visible = true, enemyBuildingDist = 351 }), "danger", "351: beside it")
	T.eq(R.DIRECT_CLICK_RADIUS, 250, "Roshan's radius does not move")
	T.eq(R.Classify({ normal = false, visible = true, roshan = true, roshanDist = 290 }), "danger", "290 from Roshan")
end)

-- Live game 86ce16f, 20:03-20:13: four Roshan pings, each refused too-weak-roshan, each dropped the line before it.
T.test("human orders: a forced ping refused for the same reason keeps the queued line (game 86ce16f)", function()
	local R = rules()
	T.eq(R.RefusalKey("too-weak-roshan", nil), "too-weak-roshan", "the check's reason")
	T.eq(R.RefusalKey("nobody-free", { id = 3, key = "busy-push" }), "busy-push", "the refuser's line")
	T.eq(R.RefusalKey("nobody-free", { id = 3 }), nil, "a refuser with no line")
	T.eq(R.RefusalKey("nobody-free", nil), "busy", "nobody to name a reason")
	T.eq(R.InsistKeeps("refuse", "too-weak-roshan", { "too-weak-roshan" }), true, "same reason: kept")
	T.eq(R.InsistKeeps("refuse", "busy-push", { "too-weak-roshan" }), false, "another reason: dropped")
	T.eq(R.InsistKeeps("go", nil, { "too-weak-roshan" }), false, "the bots go: dropped")
	T.eq(R.InsistKeeps("queue", nil, { "too-weak-roshan" }), false, "queued: dropped")
	T.eq(R.InsistKeeps("refuse", nil, { "busy" }), false, "no line now: dropped")
	T.eq(R.InsistKeeps("refuse", "too-weak-roshan", {}), false, "nothing held")
	-- The refuse branch of ReplyPlan says the same key RefusalKey names.
	for _, case in ipairs({
		{ why = "too-weak-roshan" },
		{ why = "nobody-free", refuser = { id = 3, key = "busy-farm" } },
		{ why = "nobody-free" },
	}) do
		local plan = R.ReplyPlan("rosh", "refuse", case.why, case.refuser, { now = 900 })
		T.eq(plan[1].key, R.RefusalKey(case.why, case.refuser), "ReplyPlan and RefusalKey agree: " .. case.why)
	end
end)

-- Live game 86ce16f, 23:52-24:57: three Roshan pings answered "Pushing mid" read as the bots ignoring the human.
T.test("human orders: a busy line refusing another kind of ping names the ping (game 86ce16f)", function()
	local R = rules()
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	T.eq(R.LaterPing("rosh", "busy-push", false), "ping-rosh", "a Roshan ping, busy pushing")
	T.eq(R.LaterPing("tormentor", "busy-fight", false), "ping-tormentor", "a fight is busy too")
	T.eq(R.LaterPing("defend", "busy-farm", false), "ping-defend", "a defend ping, busy farming")
	T.eq(R.LaterPing("push", "busy-push", false), nil, "a push ping, busy pushing: as it is")
	T.eq(R.LaterPing("rosh", "busy-roshan", false), nil, "Going Roshan answers a Roshan ping")
	T.eq(R.LaterPing("gank", "busy-gank", true), nil, "ganking answers a gank ping")
	T.eq(R.LaterPing("gank", "busy-push", true), "ping-attack", "an attack ping with its hero")
	T.eq(R.LaterPing("gank", "busy-push", false), nil, "an attack ping without a name")
	T.eq(R.LaterPing("danger", "busy-defend", false), nil, "an X-ping has no word")
	T.eq(R.LaterPing("rosh", "too-weak-roshan", false), nil, "not a busy line")
	T.eq(R.LaterPing("rosh", "busy", false), nil, "Can't now stays")
	local function said(locale, key, kind, extra)
		extra = extra or {}
		extra.ping = R.LaterPing(kind, key, extra.target ~= nil)
		return Lines.Get(locale, key, "Leshrac", nil, extra)
	end
	T.eq(said("en", "busy-push", "rosh", { lane = "mid" }), "Pushing mid, Roshan later", "what the human reads")
	T.eq(said("en", "busy-farm", "defend", { olane = "top" }), "Farming, defend top later", "the pinged lane")
	T.eq(said("en", "busy-farm", "push"), "Farming, push later", "no lane")
	T.eq(said("en", "busy-push", "gank", { lane = "bot", target = "Sniper" }), "Pushing bot, Sniper later", "a hero")
	T.eq(said("id", "busy-push", "rosh", { lane = "mid" }), "Push tengah, Roshan nanti", "Indonesian")
	T.eq(said("zh", "busy-push", "rosh", { lane = "mid" }), "去推中路，等下再打肉山", "Chinese")
	T.eq(Lines.Get("en", "busy-push", "Leshrac", nil, { lane = "mid" }), "Pushing mid", "no ping: as before")
	for _, locale in ipairs({ "en", "zh", "ru", "ja", "id" }) do
		for _, word in pairs(R.PING_WORDS) do
			T.ok(Lines[locale][word] ~= nil, locale .. " has " .. word)
		end
		local line = said(locale, "busy-push", "tormentor", { lane = "top" })
		T.ok(line:find("{", 1, true) == nil, locale .. " fills every slot: " .. line)
	end
end)

-- Live game 86ce16f, 49:41: the walk stopped for foes=3-4 allies=2, two bots backed off, Magnus walked out again.
T.test("human orders: a retreat right after a walk-hold ends the order (game 86ce16f)", function()
	local R = rules()
	T.eq(R.MetEnemy("retreat", 2981, 2983), true, "Invoker: held, then retreat 2 s later")
	T.eq(R.MetEnemy("low-hp", 2981, 2984), true, "Techies: held, then low HP")
	T.eq(R.MetEnemy("low-hp", 2981, 2981 + R.MET_ENEMY_SECONDS + 1), false, "long after the hold")
	T.eq(R.MetEnemy("dead", 2981, 2983), false, "a death queues, it rejoins on respawn")
	T.eq(R.MetEnemy("retreat", nil, 2983), false, "no hold before")
end)

T.test("human orders: a danger ping whose radius reaches the pit or Roshan calls him off", function()
	local R = rules()
	T.eq(R.ROSH_OFF_SECONDS, 60, "how long the team stays off him")
	T.eq(R.CallsRoshanOff("danger", 592, nil), true, "game 251 t=3249: 592 from the pit")
	T.eq(R.CallsRoshanOff("danger", 1200, nil), true, "the danger radius reaches the pit")
	T.eq(R.CallsRoshanOff("danger", 1234, nil), false, "game 251 t=3252: 1234 from the pit")
	T.eq(R.CallsRoshanOff("danger", 1400, 900), true, "Roshan seen 900 away, out of his pit")
	T.eq(R.CallsRoshanOff("danger", nil, nil), false, "neither known")
	for _, kind in ipairs({ "rosh", "push", "defend", "farm", "focus", "gank", "move" }) do
		T.eq(R.CallsRoshanOff(kind, 100, 100), false, "a ping read as " .. kind .. " calls nothing off")
	end
end)

-- #576 round 4 (maintainer, 2026-12-27: "they may reject if too weak (excluding the dead ones)"): a ping whose order was
-- refused as too weak is no "go" for the Tormentor mode's own call; other refusals still are.
T.test("human orders: a ping refused as too weak is no Tormentor go", function()
	local R = rules()
	T.eq(R.RefusalBlocksGo("refuse", "too-weak-tormentor"), true, "too weak for the Tormentor")
	T.eq(R.RefusalBlocksGo("refuse", "too-weak-roshan"), true, "too weak for Roshan")
	T.eq(R.RefusalBlocksGo("refuse", "nobody-free"), false, "nobody free: still a go")
	T.eq(R.RefusalBlocksGo("refuse", "busy"), false, "busy: still a go")
	T.eq(R.RefusalBlocksGo("refuse", nil), false, "no why")
	T.eq(R.RefusalBlocksGo("go", "too-weak-tormentor"), false, "an order that went")
	local ping = { time = 1000, location = { x = 7000, y = -7000 }, normal_ping = true }
	local list = R.NoteRefusedPing(nil, ping, "too-weak-tormentor", 7, 1000)
	T.eq(#list, 1, "remembered")
	T.eq(R.RefusedPing(list, ping).why, "too-weak-tormentor", "the same ping is found")
	T.eq(R.RefusedPing(list, { time = 1003, location = { x = 7000, y = -7000 } }), nil, "a new ping on the same spot")
	T.eq(R.RefusedPing(list, { time = 1000, location = { x = 7400, y = -7000 } }), nil, "another spot")
	T.eq(R.RefusedPing(list, nil), nil, "no ping")
	list = R.NoteRefusedPing(list, { time = 1030, location = { x = 0, y = 0 } }, "too-weak-roshan", 8, 1030)
	T.eq(#list, 1, "the old one is dropped after REFUSED_PING_KEEP")
	T.eq(list[1].id, 8, "the new one kept")
	T.eq(R.PingUndecided(1000, 990, 1000.5, 2), true, "a fresh ping the tick has not read")
	T.eq(R.PingUndecided(1000, 1000, 1000.5, 2), false, "read by the tick")
	T.eq(R.PingUndecided(1000, 990, 1005, 2), false, "too old for the tick: counts as before")
end)

-- The same through Orders.CallsTormentor with a stubbed ping on the Tormentor.
T.test("human orders: Orders.CallsTormentor skips a ping refused as too weak, once logged", function()
	T.stub.reset({ hero = "npc_dota_hero_alchemist", time = 1500 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local TormentorRules = require(GetScriptDirectory() .. "/lib/systems/tormentor_rules")
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local bot = GetBot()
	local spot = Fu.GetTormentorLocation(GetTeam(), TormentorRules.Half(DotaTime()))
	local ping = { time = GameTime() - 0.5, location = Vector(spot.x, spot.y, 0), normal_ping = true }
	Orders.state.lastPingTime = nil
	Orders.state.refusedPings = nil
	T.eq(Orders.CallsTormentor(ping, bot), false, "not read by the order tick yet: no go yet")
	Orders.state.lastPingTime = ping.time
	T.eq(Orders.CallsTormentor(ping, bot), true, "read and not refused: the human's go")
	Orders.NoteRefusal(ping, "refuse", "nobody-free", 3)
	T.eq(Orders.CallsTormentor(ping, bot), true, "refused as nobody free: still a go")
	Orders.NoteRefusal(ping, "refuse", "too-weak-tormentor", 4)
	T.eq(Orders.CallsTormentor(ping, bot), false, "refused as too weak: no go")
	T.eq(Orders.CallsTormentor(ping, bot), false, "still no go")
	T.eq(Printed("human-go-skip why=refused:too-weak-tormentor id=4"), 1, "logged once")
	local newPing = { time = GameTime(), location = ping.location, normal_ping = true }
	Orders.state.lastPingTime = newPing.time
	T.eq(Orders.CallsTormentor(newPing, bot), true, "a new ping counts again")
	Orders.state.lastPingTime = nil
	Orders.state.refusedPings = nil
end)

-- Maintainer, 2026-12-25, asked whether the Tormentor should work like Roshan: "same x-ping rule".
T.test("human orders: the Tormentor has Roshan's X-ping rule", function()
	local R = rules()
	T.eq(R.TORMENTOR_OFF_SECONDS, 60, "how long the team stays off it")
	T.eq(R.CallsTormentor(true, 700, 1400, false), true, "a normal ping by it, seen or not")
	T.eq(R.CallsTormentor(true, 1356, 100, true), true, "a normal ping by our waiting spot")
	T.eq(R.CallsTormentor(true, 900, 900, true), false, "a normal ping farther out")
	T.eq(R.CallsTormentor(false, 110, 1400, true), true, "clicked on it")
	T.eq(R.CallsTormentor(false, 110, 1400, false), false, "its spot is out of our sight: nothing to click on")
	T.eq(R.CallsTormentor(false, 300, 1400, true), false, "an X-ping beside it")
	T.eq(R.CallsTormentor(false, 1356, 0, true), false, "an X-ping on our waiting spot")
	T.eq(R.CallsTormentorOff("danger", 300, 1400), true, "beside it")
	T.eq(R.CallsTormentorOff("danger", 1356, 0), true, "on our waiting spot")
	T.eq(R.CallsTormentorOff("danger", 1300, 1300), false, "out of the danger radius")
	for _, kind in ipairs({ "tormentor", "move", "fog", "gank" }) do
		T.eq(R.CallsTormentorOff(kind, 0, 0), false, "a ping read as " .. kind .. " calls nothing off")
	end
	local function read(normal, dist, enemyHero, isDead)
		return R.Classify({
			normal = normal,
			visible = true,
			enemyHero = enemyHero,
			tormentorUp = not isDead,
			tormentorDist = dist,
			tormentorWaitDist = 1400,
			tormentorVisible = true,
		})
	end
	T.eq(read(false, 100), "tormentor", "a click on it")
	T.eq(read(false, 300), "danger", "beside it")
	T.eq(read(false, 100, true), "gank", "an enemy hero by the ping comes first")
	T.eq(read(true, 100), "tormentor", "a normal ping sends the team too (game 253)")
	T.eq(read(true, 100, false, true), "move", "we have just taken it: a walk there, as before")
	T.eq(read(false, 100, false, true), "danger", "and nothing to click on")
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
		-- Maintainer, 2026-12-27: "update the reply "Can't now" with the reason (still pushing/farming/killing/etc)".
		T.eq(R.BusyKey("busy:farm"), "busy-farm", "farm: Farming")
		T.eq(R.BusyKey("fight"), "busy-fight", "in a fight: Fighting")
		T.eq(R.BusyKey("losing"), "busy-fight", "losing a fight: Fighting")
		T.eq(R.BusyKey("ok"), "busy", "no mode: can't now")
		T.eq(R.BusyKey(nil), "busy", "no state: can't now")
		T.eq(R.BusyKey("busy:defend"), "busy-defend", "a defend with no lane")
		T.eq(R.BusyKey("busy:push-left"), "busy", "not a lane")
		T.eq(R.BusyKey("busy:something-new"), "busy", "a mode with no line: can't now")
		T.ok(R.IsRefusalKey("busy-roshan") and R.IsRefusalKey("busy-push"), "busy lines are reasons")
		-- The same reason at most once per 30s per team, while the team spoke in the last 5 s.
		T.eq(#R.ReplyPlan("push", "refuse", "outnumbered", nil, {
			now = 920,
			lastRefusalAt = { outnumbered = 900, busy = 917 },
		}), 0, "20s later, another line 3 s ago: quiet")
		T.eq(#R.ReplyPlan("push", "refuse", "outnumbered", nil, {
			now = 930,
			lastRefusalAt = { outnumbered = 900, busy = 927 },
		}), 1, "30s later")
		T.ok(R.RefusalAllowed(0, nil), "the first one")
		T.ok(R.IsRefusalKey("too-early") and R.IsRefusalKey("busy"), "reasons")
		T.ok(not R.IsRefusalKey("on-my-way") and not R.IsRefusalKey("which_lane"), "not reasons")
		for key in pairs(R.ACK_KEYS) do
			T.ok(not R.IsRefusalKey(key), key .. " is not a reason")
		end
		T.eq(R.REPLY_GAP_SECONDS, 0.5, "replies ~0.5s apart")
	end
)

-- Replays pings through the rules the way human_orders.lua Orders.Start uses them: a burst (Rules.PingBurst), the plan
-- (Rules.ReplyPlan) and the team's record of when each line is said. `ping(t, verdict, why, extra)` returns the key
-- said for that ping, or "none" and why it was quiet.
local function ReplySim(R)
	local sim = { rec = {}, burst = nil, lines = {} }
	function sim.ping(t, verdict, why, extra)
		extra = extra or {}
		sim.burst = R.PingBurst(sim.burst, t)
		local plan, quiet = R.ReplyPlan(extra.kind or "move", verdict, why, extra.refuser, {
			now = t,
			lastRefusalAt = sim.rec,
			queued = extra.queued,
			ack = extra.ack,
			burstReplied = sim.burst.replied,
		})
		local line = plan[1]
		if line == nil then
			return "none", quiet
		end
		sim.rec[line.key] = t + (line.delay or 0)
		R.BurstSaid(sim.burst, t + (line.delay or 0))
		sim.lines[#sim.lines + 1] = line.key
		return line.key
	end
	return sim
end

-- Live game 6ef1f7d, 26:26 (maintainer, 2026-12-28: "they didn't respond to my roshan ping"): Undying said "Too weak for
-- the Tormentor" for a ping at t=1569, and the three Roshan pings at t=1576, 1581 and 1586 were refused too-weak-roshan
-- with reply=none: the team's one 30 s limit covered every reason. Now each line has its own limit, and a ping more
-- than 5 s after the team's last line always gets one (maintainer, 2026-12-28).
T.test(
	"human orders: another reason is said at once, the same one again after 5 s quiet (live game 6ef1f7d)",
	function()
		local R = rules()
		local sim = ReplySim(R)
		T.eq(
			sim.ping(1569.4, "refuse", "too-weak-tormentor", { kind = "tormentor" }),
			"too-weak-tormentor",
			"Tormentor"
		)
		T.eq(
			sim.ping(1576.1, "refuse", "too-weak-roshan", { kind = "rosh" }),
			"too-weak-roshan",
			"Roshan 7 s later: said"
		)
		local key, quiet = sim.ping(1581.4, "refuse", "too-weak-roshan", { kind = "rosh" })
		T.eq(key, "none", "the same Roshan line, 2 s after it was said: quiet")
		T.eq(quiet, "limit", "why: the limit")
		T.eq(
			sim.ping(1585.8, "refuse", "too-weak-roshan", { kind = "rosh" }),
			"too-weak-roshan",
			"7 s after it: said again"
		)
		T.eq(#sim.lines, 3, "three lines for four pings")
		T.ok(R.RefusalAllowed(1590, { busy = 1588 }, "outnumbered"), "a line never said")
		T.ok(not R.RefusalAllowed(1590, { busy = 1588 }, "busy"), "the one said 2 s ago")
		T.ok(R.RefusalAllowed(1600, { busy = 1588 }, "busy"), "the same one, the team quiet for 12 s")
		T.ok(not R.RefusalAllowed(1600, { busy = 1588, noted = 1597 }, "busy"), "another line 3 s ago: quiet")
		T.ok(R.RefusalAllowed(1618, { busy = 1588, noted = 1617 }, "busy"), "30 s after it: always")
		T.ok(R.RefusalAllowed(1590, nil, "busy"), "no record yet")
		-- A danger ping's busy line has its own limit too.
		local defenders = { { id = 14, dist = 800, state = "busy:defend-mid" } }
		local reply, why = R.DangerReply({
			moved = {},
			pending = 0,
			defenders = defenders,
			now = 1590,
			lastRefusalAt = { ["too-weak-roshan"] = 1588.8 },
		})
		T.eq(reply ~= nil and reply.key, "busy-defend", "a Roshan line 1 s before: still said")
		T.eq(why, "busy")
	end
)

-- Live game 6ef1f7d, 47:15 (t=2835): the human pinged during a fight; Bloodseeker queued
-- (cands=bloodseeker:queue/in-fight), the order line said verdict=queue reply=none and the ping looked ignored.
-- Maintainer, 2026-12-28: "yea that will make user ensure their ping is heard. "Wait a sec, after this fight"", and
-- "yes please respond any ping whether it is rejected, queued, or followed up".
T.test("human orders: a queued ping says why the bot waits (live game 6ef1f7d, 47:15)", function()
	local R = rules()
	local fighting = { { id = 7, why = "in-fight" } }
	local plan = R.ReplyPlan("fog", "queue", "agree", nil, { now = 2835, lastRefusalAt = {}, queued = fighting })
	T.eq(#plan, 1, "one line")
	T.eq(plan[1].key, "queued-fight", "after this fight")
	T.eq(plan[1].id, 7, "the bot that queued says it")
	T.eq(plan[1].delay, 0, "at once: the human sees the ping is heard")
	-- The bot that comes soonest speaks: a fighter before a teleport, a low bot and a dead one.
	local mixed = {
		{ id = 3, why = "dead", seconds = 20 },
		{ id = 5, why = "low-hp" },
		{ id = 4, why = "channel" },
		{ id = 8, why = "in-fight" },
	}
	plan = R.ReplyPlan("gank", "queue", "agree", nil, { now = 2840, queued = mixed })
	T.eq(plan[1].id, 8, "the fighter")
	plan = R.ReplyPlan("push", "queue", "forced", nil, { now = 2840, queued = { mixed[1], mixed[2], mixed[3] } })
	T.eq(plan[1].key, "queued-channel", "a teleport: after this TP")
	plan = R.ReplyPlan("push", "queue", "forced", nil, { now = 2840, queued = { mixed[1], mixed[2] } })
	T.eq(plan[1].key, "low-hp", "a low bot: Low HP")
	plan = R.ReplyPlan("push", "queue", "forced", nil, { now = 2840, queued = { mixed[1] } })
	T.eq(plan[1].key, "dead", "a dead bot: Dead, back in 20s")
	T.eq(plan[1].seconds, 20, "with its respawn")
	T.eq(#R.ReplyPlan("push", "queue", "forced", nil, { now = 2840 }), 0, "no queued list: no line")
	T.eq(#R.ReplyPlan("push", "queue", "x", nil, { queued = { { id = 1, why = "not-asked" } } }), 0, "no line for it")
	-- Lines in every language; they count in the record and a forced ping drops them (Rules.IsRefusalKey).
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	T.eq(Lines.Get("en", "queued-fight", "Enigma"), "Wait a sec, after this fight", "what the player reads")
	T.eq(Lines.Get("en", "queued-channel", "Enigma"), "Wait a sec, after this TP")
	T.eq(Lines.Get("en", "dead", "Enigma", 20), "Dead, back in 20s")
	for _, key in ipairs({ "queued-fight", "queued-channel", "too-far", "noted" }) do
		T.ok(R.IsRefusalKey(key), key .. ": a reason line")
		for _, locale in ipairs({ "zh", "ru", "ja", "id" }) do
			T.ok(Lines[locale][key] ~= nil, locale .. " has " .. key)
		end
	end
	-- The 47:15 pings replayed (ids 40-42): a move order the bots take (On my way at once), Bloodseeker queued for his
	-- fight a second later, then the repeat of that ping: one burst, one line.
	local sim = ReplySim(R)
	T.eq(sim.ping(2834.2, "go", "agree", { ack = { id = 2, key = "on-my-way" } }), "on-my-way", "the first ping")
	local key, quiet = sim.ping(2835.2, "queue", "agree", { kind = "fog", queued = fighting })
	T.eq(key, "none", "the next ping of the burst")
	T.eq(quiet, "burst", "why: the burst spoke")
	T.eq(sim.ping(2836.4, "go", "forced", { kind = "fog", ack = { id = 3, key = "on-my-way" } }), "none", "its repeat")
	T.eq(#sim.lines, 1, "one line")
end)

-- Live game 6ef1f7d, 49:02 (t=2942): a push ping on their bottom barracks, verdict=refuse why=nobody-free
-- reply=quiet-far: the nearest bot (Necrophos, far:11927, farming with nothing it could name) said nothing while
-- Undying and the others defended top. Maintainer, 2026-12-28: "yes please respond any ping".
T.test("human orders: a refused ping always gets one line (live game 6ef1f7d, 49:02)", function()
	local R = rules()
	local necro = { id = 1, key = nil }
	local undying = { id = 2, key = "busy-defend", lane = "top" }
	local puck = { id = 3, key = "busy" }
	T.eq(R.PickRefuser({ necro, puck, undying }).id, 2, "the nearest bot with a reason it can name: Undying")
	T.eq(R.PickRefuser({ necro, puck, undying }).key, "busy-defend", "Defending top")
	T.eq(R.PickRefuser({ undying, necro }).id, 2, "the nearest says its own")
	T.eq(R.PickRefuser({ puck, undying }).key, "busy-defend", "a named reason before a near bot's Can't now")
	T.eq(R.PickRefuser({ puck, necro }).key, "busy", "nobody names one: the near bot's Can't now")
	local far = R.PickRefuser({ necro, puck })
	T.eq(far.id, 1, "nobody names a reason: the nearest")
	T.eq(far.key, "too-far", "Too far")
	T.eq(R.PickRefuser({}), nil, "no bot")
	local plan = R.ReplyPlan("push", "refuse", "nobody-free", R.PickRefuser({ necro, undying }), { now = 2942 })
	T.eq(plan[1].key, "busy-defend", "planned")
	T.eq(plan[1].lane, "top", "with its lane")
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	T.eq(Lines.Get("en", "too-far", "Enigma"), "Too far")
	-- An X-ping that moves nobody, with no defender near: the nearest bot says "Noted".
	local reply, why = R.DangerReply({ moved = {}, pending = 0, defenders = {}, nearest = { id = 4, dist = 900 } })
	T.eq(reply ~= nil and reply.key, "noted", "Noted")
	T.eq(reply.id, 4, "the nearest bot")
	T.eq(why, "noted")
	T.eq(Lines.Get("en", "noted", "Enigma"), "Noted")
	reply, why = R.DangerReply({ moved = {}, pending = 0, defenders = {}, nearest = { id = 4 }, burstReplied = true })
	T.eq(reply, nil, "its burst spoke already")
	T.eq(why, "burst")
end)

-- Live game 6ef1f7d, 56:33-56:36 (t=3393-3396): four pings near their bottom T2 / T3 and the outpost were refused with
-- reply=quiet-far. The nearest bot, Necrophos (`far:7007:farm`), farmed below the order's desire, so Rules.IsBusy did
-- not count it as busy; Puck (far, losing a fight) and Bloodseeker (far, retreating) were farther. Now the words name
-- the active mode: Necrophos says "Farming". Who goes is still decided by the state.
T.test("human orders: a far bot names its active mode when nobody goes (live game 6ef1f7d, 56:33)", function()
	local R = rules()
	T.eq(R.RefuserKey("ok", "far", "farm"), "busy-farm", "far, farming below the order: Farming")
	T.eq(R.RefuserKey("ok", "far", "team-roam"), "busy-gank", "team roam: Ganking")
	T.eq(R.RefuserKey("ok", "far", "push-mid"), "busy-push", "a push: Pushing <lane>")
	T.eq(R.RefuserKey("ok", "far", "something-new"), nil, "a mode with no line: nothing, as before")
	T.eq(R.RefuserKey("ok", "far", nil), nil, "no mode: nothing, as before")
	T.eq(R.RefuserKey("retreat", "far", "farm"), "retreat", "its state comes first")
	T.eq(R.RefuserKey("losing", "far", "farm"), "busy-fight", "a fight comes first")
	T.eq(R.RefuserKey("busy:defend-top", "far", "farm"), "busy-defend", "its busy state comes first")
	local refusers = {
		{ id = 1, key = R.RefuserKey("ok", "far", "farm") },
		{ id = 2, key = R.RefuserKey("losing", "far", nil) },
		{ id = 3, key = R.RefuserKey("retreat", "far", nil) },
	}
	local refuser = R.PickRefuser(refusers)
	T.eq(refuser.id, 1, "the nearest, Necrophos")
	T.eq(refuser.key, "busy-farm", "Farming")
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	T.eq(Lines.Get("en", refuser.key, "Enigma"), "Farming", "what the player reads")
	local plan = R.ReplyPlan("push", "refuse", "nobody-free", refuser, { now = 3393 })
	T.eq(plan[1] ~= nil and plan[1].key, "busy-farm", "said")
end)

-- Live game 6ef1f7d, 51:43-51:56 (t=3103-3116): ten pings in 13 s near the bottom barracks during a fight at mid (ids
-- 55-64: move and fog, ask then force near and force all). Each order was replaced by the next within 1-2 s, before any
-- bot's first obey, so nobody said a word. Now the first ping says its line on its order tick, and the burst says no
-- more until a ping comes more than 5 s after that line (the maintainer's rule): three lines for the ten pings.
T.test("human orders: a burst of ten pings says one line, at its first ping (live game 6ef1f7d, 51:43)", function()
	local R = rules()
	local sim = ReplySim(R)
	local pings = {
		{ 3102.6, "queue", "agree", { queued = { { id = 2, why = "in-fight" } } } },
		{ 3103.7, "go", "forced", { ack = { id = 3, key = "on-my-way" } } },
		{ 3105.1, "go", "agree", { kind = "fog", ack = { id = 2, key = "on-my-way" } } },
		{ 3106.2, "go", "forced", { kind = "fog", ack = { id = 3, key = "on-my-way" } } },
		{ 3108.2, "queue", "agree", { kind = "fog", queued = { { id = 3, why = "in-fight" } } } },
		{ 3109.2, "queue", "agree", { queued = { { id = 3, why = "in-fight" } } } },
		{ 3110.8, "go", "forced", { ack = { id = 2, key = "on-my-way" } } },
		{ 3113.4, "go", "forced", { ack = { id = 4, key = "on-my-way" } } },
		{ 3114.6, "go", "forced", { ack = { id = 3, key = "on-my-way" } } },
		{ 3115.8, "go", "forced", { ack = { id = 4, key = "on-my-way" } } },
	}
	local said = {}
	for i, ping in ipairs(pings) do
		said[i] = sim.ping(ping[1], ping[2], ping[3], ping[4])
	end
	T.eq(said[1], "queued-fight", "the first ping: Wait a sec, after this fight, at once")
	T.eq(said[5], "queued-fight", "3108.2: 5.6 s after that line, a new one")
	T.eq(said[8], "on-my-way", "3113.4: 5.2 s after it, the forced order's line")
	for _, i in ipairs({ 2, 3, 4, 6, 7, 9, 10 }) do
		T.eq(said[i], "none", "ping " .. i .. ": within 5 s of the burst's line")
	end
	T.eq(#sim.lines, 3, "three lines for ten pings")
	-- A ping more than 5 s after the last one starts a new burst.
	T.eq(sim.ping(3121, "go", "agree", { ack = { id = 2, key = "pushing" } }), "pushing", "a new burst")
	T.eq(R.PingBurst({ lastPingAt = 100, replied = true }, 105).replied, true, "5 s: the same burst")
	T.eq(R.PingBurst({ lastPingAt = 100, replied = true }, 105.1).replied, false, "more than 5 s: a new one")
	T.eq(R.PingBurst(nil, 100).replied, false, "the first ping")
end)

-- Review of the burst rule (2026-12-28): the gap slid on the previous ping, so a human pinging every 4 s got one line
-- for the whole run. The maintainer's rule: a new ping more than 5 s after the last line always gets one.
T.test("human orders: pings every 4 s get a line every few pings, not one for the run", function()
	local R = rules()
	local sim = ReplySim(R)
	local said = {}
	for t = 0, 20, 4 do
		said[#said + 1] = sim.ping(1000 + t, "go", "agree", { ack = { id = 2, key = "on-my-way" } })
	end
	T.eq(said[1], "on-my-way", "0 s: the first ping")
	T.eq(said[2], "none", "4 s: within 5 s of the line")
	T.eq(said[3], "on-my-way", "8 s: more than 5 s after the line")
	T.eq(said[4], "none", "12 s: 4 s after it")
	T.eq(said[5], "on-my-way", "16 s: more than 5 s after it")
	T.eq(said[6], "none", "20 s: 4 s after it")
	T.eq(#sim.lines, 3, "three lines for six pings")
	-- A reason held 3 s (said at +3): the next line comes more than 5 s after it is said, not after the ping.
	sim = ReplySim(R)
	T.eq(sim.ping(2000, "refuse", "too-early", { kind = "push" }), "too-early", "said at 2003")
	T.eq(sim.ping(2004, "refuse", "too-early", { kind = "push" }), "none", "1 s after it is said")
	T.eq(sim.ping(2008, "refuse", "too-early", { kind = "push" }), "none", "5 s after it: not more than 5")
	T.eq(sim.ping(2012, "refuse", "too-early", { kind = "push" }), "too-early", "9 s after it: a new line")
	-- A burst whose line was dropped before it was said (a forced repeat) is open again.
	local burst = R.PingBurst(nil, 3000)
	R.BurstSaid(burst, 3003)
	burst.replied, burst.saidAt = false, nil
	T.eq(R.PingBurst(burst, 3001), burst, "the same burst")
	T.eq(burst.replied, false, "open for the forced order's line")
end)

-- Maintainer, game 077: "instead of generic 'on my way', change to 'pushing bot', 'on my way' (when checking fog),
-- 'attacking medusa'".
T.test("human orders: each order kind has its own reply line", function()
	local R = rules()
	T.eq(R.AckKey("push", "bot", false), "pushing", "push")
	T.eq(R.AckKey("defend", "mid", false), "defending", "defend")
	T.eq(R.AckKey("push", nil, false), "on-my-way", "push without a lane")
	T.eq(R.AckKey("push", "bot", false, true), "pushing-lane", "a far building read as its lane (game 256)")
	T.ok(R.ACK_KEYS["pushing-lane"] and not R.IsRefusalKey("pushing-lane"), "the lane push line is an ack")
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
	-- Game 256 (maintainer, 2026-12-26): a ping on a far T2+ building is the push of its lane, not a refusal.
	T.eq(R.Check("push", "ask", facts), "go", "T2 without our creeps: goes")
	T.eq(select(2, R.Check("push", "ask", facts)), "lane-push", "T2 without our creeps: a lane push")
	T.eq(R.IsLanePush("push", "ask", facts), true, "a lane push")
	T.eq(R.IsLanePush("push", "force-near", facts), false, "a repeated ping: unchanged")
	T.eq(select(2, R.Check("push", "force-all", facts)), "forced", "a chat command: unchanged")
	facts.tier = 3
	T.eq(select(2, R.Check("push", "ask", facts)), "lane-push", "a far barracks: a lane push")
	facts.ourCreepsNear = true
	T.eq(select(2, R.Check("push", "ask", facts)), "agree", "our creeps at the barracks: a push on it")
	T.eq(R.IsLanePush("push", "ask", facts), false, "our creeps there: not a lane push")
	facts.tier, facts.ourCreepsNear = 1, false
	T.eq(R.IsLanePush("push", "ask", facts), false, "a T1 without our creeps: a push on it, as before")
	T.eq(R.IsLanePush("defend", "ask", { tier = 2 }), false, "only a push")
	facts.tier = 2
	facts.now = 200
	T.eq(select(2, R.Check("push", "ask", facts)), "too-early", "the other checks still come first")
	facts.now = 900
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
	T.eq(R.BusyKey("busy:ally-defend"), "busy-ally", "defending an ally: its own line, no lane")
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	-- Every busy mode name human_orders.lua gives (BUSY_MODE_NAMES) has its own line in every language.
	local busyLines = {
		roshan = "Going Roshan",
		farm = "Farming",
		laning = "Laning",
		rune = "Getting the rune",
		ward = "Placing a ward",
		item = "Picking up an item",
		outpost = "Roaming",
		["team-roam"] = "Ganking",
		roam = "Roaming",
		["ally-defend"] = "Helping an ally",
		shop = "Shopping",
		assemble = "Grouping up",
		tormentor = "Going Tormentor",
	}
	for mode, line in pairs(busyLines) do
		local key = R.BusyKey("busy:" .. mode)
		T.ok(key ~= "busy", mode .. " has its own key")
		T.eq(Lines.Get("en", key, "Leshrac"), line, mode .. " line")
		T.ok(R.IsRefusalKey(key), mode .. " line is a reason")
		for _, locale in ipairs({ "zh", "ru", "ja", "id" }) do
			T.ok(Lines[locale][key] ~= nil, locale .. " has " .. key)
		end
	end
	T.eq(Lines.Get("en", R.BusyKey("fight"), "Leshrac"), "Fighting", "a fight")
	T.eq(Lines.Get("en", R.BusyKey("busy:defend-bot"), "Leshrac", nil, { lane = "bot" }), "Defending bot", "defend")
	T.eq(Lines.Get("en", "busy", "Leshrac"), "Can't now", "no mode: can't now")
	T.eq(Lines.Get("en", "busy-roshan", "Leshrac"), "Going Roshan", "busy with Roshan")
	T.eq(Lines.Get("en", "busy-push", "Leshrac", nil, { lane = "top" }), "Pushing top", "busy pushing top")
	T.eq(Lines.Get("en", "pushing-lane", "Leshrac", nil, { lane = "bot" }), "Pushing bot lane", "a lane push")
	for _, locale in ipairs({ "en", "zh", "ru", "ja", "id" }) do
		T.ok(Lines[locale]["pushing-lane"] ~= nil, locale .. " has the lane push line")
	end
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
	reply, why = R.DangerReply({
		moved = {},
		pending = 0,
		defenders = defenders,
		now = 900,
		lastRefusalAt = { ["busy-defend"] = 890, ["on-my-way"] = 897 },
	})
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
	-- Another X-ping 3 s later: the same ping burst, which has its line (Rules.PingBurst).
	T.stub.time = 903
	local second = Orders.Start("danger", "ping", human, loc, {}, bots[1], "ask", 1, nil)
	T.eq(second.reply, "none", "no second busy line in the burst")
	T.eq(#Orders.state.replies, 1, "only the first one queued")
end)

-- Game 252, t=855: the human on Dire pinged Techies 690 from the bottom T1. Lion was free, Earthshaker and Life Stealer
-- defended that tower and counted as busy: `verdict=refuse why=outnumbered` with four enemies there. Maintainer,
-- 2026-12-25: "yes answer the ping. jus tmake sure it would not mess their action".
T.test("human orders: a tower's defenders answer a single ping on an enemy there (game 252 t=855)", function()
	local R = rules()
	local cands = {
		{ id = 1, dist = 1903, state = "ok", hp = 0.9 },
		{ id = 2, dist = 2014, state = "busy:defend-bot", hp = 0.9, defendLane = "bot" },
		{ id = 3, dist = 2114, state = "busy:defend-bot", hp = 0.9, defendLane = "bot" },
		{ id = 4, dist = math.huge, state = "dead", hp = 0 },
	}
	local function ask(kind, defended)
		local obey, queue, _, decisions =
			R.PickResponders(kind, cands, 4, { now = 855, tier = "ask", defended = defended })
		local facts = { available = R.Available(decisions), enemiesNear = 4, humanNear = true }
		return #obey, #queue, (R.Check(kind, "ask", facts))
	end
	local going, _, verdict = ask("gank", { bot = true })
	T.eq(going, 3, "Lion and the two defenders")
	T.eq(verdict, "go", "three bots and the human against four")
	going, _, verdict = ask("gank", nil)
	T.eq(going, 1, "away from our towers the defenders stay, as before")
	T.eq(verdict, "refuse", "one bot and the human against four")
	T.eq((ask("gank", { mid = true })), 1, "an enemy at another lane's tower: they stay at theirs")
	T.eq((ask("fog", { bot = true })), 1, "a scout into the fog does not take a defender")
	-- What the defenders are doing comes first: hurt, retreating and base-holding ones stay out, a fighting one waits.
	cands[2].state, cands[3].state = "retreat", "low-hp"
	T.eq((ask("gank", { bot = true })), 1, "retreating, low")
	cands[2].state, cands[3].state = "base", "fight"
	local obeying, waiting = ask("gank", { bot = true })
	T.eq(obeying, 1, "holding the base")
	T.eq(waiting, 1, "in a fight: after it")
	-- The order takes the defend mode's place at its own level, and that mode stays under it. Not in a last stand.
	T.near(R.DefenderDesire(0.75, 0.6), 0.75)
	T.near(R.DefenderDesire(0.55, 0.7), 0.7, 1e-6, "a hurt bot's request fades, the defence does not")
	T.near(R.DefenderDesire(0.75, 0.97), 0.89)
	T.near(R.DefenderDesire(0.75, nil), 0.75, 1e-6, "not read yet")
	T.near(R.DefenderCap(0.75), 0.35)
	T.near(R.DefenderCap(0.2), 0.2)
	T.near(R.DefenderCap(0.965), 0.965, 1e-6, "the base's last stand is not held down")
end)

T.test("human orders: a defender on a single ping defends again once the enemy left its tower", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 900 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	local towerLoc = Vector(4859, -6380, 0)
	local tower = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_bot",
		team = GetTeam(),
		loc = towerLoc,
		hero = false,
	})
	local originalList = GetUnitList
	_G.GetUnitList = function(listType)
		return listType == UNIT_LIST_ALLIED_BUILDINGS and { tower } or originalList(listType)
	end
	local bot = GetTeamMember(1)
	bot._loc = Vector(4300, -6380, 0)
	human._loc = Vector(4500, -6200, 0)
	bot.GetActiveMode = function()
		return BOT_MODE_DEFEND_TOWER_BOT
	end
	bot.GetActiveModeDesire = function()
		return 0.83
	end
	local enemies = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	local enemy = enemies[1]
	enemy._loc = Vector(6400, -6300, 0)
	local order, verdict = Orders.Start(
		"gank",
		"ping",
		human,
		enemy:GetLocation(),
		{ target = enemy, targetId = enemy:GetPlayerID() },
		bot,
		"ask",
		1,
		nil
	)
	T.eq(verdict, "go")
	local entry = order.bots[bot:GetPlayerID()]
	T.ok(entry ~= nil, "the defender is on it")
	T.eq(entry.defendLane, "bot")
	T.near(Orders.DefenderDesire(bot, LANE_BOT, 0.75), 0.75, 1e-6, "the assemble mode has not asked yet")
	T.near(Orders.AssembleDesire(bot), 0.75, 1e-6)
	T.near(Orders.DefenderDesire(bot, LANE_BOT, 0.86), 0.35, 1e-6, "its defend mode steps back")
	T.near(Orders.AssembleDesire(bot), 0.86, 1e-6, "and the order reads what that mode read")
	T.near(Orders.DefenderDesire(bot, LANE_MID, 0.7), 0.7, 1e-6, "another lane's defence is untouched")
	T.near(Orders.DefenderDesire(bot, LANE_BOT, 0.965), 0.965, 1e-6, "a last stand is untouched")
	-- The defend mode as the engine asks it: the last step holds it down too.
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	Orders.AssembleDesire(bot)
	entry.defendDesire = nil
	local read = Defend.GetDefendDesire(bot, LANE_BOT)
	T.ok(entry.defendDesire ~= nil, "its last step asks the order")
	T.near(read, Orders.Rules.DefenderCap(entry.defendDesire), 1e-6, "Defend.GetDefendDesire on the order")
	Orders.AssembleThink(bot)
	-- A second single ping on him while the bot is on its way (it is in the assemble mode now): still the defender's order.
	bot.GetActiveMode = function()
		return BOT_MODE_ASSEMBLE
	end
	order = Orders.Start(
		"gank",
		"ping",
		human,
		enemy:GetLocation(),
		{ target = enemy, targetId = enemy:GetPlayerID() },
		bot,
		"ask",
		1,
		nil
	)
	entry = order.bots[bot:GetPlayerID()]
	T.eq(entry.defendLane, "bot", "kept over a new ping")
	T.ok(Orders.AssembleDesire(bot) ~= nil, "on it")
	-- He walks off: 3041 from the tower.
	enemy._loc = Vector(7900, -6380, 0)
	T.eq(Orders.AssembleDesire(bot), nil, "not after him")
	T.eq(entry.state, "done")
	T.near(Orders.DefenderDesire(bot, LANE_BOT, 0.75), 0.75, 1e-6, "it defends again")
	local left = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "done id=" .. order.id .. " kind=gank why=left-tower", 1, true) then
			left = left + 1
		end
	end
	T.eq(left, 1, "[SHy-PING] done ... why=left-tower")
	_G.GetUnitList = originalList
end)

-- Game 253, 13:16 (t=796): the human pinged Phantom Lancer at Dire's mid tower, four enemies there. Life Stealer (1370
-- away), Silencer (2663) and Earthshaker (2869) were picked (`verdict=go why=agree`), all three left in the same second
-- (`done why=outnumbered`: nobody else within 1600 of any of them), and nobody answered the human.
local function LostOrder(options)
	T.stub.reset({ hero = "npc_dota_hero_life_stealer", time = 796 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	if options.refusalAt ~= nil then
		Orders.state.refusalAt = options.refusalAt
	end
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	human._loc = Vector(-9000, 9000, 0)
	-- Each bot at its distance from the target, on its own side of it: no two within 1600 of each other.
	local places = { Vector(-1370, 0, 0), Vector(0, 2663, 0), Vector(0, -2869, 0), Vector(4817, 0, 0) }
	for slot = 1, 4 do
		GetTeamMember(slot)._loc = places[slot]
	end
	local enemies = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	for i = 1, 5 do
		enemies[i]._loc = i <= options.enemies and Vector(i * 10, 0, 0) or Vector(9000, 9000, 0)
	end
	local order, verdict = Orders.Start(
		"gank",
		"ping",
		human,
		enemies[1]:GetLocation(),
		{ target = enemies[1], targetId = enemies[1]:GetPlayerID() },
		GetTeamMember(1),
		"ask",
		1,
		nil
	)
	return Orders, order, verdict
end

T.test("human orders: a request that every bot leaves at once is answered (game 253 t=796)", function()
	local Orders, order, verdict = LostOrder({ enemies = 3 })
	T.eq(verdict, "go", "three bots could come")
	-- The first bot that goes says it on the order tick (maintainer, 2026-12-28: "yes please respond any ping"); it
	-- is said here, so the reason below is the only line in the queue.
	T.eq(#Orders.state.replies, 1, "the first bot that goes says it at once")
	T.eq(Orders.state.replies[1].key, "attacking", "Attacking <hero>")
	table.remove(Orders.state.replies, 1)
	for slot = 1, 3 do
		T.ok(order.bots[GetTeamMember(slot):GetPlayerID()] ~= nil, "slot " .. slot .. " was picked")
		T.eq(Orders.AssembleDesire(GetTeamMember(slot)), nil, "slot " .. slot .. " alone against three")
	end
	T.eq(Orders.state.order, nil, "nobody is on it any more")
	T.eq(Printed("order-lost id=" .. order.id .. " kind=gank tier=ask reply=outnumbered"), 1, "one order-lost line")
	T.eq(#Orders.state.replies, 1, "one bot answers")
	T.eq(Orders.state.replies[1].key, "outnumbered")
	-- Said after the time a repeated ping has (that one forces the order), not before.
	local speaker = nil
	for slot = 1, 3 do
		if GetTeamMember(slot):GetPlayerID() == Orders.state.replies[1].speakerId then
			speaker = GetTeamMember(slot)
		end
	end
	T.stub.time = 798
	Orders.Tick(speaker)
	T.eq(Printed("reply=outnumbered for=") + Printed("said id=" .. order.id), 0, "not within 3 s of the ping")
	T.stub.time = 799.2
	Orders.Tick(speaker)
	T.eq(Printed("said id=" .. order.id .. " kind=gank reply=outnumbered"), 1, "said once")
	-- Another one within the team's 30 s: only logged.
	T.stub.time = 805
	local second = Orders.Start("gank", "ping", GetTeamMember(5), order.loc, {
		target = order.target,
		targetId = order.targetId,
	}, GetTeamMember(1), "ask", 1, nil)
	for slot = 1, 3 do
		Orders.AssembleDesire(GetTeamMember(slot))
	end
	T.eq(Printed("order-lost id=" .. second.id .. " kind=gank tier=ask reply=none"), 1, "the refusal limit")
	T.eq(#Orders.state.replies, 1, "only the second order's Attacking line")
	T.eq(Orders.state.replies[1].key, "attacking")
end)

-- Live game 6ef1f7d, 26:26: another reason said 7 s before does not keep a lost order's reply quiet, and the team's
-- record (QueueReply) keeps both times.
T.test("human orders: the refusal limit is per reason in the live module (live game 6ef1f7d)", function()
	local Orders, order = LostOrder({ enemies = 3, refusalAt = { ["too-weak-tormentor"] = 789 } })
	for slot = 1, 3 do
		Orders.AssembleDesire(GetTeamMember(slot))
	end
	T.eq(Printed("order-lost id=" .. order.id .. " kind=gank tier=ask reply=outnumbered"), 1, "answered")
	T.eq(#Orders.state.replies, 2, "the Attacking line at the order, then the reason")
	T.eq(Orders.state.replies[2].key, "outnumbered")
	T.eq(Orders.state.refusalAt["too-weak-tormentor"], 789, "the other reason's time kept")
	T.eq(Orders.state.refusalAt.outnumbered, 799, "this reason's time: when it is said, 3 s after the ping")
	T.eq(Orders.state.refusalAt.attacking, 796, "the Attacking line: at once")
end)

-- Live game 6ef1f7d, 51:43-51:56: ten pings in 13 s, each order replaced by the next before any bot's first obey; no
-- line was said. In the module: the first order says its line on its order tick, the next nine say nothing and print
-- quiet=burst on their order line.
T.test("human orders: ten pings replaced one after another say one line (live game 6ef1f7d, 51:43)", function()
	local Orders, order = LostOrder({ enemies = 2 })
	T.eq(#Orders.state.replies, 1, "the first ping's line")
	T.eq(Orders.state.replies[1].orderId, order.id, "for the first order")
	-- Nine more pings within 5 s of the first line (every 0.5 s): one line for the run.
	local times = { 796.5, 797, 797.5, 798, 798.5, 799, 799.5, 800, 800.5 }
	for i, time in ipairs(times) do
		T.stub.time = time
		local via, tier, count = "ping", "ask", 1
		if i % 2 == 1 then
			via, tier, count = "insist", i > 5 and "force-all" or "force-near", 2
		end
		Orders.Start("gank", via, GetTeamMember(5), order.loc, {
			target = order.target,
			targetId = order.targetId,
		}, GetTeamMember(1), tier, count, nil)
	end
	T.eq(#Orders.state.replies, 1, "still one line")
	T.eq(Printed("quiet=burst"), #times, "every later order line says why it is quiet")
	-- More than 5 s after the last ping: a new burst, its own line.
	T.stub.time = 815
	Orders.Start("gank", "ping", GetTeamMember(5), order.loc, {
		target = order.target,
		targetId = order.targetId,
	}, GetTeamMember(1), "ask", 1, nil)
	T.eq(#Orders.state.replies, 2, "a new burst speaks")
end)

T.test("human orders: a request that a bot started on is not answered as lost", function()
	-- Two enemies: a lone bot goes (one more than it has there is allowed).
	local Orders, order = LostOrder({ enemies = 2 })
	local bot = GetTeamMember(1)
	T.near(Orders.AssembleDesire(bot), 0.75, 1e-6, "on its way")
	Orders.AssembleThink(bot)
	T.eq(order.obeyed, true)
	-- Three more of them come: everybody leaves. The bot said "Attacking ..." before, so no reason follows.
	for _, enemy in ipairs(GetUnitList(UNIT_LIST_ENEMY_HEROES)) do
		enemy._loc = Vector(50, 0, 0)
	end
	for slot = 1, 3 do
		Orders.AssembleDesire(GetTeamMember(slot))
	end
	T.eq(Orders.state.order, nil, "over")
	T.eq(Printed("order-lost"), 0)
end)

T.test("human orders: what a bot says when everybody left an order", function()
	local R = rules()
	local function key(left)
		local reply = R.LostReply(left)
		return reply ~= nil and reply.key or nil, reply ~= nil and reply.id or nil
	end
	-- Life Stealer's own retreat (healthy, a second after 13:16) is not the reason that tells the human most.
	local said, id = key({ { id = 1, why = "retreat", hp = 1 }, { id = 2, why = "outnumbered", hp = 0.9 } })
	T.eq(said, "outnumbered")
	T.eq(id, 2, "said by the bot that had that reason")
	T.eq(key({ { id = 1, why = "retreat", hp = 0.8 }, { id = 2, why = "tower-dive", hp = 1 } }), "tower-dive")
	T.eq(key({ { id = 1, why = "retreat", hp = 0.9 } }), "busy", 'a healthy bot does not say "Low HP"')
	T.eq(key({ { id = 1, why = "retreat", hp = 0.3 } }), "retreat", "Low HP")
	T.eq(key({ { id = 1, why = "low-hp", hp = 0.2 } }), "low-hp")
	T.eq(key({ { id = 1, why = "dead", hp = 0 } }), "busy")
	for _, why in ipairs({ "nothing-there", "arrived", "left-tower", "human-dead" }) do
		T.eq(key({ { id = 1, why = why, hp = 1 } }), nil, why .. ": nothing kept them from it")
	end
	T.eq(key({}), nil)
	T.eq(key(nil), nil)
	-- Every key it can give is a reason (the team's 30 s limit and the insist drop apply) with a line of its own.
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	for _, reason in ipairs({ "outnumbered", "tower-dive", "low-hp", "retreat", "busy" }) do
		T.ok(R.IsRefusalKey(reason), reason .. " is a reason")
		T.ok(Lines.en[reason] ~= nil, reason .. " has a line")
	end
end)

-- 29 single pings on a jungle camp in 45 games: none cleared it, 22 ended as `why=retreat`, mostly within a second.
-- Fu.IsRetreating counts a farm mode above 0.7, and the order itself puts the bot there (0.75, read as 0.825).
T.test("human orders: a single camp ping survives the bot's own farm mode", function()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 900 })
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	local bot = GetTeamMember(1)
	local mode, desire = BOT_MODE_LANING, 0.4
	bot.GetActiveMode = function()
		return mode
	end
	bot.GetActiveModeDesire = function()
		return desire
	end
	local loc = bot:GetLocation() + Vector(1500, 0, 0)
	for slot = 2, 4 do
		GetTeamMember(slot)._loc = loc + Vector(6000, 0, 0)
	end
	local camp = { idx = 1, type = "medium", location = loc }
	local order, verdict = Orders.Start("farm", "ping", human, loc, { camp = camp }, bot, "ask", 1, nil)
	T.eq(verdict, "go")
	local entry = order.bots[bot:GetPlayerID()]
	T.ok(entry ~= nil, "the nearest bot is sent")
	local target, wish = Orders.FarmCamp(bot)
	T.ok(target ~= nil, "it has a camp")
	T.near(wish, 0.75, 1e-6)
	-- The engine then reads the farm mode 10% above what it returned.
	mode, desire = BOT_MODE_FARM, 0.825
	T.eq(Fu.IsRetreating(bot), true, "what ended the order")
	T.ok(Orders.FarmCamp(bot) ~= nil, "still on it")
	T.eq(entry.state, "obey")
	T.eq(order.obeyed, true)
	T.eq(Printed("done id=" .. order.id), 0)
	-- What makes a farming bot run still ends it: a Rupture that hurts it.
	local ruptured = false
	bot.HasModifier = function(_, name)
		return ruptured and name == "modifier_bloodseeker_rupture"
	end
	bot.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	T.ok(Orders.FarmCamp(bot) ~= nil, "a hit alone does not end it, as before")
	ruptured = true
	T.eq(Orders.FarmCamp(bot), nil)
	T.eq(Printed("done id=" .. order.id .. " kind=farm why=retreat"), 1)
	-- And so does the retreat mode.
	ruptured, mode, desire = false, BOT_MODE_LANING, 0.4
	order = Orders.Start("farm", "ping", human, loc, { camp = camp }, bot, "ask", 1, nil)
	T.ok(Orders.FarmCamp(bot) ~= nil)
	bot.DistanceFromFountain = function()
		return 5000
	end
	mode, desire = BOT_MODE_RETREAT, 0.8
	T.eq(Orders.FarmCamp(bot), nil)
	T.eq(Printed("done id=" .. order.id .. " kind=farm why=retreat"), 1)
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

-- Four Radiant bots at Roshan's pit (before 15:00 the Radiant-side one at -2984,2349, the pit of game 251) and a human
-- (Lion) whose pings the test makes: ping(x, y, normal) is read by Juggernaut's order tick at once. `world` fills the
-- unit lists: neutrals, enemyBuildings and camps (the neutral spawners).
local function AtThePit(time)
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = time })
	local world = { neutrals = {}, enemyBuildings = {}, camps = {} }
	local listAll = GetUnitList
	_G.GetUnitList = function(listType)
		if listType == UNIT_LIST_NEUTRAL_CREEPS then
			return world.neutrals
		elseif listType == UNIT_LIST_ENEMY_BUILDINGS then
			return world.enemyBuildings
		end
		return listAll(listType)
	end
	_G.GetNeutralSpawners = function()
		return world.camps
	end
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	local bots = {}
	for slot = 1, 4 do
		bots[slot] = GetTeamMember(slot)
		bots[slot]._loc = Vector(-2900 + slot * 50, 2200, 0)
	end
	local last = { time = -100, location = Vector(0, 0, 0), normal_ping = true }
	human.GetMostRecentPing = function()
		return last
	end
	local function ping(x, y, normal)
		last = { time = GameTime(), location = Vector(x, y, 0), normal_ping = normal }
		Orders.Tick(bots[1])
	end
	return Orders, ping, world, human, bots
end

local function NewRoshan(x, y)
	return T.stub.newUnit({ name = "npc_dota_roshan", team = TEAM_NEUTRAL, loc = Vector(x, y, 0), hero = false })
end

T.test("human orders: an X-ping at the pit ends the Roshan order and keeps the team off him for 60 s", function()
	local Orders, ping, _, _, bots = AtThePit(800)
	ping(-2984, 2349, true)
	T.eq(Orders.state.order.kind, "rosh", "a normal ping on the pit: a Roshan order")
	T.eq(Orders.RoshCalled(bots[1]), "ping", "the Roshan mode follows it")
	T.eq(Orders.RoshCalledOff(), false, "nothing is called off")
	T.eq(Printed("x-ping kind="), 0, "a normal ping prints no x-ping line")
	-- The X-ping of game 251, t=3249.
	T.stub.time = 806
	ping(-2482, 2662, false)
	T.eq(Printed("lion x-ping kind=danger roshDist=- roshSeen=no pitDist=592 building=- buildingDist=- "), 1, "x-ping")
	T.ok(Orders.state.danger ~= nil, "the bots near it back off")
	T.eq(Orders.state.order, nil, "the Roshan order is over")
	T.eq(Printed("kind=rosh why=danger-ping"), 4, "for each of its four bots")
	T.eq(Orders.RoshCalled(bots[1]), false, "no Roshan call any more")
	T.eq(Orders.RoshCalledOff(), true, "Roshan is called off")
	T.eq(Printed("juggernaut rosh-off secs=60 by=lion id="), 1, "logged")
	-- The back-off lasts 6 s, the call-off 60 s.
	T.stub.time = 865
	Orders.Tick(bots[2])
	T.eq(Orders.state.danger, nil, "the back-off is over")
	T.eq(Orders.RoshCalledOff(), true, "59 s later: still off")
	T.eq(Printed("rosh-off-end"), 0, "not over yet")
	T.stub.time = 866
	T.eq(Orders.RoshCalledOff(), false, "60 s later: over")
	Orders.Tick(bots[2])
	T.eq(Printed("lina rosh-off-end why=timeout by=lion held=60"), 1, "the end is logged")
	T.stub.time = 867
	Orders.Tick(bots[2])
	T.eq(Printed("rosh-off-end"), 1, "once")
end)

-- Game 253, t=1387: four bots answered "busy pushing" to a Roshan ping and in the same second called Roshan
-- why=team-call, because the human's own hero read the Roshan mode.
T.test("human orders: a refused Roshan ping does not start the bots' own Roshan call", function()
	local _, _, _, human, bots = AtThePit(1387)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.IsRoshanAlive = function()
		return true
	end
	Fu.HasEnoughDPSForRoshan = Fu.IsRoshanAlive
	Fu.GetNumOfAliveHeroes = function(isEnemy)
		return isEnemy and 2 or 5
	end
	local ok, err = T.stub.load("mode_roshan_generic")
	T.ok(ok, tostring(err))
	local function why()
		T.stub.time = T.stub.time + 2
		GetDesire()
		return bots[1]._roshWhy
	end
	local mode = BOT_MODE_ROSHAN
	local function rosh()
		return mode
	end
	human.GetActiveMode = rosh
	T.ok(why() ~= "team-call", "the human's hero reads the Roshan mode: " .. tostring(why()))
	bots[2].GetActiveMode = rosh
	T.eq(why(), "team-call", "a bot in it: the rest joins")
	mode = 0
	T.ok(why() ~= "team-call", "nobody in it")
	-- He started Roshan himself, without a ping.
	local roshan = NewRoshan(-2950, 2300)
	Fu.Utils.GameStates.roshHandle = roshan
	T.ok(why() ~= "team-call", "Roshan is seen, nobody hits him")
	human.GetAttackTarget = function()
		return roshan
	end
	T.eq(why(), "team-call", "the human hits him: the rest joins")
end)

-- Live game 86ce16f, 20:03-20:13: four Roshan pings, each forced order refused again for the same reason, and each
-- dropped the line before it; the human read nothing until he stopped pinging.
T.test("human orders: repeated pings refused for the same reason keep the first line (game 86ce16f)", function()
	local Orders, ping = AtThePit(800)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.GetRoshanKillTime = function()
		return 700
	end
	ping(-2984, 2349, true)
	T.eq(Printed("verdict=refuse why=roshan-dead"), 1, "refused: he is surely dead")
	T.eq(#Orders.state.replies, 1, "the reason waits for an insist")
	local line = Orders.state.replies[1]
	local at, speaker = line.at, line.speakerId
	for i, time in ipairs({ 800.5, 801 }) do
		T.stub.time = time
		ping(-2984, 2349, true)
		T.eq(Printed("verdict=refuse why=roshan-dead"), i + 1, "the forced order is refused again")
	end
	T.eq(Printed("- keep id="), 2, "kept twice")
	T.eq(Printed("why=same-refusal was="), 2, "logged with the order it was queued for")
	T.eq(Printed("why=forced"), 0, "nothing dropped")
	T.eq(#Orders.state.replies, 1, "still one line")
	T.eq(Orders.state.replies[1], line, "the first line")
	T.eq(line.at, at, "said when it was due")
	T.eq(line.speakerId, speaker, "by its bot")
	T.eq(line.orderId, Orders.state.nextId, "it belongs to the newest order of the chain")
	T.eq(Printed("quiet=same-refusal"), 2, "the order lines say why they queue nothing")
	-- He may be up now: the next insist goes, and the reason is dropped.
	Fu.GetRoshanKillTime = function()
		return 0
	end
	T.stub.time = 801.5
	ping(-2984, 2349, true)
	T.eq(Printed("reply=roshan-dead why=forced"), 1, "dropped when the bots go")
	for _, reply in ipairs(Orders.state.replies) do
		T.ok(reply.key ~= "roshan-dead", "no reason left: " .. tostring(reply.key))
	end
end)

T.test("human orders: another X-ping at the pit starts the 60 s again", function()
	local Orders, ping, _, _, bots = AtThePit(800)
	ping(-2482, 2662, false)
	T.eq(Printed("renewed=no"), 1, "the first one")
	-- 833 from the pit (game 251, t=2665).
	T.stub.time = 830
	ping(-3530, 1720, false)
	T.eq(Printed("renewed=yes"), 1, "the second one")
	T.stub.time = 889
	Orders.Tick(bots[1])
	T.eq(Orders.RoshCalledOff(), true, "59 s after the second one: still off")
	T.stub.time = 890
	Orders.Tick(bots[1])
	T.eq(Orders.RoshCalledOff(), false, "60 s after it: over")
	T.eq(Printed("rosh-off-end why=timeout by=lion held=90"), 1, "90 s after the first one")
end)

T.test("human orders: a human's new Roshan call ends the call-off", function()
	local calls = {
		{
			what = "a normal ping on the pit",
			make = function(_, ping)
				ping(-2984, 2349, true)
			end,
		},
		{
			what = "a click on Roshan",
			make = function(_, ping, world)
				world.neutrals = { NewRoshan(-2950, 2300) }
				ping(-2890, 2380, false)
				T.eq(Printed("x-ping kind=rosh roshDist=100 roshSeen=yes "), 1, "100 from him")
			end,
		},
		{
			what = "!rosh",
			make = function(Orders, _, _, human, bots)
				local isPlayerBot = IsPlayerBot
				_G.IsPlayerBot = function(playerId)
					return playerId ~= human:GetPlayerID() and isPlayerBot(playerId)
				end
				Orders.OnChat({ string = "!rosh", player_id = human:GetPlayerID(), team_only = true })
				Orders.Tick(bots[1])
			end,
		},
		{
			-- The bots may still refuse the new call: here Roshan has just died.
			what = "a refused call",
			refused = true,
			make = function(_, ping)
				_G.GetRoshanKillTime = function()
					return 700
				end
				ping(-2984, 2349, true)
			end,
		},
	}
	for _, call in ipairs(calls) do
		local Orders, ping, world, human, bots = AtThePit(800)
		ping(-2482, 2662, false)
		T.eq(Orders.RoshCalledOff(), true, call.what .. ": called off before")
		T.stub.time = 810
		call.make(Orders, ping, world, human, bots)
		T.eq(Orders.RoshCalledOff(), false, call.what .. ": the call-off is over")
		T.eq(Printed("rosh-off-end why=called by=lion held=10"), 1, call.what .. ": logged")
		local order = Orders.state.order
		T.eq(order ~= nil and order.kind or "none", call.refused and "none" or "rosh", call.what .. ": the order")
	end
end)

-- Game 253, 43:27-43:43: the human on Dire X-pinged three times in Radiant's base. Each back-off ended 1500 from the ping
-- after 1.7 to 3.7 s (the first moved two of the four bots: the others were 2201 and 2667 away), the mid push took them
-- back in, and three died at 43:54. Maintainer: "they were backing off, but seconds later continue pushing".
T.test("human orders: which ping calls the siege of their base off, and who leaves", function()
	local R = rules()
	T.eq(R.CallsBaseOff("danger", 1071), true, "43:27")
	T.eq(R.CallsBaseOff("danger", 2055), true, "43:42, in front of the mid tier 3")
	T.eq(R.CallsBaseOff("danger", 3400), false, "at the mid tier 2: not their base")
	T.eq(R.CallsBaseOff("push", 300), false, "a click on a tier 4 is a push")
	T.eq(R.CallsBaseOff("danger", nil), false, "no Ancient")
	T.eq(R.BaseDangerOver(1, 4), true, "one of four left")
	T.eq(R.BaseDangerOver(2, 4), false, "two left")
	T.eq(R.BaseDangerOver(1, 1), false, "one alive when it was pinged: the human knew")
	T.eq(R.BaseDangerOver(0, 1), true, "and he died")
	-- A fighting bot: Rules.Answer without the base stays as it was (an X-ping does not end a trade).
	T.eq(R.Answer("danger", "fight", false, false, false, true), "queue", "in their base: after its fight")
	T.eq(R.Answer("danger", "losing", false, false, false, true), "obey", "a fight it loses there: at once")
	T.eq(R.Answer("danger", "fight", false, true, false, true), "obey", "a chase, as everywhere")
	T.eq(R.Answer("danger", "busy:push-mid", false, false, false, true), "obey", "the push")
	T.eq(R.Answer("danger", "retreat", false, false, false, true), "ignore", "a retreat leads out anyway")
	T.eq(R.Answer("danger", "fight", false, false, false, false), "ignore", "elsewhere: a trade goes on")
	-- The four bots at 43:27.
	local cands = {
		{ id = 1, dist = 302, state = "busy:push-mid", inBase = true },
		{ id = 2, dist = 509, state = "ok", inBase = true },
		{ id = 3, dist = 2201, state = "busy:push-mid", inBase = true },
		{ id = 4, dist = 2667, state = "ok", inBase = true },
	}
	T.eq(#R.PickResponders("danger", cands, 5, {}), 2, "the danger radius alone: two of them")
	T.eq(#R.PickResponders("danger", cands, 5, { baseOff = true }), 4, "all four")
	cands[4].inBase = false
	T.eq(#R.PickResponders("danger", cands, 5, { baseOff = true }), 3, "not one that stands outside it")
end)

-- Radiant's bots besiege the Dire base; their Ancient is at 5500,5000 in the stub, the enemy heroes are far away.
local function AtTheirBase(time)
	local Orders, ping, world, human, bots = AtThePit(time)
	for _, enemy in ipairs(GetUnitList(UNIT_LIST_ENEMY_HEROES)) do
		enemy._loc = Vector(-6000, 6000, 0)
	end
	bots[1]._loc = Vector(4300, 4100, 0)
	bots[2]._loc = Vector(5400, 2600, 0)
	bots[3]._loc = Vector(5000, 2500, 0)
	bots[4]._loc = Vector(0, 0, 0)
	return Orders, ping, world, human, bots
end

T.test("human orders: an X-ping in their base: everybody leaves it and nobody pushes into it for 60 s", function()
	local Orders, ping, _, _, bots = AtTheirBase(2607)
	-- Bot 2 trades there (bot 3 beside it), 1924 from the ping.
	local enemy = GetUnitList(UNIT_LIST_ENEMY_HEROES)[1]
	enemy._loc = Vector(5700, 2300, 0)
	bots[2].WasRecentlyDamagedByAnyHero = function()
		return true
	end
	T.eq(Orders.BaseHeld(bots[1], LANE_MID), false, "nothing is called off")
	ping(4500, 4300, false)
	T.eq(Printed("x-ping kind=danger "), 1, "danger")
	T.eq(Printed(" ancientDist=1221"), 1, "its distance from their Ancient is logged")
	T.eq(Printed("juggernaut base-off secs=60 by=lion id="), 1, "the siege is called off")
	local danger = Orders.state.danger
	T.eq(danger.bots[bots[1]:GetPlayerID()].state, "obey", "bot 1 leaves")
	T.eq(danger.bots[bots[2]:GetPlayerID()].state, "queue", "bot 2 after its fight")
	T.eq(danger.bots[bots[3]:GetPlayerID()].state, "obey", "bot 3 leaves, 1868 from the ping")
	T.eq(danger.bots[bots[4]:GetPlayerID()], nil, "bot 4 is not in there")
	-- No lane that leads into the base is pushed; one with its tier 1 or 2 standing is.
	T.stub.towers[TEAM_DIRE][TOWER_TOP_2] =
		T.stub.newUnit({ name = "npc_dota_badguys_tower2_top", team = TEAM_DIRE, hero = false })
	T.eq(Orders.BaseHeld(bots[1], LANE_MID), true, "mid leads into the base")
	T.eq(Orders.BaseHeld(bots[1], LANE_BOT), true, "bottom too")
	T.eq(Orders.BaseHeld(bots[1], LANE_TOP), false, "the top tier 2 still stands")
	bots[1]._level = 20
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	T.eq(Push.GetPushDesire(bots[1], LANE_MID), 0, "the push mode's desire")
	T.eq(bots[1]._pushHeldAt[LANE_MID], DotaTime(), "marked for the strength push")
	-- The walk out goes toward our side, not straight away from the ping, and on until 3500 from their Ancient.
	local moved = nil
	bots[1].Action_MoveToLocation = function(_, loc)
		moved = loc
	end
	T.ok((Orders.AssembleDesire(bots[1]) or 0) >= 0.97, "above the push")
	T.eq(Orders.AssembleThink(bots[1]), true, "it moves")
	T.ok(moved ~= nil and moved.x < 0 and moved.y < 0, "toward our fountain")
	bots[1]._loc = Vector(3000, 2900, 0)
	T.ok(Orders.AssembleDesire(bots[1]) ~= nil, "2052 from the ping, 3265 from the Ancient: it walks on")
	bots[1]._loc = Vector(2600, 2600, 0)
	T.eq(Orders.AssembleDesire(bots[1]), nil, "3764 from the Ancient: out")
	T.eq(Printed("juggernaut done id=1 kind=danger why=safe "), 1, "logged")
	T.eq(Printed(" out=3764"), 1, "how far out")
	-- The fight of bot 2 is over at 43:40: it leaves too.
	T.stub.time = 2620
	Orders.Tick(bots[4])
	T.eq(danger.bots[bots[2]:GetPlayerID()].state, "queue", "still fighting after 13 s")
	bots[2].WasRecentlyDamagedByAnyHero = nil
	T.stub.time = 2621
	Orders.Tick(bots[4])
	T.eq(danger.bots[bots[2]:GetPlayerID()].state, "obey", "now it leaves")
	T.ok(Orders.AssembleDesire(bots[2]) ~= nil, "and has its own 12 s for it")
	T.eq(
		Orders.AssembleDesire(bots[3]),
		nil,
		"bot 3 had 12 s: its back-off is over (the call-off's walk out takes it at the next tick)"
	)
	-- 60 s after the ping.
	T.stub.time = 2666
	Orders.Tick(bots[4])
	T.eq(Orders.BaseHeld(bots[1], LANE_MID), true, "59 s: still held")
	T.eq(Printed(" base-out id="), 1, "bot 3, still in there after its back-off, walks out again")
	T.stub.time = 2667
	Orders.Tick(bots[4])
	T.eq(Orders.BaseHeld(bots[1], LANE_MID), false, "60 s: over")
	T.eq(Printed("base-off-end why=timeout by=lion held=60 inside="), 1, "the end is logged")
end)

-- Game 256, t=4115-4175: the X-ping in Radiant's base called the siege off, both bots it moved left the back-off to retreat
-- within 4 s, and from t=4127 three bots stood 13.5 bot-seconds in there in the attack mode, after Magnus and Terrorblade
-- (`base-off-end why=timeout ... inside=13.5`). The walk out now holds for the whole call-off.
T.test("human orders: who walks out of their base while its siege is called off", function()
	local R = rules()
	T.eq(R.BaseOutStep(false, 2012, "obey", false), "go", "a chase that came in")
	T.eq(R.BaseOutStep(false, 3200, "obey", false), nil, "on the rim: not in there yet")
	T.eq(R.BaseOutStep(true, 3200, "obey", false), "go", "walking: on until 3500")
	T.eq(R.BaseOutStep(true, 3600, "obey", false), "out", "out")
	T.eq(R.BaseOutStep(false, 2000, "queue", false), nil, "a fight it holds: that fight first")
	T.eq(R.BaseOutStep(true, 2000, "queue", false), "go", "a fight on the way does not stop the walk")
	T.eq(R.BaseOutStep(false, 2000, "ignore", false), nil, "a retreat leads out anyway")
	T.eq(R.BaseOutStep(true, 2000, "ignore", false), "ignore", "a walk that turns into a retreat ends")
	T.eq(R.BaseOutStep(false, 2000, "obey", true), nil, "a human's order for the bot")
	T.eq(R.BaseOutStep(true, 2000, "obey", true), "human-order", "ends the walk")
	T.eq(R.BaseOutStep(false, nil, "obey", false), nil, "no Ancient")
end)

T.test("human orders: a bot that comes into their base while its siege is called off walks out again", function()
	local Orders, ping, _, _, bots = AtTheirBase(4103)
	ping(4500, 4300, false)
	T.eq(Printed("base-off secs=60"), 1, "called off")
	T.eq(Orders.state.danger.bots[bots[4]:GetPlayerID()], nil, "bot 4 was outside")
	-- 15 s later bot 4 chases a hero into the base in the attack mode (2012 from their Ancient).
	T.stub.time = 4118
	bots[4]._loc = Vector(4600, 3200, 0)
	bots[4].GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	bots[4].GetActiveModeDesire = function()
		return 1.05
	end
	Orders.Tick(bots[2])
	T.eq(Printed(" base-out id="), 1, "it is asked to leave")
	T.eq(Printed("mode=attack des=1.05 dist=2012 state=ok"), 1, "with what held it")
	T.near(Orders.AssembleDesire(bots[4]), 1.07, 1e-9, "above the attack mode")
	T.near(Orders.CapForOrder(bots[4]), 1.06, 1e-9, "every push stays under it")
	local moved = nil
	bots[4].Action_MoveToLocation = function(_, loc)
		moved = loc
	end
	T.eq(Orders.AssembleThink(bots[4]), true, "it moves")
	T.ok(moved ~= nil and moved.x < 0 and moved.y < 0, "toward our fountain")
	-- Its own walk runs now: the outbid stays; 3265 from their Ancient it walks on.
	bots[4].GetActiveMode = function()
		return BOT_MODE_ASSEMBLE
	end
	bots[4]._loc = Vector(3000, 2900, 0)
	T.stub.time = 4119
	Orders.Tick(bots[2])
	T.near(Orders.AssembleDesire(bots[4]), 1.07, 1e-9, "on until 3500")
	bots[4]._loc = Vector(2600, 2600, 0)
	T.stub.time = 4120
	Orders.Tick(bots[2])
	T.eq(Printed(" base-out-end id="), 1, "out")
	T.eq(Printed("why=out held=2.0 dist=3764"), 1, "how long and how far")
	T.eq(Orders.AssembleDesire(bots[4]), nil, "it goes on with its game")
	-- In again, retreating this time: the retreat leads it out anyway.
	bots[4]._loc = Vector(4600, 3200, 0)
	bots[4].GetActiveMode = function()
		return BOT_MODE_RETREAT
	end
	bots[4].GetActiveModeDesire = function()
		return 0.9
	end
	bots[4].DistanceFromFountain = function()
		return 12000
	end
	T.stub.time = 4121
	Orders.Tick(bots[2])
	T.eq(Printed(" base-out id="), 1, "not asked")
	T.eq(Orders.AssembleDesire(bots[4]), nil, "no walk")
	-- The end line says who stood in there, in which mode, and how many walked out.
	T.stub.time = 4163
	Orders.Tick(bots[2])
	T.eq(Printed("base-off-end why=timeout "), 1, "over")
	T.eq(Printed(" pulled=1"), 1, "one walk out")
	T.ok(Printed(":retreat") >= 1, "bot 4's seconds in there, retreating at the end")
end)

T.test("human orders: what ends the call-off of a siege early", function()
	local Orders, ping, world, _, bots = AtTheirBase(2607)
	ping(4500, 4300, false)
	T.eq(Orders.BaseHeld(bots[1], LANE_MID), true, "called off")
	-- A new push order by the human: a normal ping on their mid tier 3.
	world.enemyBuildings = {
		T.stub.newUnit({
			name = "npc_dota_badguys_tower3_mid",
			team = TEAM_DIRE,
			loc = Vector(4272, 3758, 0),
			hero = false,
		}),
	}
	T.stub.time = 2620
	ping(4272, 3758, true)
	T.eq(Orders.BaseHeld(bots[1], LANE_MID), false, "a push order there ends it")
	T.eq(Printed("base-off-end why=called by=lion held=13 "), 1, "logged")
	-- The same ping again forces the push; an X-ping in the base ends that order.
	T.stub.time = 2621
	ping(4272, 3758, true)
	T.eq(Orders.state.order.kind, "push", "a push order runs")
	T.stub.time = 2630
	ping(5000, 4700, false)
	T.eq(Orders.state.order, nil, "it is over")
	T.ok(Printed("kind=push why=danger-ping") >= 1, "ended by the ping")
	T.eq(Orders.BaseHeld(bots[1], LANE_MID), true, "called off again")
	-- Four of the five enemies die: nothing to be afraid of.
	Orders.Tick(bots[2])
	for i, enemy in ipairs(GetUnitList(UNIT_LIST_ENEMY_HEROES)) do
		enemy._alive = i == 1
	end
	T.stub.time = 2640
	Orders.Tick(bots[2])
	T.eq(Orders.BaseHeld(bots[1], LANE_MID), false, "one enemy left")
	T.eq(Printed("base-off-end why=enemies-dead by=lion held=10 "), 1, "logged")
	-- An X-ping at a lane tower outside the base holds nothing.
	T.stub.time = 2700
	ping(1200, 1500, false)
	T.eq(Printed("base-off secs="), 2, "no third call-off")
	T.eq(Orders.BaseHeld(bots[1], LANE_MID), false, "the push goes on")
end)

T.test("human orders: an X-ping out of the pit's reach leaves the Roshan order alone", function()
	local Orders, ping, world = AtThePit(800)
	ping(-2984, 2349, true)
	-- Game 251, t=3252: 1234 from the pit, beside a camp (it was read as a camp order).
	world.camps = { { location = Vector(-4000, 1400, 0), type = "medium", idx = 1 } }
	T.stub.time = 806
	ping(-3882, 1502, false)
	T.eq(Printed("x-ping kind=danger roshDist=- roshSeen=no pitDist=1234 "), 1, "danger, not a camp order")
	T.eq(Printed(" campDist=156 heroDist=-"), 1, "the camp's distance is logged")
	T.eq(Orders.RoshCalledOff(), false, "not called off")
	T.eq(Orders.state.order.kind, "rosh", "the Roshan order runs on")
	-- The same spot with Roshan seen 844 from it, on his way out of the pit.
	world.neutrals = { NewRoshan(-3200, 2000) }
	T.stub.time = 812
	ping(-3882, 1502, false)
	T.eq(Printed("x-ping kind=danger roshDist=844 roshSeen=yes pitDist=1234 "), 1, "beside Roshan himself")
	T.eq(Orders.RoshCalledOff(), true, "called off")
	T.eq(Orders.state.order, nil, "the order is over")
end)

T.test("human orders: a click on a tower is about the tower, with an enemy hero near it too (game 254)", function()
	local Orders, ping, world = AtThePit(1488)
	world.enemyBuildings = {
		T.stub.newUnit({
			name = "npc_dota_badguys_tower1_top",
			team = TEAM_DIRE,
			loc = Vector(-5000, 6000, 0),
			hero = false,
		}),
	}
	local enemy = GetUnitList(UNIT_LIST_ENEMY_HEROES)[1]
	enemy._loc = Vector(-4538, 6000, 0)
	ping(-4975, 6000, false)
	T.eq(Printed("lion x-ping kind=push "), 1, "25 from the tower, 437 from him")
	T.eq(Orders.state.order.kind, "push", "a push order")
	T.eq(Orders.state.order.targetId, nil, "not about him")
	T.stub.time = 1500
	ping(-4600, 6000, false)
	T.eq(Printed("lion x-ping kind=gank "), 1, "62 from him")
end)

-- The Tormentor's spot in the first half of every ten minutes, and Radiant's waiting spot for it (map_info.lua).
local TORMENTOR = { x = 7714, y = -6016 }
local TORMENTOR_WAIT = { x = 7090, y = -7220 }

T.test("human orders: an X-ping beside the Tormentor keeps the team off it for 60 s", function()
	local Orders, ping, _, _, bots = AtThePit(1300)
	for slot = 1, 4 do
		bots[slot]._loc = Vector(7000 + slot * 50, -6000, 0)
	end
	ping(TORMENTOR.x, TORMENTOR.y, true)
	T.eq(Orders.state.order.kind, "tormentor", "a normal ping there: the team goes")
	T.eq(Orders.TormentorCalledOff(), false, "nothing is called off")
	T.stub.time = 1306
	ping(TORMENTOR.x, TORMENTOR.y + 500, false)
	T.eq(Printed("lion x-ping kind=danger "), 1, "an X-ping 500 beside it")
	T.eq(Printed(" tormDist=500 tormSeen=yes"), 1, "its distance is logged")
	T.eq(Orders.TormentorCalledOff(), true, "the Tormentor is called off")
	T.eq(Printed("juggernaut tormentor-off secs=60 by=lion id="), 1, "logged")
	T.eq(Orders.state.order, nil, "the order is over")
	T.eq(Printed("lion tormentor-end id=1 why=danger-ping lane=bot most=4 "), 1, "logged")
	T.eq(Orders.RoshCalledOff(), false, "Roshan is not")
	T.stub.time = 1365
	Orders.Tick(bots[1])
	T.eq(Orders.TormentorCalledOff(), true, "59 s later: still off")
	T.stub.time = 1366
	Orders.Tick(bots[1])
	T.eq(Orders.TormentorCalledOff(), false, "60 s later: over")
	T.eq(Printed("juggernaut tormentor-off-end why=timeout by=lion held=60"), 1, "the end is logged")
	-- Our waiting spot is 1356 from it: an X-ping there means the same.
	T.stub.time = 1370
	ping(TORMENTOR_WAIT.x, TORMENTOR_WAIT.y, false)
	T.eq(Orders.TormentorCalledOff(), true, "on our waiting spot")
	-- A new "go" ends it: a ping clicked on it, or a normal ping.
	T.stub.time = 1380
	ping(TORMENTOR.x + 100, TORMENTOR.y, false)
	T.eq(Printed("lion x-ping kind=tormentor "), 1, "clicked on it")
	T.eq(Orders.TormentorCalledOff(), false, "the call-off is over")
	T.eq(Printed("tormentor-off-end why=called by=lion held=10"), 1, "logged")
	T.eq(Orders.state.order.kind, "tormentor", "a click sends the team too")
	T.stub.time = 1390
	ping(TORMENTOR.x, TORMENTOR.y + 500, false)
	T.stub.time = 1400
	ping(TORMENTOR.x + 300, TORMENTOR.y, true)
	T.eq(Orders.TormentorCalledOff(), false, "a normal ping ends it too")
	-- Its spot out of our sight: nobody can click on it, so the same click means "stay away".
	_G.IsLocationVisible = function()
		return false
	end
	T.stub.time = 1410
	ping(TORMENTOR.x + 100, TORMENTOR.y, false)
	T.eq(Printed(" tormDist=100 tormSeen=no"), 1, "unseen")
	T.eq(Orders.TormentorCalledOff(), true, "called off")
end)

-- Game 253, 34:29: Dire's bots asked "Tormentor? Ping it and we go.", the human pinged it and teleported there, and
-- nobody came. Maintainer: "I pinged, teleported to bottom but they left me".
T.test("human orders: which ping sends the team to the Tormentor, and who goes", function()
	local R = rules()
	local spot = { normal = true, visible = false, tormentorUp = true, tormentorDist = 189, tormentorWaitDist = 850 }
	T.eq(R.Classify(spot), "tormentor", "34:29: in the fog, 189 from it")
	spot.campDist, spot.roshan = 100, true
	T.eq(R.Classify(spot), "tormentor", "before a camp and the pit")
	spot.enemyHero = true
	T.eq(R.Classify(spot), "gank", "not before an enemy hero")
	local early = { normal = true, visible = true, tormentorUp = false, tormentorDist = 0 }
	T.eq(R.Classify(early), "move", "while it can't be up: as before")
	T.eq(
		R.Classify({ normal = false, tormentorUp = true, tormentorDist = 100, tormentorVisible = true }),
		"tormentor",
		"click"
	)
	T.eq(
		R.Classify({ normal = false, tormentorUp = true, tormentorDist = 400, tormentorVisible = true }),
		"danger",
		"X-ping"
	)
	-- The four bots: pushing, 11000 away, and one that defends a tower.
	local cands = {
		{ id = 1, dist = 11000, state = "busy:push-mid", core = true },
		{ id = 2, dist = 12000, state = "busy:farm" },
		{ id = 3, dist = 9000, state = "busy:roshan" },
		{ id = 4, dist = 4100, state = "busy:defend-bot" },
	}
	for _, tier in ipairs({ "ask", "force-near" }) do
		local obey, _, _, decisions = R.PickResponders("tormentor", cands, R.Need("tormentor", {}), { tier = tier })
		T.eq(#obey, tier == "ask" and 3 or 4, tier .. ": however far")
		T.eq(R.Verdict("go", #obey, 0, "tormentor"), "go", tier)
		T.eq(R.Available(decisions), #obey, tier .. ": available")
	end
	T.eq(R.Answer("tormentor", "fight"), "queue", "after its fight")
	T.eq(R.Answer("tormentor", "retreat"), "ignore", "not while it retreats")
	local ask = { now = 2069, aliveAllies = 5, available = 4, enemiesNear = 0 }
	T.eq(R.Check("tormentor", "ask", ask), "go", "agreed")
	ask.enemiesNear = 5
	T.eq(select(2, R.Check("tormentor", "ask", ask)), "outnumbered", "five of them there")
	ask.enemiesNear, ask.aliveAllies = 0, 2
	T.eq(select(2, R.Check("tormentor", "ask", ask)), "too-few-alive", "two alive")
	ask.aliveAllies, ask.baseUnderAttack = 5, true
	T.eq(select(2, R.Check("tormentor", "ask", ask)), "base-under-attack", "our base is under siege")
	T.eq(R.Check("tormentor", "force-near", ask), "go", "pinged twice: go anyway")
	T.eq(R.AckKey("tormentor", "bot"), "going-tormentor", "what a bot says")
	T.ok(not R.IsRefusalKey("no-tormentor"), "news, not a refusal")
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	T.eq(Lines.Get("en", "going-tormentor", "", 0, { lane = "top" }), "Going Tormentor top", "the line")
	T.eq(
		Lines.Get("id", "tormentor-moves", "", 31, { lane = "top" }),
		"Tormentor pindah ke atas 31 detik lagi, kita ke sana",
		"and the one before it moves"
	)
end)

T.test("human orders: which corner a Tormentor order goes to, when it starts and when it is over", function()
	local R = rules()
	local Torm = require(GetScriptDirectory() .. "/lib/systems/tormentor_rules")
	T.eq(Torm.Half(2069), "day", "34:29")
	T.eq(Torm.CornerLeft(2069), 31, "31 s before it moves")
	T.eq(Torm.Half(2100), "night", "35:00: the other corner")
	T.eq(Torm.CornerLeft(2100), 300, "for five minutes")
	T.eq(Torm.Aim(nil, 2069, 1, false), "night", "31 s left: straight to the next corner")
	T.eq(Torm.Aim(nil, 2069, 3, false), "day", "three of ours are here already")
	T.eq(Torm.Aim("day", 2080, 4, false), "night", "too late for them as well")
	T.eq(Torm.Aim("night", 2075, 3, false), "night", "no way back once they go")
	T.eq(Torm.Aim("day", 2100, 4, false), "night", "it moved")
	T.eq(Torm.Aim("day", 2095, 4, true), "day", "they are hitting it")
	T.eq(Torm.Aim(nil, 2200, 0, false), "night", "time enough")
	T.eq(R.TormentorSeconds(0), 90, "it is there")
	T.eq(R.TormentorSeconds(31), 91, "it comes in 31 s")
	local function start(here, cores, coming, three, four, humanHits)
		return R.TormentorStart({
			here = here,
			cores = cores,
			coming = coming,
			three = three or 0,
			four = four or 0,
			humanHits = humanHits,
		})
	end
	T.eq(start(5, 3, 0), "all", "all five")
	T.eq(start(4, 2, 1), nil, "one is still coming")
	T.eq(start(4, 2, 1, 12, 10), "four", "10 s later")
	T.eq(start(3, 2, 0), "nobody-coming", "three, and nobody else can come")
	T.eq(start(3, 2, 2, 25), "three", "three have waited 25 s")
	T.eq(start(3, 0, 0), nil, "no core")
	T.eq(start(2, 1, 3, 0, 0, true), "human", "the human hits it already")
	T.eq(start(1, 1, 3, 0, 0, true), nil, "alone")
	T.eq(R.TormentorGone(0.5, true, 100), nil, "a look takes a second")
	T.eq(R.TormentorGone(1, true, 100), "taken", "they were hitting it")
	T.eq(R.TormentorGone(1, true, 2), nil, "or it has just moved")
	T.eq(R.TormentorGone(1, false, 100), "not-there", "an empty spot")
	T.eq(R.TormentorGone(1, false, 5), nil, "it may still arrive")
end)

-- Dire's team as in game 253: the bots push mid, far from both corners; nobody is near the Tormentor.
local function TormentorTeam(time)
	local Orders, ping, _, human, bots = AtThePit(time)
	for _, enemy in ipairs(GetUnitList(UNIT_LIST_ENEMY_HEROES)) do
		enemy._loc = Vector(5500, 5000, 0)
	end
	local seen = {}
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		member._level = 20
		member._loc = Vector(slot * 50, 0, 0)
		member.GetActiveMode = function()
			return slot < 5 and BOT_MODE_PUSH_TOWER_MID or BOT_MODE_NONE
		end
		member.GetActiveModeDesire = function()
			return 0.86
		end
		member.GetNearbyNeutralCreeps = function(self, radius)
			local near = {}
			for _, unit in ipairs(seen) do
				if GetUnitToUnitDistance(self, unit) <= radius then
					near[#near + 1] = unit
				end
			end
			return near
		end
	end
	local function appear(x, y)
		seen[1] =
			T.stub.newUnit({ name = "npc_dota_miniboss", team = TEAM_NEUTRAL, loc = Vector(x, y, 0), hero = false })
		return seen[1]
	end
	return Orders, ping, human, bots, appear, function()
		seen[1] = nil
	end
end

T.test(
	"human orders: a ping at the Tormentor takes the bots off their push, to its next corner (game 253, 34:29)",
	function()
		local Orders, ping, human, bots = TormentorTeam(2069)
		-- The human's ping, 189 from it, while it still is at the bottom.
		ping(7886, -6094, true)
		local order = Orders.state.order
		T.eq(order.kind, "tormentor", "an order")
		T.eq(order.lane, "top", "to the top corner: it is there in 31 s")
		T.eq(Printed("order kind=tormentor from=lion via=ping tier=ask count=1 lane=top "), 1, "the order line")
		T.eq(Printed(" in=31 replies="), 1, "with the time until it is there")
		T.eq(order.untilAt - order.startedAt, 91, "time for the gather and the kill")
		for slot = 1, 4 do
			T.eq(
				order.bots[bots[slot]:GetPlayerID()].state,
				"obey",
				"bot " .. slot .. " goes, " .. slot * 50 .. " from mid"
			)
		end
		T.eq(#Orders.state.replies, 1, "one bot says where")
		T.eq(Orders.state.replies[1].text, "Tormentor moves top in 31s, going there", "in team chat")
		local pinged = nil
		bots[1].ActionImmediate_Ping = function(_, x, y, normal)
			pinged = { x = x, y = y, normal = normal }
		end
		-- Every push and farm of a called bot stands down, the strength push too; the order is above them.
		local Push = require(GetScriptDirectory() .. "/lib/systems/push")
		T.eq(Push.GetPushDesire(bots[1], LANE_MID), 0, "the push that held them")
		T.eq(bots[1]._pushHeldAt[LANE_MID], DotaTime(), "marked for the strength push")
		T.eq(Orders.TormentorCalled(bots[1]), true, "farm and Roshan ask this")
		T.eq(Orders.TormentorCalled(human), false, "not for the human")
		T.eq(Orders.TormentorDesire(bots[1]), 0.75, "a request's desire")
		T.eq(Orders.TormentorDesire(human), nil, "bots only")
		-- A mode that holds it all the same for 3 s is logged, once.
		T.stub.time = 2072
		Orders.TormentorCalled(bots[1])
		Orders.TormentorCalled(bots[1])
		T.eq(Printed("juggernaut tormentor-held id=1 mode=push-mid des=0.86 order=0.75"), 1, "held")
		-- They walk to our waiting spot at the top (no TP in the stub).
		local moved = nil
		bots[1].Action_MoveToLocation = function(_, loc)
			moved = loc
		end
		T.eq(Orders.TormentorThink(bots[1]), true, "it goes")
		T.ok(moved ~= nil and GetUnitToLocationDistance(bots[1], moved) > 9000, "far")
		T.ok(moved.x < -7000 and moved.y > 4500, "to the top corner")
		-- Another ping: the same order, nobody says a line again.
		T.stub.time = 2078
		ping(7886, -6094, true)
		T.eq(Orders.state.order, order, "the same order")
		T.eq(Printed("tormentor-renew id=1 tier=ask count=1"), 1, "renewed")
		T.eq(pinged.x, -7678, "the bot's line came with a map ping there")
		T.eq(pinged.y, 6337, "at the top")
		T.eq(#Orders.state.replies, 0, "and there is no new line")
		-- 35:00: it is at the top now; the human at the bottom pings there once more, a second after the change.
		T.stub.time = 2101
		ping(7886, -6094, true)
		T.eq(Orders.state.order, order, "still the same order")
		T.eq(order.lane, "top", "and the right corner")
		T.eq(Printed("tormentor-corner"), 0, "no second move")
	end
)

-- Game 256, t=2671-2681: Naga was called to the Tormentor and Valve's roam mode held her for 10 s
-- (`tormentor-held id=68 mode=roam des=0.81 order=0.75`). Only a defence, a fight or a retreat may keep a called bot.
T.test("human orders: a roam does not keep a bot called to the Tormentor", function()
	local Orders, ping, human, bots = TormentorTeam(2069)
	ping(7886, -6094, true)
	T.eq(Orders.state.order.kind, "tormentor", "an order")
	bots[1].GetActiveMode = function()
		return BOT_MODE_ROAM
	end
	bots[1].GetActiveModeDesire = function()
		return 0.81
	end
	T.near(Orders.TormentorDesire(bots[1]), 0.83, 1e-9, "it outbids the roam")
	T.eq(Printed("juggernaut tormentor-outbid id=1 mode=roam des=0.81 order=0.83"), 1, "logged")
	-- Its own mode runs now (the roam can't be read): the outbid stays, and is not logged again.
	bots[1].GetActiveMode = function()
		return BOT_MODE_ASSEMBLE_WITH_HUMANS
	end
	bots[1].GetActiveModeDesire = function()
		return 0.83
	end
	T.near(Orders.TormentorDesire(bots[1]), 0.83, 1e-9, "kept")
	T.eq(Printed("tormentor-outbid"), 1, "once")
	-- Our team roam stands down for it instead (1.02 in game 256 lines), as the push and farm do.
	T.eq(Orders.TormentorRoamOff(bots[2], 1.02), true, "the team roam stands down")
	T.eq(Printed("tormentor-roam-off id=1 des=1.02"), 1, "logged")
	Orders.TormentorRoamOff(bots[2], 1.02)
	T.eq(Printed("tormentor-roam-off"), 1, "once")
	T.eq(Orders.TormentorRoamOff(human, 1.02), false, "not for the human")
	-- A push keeps the request's desire: it stands down by itself (Orders.TormentorCalled).
	T.eq(Orders.TormentorDesire(bots[3]), 0.75, "a push")
	-- Valve's roam at 0.96: up to a forced order's 0.97.
	bots[4].GetActiveMode = function()
		return BOT_MODE_ROAM
	end
	bots[4].GetActiveModeDesire = function()
		return 0.96
	end
	T.near(Orders.TormentorDesire(bots[4]), 0.97, 1e-9, "capped at a forced order's")
	-- A tower defence that reads as much as the request keeps the bot: no outbid (bot 3 in a roam, its top defence 0.80).
	bots[3].GetActiveMode = function()
		return BOT_MODE_ROAM
	end
	bots[3].GetActiveModeDesire = function()
		return 0.81
	end
	T.eq(Orders.DefenderDesire(bots[3], LANE_TOP, 0.8), 0.8, "its defence, read as the engine reads it")
	T.eq(Orders.TormentorDesire(bots[3]), 0.75, "the defence wins")
	T.stub.time = 2070.5
	T.near(Orders.TormentorDesire(bots[3]), 0.83, 1e-9, "a defence read more than a second ago does not count")
	-- A retreat that beats the request takes the bot: no outbid then.
	bots[1]._retreatFinalDesire = { d = 0.8, t = DotaTime() }
	T.eq(Orders.TormentorDesire(bots[1]), 0.75, "the retreat wins")
	bots[1]._retreatFinalDesire = nil
	-- A gank is no fight: next to an enemy hero, not hit, the order still asks; a trade (hit by him) keeps the bot.
	local enemy = GetUnitList(UNIT_LIST_ENEMY_HEROES)[1]
	enemy._loc = Vector(100, 0, 0)
	bots[1].GetActiveMode = function()
		return BOT_MODE_ROAM
	end
	bots[1].GetActiveModeDesire = function()
		return 0.81
	end
	T.near(Orders.TormentorDesire(bots[1]), 0.83, 1e-9, "a chase")
	bots[1].WasRecentlyDamagedByAnyHero = function()
		return true
	end
	T.eq(Orders.TormentorDesire(bots[1]), nil, "a trade")
	-- A mode that holds it for 3 s says what the order asked.
	T.stub.time = 2072
	Orders.TormentorCalled(bots[1])
	T.stub.time = 2076
	Orders.TormentorCalled(bots[1])
	T.eq(Printed("juggernaut tormentor-held id=1 mode=roam des=0.81 order=0.75 asked=fight"), 1, "held by its fight")
	-- The rule alone: an order that gives way for now stays at 0, whatever it outbid before.
	local R = require(GetScriptDirectory() .. "/lib/systems/human_order_rules")
	T.eq(R.TormentorOrderDesire(0, 0.83, nil, nil), 0, "giving way")
	T.eq(R.TormentorOrderDesire(0.75, 0.83, 0.3, 0.2), 0.83, "a weak retreat and defence")
	T.eq(R.TormentorLatch(0.83, "tormentor", 0.95), 0.83, "its own mode changes nothing")
	T.eq(R.TormentorLatch(nil, "team-roam", 1.02), nil, "the team roam stands down instead")
end)

T.test("human orders: the team gathers at the Tormentor, hits it and knows when it is dead", function()
	local Orders, ping, human, bots, appear, vanish = TormentorTeam(1300)
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.IsCore = function(unit)
		return unit == bots[1]
	end
	ping(TORMENTOR.x, TORMENTOR.y, true)
	local order = Orders.state.order
	T.eq(order.lane, "bot", "200 s left: this corner")
	T.eq(#Orders.state.replies, 1, "the first bot says its line at once; the others when they go")
	local attacked, moved = {}, {}
	for slot = 1, 4 do
		bots[slot].Action_AttackUnit = function(_, unit)
			attacked[slot] = unit
		end
		bots[slot].Action_MoveToLocation = function(_, loc)
			moved[slot] = loc
		end
	end
	Orders.TormentorThink(bots[1])
	T.eq(Orders.state.replies[1].text, "Going Tormentor bot", "bot 1 says it")
	-- Two bots and the human arrive; nobody has seen it: the nearest bot looks.
	bots[1]._loc = Vector(7090, -7220, 0)
	bots[2]._loc = Vector(7400, -7000, 0)
	human._loc = Vector(7090, -7000, 0)
	_G.IsLocationVisible = function()
		return false
	end
	T.stub.time = 1310
	Orders.Tick(bots[1])
	T.eq(order.tormentor.scout, bots[2]:GetPlayerID(), "the nearest one")
	Orders.TormentorThink(bots[2])
	T.eq(moved[2].x, TORMENTOR.x, "goes to it")
	Orders.TormentorThink(bots[1])
	T.ok(GetUnitToLocationDistance(bots[1], moved[1]) <= 360, "the other one waits at our spot")
	-- He sees it: he waits too. Three are there, two more are on their way.
	local tormentor = appear(TORMENTOR.x, TORMENTOR.y)
	_G.IsLocationVisible = function()
		return true
	end
	T.stub.time = 1311
	Orders.Tick(bots[1])
	T.eq(order.tormentor.scout, nil, "seen: no more looking")
	T.eq(order.tormentor.start, nil, "waiting for the others")
	-- One is dead now, the other one arrives: four, and nobody else can come.
	bots[3]._alive = false
	Orders.TormentorDesire(bots[3])
	bots[4]._loc = Vector(7200, -7200, 0)
	T.stub.time = 1315
	Orders.Tick(bots[1])
	T.eq(order.bots[bots[3]:GetPlayerID()].state, "queue", "the dead one may come back")
	T.eq(Printed("tormentor-start id=1 why=nobody-coming here=4 cores=1 coming=0 after=15"), 1, "they start")
	Orders.TormentorThink(bots[1])
	T.eq(attacked[1], tormentor, "bot 1 hits it")
	T.eq(bots[1].tormentor_state, true, "and may use its spells on it")
	-- While they hit it the order goes on past its 90 s, for at most 75 s of hitting.
	local isAttacking = Fu.IsAttacking
	Fu.IsAttacking = function(unit)
		return unit == bots[1]
	end
	bots[1].GetAttackTarget = function()
		return tormentor
	end
	T.stub.time = 1385
	Orders.Tick(bots[1])
	T.eq(order.untilAt, 1395, "longer than the 1390 of its start")
	-- The dead one is back and joins again.
	bots[3]._alive = true
	T.stub.time = 1387
	Orders.Tick(bots[1])
	T.eq(order.bots[bots[3]:GetPlayerID()].state, "obey", "back again")
	-- It dies.
	vanish()
	Fu.IsAttacking = isAttacking
	T.stub.time = 1388
	Orders.Tick(bots[1])
	T.ok(Orders.state.order ~= nil, "one look is not enough")
	T.stub.time = 1389.5
	Orders.Tick(bots[1])
	T.eq(Orders.state.order, nil, "it is dead")
	T.eq(Printed("lion tormentor-end id=1 why=taken lane=bot most=4 hit=2 after=90"), 1, "logged")
	T.eq(bots[2].tormentor_kill_time, 1389.5, "every bot knows when")
	T.eq(bots[1].tormentor_state, false, "no call any more")
	-- A ping there now is no call: it can't be up.
	T.stub.time = 1500
	ping(TORMENTOR.x, TORMENTOR.y, true)
	T.eq(Printed("order kind=move "), 1, "a walk there, as before")
end)

T.test("human orders: the Tormentor changes its corner under an order, unless we still see it", function()
	local Orders, ping, human, bots, appear, vanish = TormentorTeam(1430)
	ping(TORMENTOR.x, TORMENTOR.y, true)
	local order = Orders.state.order
	T.eq(order.lane, "bot", "70 s left: this corner")
	bots[1]._loc = Vector(7200, -6500, 0)
	appear(TORMENTOR.x, TORMENTOR.y)
	T.stub.time = 1456
	Orders.Tick(bots[1])
	T.eq(order.lane, "top", "44 s left and one bot there: to the next corner")
	T.eq(Printed("tormentor-corner id=1 to=top in=44"), 1, "logged")
	T.eq(Orders.state.replies[#Orders.state.replies].text, "Tormentor moves top in 44s, going there", "and said")
	T.eq(order.loc.y, 5450, "they gather there")
	T.eq(order.untilAt, 1560, "with the time for it")
	-- A second order, right before the change: two bots and the human stand there and see it, also after the change.
	Orders, ping, human, bots, appear, vanish = TormentorTeam(1475)
	bots[1]._loc = Vector(7200, -6500, 0)
	bots[2]._loc = Vector(7100, -6500, 0)
	human._loc = Vector(7000, -6500, 0)
	appear(TORMENTOR.x, TORMENTOR.y)
	ping(TORMENTOR.x, TORMENTOR.y, true)
	order = Orders.state.order
	T.eq(order.lane, "bot", "25 s left, three are there")
	T.stub.time = 1501
	Orders.Tick(bots[1])
	T.eq(order.lane, "bot", "we still see it: stay")
	vanish()
	T.stub.time = 1502
	Orders.Tick(bots[1])
	T.eq(order.lane, "top", "it is gone: to the other corner")
	T.eq(Printed("tormentor-corner id=1 to=top in=0"), 1, "it moved")
	T.eq(Orders.state.replies[#Orders.state.replies].text, "Tormentor is top now, going there", "said")
end)

T.test("human orders: an empty Tormentor spot, !stop, and a bot that leaves for a while", function()
	local Orders, ping, human, bots = TormentorTeam(1300)
	ping(TORMENTOR.x, TORMENTOR.y, true)
	local order = Orders.state.order
	-- A retreating bot leaves and comes back 3 s after its retreat.
	local mode = BOT_MODE_RETREAT
	bots[2].GetActiveMode = function()
		return mode
	end
	bots[2].DistanceFromFountain = function()
		return 5000
	end
	T.eq(Orders.TormentorDesire(bots[2]), nil, "it retreats")
	local entry = order.bots[bots[2]:GetPlayerID()]
	T.eq(entry.state, "queue", "and waits")
	T.eq(entry.why, "retreat", "for that")
	mode = BOT_MODE_NONE
	T.stub.time = 1302
	Orders.Tick(bots[1])
	T.eq(entry.state, "queue", "2 s later: not yet")
	T.stub.time = 1303
	Orders.Tick(bots[1])
	T.eq(entry.state, "obey", "3 s later")
	-- Bot 1 stands at the spot and sees nothing there.
	bots[1]._loc = Vector(7200, -6500, 0)
	T.stub.time = 1310
	Orders.Tick(bots[1])
	T.stub.time = 1311
	Orders.Tick(bots[1])
	T.eq(Orders.state.order, nil, "not there: the order is over")
	T.eq(Printed("lion tormentor-end id=1 why=not-there lane=bot most=1 hit=0 after=11"), 1, "logged")
	local said = Orders.state.replies[#Orders.state.replies]
	T.eq(said.text, "No Tormentor there", "one bot says so")
	T.eq(bots[1].tormentor_kill_time, 1311, "the bots' own call waits for the next spawn")
	T.eq(bots[1].tormentor_taken_at, nil, "but that was no take: a ping still sends them")
	-- `!stop`: the Tormentor mode's own call stays off too.
	bots[1]._loc = Vector(0, 0, 0)
	T.stub.time = 1320
	ping(TORMENTOR.x, TORMENTOR.y, true)
	T.eq(Orders.state.order.kind, "tormentor", "called again")
	local isPlayerBot = IsPlayerBot
	_G.IsPlayerBot = function(playerId)
		return playerId ~= human:GetPlayerID() and isPlayerBot(playerId)
	end
	Orders.OnChat({ string = "!stop", player_id = human:GetPlayerID(), team_only = true })
	T.stub.time = 1321
	Orders.Tick(bots[1])
	T.eq(Orders.state.order, nil, "cancelled")
	T.eq(Printed("tormentor-end id=2 why=cancelled "), 1, "logged")
	T.eq(Orders.TormentorCalledOff(), true, "and called off")
	T.eq(bots[1].tormentor_retry_at, 1321 + 90, "the bots' own call waits as well")
end)

-- Live game 86ce16f, 33:20: the team's Tormentor call gave up (failed-take, retry-after=90s), and the human's order sent
-- three healed bots from the fountain back toward the Tormentor.
T.test("human orders: the team's give-up of the Tormentor call ends the human's order (game 86ce16f)", function()
	local Orders, ping, _, bots = TormentorTeam(1300)
	bots[3].tormentor_retry_at = 1100
	ping(TORMENTOR.x, TORMENTOR.y, true)
	local order = Orders.state.order
	T.eq(order.kind, "tormentor", "the order")
	T.stub.time = 1301
	Orders.Tick(bots[1])
	T.eq(Orders.state.order, order, "an old retry time does not end it")
	-- The Tormentor mode gives up for the team (TormentorRules.EndTeamCall writes every bot).
	for _, bot in ipairs(bots) do
		bot.tormentor_retry_at = 1302 + 90
	end
	T.stub.time = 1302
	Orders.Tick(bots[1])
	T.eq(Orders.state.order, nil, "the order is over")
	T.eq(Printed("tormentor-gave-up id=" .. order.id .. " retryIn=90"), 1, "logged")
	T.ok(Printed("done id=" .. order.id .. " kind=tormentor why=gave-up") >= 1, "each bot's part ends")
end)

-- The Tormentor mode itself (mode_assemble_with_humans_generic.lua): a "go" ping starts the take, the X-ping ends it,
-- and after the 60 s the team waits for a new "go".
T.test("human orders: the Tormentor mode obeys the X-ping and forgets the go before it", function()
	local Orders, ping, _, _, bots = AtThePit(1300)
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		member._level = 20
		member.tormentor_state = true
		member.tormentor_kill_time = 100
	end
	for _, id in ipairs({ TOWER_TOP_3, TOWER_MID_3, TOWER_BOT_3 }) do
		T.stub.towers[TEAM_RADIANT][id] =
			T.stub.newUnit({ name = "npc_dota_goodguys_tower3_mid", team = TEAM_RADIANT, hero = false })
	end
	local ok, err = T.stub.load("mode_assemble_with_humans_generic")
	T.ok(ok, tostring(err))
	local function reason()
		local _, why = GetDesireHelper()
		return why
	end
	T.eq(reason(), "state_false_or_conditions_unmet", "with a human on the team it waits for a ping")
	T.stub.time = 1302
	ping(TORMENTOR.x, TORMENTOR.y, true)
	T.eq(reason(), "do_tormentor", "a normal ping: go")
	T.stub.time = 1304
	ping(TORMENTOR.x, TORMENTOR.y + 500, false)
	T.eq(Orders.TormentorCalledOff(), true, "an X-ping beside it")
	T.eq(reason(), "human-off", "the take ends")
	T.eq(bots[1].tormentor_state, false, "the call is off")
	T.stub.time = 1363
	T.eq(reason(), "human-off", "59 s later: still off")
	T.stub.time = 1365
	Orders.Tick(bots[1])
	T.eq(reason(), "tormentor_cooldown", "over, but an ended order rests the bots' own call for 90 s")
	-- Then somebody sees it again.
	T.stub.time = 1395
	Orders.Tick(bots[1])
	bots[2].tormentor_state = true
	T.eq(reason(), "state_false_or_conditions_unmet", "it waits for a new ping, the old go does not count")
	T.stub.time = 1397
	ping(TORMENTOR.x + 100, TORMENTOR.y, false)
	T.eq(reason(), "do_tormentor", "clicked on it: go")
end)

T.test("human orders: an X-ping reads the world: an unseen Roshan, a tower, an enemy hero", function()
	local Orders, ping, world = AtThePit(800)
	-- Roshan in the creep list, but out of our sight: he can't be clicked.
	local roshan = NewRoshan(-2950, 2300)
	roshan.CanBeSeen = function()
		return false
	end
	world.neutrals = { roshan }
	ping(-2950, 2300, false)
	T.eq(Printed("x-ping kind=danger roshDist=- roshSeen=no "), 1, "an unseen Roshan")
	-- Their tower: 360 from it is danger, 200 a click on it (its click radius: 350).
	world.enemyBuildings = {
		T.stub.newUnit({
			name = "npc_dota_badguys_tower1_top",
			team = TEAM_DIRE,
			loc = Vector(-5000, 6000, 0),
			hero = false,
		}),
	}
	T.stub.time = 810
	ping(-4640, 6000, false)
	T.eq(Printed("x-ping kind=danger "), 2, "360 from the tower")
	T.eq(
		Printed(" building=badguys_tower1_top buildingDist=360 clickR=350 campDist=- heroDist=-"),
		1,
		"its name, distance and click radius"
	)
	T.eq(Orders.state.order, nil, "no push order")
	T.stub.time = 820
	ping(-4800, 6000, false)
	T.eq(Printed("x-ping kind=push "), 1, "200 from the tower")
	T.eq(Orders.state.order.kind, "push", "a push order")
	-- Their Ancient: 272 from its centre is still a click on it. Away from the stub's enemy heroes (around 4800, 4850), or
	-- the ping is about one of them.
	world.enemyBuildings = {
		T.stub.newUnit({
			name = "npc_dota_badguys_fort",
			team = TEAM_DIRE,
			loc = Vector(5500, -5000, 0),
			hero = false,
		}),
	}
	T.stub.time = 825
	ping(5228, -5000, false)
	T.eq(Printed("x-ping kind=push "), 2, "272 from their Ancient")
	T.eq(Printed(" building=badguys_fort buildingDist=272 "), 1, "the Ancient's name and distance")
	-- An enemy hero by an X-ping at the pit: still an order on him, and Roshan is not called off by it.
	Orders.state.callOffs.rosh = nil
	GetUnitList(UNIT_LIST_ENEMY_HEROES)[1]._loc = Vector(-2482, 2862, 0)
	T.stub.time = 830
	ping(-2482, 2662, false)
	T.eq(Printed("x-ping kind=gank "), 1, "an enemy hero 200 from it")
	T.eq(Printed(" heroDist=200"), 1, "his distance")
	T.eq(Orders.RoshCalledOff(), false, "not called off")
end)

-- Game 276, t=2799: the human pinged the Radiant Ancient (push mid) while the four Dire bots pushed mid at 0.90
-- (`advantage-push lane=2`), 5994-6831 from it. Every bot answered "far" and Earthshaker said "Can't now".
T.test("human orders: a push ping on the lane the bots push already - they obey, no Can't now", function()
	local R = rules()
	local cands = {
		{ id = 1, dist = 5994, state = "ok", core = false, lane = "top", mode = "push-mid", pushLane = "mid" },
		{ id = 2, dist = 6205, state = "ok", core = true, lane = "bot", mode = "push-mid", pushLane = "mid" },
		{ id = 3, dist = 6388, state = "ok", core = false, lane = "bot", mode = "push-mid", pushLane = "mid" },
		{ id = 4, dist = 6831, state = "ok", core = true, lane = "top", mode = "push-mid", pushLane = "mid" },
	}
	local obey, queue, _, decisions = R.PickResponders("push", cands, 5, { lane = "mid", now = 2799, tier = "ask" })
	T.eq(#obey, 4, "all four pushing mid obey")
	T.eq(#queue, 0, "nobody queued")
	T.eq(obey[1], 1, "nearest first")
	T.eq(R.Available(decisions), 4, "four available")
	local facts = { now = 2799, aliveAllies = 5, available = 4, enemiesNear = 2, tier = 4 }
	local verdict = R.Verdict(R.Check("push", "ask", facts), #obey, #queue, "push")
	T.eq(verdict, "go", "the order goes")
	local names = { [1] = "earthshaker", [2] = "necrolyte", [3] = "undying", [4] = "puck" }
	T.eq(
		R.CandsText(decisions, function(id)
			return names[id]
		end),
		"earthshaker:obey:5994:push-mid,necrolyte:obey:6205:push-mid,undying:obey:6388:push-mid,puck:obey:6831:push-mid",
		"the order line shows each bot's mode"
	)
	-- A double ping (force near) takes them too: at the lane.
	obey = R.PickResponders("push", cands, 5, { lane = "mid", now = 2799, tier = "force-near" })
	T.eq(#obey, 4, "force near: the four pushing mid")
	-- A push on another lane is not the ordered one: still far.
	cands[1].pushLane, cands[1].mode = "top", "push-top"
	obey, _, _, decisions = R.PickResponders("push", { cands[1] }, 5, { lane = "mid", now = 2799, tier = "ask" })
	T.eq(#obey, 0, "pushing top: not at mid")
	T.eq(decisions[1].answer, "far", "far")
	-- A defend order is not changed by a push lane.
	obey = R.PickResponders("defend", { cands[2] }, 5, { lane = "mid", now = 2799, tier = "ask" })
	T.eq(#obey, 0, "a defend order: the push lane does not count")
end)

-- Game 276, t=2802: a refusal that is only "far" says no "Can't now"; a named mode, dead, low or retreating still do.
T.test("human orders: the nearest refuser's line - nothing when only far and idle", function()
	local R = rules()
	T.eq(R.RefuserKey("ok", "far"), nil, "far and idle: no line")
	T.eq(R.RefuserKey("ok", "ignore"), "busy", "near, ignoring with no mode: Can't now as before")
	T.eq(R.RefuserKey("busy:push-top", "far"), "busy-push", "far and pushing another lane: Pushing <lane>")
	T.eq(R.RefuserKey("busy:farm", "far"), "busy-farm", "far and farming: Farming")
	T.eq(R.RefuserKey("dead", "far"), "dead", "dead")
	T.eq(R.RefuserKey("low-hp", "ignore"), "low-hp", "low")
	T.eq(R.RefuserKey("retreat", "far"), "retreat", "retreating")
	T.eq(R.RefuserKey("base", "ignore"), "base", "holding the base")
	T.eq(R.RefuserKey("fight", "far"), "busy-fight", "far and fighting: Fighting")
	T.eq(#R.ReplyPlan("push", "refuse", "nobody-free", { id = 1, key = nil }, { now = 2799 }), 0, "no line planned")
	T.eq(R.ReplyPlan("push", "refuse", "nobody-free", nil, { now = 2799 })[1].key, "busy", "nobody at all: as before")
	-- A far bot with no mode still prints as before on the order line.
	T.eq(
		R.CandsText({ { id = 1, state = "ok", dist = 5994, answer = "far" } }, function()
			return "earthshaker"
		end),
		"earthshaker:far:5994",
		"no mode: no fourth field"
	)
end)

-- Game 276, t=2799: a request on the lane a bot pushes already must not lower its push (0.90 advantage push, the
-- request reads 0.75): Orders.PushDesire says keepOwn and push.lua takes the higher one (logged push-own).
T.test("human orders: a push request on the lane a bot pushes keeps the bot's own push desire", function()
	local R = rules()
	T.stub.reset({ hero = "npc_dota_hero_earthshaker" })
	T.stub.time = 1800
	local Orders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
	local bot = GetBot()
	local mode = BOT_MODE_PUSH_TOWER_MID
	bot.GetActiveMode = function()
		return mode
	end
	local order = {
		id = 41,
		kind = "push",
		tier = "ask",
		lane = "mid",
		acked = {},
		bots = { [bot:GetPlayerID()] = { state = "obey", unit = bot } },
	}
	Orders.state.order = order
	local entry = order.bots[bot:GetPlayerID()]
	local desire, keepOwn = Orders.PushDesire(bot, LANE_MID)
	T.ok(desire ~= nil and desire <= R.ASK_DESIRE, "the request's desire")
	T.eq(keepOwn, false, "brought into the push by the order: the order's desire as before")
	entry.ownPush = true
	desire, keepOwn = Orders.PushDesire(bot, LANE_MID)
	T.eq(keepOwn, true, "pushing mid already when pinged: keeps its own")
	T.eq(Orders.PushDesire(bot, LANE_TOP), nil, "another lane: no order desire")
	Orders.NoteOwnPush(bot, LANE_MID, 0.9, desire)
	Orders.NoteOwnPush(bot, LANE_MID, 0.9, desire)
	T.eq(Printed("push-own id=41 lane=mid own=0.90"), 1, "logged once per order")
	T.eq(Printed("use=own"), 1, "its own push is higher")
	-- Through the push mode: at least the order's desire, logged once (here the line above already did).
	entry.ownPushLogged = nil
	bot._level = 20
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local pushDesire = Push.GetPushDesire(bot, LANE_MID)
	T.ok(type(pushDesire) == "number" and pushDesire >= desire - 1e-6, "the push mode reads at least the order")
	T.eq(Printed(" push-own id=41 lane=mid "), 2, "the push mode logged it")
	Push.GetPushDesire(bot, LANE_MID)
	T.eq(Printed(" push-own id=41 lane=mid "), 2, "once per order")
	order.tier = "force-near"
	desire, keepOwn = Orders.PushDesire(bot, LANE_MID)
	T.eq(keepOwn, false, "a forced order sets the desire as before")
	order.tier = "ask"
	mode = BOT_MODE_NONE
	desire, keepOwn = Orders.PushDesire(bot, LANE_MID)
	T.eq(keepOwn, false, "not in the push mode yet: the order's desire as before")
end)

-- Live game 86ce16f, 49:28 (maintainer, 2026-12-30: "yes bot may refuse to prioritize defending lane over
-- roshan/tormentor. reply human with reason"): a Tormentor ping was agreed while Dire's five pushed our bottom lane.
T.test(
	"human orders: the rule of defend first - a real push on our buildings refuses Roshan and the Tormentor",
	function()
		local R = rules()
		local spots = { { x = 0, y = 0 }, { x = 1000, y = 0 }, { x = 0, y = 1500 }, { x = 3000, y = 0 } }
		T.eq(R.FoesNear(spots, { x = 0, y = 0 }, R.DEFEND_FIRST_RADIUS), 3, "three within 1600")
		T.eq(R.FoesNear(spots, nil, R.DEFEND_FIRST_RADIUS), 0, "no spot")
		T.eq(R.DefendFirst({ { lane = "top", name = "goodguys_tower2_top", foes = 2 } }, nil), nil, "two: no real push")
		local push = R.DefendFirst({
			{ lane = "top", name = "goodguys_tower2_top", foes = 3 },
			{ lane = "bot", name = "goodguys_tower1_bot", foes = 4 },
			{ lane = "mid", name = "goodguys_tower1_mid", foes = 4 },
		}, { lane = "top", tier = 2, enemies = 5 })
		T.eq(push.lane, "bot", "the building with the most of them, the first on a tie")
		T.eq(push.at, "goodguys_tower1_bot", "its name")
		T.eq(push.foes, 4, "how many")
		T.eq(push.src, "building", "a building before the forecast")
		T.eq(R.DefendFirst({ { name = "ancient", foes = 3 } }, nil).lane, "base", "the Ancient has no lane")
		-- The Ancient counts from two (the Tormentor mode's base_threatened).
		T.eq(
			R.DefendFirst({ { name = "ancient", foes = 2, need = R.DEFEND_FIRST_ANCIENT_FOES } }, nil).foes,
			2,
			"two at it"
		)
		T.eq(R.DefendFirst({ { name = "ancient", foes = 1, need = R.DEFEND_FIRST_ANCIENT_FOES } }, nil), nil, "one: no")
		local forecast = R.DefendFirst({}, { lane = "bot", tier = 2, enemies = 5 })
		T.eq(forecast.src, "forecast", "the team's own forecast of a hero group")
		T.eq(forecast.at, "forecast-t2", "on our T2")
		T.eq(forecast.lane, "bot", "its lane")
		T.eq(R.DefendFirst({}, { lane = "bot", tier = 2, enemies = 2 }), nil, "two heroes at a wave: no")
		local ask = { now = 2968, aliveAllies = 5, available = 4, enemiesNear = 0, defendFirst = forecast }
		T.eq(select(2, R.Check("tormentor", "ask", ask)), "defend-first", "the Tormentor: defend first")
		T.eq(select(2, R.Check("rosh", "ask", ask)), "defend-first", "Roshan too")
		T.eq(R.Check("tormentor", "force-near", ask), "go", "a repeated ping forces it")
		T.eq(R.Check("push", "ask", ask), "go", "a push ping is not held")
		ask.baseUnderAttack = true
		T.eq(select(2, R.Check("rosh", "ask", ask)), "base-under-attack", "a base siege says so first")
		T.ok(R.RefusalBlocksGo("refuse", "defend-first"), "no go for the Tormentor mode's own call either")
		T.ok(not R.RefusalBlocksGo("refuse", "busy"), "a busy refusal still is one")
		local plan =
			R.ReplyPlan("rosh", "refuse", "defend-first", nil, { now = 2968, lastRefusalAt = {}, whyLane = "bot" })
		T.eq(plan[1].key, "defend-first", "the reason")
		T.eq(plan[1].lane, "bot", "with its lane")
		T.eq(plan[1].delay, R.INSIST_SECONDS, "it waits for an insist")
		local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
		T.eq(Lines.Get("en", "defend-first", "", 0, { lane = "mid" }), "Defend mid first", "the line")
		T.eq(Lines.Get("en", "defend-first", "", 0, { lane = "base" }), "Defend the base first", "at the base")
		for _, locale in ipairs({ "zh", "ru", "ja", "id" }) do
			local line = Lines[locale]["defend-first"]
			T.ok(line ~= nil and string.find(line, "{lane}", 1, true) ~= nil, locale .. ": a line with its lane")
			T.ok(Lines[locale].lane_base ~= nil, locale .. ": the base's word")
			local text = Lines.Get(locale, "defend-first", "", 0, { lane = "mid" })
			T.ok(string.find(text, Lines[locale].lane_mid, 1, true) ~= nil, locale .. ": " .. text)
		end
	end
)

T.test("human orders: Roshan pinged while three of them hit our tower - Defend mid first, an insist goes", function()
	local Orders, ping, _, _, bots = AtThePit(1300)
	T.stub.towers[TEAM_RADIANT][TOWER_MID_2] = T.stub.newUnit({
		name = "npc_dota_goodguys_tower2_mid",
		team = TEAM_RADIANT,
		loc = Vector(-1500, -1500, 0),
		hero = false,
	})
	local enemies = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	local away = {}
	for i, enemy in ipairs(enemies) do
		away[i] = enemy._loc
	end
	local function push(on)
		for i = 1, 3 do
			enemies[i]._loc = on and Vector(-1500 + i * 200, -1500, 0) or away[i]
		end
	end
	push(true)
	ping(-2984, 2349, true)
	T.eq(Printed("verdict=refuse why=defend-first"), 1, "refused")
	T.eq(
		Printed("refuse id=1 kind=rosh why=defend-first lane=mid at=goodguys_tower2_mid foes=3 src=building when=ping"),
		1,
		"logged"
	)
	T.eq(Orders.state.order, nil, "no order")
	T.eq(#Orders.state.replies, 1, "one line")
	T.eq(Orders.state.replies[1].text, "Defend mid first", "the reason, with the lane")
	-- The same ping again within 3 s forces it.
	T.stub.time = 1300.5
	ping(-2984, 2349, true)
	T.eq(Orders.state.order.kind, "rosh", "an insist goes")
	T.eq(Printed("reply=defend-first why=forced"), 1, "the reason is dropped")
	-- A forced order is not ended by the push.
	T.stub.time = 1302
	Orders.Tick(bots[1])
	T.eq(Orders.state.order.tier, "force-near", "still running")
	T.eq(Printed("when=walk"), 0, "not ended")
end)

T.test("human orders: a push on our buildings during the walk ends a Roshan request, not a running take", function()
	local Orders, ping, _, _, bots = AtThePit(1300)
	T.stub.towers[TEAM_RADIANT][TOWER_BOT_1] = T.stub.newUnit({
		name = "npc_dota_goodguys_tower1_bot",
		team = TEAM_RADIANT,
		loc = Vector(4900, -6100, 0),
		hero = false,
	})
	local enemies = GetUnitList(UNIT_LIST_ENEMY_HEROES)
	local away = {}
	for i, enemy in ipairs(enemies) do
		away[i] = enemy._loc
	end
	local function push(on)
		for i = 1, 3 do
			enemies[i]._loc = on and Vector(4900 - i * 300, -6100, 0) or away[i]
		end
	end
	ping(-2984, 2349, true)
	local order = Orders.state.order
	T.eq(order.kind, "rosh", "nothing pushes: they go")
	push(true)
	T.stub.time = 1300.5
	Orders.Tick(bots[1])
	T.eq(Orders.state.order, order, "the read of the ping is kept for a second")
	T.stub.time = 1301.5
	Orders.Tick(bots[1])
	T.eq(Orders.state.order, nil, "the request is over")
	T.eq(
		Printed("refuse id=1 kind=rosh why=defend-first lane=bot at=goodguys_tower1_bot foes=3 src=building when=walk"),
		1,
		"logged"
	)
	T.ok(Printed("done id=1 kind=rosh why=defend-first") >= 1, "each bot's part ends")
	T.eq(Orders.state.replies[#Orders.state.replies].text, "Defend bot first", "and one bot says why")
	local RoshanWindow = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
	T.eq(RoshanWindow.TeamDropLeft(GetTeam()), 30, "the take drops: the team holds its Roshan calls for 30 s")
	T.eq(Printed("team-drop-hold why=defend-first"), 1, "[SHy-ROSH] team-drop-hold why=defend-first")
	-- A take that runs (one of them hits Roshan) stays.
	push(false)
	T.stub.time = 1320
	ping(-2984, 2349, true)
	order = Orders.state.order
	T.eq(order.kind, "rosh", "they go again")
	local roshan = NewRoshan(-2950, 2300)
	bots[1].GetAttackTarget = function()
		return roshan
	end
	push(true)
	T.stub.time = 1322
	Orders.Tick(bots[1])
	T.eq(Orders.state.order, order, "the take goes on")
	T.eq(order.roshHit, true, "it is running")
end)

T.test(
	"human orders: a push on our buildings during the walk ends a Tormentor request (game 86ce16f, 49:28)",
	function()
		local Orders, ping, _, bots = TormentorTeam(1300)
		T.stub.towers[TEAM_RADIANT][TOWER_TOP_2] = T.stub.newUnit({
			name = "npc_dota_goodguys_tower2_top",
			team = TEAM_RADIANT,
			loc = Vector(-6000, 0, 0),
			hero = false,
		})
		ping(TORMENTOR.x, TORMENTOR.y, true)
		local order = Orders.state.order
		T.eq(order.kind, "tormentor", "nothing pushes: they go")
		for i, enemy in ipairs(GetUnitList(UNIT_LIST_ENEMY_HEROES)) do
			if i <= 4 then
				enemy._loc = Vector(-6000 + i * 250, 300, 0)
			end
		end
		T.stub.time = 1302
		Orders.Tick(bots[1])
		T.eq(Orders.state.order, nil, "the request is over")
		T.eq(
			Printed("kind=tormentor why=defend-first lane=top at=goodguys_tower2_top foes=4 src=building when=walk"),
			1,
			"logged"
		)
		T.ok(Printed("done id=" .. order.id .. " kind=tormentor why=defend-first") >= 1, "each bot's part ends")
		T.eq(Orders.state.replies[#Orders.state.replies].text, "Defend top first", "and one bot says why")
	end
)

-- Game 339 (a1bff8d), t=2495: three Dire heroes at our bottom T2 last seen 7 s before the Roshan ping
-- (`forecast-lane ... enemies=3 seenAge=7`). The read keeps heroes seen within 10 s (maintainer, 2026-12-31).
T.test("human orders: defend first counts a pushing group seen 7 s ago", function()
	local R = rules()
	T.ok(R.DEFEND_FIRST_SEEN > 7, "a group seen 7 s ago still counts")
	T.ok(R.DEFEND_FIRST_SEEN <= 10, "not an old sighting")
end)

-- Maintainer 2027-01-01 on #518: "a bot standing in a push group of 4 or more at an enemy building skips the Tormentor
-- call until the push finishes or breaks". A human's Tormentor request leaves that group's pushers out and one says
-- "Pushing <lane>"; a pusher outside such a group still goes (a Tormentor call needs the team).
T.test("human orders: a Tormentor request skips a push group of 4+ (#518, 2027-01-01)", function()
	local R = rules()
	local state = R.BotState({ alive = true, hp = 0.9, pushGroup = "pushgroup-top", busy = "push-top" })
	T.eq(state, "busy:pushgroup-top", "the push group comes before the mode's busy read")
	T.eq(R.BotState({ alive = true, hp = 0.9, pushGroup = "pushgroup-top" }), "busy:pushgroup-top", "at push 0.28 too")
	T.eq(R.BotState({ alive = true, hp = 0.9, retreating = true, pushGroup = "pushgroup-top" }), "retreat", "retreat")
	T.eq(R.BotState({ alive = true, hp = 0.9, inFight = true, pushGroup = "pushgroup-top" }), state, "at the tower")
	T.eq(R.Answer("tormentor", state), "ignore", "a Tormentor request: stays in the push")
	T.eq(R.Answer("tormentor", "busy:push-top"), "obey", "a pusher outside such a group still goes")
	T.eq(R.Answer("danger", state), "obey", "an X-ping still backs him off")
	T.eq(R.IsPushGroupState(state), true, "the push-group state")
	T.eq(R.IsPushGroupState("busy:push-top"), false, "a plain push")
	T.eq(R.IsDefendState(state), false, "not a tower defence")
	T.eq(R.BusyKey(state), "busy-push", "its line is the push's")
	T.eq(R.RefuserKey(state, "ignore", "push-top"), "busy-push", "the refuser's key")
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	T.eq(Lines.Get("en", R.BusyKey(state), "Leshrac", nil, { lane = "top" }), "Pushing top", "Pushing top")
	-- Four pushers in the group and one free bot: the request gets one.
	local cands = {}
	for i = 1, 4 do
		cands[i] = { id = i, dist = 9000, state = state, core = i <= 2 }
	end
	cands[5] = { id = 5, dist = 6000, state = "ok" }
	local obey, _, _, decisions = R.PickResponders("tormentor", cands, R.Need("tormentor", {}), { tier = "ask" })
	T.eq(#obey, 1, "only the free bot")
	T.eq(obey[1], 5, "the free bot")
	-- The free bot answers the human: the request goes with him (the pushers stay; no refusal line).
	T.eq(R.Available(decisions), 1, "one available")
	local ask = { now = 2069, aliveAllies = 5, available = R.Available(decisions), enemiesNear = 0 }
	T.eq(R.Check("tormentor", "ask", ask), "go", "checked: go")
	T.eq(R.Verdict("go", #obey, 0, "tormentor"), "go", "the free bot goes")
	-- All five in the group: nobody is free, the request is refused and the refuser says "Pushing top".
	cands[5].state = state
	obey, _, _, decisions = R.PickResponders("tormentor", cands, R.Need("tormentor", {}), { tier = "ask" })
	T.eq(#obey, 0, "nobody goes")
	ask.available = R.Available(decisions)
	T.eq(select(2, R.Check("tormentor", "ask", ask)), "nobody-free", "refused: nobody free")
	T.eq(R.RefusalKey("nobody-free", { key = R.RefuserKey(state, "ignore", "push-top") }), "busy-push", "Pushing top")
	-- A repeated (forced) ping still takes them (Rules.ForceAnswer reads no busy state).
	T.eq(R.ForceAnswer({ state = state, hp = 0.9 }), "obey", "forced: they go")
end)
