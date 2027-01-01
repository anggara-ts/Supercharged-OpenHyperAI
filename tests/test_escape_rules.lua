-- bots/lib/systems/escape_rules.lua (#36): escape direction, Jaunt side check, lane Orb spare mana.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_puck" })
	return require(GetScriptDirectory() .. "/lib/systems/escape_rules")
end

T.test("escape rules: away from the enemies, toward home", function()
	local R = load()
	-- No enemy: straight home.
	local x, y = R.Direction(0, 0, {}, -1000, 0)
	T.near(x, -1, 0.001, "home x")
	T.near(y, 0, 0.001, "home y")
	-- An enemy north of her, home west: the jump goes south-west, away from the enemy.
	x, y = R.Direction(0, 0, { { x = 0, y = 500 } }, -1000, 0)
	T.ok(y < 0, "away from the enemy (south)")
	T.ok(x < 0, "and toward home (west)")
	-- Game 064, 43:23: the enemy on the home side. The jump must not go into them.
	x = R.Direction(0, 0, { { x = -400, y = 0 } }, -5000, 0)
	T.ok(x > 0, "enemy between her and home: away from the enemy first")
	-- The nearest enemy counts most.
	x = R.Direction(0, 0, { { x = 300, y = 0 }, { x = -1500, y = 0 } }, 0, 5000)
	T.ok(x < 0, "away from the near one, not the far one")
end)

T.test("escape rules: a Jaunt only to an orb on the escape side", function()
	local R = load()
	T.eq(R.IsOnEscapeSide(0, 0, -800, 100, -1, 0), true, "orb ahead on the escape path")
	T.eq(R.IsOnEscapeSide(0, 0, 800, 100, -1, 0), false, "orb behind her (game 064, t=2600)")
end)

T.test("escape rules: lane Orb harass on spare mana", function()
	local R = load()
	-- Datafeed hero 13: Orb 90 mana, 12s cooldown at rank 1; Rift 100.
	T.eq(R.SpareManaOrb(380, 400, 1.5, 90, 100, 12), true, "nearly full")
	T.eq(R.SpareManaOrb(250, 400, 8, 90, 100, 12), true, "regen pays the orb back over its cooldown")
	T.eq(R.SpareManaOrb(250, 400, 1.5, 90, 100, 12), false, "neither")
	T.eq(R.SpareManaOrb(180, 190, 8, 90, 100, 12), false, "no Rift mana left after the orb")
	T.eq(R.SIPHON_BREAK, 750, "Spirit Siphon breaks at 500 + 250")
end)

T.test("escape rules: no lane Orb harass next to a hero or when hurt (game 067, 3:55)", function()
	local R = load()
	T.eq((R.OrbHarassSafe(0.72, 895)), false, "game 067: Death Prophet 895 away")
	T.eq(select(2, R.OrbHarassSafe(0.72, 895)), "threat", "why=threat")
	T.eq(select(2, R.OrbHarassSafe(0.65, nil)), "hp", "under 70% HP")
	T.eq((R.OrbHarassSafe(0.9, 950)), true, "the nearest hero past 900")
	T.eq((R.OrbHarassSafe(0.9, nil)), true, "no hero near")
end)

T.test("escape rules: no TP while siphoned or next to a hitter (game 067, 4:05)", function()
	local R = load()
	T.eq(select(2, R.HoldTp(true, nil)), "siphoned", "siphoned")
	T.eq(select(2, R.HoldTp(false, 82)), "hit-near", "game 067: Death Prophet 82 away hit her")
	T.eq((R.HoldTp(false, 760)), false, "past the break distance")
	T.eq((R.HoldTp(false, nil)), false, "nobody hit her")
end)

T.test("escape rules: no TP while Roshan, a tower or creeps hit her, or with the exit Orb out (#191)", function()
	local R = load()
	T.eq(select(2, R.HoldTp(false, nil, { exitOrb = true, hp = 0.14 })), "exit-orb", "game 074 t=6323: exit Orb out")
	T.eq(select(2, R.HoldTp(false, nil, { roshan = true, hp = 0.09 })), "roshan", "game 073 t=2379: in the pit")
	T.eq(select(2, R.HoldTp(false, nil, { towerAge = 0.4, hp = 0.9 })), "tower", "a tower hit her, any HP")
	T.eq((R.HoldTp(false, nil, { towerAge = 2.0, hp = 0.9 })), false, "the tower hit is old")
	T.eq(select(2, R.HoldTp(false, nil, { unitAge = 0.7, hp = 0.14 })), "units", "game 074 t=6323: 4 creeps on her")
	T.eq((R.HoldTp(false, nil, { unitAge = 0.7, hp = 0.8 })), false, "creeps at 80% HP: TP is fine")
	T.eq((R.HoldTp(false, nil, { unitAge = 2.0, hp = 0.1 })), false, "out of the creeps for 2s")
	T.eq((R.HoldTp(false, nil, {})), false, "nothing on her")
	T.eq(select(2, R.HoldTp(false, 82, { exitOrb = true })), "hit-near", "a hero hitter comes first")
end)

T.test("escape rules: hit age without the Phase Shift's time (#191, games 073 / 074)", function()
	local R = load()
	T.eq(R.HitAge(10, nil, nil, nil), nil, "never hit")
	T.near(R.HitAge(10, 9, nil, nil), 1, 0.001, "no shift")
	-- Game 074: creeps on her, shift at 6319.0 for 3.25s, TP rule at 6323.
	T.near(R.HitAge(6323, 6318.9, 6319.0, 6322.25), 0.85, 0.001, "the shift's 3.25s do not count")
	T.near(R.HitAge(6321, 6318.9, 6319.0, 6322.25), 0.1, 0.001, "inside the shift")
	-- The hit stamped 0.5s into the shift (the damage read looks 0.5s back): the age starts at the shift end.
	T.near(R.HitAge(6323, 6319.5, 6319.0, 6322.25), 0.75, 0.001, "a stamp inside the shift")
	T.near(R.HitAge(6322, 6319.5, 6319.0, 6322.25), 0, 0.001, "still in the shift")
	-- A shift long after the hit: a plain age.
	T.near(R.HitAge(20, 10, 15, 17.5), 10, 0.001, "shift started 5s after the hit")
	-- A hit after an old shift: a plain age.
	T.near(R.HitAge(20, 19, 10, 12.5), 1, 0.001, "hit after the shift")
end)

T.test("puck: an enemy tower on her is found (#191: Fu.IsValid is false for buildings)", function()
	T.stub.reset({ hero = "npc_dota_hero_puck", slot = 2 })
	local ok, X = T.stub.load("bots/heroes/hero_puck")
	T.ok(ok, "hero_puck loads: " .. tostring(X))
	local bot = T.stub.bot
	local here = bot:GetLocation()
	local function tower(dx, target)
		local unit = T.stub.newUnit({
			name = "npc_dota_badguys_tower1_mid",
			team = TEAM_DIRE,
			loc = Vector(here.x + dx, here.y, 0),
			hero = false,
		})
		unit.IsBuilding = function()
			return true
		end
		unit.GetAttackRange = function()
			return 700
		end
		unit.GetAttackTarget = function()
			return target
		end
		return unit
	end
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	local onHer = tower(400, bot)
	T.eq(Fu.IsValid(onHer), false, "Fu.IsValid rejects a building (the old check)")
	T.eq(Fu.IsValidBuilding(onHer), true, "Fu.IsValidBuilding takes it")
	bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and { onHer } or {}
	end
	local found, dist, range = X.TowerOnHer()
	T.ok(found == onHer, "the tower targeting her is found")
	T.near(dist, 400, 1, "its distance")
	T.eq(range, 700, "its range")
	local far = tower(2000, bot)
	bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and { far } or {}
	end
	local none, note = X.TowerOnHer()
	T.eq(none, nil, "a tower 2000 away is not on her")
	T.eq(note, "out", "note out")
	bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and { tower(400, nil) } or {}
	end
	local _, noteOther = X.TowerOnHer()
	T.eq(noteOther, "other", "a tower in range on nobody")
	-- Game 087, t=29: the Dire mid T2, invulnerable while its T1 stands, shot her; found=no why=none.
	local protected = tower(400, bot)
	protected.IsInvulnerable = function()
		return true
	end
	T.eq(Fu.IsValidBuilding(protected), false, "Fu.IsValidBuilding rejects an invulnerable tower (the 087 check)")
	bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and { protected } or {}
	end
	local foundProtected = X.TowerOnHer()
	T.ok(foundProtected == protected, "an invulnerable tower targeting her is found")
	local dead = tower(400, bot)
	dead.IsAlive = function()
		return false
	end
	bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and { dead } or {}
	end
	T.eq((X.TowerOnHer()), nil, "a dead tower is not")
end)

T.test("escape rules: Phase Shift at low HP while hit (game 067, 42:07; game 068)", function()
	local R = load()
	T.eq(R.LowHpPhase(0.05, 0, false, 3), "low-hp-units", "zombies attacking her")
	T.eq(R.LowHpPhase(0.05, 0, true, 0), "low-hp-units", "a creep hit")
	T.eq(R.LowHpPhase(0.18, 0.03, true, 1), "low-hp-units", "game 068 t=810")
	T.eq(R.LowHpPhase(0.10, 0.15, false, 0), "low-hp-hit", "game 068 t=2656: hero damage only")
	T.eq(R.LowHpPhase(0.12, 0.14, false, 0), "low-hp-hit", "game 068 t=2666")
	T.eq(R.LowHpPhase(0.12, 0, false, 0), nil, "low but nobody hits her")
	T.eq(R.LowHpPhase(0.3, 0.1, true, 4), nil, "over 20%")
	T.eq(R.IsLowHpWhy("low-hp-hit"), true, "low-hp-hit")
	T.eq(R.IsLowHpWhy("hero"), false, "hero")
end)

T.test("escape rules: the wait for the hold (game 068, t=3499)", function()
	local R = load()
	T.eq(R.PhaseMaxWait("dodge-linear", false), 0.2, "a dodge")
	T.eq(R.PhaseMaxWait("low-hp-units", true), 0.2, "game 068 t=810: retreat mode throughout")
	T.eq(R.PhaseMaxWait("low-hp-units", false), 0.4, "game 068 t=3499: defend mode, take the hold first")
	T.eq(R.PhaseMaxWait("low-hp-hit", false), 0.4, "low-hp-hit outside retreat")
	T.eq(R.PhaseMaxWait("hero", true), 0.4, "a hero shift")
	T.eq(R.PhaseMaxWait(nil, true), 0.4, "no why")
	T.eq(R.PhaseWantFresh(0.2, 0.4), true, "inside the wait")
	T.eq(R.PhaseWantFresh(0.65, 0.4), true, "the 0.3s grace")
	T.eq(R.PhaseWantFresh(3.77, 0.4), false, "game 068 t=2453: a 3.77s-old wait is not this dodge's")
	T.eq(R.PhaseWantFresh(nil, 0.4), false, "no wait")
	T.eq(R.PhaseWantFresh(0.45, nil), true, "no cap yet: 0.4")
end)

T.test("escape rules: escape shifts throw the Orb first and Jaunt out (game 068)", function()
	local R = load()
	T.eq(R.IsEscapeShift("hero", true, 0.69), true, "game 068 t=2326: from retreat mode")
	T.eq(R.IsEscapeShift("hero", false, 0.35), true, "game 068 t=2785: 35% HP")
	T.eq(R.IsEscapeShift("hero", false, 0.94), false, "a fight at 94% HP")
	T.eq(R.IsEscapeShift("dodge-linear", true, 0.2), false, "a dodge never waits for the Orb")
	T.eq(R.IsEscapeShift("low-hp-units", false, 0.05), true, "low HP")
	T.eq(R.IsEscapeShift("siphon", false, 0.8), true, "siphon")
	T.eq(R.PhaseOrbFirst(true, true, true, false, false), true, "all ready")
	T.eq(R.PhaseOrbFirst(true, true, true, true, false), false, "game 068 t=2074: rooted, Jaunt can't go")
	T.eq(R.PhaseOrbFirst(true, false, true, false, false), false, "Orb down")
	T.eq(R.PhaseOrbFirst(true, true, true, false, true), false, "an Orb is out already")
	T.eq(R.PhaseOrbFirst(false, true, true, false, false), false, "not an escape")
	-- Orb 1950 / 750 = 2.6s (datafeed hero 13); shift 2.5s at rank 3, 3.25s at rank 4.
	T.eq(R.ShiftJauntNow(0.3, 2.5, 0.5, 2.6, true), false, "0.3s in, a stun due, Orb flying: wait")
	T.eq(R.ShiftJauntNow(0.6, 2.5, 0.8, 2.6, true), true, "after 0.5s: early even with something due")
	T.eq(select(2, R.ShiftJauntNow(0.2, 1.0, 0.35, 2.6, false)), "early", "nothing due: early from 0.15s")
	T.eq(R.ShiftJauntNow(0.1, 1.0, 0.25, 2.6, false), false, "too soon after the order")
	T.eq(select(2, R.ShiftJauntNow(2.3, 2.5, 2.5, 2.6, true)), "end", "the shift's last 0.2s")
	T.eq(select(2, R.ShiftJauntNow(2.2, 3.25, 2.35, 2.6, true)), "orb-end", "rank 4: before the Orb ends")
	T.eq(R.ShiftJauntNow(0.4, 3.25, nil, 2.6, true), false, "Orb time unknown, a stun due")
	T.eq(select(2, R.ShiftJauntNow(3.1, 3.25, nil, nil, true)), "end", "unknown Orb, shift ending")
end)

T.test(
	"escape rules: no offensive Rift when hurt, outnumbered or right after an escape shift (games 068-069)",
	function()
		local R = load()
		T.eq(R.OffensiveRiftBlocked(0.5, true, 0.58, 2, 2), true, "game 068 t=2329: after an escape shift")
		T.eq(select(2, R.OffensiveRiftBlocked(0.5, true, 0.58, 2, 2)), "after-shift", "why after-shift")
		T.eq(select(2, R.OffensiveRiftBlocked(0.2, false, 0.88, 2, 1)), "outnumbered", "game 068 t=2456: 2 vs her")
		T.eq(select(2, R.OffensiveRiftBlocked(nil, false, 0.26, 2, 3)), "hurt", "game 068 t=2788: 26% HP")
		T.eq(select(2, R.OffensiveRiftBlocked(nil, false, 0.6, 3, 2)), "outnumbered", "game 069: 60% HP into 3 heroes")
		T.eq((R.OffensiveRiftBlocked(nil, false, 0.9, 2, 3)), false, "healthy, not outnumbered")
		T.eq((R.OffensiveRiftBlocked(2.5, true, 0.8, 1, 2)), false, "the after-shift block is over")
		T.eq((R.OffensiveRiftBlocked(nil, false, 0.3, 0, 1)), false, "hurt but no enemy hero near")
	end
)

T.test("escape rules: the Orb stays for the escape, the exit Jaunt needs a real way out (game 069)", function()
	local R = load()
	T.eq(R.KeepOrbForEscape(0.45, 2), true, "under 50% with enemies near")
	T.eq(R.KeepOrbForEscape(0.45, 0), false, "no enemy hero near")
	T.eq(R.KeepOrbForEscape(0.7, 3), false, "healthy")
	-- Orb thrown with the shift: it leaves about 0.05s before the shift order, so at the shift's end it has flown
	-- 750 x (duration + 0.05) of path; ranks 3-4 hit the Orb's end first (2.6s, 1950). Datafeed hero 13.
	T.near(R.ExitJauntNeed(750 * 1.05), 590.6, 0.1, "rank 1 (1.0s): 787 of path, need 591, not 900")
	T.eq(R.ExitJauntNeed(750 * 1.8), 900, "rank 2 (1.75s): 1350 of path, capped at 900")
	T.eq(R.ExitJauntNeed(1950), 900, "ranks 3-4: the Orb's whole 1950")
	T.eq(R.ExitJauntNeed(200), 400, "just thrown: the 400 floor")
	T.eq(R.ExitJauntNeed(nil), 900, "Orb time unknown")
	local need1 = R.ExitJauntNeed(750 * 1.05)
	T.eq((R.ExitJauntOk(700, need1, true, 0, 2, 300, 1000, 150)), true, "rank 1: 700 away, 700 more from the enemy")
	T.eq((R.ExitJauntOk(700, 900, true, 0, 2, 300, 1000, 150)), false, "the old fixed 900 never passed at rank 1")
	T.eq(select(2, R.ExitJauntOk(532, 900, true, 1, 3, 320, 628, 550)), "near", "game 069 t=2547: 532 away")
	T.eq(select(2, R.ExitJauntOk(2054, 900, false, 0, 3)), "wrong-side", "game 069 t=922")
	T.eq(select(2, R.ExitJauntOk(1400, 900, true, 2, 2)), "crowded", "as many enemies at the Orb")
	T.eq(select(2, R.ExitJauntOk(1000, 900, true, 0, 2, 300, 600, 150)), "no-gain", "only 300 farther from the enemy")
	T.eq(select(3, R.ExitJauntOk(1000, 900, true, 0, 2, 300, 600, 150)), 300, "gain = 600 - 300")
	T.eq(select(2, R.ExitJauntOk(1000, 900, true, 0, 2, 100, 700, 600)), "in-range", "inside a ranged hero's 600 + 200")
	T.eq((R.ExitJauntOk(1400, 900, true, 0, 3, 300, 1500, 600)), true, "far, home side, clear, out of range")
	T.eq((R.ExitJauntOk(1400, 900, true, 0, 0)), true, "nobody near: distance only")
end)

T.test("escape rules: a dodge waits for the hold it asked for (game 069, t=761 / 830)", function()
	local R = load()
	T.eq(R.PhaseDodgeNow(0.30, false), false, "game 069 t=830: tti 0.30, hold not up: wait a think")
	T.eq(R.PhaseDodgeNow(0.30, true), true, "hold up: cast")
	T.eq(R.PhaseDodgeNow(0.20, false), true, "game 069 t=761: tti 0.20, no time left")
	T.eq(R.AskDodgeHold(true, nil), true, "Nyx casting Impale at her")
	T.eq(R.AskDodgeHold(false, 0.6), true, "a stun flying at her")
	T.eq(R.AskDodgeHold(false, 1.4), false, "far off")
	T.eq(R.AskDodgeHold(false, nil), false, "nothing")
end)

T.test("escape rules: a close dodge Phase Shift goes out at once (game 067, t=3039)", function()
	local R = load()
	T.eq(R.PhaseDodgeNow(0.15), true, "game 067: Impale close, no hold: cast")
	T.eq(R.PhaseDodgeNow(0.5, true), false, "time for the hold")
	T.eq(R.PhaseDodgeNow(nil), false, "unknown time: keep the wait")
	T.eq(R.PhaseDodgeResult(0.0, 0.20), "cast", "cast in the same think")
	T.eq(R.PhaseDodgeResult(0.21, 0.20), "late", "game 067: waited 0.2s, hit at 0.20")
	T.eq(R.PhaseDodgeResult(0.2, nil), "cast", "unknown time")
end)

T.test("escape rules: the escape heads toward safety, bent away from threats (game 071, 34:06)", function()
	local R = load()
	local function homeDist(x, y, hx, hy)
		return math.sqrt((hx - x) * (hx - x) + (hy - y) * (hy - y))
	end
	-- Game 071 t=2046: Puck (Radiant) at about -1400,5880, Undying 106 away on the home side, our fountain about
	-- -6750,-6250 (home 13315). The old Direction sent the exit Orb to 165,5752: 547 farther from home.
	local bx, by, hx, hy = -1400, 5880, -6750, -6250
	local undying = { x = -1490, y = 5825 }
	local dx, dy, how = R.SafeDirection(bx, by, { undying }, hx, hy, 1600)
	local before = homeDist(bx, by, hx, hy)
	local after = homeDist(bx + dx * 1600, by + dy * 1600, hx, hy)
	T.ok(after < before, "1600 jump gets closer to home: " .. before .. " -> " .. after)
	T.eq(how, "bent", "bent off the home line around Undying")
	local ux, uy = undying.x - bx, undying.y - by
	T.ok(dx * ux + dy * uy <= 0, "does not move toward Undying")
	local oldX, oldY = R.Direction(bx, by, { undying }, hx, hy)
	T.ok(homeDist(bx + oldX * 1600, by + oldY * 1600, hx, hy) > before, "the old rule went farther from home")
	-- Nobody near: straight to safety.
	local sx, sy, sHow = R.SafeDirection(0, 0, {}, -1000, 0, 1000)
	T.near(sx, -1, 1e-6, "straight west")
	T.near(sy, 0, 1e-6, "no bend")
	T.eq(sHow, "safe", "safe")
	-- An enemy 300 ahead on the home line, far enough to go round: bent, still closer to home.
	local rx, ry, rHow = R.SafeDirection(0, 0, { { x = -600, y = 0 } }, -3000, 0, 1600)
	T.eq(rHow, "bent", "round the enemy on the home line")
	T.ok(rx < 0, "still toward home")
	-- Enemies on every side of the home cone: only then away.
	local ring = {}
	for deg = 0, 345, 15 do
		ring[#ring + 1] = { x = math.cos(math.rad(deg)) * 200, y = math.sin(math.rad(deg)) * 200 }
	end
	local _, _, ringHow = R.SafeDirection(0, 0, ring, -3000, 0, 1600)
	T.eq(ringHow, "fallback", "surrounded: the old rule")
end)

T.test("escape rules: escape Rift and moving out of a wave (game 071, 34:04-34:15)", function()
	local R = load()
	T.eq(R.EscapeRiftNow(0.14, false, 6, false), true, "game 071 t=2049: 14% HP, 6 units on her")
	T.eq(R.EscapeRiftNow(0.2, true, 0, false), true, "a hero on her")
	T.eq(R.EscapeRiftNow(0.2, true, 0, true), false, "a Jaunt out is ready")
	T.eq(R.EscapeRiftNow(0.6, true, 6, false), false, "healthy")
	T.eq(R.EscapeRiftNow(0.2, false, 1, false), false, "one creep")
	T.eq(R.MoveOutInsteadOfShift("low-hp-units", false, false, true), true, "game 071 t=2051: units only, Rift ready")
	T.eq(R.MoveOutInsteadOfShift("low-hp-units", true, false, true), false, "game 071 t=2044: hero hit too: shift")
	T.eq(R.MoveOutInsteadOfShift("low-hp-units", false, true, true), false, "a stun due: shift")
	T.eq(R.MoveOutInsteadOfShift("low-hp-units", false, false, false), false, "no way out: shift")
	T.eq(R.MoveOutInsteadOfShift("low-hp-hit", false, false, true), false, "low-hp-hit stays a shift")
end)

T.test("escape rules: the escape-low Rift waits for the hold, then holds its cast point (game 091, t=1594)", function()
	local R = load()
	local holdFor = 0.1 + R.CAST_ORDER_SLACK + 0.2
	-- Game 091: ordered every think in Valve's retreat mode, every order cut. Now: wait for the outpost hold.
	T.eq(R.EscapeRiftStep(0, 0, false, nil, holdFor, false), "wait", "first think in retreat mode: ask for the hold")
	T.eq(R.EscapeRiftStep(0.13, 0, true, nil, holdFor, false), "order", "the hold is the active mode: order")
	T.eq(R.EscapeRiftStep(R.LOW_RIFT_WAIT, 0, false, nil, holdFor, false), "order", "the wait ran out: order anyway")
	T.eq(R.EscapeRiftStep(0.2, 0, true, 0.05, holdFor, false), "hold", "in its cast point: no new order")
	T.eq(R.EscapeRiftStep(0.3, 0, true, 0.15, holdFor, true), "cast", "its cooldown started: the Rift went out")
	T.eq(R.EscapeRiftStep(0.8, 0, true, holdFor + 0.01, holdFor, false), "order", "cut anyway: one more order")
	T.eq(R.EscapeRiftStep(R.LOW_RIFT_GIVEUP, 0, true, holdFor + 0.1, holdFor, false), "timeout", "give up")
	T.eq(R.EscapeRiftStep(R.LOW_RIFT_GIVEUP + 0.2, 0, true, 0.3, holdFor, false), "hold", "a held order ends first")
	T.eq(R.EscapeRiftStep(R.LOW_RIFT_STALE + 20, 30, false, 30, holdFor, false), "stale", "open since her death")
	T.eq(R.EscapeRiftStep(R.LOW_RIFT_STALE + 20, 30, false, 30, holdFor, true), "stale", "stale before a later cast")
	T.eq(R.EscapeRiftStep(0.7, R.LOW_RIFT_LAPSE + 0.1, false, nil, holdFor, false), "lapsed", "no longer wanted")
	-- Game 092: want not refreshed, hold up, 0.60s in, no order yet -> the old tick lapsed it.
	-- Refreshed want (sinceWanted 0) with the hold up is an order, and the tick issues it.
	T.eq(R.EscapeRiftStep(0.6, 0.6, true, nil, holdFor, false), "lapsed", "game 092: stale want lapses at 0.60s")
	T.eq(R.EscapeRiftStep(0.6, 0, true, nil, holdFor, false), "order", "game 092: hold up and the want refreshed")
	T.eq(R.LowRiftIssueFromTick("order", true), true, "the top of the think issues it")
	T.eq(R.LowRiftIssueFromTick("order", false), false, "silenced or inside a shift: not yet")
	T.eq(R.LowRiftIssueFromTick("wait", true), false, "still waiting for the hold")
	T.eq(R.LowRiftIssueFromTick("lapsed", true), false, "already given up")
end)

T.test("escape rules: an Orb in flight makes the shift an escape, and one escape is kept", function()
	local R = load()
	T.eq(R.OrbFlightEscapeShift(true, 0.1, 2, 1), true, "orb out, HP falling, 2 vs her")
	T.eq(R.OrbFlightEscapeShift(true, 0.1, 3, 1), true, "3 enemies, alone")
	T.eq(R.OrbFlightEscapeShift(true, 0.1, 3, 2), true, "3 enemies, her and one ally: still one ahead")
	T.eq(R.OrbFlightEscapeShift(true, 0.1, 2, 2), false, "an ally there and not one ahead")
	T.eq(R.OrbFlightEscapeShift(true, 0.01, 3, 1), false, "HP not really falling")
	T.eq(R.OrbFlightEscapeShift(false, 0.2, 3, 1), false, "no Orb of hers in flight")
	T.eq(R.OrbFlightEscapeShift(true, 0.2, 1, 1), false, "not outnumbered")
	-- 10:36: target Rift and a damage Orb while alone against 3. An Orb toward home still goes.
	T.eq(R.SaveOneEscape(3, 1), true, "3 enemies, no ally")
	T.eq(R.SaveOneEscape(2, 1), false, "only 2 enemies")
	T.eq(R.SaveOneEscape(3, 2), false, "an ally within 1200")
	T.eq(R.SaveOneEscape(3, nil), false, "ally count unknown: do not block")
	-- The escape-low Rift waits for a dodge Phase Shift (cursor review of #191).
	T.eq(R.LowRiftYieldsToDodge(0.1, nil, true, 0.1), true, "a dodge is wanted")
	T.eq(R.LowRiftYieldsToDodge(0.1, nil, false, 0.1), true, "a dodge wanted even as the shift went out")
	T.eq(R.LowRiftYieldsToDodge(0.7, nil, true, 0.1), false, "a stale dodge want")
	T.eq(R.LowRiftYieldsToDodge(nil, 0.3, true, 0.1), true, "a stun lands inside the Rift's cast point and margin")
	T.eq(R.LowRiftYieldsToDodge(nil, 0.3, false, 0.1), false, "no Phase Shift to dodge with: the Rift goes")
	T.eq(R.LowRiftYieldsToDodge(nil, 0.8, true, 0.1), false, "a far stun: the Rift goes first")
	T.eq(R.LowRiftYieldsToDodge(nil, nil, true, 0.1), false, "no threat")
	T.eq(R.DamageOrbBlocked(true, false), true, "damage Orb, not toward home")
	T.eq(R.DamageOrbBlocked(true, true), false, "the Orb goes toward home")
	T.eq(R.DamageOrbBlocked(false, false), false, "not alone")
	-- Alone against 3 the target Rift is already blocked as outnumbered (the same 1200 counts).
	T.eq(select(2, R.OffensiveRiftBlocked(nil, false, 0.9, 3, 1)), "outnumbered", "alone against 3: no target Rift")
	T.eq(R.SaveOneEscape(3, 1) and not R.OffensiveRiftBlocked(nil, false, 0.9, 3, 1), false, "never both")
end)

T.test("escape rules: out of an enemy tower's range, hop over it on the way home (game 072, 19:56-20:05)", function()
	local R = load()
	-- t=1196: the Dire mid T2 (attack range 700 from the handle) hit her alone at 320, HP 0.49, out = 700 + 150 - 320.
	T.eq(R.TowerEscape(true, 0.49, 0.05, 530, true, true, 350), "orb-jaunt", "530 to go: the Orb and a Jaunt")
	T.eq(R.TowerEscape(true, 0.49, 0.05, 530, false, true, 350), "walk", "Orb down, 530 past a 350 jump: walk")
	-- Game 087, t=740: the mid T1 on her at 395 (out 455), Rift jump 340, Orb down: a walk, no Rift that lands inside.
	T.eq(R.TowerEscape(true, 0.76, 0.14, 455, false, true, 340), "walk", "game 087: out 455 > jump 340")
	T.eq(R.TowerEscape(true, 0.76, 0.14, 330, false, true, 340), "rift", "out 330 <= jump 340: the Rift")
	T.eq(R.TowerEscape(true, 0.49, 0.05, 300, true, true, 350), "rift", "300 to go: the Rift gets her out")
	T.eq(R.TowerEscape(true, 0.49, 0.05, 150, true, true, 350), "walk", "at the edge: walk")
	T.eq(R.TowerEscape(true, 0.49, 0.05, 530, false, false, 350), "walk", "nothing ready: walk")
	T.eq(R.TowerEscape(true, 0.80, 0.12, 530, true, true, 350), "orb-jaunt", "healthy but falling fast")
	T.eq(R.TowerEscape(true, 0.80, 0.05, 530, true, true, 350), nil, "healthy, slow loss")
	T.eq(R.TowerEscape(false, 0.20, 0.30, 530, true, true, 350), nil, "the tower is not on her")
	-- Behind the tower on the way home (home -6619,-6336, the TP target in the log; tower 1300,700).
	T.eq(R.TowerHopWanted(11500, 10593, 15, 950, 700, true), true, "950 from the tower, the line home through it")
	T.eq(R.TowerHopWanted(11500, 10593, 15, 1487, 700, true), false, "still far: walk on first")
	T.eq(R.TowerHopWanted(9000, 10593, 15, 950, 700, true), false, "already past it")
	T.eq(R.TowerHopWanted(11500, 10593, 1200, 950, 700, true), false, "the way home misses its range")
	T.eq(R.TowerHopWanted(11500, 10593, 15, 950, 700, false), false, "not heading home")
	local dx, dy, hopAt = R.HopDirection(2003, 1339, 1300, 700, 700, -6619, -6336, 1950)
	T.ok(dx ~= nil and hopAt == 1800, "straight home, Jaunt 1800 along: " .. tostring(hopAt))
	T.ok(dx < 0 and dy < 0, "toward home")
	T.eq((R.HopDirection(3519, 2718, 1300, 700, 700, -6619, -6336, 1950)), nil, "3000 away: no line clears it")
end)

T.test("escape rules: Jaunt to a tower-escape Orb before it clears the range (game 088, t=1486-1487)", function()
	local R = load()
	-- t=1487: the Orb 294 from her, HP 0.11, loss 0.21 in the last second, 3 heroes on her.
	T.eq(R.TowerJauntNow(true, 0.11, 0.21, 294, true, 0.3, 0.1), "low-hp", "game 088: 11% HP, Jaunt now")
	T.eq(R.TowerJauntNow(true, 0.25, 0.30, 300, true, 0.8, 0.1), "burst", "0.30/s for 0.9s kills 25% HP")
	T.eq(R.TowerJauntNow(true, 0.40, 0.10, 300, true, 0.8, 0.1), nil, "slow loss: wait for the range")
	T.eq(R.TowerJauntNow(false, 0.10, 0.30, 300, true, 0.8, 0.1), nil, "no hero and no tower hit: the normal rule")
	T.eq(R.TowerJauntNow(true, 0.10, 0.30, 120, true, 0.8, 0.1), nil, "the Orb still at her feet")
	T.eq(R.TowerJauntNow(true, 0.10, 0.30, 300, false, 0.8, 0.1), nil, "the Orb nearer the enemies than she is")
	T.eq(R.TowerJauntNow(true, 0.29, 0.09, 0, true, 1.1, 0.1), nil, "game 088 t=1486: the Orb just thrown")
	-- Game 227, t=38-43: the tower alone took her 1.00 -> 0.31 (loss 0.12 a second) with the hop Orb out.
	T.eq(R.TowerJauntNow(false, 0.12, 0.12, 300, true, 0.8, 0.1, true), "low-hp", "the tower's hits count (#36)")
	T.eq(R.TowerJauntNow(false, 0.65, 0.12, 688, true, 0.1, 0.1, true), nil, "tower only, slow loss: not urgent")
end)

T.test("escape rules: a hop Orb with her inside the tower's range Jaunts once it is farther out (game 227)", function()
	local R = load()
	-- t=38: the hop went out at 645 from the Dire mid T1 (range 700); the Orb leaves from her feet.
	T.eq(R.HopJauntEarly(645, 645, 700, true, 0), false, "t=38: the Orb just thrown")
	-- t=40: she was at 356 (tower-deflect dist=356), the Orb at 814 from the tower and 688 from her.
	T.eq(R.HopJauntEarly(356, 814, 700, true, 688), true, "t=40: the Orb farther from the tower than she is")
	T.eq(R.HopJauntEarly(500, 585, 700, true, 471), true, "t=39: 585 from the tower, she about 500")
	T.eq(R.HopJauntEarly(500, 450, 700, true, 400), false, "the Orb nearer the tower than she is: wait")
	T.eq(R.HopJauntEarly(500, 560, 700, true, 150), false, "the Orb only 150 from her: no Jaunt for that")
	T.eq(R.HopJauntEarly(950, 1000, 700, false, 600), false, "outside the range, no tower hit: wait outside")
	T.eq(R.HopJauntEarly(760, 900, 700, true, 300), true, "just outside the range but the tower hits her")
	T.eq(R.HopJauntEarly(nil, 900, 700, true, 300), false, "not read")
end)

T.test("escape rules: the outnumbered and cornered Phase Shifts (games 242 and 234)", function()
	local R = load()
	-- Game 242, t=746: 4 enemies, hp 0.97 -> 0.92 that second (about 0.125 a second: dead in about 7s).
	T.eq(R.OutnumberedPhase(0.92, 7.4), nil, "game 242 t=746: 92% HP, slow loss: keep the shift")
	T.eq(R.OutnumberedPhase(0.92, nil), nil, "not losing HP")
	-- t=750-751: Illuminate, 0.84 -> 0.61.
	T.eq(R.OutnumberedPhase(0.61, 2.6), "hero-burst", "game 242 t=751: a burst on her")
	T.eq(R.OutnumberedPhase(0.92, 3.0), "hero-burst", "at the burst limit")
	T.eq(R.OutnumberedPhase(0.55, nil), "hero-hurt", "under 60% HP")
	-- Game 234, t=1272: 0.77 HP, loss 0.13 (dead in about 5.9s).
	T.eq(R.OutnumberedPhase(0.77, 5.9), nil, "game 234 t=1272: 77% HP, slow loss")
	-- Game 242, t=755: [SHy-CORNERED] ttd=0.56 hp=0.17.
	T.eq(R.CorneredPhase(0.17, 0.56, true), "low-hp-cornered", "game 242 t=755 with a hero in reach")
	T.eq(R.CorneredPhase(0.17, 0.56, false), nil, "no hero within his reach (t=755: none within 1000)")
	T.eq(R.CorneredPhase(0.18, nil, true), "slow", "flat HP next to a hero: a skip line, no shift")
	T.eq(R.CorneredPhase(0.30, 2.0, true), "slow", "losing HP, not that fast")
	T.eq(R.CorneredPhase(0.40, 0.5, true), nil, "over 35% HP: not this rule")
	T.eq(R.IsLowHpWhy("low-hp-cornered"), true, "a low-HP shift")
	T.eq(R.PhaseMaxWait("low-hp-cornered", true), 0.2, "short wait in Valve's retreat mode")
	T.eq(R.IsEscapeShift("low-hp-cornered", false, 0.3), true, "an escape shift")
	T.eq(R.KeepPhaseWant("hero-hurt", 4, 4, true, true), false, "the outnumbered shift reads HP, not the mode")
end)

T.test("escape rules: no new order while her Rift or Orb is in its cast point (game 087, t=740-741)", function()
	local R = load()
	T.eq(R.CastPending(true, nil, 0.1, false), true, "in its ability phase (any caller's order)")
	T.eq(R.CastPending(false, 0.03, 0.1, false), true, "own order a think ago, not started yet")
	T.eq(R.CastPending(false, 0.25, 0.1, false), true, "within cast point + slack")
	T.eq(R.CastPending(false, 0.35, 0.1, false), false, "never started (held or dropped): the walk goes out")
	T.eq(R.CastPending(false, 0.1, 0.1, true), false, "on cooldown: the spell went out")
	T.eq(R.CastPending(false, nil, 0.1, false), false, "no order, not casting")
end)

T.test("puck: the escape helpers run on the stub", function()
	T.stub.reset({ hero = "npc_dota_hero_puck", slot = 2 })
	local ok, X = T.stub.load("bots/heroes/hero_puck")
	T.ok(ok, "hero_puck loads: " .. tostring(X))
	for _, name in ipairs({
		"ConsiderSiphonEscape",
		"ShiftExit",
		"DangerJaunt",
		"ConsiderIllusoryOrb",
		"ConsiderPhaseShift",
		"HoldTpInDanger",
		"SampleHp",
		"HpLoss",
		"UnitAttackers",
		"TombstoneDistance",
		"PhaseDodgeThreat",
		"TrackingDodgeMaxTti",
		"TrackingDodgeThreat",
		"HoldPhaseForAssassinate",
		"TrackAssassinateMark",
		"AssassinateShotLeft",
		"AssassinateShiftStep",
		"OrbFlightTime",
		"OffensiveRiftBlocked",
		"SafePoint",
		"TowerOnHer",
		"TowerStanding",
		"TowerCastPending",
		"TowerCastSkipped",
		"TowerEscape",
		"TowerHop",
		"TowerOrbJaunt",
		"HoldTowerCast",
		"LogTowerJauntSkip",
		"LowRiftHoldFor",
		"RiftHoldOn",
		"LowRiftTick",
		"FinishLowRift",
		"HeroOnHer",
		"ExitJauntReady",
		"EscapeRiftWanted",
		"AskDodgeHold",
		"ConfirmPhaseOrder",
		"PhaseWantKept",
		"ExitOrbJaunt",
		"ConsiderIllusoryOrbRaw",
		"CastHoldTick",
		"SkillsComplement",
		"CorneredTtd",
		"HeroInReach",
		"CantCastGate",
		"LogShotDueBlocked",
	}) do
		local okRun, err = pcall(X[name])
		T.ok(okRun, name .. ": " .. tostring(err))
	end
	T.eq(X.CantCastGate(), "-", "nothing holds her on the stub")
	local okGone, errGone = pcall(X.LogMarkGone, DotaTime() - 1)
	T.ok(okGone, "LogMarkGone: " .. tostring(errGone))
	local okWant, errWant = pcall(X.StartPhaseWant, 26)
	T.ok(okWant, "StartPhaseWant: " .. tostring(errWant))
	local okCheck, check = pcall(X.ExitJauntCheck, Vector(100, 100, 0))
	T.ok(okCheck and type(check) == "table" and check.need ~= nil, "ExitJauntCheck: " .. tostring(check))
	local okExit, errExit = pcall(X.EscapeShiftJaunt, 0, 2.4, 2.5)
	T.ok(okExit, "EscapeShiftJaunt: " .. tostring(errExit))
	local point = X.EscapePoint(1150)
	T.ok(point ~= nil and point.x ~= nil, "escape point")
	local okLog, errLog = pcall(X.LogEscapeAction, "blink", "test", point)
	T.ok(okLog, "LogEscapeAction: " .. tostring(errLog))
	local okLow, errLow = pcall(X.LowRiftStep, point)
	T.ok(okLow, "LowRiftStep: " .. tostring(errLow))
	local okTick, errTick = pcall(X.LowRiftTick)
	T.ok(okTick, "LowRiftTick: " .. tostring(errTick))
	local okEnd, errEnd = pcall(X.FinishLowRift, "no-cast", "test")
	T.ok(okEnd, "FinishLowRift: " .. tostring(errEnd))
	-- Game 215 fix: an order's outcome is read once, whichever way it went.
	local bot = GetBot()
	local at = DotaTime() - 1
	local dodge = { at = at, spell = "pudge_meat_hook", tti = 0.32, why = "dodge-linear", src = "linear-api" }
	bot._phaseConfirm = { at = at, why = "dodge-linear", dodge = dodge, how = "now", waited = 0.17 }
	local okConfirm, errConfirm = pcall(X.ConfirmPhaseOrder)
	T.ok(okConfirm, "ConfirmPhaseOrder: " .. tostring(errConfirm))
	T.eq(bot._phaseConfirm, nil, "read once")
end)

T.test("escape rules: the Phase Shift wait keeps its hold and its decision (game 215)", function()
	local R = load()
	T.eq(R.AsksDodgeHold("stun"), true, "a linear stun asks for the hold")
	T.eq(R.AsksDodgeHold("hook"), true, "game 215 t=4897 / 4960: Meat Hook asks too")
	T.eq(R.AsksDodgeHold("nuke"), false, "a nuke does not")
	T.eq(R.AsksDodgeHold(nil), false, "no kind")
	-- t=3366: a why=hero wait from the retreat mode (4), the hold (26) now the active mode.
	T.eq(R.KeepPhaseWant("hero", 4, 4, true, true), true, "game 215 t=3366: kept under the hold")
	T.eq(R.KeepPhaseWant("hero", 4, 4, true, false), false, "the hold not up: the wait goes on")
	T.eq(R.KeepPhaseWant("hero", 4, 4, false, true), false, "an old wait is not kept")
	T.eq(R.KeepPhaseWant("hero", 2, 4, true, true), false, "a wait from attack mode reads no retreat")
	T.eq(R.KeepPhaseWant("dodge-linear", 4, 4, true, true), false, "a dodge reads the threat")
	T.eq(R.KeepPhaseWant("low-hp-hit", 4, 4, true, true), false, "a low-HP shift reads her HP")
	T.ok(R.PHASE_WANT_ASK > 0.34, "the ask outlives one desire read gap")
end)

T.test("escape rules: a Phase Shift order is confirmed before its dodge counts (game 215, t=3695)", function()
	local R = load()
	T.eq(R.PhaseOrderStarted(6.3, false, false), true, "the cooldown runs: cast")
	T.eq(R.PhaseOrderStarted(0, true, false), true, "invulnerable: in the shift")
	T.eq(R.PhaseOrderStarted(0, false, true), true, "channelling")
	T.eq(R.PhaseOrderStarted(0.0, false, false), false, "game 215 t=3695: cd=0.0 invuln=false")
	T.eq(R.PhaseOrderStarted(nil, nil, nil), false, "nothing read")
	T.eq(R.PhaseOrderFailWhy(true, false, false), "silenced", "game 215 t=3695: Smoke Screen")
	T.eq(R.PhaseOrderFailWhy(false, true, false), "stunned", "stunned")
	T.eq(R.PhaseOrderFailWhy(false, false, true), "hexed", "hexed")
	T.eq(R.PhaseOrderFailWhy(false, false, false), "other", "replaced by another order")
end)

T.test("escape rules: Phase Shift is held for Assassinate only while she outlives the shot (game 213)", function()
	local R = load()
	-- Game 213, t=776: Sniper at 2965, the mark just on her: 2 + 2965 / 2500 = 3.19s (his own delay=3.19).
	local left = R.AssassinateShotLeft(0, nil, 2965, nil)
	T.near(left, 3.186, 0.001, "time left at the cast start")
	T.near(R.AssassinateShotLeft(1.0, 2.0, 2965, 2500), 2.186, 0.001, "a second into the cast")
	T.near(R.AssassinateShotLeft(2.5, 2.0, 2965, 2500), 0.686, 0.001, "in flight")
	T.near(R.AssassinateShotLeft(0, 0.5, 1000, 2500), 0.9, 0.001, "Aghanim's Scepter cast point")
	T.near(R.AssassinateShotLeft(0, 2.0, nil, nil), 2 + 3600 / 2500, 0.001, "Sniper not seen: the farthest cast")
	T.ok(R.AssassinateShotLeft(5, 2.0, 2965, 2500) < 0, "past the landing")
	-- t=776: 16% HP, 16% lost in the last second: dead in 1s, the shot in 3.19s. Let the low-HP shift go.
	local hold, why, ttd = R.HoldPhaseForShot(0.16, 0.16, left)
	T.eq(hold, false, "she dies first")
	T.eq(why, "dies-first", "why")
	T.near(ttd, 1.0, 0.001, "ttd")
	-- Full HP, nothing hitting her: keep it for the dodge.
	hold, why = R.HoldPhaseForShot(1.0, 0, 3.0)
	T.eq(hold, true, "full HP holds")
	T.eq(why, "survives", "why")
	-- Losing 10% a second at 80%: 8s against 3s, hold.
	T.eq((R.HoldPhaseForShot(0.8, 0.1, 3.0)), true, "outlives the shot")
	-- Within the margin: 3.4s to die against 3.0s left.
	T.eq((R.HoldPhaseForShot(0.34, 0.1, 3.0)), false, "inside the margin")
	-- The shot should have landed (grace run out): no more hold.
	hold, why = R.HoldPhaseForShot(1.0, 0, -R.ASSASSINATE_HOLD_GRACE)
	T.eq(hold, false, "landed")
	T.eq(why, "landed", "why")
	T.eq((R.HoldPhaseForShot(1.0, 0, -0.2)), true, "inside the grace")
end)

T.test("escape rules: the Assassinate shift goes by the shot's landing time (game 216, t=882)", function()
	local R = load()
	-- Game 216, t=880: left=1.97 with Sniper at 423 (0.17s of flight): nothing yet.
	T.eq(R.AssassinateShift(1.97, true, false), nil, "too early")
	-- One outpost desire read ahead of the send: ask for the hold.
	T.eq(R.AssassinateShift(0.7, true, false), "ask", "ask the hold")
	T.eq(R.AssassinateShift(R.ASSASSINATE_SHIFT_LEAD + R.ASSASSINATE_ASK_AHEAD, true, false), "ask", "ask edge")
	-- The hold is up: cast at the dodge-now time; without it, at the lead in any mode (Valve's retreat mode 4).
	T.eq(R.AssassinateShift(0.3, true, true), "cast", "held: cast")
	T.eq(R.AssassinateShift(0.3, true, false), "ask", "no hold: wait for the lead")
	T.eq(R.AssassinateShift(R.ASSASSINATE_SHIFT_LEAD, true, false), "cast", "lead: cast in any mode")
	T.eq(R.AssassinateShift(0.06, true, false), "cast", "late but still on: cast")
	-- Sniper unseen or a Scepter cast point: the time is not known, the projectile dodge stays.
	T.eq(R.AssassinateShift(0.1, false, true), nil, "not known")
	T.eq(R.AssassinateShift(nil, true, true), nil, "no time")
	-- Past the landing by the grace: nothing.
	T.eq(R.AssassinateShift(-R.ASSASSINATE_HOLD_GRACE, true, true), nil, "landed")
	T.eq(R.AssassinateShift(-0.2, true, false), "cast", "inside the grace")
	-- Every rank's shift (1 / 1.75 / 2.5 / 3.25s, datafeed hero 13) outlasts the held lead.
	T.ok(R.PHASE_NOW_TTI < 1.0, "a rank 1 shift covers the lead")
end)

T.test("escape rules: a Phase Shift confirm from before her death is dropped (game 216, t=1916)", function()
	local R = load()
	T.eq(R.PhaseConfirmStale(53.17, true), true, "game 216: after=53.17 at respawn")
	T.eq(R.PhaseConfirmStale(0.5, false), true, "dead")
	T.eq(R.PhaseConfirmStale(R.PHASE_CONFIRM_AFTER, true), false, "the normal confirm time")
	T.eq(R.PhaseConfirmStale(R.PHASE_CONFIRM_AFTER + 0.9, true), false, "a slow confirm still counts")
	T.eq(R.PhaseConfirmStale(R.PHASE_CONFIRM_AFTER + R.PHASE_CONFIRM_STALE + 0.01, true), true, "stale")
	T.eq(R.PhaseConfirmStale(nil, nil), false, "nothing read")
end)

T.test(
	"escape rules: a Phase Shift the difficulty wrapper refused is not ordered again (headless 302 / 303)",
	function()
		local R = load()
		-- Game 303, t=3473: the order at 3473.40 was refused by episode 29's failed reactive roll in the same frame.
		local rec = { at = 3473.40, name = "puck_phase_shift", why = "reactive", episode = 29 }
		T.eq(R.PhaseOrderRefused(rec, 3473.40), "reactive", "game 303: the refused order")
		T.eq(R.PhaseOrderRefused(rec, 3473.405), "reactive", "the same frame")
		T.eq(R.PhaseOrderRefused(rec, 3473.57), nil, "an order 0.17s later is another order")
		T.eq(R.PhaseOrderRefused({ at = 3473.40, name = "puck_illusory_orb", why = "reactive" }, 3473.40), nil, "Orb")
		T.eq(R.PhaseOrderRefused(nil, 3473.40), nil, "no record: a build without #234")
		T.eq(R.PhaseOrderRefused(rec, nil), nil, "no order time")
		T.eq(R.PhaseOrderRefused({ at = 3473.40, name = "puck_phase_shift" }, 3473.40), "refused", "no why")
		-- Reactive: no new order while episode 29's roll stays failed (303 ordered three more in that second).
		local refused = { why = "reactive", episode = 29, castWhy = "dodge-assassinate" }
		T.eq(
			R.PhaseRefusedSkip(refused, "fail", 29, 3473.57, "dodge-assassinate"),
			"reactive",
			"game 303: same episode"
		)
		T.eq(R.PhaseRefusedSkip(refused, "fail", 29, 3474.20, "low-hp-cornered"), "reactive", "any why in that episode")
		T.eq(R.PhaseRefusedSkip(refused, "fail", 30, 3480, "dodge-assassinate"), nil, "a new episode rolls again")
		T.eq(R.PhaseRefusedSkip(refused, "ok", 29, 3474, "dodge-assassinate"), nil, "roll ok")
		T.eq(R.PhaseRefusedSkip(refused, "-", nil, 3474, "dodge-assassinate"), nil, "the episode ended")
		T.eq(R.PhaseRefusedSkip({ why = "reactive" }, "fail", nil, 3474, "dodge-assassinate"), nil, "no episode id")
		T.eq(R.PhaseRefusedSkip(nil, "fail", 29, 3474, "dodge-assassinate"), nil, "nothing refused (no #234)")
		-- Cast: game 302, t=3383: hero-hurt refused as kind=cast, held until 3384.38 (SKIP_HOLD 1.0).
		local cast = { why = "cast", untilAt = 3384.38, castWhy = "hero-hurt" }
		T.eq(R.PhaseRefusedSkip(cast, "-", nil, 3383.60, "hero-hurt"), "cast", "the same decision waits")
		T.eq(R.PhaseRefusedSkip(cast, "-", nil, 3384.40, "hero-hurt"), nil, "the hold is over: decided again")
		-- 302 t=3384: low-hp-cornered went reactive, rolled ok and shifted her at hp 0.35: never held by a cast record.
		T.eq(R.PhaseRefusedSkip(cast, "ok", 31, 3383.90, "low-hp-cornered"), nil, "game 302: the cornered shift goes")
		T.eq(R.PhaseRefusedSkip(cast, "-", nil, 3383.90, "dodge-stun"), nil, "a dodge (another why) goes")
		T.eq(R.PhaseRefusedSkip(cast, "-", nil, 3383.90, "outnumbered"), nil, "another why goes")
		-- A changed decision refused as kind=cast too waits like any other: no re-order every think (the hold is
		-- released at the refusal, so nothing else paces it).
		local cornered = { why = "cast", untilAt = 3384.90, castWhy = "low-hp-cornered" }
		T.eq(
			R.PhaseRefusedSkip(cornered, "-", nil, 3384.00, "low-hp-cornered"),
			"cast",
			"the same low-HP decision waits"
		)
		T.eq(
			R.PhaseRefusedSkip({ why = "cast", untilAt = 3384.9, castWhy = "dodge-stun" }, "-", nil, 3384, "dodge-stun"),
			"cast",
			"a dodge too"
		)
		T.eq(R.PhaseRefusedSkip({ why = "gate", castWhy = "hero-hurt" }, "-", nil, 3383.9, "hero-hurt"), nil, "gate")
	end
)

T.test("escape rules: the chase Jaunt into the fog (game 236, 14:00, Keeper of the Light)", function()
	local R = load()
	-- His spot: the last-seen spot moved on along his velocity, for at most FOG_CHASE_LEAD seconds.
	local x, y = R.FogChaseSpot(1000, 0, 300, 0, 0.5)
	T.near(x, 1150, 0.001, "half a second at 300")
	T.near(y, 0, 0.001, "straight")
	x = R.FogChaseSpot(1000, 0, 300, 0, 3)
	T.near(x, 1000 + 300 * R.FOG_CHASE_LEAD, 0.001, "capped lead")
	x = R.FogChaseSpot(1000, 0, nil, nil, 2)
	T.near(x, 1000, 0.001, "no velocity read: the last-seen spot")
	-- Puck's attack range 550: land = 632. Game 236: Keeper unseen about 1.5 s, the Orb passing him, nobody else there.
	local base = {
		sinceSeen = 1.5,
		orbToSpot = 300,
		prevOrbToSpot = 280,
		herToSpot = 1100,
		land = 550 * 1.15,
		ending = false,
		hp = 0.98,
		fight = "hp",
		outnumbered = false,
		tower = false,
		rooted = false,
		escaping = false,
		saveEscape = false,
	}
	local function with(changes)
		local c = {}
		for k, v in pairs(base) do
			c[k] = v
		end
		for k, v in pairs(changes) do
			c[k] = v
		end
		return c
	end
	local ok, why = R.FogChaseJaunt(base)
	T.eq(ok, true, "game 236: Jaunt")
	T.eq(why, nil, "no reason")
	-- The attack mode's fog chase window: out of sight for more than 0.5 s and less than 5 s.
	T.eq(select(2, R.FogChaseJaunt(with({ sinceSeen = 0.2 }))), "visible", "in sight: the old chase Jaunt's")
	T.eq(select(2, R.FogChaseJaunt(with({ sinceSeen = R.FOG_CHASE_SEEN }))), "seen-long", "seen too long ago")
	T.eq(R.FogChaseJaunt(with({ sinceSeen = R.FOG_CHASE_SEEN - 0.1 })), true, "within the window")
	-- Her own state.
	T.eq(select(2, R.FogChaseJaunt(with({ rooted = true }))), "rooted", "rooted")
	T.eq(select(2, R.FogChaseJaunt(with({ escaping = true }))), "escaping", "retreating")
	T.eq(select(2, R.FogChaseJaunt(with({ saveEscape = true }))), "save-escape", "alone against 3")
	T.eq(select(2, R.FogChaseJaunt(with({ hp = R.ESCAPE_HP - 0.01 }))), "self-hp", "the Orb is her escape")
	-- Where the Orb is.
	T.eq(select(2, R.FogChaseJaunt(with({ orbToSpot = 700, prevOrbToSpot = 750 }))), "far", "not near him yet")
	T.eq(select(2, R.FogChaseJaunt(with({ herToSpot = 600 }))), "no-gain", "she is already in reach")
	T.eq(select(2, R.FogChaseJaunt(with({ herToSpot = 650 }))), "no-gain", "lands less than the gain closer")
	-- The closest pass: wait while the Orb still closes in, unless it is ending or already close.
	T.eq(select(2, R.FogChaseJaunt(with({ orbToSpot = 500, prevOrbToSpot = 600 }))), "closing", "still closing")
	T.eq(R.FogChaseJaunt(with({ orbToSpot = 500, prevOrbToSpot = 600, ending = true })), true, "the Orb is ending")
	T.eq(R.FogChaseJaunt(with({ orbToSpot = 250, prevOrbToSpot = 350 })), true, "close enough")
	T.eq(R.FogChaseJaunt(with({ orbToSpot = 500, prevOrbToSpot = nil })), true, "first read inside the reach")
	-- The lure checks.
	T.eq(select(2, R.FogChaseJaunt(with({ outnumbered = true }))), "outnumbered", "a group where she lands")
	T.eq(select(2, R.FogChaseJaunt(with({ tower = true }))), "tower", "an enemy tower where she lands")
	-- The fight must still be on (game 344 fix): no fight read gives fight-off, after the Orb's pass checks.
	T.eq(select(2, R.FogChaseJaunt(with({ fight = false }))), "fight-off", "nobody on the fight")
	T.eq(select(2, R.FogChaseJaunt(with({ fight = false, orbToSpot = 700, prevOrbToSpot = 750 }))), "far", "pass first")
	T.eq(
		select(2, R.FogChaseJaunt(with({ fight = false, orbToSpot = 500, prevOrbToSpot = 600 }))),
		"closing",
		"closing first"
	)
	T.eq(R.FogChaseJaunt(with({ fight = "take" })), true, "her take on him holds")
	-- Nothing read: no Jaunt.
	T.eq(R.FogChaseJaunt({}), false, "empty")
end)

T.test("escape rules: the fog-chase Jaunt needs the fight to hold (game 344, t=573-577, Io)", function()
	local R = load()
	-- Game 344 t=576: Io at full HP (hpAtOrb=1.00), Puck had no take on him: the fight is off.
	T.eq(R.FogChaseFight(false, 1.00), nil, "game 344: full-HP Io, no take")
	T.eq(R.FogChaseFight(true, 1.00), "take", "her held take on him")
	-- Game 236: Keeper of the Light at 11%.
	T.eq(R.FogChaseFight(false, 0.11), "hp", "game 236: a kill chase")
	T.eq(R.FogChaseFight(false, R.FOG_CHASE_LOW_HP), nil, "at the bound: not low")
	T.eq(R.FogChaseFight(false, nil), nil, "no HP read")
	-- Game 344 t=576: Primal Beast still held his take on Io (cleared at t=579) but was in the retreat mode since t=574.
	T.eq(R.FogChaseAllyOn(false, true, true), false, "game 344: Primal Beast retreating with a held take")
	T.eq(R.FogChaseAllyOn(false, true, false), true, "a held take on him, not retreating")
	T.eq(R.FogChaseAllyOn(true, false, false), true, "attack mode")
	T.eq(R.FogChaseAllyOn(false, false, false), false, "only standing near the Orb")
	-- The game 344 t=576 read as a whole: the Orb's pass was a Jaunt before; now fight-off.
	local ok, why = R.FogChaseJaunt({
		sinceSeen = 0.57,
		orbToSpot = 549,
		herToSpot = 1088,
		land = 550 * 1.15,
		hp = 0.85,
		fight = R.FogChaseFight(false, 1.00),
		outnumbered = false,
		tower = false,
	})
	T.eq(ok, false, "game 344 t=576: no Jaunt")
	T.eq(why, "fight-off")
	local src = T.read("bots/heroes/hero_puck.lua")
	T.ok(string.find(src, "fight = fight,", 1, true) ~= nil, "Puck passes the fight read")
	T.ok(string.find(src, "EscapeRules.FogChaseAllyOn(", 1, true) ~= nil, "allies counted by the rule")
	T.ok(string.find(src, "DuelRules.HeldTake(held, now, Fu.GetHP(unit))", 1, true) ~= nil, "the duel hold is read")
end)

T.test("escape rules: the team Jaunt counts the enemies within 1200 of the Orb (game 344)", function()
	local R = load()
	T.eq(R.TEAM_JAUNT_ENEMY_RADIUS, 1200, "the retreat's radius")
	-- Game 344 t=1051: allies=3 enemies=2 within 700 (a Jaunt), 4 within 1200 a second later: held.
	T.eq(R.TeamJauntCountBlock(3, 4), "outnumbered", "t=1051: 3 against 4")
	T.eq(R.TeamJauntCountBlock(2, 4), "outnumbered", "t=2090 / 2971 shape")
	T.eq(R.TeamJauntCountBlock(3, 3), nil, "even: Jaunt")
	T.eq(R.TeamJauntCountBlock(5, 1), nil, "game 344 t=963: 5 against 1")
	T.eq(R.TeamJauntCountBlock(2, nil), nil, "no count")
	local src = T.read("bots/heroes/hero_puck.lua")
	T.ok(string.find(src, "EscapeRules.TeamJauntCountBlock(#alliesNearOrb, enemiesWide)", 1, true) ~= nil, "Puck asks")
	T.ok(string.find(src, "enemies1200=%d margin=%d", 1, true) ~= nil, "logged")
end)

T.test("escape rules: dying fast, Phase Shift before the Orb (headless 288 t=1588, 289 t=2858)", function()
	local R = load()
	-- Game files 2026-12-11: Illusory Orb cast point 0.1, Phase Shift 0.01; the shift waits for the Orb to leave
	-- (cast point + 0.3) and then for the hold, so under PHASE_FIRST_TTD the Orb is not thrown first.
	T.eq(R.PhaseOrbFirstWhy(true, true, true, false, false, 0.40), "urgent", "288 t=1588: ttd=0.40, dead at 1589")
	T.eq(R.PhaseOrbFirstWhy(true, true, true, false, false, 0.34), "urgent", "288 t=2835: ttd=0.34 (low-hp-units)")
	T.eq(R.PhaseOrbFirstWhy(true, true, true, false, false, 0.64), "urgent", "289 t=2858: ttd=0.64, dead that second")
	T.eq(R.PhaseOrbFirst(true, true, true, false, false, 0.64), false, "no Orb throw at ttd=0.64")
	T.eq(R.PhaseOrbFirstWhy(true, true, true, false, false, 1.31), "thrown", "289 t=401: ttd=1.31, time for the Orb")
	T.eq(R.PhaseOrbFirstWhy(true, true, true, false, false, R.PHASE_FIRST_TTD), "thrown", "at the bound")
	T.eq(R.PhaseOrbFirstWhy(true, true, true, false, false, nil), "thrown", "not losing HP: the Orb first")
	T.eq(R.PhaseOrbFirst(true, true, true, false, false), true, "the old five arguments still throw it")
	T.eq(R.PhaseOrbFirstWhy(false, true, true, false, false, 0.3), "-", "not an escape shift")
	T.eq(R.PhaseOrbFirstWhy(true, true, true, true, false, 2), "rooted", "rooted")
	T.eq(R.PhaseOrbFirstWhy(true, true, true, false, true, 2), "orb-out", "an Orb is out")
	T.eq(R.PhaseOrbFirstWhy(true, false, true, false, false, 2), "orb-down", "Orb on cooldown")
	T.eq(R.PhaseOrbFirstWhy(true, true, false, false, false, 2), "jaunt-down", "Jaunt down")
end)

T.test("escape rules: what came of a low-HP Phase Shift decision (headless 288/289)", function()
	local R = load()
	T.eq(R.LowHpPhaseOutcome(0.13, true, false), "shift", "288 t=2140: the shift went out 0.13s later")
	T.eq(R.LowHpPhaseOutcome(0.4, false, true), "dead", "288 t=1588: dead at 1589 with no shift")
	T.eq(R.LowHpPhaseOutcome(0.5, false, false), nil, "still open inside the waits")
	T.eq(R.LowHpPhaseOutcome(R.LOW_HP_OUTCOME_AFTER, false, false), "no-shift", "1.5s with neither: no-shift")
	T.eq(R.LowHpPhaseOutcome(3, true, true), "shift", "a shift counts even with a death after it")
end)

T.test("puck: a low-HP decision with no shift prints why (headless 288 t=1588)", function()
	T.stub.reset({ hero = "npc_dota_hero_puck", slot = 2 })
	local ok, X = T.stub.load("bots/heroes/hero_puck")
	T.ok(ok, "hero_puck loads: " .. tostring(X))
	local bot = GetBot()
	local lines = {}
	local rawPrint = print
	_G.print = function(line)
		lines[#lines + 1] = line
	end
	local okRun, err = pcall(function()
		T.stub.time = 1588
		X.StartLowHpPending("low-hp-cornered")
		X.NoteLowHpGate("orb-first")
		T.stub.time = 1588.2
		X.TrackLowHpPhase() -- still open
		X.NoteLowHpGate("orb-leaving")
		T.stub.time = 1589.6
		X.TrackLowHpPhase()
		X.StartLowHpPending("low-hp-hit") -- inside the 3s after a no-shift line: not tracked
		T.stub.time = 1591
		X.TrackLowHpPhase()
	end)
	_G.print = rawPrint
	T.ok(okRun, tostring(err))
	T.eq(bot._lowHpPending, nil, "no decision open")
	local outcome = {}
	for _, line in ipairs(lines) do
		if string.find(tostring(line), "low-hp-outcome", 1, true) then
			outcome[#outcome + 1] = line
		end
	end
	T.eq(#outcome, 1, "one outcome line")
	local line = outcome[1] or ""
	T.ok(string.find(line, "result=no-shift why=low-hp-cornered decided=1588", 1, true), line)
	T.ok(string.find(line, "first=orb-first last=orb-leaving", 1, true), line)
	T.ok(string.find(line, "roll=-", 1, true), line)
end)

T.test("escape rules: no team Jaunt into a Glyphed or untanked enemy tower (headless 291, t=2317)", function()
	local R = load()
	-- Game 291: the Orb ended at -3445,-2964 next to Radiant's mid T2 (reach 868, glyph-wait left=6.9, 8 creeps by the
	-- tower); she Jaunted to 175 from it and died at t=2318.
	T.eq(R.TeamJauntTowerBlock(175, 868, true, 8, false), "glyph", "game 291: Glyphed, creeps or not")
	T.eq(R.TeamJauntTowerBlock(300, 868, false, 0, false), "untanked", "nothing of ours under it")
	T.eq(R.TeamJauntTowerBlock(300, 868, false, 3, false), nil, "our creeps tank it")
	T.eq(R.TeamJauntTowerBlock(300, 868, false, 0, true), nil, "an ally tanks it")
	T.eq(R.TeamJauntTowerBlock(900, 868, true, 0, false), nil, "outside its reach")
	T.eq(R.TeamJauntTowerBlock(nil, nil, false, 0, false), nil, "no enemy tower near the Orb")
end)

T.test("puck: the team Jaunt reads the tower under the Orb on the stub", function()
	T.stub.reset({ hero = "npc_dota_hero_puck", slot = 2 })
	local ok, X = T.stub.load("bots/heroes/hero_puck")
	T.ok(ok, "hero_puck loads: " .. tostring(X))
	local bot = T.stub.bot
	local here = bot:GetLocation()
	local glyphed = true
	local tower = T.stub.newUnit({
		name = "npc_dota_badguys_tower2_mid",
		team = TEAM_DIRE,
		loc = Vector(here.x + 1000, here.y, 0),
		hero = false,
	})
	tower.IsBuilding = function()
		return true
	end
	tower.GetAttackRange = function()
		return 700
	end
	tower.GetAttackTarget = function()
		return nil
	end
	tower.HasModifier = function(_, name)
		return glyphed and name == "modifier_fountain_glyph"
	end
	bot.GetNearbyTowers = function(_, _, enemy)
		return enemy and { tower } or {}
	end
	bot.GetNearbyLaneCreeps = function()
		return {}
	end
	local orbAt = Vector(here.x + 825, here.y, 0)
	local block, info = X.TeamJauntTower(orbAt)
	T.eq(block, "glyph", "Glyphed tower 175 from the Orb")
	T.ok(info ~= nil and info.glyph == true and math.abs(info.dist - 175) < 1, "info: " .. tostring(info and info.dist))
	glyphed = false
	T.eq((X.TeamJauntTower(orbAt)), "untanked", "no Glyph, nothing of ours under it")
	T.eq((X.TeamJauntTower(Vector(here.x - 500, here.y, 0))), nil, "an Orb away from the tower")
	local okLog, errLog = pcall(X.LogTeamJaunt, "glyph", nil, orbAt, 3, 2, info)
	T.ok(okLog, "LogTeamJaunt: " .. tostring(errLog))
	local okWide, errWide = pcall(X.LogTeamJaunt, "outnumbered", nil, orbAt, 3, 2, nil, 4)
	T.ok(okWide, "LogTeamJaunt outnumbered: " .. tostring(errWide))
	-- The duel hold read (game 344 fix): a held take on the chased hero, by player ID.
	local enemy = T.stub.newUnit({
		name = "npc_dota_hero_wisp",
		team = TEAM_DIRE,
		pid = 7,
		loc = Vector(here.x + 300, here.y, 0),
	})
	local pid = enemy:GetPlayerID()
	local now = DotaTime()
	bot._duelHeld = { verdict = "take", at = now, hp = 1, target = enemy }
	T.eq(X.TakeHeldOn(bot, pid, now), true, "a fresh take on him")
	T.eq(X.TakeHeldOn(bot, pid + 1, now), false, "a take on another hero")
	T.eq(X.TakeHeldOn(bot, pid, now + 4), false, "run out")
	bot._duelHeld = { verdict = "leave", at = now, hp = 1, target = enemy }
	T.eq(X.TakeHeldOn(bot, pid, now), false, "a leave")
	bot._duelHeld = nil
	T.eq(X.TakeHeldOn(bot, pid, now), false, "nothing held")
	local okCast, errCast = pcall(X.LogOrbCast, orbAt, "push-hero")
	T.ok(okCast, "LogOrbCast: " .. tostring(errCast))
end)
