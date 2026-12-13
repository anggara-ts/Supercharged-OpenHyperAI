-- A Roshan commit is a team decision (#404, game 131 live 28:35, maintainer: "dire team gathered. but only kotl went
-- to roshan first, not altogether"). Each bot used to commit on its own count: at t=1714 Keeper committed
-- `grouped=4/5 by=arrived` and walked in alone, Templar Assassin committed at t=1722 and Bex, Huskar and Dazzle at
-- t=1723 (`by=full`), and Keeper dropped at t=1732 after tanking alone. Now the first bot that commits stamps its team,
-- and every other bot of the call within GatherCampRules.GROUP_RING of the pit commits in its next think.
-- Log: [SHy-ROSH] commit by=team from=<hero>.
local RoshanTeamCommit = {}
local GatherCampRules = require(GetScriptDirectory() .. "/lib/systems/gather_camp_rules")

-- A stamp pulls the others for this long after the commit (seconds); a bot that reaches the ring later counts the
-- group itself (full / arrived).
RoshanTeamCommit.FRESH = 5
-- Commits whose pits are further apart than this are different takes (the pit moves at the day / night change).
RoshanTeamCommit.SAME_PIT = 600
-- Same length as the bot's own commit (mode_roshan_generic.lua Think: now + 25).
RoshanTeamCommit.COMMIT_FOR = 25

-- One stamp per team: { at=, bot=, from=, pit= }. Module tables are per team already; keyed by team like the other
-- per-team tables.
local stamps = {}

-- Pure: whether this bot joins a team-mate's commit.
-- s: committed (this bot already is), stampAt (nil: no stamp), now, committerCommitted (the stamping bot still is),
-- pitGap (stamp pit to this bot's pit), dist (this bot to the pit), safe (this bot's own engage check).
-- Returns adopt, why.
function RoshanTeamCommit.ShouldAdopt(s)
	if s.committed then
		return false, "self"
	end
	if s.stampAt == nil then
		return false, "none"
	end
	if s.now < s.stampAt or s.now - s.stampAt > RoshanTeamCommit.FRESH then
		return false, "stale"
	end
	if not s.committerCommitted then
		return false, "ended"
	end
	if s.pitGap == nil or s.pitGap > RoshanTeamCommit.SAME_PIT then
		return false, "other-pit"
	end
	if s.dist == nil or s.dist > GatherCampRules.GROUP_RING then
		return false, "outside"
	end
	if not s.safe then
		return false, "unsafe"
	end
	return true, "team"
end

local function isCommitted(unit, now)
	return unit ~= nil and unit._roshCommitUntil ~= nil and now < unit._roshCommitUntil
end

-- Called every gather think before the bot's own commit check. Stamps this bot's own commit (one think after it was
-- made), or makes the bot commit with the stamp. log: the mode's RoshLog. Returns true when it adopted.
function RoshanTeamCommit.Sync(bot, pit, safe, grouped, required, log)
	if bot == nil or pit == nil then
		return false
	end
	local now = DotaTime()
	local team = GetTeam()
	local stamp = stamps[team]
	local committed = isCommitted(bot, now)
	if not committed then
		bot._roshCommitFrom = nil
	end
	local stampLive = stamp ~= nil and stamp.bot ~= nil and isCommitted(stamp.bot, now)
	if committed then
		-- Its own commit (not one it joined): stamp the team unless a live stamp is there already.
		if bot._roshCommitFrom == nil and not stampLive then
			stamps[team] = {
				at = now,
				bot = bot,
				from = (string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				pit = pit,
			}
		end
		return false
	end
	local dist = GetUnitToLocationDistance(bot, pit)
	local pitGap = nil
	if stamp ~= nil and stamp.pit ~= nil then
		pitGap = (stamp.pit - pit):Length2D()
	end
	local adopt = RoshanTeamCommit.ShouldAdopt({
		committed = false,
		stampAt = stamp ~= nil and stamp.at or nil,
		now = now,
		committerCommitted = stampLive,
		pitGap = pitGap,
		dist = dist,
		safe = safe,
	})
	if not adopt then
		return false
	end
	bot._roshCommitUntil = now + RoshanTeamCommit.COMMIT_FOR
	bot._roshCommitPit = pit
	bot._roshArmorPending = true
	bot._roshCommitFrom = stamp.from
	if log ~= nil then
		log(
			"commit by=team from=%s grouped=%d/%d dist=%d lag=%.1f",
			tostring(stamp.from),
			grouped or 0,
			required or 0,
			math.floor(dist),
			now - stamp.at
		)
	end
	return true
end

return RoshanTeamCommit
