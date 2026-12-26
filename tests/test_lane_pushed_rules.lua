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
