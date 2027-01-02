-- Chain Frost coming at the team (#543): found by the cast callback and the modifiers it leaves, answered by how
-- many units share its bounces. The outpost mode's desire asks ChainFrost.Consider(bot).
--
-- Game files (scripts/npc/heroes/npc_dota_hero_lich.txt and resource/localization/abilities_english.txt, extraction
-- of 2026-12-11): lich_chain_frost is a unit-targeted spell on an enemy hero or creep, cast range 750, cast point
-- 0.3, 250 / 375 / 500 damage + 20 per jump, 10 jumps, jump range 550, orb speed 1050 to the first target and 850
-- between bounces. Every unit it hits carries modifier_lich_chainfrost_slow for 2.5 s. When no next target is in
-- range the last unit hit carries modifier_lich_chainfrost_frostbound for 2 s ("Chain Frost will continue its
-- bounces if another target comes into range"; live in the current patch: maintainer, 2027-01-01). Level 25 talent
-- special_bonus_unique_lich_5: no jump limit. It does not pierce debuff immunity.
--
-- Before (until 2027-01): the outpost mode read the incoming projectiles of every allied hero within 700 on each
-- desire call. That read leaks Lua memory in the engine for every projectile it returns (ValveSoftware/
-- Dota2-Gameplay#38539; 26 to 28% of a team's leaking entries in game 356), it saw heroes only, and it sent every
-- bot with one ally near away, however many units shared the bounces.
-- Three headless games with a Lich (2027-01-01): the callback reported 45 casts with the target's exact position,
-- and none of the 202 lines of the projectile rule came without a callback 0.0 to 2.2 s before it; no hero carried
-- the slow yet when the projectile rule first fired in 28 of 29 bursts. So the callback tells before the first hit
-- and the modifiers tell where the orb is afterwards.
--
-- The rule (maintainer, 2027-01-01: "can we instead detect if enemy is casting chain frost whichever the target,
-- retreat or scatter to make space minimalizing bounces", "chain frost with small number of bounces will not hurt
-- much if we share the bounces to many units. unless unlimited bounces talent"; decided: "agree to all"):
--   A bot leaves the bounce range when the orb is on a unit near it (the cast's target in the first CAST_WINDOW
--   seconds, then any allied unit with the slow or Frostbound within WATCH_RANGE) and fewer than CROWD other allied
--   units are within the bounce range, or the caster has the unlimited talent (read from the caster; when it cannot
--   be read, a caster of level 25 counts as having it). With CROWD or more it stays: ten bounces over five units
--   are two hits each. The 2 s of Frostbound are covered: the carrier keeps its mark, so bots near it keep away.
--   The modifiers are looked for only while a Chain Frost is live (ACTIVE_AFTER_CAST seconds after a cast, and
--   ACTIVE_AFTER_MARK after the last mark seen), so a game without one pays a comparison per desire call.
--   Our own Lich's cast arms the same window with no target: a reflected or stolen orb then shows by its marks.
--
-- Lines:
--   [SHy-PROJ] t= <radiant|dire> chain-frost-cast caster= team=<enemy|own|unknown> loc=<x,y|-> nearest=<our hero
--              nearest to loc> dist= level=<caster's level|?> unlimited=<yes|no|?>
--   [SHy-OUTPOST] t= <hero> chain-frost-spread|chain-frost-stay why=<cast|slow|frostbound> rule=<few|unlimited|crowd>
--              heroes=<other allied heroes within the bounce range> creeps=<allied creeps within it> sinceCast=
--              slowed= frostbound=<allied heroes within WATCH_RANGE, the bot included, with each mark> creepSlowed=
--              creepFrostbound= level= unlimited=      at most once per 2 s per bot
--   [SHy-PROJ] t= <radiant|dire> chain-frost-result cast= heroes=<our heroes that carried the slow> maxHeroes=
--              heroSeconds=<hero seconds of slow> maxCreeps= frostbound=<samples with a Frostbound carrier>
--              lasted=<s from the cast to the last mark seen> samples=      what the cast did to the team
--   [SHy-PROJ] t= <hero> chain-frost-own-cast cooldown=      this bot's own Chain Frost went on cooldown
--   [SHy-OUTPOST] t= <hero> chain-frost-moved rule= after=<s since the spread decision> moved=<units from where
--       it stood> allyDist0= allyDist1=<its nearest other allied hero at the decision and now> gain=<the second
--       minus the first> slowed=<yes|no: the bot carries the slow now>      did the bot step away from its allies?
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

local ChainFrost = {}

ChainFrost.SPELL = "lich_chain_frost"
ChainFrost.SLOW = "modifier_lich_chainfrost_slow"
ChainFrost.BOUND = "modifier_lich_chainfrost_frostbound"
ChainFrost.UNLIMITED_TALENT = "special_bonus_unique_lich_5"
ChainFrost.UNLIMITED_LEVEL = 25
ChainFrost.BOUNCE_RANGE = GameValues.Get(ChainFrost.SPELL, "jump_range") or 550
ChainFrost.WATCH_RANGE = ChainFrost.BOUNCE_RANGE + 150 -- a unit can step into range while the orb flies
ChainFrost.CROWD = 4 -- other allied units within the bounce range from which a bot stays
-- Cast point 0.3 s and 750 at 1050 a second: the orb reaches its first target within about a second of the cast.
ChainFrost.CAST_WINDOW = 1.5
ChainFrost.ACTIVE_AFTER_CAST = 12 -- the longest burst of the three games lasted 8.4 s
ChainFrost.ACTIVE_AFTER_MARK = 3 -- the slow lasts 2.5 s, Frostbound 2 s
ChainFrost.CAST_KEPT = 30 -- seconds a cast is remembered for sinceCast=
ChainFrost.RESULT_AFTER = 4 -- seconds without a mark before a cast's result prints
ChainFrost.MOVED_AFTER = 2 -- seconds after a spread decision the bot's distance to its nearest ally is read again
ChainFrost.MOVED_KEPT = 5 -- seconds a decision waits for that reading (a dead bot's desire is not asked)
ChainFrost.TARGET_WITHIN = 100 -- the callback's spot was exactly a hero's position in 45 of 45 casts

local logOn = nil
local listening = false
local lastCast = nil -- { at, x, y, caster, side, target, level, unlimited }
local activeUntil = nil
local result = nil

local function LogOn()
	if logOn == nil then
		local ok, overrides = pcall(require, GetScriptDirectory() .. "/lib/systems/global_overrides")
		logOn = ok and type(overrides) == "table" and overrides.DebugLogOn ~= nil and overrides.DebugLogOn() == true
	end
	return logOn
end

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

local function TeamName(team)
	return team == TEAM_RADIANT and "radiant" or "dire"
end

-- Pure: tests read it. `cast` is what EnemySpells.AddCastListener hands over. Returns { x, y, caster, side } for a
-- Chain Frost (x and y nil when the callback gave no location), nil for another spell. side: "enemy", "own", or
-- "unknown" when the callback could not read the caster's team.
function ChainFrost.CastOf(cast, ourTeam)
	if type(cast) ~= "table" or cast.spell ~= ChainFrost.SPELL then
		return nil
	end
	local x, y = nil, nil
	local location = cast.location
	if location ~= nil then
		local ok = pcall(function()
			x, y = location.x, location.y
		end)
		if not ok or type(x) ~= "number" or type(y) ~= "number" then
			x, y = nil, nil
		end
	end
	local caster = "?"
	if type(cast.heroName) == "string" then
		caster = (string.gsub(cast.heroName, "npc_dota_hero_", ""))
	end
	local side = "unknown"
	if cast.team ~= nil then
		side = cast.team == ourTeam and "own" or "enemy"
	end
	return { x = x, y = y, caster = caster, side = side }
end

-- Pure: tests read it. Whether the caster's orb has no jump limit: the talent as read, else its level.
function ChainFrost.Unlimited(level, unlimited)
	if unlimited ~= nil then
		return unlimited == true
	end
	return type(level) == "number" and level >= ChainFrost.UNLIMITED_LEVEL
end

-- Pure: tests read it. What a bot does about a Chain Frost.
--   o.immune     the bot cannot be hit (debuff immune)
--   o.why        how the orb was found near the bot ("cast", "slow", "frostbound"), nil when it was not
--   o.others     other allied units within the bounce range of the bot (heroes and creeps)
--   o.level, o.unlimited  the caster's level and talent as read (nil: not read)
-- Returns "leave" or "stay" with the rule that decided ("unlimited", "few", "crowd"), or nil when there is nothing
-- to answer (no orb near, immune, or nobody to bounce to).
function ChainFrost.Decide(o)
	if o.immune or o.why == nil or (o.others or 0) <= 0 then
		return nil, nil
	end
	if ChainFrost.Unlimited(o.level, o.unlimited) then
		return "leave", "unlimited"
	end
	if o.others < ChainFrost.CROWD then
		return "leave", "few"
	end
	return "stay", "crowd"
end

-- Pure: tests read it. How many living units of `units` that `near(unit)` accepts carry the slow, and how many
-- Frostbound. A unit that cannot be read is skipped. `names` (optional) gets the unit name of every slowed one.
function ChainFrost.CountMarks(units, near, names)
	local slowed, bound = 0, 0
	for _, unit in pairs(units or {}) do
		pcall(function()
			if unit ~= nil and not unit:IsNull() and unit:IsAlive() and near(unit) then
				if unit:HasModifier(ChainFrost.SLOW) then
					slowed = slowed + 1
					if names ~= nil then
						names[unit:GetUnitName()] = true
					end
				end
				if unit:HasModifier(ChainFrost.BOUND) then
					bound = bound + 1
				end
			end
		end)
	end
	return slowed, bound
end

local function Always()
	return true
end

-- Allied creeps and other units (lane creeps, summons; illusions are in the hero list).
local function CountCreepMarks(near)
	local creeps, creepBound = ChainFrost.CountMarks(GetUnitList(UNIT_LIST_ALLIED_CREEPS), near)
	local others, otherBound = ChainFrost.CountMarks(GetUnitList(UNIT_LIST_ALLIED_OTHER), near)
	return creeps + others, creepBound + otherBound
end

local function LevelText(level)
	return type(level) == "number" and string.format("%d", level) or "?"
end

local function TalentText(unlimited)
	if unlimited == nil then
		return "?"
	end
	return unlimited and "yes" or "no"
end

-- Pure: tests read it.
function ChainFrost.FormatCast(now, teamName, found, nearest, nearestDist, level, unlimited)
	return string.format(
		"[SHy-PROJ] t=%.1f %s chain-frost-cast caster=%s team=%s loc=%s nearest=%s dist=%d level=%s unlimited=%s",
		now,
		teamName,
		found.caster,
		found.side or "unknown",
		found.x ~= nil and string.format("%d,%d", math.floor(found.x), math.floor(found.y)) or "-",
		nearest or "-",
		nearestDist or -1,
		LevelText(level),
		TalentText(unlimited)
	)
end

-- Pure: tests read it.
function ChainFrost.FormatResult(now, teamName, r)
	local heroes = 0
	for _ in pairs(r.names) do
		heroes = heroes + 1
	end
	return string.format(
		"[SHy-PROJ] t=%.1f %s chain-frost-result cast=%.1f heroes=%d maxHeroes=%d heroSeconds=%.1f maxCreeps=%d"
			.. " frostbound=%d lasted=%.1f samples=%d",
		now,
		teamName,
		r.castAt,
		heroes,
		r.maxHeroes,
		r.heroSeconds,
		r.maxCreeps,
		r.bound,
		(r.carrierAt or r.castAt) - r.castAt,
		r.samples
	)
end

-- Pure: tests read it. `m` holds the fields of the line.
function ChainFrost.FormatMoved(now, heroName, m)
	return string.format(
		"[SHy-OUTPOST] t=%.0f %s chain-frost-moved rule=%s after=%.1f moved=%d allyDist0=%d allyDist1=%d"
			.. " gain=%d slowed=%s",
		now,
		heroName,
		tostring(m.rule),
		m.after,
		m.moved,
		m.allyDist0,
		m.allyDist1,
		m.allyDist1 - m.allyDist0,
		m.slowed and "yes" or "no"
	)
end

-- Pure: tests read it. `d` holds the fields of the decision line.
function ChainFrost.FormatDecision(now, heroName, verdict, d)
	return string.format(
		"[SHy-OUTPOST] t=%.0f %s %s why=%s rule=%s heroes=%d creeps=%d sinceCast=%s slowed=%d frostbound=%d"
			.. " creepSlowed=%d creepFrostbound=%d level=%s unlimited=%s",
		now,
		heroName,
		verdict == "leave" and "chain-frost-spread" or "chain-frost-stay",
		d.why,
		d.rule,
		d.heroes,
		d.creeps,
		d.sinceCast ~= nil and string.format("%.1f", d.sinceCast) or "-",
		d.slowed,
		d.frostbound,
		d.creepSlowed,
		d.creepFrostbound,
		LevelText(d.level),
		TalentText(d.unlimited)
	)
end

local function CloseResult(now, team)
	if result == nil then
		return
	end
	local closed = result
	result = nil
	pcall(function()
		print(ChainFrost.FormatResult(now, TeamName(team), closed))
	end)
end

local function OnCast(cast)
	local team = GetTeam()
	local found = ChainFrost.CastOf(cast, team)
	if found == nil then
		return
	end
	local now = DotaTime()
	activeUntil = now + ChainFrost.ACTIVE_AFTER_CAST
	if found.side == "own" then
		-- Our own Lich: nothing flies at us unless an enemy reflects or steals it, and then the marks show it.
		return
	end
	local level, unlimited = nil, nil
	pcall(function()
		level = cast.caster:GetLevel()
	end)
	pcall(function()
		local talent = cast.caster:GetAbilityByName(ChainFrost.UNLIMITED_TALENT)
		if talent ~= nil then
			unlimited = talent:IsTrained() == true
		end
	end)
	-- The callback's spot is the target's position: the allied hero standing there is the first unit hit.
	local nearest, nearestDist = nil, nil
	if found.x ~= nil then
		pcall(function()
			local spot = Vector(found.x, found.y, 0)
			for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
				if ally ~= nil and not ally:IsNull() and ally:IsAlive() then
					local dist = GetUnitToLocationDistance(ally, spot)
					if nearestDist == nil or dist < nearestDist then
						nearest, nearestDist = ally, math.floor(dist)
					end
				end
			end
		end)
	end
	lastCast = {
		at = now,
		x = found.x,
		y = found.y,
		caster = found.caster,
		side = found.side,
		target = nearestDist ~= nil and nearestDist <= ChainFrost.TARGET_WITHIN and nearest or nil,
		level = level,
		unlimited = unlimited,
	}
	if not LogOn() then
		return
	end
	CloseResult(now, team)
	result = { castAt = now, lastAt = now, names = {}, maxHeroes = 0, heroSeconds = 0, maxCreeps = 0, bound = 0 }
	result.samples = 0
	pcall(function()
		print(
			ChainFrost.FormatCast(
				now,
				TeamName(team),
				found,
				nearest ~= nil and ShortName(nearest) or nil,
				nearestDist,
				level,
				unlimited
			)
		)
	end)
end

-- Adds the listener once per team's Lua state (the shared cast callback of enemy_spell_tracker.lua).
function ChainFrost.Listen()
	if listening then
		return
	end
	listening = true
	local ok, EnemySpells = pcall(require, GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
	if ok and type(EnemySpells) == "table" and EnemySpells.AddCastListener ~= nil then
		pcall(EnemySpells.AddCastListener, OnCast)
	end
end

-- Seconds since the last Chain Frost the callback reported, nil when there was none in CAST_KEPT seconds.
function ChainFrost.SinceCast(now)
	if lastCast == nil or now < lastCast.at or now - lastCast.at > ChainFrost.CAST_KEPT then
		return nil
	end
	return now - lastCast.at
end

-- This bot's own Chain Frost going on cooldown: a count of casts that does not come from the cast callback, to
-- compare the other team's chain-frost-cast lines with.
local function WatchOwnCast(bot, now)
	if bot._chainFrostOwnAsked == nil then
		bot._chainFrostOwnAsked = true
		pcall(function()
			bot._chainFrostOwn = bot:GetAbilityByName(ChainFrost.SPELL)
		end)
	end
	local ability = bot._chainFrostOwn
	if ability == nil then
		return
	end
	pcall(function()
		local cooldown = ability:GetCooldownTimeRemaining()
		local last = bot._chainFrostOwnCooldown or 0
		bot._chainFrostOwnCooldown = cooldown
		if cooldown > last + 1 then
			print(
				string.format("[SHy-PROJ] t=%.1f %s chain-frost-own-cast cooldown=%.1f", now, ShortName(bot), cooldown)
			)
		end
	end)
end

-- What the cast being followed did to the team, sampled at most every 0.1 s (log only).
local function Track(bot, now)
	if not LogOn() then
		return
	end
	WatchOwnCast(bot, now)
	local r = result
	if r == nil or now - r.lastAt < 0.1 then
		return
	end
	local step = math.min(now - r.lastAt, 0.5)
	r.lastAt = now
	r.samples = r.samples + 1
	local heroes, heroBound = ChainFrost.CountMarks(GetUnitList(UNIT_LIST_ALLIED_HEROES), Always, r.names)
	local creeps, creepBound = CountCreepMarks(Always)
	r.heroSeconds = r.heroSeconds + heroes * step
	r.maxHeroes = math.max(r.maxHeroes, heroes)
	r.maxCreeps = math.max(r.maxCreeps, creeps)
	if heroBound + creepBound > 0 then
		r.bound = r.bound + 1
	end
	if heroes + creeps + heroBound + creepBound > 0 then
		r.carrierAt = now
	end
	if now - (r.carrierAt or r.castAt) >= ChainFrost.RESULT_AFTER then
		CloseResult(now, GetTeam())
	end
end

-- The bot's nearest other living allied hero: the distance, -1 when there is none.
local function NearestAllyDistance(bot)
	local nearest = -1
	for _, ally in pairs(GetUnitList(UNIT_LIST_ALLIED_HEROES) or {}) do
		pcall(function()
			if ally ~= nil and ally ~= bot and not ally:IsNull() and ally:IsAlive() then
				local distance = GetUnitToUnitDistance(bot, ally)
				if nearest < 0 or distance < nearest then
					nearest = distance
				end
			end
		end)
	end
	return nearest
end

-- [SHy-OUTPOST] chain-frost-moved: the spread decision is a desire, and a desire is not a step. MOVED_AFTER seconds
-- after a bot was told to leave, its distance to its nearest ally is read again, so a log shows the stepping apart.
local function WatchMove(bot, now)
	local m = bot._chainFrostMove
	if m == nil then
		return
	end
	if now < m.at or now - m.at > ChainFrost.MOVED_KEPT then
		bot._chainFrostMove = nil
		return
	end
	if now - m.at < ChainFrost.MOVED_AFTER then
		return
	end
	bot._chainFrostMove = nil
	local allyDist = NearestAllyDistance(bot)
	if m.allyDist < 0 or allyDist < 0 then
		return
	end
	print(ChainFrost.FormatMoved(now, ShortName(bot), {
		rule = m.rule,
		after = now - m.at,
		moved = GetUnitToLocationDistance(bot, Vector(m.x, m.y, 0)),
		allyDist0 = m.allyDist,
		allyDist1 = allyDist,
		slowed = bot:HasModifier(ChainFrost.SLOW),
	}))
end

-- The orb near this bot, and what to do about it. Raises when the engine refuses a call: the caller answers false.
local function Evaluate(bot, now)
	local watch = ChainFrost.WATCH_RANGE
	local why, otherCarrier = nil, false
	-- The orb in flight to its first target.
	local cast = lastCast
	if cast ~= nil and now >= cast.at and now - cast.at <= ChainFrost.CAST_WINDOW then
		local target = cast.target
		if target ~= nil and not target:IsNull() and target:IsAlive() then
			if target == bot then
				why = "cast"
			elseif GetUnitToUnitDistance(bot, target) <= watch then
				why, otherCarrier = "cast", true
			end
		elseif cast.x ~= nil and GetUnitToLocationDistance(bot, Vector(cast.x, cast.y, 0)) <= watch then
			-- Aimed at a creep, or the hero it was aimed at is gone: the spot still tells where the orb lands.
			why, otherCarrier = "cast", true
		end
	end
	-- The orb bouncing: the marks on allied units near the bot.
	local function near(unit)
		return unit ~= bot and GetUnitToUnitDistance(bot, unit) <= watch
	end
	local slowed, bound = ChainFrost.CountMarks(GetUnitList(UNIT_LIST_ALLIED_HEROES), near)
	local creepSlowed, creepBound = CountCreepMarks(near)
	local selfSlowed = bot:HasModifier(ChainFrost.SLOW)
	local selfBound = bot:HasModifier(ChainFrost.BOUND)
	local othersMarked = slowed + bound + creepSlowed + creepBound > 0
	if othersMarked or selfSlowed or selfBound then
		activeUntil = math.max(activeUntil or now, now + ChainFrost.ACTIVE_AFTER_MARK)
		if why == nil then
			why = (bound + creepBound > 0 or selfBound) and "frostbound" or "slow"
		end
		otherCarrier = otherCarrier or othersMarked
	end
	if why == nil then
		return false
	end
	-- The units that share the bounces with the bot.
	local heroes = 0
	for _, ally in pairs(bot:GetNearbyHeroes(ChainFrost.BOUNCE_RANGE, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot and ally:IsAlive() then
			heroes = heroes + 1
		end
	end
	local creeps = #(bot:GetNearbyCreeps(ChainFrost.BOUNCE_RANGE, false) or {})
	local others = heroes + creeps
	if others == 0 and otherCarrier then
		-- A unit with the orb between the bounce range and WATCH_RANGE: the bot does not walk towards it.
		others = 1
	end
	local immune = bot:IsMagicImmune() or bot:HasModifier("modifier_black_king_bar_immune")
	-- The talent as read: true, false or nil (not read). "cast.unlimited or nil" made a read "not taken" unread, and
	-- a caster of level 25 and more then counted as unlimited (found in the first games of the rule, 2027-01-02).
	local castLevel, castUnlimited = nil, nil
	if cast ~= nil then
		castLevel, castUnlimited = cast.level, cast.unlimited
	end
	local verdict, rule = ChainFrost.Decide({
		immune = immune,
		why = why,
		others = others,
		level = castLevel,
		unlimited = castUnlimited,
	})
	if verdict == nil then
		return false
	end
	if verdict == "leave" and bot._chainFrostMove == nil and LogOn() then
		local spot = bot:GetLocation()
		bot._chainFrostMove = { at = now, x = spot.x, y = spot.y, allyDist = NearestAllyDistance(bot), rule = rule }
	end
	if LogOn() and now - (bot._chainFrostLogAt or -100) >= 2 then
		bot._chainFrostLogAt = now
		pcall(function()
			print(ChainFrost.FormatDecision(now, ShortName(bot), verdict, {
				why = why,
				rule = rule,
				heroes = heroes,
				creeps = creeps,
				sinceCast = ChainFrost.SinceCast(now),
				slowed = slowed + (selfSlowed and 1 or 0),
				frostbound = bound + (selfBound and 1 or 0),
				creepSlowed = creepSlowed,
				creepFrostbound = creepBound,
				level = castLevel,
				unlimited = castUnlimited,
			}))
		end)
	end
	return verdict == "leave"
end

-- True when the bot should leave the bounce range now. Called from the outpost mode's desire of a living hero.
function ChainFrost.Consider(bot)
	ChainFrost.Listen()
	local now = DotaTime()
	pcall(Track, bot, now)
	pcall(WatchMove, bot, now)
	if activeUntil == nil or now > activeUntil then
		return false
	end
	-- The clock steps back when the pre-game starts: what was kept is from before.
	if lastCast ~= nil and now < lastCast.at then
		lastCast, activeUntil, result = nil, nil, nil
		return false
	end
	local ok, leave = pcall(Evaluate, bot, now)
	return ok and leave == true
end

return ChainFrost
