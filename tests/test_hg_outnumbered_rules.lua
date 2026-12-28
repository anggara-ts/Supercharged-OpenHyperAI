-- bots/lib/systems/hg_outnumbered_rules.lua: the high-ground outnumbered cut holds HOLD seconds after its last reading
-- (#294, PR #548; game 242 t=2770-2776, Io's mid defend desire went 0.55 / 0.06 every 1-2 s).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_wisp" })
	return require(GetScriptDirectory() .. "/lib/systems/hg_outnumbered_rules")
end

-- Replays raw cut readings ({ t, fired }) and returns the cut answers as a string ("1" cut, "0" plain) and the end
-- answers.
local function replay(R, reads)
	local state, cuts, ends = {}, {}, {}
	for _, read in ipairs(reads) do
		local cut, _, _, ended = R.Step(state, read[2], read[1])
		cuts[#cuts + 1] = cut and "1" or "0"
		if ended ~= nil then
			ends[#ends + 1] = { t = read[1], why = ended.why, secs = ended.secs }
		end
	end
	return table.concat(cuts), ends
end

local function changes(cuts)
	local n = 0
	for i = 2, #cuts do
		if cuts:sub(i, i) ~= cuts:sub(i - 1, i - 1) then
			n = n + 1
		end
	end
	return n
end

T.test("hg outnumbered hold: game 242 Io t=2770-2778, one cut instead of four flips", function()
	local R = rules()
	T.eq(R.HOLD, 3)
	-- Game 242 [SHy-FLIP] t=2785 wisp: defend_tower_mid 0.55@2770 > retreat 0.17@2771 > defend_tower_mid 0.06@2772 >
	-- retreat 0.17@2773 > defend_tower_mid 0.55@2774 > retreat 0.17@2775 > defend_tower_mid 0.55@2776. The 0.17
	-- retreat won only while the cut was on (2771-2773, 2775); 0.55 is the plain read (2770, 2774, 2776).
	local reads = {
		{ 2770, false },
		{ 2771, true },
		{ 2772, true },
		{ 2773, true },
		{ 2774, false },
		{ 2775, true },
		{ 2776, false },
		{ 2777, false },
		{ 2778, false },
	}
	local raw = {}
	for i, read in ipairs(reads) do
		raw[i] = read[2] and "1" or "0"
	end
	T.eq(changes(table.concat(raw)), 4, "the raw cut flipped at 2771, 2774, 2775 and 2776")
	local cuts, ends = replay(R, reads)
	T.eq(cuts, "011111110")
	T.eq(changes(cuts), 2, "the hold: on at 2771, off at 2778")
	T.eq(#ends, 1)
	T.eq(ends[1].t, 2778)
	T.eq(ends[1].why, "clear")
	T.near(ends[1].secs, 7, 1e-9, "2771 to 2778: 3 s after the last cut reading at 2775")
end)

T.test("hg outnumbered hold: held reads say how long is left", function()
	local R = rules()
	local state = {}
	local cut, held, left = R.Step(state, true, 2773)
	T.eq(cut, true)
	T.eq(held, false, "the cut's own reading is not a hold")
	T.eq(left, 0)
	cut, held, left = R.Step(state, false, 2774)
	T.eq(cut, true)
	T.eq(held, true)
	T.near(left, 2, 1e-9)
	cut, held, left = R.Step(state, false, 2775.9)
	T.eq(cut, true)
	T.eq(held, true)
	T.near(left, 0.1, 1e-9)
	local ended
	cut, held, left, ended = R.Step(state, false, 2776)
	T.eq(cut, false, "HOLD seconds with no cut reading: the plain desire is back")
	T.eq(held, false)
	T.eq(left, 0)
	T.eq(ended.why, "clear")
	T.near(ended.secs, 3, 1e-9)
	cut, held, left, ended = R.Step(state, false, 2777)
	T.eq(cut, false)
	T.eq(ended, nil, "nothing to end twice")
end)

T.test("hg outnumbered hold: no cut, no hold; a new cut after an end starts again", function()
	local R = rules()
	local cuts, ends = replay(R, { { 100, false }, { 101, false }, { 102, false } })
	T.eq(cuts, "000")
	T.eq(#ends, 0)
	local state = {}
	R.Step(state, true, 100)
	R.Step(state, false, 103)
	T.eq(state.at, nil, "ended")
	R.Step(state, true, 110)
	T.eq(state.since, 110)
	local _, _, _, ended = R.Step(state, false, 113)
	T.near(ended.secs, 3, 1e-9)
end)

T.test("hg outnumbered hold: the last stand or an empty high ground ends it at once", function()
	local R = rules()
	local state = {}
	T.eq(R.End(state, "last-stand", 100), nil, "no cut on: nothing ends")
	R.Step(state, true, 100)
	R.Step(state, false, 101)
	local ended = R.End(state, "last-stand", 101.5)
	T.eq(ended.why, "last-stand")
	T.near(ended.secs, 1.5, 1e-9)
	local cut = R.Step(state, false, 102)
	T.eq(cut, false, "not held after the end")
	R.Step(state, true, 200)
	ended = R.End(state, "no-hg", 200)
	T.eq(ended.why, "no-hg")
	T.near(ended.secs, 0, 1e-9)
end)

T.test("hg outnumbered hold: a gap in the readings ends the cut where its hold ran out", function()
	local R = rules()
	-- The helper returns before the cut on some thinks (group-up, other-lane): the next reading can be much later.
	local state = {}
	R.Step(state, true, 100)
	local cut, _, _, ended = R.Step(state, false, 120)
	T.eq(cut, false)
	T.near(ended.secs, 3, 1e-9, "100 + HOLD, not 120")
end)

T.test("hg outnumbered hold: defend.lua reads the cut through the hold and logs it", function()
	local src = T.read("bots/lib/systems/defend.lua")
	T.ok(src:find("HgOutnumberedHold(bot, lane, fired, cutDesire", 1, true), "the cut goes through the hold")
	T.ok(src:find('bot._defendWhy = "hg-outnumbered"', 1, true), "the hold keeps the cut's why")
	T.ok(src:find("hg-outnumbered-hold lane=", 1, true), "the hold line")
	T.ok(src:find("hg-outnumbered-hold-end why=", 1, true), "the end line")
end)
