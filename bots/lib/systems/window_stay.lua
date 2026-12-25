-- The dead-enemy window for one bot (#324): reads the game and asks bots/lib/systems/window_rules.lua.
--   WindowStay.ForBot(bot): "stay" / "step-out" / "home" / nil (WindowRules.Stay). Read by mode_retreat_generic.lua
--     (no retreat while "stay"), the retreat TPs in ability_item_usage_generic.lua (no TP home while "stay" or
--     "step-out") and the push's own-HP cap in push.lua (lifted while "stay"). Worked out once per frame per bot.
--     Line: [SHy-RETREAT] window-stay act= why= hp= dead= deadLong= respawnIn= alive= allies= allyDist= seen= (on a
--     change, else every 5s while in the window). allies: allied heroes within WindowRules.ALLY_NEAR, not on a TP.
--   WindowStay.OpenedLane(was, counts): the lane the team opened (WindowRules.OpenedLane), for the window's lane in
--     push.lua; WindowStay.GatherOpenedLane(was, counts, window) for the high-ground gather lane
--     (WindowRules.GatherOpenedLane: the window's lane first).
local WindowStay = {}
local WindowRules = require(GetScriptDirectory() .. "/lib/systems/window_rules")
local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")

local function AliveCount(team)
	local alive = 0
	for _, pid in pairs(GetTeamPlayers(team) or {}) do
		if IsHeroAlive(pid) then
			alive = alive + 1
		end
	end
	return alive
end

local function EnemiesNear(bot)
	local count = 0
	for _, enemy in pairs(bot:GetNearbyHeroes(1600, true, BOT_MODE_NONE) or {}) do
		if enemy ~= nil and not enemy:IsNull() and enemy:IsAlive() and not enemy:IsIllusion() then
			count = count + 1
		end
	end
	return count
end

-- The nearest allied hero to the bot that is not leaving on a TP (math.huge: none) and how many are within
-- WindowRules.ALLY_NEAR (#324, game 136 t=3858: Templar Assassin TP'd home and left Bex alone in their base).
local function AlliesNear(bot)
	local count, nearest = 0, math.huge
	for i = 1, #(GetTeamPlayers(GetTeam()) or {}) do
		local ally = GetTeamMember(i)
		if
			ally ~= nil
			and ally ~= bot
			and not ally:IsNull()
			and ally:IsAlive()
			and not ally:HasModifier("modifier_teleporting")
		then
			local dist = GetUnitToUnitDistance(bot, ally)
			nearest = math.min(nearest, dist)
			if dist <= WindowRules.ALLY_NEAR then
				count = count + 1
			end
		end
	end
	return count, nearest
end

function WindowStay.ForBot(bot)
	if bot == nil or not bot:IsAlive() then
		return nil
	end
	local now = GameTime()
	if bot._windowStayFrame == now then
		return bot._windowStayAct
	end
	bot._windowStayFrame = now
	local dead, deadLong, respawnIn = KillWindow.DeadCounts()
	if (dead or 0) < WindowRules.DEAD and bot._windowStayAct == nil then
		-- No window (most of the game): nothing else to read.
		return nil
	end
	local hp = bot:GetHealth() / math.max(1, bot:GetMaxHealth())
	local s = {
		dead = dead,
		deadLong = deadLong,
		respawnIn = respawnIn,
		alliesAlive = AliveCount(GetTeam()),
		enemiesAlive = AliveCount(GetOpposingTeam()),
		hp = hp,
		channeling = bot:IsChanneling() or bot:HasModifier("modifier_teleporting"),
		fountainDist = bot:DistanceFromFountain(),
		towerFire = bot:WasRecentlyDamagedByTower(1.5),
		creepFire = bot:WasRecentlyDamagedByCreep(1.5),
		stuck = bot:IsRooted() or bot:IsStunned() or bot:IsHexed(),
		-- The HP latch (home until HOME_KEEP_HP) is for "low" and "stuck" only: an ally a step past ALLY_NEAR for one
		-- frame must not send a 20-40% hero all the way home (ALLY_BACK covers "alone").
		wasHome = bot._windowStayAct == "home" and bot._windowStayWhy ~= "alone" and bot._windowStayWhy ~= "seen",
		wasAlone = bot._windowStayAct == "home" and bot._windowStayWhy == "alone",
	}
	-- Asked only when the rest could apply (a frame's nearby list is not free).
	if not s.channeling and WindowRules.Open(s) then
		s.enemiesNear = EnemiesNear(bot)
		local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
		s.enemyFountainDist = GetUnitToLocationDistance(bot, Fu.GetEnemyFountain())
		s.alliesNear, s.allyDist = AlliesNear(bot)
		s.enemiesClose = #Fu.GetEnemiesNearLoc(bot:GetLocation(), WindowRules.ENEMY_CLOSE)
		s.enemiesSeen = #Fu.GetEnemiesNearLoc(bot:GetLocation(), WindowRules.ENEMY_SEEN)
	end
	local act, why = WindowRules.Stay(s)
	if why == "channel" then
		-- A TP in progress keeps what it was going to do (the hero was sent home before it started).
		act = bot._windowStayAct
	end
	local was = bot._windowStayAct
	bot._windowStayAct = act
	if why ~= "channel" then
		bot._windowStayWhy = why
	end
	local logNow = act ~= was or act ~= nil and DotaTime() >= (bot._windowStayLogAt or -999)
	if logNow and (act ~= nil or was ~= nil) then
		bot._windowStayLogAt = DotaTime() + 5
		pcall(
			print,
			string.format(
				"[SHy-RETREAT] t=%.0f %s window-stay act=%s why=%s was=%s hp=%.2f dead=%d deadLong=%d respawnIn=%s alive=%d/%d allies=%s allyDist=%s seen=%s tower=%s creeps=%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(act or "none"),
				tostring(why),
				tostring(was or "none"),
				hp,
				dead or 0,
				deadLong or 0,
				respawnIn ~= nil and string.format("%.0f", respawnIn) or "-",
				s.alliesAlive,
				s.enemiesAlive,
				s.alliesNear ~= nil and tostring(s.alliesNear) or "-",
				(s.allyDist == nil or s.allyDist == math.huge) and "-" or string.format("%.0f", s.allyDist),
				s.enemiesSeen ~= nil and tostring(s.enemiesSeen) or "-",
				tostring(s.towerFire),
				tostring(s.creepFire)
			)
		)
	end
	return act
end

local LANE_T3 = { TOWER_TOP_3, TOWER_MID_3, TOWER_BOT_3 }
local LANE_RAX = {
	{ BARRACKS_TOP_MELEE, BARRACKS_TOP_RANGED },
	{ BARRACKS_MID_MELEE, BARRACKS_MID_RANGED },
	{ BARRACKS_BOT_MELEE, BARRACKS_BOT_RANGED },
}

-- The lanes as WindowRules.OpenedLane reads them (counts: our heroes per lane, optional).
function WindowStay.LaneInfo(counts)
	local enemyTeam = GetOpposingTeam()
	local lanes = {}
	for lane = 1, 3 do
		local t3 = GetTower(enemyTeam, LANE_T3[lane])
		local info = {
			t3Down = t3 == nil or not t3:IsAlive(),
			raxStanding = 0,
			raxHit = false,
			raxHp = 1,
			allies = counts ~= nil and counts[lane] or 0,
		}
		for _, raxId in ipairs(LANE_RAX[lane]) do
			local rax = GetBarracks(enemyTeam, raxId)
			if rax ~= nil and not rax:IsNull() and rax:IsAlive() then
				info.raxStanding = info.raxStanding + 1
				local share = rax:GetHealth() / math.max(1, rax:GetMaxHealth())
				info.raxHp = math.min(info.raxHp, share)
				if share < 0.99 then
					info.raxHit = true
				end
			else
				-- One of the two fell: the lane was hit.
				info.raxHit = true
			end
		end
		lanes[lane] = info
	end
	return lanes
end

-- The lane the team opened (T3 down, a barracks of it standing and hit), or nil. was: the lane picked before (kept
-- while open). counts: our heroes per lane (optional, PushRules.HgGatherLane's count).
function WindowStay.OpenedLane(was, counts)
	return WindowRules.OpenedLane({ lanes = WindowStay.LaneInfo(counts), was = was })
end

-- The high-ground gather's lane in a window (WindowRules.GatherOpenedLane): lane, why, or nil. was: the gather's last
-- pick; counts: our heroes per lane; window: the window's lane (nil: none).
function WindowStay.GatherOpenedLane(was, counts, window)
	return WindowRules.GatherOpenedLane({ lanes = WindowStay.LaneInfo(counts), was = was, window = window })
end

return WindowStay
