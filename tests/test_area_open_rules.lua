-- bots/lib/systems/area_open_rules.lua and area_open.lua (#228): area initiators open into packed enemies when allies
-- can follow. Maintainer 2026-12-23 / 2026-12-24: 3+ enemy heroes in the spell's radius at the landing point, 2+
-- allies above 50% HP and not retreating who reach it within about 2s (walking or by their own Blink).
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_earthshaker" })
	return require(GetScriptDirectory() .. "/lib/systems/area_open_rules")
end

-- A follower that passes every check; tests change one field at a time.
local function ally(fields)
	local a = { alive = true, illusion = false, self = false, hp = 0.9, retreating = false, dist = 600, speed = 300 }
	for key, value in pairs(fields or {}) do
		a[key] = value
	end
	return a
end

T.test("area open rules: the decision's numbers", function()
	local R = load()
	T.eq(R.MIN_CAUGHT, 3, "3+ enemy heroes in the radius")
	T.eq(R.MIN_FOLLOWERS, 2, "2+ allies to follow")
	T.eq(R.FOLLOWER_HP, 0.5, "followers above 50% HP")
	T.eq(R.FOLLOW_SECONDS, 2, "followers reach the spot within about 2s")
end)

T.test("area open rules: every listed spell has a radius in the game data", function()
	local R = load()
	local count = 0
	for heroName, entry in pairs(R.SPELLS) do
		count = count + 1
		T.ok(string.find(heroName, "^npc_dota_hero_") ~= nil, "hero unit name " .. heroName)
		T.ok(type(entry.ability) == "string" and type(entry.radius) == "string", heroName .. " names its spell and key")
		T.ok(type(entry.generic) == "boolean", heroName .. " says whether the generic Blink initiate may open")
		local low, high = R.Radius(entry, 1), R.Radius(entry, nil)
		T.ok(low ~= nil and low > 0, heroName .. " radius at level 1, got " .. tostring(low))
		T.ok(high ~= nil and high >= low, heroName .. " radius at the top level, got " .. tostring(high))
	end
	T.eq(count, 9, "Echo Slam, Black Hole, Reverse Polarity, Chronosphere, Ravage, Epicenter, Vacuum, Overgrowth, RoC")
	-- 2026-12-11 game files (bots/lib/data/game_values.lua).
	T.eq(R.Radius(R.Spell("npc_dota_hero_earthshaker")), 700, "echo_slam_damage_range 700")
	T.eq(R.Radius(R.Spell("npc_dota_hero_sand_king")), 450, "epicenter_radius_base 450 (MANIFEST.ability.extraKeys)")
	T.eq(R.Radius(R.Spell("npc_dota_hero_dark_seer"), 1), 325, "Vacuum radius at level 1")
	T.eq(R.Radius(R.Spell("npc_dota_hero_dark_seer"), 4), 550, "Vacuum radius at level 4")
	T.eq(R.Radius(R.Spell("npc_dota_hero_warlock")), 600, "Rain of Chaos aoe 600")
	T.eq(R.Radius(nil, 1), nil, "no entry, no radius")
end)

T.test("area open rules: solo heroes are not in the table", function()
	local R = load()
	T.eq(R.Spell("npc_dota_hero_huskar"), nil, "Huskar keeps the plain count")
	T.eq(R.Spell("npc_dota_hero_bloodseeker"), nil, "Bloodseeker keeps the plain count")
	T.eq(R.Spell("npc_dota_hero_magnataur").generic, false, "Magnus opens only from his own Blink + RP combos")
	T.eq(R.Spell("npc_dota_hero_sand_king").generic, false, "Sand King's Epicenter goes before the Blink: not generic")
	T.eq(
		R.Spell("npc_dota_hero_warlock").generic,
		false,
		"Warlock casts Rain of Chaos from range: no Blink into the pack"
	)
	T.eq(R.Spell("npc_dota_hero_earthshaker").generic, true, "Earthshaker slams on landing")
end)

T.test("area open rules: Blink ranges from items.txt (GameValues.BlinkRange)", function()
	local R = load()
	T.eq(R.BlinkRange("item_blink"), 1200, "item_blink blink_range")
	T.eq(R.BlinkRange("item_overwhelming_blink"), 1200, "item_overwhelming_blink blink_range")
	T.eq(R.BlinkRange("item_swift_blink"), 1200, "item_swift_blink blink_range")
	T.eq(R.BlinkRange("item_arcane_blink"), 1400, "item_arcane_blink blink_range")
	T.eq(R.BlinkRange("item_force_staff"), nil, "not a Blink")
end)

T.test("area open rules: follower time, walking or by Blink", function()
	local R = load()
	T.near(R.FollowerEta(1100, 550, nil), 2.0, 1e-9, "1100 away at 550: 2s on foot")
	T.near(R.FollowerEta(1500, 300, 1200), 1.0, 1e-9, "Blink 1200, then 300 on foot at 300")
	T.eq(R.FollowerEta(900, 300, 1200), 0, "within the Blink's range: there at once")
	T.eq(R.FollowerEta(400, 0, nil), math.huge, "rooted or stunned: cannot walk there")
	T.eq(R.FollowerEta(nil, 300, nil), math.huge, "no distance read")
end)

T.test("area open rules: who counts as a follower", function()
	local R = load()
	T.ok(R.IsFollower(ally()), "healthy, close, not retreating")
	T.ok(not R.IsFollower(ally({ hp = 0.5 })), "at 50% HP: not above half")
	T.ok(R.IsFollower(ally({ hp = 0.51 })), "just above half")
	T.ok(not R.IsFollower(ally({ retreating = true })), "retreating")
	T.ok(not R.IsFollower(ally({ self = true })), "the opener himself")
	T.ok(not R.IsFollower(ally({ illusion = true })), "an illusion")
	T.ok(not R.IsFollower(ally({ alive = false })), "dead")
	T.ok(not R.IsFollower(ally({ dist = 700, speed = 300 })), "2.33s on foot")
	T.ok(R.IsFollower(ally({ dist = 600, speed = 300 })), "exactly 2s on foot")
	T.ok(R.IsFollower(ally({ dist = 1700, speed = 300, blinkRange = 1200 })), "1700 away with Blink: 1.67s")
	T.ok(not R.IsFollower(nil), "no ally")
	T.eq(
		R.CountFollowers({ ally(), ally({ hp = 0.3 }), ally({ dist = 5000 }), ally({ blinkRange = 1200, dist = 1500 }) }),
		2,
		"two of four can follow"
	)
	T.eq(R.CountFollowers(nil), 0, "no list")
end)

T.test("area open rules: the verdict and its reasons", function()
	local R = load()
	local s = {
		retreating = false,
		spellReady = true,
		needsBlink = true,
		blinkReady = true,
		caught = 3,
		followers = 2,
	}
	local ok, why = R.Verdict(s)
	T.ok(ok, "3 caught, 2 followers, spell and Blink ready")
	T.eq(why, "ok", "why=ok")
	s.followers = 1
	T.eq(select(2, R.Verdict(s)), "followers", "one follower: the old count rule stays")
	s.followers, s.caught = 2, 2
	T.eq(select(2, R.Verdict(s)), "caught", "two caught: not packed enough")
	s.caught, s.blinkReady = 4, false
	T.eq(select(2, R.Verdict(s)), "blink", "a Blink path without a ready Blink")
	s.needsBlink = false
	T.ok((R.Verdict(s)), "a cast-range path needs no Blink")
	s.spellReady = false
	T.eq(select(2, R.Verdict(s)), "spell", "the spell on cooldown")
	s.spellReady, s.retreating = true, true
	T.eq(select(2, R.Verdict(s)), "retreat", "a retreating opener never opens, whatever else holds")
end)

T.test("area open: a hero without an area spell is not touched", function()
	T.stub.reset({ hero = "npc_dota_hero_huskar" })
	local AreaOpen = require(GetScriptDirectory() .. "/lib/systems/area_open")
	T.eq(AreaOpen.Try(GetBot(), "blink", 1200, { needsBlink = true, blinkReady = true }), false, "Huskar: no open")
	T.eq(AreaOpen.BlinkOpen(GetBot(), 1200, nil), BOT_ACTION_DESIRE_NONE, "Huskar: the generic Blink keeps its count")
end)

T.test("area open: the team board's openers only when the board is in the build", function()
	T.stub.reset({ hero = "npc_dota_hero_earthshaker" })
	local AreaOpen = require(GetScriptDirectory() .. "/lib/systems/area_open")
	AreaOpen.board = nil
	local present = T.stub.fileExists(T.stub.modulePath("bots/lib/systems/team_board"))
	local state = AreaOpen.PostBoard("earthshaker_echo_slam")
	if present then
		T.eq(state, "on", "PR #514's board is in this build")
		local TeamBoard = require(GetScriptDirectory() .. "/lib/systems/team_board")
		T.ok(TeamBoard.Rules.OPENERS.earthshaker_echo_slam == true, "Echo Slam is a board opener now")
	else
		T.eq(state, "off", "no board in this build: nothing posted")
		T.eq(AreaOpen.PostBoard("enigma_black_hole"), "off", "the missing board is remembered")
	end
end)

T.test("area open: a board listing lasts the cast window, the board's own openers stay", function()
	T.stub.reset({ hero = "npc_dota_hero_earthshaker" })
	local AreaOpen = require(GetScriptDirectory() .. "/lib/systems/area_open")
	local openers = { puck_dream_coil = true }
	AreaOpen.board, AreaOpen.boardWindow, AreaOpen.boardUntil = openers, 4, {}
	T.eq(AreaOpen.PostBoard("earthshaker_echo_slam", 100), "on", "listed")
	T.ok(openers.earthshaker_echo_slam == true, "Echo Slam is a board opener during the window")
	AreaOpen.ExpireBoard(103.5)
	T.ok(openers.earthshaker_echo_slam == true, "still listed inside the window")
	AreaOpen.ExpireBoard(104.5)
	T.eq(openers.earthshaker_echo_slam, nil, "the listing ends after the window")
	T.eq(AreaOpen.PostBoard("puck_dream_coil", 100), "on", "a spell the board lists itself")
	AreaOpen.ExpireBoard(200)
	T.ok(openers.puck_dream_coil == true, "the board's own opener is left as it is")
end)
