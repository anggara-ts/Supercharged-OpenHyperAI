-- bots/lib/systems/push_rules.lua: the base close-out after a buyback (PushRules.CloseOutHolds and WindowEndWithdraw's
-- why=outnumber; #87 / #405, the maintainer's decision of 2026-12-24: "if only 1 buyback and still outnumbering then
-- continue. 4/5 enemy alive then we should get back"). Game 244 t=2866-2877 at Dire's T4.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_puck" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(a, b)
	return tostring(a) .. "/" .. tostring(b)
end

T.test("base close-out: 3 or fewer of theirs alive and more of ours, a barracks down: stay", function()
	local R = rules()
	T.eq(pair(R.CloseOutHolds({ raxDown = 1, ours = 5, theirs = 3 })), "true/outnumber", "5 against 3")
	T.eq(pair(R.CloseOutHolds({ raxDown = 1, ours = 5, theirs = 2 })), "true/outnumber", "5 against 2")
	T.eq(pair(R.CloseOutHolds({ raxDown = 1, ours = 5, theirs = 4 })), "false/their-alive", "4 of theirs: back")
	T.eq(pair(R.CloseOutHolds({ raxDown = 2, ours = 5, theirs = 5 })), "false/their-alive", "5 of theirs: back")
	T.eq(pair(R.CloseOutHolds({ raxDown = 1, ours = 3, theirs = 3 })), "false/not-more", "3 against 3: back")
	T.eq(pair(R.CloseOutHolds({ raxDown = 1, ours = 2, theirs = 3 })), "false/not-more", "fewer of ours: back")
	T.eq(pair(R.CloseOutHolds({ raxDown = 0, ours = 5, theirs = 1 })), "false/no-rax", "no barracks down: as before")
	T.eq(pair(R.CloseOutHolds({ raxDown = 1, ours = 5 })), "false/no-read", "theirs not read")
	-- The maintainer, 2026-12-26: "when all tower down, 5v4 is okay".
	local function towers(ours, theirs, up)
		return pair(R.CloseOutHolds({ raxDown = 2, ours = ours, theirs = theirs, towersUp = up }))
	end
	T.eq(towers(5, 4, 0), "true/towers-down", "5 against 4, no tower left")
	T.eq(towers(5, 4, 1), "false/their-alive", "a tier 4 stands: back")
	T.eq(towers(4, 4, 0), "false/not-more", "4 against 4: back")
	T.eq(towers(5, 5, 0), "false/not-more", "5 against 5: back")
	T.eq(towers(5, 3, 0), "true/outnumber", "3 of theirs: as before")
	T.eq(pair(R.CloseOutHolds(nil)), "false/no-rax", "no input")
end)

T.test("window end: the base close-out keeps the push in their base (game 244 t=2877)", function()
	local R = rules()
	-- t=2866 Dire's mid ranged barracks fell; t=2876 Earthshaker bought back and the dead2 window ended
	-- (`advantage-end why=respawn dead=1`); t=2877 Puck: `window-end-withdraw why=deep-base allies=4 enemyHalf=true
	-- dist=899 since=0 end=respawn hp=0.91 alive=5/3 respawnSoon=0 deep=1`.
	local s = {
		windowOn = false,
		sinceEnd = 0,
		pushedIn = true,
		enemyHalf = true,
		towerNear = true,
		alliesNear = 5,
		hp = 0.91,
		alliesAlive = 5,
		enemiesAlive = 3,
		respawnSoon = 0,
		respawnEnd = true,
		deepBase = true,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "no barracks read: the walk home, as the game did")
	s.enemyBase, s.raxDown = true, 1
	T.eq(pair(R.WindowEndWithdraw(s)), "false/outnumber", "alive=5/3, a barracks down: stay")
	-- The same second the others read alive=5/4 (Earthshaker back, Keeper dead with no buyback): 4 of 5 alive.
	s.enemiesAlive = 4
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "alive=5/4: back, the maintainer's 4/5 line")
	s.towersUp = 0
	T.eq(pair(R.WindowEndWithdraw(s)), "false/outnumber", "alive=5/4 and no tower left: stay")
	s.towersUp = 1
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "a tower stands: back")
	-- An enemy back within 10 s counts (game 215 t=4950: 5 against 1+3 back in 2-5 s, died in their base).
	s.enemiesAlive, s.respawnSoon = 3, 1
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "3 alive and one back in 10 s: 4, back")
	s.respawnSoon, s.alliesAlive = 0, 3
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "3 against 3: back")
	s.alliesAlive = 5
	s.losing = true
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "a losing fight still walks home")
	s.losing = nil
	s.alliesNear, s.hp = 1, 0.3
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "a hurt bot alone still walks home")
	s.alliesNear, s.hp = 1, 0.9
	T.eq(pair(R.WindowEndWithdraw(s)), "false/outnumber", "alone but healthy, the team outnumbers: stays")
	s.enemyBase = false
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "not in their base: as before")
	-- Out of the deep radius in their half, ordinary end: the allies stay still answers first.
	s = {
		sinceEnd = 3,
		pushedIn = true,
		enemyHalf = true,
		alliesNear = 4,
		alliesAlive = 5,
		enemiesAlive = 2,
		enemyBase = true,
		raxDown = 1,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "not deep, allies near: the allies stay, as before")
	s.alliesNear = 1
	T.eq(pair(R.WindowEndWithdraw(s)), "false/outnumber", "alone in their base: the close-out")
	-- Not a soft answer: the walk home starts at once once 4 of theirs are alive.
	T.eq(
		pair(R.WindowEndLatch({ active = false, why = "outnumber", changedAt = 100 }, 101, true, "deep-base", false)),
		"true/deep-base",
		"the latch lets the walk start at once"
	)
end)

T.test("window end: a one-tick close-out read does not end the walk home (game 251 t=2965)", function()
	local R = rules()
	local walking = { active = true, why = "deep-base", changedAt = 2962 }
	local function settled(prev, now, withdraw, why, since)
		local a, w, at = R.CloseOutSettled(prev, now, withdraw, why, since)
		return string.format("%s/%s/%s", tostring(a), tostring(w), tostring(at))
	end
	T.eq(settled(walking, 2965, false, "outnumber"), "true/deep-base/2965", "theirs=3 for a moment: walks on")
	T.eq(settled(walking, 2966, true, "deep-base", 2965), "true/deep-base/nil", "theirs=4 again: the run ends")
	T.eq(settled(walking, 2966.5, false, "outnumber", 2965), "false/outnumber/2965", "held 1.5 s: stays")
	T.eq(settled(nil, 2962, false, "outnumber"), "false/outnumber/2962", "the first answer applies at once")
	T.eq(settled(walking, 2965, false, "window", 2964), "false/window/nil", "another stay applies at once")
end)

T.test("window end: push.lua reads the barracks and prints the stay line", function()
	local source = T.read("bots/lib/systems/push.lua")
	T.ok(string.find(source, "raxDown = raxDown,", 1, true) ~= nil, "the tick gives the rule the barracks count")
	T.ok(string.find(source, "towersUp = towersUp,", 1, true) ~= nil, "and the towers that stand")
	T.ok(string.find(source, "window-end-stay why=outnumber ours=%d theirs=%d rax=%d", 1, true) ~= nil, "the line")
	T.ok(string.find(source, "deep=%d theirs=%d rax=%d", 1, true) ~= nil, "the withdraw line ends in theirs= rax=")
	T.stub.reset({ hero = "npc_dota_hero_puck" })
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	-- The stub has no barracks units (GetBarracks gives nil): all six read as down.
	T.eq(Push.EnemyBarracksDown(), 6, "no barracks units: six down")
	-- Standing barracks count as standing in fog and while invulnerable (before their lane's tier 3 falls); a dead
	-- one and a missing one are down.
	local standing = {}
	for id = 0, 5 do
		local rax = T.stub.newUnit({ name = "npc_dota_badguys_range_rax_mid", team = TEAM_DIRE, hero = false })
		function rax:IsBuilding()
			return true
		end
		function rax:CanBeSeen()
			return id ~= 1
		end
		function rax:IsInvulnerable()
			return id == 2
		end
		standing[id] = rax
	end
	standing[3]._alive = false
	standing[4] = nil
	GetBarracks = function(_, id)
		return standing[id]
	end
	T.eq(Push.EnemyBarracksDown(), 2, "one dead and one missing: two down; the unseen and the invulnerable stand")
end)
