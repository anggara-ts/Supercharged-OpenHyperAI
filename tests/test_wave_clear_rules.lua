-- #400 (maintainer 2026-12-07: "make bots wait for last hit only for early game when laning. when pushing or defending,
-- always hit enemy creeps or use skills to clear wave"): the pure rules in wave_clear_rules.lua (which creep a pushing
-- bot hits, which defend steps hit a creep instead of moving), team_roam_rules.lua (the last-hit overlay in a push mode)
-- and mana_rules.lua (the defend-wave mana gate), plus the push / defend / overlay hooks on the stub.
local T = ...

local function load(name)
	T.stub.reset({ hero = "npc_dota_hero_death_prophet", time = 614 })
	return require(GetScriptDirectory() .. "/lib/systems/" .. name)
end

local function printed(what)
	local n = 0
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, what, 1, true) then
			n = n + 1
		end
	end
	return n
end

T.test("wave clear: a pushing bot hits the lowest-HP creep in range, keeps a swing on its current target", function()
	local R = load("wave_clear_rules")
	local asked = {}
	local function never(i)
		asked[#asked + 1] = i
		return false
	end
	T.eq(R.PickCreep({}, never), nil, "no creep")
	T.eq(R.PickCreep({ { hp = 100, inRange = false } }, never), nil, "none in range: the old walk runs")
	local index, pick = R.PickCreep({
		{ hp = 550, inRange = true },
		{ hp = 120, inRange = true },
		{ hp = 40, inRange = false },
	}, never)
	T.eq(index, 2, "the lowest HP of the creeps in range")
	T.eq(pick, "lowest")
	T.eq(#asked, 0, "no damage read without a current target")
	-- Mid-swing on a full-HP creep while a low one is in range too: kept, unless the low one dies to our hit.
	local cands = { { hp = 550, inRange = true, current = true }, { hp = 30, inRange = true } }
	index, pick = R.PickCreep(cands, never)
	T.eq(index, 1, "keep the current swing when the low creep does not die to it")
	T.eq(pick, "current")
	index = R.PickCreep(cands, function(i)
		return i == 2
	end)
	T.eq(index, 2, "the low creep dies to our hit: switch for the last hit")
	index = R.PickCreep(cands, function()
		return true
	end)
	T.eq(index, 1, "both die: no cancelled swing")
	index = R.PickCreep({ { hp = 550, inRange = false, current = true }, { hp = 300, inRange = true } }, never)
	T.eq(index, 2, "a current target out of range is not kept")
end)

T.test("wave clear: which defend move steps hit a creep instead, and how far", function()
	local R = load("wave_clear_rules")
	T.eq(R.DefendHitReach("lane-defend", "heroes-at-building", "move"), R.WALK_SLACK, "walk to the building")
	T.eq(R.DefendHitReach("lane-defend", "walk", "move"), R.WALK_SLACK)
	T.eq(R.DefendHitReach("forecast-hold", "pre-defend", "move"), R.WALK_SLACK, "#394's pre-defend walk")
	T.eq(R.DefendHitReach("forecast-hold", "hold-only", "move"), nil, "1-2 of ours vs 3+ heroes: keeps its move")
	T.eq(R.DefendHitReach("lane-back", "outnumbered", "move"), nil, "backing off from heroes: keeps its move")
	T.eq(R.DefendHitReach("lane-back", "pressed", "move"), nil, "#304's pressed step-away keeps its move")
	T.eq(R.DefendHitReach("lane-defend", "hold", "attack-move"), nil, "an attack-move hits by itself")
	T.eq(R.DefendHitReach("lane-creep", "creeps-near", "attack"), nil, "already an attack")
	for _, step in ipairs({ "group-up", "back-off", "ancient-heroes", "hg-back", "hg-wait", "hg-spot", "ancient-hit" }) do
		T.eq(R.DefendHitReach(step, "walk", "move"), nil, step .. " keeps its move")
	end
end)

T.test(
	"wave clear: an enemy Roshan's Banner is hit first, its creeps are skipped (live game 63eb5ea ~46:00)",
	function()
		local R = load("wave_clear_rules")
		-- The level from the banner's max health (items.txt: health 6/8/10, radius 600/900/1200); any other read: the
		-- largest ("i think it is safer to assume largest radius", maintainer 2026-12-12).
		local function radius(maxHp)
			local r, from = R.BannerRadius(maxHp)
			return tostring(r) .. "/" .. tostring(from)
		end
		-- Pips (maintainer 2026-12-13; game 129 maxHp=24): 4 per hero hit, inferred.
		T.eq(radius(24), "600/maxHp", "level 1 in pips (game 129)")
		T.eq(radius(32), "900/maxHp", "level 2 in pips")
		T.eq(radius(40), "1200/maxHp", "level 3 in pips")
		T.eq(radius(28), "1200/default", "between two pip levels")
		T.eq(R.BannerHits(24, 24), 6, "24 pips: 6 hero hits")
		T.eq(R.BannerHits(21, 24), 6, "21 pips left (one creep hit): still 6 hero hits")
		T.eq(R.BannerHits(8, 24), 2, "a pip banner hit down to 8: 2 hero hits, not 8")
		T.eq(R.BannerHits(4, 6), 4, "the item's scale: 4 health is 4 hits")
		T.eq(R.BannerHits(nil, 24), nil)
		T.eq(R.BannerHitKills(4, 24), true, "the last 4 pips: one hero hit")
		T.eq(R.BannerHitKills(5, 24), false, "5 pips: two hits")
		T.eq(R.BannerHitKills(4, 6), false, "item scale: 4 hits")
		-- The per-hit drop: a hero hit 24 -> 20 is 4; no drop on the same or a higher read.
		T.eq(R.BannerDrop(24, 20), 4, "a hero hit")
		T.eq(R.BannerDrop(20, 19), 1, "a creep hit")
		T.eq(R.BannerDrop(24, 24), nil)
		T.eq(R.BannerDrop(nil, 24), nil, "first read")
		T.eq(R.BannerDrop(20, 24), nil)
		T.eq(radius(6), "600/maxHp", "level 1")
		T.eq(radius(8), "900/maxHp", "level 2")
		T.eq(radius(10), "1200/maxHp", "level 3")
		T.eq(radius(7), "1200/default", "between two levels")
		T.eq(radius(500), "1200/default", "not a banner's health")
		T.eq(radius(nil), "1200/default", "the read failed")
		-- Winter Wyvern's banner at the Dire top T3 (2968,5710), level 1.
		local banners = { { x = 2968, y = 5710, r = 600 } }
		T.eq(R.InBanner({ x = 3300, y = 5900 }, banners), true, "a creep ~380 from it is immune")
		T.eq(R.InBanner({ x = 3700, y = 5710 }, banners), false, "732 away: free")
		T.eq(R.InBanner({ x = 3700, y = 5710 }, { { x = 2968, y = 5710 } }), true, "no radius known: the largest")
		T.eq(R.InBanner({ x = 4300, y = 5710 }, { { x = 2968, y = 5710 } }), false, "1332 away: free at any level")
		T.eq(R.InBanner({ x = 0, y = 0 }, {}), false, "no banner")
		-- Hit it first: within attack range + 400, no enemy hero by it, or more of us than of them there.
		T.eq(R.BannerHit({ dist = 900, attackRange = 600, heroesNear = 0, allies = 1, enemies = 0 }), true)
		T.eq(select(2, R.BannerHit({ dist = 1100, attackRange = 600 })), "far", "beyond range + 400")
		local ok, why = R.BannerHit({ dist = 500, attackRange = 600, heroesNear = 1, allies = 2, enemies = 2 })
		T.eq(ok, false)
		T.eq(why, "heroes", "a hero by it and no more of us than of them")
		T.eq(
			R.BannerHit({ dist = 500, attackRange = 600, heroesNear = 1, allies = 3, enemies = 2 }),
			true,
			"we outnumber"
		)
		-- Game 132 t=4056: muerta had the Dire banner at 2 pips (one hero hit) with bex by it. A banner about to die is
		-- finished past the heroes, unless the base needs the bot now; out of reach is still out of reach.
		local finishing = { dist = 500, attackRange = 600, heroesNear = 1, allies = 2, enemies = 2, finish = true }
		T.eq(R.BannerHit(finishing), true, "finish it")
		finishing.urgent = true
		T.eq(select(2, R.BannerHit(finishing)), "heroes", "urgent base: no finish past heroes")
		T.eq(select(2, R.BannerHit({ dist = 1100, attackRange = 600, finish = true })), "far")
		-- About to die: 2 hero hits or fewer (2 pips: 1 hit), or the hits take 2 s at most (24 pips, 6 hits at 0.33 s).
		T.eq(R.BannerFinish(R.BannerHits(2, 40), 1.7), true, "one hit left")
		T.eq(R.BannerFinish(R.BannerHits(8, 40), 1.7), true, "two hits left")
		T.eq(R.BannerFinish(R.BannerHits(24, 40), 0.33), true, "6 fast hits")
		T.eq(R.BannerFinish(R.BannerHits(24, 40), 1.0), false, "6 slow hits")
		T.eq(R.BannerFinish(nil, 1.0), false, "no read")
		-- Which defend steps it may replace: the wave steps, not the hero fights, the backs or the group-up.
		for _, step in ipairs({ "hg-near", "hg-wave", "hg-meet", "hg-spot", "wave-hit", "lane-creep", "lane-wave" }) do
			T.eq(R.BannerStep(step, "attack"), true, step)
		end
		T.eq(R.BannerStep("hg-wait", "attack"), true, "lone-wave-hit")
		T.eq(R.BannerStep("hg-wait", "move"), false, "lone-wave back spot")
		for _, step in ipairs({
			"hg-fight",
			"hg-back",
			"lane-fight",
			"lane-back",
			"group-up",
			"back-off",
			"ancient-heroes",
		}) do
			T.eq(R.BannerStep(step, "attack"), false, step .. " keeps its order")
		end
	end
)

T.test("team roam rules: in a push mode the overlay takes only a hit that lands now (live game, t=614-659)", function()
	local R = load("team_roam_rules")
	local function yes()
		return true
	end
	local function no()
		return false
	end
	-- t=614 Death Prophet: hunt-carry/deny on our melee creep in push_tower_mid, gap 29.
	local why, detail = R.PushHitSkipWhy("push_tower_mid", true, 29, yes)
	T.eq(why, "push")
	T.eq(detail, "deny", "never a deny while pushing")
	-- t=618: hunt-carry/lane 297 out of range, held 1.3 s and missed.
	why, detail = R.PushHitSkipWhy("push_tower_mid", false, 297, yes)
	T.eq(detail, "walk", "no walk to a last hit")
	why, detail = R.PushHitSkipWhy("push_tower_bot", false, -50, no)
	T.eq(detail, "wait", "in range but our hit does not kill: no wait for the HP")
	T.eq(R.PushHitSkipWhy("push_tower_top", false, -50, yes), nil, "in range and our hit kills: take it")
	T.eq(R.PushHitSkipWhy("farm", true, 300, no), nil, "other modes: unchanged")
	T.eq(R.PushHitSkipWhy("laning", true, 300, no), nil, "laning keeps its last-hit waits")
end)

T.test("mana rules: a defender at our building with a wave keeps one fight spell, not 39% of the pool", function()
	local M = load("mana_rules")
	T.eq(M.FightReserve({ 0, 90, 130, 0 }), 130, "the dearest trained spell")
	T.eq(M.FightReserve({}), 0)
	local s = { defending = true, atBuilding = true, creeps = 4, mana = 300, cost = 110, reserve = 175 }
	T.ok(M.DefendWaveSpam(s), "300 - 110 = 190 left, 175 kept for the ultimate")
	s.mana = 250
	T.ok(not M.DefendWaveSpam(s), "140 left: under the reserve")
	s.mana = 300
	s.creeps = 2
	T.ok(not M.DefendWaveSpam(s), "two creeps are no wave")
	s.creeps = 4
	s.atBuilding = false
	T.ok(not M.DefendWaveSpam(s), "away from our buildings")
	s.atBuilding = true
	s.defending = false
	T.ok(not M.DefendWaveSpam(s), "not defending: the 39% rule only")
end)

T.test("mana rules: push / farm keep one fight spell to clear faster (maintainer 2026-12-14)", function()
	local M = load("mana_rules")
	local s = { pushing = true, creeps = 4, mana = 300, cost = 110, reserve = 175 }
	T.ok(M.PushFarmSpam(s), "pushing a 4-creep wave, 190 left over the ultimate")
	s.mana = 250
	T.ok(not M.PushFarmSpam(s), "140 left: under the reserve")
	s.mana = 300
	s.creeps = 2
	T.ok(not M.PushFarmSpam(s), "two creeps are no wave")
	s.creeps = 4
	s.pushing = false
	s.farming = true
	T.ok(M.PushFarmSpam(s), "farming with 4 creeps / neutrals")
	s.farming = false
	T.ok(not M.PushFarmSpam(s), "not pushing or farming")
end)

T.test("IsAllowedToSpam: the defend-wave rule only adds a yes, and logs it", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_lina", time = 900, team = TEAM_RADIANT })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	bot._maxMana = 1000
	bot._mana = 400
	-- Laguna Blade trained at 175 mana (the stub's abilities are untrained, cost 0): the fight spell kept.
	local ult = bot:GetAbilityInSlot(5)
	function ult:GetLevel()
		return 1
	end
	function ult:GetManaCost()
		return 175
	end
	T.ok(not Fu.IsAllowedToSpam(bot, 100), "300/1000 left: under 39%, not defending")
	function bot:GetActiveMode()
		return BOT_MODE_DEFEND_TOWER_MID
	end
	local creeps = {}
	for i = 1, 4 do
		creeps[i] = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", loc = bot:GetLocation() })
	end
	function bot:GetNearbyLaneCreeps()
		return creeps
	end
	function bot:GetNearbyTowers(_, enemy)
		return enemy and {} or { T.stub.newUnit({ name = "npc_dota_goodguys_tower1_mid", team = TEAM_RADIANT }) }
	end
	T.stub.time = 901
	T.ok(Fu.IsAllowedToSpam(bot, 100), "defending a 4-creep wave at our tower, 300 left over the dearest spell")
	T.eq(printed("wave-spam-ok"), 1, "the yes the 39% rule did not give is logged")
	bot._mana = 150
	T.stub.time = 902
	T.ok(not Fu.IsAllowedToSpam(bot, 100), "50 left: under the dearest spell")
	bot._mana = 900
	T.ok(Fu.IsAllowedToSpam(bot, 100), "the 39% rule still says yes")
end)

T.test("IsAllowedToSpam: push / farm keep one fight spell and log farm-spam-ok", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_lina", time = 1200, team = TEAM_RADIANT })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	bot._maxMana = 1000
	bot._mana = 400
	local ult = bot:GetAbilityInSlot(5)
	function ult:GetLevel()
		return 1
	end
	function ult:GetManaCost()
		return 175
	end
	function bot:GetActiveMode()
		return BOT_MODE_PUSH_TOWER_MID
	end
	local creeps = {}
	for i = 1, 4 do
		creeps[i] = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", loc = bot:GetLocation() })
	end
	function bot:GetNearbyLaneCreeps()
		return creeps
	end
	T.stub.time = 1201
	T.ok(Fu.IsAllowedToSpam(bot, 100), "pushing a 4-creep wave, 300 left over the dearest spell")
	T.eq(printed("farm%-spam%-ok"), 1, "the push/farm yes is logged")
	bot._mana = 150
	T.stub.time = 1202
	T.ok(not Fu.IsAllowedToSpam(bot, 100), "50 left: under the dearest spell")
	bot._mana = 400
	function bot:GetActiveMode()
		return BOT_MODE_FARM
	end
	T.stub.time = 1203
	T.ok(Fu.IsAllowedToSpam(bot, 100), "farming with 4 creeps, same reserve")
end)

T.test("defend think: a walk to the T1 hits an enemy creep in reach instead (wave-hit)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_juggernaut", team = TEAM_RADIANT, time = 2500 })
	local Defend = require(GetScriptDirectory() .. "/lib/systems/defend")
	local creep = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", team = TEAM_DIRE, hp = 200 })
	creep._loc = bot:GetLocation() + Vector(250, 0, 0)
	function bot:GetNearbyLaneCreeps()
		return { creep }
	end
	T.eq(Defend.WaveHitInstead(bot, "lane-defend", "walk", "move"), creep, "150 range + 300: in reach")
	T.eq(Defend.WaveHitInstead(bot, "lane-back", "outnumbered", "move"), nil, "backing off: keeps its move")
	T.eq(Defend.WaveHitInstead(bot, "hg-back", "t3", "move"), nil, "not a listed step")
	creep._loc = bot:GetLocation() + Vector(600, 0, 0)
	T.eq(Defend.WaveHitInstead(bot, "lane-defend", "walk", "move"), nil, "600 away: out of reach")
	creep._loc = bot:GetLocation() + Vector(250, 0, 0)
	-- An enemy hero seen within 1200 of the bot (the stub's last-seen spot is its location): the move stands.
	for _, unit in ipairs(T.stub.heroes) do
		if unit._team == TEAM_DIRE then
			unit._loc = bot:GetLocation() + Vector(900, 0, 0)
			break
		end
	end
	T.eq(Defend.WaveHitInstead(bot, "lane-defend", "walk", "move"), nil, "an enemy hero near the bot")
end)

T.test("last-hit overlay: no deny hold in a push mode (live game t=614, Death Prophet in push_tower_mid)", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_death_prophet", time = 614 })
	local O = require(GetScriptDirectory() .. "/lib/systems/last_hit_overlay")
	local ownCreep = T.stub.newUnit({
		name = "npc_dota_creep_goodguys_melee",
		team = bot:GetTeam(),
		hp = 20,
		loc = bot:GetLocation(),
	})
	local orders = 0
	function bot:Action_AttackUnit()
		orders = orders + 1
	end
	function bot:GetActiveModeDesire()
		return 0.22
	end
	function bot:GetActiveMode()
		return BOT_MODE_PUSH_TOWER_MID
	end
	O.Offer(bot, ownCreep, 0.52, "hunt-carry/deny")
	T.eq(O.Think(bot), false, "no hit")
	T.eq(orders, 0, "no attack order")
	T.eq(bot._lhOwn, nil, "no hold")
	T.eq(printed("overlay-skip why=push rule=hunt-carry/deny"), 1, "skip line")
	T.eq(printed("detail=deny"), 1, "with the detail")
end)

T.test("push: WaveCreep hits the lowest-HP enemy creep in attack range, none in range leaves the old walk", function()
	local bot = T.stub.reset({ hero = "npc_dota_hero_sniper", time = 659 })
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local function at(dx, hp)
		local unit = T.stub.newUnit({ name = "npc_dota_creep_badguys_melee", hp = hp })
		unit._loc = bot:GetLocation() + Vector(dx, 0, 0)
		return unit
	end
	local full, low, far = at(100, 500), at(120, 90), at(1000, 10)
	local function keepAll()
		return true
	end
	T.eq(Push.WaveCreep(bot, { full, low, far }, 550, keepAll), low, "the lowest HP of the two in range")
	T.eq(printed("wave-hit target=creep_badguys_melee hp=90 pick=lowest inRange=2"), 1, "wave-hit line")
	T.eq(Push.WaveCreep(bot, { far }, 550, keepAll), nil, "1000 away: the Think's old walk")
	T.eq(
		Push.WaveCreep(bot, { full, low }, 550, function(unit)
			return unit ~= low
		end),
		full,
		"the Think's filters still apply"
	)
end)
