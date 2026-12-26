-- bots/lib/systems/infest_probe.lua (#14): what a bot of the team writes down while a human Life Stealer is inside a
-- creep, and which unit casts his spells.
local T = ...
local Stub = T.stub

local function lines(pattern)
	local found = {}
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern, 1, true) then
			found[#found + 1] = line
		end
	end
	return found
end

-- Lich (slot 1, a bot) watches; the human in slot 2 plays Life Stealer, a Dire creep walks 50 from him. s.inside: he is
-- in that creep.
local function scene()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 600 })
	local s = { bot = bot, inside = false, human = GetTeamMember(2) }
	s.HumanProbe = require(GetScriptDirectory() .. "/lib/systems/human_objective_probe")
	s.HumanProbe.Reset()
	s.Probe = require(GetScriptDirectory() .. "/lib/systems/infest_probe")
	local human = s.human
	s.pid = human:GetPlayerID()
	human.IsBot = function()
		return false
	end
	IsPlayerBot = function(pid)
		return pid ~= s.pid
	end
	human.GetUnitName = function()
		return "npc_dota_hero_life_stealer"
	end
	human._loc = Vector(0, 0, 0)
	local infest = Stub.newAbility("life_stealer_infest", human, false)
	local consume = Stub.newAbility("life_stealer_consume", human, false)
	infest.IsHidden = function()
		return s.inside
	end
	consume.IsHidden = function()
		return not s.inside
	end
	human.GetAbilityByName = function(_, name)
		return name == "life_stealer_infest" and infest or name == "life_stealer_consume" and consume or nil
	end
	local creep = Stub.newUnit({
		name = "npc_dota_creep_badguys_melee",
		team = GetOpposingTeam(),
		loc = Vector(50, 0, 0),
		hero = false,
	})
	s.creep = creep
	creep.IsCreep = function()
		return true
	end
	creep.GetPlayerID = function()
		return s.pid
	end
	local creepConsume = Stub.newAbility("life_stealer_consume", creep, false)
	creepConsume.IsHidden = function()
		return false
	end
	creepConsume.IsFullyCastable = function()
		return true
	end
	creep.GetAbilityInSlot = function(_, slot)
		return s.inside and slot == 0 and creepConsume or nil
	end
	creep.NumModifiers = function()
		return s.inside and 1 or 0
	end
	creep.GetModifierName = function()
		return "modifier_life_stealer_infest_effect"
	end
	GetUnitList = function()
		return { human, creep }
	end
	Stub.printed = {}
	function s.tick(seconds)
		Stub.time = Stub.time + seconds
		s.HumanProbe.Tick(bot)
	end
	return s
end

T.test("infest probe: a human Life Stealer's stay is written down", function()
	local s = scene()
	s.tick(0)
	T.eq(#lines("infest-probe who=human host=- team=- pid=- hero=infest:ok,consume:hidden,control:nil creep=- "), 1)
	s.tick(0.5)
	T.eq(#lines("infest-probe"), 1, "nothing changed")
	s.inside = true
	s.tick(0.5)
	T.eq(
		#lines(
			"infest-probe who=human host=creep_badguys_melee team="
				.. tostring(GetOpposingTeam())
				.. " pid="
				.. tostring(s.pid)
				.. " hero=infest:hidden,consume:ok,control:nil creep=life_stealer_consume:castable heroMods=- "
				.. "creepMods=life_stealer_infest_effect"
		),
		1,
		"the creep, what it carries and what he has now"
	)
	s.creep._loc = Vector(350, 0, 0)
	s.tick(1)
	T.eq(#lines("infest-walk who=human host=creep_badguys_melee secs=1 moved=300 "), 1, "it walks")
	s.inside = false
	s.tick(0.5)
	T.eq(#lines("infest-probe"), 3, "he is out")
	T.eq(#lines("format-error"), 0)
end)

T.test("infest probe: the unit that casts one of his spells is named", function()
	local s = scene()
	local cast = { spell = "life_stealer_consume", caster = s.creep, team = GetTeam() }
	s.Probe.OnCast(cast)
	T.eq(#lines("infest-cast spell=life_stealer_consume by=creep_badguys_melee human=yes pid=" .. s.pid), 1)
	s.Probe.OnCast(cast)
	T.eq(#lines("infest-cast"), 1, "the callback comes twice")
	s.Probe.OnCast({ spell = "life_stealer_rage", caster = s.human, team = GetTeam() })
	s.Probe.OnCast({ spell = "life_stealer_infest", caster = s.human, team = GetOpposingTeam() })
	T.eq(#lines("infest-cast"), 1, "another spell, another team")
end)
