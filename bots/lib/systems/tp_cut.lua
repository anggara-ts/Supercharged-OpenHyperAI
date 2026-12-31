-- A TP the enemy heroes would kill the bot in, for every bot (#676, from Keeper of the Light's X.ConsiderTpAbort, #378
-- games 240 and 243). Rules: bots/lib/systems/tp_cut_rules.lua. Called once per think from ItemUsageThink
-- (ability_item_usage_generic.lua), after the last will. While the bot channels a TP and dies before it lands:
--   1. a ready invisibility that ignores the channel (Glimmer Cape, Shadow Amulet, Shadow Blade, Silver Edge, Shadow
--      Walk, Shukuchi, Skeleton Walk, Ghost Walk, Vendetta) is cast during the TP, unless he is detected;
--   2. otherwise the TP is stopped only for an escape usable now (a Blink, Force Staff / Hurricane Pike, Eul's / Wind
--      Waker on himself, Ghost Scepter, BKB, Manta, or a save spell of his last-will list), cast in the same think;
--   3. otherwise the TP goes on.
-- Maintainer 2026-12-31 (#676): a walk-only cut rarely helps (smoke game of 95ba2b1, t=907: Earthshaker cut a TP at
-- diesEarly=0.2, walked 316 and died 2s later).
--
-- Why the item think: none of our mode Thinks runs while a bot channels (OhaCastGuard), and Valve's retreat Think
-- leaves a TP alone (retreat_rules.lua, game 064), so only a think that runs during the channel can act. The
-- retreat-TP and fight-TP cancels (Usage.WatchRetreatTp / Usage.WatchFightTp) run there too, earlier; while one of
-- them waits for its own result this one stays out. The last will (last_will.lua) breaks a TP for a save cast when the
-- bot dies within 1.5s and then keeps the frame, so it comes first.
--
-- Cost: a field read and IsChanneling per think. Only while the bot channels: one HasModifier, and during a TP the
-- modifier time, the HP samples the last will already took (bot._lastWillHp) and WasRecentlyDamagedByAnyHero. The
-- item slots, the spells and the enemy read only once he dies before the TP lands.
--
-- Logs ([SHy-TP], the hero's short name):
--   tp-save why=invis ability= ttd= tpLeft= hp=                                   once per save
--   tp-save-after channel= tp= invisible= hp= alive=                              0.5s after a save
--   tp-cut why=ttd escape= ttd= tpLeft= diesEarly= channel= item= hp= drops= heroes= mode=   once per cut
--                       (heroes=: enemy heroes within 1600, the last will's read, LastWill.SEARCH)
--   tp-cut-after channel= tp= moved= hp= alive= escape= mode=                     1.5s after a cut
--   tp-cut-skip why=no-escape|move-costs|invisible|other-cancel hold= invis= detected= ttd= tpLeft= hp= drops=
--                                                                                 at most every 3s per bot
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/tp_cut_rules")
local LastWillRules = require(GetScriptDirectory() .. "/lib/systems/last_will_rules")
local EscapeRules = require(GetScriptDirectory() .. "/lib/systems/escape_rules")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")

local TpCut = {}

local function ShortName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function Log(bot, now, what)
	pcall(print, string.format("[SHy-TP] t=%.0f %s %s", now, ShortName(bot), what))
end

local function ModeName(bot)
	return RoamStats.ModeName(bot:GetActiveMode())
end

-- An item in the main inventory (slots 0-5) that can be cast now, or nil.
local function ReadyItem(bot, name)
	local slot = bot:FindItemSlot(name)
	if slot == nil or slot < 0 or slot > 5 then
		return nil
	end
	local item = bot:GetItemInSlot(slot)
	if item ~= nil and not item:IsNull() and item:IsFullyCastable() then
		return item
	end
	return nil
end

-- A hero spell that can be cast now, or nil (the last will's test: trained, in a slot, castable).
local function ReadySpell(bot, name)
	local ability = bot:GetAbilityByName(name)
	if
		ability ~= nil
		and not ability:IsNull()
		and ability:IsTrained()
		and not ability:IsHidden()
		and ability:IsFullyCastable()
	then
		return ability
	end
	return nil
end

-- Step 1: the first ready INVIS entry and its handle, or nil.
local function FindInvis(bot)
	for _, entry in ipairs(Rules.INVIS) do
		local handle
		if entry.item then
			handle = not bot:IsMuted() and ReadyItem(bot, entry.name) or nil
		else
			handle = not bot:IsSilenced() and ReadySpell(bot, entry.name) or nil
		end
		if handle ~= nil then
			return entry, handle
		end
	end
	return nil
end

-- Seen through invisibility: true sight on him (a Sentry, a Gem, a tower: modifier_truesight) or a reveal the other
-- invisibility rules already read (Fu.HasInvisCounterBuff: Dust, Track, Thirst, Amplify Damage, Assassinate, Chrono).
-- Unverified: whether the bot API lists modifier_truesight on the bot itself.
local function Detected(bot)
	return bot:HasModifier("modifier_truesight") or Fu.HasInvisCounterBuff(bot)
end

-- The escape direction (EscapeRules.Direction, away from the enemies, toward our fountain) as a unit vector.
local function EscapeDirection(bot, enemies)
	local here = bot:GetLocation()
	local list = {}
	for _, enemy in ipairs(enemies) do
		local spot = enemy:GetLocation()
		list[#list + 1] = { x = spot.x, y = spot.y }
	end
	local home = Fu.GetTeamFountain()
	return EscapeRules.Direction(here.x, here.y, list, home.x, home.y)
end

-- Step 2: the first usable escape: { entry, handle } or nil. ctx as TpCutRules.EscapeOk.
local function FindEscape(bot, ctx)
	for _, entry in ipairs(Rules.ESCAPE_ITEMS) do
		if Rules.EscapeOk(entry, ctx) then
			local item = ReadyItem(bot, entry.name)
			if item ~= nil then
				return entry, item
			end
		end
	end
	-- The hero's own saves: the last-will list (bots/lib/data/last_will_spells.lua), kind "save" (escapes like
	-- Anti-Mage's Blink, and saves like Shallow Grave or Borrowed Time). The ones in INVIS were step 1.
	local list = require(GetScriptDirectory() .. "/lib/data/last_will_spells")[ShortName(bot)]
	for _, spec in ipairs(list or {}) do
		local invisToo = false
		for _, entry in ipairs(Rules.INVIS) do
			invisToo = invisToo or entry.name == spec.name
		end
		local entry = { name = spec.name, item = false, vs = spec.vs, move = spec.cast == "escape", spec = spec }
		if spec.kind == "save" and not invisToo and Rules.EscapeOk(entry, ctx) then
			local ability = ReadySpell(bot, spec.name)
			if ability ~= nil then
				return entry, ability
			end
		end
	end
	return nil
end

-- The cast of an escape (step 2) or an invisibility (step 1). direction: EscapeDirection.
local function CastEntry(bot, entry, handle, enemies, dx, dy)
	if entry.spec ~= nil then
		require(GetScriptDirectory() .. "/lib/systems/last_will").CastSave(bot, handle, entry.spec, enemies)
	elseif entry.cast == "self" then
		bot:Action_UseAbilityOnEntity(handle, bot)
	elseif entry.cast == "escape" then
		local here = bot:GetLocation()
		local range = math.max(100, (handle:GetCastRange() or 0) - 1)
		bot:Action_UseAbilityOnLocation(handle, Vector(here.x + dx * range, here.y + dy * range, here.z))
	else
		bot:Action_UseAbility(handle)
	end
end

-- The follow-up lines: 0.5s after a save (did the TP go on?), 1.5s after a cut (did the TP end, did he live?).
-- Returns true while one is pending (nothing else is done meanwhile).
local function FollowUp(bot, now)
	local save = bot._tpSave
	if save ~= nil then
		if now >= save.at and now - save.at < Rules.SAVE_AFTER_SECS then
			return true
		end
		bot._tpSave = nil
		if now >= save.at and now - save.at < Rules.AFTER_MAX then
			Log(
				bot,
				now,
				string.format(
					"tp-save-after channel=%s tp=%s invisible=%s hp=%.2f alive=%s ability=%s",
					bot:IsChanneling() and "yes" or "no",
					bot:HasModifier("modifier_teleporting") and "yes" or "no",
					bot:IsInvisible() and "yes" or "no",
					Fu.GetHP(bot),
					bot:IsAlive() and "yes" or "no",
					save.ability
				)
			)
		end
		return false
	end
	local cut = bot._tpCut
	if cut == nil then
		return false
	end
	if now >= cut.at and now - cut.at < Rules.AFTER_SECS then
		return true
	end
	bot._tpCut = nil
	if now >= cut.at and now - cut.at < Rules.AFTER_MAX then
		Log(
			bot,
			now,
			string.format(
				"tp-cut-after channel=%s tp=%s moved=%.0f hp=%.2f alive=%s escape=%s mode=%s",
				bot:IsChanneling() and "yes" or "no",
				bot:HasModifier("modifier_teleporting") and "yes" or "no",
				GetUnitToLocationDistance(bot, cut.from),
				Fu.GetHP(bot),
				bot:IsAlive() and "yes" or "no",
				cut.escape,
				ModeName(bot)
			)
		)
	end
	return true
end

-- Returns true when it gave an order this frame (the caller gives no other order).
function TpCut.Tick(bot)
	if bot == nil or bot:IsNull() then
		return false
	end
	local now = DotaTime()
	if (bot._tpSave ~= nil or bot._tpCut ~= nil) and FollowUp(bot, now) then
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
	-- (tpLeft 1.57-2.40 in 4 lines of the kept match logs).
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
	if
		not Rules.DiesFirst({
			heroHit = bot:WasRecentlyDamagedByAnyHero(1.0),
			ttd = ttd,
			drops = drops,
			tpLeft = tpLeft,
		})
	then
		return false
	end
	local hp = health / math.max(1, bot:GetMaxHealth())
	local LastWill = require(GetScriptDirectory() .. "/lib/systems/last_will")
	local enemies, clickers = LastWill.ReadEnemies(bot)
	local detected = Detected(bot)
	local invisEntry, invisHandle = FindInvis(bot)
	local dx, dy = EscapeDirection(bot, enemies)
	local facing = math.rad(bot:GetFacing() or 0)
	local escapeEntry, escapeHandle = FindEscape(bot, {
		-- The last will's read: an enemy hero right-clicks him, or none is seen while one hits him (an unseen attacker).
		physical = #clickers > 0 or #enemies == 0,
		rooted = bot:IsRooted(),
		muted = bot:IsMuted(),
		silenced = bot:IsSilenced(),
		-- Within 60 degrees of the escape side.
		facingOk = math.cos(facing) * dx + math.sin(facing) * dy >= 0.5,
	})
	local action, skipWhy = Rules.Decide({
		otherCancel = bot._retreatTpCancelAt ~= nil or bot._fightTpCancelAt ~= nil,
		invisible = bot:IsInvisible(),
		detected = detected,
		invis = invisEntry ~= nil and invisEntry.name or nil,
		-- Rupture or a Minefield Sign on him (hold_still.lua keeps bot._holdStill while one is): moving costs HP.
		moveCosts = bot._holdStill ~= nil,
		escape = escapeEntry ~= nil and escapeEntry.name or nil,
	})
	if action == "save" then
		CastEntry(bot, invisEntry, invisHandle, enemies, dx, dy)
		bot._tpSave = { at = now, ability = invisEntry.name }
		Log(
			bot,
			now,
			string.format("tp-save why=invis ability=%s ttd=%.1f tpLeft=%.1f hp=%.2f", invisEntry.name, ttd, tpLeft, hp)
		)
		return true
	end
	if action ~= "cut" then
		if now >= (bot._tpCutSkipLogAt or -999) then
			bot._tpCutSkipLogAt = now + Rules.SKIP_LOG_SECS
			Log(
				bot,
				now,
				string.format(
					"tp-cut-skip why=%s hold=%s invis=%s detected=%s ttd=%.1f tpLeft=%.1f hp=%.2f drops=%d",
					tostring(skipWhy),
					bot._holdStill ~= nil and tostring(bot._holdStill.why) or "-",
					invisEntry ~= nil and invisEntry.name or "-",
					detected and "yes" or "no",
					ttd,
					tpLeft,
					hp,
					drops
				)
			)
		end
		return false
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
	bot._tpCut = { at = now, from = bot:GetLocation(), escape = escapeEntry.name }
	-- Game 243: a move order alone did not end Keeper's TP. The retreat-TP cancel (Usage.WatchRetreatTp) clears the
	-- actions first: 84 of its tp-cancel why=reach lines with over 0.7s of the TP left read tp-cancel-result stopped=yes
	-- 0.5s later (kept match logs, 2026-12-28). The escape is ordered in the same think, right after the stop.
	bot:Action_ClearActions(true)
	CastEntry(bot, escapeEntry, escapeHandle, enemies, dx, dy)
	-- The outpost mode holds a hero's TP channel (Keeper's hold, mode_outpost_generic.lua) and stays the active mode
	-- until its desire is read again: with its hold flag its Think gives no order meanwhile, so the cast stands (the
	-- Alchemist pattern). Only under that mode: Templar Assassin's Meld and the kite read the flag as a hold.
	if bot:GetActiveMode() == (BOT_MODE_OUTPOST or 26) then
		bot._outpostHoldUntil = now + 0.5
	end
	Log(
		bot,
		now,
		string.format(
			"tp-cut why=ttd escape=%s ttd=%.1f tpLeft=%.1f diesEarly=%.1f channel=%.1f item=%s hp=%.2f drops=%d heroes=%d mode=%s",
			escapeEntry.name,
			ttd,
			tpLeft,
			tpLeft - ttd,
			channel,
			item,
			hp,
			drops,
			#enemies,
			ModeName(bot)
		)
	)
	return true
end

return TpCut
