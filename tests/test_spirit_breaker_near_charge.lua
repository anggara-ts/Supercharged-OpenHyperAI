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
		T.eq(X.ConsiderPeelCharge(), first, "the attacker nearest to the ally")
		local lines = printed("charge why=peel")
		T.eq(#lines, 1, "the charge line")
		T.ok(lines[1] ~= nil and string.find(lines[1], "ally=lina", 1, true) ~= nil, tostring(lines[1]))
		T.ok(lines[1] ~= nil and string.find(lines[1], "hitBy=2", 1, true) ~= nil, tostring(lines[1]))
		T.ok(lines[1] ~= nil and string.find(lines[1], "allyHp=0.60", 1, true) ~= nil, tostring(lines[1]))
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
