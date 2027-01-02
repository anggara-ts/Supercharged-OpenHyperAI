-- Every require / dofile of a bot script with a literal path names a file that exists (exact case, as
-- git has it: the game also runs on case-sensitive file systems).
--   require(GetScriptDirectory() .. "/X")      pcall(require, GetScriptDirectory() .. "/X")
--   dofile(GetScriptDirectory() .. "/X")       pcall(dofile, GetScriptDirectory() .. "/X")
--   require("bots.X.Y") / require("bots/X")
-- Paths built at run time (require(modulePath), "/heroes/" .. heroFile) are not checked here;
-- test_load_heroes.lua covers the hero files.
local T = ...

-- Modules outside this repo: the game's own files and the player's optional settings file.
local EXTERNAL = {
	["game/botsinit"] = "Valve's bot framework",
	["game/customize/general"] = "optional user settings in game/, falls back to bots/customize/general",
	["game/Customize/general"] = "the same, the folder name before #221 (Linux is case-sensitive)", -- restructure:keep
}

-- Repo paths that may legitimately be absent.
local OPTIONAL = {
	["bots/lib/systems/team_board"] = "PR #514's team board; bots/lib/systems/area_open.lua loads it with pcall (#228)",
	["bots/lib/systems/roshan_rules"] = "the Roshan take's fit from #87; bots/lib/systems/wave_watch.lua loads it with pcall (#333)",
	["bots/lib/data/game_values"] = "on main since #535, not yet on #327's branch; push.lua's window walk loads it with pcall (#405)",
	["bots/customize/build_info"] = "git-ignored, written by tools/build-info.js; bots/customize/version.lua loads it with pcall",
	-- Remove this entry once PR #401 (which adds the module) is on main.
	["bots/lib/systems/banner_guard"] = "comes with PR #401; push.lua's gather act loads it with pcall (#12)",
	-- Remove these two once PR #518 (which adds the modules) is on main.
	["bots/lib/systems/spread"] = "comes with PR #518; RoshanRules.WithoutHeld loads it inside a pcall (#12)",
	["bots/lib/systems/spread_rules"] = "comes with PR #518; RoshanRules.WithoutHeld loads it inside a pcall (#12)",
	-- Remove this entry once PR #615 (which adds the module) is on main.
	["bots/lib/systems/open_lane"] = "comes with PR #615; push.lua's no-creep hold loads it with pcall (#324)",
}

-- Known bugs: "<file> -> <module>" = reason. Reported as expected failures until fixed (then XPASS).
local KNOWN_MISSING = {
	-- (empty: Muerta's dead X.Think and its missing require were removed in #13)
}

local known = {}
for _, path in ipairs(T.files()) do
	known[path] = true
end

local function exists(modulePath)
	local relative = string.gsub(modulePath, "%.lua$", "")
	return known[relative .. ".lua"] == true
end

local CALL = "[%(,]%s*"
local SCRIPT_DIR = "GetScriptDirectory%(%)%s*%.%.%s*"
local function findTargets(source)
	local targets = {}
	local lineNo = 0
	for line in string.gmatch(source .. "\n", "([^\n]*)\n") do
		lineNo = lineNo + 1
		if not string.find(line, "^%s*%-%-") then
			for _, fname in ipairs({ "require", "dofile" }) do
				-- fname(GetScriptDirectory() .. "/X") or pcall(fname, GetScriptDirectory() .. "/X"); the literal
				-- must end the argument (a following ".." means the path is built at run time).
				for quote, target, after in string.gmatch(line, fname .. CALL .. SCRIPT_DIR .. "([\"'])/(.-)%1%s*(.?)") do
					if quote and after ~= "." then
						targets[#targets + 1] = { line = lineNo, kind = fname, target = target }
					end
				end
				for quote, target, after in string.gmatch(line, fname .. CALL .. "([\"'])(.-)%1%s*(.?)") do
					if quote and after ~= "." then
						targets[#targets + 1] = { line = lineNo, kind = fname, target = target, literal = true }
					end
				end
			end
		end
	end
	return targets
end

local checked = 0
local missing = {}
local knownMissing = {}
local sources = T.files("%.lua$")
for _, path in ipairs(sources) do
	if not string.find(path, "^tests/") then
		for _, ref in ipairs(findTargets(T.read(path))) do
			local target = ref.target
			local resolved = nil
			-- resolved: the repo path (the bots folder is bots/ in the repo)
			if not ref.literal then
				resolved = "bots/" .. target
			elseif string.find(target, "^bots[./]") then
				resolved = "bots/" .. string.gsub(string.sub(target, 6), "%.", "/")
			end
			if resolved ~= nil then
				checked = checked + 1
				local key = path .. " -> " .. resolved
				if KNOWN_MISSING[key] then
					knownMissing[key] = not exists(resolved)
				elseif not exists(resolved) and not OPTIONAL[resolved] then
					missing[#missing + 1] =
						string.format("%s:%d: %s %q -> %s.lua not found", path, ref.line, ref.kind, target, resolved)
				end
			elseif not EXTERNAL[target] and string.find(target, "/") then
				missing[#missing + 1] = string.format(
					"%s:%d: %s %q is neither bots/ nor a known external module",
					path,
					ref.line,
					ref.kind,
					target
				)
			end
		end
	end
end

-- About 680 when written (2026-11-17). If the code changes its require style, update the patterns
-- above rather than let this pass on nothing.
T.test("the require patterns still match the code base (" .. checked .. " literal paths)", function()
	T.ok(checked > 600, "checked " .. checked .. " literal require/dofile paths, expected more than 600")
end)

T.test("every literal require/dofile path exists", function()
	if #missing > 0 then
		error(#missing .. " unresolved:\n" .. table.concat(missing, "\n"), 0)
	end
end)

for key, reason in pairs(KNOWN_MISSING) do
	-- Passes (XPASS) once the module exists or the require is gone: then remove the entry.
	T.xfail("require " .. key, reason, function()
		if knownMissing[key] then
			error("module not found", 0)
		end
	end)
end
