-- A Roshan commit is a team decision (#404, game 131 live 28:35, maintainer: "dire team gathered. but only kotl went
-- to roshan first, not altogether"). Each bot used to commit on its own count: at t=1714 Keeper committed
-- `grouped=4/5 by=arrived` and walked in alone, Templar Assassin committed at t=1722 and Bex, Huskar and Dazzle at
-- t=1723 (`by=full`), and Keeper dropped at t=1732 after tanking alone. Now the first bot that commits stamps its team,
-- and every other bot of the call within GatherCampRules.GROUP_RING of the pit commits in its next think, as long as
-- that bot is still in the take.
-- Log: [SHy-ROSH] commit by=team from=<hero>.
local RoshanTeamCommit = {}
local GatherCampRules = require(GetScriptDirectory() .. "/lib/systems/gather_camp_rules")

-- A committed bot refreshes its team's stamp every think it is in the take, so a stamp older than this (seconds) means
-- its bot left the take (dropped, died, left the mode with its commit time still running) and pulls nobody.
RoshanTeamCommit.FRESH = 5
-- A joined bot logs its commit at most this often (seconds).
RoshanTeamCommit.LOG_EVERY = 5
-- Commits whose pits are further apart than this are different takes (the pit moves at the day / night change).
RoshanTeamCommit.SAME_PIT = 600
-- Same length as the bot's own commit (mode_roshan_generic.lua Think: now + 25).
RoshanTeamCommit.COMMIT_FOR = 25

-- One stamp per team: { at=, bot=, from=, pit= }. Module tables are per team already; keyed by team like the other
-- per-team tables.
local stamps = {}

-- Pure: whether this bot stamps its team. s: committed, joined (it is committed because it joined a stamp).
-- Every think of its own commit, not only the first: a stamp written once went stale for a bot that committed first
-- again in a later gather, and nobody joined (review of #404).
function RoshanTeamCommit.ShouldStamp(s)
	if not s.committed then
		return false, "not-committed"
	end
	if s.joined then
		return false, "joined"
	end
	return true, "own"
end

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

-- Called every gather think before the bot's own commit check. Stamps this bot's own commit (from the think after it
-- was made, then every think), or makes the bot commit with a fresh stamp. log: the mode's RoshLog. Returns true when
-- it adopted.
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
	if committed then
		if RoshanTeamCommit.ShouldStamp({ committed = true, joined = bot._roshCommitFrom ~= nil }) then
			stamps[team] = {
				at = now,
				bot = bot,
				from = (string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				pit = pit,
			}
		end
		return false
	end
	local stampLive = stamp ~= nil and stamp.bot ~= nil and stamp.bot ~= bot and isCommitted(stamp.bot, now)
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
	if log ~= nil and now >= (bot._roshTeamCommitLogAt or -999) then
		bot._roshTeamCommitLogAt = now + RoshanTeamCommit.LOG_EVERY
		log(
			"commit by=team from=%s grouped=%d/%d dist=%d",
			tostring(stamp.from),
			grouped or 0,
			required or 0,
			math.floor(dist)
		)
	end
	return true
end

return RoshanTeamCommit
