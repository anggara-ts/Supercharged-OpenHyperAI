-- bots/lib/systems/invoker_escape_rules.lua: Invoker's Ghost Walk out of a lost fight and three Wex orbs while running
-- (PR #593; live game on test/next 1207f6c, 50:30: he left a lost duel with Terrorblade from 68% to 16% HP with no
-- Ghost Walk and his orbs on Exort).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_invoker" })
	return require(GetScriptDirectory() .. "/lib/systems/invoker_escape_rules")
end

-- Leaving a lost duel: running, Terrorblade hit him 150 away, Wex 7 / Quas 8 reads from the game file.
local function facts(extra)
	local s = {
		running = true,
		hp = 0.39,
		outnumbered = false,
		hitDist = 150,
		laning = false,
		selfSlow = 10,
		enemySlow = -55,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("invoker escape: leaving a lost duel casts Ghost Walk, also mid attack swing", function()
	local R = rules()
	local go, why = R.EscapeGhostWalk(facts())
	T.eq(go, true)
	T.eq(why, "running")
end)

T.test("invoker escape: hurt and outnumbered without a retreat casts it; not outnumbered does not", function()
	local R = rules()
	local go, why = R.EscapeGhostWalk(facts({ running = false, hp = 0.3, outnumbered = true }))
	T.eq(go, true)
	T.eq(why, "hurt")
	go, why = R.EscapeGhostWalk(facts({ running = false, hp = 0.3, outnumbered = false }))
	T.eq(go, false)
	T.eq(why, "not-running")
	go, why = R.EscapeGhostWalk(facts({ running = false, hp = 0.6, outnumbered = true }))
	T.eq(go, false)
	T.eq(why, "not-running")
end)

T.test("invoker escape: no hero hit within 1200, no Ghost Walk", function()
	local R = rules()
	-- facts() skips a nil value (pairs), so clear the hit by hand.
	local noHit = facts()
	noHit.hitDist = nil
	local go, why = R.EscapeGhostWalk(noHit)
	T.eq(go, false)
	T.eq(why, "no-hit")
	go, why = R.EscapeGhostWalk(facts({ hitDist = 1300 }))
	T.eq(go, false)
	T.eq(why, "no-hit")
end)

T.test("invoker escape: the laning guard keeps Ghost Walk for under 70% HP", function()
	local R = rules()
	local go, why = R.EscapeGhostWalk(facts({ laning = true, hp = 0.75 }))
	T.eq(go, false)
	T.eq(why, "laning")
	go = R.EscapeGhostWalk(facts({ laning = true, hp = 0.5 }))
	T.eq(go, true)
end)

T.test("invoker escape: the self slow skips only when it leaves him slower than a close chaser", function()
	local R = rules()
	-- Game-file levels: Wex 1 (-20) and Quas 1 (-20) tie, so with both orbs trained he is never slower.
	T.eq(R.GhostWalkLeavesSlower(-20, -20), false)
	T.eq(R.GhostWalkLeavesSlower(-15, -20), false)
	T.eq(R.GhostWalkLeavesSlower(10, -55), false)
	T.eq(R.GhostWalkLeavesSlower(nil, -20), false, "a missing read never blocks")
	-- An off read (self -20, chaser not slowed): skipped within 300, cast beyond it.
	T.eq(R.GhostWalkLeavesSlower(-20, 0), true)
	local go, why = R.EscapeGhostWalk(facts({ selfSlow = -20, enemySlow = 0, hitDist = 200 }))
	T.eq(go, false)
	T.eq(why, "self-slow")
	go = R.EscapeGhostWalk(facts({ selfSlow = -20, enemySlow = 0, hitDist = 600 }))
	T.eq(go, true)
end)

T.test("invoker escape: Wex orbs while running from a hero, not while an Invoke is in progress", function()
	local R = rules()
	local base = { running = true, threat = true, wexTrained = true, busy = false, nonWex = true }
	local own, go, why = R.EscapeWexOrbs(base)
	T.eq(own, true)
	T.eq(go, true)
	T.eq(why, "run")
	-- An ability order waiting: the escape still owns the orbs (no Quas / Exort swap) but pushes nothing.
	own, go, why = R.EscapeWexOrbs({ running = true, threat = true, wexTrained = true, busy = true, nonWex = true })
	T.eq(own, true)
	T.eq(go, false)
	T.eq(why, "busy")
	own, go, why = R.EscapeWexOrbs({ running = true, threat = true, wexTrained = true, busy = false, nonWex = false })
	T.eq(own, true)
	T.eq(go, false)
	T.eq(why, "all-wex")
	-- No enemy hero near: the usual orb choice (Quas when hurt) runs.
	own, go, why = R.EscapeWexOrbs({ running = true, threat = false, wexTrained = true, busy = false, nonWex = true })
	T.eq(own, false)
	T.eq(go, false)
	T.eq(why, "no-threat")
	own = R.EscapeWexOrbs({ running = false, threat = true, wexTrained = true, busy = false, nonWex = true })
	T.eq(own, false)
	own = R.EscapeWexOrbs({ running = true, threat = true, wexTrained = false, busy = false, nonWex = true })
	T.eq(own, false)
end)
