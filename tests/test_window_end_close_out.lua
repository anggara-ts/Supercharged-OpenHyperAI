-- The close-out for the walk home after a push window (#405 / #87, game 242 t=1759-1796): PushRules.WindowEndWithdraw
-- closeOut (why=strength-go), StrengthRules.CloseOutRead / CloseOutFresh, and the strength push's read of PR #558's
-- StrengthRules.CloseOut (stubbed here: #87 has no such rule on its own).
local T = ...

local function pair(a, b)
	return tostring(a) .. "/" .. tostring(b)
end

T.test("window-end withdraw: a won game's strength push keeps the bots in (game 242 t=1796)", function()
	T.stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	local R = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	-- t=1797 Keeper: `window-end-withdraw why=deep-base allies=3 enemyHalf=true since=0 end=respawn hp=1.00 alive=4/2
	-- respawnSoon=2 deep=1`.
	local s = {
		sinceEnd = 0,
		pushedIn = true,
		enemyHalf = true,
		alliesNear = 4,
		hp = 1.0,
		alliesAlive = 4,
		enemiesAlive = 2,
		respawnSoon = 2,
		respawnEnd = true,
		deepBase = true,
	}
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "no close-out: the walk home, as the game did")
	s.closeOut = true
	T.eq(pair(R.WindowEndWithdraw(s)), "false/strength-go", "close-out: no walk home")
	s.deepBase = false
	T.eq(pair(R.WindowEndWithdraw(s)), "false/allies", "not deep: the allies stay answers first, as before")
	s.alliesNear = 1
	T.eq(pair(R.WindowEndWithdraw(s)), "false/strength-go", "alone in their half: the close-out keeps it")
	s.hp = 0.3
	T.eq(pair(R.WindowEndWithdraw(s)), "true/enemy-half", "a hurt bot alone still walks")
	s.hp, s.alliesNear, s.deepBase, s.losing = 1.0, 4, true, true
	T.eq(pair(R.WindowEndWithdraw(s)), "true/deep-base", "a losing fight still walks home")
	s.losing = nil
	s.inFight, s.stronger, s.hp, s.alliesNear = true, true, 0.3, 1
	T.eq(pair(R.WindowEndWithdraw(s)), "true/low-alone", "the low-alone walk comes first")
	s = { sinceEnd = 30, pushedIn = true, enemyHalf = true, closeOut = true }
	T.eq(pair(R.WindowEndWithdraw(s)), "false/late", "the walk is over anyway")
end)

T.test("window-end latch: the close-out's stay applies at once, from a walk home too", function()
	T.stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	local R = require(GetScriptDirectory() .. "/lib/systems/push_rules")
	local function latch(prev, now, withdraw, why)
		local active, latchWhy, _, held = R.WindowEndLatch(prev, now, withdraw, why, false)
		return tostring(active) .. "/" .. tostring(latchWhy) .. "/" .. tostring(held)
	end
	-- The walk started on deep-base (t=1797), the strength window opened a tick later: it waits for the walk's first
	-- 3 s (2026-12-29 decision, Q3), then applies.
	T.eq(
		latch({ active = true, why = "deep-base", changedAt = 1797 }, 1799, false, "strength-go"),
		"true/deep-base/true",
		"deep-base, 2 s in"
	)
	T.eq(
		latch({ active = true, why = "deep-base", changedAt = 1797 }, 1800, false, "strength-go"),
		"false/strength-go/false",
		"deep-base, 3 s in"
	)
	-- From the soft enemy-half walk within the 6 s hold: not held past 3 s, strength-go is not a soft answer.
	T.eq(
		latch({ active = true, why = "enemy-half", changedAt = 1797 }, 1800, false, "strength-go"),
		"false/strength-go/false",
		"enemy-half"
	)
	-- And back to a walk when the close-out ends: at once as well.
	T.eq(
		latch({ active = false, why = "strength-go", changedAt = 1799 }, 1801, true, "enemy-half"),
		"true/enemy-half/false",
		"back"
	)
end)

T.test("close-out read: without PR #558's rule it is off; with it, its answer", function()
	T.stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
	local original = S.CloseOut
	S.CloseOut = nil
	T.eq(pair(S.CloseOutRead({})), "false/no-rule", "no rule: no close-out")
	S.CloseOut = function(i)
		if (i.nwLead or 0) >= 0.4 then
			return true, "lead"
		end
		return false, "no-waive"
	end
	T.eq(pair(S.CloseOutRead({ nwLead = 0.78 })), "true/lead", "game 242 t=1796: go on the lead")
	T.eq(pair(S.CloseOutRead({ nwLead = 0.33 })), "false/no-waive", "game 213 t=1723: no close-out")
	T.ok(S.CloseOutFresh({ go = true, at = 100 }, 100 + S.CLOSE_OUT_FRESH), "fresh")
	T.ok(not S.CloseOutFresh({ go = true, at = 100 }, 100 + S.CLOSE_OUT_FRESH + 0.1), "stale")
	T.ok(not S.CloseOutFresh({ go = false, at = 100 }, 100), "no go")
	T.ok(not S.CloseOutFresh(nil, 100), "no read")
	S.CloseOut = original
end)

T.test("strength push tick: the close-out is read, and given to push.lua only while a window runs", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	T.stub.time = 1796
	local Rules = require(GetScriptDirectory() .. "/lib/systems/strength_rules")
	local original = Rules.CloseOut
	Rules.CloseOut = function()
		return true, "lead"
	end
	local S = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local state = S.State()
	state.lastTick = -999
	local okTick, err = pcall(S._Tick, bot)
	T.ok(okTick, "tick: " .. tostring(err))
	T.ok(state.closeOut ~= nil and state.closeOut.go == true, "the tick stored the read")
	state.active = false
	T.eq(pair(S.CloseOutGo(GetTeam())), "false/nil", "no strength window: no close-out for the walk home")
	state.active = true
	T.eq(pair(S.CloseOutGo(GetTeam())), "true/lead", "a window runs: close-out")
	T.stub.time = 1796 + Rules.CLOSE_OUT_FRESH + 1
	T.eq(pair(S.CloseOutGo(GetTeam())), "false/nil", "a stale read: none")
	state.active = false
	Rules.CloseOut = original
end)
