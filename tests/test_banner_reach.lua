-- #400, live game 138 t=4447-4497 (maintainer: "dire hero trying to clear creep wave under banner. they didn't take down
-- the banner first"): how far a defending bot goes for an enemy Roshan's Banner (WaveClearRules.BannerReach / BannerHit)
-- and which banners stand over the creeps its step works on (BannerGuard.WaveInBanners).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin", time = 4450 })
	return require(GetScriptDirectory() .. "/lib/systems/wave_clear_rules")
end

T.test("banner reach: the wave under the banner, TA at t=4450", function()
	local R = rules()
	-- TA's range: 250 base + 200 Psi Blades at level 4 (datafeed hero_id=46, bonus_attack_range 50/100/150/200). The game
	-- printed her hit at dist=1183, beyond 450 + 400, so her range read was larger then (unverified why: an item); the
	-- rule below passes either way.
	local ta = { dist = 1183, attackRange = 450, radius = 1200, heroesNear = 0, allies = 5, enemies = 0, hits = 6 }
	T.eq(select(2, R.BannerHit(ta)), "far", "a banner merely near: range + 400 = 850")
	ta.protectedWave = true
	T.eq(R.BannerHit(ta), true, "her creeps stand in its radius: 1200 + 450 = 1650")
	local reach, by = R.BannerReach(ta)
	T.eq(reach, 1650)
	T.eq(by, "wave")
	-- Beyond its radius + attack range: still too far.
	ta.dist = 1700
	T.eq(select(2, R.BannerHit(ta)), "far", "1700 > 1650")
	-- A level-1 banner (600) with a melee bot: 600 + 150 = 750.
	T.eq(R.BannerReach({ attackRange = 150, radius = 600, protectedWave = true }), 750)
	-- No radius known: the largest (1200).
	T.eq(R.BannerReach({ attackRange = 150, protectedWave = true }), 1350)
	-- No wave under it: range + 400, whatever the radius.
	T.eq(select(2, R.BannerReach({ attackRange = 1000, radius = 600 })), "range")
	-- why names the narrowest reach that covers the distance: within range + 400 it is "range", wave under it or not.
	T.eq(select(2, R.BannerReach({ dist = 800, attackRange = 450, radius = 1200, protectedWave = true })), "range")
	-- No distance: the largest.
	T.eq(select(2, R.BannerReach({ attackRange = 450, radius = 1200, protectedWave = true })), "wave")
	-- The hero rule is the same at the longer reach: a hero by it and no more of us than of them.
	local guarded = { dist = 1183, attackRange = 450, radius = 1200, protectedWave = true, heroesNear = 1, allies = 1 }
	guarded.enemies = 1
	T.eq(select(2, R.BannerHit(guarded)), "heroes")
	guarded.allies = 3
	T.eq(R.BannerHit(guarded), true, "we outnumber them there")
end)

T.test("banner reach: a banner 3 hits from dead pulls a bot within 1600, Keeper at t=4470-4495", function()
	local R = rules()
	-- 12 of 40 pips = 3 hero hits. Keeper (range 600, datafeed hero_id=90) at 4148,5755, the banner at 2620,5728: ~1528.
	local hits = R.BannerHits(12, 40)
	T.eq(hits, 3)
	local keeper =
		{ dist = 1528, attackRange = 600, radius = 1200, hits = hits, heroesNear = 0, allies = 2, enemies = 0 }
	T.eq(R.BannerHit(keeper), true, "pulled from 1528")
	T.eq(select(2, R.BannerReach(keeper)), "pull")
	-- Next to it, the same banner is a "range" hit.
	T.eq(select(2, R.BannerReach({ dist = 500, attackRange = 600, hits = hits })), "range")
	-- With its wave under the banner too, 1528 is within the wave reach (1200 + 600): "wave".
	T.eq(
		select(2, R.BannerReach({ dist = 1528, attackRange = 600, radius = 1200, protectedWave = true, hits = hits })),
		"wave"
	)
	keeper.dist = 1700
	T.eq(select(2, R.BannerHit(keeper)), "far", "beyond 1600")
	-- 4 hits left (16 pips): no pull.
	keeper.dist = 1528
	keeper.hits = R.BannerHits(16, 40)
	T.eq(select(2, R.BannerHit(keeper)), "far", "4 hits: range + 400 = 1000")
	-- The pull keeps the hero rule: 3 hits is not a finish (BANNER_FINISH_HITS = 2) at Keeper's attack speed.
	keeper.hits = hits
	keeper.heroesNear, keeper.allies, keeper.enemies = 1, 1, 1
	keeper.finish = R.BannerFinish(hits, 1.7)
	T.eq(keeper.finish, false)
	T.eq(select(2, R.BannerHit(keeper)), "heroes")
end)

T.test("banner reach: WaveInBanners marks the banner over the bot's creeps", function()
	local Stub = T.stub
	local bot = Stub.reset({ hero = "npc_dota_hero_templar_assassin", time = 4450 })
	local BannerGuard = require(GetScriptDirectory() .. "/lib/systems/banner_guard")
	-- Two banners: the game-138 one at 2620,5728 (radius 1200) and one far away.
	local locs = { { x = 2620, y = 5728, r = 1200 }, { x = -3000, y = -3000, r = 600 } }
	bot._loc = Vector(3829, 5670, 0)
	local underBanner = Stub.newUnit({ name = "npc_dota_creep_goodguys_melee", loc = Vector(3300, 5600, 0) })
	local free = Stub.newUnit({ name = "npc_dota_creep_goodguys_ranged", loc = Vector(4300, 5700, 0) })
	bot.GetNearbyLaneCreeps = function()
		return { free }
	end
	local inWave = BannerGuard.WaveInBanners(bot, locs, "attack-move", Vector(3800, 5600, 0))
	T.eq(inWave[1], nil, "only a free creep near: no banner over the wave")
	inWave = BannerGuard.WaveInBanners(bot, locs, "attack", underBanner)
	T.eq(inWave[1], true, "the attack target stands in banner 1")
	T.eq(inWave[2], nil, "not in banner 2")
	bot.GetNearbyLaneCreeps = function()
		return { free, underBanner }
	end
	inWave = BannerGuard.WaveInBanners(bot, locs, "attack-move", Vector(3800, 5600, 0))
	T.eq(inWave[1], true, "a creep near the bot stands in banner 1")
	-- A hero in the radius is no creep the banner protects.
	local hero = Stub.newUnit({ name = "npc_dota_hero_shadow_demon", loc = Vector(2700, 5700, 0) })
	bot.GetNearbyLaneCreeps = function()
		return {}
	end
	inWave = BannerGuard.WaveInBanners(bot, locs, "attack", hero)
	T.eq(inWave[1], nil, "an enemy hero target does not count")
end)
