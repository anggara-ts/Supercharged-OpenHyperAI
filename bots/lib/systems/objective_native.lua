-- Valve's own lotus pool and wisdom shrine modes, on trial behind a switch (#456; maintainer, 2026-12-16: "prepare to
-- test valve mode next game"). A script cannot see whether a pool holds a lotus or a shrine is active (game 020: pools
-- show no modifiers, shrines only modifier_invulnerable), so our modes walk over on the clock and stand to find out.
-- Valve's mode code runs in the engine and may see it. With Customize.LotusWisdom_Native_Trial = true,
-- mode_lotus_pool_generic.lua and mode_wisdom_shrine_generic.lua define no mode callbacks, so BOT_MODE_LOTUS_POOL (30)
-- and BOT_MODE_WISDOM_SHRINE (29) are the engine's; MapObjectives.ConsiderObjectiveDesire returns 0 and
-- MapObjectives.IsLotusContester false, so the rune mode's lotus / shrine walk (mode_rune_generic.lua) is off too.
-- This file only watches Valve's visits. With the switch off it does nothing.
--
-- Observe (every item think, ability_item_usage_generic.lua, next to the watcher observer):
--   [SHy-LOTUS|SHy-WISDOM] t= <hero> native-enter mode=lotus|wisdom des= at=x,y dist=   a visit starts (the active
--                          mode became 30 / 29); des= the active mode's desire, dist= to the nearest pool / shrine;
--   [SHy-LOTUS|SHy-WISDOM] t= <hero> native-exit mode= why=left|dead|switch secs= minDist= result=   the visit ended;
--                          result= lotus+N | xp+N | xp-lvlup | none (objective_native_rules.lua Result).
-- A visit lasts until the bot is out of the mode for GRACE (1 s), so a flip does not print a new pair.
local CustomLoader = require(GetScriptDirectory() .. "/lib/systems/custom_loader")
local Rules = require(GetScriptDirectory() .. "/lib/systems/objective_native_rules")

local M = {}

local LOTUS_MODE = BOT_MODE_LOTUS_POOL or 30
local WISDOM_MODE = BOT_MODE_WISDOM_SHRINE or 29

-- The switch: Customize.LotusWisdom_Native_Trial (bots/customize/general.lua), off unless exactly true.
function M.TrialOn()
	return CustomLoader ~= nil and CustomLoader.Enable ~= false and CustomLoader.LotusWisdom_Native_Trial == true
end
local trialOn = M.TrialOn()

local function Hero(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function Tag(kind)
	return kind == "wisdom" and "WISDOM" or "LOTUS"
end

-- The mode files print this once per bot as they load: native-trial=on|off.
function M.LogTrial(kind, bot)
	pcall(function()
		print(
			string.format(
				"[SHy-%s] t=%.0f %s native-trial=%s",
				Tag(kind),
				DotaTime(),
				Hero(bot),
				trialOn and "on" or "off"
			)
		)
	end)
end

local function Snapshot(bot)
	local MapObj = require(GetScriptDirectory() .. "/lib/systems/map_objectives")
	local okL, lotus = pcall(MapObj.LotusCharges, bot)
	local okN, needed = pcall(bot.GetXPNeededToLevel, bot)
	return {
		lotus = okL and lotus or 0,
		needed = okN and type(needed) == "number" and needed or nil,
		level = bot:GetLevel(),
	}
end

local function NearestDist(bot, kind)
	local MapObj = require(GetScriptDirectory() .. "/lib/systems/map_objectives")
	local ok, locs = pcall(kind == "wisdom" and MapObj.GetWisdomShrineLocations or MapObj.GetLotusPoolLocations)
	if not ok or locs == nil then
		return -1
	end
	local best = nil
	for _, loc in ipairs(locs) do
		local dist = GetUnitToLocationDistance(bot, loc)
		if best == nil or dist < best then
			best = dist
		end
	end
	return best or -1
end

local function Exit(bot, visit, why, now)
	local result = Rules.Result(visit.kind, visit.before, Snapshot(bot))
	pcall(function()
		print(
			string.format(
				"[SHy-%s] t=%.0f %s native-exit mode=%s why=%s secs=%.1f minDist=%d result=%s",
				Tag(visit.kind),
				now,
				Hero(bot),
				visit.kind,
				why or "-",
				now - visit.at,
				math.floor(visit.minDist or -1),
				result
			)
		)
	end)
	bot._objNativeVisit = nil
end

-- Every item think. Does nothing while the trial is off.
function M.Observe(bot)
	if not trialOn or bot == nil or not bot:IsHero() or bot:IsIllusion() then
		return
	end
	local now = DotaTime()
	local visit = bot._objNativeVisit
	local alive = bot:IsAlive()
	local kind = alive and Rules.Kind(bot:GetActiveMode(), LOTUS_MODE, WISDOM_MODE) or nil
	local act, why = Rules.Step({
		visitKind = visit ~= nil and visit.kind or nil,
		kind = kind,
		alive = alive,
		now = now,
		leftAt = visit ~= nil and visit.leftAt or nil,
	})
	if act == "enter" then
		local loc = bot:GetLocation()
		local dist = NearestDist(bot, kind)
		bot._objNativeVisit = { kind = kind, at = now, before = Snapshot(bot), minDist = dist }
		pcall(function()
			print(
				string.format(
					"[SHy-%s] t=%.0f %s native-enter mode=%s des=%.2f at=%d,%d dist=%d",
					Tag(kind),
					now,
					Hero(bot),
					kind,
					bot:GetActiveModeDesire() or 0,
					math.floor(loc.x),
					math.floor(loc.y),
					math.floor(dist)
				)
			)
		end)
	elseif act == "keep" then
		visit.leftAt = nil
		local dist = NearestDist(bot, visit.kind)
		if dist >= 0 and (visit.minDist == nil or visit.minDist < 0 or dist < visit.minDist) then
			visit.minDist = dist
		end
	elseif act == "away" then
		visit.leftAt = visit.leftAt or now
	elseif act == "exit" then
		Exit(bot, visit, why, now)
	end
end

return M
