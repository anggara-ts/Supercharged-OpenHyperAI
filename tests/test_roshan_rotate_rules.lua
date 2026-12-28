-- bots/lib/systems/roshan_rotate_rules.lua (a hurt hitter rotates instead of leaving a short Roshan take, #404).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_muerta" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_rotate_rules")
end

-- Game 132: Roshan's HP as Radiant saw it (spellblock-read / step-out / rosh-leave lines, t=3934-3958).
local GAME_132 = {
	{ 3934, 0.98 },
	{ 3943, 0.94 },
	{ 3948, 0.83 },
	{ 3949, 0.82 },
	{ 3953, 0.68 },
	{ 3954, 0.67 },
	{ 3955, 0.61 },
	{ 3958, 0.57 },
}

-- The track as it stood at time `upTo` (samples up to and including it).
local function trackAt(R, upTo)
	local track = nil
	for _, sample in ipairs(GAME_132) do
		if sample[1] <= upTo then
			track = R.NoteHp(track, sample[1], sample[2])
		end
	end
	return track
end

local function ttkAt(R, now, roshHp)
	return R.TimeToKill(roshHp, R.DropRate(trackAt(R, now), now))
end

T.test("Verdict: game 132's three leavers rotate (no enemy hero near)", function()
	local R = rules()
	local leavers = {
		{ "muerta", 3949, 0.45, 0.82 },
		{ "techies", 3955, 0.38, 0.61 },
		{ "lina", 3958, 0.37, 0.57 },
	}
	for _, case in ipairs(leavers) do
		local name, now, hp, roshHp = case[1], case[2], case[3], case[4]
		local ttk = ttkAt(R, now, roshHp)
		T.ok(ttk ~= nil and ttk < R.TTK_MAX, name .. " has a short time to kill, got " .. tostring(ttk))
		local verdict, why = R.Verdict(hp, roshHp, ttk, 0)
		T.eq(verdict, "rotate", name .. " rotates")
		T.eq(why, "short", name .. " why")
	end
end)

T.test("Verdict: the same hitters leave with an enemy hero near", function()
	local R = rules()
	for _, case in ipairs({ { 3949, 0.45, 0.82 }, { 3955, 0.38, 0.61 }, { 3958, 0.37, 0.57 } }) do
		local ttk = ttkAt(R, case[1], case[3])
		local verdict, why = R.Verdict(case[2], case[3], ttk, 1)
		T.eq(verdict, "leave", "leaves at t=" .. case[1])
		T.eq(why, "foes", "why at t=" .. case[1])
	end
end)

T.test("Verdict: below the danger line a hitter leaves even a short take", function()
	local R = rules()
	local verdict, why = R.Verdict(R.DANGER_HP - 0.01, 0.57, 20, 0)
	T.eq(verdict, "leave", "leaves")
	T.eq(why, "danger", "why")
	T.eq((R.Verdict(R.DANGER_HP, 0.57, 20, 0)), "rotate", "at the line it still rotates")
end)

T.test("Verdict: an unknown or long time to kill leaves; 40% done allows a longer one", function()
	local R = rules()
	T.eq(select(2, R.Verdict(0.4, 0.82, nil, 0)), "no-ttk", "no reading")
	T.eq(select(2, R.Verdict(0.4, 0.82, math.huge, 0)), "slow", "Roshan not losing HP")
	T.eq(select(2, R.Verdict(0.4, 0.82, R.TTK_MAX + 1, 0)), "slow", "above the cap before 40% done")
	T.eq((R.Verdict(0.4, R.DONE_HP, R.TTK_MAX + 1, 0)), "rotate", "40% done: the same time still rotates")
	T.eq(select(2, R.Verdict(0.4, R.DONE_HP, R.TTK_MAX_DONE + 1, 0)), "slow", "even done, a stalled take leaves")
end)

T.test("DropRate: game 132 numbers, window, staleness and a reset", function()
	local R = rules()
	-- t=3949: samples 3943..3949 inside the 8s window: (0.94 - 0.82) / 6 = 0.02 per second.
	T.near(R.DropRate(trackAt(R, 3949), 3949), 0.02, 0.0001, "rate at t=3949")
	T.near(ttkAt(R, 3949, 0.82), 41, 0.5, "about 41s to kill at t=3949")
	-- t=3958: samples 3953..3958 (3948/3949 fell out): (0.68 - 0.57) / 5 = 0.022.
	T.near(R.DropRate(trackAt(R, 3958), 3958), 0.022, 0.0001, "rate at t=3958")
	T.eq(R.DropRate(trackAt(R, 3958), 3958 + R.STALE + 1), nil, "stale track: no rate")
	T.eq(R.LastHp(trackAt(R, 3958), 3958 + R.STALE + 1), nil, "stale track: no HP")
	T.eq(R.LastHp(trackAt(R, 3958), 3960), 0.57, "fresh track: the last HP")
	local one = R.NoteHp(nil, 100, 0.9)
	T.eq(R.DropRate(one, 100), nil, "one sample: no rate")
	local reset = R.NoteHp(R.NoteHp(one, 103, 0.8), 104, 1.0)
	T.eq(#reset, 1, "a new Roshan (HP up) starts a new track")
	local flat = R.NoteHp(R.NoteHp(nil, 0, 1.0), 5, 1.0)
	T.eq(R.TimeToKill(1.0, R.DropRate(flat, 5)), math.huge, "a Roshan nobody hits: no kill")
end)

T.test("Verdict: Muerta at t=3949 still rotates with the track filled every 0.5s, as in game", function()
	local R = rules()
	-- Roshan's HP between the game-132 readings, linear, one sample per 0.5s from t=3934 to t=3949.
	local track = nil
	for i = 0, 30 do
		local now = 3934 + i * 0.5
		local hp
		if now <= 3943 then
			hp = 0.98 - (now - 3934) / 9 * 0.04
		elseif now <= 3948 then
			hp = 0.94 - (now - 3943) / 5 * 0.11
		else
			hp = 0.83 - (now - 3948) * 0.01
		end
		track = R.NoteHp(track, now, hp)
	end
	local ttk = R.TimeToKill(0.82, R.DropRate(track, 3949))
	T.ok(ttk > 45 and ttk < R.TTK_MAX, "about 51s to kill, got " .. tostring(ttk))
	T.eq((R.Verdict(0.45, 0.82, ttk, 0)), "rotate", "rotates")
end)

T.test("CountsInTake: a stepped-out ally counts for 5s after its stamp, then no longer", function()
	local R = rules()
	T.eq(R.GRACE, 5, "grace")
	T.eq(R.CountsInTake(3965, 650, nil), true, "in the pit ring")
	-- Shadow Demon's step-out (t=3963, 3s stamp to 3966), standing 900 from the pit.
	T.eq(R.CountsInTake(3965, 900, 3966), true, "during the stamp")
	T.eq(R.CountsInTake(3971, 900, 3966), true, "5s after it")
	T.eq(R.CountsInTake(3971.1, 900, 3966), false, "after the grace")
	T.eq(R.CountsInTake(3965, R.GRACE_RANGE + 1, 3966), false, "too far from the pit")
	T.eq(R.CountsInTake(3965, 900, nil), false, "outside the ring with no stamp")
end)

-- Game 135, t=1990: all four hitters had stepped out in turn (t=1981-1987), Roshan read -1.00 (unseen) and the take
-- was re-checked as a new one and dropped (`drop why=commit-fit group-hurt`, `nobody-acked`) at Roshan 0.11.
T.test("KeepLastSeen: game 135 t=1990, Roshan last seen 0.11 3s ago keeps the take", function()
	local R = rules()
	T.eq(R.KeepLastSeen(0.11, 3), true, "0.11 seen 3s ago")
	T.eq(R.KeepLastSeen(0.5, 15), true, "the edges keep")
end)

T.test("KeepLastSeen: a reading 20s old, above 50%, or none is the normal re-check", function()
	local R = rules()
	T.eq(R.KeepLastSeen(0.11, 20), false, "0.11 seen 20s ago")
	T.eq(R.KeepLastSeen(0.51, 3), false, "above 50%")
	T.eq(R.KeepLastSeen(nil, 3), false, "never seen")
	T.eq(R.KeepLastSeen(0.11, nil), false, "no age")
	T.eq(R.KeepLastSeen(0.11, -1), false, "a reading from the future")
end)
