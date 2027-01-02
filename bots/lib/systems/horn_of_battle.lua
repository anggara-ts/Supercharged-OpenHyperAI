-- Shared bot system: the Tormentor's Horn of Battle (#696). The rules are in bots/lib/systems/horn_rules.lua.
--
-- Decision (goodnight 2027-01-02, D1; the maintainer delegated it to Fable's verdict):
--   1. Diagnostic. Once a second per team: the dropped-item list for either horn and every ally's slots.
--      [SHy-ITEM] t= <hero> horn-seen where=ground|inventory|other-slot name= owner= slot= dist= pitDist= sinceKill=,
--      once per horn and place. For 60 s after a rising Tormentor kill time of the team (tormentor_kill_time, set in
--      mode_assemble_with_humans_generic.lua, also when the spot is seen empty) a window runs; at its end
--      horn-window-end seen=yes|no drops=<items on the ground near a Tormentor spot>.
--   2. Pickup (ground). The nearest living real bot with a free slot 0-8 walks to it in team roam (like a Roshan drop,
--      mode_team_roam_generic.lua: PickupDesire in its desire, TryPickup in its think). A human within 1200 of the drop
--      gets 5 s first; nobody goes while more enemy heroes than ours are within 1200 of it.
--      [SHy-ITEM] horn-pickup hero= slot= dist= waited=; horn-pickup-skip why=bag-full|enemies|human-wait|far|failed|
--      timeout (10 s per reason). A failed round (6 pick-up orders in reach) or a timed-out one (60 s of walking to it
--      in team roam) leaves the horn 60 s, the second one until the next kill. A horn out of sight stays a target
--      until its spot is seen without it or an ally picks one up (headless 420-425 fix).
--   3. Use (the holder, slot 0-8, ready, not channelling): push (3+ of ours in a push mode in one lane), else defend
--      (2+ enemy heroes within 1600 of our T2, T3, barracks or Ancient), else deadline (90 s after it was first seen in
--      the bot's inventory). [SHy-ITEM] horn-cast why= name= slot= held= lane= try= fully= cd= used=yes|no, read 1 s
--      after the cast. A cast that did not take is tried 3 times; from the backpack it is then moved into an empty
--      main slot by dropping and picking it up (swap orders don't take effect for bots, docs/BOT_API_RUNTIME.md, and
--      the maintainer's 2026-12-23 decision), and cast again after the 6 s lock: [SHy-ITEM] horn-move result=.
--   4. The lesser horn targets a living barracks of ours: the pushed lane, the attacked lane, mid for the deadline;
--      another lane's when that lane has none.
local HornRules = require(GetScriptDirectory() .. "/lib/systems/horn_rules")

local Horn = {}

local FuCache = nil
local function Fu()
	if FuCache == nil then
		FuCache = require(GetScriptDirectory() .. "/lib/func_utils")
	end
	return FuCache
end
local function ForeignItems()
	return require(GetScriptDirectory() .. "/lib/systems/foreign_items")
end

-- Team state (one script state per team, docs/BOT_API_RUNTIME.md).
local scanAt = -999
-- GroundKey -> { name, item, location, firstAt, lastAt, logged, owner, walked, walkAt, failRounds, ignoreUntil }.
-- A horn out of sight stays here (the list only shows items in vision: game 425, t=3177-4192, the horn lay unseen at
-- the Tormentor's spot) until a scan sees the spot without it or an ally picks one up. The pickup state lives on the
-- entry and is reset when the team's Tormentor kill time rises, so one horn's give-up never carries over to the next
-- horn at the same spot (game 424 t=4939: the second horn timed out on first sight).
local ground = {}
local heldLogged = {} -- "<hero>|<item>" -> true while held
local claim = nil -- { key, unit, startDist, tries, tryAt, logged }
local skipLogAt = {} -- why -> time
local killSeen = nil
local windowUntil, windowHorn = nil, false
local lastHornAt = -999 -- the last scan that saw a horn (ground or any ally's slots)
local errorLogAt = -999

local function HeroName(unit)
	local ok, name = pcall(function()
		return unit:GetUnitName()
	end)
	return ok and (string.gsub(tostring(name), "npc_dota_hero_", "")) or "?"
end

local function ShortItem(name)
	return (string.gsub(tostring(name), "^item_", ""))
end

local function LaneName(lane)
	if lane == LANE_TOP then
		return "top"
	elseif lane == LANE_MID then
		return "mid"
	elseif lane == LANE_BOT then
		return "bot"
	end
	return "-"
end

local function PitDist(location)
	local best = math.huge
	for _, half in ipairs({ "day", "night" }) do
		local ok, pit = pcall(Fu().GetTormentorLocation, nil, half)
		if ok and pit ~= nil then
			local dx, dy = location.x - pit.x, location.y - pit.y
			best = math.min(best, math.sqrt(dx * dx + dy * dy))
		end
	end
	return best
end

local function Members()
	local list = {}
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(i)
		if member ~= nil and not member:IsNull() then
			list[#list + 1] = member
		end
	end
	return list
end

local function IsRealBot(unit)
	return unit ~= nil
		and unit:IsAlive()
		and unit:IsBot()
		and not unit:IsIllusion()
		and not Fu().IsMeepoClone(unit)
		and not unit:HasModifier("modifier_arc_warden_tempest_double")
end

local function FreeSlots(unit)
	local free, first = 0, nil
	for slot = 0, 8 do
		if unit:GetItemInSlot(slot) == nil then
			free = free + 1
			first = first or slot
		end
	end
	return free, first
end

local function MainFree(unit)
	for slot = 0, 5 do
		if unit:GetItemInSlot(slot) == nil then
			return true
		end
	end
	return false
end

-- The horn this unit holds in slots 0-8: item, name, slot (nil when none).
local function HeldHorn(unit)
	for _, name in ipairs({ HornRules.GREATER, HornRules.LESSER }) do
		local slot = unit:FindItemSlot(name)
		if slot ~= nil and slot >= 0 and slot <= 8 then
			local item = unit:GetItemInSlot(slot)
			if item ~= nil and not item:IsNull() then
				return item, name, slot
			end
		end
	end
	return nil
end

local function SkipLog(why, now, fmt, ...)
	if now < (skipLogAt[why] or -999) then
		return
	end
	skipLogAt[why] = now + 10
	pcall(print, string.format(fmt, ...))
end

local function AnyMoving(members)
	for _, member in ipairs(members) do
		if member._hornMove ~= nil then
			return member
		end
	end
	return nil
end

-- The claim for one horn on the ground: HornRules.Claimer over the team's real bots.
local function UpdateClaim(now, members)
	local pick = nil
	for key, entry in pairs(ground) do
		if now >= (entry.ignoreUntil or -999) and (pick == nil or entry.firstAt < pick.entry.firstAt) then
			pick = { key = key, entry = entry }
		end
	end
	if pick == nil or AnyMoving(members) ~= nil then
		claim = nil
		return
	end
	local entry = pick.entry
	local bots, byId, humanDist, allies = {}, {}, nil, 0
	for i, member in ipairs(members) do
		if member:IsAlive() then
			local dist = GetUnitToLocationDistance(member, entry.location)
			if dist <= HornRules.ENEMY_RADIUS then
				allies = allies + 1
			end
			if not member:IsBot() then
				humanDist = math.min(humanDist or math.huge, dist)
			elseif IsRealBot(member) then
				local free = FreeSlots(member)
				bots[#bots + 1] = { id = i, dist = dist, free = free }
				byId[i] = member
			end
		end
	end
	local enemies = #(Fu().GetEnemiesNearLoc(entry.location, HornRules.ENEMY_RADIUS) or {})
	local winnerId, why, winnerDist = HornRules.Claimer(bots, humanDist, now - entry.firstAt, enemies, allies)
	if winnerId == nil then
		claim = nil
		if why ~= nil and why ~= "nobody" then
			SkipLog(
				why,
				now,
				"[SHy-ITEM] t=%.0f %s horn-pickup-skip why=%s name=%s enemies=%d allies=%d human=%s near=%s waited=%.0f",
				now,
				HeroName(GetBot()),
				why,
				ShortItem(entry.name),
				enemies,
				allies,
				humanDist ~= nil and string.format("%.0f", humanDist) or "-",
				winnerDist ~= nil and string.format("%.0f", winnerDist) or "-",
				now - entry.firstAt
			)
		end
		return
	end
	local unit = byId[winnerId]
	if claim ~= nil and claim.key == pick.key and claim.unit == unit then
		return
	end
	claim = { key = pick.key, unit = unit, startDist = winnerDist or 0, tries = 0, tryAt = -999 }
end

-- A pickup round that failed (the pick-up orders did nothing, or the claimer walked to it in team roam for more than
-- PICKUP_TIMEOUT seconds without getting there): this horn is left for IGNORE_FOR, and after its second such round
-- until the team's next Tormentor kill. Time the claimer spent in another mode does not count (game 425: Tiny's
-- outpost mode bid 1.50 over the pickup's 0.97).
function Horn.FailRound(key, why, unit, name, now)
	local entry = ground[key]
	claim = nil
	if entry == nil then
		return
	end
	entry.failRounds = (entry.failRounds or 0) + 1
	entry.walked, entry.walkAt = 0, nil
	local givenUp = entry.failRounds >= 2
	entry.ignoreUntil = givenUp and math.huge or now + HornRules.IGNORE_FOR
	SkipLog(
		why,
		now,
		"[SHy-ITEM] t=%.0f %s horn-pickup-skip why=%s name=%s rounds=%d left=%s",
		now,
		HeroName(unit),
		why,
		ShortItem(name),
		entry.failRounds,
		givenUp and "until-next-kill" or tostring(HornRules.IGNORE_FOR)
	)
end

function Horn.ForgetGround(key)
	ground[key] = nil
	if claim ~= nil and claim.key == key then
		claim = nil
	end
end

-- The team check, once a second (the first ally whose item think runs in that second does it).
local function TeamTick()
	local now = DotaTime()
	if now < scanAt then
		return
	end
	scanAt = now + 1
	local members = Members()
	-- The diagnostic window: 60 s after the team's Tormentor kill time rises.
	local killTime = 0
	for _, member in ipairs(members) do
		killTime = math.max(killTime, member.tormentor_kill_time or 0)
	end
	if killSeen == nil then
		killSeen = killTime
	elseif killTime > killSeen then
		killSeen = killTime
		-- A horn seen in the 30 s before the kill time rose (the rise can come late) counts for this window.
		windowUntil, windowHorn = now + 60, now - lastHornAt <= 30
		-- A new kill: every horn on the ground gets a fresh pickup state (game 424: the second horn of the game).
		-- The entry may be the same spot's old horn, unseen since: it is logged again and the human wait starts over.
		for _, entry in pairs(ground) do
			entry.failRounds, entry.ignoreUntil, entry.walked, entry.walkAt = 0, nil, 0, nil
			entry.logged, entry.firstAt = false, now
		end
	end
	local moving = AnyMoving(members)
	-- Ground.
	local seenKeys = {}
	for _, drop in ipairs(ForeignItems().DropList() or {}) do
		if HornRules.NAMES[drop.name] then
			local key = HornRules.GroundKey(drop.name, drop.location.x, drop.location.y)
			seenKeys[key] = true
			local entry = ground[key]
			if entry == nil then
				entry = { name = drop.name, firstAt = now }
				ground[key] = entry
			end
			entry.item, entry.location, entry.lastAt, entry.owner = drop.item, drop.location, now, drop.ownerName
			lastHornAt, windowHorn = now, true
			-- A horn put down by our own backpack move is not a Tormentor drop.
			local ownMove = moving ~= nil and GetUnitToLocationDistance(moving, drop.location) <= 400
			if not entry.logged and not ownMove then
				entry.logged = true
				local nearest, nearestName = math.huge, "-"
				for _, member in ipairs(members) do
					if member:IsAlive() and member:IsBot() then
						local dist = GetUnitToLocationDistance(member, drop.location)
						if dist < nearest then
							nearest, nearestName = dist, HeroName(member)
						end
					end
				end
				pcall(
					print,
					string.format(
						"[SHy-ITEM] t=%.0f %s horn-seen where=ground name=%s owner=%s slot=- dist=%.0f pitDist=%.0f sinceKill=%s at=%.0f,%.0f",
						now,
						nearestName,
						ShortItem(drop.name),
						tostring(drop.ownerName or "-"),
						nearest == math.huge and -1 or nearest,
						PitDist(drop.location),
						killTime > 0 and string.format("%.0f", now - killTime) or "-",
						drop.location.x,
						drop.location.y
					)
				)
			elseif ownMove then
				entry.logged = true
			end
		end
	end
	-- A horn out of sight stays a pickup target; it is forgotten once its spot is in our vision (or an ally stands on
	-- it) and the list does not show it.
	for key, entry in pairs(ground) do
		if not seenKeys[key] then
			local allyDist = math.huge
			for _, member in ipairs(members) do
				if member:IsAlive() then
					allyDist = math.min(allyDist, GetUnitToLocationDistance(member, entry.location))
				end
			end
			if HornRules.GroundGone(now - entry.lastAt, IsLocationVisible(entry.location), allyDist) then
				Horn.ForgetGround(key)
			end
		end
	end
	-- Inventories (humans too: the human took the horn in every game it was blown so far).
	-- Any slot FindItemSlot gives (stash, neutral slot) is logged; only 0-8 count as held for the use rules.
	for _, member in ipairs(members) do
		local heroName = HeroName(member)
		for _, hornName in ipairs({ HornRules.GREATER, HornRules.LESSER }) do
			local key = heroName .. "|" .. hornName
			local slot = member:FindItemSlot(hornName)
			if slot ~= nil and slot >= 0 then
				lastHornAt, windowHorn = now, true
				if not heldLogged[key] then
					heldLogged[key] = true
					-- An ally picked one up: the ground horn of that name is taken.
					for groundKey, entry in pairs(ground) do
						if entry.name == hornName and not seenKeys[groundKey] then
							Horn.ForgetGround(groundKey)
						end
					end
					pcall(
						print,
						string.format(
							"[SHy-ITEM] t=%.0f %s horn-seen where=%s name=%s owner=%s slot=%d dist=0 pitDist=%.0f sinceKill=%s human=%s",
							now,
							heroName,
							slot <= 8 and "inventory" or "other-slot",
							ShortItem(hornName),
							heroName,
							slot,
							PitDist(member:GetLocation()),
							killTime > 0 and string.format("%.0f", now - killTime) or "-",
							tostring(not member:IsBot())
						)
					)
				end
			else
				heldLogged[key] = nil
			end
		end
	end
	-- The window's answer: seen=no means no horn on the ground or in any ally's slots in the 60 s after the kill time
	-- rose (that time also rises when the spot is seen empty), with the items on the ground near a Tormentor spot.
	if windowUntil ~= nil and now >= windowUntil then
		local names = {}
		for _, drop in ipairs(ForeignItems().DropList() or {}) do
			if #names < 8 and PitDist(drop.location) <= 1500 then
				names[#names + 1] = ShortItem(drop.name)
			end
		end
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s horn-window-end seen=%s sinceKill=%.0f drops=%s",
				now,
				HeroName(GetBot()),
				windowHorn and "yes" or "no",
				now - killTime,
				#names > 0 and table.concat(names, ",") or "-"
			)
		)
		windowUntil = nil
	end
	UpdateClaim(now, members)
end

-- Team roam's desire: this bot holds the claim on a horn on the ground, seen or last seen there.
local function PickupDesire(bot)
	if claim == nil or claim.unit ~= bot or not bot:IsAlive() then
		return 0
	end
	local entry = ground[claim.key]
	if entry == nil or GetUnitToLocationDistance(bot, entry.location) > HornRules.PICKUP_RANGE then
		return 0
	end
	return HornRules.PICKUP_DESIRE
end

-- Team roam's think: walk to the claimed horn and pick it up. True when an order was given.
local function TryPickup(bot)
	if PickupDesire(bot) <= 0 then
		return false
	end
	local now = DotaTime()
	local key = claim.key
	local entry = ground[key]
	-- The walk's time counts only while team roam carries it (think to think, at most 0.5 s apart).
	if entry.walkAt ~= nil and now - entry.walkAt <= 0.5 then
		entry.walked = (entry.walked or 0) + (now - entry.walkAt)
	end
	entry.walkAt = now
	if HornRules.WalkedTooLong(entry.walked) then
		Horn.FailRound(key, "timeout", bot, entry.name, now)
		return false
	end
	local dist = GetUnitToLocationDistance(bot, entry.location)
	if dist > 120 then
		bot:Action_MoveToLocation(entry.location)
		return true
	end
	-- At the spot: the horn is in the list now, or it is gone.
	local here = nil
	for _, drop in ipairs(ForeignItems().DropList() or {}) do
		if drop.name == entry.name and Fu().GetDistance(drop.location, entry.location) <= 300 then
			here = drop
			break
		end
	end
	if here == nil then
		Horn.ForgetGround(key)
		return false
	end
	entry.item, entry.location, entry.lastAt = here.item, here.location, now
	if now >= claim.tryAt + 0.5 then
		claim.tryAt = now
		claim.tries = claim.tries + 1
		if claim.tries > HornRules.PICKUP_TRIES then
			Horn.FailRound(key, "failed", bot, entry.name, now)
			return false
		end
	end
	if not claim.logged then
		claim.logged = true
		local _, firstFree = FreeSlots(bot)
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s horn-pickup hero=%s name=%s slot=%s dist=%.0f waited=%.0f",
				now,
				HeroName(bot),
				HeroName(bot),
				ShortItem(entry.name),
				tostring(firstFree),
				claim.startDist,
				now - entry.firstAt
			)
		)
	end
	bot:Action_PickUpItem(entry.item)
	return true
end

-- The pushed lane (3+ of ours in a push mode there) and the attacked lane (2+ enemy heroes within 1600 of one of our
-- T2, T3, barracks or the Ancient).
local function PushLaneNow()
	local counts = {}
	for _, member in ipairs(Members()) do
		if member:IsAlive() and member:IsBot() then
			local mode = member:GetActiveMode()
			local lane = nil
			if mode == BOT_MODE_PUSH_TOWER_TOP then
				lane = LANE_TOP
			elseif mode == BOT_MODE_PUSH_TOWER_MID then
				lane = LANE_MID
			elseif mode == BOT_MODE_PUSH_TOWER_BOT then
				lane = LANE_BOT
			end
			if lane ~= nil then
				counts[lane] = (counts[lane] or 0) + 1
			end
		end
	end
	return HornRules.PushLane(counts, { LANE_TOP, LANE_MID, LANE_BOT })
end

-- Our T2, T3 and barracks with their lane, built on first use (the engine's constants exist by then).
local baseBuildings = nil
local function BaseBuildings()
	if baseBuildings == nil then
		baseBuildings = {
			{ kind = "tower", id = TOWER_TOP_2, lane = LANE_TOP },
			{ kind = "tower", id = TOWER_MID_2, lane = LANE_MID },
			{ kind = "tower", id = TOWER_BOT_2, lane = LANE_BOT },
			{ kind = "tower", id = TOWER_TOP_3, lane = LANE_TOP },
			{ kind = "tower", id = TOWER_MID_3, lane = LANE_MID },
			{ kind = "tower", id = TOWER_BOT_3, lane = LANE_BOT },
			{ kind = "rax", id = BARRACKS_TOP_MELEE, lane = LANE_TOP },
			{ kind = "rax", id = BARRACKS_TOP_RANGED, lane = LANE_TOP },
			{ kind = "rax", id = BARRACKS_MID_MELEE, lane = LANE_MID },
			{ kind = "rax", id = BARRACKS_MID_RANGED, lane = LANE_MID },
			{ kind = "rax", id = BARRACKS_BOT_MELEE, lane = LANE_BOT },
			{ kind = "rax", id = BARRACKS_BOT_RANGED, lane = LANE_BOT },
		}
	end
	return baseBuildings
end

local function Building(entry, team)
	if entry.id == nil then
		return nil
	end
	local unit = nil
	if entry.kind == "tower" then
		unit = GetTower(team, entry.id)
	else
		unit = GetBarracks(team, entry.id)
	end
	if unit ~= nil and not unit:IsNull() and unit:IsAlive() then
		return unit
	end
	return nil
end

local function DefendLaneNow()
	local team = GetTeam()
	local enemies = Fu().GetRealEnemyHeroes() or {}
	if #enemies < HornRules.DEFEND_ENEMIES then
		return nil
	end
	local function attacked(unit)
		local count = 0
		for _, enemy in pairs(enemies) do
			if GetUnitToUnitDistance(enemy, unit) <= HornRules.DEFEND_RADIUS then
				count = count + 1
			end
		end
		return count >= HornRules.DEFEND_ENEMIES
	end
	for _, entry in ipairs(BaseBuildings()) do
		local unit = Building(entry, team)
		if unit ~= nil and attacked(unit) then
			return entry.lane
		end
	end
	local ancient = GetAncient(team)
	if ancient ~= nil and not ancient:IsNull() and ancient:IsAlive() and attacked(ancient) then
		return LANE_MID
	end
	return nil
end

-- The lesser horn's target: a living barracks of ours in the lane, else in any lane.
local function BarracksFor(lane)
	local team = GetTeam()
	local fallback = nil
	for _, entry in ipairs(BaseBuildings()) do
		if entry.kind == "rax" then
			local unit = Building(entry, team)
			if unit ~= nil then
				if entry.lane == lane then
					return unit
				end
				fallback = fallback or unit
			end
		end
	end
	return fallback
end

local function LogCast(bot, cast, used, now)
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s horn-cast why=%s name=%s slot=%d held=%.0f lane=%s try=%d fully=%s cd=%.1f target=%s used=%s",
			now,
			HeroName(bot),
			cast.why,
			ShortItem(cast.name),
			cast.slot,
			cast.held,
			LaneName(cast.lane),
			cast.try,
			tostring(cast.fully),
			cast.cd or -1,
			cast.target or "-",
			used and "yes" or "no"
		)
	)
end

-- Moving the horn from the backpack into an empty main slot: drop it, pick it up (a picked-up item goes into the
-- first free main slot, docs/BOT_API_RUNTIME.md). True while the move owns the bot's orders.
local function MoveThink(bot, now)
	local move = bot._hornMove
	local item, _, slot = HeldHorn(bot)
	local function finish(result)
		pcall(
			print,
			string.format(
				"[SHy-ITEM] t=%.0f %s horn-move result=%s name=%s slot=%s secs=%.1f",
				now,
				HeroName(bot),
				result,
				ShortItem(move.name),
				tostring(slot),
				now - move.at
			)
		)
		bot._hornMove = nil
	end
	if item ~= nil and slot <= 5 then
		finish("main")
		bot._hornMainAt = now
		if bot._hornEpisode ~= nil then
			bot._hornEpisode.tries = 0
		end
		return false
	end
	if now - move.at > 8 then
		finish(item ~= nil and "backpack" or "lost")
		if bot._hornEpisode ~= nil then
			bot._hornEpisode.pauseUntil = now + HornRules.GIVE_UP_FOR
			bot._hornEpisode.tries = 0
		end
		return false
	end
	if item ~= nil then
		-- Still in the backpack: (again) put it down, once per 0.5 s, only when safe.
		if move.dropped and now < (move.dropAt or -999) + 0.5 then
			return false
		end
		local attackTarget = bot:GetAttackTarget()
		local mode = bot:GetActiveMode()
		local safe = ForeignItems().SafeToDrop(
			#(Fu().GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE) or {}),
			bot:WasRecentlyDamagedByAnyHero(3.0),
			mode == BOT_MODE_RETREAT or mode == BOT_MODE_EVASIVE_MANEUVERS,
			mode == BOT_MODE_ATTACK or (attackTarget ~= nil and not attackTarget:IsNull() and attackTarget:IsHero()),
			bot:IsChanneling() or bot:IsCastingAbility() or bot:IsUsingAbility()
		)
		if not safe then
			return false
		end
		move.dropped, move.dropAt = true, now
		bot:Action_DropItem(item, bot:GetLocation())
		return true
	end
	-- On the ground: pick it back up.
	for _, drop in ipairs(ForeignItems().DropList() or {}) do
		if drop.name == move.name and GetUnitToLocationDistance(bot, drop.location) <= 400 then
			bot:Action_PickUpItem(drop.item)
			return true
		end
	end
	return false
end

-- The holder's part, from the item think after its gates (ability_item_usage_generic.lua, Usage.HornOfBattle). True when
-- it gave an order (the item think then gives no other one this tick).
local function HolderThink(bot)
	if bot == nil or not bot:IsAlive() or not bot:IsBot() then
		return
	end
	local now = DotaTime()
	if bot._hornMove ~= nil then
		return MoveThink(bot, now)
	end
	local cast = bot._hornCast
	if cast ~= nil then
		if now < cast.at + HornRules.RESULT_AFTER then
			return
		end
		bot._hornCast = nil
		local used = bot:FindItemSlot(cast.name) < 0
		LogCast(bot, cast, used, now)
		local episode = bot._hornEpisode or { tries = cast.try }
		local step = HornRules.AfterCast(used, episode.tries, cast.slot, MainFree(bot))
		if step == "done" then
			bot._hornEpisode, bot._hornHeldSince, bot._hornMainAt = nil, nil, nil
		elseif step == "move" then
			bot._hornMove = { name = cast.name, at = now }
		elseif step == "main-full" or step == "give-up" then
			pcall(
				print,
				string.format(
					"[SHy-ITEM] t=%.0f %s horn-cast-pause why=%s name=%s slot=%d tries=%d for=%d",
					now,
					HeroName(bot),
					step,
					ShortItem(cast.name),
					cast.slot,
					episode.tries,
					HornRules.GIVE_UP_FOR
				)
			)
			episode.tries, episode.pauseUntil = 0, now + HornRules.GIVE_UP_FOR
		end
		return
	end
	if now < (bot._hornCheckAt or -999) then
		return
	end
	bot._hornCheckAt = now + 1
	local item, name, slot = HeldHorn(bot)
	if item == nil then
		bot._hornHeldSince, bot._hornEpisode, bot._hornMainAt = nil, nil, nil
		return
	end
	bot._hornHeldSince = bot._hornHeldSince or now
	local episode = bot._hornEpisode
	if episode ~= nil and now < (episode.pauseUntil or -999) then
		return
	end
	if bot:IsChanneling() then
		return
	end
	local fully = item:IsFullyCastable()
	local cd = item:GetCooldownTimeRemaining()
	if not HornRules.Ready(slot, fully, cd) then
		return
	end
	if slot <= 5 and now < (bot._hornMainAt or -999) + HornRules.BACKPACK_LOCK then
		return
	end
	local held = now - bot._hornHeldSince
	local why, lane = nil, nil
	if episode ~= nil and episode.why ~= nil then
		why, lane = episode.why, episode.lane
	else
		why, lane = HornRules.UseWhy(PushLaneNow(), DefendLaneNow(), held)
		if why == nil then
			return
		end
		lane = lane or LANE_MID
		episode = { why = why, lane = lane, tries = 0, held = held }
		bot._hornEpisode = episode
	end
	local target = nil
	if name == HornRules.LESSER then
		target = BarracksFor(lane)
		if target == nil then
			SkipLog(
				"no-barracks",
				now,
				"[SHy-ITEM] t=%.0f %s horn-cast-skip why=no-barracks name=%s",
				now,
				HeroName(bot),
				ShortItem(name)
			)
			episode.pauseUntil = now + HornRules.GIVE_UP_FOR
			return
		end
	end
	episode.tries = episode.tries + 1
	bot._hornCast = {
		name = name,
		slot = slot,
		at = now,
		why = why,
		lane = lane,
		-- Held when the episode started: a retry or a cast after a move keeps the number the trigger saw.
		held = episode.held or held,
		try = episode.tries,
		fully = fully,
		cd = cd,
		target = target ~= nil and (string.gsub(target:GetUnitName() or "?", "npc_dota_", "")) or nil,
	}
	if target ~= nil then
		bot:Action_UseAbilityOnEntity(item, target)
	else
		bot:Action_UseAbility(item)
	end
	return true
end

-- The entry points. An error is printed (10 s apart) instead of passing silently as "no horn", and never breaks the
-- caller's think: [SHy-ERROR] t= <hero> horn <part>: <error>.
local function Guarded(part, fn, fallback)
	return function(...)
		local ok, result = pcall(fn, ...)
		if ok then
			return result
		end
		local now = DotaTime()
		if now >= errorLogAt then
			errorLogAt = now + 10
			pcall(
				print,
				string.format("[SHy-ERROR] t=%.0f %s horn %s: %s", now, HeroName(GetBot()), part, tostring(result))
			)
		end
		return fallback
	end
end
Horn.TeamTick = Guarded("team-tick", TeamTick, nil)
Horn.PickupDesire = Guarded("pickup-desire", PickupDesire, 0)
Horn.TryPickup = Guarded("pickup", TryPickup, false)
Horn.HolderThink = Guarded("holder", HolderThink, false)

return Horn
