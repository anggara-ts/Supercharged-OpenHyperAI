-- Roshan mode.
local bot = GetBot()
local botName = bot:GetUnitName()
if
	bot == nil
	or bot:IsInvulnerable()
	or not bot:IsHero()
	or not bot:IsAlive()
	or not string.find(botName, "hero")
	or bot:IsIllusion()
then
	return
end
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
local ObjectiveTravel = require(GetScriptDirectory() .. "/lib/systems/objective_travel")
local HumanOrders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
local Push = require(GetScriptDirectory() .. "/lib/systems/push")
local PushRules = require(GetScriptDirectory() .. "/lib/systems/push_rules")
local RoshanRules = require(GetScriptDirectory() .. "/lib/systems/roshan_rules")
-- Roshan first (Push.RoshanFirstState, #12): read once per GetDesireHelper; the numbers rule and the call use it.
local aegisFirstNow = false
-- Roshan's HP ratio this think: seen now, or last seen within 15s (RoshanHpSeen); nil when unknown.
local roshRatioNow = nil
local isRoshanAlive = false
Fu.Utils.GameStates = Fu.Utils.GameStates or {}
Fu.Utils.GameStates.roshHandle = Fu.Utils.GameStates.roshHandle or nil
local roshanAliveSince = 0
local wasRoshanAlive = false
local hasEnoughDps = false
local roshan
local hasHumanInTeam = nil
local humanInviteStartTime = 0
local humanInviteCooldownUntil = 0
local humanInviteDuration = 15
local humanInviteCooldown = 3 * 60
local humanInviteCooldownTurbo = 2 * 60
local dipUntil = 0
local nextDipAllowedAt = 0
local dipDuration = 1.5
local dipCooldown = 8
-- Defined before AdjustDesireForHealth, its first caller (game 136: 4 errors "attempt to call global 'RoshLog'"
-- while it was defined further down).
local function RoshLog(fmt, ...)
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s %s " .. fmt,
			DotaTime(),
			GetTeam() == TEAM_DIRE and "dire" or "radiant",
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			...
		)
	)
end
local function AdjustDesireForHealth(desire)
	if botName ~= "npc_dota_hero_huskar" and Fu.ShouldLeaveRoshanFight(bot) then
		bot._roshDipActive = false
		bot._roshCutWhy = "leave-hp"
		return 0
	end
	-- Tank steps out (#12, game 048 29:07: Sniper stayed at 18% HP with Roshan on him and died to Roshan; under
	-- 50% Roshan HP nobody leaves). Roshan's next 3s would kill him, and Roshan isn't about to die: 3s out, so
	-- Roshan turns to someone else.
	-- During the step-out the take's desire stays (RoshanRules.StepOutDesire, game 132 fix): Think walks the bot out
	-- and back, and base-assign, retreat's roshan-aggro and the heal-trip TP no longer take it away.
	-- Hold out (RoshanRules.StepOutHolds): the step-out ended but the HP still sits under the margin it was made at,
	-- and Roshan is under 50%: another 1s out, until the cap. The stamp is renewed here so the team's one-out rule sees
	-- this bot as out.
	if
		DotaTime() >= (bot._roshStepOutUntil or -999)
		and RoshanRules.StepOutHolds(
			bot:GetHealth(),
			bot._roshStepOutNeed,
			DotaTime(),
			bot._roshStepOutCapAt,
			roshRatioNow
		)
	then
		bot._roshStepOutUntil = DotaTime() + 1
		local states = Fu.Utils.GameStates
		states.roshStepOutTeam = states.roshStepOutTeam or {}
		states.roshStepOutTeam[GetTeam()] = { hero = botName, unit = bot, untilAt = bot._roshStepOutUntil }
		if DotaTime() >= (bot._roshHoldLogAt2 or -999) then
			bot._roshHoldLogAt2 = DotaTime() + 3
			RoshLog(
				"step-out-hold hp=%d need=%d roshHp=%.2f",
				bot:GetHealth(),
				bot._roshStepOutNeed or 0,
				roshRatioNow or -1
			)
		end
	end
	if DotaTime() < (bot._roshStepOutUntil or -999) then
		bot._roshCutWhy = "step-out"
		return RoshanRules.StepOutDesire(desire, BOT_MODE_DESIRE_HIGH)
	end
	-- Roshan's attack target, or near him and hit by a creep with no enemy hero hitting (RoshanRules.StepOutTarget,
	-- game 188 t=1510: Lion died to Roshan walking to the other pit with no step-out line).
	local stepVia = "-"
	local stepCheck = false
	if desire > 0 and Fu.Utils.IsValidUnit(roshan) then
		stepCheck, stepVia = RoshanRules.StepOutTarget(
			roshan:GetAttackTarget() == bot,
			GetUnitToUnitDistance(bot, roshan),
			bot:WasRecentlyDamagedByCreep(1.0),
			bot:WasRecentlyDamagedByAnyHero(1.0)
		)
	end
	if stepCheck then
		-- Untested on Roshan: fall back to his attack damage over 3s if the estimate fails or reads 0.
		local okD, estimate = pcall(function()
			return roshan:GetEstimatedDamageToTarget(true, bot, 3.0, DAMAGE_TYPE_PHYSICAL)
		end)
		local roshDmg = okD and type(estimate) == "number" and estimate or 0
		local dmgSrc = "est"
		if roshDmg <= 0 then
			local secondsPerAttack = roshan:GetSecondsPerAttack() or 1
			roshDmg = (roshan:GetAttackDamage() or 0) * 3 / math.max(0.5, secondsPerAttack)
			dmgSrc = "attack"
		end
		-- Step out with margin to walk away (games 114-115, #317): at exactly 1x the 3s damage Pudge had ~2.5s left
		-- and died at the pit (game 115 t=2300-2302). Plus one Slam within his reach (RoshanRules.StepOutRead, #87
		-- headless 308 t=2161: the estimate leaves the Slam out), counted wherever the bot stands (RoshanRules.StepOutSlam,
		-- Q20 of 2026-12-29: the same margin as the take's too-hurt count, so a step-out does not flip that count).
		local stepOutFactor = RoshanRules.STEP_OUT_FACTOR
		local slam = RoshanRules.StepOutSlam(DotaTime() / 60, bot:GetMagicResist())
		local hurtRead, stepNeed, ttd = RoshanRules.StepOutRead(bot:GetHealth(), roshDmg, slam)
		local hurt = hurtRead and Fu.GetHP(roshan) > 0.08
		-- One step-out at a time per team while Roshan is under 50% (RoshanRules.StepOutGate, game 135 t=1956-1987: the
		-- four hitters stepped out in turn and nobody hit him). A second hurt hitter waits unless he would die within
		-- 1.5s at Roshan's current damage, or 3 s when Roshan hits him (#87 headless 309 t=1447).
		local gateUsed = "-"
		if hurt then
			local states = Fu.Utils.GameStates
			states.roshStepOutTeam = states.roshStepOutTeam or {}
			local out = states.roshStepOutTeam[GetTeam()]
			if out ~= nil and (not Fu.Utils.IsValidUnit(out.unit) or not out.unit:IsAlive()) then
				out = nil
			end
			local allow, gateWhy =
				RoshanRules.StepOutGate(out, botName, DotaTime(), Fu.GetHP(roshan), ttd, stepVia == "target")
			gateUsed = gateWhy
			if not allow then
				hurt = false
				if bot._roshWaitOut ~= out.hero then
					bot._roshWaitOut = out.hero
					pcall(
						print,
						string.format(
							"[SHy-ROSH] t=%.0f %s step-out-wait why=%s out=%s ttd=%.1f hp=%d roshHp=%.2f",
							DotaTime(),
							(string.gsub(botName, "npc_dota_hero_", "")),
							gateWhy,
							(string.gsub(out.hero, "npc_dota_hero_", "")),
							ttd,
							bot:GetHealth(),
							Fu.GetHP(roshan)
						)
					)
				end
			end
		end
		if hurt then
			bot._roshStepOutUntil = DotaTime() + 3
			bot._roshWaitOut = nil
			-- Hold out: after the 3s the bot comes back only when its HP clears the step-out margin again (game 135
			-- t=1987: Shadow Demon at 401 HP stepped out, Roshan unseen so no new step-out, the 3s ended and he walked
			-- back in). Capped at ROSH_HOLD_OUT_MAX seconds from the first step-out of the spell.
			bot._roshStepOutNeed = stepNeed
			if DotaTime() > (bot._roshStepOutCapAt or -999) then
				bot._roshStepOutCapAt = DotaTime() + RoshanRules.STEP_OUT_HOLD_MAX
			end
			local states = Fu.Utils.GameStates
			states.roshStepOutTeam = states.roshStepOutTeam or {}
			states.roshStepOutTeam[GetTeam()] = { hero = botName, unit = bot, untilAt = DotaTime() + 3 }
			pcall(
				print,
				string.format(
					"[SHy-ROSH] t=%.0f %s step-out hp=%d roshDmg3s=%d factor=%.2f roshHp=%.2f via=%s slam=%d src=%s gate=%s dist=%d",
					DotaTime(),
					(string.gsub(botName, "npc_dota_hero_", "")),
					bot:GetHealth(),
					math.floor(roshDmg),
					stepOutFactor,
					Fu.GetHP(roshan),
					stepVia,
					math.floor(slam),
					dmgSrc,
					gateUsed,
					math.floor(GetUnitToUnitDistance(bot, roshan))
				)
			)
			bot._roshCutWhy = "step-out"
			return RoshanRules.StepOutDesire(desire, BOT_MODE_DESIRE_HIGH)
		end
	end
	-- What a hurt hitter in the take saw when no step-out came (game 188 t=1510, Lion): Roshan seen, his attack target,
	-- the distance and whether a creep hit. Every 2s per bot, only under 50% HP in Roshan mode.
	if
		desire > 0
		and bot:GetActiveMode() == BOT_MODE_ROSHAN
		and Fu.GetHP(bot) < 0.5
		and DotaTime() >= (bot._roshHitTraceAt or -999)
	then
		bot._roshHitTraceAt = DotaTime() + 2
		local seenNow = Fu.Utils.IsValidUnit(roshan)
		local roshTarget = seenNow and roshan:GetAttackTarget() or nil
		RoshLog(
			"rosh-hit-trace hp=%d seen=%s target=%s dist=%d creepHit=%s heroHit=%s",
			bot:GetHealth(),
			tostring(seenNow),
			roshTarget ~= nil and (string.gsub(tostring(roshTarget:GetUnitName()), "npc_dota_hero_", "")) or "-",
			seenNow and math.floor(GetUnitToUnitDistance(bot, roshan)) or -1,
			tostring(bot:WasRecentlyDamagedByCreep(1.0)),
			tostring(bot:WasRecentlyDamagedByAnyHero(1.0))
		)
	end
	if desire <= 0 then
		return desire
	end
	if botName == "npc_dota_hero_huskar" then
		return desire
	end
	local hpRatio = Fu.GetHP(bot)
	local isRoshanHurt = Fu.Utils.IsValidUnit(roshan) and Fu.GetHP(roshan) < 0.9
	if bot:WasRecentlyDamagedByAnyHero(2.0) and hpRatio < 0.4 and not isRoshanHurt then
		bot._roshCutWhy = "hit-low-hp"
		return desire * RemapValClamped(hpRatio, 0.1, 0.4, 0.0, 0.5)
	end
	local isRoshanTargetingBot = Fu.Utils.IsValidUnit(roshan) and roshan:GetAttackTarget() == bot
	local isNearRoshan = Fu.Utils.IsValidUnit(roshan) and GetUnitToUnitDistance(bot, roshan) < 600
	if hpRatio < 0.5 and isRoshanTargetingBot and DotaTime() > nextDipAllowedAt then
		dipUntil = DotaTime() + dipDuration
		nextDipAllowedAt = DotaTime() + dipCooldown
	end
	bot._roshDipActive = DotaTime() < dipUntil
	-- A rotating hitter (#404, roshan_rotate.lua) stays in the take while it stands out of Roshan's reach.
	if isRoshanHurt and (bot._roshDipActive or isNearRoshan or DotaTime() < (bot._roshRotateUntil or -999)) then
		return math.max(desire, BOT_MODE_DESIRE_HIGH)
	end
	return desire
end
local lastLogTime = 0
-- One line when this bot's Roshan desire turns on or off, with the reason.
local function LogDesireChange(final)
	local on = final >= 0.3
	if on == (bot._roshOn == true) then
		return
	end
	bot._roshOn = on
	-- The take's location and its source (src=seen|commit|pit, RoshanWindow.TakeLocation, #12 game 105 fix A.1).
	local roshanLocation, roshanLocSrc = require(GetScriptDirectory() .. "/lib/systems/roshan_window").TakeLocation(bot)
	-- Game 036, 19:56-21:06: four bots stood ~65s at the pit and dropped as even(5v5); the log had
	-- no Roshan HP. roshHp=-1 means no valid handle; hitting = allies whose attack target is Roshan.
	local roshHp, hitting = -1, 0
	if Fu.Utils.IsValidUnit(roshan) then
		roshHp = roshan:GetHealth() / math.max(roshan:GetMaxHealth(), 1)
		for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
			if allyHero ~= nil and allyHero:IsAlive() and allyHero:GetAttackTarget() == roshan then
				hitting = hitting + 1
			end
		end
	end
	RoshLog(
		"%s desire=%.2f why=%s mode=%s dist=%d src=%s allies=%d enemies=%d held=%d fit=%s roshHp=%.2f hitting=%d low=%s",
		on and "call" or "drop",
		final,
		tostring(bot._roshWhy) .. (bot._roshCutWhy ~= nil and (">" .. bot._roshCutWhy) or ""),
		tostring(bot:GetActiveMode()),
		roshanLocation ~= nil and math.floor(GetUnitToLocationDistance(bot, roshanLocation)) or -1,
		tostring(roshanLocSrc),
		Fu.GetNumOfAliveHeroes(false),
		Fu.GetNumOfAliveHeroes(true),
		bot._roshHeld or 0,
		tostring(bot._roshFitWhy),
		roshHp,
		hitting,
		tostring(bot._roshLow or "-")
	)
end
function GetDesire()
	if ShouldSkipBotThink(GetBot()) then
		return 0
	end
	local rawDesire, gatherCall = GetDesireHelper()
	-- Why AdjustDesireForHealth cut a live answer (#306, game 095 t=3795: Dawnbreaker left at 40% HP and the drop line
	-- said why=team-call). LogDesireChange prints it after the reason: `why=team-call>leave-hp`.
	bot._roshCutWhy = nil
	local final = AdjustDesireForHealth(rawDesire)
	-- A live gather has to beat farm and a one-kill push. VERYHIGH in this engine is ~0.6,
	-- so clamping the call there is why the rest of the team never leaves the lane.
	if type(gatherCall) == "number" then
		-- A human's Roshan order (#222): its own desire, cut as much as the health check above cut the raw one (0: leave).
		final = rawDesire > 0 and gatherCall * math.max(0, math.min(1, final / rawDesire)) or 0
	elseif gatherCall and final >= 0.9 then
		final = 0.96
	else
		final = Clamp(final, 0, BOT_MODE_DESIRE_VERYHIGH)
	end
	if DotaTime() > 3 * 60 and DotaTime() > lastLogTime + 15 then
		lastLogTime = DotaTime()
		log(
			string.format(
				"[ROSH] t=%.0f %s raw=%.2f final=%.2f alive=%s dps=%s kill=%s hg=%s eA=%d aA=%d",
				DotaTime(),
				string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""),
				rawDesire,
				final,
				tostring(Fu.IsRoshanAlive()),
				tostring(hasEnoughDps),
				tostring(isRoshanAlive),
				tostring(Fu.Utils.IsTeamPushingSecondTierOrHighGround(bot)),
				Fu.GetNumOfAliveHeroes(true),
				Fu.GetNumOfAliveHeroes(false)
			)
		)
	end
	LogDesireChange(final)
	-- Read by Push.GetPushDesire (bots/lib/systems/push.lua): a push stays under a live Roshan call (#12).
	bot._roshDesireNow = final
	bot._roshDesireAt = DotaTime()
	-- The Roshan trace (#404) runs in the last GetDesire wrapper below, with this answer and the one the engine gets.
	-- Do not shout here — desire alone is not a commit (caused "Let's Rosh" then nothing).
	return final
end
local function AllyActiveMode(hero)
	local ok, mode = pcall(function()
		return hero:GetActiveMode()
	end)
	if ok then
		return mode
	end
	return nil
end
-- A low hero (except Huskar) and anyone already defending the ancient are not part of the call.
local function AllyShouldJoin(ally)
	if ally == nil or not ally:IsAlive() or not ally:IsHero() or ally:IsIllusion() then
		return false
	end
	if ally:GetUnitName() ~= "npc_dota_hero_huskar" and Fu.GetHP(ally) < 0.45 then
		return false
	end
	local ancient = GetAncient(GetTeam())
	if ancient ~= nil and GetUnitToUnitDistance(ally, ancient) < 2500 then
		if Fu.Utils.CountEnemyHeroesNear(ancient:GetLocation(), 2500) >= 1 then
			return false
		end
	end
	return true
end
-- grouped: joiners already at the pit or the fountain-side rally.
-- pending: furthest joiner who acked (switched to Roshan) and is still outside that ring.
-- required: allies this call waits for: the ones there, the ones who acked, and, for the first
-- 4s of the call, everyone who could join (they need a think or two to switch).
-- declined: names of allies who did not switch after that, so the call does not wait for them
-- (a core busy defending or farming used to hold the whole group).
local ACK_GRACE = 4
-- The commit fit's range and the gather's wait spot: RoshanRules.COMMIT_RANGE and RoshanRules.GATHER_OUTSIDE (no
-- top-level locals in a root engine script, cursor review fix A.8).
-- ackSet: allies who acked inside the grace. A late joiner (decliner whose own mode ended) is
-- welcome but not waited for: it is neither required nor counted as still walking, so the group
-- that already gathered does not hold for it (it used to, up to the 40s cap).
local function RoshanGather(pit, callAge, ackSet)
	-- #404 (game 131 28:35): the grouped ring, shared with the team commit and the wait-camp limit.
	local ring = require(GetScriptDirectory() .. "/lib/systems/gather_camp_rules").GROUP_RING
	ackSet = ackSet or {}
	local grouped, pending, required = 0, 0, 0
	local declined = {}
	local coming = {}
	local players = GetTeamPlayers(GetTeam())
	for wasRoshanAlive = 1, #players do
		local ally = GetTeamMember(wasRoshanAlive)
		if AllyShouldJoin(ally) then
			local dist = GetUnitToLocationDistance(ally, pit)
			local acked = ally == bot or (ally:IsBot() and AllyActiveMode(ally) == BOT_MODE_ROSHAN)
			local inGrace = (callAge or 0) < ACK_GRACE
			local pid = ally:GetPlayerID()
			if inGrace and (acked or dist <= ring) then
				ackSet[pid] = true
			end
			if dist <= ring then
				grouped = grouped + 1
				required = required + 1
				coming[#coming + 1] = ally
			elseif acked and (inGrace or ackSet[pid]) then
				required = required + 1
				coming[#coming + 1] = ally
				if ally ~= bot and dist > pending then
					pending = dist
				end
			elseif acked then
				-- Late joiner: on its way, not waited for.
				coming[#coming + 1] = ally
			elseif inGrace then
				required = required + 1
				coming[#coming + 1] = ally
			else
				declined[#declined + 1] = (string.gsub(ally:GetUnitName(), "npc_dota_hero_", ""))
			end
		end
	end
	return grouped, pending, required, declined, coming
end
local function GatherMinimum()
	if Fu.IsLateGame() then
		return 2
	elseif Fu.IsMidGame() then
		return 3
	end
	return 4
end
-- A teammate is on the call. That is what pulls the rest of the team. Any distance: it used
-- to count only allies within 2800 of the rally, so heroes further out never joined and the
-- gather sat at grouped=0/5 (game 014).
-- A human's mode is no answer (#222): the engine gives his hero the Roshan mode after a ping at the pit, so a ping that
-- all four bots had just refused still took them off their push in the same second (game 253, t=1387). He is on the
-- call while he hits Roshan. A ping the bots agree with comes in through HumanOrders.RoshCalled.
local function TeamRoshanCall(pit)
	local players = GetTeamPlayers(GetTeam())
	for wasRoshanAlive = 1, #players do
		local ally = GetTeamMember(wasRoshanAlive)
		if ally ~= nil and ally ~= bot and ally:IsAlive() and ally:IsHero() and not ally:IsIllusion() then
			local isOnCall
			if ally:IsBot() then
				isOnCall = AllyActiveMode(ally) == BOT_MODE_ROSHAN
			else
				isOnCall = Fu.Utils.IsValidUnit(roshan) and ally:GetAttackTarget() == roshan
			end
			if isOnCall then
				return true
			end
		end
	end
	return false
end
local function FindRoshan()
	local cachedRoshan = Fu.Utils.GameStates.roshHandle
	if Fu.Utils.IsValidUnit(cachedRoshan) then
		roshan = cachedRoshan
		return
	end
	local neutralCreeps = bot:GetNearbyNeutralCreeps(1600)
	for _, creep in pairs(neutralCreeps) do
		if creep:GetUnitName() == "npc_dota_roshan" then
			roshan = creep
			Fu.Utils.GameStates.roshHandle = creep
			return
		end
	end
end
-- Safe to start/continue Roshan: numbers + pit not contested.
-- finishing=true allows a looser gate when Roshan is already low and allies are in the pit.
-- Enemies that can reach the pit now. One who just respawned is still walking back
-- from the fountain, so the numbers a kill bought last a little past the respawn.
-- Enemies held at their base (user call, game 031, 70:00: Radiant's mega creeps were deep in Dire's
-- base and Radiant farmed the jungle instead of taking Roshan; with 4-5 Dire heroes alive the
-- numbers rule never allowed it). 4+ of our lane creeps within 3000 of the enemy ancient: an enemy
-- hero seen there (within 3500 of it) in the last 5s does not contest Roshan. Cached for 1s.
local heldAt, heldN = -999, 0
local function EnemiesHeldAtBase()
	local now = DotaTime()
	if now - heldAt < 1 then
		return heldN
	end
	heldAt, heldN = now, 0
	bot._roshHeld = 0
	local enemyAncient = GetAncient(GetOpposingTeam())
	if enemyAncient == nil then
		return 0
	end
	local creeps = 0
	for _, unit in pairs(GetUnitList(UNIT_LIST_ALLIED_CREEPS) or {}) do
		if
			unit ~= nil
			and not unit:IsNull()
			and unit:IsAlive()
			and GetUnitToUnitDistance(unit, enemyAncient) <= 3000
		then
			creeps = creeps + 1
		end
	end
	-- Or a lane our creeps press at their T3 or deeper (Push.CreepPressureLanes, #12: that wave pulls them home).
	if creeps < 4 and Push.CreepPressureLanes() < 1 then
		return 0
	end
	for _, pid in ipairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(pid) then
			local info = GetHeroLastSeenInfo(pid)
			local lastSeen = info ~= nil and info[1] or nil
			if
				lastSeen ~= nil
				and lastSeen.time_since_seen <= 5
				and GetUnitToLocationDistance(enemyAncient, lastSeen.location) <= 3500
			then
				heldN = heldN + 1
			end
		end
	end
	bot._roshHeld = heldN
	return heldN
end
local function ContestingEnemies(roshanLocation)
	local alive = Fu.GetNumOfAliveHeroes(true)
	local grace = KillWindow.TransitGrace(roshanLocation)
	local transit = KillWindow.EnemiesInTransit(grace)
	return math.max(0, alive - transit - EnemiesHeldAtBase()), transit
end
-- Numbers rule for a fresh take. Returns ok, why.
local function FreshTakeNumbers(alliesAlive, enemiesAlive, missing)
	-- Roshan first (#12, maintainer 2026-11-22): every enemy alive, their base open and us ahead (or our creeps at their
	-- T3): the Aegis before the high ground, with 4+ of ours and at least their number alive. The pit check
	-- (contested) and the group's HP fit (RoshanRules.GroupFit) still apply.
	if aegisFirstNow and alliesAlive >= 4 and alliesAlive >= enemiesAlive then
		return true, "aegis-first"
	end
	if enemiesAlive >= alliesAlive then
		return false, string.format("even(%dv%d)", alliesAlive, enemiesAlive)
	end
	if enemiesAlive >= 4 and missing < 2 then
		return false, string.format("enemies4(missing=%d)", missing)
	end
	if enemiesAlive >= 3 and alliesAlive - enemiesAlive < 1 and missing < 2 then
		return false, string.format("enemies3(missing=%d)", missing)
	end
	return true, "ok"
end
-- Roshan window call (#12, bots/lib/systems/roshan_window.lua): in an even late game with all of ours alive the team
-- takes Roshan at equal numbers. Every numbers check (the safety check, the fit, the running call) goes through here.
do
	local RoshanWindow = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
	local freshTakeNumbersBase = FreshTakeNumbers
	FreshTakeNumbers = function(alliesAlive, enemiesAlive, missing)
		if RoshanWindow.EvenTakeOk(alliesAlive, enemiesAlive) then
			return true, "rosh-window"
		end
		return freshTakeNumbersBase(alliesAlive, enemiesAlive, missing)
	end
end
-- One line when the clear-finish rule (RoshanRules.FinishClear) keeps a low Roshan going, at most every 5s per bot.
-- src=safe: fewer than 2 allies within 1600 of the pit, the wider ring made the group; src=hitters: fewer than 2 within
-- 900 of Roshan; src=think: Think's finish path. allies= is the count within RoshanRules.FINISH_HITTER_RANGE.
local function LogFinishClear(src, allies, foes)
	local now = DotaTime()
	if now < (bot._roshFinishClearLogAt or -999) then
		return
	end
	bot._roshFinishClearLogAt = now + 5
	RoshLog("finish-clear src=%s allies=%d foes=%d roshHp=%.2f", src, allies or 0, foes or 0, roshRatioNow or -1)
end
-- Safe to start/continue Roshan: numbers + pit not contested. Returns ok, why.
local function IsRoshanEngageSafe(roshanLocation, finishing)
	if roshanLocation == nil then
		return false, "no-pit"
	end
	local alliesAlive = Fu.GetNumOfAliveHeroes(false)
	local enemiesAlive = ContestingEnemies(roshanLocation)
	local missing = Fu.Utils.CountMissingEnemyHeroes and Fu.Utils.CountMissingEnemyHeroes() or 0
	local alliesNear = Fu.GetAlliesNearLoc(roshanLocation, 1600) or {}
	local enemiesNear = Fu.GetLastSeenEnemiesNearLoc(roshanLocation, 1600) or {}
	-- Heroes too hurt for Roshan do not count (RoshanWindow.TakeStrengthCount, #87 maintainer 2026-12-28).
	local alliesInPit =
		require(GetScriptDirectory() .. "/lib/systems/roshan_window").TakeStrengthCount(alliesNear, roshan)
	local enemiesInPit = #enemiesNear
	-- Contested pit: enemies already there in force.
	if enemiesInPit >= 2 and enemiesInPit >= math.max(1, alliesInPit) then
		return false, string.format("contested(%d)", enemiesInPit)
	end
	if finishing then
		-- Finish only if we already own the pit / have numbers.
		if alliesInPit >= 2 and enemiesInPit <= 1 then
			return true, "ok"
		end
		-- Under 30% with at least their number alive and the pit not lost (#12, game 069 24:18: Dire dropped a 28%
		-- Roshan as their numbers flickered; Radiant took the Aegis).
		if
			roshRatioNow ~= nil
			and roshRatioNow < 0.3
			and alliesAlive >= enemiesAlive
			and alliesInPit >= 1
			and enemiesInPit <= alliesInPit
		then
			return true, "ok-low"
		end
		if alliesAlive >= enemiesAlive + 1 and enemiesInPit == 0 then
			return true, "ok"
		end
		-- Low Roshan and no enemy hero near the pit (RoshanRules.FinishClear, #12 game 088: t=1727 Dire 4v5 with Roshan
		-- at 19% and t=1352 Radiant at 35% dropped as finish-unsafe(pit=1 foes=0) and he regenerated): finish him.
		-- (The two-hitter rule still applies: GetDesireHelper and Think count allies within FINISH_HITTER_RANGE then.)
		if alliesInPit >= 1 and RoshanRules.FinishClear(roshRatioNow, enemiesInPit) then
			return true, "ok-clear"
		end
		return false, string.format("finish-unsafe(pit=%d foes=%d)", alliesInPit, enemiesInPit)
	end
	-- Their team was at the pit lately, though out of sight now (RoshanRules.PitHeld, #12 game 099 43:16-44:05). Read
	-- once a second per bot.
	if DotaTime() - (bot._roshPitFoesAt or -999) >= 1 or DotaTime() < (bot._roshPitFoesAt or -999) then
		bot._roshPitFoesAt = DotaTime()
		bot._roshPitFoes = require(GetScriptDirectory() .. "/lib/systems/roshan_window").EnemiesRememberedNear(
			roshanLocation,
			1600,
			RoshanRules.PIT_HELD_MEMORY
		)
	end
	local remembered = bot._roshPitFoes or 0
	if RoshanRules.PitHeld(remembered, alliesInPit) then
		return false, string.format("pit-held(%d)", remembered)
	end
	-- Fresh take: need a real numbers edge or missing enemies — never full 5v5.
	return FreshTakeNumbers(alliesAlive, enemiesAlive, missing)
end
-- Roshan's damage per second on `ally`: his own estimate when he can be seen (learned for later), else the last
-- learned value, else RoshanRules.FALLBACK_DPS (measured from the step-out lines).
local function RoshanDpsOn(ally)
	local states = Fu.Utils.GameStates
	if Fu.Utils.IsValidUnit(roshan) and roshan:CanBeSeen() then
		local ok, estimate = pcall(function()
			return roshan:GetEstimatedDamageToTarget(true, ally, 3.0, DAMAGE_TYPE_PHYSICAL)
		end)
		if ok and type(estimate) == "number" and estimate > 0 then
			states.roshDpsSeen = estimate / 3
			return estimate / 3
		end
	end
	return states.roshDpsSeen or RoshanRules.FALLBACK_DPS
end
-- Move speed: ObjectiveTravel.MoveSpeed. A human hero: HumanOrders.IsHumanUnit. The human pinged Roshan or said !rosh:
-- HumanOrders.TeamRoshCall, the team's order, so every bot agrees whether the human counts (cursor review fix A.4: this
-- bot's own entry, HumanOrders.RoshCalled, is nil unless it obeyed and is not backing off a danger ping).
-- Time the group needs: the GatherMinimum-th closest joiner walks to the rally, then the
-- group kills Roshan. Everyone computes the same number, so the team goes or stays together.
-- Only heroes that ack or are on the way (RoshanRules.CountsForTake). A human who has not pinged is not on the way.
local function TakeTimeNeeded(roshanLocation)
	local rally = Fu.AdjustLocationWithOffsetTowardsFountain(roshanLocation, 900)
	local etas = {}
	local dps = {}
	local players = GetTeamPlayers(GetTeam())
	local asked = HumanOrders.TeamRoshCall() ~= false
	for wasRoshanAlive = 1, #players do
		local ally = GetTeamMember(wasRoshanAlive)
		if AllyShouldJoin(ally) then
			local human = HumanOrders.IsHumanUnit(ally)
			-- A human's active mode is not a join (the same rule as GroupFitAt and RoshanGather, cursor review fix A.6).
			local acked = not human and AllyActiveMode(ally) == BOT_MODE_ROSHAN
			-- A fresh call still asks every bot that can join. A human counts only after a ping or standing at the pit
			-- (#306; game 092 36:16: Axe had not pinged, the fit still said n=5).
			local coming = RoshanRules.CountsForTake({
				human = human,
				pinged = human
					and (asked or GetUnitToLocationDistance(ally, roshanLocation) <= RoshanRules.HUMAN_AT_PIT_RANGE),
				acked = acked,
				onTheWay = not human,
			})
			if coming then
				-- Fastest way there: walk, TP to our tower nearest the pit, or a Twin Gate. Walking
				-- only made an ally across the map look too slow for every kill window. The call also
				-- stores the plain walk (distance / move speed): the travel estimate can be a TP, and
				-- the walk then used the window up (game 092, need=30 left=34, dropped 6s later).
				-- TakeFitsWindow's walk-long check reads the walk of the GatherMinimum-th member
				-- (RoshanRules.GatherWalk), not the longest one (cursor review fix A.3).
				local eta = ObjectiveTravel.Eta(ally, rally)
				local secondsPerAttack = ally:GetSecondsPerAttack()
				local hit = (secondsPerAttack ~= nil and secondsPerAttack > 0)
						and ally:GetAttackDamage() / secondsPerAttack
					or 0
				etas[#etas + 1] = {
					eta = eta,
					walk = RoshanRules.WalkSeconds(
						GetUnitToLocationDistance(ally, rally),
						ObjectiveTravel.MoveSpeed(ally)
					),
					dps = hit,
					-- Spell damage on Roshan (#12, game 103 fix 6; RoshanRules.SpellDps).
					spellDps = require(GetScriptDirectory() .. "/lib/systems/roshan_spells").SpellDps(ally),
					hp = ally:GetHealth(),
					maxHp = ally:GetMaxHealth(),
					roshDps = RoshanDpsOn(ally),
					unit = ally,
					id = ally:GetPlayerID(),
				}
			end
		end
	end
	if #etas == 0 then
		return 999, 999, 999, {}, 0, 1, 1, 0
	end
	table.sort(etas, function(first, second)
		return first.eta < second.eta
	end)
	local gatherCount = math.min(#etas, GatherMinimum())
	-- Damage of everyone who is coming and arrives within 15s of the gather minimum, not only
	-- the first n. With only the first two, the estimate jumped as soon as the walk started and
	-- the closest heroes changed (game 014: called at need=31, dropped 5s later at need=55;
	-- 19 calls, 19 drops, no Roshan all game).
	local groupDps, spellDps = 0, 0
	local members = {}
	for wasRoshanAlive = 1, #etas do
		if wasRoshanAlive <= gatherCount or etas[wasRoshanAlive].eta <= etas[gatherCount].eta + 15 then
			groupDps = groupDps + etas[wasRoshanAlive].dps
			spellDps = spellDps + (etas[wasRoshanAlive].spellDps or 0)
			members[#members + 1] = etas[wasRoshanAlive]
		end
	end
	local roshHp = 6000 + 130 * math.max(0, DotaTime() / 60)
	local roshMax = roshHp
	if Fu.Utils.IsValidUnit(roshan) and roshan:CanBeSeen() then
		roshHp = roshan:GetHealth()
		roshMax = roshan:GetMaxHealth()
	end
	-- Roshan's armor takes roughly half of right-click damage. This kill time sets the call window only; the tank check
	-- (RoshanRules.GroupFit) uses RoshanRules.HitDps, which game 091 measured at about a quarter (#12): left as it is
	-- until a game shows the call windows with the fit's new numbers.
	local killTime = math.max(8, math.min(60, roshHp / math.max(1, groupDps * 0.5)))
	return etas[gatherCount].eta + killTime,
		etas[gatherCount].eta,
		killTime,
		members,
		groupDps,
		roshHp,
		roshMax,
		spellDps
end
-- The group coming can tank Roshan to half HP (RoshanRules.GroupFit, #12 game 068). Returns ok, why.
local function GroupFitsTake(roshanLocation)
	local _, _, _, members, groupDps, roshHp, roshMax, spellDps = TakeTimeNeeded(roshanLocation)
	local heldName
	members, groupDps, spellDps, heldName = RoshanRules.WithoutHeld(members, groupDps, spellDps)
	local ok, why = RoshanRules.GroupFit({
		members = members,
		groupDps = groupDps,
		spellDps = spellDps,
		roshHp = roshHp,
		roshMax = roshMax,
	})
	return ok, why .. (heldName ~= nil and (" held=" .. heldName) or ""), #members
end
-- The same fit with the allies in Roshan mode within RoshanRules.COMMIT_RANGE at the commit (#12, game 069
-- 20:17-21:14: the call fit with five, the commit went with 3/5 and they left one by one, Roshan never under 56%. Game
-- 092: within 1800 left out a fifth hero 2150-2240 away, so the tank read 15-16 against a half of 25-29), plus, when
-- countArrivals, the ones farther out whose walk (distance / 320) + kill + 3 fits the kill window (the gather's own
-- straggler budget). A windowTight or capped commit goes without the stragglers, so they do not count in its tank fit
-- (cursor review fix A.2; game 069). Returns ok, why, count.
local function GroupFitAt(roshanLocation, countArrivals)
	local members, groupDps, names = {}, 0, {}
	local spellDps = 0
	local players = GetTeamPlayers(GetTeam())
	local asked = HumanOrders.TeamRoshCall() ~= false
	local left = KillWindow.WindowLeft()
	local window, killTime = nil, 0
	if countArrivals and left ~= nil then
		window = left + KillWindow.TransitGrace(roshanLocation)
		killTime = select(3, TakeTimeNeeded(roshanLocation))
	end
	for i = 1, #players do
		local ally = GetTeamMember(i)
		-- A human's mode is not a join (the same rule as the call). A ping counts them, and so does standing at the
		-- pit (#306, game 095 t=1866: Dark Willow pinged the pit, the ping was refused, and the fit went tank-short
		-- with the four bots alone, `declined=dark_willow`).
		local human = HumanOrders.IsHumanUnit(ally)
		local dist = ally ~= nil and GetUnitToLocationDistance(ally, roshanLocation) or math.huge
		local joined = human and (asked or dist <= RoshanRules.HUMAN_AT_PIT_RANGE)
			or (not human and (ally == bot or AllyActiveMode(ally) == BOT_MODE_ROSHAN))
		-- Already at the pit, or their walk (distance / 320, the gather's own speed) plus the kill fits the window.
		-- A commit then tanks with the heroes who will arrive, not only the two already standing there.
		local arrives = window ~= nil and RoshanRules.WalkFitsWindow(dist / 320, killTime, window)
		if AllyShouldJoin(ally) and joined and (dist <= RoshanRules.COMMIT_RANGE or arrives) then
			local secondsPerAttack = ally:GetSecondsPerAttack()
			local hit = (secondsPerAttack ~= nil and secondsPerAttack > 0) and ally:GetAttackDamage() / secondsPerAttack
				or 0
			groupDps = groupDps + hit
			local allySpellDps = require(GetScriptDirectory() .. "/lib/systems/roshan_spells").SpellDps(ally)
			spellDps = spellDps + allySpellDps
			members[#members + 1] = {
				hp = ally:GetHealth(),
				maxHp = ally:GetMaxHealth(),
				roshDps = RoshanDpsOn(ally),
				unit = ally,
				id = ally:GetPlayerID(),
				dps = hit,
				spellDps = allySpellDps,
			}
			names[#names + 1] = string.format(
				"%s:%.2f",
				(string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")),
				ally:GetHealth() / math.max(1, ally:GetMaxHealth())
			)
		end
	end
	local roshMax = 6000 + 130 * math.max(0, DotaTime() / 60)
	local roshHp = roshMax * (roshRatioNow or 1)
	-- armor=: Roshan's armor as the engine reads it (#12 game 091: his growth per minute is not in the game files, the
	-- fit uses the base 30; this measures it), - when he is not seen.
	local armor = "-"
	if Fu.Utils.IsValidUnit(roshan) and roshan:CanBeSeen() then
		roshHp, roshMax = roshan:GetHealth(), roshan:GetMaxHealth()
		local okArmor, value = pcall(function()
			return roshan:GetArmor()
		end)
		if okArmor and type(value) == "number" then
			armor = string.format("%.1f", value)
		end
	end
	local heldName
	members, groupDps, spellDps, heldName = RoshanRules.WithoutHeld(members, groupDps, spellDps)
	local ok, why = RoshanRules.GroupFit({
		members = members,
		groupDps = groupDps,
		spellDps = spellDps,
		roshHp = roshHp,
		roshMax = roshMax,
	})
	return ok,
		why .. " held=" .. (heldName or "-") .. " armor=" .. armor .. " members=" .. (#names > 0 and table.concat(
			names,
			","
		) or "-"),
		#members
end
-- Roshan's HP ratio: seen now (remembered per team), or last seen within 15s while he is alive (#12, game 069 24:18:
-- every Dire bot stepped out at 28-36%, Roshan dropped out of sight, and the finishing check fell back to the
-- fresh-take numbers, `drop why=even(5v5) roshHp=-1.00`).
local function RoshanHpSeen()
	local states = Fu.Utils.GameStates
	states.roshSeenHp = states.roshSeenHp or {}
	if Fu.Utils.IsValidUnit(roshan) and roshan:CanBeSeen() then
		local ratio = roshan:GetHealth() / math.max(1, roshan:GetMaxHealth())
		states.roshSeenHp[GetTeam()] = { at = DotaTime(), ratio = ratio, loc = roshan:GetLocation() }
		return ratio
	end
	local seen = states.roshSeenHp[GetTeam()]
	if seen ~= nil and DotaTime() - seen.at <= RoshanRules.HP_SEEN_WINDOW and Fu.IsRoshanAlive() then
		return seen.ratio
	end
	return nil
end
-- Allies deep in the enemy half in a fight (within 6000 of their Ancient, in attack mode or hit by a hero in the last
-- 3s): a Roshan call leaves them alone there (#12, game 069 22:48: Alchemist and Axe chased up to Dire's mid T3, the
-- other three went to Roshan on a kill-window call, both died). Returns the count and their names.
local function AlliesDeepInEnemyHalf()
	local enemyAncient = GetAncient(GetOpposingTeam())
	if enemyAncient == nil then
		return 0, "-"
	end
	local count, names = 0, {}
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local ally = GetTeamMember(i)
		if
			ally ~= nil
			and ally:IsAlive()
			and GetUnitToUnitDistance(ally, enemyAncient) < 6000
			and (AllyActiveMode(ally) == BOT_MODE_ATTACK or ally:WasRecentlyDamagedByAnyHero(3.0))
		then
			count = count + 1
			names[#names + 1] = (string.gsub(ally:GetUnitName(), "npc_dota_hero_", ""))
		end
	end
	return count, #names > 0 and table.concat(names, ",") or "-"
end
-- A take that only works because of a kill must fit inside that kill's window.
-- Returns ok, why.
local function TakeFitsWindow(roshanLocation)
	local alliesAlive = Fu.GetNumOfAliveHeroes(false)
	local missing = Fu.Utils.CountMissingEnemyHeroes and Fu.Utils.CountMissingEnemyHeroes() or 0
	local killWindowState = KillWindow.Tick()
	-- Count enemies that respawn before the take could be done as alive already. Calling on the
	-- live count alone flipped to "window-short" a second later when two of them were back
	-- (15:12: called with 2 alive, 4 alive next think).
	local need0 = TakeTimeNeeded(roshanLocation)
	-- No new take that would still run at the pit change (RoshanRules.PitSwitchBlocks, #12 game 105 fix A.1).
	local switchLeft = RoshanRules.PitSwitchLeft(DotaTime())
	if RoshanRules.PitSwitchBlocks(need0, switchLeft, roshRatioNow) then
		return false, string.format("pit-switch(need=%.0f switch=%.0f)", need0, switchLeft)
	end
	local back = KillWindow.RespawningWithin and KillWindow.RespawningWithin(need0) or 0
	local everyone = math.max(0, Fu.GetNumOfAliveHeroes(true) - EnemiesHeldAtBase())
		+ (killWindowState.fresh or 0)
		+ back
	local numbersOk, numbersWhy = FreshTakeNumbers(alliesAlive, everyone, missing)
	if numbersOk then
		local groupOk, groupWhy, coming = GroupFitsTake(roshanLocation)
		if not groupOk then
			return false, groupWhy
		end
		-- With every enemy alive the Aegis take goes with 4+ (not the 2-3 of a kill window).
		if numbersWhy == "aegis-first" and coming < 4 then
			return false, string.format("aegis-first-few(n=%d)", coming)
		end
		return true, (numbersWhy == "aegis-first" and "aegis-first+" or "no-window-needed+") .. groupWhy
	end
	local left = KillWindow.WindowLeft()
	if left == nil then
		-- Only the transit grace is left. Not enough to start a walk.
		return false, "window-closed"
	end
	local window = left + KillWindow.TransitGrace(roshanLocation)
	local need, eta, kill, members = TakeTimeNeeded(roshanLocation)
	if #members == 0 then
		return false, "no-members"
	end
	-- The walk of the group the gather goes in with (the GatherMinimum-th shortest walk, RoshanRules.GatherWalk), not
	-- the travel estimate and not the farthest member's (cursor review fix A.3: one far ally who would TP vetoed it).
	-- The gather waits on distance / 320 + kill + 3: the same budget here (RoshanRules.WalkFitsWindow), so a call the
	-- gather would still walk is not dropped as walk-long.
	local slowest = RoshanRules.GatherWalk(members, GatherMinimum())
	if not RoshanRules.WalkFitsWindow(slowest, kill, window) then
		return false, string.format("walk-long(walk=%.0f kill=%.0f left=%.0f n=%d)", slowest, kill, window, #members)
	end
	if need + 3 > window then
		return false, string.format("window-short(need=%.0f eta=%.0f kill=%.0f left=%.0f)", need, eta, kill, window)
	end
	-- The group that comes has to tank Roshan to half HP, with 70%+ average HP (#12, game 068: kill-window calls
	-- right after fights; Roshan left at 60% and 78%).
	local groupOk, groupWhy = GroupFitsTake(roshanLocation)
	if not groupOk then
		return false, groupWhy
	end
	return true, string.format("window(need=%.0f left=%.0f)+%s", need, window, groupWhy)
end
-- Looser window check for a call that is already running (own call that passed the full check
-- in the last 20s, or a teammate's call): only drop when the window no longer covers the walk
-- plus 15s of hitting. Re-running the full check every think dropped every call within 1-8s.
local function RunningCallFits(roshanLocation)
	local alliesAlive = Fu.GetNumOfAliveHeroes(false)
	local missing = Fu.Utils.CountMissingEnemyHeroes and Fu.Utils.CountMissingEnemyHeroes() or 0
	local killWindowState = KillWindow.Tick()
	local need0, eta0 = TakeTimeNeeded(roshanLocation)
	local back = KillWindow.RespawningWithin and KillWindow.RespawningWithin(need0) or 0
	if
		FreshTakeNumbers(
			alliesAlive,
			math.max(0, Fu.GetNumOfAliveHeroes(true) - EnemiesHeldAtBase()) + (killWindowState.fresh or 0) + back,
			missing
		)
	then
		return true, "running-no-window-needed"
	end
	local left = KillWindow.WindowLeft()
	if left == nil then
		return false, "running-window-closed"
	end
	local window = left + KillWindow.TransitGrace(roshanLocation)
	if window < eta0 + 15 then
		return false, string.format("running-window-short(eta=%.0f left=%.0f)", eta0, window)
	end
	return true, string.format("running(eta=%.0f left=%.0f)", eta0, window)
end
-- Records why the desire came out as it did, for the [SHy-ROSH] call/abort lines.
local function Ret(desire, why, call)
	bot._roshWhy = why
	return desire, call
end
function GetDesireHelper()
	if
		bot:IsInvulnerable()
		or not bot:IsHero()
		or not bot:IsAlive()
		or not string.find(botName, "hero")
		or bot:IsIllusion()
	then
		return Ret(BOT_MODE_DESIRE_NONE, "invalid")
	end
	local ourAncient = GetAncient(GetTeam())
	if
		Fu.Utils.CountEnemyHeroesOnHighGround(GetTeam()) >= 2
		or ourAncient and Fu.Utils.CountEnemyHeroesNear(ourAncient:GetLocation(), 2500) >= 1
	then
		return Ret(BOT_MODE_DESIRE_NONE, "base-threat")
	end
	if not Fu.Utils.IsValidUnit(roshan) then
		FindRoshan()
	end
	-- Roshan first (#12, Push.RoshanFirstState): read before the numbers rule, which it relaxes.
	local okFirst, firstOn = pcall(Push.RoshanFirstState, bot)
	aegisFirstNow = okFirst and firstOn == true
	-- Roshan while seen, else a live commit's pit, else the clock pit (RoshanWindow.TakeLocation, #12 game 105 fix A.1:
	-- the clock pit flipped at 20:00 under a group hitting him at 60% and every bot dropped `finish-no-dps`).
	local roshanLocation = require(GetScriptDirectory() .. "/lib/systems/roshan_window").TakeLocation(bot)
	local alliesAlive = Fu.GetNumOfAliveHeroes(false)
	local contestingEnemies = ContestingEnemies(roshanLocation)
	local aliveAllies = {}
	for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES)) do
		if allyHero:IsAlive() then
			table.insert(aliveAllies, allyHero)
		end
	end
	isRoshanAlive = Fu.IsRoshanAlive()
	if isRoshanAlive and not wasRoshanAlive then
		roshanAliveSince = DotaTime()
		wasRoshanAlive = true
	elseif not isRoshanAlive then
		roshanAliveSince = 0
		wasRoshanAlive = false
	end
	-- Re-checked every think. A team that was strong enough once is not strong enough for the rest of the game.
	hasEnoughDps = Fu.HasEnoughDPSForRoshan(aliveAllies)
	if Fu.GetEnemiesAroundAncient(bot, 2000) > 2 or Fu.GetHP(GetAncient(bot:GetTeam())) < 0.6 then
		return Ret(BOT_MODE_DESIRE_NONE, "base-threat")
	end
	-- A human's danger ping at the pit called Roshan off (#222, game 251: the four X-pinged bots backed off for about
	-- 2 s, and three of them were in this mode again 7 s after the ping): the whole team stays off him for 60 s, unless
	-- a human calls him again, which ends the call-off before the check below. Shows as [SHy-ROSH] ... why=human-off.
	if HumanOrders.RoshCalledOff() then
		return Ret(BOT_MODE_DESIRE_NONE, "human-off")
	end
	-- A human called this bot to the Tormentor (#222): no Roshan gather meanwhile, unless he is already hurt.
	if HumanOrders.TormentorCalled(bot) and not (Fu.Utils.IsValidUnit(roshan) and Fu.GetHP(roshan) < 0.9) then
		return Ret(BOT_MODE_DESIRE_NONE, "human-tormentor")
	end
	-- The human's Roshan call (#222, bots/lib/systems/human_orders.lua). A Roshan ping the team agreed with (the request
	-- checks - too early, outnumbered, too few alive - ran when it was made) still needs the damage and a safe pit, as
	-- before; an insisted ping or `!rosh` goes anyway. Before the early-game and window checks below.
	-- Its desire is the order's (HumanOrders.RoshCalled: a request 0.75, a forced call 0.97, above the team's own gather
	-- at 0.96; game 078), passed as the call so GetDesire does not clamp it to VERYHIGH (0.6), as it did to the 0.95
	-- this returned before.
	local roshCall, roshOrderDesire = false, nil
	-- A human call also counts while Roshan may be up (8-11 min after his death), not only after the 11 minutes
	-- Fu.IsRoshanAlive waits (game 082).
	if isRoshanAlive or HumanOrders.RoshanMaybeUp() then
		roshCall, roshOrderDesire = HumanOrders.RoshCalled(bot)
	end
	if roshCall == "order" or roshCall == "ping" and hasEnoughDps and IsRoshanEngageSafe(roshanLocation, false) then
		-- A ping that joins the bots' own running gather (#306) does not lower it from the team call's 0.96 to the
		-- request's 0.75, under a 0.80 push.
		if roshCall == "ping" and type(roshOrderDesire) == "number" and bot:GetActiveMode() == BOT_MODE_ROSHAN then
			roshOrderDesire = math.max(roshOrderDesire, 0.96)
		end
		return Ret(0.95, roshCall, roshOrderDesire)
	end
	-- The wave watch picked this bot out of the gather for an enemy wave walking to our T1/T2 (#333, game 100 t=1564-1597:
	-- five Radiant bots gathered for Roshan while the top T2 took the wave alone). It picks one only before the take
	-- and while the rest still make the gather's minimum (WaveWatch.Rules.RoshanSpare). A human's call above still wins.
	-- Shows as [SHy-ROSH] ... why=wave-claim.
	if require(GetScriptDirectory() .. "/lib/systems/wave_watch").HeldBy(bot) ~= nil then
		return Ret(BOT_MODE_DESIRE_NONE, "wave-claim")
	end
	-- Heroes under 1.75 x Roshan's 3 s damage (the Slam counted) are not the take's strength (#87, the maintainer's
	-- decision of 2026-12-28: "yes exclude bots with HP under 1.75x roshan 3s damage from power calculation"; headless 308
	-- t=2158: a finishing call at Roshan 60% with heroes at 24-40% HP, Wisp and Techies died). bot._roshLow: their names,
	-- for the call / drop line's low=.
	local alliesInPit, lowNames = require(GetScriptDirectory() .. "/lib/systems/roshan_window").TakeStrengthCount(
		Fu.GetAlliesNearLoc(roshanLocation, 1600),
		roshan
	)
	bot._roshLow = lowNames
	roshRatioNow = RoshanHpSeen()
	local roshLow = roshRatioNow ~= nil and roshRatioNow < 0.8
	-- Early game: no fresh pit. Only stay if Roshan is already low and allies are in it.
	if Fu.IsEarlyGame() and not (roshLow and alliesInPit >= 2 and IsRoshanEngageSafe(roshanLocation, true)) then
		return Ret(BOT_MODE_DESIRE_NONE, "early-game")
	end
	-- Nobody acked this bot's last call: off for 30s, finishing included (game 015, 57:00:
	-- Medusa stayed in a "finishing" Roshan alone and hit him solo while the rest pushed).
	if DotaTime() < (bot._roshNoAckUntil or -999) then
		return Ret(BOT_MODE_DESIRE_NONE, "nobody-acked")
	end
	-- Split defence (#294, bots/lib/systems/defend_split.lua, maintainer 2026-12-23): a bot the base assignment gave a
	-- creep-only rim leaves the take (the others keep taking Roshan), and the take is dropped when enemy heroes are seen
	-- at our base rims and Roshan can't be killed before the building they push falls. A human's Roshan call above
	-- still wins. Logs [SHy-ROSH] split-yield, base-drop, base-keep.
	local splitYield = require(GetScriptDirectory() .. "/lib/systems/defend_split").RoshanYield(bot, isRoshanAlive)
	if splitYield ~= nil then
		return Ret(BOT_MODE_DESIRE_NONE, splitYield)
	end
	if roshLow then
		local safeFinish, finishWhy = IsRoshanEngageSafe(roshanLocation, true)
		-- Finishing needs company in the pit, unless he can finish Roshan alone in about 5s.
		local secondsPerAttack = bot:GetSecondsPerAttack()
		local myDps = (secondsPerAttack ~= nil and secondsPerAttack > 0)
				and bot:GetAttackDamage() / secondsPerAttack * 0.5
			or 0
		local soloFinish = Fu.Utils.IsValidUnit(roshan) and roshan:GetHealth() <= myDps * 5
		-- Two hitters at least (#12, game 048 29:10: two allies TP'd out and Sniper and Ringmaster were left to
		-- finish it): allies next to Roshan, not only somewhere in the pit.
		local alliesAtRoshan = Fu.Utils.IsValidUnit(roshan)
				and require(GetScriptDirectory() .. "/lib/systems/roshan_window").TakeStrengthCount(
					Fu.GetAlliesNearLoc(roshan:GetLocation(), 900),
					roshan
				)
			or alliesInPit
		-- Allies stepped out of his hits (their step-out, or a rotation) within FINISH_HITTER_RANGE still hit him (game
		-- 132 t=3965: Visage dropped few-hitters at 58% while Techies and Shadow Demon had stepped out).
		local steppedOut = roshanLocation ~= nil
				and require(GetScriptDirectory() .. "/lib/systems/roshan_window").SteppedOutNear(
					bot,
					Fu.Utils.IsValidUnit(roshan) and roshan:GetLocation() or roshanLocation,
					RoshanRules.FINISH_HITTER_RANGE,
					900
				)
			or 0
		alliesAtRoshan = alliesAtRoshan + steppedOut
		-- Low Roshan and no enemy hero near the pit (RoshanRules.FinishClear, #12 game 088: t=1347 Radiant at 34% and
		-- t=1724 Dire at 18% dropped as few-hitters, t=1352 and t=1727 as finish-unsafe(pit=1 foes=0), while the heroes
		-- he had hit stood 700-2000 from the pit after a step-out): allies within RoshanRules.FINISH_HITTER_RANGE count
		-- as hitters and as the group in the pit.
		local pitGroup = alliesInPit
		local clearSrc, clearAllies, clearFoes = nil, 0, 0
		if roshanLocation ~= nil and (alliesAtRoshan < 2 or pitGroup < 2) then
			local foesNear = #(Fu.GetLastSeenEnemiesNearLoc(roshanLocation, 1600) or {})
			if RoshanRules.FinishClear(roshRatioNow, foesNear) then
				local center = Fu.Utils.IsValidUnit(roshan) and roshan:GetLocation() or roshanLocation
				local wide = require(GetScriptDirectory() .. "/lib/systems/roshan_window").TakeStrengthCount(
					Fu.GetAlliesNearLoc(center, RoshanRules.FINISH_HITTER_RANGE),
					roshan
				)
				if wide >= 2 then
					clearSrc = pitGroup < 2 and "safe" or "hitters"
					clearAllies, clearFoes = wide, foesNear
					alliesAtRoshan = math.max(alliesAtRoshan, wide)
					pitGroup = math.max(pitGroup, wide)
				end
			end
		end
		-- An ally already hitting a clear, low Roshan (a human counts: game 095 t=3819, the bots dropped
		-- finish-no-dps at 19% with hitting=1, Dark Willow, who then took him alone at 17% HP): the bots within
		-- RoshanRules.FINISH_HELP_RANGE come back and finish (#306).
		if
			clearSrc == nil
			and pitGroup < 2
			and not soloFinish
			and roshanLocation ~= nil
			and Fu.Utils.IsValidUnit(roshan)
			and GetUnitToLocationDistance(bot, roshanLocation) <= RoshanRules.FINISH_HELP_RANGE
		then
			local foesNear = #(Fu.GetLastSeenEnemiesNearLoc(roshanLocation, 1600) or {})
			if RoshanRules.FinishClear(roshRatioNow, foesNear) then
				local hitting = 0
				for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
					if allyHero ~= nil and allyHero:IsAlive() and allyHero:GetAttackTarget() == roshan then
						hitting = hitting + 1
					end
				end
				if hitting >= 1 then
					clearSrc, clearAllies, clearFoes = "ally-hitting", hitting, foesNear
					pitGroup = 2
					alliesAtRoshan = math.max(alliesAtRoshan, 2)
				end
			end
		end
		-- Roshan walked out of our vision while low (RoshanRules.ChaseFinishKeeps, game 188 t=1516-1519: the day / night
		-- change took him to the other pit at 30%; few-hitters, then finish-unsafe(pit=0 foes=0) counted the empty clock
		-- pit). The finish keeps and the group walks to the take location after him.
		local fewHitters = safeFinish and alliesAtRoshan < 2 and pitGroup >= 2 and not soloFinish
		local finishes = safeFinish and (pitGroup >= 2 or soloFinish)
		if (fewHitters or not finishes) and not Fu.Utils.IsValidUnit(roshan) then
			local seen = (Fu.Utils.GameStates.roshSeenHp or {})[GetTeam()]
			local foesNear = 0
			local foeChecks = { bot:GetLocation() }
			if roshanLocation ~= nil then
				table.insert(foeChecks, roshanLocation)
			end
			if seen ~= nil and seen.loc ~= nil then
				table.insert(foeChecks, seen.loc)
			end
			for _, loc in ipairs(foeChecks) do
				foesNear = math.max(foesNear, #(Fu.GetLastSeenEnemiesNearLoc(loc, 1600) or {}))
			end
			local chaseState = {
				seen = false,
				roshRatio = seen ~= nil and seen.ratio or nil,
				age = seen ~= nil and DotaTime() - seen.at or nil,
				foesNear = foesNear,
				alliesNear = #(Fu.GetAlliesNearLoc(bot:GetLocation(), RoshanRules.FINISH_HITTER_RANGE) or {}),
			}
			local chaseKeep = RoshanRules.ChaseFinishKeeps(chaseState)
			if chaseKeep then
				if DotaTime() >= (bot._roshChaseLogAt or -999) then
					bot._roshChaseLogAt = DotaTime() + 5
					RoshLog(
						"drop-skip why=safe-finish was=%s roshHp=%.2f age=%.0f allies=%d foes=%d dist=%d",
						fewHitters and "few-hitters" or tostring(safeFinish and "finish-no-dps" or finishWhy),
						chaseState.roshRatio,
						chaseState.age,
						chaseState.alliesNear,
						foesNear,
						roshanLocation ~= nil and math.floor(GetUnitToLocationDistance(bot, roshanLocation)) or -1
					)
				end
				local chaseDesire = RemapValClamped(chaseState.roshRatio, 0.8, 0.0, 0.9, 1.0)
				return Ret(chaseDesire, "finishing", chaseDesire)
			end
		end
		if fewHitters then
			return Ret(BOT_MODE_DESIRE_NONE, "few-hitters")
		end
		if steppedOut > 0 and safeFinish and DotaTime() >= (bot._roshSteppedLogAt or -999) then
			bot._roshSteppedLogAt = DotaTime() + 10
			RoshLog("hitters-stepped-out counted=%d atRoshan=%d roshHp=%.2f", steppedOut, alliesAtRoshan, roshRatioNow)
		end
		if safeFinish and (pitGroup >= 2 or soloFinish) then
			if clearSrc ~= nil then
				LogFinishClear(clearSrc, clearAllies, clearFoes)
			end
			-- Passed as the call: GetDesire clamped this to VERYHIGH (0.6) before, so a 0.80 advantage push took the
			-- group out of a 49% Roshan (game 095 t=3804 `call desire=0.60 why=finishing`, #306).
			local finishDesire = RemapValClamped(roshRatioNow, 0.8, 0.0, 0.9, 1.0)
			return Ret(finishDesire, "finishing", finishDesire)
		end
		-- Contested / unsafe finish — do not suicide into the pit.
		return Ret(BOT_MODE_DESIRE_NONE, safeFinish and "finish-no-dps" or finishWhy)
	end
	-- A committed take with the group in the pit keeps going on pit control (the finishing check),
	-- not the fresh-take numbers: at 56:59 a committed 5-man take on full-HP Roshan was dropped
	-- by everyone at once as enemies4(missing=1).
	local committedNow = bot._roshCommitUntil ~= nil and DotaTime() < bot._roshCommitUntil
	-- The commit lasted 25s; after that a group already hitting Roshan in the pit fell back to the
	-- fresh-take numbers and left (game 036, 21:06, drop why=even(5v5) dist=69-299). Extend it
	-- while 3+ allies are in the pit, 2+ are hitting Roshan and no enemy hero is seen near it.
	if committedNow and alliesInPit >= 3 and Fu.Utils.IsValidUnit(roshan) then
		local hitting = 0
		local RoshanRotate = require(GetScriptDirectory() .. "/lib/systems/roshan_rotate")
		for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
			-- A hitter rotating out of Roshan's reach still counts for a few seconds (#404, roshan_rotate.lua).
			if
				allyHero ~= nil
				and allyHero:IsAlive()
				and (allyHero:GetAttackTarget() == roshan or RoshanRotate.RecentlyOut(allyHero))
			then
				hitting = hitting + 1
			end
		end
		if
			hitting >= 2
			and #(Fu.GetEnemiesNearLoc(roshanLocation, 1600) or {}) == 0
			and bot._roshCommitUntil - DotaTime() < 8
		then
			bot._roshCommitUntil = DotaTime() + 10
			if DotaTime() >= (bot._roshExtendLogAt or -999) then
				bot._roshExtendLogAt = DotaTime() + 10
				RoshLog(
					"commit-extend hitting=%d inPit=%d roshHp=%.2f",
					hitting,
					alliesInPit,
					roshan:GetHealth() / math.max(roshan:GetMaxHealth(), 1)
				)
			end
		end
	end
	-- Another bot's drop holds the team's new calls (RoshanRules.TeamDropUntil, #12 game 099): no team-call, no fresh
	-- call. A finish and a human's order were answered above. A committed take goes on only while 2+ allies already
	-- hit Roshan (RoshanRules.TeamDropKeepsCommit); else the drop ends this bot's commit too (#12 game 100 t=2258-2282:
	-- Lina's team-drop-hold until=2278, but Death Prophet and Dark Willow, still committed, called why=kill-window at
	-- 2264 and walked out of the push window to a take that dropped few-hitters at roshHp 0.75).
	if require(GetScriptDirectory() .. "/lib/systems/roshan_window").TeamDropLeft(GetTeam()) > 0 then
		local hitting = 0
		if committedNow and Fu.Utils.IsValidUnit(roshan) then
			for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
				if allyHero ~= nil and allyHero:IsAlive() and allyHero:GetAttackTarget() == roshan then
					hitting = hitting + 1
				end
			end
		end
		if not RoshanRules.TeamDropKeepsCommit(committedNow, hitting) then
			if committedNow then
				bot._roshCommitUntil = nil
				RoshLog("commit-end why=team-drop hitting=%d inPit=%d", hitting, alliesInPit)
			end
			return Ret(BOT_MODE_DESIRE_NONE, "team-drop")
		end
	end
	-- The next enemy base building in reach while their dead stay dead goes first (Push.RoshanWaitsForBaseTarget, #405
	-- game 256 t=5457-5467): no new call (team-call, kill window, timer, Aegis first), so the push takes it and Roshan
	-- comes after. A finish and a human's order were answered above; a committed take and 3+ of ours at the pit go on.
	if
		isRoshanAlive
		and not committedNow
		and alliesInPit < RoshanRules.KILL_WINDOW_PIT_GROUP
		and Push.RoshanWaitsForBaseTarget(bot)
	then
		return Ret(BOT_MODE_DESIRE_NONE, "target-in-reach")
	end
	local safeTake, takeWhy = IsRoshanEngageSafe(roshanLocation, committedNow and alliesInPit >= 3)
	if not safeTake then
		return Ret(BOT_MODE_DESIRE_NONE, takeWhy)
	end
	if alliesAlive < contestingEnemies then
		return Ret(BOT_ACTION_DESIRE_NONE, "outnumbered")
	end
	-- A take that only works because of a kill has to fit in that kill's window. Once the
	-- group has committed at the rally, finish the walk in.
	local committed = bot._roshCommitUntil ~= nil and DotaTime() < bot._roshCommitUntil
	local teamCall = isRoshanAlive and hasEnoughDps and TeamRoshanCall(roshanLocation)
	if not committed then
		local running = teamCall or (bot._roshFitOkAt ~= nil and DotaTime() - bot._roshFitOkAt < 20)
		if running then
			local fits, fitWhy = RunningCallFits(roshanLocation)
			bot._roshFitWhy = fitWhy
			if not fits then
				bot._roshFitOkAt = nil
				bot._roshFitFailUntil = DotaTime() + 15
				return Ret(BOT_MODE_DESIRE_NONE, fitWhy)
			end
		else
			-- A take that just failed the window check is not re-called for 15s; the
			-- call-drop-call churn walked the team toward the pit and back several times.
			if DotaTime() < (bot._roshFitFailUntil or -999) then
				return Ret(BOT_MODE_DESIRE_NONE, "recent-window-fail")
			end
			-- No new call while allies fight deep in the enemy half (AlliesDeepInEnemyHalf, game 069 22:48).
			local deep, deepNames = AlliesDeepInEnemyHalf()
			if deep >= 1 then
				if isRoshanAlive and hasEnoughDps and DotaTime() >= (bot._roshDeepLogAt or -999) then
					bot._roshDeepLogAt = DotaTime() + 20
					RoshLog("hold why=allies-deep n=%d names=%s", deep, deepNames)
				end
				return Ret(BOT_MODE_DESIRE_NONE, "allies-deep")
			end
			local fits, fitWhy = TakeFitsWindow(roshanLocation)
			bot._roshFitWhy = fitWhy
			if not fits then
				if
					(string.find(fitWhy, "walk-long", 1, true) or string.find(fitWhy, "pit-switch", 1, true))
					and DotaTime() >= (bot._roshWalkLogAt or -999)
					and not Fu.IsMeepoClone(bot)
				then
					bot._roshWalkLogAt = DotaTime() + 10
					RoshLog("call-skip %s", fitWhy)
				end
				bot._roshFitFailUntil = DotaTime() + 15
				return Ret(BOT_MODE_DESIRE_NONE, fitWhy)
			end
			bot._roshFitOkAt = DotaTime()
		end
	end
	if teamCall and not bot:WasRecentlyDamagedByAnyHero(2.0) then
		local enemiesHere = bot:GetNearbyHeroes(1000, true, BOT_MODE_NONE) or {}
		-- The team-call answers an ally already in Roshan mode; in a running advantage window it carried the
		-- kill-window pull on to the next bot (game 100 t=2278: Lina's team-call, push-gate why=roshan). Same rule as
		-- the kill-window call below.
		local atPit = #(Fu.GetAlliesNearLoc(roshanLocation, 1600) or {})
		if RoshanRules.KillWindowYieldsToAdvantage(Push.AdvantageActive(GetTeam()), atPit) then
			if DotaTime() >= (bot._roshAdvSkipLogAt or -999) and not Fu.IsMeepoClone(bot) then
				bot._roshAdvSkipLogAt = DotaTime() + 10
				RoshLog("call-skip why=advantage-window src=team-call atPit=%d", atPit)
			end
			return Ret(BOT_MODE_DESIRE_NONE, "advantage-window")
		end
		if #enemiesHere == 0 then
			return Ret(0.96, "team-call", true)
		end
	end
	local killWindowState = KillWindow.Tick()
	-- The kill window stays open until a respawned enemy could be back at the pit.
	local inTransit = KillWindow.EnemiesInTransit(KillWindow.TransitGrace(roshanLocation))
	local killRosh = (killWindowState.fresh >= 1 or inTransit >= 1)
		and isRoshanAlive
		and hasEnoughDps
		and not Fu.IsEarlyGame()
		and DotaTime() > 8 * 60
	-- Hold a kill-window call for 8s: the fresh-kill / in-transit counts flicker, and a call
	-- dropped as "too-early-no-kill" two seconds later was re-called five seconds after that.
	if killRosh then
		bot._roshKillLatchUntil = DotaTime() + 8
	elseif isRoshanAlive and hasEnoughDps and DotaTime() < (bot._roshKillLatchUntil or -999) then
		killRosh = true
	end
	if hasHumanInTeam == nil then
		hasHumanInTeam = Fu.Utils.IsHumanPlayerInTeam(GetTeam())
	end
	if hasHumanInTeam and not killRosh then
		if Fu.IsEarlyGame() then
			return Ret(BOT_ACTION_DESIRE_NONE, "early-game")
		end
		if DotaTime() < humanInviteCooldownUntil then
			return Ret(BOT_ACTION_DESIRE_NONE, "human-cooldown")
		end
		-- A Roshan ping the team agreed with, an insisted one or `!rosh` (#222, bots/lib/systems/human_orders.lua).
		local isPingAtRoshan = HumanOrders.RoshCalled(bot)
		if not isPingAtRoshan then
			-- Soft invite without shouting: quiet staging desire only while safe.
			-- Old behavior announced then dropped after 15s — looked like false invites.
			if Fu.IsRoshanAlive() and hasEnoughDps then
				if humanInviteStartTime == 0 then
					humanInviteStartTime = DotaTime()
				end
				local inviteAge = DotaTime() - humanInviteStartTime
				if inviteAge < humanInviteDuration then
					return Ret(BOT_MODE_DESIRE_LOW, "human-invite")
				else
					humanInviteStartTime = 0
					humanInviteCooldownUntil = DotaTime()
						+ (Fu.IsModeTurbo() and humanInviteCooldownTurbo or humanInviteCooldown)
					return Ret(BOT_MODE_DESIRE_NONE, "human-invite-expired")
				end
			else
				humanInviteStartTime = 0
			end
		else
			humanInviteStartTime = 0
			humanInviteCooldownUntil = 0
		end
	end
	if isRoshanAlive and hasEnoughDps then
		if DotaTime() < (Fu.IsModeTurbo() and 15 * 60 or 20 * 60) and not killRosh then
			return Ret(BOT_MODE_DESIRE_NONE, "too-early-no-kill")
		end
		local timeFactor = RemapValClamped(DotaTime(), roshanAliveSince, roshanAliveSince + 2.5 * 60, 1, 2)
		local desire = RemapValClamped(GetRoshanDesire() * timeFactor, 0, 1, 0, BOT_MODE_DESIRE_ABSOLUTE)
		local alliesNearPit = Fu.GetAlliesNearLoc(roshanLocation, 1600)
		if #alliesNearPit >= 4 then
			desire = 0.9
		end
		local isPushingHighGround = Fu.Utils.IsTeamPushingSecondTierOrHighGround(bot)
		if isPushingHighGround and #alliesNearPit < 3 then
			desire = desire * 0.6
		end
		local why = "timer"
		-- Creep pressure (#12, maintainer idea 2026-11-22): our waves at their T3 or deeper pull their heroes home;
		-- +0.1 per lane, at most +0.2, after every check above. The applied value is what the line prints (the
		-- non-call desire is clamped to VERYHIGH below and in GetDesire).
		local pressureLanes, pressureNames = Push.CreepPressureLanes()
		if pressureLanes >= 1 then
			local before = Clamp(desire, 0, BOT_MODE_DESIRE_VERYHIGH)
			desire = desire + PushRules.CreepPressureBonus(pressureLanes)
			local applied = Clamp(desire, 0, BOT_MODE_DESIRE_VERYHIGH) - before
			if
				(pressureLanes ~= bot._roshPressureLanes or DotaTime() >= (bot._roshPressureLogAt or -999))
				and not Fu.IsMeepoClone(bot)
			then
				bot._roshPressureLanes = pressureLanes
				bot._roshPressureLogAt = DotaTime() + 20
				RoshLog(
					"pressure lanes=%d which=%s bonus=%.2f desire=%.2f",
					pressureLanes,
					pressureNames,
					applied,
					desire
				)
			end
			why = "timer+pressure"
		else
			bot._roshPressureLanes = 0
		end
		-- Roshan first (#12, maintainer 2026-11-22): every enemy alive, their base open, Roshan up: a gather call (the
		-- same 0.92 as a kill-window take, so the push yields in push.lua), also while the team is on the high ground,
		-- which is what it replaces. The fit above already passed (numbers, group HP, tanking).
		if
			aegisFirstNow
			and not killRosh
			and DotaTime() - (bot._finishTowerAt or -999) > 2
			and not bot:WasRecentlyDamagedByAnyHero(2.0)
			and #(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) == 0
		then
			return Ret(0.92, "aegis-first", true)
		end
		-- A running advantage window keeps the team on its push (RoshanRules.KillWindowYieldsToAdvantage, #12 game
		-- 100 t=2265-2332) unless 3+ of ours are already at the pit. Line (every 10s at most): call-skip why=advantage-window.
		if killRosh and RoshanRules.KillWindowYieldsToAdvantage(Push.AdvantageActive(GetTeam()), #alliesNearPit) then
			if DotaTime() >= (bot._roshAdvSkipLogAt or -999) and not Fu.IsMeepoClone(bot) then
				bot._roshAdvSkipLogAt = DotaTime() + 10
				RoshLog("call-skip why=advantage-window atPit=%d desire=%.2f", #alliesNearPit, desire)
			end
			return Ret(BOT_MODE_DESIRE_NONE, "advantage-window")
		end
		if killRosh then
			local floor = BOT_MODE_DESIRE_VERYHIGH
			if desire < floor then
				KillWindow.LogRosh(bot, desire, floor, killWindowState)
				desire = floor
			end
			why = "kill-window"
			-- A take that fits the kill's window (checked above) is a call the team should answer (#12, game 067
			-- 32:11: the four callers sat at 0.60 under a 0.99 kill push and nobody walked; game 066: 7 calls dropped
			-- nobody-acked). Out of a fight it goes in as a gather call (0.96, above the 0.91 kill push; the push
			-- yields to it in push.lua). Not while the team pushes the T2 / high ground away from the pit, not with every
			-- enemy dead (#87's wipe push stays above Roshan: game 045, Dire left a 3-vs-0 push for Roshan), and not while
			-- this bot finishes a tower (push.lua sets _finishTowerAt).
			if
				not (isPushingHighGround and #alliesNearPit < 3)
				and Fu.GetNumOfAliveHeroes(true) > 0
				and DotaTime() - (bot._finishTowerAt or -999) > 2
				and not bot:WasRecentlyDamagedByAnyHero(2.0)
				and #(bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE) or {}) == 0
			then
				return Ret(0.92, why, true)
			end
		end
		return Ret(Clamp(desire, 0, BOT_MODE_DESIRE_VERYHIGH), why)
	end
	return Ret(BOT_ACTION_DESIRE_NONE, isRoshanAlive and "no-dps" or "rosh-dead")
end
local rallyOffset = 900
local pitAttackDistance = 300
function Think()
	if OhaCastGuard ~= nil and OhaCastGuard(GetBot()) then
		return
	end
	if not bot:IsAlive() or Fu.CanNotUseAction(bot) then
		return
	end
	if Fu.Item.TryPickupRoshanDrop(bot) then
		return
	end
	-- RoshanWindow.TakeLocation (#12 game 105 fix A.1); src= on the gather-out line.
	local roshanLocation, roshanLocSrc = require(GetScriptDirectory() .. "/lib/systems/roshan_window").TakeLocation(bot)
	if roshanLocation == nil then
		return
	end
	if Fu.ShouldLeaveRoshanFight(bot) then
		local away = Fu.AdjustLocationWithOffsetTowardsFountain(roshanLocation, 1600)
		bot:Action_MoveToLocation(away)
		return
	end
	-- The step-out keeps Roshan mode (RoshanRules.StepOutDesire, game 132 fix): out of his hits toward our fountain for
	-- its 3s, then back to the take.
	if DotaTime() < (bot._roshStepOutUntil or -999) then
		bot:Action_MoveToLocation(
			Fu.AdjustLocationWithOffsetTowardsFountain(roshanLocation, RoshanRules.STEP_OUT_OFFSET)
		)
		return
	end
	if bot._roshDipActive then
		local dipLocation = Fu.AdjustLocationWithOffsetTowardsFountain(roshanLocation, 300)
		bot:Action_MoveToLocation(dipLocation)
		return
	end
	-- Rotate (#404, game 132): a hurt hitter Roshan is hitting stands out of his reach for a few seconds, then comes
	-- back to hit when he has turned to someone else ([SHy-ROSH] rosh-rotate ... out=yes).
	local RoshanRotate = require(GetScriptDirectory() .. "/lib/systems/roshan_rotate")
	if DotaTime() < (bot._roshRotateUntil or -999) then
		bot:Action_MoveToLocation(RoshanRotate.Spot(Fu, roshanLocation, roshan))
		return
	end
	if not Fu.Utils.IsValidUnit(roshan) then
		FindRoshan()
	end
	local distanceToPit = GetUnitToLocationDistance(bot, roshanLocation)
	local isInPit = distanceToPit <= pitAttackDistance
	local finishing = Fu.Utils.IsValidUnit(roshan) and Fu.GetHP(roshan) < 0.9
	-- Roshan unseen after a low reading (all hitters stepped out, game 135 t=1990): still finishing, not a new take.
	local keepTake = RoshanRotate.KeepTake(Fu, bot, roshan, roshanLocation)
	finishing = finishing or keepTake
	local safe = IsRoshanEngageSafe(roshanLocation, finishing)
	local function MoveToPit()
		bot:Action_MoveToLocation(roshanLocation)
	end
	local function AttackRoshanOrMove()
		if isInPit and Fu.Utils.IsValidUnit(roshan) and Fu.CanBeAttacked(roshan) then
			if require(GetScriptDirectory() .. "/lib/systems/roshan_spells").Think(bot, roshan) then
				return
			end
			bot:Action_AttackUnit(roshan, true)
		else
			MoveToPit()
		end
	end
	local rally = Fu.AdjustLocationWithOffsetTowardsFountain(roshanLocation, rallyOffset)
	local pitAllies = Fu.GetAlliesNearLoc(roshanLocation, 700) or {}
	local pitCount = 0
	for _, ally in pairs(pitAllies) do
		if Fu.IsValidHero(ally) and ally:IsAlive() and not ally:IsIllusion() then
			pitCount = pitCount + 1
		end
	end
	local now = DotaTime()
	-- After this bot's drop (nobody-acked, weak-group, commit-fit: bot._roshNoAckUntil), or while GetDesire's last answer
	-- was 0, decide nothing here and walk out (#12). The engine keeps the mode until another mode's desire is higher,
	-- and Think can run before GetDesire answers again: game 087 printed `drop why=weak-group` 47 times in 1147-1151;
	-- game 088 printed drops twice in a second (t=1178 abyssal_underlord commit-fit, t=1596 rubick and winter_wyvern,
	-- t=1727 dark_willow weak-group) and Sven committed 3/3 at t=1736, one second after all five Radiant bots dropped as
	-- base-threat. The old guard keyed on bot._roshWhy == "nobody-acked", which only GetDesire sets. A human's Roshan
	-- order still gets through: GetDesire answers it above 0 (bot._roshWhy is then "order" or "ping").
	local humanOrder = bot._roshWhy == "order" or bot._roshWhy == "ping"
	local dropped = now < (bot._roshNoAckUntil or -999)
	local answeredZero = now - (bot._roshFinalAt or -999) <= 2 and (bot._roshFinal or 0) <= 0
	-- A commit-fit drop under a human order used to skip this hold (why stays "order"), so the drop line repeated
	-- (game 092: 119 times, 12 in one second) and the bots stood at the pit. The hold walks them out either way.
	local commitFitHold = now < (bot._roshCommitFitHold or -999)
	-- A human Roshan order (a ping, an insisted ping, `!rosh`) made after the hold started ends the hold (#306, game
	-- 095: the drop at t=1866 held all four bots for 20s and the forced order at t=1868 kept them in Roshan mode, so
	-- the hold walked them home). The gather and the fit run again with the human counted; a failed fit then ends
	-- the order with the too-weak reply, and the mode ends.
	if commitFitHold and humanOrder then
		local order = HumanOrders.ForBot(bot)
		if
			order ~= nil
			and order.kind == "rosh"
			and (order.startedAt or -999) > (bot._roshCommitFitHoldFrom or 999999)
		then
			RoshLog("think-hold-end why=new-order id=%s tier=%s", tostring(order.id), tostring(order.tier))
			bot._roshCommitFitHold = nil
			bot._roshNoAckUntil = nil
			bot._roshDropKey = nil
			commitFitHold = false
			dropped = false
		end
	end
	if commitFitHold or (not humanOrder and (dropped or answeredZero)) then
		-- A 0 answer can be short (a 3s step-out while Roshan hits this bot): the take's commit stays, so the gather
		-- does not restart into the fresh-take numbers when the bot comes back. Only its own drop ends the commit.
		if dropped or commitFitHold then
			bot._roshCommitUntil = nil
		end
		if now >= (bot._roshHoldLogAt or -999) then
			bot._roshHoldLogAt = now + 10
			RoshLog(
				"think-hold why=%s last=%s left=%.0f",
				commitFitHold and "commit-fit" or (dropped and "dropped" or "desire0"),
				tostring(bot._roshWhy),
				-- Seconds left of the hold that runs; 0 for desire0 (no hold: cursor review fix A.7).
				math.max(
					0,
					commitFitHold and bot._roshCommitFitHold - now or (dropped and bot._roshNoAckUntil - now) or 0
				)
			)
		end
		-- Out of the pit once, to a fixed spot, then stand (#306, game 095 31:11: a 400-unit step from the bot's own
		-- spot every think, for the 20s hold, walked the team most of the way to the fountain while the mode stayed
		-- Roshan: `[SHy-HOMEWALK] ... mode=roshan/0.97`).
		local holdOut = Fu.AdjustLocationWithOffsetTowardsFountain(roshanLocation, RoshanRules.HOLD_OUT_OFFSET)
		if distanceToPit < RoshanRules.HOLD_OUT_OFFSET - 100 and GetUnitToLocationDistance(bot, holdOut) > 150 then
			bot:Action_MoveToLocation(holdOut)
		else
			bot:Action_ClearActions(false)
		end
		return
	end
	-- Low Roshan and no enemy hero near the pit (RoshanRules.FinishClear, #12 game 088): allies within
	-- RoshanRules.FINISH_HITTER_RANGE of the pit count as the group, so the heroes he stepped out from do not turn the
	-- finish back into a gather (whose weak-group drop ended Dire's take at t=1727 with Roshan at 19%).
	if finishing and safe and pitCount < 2 then
		local foesNear = #(Fu.GetLastSeenEnemiesNearLoc(roshanLocation, 1600) or {})
		if RoshanRules.FinishClear(roshRatioNow, foesNear) then
			local wide = 0
			for _, ally in pairs(Fu.GetAlliesNearLoc(roshanLocation, RoshanRules.FINISH_HITTER_RANGE) or {}) do
				if Fu.IsValidHero(ally) and ally:IsAlive() and not ally:IsIllusion() then
					wide = wide + 1
				end
			end
			if wide >= 2 then
				LogFinishClear("think", wide, foesNear)
				pitCount = wide
			elseif Fu.Utils.IsValidUnit(roshan) then
				-- An ally (a human too) is hitting him alone: go and help finish (#306, as in GetDesireHelper).
				for _, allyHero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
					if
						allyHero ~= nil
						and allyHero ~= bot
						and allyHero:IsAlive()
						and allyHero:GetAttackTarget() == roshan
					then
						LogFinishClear("think-ally-hitting", wide, foesNear)
						pitCount = 2
						break
					end
				end
			end
		end
	end
	-- Fight is already going with a group in the pit. Join it.
	-- A hitter that stepped out of Roshan's reach (rotate or step-out) still counts for RoshanRotateRules.GRACE seconds
	-- (#404, game 132).
	if finishing and safe and pitCount + RoshanRotate.SteppedOut(Fu, roshanLocation) >= 2 then
		AttackRoshanOrMove()
		return
	end
	-- A gank on the rally must not leave them idle. Fight if the local fight is ours,
	-- otherwise step toward the fountain instead of holding the spot.
	local function RallyThreat()
		local enemy = nil
		local enemyDist = 1200
		local near = Fu.GetEnemyList(bot, 1200) or {}
		for _, hero in pairs(near) do
			if Fu.IsValidHero(hero) then
				local dist = GetUnitToUnitDistance(bot, hero)
				if dist < enemyDist then
					enemy = hero
					enemyDist = dist
				end
			end
		end
		local seenLoc = nil
		local seenDist = 1400
		for _, pid in pairs(GetTeamPlayers(GetOpposingTeam())) do
			if IsHeroAlive(pid) then
				local info = GetHeroLastSeenInfo(pid)
				local spot = info and info[1]
				if spot ~= nil and spot.time_since_seen < 2.5 then
					local dist = GetUnitToLocationDistance(bot, spot.location)
					if dist < seenDist then
						seenLoc = spot.location
						seenDist = dist
					end
				end
			end
		end
		local hit = bot:WasRecentlyDamagedByAnyHero(2.0)
		if enemy == nil and seenLoc == nil and not hit then
			return false
		end
		local allies = #(Fu.GetAlliesNearLoc(bot:GetLocation(), 1200) or {})
		if allies < 1 then
			allies = 1
		end
		local threats = #near
		if seenLoc ~= nil then
			threats = math.max(threats, 1)
		end
		local run = threats > allies or not Fu.WeAreStronger(bot, 1200)
		-- A hero only seen 1200-1400 away who is no threat does not stop the walk or restart the gather (#404 game 253,
		-- RoshanRallyRules.Act). Line: [SHy-ROSH] rally-threat act= (per bot when the act changes, else every 5 s).
		local act, restart = require(GetScriptDirectory() .. "/lib/systems/roshan_rally_rules").Act({
			enemyNear = enemy ~= nil,
			seenNear = seenLoc ~= nil,
			seenDist = seenDist,
			hit = hit,
			run = run,
		})
		local sinceRallyLog = DotaTime() - (bot._roshRallyLogAt or -999)
		if sinceRallyLog >= 5 or (act ~= bot._roshRallyAct and sinceRallyLog >= 1) then
			bot._roshRallyAct = act
			bot._roshRallyLogAt = DotaTime()
			RoshLog(
				"rally-threat act=%s enemyDist=%d seenDist=%d hit=%s threats=%d allies=%d run=%s",
				act,
				enemy ~= nil and math.floor(enemyDist) or -1,
				seenLoc ~= nil and math.floor(seenDist) or -1,
				tostring(hit),
				threats,
				allies,
				tostring(run)
			)
		end
		if not restart then
			return false
		end
		bot._roshThinkAt = DotaTime() - 4
		if run then
			local away = Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 700)
			if enemy ~= nil then
				away = Fu.VectorAway(bot:GetLocation(), enemy:GetLocation(), 600)
				away = (away + Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 400)) / 2
			elseif seenLoc ~= nil then
				away = Fu.VectorAway(bot:GetLocation(), seenLoc, 600)
			end
			bot:Action_MoveToLocation(away)
			return true
		end
		if enemy ~= nil then
			if enemyDist <= bot:GetAttackRange() + 150 then
				bot:Action_AttackUnit(enemy, true)
			else
				bot:Action_MoveToLocation(enemy:GetLocation())
			end
			return true
		end
		if seenLoc ~= nil or hit then
			bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 400))
			return true
		end
		return false
	end
	if RallyThreat() then
		return
	end
	-- Hold the fountain side until the living team is in the ring, then go in together.
	-- Two at the rally used to count as ready, so the rest never had to arrive.
	-- A gap of more than 3s out of Roshan mode restarts the gather, but not during a commit: game
	-- 017, 41:42, Doom, Lich, Mirana and Medusa committed 4/4, Doom left the mode for a few
	-- seconds in the pit, the restart wiped his commit and acks, and 4s later he dropped the take
	-- as a weak group with Lich counted as declined (then Lich did the same to Doom and Mirana).
	local stillCommitted = bot._roshCommitUntil ~= nil and now < bot._roshCommitUntil
	if bot._roshGatherAt == nil or (now - (bot._roshThinkAt or 0) > 3 and not stillCommitted) then
		bot._roshGatherAt = now
		bot._roshCommitUntil = nil
		bot._roshAckSet = {}
		bot._roshArmorPending = false
	end
	bot._roshThinkAt = now
	bot._roshAckSet = bot._roshAckSet or {}
	-- (A drop of this bot holds Think above: the think-hold guard.)
	local grouped, pending, required, declined, coming =
		RoshanGather(roshanLocation, now - bot._roshGatherAt, bot._roshAckSet)
	local elapsed = now - bot._roshGatherAt
	-- Nobody else acked: drop the call (no solo Roshan) and do not re-call for 30s.
	if elapsed >= ACK_GRACE and required < 2 and not keepTake then
		if now >= (bot._roshNoAckUntil or -999) then
			RoshLog("drop why=nobody-acked declined=%s", #declined > 0 and table.concat(declined, ",") or "-")
		end
		-- A human's call nobody else can join ends with the same answer as the weak-group and commit-fit drops below.
		-- Game 120 t=349-375: an insisted ping at 5:49 sent Dazzle and Templar Assassin, Dazzle left on low HP, Templar
		-- dropped as nobody-acked at t=356, and the human heard nothing until the order timed out at t=375.
		local noAckKey = bot._roshGatherAt or now
		if humanOrder and HumanOrders.RoshCalled(bot) and bot._roshTooWeakKey ~= noAckKey then
			bot._roshTooWeakKey = noAckKey
			pcall(HumanOrders.EndOrder, "too-weak")
			pcall(function()
				bot:ActionImmediate_Chat(HumanOrders.Line("too-weak-roshan"), false)
			end)
			RoshLog("too-weak why=nobody-acked")
		end
		bot._roshNoAckUntil = now + 30
		-- The whole team holds its calls as long (RoshanRules.TeamDropUntil, #12 game 099). Same for the two drops below.
		require(GetScriptDirectory() .. "/lib/systems/roshan_window").NoteTeamDrop(
			GetTeam(),
			"nobody-acked",
			(string.gsub(botName, "npc_dota_hero_", "")),
			30
		)
		-- Stop hitting Roshan alone: the last order (attack) would keep running.
		bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 400))
		return
	end
	-- The allies who acked are not enough to kill Roshan (the desire check counts every living
	-- ally, decliners included): drop and do not re-call for 30s. Not once committed.
	-- A take well under way is kept (RoshanRules.WeakGroupKeeps, game 132 t=3966: Visage dropped weak-group at 58% with
	-- no Dire hero near the pit while two allies had stepped out). Counted once per gather for the log.
	local weakKeep = false
	if
		elapsed >= ACK_GRACE
		and not keepTake
		and not (bot._roshCommitUntil ~= nil and now < bot._roshCommitUntil)
		and not Fu.HasEnoughDPSForRoshan(coming)
		and Fu.Utils.IsValidUnit(roshan)
	then
		local RoshanWindowLib = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
		local steppedOut = RoshanWindowLib.SteppedOutNear(bot, roshanLocation, RoshanRules.FINISH_HITTER_RANGE, nil)
		local foesNear = #(Fu.GetLastSeenEnemiesNearLoc(roshanLocation, 1600) or {})
		local keepWhy
		weakKeep, keepWhy = RoshanRules.WeakGroupKeeps({
			roshRatio = Fu.GetHP(roshan),
			foesNear = foesNear,
			coming = #coming,
			steppedOut = steppedOut,
		})
		if weakKeep and bot._roshWeakKeepKey ~= bot._roshGatherAt then
			bot._roshWeakKeepKey = bot._roshGatherAt
			RoshLog(
				"weak-group-keep why=%s roshHp=%.2f coming=%d steppedOut=%d foes=%d",
				keepWhy,
				Fu.GetHP(roshan),
				#coming,
				steppedOut,
				foesNear
			)
		end
	end
	if
		elapsed >= ACK_GRACE
		and not weakKeep
		and not (bot._roshCommitUntil ~= nil and now < bot._roshCommitUntil)
		and not Fu.HasEnoughDPSForRoshan(coming)
	then
		-- One drop line per call, and one answer to a human's order. Under a human's ping the think-hold above is
		-- skipped, so the line printed every think: game 112 t=1579-1609 printed `drop why=weak-group` 200 times
		-- (12/s) and never answered the human who pinged Roshan at t=1575. The key is the gather, as for the
		-- commit-fit drop below.
		local weakKey = bot._roshGatherAt or now
		if bot._roshDropKey ~= weakKey then
			bot._roshDropKey = weakKey
			RoshLog(
				"drop why=weak-group coming=%d declined=%s",
				#coming,
				#declined > 0 and table.concat(declined, ",") or "-"
			)
			-- A call the team cannot do ends with an answer, as a failed commit-fit does. The first bot to answer
			-- ends the team order, so the others read it gone and stay quiet.
			if humanOrder and HumanOrders.RoshCalled(bot) then
				pcall(HumanOrders.EndOrder, "too-weak")
				if bot._roshTooWeakKey ~= weakKey then
					bot._roshTooWeakKey = weakKey
					pcall(function()
						bot:ActionImmediate_Chat(HumanOrders.Line("too-weak-roshan"), false)
					end)
					RoshLog("too-weak why=weak-group")
				end
			end
		end
		bot._roshNoAckUntil = now + 30
		require(GetScriptDirectory() .. "/lib/systems/roshan_window").NoteTeamDrop(
			GetTeam(),
			"weak-group",
			(string.gsub(botName, "npc_dota_hero_", "")),
			30
		)
		bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 400))
		return
	end
	local othersWalking = pending > 1800
	local minimum = math.min(GatherMinimum(), math.max(required, 1))
	-- Aegis first (every enemy alive): the take goes in with 4 there (or everyone who is coming), not the 2-3 of a kill
	-- window or the 40s cap.
	local minimumCap = 2
	if aegisFirstNow then
		minimum = math.max(minimum, math.min(4, math.max(required, 1)))
		minimumCap = minimum
	end
	local full = required > 0 and grouped >= required
	-- A team-mate's commit pulls this bot in too (#404, game 131 28:35): [SHy-ROSH] commit by=team.
	require(GetScriptDirectory() .. "/lib/systems/roshan_team_commit").Sync(
		bot,
		roshanLocation,
		safe,
		grouped,
		required,
		RoshLog
	)
	local committed = bot._roshCommitUntil ~= nil and now < bot._roshCommitUntil
	-- A short wait lets allies switch into the call. After that, the minimum group goes
	-- in as soon as nobody else is still walking. The old flat 22s wait was where kill
	-- windows ran out and the whole group walked away again.
	local arrived = not othersWalking and grouped >= minimum and elapsed >= 6
	-- Waiting for a straggler would outlast the kill window: go with who is here.
	local windowTight = false
	local left = KillWindow.WindowLeft()
	if othersWalking and grouped >= minimum and left ~= nil then
		local _, _, killTime = TakeTimeNeeded(roshanLocation)
		local window = left + KillWindow.TransitGrace(roshanLocation)
		windowTight = not RoshanRules.WalkFitsWindow(pending / 320, killTime, window)
	end
	local capped = elapsed >= 40 and grouped >= math.min(minimumCap, math.max(required, 1))
	-- The group at the pit has to tank Roshan to half HP (GroupFitAt). A failed fit drops the call once
	-- per gather. The old commit-wait (pending beyond RoshanRules.COMMIT_RANGE, and not a tight window, and not the
	-- 40s cap) could not run: full and arrived already mean nobody is that far.
	local commitFit = finishing and "finishing" or "-"
	local lairHold = false
	if safe and not committed and not finishing and (full or arrived or windowTight or capped) then
		-- Stragglers count only when the gather waits for them (not windowTight, not capped: cursor review fix A.2).
		local fitOk, fitWhy, atPit = GroupFitAt(roshanLocation, not windowTight and not capped)
		commitFit = fitWhy
		local dropWhy, dropKind = "commit-fit " .. tostring(fitWhy), "commit-fit"
		-- No commit whose kill would still run at the pit change (RoshanRules.PitSwitchBlocks, #12 game 105 fix A.1: the
		-- t=1184 commit had 16s to the 20:00 change). A human's order goes anyway.
		if fitOk and not humanOrder then
			local _, _, killTime = TakeTimeNeeded(roshanLocation)
			local switchLeft = RoshanRules.PitSwitchLeft(now)
			if RoshanRules.PitSwitchBlocks(killTime, switchLeft, roshRatioNow) then
				fitOk = false
				dropKind = "pit-switch"
				dropWhy = string.format("pit-switch(kill=%.0f switch=%.0f)", killTime, switchLeft)
			end
		end
		-- No commit while Roshan walks between the lairs (RoshanRules.LairMoveBlocks, #404 game 189 t=1819), unless he
		-- is seen standing at a lair. Not a drop: the gather keeps waiting, so the commit comes once he is there.
		if fitOk and not humanOrder then
			local seenAtLair = Fu.Utils.IsValidUnit(roshan)
				and roshan:CanBeSeen()
				and RoshanRules.AtLair(roshan:GetLocation(), { Fu.Utils.RadiantRoshanLoc, Fu.Utils.DireRoshanLoc })
			if RoshanRules.LairMoveBlocks(now, seenAtLair) then
				lairHold = true
				if now >= (bot._roshLairSkipLogAt or -999) then
					bot._roshLairSkipLogAt = now + 5
					RoshLog(
						"commit-skip why=lair-move since=%.0f seen=%s grouped=%d/%d",
						RoshanRules.SinceLairChange(now) or -1,
						Fu.Utils.IsValidUnit(roshan) and "yes" or "no",
						grouped,
						required
					)
				end
			end
		end
		if not fitOk then
			local key = bot._roshGatherAt or now
			if bot._roshDropKey ~= key then
				bot._roshDropKey = key
				RoshLog("drop why=%s atPit=%d grouped=%d/%d", dropWhy, atPit, grouped, required)
				-- The bot that still has the human's order ends it and answers. The lowest player id
				-- used to answer from across the map.
				if humanOrder and HumanOrders.RoshCalled(bot) then
					pcall(HumanOrders.EndOrder, "too-weak")
					if bot._roshTooWeakKey ~= key then
						bot._roshTooWeakKey = key
						pcall(function()
							bot:ActionImmediate_Chat(HumanOrders.Line("too-weak-roshan"), false)
						end)
						RoshLog("too-weak")
					end
				end
			end
			bot._roshNoAckUntil = now + 20
			require(GetScriptDirectory() .. "/lib/systems/roshan_window").NoteTeamDrop(
				GetTeam(),
				dropKind,
				(string.gsub(botName, "npc_dota_hero_", "")),
				20
			)
			bot._roshCommitFitHold = now + 20
			bot._roshCommitFitHoldFrom = now
			bot._roshArmorPending = false
			bot:Action_MoveToLocation(Fu.AdjustLocationWithOffsetTowardsFountain(bot:GetLocation(), 400))
			return
		end
	end
	if safe and not lairHold and (full or arrived or windowTight or capped) then
		local fresh = not committed
		bot._roshCommitUntil = now + 25
		committed = true
		if fresh then
			-- The pit this commit was made at (RoshanWindow.TakeLocation, #12 game 105 fix A.1): the take keeps it while
			-- Roshan is not seen, until the commit ends.
			bot._roshCommitPit = roshanLocation
			bot._roshArmorPending = true
			RoshLog(
				"commit grouped=%d/%d min=%d pending=%d elapsed=%.0f by=%s fit=%s",
				grouped,
				required,
				minimum,
				math.floor(pending),
				elapsed,
				full and "full" or (arrived and "arrived" or (windowTight and "window" or "cap")),
				tostring(commitFit)
			)
		end
	end
	-- The fit often runs before anyone sees Roshan, so its armor= is "-". Log the engine armor once, the first
	-- think after the commit that can see him (game 092: all 123 armor= values were "-").
	if committed and bot._roshArmorPending and Fu.Utils.IsValidUnit(roshan) and roshan:CanBeSeen() then
		local okArmor, value = pcall(function()
			return roshan:GetArmor()
		end)
		if okArmor and type(value) == "number" then
			bot._roshArmorPending = false
			RoshLog("armor-seen armor=%.1f", value)
		end
	end
	local ready = safe and (committed or (not lairHold and (full or arrived or windowTight or capped)))
	if not ready and now >= (bot._roshGatherLogAt or -999) then
		bot._roshGatherLogAt = now + 5
		local _, safeWhy = IsRoshanEngageSafe(roshanLocation, finishing)
		RoshLog(
			"gather grouped=%d/%d min=%d pending=%d elapsed=%.0f safe=%s window=%s declined=%s",
			grouped,
			required,
			minimum,
			math.floor(pending),
			elapsed,
			safe and "ok" or tostring(safeWhy),
			left ~= nil and string.format("%.0f", left) or "-",
			#declined > 0 and table.concat(declined, ",") or "-"
		)
	end
	-- While the gather waits, clear a nearby camp (Think-side only; do not raise farm desire).
	-- #229 game 108 ~20:30: Radiant idled at the pit with gather 3/4. Shared GatherCamp helpers
	-- (same radius / empty marks push GatherAct can reuse). Log: [SHy-ROSH] wait-camp.
	-- Own block above the move-to-rally path so that path stays as on main and merges with other Roshan PRs.
	if not ready then
		bot._roshCommitUntil = nil
		do
			local GatherCampRules = require(GetScriptDirectory() .. "/lib/systems/gather_camp_rules")
			local GatherCamp = require(GetScriptDirectory() .. "/lib/systems/gather_camp")
			-- #404 (game 121 live, 76:52): while the group is short the bots hold outside the pit, 1,700-2,600 from
			-- it, never within AT_WAIT of the rally, so the rule said "walking" and no camp was cleared. A bot that
			-- stands still near the pit while grouped < minimum is waiting too (GatherCampRules.Waiting); moved is
			-- sampled about once a second.
			local pitDist = GetUnitToLocationDistance(bot, roshanLocation)
			local stillAt = bot._roshStillAt
			if stillAt == nil or now < stillAt or now - stillAt >= 1 then
				bot._roshMoved = nil
				if stillAt ~= nil and now >= stillAt and now - stillAt <= 2 and bot._roshStillPos ~= nil then
					bot._roshMoved = GetUnitToLocationDistance(bot, bot._roshStillPos)
				end
				bot._roshStillAt = now
				bot._roshStillPos = bot:GetLocation()
			end
			local atWait, waitWhy = GatherCampRules.Waiting({
				rallyDist = GetUnitToLocationDistance(bot, rally),
				pitDist = pitDist,
				moved = bot._roshMoved,
				grouped = grouped,
				minimum = minimum,
			})
			local alreadyClearing = GatherCamp.AlreadyClearing(bot)
			-- The camp is picked around where the bot waits or the pit, never past the group ring. The wait spot belongs to
			-- this gather and moves to wherever the bot stands still without a camp (bounded by the ring).
			if atWait and not alreadyClearing then
				bot._roshWaitSpot = waitWhy == "rally" and rally or bot:GetLocation()
				bot._roshWaitSpotKey = bot._roshGatherAt
			end
			local clear, clearWhy = GatherCampRules.ShouldClear({
				ready = false,
				safe = safe,
				atWait = atWait,
				alreadyClearing = alreadyClearing,
			})
			local skipWhy = clear and "no-camp" or clearWhy
			local campWhy = nil
			if clear then
				local waitSpot = rally
				if bot._roshWaitSpotKey == bot._roshGatherAt and bot._roshWaitSpot ~= nil then
					waitSpot = bot._roshWaitSpot
				end
				local camp
				camp, campWhy = GatherCamp.Pick(bot, waitSpot, roshanLocation)
				if camp ~= nil then
					campWhy = { key = camp.key, reject = "found-empty" }
				end
				if camp ~= nil and GatherCamp.Think(bot, camp) then
					if now >= (bot._roshWaitCampLogAt or -999) then
						bot._roshWaitCampLogAt = now + 5
						RoshLog(
							"wait-camp camp=%s dist=%d grouped=%d/%d why=%s at=%s pitDist=%d",
							camp.key,
							math.floor(GetUnitToLocationDistance(bot, camp.location)),
							grouped,
							minimum,
							clearWhy,
							alreadyClearing and "clearing" or waitWhy,
							math.floor(pitDist)
						)
					end
					if elapsed < 2 then
						local myId = bot:GetPlayerID()
						local caller = true
						local players = GetTeamPlayers(GetTeam())
						for wasRoshanAlive = 1, #players do
							local ally = GetTeamMember(wasRoshanAlive)
							if
								ally ~= nil
								and ally ~= bot
								and ally:IsAlive()
								and not ally:IsIllusion()
								and AllyActiveMode(ally) == BOT_MODE_ROSHAN
								and ally:GetPlayerID() < myId
							then
								caller = false
								break
							end
						end
						if caller then
							Fu.ModeAnnounce(bot, "say_roshan", 20, true)
						end
					end
					return
				end
			end
			-- Why no camp, once per gather, reason and reject (a walking bot only once it is near the pit). Pick re-runs
			-- every PICK_CACHE seconds while the bot waits, so a camp that qualifies later is still taken (wait-camp).
			-- #404 (game 131 27:31): no-camp did not say which filter rejected the camp Huskar and Dazzle then cleared.
			if skipWhy ~= "walking" or pitDist <= GatherCampRules.HOLD_RANGE then
				local skipKey = bot._roshGatherAt or now
				if bot._roshCampSkipKey ~= skipKey then
					bot._roshCampSkipKey = skipKey
					bot._roshCampSkipSeen = {}
				end
				local reject = campWhy ~= nil and campWhy.reject or "-"
				local seenKey = skipWhy .. "/" .. reject
				if not bot._roshCampSkipSeen[seenKey] then
					bot._roshCampSkipSeen[seenKey] = true
					local campDist = campWhy ~= nil and campWhy.campDist or nil
					local campPitDist = campWhy ~= nil and campWhy.pitDist or nil
					local emptyLeft = campWhy ~= nil and campWhy.emptyLeft or nil
					RoshLog(
						"wait-camp-skip why=%s dist=%d moved=%s grouped=%d/%d nearest=%s campDist=%s pitDist=%s reject=%s emptyLeft=%s",
						skipWhy,
						math.floor(pitDist),
						bot._roshMoved ~= nil and string.format("%.0f", bot._roshMoved) or "-",
						grouped,
						minimum,
						campWhy ~= nil and tostring(campWhy.key or "-") or "-",
						campDist ~= nil and string.format("%.0f", campDist) or "-",
						campPitDist ~= nil and string.format("%.0f", campPitDist) or "-",
						reject,
						emptyLeft ~= nil and emptyLeft > 0 and string.format("%.0f", emptyLeft) or "-"
					)
				end
			end
		end
	end
	if not ready then
		bot._roshCommitUntil = nil
		bot._roshArmorPending = false
		-- grouped counts this bot, so "someone is here" is true the moment it arrives and the rally
		-- walks it into the pit. Wait outside until the minimum group is there.
		local waitAt = rally
		if grouped < minimum then
			waitAt = Fu.AdjustLocationWithOffsetTowardsFountain(roshanLocation, RoshanRules.GATHER_OUTSIDE)
			if now >= (bot._roshOutLogAt or -999) then
				bot._roshOutLogAt = now + 5
				RoshLog(
					"gather-out grouped=%d/%d dist=%d src=%s",
					grouped,
					minimum,
					math.floor(GetUnitToLocationDistance(bot, roshanLocation)),
					tostring(roshanLocSrc)
				)
			end
		end
		if GetUnitToLocationDistance(bot, waitAt) > 50 then
			if not ObjectiveTravel.Go(bot, waitAt, "roshan") then
				bot:Action_MoveToLocation(waitAt + RandomVector(80))
			end
		end
		if elapsed < 2 then
			local myId = bot:GetPlayerID()
			local caller = true
			local players = GetTeamPlayers(GetTeam())
			for wasRoshanAlive = 1, #players do
				local ally = GetTeamMember(wasRoshanAlive)
				if
					ally ~= nil
					and ally ~= bot
					and ally:IsAlive()
					and not ally:IsIllusion()
					and AllyActiveMode(ally) == BOT_MODE_ROSHAN
					and ally:GetPlayerID() < myId
				then
					caller = false
					break
				end
			end
			if caller then
				Fu.ModeAnnounce(bot, "say_roshan", 20, true)
			end
		end
		return
	end
	if not isInPit then
		MoveToPit()
		return
	end
	if Fu.Utils.IsValidUnit(roshan) and Fu.CanBeAttacked(roshan) then
		-- Roshan's spell block: the probe, and one bot pops it with its cheapest unit-target spell (#12, game 103 fix 7;
		-- bots/lib/systems/roshan_spells.lua).
		if require(GetScriptDirectory() .. "/lib/systems/roshan_spells").Think(bot, roshan) then
			return
		end
		bot:Action_AttackUnit(roshan, true)
	else
		bot:Action_MoveToLocation(roshanLocation + RandomVector(50))
	end
end

-- [SHy-ERROR] trap (roshan). From ~11:20 every game an unwrapped entry point fails and the engine only
-- prints "Script Runtime Error: error in error handling" (its handler cannot run, typically a stack
-- overflow), then squelches it after 10 copies. Caught here and printed with its name, up to 3 times
-- per entry point per bot; the failing call still just stops, as before.
local OHA_TRAP_COUNT = {}
local function OHA_Trap(name, fn, fallback)
	if type(fn) ~= "function" then
		return fn
	end
	return function(...)
		local res = { pcall(fn, ...) }
		if res[1] then
			return unpack(res, 2)
		end
		local errorCount = (OHA_TRAP_COUNT[name] or 0) + 1
		OHA_TRAP_COUNT[name] = errorCount
		if errorCount <= 3 then
			local hero = "?"
			pcall(function()
				hero = GetBot():GetUnitName()
			end)
			pcall(print, string.format("[SHy-ERROR] t=%.1f %s %s: %s", DotaTime(), hero, name, tostring(res[2])))
		end
		return fallback
	end
end
GetDesire = OHA_Trap("ROSHAN_GetDesire", GetDesire, 0)
Think = OHA_Trap("ROSHAN_Run", Think, nil)
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	GetDesire = Perf.Wrap("roshan.GetDesire", GetDesire)
	Think = Perf.Wrap("roshan.Think", Think)
end
-- Strength push (#12, bots/lib/systems/strength_push.lua): while a strength push waits for the Aegis (Roshan first),
-- the Roshan desire of its bots is raised when the mode passed its safety checks but would not call the take itself.
-- Log [SHy-ROSH] strength-boost.
do
	local StrengthPush = require(GetScriptDirectory() .. "/lib/systems/strength_push")
	local roshanGetDesire = GetDesire
	GetDesire = function(...)
		local desire = roshanGetDesire(...)
		local result = StrengthPush.RoshanDesire(bot, desire)
		-- For the Roshan trace (#404): which wrapper cut the call (the close-out cap, [SHy-ROSH] strength-keep-cap).
		bot._roshHeldBy = (type(desire) == "number" and type(result) == "number" and result < desire)
				and "strength-keep"
			or nil
		return result
	end
end
-- Roshan window (#12, bots/lib/systems/roshan_window.lua): the pit peek in the respawn window (its own desire and
-- walk, before the gather logic) and the even late-game call raised to gather strength.
-- Logs [SHy-ROSH] rosh-peek, rosh-window.
do
	local RoshanWindow = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
	local roshanGetDesire, roshanThink = GetDesire, Think
	GetDesire = function(...)
		-- Defend forecast (#388, live game 188 t=2317, bots/lib/systems/defend_forecast.lua): a bot the forecast sent to a
		-- tower keeps its Roshan desire (the peek included) under the defend lift unless it is committed to a take. Log
		-- [SHy-DEFEND] forecast-rosh-hold.
		local windowed = RoshanWindow.Desire(bot, roshanGetDesire(...))
		local result = require(GetScriptDirectory() .. "/lib/systems/defend_forecast").RoshanDesire(bot, windowed)
		if type(windowed) == "number" and type(result) == "number" and result < windowed then
			bot._roshHeldBy = "forecast"
		end
		return result
	end
	Think = function(...)
		if RoshanWindow.Think(bot) then
			return
		end
		return roshanThink(...)
	end
end
-- The answer the engine gets (after the strength-push and Roshan-window raises above), read by Think's think-hold
-- guard: no commit or gather while the last answer was 0 (#12, game 088 t=1736).
do
	local roshanGetDesire = GetDesire
	GetDesire = function(...)
		local desire = roshanGetDesire(...)
		bot._roshFinal = type(desire) == "number" and desire or 0
		bot._roshFinalAt = DotaTime()
		-- Diagnostics only (#404, bots/lib/systems/roshan_trace.lua, once a second per bot): seen, empty-pit,
		-- called-elsewhere. It gets the Roshan mode's own answer (the call) and the one the engine gets after the
		-- wrappers above (games 321 / 322: a 0.96 call the defend forecast cut to 0.70 printed desire=0.96). Only on a
		-- think whose GetDesire answered this frame (not a skipped think).
		if bot._roshDesireAt == DotaTime() then
			local traceOk, traceErr = pcall(
				require(GetScriptDirectory() .. "/lib/systems/roshan_trace").Think,
				bot,
				bot._roshDesireNow,
				bot._roshFinal,
				bot._roshHeldBy
			)
			if not traceOk and not bot._roshTraceErrorShown then
				bot._roshTraceErrorShown = true
				print(string.format("[SHy-ERROR] t=%.0f %s roshan-trace %s", DotaTime(), botName, tostring(traceErr)))
			end
		end
		return desire
	end
end
