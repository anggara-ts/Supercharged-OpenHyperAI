-- bots/lib/systems/defend_lane_rules.lua DefendTpReach: a held bot notes itself for a group defend TP only when the
-- defend TP rule would teleport it (#303, game 212). Kept out of test_defend_lane_rules.lua (another PR adds there).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/defend_lane_rules")
end

-- A bot the TP rule teleports: far from the lane path and from the tower, nothing near it.
local function far(over)
	local s = {
		enemyTowers = 0,
		enemiesNear = 0,
		laneDist = 7000,
		laneAmount = 0.5,
		frontAmount = 0.5,
		spotDist = 9000,
		atFountainLate = false,
	}
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	return s
end

T.test("tp reach: the TP rule's own numbers", function()
	local R = rules()
	T.eq(R.TP_REACH_SPOT, 5000, "tpDistance 5500 - 500")
	T.eq(R.TP_REACH_LANE, 5500, "tpDistance")
	T.eq(R.TP_REACH_FRONT_SHARE, 0.2, "a fifth of the lane front amount")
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

-- Game 212 t=2916: Dire's four were released 10700-12000 from their mid T3 rim while pushing the Radiant bottom T2, with
-- Radiant heroes about; none printed a defend-tp-try.
T.test("tp reach: near the lane path, an enemy hero or an enemy tower near: not noted (game 212 t=2916)", function()
	local R = rules()
	T.eq(R.DefendTpReach(far({ laneDist = 5200, laneAmount = 0.5, frontAmount = 0.8 })), "near-lane")
	-- Behind a fifth of the lane front: the rule picks a TP spot even near the lane.
	T.eq(R.DefendTpReach(far({ laneDist = 5200, laneAmount = 0.1, frontAmount = 0.8 })), nil)
	T.eq(R.DefendTpReach(far({ laneDist = 5501 })), nil, "past the lane distance")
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
