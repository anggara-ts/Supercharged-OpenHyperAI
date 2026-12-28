-- bots/lib/systems/invoker_play_rules.lua: Invoker's Forged Spirits, the standby pair and the Ghost Walk hunt (PR #593,
-- round 2; maintainer, 2026-12-27, after game 271).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_invoker" })
	return require(GetScriptDirectory() .. "/lib/systems/invoker_play_rules")
end

T.test(
	"invoker spirits: a hurt spirit that is hit steps back, and comes back above half HP or after 2 s quiet",
	function()
		local R = rules()
		T.eq(R.SpiritBack({ hp = 0.3, hitAgo = 0.3, backing = false }), true)
		T.eq(R.SpiritBack({ hp = 0.3, hitAgo = nil, backing = false }), false, "never hit: no step back")
		T.eq(R.SpiritBack({ hp = 0.3, hitAgo = 1.5, backing = false }), false, "not hit now")
		T.eq(R.SpiritBack({ hp = 0.4, hitAgo = 0.3, backing = false }), false, "over 35%")
		-- Already stepping back: holds under 50% while still hit within 2 s.
		T.eq(R.SpiritBack({ hp = 0.45, hitAgo = 1.5, backing = true }), true)
		T.eq(R.SpiritBack({ hp = 0.55, hitAgo = 0.2, backing = true }), false, "over 50%")
		T.eq(R.SpiritBack({ hp = 0.3, hitAgo = 2.1, backing = true }), false, "quiet for 2 s")
	end
)

T.test("invoker spirits: hero target first, then a creep, then a tanked tower, else stay near Invoker", function()
	local R = rules()
	T.eq(R.SpiritAct({ back = true, hero = true, creep = true }), "back")
	T.eq(R.SpiritAct({ hero = true, creep = true, tower = true }), "hero")
	T.eq(R.SpiritAct({ creep = true, tower = true }), "creep")
	T.eq(R.SpiritAct({ tower = true, far = true }), "tower")
	T.eq(R.SpiritAct({ far = true }), "follow")
	T.eq(R.SpiritAct({}), "stay")
end)

T.test("invoker standby: Cold Snap + Forge Spirit early (Quas-Exort), Meteor pairs once Exort is 4", function()
	local R = rules()
	T.eq(table.concat(R.StandbyPair(2, 0, 2), "+"), "ColdSnap+ForgeSpirit", "QE build, level 4")
	T.eq(table.concat(R.StandbyPair(2, 1, 3), "+"), "ColdSnap+ForgeSpirit", "Wex not caught up")
	T.eq(table.concat(R.StandbyPair(3, 2, 4), "+"), "ColdSnap+ChaosMeteor", "Meteor learnable, Wex under 4")
	T.eq(table.concat(R.StandbyPair(4, 4, 6), "+"), "Tornado+ChaosMeteor")
	T.eq(table.concat(R.StandbyPair(2, 3, 0), "+"), "ColdSnap+Tornado", "QW build, no Exort")
	T.eq(table.concat(R.StandbyPair(3, 4, 1), "+"), "ColdSnap+Alacrity", "QW build, Exort trained behind Wex")
	T.eq(table.concat(R.StandbyPair(1, 0, 0), "+"), "ColdSnap")
	T.eq(#R.StandbyPair(0, 1, 0), 0)
end)

T.test("invoker standby: invokes the missing spell, keeps a held pair and a fresh slot-4 spell", function()
	local R = rules()
	local pair = { "ColdSnap", "ForgeSpirit" }
	T.eq((R.StandbyNext({ pair = pair, slot3 = "ForgeSpirit", slot4 = "ColdSnap", slot4Key = "ColdSnap" })), nil)
	local _, why = R.StandbyNext({ pair = pair, slot3 = "ColdSnap", slot4 = "ForgeSpirit", slot4Key = "ForgeSpirit" })
	T.eq(why, "held")
	local key
	key, why = R.StandbyNext({ pair = pair, slot3 = nil, slot4 = nil })
	T.eq(key, "ColdSnap")
	T.eq(why, "missing")
	key = R.StandbyNext({ pair = pair, slot3 = "ColdSnap", slot4 = "Sunstrike", slot4Key = "Sunstrike" })
	T.eq(key, "ForgeSpirit")
	-- A Sunstrike invoked 3 s ago sits on slot 4: the next Invoke would drop it, so wait.
	key, why = R.StandbyNext({
		pair = pair,
		slot3 = "ColdSnap",
		slot4 = "Sunstrike",
		slot4Key = "Sunstrike",
		slot4Recent = true,
	})
	T.eq(key, nil)
	T.eq(why, "keep-recent")
end)

T.test("invoker standby: a held pair spell on slot 4 is invoked again first (swap), then the missing one", function()
	local R = rules()
	local pair = { "Tornado", "ChaosMeteor" }
	-- Game 276, 42:52: Forge Spirit on slot 3, Chaos Meteor on slot 4; invoking Tornado would drop the Meteor.
	local key, why = R.StandbyNext({
		pair = pair,
		slot3 = "ForgeSpirit",
		slot4 = "ChaosMeteor",
		slot4Key = "ChaosMeteor",
	})
	T.eq(key, "ChaosMeteor")
	T.eq(why, "swap")
	-- A recent Meteor on slot 4 does not stop the swap: the swap drops nothing.
	key, why = R.StandbyNext({
		pair = pair,
		slot3 = "ForgeSpirit",
		slot4 = "ChaosMeteor",
		slot4Key = "ChaosMeteor",
		slot4Recent = true,
	})
	T.eq(key, "ChaosMeteor")
	T.eq(why, "swap")
	-- After the swap: Meteor on slot 3, Forge Spirit on slot 4 -> the missing Tornado.
	key, why = R.StandbyNext({
		pair = pair,
		slot3 = "ChaosMeteor",
		slot4 = "ForgeSpirit",
		slot4Key = "ForgeSpirit",
		slot3Recent = true,
	})
	T.eq(key, "Tornado")
	T.eq(why, "missing")
	-- A recent spell on slot 3 would be dropped by the follow-up Invoke: wait.
	key, why = R.StandbyNext({
		pair = pair,
		slot3 = "Sunstrike",
		slot4 = "ChaosMeteor",
		slot4Key = "ChaosMeteor",
		slot3Recent = true,
	})
	T.eq(key, nil)
	T.eq(why, "keep-recent")
	-- Both held, either order: nothing to do.
	key, why = R.StandbyNext({ pair = pair, slot3 = "ChaosMeteor", slot4 = "Tornado", slot4Key = "Tornado" })
	T.eq(key, nil)
	T.eq(why, "held")
end)

T.test(
	"invoker standby swap: one episode per swap; a cut swap is retried, the hold lasts until the pair lands",
	function()
		local R = rules()
		-- Game 284 t=286-290: the Cold Snap swap did not show; each 1 s retry is the same episode, not a new swap.
		local ep, act = R.StandbySwapOrder(nil, "ColdSnap", 286)
		T.eq(act, "new")
		T.eq(ep.tries, 1)
		T.eq(R.StandbySwapStep(ep, 286.2, "Tornado", "ColdSnap", false), nil)
		T.ok(R.StandbySwapHolds(ep, 286.2))
		local same
		same, act = R.StandbySwapOrder(ep, "ColdSnap", 287)
		T.eq(act, "retry")
		T.ok(same == ep)
		T.eq(ep.tries, 2)
		same, act = R.StandbySwapOrder(ep, "ColdSnap", 288)
		T.eq(act, "retry")
		T.eq(ep.tries, 3)
		-- It shows on slot 3: one moved line, and the hold stays (the missing Alacrity is not on the slots yet).
		T.eq(R.StandbySwapStep(ep, 288.3, "ColdSnap", "Tornado", false), "moved")
		T.eq(R.StandbySwapStep(ep, 288.5, "ColdSnap", "Tornado", false), nil)
		-- Game 284 t=277: the missing spell was ordered but did not land, Cold Snap on cooldown on slot 3, Tornado
		-- castable on slot 4. The hold still stands, so the older slot swap does not move Tornado back.
		T.ok(R.StandbySwapHolds(ep, 290))
		-- The missing spell lands: both pair spells on the slots, the hold ends.
		T.eq(R.StandbySwapStep(ep, 291, "Alacrity", "ColdSnap", true), "release")
		T.ok(not R.StandbySwapHolds(ep, 291))
		T.eq(R.StandbySwapStep(ep, 291.5, "Alacrity", "ColdSnap", true), nil)
		-- A later swap of the same spell (it went back to slot 4) is a new episode.
		local again
		again, act = R.StandbySwapOrder(ep, "ColdSnap", 295)
		T.eq(act, "new")
		T.ok(again ~= ep)
	end
)

T.test("invoker standby swap: given up after the landing cap, then no new swap of it until the hold passes", function()
	local R = rules()
	local ep = R.StandbySwapOrder(nil, "Tornado", 100)
	T.eq(R.StandbySwapStep(ep, 100 + R.STANDBY_SWAP_LAND - 0.1, "Sunstrike", "Tornado", false), nil)
	T.eq(R.StandbySwapStep(ep, 100 + R.STANDBY_SWAP_LAND + 0.1, "Sunstrike", "Tornado", false), "cap")
	T.eq(ep.why, "cap")
	-- The older slot swap may run again.
	T.ok(not R.StandbySwapHolds(ep, 100 + R.STANDBY_SWAP_LAND + 0.2))
	local _, act = R.StandbySwapOrder(ep, "Tornado", 100 + R.STANDBY_SWAP_LAND + 1)
	T.eq(act, "wait")
	-- Another spell is a new swap at once.
	_, act = R.StandbySwapOrder(ep, "ChaosMeteor", 100 + R.STANDBY_SWAP_LAND + 1)
	T.eq(act, "new")
	_, act = R.StandbySwapOrder(ep, "Tornado", 100 + R.STANDBY_SWAP_HOLD + 0.1)
	T.eq(act, "new")
	-- The cap is longer than the difficulty skip hold (1.0 s) plus the standby's 1 s think, and below the hold.
	T.ok(R.STANDBY_SWAP_LAND > 2)
	T.ok(R.STANDBY_SWAP_LAND < R.STANDBY_SWAP_HOLD)
	-- A landed swap whose spell then left both slots (a fight invoke) ends the hold; so does the hold cap.
	local landed = R.StandbySwapOrder(nil, "ColdSnap", 200)
	T.eq(R.StandbySwapStep(landed, 200.3, "ColdSnap", "Tornado", false), "moved")
	T.eq(R.StandbySwapStep(landed, 201, "EMP", "Tornado", false), "release")
	local held = R.StandbySwapOrder(nil, "ColdSnap", 300)
	T.eq(R.StandbySwapStep(held, 300.3, "ColdSnap", "Tornado", false), "moved")
	T.eq(R.StandbySwapStep(held, 300 + R.STANDBY_SWAP_HOLD + 0.1, "ColdSnap", "Tornado", false), "release")
end)

T.test("invoker standby swap: game 284's slow landing (six orders, t=286 to 292) lands, no give-up", function()
	local R = rules()
	-- The tick runs every frame before the standby's 1 s order, so step first, then order, as in the hero file.
	local ep = R.StandbySwapOrder(nil, "ColdSnap", 286)
	for t = 287, 291 do
		T.eq(R.StandbySwapStep(ep, t, "Tornado", "ColdSnap", false), nil, "no cap at t=" .. t)
		local act
		ep, act = R.StandbySwapOrder(ep, "ColdSnap", t)
		T.eq(act, "retry", "retry at t=" .. t)
	end
	T.eq(ep.tries, 6)
	T.eq(R.StandbySwapStep(ep, 292, "ColdSnap", "Tornado", false), "moved")
	-- Game 285: ordered at t=550, landed at t=554 on the fifth order.
	local ep285 = R.StandbySwapOrder(nil, "ColdSnap", 550)
	for t = 551, 553 do
		T.eq(R.StandbySwapStep(ep285, t + 0.97, "Tornado", "ColdSnap", false), nil)
		ep285 = R.StandbySwapOrder(ep285, "ColdSnap", t + 0.97)
	end
	T.eq(R.StandbySwapStep(ep285, 554.97, "ColdSnap", "Tornado", false), "moved")
end)

local function huntFacts(extra)
	local s = {
		now = 1800,
		targetAllies = 0,
		targetAtTower = false,
		selfSlow = 10,
		mana = 900,
		manaNeed = 175 + 100 + 75,
		dist = 2400,
		targetVision = 1800,
		speed = 420,
		duration = 50,
		gwReady = true,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("invoker hunt: Ghost Walk for a long walk to a lone hero out of his sight", function()
	local R = rules()
	local go, why = R.HuntStart(huntFacts())
	T.eq(go, true)
	T.eq(why, "go")
	local cases = {
		{ { now = 540 }, "early" },
		{ { targetAllies = 1 }, "allies" },
		{ { targetAtTower = true }, "tower" },
		-- Wex 4 reads -5 in the game file: slower than walking.
		{ { selfSlow = -5 }, "self-slow" },
		{ { mana = 300 }, "mana" },
		{ { dist = 1400, targetVision = 800 }, "near" },
		{ { dist = 1700 }, "seen" },
		-- (2400 - 450) / 30 = 65 s, longer than the 50 s of Ghost Walk.
		{ { dist = 2400, speed = 30 }, "too-far" },
		{ { gwReady = false }, "gw-not-ready" },
	}
	for _, case in ipairs(cases) do
		go, why = R.HuntStart(huntFacts(case[1]))
		T.eq(go, false, case[2])
		T.eq(why, case[2])
	end
	-- A read that is not a number never starts it.
	local noRead = huntFacts()
	noRead.selfSlow = nil
	go, why = R.HuntStart(noRead)
	T.eq(go, false)
	T.eq(why, "self-slow")
end)

T.test("invoker hunt: holds until 450 away, opens when the walk breaks, drops at his allies or a tower", function()
	local R = rules()
	local base = { dist = 1200, targetAllies = 0, targetAtTower = false, timeLeft = 40, speed = 420, invisible = true }
	local act, why = R.HuntKeep(base)
	T.eq(act, "hold")
	act, why = R.HuntKeep({ dist = 400, timeLeft = 40, speed = 420, invisible = true })
	T.eq(act, "open")
	T.eq(why, "near")
	act, why = R.HuntKeep({ dist = 1200, timeLeft = 40, speed = 420, invisible = false })
	T.eq(act, "open")
	T.eq(why, "broken")
	act, why = R.HuntKeep({ dist = 1200, targetAllies = 2, timeLeft = 40, speed = 420, invisible = true })
	T.eq(act, "drop")
	T.eq(why, "allies")
	act, why = R.HuntKeep({ dist = 1200, targetAtTower = true, timeLeft = 40, speed = 420, invisible = true })
	T.eq(why, "tower")
	act, why = R.HuntKeep({ dist = 3000, timeLeft = 5, speed = 420, invisible = true })
	T.eq(act, "drop")
	T.eq(why, "too-far")
end)

-- #592 round 3: Cold Snap in lane. Quas 2 values from the game file (npc_dota_hero_invoker.txt 2026-12-11): duration 3.4,
-- freeze_cooldown 0.77; Invoker attack range 600, attack point 0.4 at about 1.2 attack speed, projectile 900.
local function snap(extra)
	local s = {
		duration = 3.4,
		freezeCd = 0.77,
		dist = 450,
		attackRange = 600,
		windUp = 0.33,
		interval = 1.45,
		projectile = 900,
		targetSpeed = 300,
		ownSpeed = 300,
		chase = true,
		spirits = {},
		spiritRange = 360,
		spiritMove = 320,
		spiritRate = 1.35,
		spiritPoint = 0.2,
		allies = 0,
		creeps = 0,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("invoker snap: the t=141 cast from about 950 counts one freeze only", function()
	local R = rules()
	local procs, own = R.SnapHits(snap({ dist = 950 }))
	T.eq(own, 0)
	T.eq(procs, 1)
	local go, why = R.SnapCast({ procs = procs, kills = false, mana = 400, cost = 100, reserve = 175 })
	T.eq(go, false)
	T.eq(why, "no-followup")
end)

T.test("invoker snap: two own hits in range make three freezes; a walking target past range gives one hit", function()
	local R = rules()
	local procs, own = R.SnapHits(snap())
	T.eq(own, 2, "hits at 0.33 and 1.78 s; the second after 0.98 s of drift at 120 a second: 450 + 118 <= 600")
	T.eq(procs, 3)
	-- No chase: the target walks off at its full speed after the held 0.8 s, the second hit is out of range.
	procs, own = R.SnapHits(snap({ chase = false }))
	T.eq(own, 1)
	T.eq(procs, 2)
	-- Facing him or mid swing: no drift.
	procs, own = R.SnapHits(snap({ chase = false, noDrift = true }))
	T.eq(own, 2)
	T.eq(procs, 3)
end)

T.test("invoker snap: Forged Spirits, allies and melee creeps add hits; the freeze cooldown caps the count", function()
	local R = rules()
	-- Out of his own range, two spirits 400 from the target (walk 40 / 320 s): 1 + floor((3.4 - 0.125 - 0.2) / 1.35) = 3
	-- hits each.
	local procs, own, spiritHits = R.SnapHits(snap({ dist = 900, spirits = { 400, 400 } }))
	T.eq(own, 0)
	T.eq(spiritHits, 6)
	T.eq(procs, 1 + math.floor(3.4 / 0.77), "capped at duration / freeze_cooldown")
	-- A spirit 800 away needs 1.4 s to walk: not counted.
	procs, own, spiritHits = R.SnapHits(snap({ dist = 900, spirits = { 800 } }))
	T.eq(spiritHits, 0)
	T.eq(procs, 1)
	local _, _, _, allyHits, creepHits = R.SnapHits(snap({ dist = 900, allies = 1, creeps = 2 }))
	T.eq(allyHits, 2)
	T.eq(creepHits, 6)
	-- An Urn on him ticks once a second: floor(3.4) = 3 hits.
	local _, _, _, _, dotHits = R.SnapHits(snap({ dist = 900, dots = 1 }))
	T.eq(dotHits, 3)
end)

T.test("invoker snap: the cast rule keeps mana, last hits and escapes; a kill goes", function()
	local R = rules()
	T.eq(R.SnapReserve(true, 175, 100), 175)
	T.eq(R.SnapReserve(false, 175, 100), 100)
	local base = { procs = 3, kills = false, mana = 400, cost = 100, reserve = 175 }
	local function with(extra)
		local s = {}
		for key, value in pairs(base) do
			s[key] = value
		end
		for key, value in pairs(extra) do
			s[key] = value
		end
		return s
	end
	T.eq((R.SnapCast(base)), true)
	T.eq(select(2, R.SnapCast(base)), "lane")
	T.eq(select(2, R.SnapCast(with({ mana = 250 }))), "mana", "250 - 100 < 175")
	T.eq(select(2, R.SnapCast(with({ lastHitting = true }))), "lasthit")
	T.eq(select(2, R.SnapCast(with({ escape = true }))), "escape")
	T.eq(select(2, R.SnapCast(with({ towerBlocked = true }))), "tower")
	T.eq(select(2, R.SnapCast(with({ procs = 2 }))), "no-followup")
	-- A kill goes with fewer freezes and under the reserve, but not into a last hit or an escape.
	T.eq(select(2, R.SnapCast(with({ procs = 2, mana = 150, kills = true }))), "kill")
	T.eq(select(2, R.SnapCast(with({ kills = true, escape = true }))), "escape")
end)

-- PR #593 round 4 (maintainer, 2026-12-27): Spirit Vessel after Bloodthorn only against an enemy healer.
T.test("invoker vessel: the enemy healers in draft order, and how many enemy picks were known", function()
	local R = rules()
	local healers =
		{ npc_dota_hero_necrolyte = "necrolyte_death_pulse", npc_dota_hero_huskar = "huskar_berserkers_blood" }
	local found, known = R.VesselHealers({
		"npc_dota_hero_huskar",
		"npc_dota_hero_sven",
		"",
		"npc_dota_hero_necrolyte",
	}, healers)
	T.eq(table.concat(found, ","), "huskar,necrolyte")
	T.eq(known, 3, "an empty pick does not count")
	local none, knownNone = R.VesselHealers({ "npc_dota_hero_sven", "npc_dota_hero_axe" }, healers)
	T.eq(#none, 0)
	T.eq(knownNone, 2)
end)

T.test("invoker vessel: the Vessel goes right after the Bloodthorn, once, in a copy of the list", function()
	local R = rules()
	local list = { "item_power_treads", "item_orchid", "item_bloodthorn", "item_travel_boots" }
	local out, added = R.AddVessel(list)
	T.eq(added, true)
	T.eq(table.concat(out, ","), "item_power_treads,item_orchid,item_bloodthorn,item_spirit_vessel,item_travel_boots")
	T.eq(#list, 4, "the list itself is not changed")
	local again, addedAgain = R.AddVessel(out)
	T.eq(addedAgain, false, "a list with a Vessel gets no second one")
	T.eq(#again, 5)
	local _, noBloodthorn = R.AddVessel({ "item_boots", "item_blink" })
	T.eq(noBloodthorn, false, "no Bloodthorn: no Vessel")
end)

T.test("invoker vessel: a healer target or a Cold Snapped one keeps it, else a healer in range comes first", function()
	local R = rules()
	T.eq(table.concat({ R.VesselTarget({ healer = true, snapped = false, healers = 1 }) }, ","), "target,healer-target")
	T.eq(table.concat({ R.VesselTarget({ healer = false, snapped = true, healers = 1 }) }, ","), "target,cold-snap")
	T.eq(table.concat({ R.VesselTarget({ healer = false, snapped = false, healers = 2 }) }, ","), "healer,healer")
	T.eq(table.concat({ R.VesselTarget({ healer = false, snapped = false, healers = 0 }) }, ","), "target,target")
end)

-- Game 276 fix: the freeze counter read modifier_invoker_cold_snap_freeze, a name the game never shows (all 71 snap end
-- lines of games 240-276 said freezes=0). The freeze reads as modifier_stunned while modifier_invoker_cold_snap is on.
T.test("invoker snap: a freeze is a stun while the Cold Snap is on, counted once per rising edge", function()
	local R = rules()
	T.eq(R.SNAP_FREEZE_MODIFIER, "modifier_stunned")
	-- The cast's freeze, the 0.4 s it lasts, the gap to the next hit, the hit's freeze, the snap's end.
	local thinks = {
		{ true, true },
		{ true, true },
		{ true, false },
		{ true, true },
		{ false, false },
		{ false, true }, -- a stun after the snap ended: not a freeze
	}
	local frozen, freezes = false, 0
	for _, think in ipairs(thinks) do
		local started
		frozen, started = R.SnapFreezeEdge(frozen, think[1], think[2])
		if started then
			freezes = freezes + 1
		end
	end
	T.eq(freezes, 2)
	T.eq(frozen, false)
	T.eq(select(2, R.SnapFreezeEdge(nil, true, true)), true, "the first think has no last answer yet")
	T.ok(
		not T.read("bots/heroes/hero_invoker.lua"):find("modifier_invoker_cold_snap_freeze", 1, true),
		"no read of the missing freeze modifier"
	)
end)

-- Live game 314 fix: a t=1000 Cold Snap on Primal Beast (Quas 4: duration 4.2) was read again only at his t=1035
-- respawn (he died at t=1005): `snap act=end ... dur=34.6 ... why=gone`.
T.test("invoker snap: the tracker ends at the debuff's end, and dur= never runs past the Cold Snap", function()
	local R = rules()
	local base = { at = 1000, duration = 4.2, alive = true, seen = true, has = true }
	local function endAt(over)
		local s = {}
		for k, v in pairs(base) do
			s[k] = v
		end
		for k, v in pairs(over) do
			s[k] = v
		end
		return R.SnapEnd(s)
	end
	T.eq(endAt({ now = 1002, lastTick = 1001.97 }), nil, "on, inside its duration")
	T.eq(endAt({ now = 1002, lastTick = 1001.97, has = false }), "ended")
	T.eq(endAt({ now = 1004.6, lastTick = 1004.57 }), "timeout", "past duration + slack: the read is not this snap")
	-- The debuff landed 1 s after the order (a walk into range and the cast point): its time runs from there.
	T.eq(endAt({ now = 1004.6, lastTick = 1004.57, seenAt = 1001 }), nil, "still on, 3.6 s after it landed")
	T.eq(endAt({ now = 1005.6, lastTick = 1005.57, seenAt = 1001 }), "timeout")
	T.eq(endAt({ now = 1035, lastTick = 1004.9, seenAt = 1001, alive = false }), "think-gap")
	T.eq(endAt({ now = 1035, lastTick = 1004.9, alive = false }), "think-gap", "his respawn, the target in the fog")
	T.eq(endAt({ now = 1035, lastTick = 1004.9, has = false }), "think-gap")
	T.eq(endAt({ now = 1002.5, lastTick = 1001.2 }), nil, "a gap inside the duration keeps the tracker")
	T.eq(endAt({ now = 1002.5, lastTick = 1001.2, alive = false }), "gone")
	T.eq(endAt({ now = 1001.6, lastTick = 1001.57, seen = false, has = false }), "no-debuff")
	-- dur=: the last think the debuff read on, never past the duration.
	T.near(R.SnapDuration(1000, 1004.1, 4.2), 4.1, 1e-6)
	T.near(R.SnapDuration(1000, 1034.9, 4.2), 4.2, 1e-6, "capped")
	T.eq(R.SnapDuration(1000, nil, 4.2), 0, "never read on")
	T.ok(R.SnapInWindow(1004.4, 1000, 4.2))
	T.ok(not R.SnapInWindow(1004.6, 1000, 4.2))
	T.near(R.SnapDuration(1001, 1005.1, 4.2), 4.1, 1e-6, "from the debuff's first read")
	-- A 0.4 s freeze is one freeze; a 1.5 s stun inside the snap is another hero's.
	T.ok(not R.SnapLongStun(1001, 1001.4, 0.4))
	T.ok(R.SnapLongStun(1001, 1002.5, 0.4))
	T.ok(
		T.read("bots/heroes/hero_invoker.lua")
			:find("PlayRules.SnapDuration(track.seenAt or track.at, track.lastHasAt", 1, true) ~= nil,
		"the end line's dur= comes from the rule, not from the end think's time"
	)
end)

T.test("invoker idle orbs: Wex while it is the higher orb, else Exort; Quas or Wex under 60% HP", function()
	local R = rules()
	-- Holding three Wex with Wex the higher orb: nothing to press (the old chain pressed Exort, then Wex, every second).
	T.eq(R.IdleOrb({ hp = 1, q = 1, w = 3, e = 2, wex = true }), nil)
	T.eq(R.IdleOrb({ hp = 1, q = 1, w = 3, e = 2, exort = true }), "wex")
	T.eq(R.IdleOrb({ hp = 1, q = 1, w = 1, e = 3, quas = true, wex = true }), "exort")
	T.eq(R.IdleOrb({ hp = 1, q = 1, w = 1, e = 3, exort = true }), nil, "three Exort already")
	T.eq(R.IdleOrb({ hp = 1, q = 2, w = 1, e = 0, quas = true }), "wex", "Exort unlearned")
	T.eq(R.IdleOrb({ hp = 1, q = 2, w = 0, e = 0, quas = true }), nil, "only Quas learned")
	-- Under 60%: Wex while retreating, else Quas; three Wex while retreating stays (the old chain pressed Quas next).
	T.eq(R.IdleOrb({ hp = 0.5, retreating = true, q = 2, w = 2, e = 2, wex = true }), nil)
	T.eq(R.IdleOrb({ hp = 0.5, retreating = true, q = 2, w = 2, e = 2, quas = true }), "wex")
	T.eq(R.IdleOrb({ hp = 0.5, q = 2, w = 2, e = 2, exort = true }), "quas")
	T.eq(R.IdleOrb({ hp = 0.5, retreating = true, q = 2, w = 0, e = 2, exort = true }), "quas", "Wex unlearned")
	-- An order still waiting (an Invoke pushed this think): no press in front of it.
	T.eq(select(2, R.IdleOrb({ hp = 1, q = 1, w = 1, e = 3, quas = true, pending = true })), "pending")
end)

T.test(
	"invoker idle orbs are pushed, never queued behind a move or an attack (#592: queue-cleared queued=3)",
	function()
		local source = T.read("bots/heroes/hero_invoker.lua")
		T.ok(not source:find("QueueElements", 1, true), "no queued orb helper")
		for _, orb in ipairs({ "quasAbility", "wexAbility", "exortAbility" }) do
			T.ok(not source:find("ActionQueue_UseAbility(" .. orb, 1, true), "no queued " .. orb .. " press")
		end
	end
)
