-- Spirit Breaker's engage and ally's-target charges (#47 game 100, bots/heroes/hero_spirit_breaker.lua
-- X.NearChargeAllowed): the target is in sight, so no distance or travel-time rule, but the far fight charge's
-- landing check (him + the allies within 1600 of the target against the enemy heroes within 1200 of it) and a log
-- line for every charge that goes or is skipped.
local T = ...
local Stub = T.stub

local function withHero(fn)
	Stub.reset({ hero = "npc_dota_hero_spirit_breaker" })
	local ok, X = Stub.load("bots/heroes/hero_spirit_breaker")
	if not ok then
		error(tostring(X), 0)
	end
	fn(GetBot(), X)
end

-- the printed lines that contain text
local function printed(text)
	local found = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, text, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

-- Stub layout: Radiant (him, slot 1) near (-4900, -4950), Dire's five heroes together near (4900, 4950).
local function dire(slot)
	return Stub.teams[TEAM_DIRE][slot]
end

T.test("spirit breaker: an engage charge into five enemies is skipped and logged", function()
	withHero(function(bot, X)
		local target = dire(1)
		bot._loc = Vector(target._loc.x - 1000, target._loc.y - 1000, 0)
		T.eq(X.NearChargeAllowed("engage", target, nil), false, "1 vs 5 at the landing")
		T.eq(#printed("charge-skip why=outnumbered kind=engage"), 1, "the skip line")
		T.eq(#printed("charge why=engage"), 0, "no charge line")
	end)
end)

T.test("spirit breaker: an engage charge on a lone enemy goes and is logged", function()
	withHero(function(bot, X)
		local target = dire(1)
		for slot = 2, 5 do
			dire(slot)._loc = Vector(-200 * slot, 6000, 0)
		end
		bot._loc = Vector(target._loc.x - 1000, target._loc.y - 1000, 0)
		T.eq(X.NearChargeAllowed("engage", target, nil), true, "1 vs 1 at the landing")
		local lines = printed("charge why=engage")
		T.eq(#lines, 1, "the charge line")
		T.ok(lines[1] ~= nil and string.find(lines[1], "ours=1 enemies=1", 1, true) ~= nil, tostring(lines[1]))
	end)
end)

T.test("spirit breaker: an ally's-target charge counts the allies at the target", function()
	withHero(function(bot, X)
		local target = dire(1)
		local ally = Stub.teams[TEAM_RADIANT][2]
		bot._loc = Vector(target._loc.x - 1200, target._loc.y - 1200, 0)
		T.eq(X.NearChargeAllowed("ally-target", target, ally), false, "him alone vs 5")
		-- the other four Radiant heroes next to the target: 5 vs 5
		for slot = 2, 5 do
			Stub.teams[TEAM_RADIANT][slot]._loc = Vector(target._loc.x - 300, target._loc.y - 100 * slot, 0)
		end
		Stub.time = Stub.time + 1
		T.eq(X.NearChargeAllowed("ally-target", target, ally), true, "5 vs 5")
		T.eq(#printed("charge why=ally-target"), 1, "the charge line")
	end)
end)

-- #136 game 102 t=191: Huskar ganked next to him by Dark Willow and Sniper, no charge. The scene in the middle of the
-- map: him at (-500, 0), the ally at (0, 0), two Dire heroes hitting it from about 1000 away from him.
local function peelScene(bot, X, allyHpLater)
	local ally = Stub.teams[TEAM_RADIANT][2]
	bot._loc = Vector(-500, 0, 0)
	ally._loc = Vector(0, 0, 0)
	local first, second = dire(1), dire(2)
	first._loc = Vector(500, 0, 0)
	second._loc = Vector(500, 200, 0)
	ally.WasRecentlyDamagedByHero = function(_, enemy)
		return enemy == first or enemy == second
	end
	ally._maxHp = 1000
	ally._hp = 760
	Stub.time = 100
	X.SampleAllyHp()
	ally._hp = allyHpLater
	Stub.time = 101
	X.SampleAllyHp()
	return ally, first
end

T.test("spirit breaker: a peel charge for an ally ganked next to him (#136 game 102)", function()
	withHero(function(bot, X)
		-- 760 -> 600 in 1s: dies in about 3.8s
		local _, first = peelScene(bot, X, 600)
		-- #136 game 110: a save / peel needs his side to outnumber them at the landing; a third Radiant hero there (3 v 2)
		Stub.teams[TEAM_RADIANT][3]._loc = Vector(0, 300, 0)
		T.eq(X.ConsiderPeelCharge(), first, "the attacker nearest to the ally")
		local lines = printed("charge why=peel")
		T.eq(#lines, 1, "the charge line")
		T.ok(lines[1] ~= nil and string.find(lines[1], "ally=lina", 1, true) ~= nil, tostring(lines[1]))
		T.ok(lines[1] ~= nil and string.find(lines[1], "hitBy=2", 1, true) ~= nil, tostring(lines[1]))
		T.ok(lines[1] ~= nil and string.find(lines[1], "allyHp=0.60", 1, true) ~= nil, tostring(lines[1]))
	end)
end)

-- #136 game 110 (t=1043 3 v 3, t=2149 2 v 2: peels cancelled why=outnumbered 0.0-0.6s after the cast; t=168 a 2 v 2 peel
-- and his death 4s after landing): no save / peel start at an even landing (ChargeRules.StartLandingWhy).
T.test("spirit breaker: no peel charge into an even landing (#136 game 110)", function()
	withHero(function(bot, X)
		peelScene(bot, X, 600)
		T.eq(X.ConsiderPeelCharge(), nil, "2 v 2 at the landing")
		local lines = printed("charge-skip why=even kind=peel")
		T.eq(#lines, 1, "the skip line")
		T.ok(lines[1] ~= nil and string.find(lines[1], "ours=2 enemies=2", 1, true) ~= nil, tostring(lines[1]))
		T.eq(#printed("charge why=peel"), 0, "no charge line")
	end)
end)

-- #136 game 110 2:48: Dark Willow's Bramble Maze at t=167 around Sniper, the peel onto Sniper at t=168, rooted where he
-- landed at t=170 and dead at t=172. A fresh maze at the landing skips the charge (why=maze); an old one does not.
T.test("spirit breaker: no charge into a fresh Bramble Maze (#136 game 110)", function()
	withHero(function(bot, X)
		local target = dire(1)
		for slot = 2, 5 do
			dire(slot)._loc = Vector(-200 * slot, 6000, 0)
		end
		bot._loc = Vector(target._loc.x - 1000, target._loc.y - 1000, 0)
		Stub.time = 300
		X.NoteEnemyMaze(Vector(target._loc.x + 200, target._loc.y, 0))
		Stub.time = 301
		T.eq(X.NearChargeAllowed("engage", target, nil), false, "a maze cast 1s ago around the target")
		T.eq(#printed("charge-skip why=maze kind=engage"), 1, "the skip line")
		Stub.time = 313
		T.eq(X.NearChargeAllowed("engage", target, nil), true, "13s later the maze is gone")
	end)
end)

T.test("spirit breaker: no peel charge while the ally is not in danger, or the attackers are too close", function()
	withHero(function(bot, X)
		-- 760 -> 750 in 1s, above half: lane harass
		peelScene(bot, X, 750)
		T.eq(X.ConsiderPeelCharge(), nil, "no danger")
		T.eq(#printed("charge-skip why=no-danger kind=peel"), 1, "the skip line")
	end)
	withHero(function(bot, X)
		local _, first = peelScene(bot, X, 600)
		first._loc = Vector(-300, 0, 0)
		dire(2)._loc = Vector(-300, 200, 0)
		T.eq(X.ConsiderPeelCharge(), nil, "both attackers within 600 of him")
		T.eq(#printed("charge-skip why=too-close kind=peel"), 1, "the skip line")
	end)
end)

-- #136 game 102 12:10: `charge why=engage target=lina ... hit=yes hp=0.64`, he landed at 0.24 and died 5s later.
T.test("spirit breaker: no engage charge under 0.65 HP while hit (#136 game 102)", function()
	withHero(function(bot, X)
		local target = dire(1)
		for slot = 2, 5 do
			dire(slot)._loc = Vector(-200 * slot, 6000, 0)
		end
		bot._loc = Vector(target._loc.x - 500, target._loc.y - 500, 0)
		bot._hp = 640
		bot.WasRecentlyDamagedByAnyHero = function()
			return true
		end
		T.eq(X.NearChargeAllowed("engage", target, nil), false, "0.64 HP and hit")
		local lines = printed("charge-skip why=hit-low kind=engage")
		T.eq(#lines, 1, "the skip line")
		T.ok(lines[1] ~= nil and string.find(lines[1], "hp=0.64", 1, true) ~= nil, tostring(lines[1]))
		-- #136 game 110 t=872: the skip holds HIT_LOW_HOLD (1s) after the last hit ages out of the window
		bot.WasRecentlyDamagedByAnyHero = function()
			return false
		end
		Stub.time = Stub.time + 0.5
		T.eq(X.NearChargeAllowed("engage", target, nil), false, "0.5s after the skip: still held")
		-- not hit, and the hold is over: the charge goes
		Stub.time = Stub.time + 1.5
		T.eq(X.NearChargeAllowed("engage", target, nil), true, "0.64 HP, not hit")
	end)
end)

-- #136 game 102: the creep charges had no charge line; a push or farm charge is skipped with an enemy hero seen near.
T.test("spirit breaker: creep charges are logged, and skipped for push and farm with an enemy hero near", function()
	withHero(function(bot, X)
		local creep = Stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, loc = Vector(0, 0, 0) })
		bot._loc = Vector(-300, 0, 0)
		for slot = 1, 5 do
			dire(slot)._loc = Vector(5000 + 100 * slot, 5000, 0)
		end
		T.eq(X.CreepCharge("push", creep), true, "no enemy hero near: charge")
		T.eq(#printed("charge why=push target=npc_dota_creep_badguys_melee"), 1, "the charge line")
		dire(1)._loc = Vector(800, 0, 0)
		Stub.time = Stub.time + 4
		T.eq(X.CreepCharge("farm", creep), false, "an enemy hero seen 1100 away: no farm charge")
		local lines = printed("charge-skip why=enemy-near kind=farm")
		T.eq(#lines, 1, "the skip line")
		T.ok(
			lines[1] ~= nil and string.find(lines[1], "enemiesSeen=1 enemyDist=1100", 1, true) ~= nil,
			tostring(lines[1])
		)
		T.eq(X.CreepCharge("escape", creep), true, "the escape charge is never skipped")
	end)
end)
