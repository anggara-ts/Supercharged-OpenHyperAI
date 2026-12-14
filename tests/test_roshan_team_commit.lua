-- bots/lib/systems/roshan_team_commit.lua (a Roshan commit is a team decision, #404).
local T = ...

local function module()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	return require(GetScriptDirectory() .. "/lib/systems/roshan_team_commit")
end

-- Game 131 live 28:35: Keeper committed `grouped=4/5 by=arrived` at t=1714 and walked in alone; Templar Assassin, Bex,
-- Huskar and Dazzle stood 1,815-1,950 from the pit and committed only at t=1722-1723.
local function keeperStamp(extra)
	local s = {
		committed = false,
		stampAt = 1714,
		now = 1714.1,
		committerCommitted = true,
		pitGap = 0,
		dist = 1950,
		safe = true,
	}
	for k, v in pairs(extra or {}) do
		s[k] = v
	end
	return s
end

T.test("ShouldAdopt: the gathered bots join Keeper's commit in the same think", function()
	local C = module()
	for _, dist in ipairs({ 1815, 1880, 1950 }) do
		local adopt, why = C.ShouldAdopt(keeperStamp({ dist = dist }))
		T.eq(adopt, true, "joins at " .. dist)
		T.eq(why, "team", "why at " .. dist)
	end
	T.ok(1723 - 1714 > C.FRESH, "the old 9s lag is past the window, so the stamp must act at once")
end)

T.test("ShouldAdopt: no join when stale, ended, elsewhere, outside the ring or unsafe", function()
	local C = module()
	local cases = {
		{ { committed = true }, "self" },
		{ { stampAt = false }, "none" },
		{ { now = 1714 + C.FRESH + 1 }, "stale" },
		{ { committerCommitted = false }, "ended" },
		{ { pitGap = C.SAME_PIT + 1 }, "other-pit" },
		{ { dist = 2500 }, "outside" },
		{ { safe = false }, "unsafe" },
	}
	for _, case in ipairs(cases) do
		local extra = case[1]
		if extra.stampAt == false then
			extra = {}
		end
		local s = keeperStamp(extra)
		if case[1].stampAt == false then
			s.stampAt = nil
		end
		local adopt, why = C.ShouldAdopt(s)
		T.eq(adopt, false, "no join: " .. case[2])
		T.eq(why, case[2], "why: " .. case[2])
	end
end)

T.test("ShouldStamp: an own commit stamps every think, a joined one never", function()
	local C = module()
	T.eq(C.ShouldStamp({ committed = true, joined = false }), true, "own commit")
	T.eq(C.ShouldStamp({ committed = true, joined = true }), false, "joined commit does not re-stamp")
	T.eq(C.ShouldStamp({ committed = false, joined = false }), false, "not committed")
	-- The same bot commits first again 300 s later: it stamps again, so the stamp is fresh and the others join.
	T.eq(C.ShouldStamp({ committed = true, joined = false }), true, "second take, same bot")
	T.eq((C.ShouldAdopt(keeperStamp({ stampAt = 2014, now = 2014.1 }))), true, "joins the second take")
	-- Another bot's commit time still runs 25 s after it left the take: its stamp stops being refreshed and goes stale.
	T.eq((C.ShouldAdopt(keeperStamp({ now = 1714 + C.FRESH + 0.5 }))), false, "left the take: nobody joins")
end)
