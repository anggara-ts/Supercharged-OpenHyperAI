-- bots/lib/systems/defend_lane_rules.lua DefendTpReach / DefendTpFit: a held bot notes itself for a group defend TP
-- only when the defend TP rule would teleport it (#303, games 212 and 242). Kept out of test_defend_lane_rules.lua
-- (another PR adds there).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
end

-- A bot the TP rule can teleport: far from the tower, nothing near it.
local function far(over)
	local s = { enemyTowers = 0, enemiesNear = 0, spotDist = 9000, atFountainLate = false }
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	return s
end

T.test("tp reach: the TP rule's own numbers", function()
	local R = rules()
	T.eq(R.TP_REACH_SPOT, 5000, "tpDistance 5500 - 500")
	T.eq(R.TP_REACH_LANE, nil, "no lane path test: the forecast's TP sends a sent bot near the path")
	T.eq(R.TP_REACH_ENEMY_RADIUS, 1600)
	T.eq(R.TP_REACH_TOWER_RADIUS, 888)
end)

-- Game 212 t=727: Largo TP'd from ~12000 (tpscroll from=5950,-4032); Bloodseeker, 4862 from the top T1, was noted and
-- counted for the release but the TP rule needs more than 5000 (no defend-tp-try line), so he walked. t=2167-2177:
-- Techies, Largo, Puck and Primal Beast 4000-4800 from the mid T2, released twice, nobody TP'd.
T.test("tp reach: a bot 4000-5000 from the tower is not noted (game 212 t=727, t=2168)", function()
	local R = rules()
	T.eq(R.DefendTpReach(far({ spotDist = 12000 })), nil, "Largo from the bottom lane")
	T.eq(R.DefendTpReach(far({ spotDist = 4862 })), "near-spot", "Bloodseeker t=727")
	for _, dist in ipairs({ 4249, 4397, 4592, 4752 }) do
		T.eq(R.DefendTpReach(far({ spotDist = dist })), "near-spot", "t=2167 at " .. dist)
	end
	T.eq(R.DefendTpReach(far({ spotDist = 5001 })), nil, "just past the rule's reach")
	-- Level 13+ within 600 of the fountain: the rule's tpDistance is 600 more.
	T.eq(R.DefendTpReach(far({ spotDist = 5400, atFountainLate = true })), "near-spot")
	T.eq(R.DefendTpReach(far({ spotDist = 5601, atFountainLate = true })), nil)
end)

-- Game 212 t=2921: Radiant's five TP'd from ~3500,3000 to the bottom T2 (~10000 away, foes=0): still noted. Warlock
-- t=1802 from 6358,6062 to the bottom T2 at 6400,384 (5678, foes=0): noted.
T.test("tp reach: the bots that did TP stay noted; an enemy hero or tower near: not noted", function()
	local R = rules()
	T.eq(R.DefendTpReach(far({ spotDist = 10050 })), nil, "Radiant t=2921")
	T.eq(R.DefendTpReach(far({ spotDist = 5678 })), nil, "Warlock t=1802")
	T.eq(R.DefendTpReach(far({ enemiesNear = 1 })), "enemy-near")
	T.eq(R.DefendTpReach(far({ enemyTowers = 1, enemiesNear = 1 })), "enemy-tower", "the tower check comes first")
end)

T.test("defend.lua notes only a bot the TP rule would teleport and prints self=", function()
	local src = T.read("bots/lib/systems/defend.lua")
	T.ok(string.find(src, "DefendLaneRules.DefendTpReach({", 1, true) ~= nil, "the reach gate")
	T.ok(string.find(src, "local canGo, selfWhy = DefendTpCanGo(bot, lane, spot, now)", 1, true) ~= nil, "the note")
	local _, count = string.gsub(src, "self=%%s dist=%%d", "")
	T.eq(count, 2, "self= and dist= on the defend-tp hold and group lines")
end)

-- Game 242 (build b673f28) t=1496-1499: Techies (hp 0.34, retreat/0.57 at t=1495), Bloodseeker and Wisp (hp 0.63-0.67)
-- were noted for the top T1 while the base assignment had all five on the mid rim (t=1495-1496); only Bloodseeker TP'd.
T.test("tp group fit: base rim, retreat and low HP leave a bot out (game 242 t=1496-1499)", function()
	local R = rules()
	T.eq(R.TP_GROUP_MIN_HP, 0.75, "#328's TpHoldRules.DEFEND_LOW_HP: keep the two in step")
	T.eq(R.TP_GROUP_RETREAT_DESIRE, 0.5)
	T.eq(R.DefendTpFit({ hp = 1.0 }), nil, "a healthy bot on no rim")
	T.eq(R.DefendTpFit({ hp = 0.34, retreatDesire = 0.2 }), "low-hp", "Techies t=1496")
	T.eq(R.DefendTpFit({ hp = 0.65 }), "low-hp", "Wisp t=1499")
	T.eq(R.DefendTpFit({ hp = 0.75 }), nil, "at the line")
	T.eq(R.DefendTpFit({ hp = 0.9, retreatDesire = 0.57 }), "retreat", "retreat/0.57")
	T.eq(R.DefendTpFit({ hp = 0.9, retreatDesire = 0.49 }), nil, "under the retreat line")
	T.eq(R.DefendTpFit({ hp = 1.0, baseRim = 2 }), "base-assign", "Bloodseeker on the mid rim")
	T.eq(R.DefendTpFit({ hp = 1.0, baseRim = "base" }), "base-assign", "the Ancient rim")
	T.eq(R.DefendTpFit({ hp = 0.3, retreatDesire = 0.9, baseRim = 2 }), "base-assign", "the rim is named first")
end)

T.test("tp group fit: a group release keeps only the new reasons held", function()
	local R = rules()
	for _, why in ipairs({ "base-assign", "retreat", "low-hp", "away-from-base" }) do
		T.eq(R.TP_GROUP_KEEP_HELD[why], true, why)
	end
	for _, why in ipairs({ "ready", "busy", "recent", "no-tp", "enemy-tower", "enemy-near", "near-spot" }) do
		T.eq(R.TP_GROUP_KEEP_HELD[why], nil, why .. " is let go as before")
	end
	T.eq(R.TP_GROUP_MISS_AFTER, 2)
	T.eq(R.TP_GROUP_MISS_UNTIL, 6)
end)

-- The TP rule's lane test (item_tpscroll's defend branch): a defend TP spot only for a bot more than tpDistance from
-- the lane's path or before a fifth of our lane front. Game 242 t=1500: Techies walked up the top lane (2086 from our
-- Ancient, 5133 from the T1, on the line between them).
T.test("tp group miss: the lane test the miss line prints", function()
	local R = rules()
	T.eq(R.DefendTpOffPath(300, 0.12, 0.36, 5500), false, "on the lane past a fifth of the front")
	T.eq(R.DefendTpOffPath(300, 0.05, 0.36, 5500), true, "before a fifth of the front")
	T.eq(R.DefendTpOffPath(6000, 0.5, 0.36, 5500), true, "far from the lane's path")
	T.eq(R.DefendTpOffPath(5600, 0.5, 0.36, 6100), false, "level 13+ at the fountain: 600 more")
end)

T.test("defend.lua: the fit gates, the left-out hold and the miss line", function()
	local src = T.read("bots/lib/systems/defend.lua")
	T.ok(string.find(src, "DefendLaneRules.DefendTpFit({", 1, true) ~= nil, "the fit gate")
	T.ok(
		string.find(
			src,
			"DefendLaneRules.DefendTpBlock(now, nil, nil, lane, base.threat, botToAncient, spotToAncient)",
			1,
			true
		) ~= nil,
		"the away-from-base read"
	)
	T.ok(string.find(src, "DefendLaneRules.TP_GROUP_KEEP_HELD[selfWhy] == true", 1, true) ~= nil, "the left-out hold")
	local _, misses = string.gsub(src, "defend%-tp miss lane=", "")
	T.eq(misses, 1, "one miss line")
	T.ok(
		string.find(src, "and now - bot._defendTpGroupFrom <= DefendLaneRules.TP_GROUP_MISS_UNTIL", 1, true) ~= nil,
		"the miss line is also asked while the release reads there"
	)
	T.ok(string.find(src, "self=%s dist=%d release=%s", 1, true) ~= nil, "release= on the hold line")
end)
