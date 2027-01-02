-- Beastmaster's current kit (#348; game data 2026-12-11, npc_dota_hero_beastmaster.txt and npc_units.txt): the reworked
-- Summon Raptor's hawks take no orders, while Summon Razorback's boar and the Scepter Thunderhide are controllable.
-- bots/lib/hero/minion_lib/utils.lua routes the Thunderhide to the think that casts its Slam, and
-- bots/lib/hero/minion_lib/illusions.lua (X.OwnerFightTarget) sends the boar and the Thunderhide onto the hero
-- Beastmaster goes on.
local T = ...

local function summon(owner, name, loc)
	return T.stub.newUnit({ name = name, team = owner:GetTeam(), loc = loc, maxHp = 600, hero = false })
end

local function focusLines()
	local count = 0
	for _, line in ipairs(T.stub.printed) do
		if
			string.find(tostring(line), "[SHy-BEASTMASTER]", 1, true)
			and string.find(tostring(line), "summon-focus", 1, true)
		then
			count = count + 1
		end
	end
	return count
end

-- Beastmaster in attack mode on the first enemy hero; returns owner, enemy, the Illusions module.
local function fight()
	local owner = T.stub.reset({ hero = "npc_dota_hero_beastmaster", time = 900 })
	local enemy = T.stub.teams[TEAM_DIRE][1]
	owner.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	owner.GetTarget = function()
		return enemy
	end
	local Illusions = require(GetScriptDirectory() .. "/lib/hero/minion_lib/illusions")
	return owner, enemy, Illusions
end

T.test("beastmaster kit: the Thunderhide is a minion with a spell, the boar one without, neither a hawk", function()
	local owner = T.stub.reset({ hero = "npc_dota_hero_beastmaster", time = 900 })
	local Utils = require(GetScriptDirectory() .. "/lib/hero/minion_lib/utils")
	local thunderhide = summon(owner, "npc_dota_beastmaster_thunderhide", owner:GetLocation())
	local boar = summon(owner, "npc_dota_beastmaster_boar", owner:GetLocation())
	T.ok(Utils.IsMinionWithSkill(thunderhide), "Thunderhide: casts Slam")
	T.ok(not Utils.IsMinionWithNoSkill(thunderhide), "Thunderhide: not the no-spell list")
	T.ok(Utils.IsMinionWithNoSkill(boar), "boar: no castable spell (its poison is passive)")
	T.ok(not Utils.IsHawk(boar) and not Utils.IsHawk(thunderhide), "neither is a hawk")
end)

T.test("beastmaster kit: the boar and the Thunderhide take the hero Beastmaster goes on", function()
	local owner, enemy, Illusions = fight()
	local boar = summon(owner, "npc_dota_beastmaster_boar", enemy:GetLocation() + Vector(400, 0, 0))
	local thunderhide = summon(owner, "npc_dota_beastmaster_thunderhide", enemy:GetLocation() + Vector(0, 500, 0))
	T.eq(Illusions.OwnerFightTarget(owner, boar), enemy, "boar")
	T.eq(Illusions.OwnerFightTarget(owner, thunderhide), enemy, "Thunderhide")
	T.eq(focusLines(), 2, "one summon-focus line per summon")
	T.stub.time = 901
	T.eq(Illusions.OwnerFightTarget(owner, boar), enemy, "same target again")
	T.eq(focusLines(), 2, "no line while the target stays")
end)

T.test("beastmaster kit: no focus for other summons, out of a fight, or on a far target", function()
	local owner, enemy, Illusions = fight()
	local wolf = summon(owner, "npc_dota_lycan_wolf1", enemy:GetLocation() + Vector(300, 0, 0))
	T.eq(Illusions.OwnerFightTarget(owner, wolf), nil, "another hero's summon")
	local far = summon(owner, "npc_dota_beastmaster_boar", enemy:GetLocation() + Vector(2000, 0, 0))
	T.eq(Illusions.OwnerFightTarget(owner, far), nil, "target beyond 1600 of the boar")
	local boar = summon(owner, "npc_dota_beastmaster_boar", enemy:GetLocation() + Vector(300, 0, 0))
	owner.GetActiveMode = function()
		return BOT_MODE_NONE
	end
	T.eq(Illusions.OwnerFightTarget(owner, boar), nil, "Beastmaster not going on anyone")
	owner.GetActiveMode = function()
		return BOT_MODE_ATTACK
	end
	owner._alive = false
	T.eq(Illusions.OwnerFightTarget(owner, boar), nil, "Beastmaster dead")
	T.eq(focusLines(), 0, "no summon-focus line")
end)
