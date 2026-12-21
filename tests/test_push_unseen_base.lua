-- #348: Push.EstimateBaseDamage and Push.LogBaseFirstRaw never ask the engine about an enemy T4 we cannot see (the
-- engine refuses GetActualIncomingDamage / GetArmor on it with a "[Developer] ... cannot be seen!" warning and answers
-- 0). An unseen T4 is the raw case at once, the decision the 0 gave before.
local T = ...

local function setup(seen)
	local bot = T.stub.reset({ hero = "npc_dota_hero_lina", time = 2400 })
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	local enemyTeam = GetOpposingTeam()
	local ancient = GetAncient(enemyTeam)
	local tower = T.stub.newUnit({
		name = "npc_dota_badguys_tower4",
		team = enemyTeam,
		loc = ancient:GetLocation(),
		maxHp = 2600,
		hero = false,
	})
	local reads = 0
	tower.CanBeSeen = function()
		return seen
	end
	tower.GetActualIncomingDamage = function(_, damage)
		reads = reads + 1
		return damage * 0.5
	end
	tower.GetArmor = function()
		reads = reads + 1
		return 21
	end
	T.stub.towers[enemyTeam][Dota.Tower.Base1] = tower
	for i = 1, 5 do
		local member = GetTeamMember(i)
		if member ~= nil then
			member._loc = ancient:GetLocation()
			member.GetAttackDamage = function()
				return 60
			end
		end
	end
	return Push, bot, tower, function()
		return reads
	end
end

T.test("push: an unseen enemy T4 is the raw estimate, with no engine read", function()
	local Push, bot, tower, reads = setup(false)
	local estimate, heroesNear, raw, target = Push.EstimateBaseDamage()
	T.eq(target, tower, "the T4 is the estimate's building")
	T.ok(heroesNear >= 1, "heroes near: " .. tostring(heroesNear))
	T.eq(raw, true, "unseen: the raw case")
	T.ok(estimate > 0, "the raw attack still counts: " .. tostring(estimate))
	Push.LogBaseFirstRaw(bot, target, estimate, heroesNear)
	T.eq(reads(), 0, "no GetActualIncomingDamage or GetArmor on the unseen T4")
end)

T.test("push: a seen enemy T4 reads its damage after armor", function()
	local Push, _, _, reads = setup(true)
	local _, heroesNear, raw = Push.EstimateBaseDamage()
	T.eq(raw, false, "seen: the engine's reduced damage")
	T.eq(reads(), heroesNear, "one read per hero near")
end)
