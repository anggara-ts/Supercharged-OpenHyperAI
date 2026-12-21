-- #187: consuming Gris-Gris is a console line, never an all-chat line (the maintainer, 2026-12-21: WD still shouted
-- "inventory is full consuming gris-gris").
local T = ...

T.test("gris-gris: no chat line when it is consumed, a log line instead", function()
	for _, path in ipairs({ "bots/ability_item_usage_generic.lua", "bots/item_purchase_generic.lua" }) do
		local src = T.read(path)
		T.ok(src:find("say_consume_grisgris", 1, true) == nil, path .. ": no say_consume_grisgris chat")
		T.ok(src:find("grisgris-consume", 1, true) ~= nil, path .. ": the grisgris-consume log line")
		-- No chat call within the Gris-Gris consume code: no ActionImmediate_Chat with a gris word in the 12 lines above it.
		local lines = {}
		for line in (src .. "\n"):gmatch("([^\n]*)\n") do
			lines[#lines + 1] = line
		end
		for i, line in ipairs(lines) do
			if line:find("ActionImmediate_Chat", 1, true) then
				for j = math.max(1, i - 12), math.min(#lines, i + 3) do
					T.ok(
						not lines[j]:lower():find("gris", 1, true),
						path .. ":" .. i .. " a chat line next to Gris-Gris code (line " .. j .. ")"
					)
				end
			end
		end
	end
end)
