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

T.test("last stand rules: no buyback while the hero reincarnates", function()
	local Rules = rules()
	T.ok(Rules.Reincarnating(3.0, 2), "Wraith King 2 s after he fell with Reincarnation ready: wait")
	T.ok(not Rules.Reincarnating(3.0, 3.0 + Rules.REINCARNATE_MARGIN), "still dead after the delay: a real death")
	T.ok(Rules.Reincarnating(5.0, 4), "the Aegis")
	T.ok(not Rules.Reincarnating(nil, 0), "none ready: buy back at once")
end)
