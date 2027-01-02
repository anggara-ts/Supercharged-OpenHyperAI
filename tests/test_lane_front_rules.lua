-- bots/lib/systems/lane_front_rules.lua and lane_front.lua: a pinned lane front (#448, Q48; game 321: our bottom
-- front stayed near 6330,2370 past the Dire T1 for about 3 minutes, and both bottom laners dropped their last-hit prep).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_front_rules")
end

local function dist(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

T.test("lane front: pinned only when the engine's front is more than 3000 from every creep near the bot", function()
	local R = rules()
	T.eq(R.PIN_DIST, 3000)
	local fountain = { x = -7000, y = -6500 }
	-- Game 321 t=446: Sniper at 2651,-6183 with our bottom wave; the engine's front at about 6330,2370.
	local front = { x = 6330, y = 2370 }
	local creeps = { { x = 2400, y = -6250 }, { x = 3100, y = -6100 }, { x = 2900, y = -6300 } }
	local index, gap = R.Pinned(front, creeps, fountain)
	T.eq(index, 2, "the creep farthest from our fountain")
	T.ok(gap > R.PIN_DIST, "gap " .. tostring(gap))
	-- One creep within 3000 of the engine's front: a real front.
	creeps[#creeps + 1] = { x = 6000, y = -200 }
	T.eq((R.Pinned(front, creeps, fountain)), nil)
	-- Exactly 3000 is not pinned.
	T.eq((R.Pinned({ x = 0, y = 0 }, { { x = 3000, y = 0 } }, fountain)), nil)
	T.eq((R.Pinned({ x = 0, y = 0 }, { { x = 3001, y = 0 } }, fountain)), 1)
	-- No creep near: nothing to tell it by, not pinned.
	local none, noGap = R.Pinned(front, {}, fountain)
	T.eq(none, nil)
	T.eq(noGap, nil)
	T.eq((R.Pinned(front, nil, fountain)), nil)
end)

T.test(
	"lane front: no creep look while the bot is near the engine's front; the front creep must be on the lane",
	function()
		local R = rules()
		T.eq(R.Near(1800), true, "1800 + the 1200 creep list stays within 3000")
		T.eq(R.Near(1801), false)
		T.eq(R.Near(nil), true)
		T.eq(R.OnLane(0), true)
		T.eq(R.OnLane(R.ON_LANE), true)
		T.eq(R.OnLane(R.ON_LANE + 1), false, "another lane's creeps (a TP away)")
		T.eq(R.OnLane(nil), false, "no lane answer")
	end
)

T.test(
	"lane front: a pin needs the waves met by the bot, an enemy lane creep near it (maintainer, 2026-12-29)",
	function()
		local R = rules()
		T.eq(R.MIN_ENEMY, 1)
		T.eq(R.WavesMet(1), true, "game 321: the waves met on our side")
		T.eq(R.WavesMet(0), false, "a fresh wave walking out behind a real front far up the lane")
		T.eq(R.WavesMet(nil), false)
	end
)

T.test(
	"lane front: the wait spot takes the enemy front only when it is nearer our fountain than our creep front",
	function()
		local R = rules()
		T.eq(R.UseEnemyFront(5000, 4000), true)
		T.eq(R.UseEnemyFront(5000, 6000), false)
		T.eq(R.UseEnemyFront(5000, nil), false)
	end
)

T.test("lane front: the front-pinned line starts once, holds every 15 s and ends once", function()
	local R = rules()
	local act, state = R.Track(nil, true, 100)
	T.eq(act, "start")
	-- Read every think (here every second): no line until HOLD_LOG s.
	for now = 101, 100 + R.HOLD_LOG - 1 do
		act, state = R.Track(state, true, now)
		T.eq(act, nil, "t=" .. now)
	end
	act, state = R.Track(state, true, 100 + R.HOLD_LOG)
	T.eq(act, "hold")
	act, state = R.Track(state, false, 116)
	T.eq(act, "end")
	T.eq(state, nil)
	T.eq((R.Track(nil, false, 117)), nil)
	-- A pin not seen for STALE s (the bot left laning) starts again rather than holding on.
	_, state = R.Track(nil, true, 200)
	T.eq((R.Track(state, true, 200 + R.STALE + 1)), "start")
end)

-- Decision D7 (goodnight 2027-01-02, #663): game 383 t=798, Ursa's pin ended after 0.3 s on `enemy=0` (their creep by
-- the bot died) and started again; a started pin now holds EnemyGrace s with no enemy creep.
T.test("lane front: a started pin holds EnemyGrace s with no enemy creep; a start still needs one", function()
	local R = rules()
	T.eq(R.EnemyGrace, 3)
	T.ok(R.EnemyGrace < R.STALE, "under STALE")
	-- No pin yet: a start needs an enemy creep.
	T.eq((R.Holds(nil, nil, 0, 100)), false)
	local pinned, why = R.Holds(nil, nil, 0, 100)
	T.eq(pinned, false)
	T.eq(why, "enemy")
	T.eq((R.Holds(nil, nil, 1, 100)), true)
	local _, state = R.Track(nil, true, 100, true)
	T.eq(state.enemyAt, 100)
	-- 1 s later with none: held, grace 1.
	local held, _, grace = R.Holds(state, nil, 0, 101)
	T.eq(held, true)
	T.near(grace, 1, 0.001)
	_, state = R.Track(state, true, 101, false)
	T.eq(state.enemyAt, 100, "a think with no enemy creep keeps enemyAt")
	-- An enemy creep again at 102.5: enemyAt moves, the grace starts over.
	_, state = R.Track(state, true, 102.5, true)
	T.eq(state.enemyAt, 102.5)
	T.eq((R.Holds(state, nil, 0, 105.5)), true, "exactly EnemyGrace")
	pinned, why, grace = R.Holds(state, nil, 0, 105.6)
	T.eq(pinned, false)
	T.eq(why, "enemy")
	T.near(grace, 3.1, 0.001)
	-- The other conditions end it at once, enemy creep or not.
	for _, reason in ipairs({ "gap", "creeps", "lane", "near" }) do
		pinned, why = R.Holds(state, reason, 2, 103)
		T.eq(pinned, false, reason)
		T.eq(why, reason)
	end
end)

-- Question 2 (maintainer, 2027-01-02: "apply the default answers" to the delegated goodnight questions, on #663): a
-- started pin holds until the gap is under 2400; a new pin still needs more than 3000. Games 325-395: 18 pin ends on
-- the gap (game 383 t=803: Ursa ended on gap=2968, then `prep-drop why=behind behind=3015 pinned=0`).
T.test("lane front: a started pin holds over HOLD_DIST, a new one needs PIN_DIST; a stale pin is no pin", function()
	local R = rules()
	T.eq(R.HOLD_DIST, 2400)
	T.ok(R.HOLD_DIST < R.PIN_DIST)
	T.eq(R.GapLimit(nil, 100), R.PIN_DIST, "no pin: a start needs 3000")
	local _, state = R.Track(nil, true, 100, true)
	T.eq(R.Started(state, 100 + R.STALE), true)
	T.eq(R.GapLimit(state, 100 + R.STALE), R.HOLD_DIST, "a started pin holds over 2400")
	T.eq(R.Started(state, 100 + R.STALE + 0.1), false)
	T.eq(R.GapLimit(state, 100 + R.STALE + 0.1), R.PIN_DIST, "a stale pin is over: a new start needs 3000")
	local fountain = { x = -7000, y = 0 }
	local front = { x = 0, y = 0 }
	T.eq((R.Pinned(front, { { x = 2700, y = 0 } }, fountain)), nil, "2700: no new pin")
	T.eq((R.Pinned(front, { { x = 2700, y = 0 } }, fountain, R.HOLD_DIST)), 1, "2700: a started pin holds")
	T.eq((R.Pinned(front, { { x = 2400, y = 0 } }, fountain, R.HOLD_DIST)), nil, "exactly 2400 ends it")
	T.eq((R.Pinned(front, { { x = 2401, y = 0 } }, fountain, R.HOLD_DIST)), 1)
	-- The near shortcut follows the limit: while a pin runs the creeps are read with the bot out to 1200.
	T.eq(R.Near(1800), true)
	T.eq(R.Near(1800, R.HOLD_DIST), false)
	T.eq(R.Near(1200, R.HOLD_DIST), true)
	T.eq(R.Near(1201, R.HOLD_DIST), false)
end)

-- API side against the stub: the bottom lane runs along y = -3000 from x = -6000 (amount 0) to 6000 (amount 1), and the
-- stub's engine front is its middle, 0,-3000.
-- noEnemy: no enemy lane creep by ours (a fresh wave walking out).
local function setup(creepAt, noEnemy)
	local bot = T.stub.reset({ hero = "npc_dota_hero_sniper", time = 400 })
	local Front = require(GetScriptDirectory() .. "/lib/systems/lane_front")
	bot._loc = T.stub.Vector(creepAt.x - 200, creepAt.y, 0)
	_G.GetAmountAlongLane = function(_, loc)
		return { amount = (loc.x + 6000) / 12000, distance = math.abs(loc.y + 3000) }
	end
	local creep = T.stub.newUnit({
		name = "npc_dota_creep_goodguys_melee",
		team = TEAM_RADIANT,
		loc = T.stub.Vector(creepAt.x, creepAt.y, 0),
	})
	local enemies = {}
	if not noEnemy then
		enemies[1] = T.stub.newUnit({
			name = "npc_dota_creep_badguys_melee",
			team = TEAM_DIRE,
			loc = T.stub.Vector(creepAt.x + 100, creepAt.y, 0),
		})
	end
	return bot, Front, { creep }, enemies
end

local function printed(word)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			return line
		end
	end
	return nil
end

T.test(
	"lane front: a pinned engine front gives way to our front creep, once per frame, with a front-pinned line",
	function()
		local bot, Front, creeps, enemies = setup({ x = 5000, y = -3000 })
		local loc, pinned = Front.Get(bot, LANE_BOT, creeps, enemies)
		T.eq(pinned, true)
		T.near(loc.x, 5000, 0.01)
		T.ok(printed("front-pinned act=start") ~= nil, "the start line")
		T.ok(string.find(printed("front-pinned act=start"), "enemy=1", 1, true) ~= nil, "enemy=1")
		-- The same frame: the cached answer, also for a caller without the creep list (the wait-still line).
		local again, pinnedAgain = Front.Get(bot, LANE_BOT)
		T.eq(pinnedAgain, true)
		T.near(again.x, 5000, 0.01)
		-- The wait spot: standOff back along the lane from our creep front, toward our fountain (-x here).
		local spot = Front.WaitSpot(bot, LANE_BOT, 500, creeps)
		T.ok(dist(spot, loc) >= 500, "at least the stand-off from the creep")
		T.ok(dist(spot, loc) < 500 + 121, "within one lane step of it")
		T.ok(spot.x < loc.x, "on our side")
		T.near(spot.y, -3000, 0.01, "on the lane path")
		-- The enemy front (the stub's 0,-3000) is nearer our fountain than the creep front: the wait spot reads it.
		T.eq(Front.EnemyFirst(bot, LANE_BOT, false), true)
	end
)

-- Game 383 (t=798, Ursa): a pin about 3000.7 from the creep printed gap=3000 (floored) and failed the `gap>3000` check;
-- the rule itself needs more than PIN_DIST, so the line rounds the gap up.
T.test("lane front: a pin just past PIN_DIST prints a gap over it", function()
	local bot, Front, creeps, enemies = setup({ x = 3000.4, y = -3000 })
	T.eq(select(2, Front.Get(bot, LANE_BOT, creeps, enemies)), true)
	local line = printed("front-pinned act=start")
	T.ok(line ~= nil and string.find(line, "gap=3001 ", 1, true) ~= nil, tostring(line))
end)

T.test(
	"lane front: the pin holds through a gap in their creeps, reads the creep each think, then ends why=enemy",
	function()
		local bot, Front, creeps, enemies = setup({ x = 5000, y = -3000 })
		T.eq(select(2, Front.Get(bot, LANE_BOT, creeps, enemies)), true, "start")
		-- 1 s later their creep is gone and ours walked 300 on: held, at the creep's new place.
		T.stub.time = T.stub.time + 1
		creeps[1]._loc = T.stub.Vector(5300, -3000, 0)
		bot._loc = T.stub.Vector(5100, -3000, 0)
		local loc, pinned = Front.Get(bot, LANE_BOT, creeps, {})
		T.eq(pinned, true, "held with enemy=0")
		T.near(loc.x, 5300, 0.01, "the creep front, read again")
		T.eq(printed("act=end"), nil)
		-- 3.5 s after the last enemy creep: ends, why=enemy.
		T.stub.time = T.stub.time + 2.5
		T.eq(select(2, Front.Get(bot, LANE_BOT, creeps, {})), false)
		local line = printed("front-pinned act=end")
		T.ok(line ~= nil and string.find(line, "why=enemy grace=3.5", 1, true) ~= nil, tostring(line))
	end
)

local function countPrinted(word)
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, word, 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("lane front: a started pin holds down to a gap of 2400, ends why=gap under it; a start needs 3000", function()
	local bot, Front, creeps, enemies = setup({ x = 5000, y = -3000 })
	T.eq(select(2, Front.Get(bot, LANE_BOT, creeps, enemies)), true, "start")
	local start = printed("front-pinned act=start")
	T.ok(start ~= nil and string.find(start, "start=3000 hold=2400", 1, true) ~= nil, tostring(start))
	-- The engine's front (0,-3000) is now 2500 from our creep, with the bot 1700 from it: held, and the near shortcut
	-- (1800 for a start) does not end it.
	T.stub.time = T.stub.time + 1
	creeps[1]._loc = T.stub.Vector(2500, -3000, 0)
	bot._loc = T.stub.Vector(1700, -3000, 0)
	local loc, pinned = Front.Get(bot, LANE_BOT, creeps, enemies)
	T.eq(pinned, true, "gap 2500: held")
	T.near(loc.x, 2500, 0.01)
	T.eq(printed("act=end"), nil)
	-- Under 2400: ends, why=gap.
	T.stub.time = T.stub.time + 1
	creeps[1]._loc = T.stub.Vector(2300, -3000, 0)
	bot._loc = T.stub.Vector(2100, -3000, 0)
	T.eq(select(2, Front.Get(bot, LANE_BOT, creeps, enemies)), false)
	local line = printed("front-pinned act=end")
	T.ok(line ~= nil and string.find(line, "gap=2300 ", 1, true) ~= nil, tostring(line))
	T.ok(string.find(line, "why=gap", 1, true) ~= nil and string.find(line, "hold=2400", 1, true) ~= nil, line)
	-- A new pin at 2700: none.
	bot, Front, creeps, enemies = setup({ x = 2700, y = -3000 })
	T.eq(select(2, Front.Get(bot, LANE_BOT, creeps, enemies)), false, "gap 2700: no start")
	T.eq(printed("front-pinned"), nil)
	-- A pin not seen for STALE s is over: at 2700 it does not start again.
	bot, Front, creeps, enemies = setup({ x = 5000, y = -3000 })
	T.eq(select(2, Front.Get(bot, LANE_BOT, creeps, enemies)), true)
	T.stub.time = T.stub.time + 7
	creeps[1]._loc = T.stub.Vector(2700, -3000, 0)
	bot._loc = T.stub.Vector(2500, -3000, 0)
	T.eq(select(2, Front.Get(bot, LANE_BOT, creeps, enemies)), false, "stale: 2700 is no start")
	T.eq(countPrinted("front-pinned act=start"), 1)
end)

T.test("lane front: near the engine's front, or with another lane's creeps, the engine's front stays", function()
	local bot, Front, creeps = setup({ x = 1000, y = -3000 })
	local loc, pinned = Front.Get(bot, LANE_BOT, creeps)
	T.eq(pinned, false)
	T.near(loc.x, 0, 0.01)
	T.near(Front.WaitSpot(bot, LANE_BOT, 500, creeps).x, 0, 0.01, "GetLaneFrontLocation(team, lane, -standOff)")
	T.eq(Front.EnemyFirst(bot, LANE_BOT, true), true, "the laning mode's own answer")
	T.eq(Front.EnemyFirst(bot, LANE_BOT, false), false)
	-- Off the lane path (2000 from it): not a pinned front of this lane.
	bot, Front, creeps = setup({ x = 5000, y = -1000 })
	T.eq(select(2, Front.Get(bot, LANE_BOT, creeps)), false)
	T.eq(printed("front-pinned"), nil)
	-- No enemy creep near ours (a fresh wave walking out behind a real front far up the lane): not a pin.
	local enemies
	bot, Front, creeps, enemies = setup({ x = 5000, y = -3000 }, true)
	T.eq(select(2, Front.Get(bot, LANE_BOT, creeps, enemies)), false)
	T.eq(printed("front-pinned"), nil)
	bot, Front, creeps = setup({ x = 5000, y = -3000 })
	T.eq(select(2, Front.Get(bot, LANE_BOT, creeps, nil)), false, "no enemy list: not a pin")
	-- No creep list: the engine's front, no look.
	bot, Front = setup({ x = 5000, y = -3000 })
	T.eq(select(2, Front.Get(bot, LANE_BOT, nil)), false)
end)

T.test("lane front: lh-prep, the wait spot and wait-still read it", function()
	local prep = T.read("bots/lib/systems/lane_lh_prep.lua")
	T.ok(
		prep:find("X.Front(bot, ctx.lane, ctx.allyCreeps, ctx.enemyCreeps)", 1, true) ~= nil,
		"lh-prep passes our creeps"
	)
	T.ok(prep:find("LaneFront.Get(bot", 1, true) ~= nil)
	local still = T.read("bots/lib/systems/lane_wait_still.lua")
	local _, reads = still:gsub("LaneFront%.Get%(bot, bot%._lhPrepLane", "")
	T.eq(reads, 2, "front= and front0=")
	local laning = T.read("bots/mode_laning_generic.lua")
	T.ok(laning:find('lane_front").WaitSpot(', 1, true) ~= nil, "wait spot")
	T.ok(laning:find('lane_front").EnemyFirst(', 1, true) ~= nil, "enemy-front test")
	-- The override laning (Io, Primal Beast, Bex, ...): Io was one of the two game 321 laners.
	local override = T.read("bots/lib/systems/override_generic/mode_laning_generic.lua")
	T.ok(override:find("LaneFront.WaitSpot(bot, lane, standOffDistance, allyCreeps, enemyCreeps)", 1, true) ~= nil)
	T.ok(override:find("LaneFront.EnemyFirst(bot, lane, enemyFrontAmount < allyFrontAmount)", 1, true) ~= nil)
end)
