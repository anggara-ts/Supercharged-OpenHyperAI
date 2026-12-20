-- Ward mode. Places observer and sentry wards.
if
	GetBot():IsInvulnerable()
	or not GetBot():IsHero()
	or not string.find(GetBot():GetUnitName(), "hero")
	or GetBot():IsIllusion()
then
	return
end
local WardMode = {}
local bot = GetBot()
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Ward = require(GetScriptDirectory() .. "/lib/systems/ward")
local WardGoal = require(GetScriptDirectory() .. "/lib/systems/ward_goal")
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
local MatchTrace = require(GetScriptDirectory() .. "/lib/systems/match_trace")
local localizationOk, Localization = pcall(require, GetScriptDirectory() .. "/lib/systems/localization")
local ChatRules = require(GetScriptDirectory() .. "/lib/systems/chat_rules")
-- Supports stack camps on the minute (#229): runs inside this mode, see bots/lib/systems/stack.lua.
local Stack = require(GetScriptDirectory() .. "/lib/systems/stack")
if not localizationOk then
	Localization = {
		Get = function()
			return nil
		end,
	}
end
CustomLoader.ThinkLess = CustomLoader.Enable and CustomLoader.ThinkLess or 1
local observerCastRange = 500
local sentryCastRange = 500
local observerWard = nil
local sentryWard = nil
local wardSpot = nil
-- Which pick set wardSpot (objective, observer or sentry), for the goal line.
local wardSpotKind = nil
local wardModeOffUntil = -math.huge
-- Switched off on purpose: the ping when a ward is planted (user request) and per-try plant logging. The ward chat
-- lines need `!debug` instead (ChatRules).
local ANNOUNCE_WARD_PLANT = false
local LOG_PLANT_TRIES = false
local function DispenserSentryCharges(item)
	if item == nil or item.GetSecondaryCharges == nil then
		return 0
	end
	local ok, charges = pcall(function()
		return item:GetSecondaryCharges()
	end)
	if ok and type(charges) == "number" then
		return charges
	end
	return 0
end
local function DispenserHasObservers(item)
	return item ~= nil and (item:GetCurrentCharges() or 0) > 0
end
-- Observers and sentries the bot holds (dispenser: current = observers, secondary = sentries).
local function WardCharges()
	local obs, sen = 0, 0
	for slot = 0, 8 do
		local item = bot:GetItemInSlot(slot)
		if item ~= nil then
			local itemName = item:GetName()
			if itemName == "item_ward_observer" then
				obs = obs + (item:GetCurrentCharges() or 0)
			elseif itemName == "item_ward_sentry" then
				sen = sen + (item:GetCurrentCharges() or 0)
			elseif itemName == "item_ward_dispenser" then
				obs = obs + (item:GetCurrentCharges() or 0)
				sen = sen + DispenserSentryCharges(item)
			end
		end
	end
	return obs, sen
end
-- Defined below AnnounceWard: the result of a dispenser cast the ward think no longer watches (#15).
local CheckDispenserTry
-- Plant from a Ward Dispenser. Which toggle state means observer is not documented, and the old
-- code toggled whenever the state read false and returned, so the next think could toggle it
-- back: game 014 Lina and game 016 Techies stood on the bottom-rune spot holding a dispenser and
-- never planted. Now: cast, then watch the charges (observers are the current charges, sentries
-- the secondary). The wanted count went down: done. The other one went down: wrong mode, toggle
-- once for next time. Nothing changed for 1s: toggle once and cast again. Returns true when it
-- issued an order or is waiting on one.
-- Game 031, 0:31: Earthshaker at a top ward spot with a dispenser holding 1 observer kept
-- switching it and never planted; nothing in the log. Each dispenser order is logged.
-- " <label>" for a spot that has one (bots/lib/systems/ward.lua, the game 063 pings), else "".
local function SpotLabel(spot)
	return spot ~= nil and spot.label ~= nil and (" " .. spot.label) or ""
end
local function DispLog(step, item, loc, wantObs, obs, sen)
	local okT, tog = pcall(function()
		return item:GetToggleState()
	end)
	pcall(
		print,
		string.format(
			"[SHy-WARD] t=%.1f %s dispenser %s want=%s obs=%d sen=%d toggle=%s dist=%.0f at=%.0f,%.0f%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			step,
			wantObs and "obs" or "sentry",
			obs,
			sen,
			okT and tostring(tog) or "?",
			GetUnitToLocationDistance(bot, loc),
			loc.x,
			loc.y,
			SpotLabel(wardSpot)
		)
	)
end
local function DispenserPlant(item, loc, wantObs)
	local now = DotaTime()
	local obs = item:GetCurrentCharges() or 0
	local sen = DispenserSentryCharges(item)
	local pendingTry = bot._dispTry
	if pendingTry ~= nil and (pendingTry.loc ~= loc or pendingTry.wantObs ~= wantObs or now - pendingTry.at > 4) then
		-- A new spot or a stale try: the old cast may have planted (game 068: the next spot is picked once the ward
		-- is down, and the planted line was lost). Log it before the new cast.
		CheckDispenserTry(pendingTry.loc ~= loc and "new-cast" or "stale")
		pendingTry = nil
	end
	if pendingTry == nil then
		-- Game 032: all 3 observer plants went in with GetToggleState() true and the first charge count
		-- (observers) dropping, so true = observer active. Switch first when the state is the other one,
		-- then cast 0.4s later; the old cast / watch / switch flow stays as the fallback.
		local okT, tog = pcall(function()
			return item:GetToggleState()
		end)
		local allObs, allSen = WardCharges()
		if okT and type(tog) == "boolean" and tog ~= wantObs then
			bot._dispTry = {
				at = now,
				loc = loc,
				wantObs = wantObs,
				obs = obs,
				sen = sen,
				toggled = true,
				recast = true,
				castAt = now + 0.4,
				spot = wardSpot,
				allObs = allObs,
				allSen = allSen,
			}
			DispLog("pre-toggle", item, loc, wantObs, obs, sen)
			bot:Action_UseAbilityOnEntity(item, bot)
			return true
		end
		bot._dispTry = {
			at = now,
			loc = loc,
			wantObs = wantObs,
			obs = obs,
			sen = sen,
			toggled = false,
			castAt = now,
			spot = wardSpot,
			allObs = allObs,
			allSen = allSen,
		}
		DispLog("cast", item, loc, wantObs, obs, sen)
		bot:Action_UseAbilityOnLocation(item, loc)
		return true
	end
	local gotWanted = wantObs and obs < pendingTry.obs or not wantObs and sen < pendingTry.sen
	local gotOther = wantObs and sen < pendingTry.sen or not wantObs and obs < pendingTry.obs
	if gotWanted then
		DispLog("planted", item, loc, wantObs, obs, sen)
		bot._dispTry = nil
		return false
	end
	if gotOther then
		-- Planted the other kind: switch the dispenser for the next one.
		bot._dispTry = nil
		bot:Action_UseAbilityOnEntity(item, bot)
		pcall(
			print,
			string.format("[SHy-WARD] t=%.0f dispenser wrong-mode want=%s toggled", now, wantObs and "obs" or "sentry")
		)
		return true
	end
	if now - pendingTry.castAt >= 1 and not pendingTry.toggled then
		pendingTry.toggled = true
		pendingTry.recast = true
		pendingTry.castAt = now + 0.5
		DispLog("toggle", item, loc, wantObs, obs, sen)
		bot:Action_UseAbilityOnEntity(item, bot)
		return true
	end
	if pendingTry.recast and now >= pendingTry.castAt then
		pendingTry.recast = false
		pendingTry.castAt = now
		DispLog("recast", item, loc, wantObs, obs, sen)
		bot:Action_UseAbilityOnLocation(item, loc)
	end
	return true
end
-- Console copy at game end only keeps the tail, and the signout fills most of it.
-- Remember plants during the match and print them once POST_GAME starts.
local planted = {}
local dumped = false
local function PickChat(key, fallback)
	local msg = Localization.Get(key)
	if type(msg) == "table" and #msg > 0 then
		return msg[RandomInt(1, #msg)]
	end
	if type(msg) == "string" then
		return msg
	end
	return fallback
end
-- Each ward placed, once (#15, game 087 item 7): a plain Observer or Sentry Ward printed no line with its spot's
-- label (Zuus's t=25 observer on mid-dire-2 showed only in the end-of-game dump), so a label that took one looked
-- unused. A plain ward is placed on the order, a dispenser ward once its charge went down. `cliff-early`: the spot is
-- our own eye cliff while all our T1s stand (Ward.OwnCliffTooEarly); no pick should lead there.
local function RememberWard(kind, spot, at)
	spot = spot or wardSpot
	if spot == nil or spot.location == nil then
		return
	end
	local x = math.floor(spot.location.x)
	local y = math.floor(spot.location.y)
	local now = DotaTime()
	local last = planted[#planted]
	if last and last.kind == kind and last.x == x and last.y == y and now - last.t < 20 then
		return
	end
	planted[#planted + 1] = { t = now, kind = kind, role = spot.role or "spot", x = x, y = y, label = spot.label }
	if #planted > 40 then
		table.remove(planted, 1)
	end
	local loc = at or spot.location
	local name = (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
	pcall(
		print,
		string.format(
			"[SHy-WARD] t=%.0f %s placed kind=%s role=%s at=%.0f,%.0f spot=%s",
			now,
			name,
			kind,
			tostring(spot.role or "spot"),
			loc.x,
			loc.y,
			tostring(spot.label or "-")
		)
	)
	if Ward.OwnCliffTooEarly(spot) then
		pcall(
			print,
			string.format(
				"[SHy-WARD] t=%.0f %s cliff-early kind=%s spot=%s at=%.0f,%.0f",
				now,
				name,
				kind,
				tostring(spot.label or "-"),
				loc.x,
				loc.y
			)
		)
	end
end
-- Each bot's ward list, once, near the end of the game. Bot scripts stop when the game enters POST_GAME (game 050:
-- the last script line came 1s before it), so a post-game dump never ran: dump when an Ancient is under 15% HP
-- (or post-game, should scripts ever run there). Bots that placed no ward print nothing.
local function DumpWards()
	if dumped or #planted == 0 then
		return
	end
	local nearEnd = GetGameState() == GAME_STATE_POST_GAME
	if not nearEnd then
		for _, ancientTeam in ipairs({ TEAM_RADIANT, TEAM_DIRE }) do
			local ancient = GetAncient(ancientTeam)
			if
				ancient ~= nil
				and not ancient:IsNull()
				and ancient:GetHealth() > 0
				and ancient:GetHealth() / math.max(1, ancient:GetMaxHealth()) < 0.15
			then
				nearEnd = true
			end
		end
	end
	if not nearEnd then
		return
	end
	dumped = true
	local name = string.gsub(bot:GetUnitName() or "bot", "npc_dota_hero_", "")
	print(string.format("[SHy-WARD] %s n=%d", name, #planted))
	for idx = 1, #planted do
		local entry = planted[idx]
		print(
			string.format(
				"[SHy-WARD] %s %s t=%.0f role=%s %d,%d%s",
				name,
				entry.kind,
				entry.t,
				entry.role,
				entry.x,
				entry.y,
				entry.label ~= nil and (" " .. entry.label) or ""
			)
		)
	end
end
-- A lane observer down (#15, game 080): where it went and how far it stands from our nearest living tower.
-- `ownTower` = that distance, `need` = that tower's range + observer vision 1600 (Ward.OwnTowerGap), `margin` = the
-- smallest distance minus need over all our towers (>= 0: the ward's vision starts where every tower's area ends).
-- at = the point the ward was cast on (a plant retry or PlantShort can put it off the spot). Once per ward: the
-- dispenser path can announce the same plant twice.
local function LaneObsLog(spot, at)
	if spot == nil or spot.role ~= "lane" then
		return
	end
	local loc = at or spot.location
	if loc == nil then
		return
	end
	local last = bot._laneObsLog
	if last ~= nil and last.spot == spot and DotaTime() - last.t < 20 then
		return
	end
	bot._laneObsLog = { spot = spot, t = DotaTime() }
	local towers = Ward.OwnTowerList()
	local nearest, margin = Ward.OwnTowerClearance(loc.x, loc.y, towers)
	local need = 0
	for _, tower in ipairs(towers) do
		local dist = math.sqrt((tower.x - loc.x) ^ 2 + (tower.y - loc.y) ^ 2)
		if nearest ~= nil and dist <= nearest then
			need = Ward.OwnTowerGap(tower.range)
		end
	end
	pcall(
		print,
		string.format(
			"[SHy-WARD] t=%.0f %s lane-obs planted lane=%s at=%.0f,%.0f ownTower=%.0f need=%.0f margin=%.0f",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			tostring(spot.lane or "?"),
			loc.x,
			loc.y,
			nearest or 99999,
			need,
			margin or 99999
		)
	)
end
local function AnnounceWard(kind, spot, at)
	spot = spot or wardSpot
	RememberWard(kind, spot, at)
	if kind == "observer" then
		LaneObsLog(spot, at)
	end
	local role = spot and spot.role or nil
	local wardLoc = spot and spot.location or nil
	MatchTrace.Item(
		bot,
		kind == "sentry" and "item_ward_sentry" or "item_ward_observer",
		"plant",
		string.format(
			"role=%s xy=%s",
			tostring(role or "?"),
			wardLoc and string.format("%d,%d", math.floor(wardLoc.x), math.floor(wardLoc.y)) or "?"
		)
	)
	Fu.Utils.GameStates = Fu.Utils.GameStates or {}
	-- No ping on a plant any more: warding is proven to work (user request).
	-- Bot API has no "Enemy Ward Here" wheel ping — danger ping (X) is the closest mark.
	if ANNOUNCE_WARD_PLANT and kind == "sentry" and wardLoc ~= nil then
		if DotaTime() - (Fu.Utils.GameStates.wardPingTime or -100) >= 8 then
			Fu.Utils.GameStates.wardPingTime = DotaTime()
			bot:ActionImmediate_Ping(wardLoc.x, wardLoc.y, false)
		end
	end
	if DotaTime() - (Fu.Utils.GameStates.wardChatTime or -100) < 12 then
		return
	end
	Fu.Utils.GameStates.wardChatTime = DotaTime()
	local key = kind == "sentry" and "say_ward_sentry" or "say_ward_observer"
	if role == "defend" then
		key = kind == "sentry" and "say_ward_sentry_defend" or "say_ward_observer_defend"
	elseif role == "offense" then
		key = kind == "sentry" and "say_ward_sentry_offense" or "say_ward_observer_offense"
	end
	local text = PickChat(key, kind == "sentry" and "Planting sentry." or "Planting observer.")
	ChatRules.SayDecision(bot, text, key) -- only with `!debug` ("placing ward also goes to !debug", maintainer 2026-11-23)
	if Fu.Utils.DebugMode or Fu.Utils.GameStates.verboseChat then
		local extra = string.format(
			"[debug] ward %s role=%s at (%.0f, %.0f)",
			kind,
			tostring(role or "n/a"),
			wardLoc and wardLoc.x or 0,
			wardLoc and wardLoc.y or 0
		)
		bot:ActionImmediate_Chat(extra, false)
	end
end
-- The result of a dispenser cast (#15). DispenserPlant saw the charge drop only when the ward think ran again at the
-- same spot. Game 068: 3 of 48 dispenser casts printed `dispenser planted`, while the courier tracker showed the
-- charge going down after most of them (`[SHy-COURIER] dispenser obs=2->1`): once the ward is down the next think
-- picks another spot (the planted one leaves the list), or another mode takes over, and the try was dropped
-- unlogged; RememberWard missed those wards too. Checked here on every GetDesire while the bot is out of the ward
-- mode or the ward mode moved on to the next spot, and by DispenserPlant before it starts a new try. Counts all
-- wards held (WardCharges), in case the dispenser turns into a plain ward item when one kind runs out. A ward went
-- down since the cast: planted (via= where it was seen), remembered, the spot marked. Charges that went up (a
-- courier delivery) raise the baseline. A try with no drop for 6s is dropped.
CheckDispenserTry = function(via)
	local try = bot._dispTry
	if try == nil or try.allObs == nil then
		return
	end
	local now = DotaTime()
	local obs, sen = WardCharges()
	local obsDown, senDown = obs < try.allObs, sen < try.allSen
	if obsDown or senDown then
		bot._dispTry = nil
		local kind = obsDown and "observer" or "sentry"
		local spot = try.spot
		if spot ~= nil then
			if obsDown then
				spot.plant_time_obs = now
			else
				spot.plant_time_sentry = now
			end
		end
		pcall(
			print,
			string.format(
				"[SHy-WARD] t=%.1f %s dispenser planted want=%s got=%s obs=%d sen=%d via=%s after=%.1f at=%.0f,%.0f%s",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				try.wantObs and "obs" or "sentry",
				obsDown and "obs" or "sentry",
				obs,
				sen,
				tostring(via),
				now - try.at,
				try.loc.x,
				try.loc.y,
				SpotLabel(spot)
			)
		)
		AnnounceWard(kind, spot, try.loc)
		return
	end
	try.allObs, try.allSen = math.max(try.allObs, obs), math.max(try.allSen, sen)
	if now - try.at > 6 then
		bot._dispTry = nil
	end
end
-- Plant retry (#15). The maintainer's pinged eye-cliff spots (Radiant top, Dire bottom) took no ward: the bot stood in
-- range with a Ward Dispenser and the order did nothing for 5s (`give-up why=in-range-no-plant`, games 018-062:
-- 36 and 39 times). Before giving up, the cast goes to points around the ping, 8 directions at 50 and then at 100,
-- RETRY_STEP seconds each (the dispenser's cast, and its toggle-and-recast after 1s, fit in it). A point where the
-- charges went down is kept as the spot's plant point for the rest of the game. A spot where no point worked is
-- given up at once the next time. Only the dispenser path gets here: a plain ward or sentry marks its spot on the
-- order, so the bot moves on before 5s. `[SHy-WARD] plant-retry spot= tried= at= ok=`.
local RETRY_STEP = 1.5
-- Where to cast for a spot: the retry point being tried, else the point that worked, else the spot.
local function PlantLoc(spot)
	return spot._retryLoc or spot.plantAt or spot.location
end
local function EndPlantRetry(retry, ok)
	local spot = retry.spot
	spot._retryLoc = nil
	if ok then
		spot.plantAt = retry.loc
	else
		spot._retryFailed = retry.loc == nil or retry.idx > #retry.points
		spot.plantAt = nil
	end
	bot._plantRetry = nil
	local center = spot.ping or spot.location
	pcall(
		print,
		string.format(
			"[SHy-WARD] t=%.0f %s plant-retry spot=%.0f,%.0f tried=%d at=%s ok=%s%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			center.x,
			center.y,
			math.min(retry.idx, #retry.points),
			ok and string.format("%.0f,%.0f", retry.loc.x, retry.loc.y) or "-",
			tostring(ok),
			SpotLabel(spot)
		)
	)
end
-- A ward went down since the retry started: that point worked. A retry that stopped being driven (another mode, the
-- bot died) for 3s ends without a result.
local function CheckPlantRetry()
	local retry = bot._plantRetry
	if retry == nil then
		return
	end
	local obs, sen = WardCharges()
	if obs < retry.obs or sen < retry.sen then
		if obs < retry.obs then
			retry.spot.plant_time_obs = DotaTime()
		else
			retry.spot.plant_time_sentry = DotaTime()
		end
		bot._wardAtSpotSince = nil
		EndPlantRetry(retry, retry.loc ~= nil)
		return
	end
	-- A courier delivery adds charges: count from there.
	retry.obs, retry.sen = math.max(retry.obs, obs), math.max(retry.sen, sen)
	if DotaTime() - retry.lastStep > 3 then
		EndPlantRetry(retry, false)
	end
end
function GetDesire()
	DumpWards()
	CheckPlantRetry()
	-- Out of the ward mode, or once the ward mode moved on to another spot, nobody else watches a dispenser cast
	-- (DispenserPlant does only at the spot it cast on).
	if bot._dispTry ~= nil and (bot:GetActiveMode() ~= BOT_MODE_WARD or bot._dispTry.spot ~= wardSpot) then
		CheckDispenserTry(bot:GetActiveMode() ~= BOT_MODE_WARD and "mode-left" or "next-spot")
	end
	if ShouldSkipBotThink(GetBot()) then
		return 0
	end
	if Fu.GetPosition(bot) <= 3 then
		return false
	end
	-- Finish a lotus trip first (#32). Game 038, 44:30: Rubick walked to the pool to take the lotus, the ward
	-- mode took over at the pool, he planted and walked off with the lotus still there. The rune mode keeps
	-- bot._mapObjKind / _mapObjLoc set while the trip lasts.
	if
		bot._mapObjKind == "lotus"
		and bot._mapObjLoc ~= nil
		and GetUnitToLocationDistance(bot, bot._mapObjLoc) <= 600
	then
		if DotaTime() >= (bot._wardLotusLogAt or -999) then
			bot._wardLotusLogAt = DotaTime() + 10
			pcall(
				print,
				string.format(
					"[SHy-WARD] t=%.0f %s wait why=lotus-trip dist=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					GetUnitToLocationDistance(bot, bot._mapObjLoc)
				)
			)
		end
		return BOT_MODE_DESIRE_NONE
	end
	-- Right after a stack aborted for the lane core (#229, game 103: Zeus warded 3685 away instead): back to the lane.
	if Stack.AbortHold(bot) then
		return BOT_MODE_DESIRE_NONE
	end
	-- A running stack (#229) keeps the mode; otherwise a stack may start when there is no ward to plant.
	if Stack.IsActive(bot) then
		return Stack.Desire(bot, false)
	end
	local desire = GetDesireHelper()
	local stackDesire = Stack.Desire(bot, desire > 0)
	if stackDesire > 0 then
		return stackDesire
	end
	return RemapValClamped(Fu.GetHP(bot) * desire, 0, 1, BOT_MODE_DESIRE_NONE, desire)
end
function GetDesireHelper()
	if not WardMode.IsSuitableToWard() or WardMode.YieldInEnemyTower() then
		return BOT_MODE_DESIRE_NONE
	end
	-- One early ward (user call). Game 030, -0:17: right after Techies planted the Dire mid ward,
	-- ward mode started a second early trip across the top river and he ended up fighting at the
	-- top rune. No more ward trips until 0:20.
	if bot._earlyWardPlantedAt ~= nil and DotaTime() < 20 then
		return BOT_MODE_DESIRE_NONE
	end
	if Fu.Utils.IsTeamPushingSecondTierOrHighGround(bot) then
		return BOT_MODE_DESIRE_NONE
	end
	local enemiesNearAncient = Fu.Utils.CountEnemyHeroesNear(GetAncient(GetTeam()):GetLocation(), 3200)
	if enemiesNearAncient >= 1 then
		return BOT_MODE_DESIRE_NONE
	end
	local isHighGroundThreatened = Fu.Utils.CountEnemyHeroesOnHighGround(GetTeam()) >= 2
	observerWard = nil
	sentryWard = nil
	local observerInInventory = false
	local sentryInInventory = false
	-- Main inventory first, then backpack (human-gifted wards often land in bag).
	for slot = 0, 8 do
		local item = bot:GetItemInSlot(slot)
		if item then
			local itemName = item:GetName()
			-- A dispenser with only sentries is not an observer. Toggling it
			-- toward observer mode puts the sentry on cooldown.
			local dispenserObs = itemName == "item_ward_dispenser" and DispenserHasObservers(item)
			local dispenserSen = itemName == "item_ward_dispenser" and DispenserSentryCharges(item) > 0
			if not observerInInventory and (itemName == "item_ward_observer" or dispenserObs) then
				observerWard = item
				observerInInventory = slot <= 5
			end
			if not sentryInInventory and (itemName == "item_ward_sentry" or dispenserSen) then
				sentryWard = item
				sentryInInventory = slot <= 5
			end
		end
	end
	-- Enter ward mode even if wards are still in backpack so purchase can promote them.
	-- Before the horn the observer is pos 5's (user call).
	if observerWard ~= nil and DotaTime() < 0 and Fu.GetPosition(bot) ~= 5 then
		observerWard = nil
	end
	-- Objective ward first (bots/lib/systems/ward.lua GetObjectiveWardSpot): a teammate heading for
	-- Roshan or the enemy outpost gets the enemy-side spot next to it warded before he arrives.
	if
		observerWard ~= nil
		and (observerInInventory and Fu.CanCastAbility(observerWard) or not observerInInventory)
		and DotaTime() > 0
		and DotaTime() > wardModeOffUntil + 1.0
	then
		local obj, kind = Ward.GetObjectiveWardSpot(bot)
		-- The walk limit as the other picks, with the held-goal margin for the objective spot already walked (#15, game
		-- 215: Techies `objective-ward for=enemy-outpost dist=11144` at 10:57, Wisp 10497 and 12453 away).
		if obj and (WardMode.ObjectiveTooFar(obj, kind) or WardMode.TetherMiss(obj)) then
			obj = nil
		end
		if obj and (not WardMode.IsEnemyCloserToWardLocation(obj.location) or Fu.IsRealInvisible(bot)) then
			wardSpot = obj
			wardSpotKind = "objective"
			-- No stale miss from an earlier desire on this goal's line.
			bot._wardKindMiss = nil
			if DotaTime() >= (bot._objWardLogAt or -999) + 20 then
				bot._objWardLogAt = DotaTime()
				pcall(
					print,
					string.format(
						"[SHy-WARD] t=%.0f %s objective-ward for=%s spot=%d,%d dist=%d",
						DotaTime(),
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						tostring(kind),
						math.floor(obj.location.x),
						math.floor(obj.location.y),
						math.floor(GetUnitToLocationDistance(bot, obj.location))
					)
				)
			end
			return BOT_MODE_DESIRE_VERYHIGH
		end
	end
	-- The kind the bot walks keeps going first (lib/systems/ward_goal.lua KindOrder, game 128 t=723-730): the other
	-- kind's branch only gets the goal when this one has no spot, or its spot fails a check below.
	local firstKind, secondKind = WardGoal.KindOrder(bot._wardKindGoal, DotaTime())
	bot._wardKindMiss = nil
	-- The goal before this desire: put back when neither kind takes a spot (#15, game 213, 30:32: Warlock's observer
	-- missed for the walk limit and the sentry branch left its rejected pick, 6103 away, as the spot; the ward Think
	-- still ran and walked it as `goal ... kind=sentry dist=6103`, and that kind went first in the next desire).
	local spotBefore, kindBefore, switchBefore = wardSpot, wardSpotKind, bot._wardSwitch
	local walkMiss = false
	for _, tryKind in ipairs({ firstKind, secondKind }) do
		local desire = nil
		if tryKind == "observer" then
			desire = WardMode.ObserverDesire(observerInInventory, isHighGroundThreatened)
		else
			desire = WardMode.SentryDesire(sentryInInventory, isHighGroundThreatened)
		end
		if desire ~= nil then
			return desire
		end
		-- Why the first kind tried gave nothing (the goal line's `miss=`).
		bot._wardKindMiss = bot._wardKindMiss or (tryKind .. ":" .. tostring(WardMode.lastMiss or "?"))
		walkMiss = walkMiss or WardMode.lastMiss == "walk-limit"
	end
	wardSpot, wardSpotKind, bot._wardSwitch = spotBefore, kindBefore, switchBefore
	if walkMiss then
		WardMode.LogNoGoal(bot._wardKindMiss, secondKind .. ":" .. tostring(WardMode.lastMiss or "?"))
	end
	return BOT_MODE_DESIRE_NONE
end
-- Past the walk limit for the objective ward (#15, game 215): Ward.WalkLimit, plus WardGoal.WALK_HOLD_MARGIN when the
-- bot already walks this objective spot. [SHy-WARD] objective-skip why=walk-limit, at most every 20 s per bot.
function WardMode.ObjectiveTooFar(obj, kind)
	if DotaTime() <= 0 or obj.location == nil then
		return false
	end
	local dist = GetUnitToLocationDistance(bot, obj.location)
	local held = wardSpotKind == "objective"
		and wardSpot ~= nil
		and wardSpot.location ~= nil
		and Fu.GetDistance(wardSpot.location, obj.location) <= Ward.SAME_GOAL_DIST
	local limit = WardGoal.WalkLimitFor(Ward.WalkLimit(obj), held)
	if dist <= limit then
		return false
	end
	if DotaTime() >= (bot._objWardSkipLogAt or -999) + 20 then
		bot._objWardSkipLogAt = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-WARD] t=%.0f %s objective-skip why=walk-limit for=%s spot=%d,%d dist=%d limit=%d",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				tostring(kind),
				math.floor(obj.location.x),
				math.floor(obj.location.y),
				math.floor(dist),
				math.floor(limit)
			)
		)
	end
	return true
end
-- [SHy-WARD] no-goal: neither kind has a spot it can walk to and one missed for the walk limit (first= / second=: each
-- kind and why) and the goal is left as it was (kept=). At most every 10 s per bot.
function WardMode.LogNoGoal(firstMiss, secondMiss)
	local now = DotaTime()
	if now < (bot._wardNoGoalLogAt or -999) + 10 then
		return
	end
	bot._wardNoGoalLogAt = now
	pcall(
		print,
		string.format(
			"[SHy-WARD] t=%.0f %s no-goal first=%s second=%s kept=%s",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			tostring(firstMiss or "-"),
			tostring(secondMiss or "-"),
			wardSpot ~= nil and wardSpot.location ~= nil and WardGoal.SpotKey(wardSpot) or "-"
		)
	)
end
-- The observer branch of the ward desire: ABSOLUTE before the horn, VERYHIGH, or nil with WardMode.lastMiss saying why.
function WardMode.ObserverDesire(observerInInventory, isHighGroundThreatened)
	WardMode.lastMiss = "no-ward"
	if observerWard ~= nil and (observerInInventory and Fu.CanCastAbility(observerWard) or not observerInInventory) then
		local observerSpots = WardMode.DropTowerPathSpots(
			WardMode.DropPreHornSpots(Ward.GetAvailabeObserverWardSpots(bot), "observer"),
			"observer"
		)
		wardSpot = WardMode.StickySpot("observer", observerSpots, Ward.GetClosestObserverWardSpot(bot, observerSpots))
		wardSpotKind = "observer"
		WardMode.lastMiss = WardMode.SpotMiss(wardSpot, isHighGroundThreatened)
		if WardMode.lastMiss ~= nil then
			WardMode.DropHold("observer", WardMode.lastMiss)
		end
		if WardMode.lastMiss == nil then
			if DotaTime() < 0 and DotaTime() > (Fu.IsModeTurbo() and -45 or -60) then
				return BOT_MODE_DESIRE_ABSOLUTE
			elseif DotaTime() > wardModeOffUntil + 1.0 then
				return BOT_MODE_DESIRE_VERYHIGH
			end
			WardMode.lastMiss = "off"
		end
	end
	return nil
end
-- The sentry branch of the ward desire: VERYHIGH, or nil with WardMode.lastMiss saying why.
function WardMode.SentryDesire(sentryInInventory, isHighGroundThreatened)
	WardMode.lastMiss = "no-ward"
	if sentryWard ~= nil and (sentryInInventory and Fu.CanCastAbility(sentryWard) or not sentryInInventory) then
		local sentrySpots = WardMode.DropTowerPathSpots(
			WardMode.DropPreHornSpots(Ward.GetPossibleSentryWardSpots(bot), "sentry"),
			"sentry"
		)
		wardSpot = WardMode.StickySpot("sentry", sentrySpots, Ward.GetClosestSentryWardSpot(bot, sentrySpots))
		wardSpotKind = "sentry"
		WardMode.lastMiss = WardMode.SpotMiss(wardSpot, isHighGroundThreatened)
		if WardMode.lastMiss ~= nil then
			WardMode.DropHold("sentry", WardMode.lastMiss)
		end
		if WardMode.lastMiss == nil then
			if DotaTime() > wardModeOffUntil + 1.0 then
				return BOT_MODE_DESIRE_VERYHIGH
			end
			WardMode.lastMiss = "off"
		end
	end
	return nil
end
-- Why a picked spot can't be walked to now (nil: it can): no spot, an enemy closer to it, high ground threatened and
-- the spot not defensive, or beyond the walk limit.
function WardMode.SpotMiss(spot, isHighGroundThreatened)
	if spot == nil then
		return "no-spot"
	end
	if WardMode.IsEnemyCloserToWardLocation(spot.location) and not Fu.IsRealInvisible(bot) then
		return "enemy-closer"
	end
	if isHighGroundThreatened and not WardMode.IsWardSpotDefensiveOrNearby(spot.location) then
		return "high-ground"
	end
	if WardMode.TetherMiss(spot) then
		return "tether"
	end
	if DotaTime() > 0 then
		local dist = GetUnitToLocationDistance(bot, spot.location)
		local limit = Ward.WalkLimit(spot)
		-- A held goal gets WardGoal.WALK_HOLD_MARGIN more (#15, game 213); StickySpot set holdKept for this spot.
		local held = WardMode.holdKept == true and WardMode.holdSpot == spot
		if dist > WardGoal.WalkLimitFor(limit, held) then
			return "walk-limit"
		end
		if dist > limit and DotaTime() >= (bot._wardMarginLogAt or -999) + 10 then
			bot._wardMarginLogAt = DotaTime()
			pcall(
				print,
				string.format(
					"[SHy-WARD] t=%.0f %s walk-margin kept spot=%s dist=%d limit=%d",
					DotaTime(),
					(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
					WardGoal.SpotKey(spot),
					math.floor(dist),
					math.floor(limit)
				)
			)
		end
	end
	return nil
end
-- Give up a ward spot that is not working: standing in range of it for 5s without planting, or
-- nothing to do with it for 3s (ward not castable). Game 014: Dire Lina stood 73 from her spot
-- (123,-1118) from 0:02 to 0:48. The spot is marked planted (skipped for 6 min) and ward mode
-- stays off for 15s.
-- Plant debugging. WardCharges: observers and sentries the bot holds (dispenser: current =
-- observers, secondary = sentries). LogPlantTry: each cast order at a spot (every 1s at most)
-- with distance, whether the spot and the bot's spot are walkable, and the charges.
-- WatchPlant: when the charges go down after a try, [SHy-WARD] planted ... (the try worked).
-- Plant tries are no longer printed (ward planting works); kept as a no-op for the call sites.
local function LogPlantTry(kind, item, loc)
	if not LOG_PLANT_TRIES then
		return
	end
	local now = DotaTime()
	local obs, sen = WardCharges()
	bot._wardTry = { at = now, kind = kind, loc = loc, obs = obs, sen = sen }
	if now < (bot._wardTryLogAt or -999) then
		return
	end
	bot._wardTryLogAt = now + 1
	local myLocation = bot:GetLocation()
	pcall(
		print,
		string.format(
			"[SHy-WARD] t=%.0f %s plant-try %s item=%s spot=%.0f,%.0f dist=%d spotPassable=%s me=%.0f,%.0f obs=%d sen=%d",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			kind,
			item ~= nil and item:GetName() or "?",
			loc.x,
			loc.y,
			GetUnitToLocationDistance(bot, loc),
			tostring(IsLocationPassable(loc)),
			myLocation.x,
			myLocation.y,
			obs,
			sen
		)
	)
end
local function WatchPlant()
	local pendingTry = bot._wardTry
	if pendingTry == nil then
		return
	end
	if DotaTime() - pendingTry.at > 3 then
		bot._wardTry = nil
		return
	end
	local obs, sen = WardCharges()
	if obs < pendingTry.obs or sen < pendingTry.sen then
		pcall(
			print,
			string.format(
				"[SHy-WARD] t=%.0f %s planted %s at=%.0f,%.0f",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				obs < pendingTry.obs and "observer" or "sentry",
				pendingTry.loc.x,
				pendingTry.loc.y
			)
		)
		bot._wardTry = nil
	end
end
-- The spot the mode walks to (#15, game 087: Dark Willow went back and forth near the secret shop in ward mode, and
-- no line said where she was going). Once per pick or change, at most every 2s per bot (lib/systems/ward_goal.lua):
-- spot = its label, else its point; kind = the pick that chose it; at = the point walked to; me = the bot;
-- changed = target changes in the last 10s (2 or more: the target flips).
local function LogWardGoal()
	if wardSpot == nil or wardSpot.location == nil then
		bot._wardGoalLoc = nil
		return
	end
	local loc = wardSpot.location
	-- The spot this bot walks, for the other supports' Ward.AllyGoingTo (#15, game 213); the stamp keeps the claim fresh
	-- (game 215, WardGoal.ClaimFresh).
	bot._wardGoalLoc = loc
	bot._wardGoalAt = DotaTime()
	bot._wardGoal = bot._wardGoal or {}
	-- The kind walked goes first in the next desire (WardGoal.KindOrder).
	bot._wardKindGoal = WardGoal.NoteKind(bot._wardKindGoal, wardSpotKind, DotaTime(), WardGoal.SpotKey(wardSpot))
	-- Keyed on the spot as written: ValidateSpot's walkable shift is not a change (game 128 t=723).
	local due, changed = WardGoal.Step(bot._wardGoal, WardGoal.SpotKey(wardSpot), DotaTime())
	if not due then
		return
	end
	local myLocation = bot:GetLocation()
	pcall(
		print,
		string.format(
			"[SHy-WARD] t=%.0f %s goal spot=%s kind=%s role=%s at=%.0f,%.0f me=%.0f,%.0f dist=%d changed=%d switch=%s miss=%s",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			wardSpot.label ~= nil and tostring(wardSpot.label) or WardGoal.Key(loc.x, loc.y),
			tostring(wardSpotKind or "?"),
			tostring(wardSpot.role or "?"),
			loc.x,
			loc.y,
			myLocation.x,
			myLocation.y,
			math.floor(GetUnitToLocationDistance(bot, loc)),
			changed,
			tostring(bot._wardSwitch or "none"),
			tostring(bot._wardKindMiss or "-")
		)
	)
end
local function GiveUpWardSpot(why)
	local now = DotaTime()
	if wardSpot ~= nil then
		wardSpot.plant_time_obs = now
		wardSpot.plant_time_sentry = now
	end
	wardModeOffUntil = now + 15
	bot._wardAtSpotSince = nil
	bot._wardIdleSince = nil
	pcall(
		print,
		string.format(
			"[SHy-WARD] t=%.0f %s give-up why=%s spot=%s obs=%s sentry=%s%s",
			now,
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			why,
			wardSpot ~= nil and string.format("%.0f,%.0f", wardSpot.location.x, wardSpot.location.y) or "-",
			observerWard ~= nil
					and not observerWard:IsNull()
					and string.format(
						"%s/slot%d/%s",
						observerWard:GetName(),
						bot:FindItemSlot(observerWard:GetName()),
						tostring(Fu.CanCastAbility(observerWard))
					)
				or "-",
			sentryWard ~= nil
					and not sentryWard:IsNull()
					and string.format(
						"%s/slot%d/%s",
						sentryWard:GetName(),
						bot:FindItemSlot(sentryWard:GetName()),
						tostring(Fu.CanCastAbility(sentryWard))
					)
				or "-",
			SpotLabel(wardSpot)
		)
	)
end
function Think()
	WardMode.SkipAwayTime(DotaTime())
	if OhaCastGuard ~= nil and OhaCastGuard(GetBot()) then
		return
	end
	DumpWards()
	CheckPlantRetry()
	if bot._plantRetry ~= nil and bot._plantRetry.spot ~= wardSpot then
		EndPlantRetry(bot._plantRetry, false)
	end
	if Fu.CanNotUseAction(bot) then
		return
	end
	-- A stack (#229) runs here before the ward-spot bookkeeping: the give-up timers below would otherwise mark a
	-- stale ward spot planted while the bot waits at the camp.
	if Stack.IsActive(bot) then
		bot._wardAtSpotSince = nil
		bot._wardProgress = nil
		bot._wardIdleSince = nil
		Stack.Think(bot)
		return
	end
	if
		wardSpot
		and GetUnitToLocationDistance(bot, wardSpot.location) <= math.max(observerCastRange, sentryCastRange)
	then
		bot._wardAtSpotSince = bot._wardAtSpotSince or DotaTime()
		if DotaTime() - bot._wardAtSpotSince >= 5 then
			if WardMode.PlantRetry() then
				return
			end
			GiveUpWardSpot("in-range-no-plant")
			return
		end
	else
		bot._wardAtSpotSince = nil
	end
	-- No progress toward the spot for 4s (the path keeps turning back): game 031, -0:16 to -0:03,
	-- Techies paced 650-700 from the Dire mid spot in sight of the enemy and drew an attack. Within
	-- 700: plant from here toward it. Farther: give the spot up.
	if wardSpot and wardSpot.location then
		local now = DotaTime()
		local dist = GetUnitToLocationDistance(bot, wardSpot.location)
		local progress = bot._wardProgress
		if progress == nil or progress.spot ~= wardSpot or dist < progress.best - 40 then
			bot._wardProgress = { spot = wardSpot, best = dist, at = now }
		elseif now - progress.at >= 4 and dist > math.max(observerCastRange, sentryCastRange) then
			bot._wardProgress = nil
			if dist <= 700 and WardMode.PlantShort() then
				return
			end
			GiveUpWardSpot("no-progress")
			return
		end
	end
	LogWardGoal()
	WardMode.WardThinkActed = false
	WardMode.WardThink()
	if WardMode.WardThinkActed then
		bot._wardIdleSince = nil
	else
		bot._wardIdleSince = bot._wardIdleSince or DotaTime()
		if DotaTime() - bot._wardIdleSince >= 3 then
			GiveUpWardSpot("nothing-to-do")
		end
	end
end
-- The ward clocks count only the ward mode's own think time (#154, game 216): Think runs only while the ward mode is
-- the active mode, so a gap longer than WardMode.AWAY_GAP since its last run is time another mode held the bot. Wisp's
-- tether follow (outpost 0.60) and ward 0.36 swapped every second, the no-progress clock kept counting through the
-- outpost seconds, and the first ward think after 4 s gave up (12 of the game's 17 no-progress give-ups, rec32 picked
-- 8 times, planted 0). After a gap the no-progress clock is moved forward by the gap and its best distance starts again
-- from where the bot stands (another mode may have walked it away), and the idle and in-range clocks move forward by
-- the gap too. Truly stuck walks still give up after 4 s of ward time. [SHy-WARD] clock-away, at most every 10 s.
WardMode.AWAY_GAP = 0.5
function WardMode.SkipAwayTime(now)
	local last = bot._wardLastThinkAt
	bot._wardLastThinkAt = now
	if last == nil or now - last <= WardMode.AWAY_GAP then
		return
	end
	local gap = now - last
	local progress = bot._wardProgress
	local dist = nil
	if progress ~= nil and progress.spot ~= nil and progress.spot.location ~= nil then
		dist = GetUnitToLocationDistance(bot, progress.spot.location)
		progress.at = progress.at + gap
		progress.best = dist
	end
	if bot._wardIdleSince ~= nil then
		bot._wardIdleSince = bot._wardIdleSince + gap
	end
	if bot._wardAtSpotSince ~= nil then
		bot._wardAtSpotSince = bot._wardAtSpotSince + gap
	end
	if now >= (bot._wardAwayLogAt or -999) + 10 then
		bot._wardAwayLogAt = now
		pcall(
			print,
			string.format(
				"[SHy-WARD] t=%.0f %s clock-away gap=%.1f spot=%s dist=%s wardTime=%.1f",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				gap,
				progress ~= nil
						and progress.spot ~= nil
						and progress.spot.location ~= nil
						and WardGoal.SpotKey(progress.spot)
					or "-",
				dist ~= nil and tostring(math.floor(dist)) or "-",
				progress ~= nil and now - progress.at or 0
			)
		)
	end
end
-- A tethered Io takes no ward spot farther than its tether can follow (#154, game 216): Tether breaks past radius 1000
-- (datafeed hero_id=91, wisp_tether radius), and the outpost mode's tether follow (0.60) takes over once Io is farther
-- than radius - 200 from the tethered ally, so a ward walk past that only swaps modes every second. The spot misses
-- with why=tether while the ally stands farther than WardMode.TETHER_REACH from it.
WardMode.TETHER_REACH = 1000 - 200
function WardMode.TetherMiss(spot)
	if spot == nil or spot.location == nil or not bot:HasModifier("modifier_wisp_tether") then
		return false
	end
	local ally = bot.stateTetheredHero
	if not Fu.IsValid(ally) then
		return false
	end
	local allyDist = GetUnitToLocationDistance(ally, spot.location)
	if allyDist <= WardMode.TETHER_REACH then
		return false
	end
	if DotaTime() >= (bot._wardTetherLogAt or -999) + 10 then
		bot._wardTetherLogAt = DotaTime()
		pcall(
			print,
			string.format(
				"[SHy-WARD] t=%.0f %s spot-skip why=tether spot=%s ally=%s allyDist=%d",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				WardGoal.SpotKey(spot),
				(string.gsub(ally:GetUnitName(), "npc_dota_hero_", "")),
				math.floor(allyDist)
			)
		)
	end
	return true
end
-- A ward spot that is not walkable (cliff edge, tree line) cannot take a ward: the bot stood in
-- range casting and nothing was planted (bottom-rune spot: Lina in game 014, Techies in games
-- 016 and 017 at both the old and the moved coordinates). The first time a spot is used it is
-- checked; if not walkable, the nearest walkable point within 250 replaces it (logged).
local function ValidateSpot(spot)
	if spot == nil or spot._checked then
		return
	end
	spot._checked = true
	local loc = spot.location
	-- The ping the plant retry circles (#15): the spot as written, before any move.
	spot.ping = spot.ping or loc
	-- The Radiant top and Dire bottom eye cliffs stay where they were pinged (keep, #15): moving them to walkable
	-- ground put them where no ward ever planted. The plant retry handles a ping the order can't plant on.
	if spot.keep or IsLocationPassable(loc) then
		return
	end
	for radius = 50, 250, 50 do
		for step = 0, 11 do
			local angle = step * math.pi / 6
			local candidate = Vector(loc.x + math.cos(angle) * radius, loc.y + math.sin(angle) * radius, loc.z)
			if IsLocationPassable(candidate) then
				pcall(
					print,
					string.format(
						"[SHy-WARD] t=%.0f spot-moved from=%.0f,%.0f to=%.0f,%.0f (not walkable)",
						DotaTime(),
						loc.x,
						loc.y,
						candidate.x,
						candidate.y
					)
				)
				spot.location = candidate
				return
			end
		end
	end
	pcall(print, string.format("[SHy-WARD] t=%.0f spot-invalid at=%.0f,%.0f", DotaTime(), loc.x, loc.y))
end
-- An early ward near mid: remember the observer count when the plant is ordered; general roaming
-- walks the bot back behind our mid T1 once the ward is down (count dropped), before it goes to
-- lane (user call: after the mid ward they walked on the river and were exposed).
local function MarkEarlyWard(spot)
	if spot == nil or spot.role ~= "early" or spot.location == nil then
		return
	end
	local midTower = GetTower(GetTeam(), TOWER_MID_1)
	if midTower == nil or GetUnitToLocationDistance(midTower, spot.location) > 3000 then
		return
	end
	local pending = bot._earlyWardPending
	if pending ~= nil and DotaTime() - pending.at < 4 then
		return
	end
	-- Pos 5 only (user call): after the mid observer he walks to our own jungle's bounty spot
	-- (Radiant's jungle holds the bottom bounty, Dire's the top one), up to 40s. No walk back
	-- behind the mid T1 any more, for anyone.
	if Fu.GetPosition(bot) ~= 5 then
		return
	end
	local obs = WardCharges()
	bot._earlyWardPending = {
		at = DotaTime(),
		obs = obs,
		to = GetRuneSpawnLocation(GetTeam() == TEAM_RADIANT and RUNE_BOUNTY_2 or RUNE_BOUNTY_1),
		window = 40,
	}
end
-- Plant the observer from where he stands, as far toward the spot as the cast range allows.
function WardMode.PlantShort()
	-- A sentry pick takes no observer (see WardThink).
	if wardSpot == nil or wardSpotKind == "sentry" or observerWard == nil or not Fu.CanCastAbility(observerWard) then
		return false
	end
	if observerWard:GetName() == "item_ward_dispenser" and not DispenserHasObservers(observerWard) then
		return false
	end
	local loc =
		Fu.Utils.GetOffsetLocationTowardsTargetLocation(bot:GetLocation(), wardSpot.location, observerCastRange - 30)
	pcall(
		print,
		string.format(
			"[SHy-WARD] t=%.0f %s plant-short spot=%.0f,%.0f at=%.0f,%.0f dist=%d",
			DotaTime(),
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			wardSpot.location.x,
			wardSpot.location.y,
			loc.x,
			loc.y,
			GetUnitToLocationDistance(bot, wardSpot.location)
		)
	)
	pcall(MarkEarlyWard, wardSpot)
	if observerWard:GetName() == "item_ward_observer" then
		-- A plain ward plants on the order (no AnnounceWard here): log a short lane plant now.
		LaneObsLog(wardSpot, loc)
		bot:Action_UseAbilityOnLocation(observerWard, loc)
	else
		DispenserPlant(observerWard, loc, true)
	end
	wardSpot.plant_time_obs = DotaTime()
	return true
end
-- One retry step (see RETRY_STEP above). True while the retry goes on, false when there is nothing (left) to try.
function WardMode.PlantRetry()
	local spot = wardSpot
	if spot == nil or spot.location == nil then
		return false
	end
	local now = DotaTime()
	local retry = bot._plantRetry
	if retry == nil or retry.spot ~= spot then
		-- The remembered point stopped working: retry from scratch.
		if spot._retryFailed and spot.plantAt == nil then
			return false
		end
		spot.plantAt = nil
		local obs, sen = WardCharges()
		retry = {
			spot = spot,
			points = Ward.RetryPoints(spot.ping or spot.location),
			idx = 0,
			at = -999,
			obs = obs,
			sen = sen,
			lastStep = now,
		}
		bot._plantRetry = retry
	end
	retry.lastStep = now
	if now - retry.at >= RETRY_STEP then
		retry.idx = retry.idx + 1
		local point = retry.points[retry.idx]
		if point == nil then
			EndPlantRetry(retry, false)
			return false
		end
		local center = spot.ping or spot.location
		retry.loc = Vector(point[1], point[2], center.z)
		retry.at = now
		spot._retryLoc = retry.loc
	end
	WardMode.WardThinkActed = false
	WardMode.WardThink()
	return true
end
function WardMode.WardThink()
	pcall(ValidateSpot, wardSpot)
	if wardSpot then
		local plantLoc = PlantLoc(wardSpot)
		-- No observer on a spot the sentry pick chose (#15, game 087): the sentry list doesn't check for our observers
		-- or the observer rules, and a bot holding both kinds planted an observer there first. Zuus put two observers
		-- on the Dire bottom cliff 1.6s apart at 7:01 (the spot stayed on the sentry list), and Largo one on our
		-- Radiant bottom cliff at 12:37, 16s after the observer list had held it back (uber-skip home-too-early).
		if
			wardSpotKind ~= "sentry"
			and observerWard
			and Fu.CanCastAbility(observerWard)
			and (observerWard:GetName() ~= "item_ward_dispenser" or DispenserHasObservers(observerWard))
		then
			if GetUnitToLocationDistance(bot, plantLoc) <= observerCastRange then
				if observerWard:GetName() == "item_ward_observer" then
					AnnounceWard("observer", nil, plantLoc)
					WardMode.WardThinkActed = true
					LogPlantTry("observer", observerWard, plantLoc)
					pcall(MarkEarlyWard, wardSpot)
					bot:Action_UseAbilityOnLocation(observerWard, plantLoc)
				else
					WardMode.WardThinkActed = true
					LogPlantTry("observer", observerWard, plantLoc)
					pcall(MarkEarlyWard, wardSpot)
					if DispenserPlant(observerWard, plantLoc, true) then
						return
					end
					AnnounceWard("observer", nil, plantLoc)
				end
				wardSpot.plant_time_obs = DotaTime()
				return
			else
				WardMode.WardThinkActed = true
				bot:Action_MoveToLocation(plantLoc)
				return
			end
		end
		if
			sentryWard
			and Fu.CanCastAbility(sentryWard)
			and (sentryWard:GetName() ~= "item_ward_dispenser" or DispenserSentryCharges(sentryWard) > 0)
		then
			if GetUnitToLocationDistance(bot, plantLoc) <= sentryCastRange then
				local scatterRadius = 0
				if Ward.IsOtherWardClose(plantLoc, "npc_dota_observer_wards", 300, true, false) then
					scatterRadius = 30
				end
				-- A dispenser: plant through DispenserPlant (cast, watch the charges, toggle only
				-- when the cast did nothing or planted the wrong kind). The old rule took toggle
				-- state true as observer mode, toggled, waited 0.8s and gave the spot up: game 019,
				-- 14:48-15:26, Techies kept switching a dispenser that held 0 observers and 2
				-- sentries. Which state means which mode is not documented.
				if sentryWard:GetName() == "item_ward_dispenser" then
					WardMode.WardThinkActed = true
					LogPlantTry("sentry", sentryWard, plantLoc)
					if DispenserPlant(sentryWard, plantLoc, false) then
						return
					end
					AnnounceWard("sentry")
					wardSpot.plant_time_sentry = DotaTime()
					return
				end
				bot._wardToggleAt = nil
				AnnounceWard("sentry")
				WardMode.WardThinkActed = true
				LogPlantTry("sentry", sentryWard, plantLoc)
				bot:Action_UseAbilityOnLocation(sentryWard, plantLoc + RandomVector(scatterRadius))
				wardSpot.plant_time_sentry = DotaTime()
				return
			else
				WardMode.WardThinkActed = true
				bot:Action_MoveToLocation(plantLoc)
				return
			end
		end
	end
end
function WardMode.IsSuitableToWard()
	local enemyHeroes = bot:GetNearbyHeroes(1200, true, BOT_MODE_NONE)
	local botMode = bot:GetActiveMode()
	local modeDesire = bot:GetActiveModeDesire()
	if
		Fu.IsRetreating(bot) and modeDesire > 0.75
		or botMode == BOT_MODE_RUNE and DotaTime() > 0
		or botMode == BOT_MODE_DEFEND_ALLY
		or enemyHeroes ~= nil and #enemyHeroes >= 1 and WardMode.IsIBecameTheTarget(enemyHeroes)
		or Fu.IsDefending(bot)
		or Fu.IsGoingOnSomeone(bot)
		or bot:WasRecentlyDamagedByAnyHero(5.0)
	then
		return false
	end
	-- Not into visible enemies: game 020, -0:29 to -0:12, Mirana walked alone to the Dire-bank
	-- ward spot by the top rune and three Dire heroes killed her there (first blood). It only
	-- stopped once someone attacked her. Now: no ward trip while outnumbered by visible enemy
	-- heroes within 1200, or toward a spot on the enemy's side of the river with an enemy hero
	-- within 1000 of it.
	local foes = 0
	for _, enemyHero in pairs(enemyHeroes or {}) do
		if Fu.IsValidHero(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) then
			foes = foes + 1
		end
	end
	local friends = #(bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {})
	if foes >= 1 and foes > friends then
		return false
	end
	local spot = wardSpot
	if spot ~= nil and spot.location ~= nil then
		local ourSide = GetTeam() == TEAM_RADIANT and "radiant" or "dire"
		if spot.side ~= nil and spot.side ~= ourSide then
			for _, enemyHero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
				if
					Fu.IsValidHero(enemyHero)
					and enemyHero:CanBeSeen()
					and GetUnitToLocationDistance(enemyHero, spot.location) <= 1000
				then
					return false
				end
			end
		end
	end
	return true
end
function WardMode.IsIBecameTheTarget(enemyHeroes)
	for _, enemyHero in pairs(enemyHeroes) do
		if Fu.IsValid(enemyHero) and not Fu.IsSuspiciousIllusion(enemyHero) and enemyHero:GetAttackTarget() == bot then
			return true
		end
	end
	return false
end
function WardMode.IsWardSpotDefensiveOrNearby(location)
	if GetUnitToLocationDistance(bot, location) <= 1500 then
		return true
	end
	local ancient = GetAncient(GetTeam())
	if ancient and ancient:IsAlive() then
		local distance = Fu.GetDistance(ancient:GetLocation(), location)
		if distance <= 3500 then
			return true
		end
	end
	return false
end
function WardMode.IsEnemyCloserToWardLocation(location)
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam())) do
		if IsHeroAlive(playerId) then
			local lastSeenInfo = GetHeroLastSeenInfo(playerId)
			if lastSeenInfo ~= nil then
				local lastSeen = lastSeenInfo[1]
				if
					lastSeen ~= nil
					and lastSeen.time_since_seen < 3.0
					and Fu.GetDistance(lastSeen.location, location) < GetUnitToLocationDistance(bot, location)
				then
					local alliesNear = Fu.GetAlliesNearLoc(location, 1200)
					local enemiesNear = Fu.GetEnemiesNearLoc(location, 1200)
					if #enemiesNear > #alliesNear then
						return true
					end
				end
			end
		end
	end
	return false
end
-- Enemy towers as { x, y, reach } (reach: attack range + both radii, as bots/lib/systems/lane_free_wave.lua);
-- refreshed once a second.
function WardMode.EnemyTowers()
	local now = DotaTime()
	local cache = bot._wardTowers
	if cache ~= nil and now - cache.at < 1 then
		return cache.list
	end
	local LaneTowerRules = require(GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
	local list = {}
	for _, building in pairs(GetUnitList(UNIT_LIST_ENEMY_BUILDINGS) or {}) do
		if Fu.IsValidBuilding(building) and building:IsAlive() and building:IsTower() then
			local okRange, range = pcall(building.GetAttackRange, building)
			local loc = building:GetLocation()
			list[#list + 1] = {
				loc.x,
				loc.y,
				LaneTowerRules.Reach(okRange and range or nil, building:GetBoundingRadius(), bot:GetBoundingRadius()),
			}
		end
	end
	bot._wardTowers = { at = now, list = list }
	return list
end
-- Drop the spots whose walk passes an enemy tower's reach (#15, game 150: Winter Wyvern's contest-spot trip led under
-- the Dire bottom tower). Logs `[SHy-WARD] skip why=tower-path` once per 10s per spot.
function WardMode.DropTowerPathSpots(spots, kind)
	if spots == nil then
		return spots
	end
	local towers = WardMode.EnemyTowers()
	if #towers == 0 then
		return spots
	end
	local now = DotaTime()
	local me = bot:GetLocation()
	local kept = {}
	for _, spot in pairs(spots) do
		local towerIdx, dist = nil, nil
		if spot ~= nil and spot.location ~= nil then
			towerIdx, dist = WardGoal.TowerPathRisk(me.x, me.y, spot.location.x, spot.location.y, towers)
		end
		if towerIdx == nil then
			kept[#kept + 1] = spot
		else
			local key = kind .. WardGoal.Key(spot.location.x, spot.location.y)
			local logAt = bot._wardTowerSkipLogAt
			if logAt == nil then
				logAt = {}
				bot._wardTowerSkipLogAt = logAt
			end
			if now - (logAt[key] or -999) >= 10 then
				logAt[key] = now
				pcall(
					print,
					string.format(
						"[SHy-WARD] t=%.0f %s skip why=tower-path kind=%s spot=%s at=%.0f,%.0f tower=%.0f,%.0f dist=%d reach=%d me=%.0f,%.0f",
						now,
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						tostring(kind),
						tostring(spot.label or "-"),
						spot.location.x,
						spot.location.y,
						towers[towerIdx][1],
						towers[towerIdx][2],
						math.floor(dist),
						math.floor(towers[towerIdx][3]),
						me.x,
						me.y
					)
				)
			end
		end
	end
	return kept
end
-- Inside an enemy tower's reach with no allied lane creep near to take the shots: the ward mode gives way (desire 0)
-- so retreat and the tower exit decide alone.
function WardMode.YieldInEnemyTower()
	local me = bot:GetLocation()
	local towers = WardMode.EnemyTowers()
	local towerIdx, dist = WardGoal.InTowerReach(me.x, me.y, towers)
	if towerIdx == nil then
		return false
	end
	if #(bot:GetNearbyLaneCreeps(700, false) or {}) >= 1 then
		return false
	end
	local now = DotaTime()
	if now >= (bot._wardTowerYieldLogAt or -999) + 5 then
		bot._wardTowerYieldLogAt = now
		pcall(
			print,
			string.format(
				"[SHy-WARD] t=%.0f %s yield why=enemy-tower dist=%d reach=%d",
				now,
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				math.floor(dist),
				math.floor(towers[towerIdx][3])
			)
		)
	end
	return true
end
-- Goal hysteresis (lib/systems/ward_goal.lua ShouldSwitch): keep the spot picked earlier while it is on the list, until
-- a new pick is clearly closer after the minimum hold. Sets bot._wardSwitch (the goal line's `switch=`). One hold per
-- kind (game 128, t=723-730: Techies' observer hold was dropped as soon as the sentry branch ran, so his observer goal
-- came back as switch=new), keyed on the spot as written (WardGoal.SpotKey: the walkable shift of ValidateSpot is not
-- a new spot).
function WardMode.StickySpot(kind, spots, picked)
	local now = DotaTime()
	bot._wardHolds = bot._wardHolds or {}
	local hold = bot._wardHolds[kind]
	-- For SpotMiss (the walk margin) and DropHold: whether the spot returned is the hold kept from before, and the
	-- hold this call replaced.
	WardMode.holdKept, WardMode.holdSpot, WardMode.holdBefore = false, nil, hold
	if picked == nil or picked.location == nil then
		bot._wardHolds[kind] = nil
		return picked
	end
	if hold ~= nil and now - hold.seen > 5 then
		hold = nil
	end
	local pickedKey = WardGoal.SpotKey(picked)
	local held = nil
	if hold ~= nil then
		for _, spot in pairs(spots or {}) do
			if spot ~= nil and spot.location ~= nil and WardGoal.SpotKey(spot) == hold.key then
				held = spot
				break
			end
		end
	end
	local use = picked
	local why = nil
	if hold == nil then
		why = "new"
	elseif held == nil then
		why = "invalid"
	elseif hold.key ~= pickedKey then
		local switch, reason = WardGoal.ShouldSwitch(
			true,
			hold.since,
			now,
			GetUnitToLocationDistance(bot, held.location),
			GetUnitToLocationDistance(bot, picked.location)
		)
		if switch then
			why = reason
		else
			use = held
		end
	else
		use = held
	end
	if why ~= nil then
		hold = { kind = kind, key = pickedKey, since = now, seen = now, why = why }
		bot._wardHolds[kind] = hold
	else
		hold.seen = now
		WardMode.holdKept = true
	end
	WardMode.holdSpot = use
	bot._wardSwitch = hold.why
	return use
end
-- The spot StickySpot returned failed a desire check (why: SpotMiss's answer; #15, game 213). A pick taken this think
-- must not stay held, or a rejected pick holds off a closer valid one for HOLD_MIN (and would get the walk margin next
-- think): a switch to a better spot goes back to the hold it replaced, a new or replacing pick is dropped. A kept hold
-- is dropped only when it is now past the walk limit with the margin; an enemy closer to it or the high ground keeps
-- it, as before.
function WardMode.DropHold(kind, why)
	local holds = bot._wardHolds
	if holds == nil or holds[kind] == nil then
		return
	end
	if WardMode.holdKept then
		if why == "walk-limit" then
			holds[kind] = nil
		end
	elseif holds[kind].why == "better" then
		holds[kind] = WardMode.holdBefore
	else
		holds[kind] = nil
	end
end
-- Drop the spots whose pre-horn walk passes a river power rune (#15, games 106 and 107; the rule and the evidence are in
-- bots/lib/systems/ward_goal.lua PreHornRisk). Another spot may still be picked; with none left the bot stays out of
-- ward mode until 0:30, or until an allied hero walks with it. Logs `ward-skip why=pre-horn` once per 10 s per bot and
-- dropped spot.
function WardMode.DropPreHornSpots(spots, kind)
	-- Not past an enemy hero or across their side of our lane fight, at any time (#15, live game 179: Crystal Maiden
	-- walked past MudBot's Mars and Lion at the first wave to the Dire-side bot-lane spot). Every observer and sentry
	-- spot list passes here. walk_safety.lua; logs [SHy-WARD] ward-skip why=path-hero|path-front|spot-hero.
	spots = require(GetScriptDirectory() .. "/lib/systems/walk_safety").DropRiskySpots(bot, spots, kind)
	local now = DotaTime()
	if spots == nil or now >= WardGoal.PRE_HORN_UNTIL then
		return spots
	end
	local runes = {}
	for _, runeId in ipairs({ RUNE_POWERUP_1, RUNE_POWERUP_2 }) do
		local runeLoc = GetRuneSpawnLocation(runeId)
		if runeLoc ~= nil then
			runes[#runes + 1] = { runeLoc.x, runeLoc.y }
		end
	end
	local allies = 0
	for _, ally in pairs(bot:GetNearbyHeroes(900, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not Fu.IsSuspiciousIllusion(ally) then
			allies = allies + 1
		end
	end
	local me = bot:GetLocation()
	local kept = {}
	for _, spot in pairs(spots) do
		local why, runeIdx, dist = nil, nil, nil
		if spot ~= nil and spot.location ~= nil then
			why, runeIdx, dist = WardGoal.PreHornRisk(now, me.x, me.y, spot.location.x, spot.location.y, runes, allies)
		end
		if why == nil then
			kept[#kept + 1] = spot
		else
			local key = kind .. WardGoal.Key(spot.location.x, spot.location.y) .. why
			local logAt = bot._wardPreHornSkipLogAt
			if logAt == nil then
				logAt = {}
				bot._wardPreHornSkipLogAt = logAt
			end
			if now - (logAt[key] or -999) >= 10 then
				logAt[key] = now
				pcall(
					print,
					string.format(
						"[SHy-WARD] t=%.0f %s ward-skip why=pre-horn risk=%s kind=%s spot=%s at=%.0f,%.0f rune=%s dist=%d me=%.0f,%.0f allies=%d",
						now,
						(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
						why,
						tostring(kind),
						tostring(spot.label or "-"),
						spot.location.x,
						spot.location.y,
						runes[runeIdx][2] > 0 and "top" or "bottom",
						math.floor(dist),
						me.x,
						me.y,
						allies
					)
				)
			end
		end
	end
	return kept
end
if SafeCall then
	local originalGetDesire = GetDesire
	local originalThink = Think
	if originalGetDesire then
		GetDesire = SafeCall(originalGetDesire, 0, "WARD_GetDesire")
	end
	if originalThink then
		Think = SafeCall(originalThink, nil, "WARD_Think")
	end
end
-- [SHy-PERF] timing (#52): bots/lib/systems/perf.lua
do
	local Perf = require(GetScriptDirectory() .. "/lib/systems/perf")
	GetDesire = Perf.Wrap("ward.GetDesire", GetDesire)
	Think = Perf.Wrap("ward.Think", Think)
end
