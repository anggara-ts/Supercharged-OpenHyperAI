-- bots/lib/systems/tormentor_rules.lua (#12): the Tormentor gather of mode_assemble_with_humans_generic.lua gives up
-- a gather nobody joins, and stays away during our smoke or a dead-enemy push window.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_dark_willow" })
	return require(GetScriptDirectory() .. "/lib/systems/tormentor_rules")
end

T.test("tormentor: a gather nobody joins is short after the ack window (game 101)", function()
	local R = load()
	-- Game 101 t=2020: `gather here=1/1 cores=0/1 declined=lina,sniper,death_prophet,earth_spirit`.
	T.eq(R.GatherShort(15, 1, 0, false), true, "Dark Willow alone, no core")
	-- Earth Spirit's read: two counted, no core.
	T.eq(R.GatherShort(15, 2, 0, false), true, "two, no core")
	T.eq(R.GatherShort(15, 2, 1, false), true, "two with a core: under three")
	T.eq(R.GatherShort(15, 3, 0, false), true, "three supports, no core")
	T.eq(R.GatherShort(15, 3, 1, false), false, "three with a core: the gather goes on")
	T.eq(R.GatherShort(15, 5, 2, false), false, "everyone")
	-- The first 5s every ally counts (the call is new), so nothing is short yet.
	T.eq(R.GatherShort(4.9, 1, 0, false), false, "inside the ack window")
	T.eq(R.GatherShort(nil, 1, 0, false), false, "no call")
	-- A human's call is kept.
	T.eq(R.GatherShort(15, 1, 0, true), false, "a human pinged or stands at the Tormentor")
end)

T.test("tormentor: the give-up needs the short read for 2s in a row", function()
	local R = load()
	local giveUp, since = R.DeclinedGiveUp(true, nil, 100)
	T.eq(giveUp, false, "first short read")
	T.eq(since, 100)
	giveUp, since = R.DeclinedGiveUp(true, since, 101.5)
	T.eq(giveUp, false, "1.5s")
	-- One frame in which the ally reads as coming resets the hold.
	giveUp, since = R.DeclinedGiveUp(false, since, 101.6)
	T.eq(giveUp, false)
	T.eq(since, nil, "reset")
	giveUp, since = R.DeclinedGiveUp(true, since, 102)
	giveUp, since = R.DeclinedGiveUp(true, since, 104)
	T.eq(giveUp, true, "2s short in a row: give up")
	T.eq(since, 102)
end)

T.test("tormentor: retry after 90s, doubled for a gather declined again at once", function()
	local R = load()
	T.eq(R.RetrySeconds(nil, nil, 2027), R.RETRY_SECONDS, "first give-up: 90s")
	T.eq(R.RETRY_SECONDS, 90)
	-- Given up at t=2027 for 90s; the scout calls again at 2117 and it is declined again at 2124.
	T.eq(R.RetrySeconds(2027, 90, 2124), 180, "declined again right after the retry: 180s")
	T.eq(R.RetrySeconds(2124, 180, 2311), 360, "then 360s")
	T.eq(R.RetrySeconds(2311, 360, 2678), R.RETRY_MAX, "capped")
	-- A long time later it starts over.
	T.eq(R.RetrySeconds(2027, 90, 2400), 90, "more than a minute after the retry ended")
end)

T.test("tormentor: no gather during our smoke or a dead-enemy push window (game 101)", function()
	local R = load()
	-- smoked, killFresh, buyback, alliesAlive, enemiesAlive, alliesAttacking
	T.eq(R.StayWhy(true, 0, false, 5, 5, 0), "smoke", "Dark Willow smoked for a push at t=1995")
	T.eq(R.StayWhy(false, 2, false, 5, 3, 0), "push-window", "t=2038: two enemies dead")
	T.eq(R.StayWhy(false, 1, true, 5, 4, 0), nil, "a buyback closes the window")
	T.eq(R.StayWhy(false, 1, false, 3, 4, 0), nil, "not more of us alive: no push window")
	T.eq(R.StayWhy(false, 0, false, 5, 5, 0), nil, "nobody dead")
	-- Two allies already hit the Tormentor: the kill is finished.
	T.eq(R.StayWhy(true, 2, false, 5, 3, 2), nil, "a started kill")
end)

T.test("tormentor: the not-ready line names the first unmet gate, once per 60s per team (game 102)", function()
	local R = load()
	-- Spawn: 15 minutes (Valve 7.38; 10 in turbo), and 10 minutes after a kill (5 in turbo).
	T.eq(R.SpawnUp(15 * 60 - 1, false, 0), false, "before the first spawn")
	T.eq(R.SpawnUp(15 * 60, false, 0), true, "first spawn")
	T.eq(R.SpawnUp(10 * 60, true, 0), true, "turbo first spawn")
	T.eq(R.SpawnUp(25 * 60, false, 20 * 60), false, "killed at 20:00: not back at 25:00")
	T.eq(R.SpawnUp(30 * 60, false, 20 * 60), true, "back at 30:00")
	-- state, damage, coreLvl, suppLvl, humanOk
	T.eq(R.NotReadyWhy(false, true, 15, 12, true), "unseen", "nobody saw it alive")
	T.eq(R.NotReadyWhy(true, false, 15, 12, true), "damage")
	T.eq(R.NotReadyWhy(true, true, 12, 12, true), "core-lvl")
	T.eq(R.NotReadyWhy(true, true, 15, 10, true), "supp-lvl")
	T.eq(R.NotReadyWhy(true, true, 15, 12, false), "human-ping")
	T.eq(R.NotReadyWhy(true, true, 15, 12, true), "allies", "every other gate met: the ally counts")
	-- Throttle: one line per team per 60s, both teams apart.
	local stamps = {}
	T.eq(R.LogDue(stamps, 2, 1200), true, "first line")
	T.eq(R.LogDue(stamps, 2, 1230), false, "30s later: not yet")
	T.eq(R.LogDue(stamps, 3, 1230), true, "the other team has its own")
	T.eq(R.LogDue(stamps, 2, 1260), true, "60s later")
	T.ok(type(R.notReadyLogAt) == "table", "the shared stamps table")
end)

T.test(
	"tormentor: the timeout counts only during a call and keeps the kill time when it is not in view (game 110)",
	function()
		local R = load()
		-- state, startTime, now, tormentorHp -> giveUp, writeKillTime
		-- Game 110 t=2226: Earth Spirit's clock from the call before Dark Willow's give-up (t=2090), its own call off.
		local giveUp, write = R.TimeoutGiveUp(false, 2063, 2226, nil)
		T.eq(giveUp, false, "no call on: a stale clock does not fire")
		T.eq(write, false)
		giveUp, write = R.TimeoutGiveUp(true, 0, 2226, nil)
		T.eq(giveUp, false, "no clock")
		giveUp, write = R.TimeoutGiveUp(true, 2200, 2250, nil)
		T.eq(giveUp, false, "inside the 60s")
		-- A call on for over 60s with the Tormentor never in view: give up, the kill time stays.
		giveUp, write = R.TimeoutGiveUp(true, 2160, 2226, nil)
		T.eq(giveUp, true, "60s with the Tormentor not in view")
		T.eq(write, false, "it was not killed: no kill time, so the next call is not blocked for a respawn interval")
		-- A failed attempt on a live Tormentor blocks a respawn interval, as before.
		giveUp, write = R.TimeoutGiveUp(true, 2160, 2226, 0.8)
		T.eq(giveUp, true, "the Tormentor is at 80% after 60s")
		T.eq(write, true, "a failed attempt writes the kill time")
		-- Nearly dead: keep hitting.
		giveUp, write = R.TimeoutGiveUp(true, 2160, 2226, 0.3)
		T.eq(giveUp, false, "at 30% the attempt goes on")
		T.eq(write, false)
	end
)
