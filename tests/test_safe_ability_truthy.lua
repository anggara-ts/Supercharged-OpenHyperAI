-- SafeAbility(...) never returns nil or false: a missing ability comes back as the truthy NIL_ABILITY proxy
-- (bots/lib/systems/global_overrides.lua). So `SafeAbility(...) or fallback`, `SafeAbility(...) == nil` and
-- `if SafeAbility(...)` never do what they say. #13: Tinker's Deploy Turrets and Beastmaster's two summons had an
-- `or sAbilityList[n]` fallback that never ran, and Lone Druid's `SafeAbility(...) ~= nil` was always true (#156).
-- A source-text scan of bots/, comments left out.
local T = ...

-- Comments out; a block comment keeps its line breaks so line numbers still match.
local function stripComments(src)
	src = string.gsub(src, "(%-%-%[(=*)%[.-%]%2%])", function(comment)
		return (string.gsub(comment, "[^\n]", ""))
	end)
	src = string.gsub(src, "%-%-[^\n]*", "")
	return src
end

-- The index just past the ")" that closes the "(" at `open` (strings skipped), or nil.
local function closeParen(src, open)
	local depth, i, len = 0, open, #src
	while i <= len do
		local c = string.sub(src, i, i)
		if c == '"' or c == "'" then
			local j = i + 1
			while j <= len do
				local d = string.sub(src, j, j)
				if d == "\\" then
					j = j + 1
				elseif d == c then
					break
				end
				j = j + 1
			end
			i = j
		elseif c == "(" then
			depth = depth + 1
		elseif c == ")" then
			depth = depth - 1
			if depth == 0 then
				return i + 1
			end
		end
		i = i + 1
	end
	return nil
end

local function lineOf(src, index)
	local _, count = string.gsub(string.sub(src, 1, index), "\n", "")
	return count + 1
end

-- Each SafeAbility call whose result is tested for truth: a list of "path:line what".
local function truthTests(path, src)
	local found, calls = {}, 0
	local init = 1
	while true do
		local first, open = string.find(src, "SafeAbility%s*%(", init)
		if first == nil then
			break
		end
		init = open + 1
		local before = string.sub(src, math.max(1, first - 24), first - 1)
		local isName = first > 1 and string.find(string.sub(src, first - 1, first - 1), "[%w_]") ~= nil
		if not isName and not string.find(before, "function%s+$") then
			calls = calls + 1
			local close = closeParen(src, open)
			local after = close and string.sub(src, close, close + 24) or ""
			local what = nil
			if string.find(after, "^%s*or[^%w_]") or string.find(after, "^%s*and[^%w_]") then
				what = "SafeAbility(...) " .. string.match(after, "^%s*(%a+)") .. " ..."
			elseif string.find(after, "^%s*[=~]=") then
				what = "SafeAbility(...) " .. string.match(after, "^%s*([=~]=)") .. " ..."
			else
				local word = string.match(before, "[^%w_](%a+)%s+$") or string.match(before, "^(%a+)%s+$")
				if word == "if" or word == "elseif" or word == "not" or word == "while" then
					what = word .. " SafeAbility(...)"
				end
			end
			if what ~= nil then
				found[#found + 1] = path .. ":" .. lineOf(src, first) .. " " .. what
			end
		end
	end
	return found, calls
end

T.test("SafeAbility: no caller tests its result for nil (it is never nil)", function()
	local problems, checked = {}, 0
	for _, path in ipairs(T.files("^bots/.+%.lua$")) do
		local found, calls = truthTests(path, stripComments(T.read(path)))
		checked = checked + calls
		for _, entry in ipairs(found) do
			problems[#problems + 1] = entry
		end
	end
	-- About 750 calls on main (2026-12-29): a broken pattern must not pass on nothing.
	T.ok(checked >= 500, "only " .. checked .. " SafeAbility calls were found")
	if #problems > 0 then
		table.sort(problems)
		error("SafeAbility never returns nil (NIL_ABILITY proxy):\n      " .. table.concat(problems, "\n      "), 0)
	end
end)

T.test("SafeAbility scan: finds the patterns it is for", function()
	local src = table.concat({
		'local a = SafeAbility(bot:GetAbilityByName("x"), "x", "h") or other',
		'local b = SafeAbility(\n\tbot:GetAbilityByName("y"),\n\t"y"\n) or list[3] and other',
		'if SafeAbility(bot:GetAbilityByName("z")) ~= nil then end',
		'local fine = SafeAbility(bot:GetAbilityByName("(w"), "w", "h")',
		'local alsoFine = other or SafeAbility(bot:GetAbilityByName("v"))',
		"function SafeAbility(ability, abilityName, heroName) end",
	}, "\n")
	local found, calls = truthTests("sample.lua", src)
	T.eq(calls, 5, "calls counted (the definition left out)")
	T.eq(
		table.concat(found, " | "),
		"sample.lua:1 SafeAbility(...) or ... | sample.lua:2 SafeAbility(...) or ..."
			.. " | sample.lua:6 SafeAbility(...) ~= ...",
		"found"
	)
end)
