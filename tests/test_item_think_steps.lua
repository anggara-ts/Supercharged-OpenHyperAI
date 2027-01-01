-- bots/ability_item_usage_generic.lua (#677): the hooks ItemUsageThink runs on every tick before its throttle are
-- timed one by one as steps (detail=iu.* on [SHy-PERFSUM] and [SHy-PERFALL] kind=detail), so a game says which of
-- them carry the 1.2 ms a tick measured for that stretch (lobby game 343). The steps must end before the throttled
-- part: its items and hero spells are parts of their own and must not be counted into the last hook.
local T = ...

T.test("item think: the hooks before the throttle are steps, closed before the heavy part (#677)", function()
	local src = T.read("bots/ability_item_usage_generic.lua")
	local from = string.find(src, "function ItemUsageThink()", 1, true)
	local to = string.find(src, "function AbilityUsageThink()", 1, true)
	T.ok(from ~= nil and to ~= nil and from < to, "ItemUsageThink is found")
	local body = string.sub(src, from, to)
	local names, seen = {}, {}
	for name in string.gmatch(body, 'PerfParts%.Step%("([^"]+)"%)') do
		T.eq(string.sub(name, 1, 3), "iu.", name .. " carries the item think's prefix")
		T.eq(seen[name], nil, name .. " is used once")
		seen[name] = true
		names[#names + 1] = name
	end
	T.ok(#names >= 28, "the hooks are marked: " .. #names)
	T.eq(names[1], "iu.blink-sample", "the first hook of the think")
	T.eq(names[#names], "iu.throttle", "the last step is the throttle's own test")
	local throttle = string.find(body, 'PerfParts.Step("iu.throttle")', 1, true)
	local closed = string.find(body, "PerfParts.Step(nil)", throttle, true)
	local heavy = string.find(body, "ConsiderItems()", 1, true)
	T.ok(closed ~= nil and heavy ~= nil and closed < heavy, "no step runs into the items and the hero spells")
	-- The single-hook laps between the self-items and the roam hits (glyph, last-hit, tower-aggro, kite, logs) are
	-- parts already: the step before them is closed where they begin.
	local glyph = string.find(body, 'PerfParts.Lap("glyph")', 1, true)
	local afterGlyph = string.find(body, "PerfParts.Step(nil)", glyph, true)
	T.ok(glyph ~= nil and afterGlyph ~= nil and afterGlyph - glyph < 60, "the step is closed at the glyph lap")
end)
