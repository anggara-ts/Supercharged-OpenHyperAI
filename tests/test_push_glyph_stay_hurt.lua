-- bots/lib/systems/push_rules.lua: a tier 1 Glyph stay with nothing to hit stands past the tower's reach
-- (PushRules.GlyphStayHoldPoint's minDist), and it ends on the HP lost to anything but the tower in 2s
-- (PushRules.GlyphStayHurt, GlyphStayBlock "hurt"). #87, game 244 t=868-879 (Keeper at Radiant's top T1).
-- Below: what push.lua's glyph-stay-end line counts as the stay's (Push.GlyphStayEnd; game 246 t=1540-1542).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(a, b)
	return tostring(a) .. "/" .. tostring(b)
end

T.test("glyph stay: a hold with nothing to hit stands past the tower's reach (game 244 t=868, 749 of 868)", function()
	local R = rules()
	-- Tower at the origin, our side straight down (b = 0,-1), our creeps' centre at (0, -500): 200 behind it is 700
	-- from the tower, inside a reach of 868.
	local edge = 868 + R.GLYPH_STAY_HOLD_MARGIN
	local x, y = R.GlyphStayHoldPoint(0, 0, 0, -500, 0, -1, 200, 0, edge)
	T.near(x, 0, 1e-6, "straight behind: x")
	T.near(y, -968, 1e-6, "out to the reach + 100")
	x, y = R.GlyphStayHoldPoint(0, 0, 0, -500, 0, -1, 200, 150, edge)
	T.ok(math.sqrt(x * x + y * y) >= edge - 1e-6, "to the side: still past it")
	x, y = R.GlyphStayHoldPoint(0, 0, 0, -900, 0, -1, 200, 0, edge)
	T.near(y, -1100, 1e-6, "creeps already past the reach: centre + back, as before")
	x, y = R.GlyphStayHoldPoint(0, 0, 0, -500, 0, -1, 200, 0)
	T.near(y, -700, 1e-6, "no minimum given: as before")
end)

T.test("glyph stay: 0.15 of max HP lost in 2s to anything but the tower ends it (game 244 t=871-874)", function()
	local R = rules()
	-- Keeper: 1.00 until t=871, then Sniper's Shrapnel from the fog and Techies' blast; the tower shot our creeps.
	local samples = {}
	local function add(t, hp, towerOn)
		samples[#samples + 1] = { t = t, hp = hp, towerOn = towerOn }
	end
	add(870.0, 1.00, false)
	add(871.0, 1.00, false)
	add(872.0, 0.86, false)
	T.near(R.GlyphStayHurt(samples, 872.0), 0.14, 1e-6, "0.14 in 2s: not yet")
	local s = { tier = 1, waveBigger = true, hp = 0.86, allies = 4, enemies = 1, creeps = 3, hurt = 0.14 }
	T.eq(R.GlyphStayBlock(s), nil, "under 0.15: the stay goes on")
	add(872.6, 0.80, false)
	s.hp, s.hurt = 0.80, R.GlyphStayHurt(samples, 872.6)
	T.near(s.hurt, 0.20, 1e-6, "0.20 in 1.6s")
	T.eq(R.GlyphStayBlock(s), "hurt", "the stay ends why=hurt")
	T.eq(pair(R.GlyphWait(s)), "edge/tier1", "the wait goes to the edge (glyph-stay-end why=hurt)")
	-- Older samples leave the window; the last one at or before its start stays as the baseline.
	add(875.0, 0.80, false)
	T.near(R.GlyphStayHurt(samples, 875.0), 0, 1e-6, "nothing lost in the last 2s")
	T.eq(#samples, 2, "pruned to the baseline and the newest")
	-- The tower's shots are not counted here (the tower-on-me block reads them).
	local towerHits = {
		{ t = 10.0, hp = 1.00, towerOn = false },
		{ t = 10.5, hp = 0.90, towerOn = true },
		{ t = 11.0, hp = 0.80, towerOn = true },
		{ t = 11.5, hp = 0.75, towerOn = false },
	}
	T.near(R.GlyphStayHurt(towerHits, 11.5), 0, 1e-6, "drops next to a tower shot: not counted")
	-- A gap (another mode had the bot): the loss since the last sample counts in full.
	local gap = { { t = 20.0, hp = 0.9, towerOn = false }, { t = 23.0, hp = 0.6, towerOn = false } }
	T.near(R.GlyphStayHurt(gap, 23.0), 0.3, 1e-6, "0.3 since the last look")
	T.near(R.GlyphStayHurt({}, 5), 0, 1e-6, "no samples")
end)

-- A stay at Dire's glyphed bottom T1 (Push.GlyphStayThink): three of our creeps at it, nothing to hit. think and desire
-- set the clock and the bot's HP ratio, then run one push think, or only the desire (another mode has the bot).
local function stayScene()
	T.stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	T.stub.time = 1540
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	bot._level = 20
	for _, ally in ipairs(T.stub.teams[TEAM_RADIANT]) do
		ally._loc = Vector(-6000, -6000, 0)
	end
	for _, enemy in ipairs(T.stub.teams[TEAM_DIRE]) do
		enemy._loc = Vector(-6000, 6000, 0)
	end
	bot._loc = Vector(6000, -2800, 0)
	local tower = T.stub.newUnit({
		name = "npc_dota_badguys_tower1_bot",
		team = TEAM_DIRE,
		loc = Vector(6100, -2200, 0),
		hero = false,
	})
	tower.HasModifier = function(_, name)
		return name == "modifier_fountain_glyph"
	end
	tower.GetModifierRemainingDuration = function()
		return 5
	end
	tower.GetAttackRange = function()
		return 700
	end
	tower.IsTower = function()
		return true
	end
	tower.IsBuilding = tower.IsTower
	local ours = {}
	for i = 1, 3 do
		ours[i] = T.stub.newUnit({
			name = "npc_dota_creep_melee",
			team = TEAM_RADIANT,
			loc = Vector(5950 + 50 * i, -2550, 0),
			hero = false,
			maxHp = 550,
		})
	end
	bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and { tower } or {}
	end
	bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return enemy and {} or ours
	end
	local scene = { bot = bot }
	local function run(fn, time, hp)
		T.stub.time = time
		bot._hp = hp * bot._maxHp
		local ok, err = pcall(fn, bot, 3)
		T.ok(ok, tostring(err))
	end
	function scene.think(time, hp)
		run(Push.PushThink, time, hp)
	end
	function scene.desire(time, hp)
		run(Push.GetPushDesire, time, hp)
	end
	-- The glyph-stay-end line, "" while there is none.
	function scene.line()
		for _, printed in ipairs(T.stub.printed) do
			if string.find(printed, "glyph-stay-end", 1, true) then
				return printed
			end
		end
		return ""
	end
	return scene
end

local function has(line, text)
	T.ok(string.find(line, text, 1, true) ~= nil, "want '" .. text .. "' in: " .. line)
end

T.test("glyph-stay-end: HP lost after the bot left the push is not the stay's (game 246 t=1540-1542)", function()
	local s = stayScene()
	s.think(1540, 1.0)
	T.ok(s.bot._glyphWait ~= nil and s.bot._glyphWait.staying == true, "the stay started")
	s.think(1540.4, 0.9)
	T.eq(s.line(), "", "the stay goes on")
	-- Another mode has the bot from here on; it is hit there, and the wait is closed 2s after its last think.
	s.desire(1542.6, 0.5)
	has(s.line(), "why=glyph-left")
	has(s.line(), " held=0.4 hpLost=0.10 hp=0.50 ")
	has(s.line(), " after=2.2")
end)

T.test("glyph-stay-end: a stay that its own think ends counts that think's HP", function()
	local s = stayScene()
	s.think(1540, 1.0)
	s.think(1540.4, 0.7)
	has(s.line(), "why=hp-lost")
	has(s.line(), " held=0.4 hpLost=0.30 hp=0.70 ")
	has(s.line(), " after=0.0")
	-- Back in the push after 1.5s in another mode: the loss came in between.
	s = stayScene()
	s.think(1540, 1.0)
	s.think(1541.5, 0.7)
	has(s.line(), "why=hp-lost")
	has(s.line(), " held=0.0 hpLost=0.00 hp=0.70 ")
	has(s.line(), " after=1.5")
end)
