-- bots/lib/systems/lotus_board.lua: the team's lotus pool board, the expected stock and the check-in (#32, game 183).
local T = ...

local function board()
	T.stub.reset({ hero = "npc_dota_hero_crystal_maiden" })
	local B = require(GetScriptDirectory() .. "/lib/systems/lotus_board")
	B.Reset()
	return B
end

local INTERVAL = 180

T.test("lotus board: side by the pool's y, one record per team and side", function()
	local B = board()
	T.eq(B.Side({ x = 7504, y = -4405 }), "bottom")
	T.eq(B.Side({ x = -7548, y = 4209 }), "top")
	T.eq(B.Side(nil), nil)
	local rec = B.Get(2, { x = 7504, y = -4405 })
	T.ok(B.Get(2, { x = 7300, y = -4600 }) == rec, "another point of the same pool")
	T.ok(B.Get(3, { x = 7504, y = -4405 }) ~= rec, "the other team keeps its own")
end)

T.test("lotus board: spawn marks between two times (one every 3:00, none at 0:00)", function()
	local B = board()
	T.eq(B.MarksBetween(0, 179, INTERVAL), 0)
	T.eq(B.MarksBetween(0, 180, INTERVAL), 1)
	T.eq(B.MarksBetween(240, 330, INTERVAL), 0, "checked at 4:00: no mark by 5:30")
	T.eq(B.MarksBetween(240, 360, INTERVAL), 1, "the 6:00 mark")
	T.eq(B.MarksBetween(366, 440, INTERVAL), 0)
end)

T.test("lotus board: expected stock is the last count plus the marks since, capped", function()
	local B = board()
	T.eq(B.ExpectedStock(nil, 170, INTERVAL), 0, "before the first spawn")
	T.eq(B.ExpectedStock(nil, 440, INTERVAL), 2, "never checked at 7:20: 3:00 and 6:00")
	T.eq(B.ExpectedStock(nil, 30 * 60, INTERVAL), B.STOCK_CAP, "capped")
	local rec = { count = 0, checkedAt = 366 }
	T.eq(B.ExpectedStock(rec, 440, INTERVAL), 0, "stood in it at 6:06: empty until 9:00")
	T.eq(B.ExpectedStock(rec, 545, INTERVAL), 1, "the 9:00 spawn")
end)

T.test("lotus board: a stand that ends writes the check; nothing found while one was expected is gone", function()
	local B = board()
	local pool = { x = 7504, y = -4405 }
	B.NoteSeen(2, pool, 366, false, 2)
	local rec = B.Get(2, pool)
	T.eq(rec.foesAt, 366)
	T.eq(rec.seenAt, nil, "out of sight: not seen")
	B.NoteTaken(2, pool, 545, INTERVAL)
	T.eq(rec.count, 2, "never checked at 9:05: 3 expected, one taken")
	B.NoteEmpty(2, pool, 547, INTERVAL, true)
	T.eq(rec.takenAt, 545)
	T.eq(rec.count, 0)
	T.eq(rec.checkedAt, 547)
	T.eq(rec.goneAt, nil, "we took it")
	B.NoteEmpty(2, pool, 730, INTERVAL, false)
	T.eq(rec.goneAt, 730, "12:10: the 12:00 lotus expected, nothing found (an enemy took it)")
end)

T.test("lotus check-in: by spawn marks, not seconds (checked at 4:00: not at 5:30, yes at 6:00)", function()
	local B = board()
	local function check(rec, now, over)
		local f = {
			rec = rec,
			now = now,
			interval = INTERVAL,
			dist = 1200,
			foesNow = 0,
			me = 1,
			activeDesire = 0.2,
			activeIsLotus = false,
		}
		for k, v in pairs(over or {}) do
			f[k] = v
		end
		return B.CheckIn(f)
	end
	local rec = { side = "bottom", count = 0, checkedAt = 240 }
	T.eq(select(2, check(rec, 330)), "fresh")
	T.eq(select(3, check(rec, 330)), 0, "marks=0")
	T.eq(check(rec, 360), true)
	T.eq(select(3, check(rec, 360)), 1, "marks=1")
	T.eq(check(nil, 200), true, "never checked, after the first spawn")
	T.eq(select(2, check(nil, 170)), "no-spawn")
	T.eq(select(2, check(rec, 360, { dist = B.CHECK_DIST + 1 })), "far")
	T.eq(select(2, check(rec, 360, { foesNow = 1 })), "foes")
	T.eq(select(2, check(rec, 360, { activeDesire = 0.45 })), "busy", "laning with a last hit wins")
	T.eq(check(rec, 360, { activeDesire = 0.45, activeIsLotus = true }), true, "its own walk is not busy")
end)

T.test("lotus check-in: re-check after a give-up to enemy heroes once they left (game 183 6:06)", function()
	local B = board()
	local rec = { side = "bottom", foesAt = 366 }
	local f = { rec = rec, now = 370, interval = INTERVAL, dist = 1000, foesNow = 0, me = 1, activeDesire = 0 }
	T.eq(select(2, B.CheckIn(f)), "foes-recent")
	f.now = 440
	T.eq(B.CheckIn(f), true, "7:20, nobody at the pool since 6:06")
end)

T.test("lotus check-in: one hero per pool (claim), the claim runs out", function()
	local B = board()
	local rec = { side = "bottom" }
	B.Claim(rec, 2, 400)
	local f = { rec = rec, now = 401, interval = INTERVAL, dist = 1000, foesNow = 0, me = 1, activeDesire = 0 }
	T.eq(select(2, B.CheckIn(f)), "claimed")
	f.me = 2
	T.eq(B.CheckIn(f), true, "the claimer itself")
	f.me = 1
	f.now = 400 + B.CLAIM_FOR + 0.1
	T.eq(B.CheckIn(f), true, "claim ran out")
end)

T.test("lotus board: a take cut short does not read as an enemy take on the next stand", function()
	local B = board()
	local pool = { x = 7504, y = -4405 }
	local rec = B.Get(2, pool)
	rec.count, rec.checkedAt = 0, 366
	B.NoteTaken(2, pool, 545, INTERVAL)
	T.eq(rec.count, 0, "the 9:00 lotus taken")
	B.NoteEmpty(2, pool, 600, INTERVAL, false)
	T.eq(rec.goneAt, nil, "nothing expected: not gone to the enemy")
end)

T.test("lotus board: lotus value counts a merged Great Healing Lotus as three", function()
	local B = board()
	local function item(name, charges)
		return {
			GetName = function()
				return name
			end,
			GetCurrentCharges = function()
				return charges
			end,
		}
	end
	local slots = { [0] = item("item_famango", 2), [3] = item("item_tango", 3) }
	local bot = {
		GetItemInSlot = function(_, slot)
			return slots[slot]
		end,
	}
	T.eq(B.LotusValue(bot), 2)
	slots[0] = item("item_great_famango", 1)
	T.eq(B.LotusValue(bot), 3, "the third pickup merged: still a rise")
end)

T.test("lotus check-in: one hero pushing the pool's lane may check in (live game 188 12:45)", function()
	local B = board()
	-- t=765: Sniper pushing bottom (mode 10, desire 0.88), 1 spawn mark since the last check, nobody at the pool.
	local rec = { side = "bottom", checkedAt = 600 }
	local function check(over)
		local f = {
			rec = rec,
			now = 765,
			interval = INTERVAL,
			dist = 1500,
			foesNow = 0,
			me = 1,
			activeDesire = 0.88,
			activeIsLotus = false,
			activeMode = BOT_MODE_PUSH_TOWER_BOT,
			pushMode = B.PushModeFor("bottom"),
			hp = 0.9,
			isPick = true,
		}
		for k, v in pairs(over or {}) do
			f[k] = v
		end
		return B.CheckIn(f)
	end
	T.eq(B.PushModeFor("bottom"), BOT_MODE_PUSH_TOWER_BOT)
	T.eq(B.PushModeFor("top"), BOT_MODE_PUSH_TOWER_TOP)
	T.eq(B.PushModeFor(nil), nil)
	T.eq(select(2, check()), "push-near", "the pick goes")
	T.eq(select(2, check({ isPick = false })), "busy", "the others keep pushing")
	T.eq(select(2, check({ activeMode = BOT_MODE_PUSH_TOWER_TOP })), "busy", "a push of another lane is busy")
	T.eq(select(2, check({ activeMode = BOT_MODE_ATTACK })), "busy", "a fight is busy")
	T.eq(select(2, check({ hp = 0.4 })), "busy", "under half HP")
	T.eq(select(2, check({ foesNow = 1 })), "foes", "an enemy hero at the pool")
	T.eq(select(2, check({ dist = B.CHECK_DIST + 1 })), "far")
	T.eq(select(2, check({ now = 640 })), "fresh", "no mark since the last check")
end)

T.test("lotus check-in: the push-near pick is the pos 5, then the pos 4, then the nearest", function()
	local B = board()
	T.eq(
		B.PushNearPick({
			{ id = 1, pos = 1, dist = 300 },
			{ id = 4, pos = 4, dist = 1200 },
			{ id = 5, pos = 5, dist = 1700 },
		}),
		5
	)
	T.eq(B.PushNearPick({ { id = 2, pos = 2, dist = 300 }, { id = 4, pos = 4, dist = 1700 } }), 4)
	T.eq(B.PushNearPick({ { id = 1, pos = 1, dist = 900 }, { id = 3, pos = 3, dist = 400 } }), 3)
	T.eq(B.PushNearPick({}), nil)
end)
