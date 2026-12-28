-- No enemy hero query filters by bot mode (game 190). The engine applies the bot-mode filter of GetNearbyHeroes only
-- to allies: an enemy query (second argument true) with a mode other than none printed "Attempting to call
-- GetNearbyHeroes() on enemies when filtering by bot mode!" on every call (31,602 console lines in game 190, from
-- Drow Ranger's Gust check) and returned nothing useful. Filter the plain list in Lua instead (GetAttackTarget,
-- GetActiveMode on allies only).
local T = ...

-- Modes that mean "no filter" (BOT_MODE_NONE is 0; role.lua passes the number).
local NO_FILTER = { BOT_MODE_NONE = true, BOT_MODE_DESIRE_NONE = true, ["BotMode.None"] = true, ["0"] = true }

T.test("enemy GetNearbyHeroes calls do not filter by bot mode", function()
	local offenders = {}
	for _, path in ipairs(T.files("^bots/.+%.lua$")) do
		local source = T.read(path) or ""
		local lineNo = 0
		for line in (source .. "\n"):gmatch("([^\n]*)\n") do
			lineNo = lineNo + 1
			if not line:match("^%s*%-%-") then
				for mode in line:gmatch("GetNearbyHeroes%([^()]-,%s*true%s*,%s*([%w_%.]+)%s*%)") do
					if not NO_FILTER[mode] then
						offenders[#offenders + 1] = path .. ":" .. lineNo .. " " .. mode
					end
				end
			end
		end
	end
	T.eq(#offenders, 0, "enemy queries with a bot-mode filter: " .. table.concat(offenders, ", "))
end)
