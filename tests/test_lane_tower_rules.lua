-- bots/lib/systems/lane_tower_rules.lua: laning next to an enemy tower and the aggro tricks' results (#71).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
end

T.test("tower reach: 700 from npc_units.txt plus both radii", function()
	local R = rules()
	-- Game 040: [SHy-PUSH] wait-outside-tower range=868 for a hero (700 + 168 of radii).
	T.eq(R.Reach(700, 144, 24), 868, "a hero")
	T.eq(R.Reach(nil, 144, 24), 868, "no range read: 700")
	T.eq(R.Reach(0, nil, nil), 700, "nothing read")
	T.ok(R.InZone(968, 868), "reach + 100 is still in the zone")
	T.ok(not R.InZone(969, 868), "past the margin")
end)

T.test("tower exit: game 071, Largo inside Dire's top T1 range", function()
	local R = rules()
	-- t=333: towerOnMe=false (the tower on our creeps, holders=6), hp 0.67, Phantom Assassin near.
	T.eq(R.ExitReason(false, true, 0.67, 150), "hp", "67% HP with the tower on a creep")
	-- t=347: hp 0.58.
	T.eq(R.ExitReason(false, true, 0.58, 400), "hp", "58% HP")
	T.eq(R.ExitReason(true, false, 0.95, 900), "tower-on-me", "the tower shoots the bot")
	T.eq(R.ExitReason(false, false, 0.95, 900), "tower-free", "the tower shoots nothing or a hero")
end)

T.test("tower exit: a healthy bot may stay while the tower shoots a creep and no hero reaches it", function()
	local R = rules()
	T.eq(R.ExitReason(false, true, 0.7, 201), nil, "70% HP, the nearest hero 201 past his range")
	T.eq(R.ExitReason(false, true, 0.9, 200), "hero-reach", "a hero within his range + 200")
	T.eq(R.ExitReason(false, true, 0.9, -50), "hero-reach", "a hero already in range")
	T.eq(R.ExitReason(true, false, 0.2, nil), nil, "no enemy hero near: the other laning rules decide")
end)

T.test("tower escape: retreat over evasive when hit in the zone under 60% HP", function()
	local R = rules()
	-- Game 071 t=347-353: Largo 0.58, evasive active, Phantom Assassin hitting him in the T1 range.
	T.eq(R.TowerEscape(true, false, true, 0.58, true), "start", "Largo")
	T.eq(R.TowerEscape(true, false, true, 0.58, false), nil, "not hit")
	T.eq(R.TowerEscape(true, false, true, 0.6, true), nil, "60% is not under 60%")
	T.eq(R.TowerEscape(true, false, false, 0.3, true), nil, "outside the zone: OverEvasiveDesire decides")
	T.eq(R.TowerEscape(false, true, true, 0.5, false), "hold", "held while still in the zone")
	T.eq(R.TowerEscape(false, true, false, 0.5, true), nil, "out of the zone: the hold ends")
	T.eq(R.TowerEscape(false, false, true, 0.5, true), nil, "no start outside evasive")
end)

T.test("glyph leave: outside push, walk out unless the unit inside dies first", function()
	local R = rules()
	-- Game 092: attack mode under a Glyphed T3. The deflect was skipped and push's walk-out never ran.
	T.eq(R.GlyphLeave(false, true, false, false), "leave", "in the tower, no unit to finish")
	T.eq(R.GlyphLeave(false, true, true, false), "leave", "the unit inside does not die first")
	T.eq(R.GlyphLeave(false, false, true, false), "leave", "outside, but the attack would go in")
	T.eq(R.GlyphLeave(false, true, true, true), "finish", "the unit inside dies first")
	T.eq(R.GlyphLeave(false, false, true, true), "finish", "outside, and the unit dies first")
	T.eq(R.GlyphLeave(false, false, false, false), nil, "outside, and not attacking into the tower")
	T.eq(R.GlyphLeave(true, true, true, false), nil, "push mode walks out itself")
end)

T.test("glyph leave: the walk-out never crosses the tower, and holds for the Glyph (game 100 t=700-706)", function()
	local R = rules()
	-- Sniper beyond the Dire mid T1 (tower at 0,0, him toward Dire, our fountain toward Radiant).
	local dx, dy = R.GlyphExitDir(500, 400, -7000, -6500)
	T.near(dx * dx + dy * dy, 1, 1e-9, "a unit vector")
	T.ok(dx * 500 + dy * 400 > 0, "beyond the tower: away from it, not back across")
	-- Beside the tower: away, bent toward our side but still outward.
	dx, dy = R.GlyphExitDir(500, -500, -7000, -6500)
	T.ok(dx * 500 + dy * -500 > 0, "outward")
	T.ok(dx * -7000 + dy * -6500 > 0, "toward our side")
	-- On our side: the old blend.
	dx, dy = R.GlyphExitDir(-300, -300, -7000, -6500)
	T.ok(dx < 0 and dy < 0, "on our side: home and away agree")
	dx, dy = R.GlyphExitDir(0, 0, -7000, -6500)
	T.ok(dx < 0 and dy < 0, "on the tower's centre: home")
	T.eq(R.GlyphLeaveHold(true, 366, 868), "walk", "back inside under the Glyph: walk out again")
	T.eq(R.GlyphLeaveHold(true, 1000, 868), "out", "outside: the mode acts, the hold stays")
	T.eq(R.GlyphLeaveHold(false, 366, 868), nil, "Glyph over: the hold ends")
	T.eq(R.GlyphLeaveHold(true, 2500, 868), nil, "far away: the hold ends")
end)

T.test("glyph leave: a HasModifier flicker keeps the hold until untilAt (game 108 t=1074-1076)", function()
	local R = rules()
	-- Dark Willow: glyph-leave-end why=glyph-ended while Glyph was still up, then a new leave at lower dist.
	T.ok(R.GlyphStillActive(true, nil, nil), "modifier on")
	T.ok(not R.GlyphStillActive(false, nil, nil), "modifier off, no until")
	T.ok(R.GlyphStillActive(false, 1080, 1076), "modifier off, until still ahead")
	T.ok(not R.GlyphStillActive(false, 1076, 1076), "until reached")
	T.eq(R.GlyphLeaveHold(false, 928, 868, 1080, 1076), "walk", "flicker: keep walking")
	T.eq(R.GlyphLeaveHold(false, 928, 868, 1076, 1076), nil, "until reached: end")
	T.ok(R.GlyphHoldDipped(968, 815), "DW 968 -> 815")
	T.ok(R.GlyphHoldDipped(968, 943), "25 past the peak")
	T.ok(not R.GlyphHoldDipped(968, 944), "under the dip threshold")
	T.ok(not R.GlyphHoldDipped(968, 980), "farther is not a dip")
	T.ok(not R.GlyphHoldDipped(nil, 815), "no peak yet")
end)

T.test("glyph leave: the walk-out goes back down the lane, not into their jungle (game 106 t=992-996)", function()
	local R = rules()
	-- Earth Spirit south-west of the Dire top T2 (-129,6016) at -303,5769; the lane point toward Radiant lies west,
	-- Radiant's fountain (about -7000,-6500) south-south-west.
	local fx, fy = -6871, -12516
	local gx, gy, kind = R.GlyphHomeGoal(-174, -247, -1171, 34, fx, fy, 1118)
	T.eq(kind, "lane", "on our side: the lane point")
	T.near(gx, -1171, 1e-9, "x")
	T.near(gy, 34, 1e-9, "y")
	-- A lane point nearer than the radius is pushed out to it.
	gx, gy, kind = R.GlyphHomeGoal(-174, -247, -500, 0, fx, fy, 1118)
	T.eq(kind, "lane")
	T.near(gx, -1118, 1e-9, "x at the radius")
	T.near(gy, 0, 1e-9, "y on the lane")
	-- Beyond the tower (toward Dire): the old fountain bend, away from it, never back across.
	gx, gy, kind = R.GlyphHomeGoal(400, 0, -1171, 34, fx, fy, 1118)
	T.eq(kind, "fountain")
	T.ok(gx * 400 > 0, "outward")
	T.near(math.sqrt(gx * gx + gy * gy), 1118, 1e-6, "at the radius")
	-- Off to the side (south of the tower, at 800): the walk to the lane point would cut back through the reach.
	gx, gy, kind = R.GlyphHomeGoal(0, -800, -1171, 34, fx, fy, 1118)
	T.eq(kind, "fountain", "the chord to the lane point comes closer: fountain bend")
	T.ok(gy * -800 > 0, "outward")
	-- No lane point (a base tower): the old fountain bend.
	gx, gy, kind = R.GlyphHomeGoal(-174, -247, nil, nil, fx, fy, 1118)
	T.eq(kind, "fountain")
	T.near(math.sqrt(gx * gx + gy * gy), 1118, 1e-6, "at the radius")
end)

T.test("glyph leave: a stalled walk-out goes straight away, then with no path (game 104 t=949-952)", function()
	local R = rules()
	-- Death Prophet held at 725 of 868 for 3 s without moving.
	local progress = {}
	T.ok(not R.GlyphHoldStalled(progress, 725, 949.0), "the first check starts the window")
	T.ok(not R.GlyphHoldStalled(progress, 725, 949.5), "half a second: too early to tell")
	T.ok(R.GlyphHoldStalled(progress, 730, 950.0), "1 s, 5 gained: stalled")
	T.ok(not R.GlyphHoldStalled(progress, 735, 950.5), "a new window")
	T.ok(R.GlyphHoldStalled(progress, 740, 951.0), "stalled again")
	T.ok(not R.GlyphHoldStalled(progress, 800, 951.5), "walking")
	T.ok(not R.GlyphHoldStalled(progress, 900, 952.0), "100 gained in 1 s: not stalled")
	T.ok(not R.GlyphHoldStalled(progress, 900, 955.0), "a 3 s gap (a stun) starts a new window")
	T.ok(not R.GlyphHoldStalled(nil, 900, 955.0), "no progress table")
	T.eq(R.GlyphHoldMove(nil), "path", "no stall: the stand-off spot")
	T.eq(R.GlyphHoldMove(0), "path", "no stall")
	T.eq(R.GlyphHoldMove(1), "away", "first stall: a path straight away")
	T.eq(R.GlyphHoldMove(2), "direct", "second stall: straight away, no path")
	T.eq(R.GlyphHoldMove(5), "direct", "later stalls")
	-- The push's wait had repaths n=1 stalled, n=2 tower-hit, n=3 stalled before her retreat's walk-out.
	T.eq(R.GlyphHoldSeed(true, 3), 2, "Death Prophet: straight away with no path at once")
	T.eq(R.GlyphHoldSeed(true, 1), 1, "one stalled repath: a path straight away")
	T.eq(R.GlyphHoldSeed(false, 3), 0, "the push's exit never stalled")
	T.eq(R.GlyphHoldSeed(nil, nil), 0, "no push wait")
end)

T.test("glyph leave: a push keeps the walk-out only under 40% HP (game 104 t=947, Earth Spirit at 0.29)", function()
	local R = rules()
	T.ok(R.GlyphHoldKeepInPush(0.29), "Earth Spirit")
	T.ok(not R.GlyphHoldKeepInPush(0.4), "40% is not under 40%")
	T.ok(not R.GlyphHoldKeepInPush(0.76), "healthy: the push walks out itself")
	T.ok(not R.GlyphHoldKeepInPush(nil), "unknown HP")
end)

T.test("glyph leave: dies first only when both times are known and the target's is shorter", function()
	local R = rules()
	T.eq(R.SecondsUntilDead(200, 100), 2, "200 health at 100 damage a second")
	T.eq(R.SecondsUntilDead(0, 100), 0, "already dead")
	T.eq(R.SecondsUntilDead(200, 0), math.huge, "no damage: does not die")
	T.eq(R.SecondsUntilDead(200, -5), math.huge, "healing is not a death")
	T.eq(R.SecondsUntilDead(200, nil), nil, "unknown damage")
	T.eq(R.SecondsUntilDead(nil, 100), nil, "unknown health")
	T.ok(R.DiesFirst(1, 3), "target in 1s, bot in 3s")
	T.ok(not R.DiesFirst(3, 1), "the bot dies first")
	T.ok(not R.DiesFirst(2, 2), "the same time is not first")
	T.ok(not R.DiesFirst(nil, 1), "unknown target time")
	T.ok(not R.DiesFirst(1, nil), "unknown bot time")
	T.ok(R.DiesFirst(1, math.huge), "the bot does not die to the tower")
	T.ok(not R.DiesFirst(math.huge, math.huge), "neither dies")
end)

T.test("tower-deflect result: every attempt ends in one of four results", function()
	local R = rules()
	T.eq(R.DeflectResult(true, true, 500, 868, true), "died", "died first")
	T.eq(R.DeflectResult(false, false, 0, 0, false), "left-range", "the tower is gone")
	T.eq(R.DeflectResult(false, true, 900, 868, true), "left-range", "out of reach")
	T.eq(R.DeflectResult(false, true, 600, 868, true), "still-on-me", "still the target")
	T.eq(R.DeflectResult(false, true, 600, 868, false), "switched", "the tower changed target")
end)

T.test("tower-deflect creep pick: never a siege creep, lower HP then nearer (#12, maintainer 2026-12-05)", function()
	local R = rules()
	T.eq(R.DeflectCreepKind("npc_dota_goodguys_siege"), "siege")
	T.eq(R.DeflectCreepKind("npc_dota_creep_badguys_ranged"), "ranged")
	T.eq(R.DeflectCreepKind("npc_dota_creep_badguys_melee"), "melee")
	T.eq(R.DeflectCreepKind("npc_dota_creep_goodguys_flagbearer"), "flag")
	-- A siege creep is never clicked: with only siege there the tower takes the hero again (games 114-115).
	T.eq(R.DeflectClickable("siege"), false, "siege: never the click target")
	T.eq(R.DeflectClickable("melee"), true, "melee")
	T.eq(R.DeflectClickable("ranged"), true, "ranged")
	T.eq(R.DeflectClickable("flag"), true, "flagbearer")
	T.eq(R.DeflectClickable(nil), false, "no kind")
	T.eq(R.DEFLECT_KIND_RANK, nil, "siege-first rank removed")
	T.eq(R.BetterDeflectCreep("siege", 1.0, 400, "melee", 0.2, 100), false, "siege never beats a melee")
	T.eq(R.BetterDeflectCreep("siege", 0.1, 50, "melee", 0.9, 400), false, "not even a low-HP near siege")
	T.eq(R.BetterDeflectCreep("melee", 0.9, 400, nil, nil, nil), true, "first allowed candidate")
	T.eq(R.BetterDeflectCreep("melee", 0.3, 200, "melee", 0.5, 100), true, "lower HP")
	T.eq(R.BetterDeflectCreep("ranged", 0.5, 150, "ranged", 0.5, 300), true, "nearer on a tie")
	T.eq(R.BetterDeflectCreep("siege", 1.0, 500, nil, nil, nil), false, "a lone siege is no candidate")
	T.eq(R.DeflectExitDistance(868), 868 + R.EXIT_MARGIN + R.EXIT_STEP, "stand-off past the zone")
	T.eq(R.DeflectWalkHold(900, 868, 10, 13), true, "still in zone: keep walking")
	-- Live game 2026-12-19 (Puck, Dire top T2): the walk ends past the exit distance (1118), not the margin (968).
	T.eq(R.DeflectWalkHold(974, 868, 10, 13), true, "past the margin, short of the exit: keep walking")
	T.eq(R.DeflectWalkHold(1118, 868, 10, 13), true, "on the exit distance: keep walking")
	T.eq(R.DeflectWalkHold(1119, 868, 10, 13), false, "past the exit: done")
	T.eq(R.DeflectWalkHold(500, 868, 14, 13), false, "hold timed out")
	-- Game 109: sniper/DW dipped after result=switched; keep the hold while under the peak.
	T.eq(R.DeflectWalkHold(940, 868, 10, 13, 980), true, "dipped under peak: keep walking")
	T.eq(R.DeflectWalkHold(1130, 868, 10, 13, 1140), false, "past the exit, not dipped enough")
	T.eq(R.DeflectWalkHold(1130, 868, 10, 13, 1160), true, "past the exit but dipped under the peak: keep walking")
	-- Walk out only when 0–1 ally creeps remain under the tower (maintainer, 2026-12-04).
	T.eq(R.DeflectWalkReady(0), true, "no creeps: walk")
	T.eq(R.DeflectWalkReady(1), true, "one creep: walk")
	T.eq(R.DeflectWalkReady(2), false, "two creeps: stay")
	T.eq(R.DeflectWalkReady(5), false, "wave still tanks")
	T.eq(R.DEFLECT_WALK_MAX_CREEPS, 1)
end)

T.test("tower-deflect gate: any HP and mode, kept guards (maintainer 2026-12-05)", function()
	local R = rules()
	T.eq(R.DeflectGate(100, nil, nil, false), nil, "never deflected: go")
	T.eq(R.DeflectGate(100, 99, nil, false), "repeat", "1s after the last order")
	T.eq(R.DeflectGate(100, 100 - R.DEFLECT_REPEAT, nil, false), nil, "repeat window over")
	T.eq(R.DeflectGate(100, nil, nil, true), "tower-exit", "laning tower-exit walk runs")
	-- Game 034 Phoenix: no re-order every 2s after a deflect that left the tower on him.
	T.eq(R.DeflectGate(100, 95, 97, false), "failed", "3s after a still-on-me")
	T.eq(R.DeflectGate(100, 90, 100 - R.DEFLECT_FAIL_WAIT, false), nil, "fail wait over")
	T.eq(R.DEFLECT_FAIL_WAIT, 6)
end)

T.test("tower-deflect candidates: any creep in the tower's reach, whatever the bot's attack range", function()
	local R = rules()
	T.eq(R.DeflectCandidate(800, 860), true, "inside the tower's reach")
	T.eq(R.DeflectCandidate(900, 860), false, "outside the tower's reach")
	T.eq(R.DeflectCandidate(nil, 860), false, "no distance")
	-- A far melee creep in the tower's reach is clicked; a siege creep is not.
	T.eq(R.BetterDeflectCreep("melee", 1.0, 600, nil, nil, nil), true, "far melee creep")
	T.eq(R.BetterDeflectCreep("siege", 1.0, 100, "melee", 1.0, 600), false, "near siege loses")
end)

T.test("tower-deflect skip: only siege creeps or none back the bot off (maintainer 2026-12-05)", function()
	local R = rules()
	T.eq(R.DeflectSkipWhy(1, 0), nil, "a lane creep to click")
	T.eq(R.DeflectSkipWhy(2, 1), nil, "lane creeps beside a siege: click a lane creep")
	T.eq(R.DeflectSkipWhy(0, 1), "siege-only", "only a siege creep tanks there")
	T.eq(R.DeflectSkipWhy(0, 0), "no-creep", "no creep at all")
	T.eq(R.DeflectSkipWhy(nil, nil), "no-creep", "no counts")
end)

T.test("tower-deflect result newTarget= kinds", function()
	local R = rules()
	T.eq(R.DeflectTargetKind(nil, false), "none", "no target")
	T.eq(R.DeflectTargetKind("npc_dota_hero_viper", true), "hero")
	T.eq(R.DeflectTargetKind("npc_dota_goodguys_siege", false), "siege")
	T.eq(R.DeflectTargetKind("npc_dota_badguys_siege_upgraded", false), "siege")
	T.eq(R.DeflectTargetKind("npc_dota_creep_goodguys_melee", false), "melee")
	T.eq(R.DeflectTargetKind("npc_dota_creep_badguys_melee_upgraded", false), "melee")
	T.eq(R.DeflectTargetKind("npc_dota_creep_badguys_ranged", false), "ranged")
	T.eq(R.DeflectTargetKind("npc_dota_creep_goodguys_flagbearer", false), "flag")
	T.eq(R.DeflectTargetKind("npc_dota_neutral_kobold", false), "other", "a neutral")
	T.eq(R.DeflectTargetKind("npc_dota_venomancer_plague_ward_1", false), "other", "a summon")
	T.eq(R.DeflectTargetKind("", false), "other", "name not read")
end)

T.test("tower-deflect stop-chase: stop walking to an out-of-range creep after the order", function()
	local R = rules()
	-- Game 111: stop by timer + out-of-range distance (GetAttackTarget never showed the creep).
	T.eq(R.DeflectStopChase(0.05, 600, 150), false, "too early")
	T.eq(R.DeflectStopChase(0.2, 600, 150), true, "melee walking to a far creep")
	T.eq(R.DeflectStopChase(0.2, 180, 150), false, "within range + 50: no walk")
	T.eq(R.DeflectStopChase(0.2, nil, 150), false, "no distance")
	T.eq(R.DeflectInRange(180, 150), true, "within range + 50")
	T.eq(R.DeflectInRange(600, 150), false, "out of range")
	T.eq(R.DeflectOldGate(0.5, false), "blocked", "under 60% HP")
	T.eq(R.DeflectOldGate(0.9, true), "blocked", "retreating")
	T.eq(R.DeflectOldGate(0.9, false), "open", "healthy, not retreating")
end)

T.test("tower-deflect walk-out: backup walks out whatever the creep count", function()
	local R = rules()
	T.eq(R.DeflectBackupCount({ [3] = true }, { 3 }), 0, "same hero as at the deflect")
	T.eq(R.DeflectBackupCount({ [3] = true }, { 3, 7 }), 1, "one new hero")
	T.eq(R.DeflectBackupCount(nil, { 7, 8 }), 2, "no snapshot: every hero is new")
	T.eq(R.DeflectBackupCount({}, nil), 0, "nobody near")
	T.eq(R.DeflectWalkWhy(4, 1, 1), "backup", "backup with the wave still tanking")
	T.eq(R.DeflectWalkWhy(1, 1, 0), "creeps", "one creep left")
	T.eq(R.DeflectWalkWhy(3, 2, 0), nil, "wave tanks, no backup: stay")
	T.eq(R.DeflectWalkWhy(3, R.DEFLECT_WALK_CREEP_WAIT, 0), "creeps-timeout", "waited too long")
	T.eq(R.DEFLECT_BACKUP_RADIUS, 1200)
end)

T.test("tower-deflect walk-out yields to escape items in retreat, a channel or under 40% HP", function()
	local R = rules()
	T.eq(R.DeflectWalkYield(true, 0.9), "retreat", "retreat mode at any HP")
	T.eq(R.DeflectWalkYield(false, 0.3), "low-hp", "under 40% HP")
	T.eq(R.DeflectWalkYield(false, 0.4), nil, "40% HP: keep walking")
	T.eq(R.DeflectWalkYield(false, nil), nil, "no HP read")
	T.eq(R.DeflectWalkYield(false, 0.9, true), "channel", "a channel (TP out) is not cancelled")
	T.eq(R.DeflectWalkYield(true, 0.9, true), "retreat", "retreat first")
	T.eq(R.DeflectWalkYield(false, 0.9, false), nil, "not channelling")
	T.eq(R.DEFLECT_WALK_ESCAPE_HP, 0.4)
end)

T.test("pull bait: the nearest hero within 1000, else none", function()
	local R = rules()
	-- Game 071: Undying's bait (Puck) was 7800-8200 away in every pull.
	T.eq(R.PickBait({ 7947, 900, 640 }), 3, "nearest near one")
	T.eq(R.PickBait({ 1000, 7947 }), 1, "1000 counts as near")
	T.eq(R.PickBait({ 15048, 8178 }), nil, "no near one: no pull (game 109: 0 of 7 far baits turned a creep)")
	T.eq(R.PickBait({}), nil, "none visible")
	T.eq(R.PickBait(nil), nil, "no list")
end)

T.test("pull range: each creep's own acquisition range less the pad", function()
	local R = rules()
	T.ok(R.InPullRange("melee", 450), "melee at 450")
	T.eq(R.InPullRange("melee", 470), false, "melee past 500 - 50")
	T.ok(R.InPullRange("ranged", 540), "ranged at 540")
	T.eq(R.InPullRange("ranged", 560), false, "ranged past 600 - 50")
	T.ok(R.InPullRange("siege", 700), "siege at 700")
	T.eq(R.InPullRange("melee", nil), false, "no distance")
end)

T.test("creep-aggro step: acquisition ranges from npc_units.txt", function()
	local R = rules()
	T.eq(R.AggroAcquire("melee"), 500, "melee lane creep")
	T.eq(R.AggroAcquire("flag"), 500, "flagbearer")
	T.eq(R.AggroAcquire("ranged"), 600, "ranged lane creep")
	T.eq(R.AggroAcquire("siege"), 800, "siege creep")
	T.eq(R.AggroAcquire(nil), 600, "unknown: as ranged")
end)

T.test("creep-aggro step: starts on creep aggro, not on deliberate aggro", function()
	local R = rules()
	-- Game 100 t=241-266: Dark Willow hit by Dire's lane creeps, no harass-and-reset or pull running.
	T.eq(R.AggroStepStart("attackers", false), true, "2+ creeps on the bot")
	T.eq(R.AggroStepStart("damage", false), true, "one creep taking 15% in 3s")
	T.eq(R.AggroStepStart(nil, false), false, "no aggro")
	T.eq(R.AggroStepStart("attackers", true), false, "harass-and-reset / aggro pull steps back on its own")
end)

-- Our tower to the west; two melee creeps and a ranged creep to the east hit the bot.
local function willowAttackers()
	return {
		{ x = 100, y = 0, acquire = 500 },
		{ x = 120, y = 50, acquire = 500 },
		{ x = 450, y = 0, acquire = 600 },
	}
end

T.test(
	"creep-aggro step: game 100 Dark Willow, no enemy hero near: toward our tower, out of acquisition range",
	function()
		local R = rules()
		local spot = R.AggroStepSpot({ x = 0, y = 0 }, { x = -3000, y = 0 }, willowAttackers(), {})
		T.eq(spot.to, "tower", "toward our tower")
		-- The melee creep at (100, 0) needs 500 + 50: the spot at x = -450.
		T.eq(spot.step, 450, "shortest step past every acquisition range")
		T.near(spot.x, -450, 0.01, "x")
		T.near(spot.y, 0, 0.01, "y")
		T.ok(spot.cleared, "cleared")
		T.ok(spot.safe, "safe")
		T.eq(spot.gap, nil, "no hazard")
	end
)

T.test("creep-aggro step: an enemy hero on the tower-side path: a safer direction", function()
	local R = rules()
	-- A melee hero (range 150) at (-450, 200): the tower spot is 200 from him (50 past his range) and the spot straight
	-- away from the creeps 92 past it; turned 45 degrees it is 411 past it.
	local spot = R.AggroStepSpot(
		{ x = 0, y = 0 },
		{ x = -3000, y = 0 },
		willowAttackers(),
		{ { x = -450, y = 200, range = 150 } }
	)
	T.eq(spot.to, "tower+45", "the safe direction")
	T.eq(spot.step, 500, "step")
	T.ok(spot.safe and spot.cleared, "safe and cleared")
end)

T.test("creep-aggro step: no safe direction: still steps, farthest past the hazards' ranges", function()
	local R = rules()
	local spot = R.AggroStepSpot(
		{ x = 0, y = 0 },
		{ x = -3000, y = 0 },
		willowAttackers(),
		{ { x = -600, y = -100, range = 2000 } }
	)
	-- Gaps past the 2000 range: tower -1820, away -1881, tower+45 -1646, tower-45 -1484, tower+90 -1250, tower-90 -1078.
	T.eq(spot.to, "tower-90", "the largest gap")
	T.ok(not spot.safe, "not safe")
	T.ok(spot.gap < 0, "gap")
end)

T.test("creep-aggro step: creeps on our side of the bot: no walk through them", function()
	local R = rules()
	-- Two melee creeps between the bot and our tower: "tower" would clear at 750 only by walking through them.
	local spot = R.AggroStepSpot(
		{ x = 0, y = 0 },
		{ x = -3000, y = 0 },
		{ { x = -200, y = 0, acquire = 500 }, { x = -200, y = 0, acquire = 500 } },
		{}
	)
	T.eq(spot.to, "away", "away from the creeps, not through them")
	T.eq(spot.step, 350, "200 + 350 = 550")
	T.ok(not spot.closing, "not closing")
end)

T.test("creep-aggro step: nothing to step from", function()
	local R = rules()
	T.eq(R.AggroStepSpot({ x = 0, y = 0 }, { x = -3000, y = 0 }, {}, {}), nil, "no attackers")
	T.eq(R.AggroStepSpot({ x = 0, y = 0 }, nil, willowAttackers(), {}), nil, "no home")
	-- Home under the bot: only the "away" direction is left.
	local spot = R.AggroStepSpot({ x = 0, y = 0 }, { x = 0, y = 0 }, willowAttackers(), {})
	T.eq(spot.to, "away", "away from the creeps")
end)

T.test(
	"creep-aggro step: a support steps back along its lane, never off it (#386 live game on build 7132d75, Dazzle)",
	function()
		local R = rules()
		-- Home (a lane point behind him) to the north; the creeps came up the lane from the south-east, so straight away
		-- from them (north-west) and the tower+-90 turns lead off the lane (t=422: to=away, then he stood off the lane).
		local creeps = {
			{ x = 300, y = -300, acquire = 500 },
			{ x = 350, y = -250, acquire = 500 },
			{ x = 500, y = -500, acquire = 600 },
		}
		local spot = R.AggroStepSpot({ x = 0, y = 0 }, { x = 0, y = 1000 }, creeps, {}, true)
		T.eq(spot.lane, "lane", "lane-bound")
		T.ok(
			spot.to == "tower" or spot.to == "tower+45" or spot.to == "tower-45",
			"along the lane: " .. tostring(spot.to)
		)
		T.ok(not spot.closing, "not into the creeps")
		-- Without laneOnly the old set is unchanged (no lane field).
		T.eq(R.AggroStepSpot({ x = 0, y = 0 }, { x = 0, y = 1000 }, creeps, {}).lane, nil)
	end
)

T.test("creep-aggro step: creeps between the support and its lane home: the full set, lane=closing", function()
	local R = rules()
	-- Chased off the lane: the creeps stand between him and the lane point to the west.
	local spot = R.AggroStepSpot(
		{ x = 0, y = 0 },
		{ x = -3000, y = 0 },
		{ { x = -200, y = 0, acquire = 500 }, { x = -200, y = 0, acquire = 500 } },
		{},
		true
	)
	T.eq(spot.lane, "closing", "every lane direction walks into them")
	T.eq(spot.to, "away", "as without laneOnly")
end)

T.test("creep-aggro step: a support alone in the lane gets the core gate (#386 live game on build 7132d75)", function()
	local R = rules()
	T.eq((R.AggroStepCoreGate({ pos = 5, hp = 0.93, loss = 0.02, attackers = 1 })), true, "plain support: steps")
	local pass, why = R.AggroStepCoreGate({ pos = 5, hp = 0.93, loss = 0.02, attackers = 1, supportFarm = true })
	T.eq(pass, false, "alone: steps like a core")
	T.eq(why, "hp")
end)

T.test("lane: a core steps out of creep aggro less (game 101, Templar Assassin 18 steps, #223 item 14)", function()
	local R = rules()
	-- t=269 hp 0.95, no fast loss: no step.
	local pass, why = R.AggroStepCoreGate({ pos = 2, hp = 0.95, loss = 0.03 })
	T.eq(pass, false, "full HP core: no step")
	T.eq(why, "hp")
	T.eq((R.AggroStepCoreGate({ pos = 2, hp = 0.95, loss = 0.12 })), true, "12% in 3s: step")
	-- Game 102 (#223): Sniper at 0.97 with 4 creeps on him, loss 0.03: now a step. 5% in 3s steps at any HP.
	T.eq((R.AggroStepCoreGate({ pos = 1, hp = 0.97, loss = 0.03, attackers = 4 })), true, "4 creeps: step")
	T.eq((R.AggroStepCoreGate({ pos = 1, hp = 0.97, loss = 0.03, attackers = 3 })), true, "3 creeps: step")
	T.eq((R.AggroStepCoreGate({ pos = 1, hp = 0.97, loss = 0.05, attackers = 1 })), true, "5% in 3s: step")
	pass, why = R.AggroStepCoreGate({ pos = 1, hp = 0.97, loss = 0.04, attackers = 2 })
	T.eq(pass, false, "2 creeps, 4%: no step")
	T.eq(why, "hp")
	pass, why = R.AggroStepCoreGate({ pos = 1, hp = 0.97, loss = 0.03, attackers = 4, sinceStep = 3 })
	T.eq(pass, false, "the 6s gap still holds")
	T.eq(why, "gap")
	T.eq((R.AggroStepCoreGate({ pos = 1, hp = 0.70, loss = 0 })), true, "under 75%: step")
	-- t=462-473 at 0.70-0.55, one every 2s: one per 6s.
	pass, why = R.AggroStepCoreGate({ pos = 2, hp = 0.67, sinceStep = 2 })
	T.eq(pass, false, "2s after the last step")
	T.eq(why, "gap")
	T.eq((R.AggroStepCoreGate({ pos = 2, hp = 0.67, sinceStep = 6 })), true, "6s after")
	pass, why = R.AggroStepCoreGate({ pos = 3, hp = 0.6, lastHitIn = 0.4 })
	T.eq(pass, false, "a last hit due in 0.4s")
	T.eq(why, "last-hit")
	T.eq((R.AggroStepCoreGate({ pos = 3, hp = 0.6, lastHitIn = 2.5 })), true, "a last hit 2.5s away")
	-- Supports keep the plain rule (Dark Willow, game 100).
	T.eq((R.AggroStepCoreGate({ pos = 4, hp = 0.98, loss = 0, sinceStep = 1, lastHitIn = 0 })), true, "pos 4")
	T.eq((R.AggroStepCoreGate({ pos = 5, hp = 0.98 })), true, "pos 5")
end)

T.test("short-range stand-off and wait-spot: game 101 / 108 Huskar and Spirit Breaker vs Sniper", function()
	local R = rules()
	-- Spirit Breaker melee (150), Sniper 550: closer stand-off at 45%+ HP.
	T.eq(R.CloseStandOff(150, 0.45, 550), true, "SB vs Sniper")
	T.eq(R.CloseStandOff(150, 0.44, 550), false, "under 45% HP")
	T.eq(R.CloseStandOff(150, 0.9, 150), false, "not outranged")
	-- Huskar 400 (datafeed hero_id=59), Sniper 550.
	T.eq(R.CloseStandOff(400, 0.5, 550), true, "Huskar vs Sniper")
	T.eq(R.CloseStandOff(550, 0.9, 550), false, "Sniper himself")
	T.eq(R.CloseStandOff(575, 0.9, 700), false, "Viper: not short-range")
	T.eq(R.CreepWaitSpot(150, 0.45, false), true, "SB wait-spot")
	T.eq(R.CreepWaitSpot(400, 0.45, false), true, "Huskar wait-spot")
	T.eq(R.CreepWaitSpot(150, 0.45, true), false, "creep aggro unsafe")
	T.eq(R.CreepWaitSpot(550, 0.9, false), false, "long range: no wait-spot")
end)

T.test("aggro pull who: melee any role, short-range when outranged (#71 games 099 / 108)", function()
	local R = rules()
	T.eq(R.AggroPullWhy(150, 0.6, 550), "farm", "melee support / core")
	T.eq(R.AggroPullWhy(150, 0.59, 550), nil, "under 60% HP")
	T.eq(R.AggroPullWhy(400, 0.7, 550), "outranged", "Huskar vs Sniper")
	T.eq(R.AggroPullWhy(400, 0.7, 350), nil, "Huskar not outranged")
	T.eq(R.AggroPullWhy(550, 0.9, 700), nil, "Sniper: not short-range")
end)

T.test(
	"lane: a core that has not attacked for 5s steps out of creep aggro (game 103, Templar Assassin 3:52)",
	function()
		local R = rules()
		-- t=228: 2 creeps on her, full HP, 6.6s after her last step, no attack for 7.7s (skipped why=hp in game 103).
		local pass, why =
			R.AggroStepCoreGate({ pos = 1, hp = 1, loss = 0, attackers = 2, sinceStep = 6.6, sinceAttack = 7.7 })
		T.eq(pass, true, "idle under the wave: step at any HP")
		T.eq(why, "idle")
		-- t=232: right after the step ended, still idle (no attack since the step started): since #386's sparring game
		-- the gap no longer holds a core that has not attacked since its last step.
		pass, why =
			R.AggroStepCoreGate({ pos = 1, hp = 0.96, loss = 0.04, attackers = 2, sinceStep = 2, sinceAttack = 11.7 })
		T.eq(pass, true, "2s after the last step, idle since: step again")
		T.eq(why, "idle")
		pass, why = R.AggroStepCoreGate({ pos = 1, hp = 1, loss = 0, attackers = 2, sinceStep = 6.6, sinceAttack = 3 })
		T.eq(pass, false, "attacked 3s ago: the old gate")
		T.eq(why, "hp")
		pass = R.AggroStepCoreGate({ pos = 2, hp = 1, loss = 0, attackers = 1, sinceAttack = 5 })
		T.eq(pass, true, "one creep, 5s without an attack")
		pass, why = R.AggroStepCoreGate({ pos = 2, hp = 1, loss = 0, attackers = 0, sinceAttack = 20 })
		T.eq(pass, false, "no creep on it: no step")
		T.eq(why, "hp")
		pass, why = R.AggroStepCoreGate({ pos = 3, hp = 1, attackers = 2, sinceAttack = 8, lastHitIn = 0 })
		T.eq(pass, false, "its last-hit swing is going out")
		T.eq(why, "last-hit")
	end
)

T.test("lane: no gap while creeps still hit an idle core (#386 sparring game, Sniper 6:25-6:59)", function()
	local R = rules()
	-- t=388: the step ended with 1 creep still on him, 5% lost in 3 s, no attack since the step (idle=2.6 since=2.1):
	-- skipped why=gap in the game; now it steps again.
	local pass, why =
		R.AggroStepCoreGate({ pos = 1, hp = 0.93, loss = 0.06, attackers = 1, sinceStep = 2.1, sinceAttack = 2.6 })
	T.eq(pass, true, "t=388: idle since the step, still hit")
	T.eq(why, nil)
	-- t=400: 3 creeps on him after the step (since=2.0 idle=3.7).
	pass = R.AggroStepCoreGate({ pos = 1, hp = 0.77, loss = 0.05, attackers = 3, sinceStep = 2.0, sinceAttack = 3.7 })
	T.eq(pass, true, "t=400: 3 creeps, idle since the step")
	-- A core that got a last hit after its step (t=397: idle=0.7, since=5.3) keeps the gap (game 101's farm).
	pass, why =
		R.AggroStepCoreGate({ pos = 1, hp = 0.83, loss = 0.06, attackers = 3, sinceStep = 5.3, sinceAttack = 0.7 })
	T.eq(pass, false, "attacked since the step: the gap holds")
	T.eq(why, "gap")
	-- ... unless that attack was a hit-back at the creeps.
	pass = R.AggroStepCoreGate({
		pos = 1,
		hp = 0.58,
		loss = 0.06,
		attackers = 3,
		sinceStep = 5.3,
		sinceAttack = 0.7,
		hitBack = true,
	})
	T.eq(pass, true, "hit back since the step: no gap")
	-- The step goes on while a creep still hits him, up to 6 s in all.
	T.eq(R.AggroStepExtend(1, 2.03), true, "t=388: 1 creep on him after 2 s")
	T.eq(R.AggroStepExtend(3, 4.06), true, "3 creeps after 4 s: once more (cut at 6 s)")
	T.eq(R.AggroStepExtend(2, 5.6), false, "under 0.5 s left: ends")
	T.eq(R.AggroStepExtend(2, 6.0), false, "6 s: ends")
	T.eq(R.AggroStepExtend(0, 2), false, "creeps let go: ends")
end)

T.test("lane: a core hit by 2+ creeps with no enemy hero near hits back (#386 sparring game)", function()
	local R = rules()
	-- t=392: 2 creeps on Sniper (pos 1), 0.89 HP, no enemy hero near (gap=-), lowest creep 3.5 of his hits.
	local ok, why = R.AggroHitBack({ pos = 1, hp = 0.89, attackers = 2, heroNear = false, lowestHits = 3.5 })
	T.eq(ok, true, "t=392: hit back")
	T.eq(why, nil)
	-- t=398: 3 creeps on him: only a creep within 2 hits.
	ok, why = R.AggroHitBack({ pos = 1, hp = 0.82, attackers = 3, heroNear = false, lowestHits = 4 })
	T.eq(ok, false, "3 creeps, none dying: step")
	T.eq(why, "many")
	T.eq(
		(R.AggroHitBack({ pos = 1, hp = 0.82, attackers = 3, heroNear = false, lowestHits = 1.5 })),
		true,
		"3, one dying"
	)
	-- t=410: 0.56 HP: step, not hit back.
	ok, why = R.AggroHitBack({ pos = 1, hp = 0.56, attackers = 2, heroNear = false, lowestHits = 1 })
	T.eq(ok, false, "under 60%")
	T.eq(why, "hp")
	ok, why = R.AggroHitBack({ pos = 1, hp = 0.98, attackers = 3, heroNear = true, lowestHits = 1 })
	T.eq(ok, false, "an enemy hero set to punish")
	T.eq(why, "hero")
	ok, why = R.AggroHitBack({ pos = 1, hp = 0.98, attackers = 1, heroNear = false, lowestHits = 1 })
	T.eq(ok, false, "one creep: the normal last hits")
	T.eq(why, "few")
	ok, why = R.AggroHitBack({ pos = 4, hp = 0.98, attackers = 2, heroNear = false, lowestHits = 1 })
	T.eq(ok, false, "supports step")
	T.eq(why, "support")
	ok, why = R.AggroHitBack({ pos = 2, hp = 0.98, attackers = 2, heroNear = false, lowestHits = nil })
	T.eq(ok, false, "no creep on him in reach")
	T.eq(why, "reach")
end)

T.test("lane: a core's last-hit exemption is one swing per creep (game 102, Sniper 10s under the wave)", function()
	local R = rules()
	local exempt, grace = R.AggroLhGrace(nil, nil, nil)
	T.eq(exempt, false, "no swing going out (a hold after a cancel reads as none)")
	exempt, grace = R.AggroLhGrace(grace, "creepA", 10.0)
	T.eq(exempt, true, "the first swing on a creep")
	exempt, grace = R.AggroLhGrace(grace, "creepA", 10.0)
	T.eq(exempt, true, "the same swing at the next think (a slow wind-up, a decided release)")
	exempt, grace = R.AggroLhGrace(grace, "creepA", 11.2)
	T.eq(exempt, false, "a second swing on the same creep: the step goes")
	exempt, grace = R.AggroLhGrace(grace, nil, nil)
	T.eq(exempt, false, "no swing")
	T.eq(grace.creepA, 10.0, "the memory stays")
	exempt, grace = R.AggroLhGrace(grace, "creepA", 13.0)
	T.eq(exempt, false, "still the same creep")
	exempt, grace = R.AggroLhGrace(grace, "creepB", 14.0)
	T.eq(exempt, true, "a new creep")
	exempt, grace = R.AggroLhGrace(grace, "creepA", 15.0)
	T.eq(exempt, false, "two creeps taking turns: A's next swing is still not exempt")
	exempt, grace = R.AggroLhGrace(grace, "creepB", 14.0)
	T.eq(exempt, true, "B's first swing still is")
	for i = 1, R.AGGRO_GRACE_KEEP do
		exempt, grace = R.AggroLhGrace(grace, "creep" .. i, i)
	end
	T.ok(grace.size <= R.AGGRO_GRACE_KEEP, "the memory starts over, it does not grow all game")
end)

T.test("lane: the creeps' HP share taken in the last 3s", function()
	local R = rules()
	local samples = { { t = 10, hp = 900 }, { t = 11, hp = 860 }, { t = 12.5, hp = 760 }, { t = 13, hp = 750 } }
	T.near(R.AggroLoss(samples, 13, 1000), 0.15, 1e-6, "900 to 750 of 1000")
	T.near(R.AggroLoss(samples, 14.2, 1000), 0.01, 1e-6, "900 and 860 are out of the window")
	T.eq(R.AggroLoss({ { t = 1, hp = 500 }, { t = 2, hp = 600 } }, 2, 1000), 0, "HP rose")
	T.eq(R.AggroLoss({}, 2, 1000), 0, "no samples")
end)
