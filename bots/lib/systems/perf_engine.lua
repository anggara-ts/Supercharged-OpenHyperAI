-- Engine work our scripts cause outside the timed calls (#543). A Valve-bot lobby on the same laptop stays at about
-- 16 ms of CPU per frame for 45 minutes; ours starts about 3 ms higher and adds about 5 ms more by minute 50, while
-- [SHy-PERFSUM] (bots/lib/systems/perf.lua, every in-game entry point) stays flat at 13-17 ms/s per bot. So what grows
-- runs after our calls return. This probe counts the suspects, once a minute for the team (one Lua state per team):
--   orders     the move / attack / cast orders our scripts give, by kind (the engine paths a move order later, outside
--              Perf.Wrap), and how many repeat the unit's last move or attack-move point within REPEAT_DIST
--   cb         time and calls inside the engine callbacks we install (cast and chat), which Perf.Wrap does not see
--   heap       Lua memory (collectgarbage("count")); gcOut / freedOutKb: collections that ran between our timed
--              calls (Lua memory lower at a call's start than at the last call's end) and what they freed;
--              allocOutKb: memory that grew between our calls
--   units      what the team sees on the map (GetUnitList(UNIT_LIST_ALL)), split into creeps, wards, mines, heroes,
--              buildings and the rest (summons, illusions, couriers)
-- Line: [SHy-PERFENG] t= <hero> team= span= orders=<per s> move= direct= amove= attack= cast= push= queue= same=<share
-- of point orders that repeat> cbMs=<per s> cbCalls=<per s> heap=<kb> units= creeps= wards= mines= heroes= other=
-- Installed only while the [SHy-*] console lines are on (global_overrides.lua DebugLogOn), so a Workshop copy pays
-- nothing.
local PerfEngine = { active = false }

PerfEngine.WINDOW = 60 -- seconds of game time per line
PerfEngine.REPEAT_DIST = 50 -- a point order this close to the unit's last one is a repeat

local counts = {}
local pointOrders, sameOrders = 0, 0
local cbSeconds, cbCalls = 0, 0
-- Lua memory change between two timed calls (perf.lua): a drop is a collection outside our calls, a rise is memory
-- allocated outside them (the engine's callback tables, other scripts).
local gcOut, freedOutKb, allocOutKb = 0, 0, 0
local since, nextAt = nil, nil
-- unit handle -> { x, y } of its last point order; weak keys, so a gone unit does not keep its entry.
local lastPoint = setmetatable({}, { __mode = "k" })

local function Count(kind)
	counts[kind] = (counts[kind] or 0) + 1
end

-- A point order (a Vector or a table with x / y) of unit: counted, and checked against the unit's last one.
local function Point(unit, loc)
	if loc == nil or type(loc.x) ~= "number" or type(loc.y) ~= "number" then
		return
	end
	pointOrders = pointOrders + 1
	local last = lastPoint[unit]
	if last ~= nil then
		local dx, dy = loc.x - last[1], loc.y - last[2]
		if dx * dx + dy * dy <= PerfEngine.REPEAT_DIST * PerfEngine.REPEAT_DIST then
			sameOrders = sameOrders + 1
		end
		last[1], last[2] = loc.x, loc.y
	else
		lastPoint[unit] = { loc.x, loc.y }
	end
end

-- Order methods of CDOTA_Bot_Script by kind; point = the order carries a location as its first argument.
local ORDERS = {
	{ "Action_MoveToLocation", "move", true },
	{ "Action_MoveDirectly", "direct", true },
	{ "Action_AttackMove", "amove", true },
	{ "Action_AttackUnit", "attack", false },
	{ "Action_UseAbility", "cast", false },
	{ "Action_UseAbilityOnEntity", "cast", false },
	{ "Action_UseAbilityOnLocation", "cast", false },
	{ "Action_UseAbilityOnTree", "cast", false },
	{ "ActionPush_MoveToLocation", "push", true },
	{ "ActionPush_MoveDirectly", "push", true },
	{ "ActionPush_AttackMove", "push", true },
	{ "ActionPush_AttackUnit", "push", false },
	{ "ActionPush_UseAbility", "push", false },
	{ "ActionPush_UseAbilityOnEntity", "push", false },
	{ "ActionPush_UseAbilityOnLocation", "push", false },
	{ "ActionQueue_MoveToLocation", "queue", true },
	{ "ActionQueue_MoveDirectly", "queue", true },
	{ "ActionQueue_AttackMove", "queue", true },
	{ "ActionQueue_AttackUnit", "queue", false },
	{ "ActionQueue_UseAbility", "queue", false },
	{ "ActionQueue_UseAbilityOnEntity", "queue", false },
	{ "ActionQueue_UseAbilityOnLocation", "queue", false },
}
PerfEngine.ORDERS = ORDERS

local function WrapOrder(class, name, kind, point)
	local okRead, original = pcall(function()
		return class[name]
	end)
	if not okRead then
		return false
	end
	if type(original) ~= "function" then
		return false
	end
	if point then
		class[name] = function(self, loc, ...)
			Count(kind)
			Point(self, loc)
			return original(self, loc, ...)
		end
	else
		class[name] = function(self, ...)
			Count(kind)
			return original(self, ...)
		end
	end
	return true
end

-- The callback fn, timed. Errors pass through as before (the time of a call that raised is not added).
local function Timed(fn)
	if type(fn) ~= "function" or RealTime == nil then
		return fn
	end
	return function(...)
		local startedAt = RealTime()
		local a, b, c = fn(...)
		cbSeconds = cbSeconds + (RealTime() - startedAt)
		cbCalls = cbCalls + 1
		return a, b, c
	end
end

local function WrapInstaller(name)
	local original = rawget(_G, name)
	if type(original) ~= "function" then
		return false
	end
	rawset(_G, name, function(...)
		local args = { ... }
		for i = 1, select("#", ...) do
			if type(args[i]) == "function" then
				args[i] = Timed(args[i])
			end
		end
		return original(unpack(args, 1, select("#", ...)))
	end)
	return true
end

-- Wraps the order methods and the callback installers once per Lua state. Returns how many order methods it wrapped.
function PerfEngine.Install(class)
	if class == nil or rawget(class, "_perfEngineInstalled") then
		return 0
	end
	rawset(class, "_perfEngineInstalled", true)
	PerfEngine.active = true
	local wrapped = 0
	for i = 1, #ORDERS do
		local order = ORDERS[i]
		if WrapOrder(class, order[1], order[2], order[3]) then
			wrapped = wrapped + 1
		end
	end
	WrapInstaller("InstallCastCallback")
	WrapInstaller("InstallChatCallback")
	return wrapped
end

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

-- What the team sees on the map, by kind.
local function Units()
	local out = { all = 0, creeps = 0, wards = 0, mines = 0, heroes = 0, buildings = 0, other = 0 }
	local ok, units = pcall(GetUnitList, UNIT_LIST_ALL)
	if not ok or type(units) ~= "table" then
		return out
	end
	for _, unit in pairs(units) do
		if unit ~= nil and not unit:IsNull() then
			out.all = out.all + 1
			local name = unit:GetUnitName() or ""
			if unit:IsHero() then
				out.heroes = out.heroes + 1
			elseif unit:IsBuilding() then
				out.buildings = out.buildings + 1
			elseif string.find(name, "ward", 1, true) then
				out.wards = out.wards + 1
			elseif string.find(name, "techies", 1, true) then
				out.mines = out.mines + 1
			elseif string.find(name, "creep", 1, true) or string.find(name, "neutral", 1, true) then
				out.creeps = out.creeps + 1
			else
				out.other = out.other + 1
			end
		end
	end
	return out
end

local function Reset(now)
	counts = {}
	pointOrders, sameOrders = 0, 0
	cbSeconds, cbCalls = 0, 0
	gcOut, freedOutKb, allocOutKb = 0, 0, 0
	since, nextAt = now, now + PerfEngine.WINDOW
end

-- perf.lua: Lua memory at this call's start minus the last call's end.
function PerfEngine.Between(deltaKb)
	if not PerfEngine.active or type(deltaKb) ~= "number" then
		return
	end
	if deltaKb < 0 then
		gcOut = gcOut + 1
		freedOutKb = freedOutKb - deltaKb
	else
		allocOutKb = allocOutKb + deltaKb
	end
end

-- Called from every timed call (perf.lua Record) with DotaTime(): one comparison until the minute is up.
function PerfEngine.Tick(now, bot)
	if not PerfEngine.active then
		return
	end
	if nextAt == nil then
		Reset(now)
		return
	end
	if now < nextAt then
		return
	end
	local span = now - since
	if span > 0 and bot ~= nil then
		local total = 0
		for _, n in pairs(counts) do
			total = total + n
		end
		local memOk, kb = pcall(collectgarbage, "count")
		local okUnits, units = pcall(Units)
		if not okUnits or type(units) ~= "table" then
			units = { all = -1, creeps = -1, wards = -1, mines = -1, heroes = -1, other = -1 }
		end
		local function rate(n)
			return string.format("%.1f", (n or 0) / span)
		end
		pcall(
			print,
			string.format(
				"[SHy-PERFENG] t=%.0f %s team=%d span=%.0f orders=%s move=%s direct=%s amove=%s attack=%s cast=%s push=%s queue=%s same=%.2f cbMs=%.2f cbCalls=%s heap=%s gcOut=%d freedOutKb=%.0f allocOutKb=%.0f units=%d creeps=%d wards=%d mines=%d heroes=%d other=%d",
				now,
				ShortName(bot),
				GetTeam(),
				span,
				rate(total),
				rate(counts.move),
				rate(counts.direct),
				rate(counts.amove),
				rate(counts.attack),
				rate(counts.cast),
				rate(counts.push),
				rate(counts.queue),
				pointOrders > 0 and sameOrders / pointOrders or 0,
				1000 * cbSeconds / span,
				rate(cbCalls),
				memOk and type(kb) == "number" and string.format("%.0f", kb) or "-",
				gcOut,
				freedOutKb,
				allocOutKb,
				units.all,
				units.creeps,
				units.wards,
				units.mines,
				units.heroes,
				units.other
			)
		)
	end
	Reset(now)
end

return PerfEngine
