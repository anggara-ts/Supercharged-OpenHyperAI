-- bots/heroes/hero_primal_beast.lua: no Onslaught into a Glyphed enemy tower's reach (#297 item 28).
local T = ...
local Stub = T.stub

-- Primal Beast with the game file's Onslaught values (npc_dota_hero_primal_beast.txt, 2026-12-11: max_distance 2000,
-- chargeup_time 2.2, max_charge_time 1.7).
local function primalBeast()
	local bot = Stub.reset({ hero = "npc_dota_hero_primal_beast" })
	local onslaught = bot:GetAbilityByName("primal_beast_onslaught")
	onslaught.GetSpecialValueInt = function(_, key)
		return key == "max_distance" and 2000 or 0
	end
	onslaught.GetSpecialValueFloat = function(_, key)
		if key == "max_charge_time" then
			return 1.7
		end
		return key == "chargeup_time" and 2.2 or 0
	end
	local ok, X = Stub.load("bots/heroes/hero_primal_beast")
	if not ok then
		error(tostring(X), 0)
	end
	return X, bot
end

-- An enemy T4 with the game's reach on a hero: 700 + 144 + 24 = 868, at offset from Primal Beast.
local function enemyTower(bot, offset)
	local tower = Stub.newUnit({
		name = "npc_dota_badguys_tower4",
		team = GetOpposingTeam(),
		loc = bot:GetLocation() + offset,
		maxHp = 2600,
		hero = false,
	})
	tower._radius = 144
	tower._glyphed = true
	tower.IsBuilding = function()
		return true
	end
	tower.GetAttackRange = function()
		return 700
	end
	tower.HasModifier = function(self, name)
		return self._glyphed == true and name == "modifier_fountain_glyph"
	end
	Stub.towers[GetOpposingTeam()][TOWER_BASE_1] = tower
	return tower
end

local function printed(text)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, text, 1, true) then
			return true
		end
	end
	return false
end

T.test("primal beast: no Onslaught at a hero under a Glyphed tower (game 240 t=4460, #297 item 28)", function()
	local X, bot = primalBeast()
	-- Game 240: Primal Beast 1513 from Dire's Glyphed T4, the target 1307 from him and about 700 from the tower
	-- (spots fitted to the logged distances).
	local tower = enemyTower(bot, Vector(-1513, 0, 0))
	local target = Stub.newUnit({
		name = "npc_dota_hero_earthshaker",
		team = GetOpposingTeam(),
		loc = tower:GetLocation() + Vector(354, 604, 0),
	})
	T.eq(X.OnslaughtGlyphCheck("engage", target, target:GetLocation(), 1.507), nil, "refused under the Glyph")
	T.ok(printed("onslaught-skip why=glyph-end from=engage tower=badguys_tower4"), "the onslaught-skip line")
	-- The same charge without the Glyph goes when the tower-dive read lets him chase there (decision D5), with no
	-- glyphGap.
	tower._glyphed = false
	X.TowerDiveAllows = function()
		return true, "kill"
	end
	local info = X.OnslaughtGlyphCheck("engage", target, target:GetLocation(), 1.507)
	T.ok(info ~= nil, "no Glyph: cast")
	T.eq(info.why, "engage")
	T.eq(info.glyphGap, nil, "no Glyphed tower")
	T.near(info.len, 1773, 1, "len: the charge may run past the target")
	-- The walk-out's hold on that tower counts while its time runs, even when the modifier reads false.
	bot._glyphLeaveHold = { tower = tower, untilAt = DotaTime() + 3 }
	T.eq(X.OnslaughtGlyphCheck("engage", target, target:GetLocation(), 1.507), nil, "the hold's tower counts")
	bot._glyphLeaveHold = { tower = tower, untilAt = DotaTime() - 1 }
	T.ok(
		X.OnslaughtGlyphCheck("engage", target, target:GetLocation(), 1.507) ~= nil,
		"a hold whose time is up does not"
	)
end)

T.test("primal beast: an Onslaught that stays outside a Glyphed tower's reach goes, with glyphGap", function()
	local X, bot = primalBeast()
	local tower = enemyTower(bot, Vector(-1513, 0, 0))
	-- 953 from him, closing in on the tower to 1429 at most: 561 outside the 868 reach.
	local castLoc = tower:GetLocation() + Vector(1200, 900, 0)
	local info = X.OnslaughtGlyphCheck("farm", nil, castLoc, 1.153)
	T.ok(info ~= nil, "cast")
	T.near(info.glyphGap, 561, 3, "glyphGap: the closest point minus the reach")
	T.eq(info.glyphTower, tower)
	X.LogOnslaughtCast(info)
	T.ok(printed("onslaught-cast why=farm"), "the onslaught-cast line")
	T.ok(printed("glyphGap=561 glyphTower=badguys_tower4") or printed("glyphGap=560 glyphTower=badguys_tower4"))
	-- Straight away from the tower: never refused, no glyphGap.
	local away = X.OnslaughtGlyphCheck("engage", nil, bot:GetLocation() + Vector(1000, 0, 0), 1.2)
	T.ok(away ~= nil and away.glyphGap == nil, "the way out")
end)

-- Decision D5 (goodnight 2027-01-02, #657 item 2). Game 332 t=948-953: the retreat's tower hold on the Radiant top T1
-- still ran (left=8.8) when the engage charge at Techies carried Primal Beast from 1145 to 514 of it, and the
-- tower-dive read said reckless three seconds later.
T.test("primal beast: no engage Onslaught into a tower while the retreat's tower hold runs (decision D5)", function()
	local X, bot = primalBeast()
	local tower = enemyTower(bot, Vector(-1513, 0, 0))
	tower._glyphed = false
	local target = Stub.newUnit({
		name = "npc_dota_hero_techies",
		team = GetOpposingTeam(),
		loc = tower:GetLocation() + Vector(354, 604, 0),
	})
	local asked = 0
	X.TowerDiveAllows = function()
		asked = asked + 1
		return true, "kill"
	end
	local function check(why)
		return X.OnslaughtGlyphCheck(why, target, target:GetLocation(), 1.507)
	end
	bot._towerChaseHold = { tower = tower, name = tower:GetUnitName(), untilTime = DotaTime() + 4 }
	T.eq(check("engage"), nil, "refused while the hold's timer runs")
	T.ok(printed("onslaught-skip why=tower-end from=engage tower=badguys_tower4"), "the skip line")
	T.ok(printed("hold=1 dive=-"), "hold=1, no dive read")
	T.eq(asked, 0, "the hold answers before the dive read")
	-- The retreat may keep another handle of the same tower: matched by its name too.
	bot._towerChaseHold = { tower = {}, name = tower:GetUnitName(), untilTime = DotaTime() + 4 }
	T.eq(check("engage"), nil, "the hold matched by the tower's name")
	-- A paused hold, one in its finish, or one whose time is up: the tower-dive read answers.
	bot._towerChaseHold = { tower = tower, name = tower:GetUnitName(), untilTime = DotaTime() + 4, paused = true }
	T.ok(check("engage") ~= nil, "paused: the dive read lets it go")
	bot._towerChaseHold = { tower = tower, name = tower:GetUnitName(), untilTime = DotaTime() + 4, finish = true }
	T.ok(check("engage") ~= nil, "in its finish: the dive read lets it go")
	bot._towerChaseHold = { tower = tower, name = tower:GetUnitName(), untilTime = DotaTime() - 1 }
	T.ok(check("engage") ~= nil, "time up: the dive read lets it go")
	T.eq(asked, 3, "the dive read was asked for each")
	-- No hold: refused unless the dive read says go.
	bot._towerChaseHold = nil
	X.TowerDiveAllows = function()
		return false, "target-hp"
	end
	Stub.time = Stub.time + 4
	T.eq(check("engage"), nil, "no hold, the dive read says no")
	T.ok(printed("hold=0 dive=target-hp"), "hold=0 and the dive read's why")
	-- The teleport-interrupt and farm charges are not checked against a tower that is not Glyphed.
	T.ok(check("teleport") ~= nil, "teleport interrupt: never refused")
	T.ok(X.OnslaughtGlyphCheck("farm", nil, target:GetLocation(), 1.507) ~= nil, "farm: not checked")
	-- A charge that does not close in on the tower is never refused.
	T.ok(X.OnslaughtGlyphCheck("engage", target, bot:GetLocation() + Vector(1000, 0, 0), 1.2) ~= nil, "the way out")
end)
