-- bots/lib/systems/techies_blast_rules.lua (#376): Blast Off to save an ally and onto two heroes without a kill.
-- Numbers from the sparring game t=2065-2071: Techies 0.87 HP, Viper rooted at 0.65 and hit by Beastmaster and
-- Earthshaker (2v2), `blast-skip why=no-kill`, Viper died at t=2071.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	return require(GetScriptDirectory() .. "/lib/systems/techies_blast_rules")
end

local function pair(ok, why)
	return tostring(ok) .. " " .. tostring(why)
end

T.test("techies blast: save an ally being hit", function()
	local R = load()
	local function save(over)
		local o = {
			techiesHp = 0.87,
			allyHp = 0.65,
			allyDisabled = true,
			hitters = 2,
			caught = 2,
			allyDist = 300,
			allies = 2,
			enemies = 2,
		}
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return pair(R.Save(o))
	end
	T.eq(save(), "true save", "t=2067: Viper rooted at 0.65, both hitters caught, 2v2")
	T.eq(save({ allyDisabled = false, allyHp = 0.57 }), "true save", "t=2067 later: Viper at 0.57")
	T.eq(save({ allyDisabled = false }), "false ally-ok", "0.65 and free: she can walk")
	T.eq(save({ caught = 1 }), "true save", "one hitter caught is enough")
	T.eq(save({ caught = 0 }), "false no-catch", "the landing stuns nobody")
	T.eq(save({ hitters = 0 }), "false not-hit", "nobody on her")
	T.eq(save({ techiesHp = 0.34 }), "false low-hp", "Techies too low for the 20% cost")
	T.eq(save({ allies = 2, enemies = 5 }), "false outnumbered", "into three more enemies")
	T.eq(save({ allies = 2, enemies = 4 }), "true save", "two more enemies still allowed")
	T.eq(save({ allyDist = 1300 }), "false ally-far", "ally too far from the landing")
end)

T.test("techies blast: onto two heroes without a kill", function()
	local R = load()
	local function go(over)
		local o = { techiesHp = 0.87, enemiesIn = 2, near = 3, enemies = 2 }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return pair(R.Initiate2(o))
	end
	T.eq(go(), "true initiate-2", "two heroes in the radius, three of ours within 600 of the landing")
	T.eq(go({ enemiesIn = 1 }), "false one-hero", "one hero in the radius")
	T.eq(go({ enemies = 4 }), "false outnumbered", "four enemies near: three of ours plus Techies is not more")
	T.eq(go({ techiesHp = 0.3 }), "false low-hp", "Techies too low")
	-- Game 138 deaths after initiate-2 at equal numbers (Techies counted within 1200): now Techies is left out and
	-- only allies within 600 count; with Techies our side must be larger (near >= enemies).
	T.eq(go({ near = 1, enemies = 2 }), "false outnumbered", "t=248: 2v2 with Techies counted, dead at 254")
	T.eq(go({ near = 2, enemies = 3 }), "false outnumbered", "t=1444: 3v3 with Techies counted, dead at 1447")
	T.eq(go({ near = 3, enemies = 3 }), "true initiate-2", "3 others near plus Techies against 3: our side larger")
	T.eq(go({ near = 2, enemies = 2 }), "true initiate-2", "3v2 with Techies counted: two others near the landing")
	T.eq(go({ near = 4, enemies = 2 }), "true initiate-2", "t=2335: five of ours, two of theirs")
	T.eq(go({ near = 0, enemies = 2 }), "false outnumbered", "nobody of ours near the landing")
end)

T.test("techies blast: initiate-2 under a tower only when the tower is low", function()
	local R = load()
	local function blocks(towerDist, towerHp)
		return R.TowerBlocks({ towerDist = towerDist, towerHp = towerHp, allies = 3, lowOnly = true })
	end
	-- Game 138: the block lifted by three of ours (Techies counted) on each of these, and he died after 1350 and 1444.
	T.eq(blocks(784, 0.39), true, "t=1217-1218: tower at 0.39")
	T.eq(blocks(630, 0.53), true, "t=1349-1350: tower at 0.53, dead at 1353")
	T.eq(blocks(167, 1.0), true, "t=1443-1444: full-HP Dire mid T2, dead at 1447")
	T.eq(blocks(109, 0.93), true, "t=2850: tower at 0.93")
	T.eq(blocks(630, 0.2), false, "a tower below 25% still lifts it")
	T.eq(blocks(1000, 1.0), false, "tower out of reach")
	T.eq(
		R.TowerBlocks({ towerDist = 630, towerHp = 0.53, allies = 3 }),
		false,
		"save and channel: three of ours lift it"
	)
end)

-- Game 138: 5 `escape-not-cast` lines (t=370, 756, 2280, 2951, 3180) with stun/hex/silence false and no reason.
T.test("techies blast: why an escape Blast Off was not cast", function()
	local R = load()
	local function why(over)
		local o = { alive = true, age = 1.6, mana = 500, cost = 175, dist = 900, range = 1000 }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return tostring(R.EscapeMissWhy(o))
	end
	T.eq(why({ age = 50 }), "nil", "t=2280: 50 s after the t=2230 order, after his death and respawn: stale")
	T.eq(why({ alive = false }), "nil", "dead: nothing to report")
	T.eq(why({ mana = 100 }), "mana", "not enough mana")
	T.eq(why({ disabled = true }), "disabled", "stunned, hexed or silenced")
	T.eq(why({ otherCast = "item_magic_wand" }), "other-cast", "act=6 at t=756, 2951, 3180: another cast, maybe")
	T.eq(why({ dist = 1200 }), "out-of-range", "the spot is past the cast range: a walk first")
	T.eq(why({ rooted = true }), "rooted", "rooted")
	T.eq(why({ moving = true }), "replaced", "t=370 (act=2): a move order replaced it")
	T.eq(why(), "unknown", "nothing seen")
	-- Game 276 t=3078: Weaver killed him a second after the escape order, he bought back at once, and the check at
	-- age 2.4 read him alive at full HP by the fountain (why=unknown dist=798 hp=1.00).
	T.eq(why({ age = 2.4, dist = 798, died = true }), "nil", "t=3078: a death and buyback since the order: stale")
	-- Game 294 t=1525: Blast Off in its cast point at the check (active=techies_suicide act=6); he flew at t=1526.
	T.eq(why({ dist = 912, casting = true }), "nil", "t=1525: the cast point is under way, the cast is coming")
	T.eq(why({ dist = 912, casting = true, disabled = true }), "nil", "in the cast point: no verdict yet")
	-- Game 276 t=1763: retreat, team roam on a sentry ward (#611), retreat again, then idle: still unknown.
	T.eq(why({ dist = 883 }), "unknown", "t=1763: act=1 queue=0, nothing named")
end)

-- Game 132: t=1750 a blast on Keeper of the Light's farming Illuminate 196 from the Dire tower (Techies alone, died at
-- t=1752); t=1067 a blast into his Illuminate with five Dire heroes near (died at t=1069). Maintainer 2026-12-13: any
-- channel, Illuminate included, when the landing is not under an enemy tower and not outnumbered; 1v1 is fine.
T.test("techies blast: onto any channel when the landing is safe", function()
	local R = load()
	local function go(over)
		local o = { allies = 1, enemies = 1, kills = false }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return pair(R.Channel(o))
	end
	T.eq(go(), "true channel", "a lone farming Illuminate, 1v1, no tower")
	T.eq(go({ towerDist = 196, towerHp = 1 }), "false channel-tower", "t=1750 spot: 196 from a full-HP tower, 1v1")
	T.eq(go({ towerDist = 196, towerHp = 1, allies = 3, enemies = 2 }), "true channel", "three of ours lift the tower")
	T.eq(go({ towerDist = 196, towerHp = 0.2 }), "true channel", "the tower below 25%")
	T.eq(go({ allies = 1, enemies = 5 }), "false channel-outnumbered", "t=1067: 1 v 5")
	T.eq(go({ allies = 1, enemies = 2 }), "false channel-outnumbered", "a second enemy hero near him, Techies alone")
	T.eq(go({ allies = 2, enemies = 2 }), "true channel", "2v2")
	T.eq(go({ allies = 1, enemies = 2, kills = true }), "true channel", "the combo kills him: numbers lifted")
	T.eq(go({ towerDist = 196, towerHp = 1, kills = true }), "false channel-tower", "a kill does not lift the tower")
end)

T.test("techies blast: channel kind for the log only", function()
	local R = load()
	T.eq(R.ChannelWorth(true, nil), "tp", "modifier_teleporting")
	T.eq(R.ChannelWorth(false, "item_tpscroll"), "tp", "the TP scroll by name")
	T.eq(R.ChannelWorth(false, "pudge_dismember"), "ult", "a channelled ultimate")
	T.eq(R.ChannelWorth(false, "keeper_of_the_light_illuminate"), "other", "Illuminate")
	T.eq(R.ChannelWorth(false, nil), "other", "the API gave no ability")
end)

T.test("techies blast: no landing under a healthy enemy tower", function()
	local R = load()
	T.eq(R.TowerBlocks({ towerDist = 700, towerHp = 1, allies = 2 }), true, "2v2 under a full-HP tower")
	T.eq(R.TowerBlocks({ towerDist = 1000, towerHp = 1, allies = 2 }), false, "tower out of reach")
	T.eq(R.TowerBlocks({ towerDist = nil, allies = 1 }), false, "no tower")
	T.eq(R.TowerBlocks({ towerDist = 700, towerHp = 0.2, allies = 1 }), false, "tower below 25%")
	T.eq(R.TowerBlocks({ towerDist = 700, towerHp = 1, allies = 3 }), false, "three of ours near")
end)

T.test("techies blast: post-blast mines need a stunned hero near him", function()
	local R = load()
	T.eq(R.PostBlastPlant({ stunnedNear = 0 }), false, "t=1350: only creeps around, heroes 500 away")
	T.eq(R.PostBlastPlant({ stunnedNear = 1 }), true, "one stunned hero near")
end)

-- Games 191-192: the escape spot was 1200 away (cast range + the shared 200 walk-in), so he walked to the range edge and
-- stood in the 1.0 s cast point (`escape-not-cast why=unknown dist=991-999 range=1000`).
T.test("techies blast: the escape spot is inside the real cast range", function()
	local R = load()
	T.eq(R.EscapeDistance(1000), 950, "game data range 1000, 50 inside")
	T.eq(R.EscapeDistance(nil), 950, "no range read: the game data 1000")
	T.eq(R.EscapeDistance(1200), 1150, "a longer range (talent / item) keeps the margin")
	T.ok(R.EscapeDistance(1000) < 1000, "never at or past the edge")
end)

-- Game 192 t=1356: Blast Off ordered at 1356, the flight began about 1358.8 (a walk-in), and the post-blast mine
-- decision (1.75 to 3.5 s after the order) closed before he could make it.
T.test("techies blast: post-blast steps count from the landing seen, not the order", function()
	local R = load()
	local base = { orderAt = 1356, castPoint = 1.0, flight = 0.75 }
	local function landed(o)
		local all = {}
		for k, v in pairs(base) do
			all[k] = v
		end
		for k, v in pairs(o) do
			all[k] = v
		end
		return R.LandedAt(all)
	end
	T.eq(landed({ now = 1357.9, cdRunning = false }), nil, "still walking in: wait")
	T.near(landed({ now = 1359.6, flightAt = 1358.8, cdRunning = true }), 1359.55, 1e-6, "from the flight seen")
	T.near(
		landed({ now = 1358, cdRunning = true }),
		1357.75,
		1e-6,
		"cast but no flight think seen: the nominal landing"
	)
	T.near(
		landed({ now = 1360.5, cdRunning = false }),
		1357.75,
		1e-6,
		"never cast after the grace: the nominal landing"
	)
end)

-- Game 216: 9 of 11 team-fight / engage Blast Offs were followed by his death within 10 s.
T.test("techies blast: team-fight and engage landing check", function()
	local R = load()
	local function fight(over)
		local o = { branch = "fight", near = 2, enemies = 2, towerDist = nil, killsAlone = false }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return pair(R.Fight(o))
	end
	T.eq(fight(), "true fight", "3v2 with Techies counted, no tower")
	T.eq(
		fight({ retreating = true, near = 0, enemies = 5, towerDist = 263, towerHp = 0.26 }),
		"false fight-retreat",
		"t=1413: from retreat mode under the Dire mid T1, dead at 1416"
	)
	T.eq(fight({ towerDist = 263, towerHp = 0.26 }), "false fight-tower", "t=1413 if not retreating: T1 at 0.26")
	T.eq(fight({ towerDist = 263, towerHp = 0.26, near = 4 }), "false fight-tower", "our numbers never lift it")
	T.eq(fight({ towerDist = 263, towerHp = 0.2 }), "true fight", "a tower below 25% does not block")
	T.eq(fight({ near = 0, enemies = 3 }), "false fight-outnumbered", "t=2934: alone against 3, dead at 2936")
	T.eq(fight({ near = 0, enemies = 3, killsAlone = true }), "true fight", "the combo kills on its own: a trade")
	T.eq(fight({ near = 1, enemies = 2 }), "true fight", "2v2 with Techies counted")

	local function engage(over)
		local o = { branch = "initiate", near = 0, enemies = 1, towerDist = nil }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return pair(R.Fight(o))
	end
	T.eq(engage(), "true initiate", "1v1 kill on a lone target")
	T.eq(engage({ near = 0, enemies = 3 }), "false engage-outnumbered", "t=1351: near=0 against 3, dead at 1353")
	T.eq(
		engage({ near = 0, enemies = 3, killsAlone = true }),
		"false engage-outnumbered",
		"only the team-fight branch lifts the numbers on a solo kill"
	)
	T.eq(engage({ branch = "chase", towerDist = 500, towerHp = 0.8 }), "false engage-tower", "chase under a tower")
	T.eq(engage({ towerDist = 500, towerHp = 0.8, near = 2, enemies = 2 }), "true initiate", "3 of ours within 600")
end)

-- 2026-12-25 decision: the "kills alone" lift of the team-fight branch stops at side -2. Game 245: `blast why=fight
-- ... near=0 enemies=4 side=-3 alone=true` (t=989), `near=1 enemies=4 side=-2 alone=true` (t=993), `near=0 enemies=5
-- side=-4 alone=true` (t=1477). Game 246 t=1083: `near=0 enemies=3 side=-2 alone=true`, then `near=0 enemies=5 side=-4
-- alone=true`.
T.test("techies blast: the kills-alone lift is capped at side -2", function()
	local R = load()
	local function fight(near, enemies, killsAlone, branch)
		local ok, why, lifted =
			R.Fight({ branch = branch or "fight", near = near, enemies = enemies, killsAlone = killsAlone })
		return tostring(ok) .. " " .. tostring(why) .. " " .. tostring(lifted)
	end
	T.eq(R.FIGHT_ALONE_SIDE, -2, "the decided cap")
	T.eq(fight(0, 3, true), "true fight true", "game 246 t=1083: side -2 with a solo kill goes, on the lift")
	T.eq(fight(1, 4, true), "true fight true", "game 245 t=993: side -2")
	T.eq(fight(1, 3, true), "true fight true", "side -1 with a solo kill")
	T.eq(fight(0, 4, true), "false fight-outnumbered nil", "game 245 t=989: side -3 is refused")
	T.eq(fight(0, 5, true), "false fight-outnumbered nil", "game 245 t=1477 and game 246 t=1083: side -4 is refused")
	T.eq(fight(1, 2, true), "true fight false", "even numbers: the lift is not what let it through")
	T.eq(fight(2, 2, true), "true fight false", "ahead: no lift used")
	-- Nothing changes without a solo kill.
	T.eq(fight(1, 2, false), "true fight false", "2v2 without a solo kill")
	T.eq(fight(0, 2, false), "false fight-outnumbered nil", "side -1 without a solo kill: refused as before")
	T.eq(fight(0, 3, false), "false fight-outnumbered nil", "side -2 without a solo kill: refused as before")
	T.eq(fight(0, 5, false), "false fight-outnumbered nil", "side -4 without a solo kill: refused as before")
	-- The engage branches never had the lift.
	T.eq(fight(0, 2, true, "initiate"), "false engage-outnumbered nil", "initiate: no lift")
	T.eq(fight(0, 2, true, "chase"), "false engage-outnumbered nil", "chase: no lift")
	T.eq(fight(0, 1, true, "initiate"), "true initiate false", "a 1v1 engage goes as before")
end)

-- The hero script's gate (X.FightGate): the hero the combo kills alone is what lifts the numbers, and the blast line's
-- estimate names him only when that lift was used.
T.test("techies blast: the fight gate takes the solo-kill hero and names it when the lift was used", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	local landing = Vector(0, 0, 0)
	local enemies = T.stub.teams[GetOpposingTeam()]
	T.stub.time = 600
	-- count enemy heroes at the landing, the others far away. 11 s later: a new frame for the per-frame hero list,
	-- and past the skip line's 10 s per reason.
	local function place(count)
		for i, enemy in ipairs(enemies) do
			enemy._loc = i <= count and Vector(50 * i, 0, 0) or Vector(9000, 9000, 0)
		end
		T.stub.time = T.stub.time + 11
	end
	for _, ally in ipairs(T.stub.teams[GetTeam()]) do
		if ally ~= bot then
			ally._loc = Vector(-9000, -9000, 0)
		end
	end
	bot._loc = Vector(-800, 0, 0)
	local target = enemies[1]
	local name = (string.gsub(target:GetUnitName(), "npc_dota_hero_", ""))
	local function skipLines(text)
		local count = 0
		for _, line in ipairs(T.stub.printed) do
			if string.find(line, text, 1, true) then
				count = count + 1
			end
		end
		return count
	end

	place(3)
	T.eq(X.FightGate(landing, "fight", target), true, "side -2 with a solo kill: goes")
	T.ok(
		string.find(bot._blastNote or "", "near=0 enemies=3 side=-2 alone=true", 1, true) ~= nil,
		"the note: " .. tostring(bot._blastNote)
	)
	T.ok(
		string.find(bot._blastEst or "", " killEst=" .. name .. " estCombo=", 1, true) ~= nil,
		"the estimate names him: " .. tostring(bot._blastEst)
	)
	T.ok(string.find(bot._blastEst or "", " estDmg=%d+ estHp=%d+$") ~= nil, tostring(bot._blastEst))

	place(3)
	T.eq(X.FightGate(landing, "fight", nil), false, "side -2 without a solo kill: refused")
	T.eq(skipLines("blast-skip why=fight-outnumbered kind=fight near=0 enemies=3 side=-2 alone=false"), 1, "its skip")

	place(4)
	T.eq(X.FightGate(landing, "fight", target), false, "side -3 with a solo kill: refused")
	T.eq(
		skipLines("blast-skip why=fight-outnumbered kind=fight near=0 enemies=4 side=-3 alone=true"),
		1,
		"the skip line it already had"
	)

	place(1)
	T.eq(X.FightGate(landing, "fight", target), true, "1v1 with a solo kill: goes")
	T.eq(bot._blastEst, " killEst=- estCombo=- estDmg=- estHp=-", "the lift was not used: no estimate")

	place(2)
	T.eq(X.FightGate(landing, "initiate", nil), false, "the engage branch has no lift")
	T.eq(X.FightGate(landing, "initiate", false), false, "nor with a false argument")
	T.eq(
		skipLines("blast-skip why=engage-outnumbered kind=initiate near=0 enemies=2 side=-1 alone=false"),
		1,
		"its skip"
	)
end)

-- 2026-12-25 decision (#376): a team-fight or channel Blast Off lands inside the real cast range, so the cast starts
-- without a walk. Both used to aim up to 1200 away (the 1000 cast range plus the shared 200 walk-in bonus).
T.test("techies blast: how far out a team-fight or channel blast aims", function()
	local R = load()
	T.eq(R.AimDistance(700, 1000), 700, "in range: the wanted spot itself")
	T.eq(R.AimDistance(950, 1000), 950, "at the limit")
	T.eq(R.AimDistance(980, 1000), 950, "the last 50 of the range are left out, as for the escape")
	T.eq(R.AimDistance(1200, 1000), 950, "the old walk-in edge is pulled in")
	T.eq(R.AimDistance(1100, 1200), 1100, "a longer cast range (item) reaches farther")
	T.eq(R.AimDistance(1200, nil), 950, "no range read: the game data 1000")
end)

T.test("techies blast: team-fight and channel landings stay inside the cast range", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	local enemies = T.stub.teams[GetOpposingTeam()]
	T.stub.time = 600
	bot._loc = Vector(-800, 0, 0)
	for _, ally in ipairs(T.stub.teams[GetTeam()]) do
		if ally ~= bot then
			ally._loc = Vector(-9000, -9000, 0)
		end
	end
	-- Enemy heroes at these distances from him, in a line; the others far away. The area search answers their middle.
	-- 11 s later: a new frame for the per-frame hero list, and past the skip line's 10 s.
	local function place(...)
		local dists, sum = { ... }, 0
		for i, enemy in ipairs(enemies) do
			enemy._loc = dists[i] ~= nil and Vector(-800 + dists[i], 0, 0) or Vector(9000, 9000, 0)
			sum = sum + (dists[i] or 0)
		end
		bot.FindAoELocation = function()
			return { count = #dists, targetloc = Vector(-800 + sum / #dists, 0, 0) }
		end
		T.stub.time = T.stub.time + 11
	end
	local function skips(text)
		local count = 0
		for _, line in ipairs(T.stub.printed) do
			if string.find(line, text, 1, true) then
				count = count + 1
			end
		end
		return count
	end

	place(700, 800)
	local landing, caught = X.TeamFightLanding(1200, 1000, 400)
	T.near(GetUnitToLocationDistance(bot, landing), 750, 0.5, "in range: the middle of the two, as before")
	T.eq(#caught, 2, "both caught")

	place(1130, 1230)
	landing, caught = X.TeamFightLanding(1200, 1000, 400)
	T.near(GetUnitToLocationDistance(bot, landing), 950, 0.5, "their middle at 1180 is pulled in to 950")
	T.eq(#caught, 2, "the blast still catches both, 180 and 280 past the landing")

	place(1100, 1360)
	landing = X.TeamFightLanding(1200, 1000, 400)
	T.eq(landing, nil, "pulled in from 1230 it catches one of the two: no blast on this think")
	T.eq(skips("blast-skip why=fight-far"), 1, "and says so")

	place(700)
	T.eq(X.TeamFightLanding(1200, 1000, 400), nil, "one hero is no team-fight blast, as before")
	T.eq(skips("blast-skip why=fight-far"), 1, "with no far line for it")

	place(1180)
	landing = X.ConsiderBlastChannel(enemies[1], 1000, 400)
	T.near(GetUnitToLocationDistance(bot, landing), 950, 0.5, "a channelling hero at 1180: 230 short of him")
	place(700)
	landing = X.ConsiderBlastChannel(enemies[1], 1000, 400)
	T.near(GetUnitToLocationDistance(bot, landing), 700, 0.5, "a channelling hero in range: on him, as before")
end)

-- Game 246 (#376): Blast Off ordered and never cast. `mine-air order=no why=no-flight-seen` after three
-- `blast why=fight` lines in a second (t=1083-1084), after `blast why=channel` (t=1148) and after `blast why=fight`
-- then `blast why=initiate` (t=1841-1842).
T.test("techies blast: why a watched Blast Off order was not cast", function()
	local R = load()
	local function why(over)
		local o = { inPhase = false, queued = 1, delaying = false, age = 0.5, mana = 400, cost = 150 }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return tostring(R.NotCastWhy(o))
	end
	T.eq(why(), "nil", "walking in with the Delay queued behind it: still his")
	T.eq(why({ inPhase = true, queued = 0 }), "nil", "in the cast point: still his")
	T.eq(why({ queued = 2 }), "nil", "the Tazer queued too")
	T.eq(why({ disabled = true }), "nil", "stunned with the order still queued: keep watching")
	T.eq(why({ queued = 0 }), "replaced", "the queue is empty outside the cast point: another order took its place")
	T.eq(why({ delaying = true }), "skipped", "his action is the Delay behind it: the queue went on with no cast")
	T.eq(why({ delaying = true, queued = 0 }), "skipped", "the same with nothing behind the Delay")
	T.eq(why({ queued = 0, disabled = true }), "disabled", "stunned, hexed or silenced is named, not 'replaced'")
	T.eq(why({ delaying = true, disabled = true }), "disabled", "nor 'skipped'")
	T.eq(why({ queued = 0, rooted = true }), "rooted", "Blast Off cannot be cast while rooted")
	T.eq(why({ queued = 0, disabled = true, rooted = true }), "disabled", "the disable is named first")
	T.eq(why({ queued = 0, mana = 100 }), "mana", "the mana went below the cost")
	T.eq(why({ died = true }), "died", "dead: the order says nothing")
	T.eq(why({ died = true, queued = 0, disabled = true }), "died", "dead comes first")
	T.eq(why({ age = 10.5 }), "timeout", "still his after WATCH_MAX")
	T.eq(why({ age = 9.5 }), "nil", "inside WATCH_MAX")
	T.eq(R.OrderIsHis({ inPhase = false, queued = 0 }), false, "nothing queued, no cast point")
	T.eq(R.OrderIsHis({ queued = 1 }), true, "the Delay behind it")
	T.eq(R.OrderIsHis({ inPhase = true, queued = 0, delaying = true }), true, "the cast point counts whatever else")
	T.eq(R.OrderIsHis({ queued = 1, delaying = true }), false, "the Delay is his action: Blast Off is behind him")
end)

T.test("techies blast: which of our scripts' orders took a lost Blast Off's place", function()
	local R = load()
	local function by(watched, orders)
		local lua, pending, late = R.ReplacedBy(watched, orders)
		return lua .. " " .. pending .. " " .. late
	end
	local move = { name = "Action_MoveToLocation", where = "systems/push.lua:1900", t = 10, pending = true }
	local attack = { name = "Action_AttackUnit", where = "systems/defend.lua:2400", t = 10.03, pending = true }
	local late = { name = "Action_UseAbility", where = "heroes/hero_techies.lua:800", t = 10.03, pending = false }
	T.eq(by(true, {}), "none 0 0", "watched and nothing noted: the order was not one of our scripts'")
	T.eq(by(true, nil), "none 0 0", "no list")
	T.eq(by(false, {}), "? 0 0", "our orders could not be noted")
	T.eq(by(true, { move, attack }), "Action_MoveToLocation@systems/push.lua:1900 2 0", "the first one, and how many")
	T.eq(by(true, { late }), "none 0 1", "an order given after it was gone did not replace it")
	T.eq(by(true, { late, attack }), "Action_AttackUnit@systems/defend.lua:2400 1 1", "the late one is counted apart")
	T.eq(by(false, { late }), "? 0 1", "not watched, one late")
	T.eq(by(true, { { name = "Action_ClearActions", t = 3, pending = true } }), "Action_ClearActions@? 1 0", "no line")

	-- Orders from a frame before a think that still saw the Blast Off order did not remove it.
	local kept = R.OrdersSince({ move, attack, late }, 10.03)
	T.eq(#kept, 2, "the two of the last frame")
	T.eq(kept[1], attack, "in the order given")
	T.eq(#R.OrdersSince({ move }, 10), 1, "the same frame is kept")
	T.eq(#R.OrdersSince({ move }, 10.03), 0, "an earlier frame is dropped")
	T.eq(#R.OrdersSince(nil, 10), 0, "no list")

	-- The script position in the text error() gives for a call level (the game cuts the path on the left).
	T.eq(
		R.ScriptPosition("...me\\dota\\scripts\\vscripts\\bots\\lib\\systems\\push.lua:1754: "),
		"systems/push.lua:1754",
		"a module, as the game prints it"
	)
	T.eq(
		R.ScriptPosition("...ota\\scripts\\vscripts\\bots\\ability_item_usage_generic.lua:5506: x"),
		"bots/ability_item_usage_generic.lua:5506",
		"a root script"
	)
	T.eq(R.ScriptPosition("tests/test_x.lua:12: "), "tests/test_x.lua:12", "forward slashes")
	T.eq(R.ScriptPosition("hero_techies.lua:702:"), "hero_techies.lua:702", "no folder in the text")
	T.eq(R.ScriptPosition(""), nil, "a C function has no position")
	T.eq(R.ScriptPosition("[C]: in ?"), nil, "nor this")
	T.eq(R.ScriptPosition(nil), nil, "no text")

	-- At most three lines in five seconds.
	local times = {}
	T.eq(R.NotCastLogSlot(times, 100), true, "the first")
	T.eq(R.NotCastLogSlot(times, 100.4), true, "the second")
	T.eq(R.NotCastLogSlot(times, 100.9), true, "game 246 t=1083-1084: three lost orders in a second all print")
	T.eq(R.NotCastLogSlot(times, 101.2), false, "a fourth within 5 s of the first is left out")
	T.eq(R.NotCastLogSlot(times, 104.8), false, "still within 5 s of the first")
	T.eq(R.NotCastLogSlot(times, 105.2), true, "past 5 s from the first of the three")
	T.eq(#times, 3, "the last three are kept")
	T.eq(R.NotCastLogSlot(times, 105.3), false, "within 5 s of the second")
	T.eq(R.NotCastLogSlot(times, 130), true, "long after")
end)

-- The hero script's watch (X.StartBlastWatch at the order, X.WatchBlastOrder on every spell think): no line when the
-- cooldown runs, one `blast-not-cast` line when the order is gone, and his handle's own order functions back.
T.test("techies blast: a lost Blast Off order prints what replaced it", function()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	local ok, X = T.stub.load("bots/heroes/hero_techies")
	T.ok(ok, tostring(X))
	local bot = T.stub.bot
	local blast = bot:GetAbilityByName("techies_suicide")
	local state = { queued = 1, phase = false, cd = 0, act = 0, stun = false, deaths = 0 }
	bot.NumQueuedActions = function()
		return state.queued
	end
	bot.GetCurrentActionType = function()
		return state.act
	end
	bot.IsStunned = function()
		return state.stun
	end
	blast.IsInAbilityPhase = function()
		return state.phase
	end
	blast.GetCooldownTimeRemaining = function()
		return state.cd
	end
	blast.GetCastRange = function()
		return 1000
	end
	blast.GetManaCost = function()
		return 150
	end
	GetHeroDeaths = function()
		return state.deaths
	end
	-- An order function the test set on his handle before the watch: the watch must call it and put it back.
	local moves = 0
	local function testMove()
		moves = moves + 1
	end
	bot.Action_MoveToLocation = testMove
	bot._loc = Vector(0, 0, 0)
	bot._mana = 500
	local landing = Vector(1400, 0, 0)
	-- How many blast-not-cast lines so far, and the last one.
	local function last()
		local count, line = 0, ""
		for _, printed in ipairs(T.stub.printed) do
			if string.find(printed, "techies blast-not-cast", 1, true) then
				count, line = count + 1, printed
			end
		end
		return count, line
	end
	local function has(line, text)
		return string.find(line, text, 1, true) ~= nil
	end
	local function think()
		T.stub.time = T.stub.time + 1 / 30
		X.WatchBlastOrder()
	end
	local function order(kind, at)
		T.stub.time = at
		state.queued, state.phase, state.cd, state.act = 1, false, 0, 0
		X.StartBlastWatch(kind, landing)
	end
	local function unhooked()
		return rawget(bot, "Action_MoveToLocation") == testMove and rawget(bot, "Action_AttackUnit") == nil
	end

	-- Cast: walk-in, cast point, then the cooldown runs. No line.
	order("fight", 1000)
	T.ok(bot._blastWatch ~= nil, "watching")
	T.ok(rawget(bot, "Action_MoveToLocation") ~= testMove, "his order functions are wrapped")
	T.eq(type(rawget(bot, "Action_AttackUnit")), "function", "all of them")
	think()
	state.phase = true
	think()
	think()
	state.phase, state.cd = false, 30
	think()
	T.eq(bot._blastWatch, nil, "the cooldown runs: the watch is over")
	T.eq((last()), 0, "a cast prints nothing")
	T.ok(unhooked(), "his own order functions are back")

	-- One of our scripts gave an order while Blast Off was still his: it is named, with the line it came from.
	order("fight", 1100)
	think()
	bot:Action_MoveToLocation(Vector(5, 5, 0))
	T.eq(moves, 1, "the order still went out")
	state.queued = 0
	think()
	local count, line = last()
	T.eq(count, 1, "one line")
	T.ok(has(line, " t=1100 techies blast-not-cast why=replaced lua=Action_MoveToLocation@"), line)
	T.ok(
		string.find(line, "@tests/test_techies_blast_rules%.lua:%d+ luaN=1 luaLate=0 kind=fight ") ~= nil,
		"the script line of the order: " .. line
	)
	T.ok(has(line, " phase=no phaseFor=0.00 dist0=1400 dist=1400 range=1000 "), line)
	T.ok(has(line, " queue=0 queueLast=1 "), line)
	T.ok(has(line, " stun=no hex=no silence=no root=no "), line)
	T.ok(has(line, " orders=1 more=0"), line)
	T.eq(bot._blastWatch, nil, "the watch is over")
	T.ok(unhooked(), "his own order functions are back")
	bot:Action_MoveToLocation(Vector(6, 6, 0))
	T.eq(moves, 2, "and they work")

	-- An order of ours in the frame of the Blast Off order itself, before the queue count shows it: named too.
	order("fight", 1150)
	state.queued = 0
	bot:Action_ClearActions(true)
	think()
	count, line = last()
	T.eq(count, 2, "a second line")
	T.ok(has(line, " blast-not-cast why=replaced lua=Action_ClearActions@tests/test_techies_blast_rules.lua:"), line)
	T.ok(has(line, " luaN=1 luaLate=0 kind=fight "), line)

	-- No order of ours while it was his: not our scripts (lua=none). One given after it was gone is counted apart.
	order("channel", 1200)
	think()
	state.phase = true
	think()
	think()
	state.phase, state.queued = false, 0
	bot:Action_MoveToLocation(Vector(7, 7, 0))
	think()
	count, line = last()
	T.eq(count, 3, "a third line")
	T.ok(has(line, " blast-not-cast why=replaced lua=none luaN=0 luaLate=1 kind=channel "), line)
	T.ok(has(line, " phase=yes phaseFor=0.03 "), "the cast point was seen: " .. line)

	-- Ordered again within 3 s of a lost one: orders=2. Stunned when it went: disabled, not replaced.
	order("fight", 1201)
	think()
	state.stun, state.queued = true, 0
	think()
	state.stun = false
	count, line = last()
	T.eq(count, 4, "a fourth line")
	T.ok(has(line, " blast-not-cast why=disabled lua=none "), line)
	T.ok(has(line, " stun=yes "), line)
	T.ok(has(line, " orders=2 more=0"), line)

	-- The queue went on to the Delay behind Blast Off with no cast.
	order("initiate", 1300)
	think()
	state.act = BOT_ACTION_TYPE_DELAY
	think()
	count, line = last()
	T.eq(count, 5, "a fifth line")
	T.ok(has(line, " blast-not-cast why=skipped lua=none "), line)
	T.ok(has(line, " queue=1 queueLast=1 "), line)

	-- He died with the order pending.
	order("save", 1400)
	think()
	state.deaths = 1
	think()
	state.deaths = 0
	count, line = last()
	T.eq(count, 6, "a sixth line")
	T.ok(has(line, " blast-not-cast why=died "), line)

	-- Four lost orders in a second: three lines, the fourth is counted on the next one.
	for i = 0, 3 do
		order("fight", 1500 + i * 0.2)
		state.queued = 0
		think()
	end
	T.eq((last()), 9, "three of the four printed")
	order("fight", 1520)
	state.queued = 0
	think()
	count, line = last()
	T.eq(count, 10, "the next one prints")
	T.ok(has(line, " orders=1 more=1"), line)
	T.ok(unhooked(), "his own order functions are back at the end")
end)

T.test("techies blast: save tower lift counts our heroes within 600", function()
	local R = load()
	-- t=1250: five of ours within 1200 lifted the block under the 34% Dire mid T1; Puck and Techies died.
	T.eq(R.TowerBlocks({ towerDist = 164, towerHp = 0.34, allies = 5 }), false, "old count: 5 within 1200 lifted it")
	T.eq(R.TowerBlocks({ towerDist = 164, towerHp = 0.34, allies = 2 }), true, "two within 600: blocked")
	T.eq(R.FIGHT_ALLY_RADIUS, 600, "the initiate-2 radius")
end)

T.test("techies blast: Soul Ring only when the mana is short", function()
	local R = load()
	local function need(mana, blast, tazer, mine)
		local short, n = R.SoulRingNeeded({ mana = mana, blast = blast, tazer = tazer, mine = mine })
		return tostring(short) .. " " .. tostring(n)
	end
	T.eq(need(1077, 175, 60, 225), "false 460", "t=2121: 1077 mana for a 175 blast")
	T.eq(need(1041, 150, 60, 175), "false 385", "t=1653")
	T.eq(need(722, 125, 60, 175), "false 360", "t=1351")
	T.eq(need(300, 150, 60, 175), "true 385", "short of blast + Tazer + mine")
	T.eq(need(200, 150, 0, 0), "false 150", "Tazer on cooldown, no mine charge: the blast alone")
end)

T.test("techies blast: Sticky Bomb chip keeps Blast Off + Tazer in mana", function()
	local R = load()
	local function chip(mana, cost, blast, tazer)
		local ok, spare, reserve = R.ChipManaOk({ mana = mana, cost = cost, blast = blast, tazer = tazer })
		return tostring(ok) .. " " .. tostring(spare) .. " " .. tostring(reserve)
	end
	-- Live game 2026-12-24, t=3889 (64:49): `tazer ... mp=2265 reserve=235`, Sticky level 4 costs 145 (game files).
	T.eq(chip(2265, 145, 175, 60), "true 1885 235", "t=3889: 2265 mana, plenty left after the bomb")
	-- Lane lines t=187-455: mp=134-226 with reserve=160 (Blast Off 1 = 100, Tazer 60), Sticky level 1 costs 100.
	T.eq(chip(226, 100, 100, 60), "false -34 160", "t=281: 226 mana does not keep Blast Off + Tazer")
	T.eq(chip(260, 100, 100, 60), "true 0 160", "exactly the reserve left: allowed")
	T.eq(chip(259, 100, 100, 60), "false -1 160", "one short: no chip")
	T.eq(chip(160, 100, 0, 60), "true 0 60", "Blast Off not learned: only the Tazer is kept")
	-- Maintainer 2026-12-24: one Proximity Mine is kept too while a charge is up (land mines 125/175/225, game files).
	local function chipMine(mana, cost, blast, tazer, mine)
		local ok, spare, reserve = R.ChipManaOk({ mana = mana, cost = cost, blast = blast, tazer = tazer, mine = mine })
		return tostring(ok) .. " " .. tostring(spare) .. " " .. tostring(reserve)
	end
	T.eq(chipMine(2265, 145, 175, 60, 225), "true 1660 460", "t=3889 with a level 3 mine: still plenty")
	T.eq(chipMine(796, 145, 175, 60, 225), "true 191 460", "20:00 mana covers the combo with a mine")
	T.eq(chipMine(500, 130, 150, 60, 175), "false -15 385", "short of the mine: no chip")
	T.eq(chipMine(500, 130, 150, 60, 0), "true 160 210", "no mine charge: the mine is not kept")
end)
