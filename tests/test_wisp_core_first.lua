-- Io's cores go before her supports (#47, maintainer, 2026-12-26: "Io can skip saving a support. core is more crucial"),
-- bots/heroes/hero_wisp.lua. The rules themselves are in tests/test_relocate_rules.lua.
local T = ...
local Stub = T.stub

local STEP = 0.125

local function printedLine(pattern)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

-- Io at full HP at the map's centre, tethered to the hero in slot 2 (300 away, position o.position, HP share o.hp), with
-- o.enemies enemy heroes near. Relocate is ready. o.core: the hero in slot 3 is a core 400 away at 40% HP whom a hero just
-- hit, and Tether is ready again unless o.tetherCd. s.sent holds her orders.
local function scene(o)
	local bot = Stub.reset({ hero = "npc_dota_hero_wisp", time = 1500 })
	local s = { bot = bot, sent = {}, tethered = true }
	local ok, hero = Stub.load("bots/heroes/hero_wisp")
	T.ok(ok, "hero_wisp loads: " .. tostring(hero))
	local ally, core = Stub.teams[GetTeam()][2], Stub.teams[GetTeam()][3]
	s.ally, s.core = ally, core
	bot._loc = Vector(0, 0, 0)
	ally._loc = Vector(300, 0, 0)
	ally._hp = o.hp * ally._maxHp
	ally.assignedRole = o.position
	bot.stateTetheredHero = ally
	if o.core then
		core._loc = Vector(0, 400, 0)
		core._hp = 0.4 * core._maxHp
		core.assignedRole = 1
		core.WasRecentlyDamagedByAnyHero = function()
			return true
		end
	end
	for i = 1, o.enemies do
		Stub.teams[GetOpposingTeam()][i]._loc = Vector(500, 100 * i, 0)
	end
	for _, unit in ipairs({ bot, ally, core }) do
		unit.DistanceFromFountain = function()
			return 9000
		end
	end
	bot.HasModifier = function(_, name)
		return s.tethered and name == "modifier_wisp_tether"
	end
	bot.Action_UseAbility = function(_, ability)
		s.sent[#s.sent + 1] = ability:GetName()
	end
	bot.Action_UseAbilityOnEntity = function(_, ability, target)
		s.sent[#s.sent + 1] = ability:GetName() .. " on " .. target:GetUnitName()
	end
	bot.Action_UseAbilityOnLocation = function(_, ability)
		s.sent[#s.sent + 1] = ability:GetName()
	end
	local relocate = bot:GetAbilityByName("wisp_relocate")
	relocate.GetLevel = function()
		return 1
	end
	relocate.IsFullyCastable = function()
		return true
	end
	local tether = bot:GetAbilityByName("wisp_tether")
	tether.GetCastRange = function()
		return 1600
	end
	tether.GetCooldownTimeRemaining = function()
		return o.tetherCd or 0
	end
	tether.IsFullyCastable = function()
		return (o.tetherCd or 0) == 0
	end
	local breaker = bot:GetAbilityByName("wisp_tether_break")
	breaker.IsHidden = function()
		return not s.tethered
	end
	breaker.IsFullyCastable = function()
		return s.tethered
	end
	function s.think()
		Stub.time = Stub.time + STEP
		hero.SkillsComplement()
		return s.sent[#s.sent]
	end
	return s
end

T.test("io: no Relocate for a nearly dead support with two enemies on it, always one for a core", function()
	local s = scene({ position = 4, hp = 0.2, enemies = 2 })
	s.think()
	s.think()
	for _, order in ipairs(s.sent) do
		T.ok(order ~= "wisp_relocate", "she keeps Relocate")
	end
	T.ok(printedLine("relocate%-skip why=support ally=.+ hp=0%.20 enemies=2 would="), "the line")

	T.eq(scene({ position = 1, hp = 0.2, enemies = 2 }).think(), "wisp_relocate", "a core")
	T.eq(scene({ position = 4, hp = 0.2, enemies = 1 }).think(), "wisp_relocate", "one enemy")
	T.eq(scene({ position = 4, hp = 0.35, enemies = 2 }).think(), "wisp_relocate", "35% HP")
end)

T.test("io: she leaves a support for a core in danger, before the support's own save", function()
	local s = scene({ position = 5, hp = 0.35, enemies = 2, core = true })
	T.eq(s.think(), "wisp_tether_break")
	T.ok(printedLine("tether%-switch from=.+ to=.+ toHp=0%.40 dist=400 why=core"), "the line")
	s.tethered = false
	T.eq(s.think(), "wisp_tether on " .. s.core:GetUnitName(), "the core, not the more hurt support")

	s = scene({ position = 5, hp = 0.35, enemies = 2, core = true, tetherCd = 6 })
	T.eq(s.think(), "wisp_relocate", "Tether is not ready: the support is saved")
	s = scene({ position = 3, hp = 0.35, enemies = 2, core = true })
	T.eq(s.think(), "wisp_relocate", "a core on the tether stays on it")
end)
