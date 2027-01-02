-- bots/lib/systems/relocate_rules.lua (#47): Io's Relocate save, the damage rate, the return decision, the ally hold.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_wisp" })
	return require(GetScriptDirectory() .. "/lib/systems/relocate_rules")
end

-- HP falling linearly from `from` to `to` over `seconds`, one sample per 0.1s; returns the samples.
local function falling(R, from, to, seconds)
	local samples = {}
	local steps = math.floor(seconds / 0.1 + 0.5)
	for i = 0, steps do
		R.AddSample(samples, i * 0.1, from + (to - from) * i / steps)
	end
	return samples
end

T.test("relocate: cast delay by level and the talent", function()
	local R = load()
	-- 7.42 npc_dota_hero_wisp.txt: cast_delay 3.5 3.25 3.0, special_bonus_unique_wisp_relocate_delay -2.0.
	T.eq(R.CastDelay(1, false), 3.5)
	T.eq(R.CastDelay(2, false), 3.25)
	T.eq(R.CastDelay(3, false), 3.0)
	T.eq(R.CastDelay(3, true), 1.0)
	T.eq(R.CastDelay(0, false), 3.5, "unlearned reads as level 1")
end)

T.test("relocate: loss rate over the last 1.25s", function()
	local R = load()
	local samples = falling(R, 0.8, 0.4, 2.0)
	T.near(R.LossRate(samples), 0.2, 0.01, "0.4 lost in 2s")
	T.eq(R.LossRate({}), 0, "no samples")
	T.eq(R.LossRate(falling(R, 0.8, 0.7, 0.3)), 0, "under 0.5s of history")
	-- A 3s gap (Io dead, no thinks): the old sample is not used.
	T.eq(R.LossRate({ { t = 0, hp = 0.9 }, { t = 3, hp = 0.3 } }), 0, "gap")
	-- Healing: no loss.
	T.eq(R.LossRate(falling(R, 0.4, 0.6, 1.5)), 0, "healing")
	-- Old samples are dropped after 2.5s.
	local long = falling(R, 1, 0, 5)
	T.ok(long[1].t >= 2.5 - 1e-6, "pruned")
end)

T.test("relocate: save needed (game 068 deaths)", function()
	local R = load()
	-- Undying t=1295: 0.55 -> 0.03 in 3.5s (0.149/s), 2 enemy heroes: ttd 3.7s. Fires at 0.55 at levels 1-2
	-- (delay + 0.5 = 4.0 / 3.75); at level 3 (3.5) a moment later, by 0.50.
	local dps = (0.55 - 0.03) / 3.5
	for level = 1, 2 do
		local needed, why = R.SaveNeeded(0.55, dps, R.CastDelay(level, false), 2)
		T.ok(needed, "t=1295 level " .. level)
		T.eq(why, "dps")
	end
	T.ok(not R.SaveNeeded(0.55, dps, R.CastDelay(3, false), 2), "t=1295 level 3 at 0.55")
	T.ok(R.SaveNeeded(0.5, dps, R.CastDelay(3, false), 2), "t=1295 level 3 at 0.50")
	-- Undying t=2202: 0.42 -> 0.05 (0.106/s), 2 enemies: ttd 3.97s.
	local needed, why = R.SaveNeeded(0.42, (0.42 - 0.05) / 3.5, 3.5, 2)
	T.ok(needed, "t=2202")
	T.eq(why, "dps")
	-- Undying t=559: 0.45 -> 0.14 (0.089/s, ttd 5.1s), 2 enemies: not by the rate, by the focus rule.
	needed, why = R.SaveNeeded(0.45, (0.45 - 0.14) / 3.5, 3.5, 2)
	T.ok(needed, "t=559")
	T.eq(why, "focus")
end)

T.test("relocate: no save when it is not needed", function()
	local R = load()
	T.ok(not R.SaveNeeded(0.3, 0.3, 3.5, 0), "no enemy hero near")
	-- One 20% nuke read as 16%/s at 80% HP: over the damage-rate cap.
	T.ok(not R.SaveNeeded(0.8, 0.16, 3.5, 1), "healthy, one nuke")
	T.ok(not R.SaveNeeded(0.6, 0.05, 3.5, 1), "slow loss, one enemy")
	T.ok(not R.SaveNeeded(0.4, 0, 3.5, 1), "40%, one enemy, not losing HP")
	local needed, why = R.SaveNeeded(0.18, 0, 3.5, 1)
	T.ok(needed, "under 20% with an enemy near (the old rule)")
	T.eq(why, "low")
end)

T.test("relocate: no save the ally cannot live through (game 231)", function()
	local R = load()
	-- Techies t=1306: 30% HP losing 20% a second, 1.5s left, dead 2s into the 3.5s delay.
	local needed, why, ttd = R.SaveNeeded(0.3, 0.2, 3.5, 2)
	T.ok(not needed, "dies before the teleport")
	T.eq(why, "too-late")
	T.near(ttd, 1.5, 0.01)
	-- Primal Beast t=2263: 15% HP with no damage rate, so no too-late: the focus rule still fires.
	needed, why = R.SaveNeeded(0.15, 0, 3.5, 2)
	T.ok(needed, "no rate: nothing to be too late by")
	T.eq(why, "focus")
	-- 0.6 HP at 0.15/s: 4s left, the whole 3.5s delay + margin: the dps rule still saves.
	needed, why = R.SaveNeeded(0.6, 0.15, 3.5, 2)
	T.ok(needed, "4s of HP covers the delay")
	T.eq(why, "dps")
end)

-- HP samples every 0.125s (exact in binary, so AddSample's 0.1s spacing never drops one): full for 2s, then
-- hpAt(i) for i = 1, 2, ... Returns one copy of the samples per step.
local STEP = 0.125
local function burst(R, steps, hpAt)
	local samples = {}
	for i = 0, 16 do
		R.AddSample(samples, i * STEP, 1.0)
	end
	local out = {}
	for i = 1, steps do
		R.AddSample(samples, 2.0 + i * STEP, hpAt(i))
		local copy = {}
		for j, sample in ipairs(samples) do
			copy[j] = sample
		end
		out[i] = copy
	end
	return out
end

-- The first HP at which the save fires over the burst and its step (nil: never), with or without the short rate.
local function firstFire(R, frames, delay, enemies, useShort)
	for i, samples in ipairs(frames) do
		local short = useShort and R.ShortLoss(samples) or nil
		local hp = samples[#samples].hp
		if R.SaveNeeded(hp, R.LossRate(samples), delay, enemies, short) then
			return hp, i
		end
	end
	return nil
end

-- 0.3 of the HP a second: 0.0375 a step.
local function techies(i)
	return 1.0 - 0.0375 * i
end

T.test("relocate: short-window loss and its steps", function()
	local R = load()
	local frames = burst(R, 10, techies)
	local short = R.ShortLoss(frames[10])
	T.near(short.rate, 0.3, 1e-6, "0.3/s over the newest 0.5s")
	T.eq(short.drops, 4, "four steps in 0.5s")
	-- One nuke: a single step.
	local nuke = burst(R, 3, function()
		return 0.75
	end)
	T.eq(R.ShortLoss(nuke[2]).drops, 1, "one nuke is one step")
	T.eq(R.ShortLoss({}).rate, 0, "no samples")
end)

T.test("relocate: a burst is read sooner (game 216 Techies)", function()
	local R = load()
	-- Game 216 t=1351 / 1981 / 2660: Techies lost ~0.3 of his HP a second under 3-4 heroes; the 1.25s rate and the
	-- 0.7 cap cast at 0.63-0.69 with ttd 2.1-3.0, under the 3.25-3.5s delay. At that rate he dies in about the delay
	-- from full HP, so the earlier cast helps only when the damage stops or he walks out of it.
	local frames = burst(R, 30, techies)
	for _, delay in ipairs({ 3.5, 3.25 }) do
		local old = firstFire(R, frames, delay, 3, false)
		local new, step = firstFire(R, frames, delay, 3, true)
		T.ok(old ~= nil and old <= R.DPS_MAX_HP + 1e-9, "old rule waits for the 0.7 cap, delay " .. delay)
		T.ok(new ~= nil and new >= 0.84, "new rule fires at 0.85+, delay " .. delay .. ": " .. tostring(new))
		T.ok(new > old + 0.1, "at least 0.1 HP sooner")
		local samples = frames[step]
		local needed, why, _, ramp = R.SaveNeeded(new, R.LossRate(samples), delay, 3, R.ShortLoss(samples))
		T.ok(needed and why == "dps" and ramp, "fired on the short rate")
	end
	-- The same burst with one enemy hero: the cap stays 0.7, and under it the time to die (0.7 / ~0.3 per second, about
	-- 2.3s) is below TOO_LATE_SHARE of the delay, so no save goes out at all (game 231 fix: Io keeps Relocate rather
	-- than cast one the ally dies in).
	local one = firstFire(R, frames, 3.5, 1, true)
	T.ok(one == nil or one <= R.DPS_MAX_HP + 1e-9, "one enemy: not above 0.7")
	T.eq(one, nil, "one enemy: too late under the 0.7 cap")
end)

T.test("relocate: one nuke or a slow loss does not cast early", function()
	local R = load()
	-- 1.0 -> 0.72 in one step (a big nuke), then nothing: one step, so no short rate and no early cap.
	local nuke = burst(R, 8, function()
		return 0.72
	end)
	T.eq(firstFire(R, nuke, 3.5, 1, true), nil, "one nuke, one enemy")
	T.eq(firstFire(R, nuke, 3.5, 3, true), nil, "one nuke, three enemies")
	-- 4%/s under 3 heroes: ttd far over the delay.
	local slow = burst(R, 30, function(i)
		return 1.0 - 0.005 * i
	end)
	T.eq(firstFire(R, slow, 3.5, 3, true), nil, "slow loss")
	-- No short argument: the old rule (the game 068 cases above call it so).
	T.ok(not R.SaveNeeded(0.85, 0.3, 3.5, 3), "no short: 0.7 cap")
end)

T.test("relocate: return keep or break", function()
	local R = load()
	local function decide(over)
		local o = { allyAlive = true, tetherUp = true, allyHp = 0.9, alliesAtOrigin = 1, enemiesAtOrigin = 2 }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return R.ReturnDecision(o)
	end
	T.eq(decide(), "keep", "healed, fight even")
	T.eq(decide({ allyHp = 0.5 }), "break", "not healed: the ally stays home")
	T.eq(decide({ alliesAtOrigin = 0, enemiesAtOrigin = 3 }), "break", "3 enemies against Io and the ally")
	T.eq(decide({ alliesAtOrigin = 0, enemiesAtOrigin = 2 }), "keep", "2 against 2")
	T.eq(decide({ tetherUp = false }), "none")
	T.eq(decide({ allyAlive = false }), "none")
end)

T.test("relocate: an ally Io brought into a fight finishes its chase when it can without him", function()
	local R = load()
	local function decide(over)
		local o = {
			allyAlive = true,
			tetherUp = true,
			allyHp = 0.9,
			alliesAtOrigin = 0,
			enemiesAtOrigin = 0,
			offense = true,
			chasing = true,
			alliesThere = 0,
			enemiesThere = 1,
		}
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		local decision, why = R.ReturnDecision(o)
		return decision .. " " .. why
	end
	T.eq(decide(), "break chase", "one against one")
	T.eq(decide({ alliesThere = 2, enemiesThere = 2 }), "break chase", "three against two: it stays to finish")
	T.eq(decide({ enemiesThere = 2 }), "keep healed", "alone against two once Io is gone")
	T.eq(decide({ alliesThere = 1, enemiesThere = 3 }), "keep healed", "two against three")
	T.eq(decide({ allyHp = 0.5, preyHp = 0.2 }), "break chase", "half HP after a lone enemy with 20%")
	T.eq(decide({ allyHp = 0.5, preyHp = 0.8 }), "keep hurt", "the enemy has more left than it does")
	T.eq(decide({ allyHp = 0.5 }), "keep hurt", "the enemy's HP is not known")
	T.eq(decide({ allyHp = 0.3, preyHp = 0.1 }), "keep hurt", "too low to fight on")
	T.eq(
		decide({ allyHp = 0.64, preyHp = 0.3, alliesThere = 2, enemiesThere = 2 }),
		"keep hurt",
		"game 243 t=4864: two enemies there, Primal Beast stayed at 64% and died 7 s later"
	)
	T.eq(decide({ chasing = false }), "keep healed", "the fight is over")
	T.eq(decide({ enemiesThere = 0 }), "keep healed", "nobody left to chase")
	T.eq(decide({ tetherUp = false }), "none no-tether")
end)

T.test("relocate: a hurt ally goes back with Io after a trip into a fight, and stays home after a save", function()
	local R = load()
	local function decide(offense, enemiesAtOrigin)
		local decision, why = R.ReturnDecision({
			allyAlive = true,
			tetherUp = true,
			allyHp = 0.64,
			alliesAtOrigin = 0,
			enemiesAtOrigin = enemiesAtOrigin or 0,
			offense = offense,
		})
		return decision .. " " .. why
	end
	T.eq(decide(true), "keep hurt", "left alone in their half before")
	T.eq(decide(false), "break hp", "at our fountain it stays and heals")
	T.eq(decide(true, 3), "break outnumbered", "three enemies wait where they would land")
end)

T.test("relocate: the ally holds at the fountain until the return", function()
	local R = load()
	local rec = { teleportAt = 10, returnAt = 22, released = false }
	local hold, move = R.AllyHold(rec, 9, 6000, 200)
	T.ok(hold and not move, "in the cast delay, far from the fountain: no TP of its own (live game 2026-12-26)")
	hold, move = R.AllyHold(rec, 12, 300, 200)
	T.ok(hold and not move, "at the fountain next to Io")
	hold, move = R.AllyHold(rec, 15, 900, 800)
	T.ok(hold and move, "strayed past 700: walk back to Io")
	T.ok(not R.AllyHold(rec, 22, 300, 200), "the return")
	T.ok(not R.AllyHold(rec, 12, 4000, 200), "not at the fountain: it did not come along")
	rec.released = true
	T.ok(not R.AllyHold(rec, 15, 300, 200), "Io broke the tether: free to go")
	T.ok(not R.AllyHold(nil, 15, 300, 200), "no record")
end)

T.test("relocate: rescue a ganked ally", function()
	local R = load()
	local function check(over)
		local o = { hp = 0.6, dps = 0.03, delay = 3.5, damaged = true, enemies = 3, alliesThere = 0 }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return R.RescueCheck(o)
	end
	local ok, why, ttd = check()
	T.ok(ok, "3 on 1, 20s of HP left: go")
	T.eq(why, "go")
	T.near(ttd, 20, 0.01)
	T.eq(select(2, check({ damaged = false })), "no-gank", "not hit by a hero")
	T.eq(select(2, check({ enemies = 1 })), "no-gank", "one enemy")
	T.eq(select(2, check({ enemies = 2, alliesThere = 1 })), "no-gank", "2 on 2: not outnumbered")
	-- 0.3 HP at 0.08/s: 3.75s left, under the 3.5s delay + 1s.
	T.eq(select(2, check({ hp = 0.3, dps = 0.08 })), "too-late", "dies before Io lands")
	T.ok(check({ enemies = 5 }), "a 5-man gank is still a gank: the numbers are NumbersOk's call")
	T.ok(check({ hp = 0.9, dps = 0 }), "not losing HP yet, healthy")
	T.eq(select(2, check({ hp = 0.74, dps = 0 })), "too-late", "no rate under 80%: game 073 t=2768, dead in 4s")
end)

-- The rescue casts of games 071-074 (hp, ttd at the cast, delay) and whether the target was alive 4s after the cast.
T.test("relocate: rescue verdicts on the games 071-074 casts", function()
	local R = load()
	local function go(hp, ttd, delay)
		return (
			R.RescueCheck({
				hp = hp,
				dps = ttd ~= nil and hp / ttd or 0,
				delay = delay,
				damaged = true,
				enemies = 3,
				alliesThere = 0,
			})
		)
	end
	-- died 2-4s after the cast, before or as Io landed
	T.ok(not go(0.37, 7.0, 3.5), "071 t=584 Winter Wyvern, dead in 3s")
	T.ok(not go(0.64, 12.5, 3.5), "071 t=916 Undying, dead in 2s")
	T.ok(not go(0.39, 5.7, 3.0), "073 t=2689 Dark Willow, dead in 2s")
	T.ok(not go(0.74, nil, 3.0), "073 t=2768 Dark Willow, no rate, dead in 4s")
	T.ok(not go(0.91, 12.2, 3.5), "074 t=365 Winter Wyvern, dead in 4s")
	-- lived
	T.ok(go(0.89, 70.3, 3.25), "071 t=2223 Winter Wyvern")
	T.ok(go(0.90, 20.1, 3.5), "073 t=520 Phantom Assassin")
	T.ok(go(0.82, nil, 3.5), "074 t=772 Dark Willow, no rate")
	T.ok(go(0.98, nil, 3.25), "074 t=1354 Dark Willow, no rate")
	-- the delay talent (-2s) shortens what the ally must last
	T.ok(go(0.6, 8, R.CastDelay(3, true)), "1s delay: 8s of HP is enough")
end)

T.test("relocate: rescue partner", function()
	local R = load()
	local function score(over)
		local o = {
			hp = 0.9,
			dist = 900,
			ultReady = true,
			readySpells = 1,
			channeling = false,
			inFight = false,
			laneUnderTower = false,
		}
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return R.PartnerScore(o)
	end
	T.ok(score() ~= nil, "healthy, ultimate ready")
	T.ok(score({ ultReady = false, readySpells = 2 }) ~= nil, "two spells ready")
	T.eq(score({ ultReady = false, readySpells = 1 }), nil, "one spell, no ultimate")
	T.eq(score({ hp = 0.6 }), nil, "under 70% HP")
	-- wisp_tether AbilityCastRange 1600.
	T.eq(score({ dist = 1700 }), nil, "out of tether cast range")
	T.eq(score({ channeling = true }), nil, "channeling")
	T.eq(score({ inFight = true }), nil, "in its own fight")
	T.eq(score({ laneUnderTower = true }), nil, "its lane is pushed under our tower")
	T.ok(score({ readySpells = 3 }) > score({ readySpells = 1 }), "more fight power ranks higher")
end)

T.test("relocate: numbers after the landing", function()
	local R = load()
	T.ok(not R.NumbersOk(2, 5), "2v5: skip")
	T.ok(not R.NumbersOk(2, 4), "2v4: skip")
	T.ok(R.NumbersOk(3, 4), "3v4: go")
	T.ok(R.NumbersOk(2, 3), "2v3: go")
	-- Io alone onto a 1v1 gank: Io + the ganked ally = 2 against 1.
	T.ok(R.NumbersOk(2, 1), "1v1 rescue: go")
	T.ok(R.NumbersOk(1, 2), "Io alone against 2: go (margin 1)")
end)

T.test("relocate: a pending order is lost, dropped or sent again", function()
	local R = load()
	local function verdict(over)
		local p = {
			kind = "save",
			allySave = true,
			allyAlive = true,
			selfNeeded = false,
			targetAlive = true,
			enemyNear = false,
			tooLate = false,
			free = 0.2,
			total = 0.2,
		}
		for k, v in pairs(over or {}) do
			p[k] = v
		end
		return R.PendingVerdict(p)
	end
	T.eq(verdict(), nil, "a fresh save is sent again")
	T.eq(verdict({ free = 5.1, total = 5.1 }), "lost", "5s with Io able to cast and no cast: lost")
	-- Game 083 t=3056: the lost line said disabled=true (cause unverified); disabled time is not lost time.
	T.eq(verdict({ free = 3.0, total = 6.0 }), nil, "3s free + 3s silenced: still waiting")
	T.eq(verdict({ free = 3.0, total = 10.5 }), "disabled", "over 10s in all: given up as disabled")
	T.eq(verdict({ allyAlive = false }), "ally-dead", "the ally the save was for died, Io is fine")
	T.eq(verdict({ allyAlive = false, selfNeeded = true }), nil, "the ally died, Io needs the save itself")
	T.eq(verdict({ allySave = false, allyAlive = false }), nil, "Io's own save goes on when the partner dies")
	T.eq(verdict({ enemyNear = true, tooLate = true }), nil, "a save ignores the offensive drop reasons")
	T.eq(verdict({ kind = "rescue", targetAlive = false }), "target-dead")
	T.eq(verdict({ kind = "join", enemyNear = true }), "enemy-near")
	T.eq(verdict({ kind = "rescue", tooLate = true }), "too-late")
	T.eq(verdict({ kind = "join", tooLate = false }), nil, "a join still worth it is sent again")
	T.eq(verdict({ kind = "join", targetAlive = false, free = 6 }), "lost", "a lost order is called lost first")
end)

T.test("relocate: hold other orders off a slow order, briefly", function()
	local R = load()
	-- Games 081 and 083: every cast went out on the first order, so the hold never starts for those.
	T.ok(not R.HoldWanted(0, 0), "first order: no hold")
	T.ok(not R.HoldWanted(0.4, 0), "under 0.5s free: no hold")
	T.ok(R.HoldWanted(0.5, 0), "0.5s free and not cast: hold")
	T.ok(R.HoldWanted(3.0, 1.9), "still under the 2s cap")
	T.ok(not R.HoldWanted(3.0, 2.0), "2s of hold used: no more")
end)

-- Maintainer, 2026-12-26: "probably build glimmer so that when the relocate almost ends, she can use it on herself".
T.test("relocate: Glimmer Cape on Io just before the return, when an enemy waits there", function()
	local R = load()
	local function ask(changes)
		local o = { left = 1.4, have = true, ready = true, on = false, enemies = 1 }
		for key, value in pairs(changes) do
			o[key] = value
		end
		local cast, why = R.GlimmerReturn(o)
		return (cast and "cast " or "no ") .. why
	end
	T.eq(ask({}), "cast enemies")
	T.eq(ask({ left = 1.6 }), "no early")
	T.eq(ask({ left = 0.2 }), "cast enemies", "a late one still helps")
	T.eq(ask({ left = 0.1 }), "no late")
	T.eq(ask({ have = false }), "no no-item")
	T.eq(ask({ on = true }), "no on")
	T.eq(ask({ enemies = 0 }), "no no-enemy")
	T.eq(ask({ ready = false }), "no not-ready")
	T.ok(R.GLIMMER_LEAD > R.RETURN_DECIDE, "before the tether decision")
end)

-- Game 256 t=3092-3094 and t=6002-6005: attack orders within 2 s of the Cape, relocate-back read invisible=false.
T.test("relocate: move orders only while Io's own Glimmer Cape hides her around the return (game 256)", function()
	local R = load()
	local function ask(changes)
		local o = {
			ordered = true,
			orderAt = 98.5,
			done = true,
			cast = true,
			on = true,
			alive = true,
			now = 99,
			returnAt = 100,
		}
		for key, value in pairs(changes) do
			o[key] = value
		end
		local hold, why = R.GlimmerHold(o)
		return (hold and "hold " or "free ") .. why
	end
	T.eq(ask({}), "hold invisible")
	T.eq(ask({ ordered = false }), "free none", "no Cape on this Relocate")
	T.eq(ask({ alive = false }), "free dead")
	T.eq(ask({ cast = false }), "free not-cast", "the order never went out")
	T.eq(ask({ done = false, cast = false, on = false, now = 98.6 }), "hold fading", "ordered, not seen yet")
	T.eq(ask({ on = false, now = 99.25 }), "hold fading", "the fade delay")
	T.eq(ask({ on = false, now = 99.375 }), "free gone", "dispelled or never on")
	T.eq(ask({ now = 101.4 }), "hold invisible", "after the landing too")
	T.eq(ask({ now = 100 + R.GLIMMER_HOLD_AFTER }), "free landed", "the relocate-back line has read it")
	T.ok(R.GLIMMER_FADE_GRACE > 0.5, "covers initial_fade_delay 0.5 (items.txt 2026-12-11)")
	T.ok(R.GLIMMER_HOLD_STEP < R.GLIMMER_FADE_GRACE, "a stopped think lets go soon")
end)

-- Game 439 t=2877: a Cape ordered 0.4 s before the return printed glimmer-lost after=never at the landing, mid-fade.
T.test("relocate: the glimmer-lost never line waits for the Cape's fade (game 439)", function()
	local R = load()
	T.ok(not R.GlimmerNeverDue(99.9, 100, 98.5), "before the return")
	T.ok(R.GlimmerNeverDue(100, 100, 98.5), "an early Cape: at the return")
	T.ok(not R.GlimmerNeverDue(100, 100, 99.6), "a late Cape still fading at the landing")
	T.ok(R.GlimmerNeverDue(99.6 + R.GLIMMER_FADE_GRACE, 100, 99.6), "a late Cape: once the fade can be over")
	T.ok(R.GlimmerNeverDue(100, 100, nil), "no order time: at the return")
end)

-- Game 439: of two Cape returns that ended visible, one was an enemy Dust (t=3858), one likely a tower (t=2878).
T.test("relocate: hidden by the Cape after the return, or revealed by the enemy (game 439)", function()
	local R = load()
	local function ask(changes)
		local o = { cast = true, invisible = false, dust = false, truesight = false, towerDist = -1 }
		for key, value in pairs(changes) do
			o[key] = value
		end
		local hidden, reveal = R.CapeHidden(o)
		return hidden .. " " .. reveal
	end
	T.eq(ask({ cast = false, invisible = true }), "- -", "no Cape on this Relocate")
	T.eq(ask({ invisible = true }), "true -")
	T.eq(ask({ invisible = true, dust = true }), "true -", "still hidden: nothing to explain")
	T.eq(ask({ dust = true }), "revealed dust")
	T.eq(ask({ truesight = true }), "revealed truesight")
	T.eq(ask({ towerDist = R.TOWER_TRUESIGHT }), "revealed tower")
	T.eq(ask({ towerDist = R.TOWER_TRUESIGHT + 1 }), "false -", "a tower farther off")
	T.eq(ask({}), "false -", "no reveal read: ours to find")
end)

T.test("relocate: the tether goes to the most hurt candidate (#47, game 240)", function()
	local R = load()
	T.eq(R.TetherPick({}), nil)
	T.eq(R.TetherPick({ { hp = 1.0 }, { hp = 0.36 }, { hp = 0.6 } }), 2)
	-- A tie keeps the earlier one.
	T.eq(R.TetherPick({ { hp = 0.5 }, { hp = 0.5 } }), 1)
end)

T.test("relocate: a core goes before a support (#47, 2026-12-26)", function()
	local R = load()
	T.eq(R.TetherPick({ { hp = 0.2 }, { hp = 0.45, coreInDanger = true }, { hp = 0.1 } }), 2, "the core in danger")
	T.eq(
		R.TetherPick({ { hp = 0.45, coreInDanger = true }, { hp = 0.3, coreInDanger = true }, { hp = 0.1 } }),
		2,
		"the more hurt of two"
	)
	T.eq(R.SkipsSupport(false, 0.29, 2), true, "a support nearly dead, two on him")
	T.eq(R.SkipsSupport(true, 0.05, 5), false, "a core is always tried")
	T.eq(R.SkipsSupport(false, 0.3, 5), false, "30% is enough")
	T.eq(R.SkipsSupport(false, 0.1, 1), false, "one enemy")
	-- The switch: whatever the support on the tether is doing, but not before the tether is ready.
	local o = { coreInDanger = true, tetheredHp = 0.3, tetheredFighting = true, hurtHp = 0.45, hurtFighting = true }
	T.eq(select(2, R.TetherSwitch(o)), "not-ready")
	o.breakReady, o.tetherReady = true, true
	T.eq(R.TetherSwitch(o), true)
	T.eq(select(2, R.TetherSwitch(o)), "core")
	o.sinceSwitch = 3
	T.eq(select(2, R.TetherSwitch(o)), "throttle")
	o.sinceSwitch, o.coreInDanger = nil, false
	T.eq(select(2, R.TetherSwitch(o)), "tethered-busy", "the old rule for everybody else")
end)

T.test("relocate: tether switch off a full-HP idle ally to a hurt one (#47, game 240)", function()
	local R = load()
	local base = {
		tetheredHp = 1.0,
		tetheredFighting = false,
		hurtHp = 0.36,
		hurtFighting = false,
		sinceSwitch = nil,
		breakReady = true,
		tetherReady = true,
	}
	local function with(changes)
		local o = {}
		for k, v in pairs(base) do
			o[k] = v
		end
		for k, v in pairs(changes) do
			o[k] = v
		end
		return o
	end
	T.eq(R.TetherSwitch(base), true)
	T.eq(select(2, R.TetherSwitch({ tetheredHp = 1.0, breakReady = true, tetherReady = true })), "no-hurt")
	T.eq(select(2, R.TetherSwitch(with({ tetheredHp = 0.85 }))), "tethered-busy")
	T.eq(select(2, R.TetherSwitch(with({ tetheredFighting = true }))), "tethered-busy")
	T.eq(select(2, R.TetherSwitch(with({ hurtHp = 0.55 }))), "hurt-busy")
	T.eq(select(2, R.TetherSwitch(with({ hurtFighting = true }))), "hurt-busy")
	T.eq(select(2, R.TetherSwitch(with({ sinceSwitch = 3 }))), "throttle")
	T.eq(R.TetherSwitch(with({ sinceSwitch = 6 })), true)
	T.eq(select(2, R.TetherSwitch(with({ breakReady = false }))), "not-ready")
	T.eq(select(2, R.TetherSwitch(with({ tetherReady = false }))), "not-ready")
end)
