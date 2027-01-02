-- Hold-and-poke (#380): a bot that holds behind its own tower (or our Ancient) while a bigger enemy group pushes it casts
-- a long-range area spell at the group from where it stands, then keeps waiting for its team. The spells are in
-- bots/lib/data/hold_poke_spells.lua (from the game files), the pure rules in hold_poke_rules.lua.
--
-- Runs from the item think (ability_item_usage_generic.lua): HoldPoke.Watch at its top every frame (results, channel
-- release), HoldPoke.Think before the items and the hero's own spells, so a poke this frame is the bot's one order.
-- The item think does not run while the bot is dead, so the buyback think (which does) calls HoldPoke.WatchDead: a
-- poker that dies before its result gets the line at once (#380 game 257).
-- Nothing while the bot casts, channels or has an order queued (Fu.CanNotUseAbility), so a spell the hero file
-- ordered in an earlier frame is never replaced.
--
-- Logs:
--   [SHy-POKE] t= <hero> cast spell= heroes= need= aim= dist= towerDist= enemies= allies= mode= mana= at=tower|ancient
--              hold=team|-   (team: the team's defend call holds there, #466, so as many of us as of them may be there)
--   [SHy-POKE] t= <hero> result spell= hit= hpTaken= wait= order= towerDist= towerDistAfter= stepIn=
--              why=hold|mode-changed|died mode= left= died= (2s after an instant cast, or 0.5s after a delayed hit; a
--              channelled one after its channel and wave, #381 game 121. stepIn: the move during the poke's own order
--              (`order` seconds: turn, cast point, channel; -1 when it still ran); -1 when the bot left its hold then,
--              `left` names that mode)
--   [SHy-POKE] t= <hero> release spell= why=close|hit dist=   (a channelled poke stopped)
--   [SHy-POKE] t= <hero> skip why= enemies= allies= spells= at=   (5s throttle per bot; only with 2+ enemy heroes at
--                                                               a tower or the Ancient and a listed spell ready)
--   [SHy-POKE] t= <hero> data-miss spell= key=   (once per bot and key: a special value read 0)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/hold_poke_rules")
local SpellData = require(GetScriptDirectory() .. "/lib/data/hold_poke_spells")

local HoldPoke = {}

-- Looks at most this often per bot (the casts are seconds apart; a look reads towers and every enemy hero).
HoldPoke.SCAN_SECONDS = 0.2
HoldPoke.SKIP_LOG_SECONDS = 5
-- Our towers this close to the bot are checked (700 behind a tower plus the tower's zone fits).
HoldPoke.TOWER_SEARCH = 1600

local function ShortName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function Say(bot, fmt, ...)
	pcall(print, string.format("[SHy-POKE] t=%.0f %s " .. fmt, DotaTime(), ShortName(bot), ...))
end

local MODE_NAMES = nil
local function ModeName(mode)
	if MODE_NAMES == nil then
		MODE_NAMES = {}
		for name, id in pairs(_G) do
			if
				type(name) == "string"
				and type(id) == "number"
				and string.sub(name, 1, 9) == "BOT_MODE_"
				and string.sub(name, 1, 16) ~= "BOT_MODE_DESIRE_"
			then
				MODE_NAMES[id] = string.lower(string.sub(name, 10))
			end
		end
	end
	return MODE_NAMES[mode] or tostring(mode)
end

-- The hero's listed spells, looked up once per bot (false: none).
function HoldPoke.BotSpells(bot)
	if bot._pokeSpells == nil then
		local list = SpellData[ShortName(bot)]
		bot._pokeSpells = (list ~= nil and #list > 0) and list or false
	end
	return bot._pokeSpells
end

-- A special value of the spell; 0 is logged once per bot and key (the key is wrong, or the patch renamed it).
local function Special(bot, ability, spell, key)
	if key == nil then
		return 0
	end
	local value = ability:GetSpecialValueInt(key) or 0
	if value <= 0 then
		bot._pokeMiss = bot._pokeMiss or {}
		local id = spell.name .. "/" .. key
		if not bot._pokeMiss[id] then
			bot._pokeMiss[id] = true
			Say(bot, "data-miss spell=%s key=%s", spell.name, key)
		end
	end
	return value
end

-- The spell's shape for Rules.BestAim, or nil when a number it needs reads 0.
local function Geometry(bot, ability, spell)
	local castRange = ability:GetCastRange() or 0
	if castRange <= 0 then
		Special(bot, ability, spell, "AbilityCastRange")
		return nil
	end
	local geo = { aim = spell.aim, castRange = castRange }
	if spell.aim == "circle" then
		geo.radius = Special(bot, ability, spell, spell.radius)
		if geo.radius <= 0 then
			return nil
		end
	else
		local scale = spell.half and 0.5 or 1
		geo.width = Special(bot, ability, spell, spell.width) * scale
		if spell.widthEnd ~= nil then
			geo.widthEnd = Special(bot, ability, spell, spell.widthEnd) * scale
		end
		if geo.width <= 0 then
			return nil
		end
		if spell.aim == "line" and spell.travel ~= nil then
			geo.travel = Special(bot, ability, spell, spell.travel)
		end
	end
	return geo
end

-- The most expensive other spell the hero can cast: kept for the fight when the team arrives.
local function OtherSpellCost(bot, ability)
	local most = 0
	for slot = 0, 5 do
		local other = bot:GetAbilityInSlot(slot)
		if
			other ~= nil
			and not other:IsNull()
			and other ~= ability
			and other:IsTrained()
			and not other:IsPassive()
			and not other:IsHidden()
		then
			most = math.max(most, other:GetManaCost() or 0)
		end
	end
	return most
end

-- The spell's channel time (0 when the API gives none).
local function ChannelTime(ability)
	local ok, value = pcall(ability.GetChannelTime, ability)
	if ok and type(value) == "number" and value > 0 then
		return value
	end
	return 0
end

-- Seconds the spell's wave travels after the cast or the channel (0: no `speed` key in the list).
local function WaveSeconds(bot, ability, spell, geo)
	if spell.speed == nil then
		return 0
	end
	local travel = (geo.travel or 0) > 0 and geo.travel or geo.castRange
	return Rules.TravelSeconds(travel, Special(bot, ability, spell, spell.speed))
end

-- Seconds from the order to the hit of a spell with a delay (its cast point and the `delay` key's value); nil: no such
-- key.
local function LandSeconds(ability, spell)
	if spell.delay == nil then
		return nil
	end
	return (ability:GetCastPoint() or 0) + (ability:GetSpecialValueFloat(spell.delay) or 0)
end

local function IsHero(unit)
	return Fu.IsValidHero(unit) and not unit:IsIllusion()
end

-- Our towers near the bot, and our Ancient when it is near: { unit =, zone =, at = "tower"|"ancient" }. Game 252,
-- 49:52-50:04: Bloodseeker held behind the Ancient with full mana and Blood Rite (range 1500) while four Dire heroes took
-- it from 100% to 55%. The last towers were down, so there was nothing to poke from and he cast nothing.
local function NearBuildings(bot)
	local buildings = {}
	for _, tower in pairs(bot:GetNearbyTowers(HoldPoke.TOWER_SEARCH, false) or {}) do
		if Fu.IsValidBuilding(tower) and tower:IsAlive() then
			buildings[#buildings + 1] = { unit = tower, zone = Rules.TOWER_ZONE, at = "tower" }
		end
	end
	local ancient = GetAncient(GetTeam())
	if
		ancient ~= nil
		and Fu.IsValidBuilding(ancient)
		and ancient:IsAlive()
		and GetUnitToUnitDistance(bot, ancient) <= HoldPoke.TOWER_SEARCH
	then
		buildings[#buildings + 1] = { unit = ancient, zone = Rules.ANCIENT_ZONE, at = "ancient" }
	end
	return buildings
end

-- Our tower (or the Ancient) with the most visible enemy heroes in its zone, with those heroes and what it is.
local function ThreatenedTower(bot)
	local buildings = NearBuildings(bot)
	if #buildings == 0 then
		return nil, nil, nil
	end
	local enemies = {}
	for _, hero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if IsHero(hero) then
			enemies[#enemies + 1] = hero
		end
	end
	if #enemies < Rules.MIN_HEROES then
		return nil, nil, nil
	end
	local bestTower, bestList, bestAt = nil, nil, nil
	for _, building in ipairs(buildings) do
		local list = {}
		for _, hero in ipairs(enemies) do
			if GetUnitToUnitDistance(building.unit, hero) <= building.zone then
				list[#list + 1] = hero
			end
		end
		if bestList == nil or #list > #bestList then
			bestTower, bestList, bestAt = building.unit, list, building.at
		end
	end
	return bestTower, bestList, bestAt
end

local function CountAllies(tower)
	local n = 0
	for _, hero in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		if IsHero(hero) and GetUnitToUnitDistance(tower, hero) <= Rules.ALLY_ZONE then
			n = n + 1
		end
	end
	return n
end

local function LogSkip(bot, now, why, enemies, allies, ready, at)
	if now < (bot._pokeSkipLogAt or -1) then
		return
	end
	bot._pokeSkipLogAt = now + HoldPoke.SKIP_LOG_SECONDS
	local names = {}
	for _, entry in ipairs(ready) do
		names[#names + 1] = entry.spell.name
	end
	Say(bot, "skip why=%s enemies=%d allies=%d spells=%s at=%s", why, enemies, allies, table.concat(names, ","), at)
end

-- The result of the last poke ([SHy-POKE] result) when Rules.ResultAt says, or at once when the bot died (from
-- HoldPoke.WatchDead while it is dead). A death the think did not see (read after the respawn) still counts: the
-- death count went up since the cast.
local function CheckResult(bot, now)
	local pending = bot._pokePending
	if pending == nil then
		return
	end
	local alive = bot:IsAlive()
	if alive and now < Rules.ResultAt(pending) then
		return
	end
	local died = Rules.DiedSince(alive, pending.deaths, alive and GetHeroDeaths(bot:GetPlayerID()) or nil)
	bot._pokePending = nil
	local hit, hpTaken = 0, 0
	for _, entry in ipairs(pending.heroes) do
		local unit = entry.unit
		if unit ~= nil and not unit:IsNull() then
			local hp = unit:IsAlive() and unit:GetHealth() or 0
			if hp >= 0 and hp < entry.hp then
				hit = hit + 1
				hpTaken = hpTaken + (entry.hp - hp)
			end
		end
	end
	-- The order still ran at the result (it walked, or the bot died): the distance now.
	local towerDistAfter = pending.towerDistAfter or Rules.Dist(bot:GetLocation(), pending.towerLoc)
	local stepIn, why = Rules.StepIn(pending.towerDist, towerDistAfter, pending.left ~= nil, died)
	Say(
		bot,
		"result spell=%s hit=%d hpTaken=%d wait=%.1f order=%.1f towerDist=%.0f towerDistAfter=%.0f stepIn=%.0f why=%s"
			.. " mode=%s left=%s died=%s",
		pending.spell,
		hit,
		hpTaken,
		now - pending.t,
		pending.orderSeconds or -1,
		pending.towerDist,
		towerDistAfter,
		stepIn,
		why,
		ModeName(bot:GetActiveMode()),
		pending.left ~= nil and ModeName(pending.left) or "-",
		died and "yes" or "no"
	)
end

-- While the poke's own order runs (turn, cast point, channel): did the bot leave its hold? When the order is over, the
-- bot's distance to the tower is kept for the step-in; later moves belong to its mode.
local function WatchOrder(bot, pending, now)
	local channeling = bot:IsChanneling()
	local busy = channeling
		or bot:IsCastingAbility()
		or bot:IsUsingAbility()
		or bot:GetCurrentActionType() == BOT_ACTION_TYPE_USE_ABILITY
	if Rules.PokeOrderDone(now, pending.t, busy) then
		pending.towerDistAfter = Rules.Dist(bot:GetLocation(), pending.towerLoc)
		pending.orderSeconds = now - pending.t
		return
	end
	-- A channelling bot cannot move; its mode may read another name then (game 121: Keeper's Illuminate showed
	-- mode=outpost, the mode that carries the hero holds).
	if pending.left == nil and not channeling then
		local mode = bot:GetActiveMode()
		if Rules.LeftHold(pending.mode, mode, Fu.IsDefending(bot)) then
			pending.left = mode
		end
	end
end

-- The channelled poke ended (or was released) now: its wave leaves, so its result waits for the wave from here.
local function EndChannel(bot, now)
	local channel = bot._pokeChannel
	bot._pokeChannel = nil
	local pending = bot._pokePending
	if channel ~= nil and pending ~= nil and pending.spell == channel.name and pending.endAt == nil then
		pending.endAt = now
	end
end

-- A channelled poke: stop it when an enemy hero comes close or hits the bot. true: an order went out.
local function CheckChannel(bot, now)
	local channel = bot._pokeChannel
	local nearest = nil
	for _, hero in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if IsHero(hero) then
			local d = GetUnitToUnitDistance(bot, hero)
			if nearest == nil or d < nearest then
				nearest = d
			end
		end
	end
	local stop, why = Rules.ChannelStop(nearest, bot:WasRecentlyDamagedByAnyHero(1.0))
	if not stop then
		return false
	end
	EndChannel(bot, now)
	Say(bot, "release spell=%s why=%s dist=%.0f", channel.name, why, nearest or -1)
	local release = channel.release and bot:GetAbilityByName(channel.release) or nil
	if Fu.CanCastAbility(release) then
		bot:Action_UseAbility(release)
	else
		bot:Action_ClearActions(true)
	end
	return true
end

-- Every frame the bot is alive, from the top of the item think (HoldPoke.WatchDead while it is dead): whether the bot
-- left its hold since the last poke, the release of a channelled poke, and the poke's result (at once when the bot
-- died). true: it gave an order (a release).
function HoldPoke.Watch(bot)
	if not HoldPoke.BotSpells(bot) then
		return false
	end
	local now = DotaTime()
	local pending = bot._pokePending
	if pending ~= nil and pending.towerDistAfter == nil and bot:IsAlive() then
		WatchOrder(bot, pending, now)
	end
	local ordered = false
	local channel = bot._pokeChannel
	if channel ~= nil then
		if bot:IsAlive() and bot:IsChanneling() then
			channel.started = true
			ordered = CheckChannel(bot, now)
		elseif channel.started or not bot:IsAlive() or now > channel.t + Rules.CHANNEL_START_SECONDS then
			-- Not channelling: the channel ended, or it has not begun yet (the bot still turns or is in the cast point;
			-- dropping the record then would leave the channel with no release at all).
			EndChannel(bot, now)
		end
	end
	CheckResult(bot, now)
	return ordered
end

-- While the bot is dead, from the buyback think (the item think does not run then, #380 game 257): the result of a
-- pending poke at once, with died=yes, and the end of a channelled one. Nothing to do: two field reads.
function HoldPoke.WatchDead(bot)
	if bot._pokePending == nil and bot._pokeChannel == nil then
		return
	end
	if bot:IsAlive() then
		return
	end
	HoldPoke.Watch(bot)
end

-- One look; true when it gave an order this frame (the caller then gives none). One poke at a time: no new one while
-- the last one's result is pending.
function HoldPoke.Think(bot)
	local list = HoldPoke.BotSpells(bot)
	if not list then
		return false
	end
	local now = DotaTime()
	if now < (bot._pokeScanAt or -1) or bot._pokePending ~= nil then
		return false
	end
	bot._pokeScanAt = now + HoldPoke.SCAN_SECONDS
	-- A spell ordered in an earlier frame that has not started its cast point yet (the bot still turns to it).
	if not bot:IsAlive() or Fu.CanNotUseAbility(bot) or bot:GetCurrentActionType() == BOT_ACTION_TYPE_USE_ABILITY then
		return false
	end
	local ready = {}
	for _, spell in ipairs(list) do
		local ability = bot:GetAbilityByName(spell.name)
		if Fu.CanCastAbility(ability) then
			ready[#ready + 1] = { spell = spell, ability = ability }
		end
	end
	if #ready == 0 then
		return false
	end
	local tower, enemies, at = ThreatenedTower(bot)
	if tower == nil or #enemies < Rules.MIN_HEROES then
		return false
	end
	local towerLoc = tower:GetLocation()
	local points = {}
	for i, hero in ipairs(enemies) do
		points[i] = hero:GetLocation()
	end
	local center = Rules.Center(points)
	local botLoc = bot:GetLocation()
	local allies = CountAllies(tower)
	local mode = bot:GetActiveMode()
	local teamHold = Rules.TeamHold(bot._boardHoldAt, now)
	local ok, why = Rules.Trigger({
		retreating = mode == BOT_MODE_RETREAT,
		defending = Fu.IsDefending(bot),
		nearTower = GetUnitToUnitDistance(bot, tower) <= Rules.NEAR_TOWER,
		towerHit = tower:WasRecentlyDamagedByAnyHero(3.0),
		enemies = #enemies,
		allies = allies,
		teamHold = teamHold,
		botToEnemies = Rules.Dist(botLoc, center),
		towerToEnemies = Rules.Dist(towerLoc, center),
	})
	if not ok then
		LogSkip(bot, now, why, #enemies, allies, ready, at)
		return false
	end
	local towerHp = tower:GetHealth() / math.max(1, tower:GetMaxHealth())
	local mana, maxMana = bot:GetMana(), bot:GetMaxMana()
	bot._pokeLast = bot._pokeLast or {}
	local options = {}
	local lastWhy = "no-aim"
	for _, entry in ipairs(ready) do
		local spell, ability = entry.spell, entry.ability
		local geo = Geometry(bot, ability, spell)
		if geo ~= nil then
			local aim, count = Rules.BestAim(geo, botLoc, points)
			local needed = Rules.HeroesNeeded(spell.ult, towerHp)
			local cost = ability:GetManaCost() or 0
			if aim == nil or count < needed then
				lastWhy = (spell.ult and count >= Rules.MIN_HEROES) and "ult-bar" or lastWhy
			elseif not Rules.ManaOk(mana, cost, Rules.ManaReserve(maxMana, OtherSpellCost(bot, ability))) then
				lastWhy = "mana"
			else
				local zone = spell.zone and Special(bot, ability, spell, spell.zone) or nil
				if not Rules.RecastOk(now, bot._pokeLast[spell.name], aim, geo.radius or geo.width, zone) then
					lastWhy = "recast"
				else
					options[#options + 1] = {
						name = spell.name,
						spell = spell,
						ability = ability,
						aim = aim,
						count = count,
						needed = needed,
						ult = spell.ult == true,
						cost = cost,
						geo = geo,
					}
				end
			end
		end
	end
	local pick = Rules.Pick(options)
	if pick == nil then
		LogSkip(bot, now, lastWhy, #enemies, allies, ready, at)
		return false
	end
	local aimLoc = Vector(pick.aim.x, pick.aim.y, botLoc.z or 0)
	if pick.spell.name == "keeper_of_the_light_illuminate" then
		-- Keeper's own early release reads this field (hero_keeper_of_the_light.lua ConsiderIlluminateEnd); a stale
		-- "kill" / "laning" entry would end this wave at once.
		bot.illuminate_status = nil
	end
	bot:Action_UseAbilityOnLocation(pick.ability, aimLoc)
	bot._pokeLast[pick.name] = { t = now, x = pick.aim.x, y = pick.aim.y }
	if pick.spell.channel then
		bot._pokeChannel = { name = pick.name, release = pick.spell.release, t = now, started = false }
	end
	local towerDist = Rules.Dist(botLoc, towerLoc)
	local heroes = {}
	for _, hero in ipairs(enemies) do
		heroes[#heroes + 1] = { unit = hero, hp = hero:GetHealth() }
	end
	bot._pokePending = {
		t = now,
		spell = pick.name,
		heroes = heroes,
		towerLoc = towerLoc,
		towerDist = towerDist,
		mode = mode,
		channel = pick.spell.channel == true,
		maxChannel = pick.spell.channel and ChannelTime(pick.ability) or 0,
		travelSeconds = WaveSeconds(bot, pick.ability, pick.spell, pick.geo),
		landSeconds = LandSeconds(pick.ability, pick.spell),
		-- The death count at the cast: a death the item think missed shows at the result (Rules.DiedSince).
		deaths = GetHeroDeaths(bot:GetPlayerID()),
	}
	Say(
		bot,
		"cast spell=%s heroes=%d need=%d aim=%.0f,%.0f dist=%.0f towerDist=%.0f enemies=%d allies=%d mode=%s mana=%.0f"
			.. " at=%s hold=%s",
		pick.name,
		pick.count,
		pick.needed,
		pick.aim.x,
		pick.aim.y,
		Rules.Dist(botLoc, pick.aim),
		towerDist,
		#enemies,
		allies,
		ModeName(mode),
		mana,
		at,
		teamHold and "team" or "-"
	)
	return true
end

return HoldPoke
