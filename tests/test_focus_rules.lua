-- bots/lib/systems/focus_rules.lua (#228): the team's disable focus and the reasons to split from it.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_skeleton_king", time = 600 })
	return require(GetScriptDirectory() .. "/lib/systems/focus_rules")
end

T.test("focus: the most votes, at least two; a tie goes to the lower HP", function()
	local R = rules()
	T.eq(R.Pick({ { name = "lion", votes = 2, hp = 460 }, { name = "mars", votes = 1, hp = 300 } }), "lion")
	T.eq(R.Pick({ { name = "lion", votes = 1, hp = 460 } }), nil, "one attacker is no gank")
	T.eq(
		R.Pick({ { name = "lion", votes = 2, hp = 460 }, { name = "mars", votes = 2, hp = 840 } }),
		"lion",
		"tie: lower HP"
	)
	T.eq(R.Pick({}), nil)
end)

T.test("focus: split reasons, else follow", function()
	local R = rules()
	T.eq(select(2, R.Split({ aimedIsFocus = true })), "focus")
	T.eq(select(2, R.Split({ aimedChannel = true })), "channel")
	T.eq(select(2, R.Split({ aimedSave = true })), "save")
	T.eq(select(2, R.Split({ aimedCasting = true })), "casting")
	T.eq(select(2, R.Split({ focusImmune = true })), "immune")
	T.eq(select(2, R.Split({ focusDist = 900, castRange = 600 })), "range")
	T.eq(R.Split({ focusDist = 750, castRange = 600 }), "follow", "a step in is fine")
	T.eq(select(2, R.Split({ lockLeft = 2.0, killTime = 1.5 })), "locked")
	T.eq(R.Split({ lockLeft = 1.0, killTime = 4 }), "follow", "the lock ends before the kill: chain the next one")
	T.eq(select(2, R.Split({ point = true, focusHeld = false })), "aim")
	T.eq(R.Split({ point = true, focusHeld = true }), "follow")
	local decision, why = R.Split({})
	T.eq(decision, "follow")
	T.eq(why, "focus")
end)

T.test("focus: kill time from the team's burst", function()
	local R = rules()
	T.near(R.KillTime(460, 600, 3), 2.3, 0.001)
	T.eq(R.KillTime(460, 0, 3), nil)
	T.eq(R.KillTime(nil, 600, 3), nil)
end)
