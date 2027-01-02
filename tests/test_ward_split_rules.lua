-- bots/lib/systems/ward_split_rules.lua (#376, maintainer decision 2026-12-24 on PR #396): a pos-4 bot leaves a paid
-- ward to pos 5 once it has bought more of it than pos 5. Games 237-242: Techies (pos 4) bought 11-21 Sentry Wards a
-- game against Io's (pos 5) 5-13, 350-500 gold of them before his Soul Ring.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	return require(GetScriptDirectory() .. "/lib/systems/ward_split_rules")
end

T.test("ward split: pos 4 buys while it has bought at most as many as pos 5, then skips", function()
	local R = rules()
	local skip, why = R.Skip(50, 0, 0, "alive")
	T.eq(skip, false, "none bought yet: buys")
	T.eq(why, "share")
	T.eq((R.Skip(50, 3, 3, "alive")), false, "even: buys, and ends one ahead")
	skip, why = R.Skip(50, 4, 3, "alive")
	T.eq(skip, true, "one ahead: skips")
	T.eq(why, "split")
	T.eq((R.Skip(50, 18, 5, "alive")), true, "game 242: Techies 18 sentries to Io's 5")
	T.eq((R.Skip(50, 3, 4, "alive")), false, "pos 5 ahead: buys")
end)

T.test("ward split: a ward that costs nothing (the Observer Ward in 7.42) is never skipped", function()
	local R = rules()
	local skip, why = R.Skip(0, 18, 5, "alive")
	T.eq(skip, false)
	T.eq(why, "free")
	T.eq((R.Skip(nil, 18, 5, "alive")), false, "no cost read")
end)

T.test("ward split: with no pos-5 bot alive the old rule applies", function()
	local R = rules()
	for _, state in ipairs({ "dead", "human", "none" }) do
		local skip, why = R.Skip(50, 9, 1, state)
		T.eq(skip, false, state)
		T.eq(why, "no-pos5", state)
	end
end)

T.test("ward split: a buy counts only when the order took gold", function()
	local R = rules()
	T.eq(R.Bought(140, 90), true, "a sentry: 50 gold")
	T.eq(R.Bought(140, 140), false, "a free ward or an order that failed")
	T.eq(R.Bought(nil, 90), false, "no gold read before")
end)
