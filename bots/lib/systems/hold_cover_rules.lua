-- Pure rules of the hold cover (hold_cover.lua, #294): may a bot that waits on a defend step leave it for an enemy hero
-- who is on an ally near it? No API calls, so tests/test_hold_cover.lua can pin them.
--
-- Maintainer, 2026-12-25, after game 251: "i also see some hero standing behind ancient, when their ally nearby is being
-- engaged, they do not come to cover. bot should cover nearby ally even when waiting behind tower/ancient". In games
-- 240-251 a bot on a tower hold stood within 700 of an ally under half HP that enemy heroes were hitting 63 times
-- ([SHy-BOARD] hold-ally-hit, a log line only); ours were at least as many there in 58, and the ally died within 8 s in
-- 14. All limits below are choices, not game data.
local HoldCoverRules = {}

-- An ally is hit when an enemy hero damaged him in the last HIT seconds; a waiting bot looks every SCAN seconds.
HoldCoverRules.HIT = 1
HoldCoverRules.SCAN = 0.5
-- "Nearby": how far the ally may be from the waiting bot. In the base more: the rims are about 2000 from the Ancient.
HoldCoverRules.REACH = { lane = 1200, base = 1600 }
-- How far the enemy hero may be: on a lane from the spot the bot waited at, in the base from our Ancient (the high ground
-- radius of defend_lane_rules.lua, 2600). A chase past it is not a cover.
HoldCoverRules.LEASH = { lane = 1200, base = 2600 }
-- After a cover that ended at the leash the bot goes back to its wait: no new one for BACK seconds (a new one starts from
-- where the bot is, so the leash would move out with it).
HoldCoverRules.BACK = 5
-- The bot is at its waiting spot within this distance of it (the leash then counts from the spot, else from the bot).
HoldCoverRules.AT_SPOT = 800
-- A bot under HP does not go; one that goes comes back under KEEP_HP.
HoldCoverRules.HP = 0.4
HoldCoverRules.KEEP_HP = 0.25
-- The ally is engaged, not only poked: under ALLY_HP, disabled, hitting an enemy hero himself, or with the hitter within
-- ON_HIM.
HoldCoverRules.ALLY_HP = 0.6
HoldCoverRules.ON_HIM = 600
-- The heroes within NEAR of the ally are counted: on a lane at most as many of them as of us, in the base one more.
HoldCoverRules.NEAR = 1200
HoldCoverRules.MORE = { lane = 0, base = 1 }
-- A cover runs KEEP seconds past the last look that wanted it, so the bot does not turn around between two hits.
HoldCoverRules.KEEP = 2

local STEPS = {
	["lane-hold"] = "lane",
	["lane-chip"] = "lane",
	["lane-defend"] = "lane",
	["lane-back"] = "lane",
	["lane-wave"] = "lane",
	["lane-creep"] = "lane",
	["lane-fog"] = "lane",
	["wave-hold"] = "lane",
	["forecast-hold"] = "lane",
	["group-up"] = "base",
	["hg-spot"] = "base",
	["hg-fight"] = "base",
	["hg-back"] = "base",
	["hg-wait"] = "base",
	["hg-near"] = "base",
	["hg-wave"] = "base",
	["hg-meet"] = "base",
	["hg-sweep"] = "base",
	["ancient-heroes"] = "base",
	["ancient-creeps"] = "base",
	["ancient-hit"] = "base",
}

-- Whys of a step that is not left: a group-up's fall back, a pressed or leashed bot, a go's wait for its opener (it ends
-- within a second).
local NOT_LEFT = { "outnumbered-fallback", "leash-back", "pressed", "board-wait", "board-over-forecast" }

-- The kind of wait a defend step is: "lane" (at a T1 / T2), "base", or nil for one that is not left (NOT_LEFT, and the
-- steps not listed above: back-off, last-stand, a fight). A wave-hit (why=<step>/<why>) is the step it stands in for.
function HoldCoverRules.Kind(step, why)
	why = tostring(why)
	for _, word in ipairs(NOT_LEFT) do
		if string.find(why, word, 1, true) ~= nil then
			return nil
		end
	end
	if step == "wave-hit" then
		step = string.match(why, "^([^/]+)/")
	end
	return STEPS[step]
end

-- Steps a fight one of ours just opened (open_fight.lua, #228) takes the bot out of too: those that back off from their
-- numbers, and a go's wait for its opener.
local OPEN_LEFT = { "back-off", "outnumbered-fallback", "pressed", "board-wait" }

-- Does the bot leave this defend step for an opened fight? Every wait (Kind), and OPEN_LEFT.
function HoldCoverRules.LeftForOpen(step, why)
	if HoldCoverRules.Kind(step, why) ~= nil then
		return true
	end
	local text = tostring(step) .. "/" .. tostring(why)
	for _, word in ipairs(OPEN_LEFT) do
		if string.find(text, word, 1, true) ~= nil then
			return true
		end
	end
	return false
end

-- Does the bot leave its wait for this ally? s = {
--   kind      Kind's answer
--   hp        the bot's HP ratio
--   allyHp    the ally's HP ratio; disabled: he is; fighting: he attacks an enemy hero
--   foe       an enemy hero who hits him can be attacked inside the leash
--   foeDist   the nearest such hitter's distance to him, whoever it is (nil: none in sight)
--   enemies   enemy heroes near him; allies: ours, he and the bot included
-- }. Returns go and why: "cover", or "hp", "poke", "outnumbered", "unseen" (nobody in sight hits him), "far".
function HoldCoverRules.Decide(s)
	if (s.hp or 0) < HoldCoverRules.HP then
		return false, "hp"
	end
	if s.foeDist == nil then
		return false, "unseen"
	end
	if
		not (s.disabled or s.fighting or (s.allyHp or 1) < HoldCoverRules.ALLY_HP or s.foeDist <= HoldCoverRules.ON_HIM)
	then
		return false, "poke"
	end
	if (s.enemies or 0) > (s.allies or 0) + (HoldCoverRules.MORE[s.kind] or 0) then
		return false, "outnumbered"
	end
	if not s.foe then
		return false, "far"
	end
	return true, "cover"
end

-- Why a running cover ends now, or nil. s = { alive, seen (he can be attacked), inLeash, hp (the bot's), left (seconds
-- until the KEEP clock runs out) }.
function HoldCoverRules.EndWhy(s)
	if not s.alive then
		return "dead"
	end
	if not s.seen then
		return "lost"
	end
	if not s.inLeash then
		return "far"
	end
	if (s.hp or 0) < HoldCoverRules.KEEP_HP then
		return "hp"
	end
	if (s.left or 0) <= 0 then
		return "quiet"
	end
	return nil
end

return HoldCoverRules
