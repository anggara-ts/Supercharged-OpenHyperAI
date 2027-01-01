-- bots/lib/systems/orb_lasthit_rules.lua (#36, games 207-211): which line the lane Illusory Orb takes for last hits.
-- Numbers: rank 2 Orb, 140 magical damage, radius 225, max_distance 1950 (7.42 npc_dota_hero_puck.txt); Puck at the
-- origin; creep hp = predicted HP when the Orb gets there.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_puck" })
	return require(GetScriptDirectory() .. "/lib/systems/orb_lasthit_rules")
end

local RADIUS, MAX_DIST, DAMAGE = 225, 1950, 140

local function creep(x, y, hp, kind, fields)
	local entry = { x = x, y = y, hp = hp, dmg = DAMAGE, kind = kind or "melee" }
	for key, value in pairs(fields or {}) do
		entry[key] = value
	end
	return entry
end

local function best(R, creeps, hero, busy)
	local line = R.Best(0, 0, creeps, hero, RADIUS, MAX_DIST, nil, busy)
	local cast, why = R.Decide(line)
	return line, cast, why
end

T.test("orb last hit: two low creeps on one line", function()
	local R = load()
	local line, cast, why = best(R, { creep(500, 0, 60), creep(700, 120, 100) }, nil)
	T.eq(line.kills, 2, "both creeps die")
	T.eq(cast, true, "cast")
	T.eq(why, "multi", "two kills")
	-- Aimed far along the line, not at the creep.
	T.near(math.sqrt(line.ax ^ 2 + line.ay ^ 2), R.AIM_DIST, 0.5, "aim distance")
end)

T.test("orb last hit: two low creeps on opposite sides need two Orbs", function()
	local R = load()
	-- The old rule aimed at their centre (Puck's own spot). No line kills both, and one melee creep is not worth it.
	local line, cast, why = best(R, { creep(500, 0, 60), creep(-500, 0, 60) }, nil)
	T.eq(line.kills, 1, "one per line")
	T.eq(cast, false, "no cast")
	T.eq(why, "few", "why")
end)

T.test("orb last hit: a lone low ranged creep she would lose", function()
	local R = load()
	local line, cast, why = best(R, { creep(600, 100, 50, "ranged", { lost = true }) }, nil)
	T.eq(line.kills, 1, "kills it")
	T.eq(cast, true, "contested ranged creep: cast")
	T.eq(why, "valuable", "why")
	T.eq(line.kinds[1], "ranged", "kind")
	-- The same creep in her reach with nobody contesting it: her attack takes it.
	local _, castNear = best(R, { creep(600, 100, 50, "ranged", { lost = false }) }, nil)
	T.eq(castNear, false, "uncontested ranged creep: no cast")
	-- A lone melee creep is not worth an Orb, even contested.
	local _, castMelee = best(R, { creep(600, 100, 50, "melee", { lost = true }) }, nil)
	T.eq(castMelee, false, "lone melee creep: no cast")
end)

T.test("orb last hit: a line through a creep and the hero beats a creep-only line", function()
	local R = load()
	-- A contested ranged creep east (1.5), a melee creep north with the enemy hero behind it (1 + 1).
	local creeps = { creep(600, 0, 40, "ranged", { lost = true }), creep(0, 600, 40, "melee") }
	local line, cast, why = best(R, creeps, { x = 0, y = 1500 })
	T.eq(line.hero, true, "the line hits the hero")
	T.eq(line.kills, 1, "one creep")
	T.eq(line.kinds[1], "melee", "the melee creep")
	T.near(line.score, 2, 0.001, "score")
	T.near(line.ax, 0, 0.5, "aimed north")
	T.near(line.ay, R.AIM_DIST, 0.5, "aimed north, far")
	T.eq(cast, true, "cast")
	T.eq(why, "hero", "why")
	-- The hero counts along the whole flight, also past the aim point.
	local far = R.ScoreLine(0, 0, 0, 600, creeps, { x = 0, y = 1940 }, RADIUS, MAX_DIST, nil)
	T.eq(far.hero, true, "hero past the aim point, inside max_distance")
	local beyond = R.ScoreLine(0, 0, 0, 600, creeps, { x = 0, y = 2300 }, RADIUS, MAX_DIST, nil)
	T.eq(beyond.hero, false, "hero beyond max_distance + radius")
end)

T.test("orb last hit: flagbearer resistance", function()
	local R = load()
	-- No engine read: 40% base resistance (npc_units.txt), siege 80%, melee none.
	T.near(R.Damage(DAMAGE, "flag", nil), 84, 0.001, "flagbearer")
	T.near(R.Damage(DAMAGE, "siege", nil), 28, 0.001, "siege")
	T.near(R.Damage(DAMAGE, "melee", nil), 140, 0.001, "melee")
	-- The engine's read wins (the flagbearer aura's dynamic resistance).
	T.near(R.Damage(DAMAGE, "flag", 70), 70, 0.001, "engine read")
	local flagDamage = R.Damage(DAMAGE, "flag", nil)
	local line, cast = best(R, { creep(600, 0, 100, "flag", { dmg = flagDamage, lost = true }) }, nil)
	T.eq(line, nil, "100 HP flagbearer: 84 damage does not kill, no line")
	T.eq(cast, false, "no cast")
	local why
	line, cast, why = best(R, { creep(600, 0, 80, "flag", { dmg = flagDamage, lost = true }) }, nil)
	T.eq(line.kills, 1, "80 HP flagbearer dies")
	T.near(line.score, 2, 0.001, "flagbearer weight")
	T.eq(cast, true, "cast")
	T.eq(why, "valuable", "why")
end)

T.test("orb last hit: a creep her next attack gets is not counted", function()
	local R = load()
	-- A dies to her attack anyway; only B is left for the Orb: one melee creep, no cast.
	local creeps = { creep(500, 0, 30, "melee", { attackGets = true }), creep(700, 50, 60) }
	local line, cast = best(R, creeps, nil)
	T.eq(line.kills, 1, "only B counts")
	T.eq(cast, false, "no cast")
	-- The timed creep is hers, not the one the attack could kill.
	creeps = { creep(500, 0, 30, "melee", { attackGets = true }), creep(700, 50, 60, "melee", { timed = true }) }
	T.eq(R.ExemptIndex(creeps), 2, "timed creep left to the attack")
	-- Two creeps her attack could kill: she takes only one of them.
	creeps = { creep(500, 0, 30, "melee", { attackGets = true }), creep(700, 50, 30, "ranged", { attackGets = true }) }
	T.eq(R.ExemptIndex(creeps), 2, "the ranged one is left to the attack")
	line = best(R, creeps, nil)
	T.eq(line.kills, 1, "the other one counts")
	-- Her attack is timed on a creep the Orb does not kill: nothing is hers.
	creeps = { creep(500, 0, 30, "melee", { attackGets = true }), creep(700, 50, 60) }
	local cast2, why
	line, cast2, why = best(R, creeps, nil, true)
	T.eq(line.kills, 2, "busy attack: both count")
	T.eq(cast2, true, "cast")
	T.eq(why, "multi", "why")
	-- Dead before the Orb gets there: not a kill.
	line = best(R, { creep(500, 0, -5), creep(700, 50, 60) }, nil)
	T.eq(line.kills, 1, "the dying creep does not count")
end)

T.test("orb last hit: mana keeps the Rift", function()
	local R = load()
	-- Level 1: 351 max mana, Orb 90, Rift 100.
	T.eq(R.SpareMana(190, 351, 90, 100), true, "Rift left exactly")
	T.eq(R.SpareMana(189, 351, 90, 100), false, "not enough for the Rift after")
	-- Level 5: 533 max mana, Orb 110, Rift 110.
	T.eq(R.SpareMana(220, 533, 110, 110), true, "level 5")
	-- A big pool: the share bar holds a quarter.
	T.eq(R.SpareMana(280, 1200, 120, 130), false, "under a quarter")
	T.eq(R.SpareMana(nil, 351, 90, 100), false, "no mana read")
	T.eq(R.SpareMana(300, 0, 90, 100), false, "no max mana")
	local cast, why = R.Decide(nil)
	T.eq(cast, false, "no line")
	T.eq(why, "few", "why")
end)

T.test("orb last hit: a creep the enemy hero denies first is not counted (game 213)", function()
	local R = load()
	-- Sniper at 450 from the creep (range 550, attack point 0.17 at attack speed 1.2, projectile 3000): his hit lands
	-- in 0.29s, the Orb in 0.1 + 800 / 750 = 1.17s.
	local hit = R.EnemyHitTime(450, 550, 0.17, 1.2, 3000, 285)
	T.near(hit, 0.17 / 1.2 + 450 / 3000, 0.001, "attack point + projectile")
	-- Game 213, t=300-301 (Sniper's side): creep HP 97, 42 when his hit lands, his hit 55 (max HP 550 melee creep).
	T.eq(R.EnemyTakes(450, 550, hit, 1.17, 55, 42, 550), true, "he denies it first")
	-- The Orb's forecast counts only the hits in flight: 97 HP, our creeps on it at 47 a second over the 1.17s.
	T.near(R.RaceHp(97, 47, 1.17), 97 - 47 * 1.17, 0.001, "race HP")
	T.eq(R.EnemyTakes(450, 550, hit, 1.17, 55, R.RaceHp(97, 47, 1.17), 550), true, "taken with our creeps' damage")
	T.eq(R.EnemyTakes(450, 550, hit, 1.17, 55, R.RaceHp(97, 0, 1.17), 550), false, "nobody else on it: not taken")
	T.eq(R.RaceHp(50, nil, nil), 50, "no damage read")
	-- His hit does not cover the creep's HP by the Orb's arrival: no hit of his before the Orb kills it.
	T.eq(R.EnemyTakes(450, 550, hit, 1.17, 55, 80, 550), false, "his hit leaves it alive")
	-- The Orb gets there first.
	T.eq(R.EnemyTakes(450, 550, 1.3, 1.17, 55, 42, 550), false, "Orb first")
	-- Out of his reach (range + CONTEST_MARGIN).
	T.eq(R.EnemyTakes(550 + R.CONTEST_MARGIN + 1, 550, hit, 1.17, 55, 42, 550), false, "too far")
	-- Above the deny bar (half its max HP) he cannot attack it.
	T.eq(R.EnemyTakes(450, 550, hit, 1.17, 55, 42, 80), false, "not deniable")
	T.eq(R.EnemyTakes(450, 550, hit, 1.17, nil, 42, 550), false, "no damage read")
	-- A walk adds its time: 100 past the range at 300 speed.
	T.near(R.EnemyHitTime(650, 550, 0.17, 1.2, 3000, 300), 0.17 / 1.2 + 100 / 300 + 550 / 3000, 0.001, "walk")
	-- Melee hero: no projectile.
	T.near(R.EnemyHitTime(100, 150, 0.4, 1.0, 900, 300), 0.4, 0.001, "melee")

	-- A taken creep is not a kill: the hero line with only that creep does not cast (t=102, 210, 300: why=hero got=0).
	local hero = { x = 1000, y = 0 }
	local line, cast, why = best(R, { creep(600, 0, 42, "melee", { lost = true, taken = true }) }, hero)
	T.eq(line.kills, 0, "taken creep not counted")
	T.eq(cast, false, "no cast")
	T.eq(why, "few", "why")
	-- The same creep untaken: the hero line casts.
	line, cast, why = best(R, { creep(600, 0, 42, "melee", { lost = true }) }, hero)
	T.eq(line.kills, 1, "kill")
	T.eq(cast, true, "cast")
	T.eq(why, "hero", "why")
	-- A taken ranged creep is no "valuable" cast either; another creep on the line still counts.
	local _, castTaken = best(R, { creep(600, 100, 42, "ranged", { lost = true, taken = true }) }, nil)
	T.eq(castTaken, false, "taken ranged: no cast")
	line, cast, why =
		best(R, { creep(600, 0, 42, "ranged", { taken = true }), creep(800, 0, 60), creep(900, 50, 50) }, nil)
	T.eq(line.kills, 2, "the two others")
	T.eq(why, "multi", "why")
end)
