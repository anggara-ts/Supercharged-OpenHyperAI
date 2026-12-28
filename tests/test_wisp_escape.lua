-- Io's Tether in bots/heroes/hero_wisp.lua (#47, game 251): the escape to a unit on her way home, the lane reasons, and
-- the lines that count her casts. The rules themselves are in tests/test_tether_rules.lua.
local T = ...
local Stub = T.stub

local function lines(pattern)
	local count = 0
	for _, line in ipairs(Stub.printed) do
		if string.find(line, pattern) then
			count = count + 1
		end
	end
	return count
end

-- Io in slot 1 at the map's centre with her hero file loaded. s.sent holds the casts she orders; s.tethered is her
-- modifier, and it hides Tether behind Break Tether as in the game.
local function scene()
	local bot = Stub.reset({ hero = "npc_dota_hero_wisp", time = 900 })
	bot._loc = Vector(0, 0, 0)
	local s = { bot = bot, sent = {}, tethered = false, creeps = {} }
	local ok, hero = Stub.load("bots/heroes/hero_wisp")
	T.ok(ok, "hero_wisp loads: " .. tostring(hero))
	bot.Action_UseAbility = function(_, ability)
		s.sent[#s.sent + 1] = ability:GetName()
	end
	bot.Action_UseAbilityOnEntity = function(_, ability, target)
		s.sent[#s.sent + 1] = ability:GetName() .. " on " .. target:GetUnitName()
	end
	bot.HasModifier = function(_, name)
		return s.tethered and name == "modifier_wisp_tether"
	end
	bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return enemy and {} or s.creeps
	end
	local tether = bot:GetAbilityByName("wisp_tether")
	tether.IsTrained = function()
		return true
	end
	tether.IsFullyCastable = function()
		return not s.tethered
	end
	tether.GetCastRange = function()
		return 1600
	end
	tether.GetManaCost = function()
		return 40
	end
	local breaker = bot:GetAbilityByName("wisp_tether_break")
	breaker.IsHidden = function()
		return not s.tethered
	end
	breaker.IsFullyCastable = function()
		return s.tethered
	end
	-- One skill think, seconds later (a frame by default).
	function s.think(seconds)
		Stub.time = Stub.time + (seconds or 1 / 30)
		hero.SkillsComplement()
	end
	-- Low, retreating and just hit, with an enemy hero 400 behind her.
	function s.chase()
		bot._hp = 0.4 * bot._maxHp
		Stub.teams[GetOpposingTeam()][1]._loc = Vector(283, 283, 0)
		bot.GetActiveMode = function()
			return BOT_MODE_RETREAT
		end
		bot.GetActiveModeDesire = function()
			return 0.9
		end
		bot.DistanceFromFountain = function()
			return 9000
		end
		bot.WasRecentlyDamagedByAnyHero = function()
			return true
		end
	end
	-- A lane creep of ours 1200 away toward home.
	function s.creepAhead()
		s.creeps[1] = Stub.newUnit({
			name = "npc_dota_creep_goodguys_melee",
			team = GetTeam(),
			loc = Vector(-849, -849, 0),
		})
		return s.creeps[1]
	end
	-- The second allied hero next to her.
	function s.allyNear()
		local ally = Stub.teams[GetTeam()][2]
		ally._loc = Vector(300, 0, 0)
		return ally
	end
	return s
end

T.test("io: chased, she tethers a creep on her way home and lets it go when she is out", function()
	local s = scene()
	s.chase()
	s.creepAhead()
	s.think()
	T.eq(s.sent[1], "wisp_tether on npc_dota_creep_goodguys_melee")
	T.eq(lines("escape%-tether to=creep_goodguys_melee kind=creep"), 1)
	T.eq(s.bot.stateTetheredHero, nil, "a creep is not her tethered ally")
	-- The pull: she flies to 300 from it.
	s.tethered = true
	s.think()
	T.eq(#s.sent, 1, "no order during the pull")
	s.bot._loc = Vector(-637, -637, 0)
	s.think(0.9)
	T.eq(lines("escape%-result took=yes to=creep_goodguys_melee kind=creep"), 1)
	T.eq(#s.sent, 1, "still running: the tether stays")
	s.bot.GetActiveMode = function()
		return BOT_MODE_LANING
	end
	s.think(1)
	T.eq(s.sent[2], "wisp_tether_break")
	T.eq(lines("tether%-up why=escape ally=creep_goodguys_melee"), 1)
	s.tethered = false
	s.think(5)
	T.eq(lines("escape%-after kind=creep alive=yes"), 1)
end)

T.test("io: chased while tethered, she breaks that tether first", function()
	local s = scene()
	local ally = s.allyNear()
	s.bot.stateTetheredHero = ally
	s.tethered = true
	s.chase()
	s.creepAhead()
	s.think()
	T.eq(s.sent[1], "wisp_tether_break")
	s.tethered = false
	s.think()
	T.eq(s.sent[2], "wisp_tether on npc_dota_creep_goodguys_melee")
end)

T.test("io: a creep the game refuses is not tried again", function()
	local s = scene()
	s.chase()
	s.creepAhead()
	s.think()
	T.eq(#s.sent, 1)
	s.think(0.6)
	T.eq(lines("escape%-result took=no to=creep_goodguys_melee"), 1)
	s.think()
	s.think(1)
	T.eq(#s.sent, 1, "no second try on a creep")
	T.eq(lines("escape%-skip why=no%-target"), 1)
end)

T.test("io: no unit on her way home, no cast and no break", function()
	local s = scene()
	local ally = s.allyNear()
	s.bot.stateTetheredHero = ally
	s.tethered = true
	s.chase()
	s.think()
	T.eq(#s.sent, 0)
end)

T.test("io: in lane a hurt ally is tethered only when an enemy is on him", function()
	local s = scene()
	s.bot.isInLanePhase = true
	local ally = s.allyNear()
	ally._hp = 0.45 * ally._maxHp
	s.think()
	T.eq(#s.sent, 0, "hurt, nobody on him")
	ally.WasRecentlyDamagedByAnyHero = function()
		return true
	end
	s.think()
	T.eq(s.sent[1], "wisp_tether on " .. ally:GetUnitName())
	s.tethered = true
	s.think()
	T.eq(lines("tether%-up why=save ally="), 1)
	T.eq(s.bot.stateTetheredHero, ally)
end)

T.test("io: an ally that vanishes for a moment does not end the count of one tether", function()
	local s = scene()
	local ally = s.allyNear()
	s.bot.stateTetheredHero = ally
	s.tethered = true
	s.think()
	-- Phantom Lancer's Doppelganger: invulnerable for a second.
	ally.IsInvulnerable = function()
		return true
	end
	s.think()
	s.think(0.5)
	ally.IsInvulnerable = nil
	s.think(0.5)
	T.eq(lines("tether%-end"), 0)
	T.eq(lines("tether%-up"), 1)
	s.tethered = false
	s.think()
	T.eq(lines("tether%-end"), 1)
end)
