-- bots/lib/systems/blood_rite_rules.lua and blood_rite.lua: Blood Rite's ring is drawn around the hero it is meant for,
-- and the log says what it caught (#428, game 253).
local T = ...
local Stub = T.stub

-- The share of the way he has done when the ring is drawn: cast point 0.3 of 0.3 + 2.6 s.
local DRAWN = 0.3 / 2.9

local function rules()
	Stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/blood_rite_rules")
end

T.test("blood rite: how far ahead the ring goes", function()
	local R = rules()
	local function lead(path, stability, fleeing)
		return R.Lead(path, stability, fleeing or false, 600, DRAWN)
	end
	T.eq(lead(0, 0.3), 0, "he stands (last hits, at his tower): on him")
	T.eq(lead(40, 1), 0, "a step")
	T.eq(lead(400, 0.3), 100, "he turns all the time: a quarter of the way")
	T.eq(lead(870, 0.3), 150, "at most a quarter of the radius")
	T.eq(lead(500, 0.95), 250, "he walks on: half the way")
	T.eq(lead(870, 0.8), 300, "300 a second: half the radius (it was 600)")
	T.eq(lead(870, 0.95), 435, "straight on: half the way")
	T.near(lead(1179, 1), 500, 0.01, "at most five sixths of the radius")
	T.near(lead(1015, 1, true), 560, 0.5, "he flees at 350 a second: between where it is drawn and where it hits")
	T.eq(lead(1300, 1, true), nil, "at 450 he runs out of any ring")
end)

T.test("blood rite: the target is inside when the ring is drawn, whatever he does", function()
	local R = rules()
	local function centre(path, stability, fleeing)
		return (
			R.Centre({
				us = { x = 0, y = 0 },
				target = { x = 700, y = 0 },
				ahead = { x = 700 + path, y = 0 },
				stability = stability,
				fleeing = fleeing,
				castRange = 1500,
				radius = 600,
				drawnAt = DRAWN,
			})
		)
	end
	for path = 0, 1400, 100 do
		for _, stability in ipairs({ 0, 0.4, 0.5, 0.8, 1 }) do
			local x = centre(path, stability, false)
			T.ok(math.abs(x - 700) <= 550, "path " .. path .. " stability " .. stability .. ": " .. x)
		end
	end
	for path = 0, 1200, 100 do
		local x = centre(path, 1, true)
		T.ok(math.abs(x - (700 + path * DRAWN)) <= 550.01, "fleeing " .. path .. ", drawn: " .. x)
		T.ok(math.abs(x - (700 + path)) <= 550.01, "fleeing " .. path .. ", hit: " .. x)
	end
end)

T.test("blood rite: at the end of the cast range", function()
	local R = rules()
	local function centre(at, path, fleeing)
		return R.Centre({
			us = { x = 0, y = 0 },
			target = { x = at, y = 0 },
			ahead = { x = at + path, y = 0 },
			stability = 1,
			fleeing = fleeing,
			castRange = 1500,
			radius = 600,
			drawnAt = DRAWN,
		})
	end
	local x, y, lead, path = centre(1400, 870, false)
	T.eq(x, 1500, "not further than the range")
	T.eq(y, 0)
	T.eq(lead, 100, "how far it really is from him")
	T.eq(path, 870)
	T.eq((centre(2000, 0, false)), 1500, "he stands 500 out of range: still inside")
	T.eq((centre(2100, 0, false)), nil, "600 out: at the rim, no cast")
	T.ok(centre(800, 1015, true) ~= nil, "fleeing, 800 away")
	T.eq((centre(1300, 1015, true)), nil, "fleeing, 1300 away: he would be out when it hits, close in first")
end)

T.test("blood rite: Bloodseeker's cast on a target and its two log lines", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_bloodseeker", time = 900 })
	local ok, X = Stub.load("bots/heroes/hero_bloodseeker")
	T.ok(ok, tostring(X))
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local enemy = Stub.teams[TEAM_DIRE][1]
	local from = bot:GetLocation()
	local start = Vector(from.x + 700, from.y, 0)
	enemy._loc = start
	enemy.GetExtrapolatedLocation = function(self, seconds)
		return Vector(self._loc.x + 300 * seconds, self._loc.y, 0)
	end
	enemy.GetMovementDirectionStability = function()
		return 1
	end
	Fu.IsGoingOnSomeone = function()
		return true
	end
	Fu.GetProperTarget = function()
		return enemy
	end
	Fu.IsChasingTarget = function()
		return false
	end
	-- The stub calls the slots bloodseeker_ability_1 to 3; the hero file casts Blood Rite from the second.
	local rite = bot:GetAbilityInSlot(1)
	local castable, cooldown = true, 0
	rite.IsFullyCastable = function()
		return castable
	end
	rite.GetCastRange = function()
		return 1500
	end
	rite.GetCooldownTimeRemaining = function()
		return cooldown
	end
	local spots = {}
	bot.ActionQueue_UseAbilityOnLocation = function(_, ability, loc)
		if ability == rite then
			spots[#spots + 1] = loc
		end
	end
	local function count(text)
		local n = 0
		for _, line in ipairs(Stub.printed) do
			if string.find(line, text, 1, true) then
				n = n + 1
			end
		end
		return n
	end
	X.SkillsComplement()
	T.eq(#spots, 1, "one cast")
	T.near(spots[1].x, start.x + 435, 0.01, "435 ahead of him, not 870")
	T.eq(count(" rite why="), 0, "ordered, not cast yet")
	castable, cooldown = false, 14
	Stub.time = 900.3
	X.SkillsComplement()
	local cast = " rite why=chase target=" .. string.gsub(enemy:GetUnitName(), "npc_dota_hero_", "")
	T.eq(count(cast .. " dist=700 path=870 stab=1.00 fleeing=no lead=435 inside=1"), 1, "the cast")
	-- He walks on.
	enemy._loc = Vector(start.x + 870, start.y, 0)
	Stub.time = 902.5
	X.SkillsComplement()
	T.eq(count(" rite-result "), 0, "it has not hit yet")
	Stub.time = 903
	X.SkillsComplement()
	T.eq(
		count(" hit=yes moved=870 inside=1 now=out half=in full=in"),
		1,
		"still inside; a ring on him would have missed"
	)
	T.eq(count(" rite-result "), 1, "once")
end)

-- Games 254 and 255: the target went (an illusion that died) between the order and the cast, and naming it in the cast
-- line threw "Invalid object passed to GetUnitName" out of his whole skill think.
T.test("blood rite: a target gone before the cast is named gone, no error", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_bloodseeker", time = 900 })
	local ok, X = Stub.load("bots/heroes/hero_bloodseeker")
	T.ok(ok, tostring(X))
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local enemy = Stub.teams[TEAM_DIRE][1]
	local from = bot:GetLocation()
	enemy._loc = Vector(from.x + 700, from.y, 0)
	enemy.GetExtrapolatedLocation = function(self)
		return self._loc
	end
	enemy.GetMovementDirectionStability = function()
		return 1
	end
	Fu.IsGoingOnSomeone = function()
		return true
	end
	Fu.GetProperTarget = function()
		return enemy
	end
	Fu.IsChasingTarget = function()
		return false
	end
	local rite = bot:GetAbilityInSlot(1)
	local castable, cooldown = true, 0
	rite.IsFullyCastable = function()
		return castable
	end
	rite.GetCastRange = function()
		return 1500
	end
	rite.GetCooldownTimeRemaining = function()
		return cooldown
	end
	local casts = 0
	bot.ActionQueue_UseAbilityOnLocation = function(_, ability)
		if ability == rite then
			casts = casts + 1
		end
	end
	X.SkillsComplement()
	T.eq(casts, 1, "ordered")
	-- The target is gone: its handle is null and the engine refuses its name.
	enemy.IsNull = function()
		return true
	end
	enemy.GetUnitName = function()
		error("Invalid object passed to GetUnitName.")
	end
	castable, cooldown = false, 14
	Stub.time = 900.3
	local okThink, err = pcall(X.SkillsComplement)
	T.ok(okThink, tostring(err))
	local named = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, " rite why=chase target=gone ", 1, true) then
			named = named + 1
		end
	end
	T.eq(named, 1, "the cast line names it gone")
end)
