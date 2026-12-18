-- Dev-only verification harness for the game-198 report. NOT required by anything on main;
-- the measurement branch requires it from ability_item_usage_generic.lua.
--
-- It counts and times the exact calls the report claims are duplicated:
--   tp            = final item_tpscroll rule chain (all 6 wrappers + base)
--   dustGate      = UseDustNow (self-items gate)
--   dustRule      = ConsiderItemDesire["item_dust"] (called by BOTH the gate and the item loop)
--   dustScans     = Fu.GetEnemiesNearLoc(1600) calls made while dustRule runs (report says 2 per call)
--
-- [SHy-VERIFY] t=<t> <hero> sec=5 tp=<n>/<ms>ms dustGate=<n>/<ms>ms dustRule=<n>/<ms>ms dustScans=<n>
-- Ratios to check in the log:
--   dustRule / dustGate ~= 2   -> the duplicate invocation is real
--   dustScans / dustRule ~= 2  -> the double enemy scan is real
--   tp counts only bots that carry a scroll (the item loop is slot-driven)
--
-- This file lives in bots/dev/: copied for a test game, left out of a Workshop copy.
local Verify = {}
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")

local LOG_EVERY = 5
local counters = setmetatable({}, { __mode = "k" })
local wrappedUsage = setmetatable({}, { __mode = "k" })
local fuWrapped = false
local inDustBot = nil

local function Clock()
	return type(RealTime) == "function" and RealTime() or nil
end

local function Name(bot)
	local ok, name = pcall(function()
		return string.gsub(bot:GetUnitName(), "npc_dota_", "")
	end)
	return ok and name or "-"
end

local function Fresh()
	return { tpN = 0, tpMs = 0, gateN = 0, gateMs = 0, ruleN = 0, ruleMs = 0, scans = 0 }
end

local function C(bot)
	local c = counters[bot]
	if c == nil then
		c = Fresh()
		counters[bot] = c
	end
	return c
end

local function Add(c, key, n, ms)
	c[key .. "N"] = c[key .. "N"] + n
	if ms ~= nil then
		c[key .. "Ms"] = c[key .. "Ms"] + ms
	end
end

-- Count the enemy-list passes that happen while DustDesire is on the stack.
if not fuWrapped then
	fuWrapped = true
	local original = Fu.GetEnemiesNearLoc
	Fu.GetEnemiesNearLoc = function(location, radius, ...)
		if inDustBot ~= nil and radius == 1600 then
			C(inDustBot).scans = C(inDustBot).scans + 1
		end
		return original(location, radius, ...)
	end
end

function Verify.Install(Usage)
	if wrappedUsage[Usage] then
		return
	end
	wrappedUsage[Usage] = true

	local dust = Usage.ConsiderItemDesire ~= nil and Usage.ConsiderItemDesire["item_dust"] or nil
	if type(dust) == "function" then
		Usage.ConsiderItemDesire["item_dust"] = function(item)
			local bot = GetBot()
			inDustBot = bot
			local startedAt = Clock()
			local result = { pcall(dust, item) }
			local elapsed = startedAt ~= nil and (Clock() - startedAt) or nil
			inDustBot = nil
			if bot ~= nil then
				Add(C(bot), "rule", 1, elapsed)
			end
			return unpack(result, 2)
		end
	end

	local gate = Usage.UseDustNow
	if type(gate) == "function" then
		Usage.UseDustNow = function()
			local bot = GetBot()
			local startedAt = Clock()
			local result = { pcall(gate) }
			local elapsed = startedAt ~= nil and (Clock() - startedAt) or nil
			if bot ~= nil then
				Add(C(bot), "gate", 1, elapsed)
			end
			return unpack(result, 2)
		end
	end

	local tp = Usage.ConsiderItemDesire ~= nil and Usage.ConsiderItemDesire["item_tpscroll"] or nil
	if type(tp) == "function" then
		Usage.ConsiderItemDesire["item_tpscroll"] = function(item)
			local bot = GetBot()
			local startedAt = Clock()
			local result = { pcall(tp, item) }
			local elapsed = startedAt ~= nil and (Clock() - startedAt) or nil
			if bot ~= nil then
				Add(C(bot), "tp", 1, elapsed)
			end
			return unpack(result, 2)
		end
	end
end

function Verify.Tick(bot)
	if bot == nil then
		return
	end
	local ok, now = pcall(DotaTime)
	if not ok or type(now) ~= "number" then
		return
	end
	if bot._verifyLogAt ~= nil and now < bot._verifyLogAt then
		return
	end
	bot._verifyLogAt = now + LOG_EVERY
	local c = C(bot)
	pcall(
		print,
		string.format(
			"[SHy-VERIFY] t=%.0f %s sec=%d tp=%d/%.1fms dustGate=%d/%.1fms dustRule=%d/%.1fms dustScans=%d",
			now,
			Name(bot),
			LOG_EVERY,
			c.tpN,
			c.tpMs * 1000,
			c.gateN,
			c.gateMs * 1000,
			c.ruleN,
			c.ruleMs * 1000,
			c.scans
		)
	)
	counters[bot] = Fresh()
end

return Verify
