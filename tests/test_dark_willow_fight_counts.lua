-- Dark Willow's fight count for the attack realm (#48 game 100 t=1796, bots/heroes/hero_dark_willow.lua
-- X.FightCounts): enemy heroes hidden by the fog or an invisibility a moment ago still count while their last-seen
-- spot (seen in the last 3s) is within 1200 of her.
local T = ...
local Stub = T.stub

local function withWillow(fn)
	Stub.reset({ hero = "npc_dota_hero_dark_willow" })
	local ok, X = Stub.load("bots/heroes/hero_dark_willow")
	if not ok then
		error(tostring(X), 0)
	end
	fn(GetBot(), X)
end

T.test("dark willow: enemies seen a moment ago still count in the fight", function()
	withWillow(function(bot, X)
		local dire = Stub.teams[TEAM_DIRE]
		bot._loc = Vector(0, 0, 0)
		-- two visible next to her, three out of sight 5000 away whose last-seen spot is next to her
		dire[1]._loc = Vector(300, 0, 0)
		dire[2]._loc = Vector(0, 300, 0)
		for slot = 3, 5 do
			dire[slot]._loc = Vector(5000, 5000, 0)
		end
		local ago = 2
		GetHeroLastSeenInfo = function(pid)
			for slot = 1, 5 do
				if dire[slot]:GetPlayerID() == pid then
					local loc = slot <= 2 and dire[slot]._loc or Vector(400, 400, 0)
					return { { location = loc, time_since_seen = slot <= 2 and 0 or ago } }
				end
			end
			return {}
		end
		local enemies, ourHeroes = X.FightCounts()
		T.eq(enemies, 5, "2 visible + 3 seen 2s ago next to her")
		T.eq(ourHeroes, 1, "her alone")
		ago = 4
		Stub.time = Stub.time + 1
		enemies = X.FightCounts()
		T.eq(enemies, 2, "the three were last seen 4s ago: only the visible two")
	end)
end)
