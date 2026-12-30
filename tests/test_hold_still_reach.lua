-- bots/lib/systems/hold_still.lua (#510): the stand's attack reach, the mana reserve of a cast while standing, and the
-- jump probe. Live game 86ce16f at 11:53: a ruptured Earthshaker stood and hit creeps, not the Bloodseeker next to him
-- (a centre-to-centre check against the 150 melee range); at 40:40 the open point was whether Rupture damages a jump.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_warlock" })
	return require(GetScriptDirectory() .. "/lib/systems/hold_still_rules")
end

T.test("hold still reach: the attack range counts both hulls and is never looser than the attack guard", function()
	local R = rules()
	-- 150 melee range + 24 + 24: a hero 190 away is in reach, 199 is not.
	T.eq(R.AttackInReach(190, 150, 24, 24), true)
	T.eq(R.AttackInReach(198, 150, 24, 24), true)
	T.eq(R.AttackInReach(199, 150, 24, 24), false)
	T.eq(R.AttackInReach(nil, 150, 24, 24), false)
	for dist = 100, 300, 5 do
		if R.AttackInReach(dist, 150, 24, 24) then
			T.eq(R.AttackOutOfRange(dist, 150, 24, 24), false, "the guard lets dist=" .. dist .. " go out")
		end
	end
end)

T.test("hold still reach: a cast while standing keeps a ready ultimate's mana only when it can be paid", function()
	local R = rules()
	T.eq(R.AffordsWithReserve(100, 45, 0), true, "no reserve")
	T.eq(R.AffordsWithReserve(40, 45, 0), false, "too little for the spell")
	T.eq(R.AffordsWithReserve(180, 45, 150), false, "Echo Slam's 150 kept")
	T.eq(R.AffordsWithReserve(195, 45, 150), true, "both paid")
	T.eq(R.AffordsWithReserve(100, 45, 150), true, "Echo Slam cannot be paid anyway: nothing kept")
	T.eq(R.AffordsWithReserve(nil, 45, 0), false)
end)

-- A ruptured Warlock (enemy Bloodseeker) that stands, as in test_hold_still_rules.lua.
local function standingWarlock()
	local bot = T.stub.reset({
		hero = "npc_dota_hero_warlock",
		time = 600,
		enemies = {
			"npc_dota_hero_bloodseeker",
			"npc_dota_hero_lion",
			"npc_dota_hero_sniper",
			"npc_dota_hero_lich",
			"npc_dota_hero_tusk",
		},
	})
	local HoldStill = require(GetScriptDirectory() .. "/lib/systems/hold_still")
	local scene = { ruptured = true, attacks = {} }
	bot.HasModifier = function(_, name)
		return scene.ruptured and name == "modifier_bloodseeker_rupture"
	end
	bot.NumModifiers = function()
		return scene.ruptured and 1 or 0
	end
	bot.GetModifierName = function(_, i)
		return (scene.ruptured and i == 0) and "modifier_bloodseeker_rupture" or nil
	end
	bot.GetModifierRemainingDuration = function()
		return 6
	end
	bot.GetCurrentMovementSpeed = function()
		return 300
	end
	bot.Action_ClearActions = function() end
	bot.Action_AttackUnit = function(_, target)
		scene.attacks[#scene.attacks + 1] = target
	end
	T.stub.printed = {}
	HoldStill.Tick(bot)
	T.eq(HoldStill.Holding(bot), true, "standing")
	return bot, HoldStill, scene
end

local function printedLine(pattern)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, pattern) then
			return line
		end
	end
	return nil
end

T.test(
	"hold still reach: the stand hits the hero next to it (past the centre-to-centre range), not a closer creep",
	function()
		local bot, HoldStill, scene = standingWarlock()
		local bloodseeker = T.stub.teams[TEAM_DIRE][1]
		bloodseeker._loc = Vector(bot._loc.x + 190, bot._loc.y, 0)
		local creep =
			T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", loc = Vector(bot._loc.x + 100, bot._loc.y, 0) })
		bot.GetNearbyCreeps = function()
			return { creep }
		end
		T.stub.time = 600.1
		HoldStill.Tick(bot)
		T.eq(scene.attacks[#scene.attacks], bloodseeker, "the attack goes on the hero")
		local line = printedLine("attack target=")
		T.ok(line ~= nil, "the attack line")
		T.ok(string.find(line, "attack target=bloodseeker hero=yes dist=190 range=150 reach=198", 1, true) ~= nil, line)
		-- The same target again: no second line.
		T.stub.printed = {}
		bot._holdStill.attackTarget = nil
		T.stub.time = 600.15
		HoldStill.Tick(bot)
		T.eq(printedLine("attack target="), nil, "printed once per target")
	end
)

T.test("hold still reach: a jump under Rupture prints one probe line after the wait", function()
	local bot, HoldStill = standingWarlock()
	local start = bot._loc
	bot._lastCastAbility = {
		GetName = function()
			return "puck_ethereal_jaunt"
		end,
	}
	bot._lastCastAt = 600.05
	bot._loc = Vector(start.x + 600, start.y, 0)
	bot._hp = 900
	T.stub.time = 600.1
	HoldStill.Tick(bot)
	T.eq(printedLine("jump%-probe"), nil, "not yet: hpAfter is read later")
	bot._hp = 850
	T.stub.time = 600.7
	HoldStill.Tick(bot)
	local line = printedLine("jump%-probe")
	T.ok(line ~= nil, "the probe line")
	T.ok(string.find(line, "jump-probe dist=600 hpBefore=1000 hpJump=900 hpAfter=850 lost=150", 1, true) ~= nil, line)
	T.ok(string.find(line, "ability=puck_ethereal_jaunt", 1, true) ~= nil, line)
	-- A walk step is no jump.
	T.stub.printed = {}
	bot._loc = Vector(bot._loc.x + 30, bot._loc.y, 0)
	T.stub.time = 601.5
	HoldStill.Tick(bot)
	T.stub.time = 602.5
	HoldStill.Tick(bot)
	T.eq(printedLine("jump%-probe"), nil, "no probe for a walk")
end)
