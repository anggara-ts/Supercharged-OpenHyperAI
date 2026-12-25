-- Life Stealer's Infest (#14), bots/heroes/hero_life_stealer.lua: creeps only, and the log lines that show how a stay in
-- one ends.
local T = ...
local Stub = T.stub

local function printedLine(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

-- Life Stealer in slot 1 with his hero file loaded. s.sent holds the casts he and the creep order.
local function scene()
	local bot = Stub.reset({ hero = "npc_dota_hero_life_stealer", time = 900 })
	local s = { bot = bot, cooldown = 0, sent = {} }
	CDOTA_Bot_Script.Action_UseAbility = function(_, ability)
		s.sent[#s.sent + 1] = ability:GetName()
	end
	local ok, hero = Stub.load("bots/heroes/hero_life_stealer")
	T.ok(ok, "hero_life_stealer loads: " .. tostring(hero))
	s.hero = hero
	bot.Action_UseAbilityOnEntity = function(_, ability, target)
		s.sent[#s.sent + 1] = ability:GetName() .. " on " .. target:GetUnitName()
	end
	s.infest = bot:GetAbilityByName("life_stealer_infest")
	s.infest.GetCooldownTimeRemaining = function()
		return s.cooldown
	end
	-- His own skill think; target: what he wants to infest, or nil.
	function s.skills(target)
		hero.ConsiderInfest = function()
			return target ~= nil and BOT_ACTION_DESIRE_HIGH or BOT_ACTION_DESIRE_NONE, target
		end
		hero.SkillsComplement()
	end
	-- A lane creep next to him. It can use Consume, which is hidden as in the game file.
	function s.creep(team)
		local name = team == TEAM_RADIANT and "npc_dota_creep_goodguys_melee" or "npc_dota_creep_badguys_melee"
		local creep = Stub.newUnit({ name = name, team = team, loc = bot._loc })
		local consume = creep:GetAbilityByName("life_stealer_consume")
		consume._hidden = true
		consume.IsFullyCastable = function()
			return true
		end
		return creep
	end
	return s
end

T.test("infest: he escapes into a creep, never into an allied hero", function()
	local s = scene()
	local ally = Stub.teams[GetTeam()][2]
	local enemies = {}
	for i = 1, 3 do
		local enemy = Stub.teams[GetOpposingTeam()][i]
		enemy._loc = s.bot._loc + Vector(300 + 50 * i, 0, 0)
		enemy.GetEstimatedDamageToTarget = function()
			return 1000
		end
		enemies[i] = enemy
	end
	ally._loc = s.bot._loc + Vector(-100, 0, 0)
	for _, hero in ipairs({ s.bot, ally }) do
		hero._hp = 0.2 * hero._maxHp
		hero.GetActiveMode = function()
			return BOT_MODE_RETREAT
		end
		hero.GetActiveModeDesire = function()
			return 0.95
		end
		hero.DistanceFromFountain = function()
			return 5000
		end
	end
	s.bot.GetNearbyHeroes = function(_, _, enemy)
		return enemy and enemies or { s.bot, ally }
	end
	local laneCreeps = {}
	s.bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return enemy and {} or laneCreeps
	end
	s.infest.IsTrained = function()
		return true
	end
	s.infest.IsFullyCastable = s.infest.IsTrained
	s.hero.SkillsComplement()
	T.eq(#s.sent, 0, "a retreating ally next to him, no creep")
	laneCreeps[1] = s.creep(GetTeam())
	Stub.time = Stub.time + 1 / 30
	s.hero.SkillsComplement()
	T.eq(s.sent[1], "life_stealer_infest on " .. laneCreeps[1]:GetUnitName())
	T.ok(printedLine("infest host=creep_goodguys_melee kind=own hp=0%.20"), "the order is logged")
end)

T.test("infest: a stay in our lane creep ends when it dies", function()
	local s = scene()
	local creep = s.creep(GetTeam())
	s.skills(creep)
	s.cooldown = 80
	Stub.time = Stub.time + 12
	creep._alive = false
	s.skills(nil)
	T.ok(printedLine("infest%-out host=creep_goodguys_melee kind=own secs=12%.0 by=host%-died why=%- tries=0"))
	T.eq(s.bot._infestStay, nil, "the stay is over")
end)

T.test("infest: the creep he controls lets him out when he is healed", function()
	local s = scene()
	local creep = s.creep(GetOpposingTeam())
	s.skills(creep)
	s.cooldown = 80
	s.bot._hp = 0.4 * s.bot._maxHp
	Stub.time = Stub.time + 1
	s.hero.MinionThink(creep)
	T.eq(#s.sent, 1, "only the Infest: he still heals")
	T.ok(printedLine("infest%-creep%-thinks host=creep_badguys_melee kind=enemy secs=1%.0 hp=0%.40"))
	s.bot._hp = s.bot._maxHp
	Stub.time = Stub.time + 4
	s.hero.MinionThink(creep)
	T.eq(s.sent[2], "life_stealer_consume", "our cast filter lets the hidden Consume through")
	Stub.time = Stub.time + 0.3
	creep._alive = false
	s.skills(nil)
	T.ok(printedLine("infest%-out host=creep_badguys_melee kind=enemy secs=5%.3 by=consume why=healed tries=1"))
end)

T.test("infest: an order that never landed is no stay", function()
	local s = scene()
	s.skills(s.creep(GetTeam()))
	for _ = 1, 12 do
		Stub.time = Stub.time + 0.5
		s.skills(nil)
	end
	T.eq(s.bot._infestStay, nil)
	T.eq(printedLine("infest%-out"), nil)
end)

T.test("infest: an enemy's image does not bring him out of a creep, a real hero does", function()
	local s = scene()
	s.bot._hp = 0.6 * s.bot._maxHp
	local creep = s.creep(GetOpposingTeam())
	local enemy = Stub.teams[GetOpposingTeam()][1]
	enemy._loc = s.bot._loc + Vector(400, 0, 0)
	enemy.HasModifier = function(_, name)
		return name == "modifier_illusion"
	end
	s.hero.MinionThink(creep)
	T.eq(#s.sent, 0, "an image")
	enemy.HasModifier = function()
		return false
	end
	Stub.time = Stub.time + 1
	s.hero.MinionThink(creep)
	T.eq(s.sent[1], "life_stealer_consume", "a hero")
end)
