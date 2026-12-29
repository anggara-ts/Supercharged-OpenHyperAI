-- Last-hit overlay (#165, mode flip-flops). Team roam's last-hit snipe and its hunt on a creep (a lane creep, a deny,
-- a neutral, a tower) used to win team roam as a mode for one hit: farm -> team_roam -> farm every few seconds
-- (game 063: 2102 team roam activations in 576 bot-minutes, 75% under 1s; the snipe 62% of them, the creep hunts
-- most of the rest). Now team roam only offers the hit (Offer, from its GetDesire, every think) and this hook issues
-- it from ability_item_usage_generic.lua's ItemUsageThink, after the active mode's Think, so the bot stays in its
-- mode. The hit fires only where team roam would have won the mode (its desire above the active mode's), with the
-- same conditions as before, and never while retreating, dodging, invisible, charging, channeling or casting.
-- Round 2 (game 064: snipe last hits fell to 62% from 84%): the active mode's Think kept ordering its own move /
-- push step / attack and replaced the swing. Now the overlay OWNS the hit from its first order on the unit until the
-- hit is released, the unit dies or 1s passes (RoamRules.OverlayHoldWhy): OhaCastGuard (global_overrides.lua) skips
-- every Lua mode Think meanwhile (HoldModeThink). Valve-run modes cannot be held, so team roam does not offer there
-- (RoamRules.SnipePath / ModeHoldable).
-- [SHy-ROAM] overlay-hit / overlay-skip / overlay-try; the [SHy-ROAMSTAT] snipeLH / creepLH shares measure the hits.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/team_roam_rules")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")
local HuntTrace = require(GetScriptDirectory() .. "/lib/systems/hunt_trace")
local DeepTower = require(GetScriptDirectory() .. "/lib/systems/deep_tower")

local X = {}

-- Heroes that attack out of invisibility on purpose (as TeamRoam.WillBreakInvisible): a last hit is fine for them.
local INVISIBLE_ATTACKERS = {
	npc_dota_hero_riki = true,
	npc_dota_hero_phantom_assassin = true,
	npc_dota_hero_templar_assassin = true,
	npc_dota_hero_bounty_hunter = true,
}
-- An offer older than this is from an earlier think (team roam's GetDesire did not run since).
local OFFER_MAX_AGE = 0.5
-- "An enemy hero in range" for FightingHero: the bot's attack range plus this.
local FIGHT_RANGE_SLACK = 150

local function shortName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

-- Team roam's GetDesire, every think: the unit to hit this think (nil: none), its desire (after team roam's
-- AdjustDesire) and the rule ("snipe", "hunt-carry/lane", ...).
function X.Offer(bot, unit, desire, why)
	if unit == nil then
		bot._lhOffer = nil
		return
	end
	bot._lhOffer = { unit = unit, desire = desire, why = why, t = DotaTime() }
end

local function unitUsable(unit)
	return unit ~= nil
		and not unit:IsNull()
		and unit:IsAlive()
		and unit:CanBeSeen()
		and not unit:IsInvulnerable()
		and not unit:IsAttackImmune()
end

-- Attack (or team roam's hero hunt) is on an enemy hero within attack range: a snipe must not take the bot off it
-- (game 064, 36:30: Clinkz sniped a creep in attack mode next to the Hoodwink his Skeleton Walk had just revealed).
function X.FightingHero(bot)
	local mode = bot:GetActiveMode()
	if mode ~= BOT_MODE_ATTACK and mode ~= BOT_MODE_TEAM_ROAM then
		return false
	end
	local target = bot:GetAttackTarget()
	if target == nil or target:IsNull() or not target:IsHero() then
		target = bot:GetTarget()
	end
	if target == nil or target:IsNull() or not target:IsAlive() or not target:IsHero() then
		return false
	end
	if target:GetTeam() == bot:GetTeam() then
		return false
	end
	return GetUnitToUnitDistance(bot, target) <= bot:GetAttackRange() + FIGHT_RANGE_SLACK
end

-- The active mode's name for RoamRules.ModeHoldable, from the BOT_MODE_* constants (a constant the API lacks is
-- skipped), nil for a mode not listed there.
local HOLD_MODE_NAMES = nil
local function holdModeName(mode)
	if HOLD_MODE_NAMES == nil then
		HOLD_MODE_NAMES = {}
		for _, pair in ipairs({
			{ BOT_MODE_LANING, "laning" },
			{ BOT_MODE_FARM, "farm" },
			{ BOT_MODE_PUSH_TOWER_TOP, "push_tower_top" },
			{ BOT_MODE_PUSH_TOWER_MID, "push_tower_mid" },
			{ BOT_MODE_PUSH_TOWER_BOT, "push_tower_bot" },
			-- #165: our defend Think (since #196), held by OhaCastGuard like the push modes.
			{ BOT_MODE_DEFEND_TOWER_TOP, "defend_tower_top" },
			{ BOT_MODE_DEFEND_TOWER_MID, "defend_tower_mid" },
			{ BOT_MODE_DEFEND_TOWER_BOT, "defend_tower_bot" },
			{ BOT_MODE_ASSEMBLE, "assemble" },
			{ BOT_MODE_RUNE, "rune" },
			{ BOT_MODE_SECRET_SHOP, "secret_shop" },
			{ BOT_MODE_WARD, "ward" },
			{ BOT_MODE_ROSHAN, "roshan" },
			{ BOT_MODE_OUTPOST, "outpost" },
			{ BOT_MODE_TEAM_ROAM, "team_roam" },
			{ BOT_MODE_ATTACK, "attack" },
		}) do
			if pair[1] ~= nil then
				HOLD_MODE_NAMES[pair[1]] = pair[2]
			end
		end
	end
	return HOLD_MODE_NAMES[mode]
end

-- The active mode's Think is ours, so OhaCastGuard can hold it while the overlay owns a hit (RoamRules.ModeHoldable).
function X.ModeHoldable(bot)
	return Rules.ModeHoldable(holdModeName(bot:GetActiveMode()) or "?", bot._ohaAttackOverride)
end

-- Why the bot cannot take an attack order now (the "busy" skip), or nil. The detail goes into the skip line: game
-- 064 had 118 busy skips, most on Tiny and Primal Beast, the heroes with the most missed snipes.
local function busyWhy(bot)
	if bot:NumQueuedActions() > 0 then
		return "queued"
	end
	if bot:IsCastingAbility() or bot:IsUsingAbility() then
		return "casting"
	end
	if bot:IsDisarmed() then
		return "disarmed"
	end
	if bot:IsHexed() then
		return "hexed"
	end
	-- The current order is a cast (the mode's Think may have just ordered a TP or a ward: don't replace it).
	if bot:GetCurrentActionType() == BOT_ACTION_TYPE_USE_ABILITY then
		return "ability-order"
	end
	if Fu.CanNotUseAction(bot) then
		return "action"
	end
	return nil
end

-- Creep aggro (RoamRules.CreepAggroWhy, #165 game 078): enemy lane creeps hitting the bot end the overlay's hold and
-- start no new one, and team roam offers no snipe. Worked out once per frame (GameTime): HoldModeThink (before the
-- mode Think), team roam's GetDesire and Think all read it. Returns { attackers, loss, why, on }:
--   attackers  enemy lane creeps within AGGRO_RADIUS whose attack target is the bot (scanned only while creeps hit it)
--   loss       HP lost in the last second while only creeps damaged the bot (a hero or tower hit clears the samples)
--   why        CreepAggroWhy this frame, else the last one while latched ("attackers" / "damage"), or nil
--   on         latched for RoamRules.AGGRO_LATCH seconds after the rule last fired
local AGGRO_RADIUS = 900
local function creepLoss(bot, now, otherHit)
	local samples = bot._lhHpSamples
	if samples == nil or otherHit then
		samples = {}
		bot._lhHpSamples = samples
	end
	samples[#samples + 1] = { t = now, hp = bot:GetHealth() }
	while #samples > 1 and now - samples[1].t > Rules.LOSS_WINDOW + 0.2 do
		table.remove(samples, 1)
	end
	if otherHit or not bot:WasRecentlyDamagedByCreep(Rules.LOSS_WINDOW) then
		return 0
	end
	return Rules.RecentLoss(samples, now)
end
function X.CreepAggro(bot)
	local now = GameTime()
	local aggro = bot._lhAggro
	if aggro ~= nil and aggro.t == now then
		return aggro
	end
	local attackers = 0
	if bot:WasRecentlyDamagedByCreep(1.5) then
		for _, creep in ipairs(bot:GetNearbyLaneCreeps(AGGRO_RADIUS, true) or {}) do
			if Fu.IsValid(creep) and creep:GetAttackTarget() == bot then
				attackers = attackers + 1
			end
		end
	end
	local otherHit = bot:WasRecentlyDamagedByAnyHero(1.0) or bot:WasRecentlyDamagedByTower(1.0)
	local loss = creepLoss(bot, now, otherHit)
	local why = Rules.CreepAggroWhy(attackers, loss, bot:GetHealth())
	if why ~= nil then
		bot._lhAggroAt, bot._lhAggroWhy = now, why
	end
	local on = Rules.CreepAggroOn(now, bot._lhAggroAt)
	aggro = { t = now, attackers = attackers, loss = loss, why = on and bot._lhAggroWhy or nil, on = on }
	bot._lhAggro = aggro
	return aggro
end

-- [SHy-ROAM] snipe-skip why=creep-aggro: a snipe / creep hit not taken, or a hold ended, because creeps hit the bot.
-- at=offer (team roam), new (a new overlay hit), hold (a running hold let go). src= attackers|damage. Every 5s per bot
-- and at= (a frequent offer skip must not hide the rarer hold line).
function X.LogAggroSkip(bot, at, rule, aggro)
	bot._lhAggroLogAt = bot._lhAggroLogAt or {}
	if DotaTime() < (bot._lhAggroLogAt[at] or -99) then
		return
	end
	bot._lhAggroLogAt[at] = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-ROAM] t=%.0f %s snipe-skip why=creep-aggro attackers=%d hp=%.2f loss=%d src=%s rule=%s at=%s mode=%s",
			DotaTime(),
			shortName(bot),
			aggro.attackers,
			Fu.GetHP(bot),
			math.floor(aggro.loss),
			aggro.why or "latch",
			rule or "?",
			at,
			RoamStats.ModeName(bot:GetActiveMode())
		)
	)
end

-- Farm's withdraw walks the bot home (bot._farmWithdrawUntil: the enemy-half / window-end walk) and the unit stands
-- inside an enemy tower's attack range + WITHDRAW_TOWER_SLACK (#12, game 132 t=1762: Visage's overlay hit a
-- flagbearer by Dire's mid T2 during the walk, `overlay-hit rule=hunt-carry/lane mode=farm`; he died there at t=1769).
-- Team roam's snipe already skips a creep in their half during the walk (TeamRoam.LastHitWithdrawWhy); its hunt on a
-- creep did not.
local WITHDRAW_TOWER_SLACK = 100
function X.WithdrawTowerHit(bot, unit)
	if unit == nil or (bot._farmWithdrawUntil or -1) <= DotaTime() then
		return false
	end
	for _, tower in ipairs(bot:GetNearbyTowers(1600, true) or {}) do
		if
			Fu.IsValidBuilding(tower)
			and GetUnitToUnitDistance(tower, unit) <= tower:GetAttackRange() + WITHDRAW_TOWER_SLACK
		then
			return true
		end
	end
	return false
end

-- The state OverlaySkipWhy reads (unit: the unit the hit would go to).
function X.State(bot, desire, unit)
	local mode = bot:GetActiveMode()
	local busy = busyWhy(bot)
	return {
		desire = desire,
		modeDesire = bot:GetActiveModeDesire(),
		retreat = mode == BOT_MODE_RETREAT,
		evasive = mode == BOT_MODE_EVASIVE_MANEUVERS,
		invisible = bot:IsInvisible() and not INVISIBLE_ATTACKERS[bot:GetUnitName()],
		-- Charge of Darkness, or a traced hunting spell (Skeleton Walk, Vendetta, Charge) for as long as its trace is
		-- open: up to HuntTrace.KILL_WINDOW (3s) after the reveal, when the hit belongs to the hero (game 064, 36:30:
		-- the old 1s block let a snipe through 1.5s after Clinkz's reveal).
		charging = bot:HasModifier("modifier_spirit_breaker_charge_of_darkness") or bot._huntTrace ~= nil,
		creepAggro = X.CreepAggro(bot).on,
		heroFight = X.FightingHero(bot),
		channeling = bot:IsChanneling(),
		busy = busy ~= nil,
		busyWhy = busy,
		valveMode = not X.ModeHoldable(bot),
		withdrawTower = X.WithdrawTowerHit(bot, unit),
	}
end

local function logSkip(bot, why, rule, unit, detail)
	-- "mode" is the normal case (the active mode is worth more): not logged. Throttled per reason, so a frequent one
	-- (busy) does not hide a rare one (invisible, charging).
	bot._lhSkipLogAt = bot._lhSkipLogAt or {}
	if why == "mode" or DotaTime() < (bot._lhSkipLogAt[why] or -99) then
		return
	end
	bot._lhSkipLogAt[why] = DotaTime() + 10
	pcall(
		print,
		string.format(
			"[SHy-ROAM] t=%.0f %s overlay-skip why=%s rule=%s unit=%s mode=%s%s",
			DotaTime(),
			shortName(bot),
			why,
			rule,
			unit:GetUnitName(),
			RoamStats.ModeName(bot:GetActiveMode()),
			detail ~= nil and (" detail=" .. detail) or ""
		)
	)
end

-- The hold (bot._lhOwn): from the overlay's first attack order on a unit until RoamRules.OverlayHoldWhy lets go.
local function release(bot, why)
	local own = bot._lhOwn
	bot._lhOwn = nil
	if own ~= nil and own.try ~= nil then
		own.try.release = why
		if why == "cap" then
			-- A hit that did not come in HOLD_CAP: no second hold on this unit (the mode gets the bot back).
			own.try.capped = true
		end
		if why == "creep-aggro" or why == "skip-creep-aggro" then
			-- overlay-try aggro=: the creeps on the bot when creep aggro ended the hold.
			own.try.aggro = X.CreepAggro(bot).attackers
		end
	end
end

local function holdWhy(bot, own)
	local unit = own.unit
	local mode = bot:GetActiveMode()
	return Rules.OverlayHoldWhy({
		now = GameTime(),
		since = own.t,
		alive = unit ~= nil and not unit:IsNull() and unit:IsAlive(),
		lastAttack = bot:GetLastAttackTime(),
		ownAttack = own.attackT,
		windup = own.windup,
		free = mode == BOT_MODE_RETREAT or mode == BOT_MODE_EVASIVE_MANEUVERS,
		creepAggro = X.CreepAggro(bot).on,
	})
end

-- True while the overlay owns a hit; releases it when its time is up. Other per-think orders should leave the bot
-- alone meanwhile: the #157 last-hit timing and #173 kiting hooks run before LastHitOverlay.Think in ItemUsageThink
-- and can check it.
function X.Owns(bot)
	local own = bot._lhOwn
	if own == nil then
		return false
	end
	local why = holdWhy(bot, own)
	if why ~= nil then
		release(bot, why)
		if why == "creep-aggro" then
			X.LogAggroSkip(bot, "hold", own.why, X.CreepAggro(bot))
		end
		return false
	end
	return true
end

-- OhaCastGuard (global_overrides.lua), before every Lua mode Think: true = skip the Think, the overlay owns the hit.
function X.HoldModeThink(bot)
	if not X.Owns(bot) then
		return false
	end
	local own = bot._lhOwn
	own.held = own.held + 1
	if own.try ~= nil then
		own.try.held = own.try.held + 1
	end
	return true
end

local function score(bot)
	return bot:GetLastHits() + bot:GetDenies()
end

local function stats(bot)
	local s = bot._roamStats
	if s == nil then
		s = RoamStats.New()
		bot._roamStats = s
	end
	return s
end

local function isGone(unit)
	return unit == nil or unit:IsNull() or not unit:IsAlive()
end

-- [SHy-ROAM] overlay-try: one line per finished try (got throttled to one per 10s per bot, miss / drop to one per
-- 3s); the counts are in [SHy-ROAMSTAT] snipeLH / creepLH. Game 065: push-mode tries got 37/92 (farm 81%); why is
-- open (an ally hero taking the creep, the walk to a creep farther off, or a spell order replacing the swing), so the
-- line also says (diagnostics only):
--   gap=       distance to the unit minus the bot's attack range at the first order (the walk before the swing)
--   allies=    other allied heroes within ALLY_RADIUS of the unit at the first order (who may take it first)
--   replaced=  thinks of the hold that began with another order than the attack (a later order replaced it), and
--   cast=      how many of those were an ability order
local ALLY_RADIUS = 700
local function resolveTries(bot, now)
	local s = bot._roamStats
	if s == nil or s.tries == nil or #s.tries == 0 then
		return
	end
	local done = RoamStats.OverlayResolve(s, now, score(bot), isGone)
	if done == nil then
		return
	end
	bot._lhTryLogAt = bot._lhTryLogAt or {}
	for _, try in ipairs(done) do
		local key = try.result == "got" and "got" or "miss"
		if now >= (bot._lhTryLogAt[key] or -99) then
			bot._lhTryLogAt[key] = now + (key == "got" and 10 or 3)
			pcall(
				print,
				string.format(
					"[SHy-ROAM] t=%.0f %s overlay-try result=%s rule=%s mode=%s lasted=%.1f held=%d release=%s gap=%d allies=%d replaced=%d cast=%d aggro=%d",
					now,
					shortName(bot),
					try.result,
					try.why,
					try.mode,
					now - try.t,
					try.held,
					try.release or "none",
					try.gap or -1,
					try.allies or -1,
					try.replaced or 0,
					try.cast or 0,
					try.aggro or 0
				)
			)
		end
	end
end

-- ItemUsageThink, every think (after the active mode's Think). Returns true when it ordered the hit. The order is
-- repeated every think while the overlay owns the hit (a later order in the same think, an item or a spell, still
-- replaces it, as it did while team roam ran).
-- Other allied heroes within ALLY_RADIUS of the unit (overlay-try allies=).
local function alliesNear(bot, unit)
	local n = 0
	for _, ally in ipairs(Fu.GetAlliesNearLoc(unit:GetLocation(), ALLY_RADIUS)) do
		if ally ~= bot then
			n = n + 1
		end
	end
	return n
end

-- Each allied core hero's walk to its swing (distance minus attack range) within ALLY_FIRST_RADIUS of the unit, for
-- RoamRules.NewHitSkipWhy.
local function allyCoreGaps(bot, unit)
	local gaps = {}
	for _, ally in ipairs(Fu.GetAlliesNearLoc(unit:GetLocation(), Rules.ALLY_FIRST_RADIUS) or {}) do
		if ally ~= bot and not ally:IsIllusion() and Fu.IsCore(ally) then
			gaps[#gaps + 1] = GetUnitToUnitDistance(ally, unit) - ally:GetAttackRange()
		end
	end
	return gaps
end

-- While the overlay owns a hit, the bot's current order at the start of a think is still the attack, unless an order
-- after the overlay's (an item, a spell) replaced it last think (overlay-try replaced= / cast=).
local function noteReplaced(bot)
	local own = bot._lhOwn
	if own == nil or own.try == nil then
		return
	end
	local action = bot:GetCurrentActionType()
	if action == BOT_ACTION_TYPE_ATTACK then
		return
	end
	own.try.replaced = (own.try.replaced or 0) + 1
	if action == BOT_ACTION_TYPE_USE_ABILITY then
		own.try.cast = (own.try.cast or 0) + 1
	end
end

-- Our next hit on the unit kills it when it lands (the snipe's own test, TeamRoam.GetLastHitCreep: the hero's attack
-- damage less 1, no Quelling Blade bonus), for RoamRules.PushHitSkipWhy (#400).
local function killsNow(bot, unit)
	return Fu.WillKillTarget(unit, bot:GetAttackDamage() - 1, DAMAGE_TYPE_PHYSICAL, Fu.GetAttackProDelayTime(bot, unit))
end

function X.Think(bot)
	local now = DotaTime()
	-- Every frame, so the HP samples behind the creep-damage rule have no gaps.
	X.CreepAggro(bot)
	resolveTries(bot, now)
	noteReplaced(bot)
	-- #510: no walking step while the bot stands still under Rupture / in a minefield (hold_still.lua).
	if require(GetScriptDirectory() .. "/lib/systems/hold_still_rules").Standing(bot) then
		return
	end
	local own = bot._lhOwn
	if own ~= nil and not X.Owns(bot) then
		own = nil
	end
	local offer = bot._lhOffer
	if offer ~= nil and (now - offer.t > OFFER_MAX_AGE or not unitUsable(offer.unit)) then
		bot._lhOffer = nil
		offer = nil
	end
	-- While it owns a hit the overlay stays on that unit: a newer offer (the next creep) would cancel the wind-up.
	local unit, why, desire
	if own ~= nil and unitUsable(own.unit) then
		unit, why, desire = own.unit, own.why, own.desire
		if offer ~= nil and offer.unit == unit then
			desire = offer.desire
		end
	elseif offer ~= nil then
		if own ~= nil then
			release(bot, "gone")
			own = nil
		end
		unit, why, desire = offer.unit, offer.why, offer.desire
	else
		if own ~= nil then
			release(bot, "gone")
		end
		return false
	end
	local state = X.State(bot, desire, unit)
	local skip = Rules.OverlaySkipWhy(state)
	-- A snipe already held ends when the no-wave back-off starts (#71, game 186 8:19; lane_no_wave.lua, #387).
	if skip == nil and why == "snipe" and bot._noWave ~= nil then
		skip = "no-wave-back"
	end
	local s = stats(bot)
	if skip == nil and (own == nil or own.unit ~= unit) then
		-- A unit whose hold ran out (cap) gets no second one: the mode keeps the bot.
		for _, try in ipairs(s.tries or {}) do
			if try.key == unit and try.capped then
				skip = "capped"
			end
		end
		-- A long walk for a hunt-* hit, or a snipe an allied core reaches first (RoamRules.NewHitSkipWhy).
		if skip == nil then
			local gap = GetUnitToUnitDistance(bot, unit) - bot:GetAttackRange()
			-- The laning mode runs its own last-hit order (last_hit_timing.lua bot._lhTiming on a live creep).
			local lhState = bot._lhTiming
			local laning = bot:GetActiveMode() == BOT_MODE_LANING
			local laningOwns = laning
				and lhState ~= nil
				and lhState.creep ~= nil
				and not lhState.creep:IsNull()
				and lhState.creep:IsAlive()
			-- A ranged laner, and the no-wave back-off (bot._noWave, lane_no_wave.lua #387; nil without it): #71 game 186.
			-- In the laning phase other modes near the lane front count too (rune, team roam; live game 187).
			local frontDist = nil
			if not laning and bot.isInLanePhase == true and type(GetLaneFrontLocation) == "function" then
				local front = GetLaneFrontLocation(GetTeam(), bot:GetAssignedLane(), 0)
				if front ~= nil then
					frontDist = GetUnitToLocationDistance(bot, front)
				end
			end
			local laner = {
				laning = Rules.LanerActive(laning, bot.isInLanePhase == true, frontDist),
				ranged = bot:GetAttackRange() > Rules.RANGED_LANER,
				backingOff = bot._noWave ~= nil,
			}
			skip = Rules.NewHitSkipWhy(why, gap, allyCoreGaps(bot, unit), laningOwns, laner)
			if skip ~= nil then
				logSkip(bot, skip, why, unit, string.format("gap=%d", math.floor(gap)))
				return false
			end
			-- In a push mode only a hit that lands now: no deny, no walk, no wait for the creep's HP (#400,
			-- RoamRules.PushHitSkipWhy). [SHy-ROAM] overlay-skip why=push detail=deny|walk|wait gap=.
			local detail
			skip, detail = Rules.PushHitSkipWhy(
				holdModeName(bot:GetActiveMode()) or "?",
				unit:GetTeam() == bot:GetTeam(),
				gap,
				function()
					return killsNow(bot, unit)
				end
			)
			if skip ~= nil then
				logSkip(bot, skip, why, unit, string.format("%s gap=%d", detail, math.floor(gap)))
				return false
			end
		end
	end
	if skip ~= nil then
		if bot._lhOwn ~= nil then
			release(bot, "skip-" .. skip)
		end
		if skip == "creep-aggro" then
			X.LogAggroSkip(bot, "new", why, X.CreepAggro(bot))
		else
			logSkip(bot, skip, why, unit, skip == "busy" and state.busyWhy or nil)
		end
		return false
	end
	-- Early game: no hit from or on a spot inside a tier-2+ enemy tower's range (#12, game 087: Puck died to Dire's
	-- mid T2 at 0:31). A creep under their T1 is fine. A hold on such a unit is released.
	do
		local deepTower, deepDist = DeepTower.InReach(bot:GetLocation(), unit:GetLocation())
		if deepTower ~= nil then
			if bot._lhOwn ~= nil then
				release(bot, "skip-deep-tower")
			end
			DeepTower.LogSkip(bot, "overlay", deepTower, deepDist, unit)
			return false
		end
	end
	local mode = bot:GetActiveMode()
	local modeName = mode == BOT_MODE_TEAM_ROAM and "team_roam" or RoamStats.ModeName(mode)
	local try, isNew = RoamStats.OverlayTry(s, now, unit, why, modeName, score(bot))
	if isNew then
		try.gap = math.floor(GetUnitToUnitDistance(bot, unit) - bot:GetAttackRange())
		try.allies = alliesNear(bot, unit)
		if bot._huntTrace ~= nil then
			pcall(HuntTrace.NoteSnipe, bot, unit)
		end
		if now >= (bot._lhLogAt or -99) then
			bot._lhLogAt = now + 10
			pcall(
				print,
				string.format(
					"[SHy-ROAM] t=%.0f %s overlay-hit rule=%s unit=%s mode=%s des=%.2f modeDes=%.2f dist=%.0f push=%s deny=%s gap=%d",
					now,
					shortName(bot),
					why,
					unit:GetUnitName(),
					modeName,
					desire,
					bot:GetActiveModeDesire(),
					GetUnitToUnitDistance(bot, unit),
					Rules.PUSH_MODES[modeName] and "yes" or "no",
					unit:GetTeam() == bot:GetTeam() and "yes" or "no",
					try.gap
				)
			)
		end
	end
	if bot._lhOwn == nil then
		bot._lhOwn = {
			unit = unit,
			why = why,
			desire = desire,
			t = GameTime(),
			attackT = bot:GetLastAttackTime(),
			-- The wind-up in seconds, as Fu.GetAttackProDelayTime (combat.lua): attack point / attack speed.
			windup = bot:GetAttackPoint() / math.max(bot:GetAttackSpeed(), 0.1) + 0.05,
			held = 0,
			try = try,
		}
	end
	bot:Action_AttackUnit(unit, true)
	return true
end

return X
