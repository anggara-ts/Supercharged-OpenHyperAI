-- #294, live game on b6e489d, 30:15-31:27 (Radiant): the top rim read `base-assign lane=top wave=0 atRim=0 heroes=0
-- next=5 nextOurs=5 nextEta=13 need=0 assigned=primal_beast why=none kept=primal_beast:top:1` from t=1815 to t=1887
-- (our creeps held the next wave at the lane front, so RimCleared never let go), and `base-desire lane=top
-- desire=0.00->0.70 why=base-assign was=no-heroes` held Primal Beast on the top T3 while the mid T2 fell to 2-4 enemy
-- heroes. An idle rim (DefendLaneRules.RimIdle) gives no floor (RimIdleFloor) and lets its bot go after IDLE_RELEASE
-- seconds (RimIdleRelease, StickyRims: [SHy-DEFEND] base-assign-release).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_primal_beast" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
end

-- The top rim at t=1815: no creep at it, the next wave 13s out and held by our creeps.
local function idleTop(waveEta)
	return {
		lane = "top",
		why = nil,
		need = 0,
		enemyNear = 0,
		enemyAtRim = 0,
		heroes = 0,
		heroesOnWay = 0,
		waveEta = waveEta or 13,
		waveCreeps = 5,
		waveAllied = 5,
	}
end

T.test("rim idle: need=0, wave=0, no hero is idle; a wave, a threat or a near hero is not", function()
	local R = rules()
	T.eq(R.RimIdle(idleTop()), true, "t=1815: need=0 wave=0 why=none")
	local rim = idleTop()
	rim.enemyNear = 1
	T.eq(R.RimIdle(rim), false, "a creep in the rim's wave radius")
	rim = idleTop()
	rim.why, rim.need = "early", 1
	T.eq(R.RimIdle(rim), false, "an early rim keeps its timed start")
	rim = idleTop()
	rim.heroes = 1
	T.eq(R.RimIdle(rim), false, "an enemy hero at the rim")
	rim = idleTop()
	rim.heroesOnWay, rim.heroEta = 1, 5
	T.eq(R.RimIdle(rim), false, "an enemy hero 5s away")
	rim.heroEta = 20
	T.eq(R.RimIdle(rim), true, "a hero 20s away: not near")
	T.eq(R.RimIdle(nil), false)
end)

T.test("rim idle: no floor for an idle rim unless the next wave is in the bot's early-start window", function()
	local R = rules()
	T.eq(R.RimIdleFloor(idleTop(15), 0), false, "the brief's case: need=0 wave=0 nextEta=15, bot at the rim")
	T.eq(R.RimIdleFloor(idleTop(13), 0), false, "t=1815: nextEta=13, Primal Beast on the rim spot")
	T.eq(R.RimIdleFloor(idleTop(13), 12), true, "a bot 12s away would start now for a wave 13s out")
	T.eq(R.RimIdleFloor(idleTop(2), 0), true, "the wave arrives in 2s: within EARLY_MARGIN")
	local none = idleTop()
	none.waveCreeps, none.waveEta = 0, nil
	T.eq(R.RimIdleFloor(none, 30), false, "no next wave at all")
	local rim = idleTop()
	rim.enemyNear, rim.enemyAtRim = 3, 3
	T.eq(R.RimIdleFloor(rim, 0), true, "not idle: the floor rules as before")
end)

T.test("rim idle: StickyRims lets the kept bot go after IDLE_RELEASE idle seconds, within STICKY_MIN too", function()
	local R = rules()
	local bots = { { id = "primal_beast", dist = { top = 0 } } }
	local function since()
		return { primal_beast = { lane = "top", at = 1814, on = true } }
	end
	local rim = idleTop()
	rim.idleSecs = 4
	local _, sticky, info = R.StickyRims({ rim }, bots, since(), 1819)
	T.eq(sticky.primal_beast, true, "idle 4s: still kept (STICKY_MIN)")
	T.eq(info.kept.primal_beast.secs, 5)
	T.eq(info.released.primal_beast, nil)
	rim = idleTop()
	rim.idleSecs = 5
	_, sticky, info = R.StickyRims({ rim }, bots, since(), 1820)
	T.eq(sticky.primal_beast, nil, "idle 5s: let go")
	T.eq(info.kept.primal_beast, nil)
	T.eq(info.released.primal_beast.lane, "top", "base-assign-release lane=top")
	T.eq(info.released.primal_beast.secs, 5, "secs=5")
	T.eq(info.released.primal_beast.held, 6)
	-- The old path still holds a rim that is not idle: the next wave 13s out keeps him (RimCleared).
	rim = idleTop()
	rim.enemyNear, rim.why, rim.need = 1, nil, 0
	_, sticky = R.StickyRims({ rim }, bots, { primal_beast = { lane = "top", at = 1700, on = true } }, 1820)
	T.eq(sticky.primal_beast, true, "a creep at the rim: kept")
end)

-- Replay t=1814-1830 through PlanRims, building each second's rims as defend.lua's BaseAssignment does.
T.test("rim idle (t=1814-1830): Primal Beast leaves the held top rim 5s after it went idle", function()
	local R = rules()
	local function team()
		return {
			{ id = "primal_beast", dist = { top = 0, base = 4000 } },
			{ id = "puck", dist = { top = 7000, base = 4500 } },
			{ id = "techies", dist = { top = 7500, base = 4500 } },
			{ id = "bloodseeker", dist = { top = 8000, base = 5000 } },
			{ id = "largo", dist = { top = 8000, base = 5000 } },
		}
	end
	local since, lastThreat, idleSince = {}, {}, {}
	local assigned, released = {}, {}
	for now = 1814, 1830 do
		-- t=1814 `next=4 nextOurs=1 nextEta=14 need=1 why=early`; from t=1815 `next=5 nextOurs=5 nextEta=13 why=none`.
		local top = {
			lane = "top",
			enemyNear = 0,
			enemyAtRim = 0,
			alliedNear = 0,
			heroes = 0,
			heroesOnWay = 0,
			waveEta = now == 1814 and 14 or 13,
			waveCreeps = now == 1814 and 4 or 5,
			waveAllied = now == 1814 and 1 or 5,
		}
		local base = { lane = "base", enemyNear = 0, enemyAtRim = 0, alliedNear = 0, heroes = 0, heroesOnWay = 0 }
		local rims = { top, base }
		for _, rim in ipairs(rims) do
			rim.why = R.RimThreat(rim)
			rim.need = R.RimNeed(rim.why, rim.why == "early" and rim.waveCreeps or rim.enemyNear, false)
			if rim.why ~= nil then
				lastThreat[rim.lane] = now
			end
			rim.alive = R.RimAlive(rim.why, rim.enemyNear, now - (lastThreat[rim.lane] or -999))
			if R.RimIdle(rim) then
				idleSince[rim.lane] = idleSince[rim.lane] or now
			else
				idleSince[rim.lane] = nil
			end
			rim.idleSecs = idleSince[rim.lane] ~= nil and now - idleSince[rim.lane] or 0
		end
		T.eq(top.why, now == 1814 and "early" or nil, "t=" .. now .. " why")
		local plan = R.PlanRims(rims, team(), { since = since, now = now })
		assigned[now] = plan.assign.primal_beast
		for id, r in pairs(plan.info.released or {}) do
			if plan.assign[id] ~= r.lane then
				released[#released + 1] = { id = id, at = now, lane = r.lane, secs = r.secs }
			end
		end
		if now > 1814 and now < 1820 then
			T.eq(R.RimIdleFloor(top, 0), false, "t=" .. now .. ": kept, but no floor")
		end
	end
	T.eq(assigned[1814], "top", "t=1814: the early wave takes the nearest bot")
	T.eq(assigned[1819], "top", "t=1819: kept (idle 4s)")
	T.eq(assigned[1820], nil, "t=1820: let go (idle 5s)")
	T.eq(assigned[1830], nil, "t=1830: still free (the old code kept him to t=1887)")
	T.eq(#released, 1, "one base-assign-release line")
	T.eq(released[1].id, "primal_beast")
	T.eq(released[1].at, 1820)
	T.eq(released[1].lane, "top")
	T.eq(released[1].secs, 5)
end)
