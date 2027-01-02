-- Trash_Talk_Level 2 (the default since 2026-11-18) picks kill lines from these lists with RandomInt(1, #list)
-- (ability_item_usage_generic.lua): an empty or missing list would break the kill chat.
local T = ...
local Stub = T.stub

local KEYS = { "got_first_blood", "got_a_kill", "got_big_kill", "got_big_kill_2", "got_big_kill_3", "random_responses" }

T.test("chat: every kill-chat list has lines", function()
	Stub.reset({ hero = "npc_dota_hero_lich" })
	local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
	for _, key in ipairs(KEYS) do
		local lines = Localization.Get(key)
		T.ok(type(lines) == "table" and #lines > 0, key .. ": no lines")
		for i, line in ipairs(lines) do
			T.ok(type(line) == "string" and line ~= "", key .. "[" .. i .. "]: not a line")
		end
	end
end)

T.test("chat: the default level lets ally bots talk", function()
	local src = T.read("bots/customize/general.lua")
	T.ok(src:find("\nCustomize.Trash_Talk_Level = 2\n", 1, true) ~= nil, "Trash_Talk_Level default is not 2")
end)

-- Characters, not bytes: zh / ja / ru lines are multi-byte UTF-8.
local function charCount(text)
	local _, count = text:gsub("[^\128-\191]", "")
	return count
end

T.test("chat: every locale has the welcome lines, short and without links", function()
	local src = T.read("bots/lib/systems/localization.lua")
	local blocks = 0
	local lineCount = nil
	for block in src:gmatch("\t\twelcome = {\n(.-)\n\t\t},") do
		blocks = blocks + 1
		local count = 0
		for line in block:gmatch('\t\t\t"([^\n]*)",') do
			count = count + 1
			T.ok(line ~= "", "empty welcome line")
			T.ok(charCount(line) <= 120, "welcome line too long: " .. line)
			T.ok(not line:find("http", 1, true), "chat links are not clickable: " .. line)
			T.ok(not line:find("!debug", 1, true), "no !debug hint in the welcome (maintainer, 2026-11-23): " .. line)
			-- No !pos / !Xpos Y hint (maintainer, 2026-11-23). The !sp hint was added 2026-11-28.
			T.ok(not line:find("pos", 1, true), "no !pos / !Xpos Y hint in the welcome: " .. line)
		end
		T.ok(block:find("{version}", 1, true) and block:find("{date}", 1, true), "a welcome without the version line")
		T.ok(block:find("!sp en/ru/ja/zh/id", 1, true) ~= nil, "the language hint")
		lineCount = lineCount or count
		T.eq(count, lineCount, "every locale has the same number of welcome lines")
	end
	T.eq(blocks, 5, "welcome lines in en, zh, ru, ja and id")
	T.eq(lineCount, 6, "language hint, version, update date, then the two Workshop lines")
	T.ok(not src:find("welcome_msgs", 1, true), "the old, never printed welcome_msgs are back")
	T.ok(not src:find("http", 1, true), "a link in chat text (links in chat are not clickable)")
end)

T.test("chat: !sp ru sets the language, !lang does not, and jp means Japanese", function()
	Stub.reset({ hero = "npc_dota_hero_lich" })
	local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
	T.eq(Localization.LanguageCommand("!lang ru"), nil, "!lang is not a command")
	T.eq(Localization.LanguageCommand("!sp ru"), "ru")
	T.eq(Localization.LanguageCommand("!SP RU"), "ru")
	T.eq(Localization.LanguageCommand("!speak ja"), "ja")
	T.eq(Localization.LanguageCommand("!sp"), "")
	T.eq(Localization.LanguageCommand("!pos 2"), nil)
	T.eq(Localization.Supported("id"), true, "Indonesian")
	T.eq(Localization.Supported("jp"), false, "jp is an alias, not its own language")
	T.eq(Localization.Supported("xx"), false)
	local TeamMemory = require(GetScriptDirectory() .. "/lib/systems/team_memory")
	T.eq(Localization.TakeLanguageCommand("!sp ru", 2), true)
	T.eq(Localization.GetLocale(), "ru")
	T.ok(
		type(TeamMemory.Get(2, "langReply")) == "string" and TeamMemory.Get(2, "langReply") ~= "",
		"a reply was queued"
	)
	T.eq(Localization.TakeLanguageCommand("!sp jp", 2), true)
	T.eq(Localization.GetLocale(), "ja", "!sp jp is Japanese")
	T.eq(Localization.TakeLanguageCommand("!sp nope", 2), true)
	T.eq(Localization.GetLocale(), "ja", "a bad code leaves the language")
	T.eq(Localization.TakeLanguageCommand("!lang id", 2), false)
	T.eq(Localization.GetLocale(), "ja", "!lang does not change it")
end)

-- Game 097 (maintainer, 2026-11-30: "the 'I'm retreating' is still in english even i activated '!sp id'"): every
-- line our bots say in team chat comes from a key with a line in all five `!sp` languages. "I'm retreating",
-- "Roaming to ... to gank" and the other DOTA_Chat_Bot_* lines come from Valve's own roam mode, which the game
-- translates into the reader's Dota language (no Indonesian), not from these files.
local TEAM_CALL_KEYS = {
	"can_try_tormentor",
	"say_tormentor_ready",
	"say_tormentor_ask",
	"say_come_def",
	"say_harass",
	"say_assemble",
	"say_assemble_attack",
	"say_roshan",
	"say_push_top",
	"say_push_mid",
	"say_push_bot",
	"say_defend_top",
	"say_defend_mid",
	"say_defend_bot",
	"say_leave_farm_defend",
	"say_leave_farm_push",
	"say_base_defend",
	"say_not_defending",
	"say_take_lotus",
	"say_take_wisdom",
	"say_ward_observer",
	"say_ward_sentry",
}

T.test("chat: team calls have a line in every language, and no decision line is hard-coded English", function()
	local src = T.read("bots/lib/systems/localization.lua")
	for _, key in ipairs(TEAM_CALL_KEYS) do
		local _, count = src:gsub("\n\t\t" .. key .. " = ", "")
		T.eq(count, 5, key .. ": a line in en, zh, ru, ja and id")
	end
	local files = {
		"bots/mode_assemble_with_humans_generic.lua",
		"bots/mode_assemble_generic.lua",
		"bots/mode_farm_generic.lua",
		"bots/mode_laning_generic.lua",
		"bots/mode_ward_generic.lua",
		"bots/lib/systems/push.lua",
		"bots/lib/systems/defend.lua",
	}
	for _, path in ipairs(files) do
		local code = T.read(path)
		T.ok(not code:find('SayDecision%(%s*bot,%s*"'), path .. ": a SayDecision with a literal line")
		T.ok(not code:find('ActionImmediate_Chat%(%s*"'), path .. ": an ActionImmediate_Chat with a literal line")
	end
end)

-- Game 097 (maintainer, 2026-11-30: "enemy team sent gg in english when ancient destroyed"): `!sp id` in Radiant's
-- team chat never reached the Dire scripts. A set language is confirmed in all chat and the other team follows
-- that line; with no language chosen, the end-of-game gg is a short line every player reads.
T.test("chat: the other team follows a !sp confirmation, and gg without a chosen language is neutral", function()
	Stub.reset({ hero = "npc_dota_hero_lich" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/localization"] = nil
	local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
	local TeamMemory = require(GetScriptDirectory() .. "/lib/systems/team_memory")
	local gg = Localization.GetAllChat("say_gg_win")
	T.ok(type(gg) == "table" and #gg > 0, "neutral gg lines")
	for _, line in ipairs(gg) do
		T.ok(#line <= 6, "a short gg line: " .. line)
	end
	T.eq(Localization.LanguageFromReply("Bahasa Indonesia.", true), "id", "the Indonesian confirmation")
	T.eq(Localization.LanguageFromReply("Bahasa Indonesia.", false), nil, "only from a bot")
	T.eq(Localization.LanguageFromReply("gg", true), nil, "not any line")
	T.eq(Localization.FollowLanguageReply("Bahasa Indonesia.", true), true)
	T.eq(Localization.GetLocale(), "id", "follows the other team")
	T.eq(TeamMemory.Get(3, "langReply"), nil, "no reply of its own")
	local idGg = Localization.GetAllChat("say_gg_lose")
	T.ok(idGg ~= Localization.NEUTRAL_GG, "a chosen language uses its own gg lines")
	T.eq(Localization.TakeLanguageCommand("!sp ru", 2), true)
	T.eq(TeamMemory.Get(2, "langReplyAll"), true, "a set language is confirmed in all chat")
	T.eq(Localization.TakeLanguageCommand("!sp xx", 2), true)
	T.eq(TeamMemory.Get(2, "langReplyAll"), false, "a refusal stays in team chat")
end)

-- ru and ja have no gg lines of their own: after `!sp ru` the gg is the short neutral one, not Get's fallback to
-- the long English lines (the game 097 complaint).
T.test("chat: a chosen language without gg lines says the neutral gg", function()
	Stub.reset({ hero = "npc_dota_hero_lich" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/localization"] = nil
	local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
	for _, code in ipairs({ "ru", "ja" }) do
		T.eq(Localization.TakeLanguageCommand("!sp " .. code, 2), true)
		T.eq(Localization.GetLocale(), code)
		T.eq(Localization.GetAllChat("say_gg_win"), Localization.NEUTRAL_GG, code .. ": neutral gg on a win")
		T.eq(Localization.GetAllChat("say_gg_lose"), Localization.NEUTRAL_GG, code .. ": neutral gg on a loss")
	end
	T.eq(Localization.TakeLanguageCommand("!sp zh", 2), true)
	T.ok(Localization.GetAllChat("say_gg_win") ~= Localization.NEUTRAL_GG, "zh has its own gg lines")
end)

-- A language set in bots/customize/general.lua counts as chosen; the shipped "en" does not.
T.test("chat: a language from general.lua is a chosen language", function()
	Stub.reset({ hero = "npc_dota_hero_lich" })
	-- The same module name localization.lua uses when GetScriptDirectory() is "bots".
	local CustomLoader = require("bots.lib.systems.custom_loader")
	local savedEnable, savedLocale = CustomLoader.Enable, CustomLoader.Localization
	local src = T.read("bots/customize/general.lua")
	T.ok(src:find('\nCustomize.Localization = "en"\n', 1, true) ~= nil, "the shipped language is en")
	CustomLoader.Enable = true
	CustomLoader.Localization = "en"
	package.loaded[GetScriptDirectory() .. "/lib/systems/localization"] = nil
	local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
	T.ok(Localization.chosen ~= true, "the shipped en is not a choice")
	T.eq(Localization.GetAllChat("say_gg_win"), Localization.NEUTRAL_GG, "en default: neutral gg")
	CustomLoader.Localization = "id"
	package.loaded[GetScriptDirectory() .. "/lib/systems/localization"] = nil
	Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
	T.eq(Localization.chosen, true, "id from general.lua is chosen")
	T.ok(Localization.GetAllChat("say_gg_win") ~= Localization.NEUTRAL_GG, "id from general.lua: its own gg lines")
	CustomLoader.Enable, CustomLoader.Localization = savedEnable, savedLocale
	package.loaded[GetScriptDirectory() .. "/lib/systems/localization"] = nil
end)

-- Maintainer approved the Indonesian copy (2026-11-30, "i approve the translation"): these exact lines.
T.test("chat: the approved Indonesian lines", function()
	Stub.reset({ hero = "npc_dota_hero_lich" })
	package.loaded[GetScriptDirectory() .. "/lib/systems/localization"] = nil
	local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
	T.eq(Localization.TakeLanguageCommand("!sp id", 2), true)
	T.eq(Localization.GetLocale(), "id")
	T.eq(Localization.Get("say_tormentor_ready"), "Siap lawan Tormentor.", "Tormentor call")
	local Lines = require(GetScriptDirectory() .. "/lib/data/human_order_lines")
	T.eq(Lines.Get("id", "too-weak-roshan", "Leshrac"), "Belum kuat lawan Roshan", "Roshan refusal")
end)
