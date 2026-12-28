-- Bot API method names that are easy to misspell. A misspelled method is nil on the handle, so the call throws, and in
-- a GetDesire without SafeCall it stops the function with no error line (#519: `bot:IsChannelling()` in
-- mode_farm_generic.lua stopped every farm withdraw walk home from game 188 to 212).
local T = ...

local misspelled = {
	{ wrong = ":IsChannelling%(", right = "IsChanneling" },
}

T.test("No bot script calls a misspelled API method", function()
	for _, path in ipairs(T.files("^bots/.+%.lua$")) do
		local text = T.read(path)
		for _, name in ipairs(misspelled) do
			T.ok(
				text:find(name.wrong) == nil,
				path .. " calls " .. name.wrong .. " (the API name is " .. name.right .. ")"
			)
		end
	end
end)
