-- bots/lib/systems/lane_burst_rules.lua and lane_burst.lua: step out of a two-hero kill lane (#448; games 170-172,
-- Wraith King died from about half HP to MudBot's Mars + Lion while the laning HP gates waited for 40%).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_skeleton_king" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_burst_rules")
end

T.test("lane burst: one enemy hero is a 1v1 trade, no burst", function()
	local R = rules()
	T.eq(R.Burst({ 400 }), 0)
	T.eq(R.Burst({}), 0)
	T.eq(R.Burst({ 250, 300 }), 550)
	T.eq(R.Burst({ 250, -10, 100 }), 350, "a negative read counts as 0")
end)

T.test("lane burst: start below burst * LEAVE_FACTOR with two heroes near", function()
	local R = rules()
	-- Game 172 t=515: Wraith King about 52% of ~1000 HP, Mars + Lion near.
	T.eq(R.Decide({ active = false, hp = 520, burst = 500, heroes = 2 }), "start")
	local _, why = R.Decide({ active = false, hp = 520, burst = 500, heroes = 2 })
	T.eq(why, "burst")
	T.eq(R.Decide({ active = false, hp = 900, burst = 500, heroes = 2 }), "start", "game 173: 900 < 2.0 x 500")
	T.eq(R.Decide({ active = false, hp = 1050, burst = 500, heroes = 2 }), nil, "HP above burst * LEAVE_FACTOR")
	T.eq(R.Decide({ active = false, hp = 100, burst = 0, heroes = 1 }), nil, "one hero: the other rules decide")
end)

T.test("lane burst: stay out until HP is over the start line (safe) or BACK_FACTOR (hp), at least HOLD_MIN", function()
	local R = rules()
	T.eq(R.Decide({ active = true, hp = 900, burst = 500, heroes = 2, since = 1 }), "keep", "inside HOLD_MIN")
	T.eq(R.Decide({ active = true, hp = 900, burst = 500, heroes = 2, since = 5 }), "keep", "900 < 2.0 x 500")
	-- Game 189: the burst read fell under the start line; the end comes then, not at 2.6x (#387).
	local endAct, endWhy = R.Decide({ active = true, hp = 1250, burst = 500, heroes = 2, since = 5 })
	T.eq(endAct, "end", "1250 >= 2.0 x 500")
	T.eq(endWhy, "safe")
	local act, why = R.Decide({ active = true, hp = 1310, burst = 500, heroes = 2, since = 5 })
	T.eq(act, "end")
	T.eq(why, "hp")
	T.eq(
		R.Decide({ active = true, hp = 300, burst = 0, heroes = 1, since = 5, fewFor = 1 }),
		"keep",
		"one hero gone for 1 s"
	)
	act, why = R.Decide({ active = true, hp = 300, burst = 0, heroes = 1, since = 5, fewFor = R.FEW_HEROES_SECS })
	T.eq(act, "end")
	T.eq(why, "heroes")
	act, why = R.Decide({ active = true, hp = 300, burst = 500, heroes = 2, since = R.HOLD_MAX })
	T.eq(act, "end")
	T.eq(why, "cap")
end)

T.test("lane burst: right after an end a new start needs HP below the burst itself", function()
	local R = rules()
	T.eq(R.Decide({ active = false, hp = 550, burst = 500, heroes = 2, sinceEnd = 1 }), nil, "no start / end loop")
	local act, why = R.Decide({ active = false, hp = 450, burst = 500, heroes = 2, sinceEnd = 1 })
	T.eq(act, "start")
	T.eq(why, "burst-rearm")
	T.eq(R.Decide({ active = false, hp = 550, burst = 500, heroes = 2, sinceEnd = R.REARM }), "start")
end)

T.test("lane burst: low HP goes behind our tower, otherwise the stand-off", function()
	local R = rules()
	T.eq(R.To(0.3, true), "tower")
	T.eq(R.To(0.3, false), "standoff", "no tower left")
	T.eq(R.To(0.5, true), "standoff")
end)

-- API side against the stub.
local function setup(hp, damages)
	local bot = T.stub.reset({ hero = "npc_dota_hero_skeleton_king", time = 400 })
	local Burst = require(GetScriptDirectory() .. "/lib/systems/lane_burst")
	bot._hp = hp
	for _, enemy in ipairs(T.stub.teams[TEAM_DIRE]) do
		enemy._loc = bot._loc + T.stub.Vector(5000, 0, 0)
	end
	for index, damage in ipairs(damages) do
		local enemy = T.stub.teams[TEAM_DIRE][index]
		enemy._loc = bot._loc + T.stub.Vector(400 + index * 100, 0, 0)
		enemy.GetEstimatedDamageToTarget = function()
			return damage
		end
	end
	local moves = {}
	bot.Action_MoveToLocation = function(_, loc)
		moves[#moves + 1] = loc
	end
	return bot, Burst, moves
end

local function printed(word)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			return line
		end
	end
	return nil
end

T.test("lane burst: two heroes out-burst the bot - it walks out and logs once", function()
	local bot, Burst, moves = setup(500, { 250, 300 })
	T.eq(Burst.Think(bot, nil), true)
	T.ok(printed("burst-back hp=500") ~= nil, "the start line")
	T.ok(#moves >= 1, "a move order")
	T.ok(bot._burstBack ~= nil)
	T.stub.time = 400.1
	T.eq(Burst.Think(bot, nil), true, "keeps the step out")
end)

T.test("lane burst: one hero near gives no step out, only the laning rules", function()
	local bot, Burst, moves = setup(200, { 400 })
	T.eq(Burst.Think(bot, nil), false)
	T.eq(#moves, 0)
	T.eq(printed("burst-back hp="), nil)
end)

T.test("lane burst: healthy against two heroes - a burst-check line, no order", function()
	local bot, Burst, moves = setup(1500, { 250, 300 })
	T.eq(Burst.Think(bot, nil), false)
	T.eq(#moves, 0)
	T.ok(printed("burst-check hp=1500") ~= nil, "the diagnostic line")
end)

T.test("lane burst: the stand-off spot uses the laning mode's lane, not the engine's (Io, games 306-318)", function()
	-- Io laned bottom (Radiant pos 5) while her engine lane read mid: every burst-back of hers aimed line, laneDist=5800-7150.
	local function run(lane)
		local bot, Burst = setup(500, { 250, 300 })
		bot._lane = LANE_MID
		local asked = {}
		_G.GetAmountAlongLane = function(askedLane)
			asked[#asked + 1] = askedLane
			return { amount = 0.5, distance = askedLane == LANE_BOT and 0 or 6500 }
		end
		T.eq(Burst.Think(bot, nil, lane), true, "a step out")
		return printed("burst-back hp=500"), asked
	end
	local line, asked = run(LANE_BOT)
	T.ok(line ~= nil and string.find(line, "aim=lane", 1, true) ~= nil, "on the lane path: " .. tostring(line))
	T.ok(string.find(line, "laneDist=0", 1, true) ~= nil, "laneDist read on that lane")
	T.ok(#asked > 0, "the lane path was read")
	for _, askedLane in ipairs(asked) do
		T.eq(askedLane, LANE_BOT, "only the laning lane")
	end
	-- No lane given: the engine's lane, as before (here off the path, so the straight line).
	line = run(nil)
	T.ok(line ~= nil and string.find(line, "aim=line", 1, true) ~= nil, "the old fallback: " .. tostring(line))
end)

T.test("lane burst: game 173 numbers start now; the keep radius covers the stand-off spot", function()
	local R = rules()
	-- Crystal Maiden t=574: hp=820 burst=800 (started at 1.2 too, too late); Wraith King t=129: hp=568 burst=220 (2.6x, not yet).
	T.eq(R.Decide({ active = false, hp = 820, burst = 800, heroes = 2 }), "start")
	T.eq(R.Decide({ active = false, hp = 568, burst = 220, heroes = 2 }), nil, "2.58x stays")
	T.eq(R.Decide({ active = false, hp = 430, burst = 220, heroes = 2 }), "start", "under 2.0x")
	T.ok(R.KEEP_RADIUS > R.STANDOFF_DIST, "a bot at the stand-off spot still counts the heroes it left")
end)

-- A bottom-lane-like path: along x from (-6000,-6000) to the corner (6000,-6000), then up along y to (6000,6000).
local function cornerLane(amount)
	local d = 24000 * amount
	if d <= 12000 then
		return { x = -6000 + d, y = -6000 }
	end
	return { x = 6000, y = -6000 + (d - 12000) }
end

local function lineDist(p)
	-- Distance of p from the corner path above.
	local dx = math.abs(p.y + 6000) -- off the horizontal leg
	local dy = math.abs(p.x - 6000) -- off the vertical leg
	if p.x <= 6000 and p.y <= -6000 + 1 then
		return dx
	end
	return math.min(dx, dy)
end

T.test("lane burst: the stand-off spot steps back along the lane, not into the jungle (live game 177)", function()
	local R = rules()
	local fountain = { x = -7000, y = -6700 }
	-- Threat past the corner, on the vertical leg (MudBot's Mars at 6234,-4779 in game 177, lane-local here).
	local threat = { x = 6000, y = -4800 }
	local amount = (12000 + 1200) / 24000
	local sign = R.LaneSign(cornerLane, amount, fountain)
	T.eq(sign, -1, "our side is toward the lower amount")
	local spot, at = R.LaneSpot(cornerLane, amount, sign, threat, R.STANDOFF_DIST, nil)
	T.ok(spot ~= nil, "a spot on the lane")
	T.ok(lineDist(spot) <= 300, "on the lane path, not in the jungle")
	T.ok(math.sqrt((spot.x - threat.x) ^ 2 + (spot.y - threat.y) ^ 2) >= R.STANDOFF_DIST, "at least the stand-off away")
	T.ok(at < amount, "back toward our side")
	-- The old straight line toward the fountain ended ~1200 off the path.
	local dx, dy = fountain.x - threat.x, fountain.y - threat.y
	local len = math.sqrt(dx * dx + dy * dy)
	local old = { x = threat.x + dx / len * R.STANDOFF_DIST, y = threat.y + dy / len * R.STANDOFF_DIST }
	T.ok(lineDist(old) > 300, "the old spot was off the lane")
end)

T.test("lane burst: on a straight lane the spot is the stand-off back along it", function()
	local R = rules()
	local threat = { x = 0, y = -6000 }
	local amount = 6000 / 24000
	local spot = R.LaneSpot(cornerLane, amount, -1, threat, R.STANDOFF_DIST, nil)
	T.ok(spot ~= nil)
	T.ok(math.abs(spot.y + 6000) < 1, "on the lane")
	T.ok(spot.x <= -1200 and spot.x > -1200 - 24000 * R.LANE_STEP - 1, "about the stand-off behind the threat")
end)

T.test("lane burst: stepping past our tower hands over to the tower spot", function()
	local R = rules()
	local threat = { x = 0, y = -6000 }
	local amount = 6000 / 24000
	local towerAmount = (6000 - 600) / 24000
	local spot, why = R.LaneSpot(cornerLane, amount, -1, threat, R.STANDOFF_DIST, towerAmount)
	T.eq(spot, nil)
	T.eq(why, "tower")
end)

T.test("lane burst: no step out at 60%+ HP unless 2+ heroes attack or a disable (live game 180)", function()
	local R = rules()
	-- Game 180 t=91: Lion hp=545 share=0.83 burst=296 stepped out to 1200 (545 < 2.0 x 296).
	local s = { active = false, hp = 545, burst = 296, heroes = 2, share = 0.83, attackers = 0 }
	local act, why = R.Decide(s)
	T.eq(act, nil)
	T.eq(why, "share")
	s.attackers = 2
	T.eq(R.Decide(s), "start", "two heroes attacking him")
	s.attackers, s.disabled = 1, true
	T.eq(R.Decide(s), "start", "stunned")
	s.disabled, s.share = false, 0.55
	T.eq(R.Decide(s), "start", "under SAFE_SHARE")
	s.share = nil
	T.eq(R.Decide(s), "start", "no share given: the old rule")
end)

T.test("lane burst: a lethal burst steps out even at 60%+ HP (live game 188 decision)", function()
	local R = rules()
	-- Game 187 t=552: Crystal Maiden hp=584 share=0.77, Mars + Lion burst=800, nobody hitting her yet: skip=share, dead 3 s later.
	local act, why = R.Decide({ active = false, hp = 584, burst = 800, heroes = 2, share = 0.77, attackers = 0 })
	T.eq(act, "start")
	T.eq(why, "lethal")
	-- Game 187, her 6:00 death: burst 328 against 720 HP (share above SAFE_SHARE) is not lethal, so the harass skip stays.
	act, why = R.Decide({ active = false, hp = 720, burst = 328, heroes = 2, share = 0.95, attackers = 0 })
	T.eq(act, nil)
	T.eq(why, "share")
	-- Exactly lethal counts.
	T.eq(select(2, R.Decide({ active = false, hp = 500, burst = 500, heroes = 2, share = 0.7 })), "lethal")
	-- Below SAFE_SHARE the old reason stays.
	T.eq(select(2, R.Decide({ active = false, hp = 400, burst = 800, heroes = 2, share = 0.5 })), "burst")
	-- One hero near: other rules decide, as before.
	T.eq(R.Decide({ active = false, hp = 300, burst = 800, heroes = 1, share = 0.7 }), nil)
end)

T.test("lane burst: HP under 1.5x the burst is lethal at 60%+ HP with no chain (Q37, games 306-318)", function()
	local R = rules()
	T.eq(R.LETHAL, 1.5)
	-- The three support deaths right after a skip=share, HP 1.19-1.28x the burst: each one steps out now.
	for _, case in ipairs({ { 401, 328, 0.61 }, { 586, 492, 0.75 }, { 628, 490, 0.83 } }) do
		local act, why =
			R.Decide({ active = false, hp = case[1], burst = case[2], heroes = 2, share = case[3], attackers = 0 })
		T.eq(act, "start", case[1] .. "/" .. case[2])
		T.eq(why, "lethal")
	end
	-- Exactly 1.5x counts as lethal; just over it the harass skip stays.
	T.eq(select(2, R.Decide({ active = false, hp = 600, burst = 400, heroes = 2, share = 0.7 })), "lethal")
	T.eq(select(2, R.Decide({ active = false, hp = 601, burst = 400, heroes = 2, share = 0.7 })), "share")
	-- Under a chain the line stays 1.25x of the chain burst (Q37 changes the no-chain case only).
	T.eq(select(2, R.Decide({ active = false, hp = 630, burst = 500, heroes = 2, share = 0.7, chain = 2 })), "share")
	T.eq(select(2, R.Decide({ active = false, hp = 620, burst = 500, heroes = 2, share = 0.7, chain = 2 })), "chain")
	-- The REARM window keeps its own line (HP under the burst itself).
	T.eq(R.Decide({ active = false, hp = 450, burst = 400, heroes = 2, share = 0.7, sinceEnd = 2 }), nil)
end)

T.test("lane burst: a stun chain needs two heroes with a ready disable (game 189 5:00)", function()
	local R = rules()
	-- Impale 1.6 (rank 2) on Lion, Spear of Mars 1.6 on Mars: 3.2 s more of their damage.
	T.near(R.ChainSecs({ { hero = 1, secs = 1.6 }, { hero = 2, secs = 1.6 } }), 3.2, 1e-9)
	T.eq(R.ChainSecs({ { hero = 1, secs = 1.6 } }), 0, "one hero: no chain")
	T.eq(R.ChainSecs({ { hero = 1, secs = 1.6 }, { hero = 1, secs = 2.0 } }), 0, "two disables of one hero")
	T.near(
		R.ChainSecs({ { hero = 1, secs = 1.3 }, { hero = 1, secs = 2.2 }, { hero = 2, secs = 1.6 } }),
		3.8,
		1e-9,
		"the longest disable per hero"
	)
	T.eq(R.ChainSecs({ { hero = 1, secs = 2.2 }, { hero = 2, secs = 2.2 } }), R.CHAIN_CAP, "capped")
	T.eq(R.ChainSecs({}), 0)
	T.near(R.Window(3.2), R.DURATION + 3.2, 1e-9)
	T.eq(R.Window(0), R.DURATION)
	T.eq(R.CHAIN_EXTRA.mars_spear[1], "stun_duration", "Spear of Mars' own value name")
end)

T.test("lane burst: a stun chain steps out at 60%+ HP below CHAIN_LETHAL x its burst (game 189 5:00)", function()
	local R = rules()
	-- Game 189 t=306: Wraith King hp=789 share=0.80, Mars + Lion burst=392 over 3 s: skip=share, then 0.80 -> 0.27 in 5 s
	-- (about 530 HP). Read over the chain (3 s + 3.2 s), their burst is about 650.
	local s = { active = false, hp = 789, share = 0.80, attackers = 0, heroes = 2, burst = 392 }
	T.eq(select(2, R.Decide(s)), "share", "the 3 s read: the harass skip, as in the game")
	s.burst, s.chain = 650, 3.2
	local act, why = R.Decide(s)
	T.eq(act, "start", "789 < 1.25 x 650")
	T.eq(why, "chain")
	s.chain = 0
	T.eq(select(2, R.Decide(s)), "lethal", "the same 650 without a chain: 789 < 1.5 x 650 (Q37)")
	s.burst = 520
	T.eq(select(2, R.Decide(s)), "share", "without a chain over 1.5 x the burst: 789 > 780")
	-- A big HP pool still stays under a chain.
	s.hp, s.chain = 900, 3.2
	T.eq(select(2, R.Decide(s)), "share", "900 > 1.25 x 650")
	-- Below SAFE_SHARE the old reason stays.
	s.hp, s.share = 500, 0.5
	T.eq(select(2, R.Decide(s)), "burst")
end)

T.test("lane burst: the step out ends at 60%+ HP with no lethal burst, or over the start line (game 189)", function()
	local R = rules()
	-- Game 189 t=61-76: Wraith King out from hp=337 against burst=183; it ended only by the cap at 15 s (hp=387).
	local act, why = R.Decide({ active = true, hp = 387, burst = 183, heroes = 2, since = 6, share = 0.52 })
	T.eq(act, "end", "387 >= 2.0 x 183")
	T.eq(why, "safe")
	T.eq(R.Decide({ active = true, hp = 350, burst = 183, heroes = 2, since = 6, share = 0.47 }), "keep")
	-- At 60%+ HP over the lethal line (1.5 x the burst, Q37): back to the wave.
	act, why = R.Decide({ active = true, hp = 600, burst = 380, heroes = 2, since = 4, share = 0.62, attackers = 0 })
	T.eq(act, "end")
	T.eq(why, "hp")
	-- Game 307 t=158-161: Io back at 60% HP with HP 1.23x the burst ended why=hp and died 11 s later; now she stays out.
	T.eq(R.Decide({ active = true, hp = 400, burst = 325, heroes = 2, since = 3, share = 0.6, attackers = 0 }), "keep")
	-- Under a chain the lethal line is 1.25 x the burst: 600 < 500 x 1.25 stays out.
	T.eq(
		R.Decide({ active = true, hp = 600, burst = 500, heroes = 2, since = 4, share = 0.62, attackers = 0, chain = 3 }),
		"keep"
	)
	-- Two heroes hitting him: no high-HP end.
	T.eq(R.Decide({ active = true, hp = 600, burst = 400, heroes = 2, since = 4, share = 0.62, attackers = 2 }), "keep")
end)

T.test("lane burst: by our wave at our tower, out of the enemy heroes' reach (game 189 1:01-2:44)", function()
	local R = rules()
	local tower = { x = 0, y = 0 }
	local creeps = { { x = 300, y = 0 }, { x = 2000, y = 0 } }
	-- Melee Wraith King, reach 130; MudBot's Mars (melee, 150 + 100) at 700 along the lane.
	local spot = R.TowerWaveSpot(creeps, tower, { { x = 700, y = 0, r = 250 } }, 130)
	T.ok(spot ~= nil, "a spot by the creep at the tower")
	local function d(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
	end
	T.ok(d(spot, creeps[1]) <= 131, "in reach of the creep")
	T.ok(d(spot, tower) <= R.TOWER_COVER, "inside the tower's cover")
	T.ok(d(spot, { x = 700, y = 0 }) >= 250, "outside Mars' reach")
	T.ok(d(spot, tower) < 300, "the side toward the tower")
	-- Lion (ranged 550 + 100) standing on the creep: no safe point, the caller keeps the spot behind the tower.
	T.eq(R.TowerWaveSpot(creeps, tower, { { x = 300, y = 0, r = 650 } }, 130), nil)
	-- The wave is not at our tower.
	T.eq(R.TowerWaveSpot({ { x = 2000, y = 0 } }, tower, {}, 130), nil)
	T.eq(R.TowerWaveSpot({}, tower, {}, 130), nil)
end)

T.test("lane burst: the API reads a ready chain and the longer window (game 189)", function()
	local bot, Burst = setup(789, { 0, 0 })
	bot._maxHp = 986
	local enemies = T.stub.teams[TEAM_DIRE]
	local function ability(name, value)
		return {
			GetName = function()
				return name
			end,
			GetLevel = function()
				return 2
			end,
			GetCooldownTimeRemaining = function()
				return 0
			end,
			GetManaCost = function()
				return 100
			end,
			GetCastRange = function()
				return 650
			end,
			GetSpecialValueFloat = function()
				return value
			end,
		}
	end
	local windows = {}
	for index, name in ipairs({ "lion_impale", "mars_spear" }) do
		local enemy = enemies[index]
		enemy._mana = 300
		enemy._slots = { [0] = ability(name, 1.6) }
		enemy.GetEstimatedDamageToTarget = function(_, _, _, window)
			windows[#windows + 1] = window
			-- 196 per 3 s each, more over a longer window.
			return 196 * window / 3
		end
	end
	T.stub.time = 306
	local backed = Burst.Think(bot, nil)
	T.eq(backed, true, "the chain burst (about 2 x 196 x 6.2 / 3 = 810) beats 789 / 1.25")
	local line = printed("burst-back hp=789")
	T.ok(line ~= nil, "the start line")
	T.ok(string.find(line, "chain=3.2", 1, true) ~= nil, "chain= on the line")
	T.ok(string.find(line, "why=chain", 1, true) ~= nil, "why=chain")
	local longest = 0
	for _, window in ipairs(windows) do
		longest = math.max(longest, window)
	end
	T.near(longest, 6.2, 1e-6, "read over 3 s + 3.2 s")
end)

T.test("lane burst: the stun-chain read asks no enemy cooldown (the engine refuses it, #348, live game 236)", function()
	local src = T.read("bots/lib/systems/lane_burst.lua")
	T.ok(src:find("ability:GetCooldownTimeRemaining()", 1, true) == nil, "no cooldown read on an enemy's ability")
	T.ok(src:find('EnemySpells.State(enemy:GetUnitName(), name, DotaTime()) == "cooldown"', 1, true) ~= nil)
	local EnemySpells = require(GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
	EnemySpells.Reset()
	T.eq((EnemySpells.State("npc_dota_hero_lion", "lion_impale", 100)), "unknown", "never seen used: counts as ready")
end)
