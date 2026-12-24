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
