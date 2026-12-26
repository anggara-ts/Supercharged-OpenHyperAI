-- bots/lib/systems/area_open_rules.lua and area_open.lua (#228): area initiators open into packed enemies when allies
-- can follow. Maintainer 2026-12-23 / 2026-12-24: 3+ enemy heroes in the spell's radius at the landing point, 2+
-- allies above 50% HP and not retreating who reach it within about 2s (walking or by their own Blink). Maintainer
-- 2026-12-25: 3.5s for an opener whose own path lands by Blink, 2s kept for one that walks in, and the hold and open
-- lines print the nearest ally's eta and the limit that applied.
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
	T.eq(R.FOLLOW_SECONDS_BLINK, 3.5, "3.5s when the opener's own path lands by Blink (2026-12-25)")
	T.eq(R.FollowSeconds(true), 3.5, "a path that lands by Blink")
	T.eq(R.FollowSeconds(false), 2, "a path that walks in or casts where it stands")
	T.eq(R.FollowSeconds(nil), 2, "no flag: the walking time")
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

T.test("area open rules: a Blink opener's followers get 3.5s, a walking opener's 2s", function()
	local R = load()
	local blink, walk = R.FollowSeconds(true), R.FollowSeconds(false)
	-- Games 245 and 246: allies stood next to Earthshaker and the landing was a Blink away. 1000 at 330 is 3.03s.
	local beside = ally({ dist = 1000, speed = 330 })
	T.ok(not R.IsFollower(beside), "3.03s, no limit given: the walking 2s")
	T.ok(not R.IsFollower(beside, walk), "3.03s: not a follower of a walking opener")
	T.ok(R.IsFollower(beside, blink), "3.03s: a follower of a Blink opener")
	T.ok(R.IsFollower(ally({ dist = 1155, speed = 330 }), blink), "exactly 3.5s on foot")
	T.ok(not R.IsFollower(ally({ dist = 1160, speed = 330 }), blink), "3.52s: too far for a Blink opener too")
	T.ok(not R.IsFollower(ally({ dist = 1000, speed = 330, hp = 0.4 }), blink), "at 40% HP: no follower at any limit")
	T.ok(not R.IsFollower(ally({ dist = 1000, speed = 330, retreating = true }), blink), "retreating: none either")
	-- A follower's own Blink still comes off its walk (FollowerEta), whatever the opener's path.
	T.ok(R.IsFollower(ally({ dist = 1800, blinkRange = 1200 }), walk), "600 on foot after its own Blink: 2s")
	T.ok(not R.IsFollower(ally({ dist = 2000, blinkRange = 1200 }), walk), "800 on foot after its own Blink: 2.67s")
	T.ok(R.IsFollower(ally({ dist = 2000, blinkRange = 1200 }), blink), "2.67s: in time for a Blink opener")
	local pack = { beside, ally({ dist = 1100, speed = 330 }), ally({ dist = 500 }), ally({ dist = 5000 }) }
	T.eq(R.CountFollowers(pack, walk), 1, "walking opener: only the ally 500 away")
	T.eq(R.CountFollowers(pack, blink), 3, "Blink opener: the two beside him count too")
	T.eq(R.CountFollowers(pack), 1, "no limit given: the walking 2s")
end)

T.test("area open rules: the nearest ally who may follow (the lines' eta)", function()
	local R = load()
	T.eq(R.NearestEta(nil), nil, "no list: no eta")
	T.eq(R.NearestEta({}), nil, "no ally: no eta")
	local low = ally({ hp = 0.3, dist = 100 })
	local leaving = ally({ retreating = true, dist = 100 })
	local dead = ally({ alive = false })
	T.eq(R.NearestEta({ low, leaving, dead }), nil, "low, retreating and dead allies: nobody may follow")
	T.near(
		R.NearestEta({ ally({ dist = 1200 }), ally({ dist = 900 }), low }),
		3.0,
		1e-9,
		"the closest ally who passes the HP and retreat checks, not the low one next to the spot"
	)
	T.near(R.NearestEta({ ally({ dist = 3000 }) }), 10.0, 1e-9, "past every limit: the eta is still read")
	T.eq(R.NearestEta({ ally({ dist = 900, blinkRange = 1200 }) }), 0, "an ally whose own Blink reaches the spot")
	T.eq(R.NearestEta({ ally({ speed = 0 }) }), math.huge, "an ally who cannot move never arrives")
	T.ok(R.MayFollow(ally({ dist = 9000 })), "MayFollow does not read the distance")
	T.ok(not R.MayFollow(ally({ hp = 0.5 })), "at 50% HP: not above half")
	T.ok(not R.MayFollow(ally({ self = true })), "the opener himself")
	T.ok(not R.MayFollow(ally({ illusion = true })), "an illusion")
	T.ok(not R.MayFollow(ally({ onBuilding = true })), "hits a building: it stays on it (game 252 t=2019)")
	T.eq(R.CountFollowers({ ally(), ally({ onBuilding = true }) }), 1, "so it is no follower")
	T.ok(not R.MayFollow(nil), "no ally")
end)

T.test("area open rules: the lines' eta and limit text", function()
	local R = load()
	T.eq(R.EtaText(nil), "-", "no ally may follow")
	T.eq(R.EtaText(math.huge), "-", "an ally who never arrives")
	T.eq(R.EtaText(0), "0.0", "there already")
	T.eq(R.EtaText(3.03), "3.0", "one decimal")
	T.eq(R.EtaText(4.26), "4.3", "rounded")
	T.eq(R.LimitText(R.FollowSeconds(false)), "2", "limit=2")
	T.eq(R.LimitText(R.FollowSeconds(true)), "3.5", "limit=3.5")
	T.eq(R.LimitText(nil), "2", "no limit: the walking time")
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

-- The first captured line that holds text.
local function lineWith(text)
	for _, line in ipairs(T.stub.printed) do
		if string.find(tostring(line), text, 1, true) then
			return tostring(line)
		end
	end
	return nil
end

T.test("area open: the hold and open lines end with the nearest ally's eta and the limit", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_earthshaker", time = 1604 })
	local AreaOpen = require(GetScriptDirectory() .. "/lib/systems/area_open")
	T.stub.printed = {}
	local slam = "earthshaker_echo_slam"
	local far = { why = "followers", spell = slam, caught = 3, followers = 0, eta = 4.26, limit = 3.5 }
	AreaOpen.LogHold(bot, "blink-slam", far)
	T.eq(
		lineWith("hold via=blink-slam"),
		"[SHy-AREAOPEN] t=1604 earthshaker hold via=blink-slam why=followers spell=earthshaker_echo_slam caught=3 followers=0 eta=4.3 limit=3.5",
		"a Blink path's hold: the nearest ally is 4.3s away, the limit was 3.5"
	)
	AreaOpen.LogHold(bot, "fissure", { why = "followers", spell = slam, caught = 5, followers = 0, limit = 2 })
	T.eq(
		lineWith("hold via=fissure"),
		"[SHy-AREAOPEN] t=1604 earthshaker hold via=fissure why=followers spell=earthshaker_echo_slam caught=5 followers=0 eta=- limit=2",
		"a walking path's hold with no ally who may follow"
	)
	AreaOpen.LogOpen(bot, "blink-slam", {
		spell = slam,
		caught = 3,
		followers = 2,
		radius = 700,
		dist = 1100,
		board = "off",
		eta = 2.96,
		limit = 3.5,
	})
	T.eq(
		lineWith("open via=blink-slam"),
		"[SHy-AREAOPEN] t=1604 earthshaker open via=blink-slam spell=earthshaker_echo_slam caught=3 followers=2 radius=700 dist=1100 board=off eta=3.0 limit=3.5",
		"the open line"
	)
end)

-- AreaOpen.Try on a spot with three enemy heroes and the stub's team around it: Lina 900 and Tidehunter 1020 from the
-- spot (3.0s and 3.4s at the stub's 300 speed), Rubick next to it at 40% HP, Lion far away. Echo Slam is ready.
local function packCase()
	local bot = T.stub.reset({ hero = "npc_dota_hero_earthshaker", time = 1604 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local AreaOpen = require(GetScriptDirectory() .. "/lib/systems/area_open")
	local slam = bot:GetAbilityByName("earthshaker_echo_slam")
	slam.IsTrained = function()
		return true
	end
	slam.IsFullyCastable = function()
		return true
	end
	slam.GetLevel = function()
		return 1
	end
	bot._loc = Vector(-1100, 0, 0)
	GetTeamMember(2)._loc = Vector(-900, 0, 0)
	GetTeamMember(3)._loc = Vector(0, 1020, 0)
	GetTeamMember(4)._loc = Vector(100, 0, 0)
	GetTeamMember(4)._hp = 400
	GetTeamMember(5)._loc = Vector(-6000, 0, 0)
	-- Only the count is read.
	Fu.GetEnemiesNearLoc = function()
		return { 1, 2, 3 }
	end
	Fu.IsLocationInChrono = function()
		return false
	end
	Fu.IsLocationInBlackHole = function()
		return false
	end
	T.stub.printed = {}
	return bot, AreaOpen, Vector(0, 0, 0), Fu
end

T.test("area open: a path that lands by Blink reads its followers at 3.5s, a walking path at 2s", function()
	local bot, AreaOpen, spot, Fu = packCase()
	local blinkPath = { needsBlink = true, blinkReady = true, at = spot }
	local opened, _, info = AreaOpen.Try(bot, "blink-slam", 1199, blinkPath)
	T.ok(opened, "Blink path: Lina (3.0s) and Tidehunter (3.4s) are in time")
	T.eq(info.limit, 3.5, "the Blink limit applied")
	T.eq(info.followers, 2, "two followers: Rubick is at 40% HP and Lion is far")
	T.near(info.eta, 3.0, 1e-9, "the nearest ally who may follow is Lina, not the low Rubick next to the spot")
	local openLine = lineWith("open via=blink-slam")
	T.ok(openLine ~= nil, "the open line printed")
	T.ok(string.find(openLine, " followers=2 ", 1, true) ~= nil, openLine)
	T.ok(string.find(openLine, " eta=3.0 limit=3.5", 1, true) ~= nil, openLine)

	-- The same allies and spot on a walking path (Earthshaker's Fissure engage): nobody arrives within 2s.
	local walked, _, held = AreaOpen.Try(bot, "fissure", 0, { at = spot })
	T.eq(walked, false, "walking path: held")
	T.eq(held.why, "followers", "held for followers")
	T.eq(held.limit, 2, "the walking limit applied")
	T.eq(held.followers, 0, "no follower within 2s")
	T.near(held.eta, 3.0, 1e-9, "the same nearest ally")
	T.eq(
		lineWith("hold via=fissure"),
		"[SHy-AREAOPEN] t=1604 earthshaker hold via=fissure why=followers spell=earthshaker_echo_slam caught=3 followers=0 eta=3.0 limit=2",
		"the hold line shows the ally 3.0s away against the limit of 2"
	)

	-- Two caught: the followers are not read, so the hold says eta=- (and followers=0) with the path's limit.
	Fu.GetEnemiesNearLoc = function()
		return { 1, 2 }
	end
	local few, _, short = AreaOpen.Try(bot, "blink-slam", 1199, blinkPath)
	T.eq(few, false, "two caught: held")
	T.eq(short.why, "caught", "held for the count")
	T.eq(short.eta, nil, "followers not read")
	T.eq(
		lineWith("hold via=blink-slam"),
		"[SHy-AREAOPEN] t=1604 earthshaker hold via=blink-slam why=caught spell=earthshaker_echo_slam caught=2 followers=0 eta=- limit=3.5",
		"the hold line of a pack that is too small"
	)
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
