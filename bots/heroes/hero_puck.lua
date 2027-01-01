-- Puck: skill build, item build, and ability use for this hero.
local X = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local AbilityContext = require(GetScriptDirectory() .. "/lib/systems/ability_context")
local Minion = require(GetScriptDirectory() .. "/lib/hero/minion")
local EscapeRules = require(GetScriptDirectory() .. "/lib/systems/escape_rules")
local DodgeRules = require(GetScriptDirectory() .. "/lib/systems/dodge_rules")
local OrbPath = require(GetScriptDirectory() .. "/lib/systems/orb_path_rules")
local OrbLastHit = require(GetScriptDirectory() .. "/lib/systems/orb_lasthit_rules")
local LastHitRules = require(GetScriptDirectory() .. "/lib/systems/last_hit_rules")
local LastHitTiming = require(GetScriptDirectory() .. "/lib/systems/last_hit_timing")
local KiteRules = require(GetScriptDirectory() .. "/lib/systems/kite_rules")
local LastWillRules = require(GetScriptDirectory() .. "/lib/systems/last_will_rules")
local sTalentList = Fu.Skill.GetTalentList(bot)
local sAbilityList = Fu.Skill.GetAbilityList(bot)
local sRole = Fu.Item.GetRoleItemsBuyList(bot)
local tTalentTreeList = { ["t25"] = { 0, 10 }, ["t20"] = { 0, 10 }, ["t15"] = { 10, 0 }, ["t10"] = { 0, 10 } }
local tAllAbilityBuildList = { { 1, 3, 1, 2, 1, 6, 1, 2, 2, 2, 6, 3, 3, 3, 6 } }
local nAbilityBuildList = Fu.Skill.GetRandomBuild(tAllAbilityBuildList)
local nTalentBuildList = Fu.Skill.GetTalentBuild(tTalentTreeList)
local sMagicImmuneItem = RandomInt(1, 2) == 1 and "item_black_king_bar" or "item_sphere"
local sRoleItemsBuyList = {}
-- Stratz 7.42a, week of 10 Dec 2026: pos 2, 34,308 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_2"] = {
	"item_tango",
	"item_double_branches",
	"item_faerie_fire",
	"item_magic_wand",
	"item_null_talisman",
	"item_power_treads",
	"item_witch_blade",
	"item_blink",
	"item_aghanims_shard",
	"item_devastator",
	sMagicImmuneItem,
	"item_ultimate_scepter",
	"item_sheepstick",
	"item_ultimate_scepter_2",
	"item_wind_waker",
	"item_overwhelming_blink",
	"item_moon_shard",
}
-- Stratz 7.42a, week of 10 Dec 2026: pos 1 has 212 matches, built from pos 2 (34,308) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_1"] = sRoleItemsBuyList["pos_2"]
-- Stratz 7.42a, week of 10 Dec 2026: pos 3 has 410 matches, built from pos 2 (34,308) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_3"] = sRoleItemsBuyList["pos_2"]
-- Pos 4/5: a support start (Stratz 7.41f pos 4, n=902: Tango 100%, Blood Grenade 47%, Magic Stick 47%,
-- Branches 70%) and the same core items (Blink 105%, Witch Blade 59%, Eul's 59%).
-- Stratz 7.42, week of 19 Nov 2026: pos 4, 1,134 matches (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_4"] = {
	"item_tango",
	"item_blood_grenade",
	"item_double_branches",
	"item_magic_stick",
	"item_mantle",
	"item_magic_wand",
	"item_null_talisman",
	"item_power_treads",
	"item_witch_blade",
	"item_blink",
	"item_ultimate_scepter",
	"item_devastator",
	"item_ultimate_scepter_2",
	"item_sphere",
	"item_octarine_core",
	"item_sheepstick",
	"item_aghanims_shard",
	"item_moon_shard",
}
-- Stratz 7.42, week of 19 Nov 2026: pos 5 has 703 matches, built from pos 4 (1,134) (tools/item-builds/generate.js).
sRoleItemsBuyList["pos_5"] = sRoleItemsBuyList["pos_4"]
X["sBuyList"] = sRoleItemsBuyList[sRole]
X["sSellList"] = { "item_black_king_bar", "item_quelling_blade" }
if Fu.Role.IsPvNMode() or Fu.Role.IsAllShadow() then
	X["sBuyList"], X["sSellList"] = { "PvN_mid" }, {}
end
nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"] =
	Fu.SetUserHeroInit(nAbilityBuildList, nTalentBuildList, X["sBuyList"], X["sSellList"])
X["sSkillList"] = Fu.Skill.GetSkillList(sAbilityList, nAbilityBuildList, sTalentList, nTalentBuildList)
-- Cast when cornered (retreating into 3+ enemies with no way out), before running further.
X["LastStandSpells"] = { { name = "puck_dream_coil", kind = "point" } }
X["bDefaultItem"] = false
function X.MinionThink(minionUnit)
	Minion.MinionThink(minionUnit)
end
local illusoryOrbAbility = SafeAbility(bot:GetAbilityByName("puck_illusory_orb"), "puck_illusory_orb", "puck")
local waningRiftAbility = SafeAbility(bot:GetAbilityByName("puck_waning_rift"), "puck_waning_rift", "puck")
local phaseShiftAbility = SafeAbility(bot:GetAbilityByName("puck_phase_shift"), "puck_phase_shift", "puck")
local etherealJauntAbility = SafeAbility(bot:GetAbilityByName("puck_ethereal_jaunt"), "puck_ethereal_jaunt", "puck")
local dreamCoilAbility = SafeAbility(bot:GetAbilityByName("puck_dream_coil"), "puck_dream_coil", "puck")
local illusoryOrbDesire, illusoryOrbLocation
local waningRiftDesire, waningRiftLocation
local phaseShiftDesire
local etherealJauntDesire
local dreamCoilDesire, dreamCoilLocation
local phaseOrbDesire, phaseOrbLocation
local isOrbEscaping = false
local botTarget
local isGoingOnSomeone
local isRetreating
local isAttacking
local mpRatio
-- The Phase Shift order's outcome, read a frame or more after it (EscapeRules.PhaseOrderStarted: its cooldown runs,
-- or she is invulnerable or channelling). A dodge's [SHy-PUCK] phase dodge result= line is printed then, not at the
-- order (game 215, t=3695: result=cast at the order, but Riki's Smoke Screen silenced her right after it, the probe
-- read cd=0.0 invuln=false, and she was hooked and died 4s later). An order not started PHASE_CONFIRM_AFTER after it
-- failed: [SHy-PUCK] phase order-failed why=silenced|stunned|hexed|other after= cast-why= mode= hp=, the dodge
-- prints result=failed, and the holds are released, so no mode is held still for a shift that is not on.
function X.ConfirmPhaseOrder()
	local pending = bot._phaseConfirm
	if pending == nil then
		return
	end
	local now = DotaTime()
	-- A confirm from before her death (EscapeRules.PhaseConfirmStale) is dropped: no order-failed, no dodge result=,
	-- no hold released. [SHy-PUCK] phase order-confirm-drop why=stale|dead after= cast-why=, once per dropped order.
	if EscapeRules.PhaseConfirmStale(now - pending.at, bot:IsAlive()) then
		bot._phaseConfirm = nil
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f puck phase order-confirm-drop why=%s after=%.2f cast-why=%s",
				now,
				bot:IsAlive() and "stale" or "dead",
				now - pending.at,
				tostring(pending.why)
			)
		)
		return
	end
	-- An order the difficulty wrapper refused (X.NotePhaseRefused, read at the order) never went out: [SHy-PUCK] phase
	-- order-failed why=difficulty-reactive|cast|gate, no dodge result= line (the dodge was dropped on purpose), and the
	-- hold is already released. Headless 302 / 303: these read as why=other with result=failed.
	local refusedWhy = pending.refused or EscapeRules.PhaseOrderRefused(bot._ohaDiffRefused, pending.at)
	if refusedWhy ~= nil then
		bot._phaseConfirm = nil
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f phase order-failed why=difficulty-%s after=%.2f cast-why=%s mode=%d hp=%.2f",
				now,
				tostring(refusedWhy),
				now - pending.at,
				tostring(pending.why),
				bot:GetActiveMode(),
				Fu.GetHP(bot)
			)
		)
		if bot._phaseOrderAt == pending.at then
			X.ReleasePhaseHold()
		end
		return
	end
	local active = bot:IsChanneling() and bot:GetCurrentActiveAbility() or nil
	local shifted = bot:HasModifier("modifier_puck_phase_shift")
		or active ~= nil and not active:IsNull() and active:GetName() == "puck_phase_shift"
	if EscapeRules.PhaseOrderStarted(phaseShiftAbility:GetCooldownTimeRemaining(), bot:IsInvulnerable(), shifted) then
		bot._phaseConfirm = nil
		if pending.dodge ~= nil then
			X.LogPhaseDodge(pending.dodge, nil, pending.how, pending.waited)
		end
		return
	end
	if now - pending.at < EscapeRules.PHASE_CONFIRM_AFTER then
		return
	end
	bot._phaseConfirm = nil
	local why = EscapeRules.PhaseOrderFailWhy(bot:IsSilenced(), bot:IsStunned(), bot:IsHexed())
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f phase order-failed why=%s after=%.2f cast-why=%s mode=%d hp=%.2f",
			now,
			why,
			now - pending.at,
			tostring(pending.why),
			bot:GetActiveMode(),
			Fu.GetHP(bot)
		)
	)
	if pending.dodge ~= nil then
		X.LogPhaseDodge(pending.dodge, "failed", tostring(pending.how) .. "/" .. why, pending.waited)
	end
	-- Only this order's hold: a newer order has its own confirm.
	if bot._phaseOrderAt == pending.at then
		X.ReleasePhaseHold()
	end
end
-- What came of a low-HP Phase Shift decision (EscapeRules.IsLowHpWhy; headless 288/289, #36: 5 of 14 cornered
-- decisions had no cast after them and the log did not say why). One line per decision:
-- [SHy-PUCK] phase low-hp-outcome result=shift|dead|no-shift (EscapeRules.LowHpPhaseOutcome) why= (the decision's)
-- decided= (its game time: a dead line prints after the respawn) after= ttd= hp= (at the decision) first= last= (what
-- her think did on the decision's think and on the last one: orb-first | orb-leaving | hold-wait | cast | rift-low |
-- shift-exit | ordered | cant-cast:<gate> | tower-escape | tower-orb-jaunt | tower-hop | exit-jaunt | danger-jaunt |
-- siphon-escape | lapsed | phase-down | difficulty) gateAge= (seconds since that last think; large: no hero think
-- ran, e.g. dead or stunned) casts= (Phase orders sent) cast= (the last order's why) orb-first= roll= (the difficulty
-- episode's reactive roll when that system is in the build: ok | fail | -). After a no-shift line no new decision is
-- tracked for EscapeRules.LOW_HP_OUTCOME_LOG_EVERY seconds.
function X.NoteLowHpGate(gate)
	local pending = bot._lowHpPending
	if pending == nil then
		return
	end
	pending.last = gate
	pending.lastAt = DotaTime()
	if pending.first == nil then
		pending.first = gate
	end
end
-- The difficulty system's reactive roll for her current danger episode (bots/lib/systems/difficulty_hooks.lua, #232,
-- not in every build): "fail" drops her reactive orders on purpose. "-" when there is none.
function X.DifficultyRoll()
	local rs = bot._ohaDiffReact
	local episode = rs ~= nil and rs.episode or nil
	if type(episode) ~= "table" or episode.allowed == nil then
		return "-"
	end
	return episode.allowed and "ok" or "fail"
end
-- Read right after the Phase Shift order (the wrapper writes bot._ohaDiffRefused inside that call, and an Orb, Rift or
-- item refusal later in the confirm window would overwrite its one slot). A refused order: the confirm is marked
-- (X.ConfirmPhaseOrder prints why=difficulty-<why>), the hold is released at once (no mode held still for a shift
-- that is not on), and Puck keeps her copy, bot._phaseRefused, for X.PhaseRefusedSkip.
function X.NotePhaseRefused(confirm)
	if confirm == nil then
		return
	end
	local rec = bot._ohaDiffRefused
	local why = EscapeRules.PhaseOrderRefused(rec, confirm.at)
	if why == nil then
		return
	end
	confirm.refused = why
	bot._phaseRefused = { why = why, episode = rec.episode, untilAt = rec.untilAt, castWhy = confirm.why }
	X.ReleasePhaseHold()
end
-- True: this Phase Shift decision is not ordered, the wrapper would refuse it again (EscapeRules.PhaseRefusedSkip).
-- [SHy-PUCK] phase skip why=difficulty-reactive|difficulty-cast episode= until= cast-why= (the refused order's) now-why=
-- hp=, once per refused episode (reactive) or per held cast decision (cast).
function X.PhaseRefusedSkip()
	local refused = bot._phaseRefused
	if refused == nil then
		return false
	end
	local rs = bot._ohaDiffReact
	local episode = rs ~= nil and rs.episode or nil
	local episodeId = type(episode) == "table" and episode.id or nil
	local now = DotaTime()
	local skip = EscapeRules.PhaseRefusedSkip(refused, X.DifficultyRoll(), episodeId, now, X.phaseWhy)
	if skip == nil then
		return false
	end
	local key = skip .. ":" .. tostring(skip == "reactive" and refused.episode or refused.untilAt)
	if bot._phaseRefusedLogKey ~= key then
		bot._phaseRefusedLogKey = key
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f phase skip why=difficulty-%s episode=%s until=%.2f cast-why=%s now-why=%s hp=%.2f",
				now,
				skip,
				tostring(refused.episode or "-"),
				type(refused.untilAt) == "number" and refused.untilAt - now or -1,
				tostring(refused.castWhy),
				tostring(X.phaseWhy),
				Fu.GetHP(bot)
			)
		)
	end
	return true
end
function X.HeroDeaths()
	local ok, deaths = pcall(function()
		return GetHeroDeaths(bot:GetPlayerID())
	end)
	return ok and deaths or nil
end
function X.StartLowHpPending(why)
	local now = DotaTime()
	if bot._lowHpPending ~= nil or now < (bot._lowHpOutcomeLogAt or -99) then
		return
	end
	bot._lowHpPending = {
		at = now,
		why = why,
		ttd = X.CorneredTtd(),
		hp = Fu.GetHP(bot),
		deaths = X.HeroDeaths(),
		casts = 0,
		roll = X.DifficultyRoll(),
	}
end
function X.TrackLowHpPhase()
	local pending = bot._lowHpPending
	if pending == nil then
		return
	end
	local now = DotaTime()
	local active = bot:IsChanneling() and bot:GetCurrentActiveAbility() or nil
	local shifted = bot:HasModifier("modifier_puck_phase_shift")
		or active ~= nil and not active:IsNull() and active:GetName() == "puck_phase_shift"
	local started = bot:IsAlive()
		and EscapeRules.PhaseOrderStarted(phaseShiftAbility:GetCooldownTimeRemaining(), bot:IsInvulnerable(), shifted)
	local deaths = X.HeroDeaths()
	local died = not bot:IsAlive() or (deaths ~= nil and pending.deaths ~= nil and deaths > pending.deaths)
	local result = EscapeRules.LowHpPhaseOutcome(now - pending.at, started, died)
	if result == nil then
		return
	end
	bot._lowHpPending = nil
	if result == "no-shift" then
		bot._lowHpOutcomeLogAt = now + EscapeRules.LOW_HP_OUTCOME_LOG_EVERY
	end
	local roll = X.DifficultyRoll()
	if pending.roll == "fail" then
		roll = "fail"
	elseif roll == "-" then
		roll = pending.roll
	end
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f phase low-hp-outcome result=%s why=%s decided=%.0f after=%.2f ttd=%.2f hp=%.2f first=%s last=%s gateAge=%.2f casts=%d cast=%s orb-first=%s roll=%s",
			now,
			result,
			tostring(pending.why),
			pending.at,
			now - pending.at,
			pending.ttd or -1,
			pending.hp or -1,
			tostring(pending.first or "-"),
			tostring(pending.last or "-"),
			pending.lastAt ~= nil and now - pending.lastAt or -1,
			pending.casts or 0,
			tostring(pending.cast or "-"),
			tostring(pending.orbFirst or "-"),
			roll
		)
	)
end
-- Diagnostic (#15): Phase Shift is channelled (game files: DOTA_ABILITY_BEHAVIOR_CHANNELLED), so any new order ends
-- it. Does Puck stay shifted for the full duration, or does the next mode order cut it short? One line per shift.
function X.TrackPhaseShift()
	pcall(X.ConfirmPhaseOrder)
	if bot._phaseProbeAt ~= nil and DotaTime() >= bot._phaseProbeAt then
		local since = DotaTime() - (bot._phaseOrderAt or DotaTime())
		-- Two probes inside the shift: 0.3s after the order and 0.15s before its end (duration 1 / 1.75 / 2.5 /
		-- 3.25s). Game 051: the one probe at 1.0s came after a rank 1 shift was over, so it said nothing.
		bot._phaseProbeAt = since < 0.5
				and bot._phaseOrderAt + math.max(0.6, phaseShiftAbility:GetSpecialValueFloat("duration") - 0.15)
			or nil
		local mods = {}
		for i = 0, bot:NumModifiers() - 1 do
			mods[#mods + 1] = tostring(bot:GetModifierName(i))
		end
		local activeNow = bot:GetCurrentActiveAbility()
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f phase-probe after=%.1f moved=%d action=%s cd=%.1f invuln=%s damaged=%s channelling=%s active=%s mods=%s",
				DotaTime(),
				since,
				-- Distance from where she ordered the shift and what she is doing now: a move or another order
				-- inside the shift means something broke the channel.
				bot._phaseOrderLoc ~= nil and GetUnitToLocationDistance(bot, bot._phaseOrderLoc) or -1,
				tostring(bot:GetCurrentActionType()),
				phaseShiftAbility:GetCooldownTimeRemaining(),
				tostring(bot:IsInvulnerable()),
				tostring(X.HurtSincePhaseOrder()),
				tostring(bot:IsChanneling()),
				activeNow ~= nil and not activeNow:IsNull() and activeNow:GetName() or "-",
				table.concat(mods, ",")
			)
		)
	end
	local active = bot:IsChanneling() and bot:GetCurrentActiveAbility() or nil
	local channelling = active ~= nil and not active:IsNull() and active:GetName() == "puck_phase_shift"
	local shifted = bot:HasModifier("modifier_puck_phase_shift") or channelling
	local track = bot._phaseTrack
	if shifted and track == nil then
		bot._phaseTrack = {
			at = DotaTime(),
			full = phaseShiftAbility:GetSpecialValueFloat("duration"),
			mode = bot:GetActiveMode(),
			by = channelling and "channel" or "modifier",
		}
	elseif shifted and track ~= nil and not track.leftLogged and bot:GetActiveMode() ~= (BOT_MODE_OUTPOST or 26) then
		-- Game 057: 4 shifts inside the hold ended at 0.3-0.7s when the mode left the hold (to attack or roam). Which
		-- mode took over, with what desire, and whether the hold was still meant to run.
		track.leftLogged = true
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f phase hold-left after=%.2f mode=%d desire=%.2f hold-for=%.2f hurt=%s hold-desire=%.2f age=%.2f invuln=%s",
				DotaTime(),
				DotaTime() - track.at,
				bot:GetActiveMode(),
				bot:GetActiveModeDesire(),
				(bot._castHoldUntil or 0) - DotaTime(),
				tostring(X.HurtSincePhaseOrder()),
				bot._outpostLastDesire or -1,
				DotaTime() - (bot._outpostLastDesireAt or -99),
				tostring(bot:IsInvulnerable())
			)
		)
	elseif not shifted and track ~= nil then
		bot._phaseTrack = nil
		-- For the 2s offensive Rift block after a shift (X.OffensiveRiftBlocked).
		bot._phaseEndAt = DotaTime()
		bot._phaseEndEscape = bot._phaseCastEscape == true
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f phase held=%.2f of=%.2f mode=%d->%d hp=%.2f by=%s exit=%s",
				DotaTime(),
				DotaTime() - track.at,
				track.full or -1,
				track.mode or -1,
				bot:GetActiveMode(),
				Fu.GetHP(bot),
				track.by or "?",
				-- She ended it herself (X.ShiftExit): a short held= then is not a broken hold.
				bot._phaseExitHow or "-"
			)
		)
		bot._phaseExitHow = nil
	end
end
-- Escape order (#15, game 044, 38:47): Puck Eul'd herself against Pudge's hook while her orb flew away unused,
-- landed among 8 enemies, was rooted and died. Her own escapes come first: tell the generic self-Eul rule
-- (bot._puckEscapeReady) and Jaunt to an orb in flight when in danger. Jaunt is ROOT_DISABLES (game files), so it
-- has to come before a root.
function X.OrbInFlight()
	for _, projectile in pairs(GetLinearProjectiles() or {}) do
		if
			projectile ~= nil
			and projectile.ability ~= nil
			and projectile.ability:GetName() == "puck_illusory_orb"
			and not Fu.IsLocationInChrono(projectile.location)
		then
			return projectile.location
		end
	end
	return nil
end
-- Alt-cast probe (#36, game 039, maintainer: "puck better alt-cast illusory orb so that it become straight"). Game
-- files (puck_illusory_orb, hero definitions; not re-checked in the 7.42 VPK): POINT | ALT_CASTABLE, curve_orb 1,
-- curve_strength 0.6. Datafeed: alt-cast launches the Orb straight ahead.
-- The cast orders have no alt flag. Game 043 turned the autocast switch on (ToggleAutoCast, the closest the bot API
-- has to the alt state) and the Orb still curved, by eye (docs/BOT_API_RUNTIME.md, discussion #50 item 2). This
-- measures it: the switch flips after every Orb, so one game has casts in both states, and each Orb's positions
-- (GetLinearProjectiles, every 0.1s) are compared with the straight line she aimed along (OrbPath.Offset).
-- [SHy-PUCK] orb-altcast before= after= behavior=: once, when the Orb is learned.
-- [SHy-PUCK] orb-path alt= why= n= aim= dev= devAt= end= endAt= jaunt= land= how=: once per Orb, when it is gone.
-- dev / end: largest and last offset from the aimed line (left +, right -); land: where a Jaunt in the flight put her;
-- jauntBy: pos (her position jumped onto the Orb) or cd (the old cooldown test), - without a Jaunt.
-- [SHy-PUCK] orb-unseen why= launched= how=: an Orb order with no Orb seen (never launched, or not in the list).
-- Temporary: remove the switch flip and these lines once a game has answered #36.
local orbAltProbed = false
local orbAltFlipWanted = false
local orbPath = nil
function X.FinishOrbPath(how)
	local path = orbPath
	orbPath = nil
	if path == nil then
		return
	end
	if path.n == 0 then
		print(
			string.format(
				"[SHy-PUCK] t=%.0f puck orb-unseen why=%s launched=%s how=%s",
				DotaTime(),
				path.why,
				tostring(path.launched == true),
				how
			)
		)
		orbAltFlipWanted = path.launched == true
		return
	end
	orbAltFlipWanted = true
	print(
		string.format(
			"[SHy-PUCK] t=%.0f puck orb-path alt=%s why=%s n=%d aim=%d dev=%d devAt=%d end=%d endAt=%d jaunt=%s land=%s from=%d,%d to=%d,%d how=%s jauntBy=%s",
			DotaTime(),
			tostring(path.alt),
			path.why,
			path.n,
			math.sqrt((path.ax - path.sx) ^ 2 + (path.ay - path.sy) ^ 2),
			path.dev,
			path.devAlong,
			path.last,
			path.lastAlong,
			path.jaunted and "yes" or "no",
			path.land ~= nil and string.format("%d", path.land) or "-",
			path.sx,
			path.sy,
			path.ax,
			path.ay,
			how,
			path.jauntBy or "-"
		)
	)
end
function X.StartOrbPath(point, why)
	if orbPath ~= nil and orbPath.n > 0 then
		X.FinishOrbPath("recast")
	end
	local here = bot:GetLocation()
	orbPath = OrbPath.New(here.x, here.y, point.x, point.y)
	orbPath.at = DotaTime()
	orbPath.why = why or "other"
	orbPath.alt = illusoryOrbAbility:GetAutoCastState()
	orbPath.jauntCd = etherealJauntAbility:GetCooldownTimeRemaining()
	orbPath.sampledAt = -999
end
-- [SHy-PUCK] orb-cast why=kill|chase|escape|push-creeps|push-hero|farm-neutrals|farm-creeps|lasthit|harass|roshan|
-- tormentor|other to= dist= mode= enemies= allies= hp=: the Orb of X.ConsiderIllusoryOrb (headless 291 t=2316: the
-- push Orb at the heroes under a Glyphed tower printed only orb-path why=other). At most once per 2s (the order is
-- given again on each think of its cast point).
function X.LogOrbCast(point, why)
	if DotaTime() < (bot._orbCastLogAt or -999) then
		return
	end
	bot._orbCastLogAt = DotaTime() + 2
	print(
		string.format(
			"[SHy-PUCK] t=%.0f orb-cast why=%s to=%.0f,%.0f dist=%.0f mode=%d enemies=%d allies=%d hp=%.2f",
			DotaTime(),
			tostring(why),
			point.x,
			point.y,
			GetUnitToLocationDistance(bot, point),
			bot:GetActiveMode(),
			#Fu.GetEnemiesNearLoc(point, 700),
			#Fu.GetAlliesNearLoc(point, 700),
			Fu.GetHP(bot)
		)
	)
end
-- Every Orb order goes through here: the time feeds the escape rules, the point the path probe.
function X.NoteOrbCast(point, why)
	bot._orbCastAt = DotaTime()
	if point ~= nil then
		pcall(X.StartOrbPath, point, why)
	end
end
function X.OwnOrbLocation()
	for _, projectile in pairs(GetLinearProjectiles() or {}) do
		if
			projectile ~= nil
			and projectile.ability ~= nil
			and projectile.location ~= nil
			and projectile.ability:GetName() == "puck_illusory_orb"
			and (type(projectile.caster) ~= "table" or projectile.caster:GetTeam() == bot:GetTeam())
		then
			return projectile.location
		end
	end
	return nil
end
-- Runs at the top of every think and inside the cast hold (CastHoldTick), so the escape Orbs are sampled too.
function X.TrackOrbPath()
	if not orbAltProbed and illusoryOrbAbility:IsTrained() then
		orbAltProbed = true
		local before = illusoryOrbAbility:GetAutoCastState()
		illusoryOrbAbility:ToggleAutoCast()
		local behavior = illusoryOrbAbility:GetBehavior()
		print(
			string.format(
				"[SHy-PUCK] t=%.0f puck orb-altcast before=%s after=%s behavior=%s",
				DotaTime(),
				tostring(before),
				tostring(illusoryOrbAbility:GetAutoCastState()),
				type(behavior) == "number" and string.format("%.0f", behavior) or tostring(behavior)
			)
		)
	end
	local path = orbPath
	if path == nil then
		-- Flip the switch for the next Orb only between casts: never inside a Phase Shift, a hold or a queued combo.
		if
			orbAltFlipWanted
			and not bot:IsChanneling()
			and bot:NumQueuedActions() == 0
			and (bot._castHoldUntil == nil or DotaTime() >= bot._castHoldUntil)
			and not bot:HasModifier("modifier_puck_phase_shift")
		then
			orbAltFlipWanted = false
			illusoryOrbAbility:ToggleAutoCast()
		end
		return
	end
	local now = DotaTime()
	if now - path.sampledAt < 0.1 then
		return
	end
	path.sampledAt = now
	-- The Orb's cooldown starts at the launch: measure from where she stands then (she may have walked into range).
	if not path.launched and illusoryOrbAbility:GetCooldownTimeRemaining() > 0 then
		path.launched = true
		path.at = now
		if path.n == 0 then
			local here = bot:GetLocation()
			path.sx, path.sy = here.x, here.y
		end
	end
	local orbAt = X.OwnOrbLocation()
	if orbAt ~= nil then
		OrbPath.Add(path, orbAt.x, orbAt.y)
	end
	-- The Jaunt: her position jumped onto the Orb since the last sample (OrbPath.JauntSeen; the Jaunt has no
	-- cooldown in the 7.42 game files, so the cooldown jump below never fired in game 091). The cooldown test stays as
	-- a fallback. jauntBy= in the orb-path line says which one saw it.
	local here = bot:GetLocation()
	local jauntCd = etherealJauntAbility:GetCooldownTimeRemaining()
	if not path.jaunted then
		local by = nil
		if
			path.px ~= nil
			and OrbPath.JauntSeen(
				path.px,
				path.py,
				here.x,
				here.y,
				orbAt ~= nil and orbAt.x or nil,
				orbAt ~= nil and orbAt.y or nil,
				path.ox,
				path.oy,
				now - path.pAt,
				bot:GetCurrentMovementSpeed()
			)
		then
			by = "pos"
		elseif jauntCd > path.jauntCd + 0.5 then
			by = "cd"
		end
		if by ~= nil then
			path.jaunted = true
			path.jauntBy = by
			path.land = OrbPath.Offset(path.sx, path.sy, path.ax, path.ay, here.x, here.y)
		end
	end
	path.jauntCd = jauntCd
	path.px, path.py, path.pAt = here.x, here.y, now
	if orbAt ~= nil then
		path.ox, path.oy = orbAt.x, orbAt.y
	end
	-- The Orb flies 1950 / 750 = 2.6s (datafeed hero 13); an order that never went out shows no Orb at all.
	if orbAt == nil and path.n > 0 then
		X.FinishOrbPath("gone")
	elseif now - path.at > 4 then
		X.FinishOrbPath(path.n > 0 and "timeout" or (path.launched and "unseen" or "no-launch"))
	elseif orbAt == nil and path.n == 0 and path.launched and now - path.at > 1 then
		X.FinishOrbPath("unseen")
	end
end
function X.DangerJaunt()
	if
		not etherealJauntAbility:IsFullyCastable()
		or bot:IsRooted()
		or DotaTime() < (bot._dangerJauntAt or -999) + 3
	then
		return false
	end
	local orbAt = X.OrbInFlight()
	if orbAt == nil or GetUnitToLocationDistance(bot, orbAt) < 500 then
		return false
	end
	local enemiesHere = #Fu.GetEnemiesNearLoc(bot:GetLocation(), 900)
	local enemiesThere = #Fu.GetEnemiesNearLoc(orbAt, 700)
	local alliesHere = #Fu.GetAlliesNearLoc(bot:GetLocation(), 900)
	local danger = bot:WasRecentlyDamagedByAnyHero(1.5) and (enemiesHere > alliesHere or Fu.GetHP(bot) < 0.5)
		or Fu.IsStunProjectileIncoming(bot, 800)
	-- Only to an orb on the escape side (away from the nearest enemies, toward our fountain). Game 064, t=2600: a
	-- danger Jaunt took her to an orb flying away from base, and she died at 43:23 farther from the fountain.
	local here = bot:GetLocation()
	local _, dirX, dirY = X.EscapePoint(1)
	local escapeSide = EscapeRules.IsOnEscapeSide(here.x, here.y, orbAt.x, orbAt.y, dirX, dirY)
	if danger and enemiesThere < enemiesHere and not escapeSide then
		if DotaTime() >= (bot._jauntSideLogAt or -999) then
			bot._jauntSideLogAt = DotaTime() + 3
			pcall(
				print,
				string.format(
					"[SHy-PUCK] t=%.0f escape-order skip=jaunt why=wrong-side enemies=%d->%d hp=%.2f",
					DotaTime(),
					enemiesHere,
					enemiesThere,
					Fu.GetHP(bot)
				)
			)
		end
		return false
	end
	if danger and enemiesThere < enemiesHere then
		X.LogEscapeAction("jaunt", "danger", orbAt)
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f escape-order used=jaunt enemies=%d->%d hp=%.2f",
				DotaTime(),
				enemiesHere,
				enemiesThere,
				Fu.GetHP(bot)
			)
		)
		bot._dangerJauntAt = DotaTime()
		bot:Action_UseAbility(etherealJauntAbility)
		return true
	end
	return false
end
-- Diagnostic (#15, game 048 64:10: Puck used Eul, not Phase Shift or Blink). In danger, what escapes she has.
-- Blink: damage puts it on a 3s cooldown (game files: blink_damage_cooldown 3.0). Every 3s at most.
function X.LogEscapeCheck(orbOut, canCast)
	if
		DotaTime() < (bot._escapeCheckLogAt or -999)
		or not bot:WasRecentlyDamagedByAnyHero(1.5)
		or Fu.GetHP(bot) > 0.5
	then
		return
	end
	bot._escapeCheckLogAt = DotaTime() + 3
	local blinkItem = X.BlinkItem()
	local blinkCd = blinkItem ~= nil and blinkItem:GetCooldownTimeRemaining() or -1
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f escape-check hp=%.2f silenced=%s canCast=%s phaseCd=%.1f orbOut=%s jauntOk=%s rooted=%s blinkCd=%.1f blink=%s siphoned=%s ready=%s enemies=%d",
			DotaTime(),
			Fu.GetHP(bot),
			tostring(bot:IsSilenced()),
			tostring(canCast),
			phaseShiftAbility:GetCooldownTimeRemaining(),
			tostring(orbOut),
			tostring(etherealJauntAbility:IsFullyCastable()),
			tostring(bot:IsRooted()),
			blinkCd,
			X.BlinkState(blinkItem),
			tostring(bot:HasModifier("modifier_death_prophet_spirit_siphon_slow")),
			tostring(bot._puckEscapeReady),
			#Fu.GetEnemiesNearLoc(bot:GetLocation(), 1000)
		)
	)
end
-- Her Blink Dagger (or an upgrade) in the main slots, or nil.
function X.BlinkItem()
	for _, name in ipairs({ "item_blink", "item_overwhelming_blink", "item_swift_blink", "item_arcane_blink" }) do
		local slot = bot:FindItemSlot(name)
		if slot >= 0 and slot <= 5 then
			local item = bot:GetItemInSlot(slot)
			if item ~= nil and not item:IsNull() then
				return item
			end
		end
	end
	return nil
end
-- ready | damage-block (hero damage puts Blink on cooldown for blink_damage_cooldown 3.0s, 7.42 items) | cooldown
-- | none. Game 064, 43:18-43:23: blinkCd=3.0 twice, the block renewed by every hit.
function X.BlinkState(blinkItem)
	if blinkItem == nil then
		return "none"
	end
	local cd = blinkItem:GetCooldownTimeRemaining()
	if cd <= 0 then
		return "ready"
	end
	if cd <= 3.0 and bot:WasRecentlyDamagedByAnyHero(3.0) then
		return "damage-block"
	end
	return "cooldown"
end
-- Where safety is for an escape: the nearest standing allied tower within SAFE_TOWER_RANGE, else our fountain
-- (#36, game 071). Returns the location and "tower" | "fountain".
local SAFE_TOWER_RANGE = 5000
function X.SafePoint()
	local best, bestDist = nil, SAFE_TOWER_RANGE
	for id = TOWER_TOP_1 or 0, TOWER_BASE_2 or 10 do
		local okTower, tower = pcall(GetTower, GetTeam(), id)
		tower = okTower and tower or nil
		if tower ~= nil and not tower:IsNull() and tower:IsAlive() then
			local dist = GetUnitToUnitDistance(bot, tower)
			if dist < bestDist then
				best, bestDist = tower, dist
			end
		end
	end
	if best ~= nil then
		return best:GetLocation(), "tower"
	end
	return Fu.GetTeamFountain(), "fountain"
end
-- The point for an escape jump of `distance`: toward safety (X.SafePoint), bent away from the visible enemy heroes
-- within 1600 only inside that (EscapeRules.SafeDirection, game 071 34:06: the exit Orb went 547 farther from home).
-- The path check looks at least 600 ahead, so a short jump does not head into a threat behind it. Returns the point,
-- the unit direction and how (safe | bent | away | fallback, kept in bot._escapeHow for the escape-action line).
-- extraThreats: more { x, y } points to keep clear of (the tower in X.TowerEscape).
function X.EscapePoint(distance, extraThreats)
	local here = bot:GetLocation()
	local enemies = {}
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local at = enemyHero:GetLocation()
			enemies[#enemies + 1] = { x = at.x, y = at.y }
		end
	end
	-- Other threats to keep clear of, e.g. the enemy tower hitting her (X.TowerEscape): { x, y } points.
	for _, threat in ipairs(extraThreats or {}) do
		enemies[#enemies + 1] = threat
	end
	local safe, safeKind = X.SafePoint()
	local dx, dy, how = EscapeRules.SafeDirection(here.x, here.y, enemies, safe.x, safe.y, math.max(distance or 0, 600))
	bot._escapeHow = tostring(how) .. "/" .. tostring(safeKind)
	return Vector(here.x + dx * distance, here.y + dy * distance, here.z), dx, dy
end
-- One line per escape action (#36, game 064: no line named the escape action or where it went).
-- jump: how far the point is; home: distance to our fountain now -> from the point; nearest: the nearest enemy
-- hero and its distance now -> to the point.
-- One line per escape. The same spell and why, still being chosen, extends the window and prints
-- nothing: a Hard roll can block the cast while the think keeps picking it (game 092, t=887-891,
-- about 70 `escape-action spell=orb why=retreat` lines). A gap, or a different spell or why, is a new escape.
-- The tower escapes are not muted: a second `spell=rift why=tower` within the window means the first order never
-- went out, and stays visible (the tower escape skips a spell that was not cast, so it does not repeat every think).
local ESCAPE_ACTION_GAP = 1.5
function X.LogEscapeAction(spell, why, point)
	local now = DotaTime()
	local key = tostring(spell) .. ":" .. tostring(why)
	local mutable = string.sub(tostring(why), 1, 5) ~= "tower"
	if mutable and key == bot._escapeActionKey and now < (bot._escapeActionUntil or -999) then
		bot._escapeActionUntil = now + ESCAPE_ACTION_GAP
		return
	end
	bot._escapeActionKey = key
	bot._escapeActionUntil = now + ESCAPE_ACTION_GAP
	local here = bot:GetLocation()
	local fountain = Fu.GetTeamFountain()
	local nearest, nearestDist = nil, math.huge
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) then
			local dist = GetUnitToUnitDistance(bot, enemyHero)
			if dist < nearestDist then
				nearest, nearestDist = enemyHero, dist
			end
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f escape-action spell=%s why=%s to=%.0f,%.0f jump=%.0f home=%.0f->%.0f nearest=%s:%.0f->%.0f enemies=%d hp=%.2f blink=%s dir=%s",
			DotaTime(),
			spell,
			why,
			point.x,
			point.y,
			(point - here):Length2D(),
			(fountain - here):Length2D(),
			(fountain - point):Length2D(),
			nearest ~= nil and (string.gsub(nearest:GetUnitName(), "npc_dota_hero_", "")) or "-",
			nearest ~= nil and nearestDist or -1,
			nearest ~= nil and GetUnitToLocationDistance(nearest, point) or -1,
			#Fu.GetEnemiesNearLoc(here, 1200),
			Fu.GetHP(bot),
			X.BlinkState(X.BlinkItem()),
			-- How the last escape direction was picked (EscapeRules.SafeDirection) and toward what.
			tostring(bot._escapeHow or "-")
		)
	)
end
-- The enemy Death Prophet whose Spirit Siphon is on her (the slow modifier is on Puck: game 064 phase-probe mods=
-- ...modifier_death_prophet_spirit_siphon_slow), or nil. Within 1200 so a far one doesn't count.
function X.SiphonSource()
	if not bot:HasModifier("modifier_death_prophet_spirit_siphon_slow") then
		return nil
	end
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1200, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and enemyHero:GetUnitName() == "npc_dota_hero_death_prophet" then
			return enemyHero
		end
	end
	return nil
end
-- Under Spirit Siphon (game 064, 4:00: siphoned at 42% HP with Phase Shift ready, she used Waning Rift and TP'd home
-- at 29%, drained during the channel). The link breaks past EscapeRules.SIPHON_BREAK (750) from Death Prophet; a Rift
-- (350) doesn't get there. In danger: Orb away first (Orb and Rift can't be cast inside the shift), then Phase Shift
-- (ConsiderPhaseShift why=siphon) blocks the drain, and the Jaunt goes once the orb is past the break distance
-- (X.ShiftExit inside the shift, here otherwise). No TP while she has one of these escapes up (bot._noTpUntil, read
-- by the TP rule in ability_item_usage_generic.lua). Returns true when it gave an order.
function X.ConsiderSiphonEscape()
	local siphoner = X.SiphonSource()
	if siphoner == nil or not (Fu.GetHP(bot) < 0.7 or Fu.IsRetreating(bot)) then
		bot._siphonEscapeFrom = nil
		return false
	end
	local mana = bot:GetMana()
	local jauntReady = etherealJauntAbility:IsFullyCastable() and not bot:IsRooted()
	local orbReady = illusoryOrbAbility:IsFullyCastable() and jauntReady and mana >= illusoryOrbAbility:GetManaCost()
	local phaseReady = phaseShiftAbility:IsFullyCastable()
	if orbReady or phaseReady or bot._siphonEscapeFrom ~= nil then
		bot._noTpUntil = math.max(bot._noTpUntil or -999, DotaTime() + 0.5)
	end
	-- Orb and Phase Shift both down (game 067, 4:04: the Orb went on a lane harass, Phase was used): Waning Rift
	-- (max_distance 350, datafeed hero 13) toward home, then the walk out past the break distance.
	local riftReady = waningRiftAbility:IsFullyCastable()
		and not bot:IsRooted()
		and mana >= waningRiftAbility:GetManaCost()
		and not bot:HasModifier("modifier_puck_phase_shift")
	local skipWhy = "-"
	if not orbReady and not phaseReady then
		if not illusoryOrbAbility:IsFullyCastable() then
			skipWhy = "orb-cd"
		elseif not jauntReady then
			skipWhy = "jaunt-down"
		else
			skipWhy = "no-mana"
		end
	end
	if DotaTime() >= (bot._siphonLogAt or -999) then
		bot._siphonLogAt = DotaTime() + 3
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f siphoned dist=%d hp=%.2f orb=%s phase=%s jaunt=%s rift=%s skip=%s tp-held=%s",
				DotaTime(),
				GetUnitToUnitDistance(bot, siphoner),
				Fu.GetHP(bot),
				tostring(orbReady),
				tostring(phaseReady),
				tostring(jauntReady),
				tostring(riftReady),
				skipWhy,
				tostring(DotaTime() < (bot._noTpUntil or -999))
			)
		)
	end
	-- The orb is past the break distance: Jaunt to it.
	local orbAt = X.OrbInFlight()
	if
		bot._siphonEscapeFrom ~= nil
		and orbAt ~= nil
		and jauntReady
		and DotaTime() - (bot._siphonOrbAt or -999) < 3
		and GetUnitToLocationDistance(siphoner, orbAt) > EscapeRules.SIPHON_BREAK + 50
	then
		bot._siphonEscapeFrom = nil
		X.LogEscapeAction("jaunt", "siphon", orbAt)
		bot:Action_UseAbility(etherealJauntAbility)
		return true
	end
	if orbReady and DotaTime() - (bot._siphonOrbAt or -999) > 3 then
		local castRange = Fu.GetProperCastRange(false, bot, illusoryOrbAbility:GetCastRange())
		local point = X.EscapePoint(castRange)
		bot._siphonOrbAt = DotaTime()
		X.NoteOrbCast(point, "siphon")
		bot._siphonEscapeFrom = siphoner
		X.LogEscapeAction("orb", "siphon", point)
		bot:Action_UseAbilityOnLocation(illusoryOrbAbility, point)
		return true
	end
	-- Hit by the drain in the last second only: no Rift for a link that is about to end.
	if not orbReady and not phaseReady and riftReady and bot:WasRecentlyDamagedByHero(siphoner, 1.0) then
		local riftDistance = waningRiftAbility:GetSpecialValueInt("max_distance")
		if riftDistance == nil or riftDistance <= 0 then
			riftDistance = 350
		end
		local point = X.EscapePoint(riftDistance - 10)
		X.LogEscapeAction("rift", "siphon", point)
		bot:Action_UseAbilityOnLocation(waningRiftAbility, point)
		return true
	end
	return false
end
-- A Phase Shift's hold ends early (she jumped out of it): free the item think, this script and the outpost hold.
function X.ReleasePhaseHold()
	bot._castHoldUntil = nil
	bot._phaseOrderAt = nil
	bot._phaseWantAt = nil
	bot._phaseWantHoldUntil = nil
	bot._phaseProbeAt = nil
end
-- Inside the shift (only CastHoldTick runs then). Two ways out, each once per shift:
-- 1. Spirit Siphon: the orb she threw before the shift is past the break distance from Death Prophet: Jaunt to it.
-- 2. An escape shift with an Orb out: Jaunt to it (X.EscapeShiftJaunt).
-- 3. The shift's last 0.2s with an enemy on her: Blink away first, before a projectile that waited for the shift's
--    end lands and renews Blink's damage block (game 064, 43:16: Death Coil landed as the shift ended, tti=0.04,
--    and Blink read 3.0 for the rest of the fight).
-- An escape shift (bot._phaseCastEscape): Jaunt to the Orb so she is gone when the enemies waiting for the shift to
-- end hit (game 068: 7 of 10 deaths 1-3s after a shift in place). EscapeRules.ShiftJauntNow: early (from 0.15s when
-- no stun or projectile is due at her, from 0.5s anyway) once the Orb's spot passes X.ExitJauntCheck; else in the
-- shift's last 0.2s or before the Orb ends. With no Orb out and the Orb ready again (off cooldown during the shift),
-- she throws it home in the shift's last ORB_EXIT_BEFORE_END seconds; that cast ends the shift (the Orb does not
-- ignore channels, game files), and X.ExitOrbJaunt follows it.
-- [SHy-PUCK] phase-exit jaunt when=early|end|orb-end dist= need= gain= since= hp=, on each Jaunt; phase-exit
-- skip=jaunt why=wrong-side|near|crowded|no-gain|in-range when= dist= need= gain= enemies=here->orb since= hp=, at the
-- end / orb-end checks only, once per 3s. The late Orb prints escape-action spell=orb why=phase-exit.
function X.EscapeShiftJaunt(orderAt, since, duration)
	if bot._phaseCastEscape ~= true or bot._phaseTrack == nil or bot:IsRooted() then
		return false
	end
	if not etherealJauntAbility:IsFullyCastable() then
		return false
	end
	local orbAt = X.OrbInFlight()
	if orbAt == nil then
		if illusoryOrbAbility:IsFullyCastable() and since >= duration - EscapeRules.ORB_EXIT_BEFORE_END then
			local castRange = Fu.GetProperCastRange(false, bot, illusoryOrbAbility:GetCastRange())
			local point = X.EscapePoint(castRange)
			bot._phaseExitFor = orderAt
			bot._phaseExitHow = "orb"
			X.NoteOrbCast(point, "phase-exit")
			bot._exitOrbAt = DotaTime()
			-- No TP while it flies (#191): the TP rule runs before this script in the next think.
			bot._noTpUntil = math.max(bot._noTpUntil or -999, DotaTime() + 1.0)
			X.LogEscapeAction("orb", "phase-exit", point)
			X.ReleasePhaseHold()
			bot:Action_UseAbilityOnLocation(illusoryOrbAbility, point)
			return true
		end
		return false
	end
	local sinceOrb = bot._orbCastAt ~= nil and DotaTime() - bot._orbCastAt or nil
	local threatDue = false
	if since < EscapeRules.EARLY_JAUNT_AFTER then
		local okLinear, threat =
			pcall(Fu.FindLinearProjectileIncoming, bot, phaseShiftAbility:GetCastPoint(), "cyclone")
		threatDue = okLinear and threat ~= nil
			or Fu.IsStunProjectileIncoming(bot, 1000)
			or Fu.IsUnitTargetProjectileIncoming(bot, 1000)
	end
	local now, when = EscapeRules.ShiftJauntNow(since, duration, sinceOrb, X.OrbFlightTime(), threatDue)
	if not now then
		return false
	end
	local check = X.ExitJauntCheck(orbAt)
	if check.ok then
		bot._phaseExitFor = orderAt
		bot._phaseExitHow = "jaunt-orb"
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f phase-exit jaunt when=%s dist=%.0f need=%.0f gain=%.0f since=%.2f hp=%.2f",
				DotaTime(),
				tostring(when),
				check.dist,
				check.need,
				check.gain or -1,
				since,
				Fu.GetHP(bot)
			)
		)
		X.LogEscapeAction("jaunt", "phase-end", orbAt)
		X.ReleasePhaseHold()
		bot:Action_UseAbility(etherealJauntAbility)
		return true
	end
	-- An early check that fails is normal while the Orb flies out; only the late ones are logged.
	if when ~= "early" and DotaTime() >= (bot._phaseExitSkipLogAt or -999) then
		bot._phaseExitSkipLogAt = DotaTime() + 3
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f phase-exit skip=jaunt why=%s when=%s dist=%.0f need=%.0f gain=%.0f enemies=%d->%d since=%.2f hp=%.2f",
				DotaTime(),
				tostring(check.why),
				tostring(when),
				check.dist,
				check.need,
				check.gain or -1,
				check.enemiesHere,
				check.enemiesThere,
				since,
				Fu.GetHP(bot)
			)
		)
	end
	return false
end
-- Is the Orb at orbAt a way out (EscapeRules.ExitJauntOk)? need: EscapeRules.ExitJauntNeed of the path the Orb has
-- flown (orb_speed x time since it left, cast point 0.1, datafeed hero 13); gain: against the nearest enemy hero
-- within 1600 (its distance to the Orb minus its distance to her). Returns { ok, why, dist, need, gain, enemiesHere,
-- enemiesThere }.
function X.ExitJauntCheck(orbAt)
	local here = bot:GetLocation()
	local _, dirX, dirY = X.EscapePoint(1)
	local dist = GetUnitToLocationDistance(bot, orbAt)
	local escapeSide = EscapeRules.IsOnEscapeSide(here.x, here.y, orbAt.x, orbAt.y, dirX, dirY)
	local enemiesHere = #Fu.GetEnemiesNearLoc(here, 700)
	local enemiesThere = #Fu.GetEnemiesNearLoc(orbAt, 700)
	local pathFlown = nil
	local speed = illusoryOrbAbility:GetSpecialValueInt("orb_speed")
	if bot._orbCastAt ~= nil and speed ~= nil and speed > 0 then
		pathFlown = speed * math.max(0, DotaTime() - bot._orbCastAt - illusoryOrbAbility:GetCastPoint())
	end
	local need = EscapeRules.ExitJauntNeed(pathFlown)
	local nearest, nearestDist = nil, nil
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local enemyDist = GetUnitToUnitDistance(bot, enemyHero)
			if nearestDist == nil or enemyDist < nearestDist then
				nearest, nearestDist = enemyHero, enemyDist
			end
		end
	end
	local orbToEnemy = nearest ~= nil and GetUnitToLocationDistance(nearest, orbAt) or nil
	local enemyRange = nearest ~= nil and nearest:GetAttackRange() or nil
	local ok, why, gain =
		EscapeRules.ExitJauntOk(dist, need, escapeSide, enemiesThere, enemiesHere, nearestDist, orbToEnemy, enemyRange)
	return {
		ok = ok,
		why = why,
		dist = dist,
		need = need,
		gain = gain,
		enemiesHere = enemiesHere,
		enemiesThere = enemiesThere,
	}
end
-- The Orb thrown at a shift's end (X.EscapeShiftJaunt, bot._exitOrbAt): Jaunt to it once it passes X.ExitJauntCheck,
-- within the Orb's flight. Runs before the danger Jaunt. [SHy-PUCK] escape-action spell=jaunt why=exit-orb.
function X.ExitOrbJaunt()
	local thrownAt = bot._exitOrbAt
	if thrownAt == nil then
		return false
	end
	local flight = X.OrbFlightTime() or 2.6
	if DotaTime() - thrownAt > flight + 0.2 then
		bot._exitOrbAt = nil
		return false
	end
	if not etherealJauntAbility:IsFullyCastable() or bot:IsRooted() then
		return false
	end
	local orbAt = X.OrbInFlight()
	if orbAt == nil then
		return false
	end
	local check = X.ExitJauntCheck(orbAt)
	if not check.ok then
		-- Game 071, t=2046-2049: the exit Orb flew out and no Jaunt came, with nothing in the log to say why.
		if DotaTime() - thrownAt > 1.0 and DotaTime() >= (bot._exitOrbSkipLogAt or -999) then
			bot._exitOrbSkipLogAt = DotaTime() + 3
			pcall(
				print,
				string.format(
					"[SHy-PUCK] t=%.0f phase-exit skip=jaunt why=%s when=exit-orb dist=%.0f need=%.0f gain=%.0f enemies=%d->%d since=%.2f hp=%.2f",
					DotaTime(),
					tostring(check.why),
					check.dist,
					check.need,
					check.gain or -1,
					check.enemiesHere,
					check.enemiesThere,
					DotaTime() - thrownAt,
					Fu.GetHP(bot)
				)
			)
		end
		return false
	end
	bot._exitOrbAt = nil
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f phase-exit jaunt when=exit-orb dist=%.0f need=%.0f gain=%.0f since=%.2f hp=%.2f",
			DotaTime(),
			check.dist,
			check.need,
			check.gain or -1,
			DotaTime() - thrownAt,
			Fu.GetHP(bot)
		)
	)
	X.LogEscapeAction("jaunt", "exit-orb", orbAt)
	bot:Action_UseAbility(etherealJauntAbility)
	return true
end
function X.ShiftExit()
	local orderAt = bot._phaseOrderAt
	if orderAt == nil or bot._phaseExitFor == orderAt then
		return
	end
	local since = DotaTime() - orderAt
	if since < 0.15 then
		return
	end
	local siphoner = bot._siphonEscapeFrom
	if
		siphoner ~= nil
		and not siphoner:IsNull()
		and etherealJauntAbility:IsFullyCastable()
		and not bot:IsRooted()
		and DotaTime() - (bot._siphonOrbAt or -999) < 3
	then
		local orbAt = X.OrbInFlight()
		if orbAt ~= nil and GetUnitToLocationDistance(siphoner, orbAt) > EscapeRules.SIPHON_BREAK + 50 then
			bot._phaseExitFor = orderAt
			bot._phaseExitHow = "jaunt"
			bot._siphonEscapeFrom = nil
			X.LogEscapeAction("jaunt", "siphon", orbAt)
			X.ReleasePhaseHold()
			bot:Action_UseAbility(etherealJauntAbility)
			return true
		end
	end
	local duration = phaseShiftAbility:GetSpecialValueFloat("duration")
	local okJaunt, jaunted = pcall(X.EscapeShiftJaunt, orderAt, since, duration)
	if okJaunt and jaunted then
		return true
	end
	-- The shift must still be on (TrackPhaseShift keeps bot._phaseTrack while it is), and it must have been an escape
	-- shift: after a dodge in a fight she is winning, Blink (her initiation item) stays unless she is under 35%.
	local castWhy = tostring(bot._phaseCastWhy)
	if
		since < duration - 0.2
		or since > duration + 0.1
		or bot._phaseTrack == nil
		or string.sub(castWhy, 1, 5) == "dodge" and Fu.GetHP(bot) >= 0.35
	then
		return
	end
	local blinkItem = X.BlinkItem()
	if blinkItem == nil or not blinkItem:IsFullyCastable() then
		return
	end
	local enemies = #Fu.GetEnemiesNearLoc(bot:GetLocation(), 1200)
	local allies = #Fu.GetAlliesNearLoc(bot:GetLocation(), 1200)
	if enemies < 1 or (Fu.GetHP(bot) >= 0.6 and enemies <= allies) then
		return
	end
	bot._phaseExitFor = orderAt
	bot._phaseExitHow = "blink"
	-- 1150: inside blink_range 1200 (7.42 items_all.txt; a point beyond it lands at blink_range_clamp 960).
	local point = X.EscapePoint(1150)
	X.LogEscapeAction("blink", "phase-end", point)
	X.ReleasePhaseHold()
	bot:Action_UseAbilityOnLocation(blinkItem, point)
	return true
end
-- Hit by a hero after the Phase Shift order (0.1s for the cast): the shift is not on, so stop holding
-- (game 048, t=752: Puck died at 31% HP within a second of the order, under the hold).
function X.HurtSincePhaseOrder()
	if bot._phaseOrderAt == nil then
		return false
	end
	local since = DotaTime() - bot._phaseOrderAt - 0.1
	return since > 0.05 and bot:WasRecentlyDamagedByAnyHero(since)
end
-- The cast hold (bot._castHoldUntil) pauses the item think, and with it SkillsComplement. The item think calls
-- this instead, so the Phase Shift probe and the "hit: release the hold" check keep running inside the shift
-- (game 051: every probe printed only after the hold, 1.1s to 3.3s after the order).
function X.CastHoldTick()
	pcall(X.SampleHp)
	pcall(X.TrackAssassinateMark)
	pcall(X.TrackOrbPath)
	local okHold, errHold = pcall(X.HoldTpInDanger)
	if not okHold then
		X.LogStepError("HoldTpInDanger", errHold)
	end
	pcall(X.TrackPhaseShift)
	pcall(X.ShiftExit)
	pcall(X.LowRiftTick)
	-- An escape-low Rift's hold is not released by hits: she is being hit, that is why she Rifts (an old Phase Shift
	-- order made HurtSincePhaseOrder true at every hit).
	if bot._castHoldUntil ~= nil and not X.RiftHoldOn() and X.HurtSincePhaseOrder() then
		bot._castHoldUntil = nil
	end
end
-- No TP while siphoned or next to a hero that is hitting her (EscapeRules.HoldTp, #36 game 067 4:05), while Roshan,
-- an enemy tower or (under 50% HP) creeps are hitting her, or while her exit Orb is in flight with the Jaunt ready
-- (#191, games 073 t=2379 and 074 t=6323: TPs at 0.09 and 0.14 HP the think after a full shift). Runs at the top
-- of every think, after the escape-low Rift tick (a think whose tick ordered the Rift returns before it) and before
-- the returns for the shift, the cast hold and silence (silence stops spells, not the TP).
-- The item think runs the TP rule before this script, so the window rolls 1s ahead of the last check.
-- [SHy-PUCK] tp-hold why=siphoned|hit-near|exit-orb|roshan|tower|units hitter= dist= hp= unitAge= towerAge=, when
-- the why changes or at most once per 3s.
function X.HoldTpInDanger()
	local now = DotaTime()
	local siphoned = bot:HasModifier("modifier_death_prophet_spirit_siphon_slow")
	local hitter, hitterDist = nil, nil
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, EscapeRules.TP_HOLD_RANGE, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and bot:WasRecentlyDamagedByHero(enemyHero, 2.0) then
			local dist = GetUnitToUnitDistance(bot, enemyHero)
			if hitterDist == nil or dist < hitterDist then
				hitter, hitterDist = enemyHero, dist
			end
		end
	end
	-- The last hits by creeps and by an enemy tower (kept across the shift, EscapeRules.HitAge).
	if bot:WasRecentlyDamagedByCreep(0.5) or X.UnitAttackers() > 0 then
		bot._puckUnitHitAt = now
	end
	if bot:WasRecentlyDamagedByTower(0.5) then
		bot._puckTowerHitAt = now
	end
	-- Roshan within 700 of her attacking her (he is in the neutral creep list; whether his hits count for
	-- WasRecentlyDamagedByCreep is unverified, so his attack target is read too).
	local roshanNear = false
	for _, creep in pairs(bot:GetNearbyNeutralCreeps(700) or {}) do
		if Fu.IsRoshan(creep) then
			roshanNear = true
			if creep:GetAttackTarget() == bot then
				bot._puckUnitHitAt = now
			end
		end
	end
	local shiftAt = bot._phaseOrderAt
	local shiftEnd = shiftAt ~= nil and shiftAt + phaseShiftAbility:GetSpecialValueFloat("duration") or nil
	local unitAge = EscapeRules.HitAge(now, bot._puckUnitHitAt, shiftAt, shiftEnd)
	local towerAge = EscapeRules.HitAge(now, bot._puckTowerHitAt, shiftAt, shiftEnd)
	local hold, why = EscapeRules.HoldTp(siphoned, hitterDist, {
		exitOrb = X.ExitOrbOut(),
		roshan = roshanNear and unitAge ~= nil and unitAge <= EscapeRules.TP_HOLD_HIT_AGE,
		towerAge = towerAge,
		unitAge = unitAge,
		hp = Fu.GetHP(bot),
	})
	if not hold then
		return false
	end
	bot._noTpUntil = math.max(bot._noTpUntil or -999, now + 1.0)
	-- Own log fields: bot._tpHoldLogAt belongs to the generic TP rule's [SHy-TP] tp-hold line.
	if why ~= bot._puckTpHoldWhy or now >= (bot._puckTpHoldLogAt or -999) then
		bot._puckTpHoldWhy = why
		bot._puckTpHoldLogAt = now + 3
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f tp-hold why=%s hitter=%s dist=%d hp=%.2f unitAge=%.1f towerAge=%.1f",
				now,
				tostring(why),
				hitter ~= nil and (string.gsub(hitter:GetUnitName(), "npc_dota_hero_", "")) or "-",
				hitterDist or -1,
				Fu.GetHP(bot),
				unitAge or -1,
				towerAge or -1
			)
		)
	end
	return true
end
-- Her exit Orb (thrown at a shift's end, bot._exitOrbAt) is in flight and the Jaunt to it is ready: no TP, the
-- Jaunt is the way out (X.ExitOrbJaunt).
function X.ExitOrbOut()
	local thrownAt = bot._exitOrbAt
	if thrownAt == nil or DotaTime() - thrownAt > (X.OrbFlightTime() or 2.6) + 0.2 then
		return false
	end
	return etherealJauntAbility:IsFullyCastable() and not bot:IsRooted() and X.OrbInFlight() ~= nil
end
-- HP samples (every 0.2s, the last 1.5s) for the HP drop over the last second (X.HpLoss).
function X.SampleHp()
	local now = DotaTime()
	local samples = bot._puckHpSamples or {}
	bot._puckHpSamples = samples
	local last = samples[#samples]
	if last == nil or now - last.t >= 0.2 then
		samples[#samples + 1] = { t = now, hp = Fu.GetHP(bot) }
	end
	while #samples > 0 and now - samples[1].t > 1.5 do
		table.remove(samples, 1)
	end
end
-- The HP lost over the last second (share of max HP; 0 when it rose).
function X.HpLoss()
	local now = DotaTime()
	local highest = Fu.GetHP(bot)
	for _, sample in ipairs(bot._puckHpSamples or {}) do
		if now - sample.t <= 1.0 and sample.hp > highest then
			highest = sample.hp
		end
	end
	return highest - Fu.GetHP(bot)
end
-- Seconds until she dies at the fastest HP loss of the last second: the [SHy-CORNERED] line's ttd
-- (LastWillRules.SecondsToDie on the HP samples bots/lib/systems/last_will.lua keeps in bot._lastWillHp every item
-- think). Without those samples, her own: HP / the drop over the last second. nil: not losing HP.
function X.CorneredTtd()
	local samples = bot._lastWillHp
	if samples ~= nil and #samples > 0 then
		return LastWillRules.SecondsToDie(samples, DotaTime(), bot:GetHealth())
	end
	local loss = X.HpLoss()
	if loss <= 0 then
		return nil
	end
	return Fu.GetHP(bot) / loss
end
-- The nearest visible enemy hero (not an illusion) within his attack range + EscapeRules.CORNERED_REACH_PAD of her:
-- the hero, the distance and that reach; nil when there is none.
function X.HeroInReach()
	local best, bestDist, bestReach = nil, nil, nil
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			local dist = GetUnitToUnitDistance(bot, enemyHero)
			local reach = enemyHero:GetAttackRange() + EscapeRules.CORNERED_REACH_PAD
			if dist <= reach and (bestDist == nil or dist < bestDist) then
				best, bestDist, bestReach = enemyHero, dist, reach
			end
		end
	end
	return best, bestDist, bestReach
end
-- Which Fu.CanNotUseAbility gate holds her, for the lines that say she could not cast (tower-jaunt-skip
-- why=cant-cast, phase assassinate-due-blocked; game 227 t=40-42 and game 234 t=3402 did not say): queued=N,
-- casting=<spell>, using=<spell>, channel=<spell>, silenced, stunned, hexed, nightmared, invulnerable, other (another
-- modifier of that check), or "-" when nothing holds her.
function X.CantCastGate()
	local queued = bot:NumQueuedActions() or 0
	if queued > 0 then
		return "queued=" .. tostring(queued)
	end
	local active = bot:GetCurrentActiveAbility()
	local activeName = active ~= nil and not active:IsNull() and active:GetName() or "-"
	if bot:IsCastingAbility() then
		return "casting=" .. activeName
	end
	if bot:IsUsingAbility() then
		return "using=" .. activeName
	end
	if bot:IsChanneling() then
		return "channel=" .. activeName
	end
	if bot:IsSilenced() then
		return "silenced"
	end
	if bot:IsStunned() then
		return "stunned"
	end
	if bot:IsHexed() then
		return "hexed"
	end
	if bot:IsNightmared() then
		return "nightmared"
	end
	if bot:IsInvulnerable() then
		return "invulnerable"
	end
	if Fu.CanNotUseAbility(bot) then
		return "other"
	end
	return "-"
end
-- An enemy hero within 600 that hit her in the last 2s.
function X.HeroOnHer()
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and bot:WasRecentlyDamagedByHero(enemyHero, 2.0) then
			return true
		end
	end
	return false
end
-- A Jaunt to an Orb in flight gets her out now (X.ExitJauntCheck).
function X.ExitJauntReady()
	if not etherealJauntAbility:IsFullyCastable() or bot:IsRooted() then
		return false
	end
	local orbAt = X.OrbInFlight()
	return orbAt ~= nil and X.ExitJauntCheck(orbAt).ok == true
end
-- An escape Rift is wanted now (EscapeRules.EscapeRiftNow): low, a hero or 2+ units on her, no Jaunt out. Not for
-- EscapeRules.LOW_RIFT_SKIP after an escape-low Rift that never went out (X.FinishLowRift), so the low-HP Phase
-- Shift is not declined for it (phase skip=move-out) and the walk goes out.
function X.EscapeRiftWanted()
	if DotaTime() < (bot._lowRiftSkipUntil or -1) then
		return false
	end
	return EscapeRules.EscapeRiftNow(Fu.GetHP(bot), X.HeroOnHer(), X.UnitAttackers(), X.ExitJauntReady())
end
-- The escape-low Rift with a cast hold (EscapeRules.EscapeRiftStep, #191 game 091 t=1594-1595: about 36 orders in
-- 1.5s, each cut by Valve's retreat Think inside the 0.1s cast point; no Rift, dead at 2% HP). One escape is
-- bot._lowRift = { at, wantAt, orders, held, orderAt, holdFor, from, askUntil, castHoldUntil }: the outpost mode's
-- hold is asked for (bot._phaseHoldAskUntil; its desire 1.5 is above retreat's), the Rift is ordered once that hold
-- is the active mode (or after LOW_RIFT_WAIT), and the cast hold (bot._castHoldUntil: no item order, no spell
-- order) lasts the cast point (0.1s, datafeed hero 13, 7.42) + CAST_ORDER_SLACK + 0.2s for a turn.
-- [SHy-PUCK] escape-action spell=rift why=escape-low: once per escape; [SHy-PUCK] rift-low result=: its end.
function X.LowRiftHoldFor()
	return (waningRiftAbility:GetCastPoint() or 0.1) + EscapeRules.CAST_ORDER_SLACK + 0.2
end
-- True while an escape-low Rift order is in its cast hold: hits do not release that hold (X.CastHoldTick).
function X.RiftHoldOn()
	local state = bot._lowRift
	return state ~= nil and state.orderAt ~= nil and DotaTime() - state.orderAt < state.holdFor
end
function X.FinishLowRift(result, why)
	local state = bot._lowRift
	bot._lowRift = nil
	if state == nil then
		return
	end
	local now = DotaTime()
	-- Free the holds this Rift set (a Phase Shift or a dodge may have asked for its own since).
	if bot._castHoldUntil ~= nil and bot._castHoldUntil == state.castHoldUntil then
		bot._castHoldUntil = nil
	end
	if bot._phaseHoldAskUntil ~= nil and bot._phaseHoldAskUntil == state.askUntil then
		bot._phaseHoldAskUntil = now
	end
	if why == "timeout" then
		bot._lowRiftSkipUntil = now + EscapeRules.LOW_RIFT_SKIP
	end
	local here = bot:GetLocation()
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f puck rift-low result=%s why=%s after=%.2f orders=%d held=%d mode=%d moved=%d hp=%.2f",
			now,
			result,
			why,
			now - state.at,
			state.orders,
			state.held,
			bot:GetActiveMode(),
			math.sqrt((here.x - state.from.x) ^ 2 + (here.y - state.from.y) ^ 2),
			Fu.GetHP(bot)
		)
	)
end
-- True when an escape-low Rift order can go out this think: not inside a Phase Shift or another cast hold,
-- and the Rift itself is usable. A Rift order during the shift would end it.
function X.LowRiftCanCast()
	local now = DotaTime()
	if bot._castHoldUntil ~= nil and now < bot._castHoldUntil and not X.RiftHoldOn() then
		return false
	end
	if bot:HasModifier("modifier_puck_phase_shift") then
		return false
	end
	if bot._phaseOrderAt ~= nil and phaseShiftAbility:GetCooldownTimeRemaining() > 0 then
		local duration = phaseShiftAbility:GetSpecialValueFloat("duration") or 1
		if now - bot._phaseOrderAt < duration + 0.05 then
			return false
		end
	end
	if not waningRiftAbility:IsFullyCastable() or Fu.CanNotUseAbility(bot) then
		return false
	end
	return true
end
function X.LowRiftPoint()
	local moveDistance = waningRiftAbility:GetSpecialValueInt("max_distance")
	if moveDistance == nil or moveDistance <= 0 then
		moveDistance = 350
	end
	return X.EscapePoint(moveDistance - 10)
end
-- Bookkeeping for one escape-low Rift order (the cast itself is the caller's).
function X.MarkLowRiftOrdered(state)
	local now = DotaTime()
	state.orders = state.orders + 1
	if bot:GetActiveMode() == (BOT_MODE_OUTPOST or 26) then
		state.held = state.held + 1
	end
	state.orderAt = now
	state.wantAt = now
	state.castHoldUntil = math.max(bot._castHoldUntil or -1, now + state.holdFor)
	bot._castHoldUntil = state.castHoldUntil
	state.askUntil = math.max(bot._phaseHoldAskUntil or -1, now + state.holdFor + 0.1)
	bot._phaseHoldAskUntil = state.askUntil
end
-- Every think (SkillsComplement) and inside the cast hold (X.CastHoldTick): ends an escape once the Rift is out, the
-- wait ran out or the Rift is no longer wanted, and issues the Rift when the step says order and she still wants it.
-- A later think may order again; there is no orders == 0 check. The want used to be refreshed only in
-- ConsiderWaningRift, which SkillsComplement reaches last, so a Phase Shift wait returned first and the escape
-- lapsed. why=stale: left open (she died; the think may not run while dead), with no skip after it. Returns true
-- when this think ordered the Rift (the caller stops). The tick runs at the top of SkillsComplement, before the
-- dodge Phase Shift.
function X.LowRiftTick()
	local state = bot._lowRift
	if state == nil then
		return false
	end
	if not bot:IsAlive() then
		X.FinishLowRift("no-cast", "dead")
		return false
	end
	local now = DotaTime()
	local still = false
	local okWant, wanted = pcall(X.EscapeRiftWanted)
	if okWant and wanted == true then
		still = true
		state.wantAt = now
	end
	-- The want is not read inside the cast hold (SkillsComplement does not run): count from the hold's end.
	local wantRef = math.max(state.wantAt, state.orderAt ~= nil and state.orderAt + state.holdFor or -999)
	local step = EscapeRules.EscapeRiftStep(
		now - state.at,
		still and 0 or now - wantRef,
		bot:GetActiveMode() == (BOT_MODE_OUTPOST or 26),
		state.orderAt ~= nil and now - state.orderAt or nil,
		state.holdFor,
		waningRiftAbility:GetCooldownTimeRemaining() > 0
	)
	if step == "cast" then
		-- other-order: the Rift went out from another order (a tower-escape Rift) before this one's.
		X.FinishLowRift("cast", state.orders > 0 and "cast" or "other-order")
		return false
	end
	local canCast = false
	local okCast, castable = pcall(X.LowRiftCanCast)
	if okCast and castable == true then
		canCast = true
	end
	if still and EscapeRules.LowRiftIssueFromTick(step, canCast) and not X.LowRiftYieldsToDodge(state) then
		local point = X.LowRiftPoint()
		bot:Action_UseAbilityOnLocation(waningRiftAbility, point)
		X.MarkLowRiftOrdered(state)
		X.riftWhy = "escape-low"
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f puck rift why=%s via=tick heroes=%d dist=%d",
				now,
				"escape-low",
				#Fu.GetEnemiesNearLoc(point, waningRiftAbility:GetSpecialValueInt("radius")),
				GetUnitToLocationDistance(bot, point)
			)
		)
		return true
	end
	-- The outpost hold only while she still wants the Rift: an escape she stopped wanting does not keep her
	-- standing still until it lapses.
	if still and state.orders == 0 and (step == "wait" or step == "order") then
		state.askUntil = math.max(bot._phaseHoldAskUntil or -1, now + 0.3)
		bot._phaseHoldAskUntil = state.askUntil
	end
	if step == "timeout" or step == "lapsed" or step == "stale" then
		X.FinishLowRift("no-cast", step)
	end
	return false
end
-- A dodge Phase Shift goes before the escape-low Rift (EscapeRules.LowRiftYieldsToDodge): the tick gives no Rift
-- order while a dodge is wanted, or a skillshot the shift answers reaches her before the Rift's cast point plus a
-- margin. [SHy-PUCK] rift-low yield=dodge spell= tti= want=yes|no hp=, once per escape.
function X.LowRiftYieldsToDodge(state)
	local now = DotaTime()
	local want = bot._phaseDodgeWant
	local tti, spell = nil, "-"
	if want == nil and phaseShiftAbility:IsFullyCastable() then
		tti, spell = X.PhaseDodgeThreat()
	end
	local yield = EscapeRules.LowRiftYieldsToDodge(
		want ~= nil and now - want.at or nil,
		tti,
		phaseShiftAbility:IsFullyCastable(),
		waningRiftAbility:GetCastPoint()
	)
	if yield and not state.dodgeYieldLogged then
		state.dodgeYieldLogged = true
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f puck rift-low yield=dodge spell=%s tti=%.2f want=%s hp=%.2f",
				now,
				want ~= nil and tostring(want.spell) or tostring(spell),
				want ~= nil and (want.tti or -1) or (tti or -1),
				want ~= nil and "yes" or "no",
				Fu.GetHP(bot)
			)
		)
	end
	return yield
end
-- The escape-low Rift wanted this think: true when the Rift order goes out now, false while it waits for the hold.
function X.LowRiftStep(point)
	local now = DotaTime()
	local state = bot._lowRift
	if state == nil then
		local here = bot:GetLocation()
		state = {
			at = now,
			wantAt = now,
			orders = 0,
			held = 0,
			holdFor = X.LowRiftHoldFor(),
			from = { x = here.x, y = here.y },
		}
		bot._lowRift = state
		X.LogEscapeAction("rift", "escape-low", point)
	end
	state.wantAt = now
	local holdUp = bot:GetActiveMode() == (BOT_MODE_OUTPOST or 26)
	local step = EscapeRules.EscapeRiftStep(
		now - state.at,
		0,
		holdUp,
		state.orderAt ~= nil and now - state.orderAt or nil,
		state.holdFor,
		waningRiftAbility:GetCooldownTimeRemaining() > 0
	)
	if step == "order" and X.LowRiftYieldsToDodge(state) then
		step = "wait"
	end
	if step == "order" then
		X.MarkLowRiftOrdered(state)
		return true
	end
	if step == "wait" or step == "hold" then
		state.askUntil = math.max(bot._phaseHoldAskUntil or -1, now + 0.3)
		bot._phaseHoldAskUntil = state.askUntil
		return false
	end
	-- cast / timeout / lapsed / stale: the escape ends here.
	X.LowRiftTick()
	return false
end
-- Enemy non-hero units (creeps, zombies, summons) within 700 attacking her.
function X.UnitAttackers()
	local count = 0
	for _, unit in pairs(bot:GetNearbyCreeps(700, true) or {}) do
		if Fu.IsValid(unit) and unit:GetAttackTarget() == bot then
			count = count + 1
		end
	end
	return count
end
-- The nearest enemy Undying Tombstone (zombies spawn by every enemy within its radius 1200, datafeed hero 85), its
-- distance or -1. Only read when the low-HP Phase rule fires, for the log.
function X.TombstoneDistance()
	local best = -1
	for _, unit in pairs(GetUnitList(UNIT_LIST_ENEMIES) or {}) do
		if
			unit ~= nil
			and not unit:IsNull()
			and unit:IsAlive()
			and string.find(unit:GetUnitName(), "npc_dota_unit_tombstone", 1, true)
		then
			local dist = GetUnitToUnitDistance(bot, unit)
			if best < 0 or dist < best then
				best = dist
			end
		end
	end
	return best
end
-- (live game 5037a70, t=673) A tracking dodge fires by time as well as range: a shot that lands within
-- EscapeRules.PHASE_NOW_TTI plus her reaction time (DodgeRules.ReactTime: latency 0.1 + cast point 0.01, datafeed
-- hero 13), 0.46s. Sniper's Assassinate flies at 2500 (local/game-data/2026-12-11 npc_dota_hero_sniper.txt,
-- projectile_speed), so 400 units were 0.16s: the 0.2s dodge wait let it land first (result=late how=cant-cast).
function X.TrackingDodgeMaxTti()
	return EscapeRules.PHASE_NOW_TTI + DodgeRules.ReactTime(phaseShiftAbility:GetCastPoint())
end
-- The unit-target projectile a dodge Phase Shift is for (Fu.FindUnitTargetProjectileThreat: within range, or
-- landing within X.TrackingDodgeMaxTti), or nil. pcall: absent on builds without the helper.
function X.TrackingDodgeThreat(range)
	if Fu.FindUnitTargetProjectileThreat == nil then
		return nil
	end
	local ok, threat = pcall(Fu.FindUnitTargetProjectileThreat, bot, range, X.TrackingDodgeMaxTti())
	if ok and type(threat) == "table" and type(threat.tti) == "number" then
		return threat
	end
	return nil
end
-- Time to impact, spell and speed source of the projectile a dodge Phase Shift is for: the sooner of the linear
-- skillshot (#134, Fu.FindLinearProjectileIncoming) and the tracking projectile (X.TrackingDodgeThreat, range
-- 600: the dodge-stun range, a superset of the dodge-projectile 400), else nil, "-", "-".
function X.PhaseDodgeThreat()
	local tti, spell, src = nil, "-", "-"
	if Fu.FindLinearProjectileIncoming ~= nil then
		local ok, threat = pcall(Fu.FindLinearProjectileIncoming, bot, phaseShiftAbility:GetCastPoint(), "cyclone")
		if ok and type(threat) == "table" and type(threat.tti) == "number" then
			tti, spell, src = threat.tti, tostring(threat.name or "-"), "linear-" .. tostring(threat.src)
		end
	end
	local tracking = X.TrackingDodgeThreat(600)
	if tracking ~= nil and (tti == nil or tracking.tti < tti) then
		tti, spell, src = tracking.tti, tostring(tracking.name), tostring(tracking.src)
	end
	-- The timed Assassinate shift (X.ConsiderPhaseShift, why=dodge-assassinate): the shot's time left from the mark.
	if X.phaseWhy == "dodge-assassinate" and X.phaseShotLeft ~= nil and (tti == nil or X.phaseShotLeft < tti) then
		tti, spell, src = X.phaseShotLeft, "sniper_assassinate", "mark"
	end
	return tti, spell, src
end
-- When Sniper's Assassinate mark appeared on her (bot._assassinateMarkAt; nil without it), from every think
-- (SkillsComplement, CastHoldTick), so the shot's time left counts from the cast start even while Phase Shift was
-- on cooldown.
-- (#36, game 234 t=1271 and t=1492) The mark went while the hold was on, with no hold-release line, and a non-dodge
-- shift followed. Both times her own Waning Rift (it silences) went out in that second, no shot came (no
-- `[SHy-FOGCAST] caster=sniper spell=sniper_assassinate` line, unlike every shot that did come) and her HP held: the
-- cast was cancelled, so the hold ending was right. The mark stays on her while the shot flies (game 234 t=364: still
-- listed 0.9s into a dodge shift). Now the end of a held mark says so: [SHy-PUCK] puck phase hold-release
-- why=mark-gone aim=cancelled|over after= hp= hpDrop= left= dist= sniper=ok|silenced|stunned|hexed|unseen, once per
-- mark. aim=cancelled: gone before the cast point was over (his cast stopped); over: after it (the shot landed or
-- was dodged; hpDrop= tells which).
function X.TrackAssassinateMark()
	if bot:HasModifier("modifier_sniper_assassinate") then
		if bot._assassinateMarkAt == nil then
			bot._assassinateMarkAt = DotaTime()
			bot._assassinateMarkHp = Fu.GetHP(bot)
		end
		return
	end
	local markAt = bot._assassinateMarkAt
	-- Not for a mark she died with (her think does not run while dead: read again after the respawn).
	if markAt ~= nil and bot._assassinateHeldMark == markAt and DotaTime() - markAt < 6 then
		pcall(X.LogMarkGone, markAt)
	end
	bot._assassinateMarkAt = nil
	bot._assassinateHeldMark = nil
end
function X.LogMarkGone(markAt)
	local left, dist, castPoint = X.AssassinateShotLeft()
	local after = DotaTime() - markAt
	local sniperState = "unseen"
	for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(enemyHero) and enemyHero:GetUnitName() == "npc_dota_hero_sniper" then
			sniperState = enemyHero:IsSilenced() and "silenced"
				or enemyHero:IsStunned() and "stunned"
				or enemyHero:IsHexed() and "hexed"
				or "ok"
			break
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f puck phase hold-release why=mark-gone aim=%s after=%.2f hp=%.2f hpDrop=%.2f left=%.2f dist=%d sniper=%s",
			DotaTime(),
			after < castPoint and "cancelled" or "over",
			after,
			Fu.GetHP(bot),
			(bot._assassinateMarkHp or Fu.GetHP(bot)) - Fu.GetHP(bot),
			left,
			dist,
			sniperState
		)
	)
end
-- Seconds until the Assassinate lands (EscapeRules.AssassinateShotLeft), the distance used (-1: no Sniper seen, the
-- farthest cast) and the cast point. The nearest seen enemy Sniper is the caster; with Aghanim's Scepter the cast
-- point is 0.5 (npc_dota_hero_sniper.txt, scepter_cast_point).
function X.AssassinateShotLeft()
	local sniper, sniperDist = nil, nil
	for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(enemyHero) and enemyHero:GetUnitName() == "npc_dota_hero_sniper" then
			local dist = GetUnitToUnitDistance(bot, enemyHero)
			if sniperDist == nil or dist < sniperDist then
				sniper, sniperDist = enemyHero, dist
			end
		end
	end
	local castPoint = EscapeRules.ASSASSINATE_CAST_POINT
	if sniper ~= nil and sniper:HasScepter() then
		castPoint = EscapeRules.ASSASSINATE_SCEPTER_CAST_POINT
	end
	local markAt = bot._assassinateMarkAt or DotaTime()
	local left = EscapeRules.AssassinateShotLeft(DotaTime() - markAt, castPoint, sniperDist, nil)
	return left, sniperDist or -1, castPoint
end
-- The timed Assassinate shift's step (EscapeRules.AssassinateShift: "cast", "ask" or nil), the shot's time left and
-- Sniper's distance (-1: not seen). Known only with Sniper seen and the plain 2s cast point (no Scepter).
function X.AssassinateShiftStep()
	if not bot:HasModifier("modifier_sniper_assassinate") then
		return nil, nil, -1
	end
	local left, dist, castPoint = X.AssassinateShotLeft()
	local known = dist >= 0 and castPoint == EscapeRules.ASSASSINATE_CAST_POINT
	local held = bot:GetActiveMode() == (BOT_MODE_OUTPOST or 26)
	return EscapeRules.AssassinateShift(left, known, held), left, dist
end
-- (#36, game 234 t=3401-3402) The timed shift was due (hold-ask tti=0.72 at t=3401), the shot landed (HP 0.73 ->
-- 0.37, `[SHy-FOGCAST] caster=sniper spell=sniper_assassinate` at t=3401) and no shift went out: at t=3402
-- escape-check said canCast=false with phaseCd=0.0, and no line said why. [SHy-PUCK] puck phase
-- assassinate-due-blocked gate=<X.CantCastGate, or phase-down> left= hp= mode=, once per mark.
function X.LogShotDueBlocked(canCast, left)
	local markAt = bot._assassinateMarkAt
	if markAt == nil or bot._assassinateBlockedMark == markAt then
		return
	end
	bot._assassinateBlockedMark = markAt
	local gate = "phase-down"
	if not canCast then
		local okGate, read = pcall(X.CantCastGate)
		gate = okGate and tostring(read) or "error"
	end
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f puck phase assassinate-due-blocked gate=%s left=%.2f hp=%.2f mode=%d",
			DotaTime(),
			gate,
			left or -1,
			Fu.GetHP(bot),
			bot:GetActiveMode()
		)
	)
end
-- (live game 5037a70) Sniper's Assassinate is on her (its 2s cast point; the modifier the dodge-will-cast rule
-- reads): Phase Shift is kept for the shot (why=dodge-projectile), so no other shift and no Phase-Orb escape spends
-- it first. [SHy-PUCK] phase hold-for=assassinate skip=shift|phase-orb hp= left= ttd= dist=, once per 3s.
-- (game 213, t=776 and t=1434) Only while she lives until the shot lands (EscapeRules.HoldPhaseForShot: her HP over
-- the loss of the last second against the shot's time left): at t=776 she held at 16% HP losing 16% a second with
-- 3.19s to go and died first. Otherwise the other shift goes: [SHy-PUCK] puck phase hold-release
-- why=dies-first|landed skip= hp= loss= ttd= left= dist=, once per 3s.
function X.HoldPhaseForAssassinate(skip)
	if not bot:HasModifier("modifier_sniper_assassinate") then
		return false
	end
	local left, dist = X.AssassinateShotLeft()
	local hp, loss = Fu.GetHP(bot), X.HpLoss()
	local hold, why, ttd = EscapeRules.HoldPhaseForShot(hp, loss, left)
	-- The mark this hold is for (X.TrackAssassinateMark prints hold-release why=mark-gone when it goes while held).
	bot._assassinateHeldMark = hold and bot._assassinateMarkAt or nil
	if not hold then
		if DotaTime() >= (bot._assassinateReleaseLogAt or -99) then
			bot._assassinateReleaseLogAt = DotaTime() + 3
			pcall(
				print,
				string.format(
					"[SHy-PUCK] t=%.0f puck phase hold-release why=%s skip=%s hp=%.2f loss=%.2f ttd=%.1f left=%.2f dist=%d",
					DotaTime(),
					why,
					tostring(skip),
					hp,
					loss,
					math.min(ttd, 99),
					left,
					dist
				)
			)
		end
		return false
	end
	if DotaTime() >= (bot._assassinateHoldLogAt or -99) then
		bot._assassinateHoldLogAt = DotaTime() + 3
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f puck phase hold-for=assassinate skip=%s hp=%.2f left=%.2f ttd=%.1f dist=%d",
				DotaTime(),
				tostring(skip),
				hp,
				left,
				math.min(ttd, 99),
				dist
			)
		)
	end
	return true
end
-- [SHy-PUCK] phase dodge spell= tti= waited= result=cast|late how=now|waited|cant-cast|expired why= src=, one per
-- dodge. src: where the time to hit came from (measured | ability | default for a tracking projectile,
-- linear-<src> for a skillshot, - when none).
-- result=late: the cast went out after the hit time, or never (stunned first: cant-cast; threat gone: expired).
-- result=failed: the order went out but the shift never started (X.ConfirmPhaseOrder; how=<how>/<why>).
function X.LogPhaseDodge(want, result, how, waitedAtOrder)
	if bot._phaseDodgeWant == want then
		bot._phaseDodgeWant = nil
	end
	-- waitedAtOrder: the wait when the order went out (X.ConfirmPhaseOrder prints this a frame or more later).
	local waited = waitedAtOrder or (DotaTime() - want.at)
	result = result or EscapeRules.PhaseDodgeResult(waited, want.tti)
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f phase dodge spell=%s tti=%.2f waited=%.2f result=%s how=%s why=%s src=%s",
			DotaTime(),
			tostring(want.spell),
			want.tti or -1,
			waited,
			result,
			tostring(how),
			tostring(want.why),
			tostring(want.src)
		)
	)
end
-- How long the Orb flies: max_distance / orb_speed, read from the handle. Datafeed hero 13, fetched
-- 2026-11-28: orb_speed 750, max_distance 1950 (cast range 1950 too), so 1950 / 750 = 2.6s. nil when the
-- values are missing.
function X.OrbFlightTime()
	local maxDistance = illusoryOrbAbility:GetSpecialValueInt("max_distance")
	local speed = illusoryOrbAbility:GetSpecialValueInt("orb_speed")
	if maxDistance == nil or speed == nil or maxDistance <= 0 or speed <= 0 then
		return nil
	end
	return maxDistance / speed
end
-- The start of a Phase Shift's wait for the outpost hold. Fixes the why, the mode and whether it is an escape shift
-- (EscapeRules.IsEscapeShift); for an escape shift it throws the Orb toward the escape point now, inside the wait
-- (EscapeRules.PhaseOrbFirst), so X.ShiftExit can Jaunt to it as the shift ends (game 068, t=2326-2330: shift in
-- place, Orb after it, dead). bot._phaseOrbFirstWhy: thrown | urgent | rooted | orb-out | orb-down | jaunt-down | -
-- (not an escape shift), printed on the phase cast line (thrown as left or cancelled). True: wait this think.
function X.StartPhaseWant(outpostMode)
	local now = DotaTime()
	local mode = bot:GetActiveMode()
	bot._phaseWantAt = now
	bot._phaseWantMode = mode
	bot._phaseWantWhy = X.phaseWhy
	bot._phaseOrbFirstAt = nil
	local retreating = isRetreating or mode == BOT_MODE_RETREAT or now < (bot._hardRetreatUntil or -1)
	local escapeShift = EscapeRules.IsEscapeShift(X.phaseWhy, retreating, Fu.GetHP(bot))
	bot._phaseWantEscape = escapeShift
	local orbReady = illusoryOrbAbility:IsFullyCastable()
	local jauntReady = etherealJauntAbility:IsFullyCastable()
	local rooted = bot:IsRooted()
	local orbOut = X.OrbInFlight() ~= nil
	-- Dying within EscapeRules.PHASE_FIRST_TTD: the shift first, no Orb throw before it (orb-first=urgent on the cast
	-- line; headless 288 t=1588 / 2835, 289 t=2858).
	local ttd = escapeShift and X.CorneredTtd() or nil
	local orbFirstWhy = EscapeRules.PhaseOrbFirstWhy(escapeShift, orbReady, jauntReady, rooted, orbOut, ttd)
	if orbFirstWhy == "thrown" then
		local castRange = Fu.GetProperCastRange(false, bot, illusoryOrbAbility:GetCastRange())
		local point = X.EscapePoint(castRange)
		bot._phaseOrbFirstAt = now
		bot._phaseOrbFirstWhy = "thrown"
		X.NoteOrbCast(point, "phase-first")
		X.LogEscapeAction("orb", "phase-first", point)
		X.NoteLowHpGate("orb-first")
		bot:Action_UseAbilityOnLocation(illusoryOrbAbility, point)
		return true
	end
	bot._phaseOrbFirstWhy = orbFirstWhy
	return mode ~= outpostMode
end
-- No offensive Rift (why=group / target) under 50% HP with an enemy hero near, when outnumbered, or for 2s after an
-- escape shift: EscapeRules.OffensiveRiftBlocked (game 068 t=2329, 2456, 2788; game 069 t=909, 2091, 2255: a Rift
-- into the enemies, dead 1-3s later). Heroes counted within 1200. [SHy-PUCK] rift-skip why=hurt|outnumbered|after-shift
-- branch= since= escape= hp= enemies= allies=, at most once per 3s.
function X.OffensiveRiftBlocked(branch)
	local here = bot:GetLocation()
	local enemies = #Fu.GetEnemiesNearLoc(here, 1200)
	local allies = #Fu.GetAlliesNearLoc(here, 1200)
	local since = bot._phaseEndAt ~= nil and DotaTime() - bot._phaseEndAt or nil
	local blocked, why = EscapeRules.OffensiveRiftBlocked(since, bot._phaseEndEscape, Fu.GetHP(bot), enemies, allies)
	if not blocked then
		return false
	end
	if DotaTime() >= (bot._riftSkipLogAt or -999) then
		bot._riftSkipLogAt = DotaTime() + 3
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f rift-skip why=%s branch=%s since=%.2f escape=%s hp=%.2f enemies=%d allies=%d",
				DotaTime(),
				tostring(why),
				tostring(branch),
				since or -1,
				tostring(bot._phaseEndEscape),
				Fu.GetHP(bot),
				enemies,
				allies
			)
		)
	end
	return true
end
-- A tower that stands and shoots: not null, alive, a building. Not Fu.IsValidBuilding, which also rejects an
-- invulnerable unit: a tier-2 tower is invulnerable while its tier 1 stands, or under Glyph, and still shoots (#36,
-- game 087, t=29: tp-hold why=tower towerAge=0.0 under the Dire mid T2 at 0.59 HP, but tower-check found=no
-- why=none; dead at 0:31).
function X.TowerStanding(tower)
	return tower ~= nil and not tower:IsNull() and tower:IsAlive() and tower:IsBuilding()
end
-- The enemy tower within 1600 that is hitting her: it targets her, or it hit her in the last second with no allied
-- lane creep or other allied hero inside its range to take the shots. Returns tower, distance, range (its attack
-- range from the handle), or nil and a note for the tower-check line (out | tanked | other | none).
-- X.TowerStanding, not Fu.IsValid: Fu.IsValid is false for every building, so from the first build of this rule
-- (game 072) to game 079 no tower was ever found, and no tower-escape or tower-hop line printed (078 t=493: the
-- laning log had the mid T1 on her at 0.56 HP, holders=0, and no tower-escape line).
function X.TowerOnHer()
	local note = "none"
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		if X.TowerStanding(tower) then
			local range = tower:GetAttackRange()
			local dist = GetUnitToUnitDistance(bot, tower)
			if dist <= range + EscapeRules.TOWER_MARGIN then
				local onHer = tower:GetAttackTarget() == bot
				note = "other"
				if not onHer and bot:WasRecentlyDamagedByTower(1.0) then
					local tanked = #Fu.GetAlliesNearLoc(tower:GetLocation(), range) > 1
					for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
						if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, tower) <= range then
							tanked = true
							break
						end
					end
					onHer = not tanked
					note = tanked and "tanked" or note
				end
				if onHer then
					return tower, dist, range
				end
			elseif note == "none" then
				note = "out"
			end
		end
	end
	return nil, note
end
-- Diagnostic (#191, items 16-17 never printed in games 074-079): hit by a tower in the last second and no
-- tower-escape order this think. found=no: X.TowerOnHer found no tower on her (note: out | tanked | other | none);
-- found=yes: why the escape gave no order (hp-ok: over 65% HP and not falling fast; hero-hit: the walk waits for the
-- hero rules). At most once per 3s.
-- [SHy-PUCK] t= tower-check found=yes|no why= tower= dist= range= hp= loss=
function X.LogTowerCheck(found, why, tower, dist, range, loss)
	if DotaTime() < (bot._towerCheckLogAt or -999) then
		return
	end
	bot._towerCheckLogAt = DotaTime() + 3
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f tower-check found=%s why=%s tower=%s dist=%.0f range=%.0f hp=%.2f loss=%.2f",
			DotaTime(),
			found and "yes" or "no",
			tostring(why),
			tower ~= nil and tostring(tower:GetUnitName()) or "-",
			dist or -1,
			range or -1,
			Fu.GetHP(bot),
			loss or 0
		)
	)
end
-- A Lua error in one of the tower steps (they run in pcall, which dropped the error unseen): [SHy-ERROR] once per
-- distinct message, at most 3.
local towerErrors = {}
function X.LogStepError(name, err)
	local key = name .. ": " .. tostring(err)
	if towerErrors[key] or #towerErrors >= 3 then
		return
	end
	towerErrors[key] = true
	towerErrors[#towerErrors + 1] = key
	pcall(print, string.format("[SHy-ERROR] t=%.1f puck %s", DotaTime(), key))
end
-- [SHy-PUCK] tower-escape via=walk|rift|orb-jaunt|orb-hop|wait-cast|skip-cast why=hit|behind-tower|<spell> dist= out=
-- hp= loss= tower=, when the way changes or once per 3s. wait-cast: her own tower Rift / Orb is still in its cast
-- point (why= the spell); skip-cast: that order never went out, so this think walks without it. mode= (the active
-- mode) and outpost-age= (seconds since the outpost mode's desire was last read) name what could cancel a cast
-- (#36, game 088 t=1227: an Orb order cut in its cast point, then via=skip-cast).
function X.LogTowerEscape(via, why, tower, dist, out, loss)
	local key = via .. why
	if key == bot._towerEscapeLogKey and DotaTime() < (bot._towerEscapeLogAt or -999) then
		return
	end
	bot._towerEscapeLogKey = key
	bot._towerEscapeLogAt = DotaTime() + 3
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f tower-escape via=%s why=%s dist=%.0f out=%.0f hp=%.2f loss=%.2f tower=%s mode=%d outpost-age=%.2f",
			DotaTime(),
			via,
			why,
			dist or -1,
			out or -1,
			Fu.GetHP(bot),
			loss or 0,
			tower ~= nil and tostring(tower:GetUnitName()) or "-",
			bot:GetActiveMode(),
			DotaTime() - (bot._outpostLastDesireAt or -99)
		)
	)
end
-- Her tower Rift or Orb in its cast point (0.1s for both, datafeed hero 13, 7.42): the outpost mode's hold
-- (bot._phaseHoldAskUntil, read live by mode_outpost_generic.lua Think and GetDesire) from the order through the cast
-- point + EscapeRules.CAST_ORDER_SLACK, so no mode's Think gives an order that cuts it (#36, game 088 t=1227: the Orb
-- was ordered, never went out, and the escape fell back to a walk). The walk branch already held this way.
function X.HoldTowerCast(ability)
	if ability == nil or ability:IsNull() then
		return
	end
	local untilAt = DotaTime() + (ability:GetCastPoint() or 0) + EscapeRules.CAST_ORDER_SLACK + 0.1
	bot._phaseHoldAskUntil = math.max(bot._phaseHoldAskUntil or -1, untilAt)
end
-- [SHy-PUCK] tower-jaunt-skip why=expired|jaunt-down|rooted|cant-cast|no-orb|in-range|not-closer|not-past hp= loss=
-- orbTower= clear= orbFromHer= herTower= heroes= gate=: why the Jaunt to a tower-escape Orb did not go out (game 088
-- t=1487: the Orb flew, no Jaunt, she died inside the tower's range). When the reason changes or once per 1s.
-- herTower: her distance to the tower (-1: not read). gate: for why=cant-cast, which check held her (X.CantCastGate).
function X.LogTowerJauntSkip(why, orbToTower, clear, orbFromHer, herToTower)
	why = tostring(why)
	if why == bot._towerJauntSkipWhy and DotaTime() < (bot._towerJauntSkipAt or -999) then
		return
	end
	bot._towerJauntSkipWhy = why
	bot._towerJauntSkipAt = DotaTime() + 1
	local gate = "-"
	if why == "cant-cast" then
		local okGate, read = pcall(X.CantCastGate)
		gate = okGate and tostring(read) or "error"
	end
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f tower-jaunt-skip why=%s hp=%.2f loss=%.2f orbTower=%.0f clear=%.0f orbFromHer=%.0f herTower=%.0f heroes=%s gate=%s",
			DotaTime(),
			why,
			Fu.GetHP(bot),
			X.HpLoss(),
			orbToTower or -1,
			clear or -1,
			orbFromHer or -1,
			herToTower or -1,
			tostring(X.HeroOnHer()),
			gate
		)
	)
end
-- Her Rift or Orb not out yet (EscapeRules.CastPending): the spell's name while it is in its ability phase (any
-- caller's order), or while a tower step's own order (bot._towerCastOrder) is younger than its cast point + slack and
-- the spell is not on cooldown yet; else nil.
function X.TowerCastPending()
	for _, ability in ipairs({ waningRiftAbility, illusoryOrbAbility }) do
		if ability ~= nil and not ability:IsNull() and ability:IsInAbilityPhase() then
			return ability:GetName()
		end
	end
	local order = bot._towerCastOrder
	if order == nil then
		return nil
	end
	local ability = order.ability
	if
		ability ~= nil
		and not ability:IsNull()
		and EscapeRules.CastPending(
			false,
			DotaTime() - order.at,
			ability:GetCastPoint(),
			ability:GetCooldownTimeRemaining() > 0
		)
	then
		return ability:GetName()
	end
	-- Never cast (a held or dropped order, e.g. the difficulty roll): the tower escape skips that spell for
	-- TOWER_CAST_SKIP, so the next think walks instead of ordering it again.
	if ability ~= nil and not ability:IsNull() and ability:GetCooldownTimeRemaining() <= 0 then
		bot._towerCastSkip = { name = ability:GetName(), untilAt = DotaTime() + X.TOWER_CAST_SKIP }
	end
	bot._towerCastOrder = nil
	return nil
end
X.TOWER_CAST_SKIP = 1.0
-- True while the tower escape skips this spell (its last tower order never went out).
function X.TowerCastSkipped(ability)
	local skip = bot._towerCastSkip
	return skip ~= nil and DotaTime() < skip.untilAt and ability:GetName() == skip.name
end
-- Out of an enemy tower's range at once when it hits her and nothing tanks it (EscapeRules.TowerEscape, game 072
-- 19:56-20:05). No TP while it hits her (bot._noTpUntil; the TP channel is 3s, 7.42 items). A walk is held by the
-- outpost mode's hold (bot._phaseHoldAskUntil: its Think gives no order), so the push or retreat Think does not walk
-- her back in. The Orb + Jaunt way ends in X.TowerOrbJaunt. True: an order went out this think.
function X.TowerEscape(canCast)
	local tower, dist, range = X.TowerOnHer()
	if tower == nil then
		-- dist holds the note when no tower was found.
		if bot:WasRecentlyDamagedByTower(1.0) then
			X.LogTowerCheck(false, dist, nil, nil, nil, X.HpLoss())
		end
		return false
	end
	local now = DotaTime()
	bot._noTpUntil = math.max(bot._noTpUntil or -999, now + 1.0)
	local loss = X.HpLoss()
	local out = range + EscapeRules.TOWER_MARGIN - dist
	-- Her Rift or Orb still in its cast point: no new order, or the walk cancels it (game 087, t=740-741).
	local ownOrder = bot._towerCastOrder ~= nil
	local pending = X.TowerCastPending()
	if pending ~= nil then
		-- Logged for the tower step's own order only (a fight Orb under a tower at full HP is no escape).
		if ownOrder then
			X.LogTowerEscape("wait-cast", pending, tower, dist, out, loss)
			-- Still in its cast point: keep the hold up until it is out.
			bot._phaseHoldAskUntil = math.max(bot._phaseHoldAskUntil or -1, now + 0.1)
		end
		return true
	end
	-- The Orb of a tower escape in flight: the Jaunt once it is out of range comes before another walk order.
	if bot._towerOrb ~= nil then
		if canCast then
			local okJ, jaunted = pcall(X.TowerOrbJaunt)
			if not okJ then
				X.LogStepError("TowerOrbJaunt", jaunted)
			elseif jaunted then
				return true
			end
		else
			X.LogTowerJauntSkip("cant-cast")
		end
	end
	local orbJauntReady = canCast
		and illusoryOrbAbility:IsFullyCastable()
		and etherealJauntAbility:IsFullyCastable()
		and not bot:IsRooted()
		and X.OrbInFlight() == nil
		and not X.TowerCastSkipped(illusoryOrbAbility)
	local riftReady = canCast and waningRiftAbility:IsFullyCastable() and not X.TowerCastSkipped(waningRiftAbility)
	local riftDistance = waningRiftAbility:GetSpecialValueInt("max_distance")
	if riftDistance == nil or riftDistance <= 0 then
		riftDistance = 350
	end
	-- The jump the Rift below makes (X.EscapePoint(riftDistance - 10)): a Rift only when that gets her out.
	local via = EscapeRules.TowerEscape(true, Fu.GetHP(bot), loss, out, orbJauntReady, riftReady, riftDistance - 10)
	if via == nil then
		X.LogTowerCheck(true, "hp-ok", tower, dist, range, loss)
		return false
	end
	local towerAt = tower:GetLocation()
	local threats = { { x = towerAt.x, y = towerAt.y } }
	if via == "rift" then
		X.LogTowerEscape(via, "hit", tower, dist, out, loss)
		local point = X.EscapePoint(riftDistance - 10, threats)
		X.LogEscapeAction("rift", "tower", point)
		bot._towerCastOrder = { at = now, ability = waningRiftAbility }
		X.HoldTowerCast(waningRiftAbility)
		bot:Action_UseAbilityOnLocation(waningRiftAbility, point)
		return true
	end
	if via == "orb-jaunt" then
		X.LogTowerEscape(via, "hit", tower, dist, out, loss)
		local castRange = Fu.GetProperCastRange(false, bot, illusoryOrbAbility:GetCastRange())
		local point = X.EscapePoint(castRange, threats)
		X.NoteOrbCast(point, "tower")
		bot._towerOrb = { at = now, x = towerAt.x, y = towerAt.y, range = range, why = "hit" }
		X.LogEscapeAction("orb", "tower", point)
		bot._towerCastOrder = { at = now, ability = illusoryOrbAbility }
		X.HoldTowerCast(illusoryOrbAbility)
		bot:Action_UseAbilityOnLocation(illusoryOrbAbility, point)
		return true
	end
	-- walk: past the edge plus 150, held from the modes' Thinks for this think and the next few. Not while a hero is
	-- hitting her too: her shift / Orb / Rift rules answer that, and the TP stays held.
	if bot:WasRecentlyDamagedByAnyHero(1.0) then
		X.LogTowerCheck(true, "hero-hit", tower, dist, range, loss)
		return false
	end
	local skip = bot._towerCastSkip
	if skip ~= nil and now < skip.untilAt then
		X.LogTowerEscape("skip-cast", skip.name, tower, dist, out, loss)
	else
		X.LogTowerEscape(via, "hit", tower, dist, out, loss)
	end
	local point = X.EscapePoint(math.max(out, 0) + 150, threats)
	bot._phaseHoldAskUntil = now + 0.3
	bot:Action_MoveToLocation(point)
	return true
end
-- Behind an enemy tower and heading home (EscapeRules.TowerHopWanted, game 072): the Orb along a line home that
-- clears the tower's range (EscapeRules.HopDirection), then a Jaunt once the Orb is past it (X.TowerOrbJaunt), instead
-- of walking through its range. Only with the Orb and Jaunt both ready.
function X.TowerHop(canCast)
	if
		not canCast
		or bot:IsRooted()
		or not illusoryOrbAbility:IsFullyCastable()
		or not etherealJauntAbility:IsFullyCastable()
		or X.OrbInFlight() ~= nil
	then
		return false
	end
	local headingHome = Fu.IsRetreating(bot) or bot:GetActiveMode() == BOT_MODE_RETREAT
	if not headingHome then
		return false
	end
	local here = bot:GetLocation()
	local home = Fu.GetTeamFountain()
	local homeDist = GetUnitToLocationDistance(bot, home)
	local castRange = Fu.GetProperCastRange(false, bot, illusoryOrbAbility:GetCastRange())
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		if X.TowerStanding(tower) then
			local towerAt = tower:GetLocation()
			local range = tower:GetAttackRange()
			local towerDist = GetUnitToUnitDistance(bot, tower)
			local towerHome = (home - towerAt):Length2D()
			-- How close the straight line home passes the tower.
			local ux, uy = home.x - here.x, home.y - here.y
			local uLen = math.max(1, math.sqrt(ux * ux + uy * uy))
			local along = math.max(0, ((towerAt.x - here.x) * ux + (towerAt.y - here.y) * uy) / uLen)
			local px, py = here.x + ux / uLen * along, here.y + uy / uLen * along
			local pathToTower = math.sqrt((towerAt.x - px) * (towerAt.x - px) + (towerAt.y - py) * (towerAt.y - py))
			if EscapeRules.TowerHopWanted(homeDist, towerHome, pathToTower, towerDist, range, true) then
				local orbReach = illusoryOrbAbility:GetSpecialValueInt("max_distance")
				if orbReach == nil or orbReach <= 0 then
					orbReach = 1950
				end
				local dx, dy, hopAt =
					EscapeRules.HopDirection(here.x, here.y, towerAt.x, towerAt.y, range, home.x, home.y, orbReach)
				if dx ~= nil then
					local point = Vector(here.x + dx * castRange, here.y + dy * castRange, here.z)
					X.NoteOrbCast(point, "tower-hop")
					bot._towerOrb = {
						at = DotaTime(),
						x = towerAt.x,
						y = towerAt.y,
						range = range,
						why = "behind-tower",
						towerHome = towerHome,
					}
					X.LogTowerEscape("orb-hop", "behind-tower", tower, towerDist, hopAt, X.HpLoss())
					X.LogEscapeAction("orb", "tower-hop", point)
					bot._towerCastOrder = { at = DotaTime(), ability = illusoryOrbAbility }
					X.HoldTowerCast(illusoryOrbAbility)
					bot:Action_UseAbilityOnLocation(illusoryOrbAbility, point)
					return true
				end
			end
		end
	end
	return false
end
-- The Orb of a tower escape or hop (bot._towerOrb): Jaunt once it is outside the tower's range + margin and closer to
-- home than she is, within its flight. [SHy-PUCK] escape-action spell=jaunt why=tower-hit|tower-behind-tower.
-- A hop with her inside the range or the tower hitting her Jaunts earlier: [SHy-PUCK] tower-jaunt-early
-- why=in-range|tower-hit hp= loss= herTower= orbTower= range= orbFromHer=, then escape-action why=tower-early.
function X.TowerOrbJaunt()
	local hop = bot._towerOrb
	if hop == nil then
		return false
	end
	if DotaTime() - hop.at > (X.OrbFlightTime() or 2.6) + 0.2 then
		bot._towerOrb = nil
		X.LogTowerJauntSkip("expired")
		return false
	end
	if not etherealJauntAbility:IsFullyCastable() then
		X.LogTowerJauntSkip("jaunt-down")
		return false
	end
	if bot:IsRooted() then
		X.LogTowerJauntSkip("rooted")
		return false
	end
	local orbAt = X.OrbInFlight()
	if orbAt == nil then
		X.LogTowerJauntSkip("no-orb")
		return false
	end
	local home = Fu.GetTeamFountain()
	local orbToTower = math.sqrt((orbAt.x - hop.x) * (orbAt.x - hop.x) + (orbAt.y - hop.y) * (orbAt.y - hop.y))
	local here = bot:GetLocation()
	local herToTower = math.sqrt((here.x - hop.x) * (here.x - hop.x) + (here.y - hop.y) * (here.y - hop.y))
	local clear = hop.range + EscapeRules.TOWER_MARGIN
	local orbFromHer = GetUnitToLocationDistance(bot, orbAt)
	-- Heroes killing her before the Orb clears the range (game 088 t=1486-1487: the Orb flew 294, she waited for it to
	-- leave the T2's range and died at 11% HP with 3 heroes on her): Jaunt now (EscapeRules.TowerJauntNow). The
	-- tower's own hits count too (game 227 t=38-43).
	local heroOnHer = X.HeroOnHer() or bot:WasRecentlyDamagedByAnyHero(1.0)
	local towerOnHer = bot:WasRecentlyDamagedByTower(1.0)
	local nearHer, nearOrb = math.huge, math.huge
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			nearHer = math.min(nearHer, GetUnitToUnitDistance(bot, enemyHero))
			nearOrb = math.min(nearOrb, GetUnitToLocationDistance(enemyHero, orbAt))
		end
	end
	-- orb_speed 750 (datafeed hero 13, 7.42).
	local orbSpeed = illusoryOrbAbility:GetSpecialValueInt("orb_speed")
	if orbSpeed == nil or orbSpeed <= 0 then
		orbSpeed = 750
	end
	local clearIn = math.max(0, clear - orbToTower) / orbSpeed
	local hp, loss = Fu.GetHP(bot), X.HpLoss()
	-- Safer: farther from the nearest seen enemy hero than she is (none seen counts), and for a hop (she waits outside
	-- the range while the Orb flies through it) not inside the tower's range.
	local orbSafer = (nearHer == math.huge or nearOrb > nearHer) and (hop.towerHome == nil or orbToTower > hop.range)
	local urgent = EscapeRules.TowerJauntNow(
		heroOnHer,
		hp,
		loss,
		orbFromHer,
		orbSafer,
		clearIn,
		(etherealJauntAbility:GetCastPoint() or 0) + 0.1,
		towerOnHer
	)
	if urgent ~= nil then
		bot._towerOrb = nil
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f tower-jaunt-urgent why=%s by=%s hp=%.2f loss=%.2f orbTower=%.0f clear=%.0f clearIn=%.2f orbFromHer=%.0f near=%.0f->%.0f",
				DotaTime(),
				urgent,
				heroOnHer and "hero" or "tower",
				hp,
				loss,
				orbToTower,
				clear,
				clearIn,
				orbFromHer,
				nearHer < math.huge and nearHer or -1,
				nearOrb < math.huge and nearOrb or -1
			)
		)
		X.LogEscapeAction("jaunt", "tower-urgent", orbAt)
		bot:Action_UseAbility(etherealJauntAbility)
		return true
	end
	-- A hop with her already inside the range, or the tower hitting her (game 227 t=38-43): Jaunt once the Orb is
	-- farther from the tower than she is (EscapeRules.HopJauntEarly), without waiting for it to clear the range or to
	-- pass the tower. It still has to be closer to home than she is.
	local inRangeNow = herToTower <= hop.range or towerOnHer
	local early = hop.towerHome ~= nil
		and EscapeRules.HopJauntEarly(herToTower, orbToTower, hop.range, towerOnHer, orbFromHer)
	local closer = (home - orbAt):Length2D() < GetUnitToLocationDistance(bot, home)
	if early and closer then
		bot._towerOrb = nil
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f tower-jaunt-early why=%s hp=%.2f loss=%.2f herTower=%.0f orbTower=%.0f range=%.0f orbFromHer=%.0f",
				DotaTime(),
				herToTower <= hop.range and "in-range" or "tower-hit",
				hp,
				loss,
				herToTower,
				orbToTower,
				hop.range,
				orbFromHer
			)
		)
		X.LogEscapeAction("jaunt", "tower-early", orbAt)
		bot:Action_UseAbility(etherealJauntAbility)
		return true
	end
	local skipWhy = orbToTower <= clear and "in-range"
		or not closer and "not-closer"
		-- A hop Jaunts only once the Orb is past the tower (closer to home than it), not just ahead of her.
		or hop.towerHome ~= nil and (home - orbAt):Length2D() >= hop.towerHome and "not-past"
		or nil
	if skipWhy ~= nil then
		X.LogTowerJauntSkip(skipWhy, orbToTower, clear, orbFromHer, herToTower)
		-- A hop waits outside the tower's range while the Orb flies (about 2.4s for 1800), held from the retreat
		-- Think that would walk her in (the outpost hold, bot._phaseHoldAskUntil), unless an enemy hero is near.
		-- The hold gives no order, so her last move would go on: stop it once the Orb is out. Not inside the range or
		-- with the tower hitting her: standing still there is a tower hit a second (the tower escape walks her out).
		if
			hop.towerHome ~= nil
			and not inRangeNow
			and #Fu.GetEnemiesNearLoc(bot:GetLocation(), 1000) == 0
			and illusoryOrbAbility:GetCooldownTimeRemaining() > 0
		then
			bot._phaseHoldAskUntil = DotaTime() + 0.3
			bot:Action_ClearActions(true)
		end
		return false
	end
	bot._towerOrb = nil
	X.LogEscapeAction("jaunt", "tower-" .. tostring(hop.why), orbAt)
	bot:Action_UseAbility(etherealJauntAbility)
	return true
end
-- Ask for the outpost hold before a dodge Phase Shift (EscapeRules.AskDodgeHold): an enemy hero within the spell's
-- range + 200 casting a linear stun or Meat Hook from DodgeRules.LINEAR (EscapeRules.AsksDodgeHold) while facing her
-- (its cast point: Impale 0.3s, datafeed hero 88), or one flying at her with tti under 1s. The hold
-- (mode_outpost_generic.lua reads bot._phaseHoldAskUntil) is then the active mode when the dodge casts (game 069,
-- t=761 / 830: the dodge cast at once in attack mode, the shift broke at 0.10s, Impale landed). The ask runs 0.3s
-- past the last sight.
-- [SHy-PUCK] phase hold-ask why=cast|projectile spell= dist= tti= mode=, once per ask.
function X.AskDodgeHold()
	if not phaseShiftAbility:IsFullyCastable() then
		return
	end
	local now = DotaTime()
	local casting, spell, dist = false, "-", -1
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and (enemyHero:IsCastingAbility() or enemyHero:IsUsingAbility()) then
			local active = enemyHero:GetCurrentActiveAbility()
			local name = active ~= nil and not active:IsNull() and active:GetName() or nil
			local spec = name ~= nil and DodgeRules.LINEAR[name] or nil
			local enemyDist = GetUnitToUnitDistance(bot, enemyHero)
			if
				spec ~= nil
				and EscapeRules.AsksDodgeHold(spec.why)
				and DodgeRules.ToolAnswers(spec, "cyclone")
				and enemyDist <= spec.range + 200
				and enemyHero:IsFacingLocation(bot:GetLocation(), 30)
			then
				casting, spell, dist = true, name, enemyDist
				break
			end
		end
	end
	local tti = nil
	if not casting then
		local ok, threat = pcall(Fu.FindLinearProjectileIncoming, bot, phaseShiftAbility:GetCastPoint(), "cyclone")
		if
			ok
			and type(threat) == "table"
			and type(threat.tti) == "number"
			and EscapeRules.AsksDodgeHold(threat.spec.why)
		then
			tti, spell = threat.tti, tostring(threat.name)
		end
	end
	local askWhy = casting and "cast" or "projectile"
	if not EscapeRules.AskDodgeHold(casting, tti) then
		-- (game 216, t=882) Assassinate due within ASSASSINATE_ASK_AHEAD of its timed shift (EscapeRules.AssassinateShift):
		-- the hold is asked for so the shift goes out under it (why=assassinate, tti= the shot's time left).
		local okShot, shotStep, shotLeft, shotDist = pcall(X.AssassinateShiftStep)
		if not okShot or shotStep == nil then
			return
		end
		askWhy, spell, tti, dist = "assassinate", "sniper_assassinate", shotLeft, shotDist
	end
	if bot._phaseHoldAskUntil == nil or now > bot._phaseHoldAskUntil then
		bot._phaseHoldAskAt = now
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f phase hold-ask why=%s spell=%s dist=%d tti=%.2f mode=%d",
				now,
				askWhy,
				spell,
				dist,
				tti or -1,
				bot:GetActiveMode()
			)
		)
	end
	bot._phaseHoldAskUntil = now + 0.3
end
function X.SkillsComplement()
	pcall(X.SampleHp)
	pcall(X.TrackLowHpPhase)
	pcall(X.TrackAssassinateMark)
	pcall(X.TrackOrbPath)
	pcall(X.CheckOrbLastHitResult)
	-- The escape-low Rift goes out here, before a Phase Shift wait returns and never reaches ConsiderWaningRift
	-- (game 092: rift-low why=lapsed orders=0).
	local okRift, riftOrdered = pcall(X.LowRiftTick)
	if okRift and riftOrdered == true then
		X.NoteLowHpGate("rift-low")
		return
	end
	local okHold, errHold = pcall(X.HoldTpInDanger)
	if not okHold then
		X.LogStepError("HoldTpInDanger", errHold)
	end
	pcall(X.TrackPhaseShift)
	local okExit, exited = pcall(X.ShiftExit)
	if okExit and exited then
		X.NoteLowHpGate("shift-exit")
		return
	end
	-- Hit after the order: the shift is not on, so nothing is held any more (an escape-low Rift's hold stays).
	if bot._castHoldUntil ~= nil and not X.RiftHoldOn() and X.HurtSincePhaseOrder() then
		bot._castHoldUntil = nil
	end
	-- Hold every other cast while Phase Shift starts and lasts (#15, game 046: 15 orders, never channelling 0.3s later;
	-- 5 of 8 probes found Puck already casting Waning Rift or the orb: our own next think broke the channel).
	if bot._phaseOrderAt ~= nil and DotaTime() - bot._phaseOrderAt < 0.4 then
		X.NoteLowHpGate("ordered")
		return
	end
	if
		bot._phaseOrderAt ~= nil
		and DotaTime() - bot._phaseOrderAt < phaseShiftAbility:GetSpecialValueFloat("duration") + 0.05
		and phaseShiftAbility:GetCooldownTimeRemaining() > 0
		and not X.HurtSincePhaseOrder()
	then
		X.NoteLowHpGate("ordered")
		return
	end
	local activeNow = bot:IsChanneling() and bot:GetCurrentActiveAbility() or nil
	if
		bot:HasModifier("modifier_puck_phase_shift")
		or activeNow ~= nil and not activeNow:IsNull() and activeNow:GetName() == "puck_phase_shift"
	then
		return
	end
	local okReady, orbOut = pcall(X.OrbInFlight)
	local canCast = not Fu.CanNotUseAbility(bot)
	bot._puckEscapeReady = canCast
		and (
			phaseShiftAbility:IsFullyCastable()
			or okReady and orbOut ~= nil and etherealJauntAbility:IsFullyCastable() and not bot:IsRooted()
		)
	pcall(X.LogEscapeCheck, okReady and orbOut ~= nil, canCast)
	-- A dodge that waited for the hold and never went out: stunned first, or the threat passed.
	local dodgeWant = bot._phaseDodgeWant
	if dodgeWant ~= nil and (not canCast or DotaTime() - dodgeWant.at > 0.6) then
		pcall(X.LogPhaseDodge, dodgeWant, "late", canCast and "expired" or "cant-cast")
	end
	-- The timed Assassinate shift is due (EscapeRules.AssassinateShift "cast"): it goes before the tower walk, the
	-- tower hops and the jaunts below, each of which returns with its own order and would push the shift past the
	-- shot (game 216, t=881-882: she was under the Dire top T1 when the shot came).
	local okDue, dueStep, dueLeft = pcall(X.AssassinateShiftStep)
	local shotDue = canCast and okDue and dueStep == "cast" and phaseShiftAbility:IsFullyCastable()
	if okDue and dueStep == "cast" and not shotDue then
		pcall(X.LogShotDueBlocked, canCast, dueLeft)
	end
	-- An enemy tower hitting her: out of its range first, even silenced (a walk needs no spell).
	if not shotDue then
		local okT, towerActed = pcall(X.TowerEscape, canCast)
		if not okT then
			X.LogStepError("TowerEscape", towerActed)
		elseif towerActed then
			X.NoteLowHpGate("tower-escape")
			return
		end
	end
	if not canCast then
		if bot._lowHpPending ~= nil then
			local okGate, gate = pcall(X.CantCastGate)
			X.NoteLowHpGate("cant-cast:" .. (okGate and tostring(gate) or "?"))
		end
		return
	end
	pcall(X.AskDodgeHold)
	if not shotDue then
		local okTj, towerJaunted = pcall(X.TowerOrbJaunt)
		if not okTj then
			X.LogStepError("TowerOrbJaunt", towerJaunted)
		elseif towerJaunted then
			X.NoteLowHpGate("tower-orb-jaunt")
			return
		end
		local okHop, hopped = pcall(X.TowerHop, canCast)
		if not okHop then
			X.LogStepError("TowerHop", hopped)
		elseif hopped then
			X.NoteLowHpGate("tower-hop")
			return
		end
		local okE, exitJaunted = pcall(X.ExitOrbJaunt)
		if okE and exitJaunted then
			X.NoteLowHpGate("exit-jaunt")
			return
		end
		local okJ, jaunted = pcall(X.DangerJaunt)
		if okJ and jaunted then
			X.NoteLowHpGate("danger-jaunt")
			return
		end
		local okS, siphonOrder = pcall(X.ConsiderSiphonEscape)
		if okS and siphonOrder then
			X.NoteLowHpGate("siphon-escape")
			return
		end
	end
	isGoingOnSomeone = Fu.IsGoingOnSomeone(bot)
	isRetreating = Fu.IsRetreating(bot)
	isAttacking = Fu.IsAttacking(bot)
	mpRatio = Fu.GetMP(bot)
	phaseShiftDesire = X.ConsiderPhaseShift()
	-- The difficulty wrapper refused the last order and would refuse this one again (X.PhaseRefusedSkip): no order
	-- and no hold ask. A low-HP decision is still tracked (its outcome line says roll=fail), its gate is "difficulty".
	if phaseShiftDesire > 0 and X.PhaseRefusedSkip() then
		if EscapeRules.IsLowHpWhy(X.phaseWhy) then
			pcall(X.StartLowHpPending, X.phaseWhy)
		end
		X.NoteLowHpGate("difficulty")
		phaseShiftDesire = 0
		bot._phaseWantHoldUntil = nil
		bot._phaseDodgeWant = nil
	elseif phaseShiftDesire <= 0 then
		-- No shift wanted: no hold asked for either (it would hold her still with no order).
		bot._phaseWantHoldUntil = nil
		-- An open low-HP decision that no longer holds (X.TrackLowHpPhase): Phase Shift down, or the decision's
		-- reason went (its HP or loss read changed; a skip line of ConsiderPhaseShift says which).
		if bot._lowHpPending ~= nil then
			X.NoteLowHpGate(phaseShiftAbility:IsFullyCastable() and "lapsed" or "phase-down")
		end
	elseif EscapeRules.IsLowHpWhy(X.phaseWhy) then
		pcall(X.StartLowHpPending, X.phaseWhy)
	end
	-- Hold first, cast one frame later (game 055: 12 of 33 shifts held the full duration; 20 ended after
	-- 0.03-0.17s, in retreat or attack mode). For Puck both modes are Valve's own: our retreat file has no Think
	-- and our attack mode only replaces Valve's for a few heroes, so neither can be paused by the cast hold, and
	-- their Think replaced the cast order. The outpost mode's hold (desire 1.5, Think gives no order) is asked for
	-- first; the cast goes out once it is the active mode, or when the wait (EscapeRules.PhaseMaxWait) runs out.
	local outpostMode = BOT_MODE_OUTPOST or 26
	-- Game 064: two casts went out after the 0.2s wait in attack mode and broke at 0.1s; the outpost GetDesire had
	-- last run 0.27-0.3s earlier (hold-left age=0.30/0.33, hold-desire=0.00), so the hold had not been asked yet.
	-- The wait is EscapeRules.PhaseMaxWait: a dodge can't wait (the disjoint on cast is the point, 0.2s); a low-HP
	-- shift waits 0.2s only in Valve's retreat mode (game 068, t=3499: the 0.2s cast in defend mode broke at 0.13s);
	-- any other shift waits up to 0.4s for the hold. The why and the mode are fixed when the wait starts
	-- (X.StartPhaseWant), so a mode or why change inside the wait does not shorten it.
	-- A dodge whose hit is closer than the wait: cast in this think (game 067, t=3039: Impale tti=0.20, the 0.2s
	-- wait let the stun land first, canCast=false the next think; she died at 3041). Phase Shift's cast point is
	-- 0.01 (datafeed hero 13). The cast hold below still starts with the order.
	-- (live game 5037a70) A tracking projectile has a time to hit too (X.PhaseDodgeThreat), so a fast shot (Sniper's
	-- Assassinate, 2500) casts in this think instead of waiting.
	local dodgeTti, dodgeSpell, dodgeSrc = nil, "-", "-"
	if phaseShiftDesire > 0 and string.sub(tostring(X.phaseWhy), 1, 5) == "dodge" then
		dodgeTti, dodgeSpell, dodgeSrc = X.PhaseDodgeThreat()
		if bot._phaseDodgeWant == nil then
			bot._phaseDodgeWant =
				{ at = DotaTime(), spell = dodgeSpell, tti = dodgeTti, why = X.phaseWhy, src = dodgeSrc }
		end
	end
	-- A close dodge casts in this think only once the hold is up, or when the hit is too close to wait
	-- (EscapeRules.PhaseDodgeNow); the hold was asked for when the stun was first seen (X.AskDodgeHold).
	-- The timed Assassinate shift goes in this think: its rule already waited for the lead or the hold.
	local castNow = EscapeRules.PhaseDodgeNow(dodgeTti, bot:GetActiveMode() == outpostMode)
		or phaseShiftDesire > 0 and X.phaseWhy == "dodge-assassinate"
	-- What was left of the last think's hold ask, before this think renews it (the cast line's ask-left=).
	local askLeft = bot._phaseWantHoldUntil ~= nil and bot._phaseWantHoldUntil - DotaTime() or -1
	if phaseShiftDesire > 0 and not castNow then
		local now = DotaTime()
		-- The hold is asked for on every think of the wait (mode_outpost_generic.lua reads bot._phaseWantHoldUntil),
		-- not only for 0.5s from its start: game 215, t=3366 / 3871 / 4974, the waits ran 0.57-0.67s and the last
		-- desire read before each cast found the old 0.5s ask over (hold-desire=0.00).
		bot._phaseWantHoldUntil = now + EscapeRules.PHASE_WANT_ASK
		if
			not EscapeRules.PhaseWantFresh(
				bot._phaseWantAt ~= nil and now - bot._phaseWantAt or nil,
				bot._phaseWantMaxWait
			)
		then
			if X.StartPhaseWant(outpostMode) then
				if bot._phaseOrbFirstAt == nil then
					X.NoteLowHpGate("hold-wait")
				end
				return
			end
		end
		local activeMode = bot:GetActiveMode()
		bot._phaseWantMaxWait = EscapeRules.PhaseMaxWait(
			bot._phaseWantWhy,
			bot._phaseWantMode == BOT_MODE_RETREAT and activeMode == BOT_MODE_RETREAT
		)
		-- The Orb thrown for this shift leaves first: a shift order inside its cast point (0.1s, datafeed hero 13)
		-- would cancel it, and she may have to turn to the point first (0.2s more at most). Its cooldown starts once
		-- it is out.
		if
			bot._phaseOrbFirstAt ~= nil
			and illusoryOrbAbility:GetCooldownTimeRemaining() <= 0
			and now - bot._phaseOrbFirstAt < illusoryOrbAbility:GetCastPoint() + 0.3
		then
			X.NoteLowHpGate("orb-leaving")
			return
		end
		if activeMode ~= outpostMode and now - bot._phaseWantAt < bot._phaseWantMaxWait then
			X.NoteLowHpGate("hold-wait")
			return
		end
	end
	if phaseShiftDesire > 0 then
		local activeMode = bot:GetActiveMode()
		-- The wait's fields only when the wait is this cast's (a close dodge skips the wait and can find an old one).
		local wantFresh = EscapeRules.PhaseWantFresh(
			bot._phaseWantAt ~= nil and DotaTime() - bot._phaseWantAt or nil,
			bot._phaseWantMaxWait
		)
		-- An escape shift (EscapeRules.IsEscapeShift) ends with a Jaunt to the Orb (X.ShiftExit) and blocks the
		-- offensive Rift for 2s after it (X.OffensiveRiftBlocked). Her own Orb already flying, HP falling and
		-- enemies at least allies + 1 is an escape shift too (EscapeRules.OrbFlightEscapeShift). The rule
		-- stays. A reading that the Orb was still in flight at the shift was the Orb already gone.
		local baseEscape = wantFresh and bot._phaseWantEscape == true
			or EscapeRules.IsEscapeShift(
				X.phaseWhy,
				isRetreating or activeMode == BOT_MODE_RETREAT or DotaTime() < (bot._hardRetreatUntil or -1),
				Fu.GetHP(bot)
			)
		local orbFlightEscape = false
		local okFlight, flightEscape = pcall(X.OrbFlightEscapeShift)
		if okFlight and flightEscape == true then
			orbFlightEscape = true
		end
		local escapeShift = baseEscape or orbFlightEscape
		if orbFlightEscape and not baseEscape then
			X.NoteOrbFlightEscape()
		end
		-- orb-first=left (the Orb thrown for this shift is out: its cooldown runs) | cancelled (it never left) |
		-- rooted | orb-out | orb-down | jaunt-down | - (not an escape shift, or no wait).
		local orbFirst = wantFresh and bot._phaseOrbFirstWhy or "-"
		if wantFresh and bot._phaseOrbFirstAt ~= nil then
			orbFirst = illusoryOrbAbility:GetCooldownTimeRemaining() > 0 and "left" or "cancelled"
		end
		-- via=now (a close dodge), hold (the outpost hold is the active mode) or timeout (the wait ran out first).
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f phase cast hp=%.2f enemies=%d retreating=%s why=%s from-mode=%s mode=%d waited=%.2f outpost-age=%.2f via=%s max-wait=%.2f escape=%s orb-first=%s asked=%.2f ask-left=%.2f kept=%s",
				DotaTime(),
				Fu.GetHP(bot),
				#Fu.GetEnemiesNearLoc(bot:GetLocation(), 1000),
				tostring(isRetreating),
				tostring(X.phaseWhy),
				tostring(bot._phaseWantMode),
				activeMode,
				bot._phaseWantAt ~= nil and DotaTime() - bot._phaseWantAt or -1,
				-- How long ago the outpost GetDesire last ran to its end (what the hold had seen).
				DotaTime() - (bot._outpostLastDesireAt or -99),
				castNow and "now" or (activeMode == outpostMode and "hold" or "timeout"),
				bot._phaseWantMaxWait or -1,
				tostring(escapeShift),
				orbFirst,
				-- Seconds since the dodge hold was asked for (X.AskDodgeHold), -1 when it was not.
				DotaTime() < (bot._phaseHoldAskUntil or -1) and DotaTime() - (bot._phaseHoldAskAt or DotaTime()) or -1,
				-- What was left of the last think's hold ask (bot._phaseWantHoldUntil), -1 when none.
				askLeft,
				-- A retreat reason read under the hold its wait asked for (X.PhaseWantKept).
				tostring(X.phaseKept == true)
			)
		)
		local lowHpPending = bot._lowHpPending
		if lowHpPending ~= nil then
			X.NoteLowHpGate("cast")
			lowHpPending.casts = (lowHpPending.casts or 0) + 1
			lowHpPending.cast = X.phaseWhy
			lowHpPending.orbFirst = orbFirst
		end
		-- The dodge's result= is printed once the order is seen to start or fail (X.ConfirmPhaseOrder).
		local castDodge = bot._phaseDodgeWant
		bot._phaseDodgeWant = nil
		bot._phaseConfirm = {
			at = DotaTime(),
			why = X.phaseWhy,
			dodge = castDodge,
			how = castNow and "now" or "waited",
			waited = castDodge ~= nil and DotaTime() - castDodge.at or nil,
		}
		bot._phaseWantAt = nil
		bot._phaseWantHoldUntil = nil
		bot._phaseWantMode = nil
		bot._phaseWantWhy = nil
		bot._phaseWantEscape = nil
		bot._phaseWantMaxWait = nil
		bot._phaseOrbFirstAt = nil
		bot._phaseOrbFirstWhy = nil
		bot._phaseCastEscape = escapeShift
		bot._phaseProbeAt = DotaTime() + 0.3
		bot._phaseOrderAt = DotaTime()
		bot._phaseCastWhy = X.phaseWhy
		bot._phaseOrderLoc = bot:GetLocation()
		-- Item orders and every wrapped mode Think wait too (OhaCastGuard, ItemUsageThink).
		bot._castHoldUntil = DotaTime() + phaseShiftAbility:GetSpecialValueFloat("duration") + 0.05
		bot:Action_UseAbility(phaseShiftAbility)
		X.NotePhaseRefused(bot._phaseConfirm)
		return
	end
	local phaseDuration
	phaseOrbDesire, phaseOrbLocation, phaseDuration = X.ConsiderPhaseOrb()
	if phaseOrbDesire > 0 then
		X.NoteOrbCast(phaseOrbLocation, "phase-orb")
		-- An escape combo (ConsiderPhaseOrb): no offensive Rift right after its shift either.
		bot._phaseCastEscape = true
		bot:Action_ClearActions(false)
		bot:ActionQueue_UseAbilityOnLocation(illusoryOrbAbility, phaseOrbLocation)
		bot:ActionQueue_Delay(0.1)
		bot:ActionQueue_UseAbility(phaseShiftAbility)
		-- The Jaunt goes before the Orb ends: it flies 2.6s (X.OrbFlightTime), less than a rank 4 shift (3.25s,
		-- datafeed hero 13), and the old duration - 0.3 delay put the Jaunt 3.15s after the Orb.
		local orbFlight = X.OrbFlightTime()
		local jauntDelay = phaseDuration - 0.3
		if orbFlight ~= nil then
			jauntDelay = math.min(jauntDelay, orbFlight - 0.2 - EscapeRules.JAUNT_ORB_MARGIN)
		end
		bot:ActionQueue_Delay(math.max(0.1, jauntDelay))
		bot:ActionQueue_UseAbility(etherealJauntAbility)
		return
	end
	illusoryOrbDesire, illusoryOrbLocation = X.ConsiderIllusoryOrb()
	if illusoryOrbDesire > 0 then
		-- Bots can't make the orb fly straight: no alt-cast, and neither a full-range aim nor facing the point first
		-- changed the curve (games 044-045, discussion #50). Aim at the target point; the path probe measures it.
		-- The last-hit Orb aims far along its line (OrbLastHit.AIM_DIST): the probe's lines since then say the Orb
		-- strays less the farther it is aimed.
		X.NoteOrbCast(illusoryOrbLocation, X.orbWhy)
		-- The retreat Jaunt (isRetreating and isOrbEscaping) is for the retreat escape Orb only: the flag was kept from
		-- the last retreat Orb through any later Orb.
		if X.orbWhy ~= "escape" then
			isOrbEscaping = false
		end
		pcall(X.LogOrbCast, illusoryOrbLocation, X.orbWhy)
		if (X.orbWhy == "kill" or X.orbWhy == "chase") and X.orbChaseStage ~= nil then
			pcall(X.StartOrbChase, X.orbChaseStage)
		end
		X.orbChaseStage = nil
		if X.orbWhy == "lasthit" then
			X.NoteOrbLastHit()
			-- The cast hold through the cast point (0.1, game files) + 0.15: the per-frame last-hit timing
			-- (LastHitTiming.Tick) and the laning mode give attack orders on low creeps, which would cut the cast.
			-- The item think skips them while bot._castHoldUntil runs (ability_item_usage_generic.lua, OhaCastGuard).
			bot._castHoldUntil = math.max(
				bot._castHoldUntil or -1,
				DotaTime() + illusoryOrbAbility:GetCastPoint() + OrbLastHit.CAST_HOLD
			)
		end
		X.orbLastHit = nil
		bot:Action_UseAbilityOnLocation(illusoryOrbAbility, illusoryOrbLocation)
		return
	end
	etherealJauntDesire = X.ConsiderEtherealJaunt()
	if etherealJauntDesire > 0 then
		-- A Jaunt from another rule ends the chase Orb too (the fog-chase Jaunt has ended it already).
		if X.orbChase ~= nil then
			pcall(X.FinishOrbChase, "jaunt-other")
		end
		bot:Action_UseAbility(etherealJauntAbility)
		return
	end
	dreamCoilDesire, dreamCoilLocation = X.ConsiderDreamCoil()
	if dreamCoilDesire > 0 then
		bot:Action_UseAbilityOnLocation(dreamCoilAbility, dreamCoilLocation)
		return
	end
	waningRiftDesire, waningRiftLocation = X.ConsiderWaningRift()
	if waningRiftDesire > 0 then
		-- heroes=: enemy heroes within the radius of the landing point, so an escape Rift (landing away from them)
		-- shows 0. An escape-low Rift prints once per order, at most once per cast hold (X.LowRiftStep).
		pcall(
			print,
			string.format(
				"[SHy-PUCK] t=%.0f rift why=%s heroes=%d dist=%d",
				DotaTime(),
				X.riftWhy or "other",
				#Fu.GetEnemiesNearLoc(waningRiftLocation, waningRiftAbility:GetSpecialValueInt("radius")),
				GetUnitToLocationDistance(bot, waningRiftLocation)
			)
		)
		bot:Action_UseAbilityOnLocation(waningRiftAbility, waningRiftLocation)
		return
	end
end
-- Her own Orb is in flight (not an enemy Puck's, and not inside Chronosphere).
function X.OwnOrbInFlight()
	local at = X.OwnOrbLocation()
	if at == nil or Fu.IsLocationInChrono(at) then
		return false
	end
	return true
end
-- EscapeRules.OrbFlightEscapeShift: own Orb flying, HP falling, enemies >= allies + 1 (allies includes her).
function X.OrbFlightEscapeShift()
	local here = bot:GetLocation()
	local range = EscapeRules.SAVE_ESCAPE_RANGE
	return EscapeRules.OrbFlightEscapeShift(
		X.OwnOrbInFlight(),
		X.HpLoss(),
		#Fu.GetEnemiesNearLoc(here, range),
		#Fu.GetAlliesNearLoc(here, range)
	)
end
-- Once, on the cast this rule turns into an escape shift. [SHy-PUCK] phase escape why=orb-flight.
function X.NoteOrbFlightEscape()
	local here = bot:GetLocation()
	local range = EscapeRules.SAVE_ESCAPE_RANGE
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f puck phase escape why=orb-flight hp=%.2f loss=%.2f enemies=%d allies=%d",
			DotaTime(),
			Fu.GetHP(bot),
			X.HpLoss(),
			#Fu.GetEnemiesNearLoc(here, range),
			#Fu.GetAlliesNearLoc(here, range)
		)
	)
end
-- EscapeRules.SaveOneEscape, with the counts for the log. allies includes her.
function X.SaveOneEscapeNow()
	local here = bot:GetLocation()
	local range = EscapeRules.SAVE_ESCAPE_RANGE
	local enemies = #Fu.GetEnemiesNearLoc(here, range)
	local allies = #Fu.GetAlliesNearLoc(here, range)
	return EscapeRules.SaveOneEscape(enemies, allies), enemies, allies
end
-- The point is closer to our fountain than she is now: a damage Orb that is also the way home.
function X.OrbGoesHome(point)
	local fountain = Fu.GetTeamFountain()
	local here = bot:GetLocation()
	if fountain == nil or here == nil or point == nil then
		return false
	end
	local ok, closer = pcall(function()
		return (fountain - point):Length2D() < (fountain - here):Length2D()
	end)
	return ok and closer == true
end
-- [SHy-PUCK] escape-save spell=orb|rift why=alone, at most once per 3s per spell.
function X.LogEscapeSave(spell, enemies, allies)
	local now = DotaTime()
	local logged = bot._escapeSaveLogAt or {}
	bot._escapeSaveLogAt = logged
	if now < (logged[spell] or -999) then
		return
	end
	logged[spell] = now + 3
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f puck escape-save spell=%s why=alone enemies=%d allies=%d hp=%.2f",
			now,
			spell,
			enemies or -1,
			allies or -1,
			Fu.GetHP(bot)
		)
	)
end
-- The Orb stays for the escape (Orb + Jaunt) under 50% HP with an enemy hero within 1200
-- (EscapeRules.KeepOrbForEscape, game 069: at 6 of 6 escape shifts the Orb was already out as a fight Orb or on
-- cooldown). Only the escape Orbs (stuck, retreat) go then. [SHy-PUCK] orb-keep hp= enemies=, once per 3s.
function X.ConsiderIllusoryOrb()
	local desire, location = X.ConsiderIllusoryOrbRaw()
	if desire <= 0 or X.orbWhy == "escape" then
		return desire, location
	end
	local enemies = #Fu.GetEnemiesNearLoc(bot:GetLocation(), EscapeRules.KEEP_ORB_RANGE)
	if EscapeRules.KeepOrbForEscape(Fu.GetHP(bot), enemies) then
		if DotaTime() >= (bot._orbKeepLogAt or -999) then
			bot._orbKeepLogAt = DotaTime() + 3
			pcall(
				print,
				string.format("[SHy-PUCK] t=%.0f orb-keep hp=%.2f enemies=%d", DotaTime(), Fu.GetHP(bot), enemies)
			)
		end
		return BOT_ACTION_DESIRE_NONE, 0
	end
	-- Alone against 3+ heroes: no damage Orb unless it goes toward home (game 092, 10:36).
	local save, crowdEnemies, crowdAllies = X.SaveOneEscapeNow()
	if EscapeRules.DamageOrbBlocked(save, X.OrbGoesHome(location)) then
		X.LogEscapeSave("orb", crowdEnemies, crowdAllies)
		return BOT_ACTION_DESIRE_NONE, 0
	end
	return desire, location
end
-- The nearest real enemy hero (not an illusion, not disabled) within EscapeRules.HARASS_THREAT_RANGE, and its
-- distance; nil, nil when none. Read by the lane Orb's safety test (EscapeRules.OrbHarassSafe).
function X.OrbThreat()
	local threat, threatDist = nil, nil
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, EscapeRules.HARASS_THREAT_RANGE, true, BOT_MODE_NONE) or {}) do
		if
			Fu.IsValidHero(enemyHero)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not Fu.IsDisabled(enemyHero)
			and (threatDist == nil or GetUnitToUnitDistance(bot, enemyHero) < threatDist)
		then
			threat, threatDist = enemyHero, GetUnitToUnitDistance(bot, enemyHero)
		end
	end
	return threat, threatDist
end
local function heroShort(unit)
	return unit ~= nil and (string.gsub(unit:GetUnitName(), "npc_dota_hero_", "")) or "-"
end
-- [SHy-PUCK] orb-lasthit-skip why=few|mana|hp|threat|tower|swing|taken kills= ..., at most once per 5s per why.
-- why=taken: every creep the Orb would kill is denied first by an enemy hero (by= n= kind= hit= orb= creep-hp=
-- enemy-dmg=).
function X.LogOrbLastHitSkip(why, line, extra)
	bot._orbLastHitSkipAt = bot._orbLastHitSkipAt or {}
	if DotaTime() < (bot._orbLastHitSkipAt[why] or -999) then
		return
	end
	bot._orbLastHitSkipAt[why] = DotaTime() + 5
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f puck orb-lasthit-skip why=%s kills=%d kinds=%s hero=%s mana=%.2f hp=%.2f%s",
			DotaTime(),
			why,
			line ~= nil and line.kills or 0,
			line ~= nil and #line.kinds > 0 and table.concat(line.kinds, ",") or "-",
			line ~= nil and line.hero and "yes" or "no",
			Fu.GetMP(bot),
			Fu.GetHP(bot),
			extra or ""
		)
	)
end
-- Lane Orb last hits (#36, games 207-211, maintainer 2026-12-19; the rules and the game data are in
-- bots/lib/systems/orb_lasthit_rules.lua). Every enemy lane creep within 1600 gets its HP when the Orb gets there
-- (cast point + distance / orb_speed: HP + regen - the attacks already on their way, Fu.GetTotalAttackWillRealDamage,
-- as Fu.WillKillTarget reads it) and the Orb's damage after its resistance (GetActualIncomingDamage). The creep her
-- timed attack is on, else the best one her next attack kills, is left to the attack. Lines toward each creep the Orb
-- kills, the nearest enemy hero (where it will be) and their midpoints; the best one goes out when OrbLastHit.Decide
-- says so, aimed OrbLastHit.AIM_DIST along it. Then mana (OrbLastHit.SpareMana: the Rift stays), the escape test
-- (EscapeRules.OrbHarassSafe, as the harass), no enemy tower within OrbLastHit.TOWER_RANGE and no timed swing in its
-- wind-up (the cast would cancel it). Not while retreating.
-- Returns the aim location (nil: no cast) and the handles of the creeps the Orb kills (the harass line's through=).
function X.ConsiderOrbLastHit(castPoint, radius, damage)
	local killable = {}
	if Fu.IsRetreating(bot) or damage == nil or damage <= 0 then
		return nil, killable
	end
	local here = bot:GetLocation()
	local maxDist = illusoryOrbAbility:GetSpecialValueInt("max_distance")
	if maxDist == nil or maxDist <= 0 then
		maxDist = 1950
	end
	local orbSpeed = illusoryOrbAbility:GetSpecialValueInt("orb_speed")
	if orbSpeed == nil or orbSpeed <= 0 then
		orbSpeed = 750
	end
	-- Inside the cast range (1950), so the order does not walk her first.
	local orbRange = illusoryOrbAbility:GetCastRange()
	local aimDist = OrbLastHit.AIM_DIST
	if type(orbRange) == "number" and orbRange > 500 then
		aimDist = math.min(aimDist, orbRange - 50)
	end
	local attackRange = bot:GetAttackRange()
	local attackDamage = bot:GetAttackDamage()
	local enemyHeroes = {}
	for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			enemyHeroes[#enemyHeroes + 1] = enemyHero
		end
	end
	local timedCreep = LastHitTiming.TimedHit(bot)
	local creeps, timedListed = {}, false
	-- The creeps an enemy hero denies before the Orb gets there (OrbLastHit.EnemyTakes), for the skip line.
	local taken = {}
	local maxDelay = castPoint
	for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, true) or {}) do
		if Fu.IsValid(creep) and Fu.CanBeAttacked(creep) then
			local dist = GetUnitToUnitDistance(bot, creep)
			local delay = castPoint + dist / orbSpeed
			local hp = creep:GetHealth()
				+ creep:GetHealthRegen() * delay
				+ 0.8
				- Fu.GetTotalAttackWillRealDamage(creep, delay)
			local kind = LastHitRules.CreepKind(creep:GetUnitName())
			local dmg = OrbLastHit.Damage(damage, kind, creep:GetActualIncomingDamage(damage, DAMAGE_TYPE_MAGICAL))
			local timed = creep == timedCreep
			if timed or (hp > 0 and dmg >= hp) then
				-- contested: an enemy hero is near enough to hit it (her attack would lose it); taken: one of them
				-- denies it before the Orb gets there (OrbLastHit.EnemyTakes), so the Orb does not count it.
				local contested, takenBy, raceHp = false, nil, nil
				for _, enemyHero in ipairs(enemyHeroes) do
					local enemyDist = GetUnitToUnitDistance(enemyHero, creep)
					local enemyRange = enemyHero:GetAttackRange()
					if enemyDist <= enemyRange + OrbLastHit.CONTEST_MARGIN then
						contested = true
						if raceHp == nil then
							-- hp counts only the hits already on their way; our lane creeps and towers keep hitting it
							-- until the Orb gets there (LastHitTiming.DeathEta's damage per second).
							local okEta, _, creepDps = pcall(LastHitTiming.DeathEta, bot, creep)
							raceHp = OrbLastHit.RaceHp(hp, okEta and creepDps or 0, delay)
						end
						local hitTime = OrbLastHit.EnemyHitTime(
							enemyDist,
							enemyRange,
							enemyHero:GetAttackPoint(),
							enemyHero:GetAttackSpeed(),
							enemyHero:GetAttackProjectileSpeed(),
							enemyHero:GetCurrentMovementSpeed()
						)
						local enemyDamage =
							creep:GetActualIncomingDamage(enemyHero:GetAttackDamage(), DAMAGE_TYPE_PHYSICAL)
						if
							takenBy == nil
							and OrbLastHit.EnemyTakes(
								enemyDist,
								enemyRange,
								hitTime,
								delay,
								enemyDamage,
								raceHp,
								creep:GetMaxHealth()
							)
						then
							takenBy = { hero = enemyHero, hit = hitTime, orb = delay, hp = raceHp, dmg = enemyDamage }
						end
					end
				end
				if takenBy ~= nil and not timed then
					takenBy.kind = kind
					taken[#taken + 1] = takenBy
				end
				local loc = creep:GetLocation()
				creeps[#creeps + 1] = {
					x = loc.x,
					y = loc.y,
					hp = hp,
					dmg = dmg,
					kind = kind,
					timed = timed,
					attackGets = dist <= attackRange + 100
						and creep:GetActualIncomingDamage(attackDamage, DAMAGE_TYPE_PHYSICAL) >= hp,
					lost = contested or dist > attackRange + OrbLastHit.REACH_MARGIN,
					taken = takenBy ~= nil and not timed,
					handle = creep,
				}
				timedListed = timedListed or timed
				if OrbLastHit.Kills(creeps[#creeps]) then
					killable[#killable + 1] = creep
					maxDelay = math.max(maxDelay, delay)
				end
			end
		end
	end
	if #killable == 0 then
		if #taken > 0 then
			local first = taken[1]
			X.LogOrbLastHitSkip(
				"taken",
				nil,
				string.format(
					" by=%s n=%d kind=%s hit=%.2f orb=%.2f creep-hp=%d enemy-dmg=%d",
					heroShort(first.hero),
					#taken,
					first.kind,
					first.hit,
					first.orb,
					first.hp,
					first.dmg
				)
			)
		end
		return nil, killable
	end
	-- The enemy hero the line may also hit: the nearest one the Orb can damage, where it will be when the Orb gets there.
	local hero, heroUnit, heroDist = nil, nil, nil
	for _, enemyHero in ipairs(enemyHeroes) do
		local dist = GetUnitToUnitDistance(bot, enemyHero)
		if Fu.CanCastOnNonMagicImmune(enemyHero) and dist <= maxDist and (heroDist == nil or dist < heroDist) then
			heroUnit, heroDist = enemyHero, dist
		end
	end
	if heroUnit ~= nil then
		local at = heroUnit:GetExtrapolatedLocation(castPoint + heroDist / orbSpeed)
		hero = { x = at.x, y = at.y }
	end
	local busy = timedCreep ~= nil and not timedListed
	local line = OrbLastHit.Best(here.x, here.y, creeps, hero, radius, maxDist, aimDist, busy)
	local cast, why = OrbLastHit.Decide(line)
	if not cast then
		X.LogOrbLastHitSkip("few", line)
		return nil, killable
	end
	local orbCost, riftCost = illusoryOrbAbility:GetManaCost(), waningRiftAbility:GetManaCost()
	if not OrbLastHit.SpareMana(bot:GetMana(), bot:GetMaxMana(), orbCost, riftCost) then
		X.LogOrbLastHitSkip("mana", line, string.format(" cost=%d rift=%d", orbCost, riftCost))
		return nil, killable
	end
	local threat, threatDist = X.OrbThreat()
	local safe, unsafeWhy = EscapeRules.OrbHarassSafe(Fu.GetHP(bot), threatDist)
	if not safe then
		X.LogOrbLastHitSkip(
			tostring(unsafeWhy),
			line,
			string.format(" near=%s dist=%d", heroShort(threat), threatDist or -1)
		)
		return nil, killable
	end
	if #(bot:GetNearbyTowers(OrbLastHit.TOWER_RANGE, true) or {}) > 0 then
		X.LogOrbLastHitSkip("tower", line)
		return nil, killable
	end
	if LastHitTiming.Swinging(bot) then
		X.LogOrbLastHitSkip("swing", line)
		return nil, killable
	end
	X.orbLastHit = {
		kills = line.kills,
		kinds = table.concat(line.kinds, ","),
		hero = line.hero and heroShort(heroUnit) or "-",
		score = line.score,
		why = why,
		arrive = maxDelay,
		taken = #taken,
	}
	return Vector(line.ax, line.ay, here.z), killable
end
-- At the cast (SkillsComplement): [SHy-PUCK] orb-lasthit cast why= kills= kinds= hero= score= mana= taken= (creeps an
-- enemy hero denies first, not counted in kills=), and a check
-- OrbLastHit.RESULT_WAIT s after the last creep's arrival: [SHy-PUCK] orb-lasthit-result got= expected= (last hits
-- gained in that window; any other last hit then counts too).
function X.NoteOrbLastHit()
	local info = X.orbLastHit
	X.orbLastHit = nil
	if info == nil then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f puck orb-lasthit cast why=%s kills=%d kinds=%s hero=%s score=%.1f mana=%.2f taken=%d",
			DotaTime(),
			info.why,
			info.kills,
			info.kinds ~= "" and info.kinds or "-",
			info.hero,
			info.score,
			Fu.GetMP(bot),
			info.taken or 0
		)
	)
	bot._orbLastHitCheck = {
		dueAt = DotaTime() + info.arrive + OrbLastHit.RESULT_WAIT,
		lastHits = bot:GetLastHits(),
		kills = info.kills,
	}
end
function X.CheckOrbLastHitResult()
	local pending = bot._orbLastHitCheck
	if pending == nil or DotaTime() < pending.dueAt then
		return
	end
	bot._orbLastHitCheck = nil
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f puck orb-lasthit-result got=%d expected=%d",
			DotaTime(),
			bot:GetLastHits() - pending.lastHits,
			pending.kills
		)
	)
end
function X.ConsiderIllusoryOrbRaw()
	if not illusoryOrbAbility:IsFullyCastable() or bot:HasModifier("modifier_puck_phase_shift") then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, illusoryOrbAbility:GetCastRange())
	local castPoint = illusoryOrbAbility:GetCastPoint()
	local radius = illusoryOrbAbility:GetSpecialValueInt("radius")
	local damage = illusoryOrbAbility:GetSpecialValueInt("damage")
	botTarget = Fu.GetProperTarget(bot)
	X.orbWhy = "other"
	-- The hero a kill or chase Orb goes at; kept as the chase (X.StartOrbChase) only when the Orb is really cast.
	X.orbChaseStage = nil
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.CanKillTarget(enemyHero, damage, DAMAGE_TYPE_MAGICAL)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
			and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
			and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
			and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			X.orbWhy = "kill"
			X.orbChaseStage = X.OrbChaseStage(enemyHero)
			return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation()
		end
	end
	if Fu.IsStuck(bot) then
		local escapeLocation = Fu.GetEscapeLoc()
		X.orbWhy = "escape"
		return BOT_ACTION_DESIRE_HIGH, Fu.Site.GetXUnitsTowardsLocation(bot, escapeLocation, castRange)
	end
	if isGoingOnSomeone then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE)
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and not botTarget:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			local targetAllies = Fu.GetNearbyHeroes(botTarget, 1000, false, BOT_MODE_NONE)
			if nearbyAllies ~= nil and targetAllies ~= nil and #nearbyAllies >= #targetAllies then
				X.orbWhy = "chase"
				if Fu.IsValidHero(botTarget) then
					X.orbChaseStage = X.OrbChaseStage(botTarget)
				end
				return BOT_ACTION_DESIRE_HIGH, botTarget:GetExtrapolatedLocation(castPoint)
			end
		end
	end
	if isRetreating then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 800, false, BOT_MODE_NONE)
		local nearbyEnemyHeroes = Fu.GetNearbyHeroes(bot, 1000, true, BOT_MODE_NONE)
		if
			nearbyAllies ~= nil
			and nearbyEnemyHeroes ~= nil
			and Fu.IsValidHero(nearbyEnemyHeroes[1])
			and not Fu.IsSuspiciousIllusion(nearbyEnemyHeroes[1])
		then
			local enemyAllies = Fu.GetNearbyHeroes(nearbyEnemyHeroes[1], 1000, false, BOT_MODE_NONE)
			if enemyAllies ~= nil and #enemyAllies > #nearbyAllies then
				isOrbEscaping = true
				local escapePoint = X.EscapePoint(castRange)
				X.LogEscapeAction("orb", "retreat", escapePoint)
				X.orbWhy = "escape"
				return BOT_ACTION_DESIRE_HIGH, escapePoint
			else
				isOrbEscaping = false
			end
		end
	end
	if Fu.IsPushing(bot) or Fu.IsDefending(bot) then
		local aoeLocation = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, radius, castPoint, 0)
		local laneCreeps = bot:GetNearbyLaneCreeps(castRange, true)
		if laneCreeps ~= nil and #laneCreeps >= 4 and aoeLocation.count >= 4 then
			X.orbWhy = "push-creeps"
			return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
		end
		aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, castPoint, 0)
		if aoeLocation.count >= 1 then
			X.orbWhy = "push-hero"
			return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
		end
	end
	if Fu.IsFarming(bot) then
		local aoeLocation = bot:FindAoELocation(true, false, bot:GetLocation(), castRange, radius, castPoint, 0)
		if isAttacking then
			local neutralCreeps = bot:GetNearbyNeutralCreeps(castRange)
			if
				neutralCreeps ~= nil
				and (
					#neutralCreeps >= 3 and aoeLocation.count >= 3
					or #neutralCreeps >= 2 and neutralCreeps[1]:IsAncientCreep() and aoeLocation.count >= 2
				)
			then
				X.orbWhy = "farm-neutrals"
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
			end
			local laneCreeps = bot:GetNearbyLaneCreeps(castRange, true)
			if laneCreeps ~= nil and #laneCreeps >= 3 and aoeLocation.count >= 3 then
				X.orbWhy = "farm-creeps"
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
			end
		end
	end
	if Fu.IsLaning(bot) then
		local nearbyEnemyHeroes = Fu.GetNearbyHeroes(bot, castRange, true, BOT_MODE_NONE)
		-- Last hits first (X.ConsiderOrbLastHit; it replaces the old "2+ creeps with HP under the damage, aim at their
		-- centre" rule). killableCreeps: the creeps the Orb kills, for the harass line's through=.
		local okLh, lastHitLocation, killableCreeps = pcall(X.ConsiderOrbLastHit, castPoint, radius, damage)
		if okLh and lastHitLocation ~= nil then
			X.orbWhy = "lasthit"
			return BOT_ACTION_DESIRE_HIGH, lastHitLocation
		end
		if not okLh then
			X.LogStepError("ConsiderOrbLastHit", lastHitLocation)
		end
		killableCreeps = okLh and killableCreeps or {}
		-- Harass on spare mana (game 064: 3 orbs in 5 minutes of lane; the rule above needs 2 killable creeps): mana
		-- for Rift stays after the orb, and the pool is nearly full or the regen pays the orb back over its cooldown
		-- (datafeed hero 13: Orb 90-120 mana, 12-9s; Phase Shift costs none). Aimed at the nearest enemy hero within
		-- 1100 where it will be when the orb arrives (orb_speed 750); through= counts killable creeps on the way.
		local okSpare, spare = pcall(
			EscapeRules.SpareManaOrb,
			bot:GetMana(),
			bot:GetMaxMana(),
			bot:GetManaRegen(),
			illusoryOrbAbility:GetManaCost(),
			waningRiftAbility:GetManaCost(),
			illusoryOrbAbility:GetCooldown()
		)
		-- Keep the Orb for the Orb + Jaunt escape when an enemy hero is close or she is hurt (EscapeRules.OrbHarassSafe,
		-- game 067 3:55). [SHy-PUCK] orb-harass-skip why=threat|hp near= dist= hp=, at most once per 5s.
		if okSpare and spare and not Fu.IsRetreating(bot) then
			local threat, threatDist = X.OrbThreat()
			local safe, why = EscapeRules.OrbHarassSafe(Fu.GetHP(bot), threatDist)
			if not safe then
				spare = false
				if DotaTime() >= (bot._orbHarassSkipAt or -999) then
					bot._orbHarassSkipAt = DotaTime() + 5
					pcall(
						print,
						string.format(
							"[SHy-PUCK] t=%.0f orb-harass-skip why=%s near=%s dist=%d hp=%.2f",
							DotaTime(),
							tostring(why),
							threat ~= nil and (string.gsub(threat:GetUnitName(), "npc_dota_hero_", "")) or "-",
							threatDist or -1,
							Fu.GetHP(bot)
						)
					)
				end
			end
		end
		if okSpare and spare and not Fu.IsRetreating(bot) then
			local target, targetDist = nil, 1100
			for _, enemyHero in pairs(nearbyEnemyHeroes or {}) do
				if
					Fu.IsValidHero(enemyHero)
					and Fu.CanCastOnNonMagicImmune(enemyHero)
					and not Fu.IsSuspiciousIllusion(enemyHero)
					and GetUnitToUnitDistance(bot, enemyHero) < targetDist
				then
					target, targetDist = enemyHero, GetUnitToUnitDistance(bot, enemyHero)
				end
			end
			if target ~= nil and #(target:GetNearbyTowers(700, false) or {}) == 0 then
				local orbSpeed = illusoryOrbAbility:GetSpecialValueInt("orb_speed")
				if orbSpeed == nil or orbSpeed <= 0 then
					orbSpeed = 750
				end
				local aim = target:GetExtrapolatedLocation(castPoint + targetDist / orbSpeed)
				local through = 0
				for _, creep in pairs(killableCreeps) do
					local lineInfo = PointToLineDistance(bot:GetLocation(), aim, creep:GetLocation())
					if lineInfo ~= nil and lineInfo.within and lineInfo.distance <= radius then
						through = through + 1
					end
				end
				pcall(
					print,
					string.format(
						"[SHy-PUCK] t=%.0f orb-harass target=%s dist=%d mana=%.2f regen=%.1f through=%d",
						DotaTime(),
						(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
						targetDist,
						Fu.GetMP(bot),
						bot:GetManaRegen(),
						through
					)
				)
				X.orbWhy = "harass"
				return BOT_ACTION_DESIRE_HIGH, aim
			end
		end
	end
	if Fu.IsDoingRoshan(bot) then
		if
			Fu.IsRoshan(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, 500)
			and isAttacking
		then
			X.orbWhy = "roshan"
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, 400) and isAttacking then
			X.orbWhy = "tormentor"
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderWaningRift()
	if not waningRiftAbility:IsFullyCastable() or bot:HasModifier("modifier_puck_phase_shift") then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castPoint = waningRiftAbility:GetCastPoint()
	local radius = waningRiftAbility:GetSpecialValueInt("radius")
	-- Game files: Puck moves up to max_distance (350, +350 talent) and hits radius (400) around where she lands.
	local moveDistance = waningRiftAbility:GetSpecialValueInt("max_distance")
	if moveDistance == nil or moveDistance <= 0 then
		moveDistance = 350
	end
	local reach = moveDistance + radius
	local damage = waningRiftAbility:GetSpecialValueInt("damage")
	botTarget = Fu.GetProperTarget(bot)
	X.riftWhy = "kill"
	local nearbyEnemies = Fu.GetNearbyHeroes(bot, reach, true, BOT_MODE_NONE)
	for _, enemyHero in pairs(nearbyEnemies) do
		if
			Fu.IsValidHero(enemyHero)
			and Fu.CanCastOnNonMagicImmune(enemyHero)
			and Fu.CanKillTarget(enemyHero, damage, DAMAGE_TYPE_MAGICAL)
			and not Fu.IsSuspiciousIllusion(enemyHero)
			and not enemyHero:HasModifier("modifier_abaddon_borrowed_time")
			and not enemyHero:HasModifier("modifier_dazzle_shallow_grave")
			and not enemyHero:HasModifier("modifier_oracle_false_promise_timer")
			and not enemyHero:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation()
		end
	end
	-- Low and being hit, with no Jaunt out right now: Rift toward safety for its move (EscapeRules.EscapeRiftNow, game
	-- 071 34:04-34:15). It is a jump: the silence (radius 400 around the landing point, datafeed hero 13) seldom hits
	-- the heroes she jumps 340 away from (game 091 t=1594: rift heroes=0, Wraith King 415 -> 754 from her).
	X.riftWhy = "escape-low"
	-- Ordered once the outpost hold is up, then held through its cast point (X.LowRiftStep, game 091 t=1594).
	local okLow, lowRift = pcall(X.EscapeRiftWanted)
	if okLow and lowRift then
		local escapePoint = X.EscapePoint(moveDistance - 10)
		local okStep, orderNow = pcall(X.LowRiftStep, escapePoint)
		if not okStep then
			X.LogStepError("LowRiftStep", orderNow)
			return BOT_ACTION_DESIRE_HIGH, escapePoint
		end
		if orderNow then
			return BOT_ACTION_DESIRE_HIGH, escapePoint
		end
		-- Waiting for the hold: no other Rift this think.
		return BOT_ACTION_DESIRE_NONE, 0
	end
	X.riftWhy = "stuck"
	if Fu.IsStuck(bot) then
		local escapeLocation = Fu.GetEscapeLoc()
		return BOT_ACTION_DESIRE_HIGH, Fu.Site.GetXUnitsTowardsLocation(bot, escapeLocation, moveDistance)
	end
	-- Silence a group, or a channelling hero, from where she lands (game files: radius 400 around the landing
	-- point, max_distance 350): the best point for 2+ heroes within max_distance of Puck.
	if (isGoingOnSomeone or Fu.IsInTeamFight(bot, 1200)) and mpRatio > 0.25 then
		local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), moveDistance, radius - 50, castPoint, 0)
		if
			aoe ~= nil
			and aoe.count >= 2
			and #Fu.GetEnemiesNearLoc(aoe.targetloc, radius - 50) >= 2
			and not X.OffensiveRiftBlocked("group")
		then
			X.riftWhy = "group"
			return BOT_ACTION_DESIRE_HIGH, aoe.targetloc
		end
		for _, enemyHero in pairs(nearbyEnemies) do
			if
				Fu.IsValidHero(enemyHero)
				and enemyHero:IsChanneling()
				and Fu.CanCastOnNonMagicImmune(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
			then
				X.riftWhy = "channel"
				return BOT_ACTION_DESIRE_HIGH, enemyHero:GetLocation()
			end
		end
	end
	X.riftWhy = "target"
	if isGoingOnSomeone then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 1200, false, BOT_MODE_NONE)
		if
			Fu.IsValidTarget(botTarget)
			and Fu.CanCastOnNonMagicImmune(botTarget)
			and Fu.IsInRange(bot, botTarget, reach)
			and not Fu.IsSuspiciousIllusion(botTarget)
			and not botTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and not botTarget:HasModifier("modifier_templar_assassin_refraction_absorb")
		then
			local targetAllies = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)
			if
				nearbyAllies ~= nil
				and targetAllies ~= nil
				and #nearbyAllies >= #targetAllies
				and not X.OffensiveRiftBlocked("target")
			then
				-- Alone against 3+ heroes (game 092, 10:36, why=target) is already blocked above: the enemies
				-- outnumber her side (X.OffensiveRiftBlocked, the same 1200 counts as EscapeRules.SaveOneEscape).
				return BOT_ACTION_DESIRE_HIGH, botTarget:GetExtrapolatedLocation(castPoint)
			end
		end
	end
	X.riftWhy = "escape"
	if isRetreating then
		-- An escape jump needs someone to escape from (game 050, 14:06: she jumped 349 with no enemy in sight,
		-- still in retreat mode from a fight 30s before): an enemy hero chasing her within 600, and she was hit in
		-- the last 2s or a stun is flying at her.
		local hitNow = bot:WasRecentlyDamagedByAnyHero(2) or Fu.IsStunProjectileIncoming(bot, 600)
		for _, enemyHero in pairs(Fu.GetNearbyHeroes(bot, 600, true, BOT_MODE_NONE) or {}) do
			if
				hitNow
				and Fu.IsValidHero(enemyHero)
				and not Fu.IsSuspiciousIllusion(enemyHero)
				and not Fu.IsDisabled(enemyHero)
				and Fu.IsChasingTarget(enemyHero, bot)
			then
				local escapePoint = X.EscapePoint(moveDistance)
				X.LogEscapeAction("rift", "escape", escapePoint)
				return BOT_ACTION_DESIRE_HIGH, escapePoint
			end
		end
	end
	-- Rift moves Puck to the point (game 050, 46:19: a creep-clear Rift put her back on a wave she was walking
	-- away from). Creep clears only on a point she is facing.
	X.riftWhy = "push"
	if Fu.IsPushing(bot) or Fu.IsDefending(bot) then
		local aoeLocation =
			bot:FindAoELocation(true, false, bot:GetLocation(), bot:GetAttackRange() + 150, radius, 0, 0)
		local laneCreeps = bot:GetNearbyLaneCreeps(radius, true)
		if
			laneCreeps ~= nil
			and #laneCreeps >= 4
			and aoeLocation.count >= 4
			and bot:IsFacingLocation(aoeLocation.targetloc, 60)
		then
			return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
		end
	end
	X.riftWhy = "farm"
	if Fu.IsFarming(bot) then
		local aoeLocation =
			bot:FindAoELocation(true, false, bot:GetLocation(), bot:GetAttackRange() + 150, radius, 0, 0)
		if isAttacking and bot:IsFacingLocation(aoeLocation.targetloc, 60) then
			local neutralCreeps = bot:GetNearbyNeutralCreeps(radius)
			if
				neutralCreeps ~= nil
				and (
					#neutralCreeps >= 3 and aoeLocation.count >= 3
					or #neutralCreeps >= 2 and neutralCreeps[1]:IsAncientCreep() and aoeLocation.count >= 2
				)
			then
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
			end
			local laneCreeps = bot:GetNearbyLaneCreeps(radius, true)
			if laneCreeps ~= nil and #laneCreeps >= 3 and aoeLocation.count >= 3 then
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
			end
		end
	end
	X.riftWhy = "lane"
	if Fu.IsLaning(bot) then
		local killableCreepCount = 0
		local killableCreeps = {}
		local laneCreeps = bot:GetNearbyLaneCreeps(radius, true)
		local nearbyEnemyHeroes = Fu.GetNearbyHeroes(bot, 1000, true, BOT_MODE_NONE)
		for _, creep in pairs(laneCreeps) do
			if Fu.IsValid(creep) and creep:GetHealth() <= damage then
				killableCreepCount = killableCreepCount + 1
				table.insert(killableCreeps, creep)
			end
		end
		if killableCreepCount >= 2 and mpRatio > 0.25 and nearbyEnemyHeroes ~= nil and #nearbyEnemyHeroes >= 1 then
			return BOT_ACTION_DESIRE_HIGH, bot:GetLocation()
		end
	end
	X.riftWhy = "roshan"
	if Fu.IsDoingRoshan(bot) then
		if Fu.IsRoshan(botTarget) and Fu.IsInRange(bot, botTarget, 500) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	if Fu.IsDoingTormentor(bot) then
		if Fu.IsTormentor(botTarget) and Fu.IsInRange(bot, botTarget, 400) and isAttacking then
			return BOT_ACTION_DESIRE_HIGH, botTarget:GetLocation()
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
function X.ConsiderPhaseShift()
	X.phaseWhy = "hero"
	X.phaseKept = false
	if not phaseShiftAbility:IsFullyCastable() then
		return BOT_ACTION_DESIRE_NONE
	end
	-- datafeed: Phase Shift duration is fractional (1/1.75/2.5/3.25s).
	local duration = phaseShiftAbility:GetSpecialValueFloat("duration")
	if Fu.IsStunProjectileIncoming(bot, 600) then
		X.phaseWhy = "dodge-stun"
		return BOT_ACTION_DESIRE_HIGH
	end
	-- Spirit Siphon draining her (X.ConsiderSiphonEscape threw the orb first when it could): the shift blocks the
	-- drain, then the Jaunt or a walk breaks the link.
	if
		X.SiphonSource() ~= nil
		and bot:WasRecentlyDamagedByAnyHero(1.0)
		and (Fu.GetHP(bot) < 0.7 or Fu.IsRetreating(bot))
	then
		X.phaseWhy = "siphon"
		return BOT_ACTION_DESIRE_HIGH
	end
	-- Within 400, or landing within X.TrackingDodgeMaxTti (live game 5037a70: Assassinate at 2500).
	if X.TrackingDodgeThreat(400) ~= nil then
		X.phaseWhy = "dodge-projectile"
		return BOT_ACTION_DESIRE_HIGH
	end
	-- (#134) A dangerous skillshot (bots/lib/systems/dodge_rules.lua) about to hit: Phase Shift is "immune from
	-- harm" (datafeed), like a self-cyclone. Cast point 0.01 (datafeed), read from the handle.
	local okLinear, threat = pcall(Fu.FindLinearProjectileIncoming, bot, phaseShiftAbility:GetCastPoint(), "cyclone")
	if okLinear and threat ~= nil and threat.window == "now" then
		X.phaseWhy = "dodge-linear"
		if DotaTime() >= (X.phaseLinearLogAt or -99) then
			X.phaseLinearLogAt = DotaTime() + 2
			print(
				string.format(
					"[SHy-DODGE] t=%.0f puck item=phase_shift target=self spell=%s dist=%.0f why=%s kind=linear tti=%.2f src=%s",
					DotaTime(),
					threat.name,
					GetUnitToLocationDistance(bot, threat.projectile.location),
					threat.spec.why,
					threat.tti,
					tostring(threat.src)
				)
			)
		end
		return BOT_ACTION_DESIRE_HIGH
	end
	if not bot:HasModifier("modifier_sniper_assassinate") and not bot:IsMagicImmune() then
		if Fu.IsWillBeCastUnitTargetSpell(bot, 400) then
			X.phaseWhy = "dodge-will-cast"
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	-- (game 216, t=882) Assassinate on her, its landing time known: the shift goes ASSASSINATE_SHIFT_LEAD before it
	-- (EscapeRules.AssassinateShift), not when the projectile is first seen (at 423 units it flies 0.17s).
	-- X.phaseShotLeft is the dodge's tti (X.PhaseDodgeThreat, src=mark).
	X.phaseShotLeft = nil
	local okShot, shotStep, shotLeft = pcall(X.AssassinateShiftStep)
	if okShot and shotStep == "cast" then
		X.phaseWhy = "dodge-assassinate"
		X.phaseShotLeft = shotLeft
		return BOT_ACTION_DESIRE_HIGH
	end
	if X.HoldPhaseForAssassinate("shift") then
		return BOT_ACTION_DESIRE_NONE
	end
	-- Roshan on her under 40% HP (game 050, 29:49-29:53: she died to Roshan from 58% with Phase Shift unused; every
	-- rule above reacts to heroes). The shift drops his attack; she walks out after it.
	local roshanHandle = Fu.Utils.GameStates and Fu.Utils.GameStates.roshHandle
	if
		Fu.GetHP(bot) < 0.4
		and roshanHandle ~= nil
		and not roshanHandle:IsNull()
		and roshanHandle:IsAlive()
		and roshanHandle:GetAttackTarget() == bot
	then
		X.phaseWhy = "roshan"
		return BOT_ACTION_DESIRE_HIGH
	end
	-- Under 20% HP and being hit: EscapeRules.LowHpPhase (game 067, 42:07-42:16), why=low-hp-units (a creep hit or a
	-- unit attacking her) or low-hp-hit (only her HP falling, a hero too: game 068, t=2656/2666). The rules above
	-- react to heroes and projectiles only. After the shift the retreat walks her home, out of a Tombstone's 1200
	-- radius. [SHy-PUCK] phase why=low-hp-units|low-hp-hit hp= loss= creep-hit= attackers= tombstone=, once per 3s.
	local lowHp = Fu.GetHP(bot) < EscapeRules.LOW_HP_PHASE
	local attackers = lowHp and X.UnitAttackers() or 0
	local hpLoss = lowHp and X.HpLoss() or 0
	local creepHit = lowHp and bot:WasRecentlyDamagedByCreep(1.0)
	local lowHpWhy = lowHp and EscapeRules.LowHpPhase(Fu.GetHP(bot), hpLoss, creepHit, attackers) or nil
	if lowHpWhy ~= nil then
		-- Units only, nothing due from a hero, and a Rift out is ready: move out, no shift in place
		-- (EscapeRules.MoveOutInsteadOfShift, game 071 t=2051). The Rift goes in ConsiderWaningRift (why=escape-low).
		local heroHit = bot:WasRecentlyDamagedByAnyHero(1.5)
		local okLinear, linearThreat =
			pcall(Fu.FindLinearProjectileIncoming, bot, phaseShiftAbility:GetCastPoint(), "cyclone")
		local threatDue = okLinear and linearThreat ~= nil
			or Fu.IsStunProjectileIncoming(bot, 1000)
			or Fu.IsUnitTargetProjectileIncoming(bot, 1000)
		local okRift, riftWanted = pcall(X.EscapeRiftWanted)
		local canMoveOut = waningRiftAbility:IsFullyCastable() and okRift and riftWanted == true
		if EscapeRules.MoveOutInsteadOfShift(lowHpWhy, heroHit, threatDue, canMoveOut) then
			if DotaTime() >= (bot._moveOutLogAt or -999) then
				bot._moveOutLogAt = DotaTime() + 3
				pcall(
					print,
					string.format(
						"[SHy-PUCK] t=%.0f phase skip=move-out why=%s hp=%.2f attackers=%d creeps=%d",
						DotaTime(),
						lowHpWhy,
						Fu.GetHP(bot),
						attackers,
						#(bot:GetNearbyCreeps(700, true) or {})
					)
				)
			end
			return BOT_ACTION_DESIRE_NONE
		end
		X.phaseWhy = lowHpWhy
		if DotaTime() >= (bot._lowHpPhaseLogAt or -999) then
			bot._lowHpPhaseLogAt = DotaTime() + 3
			pcall(
				print,
				string.format(
					"[SHy-PUCK] t=%.0f phase why=%s hp=%.2f loss=%.2f creep-hit=%s attackers=%d hero-hit=%s tombstone=%d",
					DotaTime(),
					lowHpWhy,
					Fu.GetHP(bot),
					hpLoss,
					tostring(creepHit),
					attackers,
					tostring(bot:WasRecentlyDamagedByAnyHero(1.0)),
					X.TombstoneDistance()
				)
			)
		end
		return BOT_ACTION_DESIRE_HIGH
	end
	-- Cornered (game 242, t=755-758): under 35% HP, a visible enemy hero within his attack range + 200 and dead within
	-- 1.5s at the fastest HP loss of the last second (EscapeRules.CorneredPhase; X.CorneredTtd is the CORNERED ttd).
	-- [SHy-PUCK] phase why=low-hp-cornered hp= ttd= enemy= dist= reach= (the cast line says why=low-hp-cornered);
	-- [SHy-PUCK] phase skip=cornered-slow hp= ttd= enemy= dist= reach= when the hero is there but her HP is not
	-- falling that fast. Each once per 3s.
	local hpNow = Fu.GetHP(bot)
	local corneredTtd = nil
	if hpNow < EscapeRules.CORNERED_PHASE_HP then
		local enemyInReach, reachDist, reach = X.HeroInReach()
		corneredTtd = X.CorneredTtd()
		local corneredWhy = EscapeRules.CorneredPhase(hpNow, corneredTtd, enemyInReach ~= nil)
		local logKey = corneredWhy == "slow" and "_corneredSkipLogAt" or "_corneredPhaseLogAt"
		if corneredWhy ~= nil and DotaTime() >= (bot[logKey] or -999) then
			bot[logKey] = DotaTime() + 3
			local enemyName = "-"
			if enemyInReach ~= nil then
				enemyName = (string.gsub(enemyInReach:GetUnitName(), "npc_dota_hero_", ""))
			end
			pcall(
				print,
				string.format(
					"[SHy-PUCK] t=%.0f phase %s hp=%.2f ttd=%.2f enemy=%s dist=%.0f reach=%.0f",
					DotaTime(),
					corneredWhy == "slow" and "skip=cornered-slow" or "why=" .. corneredWhy,
					hpNow,
					corneredTtd or -1,
					enemyName,
					reachDist or -1,
					reach or -1
				)
			)
		end
		if corneredWhy == "low-hp-cornered" then
			X.phaseWhy = corneredWhy
			return BOT_ACTION_DESIRE_HIGH
		end
	end
	-- The retreat reasons are read under the hold too when a retreat wait asked for it (X.PhaseWantKept): the hold
	-- is not Valve's retreat mode, so Fu.IsRetreating is off there (game 215, t=3366 / 3871 / 4974). The vetoes above
	-- (Assassinate hold, move out) still come first.
	local keptWant = not isRetreating and X.PhaseWantKept()
	if isRetreating or keptWant then
		-- Phase only to wait out a short blink lockout (damage puts Blink on a 3s cooldown) with an enemy
		-- near: a READY blink (cooldown 0) also passed "< duration", so Puck stood in Phase Shift
		-- instead of blinking away. The build buys Overwhelming Blink, so look for it too.
		local blinkSlot = bot:FindItemSlot("item_blink")
		if blinkSlot < 0 then
			blinkSlot = bot:FindItemSlot("item_overwhelming_blink")
		end
		local blinkItem = blinkSlot >= 0 and blinkSlot <= 5 and bot:GetItemInSlot(blinkSlot) or nil
		if
			blinkItem ~= nil
			and blinkItem:GetCooldownTimeRemaining() > 0
			and blinkItem:GetCooldownTimeRemaining() < duration
			and bot:WasRecentlyDamagedByAnyHero(1.0)
		then
			X.phaseKept = keptWant
			return BOT_ACTION_DESIRE_HIGH
		end
		local linearProjectiles = GetLinearProjectiles()
		for _, projectile in pairs(linearProjectiles) do
			-- ability can be nil on a linear projectile (hero_ancient_apparition guards it too)
			if
				projectile ~= nil
				and projectile.ability ~= nil
				and projectile.ability:GetName() == "puck_illusory_orb"
			then
				if GetUnitToLocationDistance(bot, projectile.location) < 300 then
					X.phaseKept = keptWant
					return BOT_ACTION_DESIRE_HIGH
				end
			end
		end
	end
	-- Outnumbered (2+ enemy heroes within 800, more than her side, a hero hit her in the last 1.5s): only under 60% HP
	-- or with a burst on her (EscapeRules.OutnumberedPhase, game 242 t=746: it went out at 92% HP and was on cooldown
	-- for Illuminate 4s later). The cast line says why=hero-hurt|hero-burst; [SHy-PUCK] phase skip=outnumbered-healthy
	-- hp= ttd= enemies= allies= when it holds the shift, once per 3s.
	local nearbyEnemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 800)
	local nearbyAllies = Fu.GetNearbyHeroes(bot, 800, false, BOT_MODE_NONE)
	if
		nearbyEnemies ~= nil
		and #nearbyEnemies >= 2
		and nearbyAllies ~= nil
		and #nearbyEnemies > #nearbyAllies
		and bot:WasRecentlyDamagedByAnyHero(1.5)
	then
		-- Her HP over the drop of the last second (not the CORNERED fastest-span read: one nuke read over 0.4s
		-- would look like a burst and spend the shift on it).
		local loss1s = X.HpLoss()
		local burstTtd = loss1s > 0 and hpNow / loss1s or nil
		local outnumberedWhy = EscapeRules.OutnumberedPhase(hpNow, burstTtd)
		if outnumberedWhy ~= nil then
			X.phaseWhy = outnumberedWhy
			return BOT_ACTION_DESIRE_HIGH
		end
		if DotaTime() >= (bot._outnumberedSkipLogAt or -999) then
			bot._outnumberedSkipLogAt = DotaTime() + 3
			pcall(
				print,
				string.format(
					"[SHy-PUCK] t=%.0f phase skip=outnumbered-healthy hp=%.2f ttd=%.2f enemies=%d allies=%d",
					DotaTime(),
					hpNow,
					burstTtd or -1,
					#nearbyEnemies,
					#nearbyAllies
				)
			)
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- A why=hero Phase Shift wait started in Valve's retreat mode, still fresh, with the hold it asked for now the active
-- mode (EscapeRules.KeepPhaseWant): ConsiderPhaseShift reads its retreat reasons there too.
function X.PhaseWantKept()
	local wantAt = bot._phaseWantAt
	if wantAt == nil then
		return false
	end
	return EscapeRules.KeepPhaseWant(
		bot._phaseWantWhy,
		bot._phaseWantMode,
		BOT_MODE_RETREAT,
		EscapeRules.PhaseWantFresh(DotaTime() - wantAt, bot._phaseWantMaxWait),
		bot:GetActiveMode() == (BOT_MODE_OUTPOST or 26)
	)
end
function X.ConsiderEtherealJaunt()
	-- The chase Orb is read even when the Jaunt is down, so its skip line names that too.
	local castable = etherealJauntAbility:IsFullyCastable()
	local okFog, fogDesire = pcall(X.FogChaseJaunt, castable)
	if not okFog then
		X.LogStepError("FogChaseJaunt", fogDesire)
	elseif castable and fogDesire > 0 then
		return fogDesire
	end
	if not castable then
		return BOT_ACTION_DESIRE_NONE
	end
	local attackRange = bot:GetAttackRange()
	botTarget = Fu.GetProperTarget(bot)
	-- Retreat's tower-hold walk-out (#12, game 242 t=1456: a Jaunt to the fight Orb took her from 624 to 324 from Dire's
	-- top T1): a Jaunt only to an Orb that lands her farther from the hold tower and nearer our fountain
	-- (TowerHoldWalk.JumpBlocked). The walk-out is on only in retreat mode, so the Orb-escape Jaunt below is the one
	-- that can fire: wanted= in the block line is its own test, flags= its inputs.
	if bot._towerHoldWalk ~= nil then
		local okHold, holdBlocked = pcall(function()
			local TowerHoldWalk = require(GetScriptDirectory() .. "/lib/systems/tower_hold_walk")
			for _, projectile in pairs(GetLinearProjectiles() or {}) do
				if
					projectile ~= nil
					and projectile.ability ~= nil
					and projectile.location ~= nil
					and projectile.ability:GetName() == "puck_illusory_orb"
				then
					local orbFromHer = GetUnitToLocationDistance(bot, projectile.location)
					local flags = string.format(
						"retreating:%d,orbEscaping:%d,goingOn:%d,orbFromHer:%.0f",
						isRetreating and 1 or 0,
						isOrbEscaping and 1 or 0,
						isGoingOnSomeone and 1 or 0,
						orbFromHer
					)
					local wanted = isRetreating and isOrbEscaping and orbFromHer > 600
					if TowerHoldWalk.JumpBlocked(bot, projectile.location, "jaunt", wanted, flags) then
						return true
					end
				end
			end
			return false
		end)
		if okHold and holdBlocked then
			return BOT_ACTION_DESIRE_NONE
		elseif not okHold and not bot._holdJauntErr then
			bot._holdJauntErr = true
			pcall(
				print,
				string.format("[SHy-ERROR] t=%.1f puck hold-walk-jaunt: %s", DotaTime(), tostring(holdBlocked))
			)
		end
	end
	if isGoingOnSomeone then
		if Fu.IsValidTarget(botTarget) and not Fu.IsInRange(bot, botTarget, attackRange) then
			local linearProjectiles = GetLinearProjectiles()
			local targetAllies = Fu.GetNearbyHeroes(botTarget, 1200, false, BOT_MODE_NONE)
			local targetEnemies = Fu.GetNearbyHeroes(botTarget, 1200, true, BOT_MODE_NONE)
			if targetEnemies ~= nil and targetAllies ~= nil and #targetEnemies >= #targetAllies then
				local targetTowers = botTarget:GetNearbyTowers(700, false)
				for _, projectile in pairs(linearProjectiles) do
					if
						projectile ~= nil
						and projectile.ability ~= nil
						and projectile.ability:GetName() == "puck_illusory_orb"
						and not Fu.IsLocationInChrono(projectile.location)
					then
						if Fu.IsInLaningPhase() then
							if targetTowers ~= nil and #targetTowers == 0 then
								if GetUnitToLocationDistance(botTarget, projectile.location) < attackRange * 1.15 then
									return BOT_ACTION_DESIRE_HIGH
								end
							end
						else
							if GetUnitToLocationDistance(botTarget, projectile.location) < attackRange * 1.15 then
								local alliesNearOrb = Fu.GetAlliesNearLoc(projectile.location, 700)
								local enemiesNearOrb = Fu.GetEnemiesNearLoc(projectile.location, 700)
								if #alliesNearOrb >= #enemiesNearOrb then
									if
										#alliesNearOrb <= 1
										and #enemiesNearOrb == 1
										and targetTowers ~= nil
										and #targetTowers == 0
									then
										-- was "#targetAllies == 0", never true (the target counts itself);
										-- the laning branch above checks the towers the same way.
										X.LogJaunt("solo-no-tower", botTarget)
										return BOT_ACTION_DESIRE_HIGH
									end
									if #alliesNearOrb >= 2 then
										-- Not outnumbered by the enemies within 1200 of the Orb, seen or last seen
										-- (EscapeRules.TeamJauntCountBlock, game 344 fix); then not into a Glyphed or
										-- untanked enemy tower (EscapeRules.TeamJauntTowerBlock, headless 291 t=2317).
										local wideRadius = EscapeRules.TEAM_JAUNT_ENEMY_RADIUS
										local enemiesWide = math.max(
											#enemiesNearOrb,
											#Fu.GetEnemiesNearLoc(projectile.location, wideRadius),
											#(Fu.GetLastSeenEnemiesNearLoc(projectile.location, wideRadius) or {})
										)
										local block = EscapeRules.TeamJauntCountBlock(#alliesNearOrb, enemiesWide)
										local towerInfo = nil
										if block == nil then
											local okTower, towerBlock, info =
												pcall(X.TeamJauntTower, projectile.location)
											if okTower then
												block, towerInfo = towerBlock, info
											else
												X.LogStepError("TeamJauntTower", towerBlock)
											end
										end
										X.LogTeamJaunt(
											block,
											botTarget,
											projectile.location,
											#alliesNearOrb,
											#enemiesNearOrb,
											towerInfo,
											enemiesWide
										)
										if block == nil then
											return BOT_ACTION_DESIRE_HIGH
										end
									end
								end
							end
						end
					end
				end
			end
		end
	end
	if isRetreating and isOrbEscaping then
		local linearProjectiles = GetLinearProjectiles()
		for _, projectile in pairs(linearProjectiles) do
			if
				projectile ~= nil
				and projectile.ability ~= nil
				and projectile.ability:GetName() == "puck_illusory_orb"
				and not Fu.IsLocationInChrono(projectile.location)
			then
				if GetUnitToLocationDistance(bot, projectile.location) > 600 then
					return BOT_ACTION_DESIRE_HIGH
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE
end
-- The chase Orb (#36; maintainer, 2026-12-23: "jaunt if the chased enemy visible in the last few seconds, same rule
-- with chasing hero into the fog. with risk of team kiting luring puck"). A kill or chase Orb remembers its hero by
-- player ID; while it flies she Jaunts to it when he went into the fog and the Orb passes where he is
-- (EscapeRules.FogChaseJaunt). Live game 236, 14:00: an Orb at Keeper of the Light (11% HP), Keeper into the fog, no
-- Jaunt (the old chase Jaunt needs the attack mode and the target in sight), Keeper lived.
-- An unseen hero is read only through GetHeroLastSeenInfo and IsHeroAlive (no call on his handle); his velocity is
-- kept from the thinks he is in our hero list.
-- [SHy-PUCK] jaunt why=fog-chase target= hpAtOrb= lastSeen= orbDist= herDist= gain= enemies= allies= hp=: the Jaunt.
-- [SHy-PUCK] jaunt-chase-skip why= target= ... end=: once per chase Orb that flew with no fog-chase Jaunt. why= and
--   the numbers are from the Orb's closest pass (the read with the smallest orbDist= that was not "closing"; the Orb
--   flies on past him, so the last read would always say far): EscapeRules.FogChaseJaunt's why, jaunt-down or
--   no-seen. end= is how the Orb ended (gone | dead | timeout | recast | jaunt-other). An Orb never seen in flight (a
--   re-order in the cast point, a cast that never went out) prints nothing.
-- Both lines (game 344 fix): fight= take|hp|- (EscapeRules.FogChaseFight; - gives why=fight-off), targetHp= his HP
--   when last in sight, allies= the allies on this fight (EscapeRules.FogChaseAllyOn), near= every ally near the Orb.
function X.OrbChaseStage(hero)
	return {
		pid = hero:GetPlayerID(),
		name = (string.gsub(hero:GetUnitName(), "npc_dota_hero_", "")),
		hp = Fu.GetHP(hero),
	}
end
function X.StartOrbChase(stage)
	-- A chase whose Orb was never seen in flight is replaced silently (FinishOrbChase prints nothing for it).
	if X.orbChase ~= nil then
		X.FinishOrbChase("recast")
	end
	stage.at = DotaTime()
	stage.why = "wait"
	stage.orbSeen = false
	X.orbChase = stage
end
function X.FinishOrbChase(how)
	local chase = X.orbChase
	X.orbChase = nil
	if chase == nil or chase.jaunted or not chase.orbSeen then
		return
	end
	local read = chase.best or chase.last or {}
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f puck jaunt-chase-skip why=%s target=%s hpAtOrb=%.2f lastSeen=%s orbDist=%s herDist=%s enemies=%s allies=%s hp=%.2f end=%s fight=%s targetHp=%s near=%s",
			DotaTime(),
			tostring(read.why or chase.why),
			chase.name or "?",
			chase.hp or -1,
			read.sinceSeen ~= nil and string.format("%.2f", read.sinceSeen) or "-",
			read.orbToSpot ~= nil and string.format("%d", read.orbToSpot) or "-",
			read.herToSpot ~= nil and string.format("%d", read.herToSpot) or "-",
			read.enemies ~= nil and tostring(read.enemies) or "-",
			read.allies ~= nil and tostring(read.allies) or "-",
			Fu.GetHP(bot),
			how,
			tostring(read.fight or "-"),
			read.targetHp ~= nil and string.format("%.2f", read.targetHp) or "-",
			read.near ~= nil and tostring(read.near) or "-"
		)
	)
end
-- True when unit (Puck or an ally) holds a duel take on the hero with player ID pid that is still on
-- (DuelRules.HeldTake, the duel read's own hold; the fog chase is a gap frame, where the read gives no verdict).
function X.TakeHeldOn(unit, pid, now)
	local held = unit._duelHeld
	if held == nil or held.verdict ~= "take" or held.target == nil then
		return false
	end
	local okPid, heldPid = pcall(function()
		return held.target:GetPlayerID()
	end)
	if not okPid or heldPid ~= pid then
		return false
	end
	local DuelRules = require(GetScriptDirectory() .. "/lib/systems/duel_rules")
	return DuelRules.HeldTake(held, now, Fu.GetHP(unit))
end
-- The chased hero when he is in our hero list (in sight), by player ID; nil otherwise.
function X.ChasedInSight(pid)
	for _, enemyHero in pairs(Fu.GetRealEnemyHeroes()) do
		if enemyHero:GetPlayerID() == pid then
			return enemyHero
		end
	end
	return nil
end
function X.FogChaseJaunt(castable)
	local chase = X.orbChase
	if chase == nil then
		return BOT_ACTION_DESIRE_NONE
	end
	local now = DotaTime()
	if not IsHeroAlive(chase.pid) then
		X.FinishOrbChase("dead")
		return BOT_ACTION_DESIRE_NONE
	end
	local orbAt = X.OwnOrbLocation()
	if orbAt == nil then
		-- Not launched yet (cast point) or gone; an order that never launched gives up after a second.
		if chase.orbSeen or now - chase.at > 1 then
			X.FinishOrbChase("gone")
		end
		return BOT_ACTION_DESIRE_NONE
	end
	chase.orbSeen = true
	if now - chase.at > 4 then
		X.FinishOrbChase("timeout")
		return BOT_ACTION_DESIRE_NONE
	end
	local inSight = X.ChasedInSight(chase.pid)
	if inSight ~= nil then
		local velocity = inSight:GetVelocity()
		if velocity ~= nil then
			chase.vx, chase.vy = velocity.x, velocity.y
		end
		-- His HP when last in sight (chase.hp stays the one at the cast, the lines' hpAtOrb=).
		chase.seenHp = Fu.GetHP(inSight)
	end
	local info = GetHeroLastSeenInfo(chase.pid)
	local seen = info ~= nil and info[1] or nil
	if seen == nil or seen.location == nil or seen.time_since_seen == nil then
		chase.why = "no-seen"
		return BOT_ACTION_DESIRE_NONE
	end
	local sx, sy = EscapeRules.FogChaseSpot(seen.location.x, seen.location.y, chase.vx, chase.vy, seen.time_since_seen)
	local spot = Vector(sx, sy, orbAt.z or 0)
	local orbToSpot = Fu.GetLocationToLocationDistance(orbAt, spot)
	local herToSpot = GetUnitToLocationDistance(bot, spot)
	-- The lure checks at the landing spot: the chase step's numbers (KiteRules, #72), the target counted; enemies out
	-- of sight count by their last-seen spot (the attack mode's follow gate does the same).
	local groupRadius = KiteRules.CHASE_GROUP_RADIUS
	local enemies = math.max(
		1,
		#Fu.GetEnemiesNearLoc(orbAt, groupRadius),
		#(Fu.GetLastSeenEnemiesNearLoc(orbAt, groupRadius) or {})
	)
	-- Allies count only while on this fight (EscapeRules.FogChaseAllyOn, game 344 fix); near= counts every ally there.
	local allies, near = 1, 1
	for _, ally in pairs(Fu.GetAlliesNearLoc(orbAt, KiteRules.CHASE_ALLY_RADIUS)) do
		if ally ~= bot then
			near = near + 1
			local okMode, mode = pcall(function()
				return ally:GetActiveMode()
			end)
			mode = okMode and mode or nil
			local allyOn = EscapeRules.FogChaseAllyOn(
				mode == BOT_MODE_ATTACK,
				X.TakeHeldOn(ally, chase.pid, now),
				mode == BOT_MODE_RETREAT
			)
			if allyOn then
				allies = allies + 1
			end
		end
	end
	-- The fight still on (EscapeRules.FogChaseFight): her held take on him, or him under half HP when last seen.
	local targetHp = chase.seenHp or chase.hp
	local fight = EscapeRules.FogChaseFight(X.TakeHeldOn(bot, chase.pid, now), targetHp)
	local flight = X.OrbFlightTime()
	local escapeShift = bot:HasModifier("modifier_puck_phase_shift") and bot._phaseCastEscape == true
	local ok, why = EscapeRules.FogChaseJaunt({
		sinceSeen = seen.time_since_seen,
		orbToSpot = orbToSpot,
		prevOrbToSpot = chase.last ~= nil and chase.last.orbToSpot or nil,
		herToSpot = herToSpot,
		land = bot:GetAttackRange() * 1.15,
		ending = flight ~= nil and now - chase.at >= flight - 0.25,
		hp = Fu.GetHP(bot),
		fight = fight,
		outnumbered = KiteRules.ChaseOutnumbered(enemies, allies),
		tower = Fu.IsLocHaveTower(700, true, orbAt),
		rooted = bot:IsRooted(),
		escaping = isRetreating == true or escapeShift,
		saveEscape = X.SaveOneEscapeNow(),
	})
	if ok and not castable then
		ok, why = false, "jaunt-down"
	end
	chase.why = why
	local read = {
		why = why,
		sinceSeen = seen.time_since_seen,
		orbToSpot = orbToSpot,
		herToSpot = herToSpot,
		enemies = enemies,
		allies = allies,
		near = near,
		fight = fight,
		targetHp = targetHp,
	}
	chase.last = read
	-- The skip line reports the closest pass, where the gate decided (a "closing" read only waited for it).
	if why ~= "closing" and (chase.best == nil or orbToSpot < chase.best.orbToSpot) then
		chase.best = read
	end
	if not ok then
		return BOT_ACTION_DESIRE_NONE
	end
	chase.jaunted = true
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f puck jaunt why=fog-chase target=%s hpAtOrb=%.2f lastSeen=%.2f orbDist=%d herDist=%d gain=%d enemies=%d allies=%d hp=%.2f fight=%s targetHp=%.2f near=%d",
			now,
			chase.name or "?",
			chase.hp or -1,
			seen.time_since_seen,
			orbToSpot,
			herToSpot,
			herToSpot - orbToSpot,
			enemies,
			allies,
			Fu.GetHP(bot),
			tostring(fight),
			targetHp or -1,
			near
		)
	)
	X.FinishOrbChase("jaunt")
	return BOT_ACTION_DESIRE_HIGH
end
-- [SHy-PUCK] Jaunt to the orb onto a lone target with no tower near it, at most once per 10s.
-- The enemy tower whose reach (push.lua's TowerReach: attack range + both hulls) covers the point, nearest first, and
-- EscapeRules.TeamJauntTowerBlock for it. Returns why (nil: no block), info { name, dist, reach, glyph, creeps, tank }
-- (nil: no enemy tower covers the point).
function X.TeamJauntTower(point)
	local best, bestDist, bestReach = nil, nil, nil
	for _, tower in pairs(bot:GetNearbyTowers(1600, true) or {}) do
		if Fu.IsValidBuilding(tower) then
			local okRange, range = pcall(function()
				return tower:GetAttackRange()
			end)
			range = (okRange and type(range) == "number" and range > 0) and range or 700
			local reach = range + tower:GetBoundingRadius() + bot:GetBoundingRadius()
			local dist = GetUnitToLocationDistance(tower, point)
			if dist <= reach and (bestDist == nil or dist < bestDist) then
				best, bestDist, bestReach = tower, dist, reach
			end
		end
	end
	if best == nil then
		return nil, nil
	end
	local creeps = 0
	for _, creep in pairs(bot:GetNearbyLaneCreeps(1600, false) or {}) do
		if Fu.IsValid(creep) and GetUnitToUnitDistance(creep, best) <= bestReach then
			creeps = creeps + 1
		end
	end
	local attackTarget = best:GetAttackTarget()
	local tank = "-"
	if
		attackTarget ~= nil
		and not attackTarget:IsNull()
		and attackTarget ~= bot
		and attackTarget:GetTeam() == bot:GetTeam()
	then
		tank = (string.gsub(attackTarget:GetUnitName(), "npc_dota_hero_", ""))
	end
	local glyph = best:HasModifier("modifier_fountain_glyph")
	local info = {
		name = (string.gsub(best:GetUnitName(), "npc_dota_", "")),
		dist = bestDist,
		reach = bestReach,
		glyph = glyph,
		creeps = creeps,
		tank = tank,
	}
	return EscapeRules.TeamJauntTowerBlock(bestDist, bestReach, glyph, creeps, tank ~= "-"), info
end
-- [SHy-PUCK] jaunt why=team target= allies= enemies= orbFromHer= tower= towerDist= reach= glyph= creeps= tank=: the
-- team Jaunt (at most once per 2s); jaunt-team-skip why=glyph|untanked with the same fields when an enemy tower held
-- it, why=outnumbered when the enemies within 1200 of the Orb outnumber her allies there (at most once per 3s).
-- tower=- when no enemy tower covers the Orb (or the count held it first). enemies= the enemies within 700 of the
-- Orb, enemies1200= within 1200, seen or last seen (game 344 fix), margin= allies minus enemies1200.
function X.LogTeamJaunt(block, target, orbAt, allies, enemies, info, enemiesWide)
	local key = block == nil and "_teamJauntLogAt" or "_teamJauntSkipLogAt"
	if DotaTime() < (bot[key] or -999) then
		return
	end
	bot[key] = DotaTime() + (block == nil and 2 or 3)
	info = info or {}
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f %s target=%s allies=%d enemies=%d orbFromHer=%.0f tower=%s towerDist=%.0f reach=%.0f glyph=%s creeps=%d tank=%s hp=%.2f enemies1200=%d margin=%d",
			DotaTime(),
			block == nil and "jaunt why=team" or "jaunt-team-skip why=" .. block,
			Fu.IsValidHero(target) and (string.gsub(target:GetUnitName(), "npc_dota_hero_", "")) or "-",
			allies,
			enemies,
			GetUnitToLocationDistance(bot, orbAt),
			tostring(info.name or "-"),
			info.dist or -1,
			info.reach or -1,
			tostring(info.glyph == true),
			info.creeps or 0,
			tostring(info.tank or "-"),
			Fu.GetHP(bot),
			enemiesWide or enemies,
			allies - (enemiesWide or enemies)
		)
	)
end
function X.LogJaunt(reason, target)
	if DotaTime() < (bot._jauntLogAt or -999) then
		return
	end
	bot._jauntLogAt = DotaTime() + 10
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f jaunt why=%s target=%s hp=%.2f",
			DotaTime(),
			reason,
			(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
			Fu.GetHP(target)
		)
	)
end
-- [SHy-PUCK] pick-off Dream Coil on a lone target, at most once per 10s.
function X.LogCoil(reason, target)
	if DotaTime() < (bot._coilLogAt or -999) then
		return
	end
	bot._coilLogAt = DotaTime() + 10
	pcall(
		print,
		string.format(
			"[SHy-PUCK] t=%.0f coil why=%s target=%s hp=%.2f",
			DotaTime(),
			reason,
			(string.gsub(target:GetUnitName(), "npc_dota_hero_", "")),
			Fu.GetHP(target)
		)
	)
end
function X.ConsiderDreamCoil()
	if not dreamCoilAbility:IsFullyCastable() or bot:HasModifier("modifier_puck_phase_shift") then
		return BOT_ACTION_DESIRE_NONE, 0
	end
	local castRange = Fu.GetProperCastRange(false, bot, dreamCoilAbility:GetCastRange())
	local radius = dreamCoilAbility:GetSpecialValueInt("coil_radius")
	local duration = dreamCoilAbility:GetSpecialValueInt("coil_duration")
	if Fu.IsInTeamFight(bot, 1200) then
		local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, 0, 0)
		local enemiesInRadius = Fu.GetEnemiesNearLoc(aoeLocation.targetloc, radius)
		if
			enemiesInRadius ~= nil
			and #enemiesInRadius >= 2
			and not Fu.IsLocationInChrono(aoeLocation.targetloc)
			and not Fu.IsLocationInBlackHole(aoeLocation.targetloc)
		then
			return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
		end
	end
	if isGoingOnSomeone then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE)
		local strongestTarget = Fu.GetStrongestUnit(castRange, bot, true, false, duration)
		if
			Fu.IsValidTarget(strongestTarget)
			and Fu.CanCastOnNonMagicImmune(strongestTarget)
			and not Fu.IsSuspiciousIllusion(strongestTarget)
			and not Fu.IsDisabled(strongestTarget)
			and not Fu.IsLocationInChrono(strongestTarget:GetLocation())
			and not Fu.IsLocationInBlackHole(strongestTarget:GetLocation())
			and not strongestTarget:HasModifier("modifier_abaddon_borrowed_time")
			and not strongestTarget:HasModifier("modifier_dazzle_shallow_grave")
			and not strongestTarget:HasModifier("modifier_necrolyte_reapers_scythe")
			and not strongestTarget:HasModifier("modifier_oracle_false_promise_timer")
		then
			-- enemiesNearTarget was Puck's own allies again (same list as nearbyAllies), so "#enemiesNearTarget == 0" could never hold and this
			-- pick-off coil never fired. Now it is the enemy heroes near the target (the target included):
			-- coil a lone target.
			local enemiesNearTarget = Fu.GetEnemiesNearLoc(strongestTarget:GetLocation(), 1000)
			if nearbyAllies ~= nil and enemiesNearTarget and #nearbyAllies >= #enemiesNearTarget then
				if
					#nearbyAllies == 1
					and #enemiesNearTarget <= 1
					and Fu.GetHP(strongestTarget) > 0.55
					and isAttacking
				then
					X.LogCoil("solo", strongestTarget)
					return BOT_ACTION_DESIRE_HIGH, strongestTarget:GetLocation()
				end
				if
					#nearbyAllies >= 2
					and #enemiesNearTarget <= 1
					and Fu.GetHP(strongestTarget) > 0.2
					and Fu.IsRunning(strongestTarget)
					and not strongestTarget:IsFacingLocation(bot:GetLocation(), 90)
				then
					X.LogCoil("runner", strongestTarget)
					return BOT_ACTION_DESIRE_HIGH, strongestTarget:GetLocation()
				end
			end
		end
	end
	if isRetreating then
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 1000, false, BOT_MODE_NONE)
		local aoeLocation = bot:FindAoELocation(true, true, bot:GetLocation(), castRange, radius, 0, 0)
		local enemiesInRadius = Fu.GetEnemiesNearLoc(aoeLocation.targetloc, radius)
		local allyTowers = bot:GetNearbyTowers(700, false)
		if nearbyAllies ~= nil and enemiesInRadius ~= nil then
			if
				allyTowers ~= nil
				and #allyTowers == 0
				and #enemiesInRadius > #nearbyAllies
				and #enemiesInRadius >= 3
				and #nearbyAllies <= 1
				and GetUnitToLocationDistance(bot, aoeLocation.targetloc) < 700
				and GetUnitToLocationDistance(bot, GetAncient(GetTeam()):GetLocation()) > 3200
			then
				return BOT_ACTION_DESIRE_HIGH, aoeLocation.targetloc
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
local function CanDoPhaseOrb()
	if phaseShiftAbility:IsFullyCastable() and illusoryOrbAbility:IsFullyCastable() then
		local comboManaCost = phaseShiftAbility:GetManaCost() + illusoryOrbAbility:GetManaCost()
		if bot:GetMana() >= comboManaCost then
			return true
		end
	end
	return false
end
function X.ConsiderPhaseOrb()
	if CanDoPhaseOrb() then
		local castRange = Fu.GetProperCastRange(false, bot, illusoryOrbAbility:GetCastRange())
		-- datafeed: Phase Shift duration is 1/1.75/2.5/3.25s; read as a float so the Jaunt delay is not cut short.
		local phaseDuration = phaseShiftAbility:GetSpecialValueFloat("duration")
		local nearbyEnemies = Fu.GetEnemiesNearLoc(bot:GetLocation(), 800)
		local nearbyAllies = Fu.GetNearbyHeroes(bot, 800, false, BOT_MODE_NONE)
		-- Escape combo only when fleeing or hurt: without this Puck orbed away from every even 2v2+
		-- fight (it runs first, before Dream Coil) even while it was the one attacking.
		if
			nearbyEnemies ~= nil
			and #nearbyEnemies >= 2
			and nearbyAllies ~= nil
			and #nearbyEnemies >= #nearbyAllies
			and (isRetreating or Fu.GetHP(bot) < 0.4 and bot:WasRecentlyDamagedByAnyHero(2))
		then
			if X.HoldPhaseForAssassinate("phase-orb") then
				return BOT_ACTION_DESIRE_NONE, 0
			end
			local escapePoint = X.EscapePoint(castRange)
			X.LogEscapeAction("phase-orb", "outnumbered", escapePoint)
			return BOT_ACTION_DESIRE_HIGH, escapePoint, phaseDuration
		end
		if isRetreating then
			local nearbyEnemyHeroes = Fu.GetNearbyHeroes(bot, 1000, true, BOT_MODE_NONE)
			if
				nearbyAllies ~= nil
				and nearbyEnemyHeroes ~= nil
				and Fu.IsValidHero(nearbyEnemyHeroes[1])
				and not Fu.IsSuspiciousIllusion(nearbyEnemyHeroes[1])
			then
				local enemyAllies = Fu.GetNearbyHeroes(nearbyEnemyHeroes[1], 1000, false, BOT_MODE_NONE)
				if enemyAllies ~= nil and #enemyAllies > #nearbyAllies then
					if X.HoldPhaseForAssassinate("phase-orb") then
						return BOT_ACTION_DESIRE_NONE, 0
					end
					local escapePoint = X.EscapePoint(castRange)
					X.LogEscapeAction("phase-orb", "retreat", escapePoint)
					return BOT_ACTION_DESIRE_HIGH, escapePoint, phaseDuration
				end
			end
		end
	end
	return BOT_ACTION_DESIRE_NONE, 0
end
return X
