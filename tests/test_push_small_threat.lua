-- bots/lib/systems/push_rules.lua / push.lua: one enemy hero on our high ground does not end a long dead3 window
-- (PushRules.SmallBaseThreat, PushRules.SmallThreatSend, Push.SmallThreatRead; #12, game 138 74:02, build 64496b0).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_huskar" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

T.test("small base threat: game 138 t=4443 keeps the dead3 window", function()
	local R = rules()
	-- t=4443: `dire advantage-end why=base-threat dead=3 deadLong=3 respawnLeft=96 alive=5/2 baseHeroes=1` one second
	-- after `advantage-start why=dead3`, with one Radiant hero on Dire's top high ground (`hg=1`, `heroes=0` at the
	-- Ancient) and a 22-creep wave at that rim.
	local s = { heroes = 1, atAncient = 0, dead = 3, minLeft = 96 }
	local keep, why = R.SmallBaseThreat(s)
	T.ok(keep, "one hero on the high ground, 3 dead for 96s: kept")
	T.eq(why, "small-threat", "why")
	-- The window then reads no base threat, so the dead3 window stays at 0.9.
	local desire, advWhy = R.Advantage({
		alliesAlive = 5,
		enemiesAlive = 2,
		dead = 3,
		deadLong = 3,
		baseThreat = false,
		now = 4443,
		enemyHeroes = 5,
	})
	T.eq(desire, 0.9, "dead3 desire")
	T.eq(advWhy, "dead3", "dead3 why")
	-- Illusions only (onHG counted one, no real hero): still a small threat.
	T.ok((R.SmallBaseThreat({ heroes = 0, atAncient = 0, dead = 3, minLeft = 96 })), "no real hero: kept")
end)

T.test("small base threat: the old base-threat end where it still applies", function()
	local R = rules()
	local function why(s)
		local keep, reason = R.SmallBaseThreat(s)
		return tostring(keep) .. "/" .. reason
	end
	-- t=4444: `push-held ... dead=2 ... why=heroes=1,hg=3` (the Aegis Necrophos was back): 2+ heroes.
	T.eq(why({ heroes = 2, atAncient = 0, dead = 3, minLeft = 96 }), "false/heroes", "two heroes on our high ground")
	T.eq(why({ heroes = 1, atAncient = 0, dead = 2, minLeft = 96 }), "false/dead", "only two of theirs dead")
	-- t=4506: the next window started with respawnLeft=33.
	T.eq(why({ heroes = 1, atAncient = 0, dead = 3, minLeft = 33 }), "false/respawn", "first respawn in 33s")
	T.eq(why({ heroes = 1, atAncient = 0, dead = 3, minLeft = 40 }), "false/respawn", "40s is not over 40")
	T.eq(why({ heroes = 1, atAncient = 0, dead = 3, minLeft = nil }), "false/respawn", "no respawn read")
	T.eq(why({ heroes = 1, atAncient = 1, dead = 4, minLeft = 96 }), "false/at-ancient", "the hero at our Ancient")
	T.eq(why(nil), "false/heroes", "no input")
end)

T.test("small base threat: who answers it", function()
	local R = rules()
	-- Game 138 t=4443 (distances to the Radiant hero at Dire's top rim, from the [SHy-DEFEND] dist= fields): Dazzle
	-- 1214, Templar Assassin 2120, Bex 2339, Huskar 2638, Keeper 813.
	local cands = {
		{ id = 15, dist = 2339 }, -- bex
		{ id = 16, dist = 2120 }, -- templar_assassin
		{ id = 17, dist = 2638 }, -- huskar
		{ id = 18, dist = 1214 }, -- dazzle
		{ id = 19, dist = 813 }, -- keeper_of_the_light
	}
	local id, pick = R.SmallThreatSend(cands, nil)
	T.eq(id, 19, "Keeper, the nearest, already there")
	T.eq(pick, "there", "pick")
	-- A defender already there goes first, even when another hero there is nearer.
	cands[4].defending = true
	id, pick = R.SmallThreatSend(cands, nil)
	T.eq(id, 18, "Dazzle in a defend mode at 1214")
	T.eq(pick, "there", "pick")
	-- The one sent stays sent while alive (no flip when someone walks nearer).
	id, pick = R.SmallThreatSend(cands, 16)
	T.eq(id, 16, "Templar Assassin kept")
	T.eq(pick, "kept", "pick")
	-- Sent but dead (not in the list): a new pick.
	id = R.SmallThreatSend({ { id = 15, dist = 2339 }, { id = 17, dist = 2638 } }, 16)
	T.eq(id, 15, "Bex, the nearest when nobody is there")
	T.eq(select(2, R.SmallThreatSend({ { id = 15, dist = 2339 } }, nil)), "nearest", "nobody within 1600")
	T.eq(R.SmallThreatSend({}, nil), nil, "nobody alive")
end)

T.test("Push.SmallThreatRead: one hero at our T3 -> kept, the hero there is sent, the line prints (stub)", function()
	T.stub.reset({})
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
	local team = GetTeam()
	-- Our top T3 (attackable: its T2 is down) and one enemy hero 200 from it, 4000+ from our Ancient.
	local tower = T.stub.newUnit({
		name = "npc_dota_goodguys_tower3_top",
		team = team,
		loc = Vector(-6200, -900, 0),
		hero = false,
	})
	tower.IsBuilding = function()
		return true
	end
	T.stub.towers[team][Dota.Tower.Top3] = tower
	local enemy = GetUnitList(UNIT_LIST_ENEMY_HEROES)[1]
	enemy._loc = Vector(-6200, -700, 0)
	-- Slot 3 stands 700 from the enemy; the others stay ~4400 away.
	local nearAlly = GetTeamMember(3)
	nearAlly._loc = Vector(-6200, -1400, 0)
	local advantage = {}
	local ok, small = pcall(Push.SmallThreatRead, advantage, 3, 96, 4443)
	T.ok(ok, tostring(small))
	T.ok(small ~= nil and advantage.small == small, "kept")
	T.eq(small and small.heroes, 1, "one hero counted")
	T.eq(small and small.sent, nearAlly:GetPlayerID(), "the ally there is sent")
	T.eq(small and small.pick, "there", "pick")
	Push.SmallThreatLog(small, 1, 3, 96, 4443)
	local line = nil
	for _, printed in ipairs(T.stub.printed) do
		if string.find(printed, "advantage-keep why=small-threat", 1, true) then
			line = printed
		end
	end
	T.ok(line ~= nil, "the advantage-keep line printed")
	T.ok(string.find(line or "", "heroes=1 atAncient=0 dead=3 respawnLeft=96", 1, true) ~= nil, tostring(line))
	-- A second enemy hero at the same T3: the old end (nothing kept).
	local second = GetUnitList(UNIT_LIST_ENEMY_HEROES)[2]
	second._loc = Vector(-6100, -800, 0)
	small = Push.SmallThreatRead(advantage, 3, 96, 4444)
	T.eq(small, nil, "two heroes: not kept")
	T.eq(advantage.small, nil, "the answer is cleared")
end)

T.test("creeps at our rim do not block a long dead3 window from starting (game 138 t=4447-4506)", function()
	local R = rules()
	-- t=4447: Visage died, `push-held ... dead=3 (visage,techies,shadow_demon)`, the first respawn ~92s away, our Ancient
	-- at 1.00 (`anc=1.00`) and 15-23 Radiant creeps at Dire's top rim (`hgcreeps=`); no window until t=4506.
	T.ok(R.LongDead(3, 92), "3 dead for 92s: a long dead window")
	T.eq(R.BaseCreepsEnd({ running = false, longDead = R.LongDead(3, 92), ancientHp = 1.0 }), false, "start kept")
	-- t=4506: respawnLeft=33, not long any more: the creeps block a start again.
	T.ok(not R.LongDead(3, 33), "33s left: not long")
	T.eq(R.BaseCreepsEnd({ running = false, longDead = R.LongDead(3, 33), ancientHp = 1.0 }), true, "start blocked")
	T.ok(not R.LongDead(2, 92), "two dead: not long")
	T.ok(not R.LongDead(3, nil), "no respawn read")
	-- Our Ancient hit: the creeps count whatever the window.
	T.eq(R.BaseCreepsEnd({ running = false, longDead = true, ancientHp = 0.85 }), true, "Ancient under 0.9")
	-- The game 104 rules are unchanged.
	T.eq(R.BaseCreepsEnd({ running = true, ancientHp = 1.0 }), false, "running window kept")
	T.eq(R.BaseCreepsEnd({ running = false, ancientHp = 1.0 }), true, "no window, not long: blocked")
end)
