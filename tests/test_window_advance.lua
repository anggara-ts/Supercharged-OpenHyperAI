-- bots/lib/systems/push_rules.lua: the window walk to a far or fogged outer tower (#405, game 236).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

T.test(
	"window advance: a far or unseen outer tower is walked to only when the window takes it (#405 game 236)",
	function()
		local R = rules()
		local s = {
			window = true,
			tier = 1,
			dist = 6900,
			seen = false,
			enemiesNear = 0,
			recentlyHit = false,
			creepsOnMe = false,
			hp = 0.6,
			alliesNear = 4,
			hasData = true,
		}
		T.eq(R.WindowAdvanceGate(s), nil, "a fogged T1 7000 away in a window, four of ours, no fight: the gate passes")
		-- Game 236 t=1108: respawnLeft=27, four heroes at our bottom T2, Dire's bottom T1 unseen (StatusHealth 1800).
		s.windowLeft, s.windowDps, s.heroes, s.walk = 27, 90, 4, 24
		s.towerHp, s.towerDps, s.health = 1800, 60, 600
		local act, why, fallSecs = R.WindowAdvance(s)
		T.eq(act, nil, "1800 / 90 + 24 = 44 s, over half of 27 s: no walk")
		T.eq(why, "no-fit", "why=no-fit")
		T.near(fallSecs, 44, 0.01, "the fall time with the walk")
		-- A late window: 70 s left, the T1 3000 away.
		s.windowLeft, s.walk, s.windowDps = 70, 9, 200
		act, why = R.WindowAdvance(s)
		T.eq(act, "walk", "1800 / 200 + 9 = 18 s within half of 70 s: walk")
		T.eq(why, "fits", "why=fits")
		s.tier, s.backdoor = 2, true
		T.eq(select(2, R.WindowAdvance(s)), "no-fit", "a T2's backdoor: 200 x 0.4 - 90 = -10, it never falls")
		s.tier, s.backdoor = 1, false
		s.seen, s.dist = true, 1900
		T.eq(select(2, R.WindowAdvance(s)), "near", "seen within 2000: the push's own steps")
		s.seen = false
		T.eq(select(2, R.WindowAdvance(s)), "fits", "unseen at 1900: the walk goes on until the tower is seen")
		s.tier = 3
		T.eq(R.WindowAdvanceGate(s), "not-outer", "a T3: the high-ground rules")
		s.tier = nil
		T.eq(R.WindowAdvanceGate(s), "not-outer", "not a tower")
		s.tier = 1
		s.enemiesNear = 1
		T.eq(R.WindowAdvanceGate(s), "enemies", "an enemy hero near: the push's hero steps")
		s.enemiesNear, s.recentlyHit = 0, true
		T.eq(R.WindowAdvanceGate(s), "hit", "hit by a hero")
		s.recentlyHit, s.creepsOnMe = false, true
		T.eq(R.WindowAdvanceGate(s), "creeps", "creeps on the bot: the creep step")
		s.creepsOnMe, s.hp = false, 0.35
		T.eq(R.WindowAdvanceGate(s), "low-hp", "under 40% HP")
		s.hp, s.alliesNear = 0.6, 2
		T.eq(R.WindowAdvanceGate(s), "alone", "fewer than three of ours: no lone walk")
		s.alliesNear, s.hasData = 4, false
		T.eq(R.WindowAdvanceGate(s), "no-data", "no tower values to read")
		s.window = false
		T.eq(R.WindowAdvanceGate(s), "no-window", "no window")
	end
)

T.test(
	"window advance: Push.WindowAdvanceThink walks three of ours to a fogged T1 only when the window fits",
	function()
		T.stub.reset({ hero = "npc_dota_hero_lich" })
		T.stub.time = 1800
		local Push = require(GetScriptDirectory() .. "/lib/systems/push")
		local bot = GetBot()
		-- The bot and two allies at our bottom T2 (game 236's spot); the other two and every enemy far away.
		local ourTeam = T.stub.teams[GetTeam()]
		local near = 0
		for _, ally in ipairs(ourTeam) do
			if ally == bot or near < 2 then
				if ally ~= bot then
					near = near + 1
				end
				ally._loc = Vector(-170 + near * 100, -6400, 0)
				ally._maxHp, ally._hp = 2000, 2000
				ally.GetAttackDamage = function()
					return 200
				end
			else
				ally._loc = Vector(-6000, 6000, 0)
			end
		end
		for _, enemy in ipairs(T.stub.teams[GetOpposingTeam()]) do
			enemy._loc = Vector(6000, 6000, 0)
		end
		local tower = T.stub.newUnit({
			name = "npc_dota_badguys_tower1_bot",
			team = GetOpposingTeam(),
			loc = Vector(2830, -6000, 0),
			maxHp = 1800,
			hero = false,
		})
		tower.CanBeSeen = function()
			return false
		end
		-- A building: its location reads in fog (global_overrides.lua's GetLocation).
		tower.IsBuilding = function()
			return true
		end
		local left = 70
		local windowFn, valuesWas = Push.AdvantageWindowOnLane, Push.gameValues
		Push.AdvantageWindowOnLane = function()
			return true, left, tower
		end
		Push.gameValues = {
			Tower = { [1] = { ArmorPhysical = 12, StatusHealth = 1800 } },
			TowerDps = function()
				return 110
			end,
		}
		local moved = nil
		bot.Action_MoveToLocation = function(_, location)
			moved = location
		end
		local ok, err = xpcall(function()
			-- 3 x 200 x 0.58 / 1.7 = 205 dps: 1800 / 205 = 8.8 s plus about 11 s of walk, within half of 70 s.
			T.ok(Push.WindowAdvanceThink(bot, 3), "70 s left: the group walks")
			T.ok(moved ~= nil and moved.x > 1000, "toward the tower")
			T.stub.time = 1806
			left, moved = 27, nil
			T.ok(not Push.WindowAdvanceThink(bot, 3), "27 s left: about 20 s is over half, no walk")
			T.eq(moved, nil, "no order")
			T.stub.time = 1812
			left, Push.gameValues = 70, false
			T.ok(not Push.WindowAdvanceThink(bot, 3), "no game values: no walk (why=no-data)")
		end, debug.traceback)
		Push.AdvantageWindowOnLane, Push.gameValues = windowFn, valuesWas
		T.ok(ok, tostring(err))
		local lines = 0
		for _, line in ipairs(T.stub.printed or {}) do
			if string.find(line, "window-advance", 1, true) then
				lines = lines + 1
			end
		end
		T.ok(lines >= 2, "the window-advance line printed on each change (" .. lines .. ")")
	end
)

T.test(
	"window hold: the hold drops when the push group can't take the window's target (#405, maintainer 2026-12-23)",
	function()
		local R = rules()
		-- Game 236 t=1108: four of ours, Dire's bottom T1 unseen 7000 away, 27 s left.
		local s = {
			tier = 1,
			near = false,
			group = 4,
			hasData = true,
			windowLeft = 27,
			windowDps = 90,
			heroes = 4,
			walk = 24,
			towerHp = 1800,
			towerDps = 60,
			health = 600,
			backdoor = false,
		}
		local dropped, why, fallSecs = R.WindowHoldDrop(s)
		T.ok(dropped, "1800 / 90 + 24 = 44 s, over half of 27 s: the hold drops")
		T.eq(why, "reach", "why=reach")
		T.near(fallSecs, 44, 0.01, "the fall time with the walk")
		s.windowLeft, s.walk, s.windowDps = 70, 9, 200
		dropped, why = R.WindowHoldDrop(s)
		T.ok(not dropped, "1800 / 200 + 9 = 18 s within half of 70 s: the hold stays")
		T.eq(why, "fits", "why=fits")
		-- Two went to defend: two left, under the walk's own three.
		s.group = 2
		dropped, why = R.WindowHoldDrop(s)
		T.ok(dropped, "two left in the group: the hold drops")
		T.eq(why, "headcount", "why=headcount")
		s.near = true
		T.eq(select(2, R.WindowHoldDrop(s)), "near", "at the tower they see: the push's own steps, no drop")
		s.near, s.group = false, 4
		s.tier, s.backdoor = 2, true
		T.eq(select(2, R.WindowHoldDrop(s)), "reach", "a T2's backdoor with no creep: 200 x 0.4 - 90 never takes it")
		s.backdoor = false
		T.eq(select(2, R.WindowHoldDrop(s)), "fits", "a creep of ours at the T2: no backdoor, it fits")
		s.tier = 3
		T.eq(select(2, R.WindowHoldDrop(s)), "not-outer", "a T3: the high-ground rules, no drop")
		s.tier = nil
		T.eq(select(2, R.WindowHoldDrop(s)), "not-outer", "a barracks or the Ancient: no drop")
		s.tier, s.hasData = 1, false
		T.eq(select(2, R.WindowHoldDrop(s)), "no-data", "no tower values: no drop")
		s.hasData, s.windowLeft = true, nil
		T.eq(select(2, R.WindowHoldDrop(s)), "no-left", "no respawn timer (an Aegis window): no drop")
		s.group = 2
		T.eq(select(2, R.WindowHoldDrop(s)), "headcount", "the headcount still counts in an Aegis window")
	end
)

T.test("window hold: a read again on a new target at once, on a new headcount once it settled", function()
	local R = rules()
	T.eq(R.WindowHoldReread(nil, 4, "tower1", 100), true, "the window's first read")
	local h = { group = 4, target = "tower1" }
	T.eq(R.WindowHoldReread(h, 4, "tower1", 100), false, "nothing changed: no read")
	T.eq(R.WindowHoldReread(h, 4, "tower2", 100), true, "a new target: read at once")
	local reread, since = R.WindowHoldReread(h, 3, "tower1", 100)
	T.eq(reread, false, "a new headcount: wait for it to settle")
	T.eq(since, 100, "pending since now")
	h.pending, h.pendingSince = 3, since
	T.eq(R.WindowHoldReread(h, 3, "tower1", 101), false, "1 s later: still settling")
	T.eq(R.WindowHoldReread(h, 3, "tower1", 101.5), true, "1.5 s later: read again")
	reread, since = R.WindowHoldReread(h, 2, "tower1", 101)
	T.ok(not reread and since == 101, "the headcount moved again: the wait starts again")
	reread, since = R.WindowHoldReread(h, 4, "tower1", 101)
	T.ok(not reread and since == nil, "back to the read headcount: nothing pending")
	-- A dropped hold is read again every 3 s (a wave reaches the T2, the window's timer moves); a standing one is not.
	h.readAt, h.dropped, h.pending, h.pendingSince = 100, true, nil, nil
	T.eq(R.WindowHoldReread(h, 4, "tower1", 102), false, "dropped 2 s ago: no read yet")
	T.eq(R.WindowHoldReread(h, 4, "tower1", 103), true, "dropped 3 s ago: read again")
	h.dropped = false
	T.eq(R.WindowHoldReread(h, 4, "tower1", 160), false, "a standing hold: no timed read")
end)

T.test("window hold: Push.WindowHoldTick drops the hold when two of four go to defend, and holds again", function()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	T.stub.time = 1800
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local bot = GetBot()
	local ourTeam = T.stub.teams[GetTeam()]
	local modes = {}
	for i, ally in ipairs(ourTeam) do
		ally._loc = Vector(-170 + i * 100, -6400, 0)
		ally._maxHp, ally._hp = 2000, 2000
		ally.GetAttackDamage = function()
			return 200
		end
		ally.GetActiveMode = function()
			return modes[i] or BOT_MODE_NONE
		end
	end
	-- Four alive (one dead), all at our bottom T2.
	ourTeam[5]._alive = false
	local tower = T.stub.newUnit({
		name = "npc_dota_badguys_tower1_bot",
		team = GetOpposingTeam(),
		loc = Vector(2830, -6000, 0),
		maxHp = 1800,
		hero = false,
	})
	tower.CanBeSeen = function()
		return false
	end
	tower.IsBuilding = function()
		return true
	end
	local standingWas, valuesWas = Push.IsBuildingStanding, Push.gameValues
	Push.IsBuildingStanding = function(unit)
		return unit == tower
	end
	Push.gameValues = {
		Tower = { [1] = { ArmorPhysical = 12, StatusHealth = 1800 } },
		TowerDps = function()
			return 110
		end,
	}
	local adv = { desire = 0.9, lane = 3, laneTarget = tower, minLeft = 70 }
	local ok, err = xpcall(function()
		T.ok(not Push.WindowHoldTick(bot, adv), "four of ours, 70 s left: the hold stays")
		T.eq(adv.hold.group, 4, "the group read four")
		-- Two go to defend (slots 2 and 3): the new headcount waits 1.5 s, then the read drops the hold.
		modes[2], modes[3] = BOT_MODE_DEFEND_TOWER_TOP, BOT_MODE_DEFEND_TOWER_MID
		T.stub.time = 1801
		T.ok(not Push.WindowHoldTick(bot, adv), "the new headcount is settling")
		T.stub.time = 1803
		T.ok(Push.WindowHoldTick(bot, adv), "two left: the hold drops")
		T.eq(adv.holdDropped, true, "the window's readers see it dropped")
		T.stub.time = 1803.2
		T.ok(Push.WindowHoldTick(bot, adv), "within 0.5 s: the last read stands")
		T.stub.time = 1806.5
		T.ok(Push.WindowHoldTick(bot, adv), "3 s later the dropped hold is read again, still two: still dropped")
		T.eq(adv.hold.readAt, 1806.5, "the timed read ran")
		-- The defenders come back: four again, the hold comes back.
		modes[2], modes[3] = nil, nil
		T.stub.time = 1807
		Push.WindowHoldTick(bot, adv)
		T.stub.time = 1808.6
		T.ok(not Push.WindowHoldTick(bot, adv), "four again: the hold is back")
		T.eq(adv.holdDropped, nil, "not dropped")
	end, debug.traceback)
	Push.IsBuildingStanding, Push.gameValues = standingWas, valuesWas
	T.ok(ok, tostring(err))
	local drops, holds = 0, 0
	for _, line in ipairs(T.stub.printed or {}) do
		if string.find(line, "window-drop why=headcount group=2 need=3", 1, true) then
			drops = drops + 1
		elseif string.find(line, "window-hold why=fits", 1, true) then
			holds = holds + 1
		end
	end
	T.eq(drops, 1, "one window-drop why=headcount line")
	T.ok(holds >= 2, "a window-hold line on the first read and on the re-hold (" .. holds .. ")")
end)
