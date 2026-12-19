-- TempoRules.BaseTowerCost (#316, games 096 and 099): with two enemy heroes alive or fewer, the base towers and the
-- Ancient come before the barracks. TempoRules.FillerCost: the fillers never while a T4 stands. Its own file so it
-- merges next to other PRs that add tempo_rules tests.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_leshrac" })
	return require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
end

T.test("base towers before barracks with two enemies alive or fewer (games 096, 099)", function()
	local R = rules()
	-- Game 096 30:30-30:57: four Dire heroes dead (alive=5/1); the bots hit barracks at cost 0-0.1 over a T4 at 1.8.
	T.eq(R.BaseTowerCost(1.8, 1), R.BASE_FIRST_COST, "one alive: the T4 first")
	T.eq(R.BaseTowerCost(1.8, 0), R.BASE_FIRST_COST, "a wipe")
	-- Game 099 40:25: alive=5/2, the bots walked 1700 to the top melee barracks and left the T4 at 744 HP.
	T.eq(R.BaseTowerCost(1.8, 2), R.BASE_FIRST_COST, "two alive: the T4 first")
	T.ok(R.BASE_FIRST_COST < 0, "below the ranged barracks (0)")
	T.eq(R.BaseTowerCost(1.8, 3), 1.8, "three alive: barracks first, as before")
	T.eq(R.BaseTowerCost(1.8, nil), 1.8, "unknown count")
end)

T.test("a hurt hero or an even count keeps the barracks first (#324's window keeps hurt heroes on the push)", function()
	local R = rules()
	T.eq(R.BaseTowerCost(1.8, 1, 0.8, 5), R.BASE_FIRST_COST, "healthy, 5v1")
	T.eq(R.BaseTowerCost(1.8, 1, 0.3, 5), 1.8, "30% HP: the T4 would shoot him")
	T.eq(R.BaseTowerCost(1.8, 2, 0.8, 2), 1.8, "2v2 is no wipe")
	T.eq(R.BaseTowerCost(1.8, 2, 0.8, 3), R.BASE_FIRST_COST, "3v2")
end)

T.test("fillers never while a T4 stands, after the Ancient once both fell (game 099)", function()
	local R = rules()
	T.eq(R.FillerCost(true), math.huge, "a T4 stands (Glyphed or out of range too)")
	local cost = R.FillerCost(false)
	-- Game 099 t=2700: a filler 663 away cost 2 + 0.35 * 663 / 2000 = 2.12, the T4 2549 away 1.8 + 0.45 = 2.25.
	-- The Ancient's worst case: 1.8 + 0.35 * 2600 / 2000 + 0.2 * 15000 / 2500 = 3.46.
	T.ok(cost < math.huge, "both T4s down: a filler can be picked")
	T.ok(cost > 1.8 + 0.35 * 2600 / 2000 + 0.2 * 15000 / 2500, "above the Ancient at any distance")
end)

-- Game 100 35:21-36:08: four Dire heroes dead (alive=1); the bots left the top melee barracks (hit from t=2098) for a
-- T4 at t=2121 that read hp=1299 dmg5s=1011 at 2157; the window closed at 2168 with both T4s up.
T.test("base-first only when the window covers both T4s at the measured damage (#316, game 100)", function()
	local R = rules()
	-- Both T4s nearly full (2 x 2500 here; the rule reads the real HP in game) at 1011 per 5s: about 31s with the walk.
	local fits, need, why = R.BaseFirstFits(5000, 1011, 20, true)
	T.eq(fits, false, "a 20s window is too short")
	T.eq(why, "short")
	T.ok(need > 20, "need: " .. tostring(need))
	T.eq(R.BaseTowerCost(1.8, 1, 0.8, 5, fits), 1.8, "the barracks keep their place")
	fits, need, why = R.BaseFirstFits(5000, 1011, 45, true)
	T.eq(fits, true, "45s covers both T4s")
	T.eq(why, "fits")
	T.near(need, 5000 / (1011 / 5) + R.BASE_FIRST_WALK, 0.001, "HP over the damage per second, plus the walk")
	T.eq(R.BaseTowerCost(1.8, 1, 0.8, 5, fits), R.BASE_FIRST_COST, "the T4 first")
	-- No damage read: a barracks that took hits is kept; with none hit, the T4 first as before (games 096, 099).
	T.eq(R.BaseFirstFits(5000, 0, 45, true), false, "unmeasured, a barracks hit")
	T.eq(select(3, R.BaseFirstFits(5000, nil, 45, true)), "unmeasured")
	T.eq(R.BaseFirstFits(5000, 0, 45, false), true, "unmeasured, no barracks hit")
	T.eq(R.BaseFirstFits(5000, 1011, nil, true), false, "no window, a barracks hit")
	T.eq(R.BaseFirstFits(0, 0, nil, true), true, "nothing left to take")
	T.eq(R.BaseTowerCost(1.8, 1, 0.8, 5, nil), R.BASE_FIRST_COST, "not checked: as before")
end)

-- Game 101 18:29 (#335): `base-first why=fits need=11-14 window=16 dmg5s=3265`, a read taken on the mid barracks;
-- two seconds later the T4s gave `need=25 dmg5s=1370` and neither fell. The time needed must fit in three quarters of
-- the window, and a T4 that is not being hit is judged by the heroes' right-clicks.
T.test("base-first: three quarters of the window, the heroes' estimate off the T4s (#335, game 101)", function()
	local R = rules()
	-- t=1107: need=13 in a 19s window, read on the barracks. 13 is under 0.75 * 19 = 14.25, so the margin alone does
	-- not stop it: the barracks read has to go.
	T.eq((R.BaseFirstFits(5190, 3834, 19, false)), true, "the barracks read still fits the margin")
	-- Five heroes at 18 min: about 60 damage per hit after the T4's armor, one hit per second each (a guess for the
	-- test; the game reads GetAttackDamage, GetActualIncomingDamage and GetSecondsPerAttack).
	local hits = {}
	for i = 1, 5 do
		hits[i] = { damage = 60, secondsPerAttack = 1 }
	end
	local estimate = R.HeroBuildingDmg5s(hits)
	T.near(estimate, 1500, 0.001, "5 heroes x 60 per second x 5s")
	local fits, need, why = R.BaseFirstFits(5190, estimate, 19, false)
	T.eq(fits, false, "both T4s (5190 HP) in a 19s window at 300 per second: short")
	T.eq(why, "short")
	T.ok(need > 0.75 * 19, "need: " .. tostring(need))
	-- Game 101 35:00 (t=2097): hpLeft=2533, window=44: the go took both T4s before the first respawn. It still fits
	-- at the same 300 per second (need about 14 <= 33).
	T.eq((R.BaseFirstFits(2533, estimate, 44, true)), true, "the t=2097 go still fits")
	-- The margin: a need just under the window no longer fits.
	T.eq((R.BaseFirstFits(5000, 1250, 27, true)), false, "need 26 in a 27s window: short (26 > 20.25)")
	T.eq((R.BaseFirstFits(5000, 1250, 35, true)), true, "need 26 in a 35s window: fits (26 <= 26.25)")
	-- No heroes near: no estimate, so the unmeasured rule (a hit barracks is kept).
	T.eq(R.HeroBuildingDmg5s({}), 0, "nobody near")
	T.eq(select(3, R.BaseFirstFits(5000, R.HeroBuildingDmg5s({}), 30, true)), "unmeasured")
	-- A zero-damage entry (a disarmed or unseen hero) adds nothing; a very fast attack is capped at 10 per second.
	T.near(
		R.HeroBuildingDmg5s({ { damage = 0, secondsPerAttack = 1 }, { damage = 10, secondsPerAttack = 0 } }),
		500,
		0.001
	)
end)

-- #335: the measured T4 loss only while the team hits a T4. Game 101 t=1835-1912: the T4s lost about 13 HP/s (65 per
-- 5s) to creeps while the bots hit other buildings; read as the team's damage it would make base-first `short` forever.
T.test("base-first reads the T4 loss only while the team hits a T4 for 5s (#335, game 101)", function()
	local R = rules()
	-- measured, hitters, hittersFor, heroesNear, estimate
	local dmg5s, src = R.BaseDamageSource(65, 0, 0, 5, 1500)
	T.eq(src, "estimate", "creeps chipping a T4, no ally on it")
	T.eq(dmg5s, 1500)
	T.eq((R.BaseFirstFits(3732, dmg5s, 40, false)), true, "the chip read does not block a 40s window")
	dmg5s, src = R.BaseDamageSource(1370, 4, 3, 5, 1500)
	T.eq(src, "estimate", "four on the T4 for 3s: the first swings are not a full read")
	dmg5s, src = R.BaseDamageSource(1370, 4, 5, 5, 1500)
	T.eq(src, "measured", "four on the T4 for 5s")
	T.eq(dmg5s, 1370)
	T.eq(select(2, R.BaseDamageSource(1370, 2, 8, 5, 1500)), "estimate", "two of five near: under half the team")
	T.eq(select(2, R.BaseDamageSource(1370, 2, 8, 3, 1500)), "measured", "two of three near")
	T.eq(select(2, R.BaseDamageSource(0, 4, 8, 5, 1500)), "estimate", "no HP lost: the estimate")
	T.eq(R.BaseDamageSource(0, 0, 0, 0, nil), 0, "nobody near, nothing measured")
end)

-- #335, game 102 t=1574-1575: `src=estimate-raw dmg5s=3433` (the heroes' raw attack, the T4 read no damage after its
-- armor) said fits, and one second later the plain estimate read 953 (`short`). A raw read is unknown, never fits.
T.test("base-first: a raw estimate never fits (#335, game 102)", function()
	local R = rules()
	local fits, need, why = R.BaseFirstFits(3266, 3433, 27, true, true)
	T.eq(fits, false, "t=1574: raw 3433 in a 27s window does not fit")
	T.eq(why, "raw")
	T.eq(need, nil, "no time needed from a raw read")
	-- t=1594: barracksHit=false, raw. The unmeasured rule would have said true; raw stays false.
	T.eq((R.BaseFirstFits(3266, 3121, 7, false, true)), false, "raw with no barracks hit")
	T.eq((R.BaseFirstFits(3266, 0, 45, false, true)), false, "raw with no damage read either")
	T.eq(R.BaseTowerCost(1.8, 2, 0.8, 5, false), 1.8, "a raw read keeps the barracks first")
	-- Nothing left to take still fits (no T4 and no Ancient HP).
	T.eq((R.BaseFirstFits(0, 3433, 27, true, true)), true, "nothing left")
	-- Not raw: as before.
	T.eq((R.BaseFirstFits(3266, 3433, 27, true, false)), true, "a real 3433 read fits a 27s window")
end)

-- #335, game 103 31:50-32:14: the window's target became the T4 from base-first, but Lina and Death Prophet hit a
-- scratched `badguys_melee_rax_top` for 20s. A base-first window takes a T4, the Ancient, or a nearly dead barracks.
T.test("base-first window: no scratched barracks (#335, game 103)", function()
	local R = rules()
	T.eq((R.BaseFirstWindowAllows("npc_dota_badguys_tower4", 0.9)), true, "a T4")
	T.eq((R.BaseFirstWindowAllows("npc_dota_badguys_fort", 1)), true, "the Ancient")
	local allowed, why = R.BaseFirstWindowAllows("npc_dota_badguys_melee_rax_top", 0.95)
	T.eq(allowed, false, "t=1915: a scratched melee barracks is skipped")
	T.eq(why, "base-first")
	T.eq((R.BaseFirstWindowAllows("npc_dota_badguys_range_rax_mid", 0.6)), false, "a barracks at 60%")
	T.eq(select(2, R.BaseFirstWindowAllows("npc_dota_badguys_range_rax_mid", 0.2)), "rax-low", "a barracks at 20%")
	T.eq((R.BaseFirstWindowAllows("npc_dota_badguys_tower3_mid", 0.1)), false, "another lane's T3")
	T.eq((R.BaseFirstWindowAllows(nil, 0.1)), false, "no name")
end)

-- #501, live game 5282e6b 60:14: `base-first-check fits=true need=19 window=41 dmg5s=1964 hpLeft=5200 t4=2` took
-- Dire's T4s over the standing mid barracks with no Radiant creep at them; in 19s the group took 1201 HP off them.
-- The maintainer: barracks first; a T4 first only when the window ends the game (both T4s and the Ancient) with our
-- creeps at a T4, or when no barracks stands. T4 2600 HP, Ancient 4500 (npc_units.txt); backdoor_protection_in_base
-- radius 900, regen_rate 90, activation_time 15 (npc_abilities.txt).
T.test("base-first: barracks first unless the window ends the game with creeps at a T4 (#501)", function()
	local R = rules()
	T.eq(R.BACKDOOR_RADIUS, 900)
	T.eq(R.BACKDOOR_REGEN, 90)
	T.eq(R.BACKDOOR_ACTIVATION, 15)
	local bare = { { hp = 2600, covered = false }, { hp = 2600, covered = false } }
	local fits, need, why = R.BaseFirstFits(5200 + 4500, 1964, 41, false, false, {
		towers = bare,
		ancientHp = 4500,
		covered = 0,
		barracksStanding = true,
	})
	T.eq(fits, false, "60:14: no creep of ours at either T4 and the mid barracks stands")
	T.eq(why, "backdoor")
	T.eq(need, nil)
	-- The same read with our wave at both T4s: 9700 HP at 392.8 per second is 24.7s, plus the walk, in 45s (33.75).
	local covered = { { hp = 2600, covered = true }, { hp = 2600, covered = true } }
	local base = { towers = covered, ancientHp = 4500, covered = 2, barracksStanding = true }
	fits, need, why = R.BaseFirstFits(9700, 1964, 45, false, false, base)
	T.eq(fits, true, "creeps at the T4s and a window for the T4s and the Ancient")
	T.eq(why, "fits")
	T.near(need, 9700 / (1964 / 5) + R.BASE_FIRST_WALK, 0.001, "the Ancient is in the time needed")
	-- Without the Ancient this read needed 19s, under three quarters of a 30s window (22.5); with it, 30.7s is not.
	T.eq((R.BaseFirstFits(5200, 1964, 30, false)), true, "the old rule: both T4s only")
	T.eq(select(3, R.BaseFirstFits(9700, 1964, 30, false, false, base)), "short", "the T4s and the Ancient: short")
	-- The real loss, 1201 in 19s (63 per second, 316 per 5s, measured): far too slow.
	base.measured = true
	T.eq(select(3, R.BaseFirstFits(9700, 316, 41, true, false, base)), "short", "the measured 63 per second")
end)

T.test("base-first: the T4 regen when no creep of ours is near (#501)", function()
	local R = rules()
	-- Backdoor protection stays off for 15s after the last creep.
	T.eq(R.BackdoorOff(0, nil), false, "no creep ever seen")
	T.eq(R.BackdoorOff(3, nil), true, "creeps there now")
	T.eq(R.BackdoorOff(0, 10), true, "the wave died 10s ago")
	T.eq(R.BackdoorOff(0, 15), false, "15s without a creep: on again")
	-- Each bare T4 takes 90 less per second; a covered one and the Ancient the full damage.
	local towers = { { hp = 2600, covered = false }, { hp = 2600, covered = true } }
	T.near(R.BaseFallSeconds(towers, 4500, 300, false), 2600 / 210 + 2600 / 300 + 4500 / 300, 0.001, "one bare T4")
	-- A measured read already has the regen in it.
	T.near(R.BaseFallSeconds(towers, 4500, 300, true), 9700 / 300, 0.001, "measured: no second regen")
	-- A T4 that regenerates as fast as it is hit never falls.
	T.eq(R.BaseFallSeconds({ { hp = 2600, covered = false } }, 4500, 90, false), nil, "90 per second on a bare T4")
	T.eq(R.BaseFallSeconds(towers, 4500, 0, false), nil, "no damage")
	-- No barracks left: no backdoor rule, but the regen is in the time: 2 x 2600 / 303 + 4500 / 393 + 6 = 34.6 in a
	-- 41s window (30.75) is short; with no regen it would have been 30.7 (fits).
	local bare = { { hp = 2600, covered = false }, { hp = 2600, covered = false } }
	local fits, need, why = R.BaseFirstFits(9700, 1965, 41, false, false, {
		towers = bare,
		ancientHp = 4500,
		covered = 0,
		barracksStanding = false,
	})
	T.eq(fits, false, "no barracks, both T4s regenerate")
	T.eq(why, "short")
	T.near(need, 5200 / 303 + 4500 / 393 + R.BASE_FIRST_WALK, 0.001)
	T.eq(select(3, R.BaseFirstFits(9700, 400, 60, false, false, { towers = bare, covered = 0 })), "short", "80/s")
	-- One T4 covered is enough to lift the backdoor rule (the team takes that one first).
	local one = { towers = towers, ancientHp = 4500, covered = 1, barracksStanding = true }
	T.eq(select(3, R.BaseFirstFits(9700, 2500, 60, false, false, one)), "fits", "one T4 has our creeps")
	-- Both T4s down: the Ancient alone, no backdoor rule (no live T4).
	local ancientOnly = { towers = {}, ancientHp = 3000, covered = 0, barracksStanding = true }
	T.eq(select(3, R.BaseFirstFits(3000, 1500, 30, true, false, ancientOnly)), "fits", "the Ancient after the T4s")
end)

T.test("base-first: with a barracks standing, no damage read or no window keeps the barracks (#501)", function()
	local R = rules()
	local towers = { { hp = 2600, covered = true }, { hp = 2600, covered = true } }
	local standing = { towers = towers, ancientHp = 4500, covered = 2, barracksStanding = true }
	local fits, _, why = R.BaseFirstFits(9700, 0, 45, false, false, standing)
	T.eq(fits, false, "no damage read, an untouched barracks stands")
	T.eq(why, "no-end")
	fits, _, why = R.BaseFirstFits(9700, 2500, nil, false, false, standing)
	T.eq(fits, false, "no window")
	T.eq(why, "no-end")
	-- No barracks left: the old unmeasured / no-window answers.
	local none = { towers = towers, ancientHp = 4500, covered = 2, barracksStanding = false }
	T.eq((R.BaseFirstFits(9700, 0, 45, false, false, none)), true, "unmeasured, no barracks")
	T.eq(select(3, R.BaseFirstFits(9700, 0, 45, false, false, none)), "unmeasured")
	T.eq((R.BaseFirstFits(9700, 2500, nil, false, false, none)), true, "no window, no barracks")
	T.eq(select(3, R.BaseFirstFits(9700, 2500, nil, false, false, none)), "no-window")
	-- raw and nothing-left keep their place ahead of the new rules.
	T.eq(select(3, R.BaseFirstFits(9700, 3433, 27, true, true, standing)), "raw")
	T.eq(select(3, R.BaseFirstFits(0, 0, nil, true, false, standing)), "fits")
	-- The cost: anything but fits keeps the barracks first.
	T.eq(R.BaseTowerCost(1.8, 1, 0.8, 5, fits), 1.8)
end)
