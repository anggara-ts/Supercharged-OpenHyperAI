-- bots/lib/systems/techies_tazer_rules.lua (#376): Techies' Reactive Tazer on allies - who counts as fleeing, the mana
-- reserve, and one log line per cast decision. HP and mode numbers are game 122's `[SHy-TECHIES] tazer` lines; the
-- mana costs are Valve datafeed hero_id=105 (Tazer 60, Blast Off 100/125/150/175), not his mana in that game (the log
-- has no Techies mana at those casts).
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	return require(GetScriptDirectory() .. "/lib/systems/techies_tazer_rules")
end

T.test("techies tazer: ally flee needs low HP, not only a reason", function()
	local R = load()
	local function flee(over)
		local o = { hp = 1.0, retreating = false, beingHit = false, threats = 0 }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return R.AllyFleeWhy(o)
	end
	-- t=198: Death Prophet laning at full HP, two enemies near (one hitting her).
	T.eq(flee({ hp = 1.0, beingHit = true, threats = 1 }), nil, "t=198 flee-hit at 1.00")
	T.eq(flee({ hp = 1.0, beingHit = true, threats = 2 }), nil, "full HP even with two on her")
	-- t=346: Death Prophet flee-hit at 0.72.
	T.eq(flee({ hp = 0.72, beingHit = true, threats = 2 }), nil, "t=346 flee-hit at 0.72")
	-- t=1773 / t=2340: Viper in evasive maneuvers (mode 19) at 0.78 and 0.94, hit by a hero.
	T.eq(flee({ hp = 0.78, retreating = true, threats = 1 }), nil, "t=1773 evasive at 0.78")
	T.eq(flee({ hp = 0.94, retreating = true, threats = 1 }), nil, "t=2340 evasive at 0.94")
	-- t=1963: Death Prophet flee-hit at 0.68: only with two heroes on her.
	T.eq(flee({ hp = 0.68, beingHit = true, threats = 1 }), nil, "t=1963 0.68 with one hero")
	T.eq(flee({ hp = 0.68, beingHit = true, threats = 2 }), "flee-hit", "0.68 with two heroes")
	-- t=1294 Sniper 0.33, t=1933 Death Prophet 0.16: retreating and hit, low.
	T.eq(flee({ hp = 0.33, retreating = true, threats = 1 }), "flee-retreat", "t=1294 Sniper 0.33")
	T.eq(flee({ hp = 0.16, retreating = true, threats = 0 }), "flee-retreat", "t=1933 Death Prophet 0.16")
	T.eq(flee({ hp = 0.45, threats = 1 }), "flee-chased", "chased below half")
	T.eq(flee({ hp = 0.6, threats = 2 }), "flee-chased", "two chasers under 0.7")
	-- Low HP alone is not a reason.
	T.eq(flee({ hp = 0.2 }), nil, "low HP, nobody on her")
end)

T.test("techies tazer: ally casts keep Blast Off and his own Tazer", function()
	local R = load()
	T.eq(R.Reserve(60, 150), 210, "Tazer 60 + Blast Off level 3 150")
	T.eq(R.Reserve(60, 0), 60, "Blast Off not trained")
	local function gate(mana, blast, near)
		local ok, why, spare, reserve = R.AllyCastGate({
			mana = mana,
			tazerCost = 60,
			blastCost = blast,
			enemiesNearSelf = near or 0,
		})
		return tostring(ok) .. " " .. why .. " " .. spare .. " " .. reserve
	end
	-- Level 1 Blast Off (100): needs 60 + 100 + 60 = 220 mana.
	T.eq(gate(220, 100), "true ok 0 160", "exactly enough")
	T.eq(gate(219, 100), "false reserve -1 160", "one short")
	-- Level 4 Blast Off (175): 295 needed.
	T.eq(gate(250, 175), "false reserve -45 235", "short at level 4")
	T.eq(gate(600, 175), "true ok 305 235", "plenty")
	-- An enemy hero within 900 of Techies: he keeps it for himself, whatever his mana.
	T.eq(gate(600, 175, 1), "false enemy-near 305 235", "enemy near Techies")
end)

T.test("techies tazer: one log line per cast decision", function()
	local R = load()
	T.eq(R.OrderStep({ sameTarget = false, age = nil, resends = 0 }), "new", "first order")
	-- t=1294-1295: the Sniper order three times in one second.
	T.eq(R.OrderStep({ sameTarget = true, age = 0.4, resends = 0 }), "resend", "same target 0.4s later")
	T.eq(R.OrderStep({ sameTarget = true, age = 0.9, resends = 1 }), "resend", "same target 0.9s later")
	T.eq(R.OrderStep({ sameTarget = true, age = 1.2, resends = 4 }), "report", "fifth re-send is reported once")
	T.eq(R.OrderStep({ sameTarget = true, age = 1.5, resends = 5 }), "resend", "no second report")
	T.eq(R.OrderStep({ sameTarget = false, age = 0.4, resends = 2 }), "new", "another target is a new cast")
	T.eq(R.OrderStep({ sameTarget = true, age = 2.5, resends = 0 }), "new", "same target after the window")
end)
