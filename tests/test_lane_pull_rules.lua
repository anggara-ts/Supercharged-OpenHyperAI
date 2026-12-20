-- bots/lib/systems/lane_pull_rules.lua: a laning support pulls a camp into our wave when the lane pushes (#408).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lion" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_pull_rules")
end

-- A pos 5 at 3:00 (the maintainer's report: our wave at their T1) with nothing in the way.
local function facts(over)
	local f = {
		pos = 5,
		time = 3 * 60,
		lastPullAt = nil,
		hp = 1,
		frontToEnemyT1 = 500,
		partnerThreat = false,
		botHit = false,
		stacking = false,
	}
	for k, v in pairs(over or {}) do
		f[k] = v
	end
	return f
end

T.test("front share: from our T1 (0) to the enemy T1 (1), either team", function()
	local R = rules()
	T.near(R.FrontShare(4000, 1000), 0.8, 0.001)
	T.near(R.FrontShare(1000, 4000), 0.2, 0.001)
	T.near(R.FrontShare(2500, 2500), 0.5, 0.001)
	T.eq(R.FrontShare(0, 0), 0)
end)

T.test("start: pos 4/5, lane phase, our front inside the enemy T1's range + 200, once per wave", function()
	local R = rules()
	T.eq(R.CanStart(facts()), true)
	T.eq(R.CanStart(facts({ pos = 4 })), true)
	T.eq(select(2, R.CanStart(facts({ pos = 1 }))), "not-support")
	T.eq(select(2, R.CanStart(facts({ pos = 3 }))), "not-support")
	T.eq(select(2, R.CanStart(facts({ time = 30 }))), "too-early")
	T.eq(select(2, R.CanStart(facts({ time = 10 * 60 }))), "too-late")
	T.eq(select(2, R.CanStart(facts({ lastPullAt = 3 * 60 - 20 }))), "same-wave")
	T.eq(R.CanStart(facts({ lastPullAt = 3 * 60 - 30 })), true, "a wave later")
	T.eq(R.PUSHED_DIST, 900, "tower range 700 + 200 (game 177 decision)")
	T.eq(select(2, R.CanStart(facts({ frontToEnemyT1 = 1500 }))), "not-pushed", "short of their tower: no")
	T.eq(R.CanStart(facts({ frontToEnemyT1 = R.PUSHED_DIST })), true, "at their range + 200: pull")
	T.eq(select(2, R.CanStart(facts({ task = "lotus" }))), "lotus", "the lotus comes first")
	T.eq(select(2, R.CanStart(facts({ task = "stack" }))), "stack", "the stack comes first")
	T.eq(R.CanStart(facts({ task = "pull" })), true)
	local noT1 = facts()
	noT1.frontToEnemyT1 = nil
	T.eq(select(2, R.CanStart(noT1)), "no-t1")
end)

T.test("start: not while hurt, hit by a hero, stacking or the core trading", function()
	local R = rules()
	T.eq(select(2, R.CanStart(facts({ hp = 0.5 }))), "low-hp")
	T.eq(select(2, R.CanStart(facts({ stacking = true }))), "stacking")
	T.eq(select(2, R.CanStart(facts({ partnerThreat = true }))), "partner-threat")
	T.eq(select(2, R.CanStart(facts({ botHit = true }))), "hit")
end)

T.test("3:00, our wave at their T1, both enemy laners under it next to our core: the pull starts", function()
	local R = rules()
	-- The core at full HP, not hit, two enemy heroes near him (the stack's PartnerThreat would say threat here).
	local threat = R.CoreThreat(true, 0.95, false)
	T.eq(threat, false, "two enemies near a healthy core who is not trading: no threat")
	T.eq(R.CanStart(facts({ time = 3 * 60, frontToEnemyT1 = 400, partnerThreat = threat })), true)
	T.eq(R.CoreThreat(true, 0.95, true), true, "the core trades: stay")
	T.eq(R.CoreThreat(true, 0.5, false), true, "the core is low: stay")
	T.eq(R.CoreThreat(false, 0, false), false, "no core alive: nothing to stay for")
	T.eq(R.CoreAbort(true, 0.4), true, "a running pull ends when the core gets low")
	T.eq(R.CoreAbort(true, 0.55), false)
	T.eq(R.CoreAbort(false, 0), false)
end)

T.test("path samples: evenly from one amount to the other, clamped to the lane", function()
	local R = rules()
	local list = R.PathSamples(0.2, 0.5, 10)
	T.eq(#list, 11)
	T.near(list[1], 0.2, 0.001)
	T.near(list[11], 0.5, 0.001)
	T.near(R.PathSamples(1.2, 0.5, 4)[1], 1, 0.001, "clamped to the lane")
end)

-- A bot-lane-like L: amount 0 at (-6600,-6200), east 12800 units to the corner (6200,-6200), then north 12200 units.
local function lLane(amount)
	local s = amount * 25000
	if s <= 12800 then
		return { x = -6600 + s, y = -6200 }
	end
	return { x = 6200, y = -6200 + (s - 12800) }
end

T.test("path range: a safelane T1 near amount 0.5 still samples the lane behind it (game 177: no pull camp)", function()
	local R = rules()
	-- Radiant's T1 at amount 0.49 (x = 5650), the enemy T1 up the vertical part, our fountain at the west end.
	local from, to = R.PathRange(0.49, 0.8, lLane, { x = -7000, y = -6700 })
	local start = lLane(from)
	T.near(start.x, 5650 - R.BEHIND_T1, 150, "BEHIND_T1 back along the lane toward our base")
	T.near(to, 0.645, 0.001, "forward to the T1s' midpoint (past the lane middle)")
	-- The small camp at 3978,-5027: its nearest sampled point is now about 1170 away (was 1330, over the limit).
	local best = math.huge
	for _, amount in ipairs(R.PathSamples(from, to, 32)) do
		local p = lLane(amount)
		local dx, dy = p.x - 3978, p.y - -5027
		best = math.min(best, math.sqrt(dx * dx + dy * dy))
	end
	T.ok(best <= R.PATH_DIST_MAX, "bot-lane small camp within the path limit: " .. best)
end)

T.test("path range: the other team counts the lane the other way", function()
	local R = rules()
	-- A straight lane from (-7000,0) (amount 0) to (7000,0) (amount 1); our T1 at 0.7, our fountain at the east end.
	local function straight(amount)
		return { x = -7000 + amount * 14000, y = 0 }
	end
	local from, to = R.PathRange(0.7, 0.3, straight, { x = 7500, y = 0 })
	T.near(straight(from).x, 2800 + R.BEHIND_T1, 100, "behind is toward amount 1 here")
	T.near(to, 0.5, 0.001, "the T1s' midpoint")
	local fromNoEnemy, toNoEnemy = R.PathRange(0.7, nil, straight, { x = 7500, y = 0 })
	T.near(fromNoEnemy, from, 0.001)
	T.near(toNoEnemy, 0.5, 0.001, "no enemy T1: the lane middle")
end)

local function camp(over)
	local c = { ourSide = true, type = "small", pathDist = 900, dist = 1500, fails = 0, wins = 0, claimed = false }
	for k, v in pairs(over or {}) do
		c[k] = v
	end
	return c
end

T.test("camp: our small, medium or large camp by the lane path, not failed twice, not taken", function()
	local R = rules()
	T.eq(R.CampOk(camp()), true)
	T.eq(R.CampOk(camp({ type = "medium" })), true)
	T.eq(select(2, R.CampOk(camp({ ourSide = false }))), "not-our-side")
	T.eq(R.CampOk(camp({ type = "large" })), true, "large camps too (game 177 decision)")
	T.eq(select(2, R.CampOk(camp({ type = "ancient" }))), "type")
	T.eq(select(2, R.CampOk(camp({ pathDist = R.PATH_DIST_MAX + 1 }))), "off-path")
	T.eq(select(2, R.CampOk(camp({ dist = R.MAX_DIST + 1 }))), "far")
	T.eq(select(2, R.CampOk(camp({ fails = 2 }))), "camp-failed")
	T.eq(R.CampOk(camp({ fails = 2, wins = 1 })), true, "a camp that worked once stays")
	T.eq(R.CampOk(camp({ fails = 1 })), true)
	T.eq(select(2, R.CampOk(camp({ claimed = true }))), "claimed")
	T.eq(select(2, R.CampOk(camp({ time = 200, respawnAt = 240 }))), "respawn")
	T.eq(R.CampOk(camp({ time = 240, respawnAt = 240 })), true, "respawned on the minute")
end)

T.test("respawn: an empty or pulled camp waits for the next minute mark", function()
	local R = rules()
	T.eq(R.RespawnAt("empty", 185), 240)
	T.eq(R.RespawnAt("unseen", 185), 240)
	T.eq(R.RespawnAt("met", 239.5), 240)
	T.eq(R.RespawnAt("met", 240), 300)
	T.eq(R.RespawnAt("no-aggro", 185), nil, "the neutrals are still there")
	T.eq(R.RespawnAt("interrupted", 185), nil)
end)

T.test("pick: the nearest allowed camp; the unsafe check names its reason", function()
	local R = rules()
	local far, near, off = camp({ dist = 2500 }), camp({ dist = 1200 }), camp({ dist = 500, pathDist = 2000 })
	T.eq(R.PickCamp({ far, near, off }), near)
	T.eq(off.why, "off-path")
	local picked = R.PickCamp({ far, near }, function(c)
		return c == near and "empty" or false
	end)
	T.eq(picked, far)
	T.eq(near.why, "empty")
	T.eq(
		R.PickCamp({ near }, function()
			return true
		end),
		nil
	)
	T.eq(near.why, "enemy")
end)

T.test("hit: timed from the live wave, not a clock second", function()
	local R = rules()
	-- Wave 1300 from the lane point at 325: 4 s. Neutrals 800 from it at 300: 2.67 s. 4 <= 2.67 + 1.5: hit.
	local waveEta = R.WaveEta(1300, -1300, 325)
	T.near(waveEta, 4, 0.001)
	local neutralEta = R.NeutralEta(800, 300)
	T.near(neutralEta, 2.667, 0.01)
	T.eq(R.HitNow(waveEta, neutralEta), true)
	T.eq(R.HitNow(R.WaveEta(2000, -2000, 325), neutralEta), false, "wave 6 s out: wait")
	T.eq(R.WaveEta(100, 100, 325), 0, "at the point: now")
	T.eq(R.WaveEta(500, R.PASS_SLACK + 1, 325), nil, "passed the point: the next wave")
	T.eq(R.HitNow(nil, neutralEta), false, "no wave: no hit")
end)

T.test("walk-to: where the wave will be, never past the lane point", function()
	local R = rules()
	local x, y = R.WaveAt(0, 0, 1000, 0, 300, 2)
	T.near(x, 600, 0.001)
	T.near(y, 0, 0.001)
	x, y = R.WaveAt(0, 0, 1000, 0, 300, 5)
	T.near(x, 1000, 0.001, "capped at the point")
	x, y = R.WaveAt(5, 5, 5, 5, 300, 1)
	T.near(x, 5, 0.001)
	T.near(y, 5, 0.001)
end)

T.test("lead: met / neutrals reset / no aggro / timeout, decided from attack targets", function()
	local R = rules()
	T.eq(R.LeadState(1, false, false, nil), "lead")
	T.eq(R.LeadState(3, true, true, 0), "met")
	T.eq(R.LeadState(4, false, true, 0.5), "lead", "neutrals on the bot")
	T.eq(R.LeadState(4, false, true, R.RESET_AFTER), "neutrals-reset")
	T.eq(R.LeadState(R.LEAD_MAX, false, false, nil), "no-aggro")
	T.eq(R.LeadState(R.LEAD_MAX, false, true, 0.2), "timeout")
	T.eq(R.CountsAsFail("no-aggro"), true)
	T.eq(R.CountsAsFail("neutrals-reset"), true)
	T.eq(R.CountsAsFail("timeout"), true)
	T.eq(R.CountsAsFail("interrupted"), false, "the game cut it: not the camp's fault")
	T.eq(R.CountsAsFail("empty"), false)
	T.eq(R.CountsAsFail("met"), false)
end)

T.test("desire: the laning mode keeps a pulling bot, and drops the pull when it stands down", function()
	local R = rules()
	T.eq(R.Desire(0.45, false), 0.45)
	T.eq(R.Desire(0.45, true), R.PULL_DESIRE)
	T.eq(R.Desire(0.7, true), 0.7)
	local d, drop = R.Desire(0, true)
	T.eq(d, 0)
	T.eq(drop, true)
end)

T.test("wiring: the laning mode runs the pull, the stack yields to it, the lines are there", function()
	local laning = T.read("bots/mode_laning_generic.lua")
	T.ok(string.find(laning, '"/lib/systems/lane_pull").Think, bot, botLane', 1, true) ~= nil, "Think")
	T.ok(string.find(laning, '"/lib/systems/lane_pull").Track, bot', 1, true) ~= nil, "Track")
	T.ok(string.find(laning, '"/lib/systems/lane_pull").Desire, bot, desire', 1, true) ~= nil, "Desire")
	T.ok(string.find(T.read("bots/lib/systems/stack.lua"), "bot._lanePull ~= nil then", 1, true) ~= nil, "stack")
	local src = T.read("bots/lib/systems/lane_pull.lua")
	for _, what in ipairs({ " camp-candidate lane=", " start lane=", " hit camp=", " result ok=", " skip why=" }) do
		T.ok(string.find(src, what, 1, true) ~= nil, what)
	end
end)

T.test("module: lane_pull.lua loads against the stub and does nothing for a core", function()
	T.stub.reset({ hero = "npc_dota_hero_lion" })
	local Pull = require(GetScriptDirectory() .. "/lib/systems/lane_pull")
	local bot = GetBot()
	T.eq(Pull.IsActive(bot), false)
	T.eq(Pull.Desire(bot, 0.3), 0.3)
end)

T.test("schedule: lotus around its mark, stack in its minute, else pull", function()
	local R = rules()
	local function at(time, over)
		local f = { time = time, lotusInterval = 180, lotusInReach = true, lastStackAt = nil }
		f.toLotusMark = 180 - (time % 180)
		for k, v in pairs(over or {}) do
			f[k] = v
		end
		return R.Schedule(f)
	end
	T.eq(at(2 * 60 + 50), "lotus", "10 s before the first lotus mark")
	T.eq(at(3 * 60 + 5), "lotus", "just after the mark")
	T.eq(at(2 * 60 + 50, { lotusInReach = false }), "pull", "no pool in reach: not this bot's lotus")
	T.eq(at(2 * 60 + 20), "pull", "before 3:00 no stack, lotus not near")
	T.eq(at(4 * 60 + 40), "stack", "a stack minute after 3:00, past :35")
	T.eq(at(4 * 60 + 20), "pull", "early in the minute: the pull goes")
	T.eq(at(4 * 60 + 40, { lastStackAt = 3 * 60 + 40 }), "pull", "laning gap since the last stack: no stack due")
	T.eq(at(5 * 60 + 40, { lastStackAt = 3 * 60 + 40 }), "stack", "the gap passed")
	T.eq(at(0 * 60 + 10, { toLotusMark = 170 }), "pull", "game start: sinceMark is not a mark")
end)

-- #32, game 183 7:20: our wave at the Dire T1, the support went to pull while the lotus left after the 6:00 contest was
-- never looked at again. The lotus mode's pushed-lane look goes first; the pull waits for it.
T.test("pushed look: a pushed lane, a pool in reach with no enemy hero at it, not checked, not pulling", function()
	local R = rules()
	local function look(over)
		local f = { pushed = true, pulling = false, poolDist = 1500, poolFoes = 0, checked = false }
		for k, v in pairs(over or {}) do
			f[k] = v
		end
		return R.PushedLook(f)
	end
	T.eq(look(), true)
	T.eq(select(2, look({ pushed = false })), "not-pushed")
	T.eq(select(2, look({ pulling = true })), "pulling", "a pull already running is not dropped")
	T.eq(select(2, look({ poolDist = R.PUSHED_LOOK_RANGE + 1 })), "far")
	local noPool = { pushed = true, pulling = false, poolDist = nil, poolFoes = 0, checked = false }
	T.eq(select(2, R.PushedLook(noPool)), "far", "no pool")
	T.eq(select(2, look({ poolFoes = 1 })), "pool-foes")
	T.eq(select(2, look({ checked = true })), "checked", "a stand already ended at this pool this mark")
end)

T.test("schedule: lotus-first yields the pull and the stack, not the lotus mark", function()
	local R = rules()
	local function at(time, over)
		local f = { time = time, lotusInterval = 180, lotusInReach = true, lastStackAt = nil, lotusFirst = true }
		f.toLotusMark = 180 - (time % 180)
		for k, v in pairs(over or {}) do
			f[k] = v
		end
		return R.Schedule(f)
	end
	T.eq(at(7 * 60 + 20), "lotus-first", "game 183: pushed wave, the look before the pull")
	T.eq(at(4 * 60 + 40), "lotus-first", "the look comes before a stack minute")
	T.eq(at(2 * 60 + 50), "lotus", "the mark window keeps its own task")
	T.eq(at(7 * 60 + 20, { lotusFirst = false }), "pull", "no look running: pull")
	local ok, why = R.CanStart(facts({ time = 7 * 60 + 20, task = "lotus-first" }))
	T.eq(ok, false)
	T.eq(why, "lotus-first")
end)
