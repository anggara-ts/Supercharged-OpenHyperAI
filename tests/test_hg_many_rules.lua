-- bots/lib/systems/hg_many.lua: up their high ground while four or five of theirs live (#405, the maintainer's decision
-- of 2026-12-26: "depends on their tower and net worth i think (if net worth not readable, use team kill count). when
-- all tower down, 5v4 is okay"), and the strength push that asks it.
local T = ...
local Stub = T.stub

local function load()
	Stub.reset({ hero = "npc_dota_hero_puck", time = 2000 })
	return require(GetScriptDirectory() .. "/lib/systems/hg_many")
end
local function printed(text)
	for _, line in ipairs(Stub.printed) do
		if string.find(line, text, 1, true) then
			return true
		end
	end
	return false
end
-- One of their towers stands.
local function tower(id)
	local unit = Stub.newUnit({ name = "npc_dota_badguys_tower3_mid", team = TEAM_DIRE, hero = false })
	Stub.towers[TEAM_DIRE][id] = unit
	return unit
end

T.test("high ground: the towers and the net worth decide against four or five living", function()
	local R = load()
	-- Five against four below a standing tier 3, every tower of their base up, 30% ahead (five living: Q24, below).
	local function ask(changes)
		local s = { theirs = 4, ours = 5, t3Up = true, baseTowers = 5, nwPct = 0.3, killLead = 0 }
		for key, value in pairs(changes) do
			s[key] = value
		end
		local ok, why = R.Rule(s)
		return (ok and "go " or "wait ") .. why
	end
	T.eq(ask({}), "go nw")
	T.eq(ask({ nwPct = 0.29 }), "wait nw", "29%: not enough behind a standing tier 3")
	-- Five living (#87 / #598 item 300, the maintainer's decision of 2026-12-29, Q24): only with the Aegis.
	T.eq(ask({ theirs = 5 }), "wait five-alive", "five living, 30% ahead, no Aegis: no high ground")
	T.eq(ask({ theirs = 5, nwPct = 0.9, killLead = 30 }), "wait five-alive", "no lead is enough")
	T.eq(ask({ theirs = 5, nwPct = 0.5, late = true }), "wait five-alive", "the late-even push neither")
	T.eq(ask({ theirs = 5, running = true }), "wait five-alive", "on the way up neither")
	T.eq(ask({ nwPct = 0.29, theirs = 5, aegis = true }), "go nw", "five living with the Aegis: the net worth decides")
	T.eq(ask({ nwPct = 0.17, theirs = 5, aegis = true }), "wait nw")
	T.eq(ask({ nwPct = -0.5, theirs = 3 }), "go few-alive", "three living: not this rule's question")
	T.eq(ask({ nwPct = 0.26, running = true }), "go nw", "on the way up a little less is enough")
	T.eq(ask({ nwPct = 0.24, running = true }), "wait nw")
	T.eq(ask({ nwPct = 0.19, aegis = true }), "go nw", "with the Aegis 18%")
	T.eq(ask({ nwPct = 0.17, aegis = true }), "wait nw")
	T.eq(ask({ nwPct = 0, late = true }), "go nw", "the late-even push: not behind")
	T.eq(ask({ nwPct = -0.01, late = true }), "wait nw")
	T.eq(ask({ nwPct = 0, t3Up = false, baseTowers = 4 }), "go nw", "this lane's tier 3 is down: not behind")
	T.eq(ask({ nwPct = -0.01, t3Up = false, baseTowers = 4 }), "wait nw")
end)

T.test("high ground: every tower down, 5v4 goes; kills count when the net worth is not readable", function()
	local R = load()
	local function ask(s)
		local ok, why = R.Rule(s)
		return (ok and "go " or "wait ") .. why
	end
	T.eq(ask({ theirs = 4, ours = 5, baseTowers = 0, nwPct = -0.2 }), "go towers-down", "5v4, though behind")
	T.eq(ask({ theirs = 5, ours = 5, baseTowers = 0, nwPct = -0.2 }), "wait five-alive", "5v5")
	T.eq(ask({ theirs = 4, ours = 4, baseTowers = 0, nwPct = -0.2 }), "wait nw", "4v4")
	T.eq(ask({ theirs = 4, ours = 5, baseTowers = 1, nwPct = -0.2 }), "wait nw", "one tower stands")
	T.eq(ask({ theirs = 4, ours = 5, t3Up = true, baseTowers = 5, killLead = 15 }), "go kills")
	T.eq(ask({ theirs = 4, ours = 5, t3Up = true, baseTowers = 5, killLead = 14 }), "wait kills")
	T.eq(ask({ theirs = 4, ours = 5, t3Up = true, baseTowers = 5, killLead = 13, running = true }), "go kills")
	T.eq(ask({ theirs = 4, ours = 5, t3Up = true, baseTowers = 5, killLead = 9, aegis = true }), "go kills")
	T.eq(ask({ theirs = 4, ours = 5, t3Up = false, baseTowers = 4, killLead = 0 }), "go kills")
	T.eq(ask({ theirs = 4, ours = 5, t3Up = false, baseTowers = 4, killLead = -1 }), "wait kills")
end)

T.test("high ground: their towers, the living, the kills and the last net worth are read", function()
	local R = load()
	local team = GetTeam()
	local mid = tower(TOWER_MID_3)
	tower(TOWER_BASE_1)
	-- One of theirs dead (no respawn soon on the stub): four living.
	Stub.teams[TEAM_DIRE][1]._alive = false
	R.Note(team, 12000, 10000, false, 2000)
	T.eq(R.BaseTowersUp(team), 2)
	T.eq(R.T4sDown(team), false, "one T4 stands")
	T.eq(R.Allows(team, LANE_MID, "start"), false, "20% ahead, the mid tier 3 stands")
	T.ok(
		printed("hg-many ok=false why=nw at=start lane=2 ours=5 theirs=4 t3=up towers=2 nw=0.20 kills=0 need=0.30"),
		"line"
	)
	T.eq(R.Allows(team, LANE_TOP, "start"), true, "the top tier 3 is down")
	mid._alive = false
	Stub.time = 2002
	T.eq(R.Allows(team, LANE_MID, "start"), true, "the mid tier 3 fell")
	R.Note(team, 9000, 10000, false, 2002)
	T.eq(R.Allows(team, LANE_MID, "start"), false, "behind")
	Stub.towers[TEAM_DIRE][TOWER_BASE_1]._alive = false
	Stub.time = 2004
	T.eq(R.T4sDown(team), true, "both T4s down")
	T.eq(R.Allows(team, LANE_MID, "start"), true, "no tower left, five against four")
	T.ok(printed("why=towers-down at=start lane=2 ours=5 theirs=4 t3=down towers=0"), "line")
	-- The net worth is not readable any more, or too old: the kills.
	mid._alive = true
	GetHeroDeaths = function(playerId)
		return GetTeamForPlayer(playerId) == TEAM_RADIANT and 1 or 4
	end
	Stub.time = 2020
	T.eq(R.Allows(team, LANE_MID, "gate"), true, "20 to 5 kills")
	T.ok(printed("why=kills at=gate lane=2 ours=5 theirs=4 t3=up towers=1 nw=- kills=15 need=15.00"), "line")
	-- All five living again (Q24): no high ground without the Aegis, whatever the lead.
	Stub.teams[TEAM_DIRE][1]._alive = true
	Stub.time = 2022
	T.eq(R.Allows(team, LANE_MID, "gate"), false, "five living, no Aegis")
	T.ok(printed("hg-many ok=false why=five-alive at=gate lane=2 ours=5 theirs=5"), "line")
	R.Note(team, 12000, 10000, true, 2022)
	T.eq(R.Allows(team, LANE_MID, "gate"), true, "with the Aegis 20% ahead is enough")
end)

-- Our team is ten levels ahead and has the Lua state of a started strength push at t=2400 (no items in the stub, so the
-- net worth is not readable and nobody has a kill).
local function strength()
	local bot = Stub.reset({ hero = "npc_dota_hero_puck", time = 2400 })
	for i = 1, 5 do
		Stub.teams[TEAM_RADIANT][i]._level = 25
		Stub.teams[TEAM_DIRE][i]._level = 15
	end
	for _, id in ipairs({ TOWER_TOP_3, TOWER_MID_3, TOWER_BOT_3, TOWER_BASE_1, TOWER_BASE_2 }) do
		tower(id)
	end
	return require(GetScriptDirectory() .. "/lib/systems/strength_push"), bot
end

T.test("strength push: no start up the high ground against five living, an outer tower instead", function()
	local S, bot = strength()
	S._Tick(bot)
	T.ok(not S.State().active, "only their high ground is left")
	T.ok(printed("strength-skip why=hg-many"), "the reason")
	tower(TOWER_TOP_2)
	Stub.time = 2403
	S._Tick(bot)
	T.ok(S.State().active, "the top tier 2 stands")
	T.eq(S.State().lane, LANE_TOP)
end)

T.test("strength push: it ends below the high ground when they are back; after its go only on five living", function()
	local S, bot = strength()
	for i = 1, 2 do
		Stub.teams[TEAM_DIRE][i]._alive = false
	end
	S._Tick(bot)
	T.ok(S.State().active, "three living: up")
	for i = 1, 2 do
		Stub.teams[TEAM_DIRE][i]._alive = true
	end
	Stub.time = 2403
	S._Tick(bot)
	T.ok(not S.State().active, "five living again")
	T.ok(printed("strength-end why=hg-many"), "the reason")

	S, bot = strength()
	for i = 1, 2 do
		Stub.teams[TEAM_DIRE][i]._alive = false
	end
	S._Tick(bot)
	S.NoteHgGo(GetTeam(), S.State().lane, Stub.time)
	Stub.teams[TEAM_DIRE][1]._alive = true
	Stub.time = 2403
	S._Tick(bot)
	T.ok(S.State().active, "past the go, four living: the other end rules decide")
	-- Q24 (headless game 326 t=2400-2423): the go came at alive=5/3, both dead were back by t=2410 and the strength group
	-- walked up to their bottom T3 at alive=5/5. Five living past the go ends it too.
	Stub.teams[TEAM_DIRE][2]._alive = true
	Stub.time = 2406
	S._Tick(bot)
	T.ok(not S.State().active, "past the go, five living again")
	T.ok(printed("hg-many ok=false why=five-alive at=go"), "the line")
	T.ok(printed("strength-end why=hg-many"), "the reason")
end)

T.test("high ground: past the go only the five-alive answer is asked", function()
	local R = load()
	local team = GetTeam()
	tower(TOWER_MID_3)
	-- Four living, 20% ahead below a standing tier 3: the start would say no (nw), past the go it is not asked.
	Stub.teams[TEAM_DIRE][1]._alive = false
	R.Note(team, 12000, 10000, false, 2000)
	T.eq(R.FiveAliveRefuses(team, LANE_MID), false, "four living: no refusal")
	Stub.teams[TEAM_DIRE][1]._alive = true
	Stub.time = 2002
	T.eq(R.FiveAliveRefuses(team, LANE_MID), true, "five living, no Aegis")
	R.Note(team, 12000, 10000, true, 2002)
	T.eq(R.FiveAliveRefuses(team, LANE_MID), false, "five living with the Aegis")
end)
