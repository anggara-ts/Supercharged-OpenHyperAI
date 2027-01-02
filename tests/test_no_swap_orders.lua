-- No main / backpack swap orders in the game code (#218, #15). The swap probe (bots/lib/systems/swap_probe.lua, game
-- 236) gave result=noop for every swap between a main slot and the backpack, idle, busy and in its normal modes, so
-- the maintainer decided (2026-12-23): "yes drop swap, use item drop instead". A backpack item goes into a free main
-- slot by a drop and a pick-up (Item.BackpackMoveDue). Only the probe may still call the engine's swap; the global
-- override file keeps the raw function for it.
local T = ...

local ALLOWED = {
	["bots/lib/systems/swap_probe.lua"] = true,
	["bots/lib/systems/global_overrides.lua"] = true,
}

T.test("no ActionImmediate_SwapItems order outside the swap probe", function()
	local offenders = {}
	for _, path in ipairs(T.files("^bots/.+%.lua$")) do
		if not ALLOWED[path] then
			local source = T.read(path) or ""
			local lineNo = 0
			for line in (source .. "\n"):gmatch("([^\n]*)\n") do
				lineNo = lineNo + 1
				if not line:match("^%s*%-%-") and line:find("ActionImmediate_SwapItems", 1, true) then
					offenders[#offenders + 1] = path .. ":" .. lineNo
				end
			end
		end
	end
	T.eq(#offenders, 0, "swap orders left: " .. table.concat(offenders, ", "))
end)
