-- bots/lib/systems/charge_rules.lua (#47): Spirit Breaker's long Charge of Darkness - travel time, an ally's HP-loss
-- rate, when the save / teamfight charge is skipped, and the target score.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_spirit_breaker" })
	return require(GetScriptDirectory() .. "/lib/systems/charge_rules")
end

T.test("charge rules: travel time with the 1.5s windup and the speed cap", function()
	local R = rules()
	-- 300 move speed, level 1 bonus 275 (datafeed): starts at 368.75, capped at 550 after the windup
	T.near(R.ChargeEta(3000, 300, 275, 1.5, 25, 0.1, 550), 5.80, 0.01, "3000 away, capped")
	T.near(R.ChargeEta(3000, 300, 275, 1.5, 25, 0.1, nil), 5.59, 0.01, "3000 away, no cap: shorter")
	T.near(R.ChargeEta(300, 300, 275, 1.5, 25, 0.1, 550), 0.83, 0.01, "300 away lands inside the windup")
	T.ok(R.ChargeEta(3000, 300, 425) < R.ChargeEta(3000, 300, 275), "defaults: a higher level is faster")
	T.eq(R.MAX_SPEED, nil, "no speed cap constant: the charge is faster than 550 (games 074-078)")
	-- Game 074 t=3416: 9056 away, reached the target (targetDist 219) in 10.9s; the capped estimate was 16.6. Uncapped
	-- with about 400 move speed and the level 4 bonus 425 it is ~11.4s.
	local uncapped = R.ChargeEta(9056, 400, 425, 1.5, 25, 0.1)
	T.ok(math.abs(uncapped - 10.9) < 1.5, "uncapped estimate near the measured 10.9s, got " .. uncapped)
	T.ok(R.ChargeEta(9056, 400, 425, 1.5, 25, 0.1, 550) > 15, "the old 550 cap: about 16.6s")
end)

T.test("charge rules: HP-loss rate from a 0.5-1.5s old sample", function()
	local R = rules()
	local samples = {}
	R.PushSample(samples, 0, 1000)
	R.PushSample(samples, 0.5, 900)
	R.PushSample(samples, 1.0, 800)
	T.near(R.LossRate(samples, 1.2, 760), 200, 0.01, "1000 -> 760 over 1.2s")
	T.eq(R.LossRate({ { t = 1.0, hp = 800 } }, 1.2, 760), nil, "only a fresh sample: no rate")
	T.eq(R.LossRate(samples, 1.2, 1100), 0, "healing counts as no loss")
	for t = 1.5, 4, 0.5 do
		R.PushSample(samples, t, 800)
	end
	T.ok(samples[1].t >= 2, "samples older than 2s are dropped")
	T.eq(R.TimeToDie(400, 0), math.huge, "not losing HP")
	T.near(R.TimeToDie(400, 200), 2, 0.001, "400 HP at 200/s")
end)

local function save(over)
	local s = {
		kind = "save",
		selfHp = 0.8,
		retreating = false,
		hit = false,
		away = false,
		dist = 4000,
		eta = 6,
		allies = 1,
		enemies = 2,
		hitBy = 2,
		allyHp = 900,
		lossRate = 100,
		tower = false,
	}
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	return s
end

T.test("charge rules: the save charge", function()
	local R = rules()
	T.eq(R.ChargeSkipWhy(save()), nil, "1 ally hit by 2, lives 9s, charge lands in 6s: go (2 vs 2)")
	T.eq(
		R.ChargeSkipWhy(save({ enemies = 3, hitBy = 3 })),
		"outnumbered",
		"2 vs 3 after he lands: CancelWhy would stop it"
	)
	T.eq(R.ChargeSkipWhy(save({ enemies = 4, hitBy = 3 })), "outnumbered", "2 vs 4: no")
	T.eq(R.ChargeSkipWhy(save({ lossRate = 200 })), "too-late", "dies in 4.5s, lands in 6s")
	T.eq(R.ChargeSkipWhy(save({ lossRate = 150 })), "too-late", "dies at the moment he lands")
	local noSample = save()
	noSample.lossRate = nil -- (an override table cannot carry a nil)
	T.eq(R.ChargeSkipWhy(noSample), "no-sample", "no HP history yet: no guess")
	T.eq(R.ChargeSkipWhy(save({ lossRate = 0 })), "no-danger", "hit but not losing HP: no save needed")
	-- #47 game 099 t=141: Zeus at 34% HP with no HP lost (ttd=99) got a 25s charge, cancelled as ally-safe 5s later
	T.eq(
		R.ChargeSkipWhy(save({ lossRate = 0, allyHpRatio = 0.34 })),
		"no-danger",
		"under 50% but losing no HP: no danger"
	)
	T.eq(R.ChargeSkipWhy(save({ lossRate = 900 / 8, allyHpRatio = 0.4 })), nil, "under 50% and losing HP: danger")
	-- game 072 t=863: a 14.5s charge for Largo at ttd=99 ran him into four heroes under Dire's tier 1
	T.eq(R.ChargeSkipWhy(save({ eta = 14.5, lossRate = 900 / 99, allyHpRatio = 0.7 })), "no-danger", "game 072")
	T.eq(R.ChargeSkipWhy(save({ eta = 6, lossRate = 900 / 12 })), "no-danger", "dies 6s after he lands: no")
	T.eq(R.ChargeSkipWhy(save({ eta = 6, lossRate = 900 / 10 })), nil, "dies 4s after he lands: go")
	T.eq(R.ChargeSkipWhy(save({ hitBy = 1, enemies = 1 })), "no-gank", "a 1 v 1 is no gank")
	T.eq(R.ChargeSkipWhy(save({ hitBy = 1, enemies = 2 })), nil, "hit by 1 while 2 enemies are on 1 ally: gank")
	T.eq(R.ChargeSkipWhy(save({ hitBy = 0, enemies = 3 })), "no-gank", "enemies near but nobody hits it")
	T.eq(R.ChargeSkipWhy(save({ hitBy = 0, selfHp = 0.2 })), "no-gank", "no gank comes first (it is not logged)")
	T.eq(R.ChargeSkipWhy(save({ selfHp = 0.35 })), "low-hp", "Spirit Breaker under 40%")
	T.eq(R.ChargeSkipWhy(save({ retreating = true })), "retreat", "retreating")
	-- maintainer (#208): being hit is no reason to stay; under 40% / retreating only when it is also his escape
	T.eq(R.ChargeSkipWhy(save({ hit = true })), nil, "being hit does not block the save")
	T.eq(R.ChargeSkipWhy(save({ hit = true, selfHp = 0.3 })), "low-hp", "low and hit, charging into his attackers")
	T.eq(R.ChargeSkipWhy(save({ hit = true, away = true, selfHp = 0.3 })), nil, "low and hit, charging away: escape")
	T.eq(R.ChargeSkipWhy(save({ away = true, selfHp = 0.3 })), "low-hp", "low, not hit: no escape needed")
	T.eq(R.ChargeSkipWhy(save({ hit = true, away = true, retreating = true })), nil, "retreating, away: escape")
	T.eq(R.ChargeSkipWhy(save({ dist = 1200 })), "near", "the near rules cover it")
	T.eq(R.ChargeSkipWhy(save({ tower = true })), "tower", "2 vs 2 under their tower")
	T.eq(R.ChargeSkipWhy(save({ tower = true, allies = 3, enemies = 2 })), nil, "already ours: tower is fine")
end)

T.test("charge rules: the save charge has a travel-time cap (#47 games 099 and 100)", function()
	local R = rules()
	T.eq(R.MAX_SAVE_ETA, 9, "the cap")
	-- game 100 t=475: eta=28.5 ttd=29.9 (the ally dies 1.4s after he lands): in danger, but far too far
	T.eq(
		R.ChargeSkipWhy(save({ eta = 28.5, dist = 14724, lossRate = 900 / 29.9, allyHpRatio = 0.56 })),
		"too-far",
		"game 100 t=475"
	)
	T.eq(R.ChargeSkipWhy(save({ eta = 9.5, lossRate = 900 / 12, allyHpRatio = 0.3 })), "too-far", "just over 9s")
	T.eq(R.ChargeSkipWhy(save({ eta = 8.5, lossRate = 900 / 12, allyHpRatio = 0.3 })), nil, "just under 9s")
end)

T.test("charge rules: the near charges (engage, an ally's target)", function()
	local R = rules()
	local function near(kind, over)
		local s = { kind = kind, selfHp = 0.8, dist = 900, eta = 2, allies = 1, enemies = 2, tower = false }
		for k, v in pairs(over or {}) do
			s[k] = v
		end
		return s
	end
	for _, kind in ipairs({ "engage", "ally-target" }) do
		T.eq(R.ChargeSkipWhy(near(kind)), nil, kind .. ": 2 vs 2, no near rule under 1600")
		T.eq(R.ChargeSkipWhy(near(kind, { eta = 20 })), nil, kind .. ": no travel-time rule")
		-- game 100 t=1179: from 0.71 HP onto Lina into 3-4 heroes, dead 4s later
		T.eq(R.ChargeSkipWhy(near(kind, { allies = 0, enemies = 3 })), "outnumbered", kind .. ": 1 vs 3")
		T.eq(R.ChargeSkipWhy(near(kind, { allies = 1, enemies = 3 })), "outnumbered", kind .. ": 2 vs 3")
		T.eq(R.ChargeSkipWhy(near(kind, { selfHp = 0.3 })), "low-hp", kind .. ": under 40%")
		T.eq(R.ChargeSkipWhy(near(kind, { retreating = true })), "retreat", kind .. ": retreating")
		T.eq(R.ChargeSkipWhy(near(kind, { tower = true })), "tower", kind .. ": 2 vs 2 under their tower")
		T.eq(R.ChargeSkipWhy(near(kind, { tower = true, allies = 3 })), nil, kind .. ": 3 allies vs 2 there already")
		T.eq(R.ChargeSkipWhy(near(kind, { hitBy = 0 })), nil, kind .. ": no gank rule (save only)")
	end
end)

T.test("charge rules: no engage charge under 0.65 HP while hit (#136 game 102, 12:10)", function()
	local R = rules()
	local function engage(over)
		local s = { kind = "engage", selfHp = 0.64, dist = 700, eta = 1.6, allies = 2, enemies = 2, tower = false }
		for k, v in pairs(over or {}) do
			s[k] = v
		end
		return s
	end
	-- game 102 t=730: hit=yes hp=0.64, 3 v 2 at the landing; he landed at 0.24 and died 5s later
	T.eq(R.ChargeSkipWhy(engage({ hitRecent = true, hit = true })), "hit-low", "game 102 t=730")
	T.eq(R.ChargeSkipWhy(engage({ hitRecent = true })), "hit-low", "hit 1.5-2s ago counts too")
	T.eq(R.ChargeSkipWhy(engage({ hitRecent = false })), nil, "not hit: the old rules")
	T.eq(R.ChargeSkipWhy(engage({ hitRecent = true, selfHp = 0.66 })), nil, "hit at 0.66: go")
	T.eq(R.ChargeSkipWhy(engage({ hitRecent = true, selfHp = 0.3 })), "low-hp", "under 0.4: the low-hp rule first")
	-- an ally's target keeps its rules
	T.eq(R.ChargeSkipWhy(engage({ kind = "ally-target", hitRecent = true })), nil, "ally-target: no hit-low rule")
end)

T.test("charge rules: no push or farm creep charge with an enemy hero seen near (#136 game 102)", function()
	local R = rules()
	T.eq(R.CreepChargeSkipWhy("farm", 1500), "enemy-near", "an enemy hero seen 1500 away")
	T.eq(R.CreepChargeSkipWhy("push", 2000), "enemy-near", "at 2000")
	T.eq(R.CreepChargeSkipWhy("push", 2001), nil, "just beyond 2000")
	T.eq(R.CreepChargeSkipWhy("farm", nil), nil, "no enemy hero seen in 5s")
	T.eq(R.CreepChargeSkipWhy("escape", 300), nil, "the escape charge is never skipped here")
	T.eq(R.CreepChargeSkipWhy("laning", 300), nil, "laning keeps its own no-enemy test")
end)

local function peel(over)
	local s = {
		kind = "peel",
		selfHp = 0.82,
		retreating = false,
		hit = false,
		away = false,
		dist = 900,
		eta = 2,
		allies = 1,
		enemies = 2,
		hitBy = 2,
		allyHp = 532,
		allyHpRatio = 0.76,
		lossRate = 532 / 4,
		tower = false,
	}
	for k, v in pairs(over or {}) do
		s[k] = v
	end
	return s
end

T.test("charge rules: the peel charge for an ally ganked next to him (#136 game 102)", function()
	local R = rules()
	-- game 102 t=191: Huskar 0.76, hit by Dark Willow and Sniper, dead 4s later; Spirit Breaker 0.82, 2 v 2
	T.eq(R.ChargeSkipWhy(peel()), nil, "game 102 t=191: Huskar dies within 5s, 2 v 2: go")
	T.eq(R.ChargeSkipWhy(peel({ eta = 2.9 })), nil, "no travel-time limit: dies in 4s, lands in 2.9s")
	-- #136 game 106: the start margin (1s, the rate lags a burst)
	T.eq(R.ChargeSkipWhy(peel({ eta = 3.5 })), "thin-margin", "dies in 4s, lands in 3.5s: under 1s to spare")
	-- #136 game 105 8:33: eta=2.8 ttd=1.6, Huskar dead at 8:37 and Spirit Breaker alone next to two at 8:44
	T.eq(R.ChargeSkipWhy(peel({ eta = 2.8, lossRate = 532 / 1.6 })), "too-late", "game 105 8:33: dies before he lands")
	T.eq(R.ChargeSkipWhy(peel({ eta = 4 })), "too-late", "dies at the moment he lands")
	-- the save's gank test (him not counted): 1 hitting in a 2 v 2 lane passes, the danger test decides
	T.eq(R.ChargeSkipWhy(peel({ hitBy = 1, enemies = 2 })), nil, "1 hitting in a 2 v 2 lane, the ally dying")
	T.eq(R.ChargeSkipWhy(peel({ hitBy = 1, enemies = 2, lossRate = 532 / 10 })), "no-danger", "2 v 2 lane harass")
	T.eq(R.ChargeSkipWhy(peel({ hitBy = 1, enemies = 1 })), "no-gank", "a 1 v 1 next to him is no gank")
	T.eq(R.ChargeSkipWhy(peel({ hitBy = 1, enemies = 3 })), "outnumbered", "2 vs 3 with him")
	T.eq(R.ChargeSkipWhy(peel({ hitBy = 0, selfHp = 0.2 })), "no-gank", "no gank comes first (not logged)")
	T.eq(R.ChargeSkipWhy(peel({ dist = 500 })), "too-close", "under 600: no run-up")
	T.eq(R.ChargeSkipWhy(peel({ dist = 1700 })), "far", "beyond 1600: the save rule's")
	local noSample = peel()
	noSample.lossRate = nil
	T.eq(R.ChargeSkipWhy(noSample), "no-sample", "no HP history: no guess")
	T.eq(R.ChargeSkipWhy(peel({ lossRate = 0, allyHpRatio = 0.3 })), "no-danger", "low but losing no HP")
	T.eq(R.ChargeSkipWhy(peel({ lossRate = 532 / 8 })), "no-danger", "above half, dies in 8s: lane harass")
	T.eq(R.ChargeSkipWhy(peel({ lossRate = 532 / 8, allyHpRatio = 0.45 })), nil, "under half and losing HP")
	T.eq(R.ChargeSkipWhy(peel({ lossRate = 532 / 1 })), "too-late", "dies in 1s, lands in 2s: too late")
	T.eq(R.ChargeSkipWhy(peel({ enemies = 4, hitBy = 3 })), "outnumbered", "2 vs 4")
	T.eq(R.ChargeSkipWhy(peel({ tower = true })), "tower", "2 vs 2 under their tower")
	T.eq(R.ChargeSkipWhy(peel({ selfHp = 0.35 })), "low-hp", "Spirit Breaker under 40%")
	T.eq(R.ChargeSkipWhy(peel({ retreating = true })), "retreat", "retreating")
end)

T.test("charge rules: the start margin of a save or peel charge (#136 game 106)", function()
	local R = rules()
	-- game 106 t=799: Huskar ttd=3.3 eta=2.9 hitBy=3 (dead at t=800), 3 v 3
	T.eq(
		R.ChargeSkipWhy(peel({ eta = 2.9, lossRate = 532 / 3.3, hitBy = 3, enemies = 3, allies = 2 })),
		"thin-margin",
		"game 106 t=799"
	)
	-- game 106 t=1611: Keeper ttd=1.8 eta=1.6
	T.eq(R.ChargeSkipWhy(peel({ eta = 1.6, lossRate = 532 / 1.8 })), "thin-margin", "game 106 t=1611")
	-- game 106 t=1738: Huskar ttd=3.5 eta=2.2 hitBy=4, 4 v 4: passes the margin (3.2) and 1.5 x eta (3.3)
	local t1738 = { eta = 2.2, lossRate = 532 / 3.5, hitBy = 4, enemies = 4, allies = 3 }
	T.eq(R.ChargeSkipWhy(peel(t1738)), nil, "game 106 t=1738 without a burst read")
	t1738.burstTtd = 2.5
	T.eq(R.ChargeSkipWhy(peel(t1738)), "burst", "the attackers' estimate: dies in 2.5s")
	t1738.burstTtd = 3.5
	T.eq(R.ChargeSkipWhy(peel(t1738)), nil, "the estimate leaves 1.3s")
	-- 3+ on the ally: ttd also needs 1.5 x eta
	T.eq(R.MarginWhy(4.4, 3.2, 3, nil), "thin-margin", "4.4 < 4.8")
	T.eq(R.MarginWhy(4.4, 3.2, 2, nil), nil, "2 on the ally: eta + 1 only")
	T.eq(R.MarginWhy(5, 3.2, 3, nil), nil, "5 >= 4.8")
	T.eq(R.MarginWhy(5, 3.2, 2, 1), nil, "the burst read only with 3+ on the ally")
	T.eq(R.MarginWhy(math.huge, 3, 4, nil), nil, "not losing HP: the danger test decides")
	-- game 106 t=1485: a save for Templar Assassin ttd=5.4 eta=2.4 hitBy=4 (dead at t=1486)
	T.eq(
		R.ChargeSkipWhy(save({ dist = 1710, eta = 2.4, lossRate = 900 / 5.4, hitBy = 4, enemies = 4, allies = 3 })),
		nil,
		"game 106 t=1485 without a burst read"
	)
	T.eq(
		R.ChargeSkipWhy(
			save({ dist = 1710, eta = 2.4, lossRate = 900 / 5.4, hitBy = 4, enemies = 4, allies = 3, burstTtd = 2 })
		),
		"burst",
		"game 106 t=1485 with the attackers' estimate under eta + 1"
	)
	T.eq(R.ChargeSkipWhy(save({ eta = 6, lossRate = 900 / 6.5 })), "thin-margin", "a save: 0.5s to spare")
	-- #136 game 107: in a team fight (3+ v 3+ around the ally) the game 106 t=1738 peel is skipped too
	t1738.teamFight = true
	T.eq(R.ChargeSkipWhy(peel(t1738)), "fight-margin", "game 106 t=1738 in its 4 v 4: 3.5 < 2 x 2.2")
	T.eq(R.BurstTtd(900, 0), nil, "no damage estimate")
	T.near(R.BurstTtd(900, 900), 3, 0.001, "900 HP, 900 damage in 3s")
end)

T.test("charge rules: start and cancel share LandingWhy (#136 game 109 outnumbered)", function()
	local R = rules()
	-- same formula: ours includes him; outnumbered when ours < enemies; tower when not already winning without him
	T.eq(R.LandingWhy(2, 2, false), nil, "2 v 2: go")
	T.eq(R.LandingWhy(2, 3, false), "outnumbered", "2 v 3: skip / cancel")
	T.eq(R.LandingWhy(3, 2, false), nil, "3 v 2: go")
	T.eq(R.LandingWhy(2, 2, true), "tower", "2 v 2 under tower")
	T.eq(R.LandingWhy(4, 2, true), nil, "4 v 2 under tower: already ours")
	-- ChargeSkipWhy and CancelWhy both call LandingWhy (allies+1 vs ours)
	T.eq(R.ChargeSkipWhy(save({ allies = 1, enemies = 3, hitBy = 3 })), "outnumbered", "start: allies+1 < enemies")
	local cancelBase = {
		kind = "save",
		distLeft = 4000,
		ours = 2,
		enemies = 3,
		tower = false,
		allyDead = false,
		allySafeFor = 0,
	}
	T.eq(R.CancelWhy(cancelBase), "outnumbered", "cancel: same ours < enemies")
	T.eq(R.ChargeSkipWhy(save({ allies = 1, enemies = 2, hitBy = 2 })), nil, "start 2 v 2: go")
	cancelBase.enemies = 2
	T.eq(R.CancelWhy(cancelBase), nil, "cancel 2 v 2: keep")
	-- WorseLanding: save/peel take the worse of target and ally spots (game 109 t=1580: 3 v 2 at target, 2 v 4 at ally)
	local ours, enemies = R.WorseLanding(3, 2, 2, 4)
	T.eq(ours, 2, "worse ours")
	T.eq(enemies, 4, "worse enemies")
	T.eq(R.LandingWhy(ours, enemies, false), "outnumbered", "game 109 t=1580 shape: skip at start")
	ours, enemies = R.WorseLanding(2, 2, 2, 3)
	T.eq(R.LandingWhy(ours, enemies, false), "outnumbered", "game 109 t=1849 shape: 2 v 3 at ally")
	ours, enemies = R.WorseLanding(3, 2, nil, nil)
	T.eq(ours, 3, "no ally spot: keep target")
	T.eq(enemies, 2, "no ally spot: keep target enemies")
end)

T.test("charge rules: no long save for an ally already critical (#136 game 109)", function()
	local R = rules()
	T.eq(R.CRITICAL_HP, 0.25, "critical HP ratio")
	T.eq(R.CRITICAL_MARGIN, 3.0, "spare time when critical")
	T.eq(R.DYING_GRACE, 0.5, "grace unchanged: start gate preferred over a longer cancel")
	-- game 109 t=286: charge why=save ally=huskar eta=7.4 ttd=9.0 allyHp=0.15 burst=1.8 hitBy=2; cancelled
	-- ally-dying at t=287 since=0.7 allyTtd=2.3, CD 22s for took=0.8
	local t286 = {
		eta = 7.4,
		lossRate = 900 / 9.0,
		allyHpRatio = 0.15,
		hitBy = 2,
		allies = 1,
		enemies = 2,
		burstTtd = 1.8,
	}
	T.eq(R.ChargeSkipWhy(save(t286)), "won't-arrive", "game 109 t=286: 9.0 < 7.4 + 3")
	-- without the critical read the old thin-margin (eta + 1) would have passed
	T.eq(R.MarginWhy(9.0, 7.4, 2, nil, false, nil), nil, "no allyHpRatio: old rules pass")
	T.eq(R.MarginWhy(9.0, 7.4, 2, nil, false, 0.15), "won't-arrive", "critical + little spare")
	-- burst still catches a critical ally whose rate looks OK (ttd clears CRITICAL_MARGIN) but estimate does not
	T.eq(R.MarginWhy(11.0, 7.4, 2, 1.8, false, 0.15), "burst", "critical: burst at any hitBy")
	T.eq(R.MarginWhy(11.0, 7.4, 2, 1.8, false, 0.4), nil, "not critical: burst only with 3+ hitters")
	-- a critical ally on a short peel with room still goes
	T.eq(
		R.ChargeSkipWhy(peel({ eta = 2, lossRate = 532 / 6, allyHpRatio = 0.15, hitBy = 2 })),
		nil,
		"critical but lands in 2s with 4s spare: go"
	)
	-- just under CRITICAL_HP with CRITICAL_MARGIN spare: go
	T.eq(R.ChargeSkipWhy(save({ eta = 6, lossRate = 900 / 9.5, allyHpRatio = 0.24 })), nil, "0.24 HP, 3.5s spare: go")
	T.eq(
		R.ChargeSkipWhy(save({ eta = 6, lossRate = 900 / 8.5, allyHpRatio = 0.24 })),
		"won't-arrive",
		"0.24 HP, 2.5s spare: skip"
	)
end)

T.test("charge rules: a save or peel in a team fight around the ally (#136 game 107)", function()
	local R = rules()
	T.ok(R.IsTeamFight(3, 3), "3 v 3 is a team fight")
	T.ok(R.IsTeamFight(5, 5), "5 v 5")
	T.ok(not R.IsTeamFight(2, 4), "2 of ours: no")
	T.ok(not R.IsTeamFight(4, 2), "2 enemies: no")
	T.ok(not R.IsTeamFight(nil, nil), "not counted: no")
	-- game 107 t=1510: Templar Assassin ttd=4.4 eta=2.2 burst=3.9 hitBy=3 in a 5 v 5, dead 1-2s after the cast. The
	-- ttd read alone is on the edge (4.4 = 2 x 2.2); the burst read (3.9 < 4.4) stops it.
	local t1510 = { eta = 2.2, lossRate = 532 / 4.4, hitBy = 3, allies = 4, enemies = 5, burstTtd = 3.9 }
	T.eq(R.ChargeSkipWhy(peel(t1510)), nil, "game 107 t=1510 without the team-fight read: the old rules passed it")
	t1510.teamFight = true
	T.eq(R.ChargeSkipWhy(peel(t1510)), "fight-margin", "game 107 t=1510: burst 3.9 < 2 x 2.2")
	-- game 107 t=1721: ttd=3.8 eta=2.2 burst=4.0 hitBy=3 in a 4 v 4
	local t1721 = { eta = 2.2, lossRate = 532 / 3.8, hitBy = 3, allies = 3, enemies = 4, burstTtd = 4.0 }
	T.eq(R.ChargeSkipWhy(peel(t1721)), nil, "game 107 t=1721 without the team-fight read")
	t1721.teamFight = true
	T.eq(R.ChargeSkipWhy(peel(t1721)), "fight-margin", "game 107 t=1721: ttd 3.8 < 2 x 2.2")
	-- room enough in a fight: both reads at 2 x eta or more
	T.eq(
		R.ChargeSkipWhy(
			peel({ eta = 2, lossRate = 532 / 4.5, hitBy = 3, allies = 3, enemies = 4, burstTtd = 4.2, teamFight = true })
		),
		nil,
		"ttd 4.5 and burst 4.2 against 4: go"
	)
	-- the burst read counts in a fight whatever the number of hitters
	T.eq(R.MarginWhy(5, 2, 1, 3, true), "fight-margin", "1 hitter, but the fight's burst says 3s against 4")
	T.eq(R.MarginWhy(5, 2, 1, 3, false), nil, "no fight: the burst read only with 3+ on the ally")
	T.eq(R.MarginWhy(math.huge, 2, 2, 1, true), nil, "not losing HP: the danger test decides (no-danger)")
	-- a save in a fight too
	T.eq(
		R.ChargeSkipWhy(
			save({ dist = 2400, eta = 3, lossRate = 900 / 5, hitBy = 3, allies = 3, enemies = 3, teamFight = true })
		),
		"fight-margin",
		"a save: dies in 5s, lands in 3s, 3 v 3 there"
	)
end)

T.test("charge rules: no save or peel under 0.65 HP while hit and not outnumbering (#136 game 107 t=375)", function()
	local R = rules()
	-- game 107 t=375: peel for Huskar, ttd=4.3 eta=2.1, 2 v 2 with him, hit=yes hp=0.45; rooted where he landed, dead
	local t375 = { eta = 2.1, lossRate = 532 / 4.3, allyHpRatio = 0.58, selfHp = 0.45, hit = true, hitRecent = true }
	T.eq(R.ChargeSkipWhy(peel(t375)), "hit-low", "game 107 t=375")
	-- #136 game 110 2:48: peel at hp=0.44, hit=no, 2 v 2; rooted on landing, dead at t=172. No hit needed any more.
	t375.hitRecent = false
	t375.hit = false
	T.eq(R.ChargeSkipWhy(peel(t375)), "hit-low", "game 110 2:48: hurt and even, not hit")
	T.eq(R.ChargeSkipWhy(peel({ selfHp = 0.44, allies = 1, enemies = 3 })), "hit-low", "hurt and outnumbered")
	t375.hit = true
	t375.hitRecent = true
	t375.allies = 2
	T.eq(R.ChargeSkipWhy(peel(t375)), nil, "3 v 2 with him: his side outnumbers them")
	t375.allies = 1
	t375.selfHp = 0.66
	T.eq(R.ChargeSkipWhy(peel(t375)), nil, "hit at 0.66: go")
	-- #208: a charge away from his attackers still goes
	T.eq(R.ChargeSkipWhy(save({ selfHp = 0.5, hit = true, hitRecent = true, away = true })), nil, "save as his escape")
	T.eq(R.ChargeSkipWhy(save({ selfHp = 0.5, hit = true, hitRecent = true })), "hit-low", "a save into them, 2 v 2")
	T.eq(
		R.ChargeSkipWhy(save({ selfHp = 0.5, hitRecent = true, allies = 2 })),
		nil,
		"a save into a 3 v 2: being hit does not block it (#208)"
	)
	T.eq(R.ChargeSkipWhy(save({ hit = true, selfHp = 0.3, away = true, hitRecent = true })), nil, "low, escape")
end)

T.test("charge rules: the time left of a running charge (#136 game 106)", function()
	local R = rules()
	-- at the start it is the whole charge without the cast point
	T.near(R.ChargeEtaLeft(3000, 300, 275, 0, 1.5, 25), R.ChargeEta(3000, 300, 275, 1.5, 25, 0), 0.001, "since 0")
	-- after the windup: the full speed
	T.near(R.ChargeEtaLeft(1150, 300, 275, 2, 1.5, 25), 2, 0.001, "1150 at 575")
	-- game 106 t=799: 1565 left 0.2s in, 355 + 275 bonus: not the 3.7 read at his windup speed (1565 / 423)
	local left = R.ChargeEtaLeft(1565, 355, 275, 0.2, 1.5, 25)
	T.ok(left < 3.2 and left > 2.4, "game 106 t=799: " .. tostring(left))
	-- half the windup gone: faster than restarting it
	T.ok(R.ChargeEtaLeft(2000, 300, 275, 0.75) < R.ChargeEta(2000, 300, 275, 0.75, 25, 0), "the speed share kept")
end)

T.test("charge rules: the peel target", function()
	local R = rules()
	local function c(dist, hits, damage, distToAlly)
		return { dist = dist, hits = hits, damage = damage, distToAlly = distToAlly }
	end
	T.eq(R.PeelPick({ c(900, true, 100, 600), c(1000, true, 250, 500) }), 2, "the attacker hurting the ally most")
	T.eq(R.PeelPick({ c(900, false, 0, 200), c(1000, true, 50, 600) }), 2, "an attacker before a bystander")
	T.eq(R.PeelPick({ c(900, false, 0, 700), c(1000, false, 0, 300) }), 2, "no attacker: the nearest to the ally")
	T.eq(R.PeelPick({ c(400, true, 300, 100), c(1000, true, 50, 600) }), 2, "the one under 600 is skipped")
	local index, why = R.PeelPick({ c(400, true, 300, 100) })
	T.eq(index, nil, "only one under 600")
	T.eq(why, "too-close", "logged as too-close")
	index, why = R.PeelPick({ c(2000, true, 300, 100) })
	T.eq(why, "far", "only one beyond 1600: the save rule's")
	index, why = R.PeelPick({})
	T.eq(why, "no-target", "nobody chargeable")
end)

T.test("charge rules: the teamfight charge", function()
	local R = rules()
	local fight = { kind = "fight", selfHp = 0.7, dist = 3500, eta = 5, allies = 3, enemies = 3, tower = false }
	T.eq(R.ChargeSkipWhy(fight), nil, "3 v 3, lands in 5s")
	fight.eta = 8
	T.eq(R.ChargeSkipWhy(fight), "too-far", "lands after 7s")
	fight.eta, fight.allies, fight.enemies = 5, 2, 5
	T.eq(R.ChargeSkipWhy(fight), "outnumbered", "3 vs 5 after he lands")
	fight.allies, fight.enemies, fight.tower = 3, 4, true
	T.eq(R.ChargeSkipWhy(fight), "tower", "4 vs 4 under their tower")
	fight.selfHp = 0.3
	T.eq(R.ChargeSkipWhy(fight), "low-hp", "low HP first")
	fight.hit, fight.away, fight.tower = true, true, false
	T.eq(R.ChargeSkipWhy(fight), nil, "low HP but the charge is his escape")
end)

local function running(over)
	local c =
		{ kind = "save", distLeft = 4000, ours = 2, enemies = 2, tower = false, allyDead = false, allySafeFor = 0 }
	for k, v in pairs(over or {}) do
		c[k] = v
	end
	return c
end

T.test("charge rules: cancel a running long charge", function()
	local R = rules()
	T.eq(R.CancelWhy(running()), nil, "2 v 2, ally still in trouble: keep going")
	T.eq(R.CancelWhy(running({ allyDead = true })), "ally-dead", "the ally died")
	T.eq(R.CancelWhy(running({ allySafeFor = 0.5 })), nil, "safe for a moment only")
	T.eq(R.CancelWhy(running({ allySafeFor = 1.2 })), "ally-safe", "the ally got away")
	T.eq(R.CancelWhy(running({ allySafeFor = 5, kind = "fight" })), nil, "a fight charge has no ally to check")
	-- game 072 t=878: allies=0 enemies=4 at Dire's mid tier 1
	T.eq(R.CancelWhy(running({ ours = 1, enemies = 4 })), "outnumbered", "game 072: alone against four")
	T.eq(R.CancelWhy(running({ tower = true, towerDist = 2500 })), "tower", "2 v 2 under their tower")
	T.eq(R.CancelWhy(running({ tower = true, towerDist = 2500, ours = 4 })), nil, "4 v 2: the fight is ours")
	T.eq(R.CancelWhy(running({ tower = true, towerDist = 950, ours = 1, enemies = 4 })), nil, "inside range + 300")
	T.eq(R.CancelWhy(running({ tower = true, towerDist = 1010 })), "tower", "just outside range + 300")
	T.eq(R.CancelWhy(running({ distLeft = 500, ours = 1, enemies = 3 })), nil, "next to the target: committed")
	-- #136 game 105 25:16: a save for Zeus, 2 v 2 at the start; Zeus at 0.18 by 25:18 and fleeing, dead at 25:27
	T.eq(R.CancelWhy(running({ allyDying = true })), "ally-dying", "game 105: the ally dies before he lands, 1 v 2")
	T.eq(R.CancelWhy(running({ allyDying = true, ours = 3 })), nil, "another ally is there: 2 v 2 without it")
	T.eq(R.CancelWhy(running({ allyDying = true, kind = "peel" })), "ally-dying", "the peel the same")
	T.eq(R.CancelWhy(running({ allyDying = true, kind = "fight" })), nil, "a fight charge has no ganked ally")
	T.eq(R.CancelWhy(running({ allyDying = true, distLeft = 500 })), nil, "next to the target: committed")
	-- #136 game 106: every ally-dying cancel came 0.2-0.3s after the cast
	T.eq(R.CancelWhy(running({ allyDying = true, sinceStart = 0.3 })), nil, "game 106: in the first 0.5s")
	T.eq(R.CancelWhy(running({ allyDying = true, sinceStart = 0.5 })), "ally-dying", "after 0.5s")
	T.eq(
		R.CancelWhy(running({ ours = 1, enemies = 3, sinceStart = 0.2 })),
		"outnumbered",
		"the grace is ally-dying only"
	)
end)

T.test("charge rules: when a ganked ally no longer needs the save", function()
	local R = rules()
	T.ok(R.AllySafe(0, false, true, 300, 0.2), "no enemy near it")
	T.ok(R.AllySafe(2, true, true, 300, 0.2), "back home")
	T.ok(R.AllySafe(2, false, false, 0, 0.6), "not hit, not losing HP, above half")
	T.ok(not R.AllySafe(2, false, false, 0, 0.3), "not hit but low with enemies near")
	T.ok(not R.AllySafe(2, false, true, 0, 0.9), "still being hit")
	T.ok(not R.AllySafe(2, false, false, nil, 0.9), "no HP sample: not safe")
end)

T.test("charge rules: away from the attackers", function()
	local R = rules()
	local me = { x = 0, y = 0 }
	local melee = { { x = 150, y = 0 } }
	T.ok(R.IsAway(me, { x = -3000, y = 0 }, melee), "melee attacker east, charge west")
	T.ok(not R.IsAway(me, { x = 3000, y = 0 }, melee), "charge through the attacker")
	T.ok(R.IsAway(me, { x = 0, y = 3000 }, melee), "sideways: the path never gets closer to it")
	T.ok(not R.IsAway(me, { x = 3000, y = 3000 }, melee), "diagonal past the attacker: gets closer first")
	local ranged = { { x = 600, y = 0 } }
	T.ok(not R.IsAway(me, { x = 3000, y = 200 }, ranged), "target beyond a ranged attacker")
	T.ok(not R.IsAway(me, { x = 3000, y = 1500 }, ranged), "path within 400 of a ranged attacker")
	T.ok(R.IsAway(me, { x = -2000, y = 3000 }, ranged), "away from a ranged attacker")
	T.ok(not R.IsAway(me, { x = -3000, y = 0 }, { { x = 150, y = 0 }, { x = -2000, y = 100 } }), "one attacker ahead")
	T.ok(not R.IsAway(me, { x = -3000, y = 0 }, {}), "no attacker seen: not an escape")
end)

T.test("charge rules: target score", function()
	local R = rules()
	local hitter = R.TargetScore({ hp = 0.9, core = false, hitsAlly = true, distToSpot = 300 })
	local lowCore = R.TargetScore({ hp = 0.2, core = true, hitsAlly = false, distToSpot = 300 })
	T.ok(hitter > lowCore, "save: the hero hurting the ally first")
	local low = R.TargetScore({ hp = 0.3, core = false, distToSpot = 400 })
	local full = R.TargetScore({ hp = 1.0, core = false, distToSpot = 100 })
	T.ok(low > full, "fight: the lower one")
	local core = R.TargetScore({ hp = 0.6, core = true, distToSpot = 400 })
	local support = R.TargetScore({ hp = 0.6, core = false, distToSpot = 400 })
	T.ok(core > support, "fight: a core over a support at the same HP")
end)

T.test("charge rules: Shadow Walk during a charge (#136 game 102)", function()
	local R = rules()
	T.eq(R.ChargeItemWhyNot(5, 1), nil, "5s left, another enemy near the path: cast")
	T.eq(R.ChargeItemWhyNot(1.5, 2), "short", "about to land: no")
	T.eq(R.ChargeItemWhyNot(8, 0), "alone", "a save across the map with no other enemy near: no")
	T.near(R.DistToPath({ x = 0, y = 0 }, { x = 3000, y = 0 }, { x = 1500, y = 800 }), 800, 0.01, "beside the path")
	T.near(R.DistToPath({ x = 0, y = 0 }, { x = 3000, y = 0 }, { x = 3600, y = 0 }), 600, 0.01, "past the target")
end)

T.test(
	"charge rules: a save or peel starts only when his side outnumbers them at the landing (#136 game 110)",
	function()
		local R = rules()
		T.eq(R.SAVE_START_MARGIN, 1, "one more of ours than theirs")
		-- game 110 t=1043 (3 v 3) and t=2149 (2 v 2): peels cancelled why=outnumbered 0.0-0.6s after the cast
		T.eq(R.StartLandingWhy("peel", 3, 3, false), "even", "t=1043: 3 v 3")
		T.eq(R.StartLandingWhy("peel", 2, 2, false), "even", "t=2149: 2 v 2")
		T.eq(R.StartLandingWhy("save", 2, 2, false), "even", "a save the same")
		T.eq(R.StartLandingWhy("peel", 3, 2, false), nil, "3 v 2: go")
		T.eq(R.StartLandingWhy("peel", 2, 3, false), "outnumbered", "outnumbered first")
		T.eq(R.StartLandingWhy("save", 3, 2, true), "tower", "3 v 2 under their tower: LandingWhy's tower rule")
		T.eq(R.StartLandingWhy("save", 4, 2, true), nil, "4 v 2 under their tower: already ours")
		-- the other kinds keep LandingWhy (even is fine)
		T.eq(R.StartLandingWhy("engage", 2, 2, false), nil, "engage 2 v 2")
		T.eq(R.StartLandingWhy("ally-target", 2, 2, false), nil, "ally-target 2 v 2")
		T.eq(R.StartLandingWhy("fight", 3, 3, false), nil, "fight 3 v 3")
		-- the cancel stays at ours < enemies: one hero more after the start does not cancel at once
		T.eq(
			R.CancelWhy({ kind = "peel", distLeft = 1300, ours = 3, enemies = 3, tower = false }),
			nil,
			"3 v 2 -> 3 v 3"
		)
		T.eq(
			R.CancelWhy({ kind = "peel", distLeft = 1300, ours = 3, enemies = 4, tower = false }),
			"outnumbered",
			"3 v 4"
		)
	end
)

T.test("charge rules: a fresh Bramble Maze at the landing (#136 game 110 2:48)", function()
	local R = rules()
	local mazes = { { at = 167, x = 6377, y = -3430 } }
	T.ok(R.InFreshMaze(mazes, 168, 6377 + 137, -3430), "1s old, 137 from the cast spot")
	T.ok(R.InFreshMaze(mazes, 179, 6377 + 589, -3430), "12s old, at the edge (500 + latch 90)")
	T.ok(not R.InFreshMaze(mazes, 179.5, 6377, -3430), "older than 12s")
	T.ok(not R.InFreshMaze(mazes, 168, 6377 + 700, -3430), "outside the maze")
	T.ok(not R.InFreshMaze({}, 168, 0, 0), "no maze")
	T.ok(not R.InFreshMaze(nil, 168, 0, 0), "no list")
end)

T.test("charge rules: the escape charge's candidates (#136 game 110)", function()
	local R = rules()
	T.eq(R.EscapeCandidateWhy(1100, 5000, 9000), "close", "under the 1200 clear run")
	T.eq(R.EscapeCandidateWhy(1300, 8600, 9000), "back", "only 400 nearer the escape spot")
	T.eq(R.EscapeCandidateWhy(1300, 8400, 9000), nil, "600 nearer: a candidate (the old rule needed 1600 and 1000)")
	T.eq(R.EscapeCandidateWhy(3000, 9500, 9000), "back", "farther from the escape spot")
	T.eq(R.ESCAPE_HP, 0.6, "asked under 0.6 HP (was 0.5)")
	T.eq(R.ESCAPE_ENEMY_RANGE, 800, "with an enemy hero within 800 (was 500)")
end)

T.test(
	"charge rules: the escape charge goes toward home and only when he lives to get clear (#136 game 103)",
	function()
		local R = rules()
		local me, home = { x = 0, y = 0 }, { x = -5000, y = 0 }
		T.near(R.AngleFrom(me, home, { x = -3000, y = 0 }), 0, 0.01, "straight home")
		T.near(R.AngleFrom(me, home, { x = 3000, y = 0 }), 180, 0.01, "straight away from home")
		T.near(R.AngleFrom(me, home, { x = -2000, y = 2000 }), 45, 0.01, "45 degrees off")
		T.eq(R.AngleFrom(me, me, { x = 1, y = 0 }), 180, "no direction home: never toward it")
		-- t=947: a creep nearer home but off to the side, and one behind him
		T.eq(select(2, R.EscapePick({ { angle = 80, eta = 9 }, { angle = 170, eta = 4 } }, 2.4, 10)), "off-path")
		T.eq(select(2, R.EscapePick({}, 2.4, 10)), "no-target", "no creep at all")
		-- the quickest one toward home, not the first one found
		T.eq(R.EscapePick({ { angle = 50, eta = 9 }, { angle = 10, eta = 4 }, { angle = 90, eta = 3 } }, 2.4, 10), 2)
		T.eq(R.EscapePick({ { angle = 60, eta = 5 } }, 2.4, nil), 1, "on the edge of the cone; ttd unknown: go")
		T.eq(R.EscapePick({ { angle = 20, eta = 5 } }, 2.4, math.huge), 1, "not losing HP: go")
		-- t=1594: 0.06 HP, he dies before the charge carries him clear
		T.eq(select(2, R.EscapePick({ { angle = 20, eta = 12 } }, 2.4, 0.6)), "too-slow")
		-- t=947: about 10s to the creep, 4-6s to die at his loss: no
		T.eq(select(2, R.EscapePick({ { angle = 20, eta = 10 } }, 2.4, 5)), "too-slow", "arrives after he dies")
		T.eq(R.EscapePick({ { angle = 20, eta = 3 } }, 2.4, 3.5), 1, "arrives just before he would die: go")
		T.eq(select(2, R.EscapePick({ { angle = 20, eta = 1 } }, 2.4, 2)), "too-slow", "never under the clear run")
	end
)
