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
