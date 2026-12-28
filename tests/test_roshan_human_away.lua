-- bots/lib/systems/roshan_human_away.lua (#306 round 9, maintainer 2026-12-28: "bots can go without human confirmation
-- if they can fit 4 and no urgency for other mode"): the gather stops waiting for the human who ordered Roshan and then
-- stays away, when the bots fit Roshan without him and nothing is urgent. Game 276 t=2721-2764: he went from about 4150
-- to 7401 away from the pit while four bots waited.
local T = ...

-- The four bots of slots 1-4 at the rally, the human in slot 5 at `humanDist` east of the pit; nothing urgent unless
-- `defend` is set. Returns the module, the pit, the human and a table the test sets (fitOk, defend).
local function setup()
	T.stub.reset({ hero = "npc_dota_hero_juggernaut", time = 2728 })
	local s = { fitOk = true, defend = 0, fits = 0 }
	local DefendSplit = require(GetScriptDirectory() .. "/lib/systems/defend_split")
	DefendSplit.DefendDesire = function()
		return s.defend
	end
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.Utils.CountEnemyHeroesNear = function()
		return 0
	end
	local pit = Vector(0, 0, 0)
	for slot = 1, 4 do
		GetTeamMember(slot)._loc = Vector(900, slot * 50, 0)
	end
	local human = GetTeamMember(5)
	human.IsBot = function()
		return false
	end
	s.fitFn = function(skip)
		s.fits = s.fits + 1
		s.lastSkip = skip
		return s.fitOk, s.fitOk and "group(n=4)" or "tank-short(n=4)"
	end
	s.lines = {}
	s.log = function(fmt, ...)
		s.lines[#s.lines + 1] = string.format(fmt, ...)
	end
	return require(GetScriptDirectory() .. "/lib/systems/roshan_human_away"), pit, human, s
end

-- One call a second from `from` to `to`, the human at dist(t); returns the last answer.
local function run(Away, pit, human, s, from, to, dist, committed)
	local skip = nil
	for t = from, to do
		T.stub.time = t
		human._loc = Vector(dist(t), 0, 0)
		skip = Away.Skip(pit, { [human:GetPlayerID()] = true }, s.fitFn, s.log, committed)
	end
	return skip
end

local function walkOff(t)
	if t <= 2738 then
		return 4524 - (t - 2728) * 34
	end
	return 4184 + (t - 2738) * 146
end

T.test("human away: the gather goes without him after 10 s away when the bots fit, one line", function()
	local Away, pit, human, s = setup()
	local pid = human:GetPlayerID()
	T.eq(run(Away, pit, human, s, 2728, 2747, walkOff), nil, "9 s after his last step in: still waited for")
	T.eq(s.fits, 0, "no fit read before he is away")
	local skip = run(Away, pit, human, s, 2748, 2748, walkOff)
	T.eq(skip ~= nil and skip[pid], true, "10 s: the gather goes without him")
	T.eq(s.lastSkip ~= nil and s.lastSkip[pid], true, "the fit is read with him left out")
	T.eq(#s.lines, 1, "one line")
	T.ok(string.find(s.lines[1], "human-away go why=fit hero=lion", 1, true) ~= nil, "go why=fit hero=<the human>")
	T.ok(string.find(s.lines[1], "still=10", 1, true) ~= nil, "still=10")
	run(Away, pit, human, s, 2749, 2752, walkOff)
	T.eq(#s.lines, 1, "the same decision: no new line")
	-- The bots commit on it; then Roshan's hits fail the fit: the go holds for the take.
	run(Away, pit, human, s, 2753, 2753, walkOff, true)
	s.fitOk = false
	local fitsBefore = s.fits
	skip = run(Away, pit, human, s, 2754, 2760, walkOff, false)
	T.eq(skip ~= nil and skip[pid], true, "a committed go holds")
	T.eq(s.fits, fitsBefore, "and the fit is not read again")
	T.eq(#s.lines, 1, "no wait line in the fight")
	-- He turns round and walks back in: the gather waits for him again.
	skip = run(Away, pit, human, s, 2761, 2761, function()
		return 3000
	end)
	T.eq(skip, nil, "coming closer: waited for again")
	T.ok(string.find(s.lines[#s.lines], "human-away end why=closer hero=lion", 1, true) ~= nil, "end why=closer")
end)

T.test("human away: the bots do not go without him when they do not fit, or a defence is urgent", function()
	local Away, pit, human, s = setup()
	s.fitOk = false
	T.eq(run(Away, pit, human, s, 2728, 2750, walkOff), nil, "the four do not fit: still waited for")
	T.ok(string.find(s.lines[1] or "", "human-away wait why=no-fit hero=lion", 1, true) ~= nil, "wait why=no-fit")
	T.eq(#s.lines, 1, "one line")
	-- They fit now, but the base needs them.
	s.fitOk = true
	s.defend = 0.9
	T.eq(run(Away, pit, human, s, 2751, 2752, walkOff), nil, "urgent defence: still waited for")
	T.ok(
		string.find(s.lines[#s.lines], "human-away wait why=urgent hero=lion", 1, true) ~= nil
			and string.find(s.lines[#s.lines], "urgent=defend", 1, true) ~= nil,
		"wait why=urgent urgent=defend"
	)
	-- The defence is over: they go.
	s.defend = 0
	local skip = run(Away, pit, human, s, 2753, 2753, walkOff)
	T.eq(skip ~= nil and skip[human:GetPlayerID()], true, "nothing urgent and a fit: go")
	T.eq(#s.lines, 3, "one line per change")
end)

T.test("human away: no humans in the gather, no work", function()
	local Away, pit, _, s = setup()
	T.eq(Away.Skip(pit, {}, s.fitFn, s.log), nil, "empty set")
	T.eq(Away.Skip(pit, nil, s.fitFn, s.log), nil, "no set")
	T.eq(s.fits, 0, "no fit read")
end)

-- The pure rules (bots/lib/systems/roshan_rules.lua HumanAwayTrack, HumanAway, GoWithoutHuman).
local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_rules")
end

-- #306 round 9 (maintainer, 2026-12-28: "bots can go without human confirmation if they can fit 4 and no urgency for
-- other mode"). Game 276: the human pinged Roshan at t=2721, the gather read his distance as pending= 4150 (t=2740),
-- 4088 (t=2741), 4565 (t=2745), 5399 (t=2750), 7401 (t=2762) while four bots waited at the rally.
T.test("human away: the ordering human not closer for 10 s outside the ring is away", function()
	local R = rules()
	local ring = 2100
	local track = R.HumanAwayTrack(nil, 4524, 2728)
	T.eq(R.HumanAway(track, 4524, 2728, ring), false, "a new track is not away")
	-- Every think updates the one team track (here once a second; a gap over HUMAN_AWAY_STALE starts a new one). He
	-- comes in from 4524 (t=2728) to 4150 (t=2740), 34 a second.
	for t = 2729, 2740 do
		track = R.HumanAwayTrack(track, 4524 - (t - 2728) * 34, t)
	end
	T.ok(track.best < 4524 - R.HUMAN_AWAY_STEP, "came closer: best moves")
	T.ok(track.at > 2728, "and the clock starts again")
	local closest = track.at
	T.eq(R.HumanAway(track, 4150, 2740, ring), false, "still coming: not away")
	-- Then he walks off: 4088 at t=2741 (62 closer, not a step), 4565 at t=2745, 5399 at t=2750, 7401 at t=2762.
	track = R.HumanAwayTrack(track, 4088, 2741)
	T.eq(track.at, closest, "62 closer is not a step (HUMAN_AWAY_STEP)")
	for t = 2742, 2762 do
		track = R.HumanAwayTrack(track, 4088 + (t - 2741) * 146, t)
	end
	T.eq(track.at, closest, "walking away: the clock runs from his last step in")
	T.eq(R.HumanAway(track, 7401, closest + R.HUMAN_AWAY_SECONDS - 1, ring), false, "9 s: not yet")
	T.eq(R.HumanAway(track, 7401, closest + R.HUMAN_AWAY_SECONDS, ring), true, "10 s not closer: away")
	T.eq(R.HumanAway(track, 2000, 2762, ring), false, "inside the ring he is there")
	-- He turns round and comes: the wait starts again.
	track = R.HumanAwayTrack(track, 3800, 2763)
	T.eq(R.HumanAway(track, 3800, 2763, ring), false, "coming closer again: not away")
	-- Every bot of the gather updates the same track: the same second twice changes nothing.
	track = R.HumanAwayTrack(track, 3800, 2763)
	T.eq(track.at, 2763, "same update again")
	-- No gather counted him for more than HUMAN_AWAY_STALE seconds: a new track.
	local later = 2763 + R.HUMAN_AWAY_STALE + 1
	local fresh = R.HumanAwayTrack(track, 9000, later)
	T.eq(fresh.best, 9000, "a stale track starts again")
	T.eq(R.HumanAway(fresh, 9000, later, ring), false, "and is not away at once")
end)

T.test("human away: the bots go without him only when they fit and nothing is urgent", function()
	local R = rules()
	T.eq(R.GoWithoutHuman(true, nil), true, "fit, nothing urgent: go")
	T.eq(select(2, R.GoWithoutHuman(true, nil)), "fit", "why=fit")
	T.eq(R.GoWithoutHuman(false, nil), false, "the four do not fit: keep the old wait")
	T.eq(select(2, R.GoWithoutHuman(false, nil)), "no-fit", "why=no-fit")
	T.eq(R.GoWithoutHuman(true, "defend"), false, "a base defence is urgent: no")
	T.eq(select(2, R.GoWithoutHuman(true, "base")), "urgent", "why=urgent")
	-- Game 276 t=2725: the four bots read fit=tank-short(tank=16,half=35,n=4) without him; only the n=5 read with him
	-- passed (tank=22, half=19). The rule would not have taken Roshan without him there.
	T.eq(R.TankCovers(16, 35), false, "game 276: tank 16 against a half of 35 does not cover")
	T.eq(R.TankCovers(22, 19), true, "with him (n=5): covers")
end)
