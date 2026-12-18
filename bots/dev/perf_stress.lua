-- Dev-only benchmark harness. NOT required by anything on main; a measurement branch requires it
-- from ability_item_usage_generic.lua and calls Stress.Tick once per frame at the top of ItemUsageThink.
--
-- What it does: in a fixed game-time window, one bot per frame calls a single function 100 times
-- (the real work, with the function's own throttle/cache bypassed where it has one), times the
-- whole batch with RealTime(), and prints [SHy-STRESS] start/end lines with ms per call. The game
-- still runs normally, so a drop in FPS over a window is the same cost seen as wall-clock time.
--
-- Console noise: MatchTrace.Event/Markers are no-ops while a batch runs (restored immediately), so
-- a 100x MatchTrace.Tick does its state work without flooding the console with 100 trace lines.
--
-- This file lives in bots/dev/: tools/export-bots.js copies it for a test game and leaves it out of
-- a Workshop copy. No build that requires this file may be exported for the Workshop.
local Stress = {}

local CALLS_PER_FRAME = 100

-- Optional: this branch may predate a module. A missing module logs one line and its window measures
-- nothing, instead of timing the failure path.
local function Load(path)
	local ok, mod = pcall(require, GetScriptDirectory() .. path)
	if not ok then
		pcall(print, "[SHy-STRESS] missing module " .. path)
		return nil
	end
	return mod
end

local Fu = Load("/lib/func_utils")
local MatchTrace = Load("/lib/systems/match_trace")
local ChargeTracker = Load("/lib/systems/charge_tracker")
local AeonHold = Load("/lib/systems/aeon_hold")
local SpecialUnits = Load("/lib/hero/special_units")
local Dispel = Load("/lib/systems/dispel")
local HoldPoke = Load("/lib/systems/hold_poke")
local WalkHit = Load("/lib/systems/walk_hit")
local LastHitOverlay = Load("/lib/systems/last_hit_overlay")
local LastHitTiming = Load("/lib/systems/last_hit_timing")

local function Now()
	local ok, t = pcall(DotaTime)
	return ok and type(t) == "number" and t or 0
end

local function Frame()
	local ok, t = pcall(GameTime)
	return ok and type(t) == "number" and t or 0
end

local function Clock()
	return type(RealTime) == "function" and RealTime() or nil
end

local function HeroName()
	local name = "-"
	pcall(function()
		name = string.gsub(GetBot():GetUnitName(), "npc_dota_", "")
	end)
	return name
end

local function Emit(text)
	pcall(print, text)
end

local function Repeat(n, fn)
	for _ = 1, n do
		pcall(fn)
	end
end

-- Each spec owns one game-time window. `run` does CALLS_PER_FRAME real calls (bypass below).
-- A nil `run` is a quiet baseline window: nothing is called, but the frame is still counted.
local specs = {
	{ name = "baseline-pre", from = -25, to = -5, run = nil },
	{
		name = "GetNearbyHeroes",
		from = 0,
		to = 5,
		run = function(bot)
			if Fu == nil then
				return
			end
			-- The engine call repeats on every call; only the validity filter is frame-cached.
			Repeat(CALLS_PER_FRAME, function()
				Fu.GetNearbyHeroes(bot, 1600, true, BOT_MODE_NONE)
			end)
		end,
	},
	{
		name = "IsModeTurbo",
		from = 5,
		to = 10,
		run = function()
			if Fu == nil then
				return
			end
			-- IsModeTurbo caches per GameTime frame. The dev branch exposes a reset so all 100
			-- calls scan the allied units again instead of returning a cached boolean 99 times.
			Repeat(CALLS_PER_FRAME, function()
				if Fu.ResetTurboCacheForBenchmark ~= nil then
					Fu.ResetTurboCacheForBenchmark()
				end
				Fu.IsModeTurbo()
			end)
		end,
	},
	{
		name = "MatchTrace.Tick",
		from = 10,
		to = 15,
		run = function(bot)
			if MatchTrace == nil then
				return
			end
			-- Its own nextTick gate would no-op 99 of 100 calls; clear it each time.
			Repeat(CALLS_PER_FRAME, function()
				if bot._trace ~= nil then
					bot._trace.nextTick = 0
				end
				MatchTrace.Tick(bot)
			end)
		end,
	},
	{
		name = "ChargeTracker.Tick",
		from = 15,
		to = 20,
		run = function(bot)
			if ChargeTracker == nil then
				return
			end
			Repeat(CALLS_PER_FRAME, function()
				ChargeTracker.Tick(bot)
			end)
		end,
	},
	{
		name = "AeonHold.Track",
		from = 20,
		to = 25,
		run = function(bot)
			if AeonHold == nil then
				return
			end
			Repeat(CALLS_PER_FRAME, function()
				AeonHold.Track(bot)
			end)
		end,
	},
	{
		name = "Dispel",
		from = 25,
		to = 30,
		run = function(bot)
			if Dispel == nil then
				return
			end
			Repeat(CALLS_PER_FRAME, function()
				Dispel.ShouldMantaDodge(bot)
			end)
			Repeat(CALLS_PER_FRAME, function()
				Dispel.ShouldUseSelfDispelItem(bot)
			end)
			Repeat(CALLS_PER_FRAME, function()
				Dispel.ShouldUseAllyDispelItem(bot)
			end)
		end,
		perFrame = CALLS_PER_FRAME * 3,
	},
	{
		name = "TryKiteInAttack",
		from = 30,
		to = 35,
		run = function(bot)
			if SpecialUnits == nil then
				return
			end
			Repeat(CALLS_PER_FRAME, function()
				SpecialUnits.TryKiteInAttack(bot)
			end)
		end,
	},
	{
		name = "hold_poke.Think",
		from = 35,
		to = 40,
		run = function(bot)
			if HoldPoke == nil then
				return
			end
			Repeat(CALLS_PER_FRAME, function()
				HoldPoke.Think(bot)
			end)
		end,
	},
	{
		name = "walk_hit.Think",
		from = 40,
		to = 45,
		run = function(bot)
			if WalkHit == nil then
				return
			end
			Repeat(CALLS_PER_FRAME, function()
				WalkHit.Think(bot, false)
			end)
		end,
	},
	{
		name = "LastHitOverlay.Think",
		from = 45,
		to = 50,
		run = function(bot)
			if LastHitOverlay == nil then
				return
			end
			Repeat(CALLS_PER_FRAME, function()
				LastHitOverlay.Think(bot)
			end)
		end,
	},
	{
		name = "LastHitTiming.Tick",
		from = 50,
		to = 55,
		run = function(bot)
			if LastHitTiming == nil then
				return
			end
			Repeat(CALLS_PER_FRAME, function()
				LastHitTiming.Tick(bot)
			end)
		end,
	},
	{
		name = "ConsiderItems",
		from = 55,
		to = 60,
		run = function(bot, Usage)
			-- 100x amplification of the item loop also amplifies Perf.WrapDetailIn's per-item
			-- timing, so the detail= ranking in [SHy-PERF] becomes loud enough to read in 5s.
			if Usage == nil or Usage.ConsiderItems == nil then
				return
			end
			Repeat(CALLS_PER_FRAME, function()
				Usage.ConsiderItems()
			end)
		end,
	},
	{
		name = "SkillsComplement",
		from = 60,
		to = 65,
		run = function(bot, Usage, BotBuild)
			if BotBuild == nil or BotBuild.SkillsComplement == nil then
				return
			end
			Repeat(CALLS_PER_FRAME, function()
				BotBuild.SkillsComplement()
			end)
		end,
	},
	{ name = "baseline-post", from = 65, to = 80, run = nil },
}

local active = nil
local stats = nil
local lastFrame = nil

local function EmitDetail(bot, now)
	local perf = bot ~= nil and bot._perf or nil
	local detail = perf ~= nil and perf.detail or nil
	if type(detail) ~= "table" then
		return
	end
	local list = {}
	for name, sec in pairs(detail) do
		if type(sec) == "number" then
			list[#list + 1] = { name, sec }
		end
	end
	table.sort(list, function(a, b)
		return a[2] > b[2]
	end)
	local parts = {}
	for i = 1, math.min(12, #list) do
		parts[#parts + 1] = string.format("%s=%.1fms", list[i][1], list[i][2] * 1000)
	end
	Emit(
		string.format(
			"[SHy-STRESS] t=%.0f %s ITEM-DETAIL top=%s",
			now,
			HeroName(),
			#parts > 0 and table.concat(parts, ",") or "-"
		)
	)
end

local function Finish(now, bot)
	if active == nil or stats == nil then
		return
	end
	local perCall = stats.calls > 0 and (stats.ms * 1000000 / stats.calls) or 0
	Emit(
		string.format(
			"[SHy-STRESS] t=%.0f %s end fn=%s frames=%d calls=%d ms=%.1f us/call=%.1f maxFrameMs=%.1f",
			now,
			HeroName(),
			active.name,
			stats.frames,
			stats.calls,
			stats.ms * 1000,
			perCall,
			stats.maxMs * 1000
		)
	)
	if active.emitDetail then
		EmitDetail(bot, now)
	end
	active = nil
	stats = nil
end

function Stress.Tick(bot, Usage, BotBuild)
	if bot == nil then
		return
	end
	-- One bot per frame: the module is shared by the team's Lua state.
	local frame = Frame()
	if lastFrame == frame then
		return
	end
	lastFrame = frame
	local now = Now()

	local spec = nil
	for _, candidate in ipairs(specs) do
		if now >= candidate.from and now < candidate.to then
			spec = candidate
			break
		end
	end

	if spec == nil then
		Finish(now, bot)
		return
	end

	if active == nil or active.name ~= spec.name then
		Finish(now, bot)
		active = {
			name = spec.name,
			emitDetail = spec.name == "ConsiderItems",
		}
		stats = { frames = 0, calls = 0, ms = 0, maxMs = 0 }
		Emit(
			string.format(
				"[SHy-STRESS] t=%.0f %s start fn=%s from=%d to=%d callsPerFrame=%d",
				now,
				HeroName(),
				spec.name,
				spec.from,
				spec.to,
				spec.perFrame or CALLS_PER_FRAME
			)
		)
	end

	local startedAt = Clock()
	if spec.run ~= nil then
		-- Keep the batch from flooding the console with trace lines; the work still runs.
		local realEvent, realMarkers =
			MatchTrace ~= nil and MatchTrace.Event or nil, MatchTrace ~= nil and MatchTrace.Markers or nil
		if MatchTrace ~= nil then
			MatchTrace.Event = function() end
			MatchTrace.Markers = function() end
		end
		pcall(spec.run, bot, Usage, BotBuild)
		if MatchTrace ~= nil then
			MatchTrace.Event, MatchTrace.Markers = realEvent, realMarkers
		end
	end
	local elapsed = startedAt ~= nil and (Clock() - startedAt) or 0

	stats.frames = stats.frames + 1
	stats.calls = stats.calls + (spec.run ~= nil and (spec.perFrame or CALLS_PER_FRAME) or 0)
	stats.ms = stats.ms + elapsed
	stats.maxMs = math.max(stats.maxMs, elapsed)
end

return Stress
