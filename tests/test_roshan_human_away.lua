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
