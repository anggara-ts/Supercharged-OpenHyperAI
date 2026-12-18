-- Dev-only full-game profiler. NOT required by anything on main; a measurement branch requires it
-- from ability_item_usage_generic.lua. It does NOT amplify calls: the game runs normally and the
-- log shows which item rule / mode is expensive in a real late-game push or teamfight.
--
-- [SHy-ITEMPROF] window lines every 10 s: top item rules (ms / calls) and the modes seen.
-- [SHy-ITEMPROF] spike lines when one item-rule call exceeds 0.25 ms (at most 2 per item per window).
-- Combine with the engine's [SHy-PERF] / [SHy-PERFSUM] (per think, parts, detail) and [SHy-MEM]
-- (Lua memory once per minute) already in the game log.
--
-- This file lives in bots/dev/: tools/export-bots.js copies it for a test game and leaves it out of
-- a Workshop copy. No build that requires this file may be exported for the Workshop.
local Profile = {}

local WINDOW = 10 -- seconds of game time between window lines
local SPIKE_AT = 0.00025 -- seconds for one item-rule call to be called out
local SPIKE_LIMIT = 2 -- per item per window

local byBot = setmetatable({}, { __mode = "k" })
local timing = false -- aliases delegate to a base rule; time the outer call only

local function Clock()
	return type(RealTime) == "function" and RealTime() or nil
end

local function HeroName(bot)
	local ok, name = pcall(function()
		return string.gsub(bot:GetUnitName(), "npc_dota_", "")
	end)
	return ok and name or "-"
end

local function ModeName(mode)
	local names = {}
	local function put(key, text)
		if key ~= nil then
			names[key] = text
		end
	end
	put(BOT_MODE_NONE, "none")
	put(BOT_MODE_LANING, "laning")
	put(BOT_MODE_ATTACK, "attack")
	put(BOT_MODE_ROAM, "roam")
	put(BOT_MODE_RETREAT, "retreat")
	put(BOT_MODE_SECRET_SHOP, "secret_shop")
	put(BOT_MODE_SIDE_SHOP, "side_shop")
	put(BOT_MODE_PUSH_TOWER_TOP, "push_top")
	put(BOT_MODE_PUSH_TOWER_MID, "push_mid")
	put(BOT_MODE_PUSH_TOWER_BOT, "push_bot")
	put(BOT_MODE_DEFEND_TOWER_TOP, "defend_top")
	put(BOT_MODE_DEFEND_TOWER_MID, "defend_mid")
	put(BOT_MODE_DEFEND_TOWER_BOT, "defend_bot")
	put(BOT_MODE_ASSEMBLE, "assemble")
	put(BOT_MODE_TEAM_ROAM, "team_roam")
	put(BOT_MODE_FARM, "farm")
	put(BOT_MODE_DEFEND_ALLY, "defend_ally")
	put(BOT_MODE_EVASIVE_MANEUVERS, "evasive")
	put(BOT_MODE_ROSHAN, "roshan")
	put(BOT_MODE_ITEM, "item")
	put(BOT_MODE_WARD, "ward")
	put(BOT_MODE_RUNE, "rune")
	if BOT_MODE_WATCHER ~= nil and mode == BOT_MODE_WATCHER then
		return "watcher"
	end
	if BOT_MODE_WISDOM_SHRINE ~= nil and mode == BOT_MODE_WISDOM_SHRINE then
		return "wisdom"
	end
	if BOT_MODE_LOTUS_POOL ~= nil and mode == BOT_MODE_LOTUS_POOL then
		return "lotus"
	end
	return names[mode] or ("mode" .. tostring(mode))
end

local function State(bot)
	local state = byBot[bot]
	if state == nil then
		state = { items = {}, spikes = {}, modes = {}, nextAt = nil, win = 0 }
		byBot[bot] = state
	end
	return state
end

local function Emit(text)
	pcall(print, text)
end

-- Wrap every item rule once per bot. Perf.WrapDetailIn is applied by the caller before this;
-- our wrapper is outermost, so it measures the whole rule including the detail wrapper.
function Profile.WrapItems(Usage)
	if type(Usage) ~= "table" or type(Usage.ConsiderItemDesire) ~= "table" then
		return
	end
	for itemName, fn in pairs(Usage.ConsiderItemDesire) do
		if type(fn) == "function" then
			Usage.ConsiderItemDesire[itemName] = function(item)
				if timing then
					return fn(item)
				end
				timing = true
				local startedAt = Clock()
				local result = { pcall(fn, item) }
				local elapsed = startedAt ~= nil and (Clock() - startedAt) or 0
				timing = false
				local bot = GetBot()
				if bot ~= nil then
					local state = State(bot)
					local acc = state.items[itemName] or { sec = 0, calls = 0 }
					acc.sec = acc.sec + elapsed
					acc.calls = acc.calls + 1
					state.items[itemName] = acc
					if elapsed >= SPIKE_AT then
						local n = state.spikes[itemName] or 0
						if n < SPIKE_LIMIT then
							state.spikes[itemName] = n + 1
							local ok, now = pcall(DotaTime)
							Emit(
								string.format(
									"[SHy-ITEMPROF] t=%.0f %s spike item=%s ms=%.2f mode=%s",
									ok and now or 0,
									HeroName(bot),
									itemName,
									elapsed * 1000,
									ModeName(bot:GetActiveMode())
								)
							)
						end
					end
				end
				if not result[1] then
					error(result[2], 0)
				end
				return unpack(result, 2)
			end
		end
	end
end

local function FinishWindow(bot, now, win)
	local state = State(bot)
	local list = {}
	for name, acc in pairs(state.items) do
		list[#list + 1] = { name, acc.sec, acc.calls }
	end
	table.sort(list, function(a, b)
		return a[2] > b[2]
	end)
	local top = {}
	for i = 1, math.min(8, #list) do
		top[#top + 1] = string.format("%s=%.1fms/%d", list[i][1], list[i][2] * 1000, list[i][3])
	end
	local modes = {}
	for name, count in pairs(state.modes) do
		modes[#modes + 1] = { name, count }
	end
	table.sort(modes, function(a, b)
		return a[2] > b[2]
	end)
	local modeText = {}
	for i = 1, math.min(5, #modes) do
		modeText[#modeText + 1] = string.format("%s:%d", modes[i][1], modes[i][2])
	end
	Emit(
		string.format(
			"[SHy-ITEMPROF] t=%.0f %s win=%d top=%s modes=%s",
			now,
			HeroName(bot),
			win,
			#top > 0 and table.concat(top, ",") or "-",
			#modeText > 0 and table.concat(modeText, ",") or "-"
		)
	)
	state.items, state.spikes, state.modes = {}, {}, {}
end

function Profile.Tick(bot)
	if bot == nil then
		return
	end
	local ok, now = pcall(DotaTime)
	if not ok or type(now) ~= "number" then
		return
	end
	local state = State(bot)
	local mode = ModeName(bot:GetActiveMode())
	state.modes[mode] = (state.modes[mode] or 0) + 1
	if state.nextAt == nil then
		state.nextAt = now + WINDOW
		return
	end
	if now >= state.nextAt then
		state.win = state.win + 1
		FinishWindow(bot, now, state.win)
		state.nextAt = now + WINDOW
	end
end

return Profile
