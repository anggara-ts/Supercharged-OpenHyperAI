-- TP cover (#228): a support teleports to the tower nearest a core of ours that one or two enemy heroes chase near
-- our tower, landing at the TP point nearest where the core runs to. The rules are in tp_cover_rules.lua
-- (tests/test_tp_cover_rules.lua); this file reads the game. Hooked into the TP Scroll decision by a wrapper in
-- ability_item_usage_generic.lua, inside the hold / charge / no-TP wrappers, so those still apply.
--
-- Maintainer (after game 177): "helper can TP to other lane if to cover ally core if enemy chase near our tower. TP to
-- nearest point to the running ally."
--
-- Logs:
--   [SHy-TP] t= <hero> tp-cover ally= enemies= allyHp= ttd= land=x,y landToAlly= dist=   the decision (5 s throttle)
--   [SHy-TP] t= <hero> tp-cover-skip why= ally= ...   a gate blocked while a core of ours was engaged (8 s throttle)
--   [SHy-TP] t= <hero> tp-cover-result ally= tp=done alive=yes|no enemyDied=yes|no after= helperToAlly=
--     RESULT_AFTER s after the helper arrives at the landing; tp=cancelled when it is not there ARRIVE_WAIT s after
--     the cast. M.Tick runs every think (ItemUsageThink), not only with the throttled TP rule.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/tp_cover_rules")

local M = {}

-- Per team and ally player: HP samples, the time a chase was first seen, the helper's claim.
local samples = {}
local chaseSeen = {}
local claims = {}

local function TeamKey(id)
	return tostring(GetTeam()) .. ":" .. tostring(id)
end
local function HeroName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end
local function Log(fmt, ...)
	pcall(print, string.format(fmt, ...))
end
local function Dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

-- The allied tower nearest a location (alive), or nil.
local function NearestTower(location)
	local best, bestDist = nil, math.huge
	for towerId = 0, 10 do
		local tower = GetTower(GetTeam(), towerId)
		if tower ~= nil and tower:IsAlive() then
			local d = GetUnitToLocationDistance(tower, location)
			if d < bestDist then
				best, bestDist = tower, d
			end
		end
	end
	return best, bestDist
end

-- Enemy heroes within ENGAGE_RADIUS of the ally that attack or target it.
local function Attackers(ally)
	local n = 0
	for _, enemy in ipairs(Fu.GetEnemiesNearLoc(ally:GetLocation(), Rules.ENGAGE_RADIUS)) do
		if Fu.IsValidHero(enemy) then
			local okTarget, target = pcall(enemy.GetAttackTarget, enemy)
			if okTarget and target == ally then
				n = n + 1
			else
				local okAim, aim = pcall(enemy.GetTarget, enemy)
				if okAim and aim == ally then
					n = n + 1
				end
			end
		end
	end
	return n
end

local function ChannelTime(item)
	local ok, channel = pcall(item.GetChannelTime, item)
	if ok and type(channel) == "number" and channel > 0 then
		return channel
	end
	return Rules.TP_CHANNEL
end

local function SkipLog(bot, now, why, ally, extra)
	if now < (bot._tpCoverSkipAt or -999) then
		return
	end
	bot._tpCoverSkipAt = now + 8
	Log("[SHy-TP] t=%.0f %s tp-cover-skip why=%s ally=%s%s", now, HeroName(bot), why, HeroName(ally), extra or "")
end

-- The result line for this bot's last cover, once its time has come (every think, from ItemUsageThink).
function M.Tick(bot)
	local cover = bot._tpCover
	if cover == nil then
		return
	end
	local now = DotaTime()
	local step = Rules.ResultStep(cover, now, GetUnitToLocationDistance(bot, cover.landing))
	if step == "arrived" then
		cover.arrivedAt = now
		return
	end
	if step == "cancelled" then
		bot._tpCover = nil
		Log(
			"[SHy-TP] t=%.0f %s tp-cover-result ally=%s tp=cancelled after=%.0f helperToLanding=%d",
			now,
			HeroName(bot),
			cover.name,
			now - cover.castAt,
			math.floor(GetUnitToLocationDistance(bot, cover.landing))
		)
		return
	end
	if step ~= "result" then
		return
	end
	bot._tpCover = nil
	local alive = Fu.IsValidHero(cover.ally) and cover.ally:IsAlive()
	local enemyDied = false
	for _, enemy in ipairs(cover.enemies) do
		local ok, isAlive = pcall(enemy.IsAlive, enemy)
		if ok and isAlive == false then
			enemyDied = true
		end
	end
	local helperToAlly = alive and GetUnitToUnitDistance(bot, cover.ally) or -1
	Log(
		"[SHy-TP] t=%.0f %s tp-cover-result ally=%s tp=done alive=%s enemyDied=%s after=%.0f helperToAlly=%d",
		now,
		HeroName(bot),
		cover.name,
		alive and "yes" or "no",
		enemyDied and "yes" or "no",
		now - cover.arrivedAt,
		math.floor(helperToAlly)
	)
end

-- Its lane partner is threatened (Rules.PartnerThreatened): any ally of ours within PARTNER_RADIUS of the helper.
local function PartnerThreatened(bot)
	for _, mate in ipairs(Fu.GetAlliesNearLoc(bot:GetLocation(), Rules.PARTNER_RADIUS)) do
		if mate ~= bot and Fu.IsValidHero(mate) and mate:IsAlive() then
			if
				Rules.PartnerThreatened({
					hit = mate:WasRecentlyDamagedByAnyHero(2),
					hp = Fu.GetHP(mate),
					enemyNear = #Fu.GetEnemiesNearLoc(mate:GetLocation(), Rules.PARTNER_ENEMY_RADIUS) >= 1,
				})
			then
				return true
			end
		end
	end
	return false
end

-- The TP point for a cover, and the cast reason, or nil.
function M.Consider(bot, item)
	if item == nil or not item:IsFullyCastable() then
		return nil
	end
	if bot:HasModifier("modifier_teleporting") or bot:IsRooted() or bot._tpCover ~= nil then
		return nil
	end
	local now = DotaTime()
	local laning = Fu.IsInLaningPhase()
	local pos = Fu.GetPosition(bot)
	if not Rules.HelperPosOk(pos, laning) then
		return nil
	end
	local channel = ChannelTime(item)
	for slot = 1, 5 do
		local ally = GetTeamMember(slot)
		if Fu.IsValidHero(ally) and ally ~= bot and ally:IsAlive() and not ally:IsIllusion() then
			local key = TeamKey(ally:GetPlayerID())
			samples[key] = Rules.HpSample(samples[key], now, ally:GetHealth())
			local allyPos = Fu.GetPosition(ally)
			local attackers = Rules.IsCore(allyPos) and Attackers(ally) or 0
			if
				Rules.IsCore(allyPos)
				and Rules.Engaged(attackers, ally:WasRecentlyDamagedByAnyHero(Rules.HIT_SECS))
				and #Fu.GetEnemiesNearLoc(ally:GetLocation(), Rules.ENEMY_RADIUS) >= 1
			then
				local seen = chaseSeen[key]
				if seen == nil or now - seen.last > 3 then
					seen = { first = now, last = now }
				end
				seen.last = now
				chaseSeen[key] = seen
				local claim = claims[key]
				if claim ~= nil and claim.helper ~= bot and now < claim.untilTime then
					SkipLog(bot, now, "claimed", ally, " by=" .. HeroName(claim.helper))
				else
					local allyLoc = ally:GetLocation()
					local tower, towerDist = NearestTower(allyLoc)
					local towardTower = tower ~= nil
						and Fu.IsMoving(ally)
						and ally:IsFacingLocation(tower:GetLocation(), 45)
					local aim = allyLoc
					if Fu.IsMoving(ally) then
						local okAhead, ahead = pcall(ally.GetExtrapolatedLocation, ally, Rules.PREDICT)
						if okAhead and ahead ~= nil then
							aim = ahead
						end
					end
					local landing = Fu.GetNearbyLocationToTp(aim)
					local landToAlly = landing ~= nil and Dist(landing, allyLoc) or math.huge
					local enemies = Fu.GetEnemiesNearLoc(allyLoc, Rules.ENEMY_RADIUS)
					local ttd = Rules.TimeToDie(samples[key], now, ally:GetHealth())
					-- The chasing enemy hero nearest that tower of ours (the overcommit check).
					local enemyToTower = nil
					if tower ~= nil then
						for _, enemy in ipairs(enemies) do
							if Fu.IsValidHero(enemy) then
								local d = GetUnitToUnitDistance(enemy, tower)
								if enemyToTower == nil or d < enemyToTower then
									enemyToTower = d
								end
							end
						end
					end
					local allyWhy = Rules.AllyBlock({
						pos = allyPos,
						enemies = #enemies,
						hp = Fu.GetHP(ally),
						onIt = attackers >= 1 or ally:WasRecentlyDamagedByAnyHero(Rules.HIT_SECS),
						towerDist = tower ~= nil and towerDist or nil,
						towardTower = towardTower,
						enemyToTower = enemyToTower,
						ttd = ttd,
						channel = channel,
						landToAlly = landToAlly,
					})
					local helperWhy = Rules.HelperBlock({
						pos = pos,
						laning = laning,
						hp = Fu.GetHP(bot),
						enemyNear = #Fu.GetEnemiesNearLoc(bot:GetLocation(), Rules.HELPER_ENEMY_RADIUS) >= 1,
						retreating = Fu.IsRetreating(bot),
						partnerHit = PartnerThreatened(bot),
						dist = landing ~= nil and GetUnitToLocationDistance(bot, landing) or 0,
						sinceLast = bot._tpCoverLastAt ~= nil and now - bot._tpCoverLastAt or nil,
					})
					local why = allyWhy or helperWhy
					if why == nil and not Rules.PosReady(pos, now - seen.first) then
						why = "wait-support"
					end
					local ttdText = ttd == nil and "-" or (ttd == math.huge and "inf" or string.format("%.1f", ttd))
					if why ~= nil then
						-- ttd-unknown clears in a second (samples build up); wait-support is the pos 3 pause.
						if why ~= "ttd-unknown" and why ~= "wait-support" then
							SkipLog(
								bot,
								now,
								why,
								ally,
								string.format(
									" enemies=%d allyHp=%.2f ttd=%s hp=%.2f towerDist=%d enemyToTower=%d",
									#enemies,
									Fu.GetHP(ally),
									ttdText,
									Fu.GetHP(bot),
									math.floor(tower ~= nil and towerDist or -1),
									math.floor(enemyToTower or -1)
								)
							)
						end
					else
						claims[key] = { helper = bot, untilTime = now + Rules.CLAIM_SECS }
						bot._tpCoverLastAt = now
						bot._tpCover = {
							ally = ally,
							name = HeroName(ally),
							castAt = now,
							channel = channel,
							enemies = enemies,
							landing = landing,
						}
						if now >= (bot._tpCoverLogAt or -999) then
							bot._tpCoverLogAt = now + 5
							Log(
								"[SHy-TP] t=%.0f %s tp-cover ally=%s enemies=%d allyHp=%.2f ttd=%s land=%.0f,%.0f landToAlly=%d dist=%d",
								now,
								HeroName(bot),
								HeroName(ally),
								#enemies,
								Fu.GetHP(ally),
								ttdText,
								landing.x,
								landing.y,
								math.floor(landToAlly),
								math.floor(GetUnitToLocationDistance(bot, landing))
							)
						end
						return landing, "tp-cover:" .. HeroName(ally)
					end
				end
			end
		end
	end
	return nil
end

return M
