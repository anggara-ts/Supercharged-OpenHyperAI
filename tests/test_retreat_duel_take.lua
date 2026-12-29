-- bots/lib/systems/retreat_rules.lua: RetreatRules.DuelTakeEndsHold, the duel read that ends the outnumbered leave
-- hold (PR #330, game 241 33:31). Its own file so it does not share an edit spot with other PRs in test_retreat_rules.lua.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/retreat_rules")
end

T.test("hard retreat: a clear duel take ends the leave hold (game 241, 33:31)", function()
	local R = rules()
	local function take(over)
		local d = { take = true, age = 0.2, toKill = 1.8, toDie = 4.3, inReach = true }
		for k, v in pairs(over or {}) do
			d[k] = v
		end
		return d
	end
	T.eq(R.DuelTakeEndsHold(take(), 1, 1), true, "Bloodseeker on Keeper: toKill 1.8, toDie 4.3, alone in sight")
	T.eq(R.DuelTakeEndsHold(nil, 1, 1), false, "no duel read")
	T.eq(R.DuelTakeEndsHold(take(), nil, 1), false, "no visible count")
	T.eq(R.DuelTakeEndsHold(take(), 2, 1), false, "more enemies in sight than ours")
	T.eq(R.DuelTakeEndsHold(take({ age = 1.5 }), 1, 1), false, "an old read")
	T.eq(R.DuelTakeEndsHold(take({ inReach = false }), 1, 1), false, "the target out of reach")
	T.eq(R.DuelTakeEndsHold(take({ toKill = 3.0, toDie = 9 }), 1, 1), false, "a slow kill")
	T.eq(R.DuelTakeEndsHold(take({ toKill = 2.0, toDie = 3.5 }), 1, 1), false, "we would not last twice the kill")
	T.eq(R.DuelTakeEndsHold(take({ take = false }), 1, 1), false, "not a take")
end)
