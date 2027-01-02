-- Shared bot system: pure Roshan-take rules (no bot API calls), so they can be tested with real numbers.
-- Used by mode_roshan_generic.lua (#12).
local RoshanRules = {}
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

-- Roshan's Slam: 70 magical damage every 10s to heroes within 350 (7.42 npc_abilities "roshan_slam": damage 70,
-- damage_growth 10, AbilityCooldown 10.0, radius 350; read from pak01_dir.vpk). Counted for every member (ranged
-- heroes usually stand outside 350, so this errs on the safe side); the growth is not counted.
RoshanRules.SLAM_DPS = 7
-- Roshan's attack on one hero per second when his handle can't be read. Measured, not game data: the
-- `[SHy-ROSH] step-out ... roshDmg3s=` lines (Roshan's GetEstimatedDamageToTarget over 3s on the hero he hits) read
-- 372-654 between 21:00 and 49:00 in games 05x-068, i.e. 124-218 per second after the hero's armor. 7.42
-- npc_units "npc_dota_roshan" has AttackDamage 75 and AttackRate 2.0 at spawn; his growth per minute is not in the
-- unit file (unverified), so the base values are not used.
RoshanRules.FALLBACK_DPS = 170
-- Fu.ShouldLeaveRoshanFight: a hero under 45% HP leaves while Roshan is above 50% HP (nobody leaves after that).
RoshanRules.LEAVE_HP = 0.45
RoshanRules.STAY_BELOW = 0.5
-- A fresh take needs the group's average HP at 70%+ (game 068: Radiant called at 26:06 and 37:27 right after
-- fights and left Roshan at 60% and 78%).
RoshanRules.MIN_AVG_HP = 0.7
-- The time to half HP comes from the group's right-click damage (spells and items are not counted) through his armor,
-- times the share of it that lands (HIT_SHARE), minus his regeneration (RoshanRules.HitDps). The tanking pool has to
-- last HALF_CREDIT times the modelled time to half.
-- Until game 091 the time to half used a flat half of the right-click and no regeneration, and HALF_CREDIT was 1.0.
-- Game 091 (31 min) Dire committed 5/5 at fit=group(tank=21,half=14) and 4/5 at (tank=17,half=17), all at full HP and
-- no enemy near: Roshan was at 76% after 16s and 67% after 26s, while four of them left under 45% (t=1901-1916), so his
-- time to half was about 33s, not 14-17. Game 089's three Dire commits (tank=17,half=17 / 18,14 / 18,17) left him at
-- 75-94% after 15-20s, and game 088's t=1297 took about 28s to half where the model said 19. Every commit with fit=
-- numbers on its commit line (games 088-091: seven lines, six takes; 091's two lines are one take) passed the check
-- and failed. Their time to half was 1.8 to 2.4 times the model's; HIT_SHARE is set from them (the right-click they
-- implied against the HP Roshan lost, plus his regeneration: 0.20-0.38 of the raw right-click, about 0.25 =
-- ARMOR_THROUGH x 0.7). With it the seven lines read tank/half 0.33-0.67, and HALF_CREDIT 0.75 drops them all. The
-- older kills (games 074-087) had only call-line fits, often a minute stale or more: 7 of 13 still pass (tank/half
-- 0.78-2.27), 6 drop (0.44-0.72: a slower group, 480-940 right-click per second; two of the 13 had a human on the
-- team; tests/test_roshan_rules.lua lists both): a judgement call for the maintainer. The tank side is unchanged: in
-- game 091 the heroes left 16-26s after the commit against tank=21.
-- Before that: 0.75, from one take (game 068 Dire, 5 of 5, killed in about 20s where the model said about 27s). Game 088
-- (maintainer decision D7, 2026-11-27: one more game of fit= numbers, then retune) committed two takes that passed at
-- 0.75 and failed: Radiant t=1297 commit fit=group(tank=16,half=19) left Roshan at 34% (he took about 28s to reach
-- half, not 19), Dire t=1681 fit=group(tank=14,half=18) left him at 18%. At 1.0 both drop (16 < 19, 14 < 18). The
-- takes that killed him in games 074-085 had tank/half 1.0-4.8 at the call (082 t=1917 12/12, 081 t=1981 14/11,
-- 082 t=809 18/16, 078 t=1457 17/13, 084 t=2050 22/16, ...; tests/test_roshan_rules.lua lists them), so they still
-- pass. Takes that failed with tank/half above 1.0 (087 t=1337 22/10, t=1535 17/10) failed for other reasons
-- than the tank model: no credit drops them without dropping the kills.
RoshanRules.HALF_CREDIT = 0.75
-- Roshan's armor: 7.42 npc_units "npc_dota_roshan" ArmorPhysical 30 (pak01_dir.vpk, read 2026-11-28; the 7.33 patch
-- notes: "Roshan's Base Armor increased from 20 to 30"). His armor also grows with game time ("a scaling armor bonus
-- that increases as time goes on", abilities_english.txt roshan_devotion), by an amount that is in neither the game
-- files nor the patch notes (unverified): it is not modelled, the commit line logs his armor (armor=) to measure it.
RoshanRules.BASE_ARMOR = 30
-- Health regeneration: npc_units "npc_dota_roshan" StatusHealthRegen 20.
RoshanRules.REGEN = 20
-- The share of the group's right-click (after armor) that comes off his HP. Measured, not game data (games 088-091,
-- above): heroes walking in and out, his Bash stuns (roshan_bash: 15% chance, 1.65s), Slam's 50% slow and the members
-- not all hitting at once.
RoshanRules.HIT_SHARE = 0.7

-- Physical damage multiplier of an armor value (the Dota armor formula 1 - 0.06a / (1 + 0.06|a|)): 0.357 at 30.
function RoshanRules.ArmorThrough(armor)
	local a = armor or RoshanRules.BASE_ARMOR
	return 1 - 0.06 * a / (1 + 0.06 * math.abs(a))
end
RoshanRules.ARMOR_THROUGH = RoshanRules.ArmorThrough(RoshanRules.BASE_ARMOR)

-- HP per second the group's right-click (groupDps, before armor) takes off Roshan, after his regeneration (0 or more).
-- spellDps: the group's spell damage per second after his resistances (RoshanRules.SpellDps; nil: none), added as is.
function RoshanRules.HitDps(groupDps, spellDps)
	return math.max(
		0,
		(groupDps or 0) * RoshanRules.ARMOR_THROUGH * RoshanRules.HIT_SHARE + (spellDps or 0) - RoshanRules.REGEN
	)
end

-- Seconds until Roshan is down to STAY_BELOW of his HP (0 when he is there already).
function RoshanRules.HalfTime(roshHp, roshMax, groupDps, spellDps)
	local max = math.max(1, roshMax or roshHp or 1)
	return math.max(0, (roshHp or max) - RoshanRules.STAY_BELOW * max)
		/ math.max(1, RoshanRules.HitDps(groupDps, spellDps))
end

-- Spell damage on Roshan (#12, maintainer 2026-12-02: "for roshan, count spell damage too"; game 103 25:00 and 30:16:
-- `drop why=commit-fit tank-short(tank=22,half=31,n=5)` with five at full HP, and the fit counted right-clicks only).
-- Roshan's resistances: 7.42 npc_units "npc_dota_roshan" MagicalResistance 55 and ArmorPhysical 30 (pak01_dir.vpk,
-- read 2026-12-02). spells: { { damage = one cast's damage, cooldown = seconds, damageType = "magical" | "pure" |
-- "physical" }, ... }, the casters' learned damaging spells that can hit him (bots/lib/systems/roshan_spells.lua picks
-- them: no ultimates, no self buffs or heals). Each counts once per max(cooldown, 1) seconds: an upper bound (a bot
-- does not cast every spell on cooldown), so the fit line logs it apart (spellDps=) to be measured. Returns the HP per
-- second the spells take off him.
RoshanRules.MAGIC_RESIST = 0.55
function RoshanRules.SpellDps(spells)
	local total = 0
	for _, spell in ipairs(spells or {}) do
		local damage = spell.damage or 0
		if damage > 0 then
			local through = 1
			if spell.damageType == "magical" then
				through = 1 - RoshanRules.MAGIC_RESIST
			elseif spell.damageType == "physical" then
				through = RoshanRules.ARMOR_THROUGH
			end
			total = total + damage * through / math.max(1, spell.cooldown or 1)
		end
	end
	return total
end

-- Roshan's Spell Block (#12, maintainer 2026-12-02: "can bot cast cheap single unit target spell first for roshan to
-- break the spell block?"). 7.42 npc_abilities "roshan_spell_block": DOTA_ABILITY_BEHAVIOR_PASSIVE, AbilityCooldown
-- 15.0 (pak01_dir.vpk, read 2026-12-02). Our cast check (Fu.CanCastOnTargetAdvanced) refuses a target holding
-- modifier_roshan_spell_block unless a pop's timer reads it down (RoshanRules.SpellBlockCast). One bot pops it with its
-- cheapest spell. candidates: { { id = player id, mana = the spell's mana cost, cooldown = its full cooldown,
-- ready = castable now, ultimate = true/false, channel = true/false }, ... }. Not an ultimate, not a channelled spell,
-- cooldown SPELL_BLOCK_POP_CD or less (a choice: the block is back in 15s, so a long-cooldown spell is wasted on it).
-- Returns the chosen candidate (lowest mana, then lowest player id) or nil.
RoshanRules.SPELL_BLOCK_POP_CD = 20
function RoshanRules.SpellBlockPopper(candidates)
	local best = nil
	for _, c in ipairs(candidates or {}) do
		if
			c.ready
			and not c.ultimate
			and not c.channel
			and (c.cooldown or math.huge) <= RoshanRules.SPELL_BLOCK_POP_CD
		then
			if
				best == nil
				or (c.mana or 0) < (best.mana or 0)
				or (c.mana or 0) == (best.mana or 0) and (c.id or 0) < (best.id or 0)
			then
				best = c
			end
		end
	end
	return best
end

-- The spell block's timer (#12, game 104 fix 1). Game 104 read the block 16 times during two takes: the modifier
-- always showed and Roshan's roshan_spell_block cooldown always read -1.0 (`spellblock-read mod=yes abilityCd=-1.0`,
-- also 1s after each pop), so neither read tells whether it is up. The pop's time is the only clock: the block is
-- down from the pop until SPELL_BLOCK_CD (npc_abilities.txt "roshan_spell_block" AbilityCooldown 15.0, d2vpkr) after
-- the spell lands, less SPELL_BLOCK_MARGIN for the other casters' cast points. From the pop order the others hold
-- SPELL_BLOCK_HOLD seconds (the popper's cast point and its projectile, a choice), then cast freely until the block is
-- back. s: now, popAt (the pop order's time; nil: no pop), backAt (when the block is back; nil: up). Returns cast (true:
-- a single-target spell may go on him now) and why: down | held | up.
RoshanRules.SPELL_BLOCK_CD = 15
RoshanRules.SPELL_BLOCK_MARGIN = 1
RoshanRules.SPELL_BLOCK_HOLD = 0.5
function RoshanRules.SpellBlockBackAt(popAt, castPoint)
	return popAt + (castPoint or 0) + RoshanRules.SPELL_BLOCK_CD - RoshanRules.SPELL_BLOCK_MARGIN
end
function RoshanRules.SpellBlockCast(s)
	if s.backAt == nil or s.now >= s.backAt then
		return false, "up"
	end
	if s.popAt ~= nil and s.now < s.popAt + RoshanRules.SPELL_BLOCK_HOLD and s.now >= s.popAt then
		return false, "held"
	end
	return true, "down"
end
-- Did the pop's cast go off (1s after the order)? The popper's mana before the order and now, and the spell's mana
-- cost. Spirit Siphon read cd=0 when it was cast (charges), so the cooldown can't tell; the mana spent can.
-- Returns "yes", "no" or "unknown" (no cost, or no read).
function RoshanRules.PopCast(manaBefore, manaNow, cost)
	if manaBefore == nil or manaNow == nil or (cost or 0) <= 0 then
		return "unknown"
	end
	if manaBefore - manaNow >= 0.5 * cost then
		return "yes"
	end
	return "no"
end

-- Spell damage keys (#12, game 104 fix 2: spellDps stayed 66 with or without Lina, because Dragon Slave keeps its damage in
-- "dragon_slave_damage" and Light Strike Array in "light_strike_array_damage", npc_dota_hero_lina.txt, d2vpkr).
-- The names to try with GetSpecialValueInt, in order, for an ability: "damage", then the ability's name without its
-- first word, then without each further word, each with "_damage" ("lina_dragon_slave": "dragon_slave_damage",
-- "slave_damage"), then a few common per-cast names (from the hero files' reads). Not "bonus_damage",
-- "damage_per_second", tick or min / max values: they are not one cast's damage.
RoshanRules.COMMON_DAMAGE_KEYS = { "impact_damage", "damage_impact", "base_damage", "initial_damage", "total_damage" }
function RoshanRules.DamageKeys(abilityName)
	local keys = { "damage" }
	local words = {}
	for word in string.gmatch(abilityName or "", "[^_]+") do
		words[#words + 1] = word
	end
	for first = 2, #words do
		keys[#keys + 1] = table.concat(words, "_", first) .. "_damage"
	end
	for _, key in ipairs(RoshanRules.COMMON_DAMAGE_KEYS) do
		keys[#keys + 1] = key
	end
	return keys
end
-- Finishing a low Roshan with nobody contesting (#12, game 088: Dire had him at 18-20% and Radiant at 34-35% with
-- foes=0 near the pit; heroes he had focused stepped out a little, the few-hitters and finish-unsafe checks dropped
-- the take and he regenerated). Under FINISH_CLEAR_BELOW of his HP with no enemy hero seen within 1600 of the pit, the
-- allies within FINISH_HITTER_RANGE of him count as hitters and as the group in the pit (not only those within 900 of
-- him and 1600 of the pit), and one ally in the pit with no foe there is safe enough to finish. The range is wider than
-- the pit's 1600 because the heroes that had stepped out stood 1618-2014 from it (game 088: Puck 1618 at t=1352,
-- Winter Wyvern 1993 at t=1727, Underlord 2014 at t=1347).
RoshanRules.FINISH_CLEAR_BELOW = 0.36
RoshanRules.FINISH_HITTER_RANGE = 2200
-- A hitter that stepped out of Roshan's hits is still a hitter (#12, game 132 t=3954-3966: Techies and Shadow Demon
-- stepped out, then Visage dropped the take as few-hitters at roshHp 0.58, and as weak-group a second later; Dire took
-- that Roshan and the Aegis ended the game). Stepped out: this mode's own step-out (stepOutUntil, 3s) runs, or a
-- rotation (rotateUntil: hero._roshRotateUntil, set by the Roshan rotation of another PR; read as a plain field, so
-- this file does not need that one) ended less than STEPPED_OUT_ROTATE_GRACE seconds ago (walk back in).
RoshanRules.STEPPED_OUT_ROTATE_GRACE = 5
function RoshanRules.SteppedOut(stepOutUntil, rotateUntil, now)
	return now < (stepOutUntil or -math.huge)
		or now < (rotateUntil or -math.huge) + RoshanRules.STEPPED_OUT_ROTATE_GRACE
end
-- The desire during a step-out (game 132 t=3954-3963): the take's desire stays (at least BOT_MODE_DESIRE_HIGH, passed
-- in as `high`) instead of 0, so the bot stays in Roshan mode and walks out (STEP_OUT_OFFSET from the pit toward our
-- fountain, Think) and back. The 0 let base-assign take Shadow Demon (0.70) and let retreat's roshan-aggro (it only
-- fires outside Roshan mode) and the heal-trip TP run. 0 when the take is off (desire 0).
RoshanRules.STEP_OUT_OFFSET = 900
function RoshanRules.StepOutDesire(desire, high)
	if (desire or 0) <= 0 then
		return 0
	end
	return math.max(desire, high or 0)
end
-- How long Roshan's last seen HP ratio stays good (RoshanHpSeen in the Roshan mode, Fu.ShouldLeaveRoshanFight; same
-- number as #416's RoshanRotateRules.LAST_LOW_AGE). Game 135 t=1948-1992: hitters stood out of his sight 10-15s while
-- they took turns stepping out, so the old 10s read Roshan as unknown (roshHp=-1.00) before the take was done.
RoshanRules.HP_SEEN_WINDOW = 15
-- One step-out at a time per team while Roshan is under STEP_OUT_ONE_BELOW of his HP (game 135 t=1956-1987: Techies,
-- Visage, Muerta, Shadow Demon and then all four again stepped out in turn; with nobody hitting, Roshan regenerated
-- out of sight and the take was dropped at 11%). `out` is the team's stamp {hero =, untilAt =} or nil. A second hurt
-- hitter waits at the pit, unless his time to die at Roshan's current damage (ttd, seconds) is under STEP_OUT_TTD_FREE:
-- he would die before the first one is back. Roshan's own attack target (isTarget) goes out at STEP_OUT_TTD_TARGET or
-- less (#87, headless 309 t=1447: Invoker, Roshan's target at 486 of 855 HP, read `step-out-wait why=one-out
-- out=techies ttd=3.0` and died at t=1449; the ttd leaves out roshan_bash's 1.65 s stun, npc_abilities.txt, and before
-- the Slam was counted it left that out too). Another hurt hitter keeps 1.5 s: Roshan is not hitting it, and at 3 s
-- three would have been out at once in game 309 t=1440 (Magnus ttd=1.6, Wisp 2.4, with Sniper out), the turn-taking
-- of game 135. Returns allow, why (roshan-high / free / mine / ttd / target-ttd / one-out). The seconds are choices.
RoshanRules.STEP_OUT_ONE_BELOW = 0.5
RoshanRules.STEP_OUT_TTD_FREE = 1.5
RoshanRules.STEP_OUT_TTD_TARGET = 3
function RoshanRules.StepOutGate(out, me, now, roshRatio, ttd, isTarget)
	if type(roshRatio) ~= "number" or roshRatio >= RoshanRules.STEP_OUT_ONE_BELOW then
		return true, "roshan-high"
	end
	if out == nil or now >= (out.untilAt or -math.huge) then
		return true, "free"
	end
	if out.hero == me then
		return true, "mine"
	end
	if type(ttd) == "number" and ttd < RoshanRules.STEP_OUT_TTD_FREE then
		return true, "ttd"
	end
	if isTarget == true and type(ttd) == "number" and ttd <= RoshanRules.STEP_OUT_TTD_TARGET then
		return true, "target-ttd"
	end
	return false, "one-out"
end

-- Roshan's Slam in the step-out read (#87, headless 308 t=2161-2162): Techies, Roshan's target with no enemy hero
-- hitting him (`rosh-hit-trace hp=501 ... target=techies heroHit=false`), was at 128 HP a second later, while the
-- step-out line read `roshDmg3s=222`: Roshan's GetEstimatedDamageToTarget leaves the Slam out (and its 3 s read was
-- not even what one second took). 7.42 npc_abilities "roshan_slam": damage 70, damage_growth 10, magical, radius 350,
-- AbilityCooldown 10.0; the tooltip (abilities_english.txt) says the damage "will increase every minute": 70 + 10 per
-- minute, at 36:00 430 before Techies' 25% magic resistance, about 322 of the 373 lost. Whether the minutes count from
-- the game clock or from Roshan's spawn is unverified; the game clock is the larger, safer read. His cooldown can't be
-- read (the engine refuses ability reads on a non-teammate, live game 236), so one Slam is counted in every 3 s within
-- his reach (radius plus SLAM_REACH_MARGIN for the hull and his steps; dist nil: counted, the step-out margins'
-- StepOutSlam below). roshan_bash (15% for 50 magical) is left out:
-- about 10 in 3 s. Returns the damage after magic resistance (0 out of reach). The damage keys are not in the generated
-- table yet (tools/game-values.js reads radius keys only; #559 adds per-ability extra keys): read through GameValues so
-- they come from it once listed there, with the 7.42 values as the fallback.
RoshanRules.SLAM_DAMAGE = GameValues.Get("roshan_slam", "damage") or 70
RoshanRules.SLAM_DAMAGE_GROWTH = GameValues.Get("roshan_slam", "damage_growth") or 10
RoshanRules.SLAM_RADIUS = GameValues.Get("roshan_slam", "radius") or 350
RoshanRules.SLAM_REACH_MARGIN = 100
function RoshanRules.SlamDamage(minutes, magicResist, dist)
	if type(dist) == "number" and dist > RoshanRules.SLAM_RADIUS + RoshanRules.SLAM_REACH_MARGIN then
		return 0
	end
	local raw = RoshanRules.SLAM_DAMAGE + RoshanRules.SLAM_DAMAGE_GROWTH * math.max(0, minutes or 0)
	local resist = type(magicResist) == "number" and math.min(1, math.max(0, magicResist)) or 0
	return raw * (1 - resist)
end
-- The Slam the step-out margins count (the hero's own step-out read and the take's too-hurt count), wherever the hero
-- stands (#87, the maintainer's decision of 2026-12-29, Q20: "count every hero's margin with the Slam in, wherever it
-- stands"). Game 314 t=1939-1948: the Slam counted only within SLAM_RADIUS + SLAM_REACH_MARGIN of Roshan, so each
-- step-out took a hero out of the `low=` list and walking back in put it there again; Radiant's take flipped between
-- call and drop every second for 9 s (Wisp low at 347 and 349, not at 542-674). One margin per hero, the same at any
-- distance, so the count changes only with HP and Roshan's damage. Returns the damage after magic resistance.
function RoshanRules.StepOutSlam(minutes, magicResist)
	return RoshanRules.SlamDamage(minutes, magicResist, nil)
end
-- The step-out read (mode_roshan_generic.lua): a hitter steps out at or under need = Roshan's 3 s damage x
-- STEP_OUT_FACTOR (the walk-away margin, games 114-115) plus one Slam; ttd: seconds to die after a Slam at Roshan's
-- right-click rate. Returns hurt, need, ttd.
RoshanRules.STEP_OUT_FACTOR = 1.75
function RoshanRules.StepOutRead(hp, roshDmg3s, slam)
	slam = slam or 0
	roshDmg3s = roshDmg3s or 0
	local need = roshDmg3s * RoshanRules.STEP_OUT_FACTOR + slam
	local ttd = math.max(0, (hp or 0) - slam) / math.max(1, roshDmg3s / 3)
	return (hp or 0) <= need, need, ttd
end
-- A hero too hurt to count in the take's strength (#87, the maintainer's decision of 2026-12-28: "yes exclude bots with
-- HP under 1.75x roshan 3s damage from power calculation"): HP under the step-out margin (StepOutRead, the Slam
-- counted). Headless 308 t=2155-2166: Radiant dropped Roshan (`finish-unsafe`, three enemy heroes), 3 s later called
-- `why=finishing` at Roshan 60% with heroes at 24-40% HP (Techies 479, Wisp about 200, Magnus 0.24, Sniper 781), and
-- Wisp and Techies died to Roshan. At 36:00 with Roshan's 3 s estimate 222 the margin is about 711: three of the four
-- do not count, so the finish has one hitter and drops. Returns low, need.
function RoshanRules.TooHurtForTake(hp, roshDmg3s, slam)
	local low, need = RoshanRules.StepOutRead(hp, roshDmg3s, slam)
	return low, need
end
-- The step-out's hold (game 135 t=1987: Shadow Demon stepped out at 401 HP, Roshan was unseen so no new step-out came,
-- the 3s ended and he walked back in at 17% HP; roshDmg3s=519). After the 3s the bot stays out while its HP is still
-- at or under the margin the step-out was made at (need), Roshan is seen or last seen under STEP_OUT_ONE_BELOW, and the
-- cap (capAt, STEP_OUT_HOLD_MAX seconds after the first step-out) has not passed.
RoshanRules.STEP_OUT_HOLD_MAX = 10
function RoshanRules.StepOutHolds(hp, need, now, capAt, roshRatio)
	if type(hp) ~= "number" or type(need) ~= "number" or type(capAt) ~= "number" then
		return false
	end
	if type(roshRatio) ~= "number" or roshRatio >= RoshanRules.STEP_OUT_ONE_BELOW then
		return false
	end
	return hp <= need and now < capAt
end
-- The weak-group drop of a take well under way (game 132 t=3966: Visage dropped weak-group with Roshan at 58%, no Dire
-- hero seen near the pit, Techies and Muerta counted as declined while they had stepped out or left on low HP). The
-- take is kept when Roshan is at WEAK_GROUP_KEEP_BELOW or less, no enemy hero was seen within 1600 of the pit in the
-- last 5s (s.foesNear), and the heroes coming plus those stepped out (s.coming, s.steppedOut) are 2 or more. Returns
-- keep, why: kept, or roshan-high / foes / alone. The 40% done is the coordinator's number, a choice.
RoshanRules.WEAK_GROUP_KEEP_BELOW = 0.6
function RoshanRules.WeakGroupKeeps(s)
	if type(s.roshRatio) ~= "number" or s.roshRatio > RoshanRules.WEAK_GROUP_KEEP_BELOW then
		return false, "roshan-high"
	end
	if (s.foesNear or 0) > 0 then
		return false, "foes"
	end
	if (s.coming or 0) + (s.steppedOut or 0) < 2 then
		return false, "alone"
	end
	return true, "kept"
end
-- An ally (a human too) already hitting a clear finish calls back the bots within this range of the pit (#306, game
-- 095 t=3819: the bots were 2313-5904 away when they dropped `finish-no-dps` at 19%). A map estimate: about 12s of
-- walking at 330 speed.
RoshanRules.FINISH_HELP_RANGE = 4000
-- A drop's hold steps out of the pit to this distance from it, toward our fountain, once (#306, game 095 31:11: the old
-- 400-unit step from the bot's own spot every think walked the team home for 20s). Outside the 1600 pit ring.
RoshanRules.HOLD_OUT_OFFSET = 1800
-- A human standing this close to the pit counts in the take and its fit like a bot that acked (#306): the gather's own
-- grouped ring (1800 in RoshanGather), so the gather and the fit agree on who is there.
RoshanRules.HUMAN_AT_PIT_RANGE = 1800
-- Allies in Roshan mode this close to the pit count in the commit fit (#12, game 092: the fit used 1800, so a fifth
-- hero 2150-2240 away was left out and the take dropped tank-short).
RoshanRules.COMMIT_RANGE = 2500
-- A gather nobody has reached yet waits here: outside the 1600 pit ring, still within the 1800 grouped ring, so
-- arriving counts toward the group (game 092 36:16: Puck waited in the pit with grouped=0/5 and 4 enemies alive).
-- Further than 1800 would leave every bot outside the ring and the group would never form.
RoshanRules.GATHER_OUTSIDE = 1700

-- Is the finish clear? roshRatio: his HP ratio (seen, or last seen; nil when unknown), foesNearPit: enemy heroes seen
-- within 1600 of the pit.
function RoshanRules.FinishClear(roshRatio, foesNearPit)
	return type(roshRatio) == "number" and roshRatio < RoshanRules.FINISH_CLEAR_BELOW and (foesNearPit or 0) == 0
end

-- A team drop holds the team's Roshan calls (#12, game 099 43:16-44:05: Dire's call restarted about six times,
-- nobody-acked, weak-group, timer, commit-fit, each from another bot or the Roshan window, while the whole Radiant team
-- took Roshan at 2607-2648; Dire then lost all five near the pit at 2658-2682). A bot's drop (nobody-acked, weak-group:
-- 30s; commit-fit: 20s) used to hold only that bot. Now it holds every new call of the team until the hold ends: the
-- window's raise, a team-call and a fresh call. A committed take, a finish (Roshan under 80%) and a human's order
-- still go. Returns the hold's end: the later of the one held and the new one.
function RoshanRules.TeamDropUntil(heldUntil, now, holdSeconds)
	return math.max(heldUntil or -math.huge, (now or 0) + (holdSeconds or 0))
end

-- Does a committed bot's take go on under the team's drop hold? Only while TEAM_DROP_KEEP_HITTERS+ allies already hit
-- Roshan (#12 game 100 t=2258-2282: Lina's team-drop-hold, but Death Prophet and Dark Willow, committed since 2257 and
-- with nobody hitting, called why=kill-window at 2264 and left the advantage window for a take that dropped
-- few-hitters at roshHp 0.75). A bot that is not committed is always held.
RoshanRules.TEAM_DROP_KEEP_HITTERS = 2
function RoshanRules.TeamDropKeepsCommit(committed, hitting)
	return committed == true and (hitting or 0) >= RoshanRules.TEAM_DROP_KEEP_HITTERS
end

-- A kill-window Roshan call does not pull bots out of a running advantage window (the dead enemies are the window's
-- push time) unless KILL_WINDOW_PIT_GROUP+ allies are already at the pit (#12 game 100 37:38-38:02: up to 4 Dire dead
-- for 67s, Death Prophet and Dark Willow went to Roshan (`push-gate why=roshan`), only Lina and Dark Willow reached the
-- bot T3, no building fell). Returns true when the call yields to the window.
RoshanRules.KILL_WINDOW_PIT_GROUP = 3
function RoshanRules.KillWindowYieldsToAdvantage(advantageRunning, alliesAtPit)
	return advantageRunning == true and (alliesAtPit or 0) < RoshanRules.KILL_WINDOW_PIT_GROUP
end

-- The pit is held when 3+ enemy heroes (most of their team) were last seen near it within PIT_HELD_MEMORY seconds and
-- at least as many as ours there (game 099: every Dire gather read `safe=ok` while all five Radiant stood at the pit;
-- the contested check reads only heroes seen in the last 5s).
RoshanRules.PIT_HELD_MIN = 3
RoshanRules.PIT_HELD_MEMORY = 20
function RoshanRules.PitHeld(foesRemembered, alliesInPit)
	local foes = foesRemembered or 0
	return foes >= RoshanRules.PIT_HELD_MIN and foes >= (alliesInPit or 0)
end

-- Seconds to walk `distance` at `moveSpeed` (#12, game 092: kill-window calls used the travel estimate, which can be a
-- TP, so the call went out and the walk used the window up). Speed under 100 falls back to 300: hero MovementSpeed in
-- npc_heroes is per hero and commonly 300; 300 is not one game constant (unverified), used only for that fallback.
function RoshanRules.WalkSeconds(distance, moveSpeed)
	local speed = moveSpeed or 0
	if speed < 100 then
		speed = 300
	end
	return math.max(0, distance or 0) / speed
end

-- Does this hero count in the take's fit? (#12, game 092 36:16: the kill-window fit said n=5 with the human, who had
-- not pinged and did not come). A human counts only when they pinged or are already on the way (acked). A bot counts
-- when it acked or the call is still asking it (onTheWay).
--   s.human, s.pinged, s.acked, s.onTheWay
function RoshanRules.CountsForTake(s)
	s = s or {}
	if s.human then
		return s.pinged == true or s.acked == true or s.onTheWay == true
	end
	return s.acked == true or s.onTheWay == true
end

-- A walk plus the kill plus WALK_MARGIN seconds has to fit in the window the call already uses (kill time left plus
-- the transit grace; nil: there is no kill window). The gather's own wait for a straggler (windowTight in
-- mode_roshan_generic.lua) uses this same budget, distance / 320 + kill + 3, so a call, a gather and a commit fit agree
-- (cursor review fixes A.2, A.3, A.5).
RoshanRules.WALK_MARGIN = 3
function RoshanRules.WalkFitsWindow(walk, killTime, windowLeft)
	if windowLeft == nil then
		return true
	end
	return (walk or 0) + (killTime or 0) + RoshanRules.WALK_MARGIN <= windowLeft
end

-- The walk the gather waits for: the `minimum`-th shortest of the members' walks (seconds), the group the gather goes
-- in with (GatherMinimum). A far member who would join later (or TP) does not veto the call (cursor review fix A.3: the
-- longest walk of all members did). members: { { walk = seconds }, ... }. 0 with none.
function RoshanRules.GatherWalk(members, minimum)
	local walks = {}
	for _, member in ipairs(members or {}) do
		walks[#walks + 1] = member.walk or 0
	end
	if #walks == 0 then
		return 0
	end
	table.sort(walks)
	return walks[math.max(1, math.min(#walks, minimum or #walks))]
end

-- The tank check alone: does a tanking time of `tank` seconds cover `half` seconds to half HP?
function RoshanRules.TankCovers(tank, half)
	return (tank or 0) >= (half or 0) * RoshanRules.HALF_CREDIT
end

-- Can the group that is coming take Roshan before its HP runs out? (#12, game 068: 3 of 4 committed tries failed;
-- the kill time ignored Roshan's damage on the group.)
--   s.members: { { hp = HP, maxHp = max HP, roshDps = Roshan's damage per second on this hero }, ... } (the heroes
--     the take time counts)
--   s.roshHp, s.roshMax: Roshan's HP; s.groupDps: the members' right-click damage per second before his armor
--     (RoshanRules.HitDps turns it into the HP he loses); s.spellDps: their spell damage per second after his
--     resistances (RoshanRules.SpellDps; nil: none)
-- The members' HP above the leave line is the group's tanking pool: Roshan hits one hero at a time (the average of
-- roshDps) and his Slam hits everyone. The pool must last until Roshan is at half HP, after which nobody leaves.
-- Returns ok, why, numbers { avg, tank, half, low, hit }.
function RoshanRules.GroupFit(s)
	local members = s.members or {}
	local n = #members
	if n == 0 then
		return false, "no-members", { avg = 0, tank = 0, half = 0, hit = 0 }
	end
	local leave = s.leaveHp or RoshanRules.LEAVE_HP
	local ratioSum, pool, dpsSum = 0, 0, 0
	-- low: seconds the weakest member lasts to the leave line while Roshan hits him (and his Slam), for the log: the
	-- per-member data a later model needs (game 088 Dire t=1686: Rubick left at 42% five seconds after the commit).
	local low = nil
	for _, member in ipairs(members) do
		local maxHp = math.max(1, member.maxHp or 1)
		local hp = math.max(0, member.hp or 0)
		local roshDps = member.roshDps or RoshanRules.FALLBACK_DPS
		local margin = math.max(0, hp - leave * maxHp)
		ratioSum = ratioSum + hp / maxHp
		pool = pool + margin
		dpsSum = dpsSum + roshDps
		local lasts = margin / math.max(1, roshDps + RoshanRules.SLAM_DPS)
		if low == nil or lasts < low then
			low = lasts
		end
	end
	local avg = ratioSum / n
	local drain = dpsSum / n + RoshanRules.SLAM_DPS * n
	local tank = pool / math.max(1, drain)
	local toHalf = RoshanRules.HalfTime(s.roshHp, s.roshMax, s.groupDps, s.spellDps)
	local hit = RoshanRules.HitDps(s.groupDps, s.spellDps)
	local numbers = { avg = avg, tank = tank, half = toHalf, low = low or 0, hit = hit, spellDps = s.spellDps or 0 }
	if avg < (s.minAvg or RoshanRules.MIN_AVG_HP) then
		return false, string.format("group-hurt(avg=%.2f,n=%d)", avg, n), numbers
	end
	if not RoshanRules.TankCovers(tank, toHalf) then
		return false,
			string.format(
				"tank-short(tank=%.0f,half=%.0f,avg=%.2f,n=%d,low=%.0f,dps=%.0f,hit=%.0f,spellDps=%.0f)",
				tank,
				toHalf,
				avg,
				n,
				low or 0,
				s.groupDps or 0,
				hit,
				s.spellDps or 0
			),
			numbers
	end
	return true,
		string.format(
			"group(tank=%.0f,half=%.0f,avg=%.2f,n=%d,low=%.0f,dps=%.0f,hit=%.0f,spellDps=%.0f)",
			tank,
			toHalf,
			avg,
			n,
			low or 0,
			s.groupDps or 0,
			hit,
			s.spellDps or 0
		),
		numbers
end

-- Where a Roshan take goes (#12, game 105 fix A.1, 19:44-20:00: Radiant committed five at Dire's pit at t=1184; at
-- t=1200 the clock pit (Fu.GetCurrentRoshanLocation: Radiant's pit by day, Dire's by night, Radiant's before 15:00)
-- flipped to the other side, the bots read dist=7531-7687 and dropped `finish-no-dps` with Roshan at 60% and two of
-- them still hitting him). In this order: Roshan himself while he is seen, or was seen within SEEN_MEMORY seconds (he
-- walks to the other pit at the day / night change since 7.38, and can be fought on the way); a committed take's pit
-- (the pit it committed at) until the commit ends; else the clock pit. Returns the location and its source:
-- "seen" | "commit" | "pit".
RoshanRules.SEEN_MEMORY = 3
-- lairs (optional, #404 game 189): { radiantLair, direLair }. A commit made while Roshan walked between the lairs kept
-- the spot where he was seen (game 189 t=1819, 19s after the 30:00 change: the five bots hovered at -1000,600 for 60s
-- with Roshan out of sight, `[SHy-STUCK] mode=roshan/0.96 moved=35-58`, then dropped). A commit spot that is no lair
-- follows the clock pit, where he walks to: src "follow-lair".
function RoshanRules.TakeLocation(seenLoc, seenAge, commitPit, clockPit, lairs)
	if seenLoc ~= nil and seenAge ~= nil and seenAge <= RoshanRules.SEEN_MEMORY then
		return seenLoc, "seen"
	end
	if commitPit ~= nil then
		if lairs ~= nil and clockPit ~= nil and not RoshanRules.AtLair(commitPit, lairs) then
			return clockPit, "follow-lair"
		end
		return commitPit, "commit"
	end
	return clockPit, "pit"
end

-- True when loc is within LAIR_RANGE of one of the lairs ({ radiantLair, direLair }, Vectors or {x=, y=} tables).
RoshanRules.LAIR_RANGE = 700
function RoshanRules.AtLair(loc, lairs)
	if loc == nil or lairs == nil then
		return false
	end
	for _, lair in ipairs(lairs) do
		if lair ~= nil then
			local dx, dy = loc.x - lair.x, loc.y - lair.y
			if dx * dx + dy * dy <= RoshanRules.LAIR_RANGE * RoshanRules.LAIR_RANGE then
				return true
			end
		end
	end
	return false
end

-- Seconds since the last lair change (day / night: every PIT_SWITCH_PERIOD from PIT_SWITCH_FIRST on), or nil before
-- the first one.
function RoshanRules.SinceLairChange(now)
	local t = now or 0
	if t < RoshanRules.PIT_SWITCH_FIRST then
		return nil
	end
	return (t - RoshanRules.PIT_SWITCH_FIRST) % RoshanRules.PIT_SWITCH_PERIOD
end

-- No new commit while Roshan walks between the lairs (#404, game 189 t=1819: commit 19s after the 30:00 change,
-- Roshan seen at t=1821/1826 on the way and never again, the group hovered 60s and dropped `why=even(5v5)` /
-- `nobody-acked`). The walk takes LAIR_MOVE_SECONDS at most (unverified: the lairs are about 8,000 apart and his walk
-- speed is not in the datafeed; 40s is an estimate, the commit-skip and follow-lair lines will show it).
-- seenAtLair: Roshan is seen standing within LAIR_RANGE of a lair: he arrived, the take may start. Returns true when
-- blocked.
RoshanRules.LAIR_MOVE_SECONDS = 40
function RoshanRules.LairMoveBlocks(now, seenAtLair)
	if seenAtLair then
		return false
	end
	local since = RoshanRules.SinceLairChange(now)
	return since ~= nil and since < RoshanRules.LAIR_MOVE_SECONDS
end

-- Seconds until the clock pit changes sides (Fu.GetCurrentRoshanLocation: day / night every 300s of DotaTime, Dire's
-- pit from 15:00 on; before 15:00 it does not change, so the first change is at 15:00).
RoshanRules.PIT_SWITCH_PERIOD = 300
RoshanRules.PIT_SWITCH_FIRST = 900
function RoshanRules.PitSwitchLeft(now)
	local t = now or 0
	if t < RoshanRules.PIT_SWITCH_FIRST then
		return RoshanRules.PIT_SWITCH_FIRST - t
	end
	return RoshanRules.PIT_SWITCH_PERIOD - (t % RoshanRules.PIT_SWITCH_PERIOD)
end

-- A new take (a call, or a commit at the rally) is not started when it would still run at the pit change: its seconds
-- (`need`: the walk and the kill for a call, the kill for a commit) are more than the seconds left to the change,
-- unless Roshan is already under SWITCH_FINISH_BELOW of his HP (game 105 t=1171: `fit=window(need=35 left=50)` with
-- 29s to the 20:00 change). Whether a fight delays his walk to the other pit is unverified. Returns true when blocked.
-- A need of 999 or more is the take-time estimate's "nobody counted" answer: not this rule's call.
RoshanRules.SWITCH_FINISH_BELOW = 0.4
function RoshanRules.PitSwitchBlocks(need, switchLeft, roshRatio)
	if type(roshRatio) == "number" and roshRatio < RoshanRules.SWITCH_FINISH_BELOW then
		return false
	end
	if need == nil or need >= 999 then
		return false
	end
	return (need or 0) > (switchLeft or math.huge)
end

-- Pop Roshan's spell block only for a follow-up (#12, game 105: Death Prophet spent 60 mana on Spirit Siphon every 15s
-- at t=1190, 1579, 1594 and 1608, and no Radiant hero cast a single-target spell on Roshan after any of them). A hero
-- file that would cast a single-target spell on him asks Fu.CanCastOnTargetAdvanced / Fu.IsSpellBlockUp about him
-- (RoshanSpells.BlockOpen notes the ask). asks: { [playerId] = time of the last ask }. True when a bot other than the
-- popper asked within FOLLOW_ASK_SECONDS.
-- ownCounts (game 106 fix A.7: Viper was the lineup's only single-target caster, `spellblock-skip why=no-follow asks=0`
-- at 21:44 and 31:53): the popper's own ask counts too when it has a second single-target spell ready besides the pop
-- spell (the ask names no spell, so an ask from a popper with only the pop spell is about that spell: game 105's Death
-- Prophet). Whether a given spell pops the block is unverified; the spellblock-result read stays.
RoshanRules.FOLLOW_ASK_SECONDS = 3
function RoshanRules.PopHasFollowUp(asks, popperId, now, ownCounts)
	for id, at in pairs(asks or {}) do
		if
			(id ~= popperId or ownCounts == true)
			and type(at) == "number"
			and (now or 0) - at <= RoshanRules.FOLLOW_ASK_SECONDS
		then
			return true
		end
	end
	return false
end

-- No lone Roshan peek into enemies unseen for a while (game 106 fix A.6, 30:10: `rosh-peek who=dark_willow ...
-- step=start dist=6228` with 4 Dire alive and unseen; the trip ended why=danger at 30:22 and she died at 30:26).
-- unseen: living enemy heroes not seen for PEEK_UNSEEN_SECONDS or more; escorted: another of our heroes within
-- PEEK_ESCORT_RANGE of the peeker. True when this bot does not peek. Choices from the plan, not game data.
RoshanRules.PEEK_UNSEEN_COUNT = 3
RoshanRules.PEEK_UNSEEN_SECONDS = 10
RoshanRules.PEEK_ESCORT_RANGE = 1200
function RoshanRules.PeekUnseenBlocks(unseen, escorted)
	return (unseen or 0) >= RoshanRules.PEEK_UNSEEN_COUNT and not escorted
end

-- Who steps out of Roshan's hits (game 188 t=1500-1510): the step-out read Roshan's attack target only. Roshan walked
-- to the other pit at the 25:00 day / night change with the team hitting him on the way (roshHp 0.36 -> 0.30), he
-- went in and out of our vision, and Lion died to him at 45% HP in Roshan mode with no step-out line and no enemy
-- hero within 4000. A hero also counts as hit when it is within STEP_OUT_HIT_RANGE of Roshan, a creep hit it in the
-- last second and no enemy hero did. Whether WasRecentlyDamagedByCreep counts Roshan is unverified: the step-out line
-- says via=target|hit, and `rosh-hit-trace` shows what a hurt hitter saw. Returns step, via.
RoshanRules.STEP_OUT_HIT_RANGE = 400
function RoshanRules.StepOutTarget(targetIsMe, dist, hitByCreep, hitByHero)
	if targetIsMe == true then
		return true, "target"
	end
	if
		hitByCreep == true
		and hitByHero ~= true
		and type(dist) == "number"
		and dist <= RoshanRules.STEP_OUT_HIT_RANGE
	then
		return true, "hit"
	end
	return false, "-"
end

-- A low Roshan walking out of our vision (game 188 t=1516-1519): at the day / night change Roshan walked from the top
-- pit to the bottom one at 30% HP. Once he was out of sight the take location fell back to the clock pit 4400-7400
-- away, and the finish checks counted the allies there (none): Mars dropped `few-hitters hitting=0` and then all four
-- `finish-unsafe(pit=0 foes=0)`, with no enemy hero seen. Roshan was back at full HP for the next take at 27:24.
-- The finish keeps (the group walks after him to the take location) while he is unseen, was last seen at or under
-- SWITCH_FINISH_BELOW within CHASE_FINISH_AGE seconds (the last-seen HP window), no enemy hero was seen near the
-- bot, the take location or where he was last seen, and two or more allied heroes (the bot included) are within
-- FINISH_HITTER_RANGE of the bot.
-- s = { seen, roshRatio, age, foesNear, alliesNear }. Returns keep, why (safe-finish | seen | roshan-high | old | foes
-- | alone).
RoshanRules.CHASE_FINISH_AGE = RoshanRules.HP_SEEN_WINDOW
function RoshanRules.ChaseFinishKeeps(s)
	if s.seen == true then
		return false, "seen"
	end
	if type(s.roshRatio) ~= "number" or s.roshRatio > RoshanRules.SWITCH_FINISH_BELOW then
		return false, "roshan-high"
	end
	if type(s.age) ~= "number" or s.age > RoshanRules.CHASE_FINISH_AGE then
		return false, "old"
	end
	if (s.foesNear or 0) > 0 then
		return false, "foes"
	end
	if (s.alliesNear or 0) < 2 then
		return false, "alone"
	end
	return true, "safe-finish"
end

-- The take's members without the support #518 will hold back from the pit (maintainer, 2026-12-27: "since the support
-- no longer be able to hit roshan from outside pit, do you need to adjust the strength calculation to start roshan?").
-- That support neither right-clicks nor tanks, only casts (Fu.IsSteppedOutOfRoshan): its right-click damage and its HP
-- leave the fit, its spell damage stays. Game 257 t=1438: Radiant committed at fit=group(tank=20,half=17,n=5) and
-- Techies was held back from t=1453. members: the fit's entries, each with unit, id, dps, spellDps. Returns members,
-- groupDps, spellDps, heldName (nil: nobody held, or a build without #518's Spread.RoshanHeld).
function RoshanRules.WithoutHeld(members, groupDps, spellDps)
	local ok, kept, dps, spell, heldName = pcall(function()
		local Spread = require(GetScriptDirectory() .. "/lib/systems/spread")
		local SpreadRules = require(GetScriptDirectory() .. "/lib/systems/spread_rules")
		if Spread.RoshanHeld == nil or SpreadRules.SplitHeld == nil then
			return nil
		end
		local units = {}
		for _, member in ipairs(members or {}) do
			if member.unit ~= nil then
				units[#units + 1] = member.unit
			end
		end
		local heldId, name = Spread.RoshanHeld(units)
		if heldId == nil then
			return nil
		end
		local rest, restDps, allSpell, held = SpreadRules.SplitHeld(members, heldId)
		if held == nil then
			return nil
		end
		return rest, restDps, allSpell, name
	end)
	if not ok or kept == nil then
		return members, groupDps, spellDps, nil
	end
	return kept, dps, spell, heldName
end

return RoshanRules
