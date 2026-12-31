-- bots/lib/systems/lane_pushed_rules.lua: a core leaves a lane pushed into the enemy tower for a camp or our T1, and
-- comes back with the wave (#140, maintainer, live game 180).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_skeleton_king" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_pushed_rules")
end

local function state(extra)
	local s = { core = true, lanePhase = true, frontToT1 = 2000, out = false, enemyWaveToOurT1 = nil, lastHit = false }
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("lane pushed: our front at the enemy T1 takes a core out, a lane short of it does not", function()
	local R = rules()
	T.eq(R.Decide(state({ frontToT1 = 750 })), "out", "inside their tower's range + 100")
	T.eq(R.Decide(state({ frontToT1 = 200 })), "out", "under their tower")
	T.eq(R.Decide(state({ frontToT1 = 850 })), nil, "850: outside range + 100 now (game 185 Sniper went out at 838)")
	T.eq(R.Decide(state({ frontToT1 = 1200 })), nil, "short of it")
	T.eq(R.Decide(state({ frontToT1 = 750, core = false })), nil, "a support stays (its own pull)")
	T.eq(R.Decide(state({ frontToT1 = 750, lanePhase = false })), nil, "after the laning phase: the farm mode")
	T.eq(R.Decide(state({ frontToT1 = nil })), nil, "their T1 is down")
end)

T.test("lane pushed: a last hit in range keeps laning first", function()
	local R = rules()
	local act, why = R.Decide(state({ frontToT1 = 750, lastHit = true }))
	T.eq(act, nil)
	T.eq(why, "last-hit")
end)

T.test("lane pushed: back when the wave comes back or their next wave reaches our T1", function()
	local R = rules()
	T.eq(R.Decide(state({ out = true, frontToT1 = 900 })), "out", "still pushed (between 800 and 1000: no flip)")
	local act, why = R.Decide(state({ out = true, frontToT1 = 1100 }))
	T.eq(act, "in")
	T.eq(why, "front-back", "range + 300 (game 185: 1631 before it came back)")
	act, why = R.Decide(state({ out = true, frontToT1 = 900, enemyWaveToOurT1 = 1000 }))
	T.eq(act, "in")
	T.eq(why, "enemy-wave")
	act, why = R.Decide(state({ out = true, frontToT1 = 800, lanePhase = false }))
	T.eq(act, "in")
	T.eq(why, "phase")
end)

T.test("lane pushed: the camp is near, and an enemy camp only with no enemy hero by it", function()
	local R = rules()
	T.ok(R.CampOk({ dist = 1400, enemySide = false, enemyNear = false }), "our camp near")
	T.ok(not R.CampOk({ dist = 2500, enemySide = false, enemyNear = false }), "too far")
	T.ok(R.CampOk({ dist = 1400, enemySide = true, enemyNear = false }), "enemy camp, nobody by it")
	local ok, why = R.CampOk({ dist = 1400, enemySide = true, enemyNear = true })
	T.ok(not ok)
	T.eq(why, "enemy")
end)

T.test("lane pushed: the laning desire holds while out, not over laning's own zero", function()
	local R = rules()
	T.eq(R.HoldDesire(true, 0.3), R.HOLD_DESIRE, "held up")
	T.eq(R.HoldDesire(true, 0.6), 0.6, "higher stays")
	T.eq(R.HoldDesire(true, 0), 0, "laning's zero (ancient threat, team push) stays")
	T.eq(R.HoldDesire(false, 0.3), 0.3, "not out")
end)

T.test(
	"pushed lane: a camp's distance is the nearer of the bot and our T1's rim (game 182: no camp in 16 outings)",
	function()
		local R = rules()
		-- Wraith King at the Dire bot T1 rim (about 6100,-3200): Radiant's small camp 3978,-5027 is ~2800 from him but
		-- ~1400 from the wait spot at our bot T1's rim.
		T.eq(R.CampDist(2800, 1400), 1400, "the rim is nearer")
		T.eq(R.CampDist(900, 1400), 900, "the bot is nearer")
		T.eq(R.CampDist(2800, nil), 2800, "no rim spot (our T1 down)")
		T.ok(R.CampDist(2800, 1400) <= R.CAMP_DIST, "within the outing's limit")
	end
)

T.test("lane pushed (game 185): a creep outside their tower in reach keeps the core in, or brings it back", function()
	local R = rules()
	local act, why = R.Decide(state({ frontToT1 = 600, creepsInReach = 1 }))
	T.eq(act, nil)
	T.eq(why, "creeps-out", "a creep to hit outside their tower")
	act, why = R.Decide(state({ out = true, frontToT1 = 600, creepsInReach = 2 }))
	T.eq(act, "in")
	T.eq(why, "creeps-out")
	act, why = R.Decide(state({ out = true, frontToT1 = 600, creepsOut = 1 }))
	T.eq(act, "in")
	T.eq(why, "wave-near", "a creep outside their tower within 1500 of our front")
	act, why = R.Decide(state({ frontToT1 = 600 }))
	T.eq(act, "out")
	T.eq(why, "under-tower")
end)

T.test(
	"lane pushed (game 185): mid goes out only while their tower hits our creeps and nothing is left outside",
	function()
		local R = rules()
		local act, why = R.Decide(state({ frontToT1 = 600, mid = true, towerHitting = false }))
		T.eq(act, nil)
		T.eq(why, "mid-no-tower", "front by their tower but the tower is not on our creeps")
		act, why = R.Decide(state({ frontToT1 = 600, mid = true, towerHitting = true, creepsOut = 2 }))
		T.eq(act, nil)
		T.eq(why, "creeps-out", "creeps still fighting outside their tower")
		act, why = R.Decide(state({ frontToT1 = 600, mid = true, towerHitting = true }))
		T.eq(act, "out")
		T.eq(why, "under-tower-mid")
	end
)

T.test("lane pushed (game 185): a creep is outside their tower on our side of it, out of its range", function()
	local R = rules()
	T.ok(R.CreepOutside({ toEnemyT1 = 900, toOurBase = 9000, t1ToOurBase = 9500 }), "our side, out of range")
	T.ok(not R.CreepOutside({ toEnemyT1 = 600, toOurBase = 9000, t1ToOurBase = 9500 }), "inside the tower's range")
	T.ok(not R.CreepOutside({ toEnemyT1 = 900, toOurBase = 10300, t1ToOurBase = 9500 }), "behind their tower")
	T.ok(not R.CreepOutside({ toEnemyT1 = nil, toOurBase = 9000, t1ToOurBase = 9500 }), "unread")
end)

T.test("lane pushed (game 252): a side-lane core does not flip while their wave is near our front", function()
	local R = rules()
	-- t=422-428 Life Stealer: 37 lines, `pushed-out front-to-T1=743` and `pushed-in why=wave-near creeps=0 out=1` in turn.
	local flips, out = 0, false
	for _ = 1, 10 do
		local act = R.Decide(state({ out = out, frontToT1 = 743, creepsOut = 1 }))
		local now = act == "out"
		if now ~= out then
			flips = flips + 1
		end
		out = now
	end
	T.eq(flips, 0, "the core stays in lane for the wave")
	local act, why = R.Decide(state({ frontToT1 = 743, creepsOut = 1 }))
	T.eq(act, nil)
	T.eq(why, "creeps-out")
	T.eq(R.Decide(state({ frontToT1 = 743, creepsOut = 0 })), "out", "no wave of theirs near: out as before")
	T.eq(R.Decide(state({ out = true, frontToT1 = 743, creepsOut = 0 })), "out", "and it stays out")
end)

T.test("lane pushed (#140, game 310): no outing starts while their wave is at our T1", function()
	local R = rules()
	-- t=574-580 Sniper: `pushed-out` and `pushed-in why=enemy-wave` in turn, 20 pairs in 6 s.
	local flips, out = 0, false
	for _ = 1, 10 do
		local act = R.Decide(state({ out = out, frontToT1 = 500, enemyWaveToOurT1 = 1000 }))
		local now = act == "out" or (out and act == nil)
		if now ~= out then
			flips = flips + 1
		end
		out = now
	end
	T.eq(flips, 0, "the core stays in lane")
	local act, why = R.Decide(state({ frontToT1 = 500, enemyWaveToOurT1 = 1400 }))
	T.eq(act, nil, "inside the start pad (1200 + 300)")
	T.eq(why, "enemy-wave")
	T.eq(R.Decide(state({ frontToT1 = 500, enemyWaveToOurT1 = 1600 })), "out", "their wave farther: out")
	T.eq(R.Decide(state({ out = true, frontToT1 = 500, enemyWaveToOurT1 = 1400 })), "out", "out: the end is still 1200")
end)

T.test("lane pushed (#140): no new outing for 3 s after one ended", function()
	local R = rules()
	local act, why = R.Decide(state({ frontToT1 = 500, inAgo = 1 }))
	T.eq(act, nil)
	T.eq(why, "re-out-wait")
	T.eq(R.Decide(state({ frontToT1 = 500, inAgo = 3 })), "out", "3 s later")
	T.eq(R.Decide(state({ frontToT1 = 500, inAgo = nil })), "out", "no outing yet")
end)

T.test("lane pushed (#140, game 253 Earthshaker): a creep at the tower edge cannot start and end an outing", function()
	local R = rules()
	local d = { toEnemyT1 = 760, toOurBase = 9000, t1ToOurBase = 9500 }
	T.ok(R.CreepOutside(d, false), "before an outing: outside at 760, so none starts")
	T.ok(not R.CreepOutside(d, true), "while out: 760 is not clearly outside, so it does not end it")
	T.ok(R.CreepOutside({ toEnemyT1 = 900, toOurBase = 9000, t1ToOurBase = 9500 }, true), "900: clearly outside")
	T.eq(R.ReachPad(false), R.REACH_PAD)
	T.eq(R.ReachPad(true), R.REACH_PAD - R.EDGE_PAD)
	T.eq(R.WaveNear(false), R.WAVE_NEAR)
	T.eq(R.WaveNear(true), R.WAVE_NEAR - R.EDGE_PAD)
end)

T.test("lane pushed (#140, game 253 Life Stealer): a camp that fails now and then is not left", function()
	local R = rules()
	-- t=498-508: the small camp passed and failed in turn (an ally, the human beside him, read as nearer now and then):
	-- nine turns between the camp and the lane. The pick of each think, and why the held camp failed.
	local picks = {
		{ 498, "camp" },
		{ 499, "camp" },
		{ 500, "back", "ally" },
		{ 500.5, "back", "ally" },
		{ 501, "camp" },
		{ 502, "back", "ally" },
		{ 502.3, "camp" },
		{ 503, "back", "ally" },
		{ 503.3, "camp" },
		{ 504, "back", "ally" },
		{ 504.5, "back", "ally" },
		{ 507, "camp" },
		{ 508, "back", "ally" },
	}
	local h, turns, last = {}, 0, nil
	for _, p in ipairs(picks) do
		local act = R.ActStep(h, p[1], p[2], p[3])
		if last ~= nil and act ~= last then
			turns = turns + 1
		end
		last = act
	end
	T.eq(turns, 0, "the camp stays")
	-- The same camp failing 3 s in a row goes.
	T.eq(R.ActStep(h, 509, "back", "ally"), "camp", "1 s of failing (since 508)")
	T.eq(R.ActStep(h, 510.9, "back", "ally"), "camp", "2.9 s")
	T.eq(R.ActStep(h, 511, "back", "ally"), "back", "3 s: back to the lane")
end)

T.test("lane pushed (#140): a held camp goes at once for a hard reason, the wait is kept too", function()
	local R = rules()
	for _, why in ipairs({ "empty", "claimed", "enemy" }) do
		local h = {}
		R.ActStep(h, 100, "camp")
		T.eq(R.ActStep(h, 101, "back", why), "back", why)
	end
	local h = {}
	R.ActStep(h, 100, "camp")
	T.eq(R.ActStep(h, 101, "back", nil), "back", "the camp was reached empty (no held camp)")
	h = {}
	R.ActStep(h, 100, "camp")
	local act, held = R.ActStep(h, 101, "back", "hp")
	T.eq(act, "camp", "a soft reason waits")
	T.eq(held, true)
	h = {}
	R.ActStep(h, 100, "back")
	T.eq(R.ActStep(h, 101, "camp"), "back", "a camp turning up: the wait stays")
	T.eq(R.ActStep(h, 104, "camp"), "camp", "3 s later the camp")
	h = { act = "rune" }
	T.eq(R.ActStep(h, 101, "back"), "back", "after a rune walk: no hold")
end)
