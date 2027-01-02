-- bots/lib/systems/push_rules.lua / push.lua: a gather act whose wave an enemy Roshan's Banner protects hits the banner
-- first and never picks a protected creep (PushRules.GatherAct banner, PushRules.GatherBannerReach, Push.GatherAct;
-- #12, live game on build 64496b0 t=4447-4497: Radiant planted a banner by Dire's top T3 at t=4422, radius 1200, 40
-- health in pips; Dire hit or waited on the creeps it protected and the banner stood at 12 health for 44s).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_huskar" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function pair(act, why)
	return tostring(act) .. "/" .. tostring(why)
end

T.test("gather act with a banner: the t=4451-4454 picks hit the banner (live game 64496b0)", function()
	local R = rules()
	-- t=4452 Huskar: ten Radiant creeps on him, all protected (no target): was `act=wait why=no-target`.
	local s = {
		heroesNear = 0,
		creepsOnMe = 10,
		underTower = false,
		hp = 0.55,
		toDie = 35.0,
		noTarget = true,
		banner = true,
		bannerOwnBase = true,
	}
	T.eq(pair(R.GatherAct(s)), "banner/protected", "t=4452 Huskar: the banner, not a step out")
	-- t=4453 Huskar: the wait's 2s hold (waited=1.0): was `act=wait why=hold`.
	s.noTarget, s.waitAge, s.toDie, s.hp = false, 1.0, 40.9, 0.59
	T.eq(pair(R.GatherAct(s)), "banner/protected", "t=4453 Huskar: no hold while the banner protects the wave")
	-- t=4454 Huskar: eight creeps on him, own base: was `act=creeps why=own-base target=creep_goodguys_ranged`.
	s = { heroesNear = 0, creepsOnMe = 8, hp = 0.54, toDie = 44.1, ownBase = true, banner = true, bannerOwnBase = true }
	T.eq(pair(R.GatherAct(s)), "banner/protected", "t=4454 Huskar: the banner before the own-base creeps")
	-- t=4451 Templar Assassin at full HP: was `act=creeps why=own-base target=creep_goodguys_melee`.
	s = { heroesNear = 0, creepsOnMe = 1, hp = 0.94, toDie = 99, ownBase = true, banner = true, bannerOwnBase = true }
	T.eq(pair(R.GatherAct(s)), "banner/protected", "t=4451 Templar Assassin: the banner")
	-- The latch on a creep (no creep on the bot): the banner too.
	s = { heroesNear = 0, creepsOnMe = 0, hp = 0.88, toDie = 99, latched = true, banner = true, bannerOwnBase = true }
	T.eq(pair(R.GatherAct(s)), "banner/protected", "a latched bot: the banner")
end)

T.test("gather act with a banner: the hero, death and away-from-base rules still come first", function()
	local R = rules()
	-- An enemy hero within 1000: the push's hero rules.
	local s = { heroesNear = 1, creepsOnMe = 8, hp = 0.9, toDie = 40, banner = true, bannerOwnBase = true }
	T.eq(pair(R.GatherAct(s)), "nil/heroes", "a hero near: the push's hero rules")
	-- At our base, hurt but the creeps need more than GATHER_OWN_BASE_MIN_SECONDS: any hero hit takes the same pips.
	s = { heroesNear = 0, creepsOnMe = 6, hp = 0.2, toDie = 8, banner = true, bannerOwnBase = true }
	T.eq(pair(R.GatherAct(s)), "banner/protected", "our base, HP 0.2: the banner")
	-- The creeps kill it within GATHER_OWN_BASE_MIN_SECONDS: it steps out as before.
	s.toDie = R.GATHER_OWN_BASE_MIN_SECONDS - 0.5
	T.eq(pair(R.GatherAct(s)), "wait/low", "dies to the wave: steps out")
	-- Away from our base: the hurt floor and an enemy tower over the bot still step it out.
	s = { heroesNear = 0, creepsOnMe = 6, hp = 0.2, toDie = 8, banner = true, bannerOwnBase = false }
	T.eq(pair(R.GatherAct(s)), "wait/low", "away from our base, HP 0.2: the hurt wait")
	s = { heroesNear = 0, creepsOnMe = 2, hp = 0.9, toDie = 40, underTower = true, banner = true }
	T.eq(pair(R.GatherAct(s)), "wait/tower", "away from our base, under an enemy tower: steps out")
	s = { heroesNear = 0, creepsOnMe = 2, hp = 0.9, toDie = 40, banner = true }
	T.eq(pair(R.GatherAct(s)), "banner/protected", "away from our base, healthy: the banner")
	-- An enemy hero 1000-1600 from the bot or at the banner: the banner is left to the fight rules. Hurt at our base,
	-- that is the hurt wait (the own-base hit has the same 1600 read, so ownBase is false here too).
	s = { heroesNear = 0, bannerHeroes = 1, creepsOnMe = 6, hp = 0.2, toDie = 8, banner = true, bannerOwnBase = false }
	T.eq(pair(R.GatherAct(s)), "wait/low", "a hero at 1000-1600, HP 0.2: no walk to the banner")
	s = { heroesNear = 0, bannerHeroes = 1, creepsOnMe = 2, hp = 0.9, toDie = 40, banner = true }
	T.eq(pair(R.GatherAct(s)), "creeps/hit", "a hero at the banner, healthy: the old creep answer")
	-- A base window on their T4 / Ancient: a banner away from our base is left; one at our base is still hit.
	s = { heroesNear = 0, creepsOnMe = 2, hp = 0.9, toDie = 40, banner = true, window = true }
	T.eq(pair(R.GatherAct(s)), "creeps/hit", "a base window: the far banner is left (the window skip runs after)")
	s.bannerOwnBase = true
	T.eq(pair(R.GatherAct(s)), "banner/protected", "a base window, the banner at our base: hit")
	-- No banner: the game-38657b6 own-base answer is unchanged.
	s = { heroesNear = 0, creepsOnMe = 8, hp = 0.54, toDie = 44.1, ownBase = true }
	T.eq(pair(R.GatherAct(s)), "creeps/own-base", "no banner: the own-base hit as before")
end)

T.test("banner reach: within its radius or 1600 of the bot", function()
	local R = rules()
	-- t=4447 Bex 388 and t=4450 Templar Assassin 1183 from the level-3 banner (radius 1200).
	T.ok(R.GatherBannerReach(388, 1200), "Bex at 388")
	T.ok(R.GatherBannerReach(1183, 1200), "Templar Assassin at 1183 (defend's reach ended it `why=far`)")
	T.ok(R.GatherBannerReach(R.GATHER_BANNER_REACH, 600), "a small banner at the 1600 edge")
	T.ok(not R.GatherBannerReach(R.GATHER_BANNER_REACH + 1, 1200), "past 1600")
	T.ok(not R.GatherBannerReach(nil, 1200), "no distance")
end)

T.test("Push.GatherAct: a protected creep on the bot -> it attacks the banner, not the creep (stub)", function()
	T.stub.reset({ hero = "npc_dota_hero_huskar" })
	T.stub.time = 2000
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	local here = bot:GetLocation()
	local creep = T.stub.newUnit({
		name = "npc_dota_creep_badguys_ranged",
		team = TEAM_DIRE,
		loc = Vector(here.x + 300, here.y, 0),
		hero = false,
	})
	creep.GetAttackTarget = function()
		return bot
	end
	local banner = T.stub.newUnit({
		name = "npc_dota_unit_roshans_banner",
		team = TEAM_DIRE,
		loc = Vector(here.x + 500, here.y, 0),
		hero = false,
		maxHp = 40,
		hp = 12,
	})
	bot.GetNearbyLaneCreeps = function(_, _, enemy)
		return enemy and { creep } or {}
	end
	-- BannerGuard (PR #401) stands in: one banner with radius 1200, the creep inside it.
	local banners, protected = Push.GatherBanners, Push.GatherCreepProtected
	Push.GatherBanners = function()
		return { banner }, { { x = here.x + 500, y = here.y, r = 1200 } }
	end
	Push.GatherCreepProtected = function(unit, locs)
		return #(locs or {}) > 0 and unit == creep
	end
	local attacked = nil
	bot.Action_AttackUnit = function(_, unit)
		attacked = unit
	end
	local ok, acted = pcall(Push.GatherAct, bot, "front", nil, nil)
	Push.GatherBanners, Push.GatherCreepProtected = banners, protected
	T.ok(ok, tostring(acted))
	T.ok(acted == true, "the act gave an order")
	T.ok(attacked == banner, "attacked the banner, not " .. tostring(attacked))
	T.ok(Push.GatherCreepLatched(bot), "the banner hit keeps PushThink asking the gather act")
	local line = nil
	for _, printed in ipairs(T.stub.printed) do
		if string.find(printed, "gather-act act=banner why=protected", 1, true) then
			line = printed
		end
	end
	T.ok(line ~= nil, "the gather-act banner line printed")
	T.ok(string.find(line or "", "protected=1 inBanner=0", 1, true) ~= nil, "its fields: " .. tostring(line))
end)

T.test("Push.GatherAct: without BannerGuard nothing is protected (stub)", function()
	T.stub.reset({ hero = "npc_dota_hero_huskar" })
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local banners, locs = Push.GatherBanners(GetBot())
	T.eq(type(banners), "table", "a banner list")
	T.eq(type(locs), "table", "a spot list")
	T.ok(not Push.GatherCreepProtected(GetBot(), {}), "no spots: not protected")
end)
