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
	T.eq(R.SkipWhy({ heroDamage = true, recent = true }), "hero-damage", "hit by a hero (unseen too)")
	T.eq(R.SkipWhy({ recent = true }), "hero-recent", "a hero read in the last 2 s")
	T.eq(R.SkipWhy({ lowHp = true, teamfight = true }), "low-hp", "low HP and retreat wants out")
	T.eq(R.SkipWhy({ tower = true }), "tower", "a tower hit the bot")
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

T.test("swarm: hits left, 4 health per hit (game 273 reads 12/16/20/24)", function()
	local R = rules()
	T.eq(R.HitsLeft(12), 3, "level 1: 3 attacks")
	T.eq(R.HitsLeft(8), 2, "one hero hit taken")
	T.eq(R.HitsLeft(24), 6, "level 4 + talent: 6 attacks")
	T.eq(R.HitsLeft(15), 4, "a smaller hit rounds up")
	T.eq(R.HitsLeft(2), 1, "a sliver left")
	T.eq(R.HitsLeft(0), 0, "dead")
	T.eq(R.HitsLeft(nil), 0, "no read")
end)

T.test("swarm: how a beetle went away", function()
	local R = rules()
	T.eq(R.GoneWhy(4, true, 1), "killed", "one hit left at the last read")
	T.eq(R.GoneWhy(15.5, true, 1), "killed", "one hit left, even late")
	T.eq(R.GoneWhy(15.5, true, 3), "expired", "seen 15+ s with hits left")
	T.eq(R.GoneWhy(4, true, 3), "unknown", "young with hits left")
	T.eq(R.GoneWhy(4, false, 1), "host-dead", "its host died")
end)

T.test("swarm: the unsafe memory, hero damage and low HP", function()
	local R = rules()
	T.eq(R.Recent(10, nil), false, "never read")
	T.eq(R.Recent(10, 8.5), true, "read 1.5 s ago")
	T.eq(R.Recent(10, 8), false, "2 s ago: over")
	T.eq(R.HeroDamageUnsafe(false, 0, 500), false, "no hero damage")
	T.eq(R.HeroDamageUnsafe(true, 0, 0), true, "hero damage, no beetle on the bot")
	-- One beetle bites at most 44/s: 88 over 2 s.
	T.eq(R.HeroDamageUnsafe(true, 1, 80), false, "within one beetle's bites")
	T.eq(R.HeroDamageUnsafe(true, 1, 150), true, "more than its bites: a hero hit on top")
	T.eq(R.HeroDamageUnsafe(true, 2, 150), false, "within two beetles' bites")
	T.eq(R.LowHpRetreat(0.2, 0.8), true, "low HP, retreat high")
	T.eq(R.LowHpRetreat(0.2, 0.5), false, "retreat not high")
	T.eq(R.LowHpRetreat(0.2, nil), false, "retreat unknown")
	T.eq(R.LowHpRetreat(0.5, 0.9), false, "HP fine")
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
		-- Push (#602 round 2, game 273): with no enemy hero near before the wave on the bot (Push.GatherAct "front"),
		-- else after its hero hit; before the wave creep.
		local push = T.read("bots/lib/systems/push.lua")
		local frontAt = string.find(push, 'Push.GatherAct(bot, "front"', 1, true)
		local heroAt = string.find(push, "bot:Action_AttackUnit(weakestEnemy, true)", 1, true)
		local firstAt = string.find(push, 'swarm_beetle").ModeThink(bot, swarmBy)', 1, true)
		local secondAt = firstAt and string.find(push, 'swarm_beetle").ModeThink(bot, swarmBy)', firstAt + 1, true)
		local creepAt = string.find(push, "local waveCreep = Push.WaveCreep(", 1, true)
		T.ok(
			frontAt ~= nil and heroAt ~= nil and firstAt ~= nil and secondAt ~= nil and creepAt ~= nil,
			"the push hooks"
		)
		T.ok(firstAt < frontAt, "no hero near: before the wave on the bot")
		T.ok(heroAt < secondAt and secondAt < creepAt, "a hero near: below the hero hit, above the creeps")
		-- The tick before team roam's early returns, the hit line from its Think.
		local getDesireAt = string.find(roam, "function GetDesire()", 1, true)
		local tickAt = string.find(roam, 'swarm_beetle").Tick(bot)', 1, true)
		local skipAt = string.find(roam, "if ShouldSkipBotThink(GetBot()) then", 1, true)
		T.ok(getDesireAt ~= nil and tickAt ~= nil and skipAt ~= nil, "the tick in GetDesire")
		T.ok(getDesireAt < tickAt and tickAt < skipAt, "before the early returns")
		T.ok(string.find(roam, 'swarm_beetle").RoamThink(bot, bot._swarmBeetle)', 1, true) ~= nil, "Think's hit")
	end
)
