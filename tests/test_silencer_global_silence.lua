-- Silencer's Global Silence (#48): the images of an enemy hero are no team fight.
local T = ...
local Stub = T.stub

local function silencer()
	local bot = Stub.reset({ hero = "npc_dota_hero_silencer", time = 600 })
	local ok, X = Stub.load("bots/heroes/hero_silencer")
	if not ok then
		error(tostring(X), 0)
	end
	local ultimate = bot:GetAbilityByName("silencer_global_silence")
	ultimate.IsTrained = function()
		return true
	end
	ultimate.IsFullyCastable = ultimate.IsTrained
	-- The engine's area search sees two heroes at every ally (the stub counts nothing on its own).
	for _, ally in ipairs(Stub.teams[GetTeam()]) do
		ally.FindAoELocation = function(unit)
			return { count = 2, targetloc = unit._loc }
		end
	end
	return X, bot
end

local function place(bot, index, x, isImage)
	local enemy = Stub.teams[GetOpposingTeam()][index]
	enemy._loc = bot._loc + Vector(x, 0, 0)
	enemy.HasModifier = function(_, name)
		return isImage and name == "modifier_illusion"
	end
	return enemy
end

local function printedLine(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

T.test("silencer: two images next to an ally do not draw Global Silence", function()
	local X, bot = silencer()
	place(bot, 1, 500, true)
	place(bot, 2, 600, true)
	T.eq(X.ConsiderR(), 0, "no cast")
	T.ok(printedLine("global%-silence%-skip why=illusions .* real=0 seen=2"), "the skip line names the reason")
end)

T.test("silencer: one real hero and one image are no team fight either", function()
	local X, bot = silencer()
	place(bot, 1, 500, false)
	place(bot, 2, 600, true)
	T.eq(X.ConsiderR(), 0, "no cast")
	T.ok(printedLine("global%-silence%-skip why=illusions .* real=1 seen=2"))
end)

T.test("silencer: two real heroes in the old reach still draw it", function()
	local X, bot = silencer()
	place(bot, 1, 300, false)
	place(bot, 2, 1400, false)
	local desire, why = X.ConsiderR()
	T.ok(desire > 0, "cast")
	T.ok(string.find(tostring(why), "why=teamfight .* real=2 seen=2"), tostring(why))
end)

T.test("silencer: two real heroes too far apart for one circle do not", function()
	local X, bot = silencer()
	place(bot, 1, -700, false)
	place(bot, 2, 700, false)
	T.eq(X.ConsiderR(), 0, "1400 apart: no circle of 600 holds both")
end)
