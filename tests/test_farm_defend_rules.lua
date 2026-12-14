-- bots/lib/systems/farm_defend_rules.lua (#165): a farming bot leaves farm for a defend call only when its own defend
-- mode answers it.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_huskar" })
	return require(GetScriptDirectory() .. "/lib/systems/farm_defend_rules")
end

T.test("defend call: game 107 Huskar and Templar Assassin keep farming when their defend mode cut them", function()
	local R = rules()
	-- 12:34-13:20, Dire mid T2 call: Huskar's mid defend read 0 (level rule), farm ~0.24-0.33 after the team-defend
	-- scaling. The first check (no farm desire yet) waits; the second keeps farm.
	local answer, why = R.Answer("tower", 0, "level", false, nil)
	T.eq(answer, false, "first check waits")
	T.eq(why, "pending")
	answer, why = R.Answer("tower", 0, "level", false, 0.24)
	T.eq(answer, false, "keeps farming")
	T.eq(why, "not-picked")
	-- A small defend desire below farm keeps farm too.
	answer, why = R.Answer("ping", 0.05, "lane", false, 0.33)
	T.eq(answer, false)
	T.eq(why, "defend-low")
end)

T.test("defend call: game 107 mid defenders leave farm", function()
	local R = rules()
	-- Zeus read defend_tower_mid 0.60 at 12:34; an unscaled farm desire read 0.60-0.65 in the same minute.
	local answer, why = R.Answer("tower", 0.6, "lane", false, nil)
	T.eq(answer, true, "before farm has a desire")
	T.eq(why, "committed")
	T.eq((R.Answer("tower", 0.6, "lane", false, 0.65)), true, "0.60 against farm 0.65")
	T.eq((R.Answer("tower", 0.55, "lane", false, 0.59)), true, "0.55 against farm 0.59")
	-- Below the commit level it must beat farm.
	answer, why = R.Answer("tower", 0.48, "lane", false, 0.32)
	T.eq(answer, true)
	T.eq(why, "defend-beats-farm")
	answer, why = R.Answer("tower", 0.48, "lane", false, 0.59)
	T.eq(answer, false)
	T.eq(why, "defend-low")
end)

T.test("defend call: a picked or held defender leaves farm before farm has a desire", function()
	local R = rules()
	for _, defendWhy in ipairs({ "order", "base-assign", "group-up", "ancient-heroes", "ancient-last-stand" }) do
		local answer, why = R.Answer("ping", 0.2, defendWhy, false, nil)
		T.eq(answer, true, defendWhy)
		T.eq(why, "picked", defendWhy)
	end
	-- Game 107 12:38: Keeper of the Light in defend_tower_mid read 0.28 for a moment; he must not walk back to farm.
	local answer, why = R.Answer("tower", 0.28, "lane", true, 0.6)
	T.eq(answer, true, "held lane")
	T.eq(why, "held")
	-- A held lane cut to 0 (outnumbered) does not pull him out of farm: his defend mode won't run.
	answer, why = R.Answer("tower", 0, "outnumbered", true, 0.6)
	T.eq(answer, false)
	T.eq(why, "not-picked")
	-- A picked reason at 0 is not picked either.
	answer = R.Answer("tower", 0, "base-assign", false, 0.6)
	T.eq(answer, false)
end)

T.test("defend call: enemies at the Ancient and a missing defend read keep the old yield", function()
	local R = rules()
	local answer, why = R.Answer("ancient", 0, "level", false, 0.9)
	T.eq(answer, true)
	T.eq(why, "base")
	answer, why = R.Answer("ping", nil, nil, false, nil)
	T.eq(answer, true)
	T.eq(why, "no-read")
end)

T.test("defend call: which lane's read decides", function()
	local R = rules()
	local reads = { [1] = { desire = 0.1, why = "lane" }, [2] = { desire = 0.6, why = "lane" } }
	local lane, read = R.PickRead(1, reads)
	T.eq(lane, 1, "the threatened lane")
	T.eq(read.desire, 0.1)
	lane, read = R.PickRead(nil, reads)
	T.eq(lane, 2, "no lane: the best read")
	T.eq(read.desire, 0.6)
	lane, read = R.PickRead(3, reads)
	T.eq(lane, nil, "the threatened lane has no read")
	T.eq(read, nil)
	lane, read = R.PickRead(nil, {})
	T.eq(lane, nil)
	T.eq(read, nil)
end)
