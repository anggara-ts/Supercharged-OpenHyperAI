-- Dazzle's Shallow Grave (hero_dazzle.lua X.IsGraveTarget; maintainer, 2026-12-26: "dazzle often used shallow grave on
-- illusion"): our own illusions pass Fu.IsValidHero, so a low-HP image read as an ally about to die.
local T = ...
local Stub = T.stub

T.test("dazzle: Shallow Grave goes on a real ally, never on an illusion", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_dazzle", slot = 5, allies = { "npc_dota_hero_terrorblade" } })
	local ok, X = Stub.load("bots/heroes/hero_dazzle")
	T.ok(ok, tostring(X))
	local ally = nil
	for _, unit in ipairs(Stub.teams[bot:GetTeam()]) do
		if unit ~= bot then
			ally = unit
			break
		end
	end
	T.ok(ally ~= nil, "an ally")
	ally._hp = 0.2 * ally._maxHp
	T.eq(X.IsGraveTarget(ally), true, "the real hero")
	ally.HasModifier = function(_, name)
		return name == "modifier_dazzle_shallow_grave"
	end
	T.eq(X.IsGraveTarget(ally), false, "already graved")
	ally.HasModifier = function()
		return false
	end
	ally.IsIllusion = function()
		return true
	end
	T.eq(X.IsGraveTarget(ally), false, "an illusion of him")
	local logged = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, "dazzle grave-skip why=illusion on=terrorblade hp=0.20", 1, true) then
			logged = logged + 1
		end
	end
	T.eq(logged, 1, "the skip line")
	T.eq(X.IsGraveTarget(nil), false, "no unit")
end)
