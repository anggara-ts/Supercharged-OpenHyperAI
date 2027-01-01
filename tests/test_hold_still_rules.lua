-- bots/lib/systems/hold_still_rules.lua: stand still under Rupture or in an active Minefield Sign area unless moving is
-- the safer choice (#510, live game 1c4f294 at 42:00: bots kept walking in a Techies minefield and under Rupture).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_warlock" })
	return require(GetScriptDirectory() .. "/lib/systems/hold_still_rules")
end

-- A ruptured bot alone: 1000 HP, 6 s left, nobody near, no tower, no ground effect.
local function facts(extra)
	local s = {
		why = "rupture",
		left = 6,
		health = 1000,
		threat = 0,
		enemies = 0,
		allies = 1,
		recentlyHit = false,
		speed = 300,
		magicResist = 0.25,
		towerHit = false,
		inZone = false,
		channelling = false,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("hold still: walking under Rupture costs half the distance moved (movement_damage_pct 50, pure)", function()
	local R = rules()
	-- 300 speed for 6 s = 1800 units, 50% of it.
	T.near(R.MoveCost("rupture", 300, 6, 0.25), 900, 0.001)
end)

T.test("hold still: walking in a minefield costs 300 magical per 200 units, after magic resistance", function()
	local R = rules()
	-- 300 speed for 2 s = 600 units = 3 triggers of 300 = 900, 25% resisted.
	T.near(R.MoveCost("minefield", 300, 2, 0.25), 675, 0.001)
	T.eq(R.MoveCost("other", 300, 2, 0), 0)
end)

T.test("hold still: the enemy threat is their 5 s estimate cut to the time left", function()
	local R = rules()
	T.near(R.Threat(1000, 2.5), 500, 0.001)
	T.near(R.Threat(1000, 8), 1000, 0.001)
	T.eq(R.Threat(0, 5), 0)
	T.eq(R.Threat(500, 0), 0)
end)

T.test("hold still: a lone ruptured bot stands", function()
	local R = rules()
	local act, reason = R.Decide(facts())
	T.eq(act, "stand")
	T.eq(reason, "cheaper")
end)

T.test("hold still: a minefield bot stands too", function()
	local R = rules()
	local act = R.Decide(facts({ why = "minefield", left = 9 }))
	T.eq(act, "stand")
end)

T.test("hold still: an enemy tower hitting the bot: it walks out when the tower costs more than the walk", function()
	local R = rules()
	-- 150 dps for the 6 s left = 900 against a 200-unit walk: 100 Rupture damage + 100 tower damage on the way.
	local act, reason, walk = R.Decide(facts({ towerHit = true, towerDps = 150, towerOut = 200 }))
	T.eq(act, "move")
	T.eq(reason, "tower")
	T.near(walk, 200, 0.001)
	-- The same walk with 220 HP left would leave it under 15%: it stands and hits back.
	act, reason, walk = R.Decide(facts({ towerHit = true, towerDps = 150, towerOut = 200, health = 220 }))
	T.eq(act, "stand")
	T.eq(reason, "no-escape")
	T.near(walk, 200, 0.001)
	-- A tower that hits for less than the walk (20 dps for 2 s against 200): standing is cheaper.
	act, reason = R.Decide(facts({ towerHit = true, towerDps = 20, towerOut = 200, left = 2 }))
	T.eq(act, "stand")
	T.eq(reason, "cheaper")
end)

T.test("hold still: on an enemy ground effect the bot moves", function()
	local R = rules()
	local act, reason = R.Decide(facts({ inZone = true, zoneOut = 150 }))
	T.eq(act, "move")
	T.eq(reason, "zone")
	-- Out of a ground effect only with a walk the bot survives: 1000 units under Rupture cost 500.
	act, reason = R.Decide(facts({ inZone = true, zoneOut = 1000, health = 500 }))
	T.eq(act, "stand")
	T.eq(reason, "no-escape")
end)

T.test("hold still: enemies that kill the bot before the debuff ends make it move", function()
	local R = rules()
	-- 2 s left: 600 units = 300, plus half of the chasers' 1000 = 800, under 85% of 1000 HP.
	local act, reason = R.Decide(facts({ threat = 1000, enemies = 1, left = 2 }))
	T.eq(act, "move")
	T.eq(reason, "danger")
	-- The same Bloodseeker with too little damage: stand and hit back.
	act = R.Decide(facts({ threat = 400, enemies = 1, recentlyHit = true }))
	T.eq(act, "stand")
end)

T.test("hold still: outnumbered and being hit, moving is the escape", function()
	local R = rules()
	-- In a minefield 100 units from its edge: 112.5 + 10 from the chasers, less than the 300 of standing.
	local function fight(extra)
		local s =
			facts({ why = "minefield", exitDist = 100, threat = 300, enemies = 3, allies = 1, recentlyHit = true })
		for key, value in pairs(extra or {}) do
			s[key] = value
		end
		return R.Decide(s)
	end
	local act, reason = fight()
	T.eq(act, "move")
	T.eq(reason, "fight")
	-- Under Rupture the walk away is the whole 6 s (900 + 150): standing (300) is cheaper.
	act, reason = fight({ why = "rupture", exitDist = false })
	T.eq(act, "stand")
	T.eq(reason, "cheaper")
	-- Even numbers, or not hit yet: stand.
	T.eq((fight({ enemies = 2, allies = 2 })), "stand")
	T.eq((fight({ recentlyHit = false })), "stand")
end)

T.test("hold still: a cast or a channel (TP home) is left alone", function()
	local R = rules()
	local act, reason = R.Decide(facts({ channelling = true, inTowerReach = true }))
	T.eq(act, nil)
	T.eq(reason, "channel")
end)

T.test("hold still: the debuff's last moment lets the modes move again", function()
	local R = rules()
	local act, reason = R.Decide(facts({ left = 0.1 }))
	T.eq(act, "move")
	T.eq(reason, "ending")
end)

T.test("hold still: a move decision holds 1 s against a new stand", function()
	local R = rules()
	T.eq(R.Settle("move", 10, "stand", 10.5), "move")
	T.eq(R.Settle("move", 10, "stand", 11.1), "stand")
	T.eq(R.Settle("stand", 10, "move", 10.1), "move")
	T.eq(R.Settle(nil, nil, "stand", 10), "stand")
end)

T.test("hold still: the minefield's time left falls back to 10 s from the first sight", function()
	local R = rules()
	T.near(R.MinefieldLeft(4.5, 100, 101), 4.5, 0.001)
	T.near(R.MinefieldLeft(-1, 100, 103), 7, 0.001)
	T.near(R.MinefieldLeft(0, 100, 120), 0, 0.001)
	T.near(R.MinefieldLeft(nil, nil, 120), 10, 0.001)
	-- Game 227 t=1208: the aura modifier read 0.5 s (its linger) on four bots; the field had about 8 s left.
	T.near(R.MinefieldLeft(0.5, 1208, 1210), 8, 0.001)
end)

T.test("hold still: Bloodseeker or Rubick can rupture, Techies can lay the minefield", function()
	local R = rules()
	local rupture, minefield = R.Sources({ "npc_dota_hero_axe", "npc_dota_hero_bloodseeker" })
	T.eq(rupture, true)
	T.eq(minefield, false)
	rupture, minefield = R.Sources({ "npc_dota_hero_rubick", "npc_dota_hero_techies" })
	T.eq(rupture, true)
	T.eq(minefield, true)
	rupture, minefield = R.Sources({ "npc_dota_hero_axe", "npc_dota_hero_lion" })
	T.eq(rupture, false)
	T.eq(minefield, false)
end)

T.test("hold still: without Rupture or a minefield source the tick keeps no state", function()
	T.stub.reset({
		hero = "npc_dota_hero_warlock",
		enemies = {
			"npc_dota_hero_axe",
			"npc_dota_hero_lion",
			"npc_dota_hero_sniper",
			"npc_dota_hero_lich",
			"npc_dota_hero_tusk",
		},
	})
	local HoldStill = require(GetScriptDirectory() .. "/lib/systems/hold_still")
	local bot = GetBot()
	HoldStill.Tick(bot)
	T.eq(bot._holdStill, nil)
	T.eq(bot._holdStillFoes.rupture, false)
	T.eq(HoldStill.Holding(bot), false)
end)

T.test("hold still: an enemy Bloodseeker without Rupture on the bot keeps no hold", function()
	T.stub.reset({
		hero = "npc_dota_hero_warlock",
		enemies = {
			"npc_dota_hero_bloodseeker",
			"npc_dota_hero_lion",
			"npc_dota_hero_sniper",
			"npc_dota_hero_lich",
			"npc_dota_hero_tusk",
		},
	})
	local HoldStill = require(GetScriptDirectory() .. "/lib/systems/hold_still")
	local bot = GetBot()
	HoldStill.Tick(bot)
	T.eq(bot._holdStillFoes.rupture, true)
	T.eq(bot._holdStill, nil)
end)

T.test("hold still: walking out is no escape when the walk alone costs more than the bot's HP", function()
	local R = rules()
	-- Rupture follows the bot: 6 s at 300 = 1800 units = 900, plus half of 1200 from the chasers = 1500.
	local act, reason, walk = R.Decide(facts({ threat = 1200, enemies = 1 }))
	T.eq(act, "stand")
	T.eq(reason, "no-escape")
	T.near(walk, 1500, 0.001)
	-- A minefield whose sign is seen 200 units from the edge: 200 units = 225 after 25% resistance, plus 80.
	act, reason, walk = R.Decide(facts({ why = "minefield", threat = 1200, enemies = 1, exitDist = 200 }))
	T.eq(act, "move")
	T.eq(reason, "danger")
	T.near(walk, 305, 0.001)
end)

T.test("hold still: a second Rupture (more time left than before) restarts the hold's clock", function()
	local R = rules()
	T.eq(R.Refreshed(3, 9), true)
	T.eq(R.Refreshed(3, 2.8), false)
	T.eq(R.Refreshed(nil, 9), false)
end)

-- The engine side under the stub: a ruptured Warlock with an enemy Bloodseeker far away stands, is stopped once,
-- and logs the end of the stand when Rupture is gone.
T.test("hold still: the tick stands a ruptured bot once and ends the stand with the debuff", function()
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
	local ruptured = true
	local clears = 0
	bot.HasModifier = function(_, name)
		return ruptured and name == "modifier_bloodseeker_rupture"
	end
	bot.NumModifiers = function()
		return ruptured and 1 or 0
	end
	bot.GetModifierName = function(_, i)
		return (ruptured and i == 0) and "modifier_bloodseeker_rupture" or nil
	end
	bot.GetModifierRemainingDuration = function()
		return 6
	end
	bot.GetCurrentMovementSpeed = function()
		return 300
	end
	bot.Action_ClearActions = function()
		clears = clears + 1
	end
	T.stub.printed = {}
	HoldStill.Tick(bot)
	local function printed(word)
		for _, line in ipairs(T.stub.printed) do
			if string.find(line, word, 1, true) then
				return line
			end
		end
		return nil
	end
	T.eq(printed("error="), nil)
	T.ok(printed("why=rupture act=stand reason=cheaper") ~= nil, "the stand line")
	T.eq(HoldStill.Holding(bot), true)
	T.eq(clears, 1)
	T.stub.time = 600.1
	HoldStill.Tick(bot)
	T.eq(clears, 1, "stopped once, not every think")
	T.eq(HoldStill.Holding(bot), true)
	ruptured = false
	T.stub.time = 601
	HoldStill.Tick(bot)
	T.eq(printed("error="), nil)
	T.ok(printed("why=rupture end stood=") ~= nil, "the end line")
	T.eq(bot._holdStill, nil)
	T.eq(HoldStill.Holding(bot), false)
end)

-- #510 game 227: a walk costs the debuff's damage for its distance, half the chasers' damage on the way, and the
-- tower's hits while it walks out.
T.test("hold still: a walk's cost adds the debuff, the chasers' share and the tower on the way", function()
	local R = rules()
	-- 300 units at 300 speed under Rupture: 150; the chasers' 500 per 5 s for 1 s = 100, half of it 50; the tower 100.
	local s = facts({ damage5s = 500, towerHit = true, towerDps = 100 })
	T.near(R.WalkCost(s, 300), 300, 0.001)
	s.towerHit = false
	T.near(R.WalkCost(s, 300), 200, 0.001)
	T.eq(R.WalkSafe(849, 1000), true)
	T.eq(R.WalkSafe(850, 1000), false)
end)

T.test(
	"hold still: the escape walk is the minefield's edge when known, at most its radius, else the time left",
	function()
		local R = rules()
		T.near(R.EscapeDist(facts({ why = "minefield", exitDist = 400 })), 400, 0.001)
		T.near(R.EscapeDist(facts({ why = "minefield", left = 9 })), 1050, 0.001)
		T.near(R.EscapeDist(facts({ left = 2 })), 600, 0.001)
	end
)

-- Maintainer, game 227: "they may walk if it is safer than standing still ... just make sure the HP won't kill them".
T.test("hold still: no move decision whose walk costs the bot's HP (margin 15%)", function()
	local R = rules()
	for _, health in ipairs({ 80, 200, 500, 1000, 2500 }) do
		for _, extra in ipairs({
			{ towerHit = true, towerDps = 200, towerOut = 300 },
			{ inZone = true, zoneOut = 400 },
			{ threat = 3000, enemies = 3 },
			{ threat = 400, enemies = 3, allies = 1, recentlyHit = true },
			{ why = "minefield", threat = 3000, enemies = 2, exitDist = 300 },
		}) do
			extra.health = health
			local act, reason, walk = R.Decide(facts(extra))
			if act == "move" then
				T.ok(walk ~= nil and walk < health * 0.85, "move " .. reason .. " at hp " .. health)
			end
		end
	end
end)

-- Game 227, t=778: Riki at 6% HP (about 80) under 7.3 s of Rupture, 1459 threat: walking out is death, so he stands.
T.test("hold still: game 227 Riki at 6% HP stands with no escape", function()
	local R = rules()
	local act, reason = R.Decide(facts({ health = 80, left = 7.3, threat = 1459, enemies = 1, speed = 325 }))
	T.eq(act, "stand")
	T.eq(reason, "no-escape")
end)

T.test("hold still: a walk out of a tower or a ground effect is not held once out", function()
	local R = rules()
	T.eq(R.Settle("move", 10, "stand", 10.5, "tower"), "stand")
	T.eq(R.Settle("move", 10, "stand", 10.5, "zone"), "stand")
	T.eq(R.Settle("move", 10, "stand", 10.5, "danger"), "move")
	-- A new no-escape is not held either: that walk would kill the bot.
	T.eq(R.Settle("move", 10, "stand", 10.5, "danger", "no-escape"), "stand")
end)

T.test("hold still: casts that move the caster, from ROOT_DISABLES and the maintainer's list; teleports go", function()
	local R = rules()
	-- The maintainer's examples: Charge, Force Staff, Dawnbreaker's first and second spells.
	T.eq(R.CastMoves("spirit_breaker_charge_of_darkness"), true)
	T.eq(R.CastMoves("dawnbreaker_fire_wreath"), true)
	T.eq(R.CastMoves("dawnbreaker_celestial_hammer"), true)
	T.eq(R.CastMoves("item_force_staff", true, false), true)
	T.eq(R.CastMoves("item_force_staff", false, false), false, "Force Staff on an ally moves the ally")
	T.eq(R.CastMoves("item_force_staff", false, true), false, "Force Staff on an enemy moves the enemy")
	T.eq(R.CastMoves("item_hurricane_pike", false, true), true, "Pike pushes both apart")
	T.eq(R.CastMoves("item_blink"), true)
	T.eq(R.CastMoves("mirana_leap"), true)
	-- TP stays allowed.
	T.eq(R.CastMoves("item_tpscroll"), false)
	T.eq(R.CastMoves("item_travel_boots_2"), false)
	T.eq(R.CastMoves("furion_teleportation"), false)
	T.eq(R.IsTeleport("item_tpscroll"), true)
	-- Ordinary spells.
	T.eq(R.CastMoves("pudge_meat_hook"), false)
	T.eq(R.CastMoves("pudge_rot"), false)
	T.eq(R.CastMoves(nil), false)
	-- 60 ROOT_DISABLES names that are no teleport plus 16 from the tooltips.
	local count = 0
	for _ in pairs(R.MOVES_CASTER) do
		count = count + 1
	end
	T.eq(count, 76)
	for name in pairs(R.TELEPORTS) do
		T.eq(R.MOVES_CASTER[name], nil, name .. " is a teleport")
	end
end)

T.test("hold still: a cast or an attack past its range would walk the bot", function()
	local R = rules()
	T.eq(R.OutOfRange(1000, 900), true)
	T.eq(R.OutOfRange(960, 900), false, "within the margin")
	T.eq(R.OutOfRange(5000, 0), false, "no cast range known")
	T.eq(R.AttackOutOfRange(260, 150, 24, 24), true)
	T.eq(R.AttackOutOfRange(200, 150, 24, 24), false)
end)

-- The engine side: a ruptured Warlock (enemy Bloodseeker far away) that stands.
local function standingWarlock(prepare)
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
	if prepare ~= nil then
		prepare()
	end
	local HoldStill = require(GetScriptDirectory() .. "/lib/systems/hold_still")
	local scene = { ruptured = true }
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

local function ability(name, castRange)
	return {
		GetName = function()
			return name
		end,
		GetCastRange = function()
			return castRange or 0
		end,
	}
end

T.test("hold still: a standing bot drops self-moving and out-of-range casts and keeps TP and the rest", function()
	local bot, HoldStill = standingWarlock()
	T.eq(HoldStill.CastBlocked(bot, ability("item_blink", 1200), nil, "none"), true)
	T.ok(printedLine("cast%-skip why=moves spell=item_blink") ~= nil, "the skip line")
	T.eq(HoldStill.CastBlocked(bot, ability("item_tpscroll", 0), nil, "none"), false, "TP goes")
	HoldStill.CastSent(bot, ability("item_tpscroll", 0))
	T.eq(HoldStill.CastBlocked(bot, ability("warlock_upheaval", 1200), nil, "none"), false)
	HoldStill.CastSent(bot, ability("warlock_upheaval", 1200))
	HoldStill.CastSent(bot, ability("warlock_upheaval", 1200))
	-- An enemy across the map is past Fatal Bonds' range: the bot would walk.
	local far = T.stub.teams[TEAM_DIRE][2]
	T.eq(HoldStill.CastBlocked(bot, ability("warlock_fatal_bonds", 1000), far, "entity"), true)
	T.ok(printedLine("cast%-skip why=range spell=warlock_fatal_bonds") ~= nil, "the range line")
	T.eq(HoldStill.AttackBlocked(bot, far), true, "an attack across the map would walk")
	-- Force Staff on himself moves him.
	T.eq(HoldStill.CastBlocked(bot, ability("item_force_staff", 550), bot, "entity"), true)
	T.eq(bot._holdStill.casts, 2, "TP and Upheaval went out (Upheaval counted once)")
	T.eq(bot._holdStill.skips, 4)
	-- No hold: everything goes.
	bot._holdStill.untilAt = nil
	T.eq(HoldStill.CastBlocked(bot, ability("item_blink", 1200), nil, "none"), false)
end)

T.test("hold still: the end line counts the casts and says acted=", function()
	local bot, HoldStill, scene = standingWarlock()
	HoldStill.CastSent(bot, ability("warlock_upheaval", 1200))
	scene.ruptured = false
	T.stub.time = 603
	HoldStill.Tick(bot)
	local line = printedLine("why=rupture end stood=")
	T.ok(line ~= nil, "the end line")
	T.ok(string.find(line, "casts=1 hits=0 skips=0 acted=yes died=0", 1, true) ~= nil, line)
end)

-- Game 227: Riki's end line said stood=34.9 at his respawn. A death during the stand ends it at the last think alive.
T.test("hold still: a death during the stand ends it with died=1 at the last think alive", function()
	local bot, HoldStill, scene = standingWarlock()
	T.stub.time = 602
	HoldStill.Tick(bot)
	GetHeroDeaths = function()
		return 1
	end
	scene.ruptured = false
	T.stub.time = 640
	HoldStill.Tick(bot)
	local line = printedLine("why=rupture end stood=")
	T.ok(line ~= nil, "the end line")
	T.ok(string.find(line, "t=602 warlock why=rupture end stood=2.0", 1, true) ~= nil, line)
	T.ok(string.find(line, "died=1 respawned=640", 1, true) ~= nil, line)
	T.eq(bot._holdStill, nil)
end)

-- A hero file orders the first spell whose Consider says yes and returns: a Blink it orders every think would be
-- dropped every think, and no spell below it would run. IsFullyCastable reads false for it while the bot stands.
T.test("hold still: a spell that moves the caster reads not castable while the bot stands", function()
	local bot = standingWarlock(function()
		-- The stub's own IsFullyCastable reads false: make the engine's read true before the patch wraps it.
		CDOTABaseAbility_BotScript.IsFullyCastable = function()
			return true
		end
	end)
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	local blink = T.stub.newAbility("item_blink", bot)
	T.eq(blink:IsFullyCastable(), false, "Blink waits")
	T.eq(T.stub.newAbility("warlock_upheaval", bot):IsFullyCastable(), true, "Upheaval goes")
	T.eq(T.stub.newAbility("item_tpscroll", bot):IsFullyCastable(), true, "TP goes")
	T.eq(T.stub.newAbility("item_blink", T.stub.teams[TEAM_DIRE][1]):IsFullyCastable(), true, "an enemy's Blink")
	bot._holdStill.untilAt = nil
	T.eq(blink:IsFullyCastable(), true, "no stand: castable")
end)

T.test("hold still: Standing reads the unit's hold", function()
	local R = rules()
	T.eq(R.Standing(nil, 10), false)
	T.eq(R.Standing({}, 10), false)
	T.eq(R.Standing({ _holdStill = { untilAt = 10.5 } }, 10), true)
	T.eq(R.Standing({ _holdStill = { untilAt = 10.5 } }, 11), false)
	T.eq(R.Standing({ _holdStill = {} }, 10), false)
end)

-- #510, live game a1bff8d at 45:13: Puck's jump-probe dist=1199 hpBefore=766 lost=661 (Rupture level 3, 55%).
T.test("hold still: Rupture's share by level from the game values, the highest when not seen", function()
	local R = rules()
	local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
	T.near(R.RuptureShare(GameValues.Value("bloodseeker_rupture", "movement_damage_pct", 1)), 0.45, 0.0001)
	T.near(R.RuptureShare(GameValues.Value("bloodseeker_rupture", "movement_damage_pct", 3)), 0.55, 0.0001)
	T.near(R.RuptureShare(nil), 0.55, 0.0001, "not seen")
	T.near(R.RuptureShare(0), 0.55, 0.0001, "level 0")
	T.near(R.JumpCost("rupture", 1199, 0.55), 659.45, 0.01, "the probe's 661")
	-- The minefield: the walk's rate (unverified for a Blink), after magic resistance.
	T.near(R.JumpCost("minefield", 200, nil, 0.25), 225, 0.01)
end)

T.test("hold still: a Blink that costs more than the hold's choice, or the walk margin, stays in the bag", function()
	local R = rules()
	local cost = R.JumpCost("rupture", 1199, 0.55)
	-- Puck: 766 HP, the hold walking her out of a Blood Rite (a ~140 walk).
	T.eq(R.JumpSkip({ cost = cost, health = 766, act = "move", walkCost = 143, standCost = 0 }), "hp")
	-- With more HP the walk is still cheaper.
	T.eq(R.JumpSkip({ cost = cost, health = 2000, act = "move", walkCost = 143, standCost = 0 }), "walk")
	-- Standing alone costs nothing: no Blink.
	T.eq(R.JumpSkip({ cost = cost, health = 2000, act = "stand", standCost = 0 }), "stand")
	-- Standing kills (threat over HP) and the Blink leaves 1341 of 2000 HP: it goes.
	T.eq(R.JumpSkip({ cost = cost, health = 2000, act = "stand", standCost = 3000 }), nil)
	-- A danger walk dearer than the Blink: it goes.
	T.eq(R.JumpSkip({ cost = cost, health = 2000, act = "move", walkCost = 900, standCost = 3000 }), nil)
	-- A move with no walk weighed (cap, ending): standing's threat is the bar.
	T.eq(R.JumpSkip({ cost = cost, health = 2000, act = "move", standCost = 0 }), "stand")
	T.eq(R.JumpSkip({ cost = 0, health = 100, act = "stand", standCost = 0 }), nil, "no cost")
end)

T.test("hold still: JumpCheck reads the enemy Bloodseeker's Rupture level and the hold's choice", function()
	local bot, HoldStill = standingWarlock()
	local blood = T.stub.teams[TEAM_DIRE][1]
	T.eq(blood:GetUnitName(), "npc_dota_hero_bloodseeker")
	blood:GetAbilityByName("bloodseeker_rupture").GetLevel = function()
		return 2
	end
	local here = bot:GetLocation()
	local jump = HoldStill.JumpCheck(bot, Vector(here.x + 1199, here.y, 0))
	T.ok(jump ~= nil, "held")
	T.near(jump.share, 0.5, 0.0001, "level 2")
	T.near(jump.cost, 599.5, 0.01)
	T.eq(jump.rule, "stand", "nobody near: standing costs nothing")
	T.eq(jump.act, "stand")
	-- No debuff: nothing to hold.
	bot._holdStill = nil
	T.eq(HoldStill.JumpCheck(bot, Vector(1199, 0, 0)), nil)
end)

T.test("hold still: only a Blink Dagger may leave a no-escape stand; how far a moving cast goes", function()
	local R = rules()
	T.eq(R.StandLetsOut("item_blink", "no-escape"), true)
	T.eq(R.StandLetsOut("item_arcane_blink", "no-escape"), true)
	T.eq(R.StandLetsOut("item_blink", "cheaper"), false, "a cheaper stand stays")
	T.eq(R.StandLetsOut("item_force_staff", "no-escape"), false, "only Blink")
	T.eq(R.StandLetsOut("antimage_blink", "no-escape"), false, "a hero blink stays held")
	T.eq(R.CastJumpDist("location", 1500, 1200, nil), 1200, "to the cast range")
	T.eq(R.CastJumpDist("location", 800, 0, nil), 800, "no cast range known")
	T.eq(R.CastJumpDist("entity", 700, 550, 600), 600, "Force Staff on self: its push")
	T.eq(R.CastJumpDist("entity", 900, 700, nil), 900, "a leap onto a unit: its distance")
	T.eq(R.CastJumpDist("none", nil, 0, 650), 650, "a no-target leap: the game value")
	T.eq(R.CastJumpDist("none", nil, 0, nil), nil, "not known")
end)

-- Maintainer, 2026-12-31 ("agree to all defaults", #674): the cast guard lets a Blink out of a no-escape stand when it
-- costs less than standing, and prices caster-moving casts in the hold's move window.
T.test("hold still: the cast guard lets a cheap Blink out of a no-escape stand and prices move-window jumps", function()
	local bot, HoldStill = standingWarlock()
	local hold = bot._holdStill
	local here = bot:GetLocation()
	local point = Vector(here.x + 1000, here.y, 0)
	-- A cheaper stand: Blink stays held.
	T.eq(HoldStill.CastBlocked(bot, ability("item_blink", 1200), point, "location"), true)
	-- No-escape: 1000 x 0.55 = 550 against a 3000 threat and 1000 HP: it goes.
	hold.reason, hold.standCost = "no-escape", 3000
	T.eq(HoldStill.CastBlocked(bot, ability("item_blink", 1200), point, "location"), false)
	T.ok(printedLine("cast%-go why=rupture%-escape spell=item_blink") ~= nil, "the go line")
	-- Standing costs less than the jump: held.
	hold.standCost = 100
	T.eq(HoldStill.CastBlocked(bot, ability("item_blink", 1200), point, "location"), true)
	T.ok(printedLine("cast%-skip why=jump%-cost spell=item_blink") ~= nil, "the skip line")
	T.eq(HoldStill.CastBlocked(bot, ability("item_force_staff", 550), bot, "entity"), true, "Force Staff stays held")
	-- The move window: Force Staff on self pushes 600 (items.txt), 330 against a 100 walk: held; against 400: goes.
	hold.untilAt, hold.act, hold.reason, hold.walkCost = nil, "move", "zone", 100
	T.eq(HoldStill.CastBlocked(bot, ability("item_force_staff", 550), bot, "entity"), true)
	T.ok(printedLine("cast%-skip why=jump%-cost spell=item_force_staff") ~= nil, "the Force Staff line")
	hold.walkCost = 400
	T.eq(HoldStill.CastBlocked(bot, ability("item_force_staff", 550), bot, "entity"), false)
	-- Mirana's Leap: leap_distance 650 from the game values, 357 against a 100 walk.
	hold.walkCost = 100
	T.eq(HoldStill.CastBlocked(bot, ability("mirana_leap", 0), nil, "none"), true)
	-- A cast that does not move the caster, and a TP, go.
	T.eq(HoldStill.CastBlocked(bot, ability("warlock_upheaval", 1200), point, "location"), false)
	T.eq(HoldStill.CastBlocked(bot, ability("item_tpscroll", 0), nil, "none"), false)
end)

-- Headless game 347 t=2681: Puck's Jaunt went out in the move window as cast-free why=no-distance (jump-probe dist=529
-- lost=754 died=1). The hero file registers the distance to her Orb (bot._castJumpDist), and the guard prices it.
T.test("hold still: a Jaunt is priced by the distance its hero registers", function()
	local bot, HoldStill = standingWarlock()
	local hold = bot._holdStill
	hold.untilAt, hold.act, hold.reason, hold.walkCost = nil, "move", "zone", 100
	local orbDist = nil
	bot._castJumpDist = {
		puck_ethereal_jaunt = function()
			return orbDist
		end,
	}
	local jaunt = ability("puck_ethereal_jaunt", 0)
	-- No Orb in flight: nothing registered answers, the distance is not known and it goes as before.
	T.eq(HoldStill.CastBlocked(bot, jaunt, nil, "none"), false)
	T.ok(printedLine("cast%-free why=no%-distance spell=puck_ethereal_jaunt") ~= nil, "the free line")
	-- The Orb 1000 away: 1000 x Rupture's share against a 100 walk: held, with the distance in the line.
	orbDist = 1000
	T.eq(HoldStill.CastBlocked(bot, jaunt, nil, "none"), true)
	local line = printedLine("cast%-skip why=jump%-cost spell=puck_ethereal_jaunt")
	T.ok(line ~= nil and string.find(line, "dist=1000", 1, true) ~= nil, tostring(line))
	-- A dearer walk (and HP to spare): the Jaunt goes.
	hold.walkCost = 5000
	bot.GetHealth = function()
		return 20000
	end
	T.eq(HoldStill.CastBlocked(bot, jaunt, nil, "none"), false)
	T.ok(printedLine("cast%-go why=jump%-cheap spell=puck_ethereal_jaunt") ~= nil, "the go line")
	-- A registry entry that errors is ignored, not raised.
	bot._castJumpDist.puck_ethereal_jaunt = function()
		error("boom")
	end
	T.eq(HoldStill.CastBlocked(bot, jaunt, nil, "none"), false)
end)

T.test("puck: the Jaunt's distance is her own Orb's, nil without one", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_puck", slot = 2 })
	local ok, err = T.stub.load("bots/heroes/hero_puck")
	T.ok(ok, "hero_puck loads: " .. tostring(err))
	local distFn = bot._castJumpDist ~= nil and bot._castJumpDist.puck_ethereal_jaunt or nil
	T.ok(type(distFn) == "function", "registered")
	T.eq(distFn(bot), nil, "no Orb in flight")
	local here = bot:GetLocation()
	local orbAbility = {
		GetName = function()
			return "puck_illusory_orb"
		end,
	}
	local enemy = T.stub.teams[TEAM_DIRE][1]
	local list = {
		{ ability = orbAbility, location = Vector(here.x + 300, here.y, 0), caster = enemy },
		{ ability = orbAbility, location = Vector(here.x + 800, here.y, 0), caster = bot },
	}
	_G.GetLinearProjectiles = function()
		return list
	end
	T.near(distFn(bot), 800, 0.5, "her Orb, not an enemy Puck's")
end)

T.test("hold still: a Blink reads castable in a no-escape stand only", function()
	local bot = standingWarlock(function()
		CDOTABaseAbility_BotScript.IsFullyCastable = function()
			return true
		end
	end)
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	local blink = T.stub.newAbility("item_blink", bot)
	T.eq(blink:IsFullyCastable(), false, "a cheaper stand")
	bot._holdStill.reason = "no-escape"
	T.eq(blink:IsFullyCastable(), true, "no-escape: the Consider prices it")
	T.eq(T.stub.newAbility("antimage_blink", bot):IsFullyCastable(), false, "a hero blink stays held")
end)

-- Every walking step of the item think returns at once while the bot stands (the check sits inside each step, so
-- ItemUsageThink itself stays as other branches edit it).
T.test("hold still: each walking step of the item think asks Rules.Standing first", function()
	local check = 'require(GetScriptDirectory() .. "/lib/systems/hold_still_rules").Standing('
	local steps = {
		{ "bots/ability_item_usage_generic.lua", "function Usage.StopDeflectChase()" },
		{ "bots/ability_item_usage_generic.lua", "function Usage.WalkAfterDeflect(force)" },
		{ "bots/ability_item_usage_generic.lua", "function Usage.LeaveGlyphedTower()" },
		{ "bots/ability_item_usage_generic.lua", "function Usage.DeflectTowerAggro()" },
		{ "bots/ability_item_usage_generic.lua", "function Usage.WalkOutOfSnakes()" },
		{ "bots/lib/systems/tower_deny.lua", "function X.Tick(bot)" },
		{ "bots/lib/systems/maze_avoid.lua", "function MazeAvoid.Step(bot)" },
		{ "bots/lib/systems/last_hit_timing.lua", "function X.Tick(bot)" },
		{ "bots/lib/systems/last_hit_overlay.lua", "function X.Think(bot)" },
		{ "bots/lib/hero/special_units.lua", "function X.TryKiteInAttack(unit)" },
	}
	for _, step in ipairs(steps) do
		local source = T.read(step[1])
		local at = string.find(source, step[2], 1, true)
		T.ok(at ~= nil, step[2] .. " in " .. step[1])
		local nextFunction = string.find(source, "\nfunction ", at + 1, true) or #source
		local found = string.find(source, check, at, true)
		T.ok(found ~= nil and found < nextFunction, step[2] .. " checks the stand")
	end
end)

-- #375 (maintainer, Q13): a ruptured hero under Shallow Grave walks when standing has no escape either; games 256
-- t=3230 and 257 t=1302: Dazzle stood under his own grave (reason=no-escape) and died as it ended.
T.test("hold still: under Shallow Grave a ruptured no-escape walks (reason grave)", function()
	local R = rules()
	-- Game 256 shape: 26% HP, 11 s of Rupture, a threat far over his HP: the walk kills him, so it was a stand.
	local game256 = { health = 300, left = 11, threat = 4333, enemies = 2, speed = 310 }
	local act, reason = R.Decide(facts(game256))
	T.eq(act, "stand")
	T.eq(reason, "no-escape")
	game256.graveLeft = 4.5
	local walk
	act, reason, walk = R.Decide(facts(game256))
	T.eq(act, "move")
	T.eq(reason, "grave")
	T.ok(walk ~= nil and walk > 0, "the blocked walk is reported")
	-- A tower no-escape walks under the grave too.
	act, reason = R.Decide(facts({ towerHit = true, towerDps = 150, towerOut = 200, health = 220, graveLeft = 3 }))
	T.eq(act, "move")
	T.eq(reason, "grave")
end)

T.test("hold still: the grave walk only replaces a ruptured no-escape, and stops before the grave ends", function()
	local R = rules()
	-- A cheaper stand stays a stand under the grave (standing costs nothing there).
	local act, reason = R.Decide(facts({ graveLeft = 4 }))
	T.eq(act, "stand")
	T.eq(reason, "cheaper")
	-- A minefield no-escape stands: the decision is for Rupture.
	act, reason = R.Decide(facts({ why = "minefield", left = 9, health = 300, threat = 4000, graveLeft = 4 }))
	T.eq(act, "stand")
	T.eq(reason, "no-escape")
	-- GRAVE_MIN_LEFT (0.5 s) or less of the grave: stand again before it ends.
	act, reason = R.Decide(facts({ health = 300, left = 11, threat = 4333, enemies = 2, graveLeft = 0.5 }))
	T.eq(act, "stand")
	T.eq(reason, "no-escape")
	-- No grave (False Promise is not read as one): the old stand.
	act, reason = R.Decide(facts({ health = 300, left = 11, threat = 4333, enemies = 2, graveLeft = nil }))
	T.eq(reason, "no-escape")
	-- The stand after the grave walk is not held back by the move hysteresis.
	T.eq(R.Settle("move", 10, "stand", 10.3, "grave", "no-escape"), "stand")
end)
