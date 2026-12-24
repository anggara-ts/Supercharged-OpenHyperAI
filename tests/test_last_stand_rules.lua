-- bots/lib/systems/last_stand_rules.lua (#294): the last stand at our Ancient. The v0.14 game, 44:10-44:40: four
-- Radiant heroes went into five at their Ancient one or two at a time. Maintainer (2026-12-23): group up first, aim at
-- the closest, chip unless an enemy can be killed; stand behind the Ancient; always buy back.
local T = ...

local function rules()
	T.stub.reset({ time = 0 })
	return require(GetScriptDirectory() .. "/lib/systems/last_stand_rules")
end

local function enemy(dist, killable, reach)
	return { dist = dist, killable = killable == true, reach = reach == true }
end

T.test("last stand rules: no enemy hero at the Ancient is no plan (creeps only: today's wave defence)", function()
	local Rules = rules()
	T.eq(Rules.Plan({ enemyCount = 0, enemies = {}, alliesNear = 1, alliesAlive = 4, ancientHp = 0.9 }), nil)
end)

T.test("last stand rules: two of four at the Ancient against five: gather, hit only the closest in reach", function()
	local Rules = rules()
	-- 44:23 in that game: Wraith King and Anti-Mage at the Ancient, Windranger 1169 away, Techies 1300 away.
	local s = {
		enemyCount = 5,
		enemies = { enemy(900), enemy(700), enemy(1100) },
		alliesNear = 2,
		alliesAlive = 4,
		ancientHp = 0.97,
	}
	local step, why, target = Rules.Plan(s)
	T.eq(step, "gather")
	T.eq(why, "allies-coming")
	T.eq(target, 2, "the closest to the hold spot (each bot hits him only in its own reach)")
end)

T.test("last stand rules: a commit holds COMMIT_HOLD before the team may hold again", function()
	local Rules = rules()
	local state = {}
	local step, why = Rules.Latch(state, 100, "gather", "allies-coming")
	T.eq(step, "gather", "no latch yet")
	step, why = Rules.Latch(state, 101, "commit", "kill")
	T.eq(step, "commit")
	T.eq(why, "kill")
	-- The target heals over the kill line a moment later: still a commit, no flip back to the hold.
	step, why = Rules.Latch(state, 102, "chip", "outnumbered")
	T.eq(step, "commit")
	T.eq(why, "kill+held")
	step = Rules.Latch(state, 101 + Rules.COMMIT_HOLD, "chip", "outnumbered")
	T.eq(step, "chip", "the latch is over")
	-- No enemy hero at the Ancient: no plan, and the latch is cleared.
	Rules.Latch(state, 200, "commit", "even")
	T.eq((Rules.Latch(state, 201, nil, nil)), nil)
	T.eq((Rules.Latch(state, 202, "gather", "allies-coming")), "gather")
end)

T.test("last stand rules: everyone alive is here and still outnumbered: chip", function()
	local Rules = rules()
	local step, why, target = Rules.Plan({
		enemyCount = 5,
		enemies = { enemy(300, false, true), enemy(500, false, false) },
		alliesNear = 3,
		alliesAlive = 3,
		ancientHp = 0.8,
	})
	T.eq(step, "chip")
	T.eq(why, "outnumbered")
	T.eq(target, 1)
end)

T.test(
	"last stand rules: a killable enemy behind the front line is not the target; one in the front line is",
	function()
		local Rules = rules()
		-- Front line at 400; a killable enemy at 900 (behind it by more than FRONT_MARGIN).
		local s = {
			enemyCount = 5,
			enemies = { enemy(400, false, false), enemy(900, true, false), enemy(450, false, false) },
			alliesNear = 2,
			alliesAlive = 4,
			ancientHp = 0.9,
		}
		local step, why = Rules.Plan(s)
		T.eq(step, "gather", "no dive past the front line for the killable one")
		T.ok(why ~= "kill")
		-- A killable enemy within FRONT_MARGIN of the closest: the same front line, a kill.
		s.enemies[3].killable = true
		local target
		step, why, target = Rules.Plan(s)
		T.eq(step, "commit")
		T.eq(why, "kill")
		T.eq(target, 3)
		-- Two killable in the front line: the closer one.
		s.enemies[1].killable = true
		target = select(3, Rules.Plan(s))
		T.eq(target, 1)
	end
)

T.test("last stand rules: even numbers or a low Ancient: today's fight", function()
	local Rules = rules()
	local step, why, target = Rules.Plan({
		enemyCount = 3,
		enemies = { enemy(600), enemy(400) },
		alliesNear = 3,
		alliesAlive = 5,
		ancientHp = 0.9,
	})
	T.eq(step, "commit")
	T.eq(why, "even")
	T.eq(target, 2, "the closest")
	step, why = Rules.Plan({ enemyCount = 5, enemies = {}, alliesNear = 1, alliesAlive = 5, ancientHp = 0.35 })
	T.eq(step, "commit")
	T.eq(why, "ancient-low")
end)

T.test("last stand rules: the fogged enemies count; the visible list may be shorter", function()
	local Rules = rules()
	-- Two seen, five last seen: still five against three.
	local step = Rules.Plan({
		enemyCount = 5,
		enemies = { enemy(500), enemy(600) },
		alliesNear = 3,
		alliesAlive = 3,
		ancientHp = 0.9,
	})
	T.eq(step, "chip")
end)

T.test("last stand rules: the leash", function()
	local Rules = rules()
	T.ok(Rules.MayHit(0))
	T.ok(Rules.MayHit(Rules.LEASH))
	T.ok(not Rules.MayHit(Rules.LEASH + 1))
end)

T.test("last stand rules: always buy back while enemy heroes are at our Ancient", function()
	local Rules = rules()
	T.ok(Rules.AncientBuyback(1, 30), "one hero at the Ancient, 30 s to wait")
	T.ok(Rules.AncientBuyback(5, 6))
	T.ok(not Rules.AncientBuyback(0, 60), "nobody at the Ancient: the other buyback rules decide")
	T.ok(not Rules.AncientBuyback(3, Rules.BUYBACK_MIN_LEFT), "respawns within a few seconds anyway")
	T.ok(not Rules.AncientBuyback(nil, nil))
end)

T.test("last stand rules: the hold outbids attack mode and stays under the retreats and the danger ping", function()
	local Rules = rules()
	T.ok(Rules.HOLD_DESIRE > 0.96, "above Valve's attack 0.95 and team roam's 0.96")
	T.ok(Rules.HOLD_DESIRE < 0.97, "below a human's danger ping (0.97) and the hard retreat (0.98)")
end)

-- Game 240, t=3407-3439: Bloodseeker's Valve attack mode read 1.08-1.42 over the 0.965 hold, and he went from 0.99 to
-- 0.57 HP in 5 s (maintainer 2026-12-24: the hold goes above the attack desire).
T.test("last stand rules: the raised hold beats the attack desire it read, for the whole hold", function()
	local Rules = rules()
	local hold = Rules.HOLD_DESIRE
	local state = {}
	T.eq(Rules.OverAttack(state, 100, hold, nil, nil), hold, "attack never read: the plain hold")
	T.eq(Rules.OverAttack(state, 101, hold, 0.95, nil), hold, "Valve's 0.95: under the hold, nothing changes")
	local desire, beat = Rules.OverAttack(state, 102, hold, 1.08, nil)
	T.eq(beat, 1.08)
	T.eq(desire, Rules.OVER_ATTACK_FLOOR, "1.08: the floor, the outpost holds' 1.50")
	-- The next thinks run the defend mode, so attack is not read: the raise stays.
	desire = Rules.OverAttack(state, 103, hold, nil, nil)
	T.eq(desire, Rules.OVER_ATTACK_FLOOR, "kept while the hold lasts")
	desire = Rules.OverAttack(state, 103 + Rules.OVER_ATTACK_GAP, hold, nil, nil)
	T.eq(desire, Rules.OVER_ATTACK_FLOOR, "kept: a hold was asked every think")
	-- Bloodseeker's highest reading over games 230-242: 1.60. Above the floor, the hold follows it.
	desire, beat = Rules.OverAttack(state, 110, hold, 1.6, nil)
	T.eq(beat, 1.6)
	T.near(desire, 1.6 + Rules.OVER_ATTACK_MARGIN, 1e-9)
	T.ok(desire > 1.6, "above the attack desire")
	desire = Rules.OverAttack(state, 111, hold, 1.2, nil)
	T.near(desire, 1.6 + Rules.OVER_ATTACK_MARGIN, 1e-9, "the highest reading counts")
	-- No hold asked for OVER_ATTACK_GAP (a commit, a death): the record ends.
	desire, beat = Rules.OverAttack(state, 111 + Rules.OVER_ATTACK_GAP + 0.1, hold, nil, nil)
	T.eq(desire, hold)
	T.eq(beat, nil)
end)

T.test("last stand rules: the raised hold stays under a retreat override", function()
	local Rules = rules()
	local hold = Rules.HOLD_DESIRE
	local state = {}
	T.eq(
		Rules.OverAttack(state, 100, hold, 1.08, 0.98),
		Rules.OVER_ATTACK_FLOOR,
		"the 0.98 retreats: attack beat them too"
	)
	T.near(Rules.OverAttack(state, 101, hold, nil, 1.25), 1.24, 1e-9, "the 1.25 over-evasive still wins")
	T.near(Rules.OverAttack(state, 102, hold, nil, 1.1), 1.09, 1e-9, "the 1.10 run (Stone Gaze) still wins")
	T.eq(Rules.OverAttack(state, 103, hold, nil, nil), Rules.OVER_ATTACK_FLOOR, "the retreat gone: the raise again")
	T.near(Rules.OverAttack(state, 104, hold, nil, Rules.RETREAT_OVERRIDE), 0.99, 1e-9)
	T.eq(Rules.OverAttack({}, 100, hold, 1.08, 0.5), Rules.OVER_ATTACK_FLOOR, "a low retreat: no cap")
	T.eq(
		Rules.OverAttack({}, 100, hold, 1.08, 0.97),
		Rules.OVER_ATTACK_FLOOR,
		"a 0.97 retreat: under the override line, no cap"
	)
end)

T.test("last stand rules: no buyback while the hero reincarnates", function()
	local Rules = rules()
	T.ok(Rules.Reincarnating(3.0, 2), "Wraith King 2 s after he fell with Reincarnation ready: wait")
	T.ok(not Rules.Reincarnating(3.0, 3.0 + Rules.REINCARNATE_MARGIN), "still dead after the delay: a real death")
	T.ok(Rules.Reincarnating(5.0, 4), "the Aegis")
	T.ok(not Rules.Reincarnating(nil, 0), "none ready: buy back at once")
end)

-- Game 243 (2026-12-24 review): t=3884 Techies `buyback why=ancient-stand anc=1.00 base=1` (the base siege picked at
-- t=3883); t=3892 `hard-retreat healthy-outnumbered hp=1.00 allies=2 visible=3` and an escape Blast Off; t=3897
-- `base-siege-clear why=left`.
T.test("last stand rules: an ancient-stand buyback holds the stand while the base siege lasts (game 243)", function()
	local Rules = rules()
	local boughtAt = 3884
	-- t=3884: the siege record is a second old, full HP: the stand holds, 30 s left.
	local hold, why, left = Rules.BuybackStand(boughtAt, 3884, 1, 1.00)
	T.ok(hold, "t=3884 holds")
	T.eq(why, nil)
	T.near(left, Rules.BUYBACK_STAND_SECONDS, 1e-9, "30 s left")
	-- t=3889 and t=3892 (the blast skips and the healthy-outnumbered retreat): still on, the siege refreshed.
	T.ok((Rules.BuybackStand(boughtAt, 3889, 0.5, 1.00)), "t=3889 holds")
	hold, why, left = Rules.BuybackStand(boughtAt, 3892, 0.5, 1.00)
	T.ok(hold, "t=3892 holds: no hard retreat at full HP")
	T.near(left, 22, 1e-9, "22 s left")
	-- t=3897: base-siege-clear (the record is gone).
	hold, why = Rules.BuybackStand(boughtAt, 3897, nil, 0.79)
	T.ok(not hold, "t=3897 ends")
	T.eq(why, "siege-clear")
	-- A record its readers no longer count (older than SIEGE_HOLD) is a cleared siege too.
	T.eq(select(2, Rules.BuybackStand(boughtAt, 3895, Rules.SIEGE_HOLD + 0.5, 1.00)), "siege-clear", "stale record")
	T.ok((Rules.BuybackStand(boughtAt, 3895, Rules.SIEGE_HOLD, 1.00)), "a record at the age limit still counts")
end)

T.test("last stand rules: the buyback stand ends under the hurt line and after 30 s", function()
	local Rules = rules()
	T.ok((Rules.BuybackStand(3884, 3890, 0, Rules.HURT_HP)), "at the hurt line: holds")
	local hold, why = Rules.BuybackStand(3884, 3890, 0, Rules.HURT_HP - 0.01)
	T.ok(not hold, "under the hurt line: the real low-HP retreats win")
	T.eq(why, "hp")
	T.eq(select(2, Rules.BuybackStand(3884, 3890, 0, 0)), "hp", "a death since the last reading (0 HP)")
	T.ok((Rules.BuybackStand(3884, 3884 + Rules.BUYBACK_STAND_SECONDS - 0.1, 0, 1)), "29.9 s: holds")
	hold, why = Rules.BuybackStand(3884, 3884 + Rules.BUYBACK_STAND_SECONDS, 0, 1)
	T.ok(not hold, "30 s: ends")
	T.eq(why, "timeout")
	T.eq(select(3, Rules.BuybackStand(3884, 3884 + 40, nil, 1)), 0, "no negative seconds left")
end)

-- The retreat mode's wiring: the buyback stamps bot._buybackStand, the retreat's tick keeps it while the siege record
-- lives and its hard retreat check reads it (with the Ancient at full HP and both T4s up, as at t=3884-3897).
T.test("last stand: the retreat keeps an ancient-stand buyback in the stand until the siege clears", function()
	T.stub.reset({ hero = "npc_dota_hero_techies", time = 3884 })
	local bot = GetBot()
	for _, id in ipairs({ TOWER_BASE_1, TOWER_BASE_2 }) do
		T.stub.towers[TEAM_RADIANT][id] = T.stub.newUnit({
			name = "npc_dota_goodguys_tower4",
			team = TEAM_RADIANT,
			loc = Vector(-5300, -4700 - id, 0),
			hero = false,
		})
	end
	local ok, err = T.stub.load("mode_retreat_generic")
	T.ok(ok, tostring(err))
	if not ok then
		return
	end
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	Fu.Utils.GameStates = Fu.Utils.GameStates or {}
	local states = Fu.Utils.GameStates
	states.baseSiege = { n = 3, at = 3883, loc = Vector(-5712, -4864, 0), alive = 5 }
	bot._buybackStand = { at = 3884 }
	GetDesire()
	T.ok(bot._buybackStand ~= nil and bot._buybackStand.hold == true, "t=3884: the stand holds")
	T.ok(
		string.find(table.concat(T.stub.printed, "\n"), "buyback%-stand%-hold why=ancient%-stand left=30") ~= nil,
		"the hold line"
	)
	T.stub.time = 3892
	states.baseSiege.at = 3892
	GetDesire()
	T.ok(bot._buybackStand ~= nil and bot._buybackStand.hold == true, "t=3892: still holds")
	T.stub.time = 3897
	states.baseSiege = nil
	GetDesire()
	T.eq(bot._buybackStand, nil, "t=3897: the siege cleared, the stand ends")
	T.ok(
		string.find(table.concat(T.stub.printed, "\n"), "buyback%-stand%-end why=siege%-clear age=13") ~= nil,
		"the end line"
	)
end)

-- Game 237, 57:17-57:33: hurt defenders (Primal Beast 32%, Bloodseeker 30-34%) left the last stand
-- (`base-desire 0.12->0.00 why=base-not-needed was=hg-outnumbered`) while the Ancient fell 0.99 -> 0.27 in 30 s.
T.test("last stand rules: hurt under HURT_HP, back only from HURT_RELEASE", function()
	local Rules = rules()
	T.ok(Rules.Hurt(nil, Rules.HURT_HP - 0.01))
	T.ok(not Rules.Hurt(nil, Rules.HURT_HP), "a fit bot")
	T.ok(Rules.Hurt(true, Rules.HURT_RELEASE - 0.01), "healing: still hurt below the release")
	T.ok(not Rules.Hurt(true, Rules.HURT_RELEASE), "healed")
	T.ok(not Rules.Hurt(false, Rules.HURT_RELEASE - 0.01), "never hurt: fit above HURT_HP")
	-- #12's hurt-and-hit release lets go under 35% (game 237: group-up-skip why=low-hp at hp=0.30-0.34): hurt here too, so
	-- the keep gives it the hurt hold (0.90, under the retreats), not the 0.965 hold.
	T.ok(Rules.Hurt(nil, 0.32), "0.32 is hurt")
	T.ok(Rules.Hurt(nil, 0.349))
end)

T.test("last stand rules: the hold desire per step, fit and hurt", function()
	local Rules = rules()
	T.eq(Rules.HoldDesire("gather", "allies-coming", false), Rules.HOLD_DESIRE)
	T.eq(Rules.HoldDesire("chip", "outnumbered", false), Rules.HOLD_DESIRE)
	T.eq(Rules.HoldDesire("commit", "kill", false), nil, "a fit bot fights a commit through attack mode")
	T.eq(Rules.HoldDesire(nil, nil, false), nil, "no plan")
	for _, step in ipairs({ { "gather", "allies-coming" }, { "chip", "outnumbered" }, { "commit", "kill" } }) do
		T.eq(Rules.HoldDesire(step[1], step[2], true), Rules.HURT_DESIRE, "hurt: holds on " .. step[1])
	end
	T.eq(Rules.HoldDesire("commit", "even+held", true), Rules.HURT_DESIRE, "hurt: no all in on even numbers")
	T.eq(Rules.HoldDesire("commit", "ancient-low", true), nil, "the Ancient under 40%: today's fight")
	T.eq(Rules.HoldDesire("commit", "ancient-low+held", true), nil)
	T.eq(Rules.HoldDesire(nil, nil, true), nil)
	T.ok(Rules.STAND_DESIRE < 0.95, "a cut bot on a commit: attack mode (0.95) fights it")
	T.ok(Rules.HURT_DESIRE < 0.93, "under the retreats that fired on a hurt bot in game 237 (0.93-0.98)")
	T.ok(Rules.HURT_DESIRE > 0.12, "above the outnumbered cut it read")
end)

T.test("last stand rules: the cuts a last-stand bot does not take", function()
	local Rules = rules()
	T.ok(Rules.KeepOver("base-not-needed"))
	T.ok(Rules.KeepOver("hg-outnumbered"))
	T.ok(Rules.KeepOver("low-hp-hit"))
	for _, why in ipairs({ "order", "ping", "roshan-tormentor", "base-other-lane", "base-assigned-other", "?" }) do
		T.ok(not Rules.KeepOver(why), why .. " keeps its reading")
	end
	T.ok(not Rules.KeepOver(nil))
end)

T.test("last stand rules: a hurt bot chips from the hurt spot only while no hero hits it", function()
	local Rules = rules()
	local function act(over)
		local s = { step = "chip", why = "outnumbered", heroHit = false, spotDist = 0, range = 600 }
		for k, v in pairs(over or {}) do
			s[k] = v
		end
		return Rules.HurtAct(s)
	end
	T.eq(act(), "spot", "nothing in range: stay on the hurt spot")
	T.eq(act({ targetDist = 550 }), "hit", "the target in attack range from the spot")
	T.eq(act({ targetDist = 700 }), "spot", "no step out to the target")
	T.eq(act({ targetDist = 550, heroHit = true }), "fountain", "hit by a hero: into the fountain")
	T.eq(act({ creepInRange = true }), "creep")
	T.eq(act({ creepInRange = true, spotDist = Rules.AT_SPOT + 1 }), "spot", "a creep only from the spot")
	T.eq(act({ targetDist = 550, spotDist = Rules.LEASH + 1 }), "spot", "out past the leash: back first")
	T.eq(act({ step = "commit", why = "kill", targetDist = 700 }), "kill", "the team's kill, in its reach")
	T.eq(act({ step = "commit", why = "kill+held", targetDist = 700, spotDist = 1500 }), "kill")
	T.eq(act({ step = "commit", why = "kill", targetDist = 900 }), "spot", "out of reach: not counted, holds")
	T.eq(act({ step = "commit", why = "kill", targetDist = 700, heroHit = true }), "fountain")
end)
