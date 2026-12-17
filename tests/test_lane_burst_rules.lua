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

T.test("lane burst: hysteresis - stay out until HP is above burst * BACK_FACTOR, at least HOLD_MIN", function()
	local R = rules()
	T.eq(R.Decide({ active = true, hp = 900, burst = 500, heroes = 2, since = 1 }), "keep", "inside HOLD_MIN")
	T.eq(R.Decide({ active = true, hp = 1250, burst = 500, heroes = 2, since = 5 }), "keep", "1250 < 2.6 x 500")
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
