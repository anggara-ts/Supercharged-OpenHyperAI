-- bots/lib/systems/swarm_beetle_rules.lua (#602): Weaver's Swarm beetles on our heroes, hit when safe, below a fight on
-- an enemy hero and above creeps.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/swarm_beetle_rules")
end

T.test("swarm: the desire sits above farm and laning, below attack mode", function()
	local R = rules()
	T.ok(R.DESIRE > 0.9, "above the farm mode's VERYHIGH 0.9 and laning's 0.79")
	T.ok(R.DESIRE < 0.95, "below attack mode's top 0.95")
end)

T.test("swarm: reach and an enemy hero's range", function()
	local R = rules()
	T.eq(R.InReach(350, 150), true, "melee: attack range + 200")
	T.eq(R.InReach(351, 150), false, "just past it")
	-- Ranged bot (600), melee enemy (150): the bot's own range counts.
	T.eq(R.EnemyInRange(650, 150, 600), true, "within the bot's range + 100")
	T.eq(R.EnemyInRange(701, 150, 600), false, "outside both")
	-- Melee bot, ranged enemy: the enemy's range counts.
	T.eq(R.EnemyInRange(600, 550, 150), true, "within the enemy's range + 100")
end)

T.test("swarm: skip reasons, a hero first", function()
	local R = rules()
	T.eq(R.SkipWhy({}), nil, "safe: hit it")
	T.eq(R.SkipWhy({ attacked = true, inRange = true }), "hero-attacking", "an enemy hero hits the bot")
	T.eq(R.SkipWhy({ inRange = true }), "hero-in-range", "an enemy hero in reach")
	T.eq(R.SkipWhy({ teamfight = true }), "teamfight", "a teamfight")
	T.eq(R.SkipWhy({ fight = true }), "fight", "on an enemy hero")
	T.eq(R.SkipWhy({ outnumbered = true }), "outnumbered", "the mode hooks' outnumbered skip")
end)

T.test("swarm: a beetle on the bot first, then the nearer one", function()
	local R = rules()
	T.eq(R.Better({ self = true, dist = 0 }, nil), true, "the first one")
	T.eq(R.Better({ self = true, dist = 10 }, { self = false, dist = 5 }), true, "own beetle over a nearer ally's")
	T.eq(R.Better({ self = false, dist = 5 }, { self = true, dist = 10 }), false, "an ally's never over our own")
	T.eq(R.Better({ self = false, dist = 100 }, { self = false, dist = 200 }), true, "the nearer ally's")
end)

T.test("swarm: hits left on either health scale", function()
	local R = rules()
	T.eq(R.HitsLeft(100, 100), R.DEFAULT_ATTACKS, "full 100-point beetle")
	T.eq(R.HitsLeft(25, 100), 1, "a quarter left")
	T.eq(R.HitsLeft(3, 4), 3, "pip scale")
	T.eq(R.HitsLeft(0, 100), 0, "dead")
end)

T.test("swarm: how a beetle went away", function()
	local R = rules()
	T.eq(R.GoneWhy(4, true, 4, 1), "killed", "it took hits, then went")
	T.eq(R.GoneWhy(15.5, true, 4, 1), "killed", "hit, even late")
	T.eq(R.GoneWhy(15.5, true, 4, 4), "expired", "no hit, 16 s duration")
	T.eq(R.GoneWhy(4, true, 4, 4), "unknown", "no hit and young: first seen late, or one unseen hit")
	T.eq(R.GoneWhy(4, false, 4, 1), "host-dead", "its host died")
end)

T.test("swarm: the attack order and the log are throttled", function()
	local R = rules()
	T.eq(R.OrderDue(10, 9.5, false), true, "not attacking it: order now")
	T.eq(R.OrderDue(10, 9.5, true), false, "attacking it, half a second ago")
	T.eq(R.OrderDue(10, 9, true), true, "a second ago: again")
	T.eq(R.LogDue(10, 9, "hit/safe/roam", "hit/safe/roam"), false, "same decision within 3 s")
	T.eq(R.LogDue(10, 9, "skip/fight/roam", "hit/safe/roam"), true, "a change prints at once")
	T.eq(R.LogDue(12, 9, "hit/safe/roam", "hit/safe/roam"), true, "3 s later")
end)

T.test(
	"swarm: team roam asks before the snipe; the old special-unit rule leaves beetles alone (source check)",
	function()
		local roam = T.read("bots/mode_team_roam_generic.lua")
		local swarmAt = string.find(roam, 'lib/systems/swarm_beetle").RoamDesire(', 1, true)
		local snipeAt = string.find(roam, "local lastHitCreep = TeamRoam.GetLastHitCreep()", 1, true)
		local specialAt = string.find(roam, "local specialUnitDesire = SpecialUnits.GetDesire(bot)", 1, true)
		T.ok(swarmAt ~= nil and snipeAt ~= nil and swarmAt < snipeAt, "the beetle before the last-hit snipe")
		T.ok(specialAt ~= nil and swarmAt < specialAt, "and before the other special units")
		T.ok(
			string.find(roam, "bot._tombstonePriority or bot._swarmBeetle ~= nil", 1, true) ~= nil,
			"no laning/push cut"
		)
		local special = T.read("bots/lib/hero/special_units.lua")
		T.eq(string.find(special, '"weaver_swarm"', 1, true), nil, "no weaver_swarm rule left in special_units.lua")
		T.ok(
			string.find(T.read("bots/mode_laning_generic.lua"), 'swarm_beetle").ModeThink(bot, "laning")', 1, true)
				~= nil,
			"the laning Think hook"
		)
		T.ok(
			string.find(T.read("bots/mode_farm_generic.lua"), 'swarm_beetle").ModeThink(bot, "farm")', 1, true) ~= nil,
			"the farm Think hook"
		)
	end
)
