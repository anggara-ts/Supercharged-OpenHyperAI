-- The TP cut for every bot (#676, moved from Keeper of the Light's X.ConsiderTpAbort, #378 games 240 and 243): a bot
-- channelling a TP that the enemy heroes would kill before it lands (TpCutRules.CutWhy) stops the TP and walks toward
-- our fountain. Called once per think from ItemUsageThink (ability_item_usage_generic.lua), after the last will.
--
-- Why the item think: none of our mode Thinks runs while a bot channels (OhaCastGuard), and Valve's retreat Think
-- leaves a TP alone (retreat_rules.lua, game 064), so only a think that runs during the channel can cut it. The
-- retreat-TP and fight-TP cancels (Usage.WatchRetreatTp / Usage.WatchFightTp) run there too, earlier; while one of
-- them waits for its own result this rule does not order a second stop (tp-cut-skip why=other-cancel). The last will
-- (last_will.lua) breaks a TP on the same test for a save cast and then keeps the frame, so it comes first.
--
-- Cost: a field read and IsChanneling per think. Only while the bot channels: one HasModifier, and during a TP the
-- modifier time, the HP samples the last will already took (bot._lastWillHp) and WasRecentlyDamagedByAnyHero.
--
-- Logs ([SHy-TP], the hero's short name):
--   tp-cut why=ttd ttd= tpLeft= diesEarly= channel= item= hp= drops= heroes= mode=   once per cut
--   tp-cut-skip why=move-costs|other-cancel hold= ttd= tpLeft= hp= drops=            at most every 3s per bot
--   tp-cut-after channel= tp= moved= hp= mode=                                       1.5s after a cut
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/tp_cut_rules")
local LastWillRules = require(GetScriptDirectory() .. "/lib/systems/last_will_rules")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")

local TpCut = {}

local function ShortName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function Log(bot, now, what)
	pcall(print, string.format("[SHy-TP] t=%.0f %s %s", now, ShortName(bot), what))
end

-- The cut's result, 1.5s later: did the TP end and did he walk (moved= a few hundred) or land (thousands)?
local function After(bot, now)
	local cut = bot._tpCut
	if now - cut.at < Rules.AFTER_SECS and now >= cut.at then
		return
	end
	bot._tpCut = nil
	if now >= cut.at and now - cut.at < Rules.AFTER_MAX then
		Log(
			bot,
			now,
			string.format(
				"tp-cut-after channel=%s tp=%s moved=%.0f hp=%.2f mode=%s",
				bot:IsChanneling() and "yes" or "no",
				bot:HasModifier("modifier_teleporting") and "yes" or "no",
				GetUnitToLocationDistance(bot, cut.from),
				Fu.GetHP(bot),
				RoamStats.ModeName(bot:GetActiveMode())
			)
		)
	end
end

-- Returns true when it gave the stop and the move this frame (the caller gives no other order).
function TpCut.Tick(bot)
	if bot == nil or bot:IsNull() then
		return false
	end
	local now = DotaTime()
	if bot._tpCut ~= nil then
		After(bot, now)
		return false
	end
	if not bot:IsChanneling() or not bot:HasModifier("modifier_teleporting") then
		return false
	end
	if bot:IsIllusion() or not bot:IsAlive() then
		return false
	end
	local health = bot:GetHealth()
	-- The TP's own time left: longer than the scroll's 3s when allies TP to the same spot first (abilities_english.txt,
	-- item_tpscroll_Note0). Read as last_will.lua reads it on the bot itself; its tp-break lines show sane values
	-- (tpLeft 1.57-2.40 in 4 lines of the kept match logs). The cut line prints it next to the item's channel time.
	local tpLeft = nil
	local tpIndex = bot:GetModifierByName("modifier_teleporting")
	if tpIndex ~= nil and tpIndex >= 0 then
		tpLeft = bot:GetModifierRemainingDuration(tpIndex)
	end
	local ttd = LastWillRules.SecondsToDie(bot._lastWillHp, now, health)
	-- Under Shallow Grave / False Promise he lives at least as long as the buff, as in last_will.lua's TP break (#375;
	-- game 136 t=1400: Keeper's TP home at 0.11 HP under Shallow Grave).
	if ttd ~= nil then
		ttd = math.max(ttd, Fu.SaveBuffLeft(bot))
	end
	local drops = LastWillRules.Drops(bot._lastWillHp, now, health)
	local why, skipWhy = Rules.CutWhy({
		heroHit = bot:WasRecentlyDamagedByAnyHero(1.0),
		ttd = ttd,
		drops = drops,
		tpLeft = tpLeft,
		-- Rupture or a Minefield Sign on him (hold_still.lua keeps bot._holdStill while one is): a walk costs HP.
		moveCosts = bot._holdStill ~= nil,
		otherCancel = bot._retreatTpCancelAt ~= nil or bot._fightTpCancelAt ~= nil,
	})
	local hp = health / math.max(1, bot:GetMaxHealth())
	if why == nil then
		if skipWhy ~= nil and now >= (bot._tpCutSkipLogAt or -999) then
			bot._tpCutSkipLogAt = now + Rules.SKIP_LOG_SECS
			Log(
				bot,
				now,
				string.format(
					"tp-cut-skip why=%s hold=%s ttd=%.1f tpLeft=%.1f hp=%.2f drops=%d",
					skipWhy,
					bot._holdStill ~= nil and tostring(bot._holdStill.why) or "-",
					ttd,
					tpLeft,
					hp,
					drops
				)
			)
		end
		return false
	end
	bot._tpCut = { at = now, from = bot:GetLocation() }
	-- Game 243: a move order alone did not end Keeper's TP (t=2410 and t=3817: the TP landed, or was still on). The
	-- retreat-TP cancel (Usage.WatchRetreatTp) clears the actions first: 84 of its tp-cancel why=reach lines with over
	-- 0.7s of the TP left read tp-cancel-result stopped=yes 0.5s later (kept match logs, 2026-12-28), where a bare move
	-- (the fight-TP cancel) ended it in 8 of 16.
	bot:Action_ClearActions(true)
	bot:Action_MoveToLocation(Fu.GetTeamFountain())
	-- The outpost mode holds a hero's TP channel (Keeper's hold, mode_outpost_generic.lua) and stays the active mode
	-- until its desire is read again: with its hold flag its Think gives no order meanwhile, so the move stands (the
	-- Alchemist pattern). Only under that mode: Templar Assassin's Meld and the kite read the flag as a hold.
	if bot:GetActiveMode() == (BOT_MODE_OUTPOST or 26) then
		bot._outpostHoldUntil = now + 0.5
	end
	local item, channel = "-", -1
	local active = bot:GetCurrentActiveAbility()
	if active ~= nil and not active:IsNull() then
		item = active:GetName()
		local okChannel, channelTime = pcall(active.GetChannelTime, active)
		if okChannel and type(channelTime) == "number" then
			channel = channelTime
		end
	end
	Log(
		bot,
		now,
		string.format(
			"tp-cut why=%s ttd=%.1f tpLeft=%.1f diesEarly=%.1f channel=%.1f item=%s hp=%.2f drops=%d heroes=%d mode=%s",
			why,
			ttd,
			tpLeft,
			tpLeft - ttd,
			channel,
			item,
			hp,
			drops,
			#(bot:GetNearbyHeroes(Rules.ENEMY_NEAR_RANGE, true, BOT_MODE_NONE) or {}),
			RoamStats.ModeName(bot:GetActiveMode())
		)
	)
	return true
end

return TpCut
