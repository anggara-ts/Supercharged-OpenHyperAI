-- Lion's Mana Drain (#48): mana for an ally (bots/lib/systems/mana_gift_rules.lua), and no illusion as its target.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ slot = 5 })
	return require(GetScriptDirectory() .. "/lib/systems/mana_gift_rules")
end

T.test("mana gift: one channel gives half of the drain (game file: ally_pct 50, 5 s)", function()
	local R = rules()
	T.near(R.Amount(20, 50, 5), 50, 1e-9, "level 1")
	T.near(R.Amount(120, 50, 5), 300, 1e-9, "level 4")
	T.eq(R.Amount(nil, 50, 5), 0, "no read")
end)

T.test("mana gift: he gives only spare mana, and stops after two refusals", function()
	local R = rules()
	local function why(over)
		local o = { fails = 0, wait = 0, own = 1004, keep = 350, amount = 300 }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return R.OwnWhy(o)
	end
	-- Game 252 (level 18: Earth Spike 150 + Hex 200, a gift of 300).
	T.eq(why(), nil, "44:13: 1004 mana, 704 left")
	T.eq(why({ own = 650 }), nil, "just enough for both disables after it")
	T.eq(why({ own = 597 }), "own-mana", "44:03: 297 left")
	T.eq(why({ amount = 50 }), "small", "level 1 is not worth 5 s")
	T.eq(why({ wait = 5 }), "wait")
	T.eq(why({ fails = 1 }), nil, "one refusal: he may try again")
	T.eq(why({ fails = 2 }), "refused")
end)

T.test("mana gift: only in a quiet place", function()
	local R = rules()
	T.eq(R.PlaceWhy({ enemies = 0, towers = 0 }), nil, "nobody near")
	T.eq(R.PlaceWhy({ enemies = 1, towers = 1, hit = true }), "enemy")
	T.eq(R.PlaceWhy({ enemies = 0, towers = 1 }), "enemy-tower")
	T.eq(R.PlaceWhy({ hit = true }), "hit", "a hero hit him in the last 5 s")
	T.eq(R.PlaceWhy({ hurt = true }), "hurt", "a tower or a creep in the last 2 s")
	T.eq(R.PlaceWhy({ fight = true }), "fight")
	T.eq(R.PlaceWhy({ urgent = "defend" }), "defend")
	T.eq(R.PlaceWhy({ baseSiege = true }), "base-siege")
	T.eq(R.PlaceWhy({ towerSiege = true }), "tower-siege")
end)

T.test("mana gift: what comes before mana", function()
	local R = rules()
	T.eq(R.UrgentWhy({}), nil, "laning, farming, pushing, gathering")
	for _, what in ipairs({ "order", "retreat", "dodge", "attack", "defend", "roshan", "tormentor", "roam" }) do
		T.eq(R.UrgentWhy({ [what] = true }), what)
	end
	T.eq(R.UrgentWhy({ defend = true, order = true }), "order", "a human's order is named first")
end)

T.test("mana gift: the allies low on mana, the emptiest first", function()
	local R = rules()
	local low = R.LowAllies({
		{ mana = 300, maxMana = 1000 },
		{ mana = 100, maxMana = 1000 },
		{ mana = 0, maxMana = 200 },
		{ mana = 0, maxMana = 0 },
		{ mana = 500, maxMana = 1000 },
		{ mana = 499, maxMana = 1000 },
	}, 300)
	T.eq(#low, 3, "a small pool, no pool and half full are out")
	T.eq(low[1].mana, 100, "10% first")
	T.eq(low[2].mana, 300)
	T.eq(low[3].mana, 499, "just under half")
	T.eq(#R.LowAllies(nil, 300), 0)
end)

T.test("mana gift: how long an ally has stood still", function()
	local R = rules()
	local tracks = {}
	local still, watched = R.Stand(tracks, 1, 0, 0, 100)
	T.eq(still, 0, "first look")
	T.eq(watched, 0)
	R.Stand(tracks, 1, 60, 0, 100.5)
	still, watched = R.Stand(tracks, 1, 0, 90, 101)
	T.eq(still, 1, "steps under 100 around one spot are standing")
	still, watched = R.Stand(tracks, 1, 150, 0, 101.5)
	T.eq(still, 0, "150 away: he moved")
	T.eq(watched, 1.5, "but he was watched all the time")
	T.eq(R.Stand(tracks, 1, 150, 40, 102.5), 1, "counted from the new spot")
	T.eq(R.Stand(tracks, 2, 0, 0, 102.5), 0, "another ally has his own count")
	still, watched = R.Stand(tracks, 1, 150, 40, 104)
	T.eq(still, 0, "not looked at for 1.5 s: he may have walked and come back")
	T.eq(watched, 0)
end)

T.test("mana gift: the ally is close, still, free and in peace", function()
	local R = rules()
	local function why(over)
		local o = { dist = 500, range = 600, still = 2, watched = 5 }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return R.AllyWhy(o)
	end
	T.eq(why(), nil)
	T.eq(why({ dist = 700 }), "far")
	T.eq(why({ dist = 700, range = 850 }), nil, "an order sent again may reach further")
	T.eq(why({ running = true }), "moving")
	T.eq(why({ still = 1.5 }), "moving")
	T.eq(why({ still = 1.5, watched = 1.5 }), "looking", "only just noticed: nothing to report yet")
	T.eq(why({ running = true, still = 0, watched = 0, human = true }), nil, "a human may walk: he sees the beam")
	T.eq(why({ running = true, human = true, dist = 700 }), "far", "but within 600")
	T.eq(why({ running = true, human = true, hit = true }), "ally-hit", "and in peace")
	T.eq(why({ busy = true }), "ally-busy")
	T.eq(why({ hit = true }), "ally-hit")
	T.eq(why({ urgent = "attack" }), "ally-attack")
	-- Game 252: Lion with 1004 of 1378 and Sniper with 369 of 1443; Lion with 774 of 1510 and Silencer with 1152 of 2388.
	T.eq(why({ share = 369 / 1443, leftShare = 704 / 1378 }), nil, "Lion keeps the bigger share")
	T.eq(why({ share = 1152 / 2388, leftShare = 474 / 1510 }), "ally-fuller", "he would end emptier than the ally was")
end)

T.test("mana gift: an enemy hero within 2000 now, or lost from sight there within 8 s", function()
	local R = rules()
	local spots = {
		{ x = 0, y = 0, range = R.SAFE_RANGE, why = "enemy" },
		{ x = 500, y = 0, range = R.SAFE_RANGE, why = "ally-enemy" },
		{ x = -1000, y = 0, range = R.TOWER_RANGE, why = "tower-enemy" },
	}
	local function why(x, ago)
		return R.EnemyWhy(spots, { { x = 9000, y = 9000, ago = 0 }, { x = x, y = 0, ago = ago } })
	end
	T.eq(why(1900, 0), "enemy")
	T.eq(select(2, why(1900, 7)), 7, "seen 7 s ago")
	T.eq(why(1900, 7), "enemy")
	T.eq(why(1900, 9), nil, "9 s ago is over")
	T.eq(why(2400, 0), "ally-enemy", "2400 from Lion, 1900 from the ally")
	T.eq(why(-2500, 0), "tower-enemy", "1500 from our tower")
	T.eq(why(-2700, 0), nil)
	T.eq(R.EnemyWhy(spots, {}), nil)
end)

T.test("mana gift: a gift we called off is no refusal", function()
	local R = rules()
	T.eq(R.Refused({ orders = 20 }), true)
	T.eq(R.Refused({ orders = 20, stopWhy = "enemy" }), false, "an enemy came")
	T.eq(R.Refused({ orders = 2 }), false, "something else took over")
end)

T.test("mana gift: what ends a running gift", function()
	local R = rules()
	T.eq(R.StopWhy({ allyAlive = true, allyShare = 0.5 }), nil)
	T.eq(R.StopWhy({ allyAlive = true, allyShare = 0.5, enemyNear = true, urgent = "retreat" }), "enemy")
	T.eq(R.StopWhy({ allyAlive = true, allyShare = 0.5, urgent = "retreat" }), "retreat")
	T.eq(R.StopWhy({ allyAlive = false }), "ally-gone")
	T.eq(R.StopWhy({ allyAlive = true, allyShare = 0.96 }), "full")
end)

T.test("mana gift: the end line says done only for a whole channel", function()
	local R = rules()
	local function why(over)
		local o = { channelled = true, secs = 1, duration = 5, allyAlive = true, allyShare = 0.4, dist = 500 }
		o.breakRange = 1100
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return R.EndWhy(o)
	end
	T.eq(why({ secs = 4.8 }), "done")
	T.eq(why(), "cut", "1 s with the ally still near: another order replaced it")
	T.eq(why({ dist = 1090 }), "range", "the channel breaks at 1100")
	T.eq(why({ dist = 1090, breakRange = 0 }), "cut", "no read of the break distance")
	T.eq(why({ allyShare = 0.97 }), "full")
	T.eq(why({ allyAlive = false }), "ally-gone")
	T.eq(why({ disabled = true }), "disabled")
	T.eq(why({ stopWhy = "enemy", secs = 5 }), "enemy", "our own stop goes first")
	T.eq(why({ channelled = false, secs = 0 }), "no-channel")
end)

-- The hero file with a level 4 Mana Drain, everything else on cooldown. s.orders holds the entity orders.
local function lion()
	local bot = Stub.reset({ slot = 5, time = 600 })
	local ok, X = Stub.load("bots/heroes/hero_lion")
	if not ok then
		error(tostring(X), 0)
	end
	local s = { X = X, bot = bot, orders = {}, channel = false }
	local values = { mana_per_second = 120, ally_pct = 50, duration = 5, break_distance = 1100 }
	local drain = bot:GetAbilityInSlot(2)
	drain.GetSpecialValueInt = function(_, key)
		return values[key] or 0
	end
	drain.GetSpecialValueFloat = drain.GetSpecialValueInt
	drain.GetLevel = function()
		return 4
	end
	drain.GetCastRange = function()
		return 850
	end
	drain.IsFullyCastable = function()
		return not s.channel
	end
	bot.IsChanneling = function()
		return s.channel
	end
	bot.ActionQueue_UseAbilityOnEntity = function(_, ability, target)
		s.orders[#s.orders + 1] = { ability = ability, target = target }
	end
	bot.Action_ClearActions = function(_, stop)
		s.cleared = stop
	end
	-- The stub's nearby list ignores the mode argument: without this every bot next to two allies is in a team fight.
	local nearby = bot.GetNearbyHeroes
	bot.GetNearbyHeroes = function(unit, radius, enemy, mode)
		if mode == BOT_MODE_ATTACK then
			return {}
		end
		return nearby(unit, radius, enemy, mode)
	end
	bot._mana, bot._maxMana = 950, 1000
	s.drain = drain
	-- One think at this time.
	function s.think(at)
		Stub.time = at
		X.SkillsComplement()
	end
	-- Thinks every 0.1 s until he orders the drain, for `seconds` at most; returns whether he did. each(t) runs before
	-- every think.
	function s.gives(seconds, each)
		local from, before = Stub.time, #s.orders
		for i = 0, seconds * 10 do
			if each ~= nil then
				each(from + i / 10)
			end
			s.think(from + i / 10)
			if #s.orders > before then
				return true
			end
		end
		return false
	end
	return s
end

-- Lion with an ally at 10% mana 447 away from him (the slot 5 and slot 1 spots), everybody else far or full.
local function pair()
	local s = lion()
	s.ally = Stub.teams[GetTeam()][1]
	s.enemy = Stub.teams[GetOpposingTeam()][1]
	s.ally._mana, s.ally._maxMana = 100, 1000
	return s
end

local function printedCount(pattern)
	local count = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			count = count + 1
		end
	end
	return count
end
local function printedLine(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

-- He gives nothing for 3 s, and the skip line names the reason.
local function skips(s, why, what, each)
	T.eq(s.gives(3, each), false, what .. ": no gift")
	T.ok(
		printedLine("lion mana%-gift%-skip why=" .. string.gsub(why, "%-", "%%-") .. " ally=juggernaut mana=100/1000"),
		what .. ": why=" .. why .. ", printed " .. tostring(printedLine("mana%-gift%-skip"))
	)
end

T.test("lion: full of mana and safe, he fills an empty ally who stands still, and reports what it got", function()
	local s = pair()
	T.eq(s.gives(1.8), false, "he watches the ally for 2 s first")
	T.eq(printedCount("mana%-gift"), 0, "and prints nothing meanwhile")
	T.eq(s.gives(1), true, "then he gives")
	T.eq(#s.orders, 1, "one order")
	T.eq(s.orders[1].ability, s.drain, "Mana Drain")
	T.eq(s.orders[1].target, s.ally, "on the ally at 10%")
	T.ok(
		printedLine(
			"lion mana%-gift ally=juggernaut mana=100/1000 own=950/1000 dist=447 still=2%.%d allyMode=%S+ walk=no$"
		),
		"start line: " .. tostring(printedLine("mana%-gift "))
	)
	s.channel = true
	s.think(610)
	T.eq(s.cleared, false, "the channel runs on")
	s.channel = false
	s.ally._mana, s.bot._mana = 400, 650
	s.think(610.5)
	T.ok(
		printedLine("mana%-gift%-end ally=juggernaut channel=yes secs=0.5 gained=300 paid=300 why=cut"),
		"0.5 s is no whole channel: " .. tostring(printedLine("mana%-gift%-end"))
	)
	T.ok(printedLine("mana%-gift%-end .* dist=447 mode="), "the slot 5 and slot 1 spots are 447 apart")
end)

-- Starts a gift and its channel at t=610.
local function channelling()
	local s = pair()
	T.eq(s.gives(3), true, "he gives")
	s.channel = true
	s.think(610)
	return s
end
-- The channel ends without an order of ours; the end line's why.
local function endsWith(s, at, why)
	s.channel = false
	s.think(at)
	T.ok(
		printedLine("mana%-gift%-end .* channel=yes .* why=" .. string.gsub(why, "%-", "%%-") .. " "),
		"why=" .. why .. ", printed " .. tostring(printedLine("mana%-gift%-end"))
	)
end

T.test("lion: how a gift ended", function()
	local s = channelling()
	for i = 1, 49 do
		s.think(610 + i / 10)
	end
	T.eq(s.cleared, false, "nothing stops it")
	endsWith(s, 615, "done")

	s = channelling()
	s.ally._loc = s.bot._loc + Vector(1150, 0, 0)
	endsWith(s, 611, "range")

	s = channelling()
	s.bot.IsStunned = function()
		return true
	end
	endsWith(s, 611, "disabled")

	-- Killed at 611, back at 650: the channel lasted 1 s, not 40.
	s = channelling()
	s.think(611)
	endsWith(s, 650, "disabled")
	T.ok(printedLine("mana%-gift%-end .* secs=1.0 "), "counted to the last look")
end)

T.test("lion: an enemy hero near him or near the ally ends a gift", function()
	local s = channelling()
	s.enemy._loc = s.bot._loc + Vector(1000, 0, 0)
	s.think(611)
	T.eq(s.cleared, true, "the channel is stopped")
	endsWith(s, 611.5, "enemy")

	s = channelling()
	s.ally._loc = s.bot._loc + Vector(500, 0, 0)
	s.enemy._loc = s.bot._loc + Vector(1600, 0, 0)
	s.think(611)
	T.eq(s.cleared, true, "1600 from Lion, 1100 from the ally")
	endsWith(s, 611.5, "enemy")
end)

T.test("lion: something urgent for him ends a gift, a push mode does not", function()
	local s = channelling()
	s.bot.GetActiveMode = function()
		return BOT_MODE_PUSH_TOWER_MID
	end
	s.think(611)
	T.eq(s.cleared, false, "pushing: the channel runs on")
	s.bot.GetActiveMode = function()
		return BOT_MODE_DEFEND_TOWER_MID
	end
	s.think(612)
	T.eq(s.cleared, true, "a tower needs him")
	endsWith(s, 612.5, "defend")
end)

T.test("lion: he looks for an ally at most twice a second", function()
	local s = pair()
	local looks, allies = 0, s.X.GiftAllies
	s.X.GiftAllies = function(...)
		looks = looks + 1
		return allies(...)
	end
	s.ally._mana = 900
	for i = 0, 300 do
		s.think(600 + i / 30)
	end
	T.ok(looks >= 15 and looks <= 21, "10 s at 30 thinks a second, looked " .. looks .. " times")
	T.eq(printedCount("mana%-gift"), 0, "nobody is low on mana: no line")
end)

T.test("lion: no gift to an ally who walks or stands 700 away", function()
	local s = pair()
	-- 300 units per second to and fro in front of him.
	skips(s, "moving", "a walking ally", function(t)
		s.ally._loc = s.bot._loc + Vector((t * 300) % 600 - 300, 200, 0)
	end)
	s = pair()
	s.ally._loc = s.bot._loc + Vector(700, 0, 0)
	skips(s, "far", "an ally in cast range but not within 600")
	T.ok(
		printedLine("mana%-gift%-skip why=far .* dist=700 still=0.0 allyMode=%S+ mode=%S+ enemySeen=%-1 keep=0$"),
		"the fields"
	)
end)

T.test("lion: one skip line in 10 s", function()
	local s = pair()
	s.ally._loc = s.bot._loc + Vector(700, 0, 0)
	T.eq(s.gives(25), false)
	T.eq(printedCount("mana%-gift%-skip"), 3, "at 0, 10 and 20 s")
end)

T.test("lion: no gift with an enemy hero within 2000 of him, of the ally, or at our tower", function()
	local s = pair()
	s.enemy._loc = s.bot._loc + Vector(0, 1900, 0)
	skips(s, "enemy", "1900 from Lion")

	s = pair()
	s.ally._loc = s.bot._loc + Vector(500, 0, 0)
	s.enemy._loc = s.bot._loc + Vector(2400, 0, 0)
	skips(s, "ally-enemy", "2400 from Lion, 1900 from the ally")

	s = pair()
	local tower = Stub.newUnit({
		name = "npc_dota_goodguys_tower1_mid",
		team = GetTeam(),
		hero = false,
		loc = s.bot._loc + Vector(0, 1200, 0),
	})
	s.bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and {} or { tower }
	end
	s.enemy._loc = s.bot._loc + Vector(0, 2600, 0)
	skips(s, "tower-enemy", "1400 from our tower next to them")
	s.enemy._loc = s.bot._loc + Vector(0, 3000, 0)
	Stub.time = 620
	T.eq(s.gives(3), true, "1800 from the tower: he gives")
end)

T.test("lion: an enemy lost from sight near them counts for 8 s", function()
	local s = pair()
	local ago = 5
	GetHeroLastSeenInfo = function(playerId)
		if playerId == s.enemy:GetPlayerID() then
			return { { location = s.bot._loc + Vector(0, 1500, 0), time_since_seen = ago } }
		end
		return {}
	end
	skips(s, "enemy", "seen 5 s ago")
	T.ok(printedLine("mana%-gift%-skip why=enemy .* enemySeen=5 keep="), "how long ago")
	ago = 9
	Stub.time = 620
	T.eq(s.gives(3), true, "9 s ago: he gives")
end)

T.test("lion: the last-seen spots are read only when all the rest is fine", function()
	local s = pair()
	local reads, lastSeen = 0, GetHeroLastSeenInfo
	GetHeroLastSeenInfo = function(playerId)
		reads = reads + 1
		return lastSeen(playerId)
	end
	s.ally._loc = s.bot._loc + Vector(700, 0, 0)
	T.eq(s.gives(3), false)
	T.eq(reads, 0, "the ally is too far")
end)

T.test("lion: no gift while he or the ally was hit by a hero in the last 5 s", function()
	local function hitAgo(seconds)
		return function(_, within)
			return within >= seconds
		end
	end
	local s = pair()
	s.bot.WasRecentlyDamagedByAnyHero = hitAgo(4)
	skips(s, "hit", "Lion hit 4 s ago")
	s = pair()
	s.ally.WasRecentlyDamagedByAnyHero = hitAgo(4)
	skips(s, "ally-hit", "the ally hit 4 s ago")
	s = pair()
	s.bot.WasRecentlyDamagedByAnyHero, s.ally.WasRecentlyDamagedByAnyHero = hitAgo(6), hitAgo(6)
	T.eq(s.gives(3), true, "6 s ago: he gives")
end)

T.test("lion: no gift while he or the ally is at something urgent", function()
	local urgent = {
		{ BOT_MODE_ATTACK, "attack" },
		{ BOT_MODE_DEFEND_ALLY, "attack" },
		{ BOT_MODE_ROAM, "attack" },
		{ BOT_MODE_RETREAT, "retreat" },
		{ BOT_MODE_EVASIVE_MANEUVERS, "dodge" },
		{ BOT_MODE_DEFEND_TOWER_TOP, "defend" },
		{ BOT_MODE_ASSEMBLE_WITH_HUMANS, "tormentor" },
		{ BOT_MODE_TEAM_ROAM, "roam", true },
	}
	local s = pair()
	for _, who in ipairs({ "bot", "ally" }) do
		for _, case in ipairs(urgent) do
			local unit, prefix = s[who], who == "ally" and "ally-" or ""
			unit.GetActiveMode = function()
				return case[1]
			end
			unit._attackTarget = case[3] and s.enemy or nil
			skips(s, prefix .. case[2], who .. " in mode " .. case[1])
			unit.GetActiveMode, unit._attackTarget = nil, nil
			Stub.printed = {}
			Stub.time = Stub.time + 20
		end
	end
	T.eq(#s.orders, 0, "not one order")
end)

T.test("lion: laning, farming, pushing, gathering and a roam without a target are quiet moments", function()
	local quiet = {
		BOT_MODE_LANING,
		BOT_MODE_FARM,
		BOT_MODE_PUSH_TOWER_MID,
		BOT_MODE_ASSEMBLE,
		BOT_MODE_ROSHAN,
		BOT_MODE_TEAM_ROAM,
		BOT_MODE_RUNE,
	}
	for _, mode in ipairs(quiet) do
		local s = pair()
		for _, unit in ipairs({ s.bot, s.ally }) do
			unit.GetActiveMode = function()
				return mode
			end
		end
		T.eq(s.gives(3), true, "mode " .. mode)
	end
end)

T.test(
	"lion: he gives while the team walks to Roshan or gathers there, not once the take has begun (game 252)",
	function()
		local s = pair()
		for _, who in ipairs({ "bot", "ally" }) do
			local unit, prefix = s[who], who == "ally" and "ally-" or ""
			unit.GetActiveMode = function()
				return BOT_MODE_ROSHAN
			end
			unit._roshCommitUntil = Stub.time + 25
			skips(s, prefix .. "roshan", who .. " committed to the take")
			unit._roshCommitUntil = nil
			Stub.printed, Stub.time = {}, Stub.time + 20
			local roshan = Stub.newUnit({ name = "npc_dota_roshan", team = TEAM_NEUTRAL, loc = Vector(9000, 9000, 0) })
			unit._attackTarget = roshan
			skips(s, prefix .. "roshan", who .. " hits Roshan")
			unit._attackTarget = nil
			Stub.printed, Stub.time = {}, Stub.time + 20
			T.eq(s.gives(3), true, who .. " still walks there: he gives")
			s.think(Stub.time + 2)
			Stub.printed, Stub.time = {}, Stub.time + 25
			unit.GetActiveMode = nil
		end
	end
)

T.test(
	"lion: he keeps one Earth Spike and one Hex, and is never emptier than the ally was (game 252, 44:13)",
	function()
		local s = pair()
		for slot, cost in pairs({ [0] = 150, [1] = 200 }) do
			local ability = s.bot:GetAbilityInSlot(slot)
			ability.IsTrained = function()
				return true
			end
			ability.GetManaCost = function()
				return cost
			end
		end
		T.eq(s.X.GiftKeep(), 350, "Earth Spike level 4 and Hex level 3 (npc_dota_hero_lion.txt)")
		s.bot._mana, s.bot._maxMana = 597, 1378
		s.ally._mana, s.ally._maxMana = 369, 1443
		T.eq(s.gives(3), false, "597 mana: 297 would be left")
		T.ok(printedLine("mana%-gift%-skip why=own%-mana .* keep=350"), tostring(printedLine("mana%-gift%-skip")))
		Stub.printed, Stub.time = {}, Stub.time + 20
		s.bot._mana, s.ally._mana = 774, 660
		T.eq(s.gives(3), false, "774 mana: 34% would be left, the ally has 46%")
		T.ok(printedLine("mana%-gift%-skip why=ally%-fuller "), tostring(printedLine("mana%-gift%-skip")))
		Stub.time = Stub.time + 20
		s.bot._mana, s.ally._mana = 1004, 369
		T.eq(s.gives(3), true, "1004 mana, the ally at 26%: he gives")
	end
)

T.test("lion: a human's hero has no bot mode that could stop a gift", function()
	local s = pair()
	s.ally.IsBot = function()
		return false
	end
	s.ally.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	T.eq(s.gives(3), true)
	T.ok(printedLine("mana%-gift ally=juggernaut .* allyMode=human walk="), tostring(printedLine("mana%-gift ")))
end)

-- Maintainer, 2026-12-25: "yes when walking nearby. the mana gift won't break as long as inside the range".
T.test("lion: a human near him gets mana while he still walks; if he walks on, the next one waits 20 s", function()
	local s = pair()
	s.ally.IsBot = function()
		return false
	end
	-- 300 units per second to and fro in front of him.
	T.eq(
		s.gives(3, function(t)
			s.ally._loc = s.bot._loc + Vector((t * 300) % 600 - 300, 200, 0)
		end),
		true,
		"he does not wait until the human stands"
	)
	T.ok(printedLine("mana%-gift ally=juggernaut .* allyMode=human walk=yes$"), tostring(printedLine("mana%-gift ")))
	-- The channel runs for a second, then the human is 1150 away.
	local at = Stub.time
	s.channel = true
	for i = 1, 10 do
		s.think(at + i / 10)
	end
	s.ally._loc = s.bot._loc + Vector(1150, 0, 0)
	s.channel = false
	s.think(at + 1.1)
	T.ok(printedLine("mana%-gift%-end .* why=range .* walk=yes$"), tostring(printedLine("mana%-gift%-end")))
	-- Back beside Lion.
	s.ally._loc = s.bot._loc + Vector(300, 0, 0)
	T.eq(s.gives(15), false, "no second beam behind him at once")
	Stub.time = at + 22
	T.eq(s.gives(3), true, "20 s later again")
end)

T.test("lion: no gift while he or the ally carries out a human's order", function()
	for _, slot in ipairs({ "order", "danger" }) do
		local s = pair()
		local state = require(GetScriptDirectory() .. "/lib/systems/human_orders").state
		local entry = { state = "obey", unit = s.ally }
		state[slot] = { bots = { [s.ally:GetPlayerID()] = entry } }
		skips(s, "ally-order", "the ally obeys a human (" .. slot .. ")")
		state[slot] = { bots = { [s.bot:GetPlayerID()] = entry } }
		Stub.time = 620
		skips(s, "order", "Lion obeys a human (" .. slot .. ")")
		entry.state = "done"
		Stub.time = 640
		T.eq(s.gives(3), true, "the order is over: he gives")
	end
end)

T.test("lion: no gift while our base or a tower near them is under siege", function()
	local s = pair()
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.Utils.GameStates = Fu.Utils.GameStates or {}
	Fu.Utils.GameStates.baseSiege = { at = 598, n = 3 }
	skips(s, "base-siege", "enemies at our base 2 s ago")
	Stub.time = 620
	T.eq(s.gives(3), true, "22 s ago: he gives")

	s = pair()
	local tower = Stub.newUnit({
		name = "npc_dota_goodguys_tower1_mid",
		team = GetTeam(),
		hero = false,
		loc = s.bot._loc + Vector(0, 900, 0),
	})
	local creep = Stub.newUnit({ team = GetOpposingTeam(), loc = s.bot._loc + Vector(0, 1100, 0) })
	s.bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and {} or { tower }
	end
	s.bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return enemy and { creep } or {}
	end
	creep._attackTarget = tower
	skips(s, "tower-siege", "a lane creep hits our tower")
	creep._attackTarget = nil
	Stub.time = 620
	T.eq(s.gives(3), true, "a creep that only walks by: he gives")
end)

T.test("lion: a reason that comes up before the channel calls the gift off", function()
	local s = pair()
	T.eq(s.gives(3), true, "he gives")
	local sent, at = #s.orders, Stub.time
	s.enemy._loc = s.bot._loc + Vector(1000, 0, 0)
	s.cleared = nil
	s.think(at + 0.1)
	T.eq(s.cleared, false, "the order is taken back")
	s.enemy._loc = Vector(5000, 5000, 0)
	s.think(at + 0.3)
	s.think(at + 2)
	T.eq(#s.orders, sent, "and not sent again")
	T.ok(
		printedLine("mana%-gift%-end .* channel=no .* why=enemy .* refused=0"),
		"no refusal: " .. tostring(printedLine("mana%-gift%-end"))
	)
end)

T.test("lion: the game refuses the order twice, then he stops asking", function()
	local s = pair()
	for step = 0, 400 do
		s.think(600 + step * 0.2)
	end
	T.ok(printedLine("mana%-gift%-end .* channel=no .* refused=2"), "the second refusal")
	local sent = #s.orders
	T.ok(sent > 0 and sent <= 20, "two short tries, got " .. sent .. " orders")
	T.ok(printedLine("mana%-gift%-skip why=refused "), "the skip line says so")
end)

T.test("lion: an enemy illusion is no Mana Drain target", function()
	local s = lion()
	local image = Stub.teams[GetOpposingTeam()][1]
	image._loc = s.bot._loc + Vector(400, 0, 0)
	image.HasModifier = function(_, name)
		return name == "modifier_illusion"
	end
	s.X.SkillsComplement()
	T.eq(#s.orders, 0, "no order at an image at full health (he drained it for 5 s before)")
end)

T.test("lion: the drain line shows how far the target is from the real hero", function()
	local s = lion()
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = Vector(400, 0, 0)
	-- The engine last saw the real one 700 away from this unit.
	local lastSeen = GetHeroLastSeenInfo
	GetHeroLastSeenInfo = function()
		return { { location = Vector(1100, 0, 0), time_since_seen = 0.1 } }
	end
	s.X.LogDrainTarget(enemy)
	s.X.LogDrainTarget(enemy)
	GetHeroLastSeenInfo = lastSeen
	local count = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "lion drain%-target target=.* realDist=700 seen=0.1") then
			count = count + 1
		end
	end
	T.eq(count, 1, "one line per cast")
end)
