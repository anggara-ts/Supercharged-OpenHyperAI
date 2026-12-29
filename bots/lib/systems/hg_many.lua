-- Up their high ground while four or five of theirs live: may we go? The maintainer's decision (2026-12-26, #405):
-- "depends on their tower and net worth i think (if net worth not readable, use team kill count). when all tower down,
-- 5v4 is okay". Asked by a strength push before it picks a tier 3 tower or a building behind it and until its
-- high-ground go (strength_push.lua), and by an ordinary lane push below their high ground (push.lua). Not by a push
-- window (their dead heroes, our Aegis) and not by a human's order.
--
-- The numbers come from 268 strength pushes up the high ground against four or five living, 81 games up to 253 (lost:
-- no building and more of ours dead than theirs). Behind a standing tier 3 with a lead of 30% or more 12% were lost,
-- with 15 to 30% 30%, with less 29%. Where that tier 3 was down: 73% when we were behind, 4 to 23% when ahead. This
-- rule lets 208 of the 265 with a full read go (44% took a building, 16% lost) and stops 57 (19% took one, 42% lost).
--
-- Five of theirs living (#87 / #598 item 300, the maintainer's decision of 2026-12-29, Q24: "no high-ground push against
-- five living enemies without an Aegis or an advantage window"): no go up their high ground while all five live (those
-- back within BACK_SOON counted), unless we hold the Aegis (then the net worth / kills rule below decides). In the #598
-- item 300 count 8 of the 21 pushes up against five living were lost (no building, more of ours dead), against a target
-- under 20%.
-- An advantage window (their dead, our Aegis) never asks this rule, nor does a human's order. why=five-alive. A strength
-- push past its high-ground go asks the five-alive answer alone (HgMany.FiveAliveRefuses, at=go; headless game 326
-- t=2400-2423: the go came at alive=5/3, two respawned, and three bots walked up to their bottom T3 at alive=5/5).
--
-- Line, on a new answer or every 30 s per team, lane and question: [SHy-PUSH] hg-many ok= why= at=start|run|go|gate lane=
-- ours= theirs= t3= towers= nw= kills= need= aegis= late=.
local Dota = require(GetScriptDirectory() .. "/lib/dota/index")
local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
local Tower = Dota.Tower

local HgMany = {}
-- Choices, not game data. NW_LEAD: our net worth lead over theirs behind a standing tier 3; KILL_LEAD: the same in
-- kills when their net worth can't be read; AEGIS: this much of it is enough with the Aegis (as in StrengthRules);
-- RUN_NW, RUN_KILLS: asked again on the way up, this much less is enough, so a small change does not turn it around.
HgMany.MANY = 4
HgMany.ALL = 5
HgMany.NW_LEAD = 0.3
HgMany.KILL_LEAD = 15
HgMany.AEGIS = 0.6
HgMany.RUN_NW = 0.05
HgMany.RUN_KILLS = 2
-- An enemy back within this many seconds counts as living.
HgMany.BACK_SOON = 10
-- A net worth read older than this is no read (the strength push reads it every 2.5 s).
local NOTE_FRESH = 10
local LOG_SECONDS = 30

-- s: theirs (their heroes living, BACK_SOON counted), ours, t3Up (this lane's tier 3 stands), baseTowers (their tier 3
-- and tier 4 towers standing, 0 to 5), nwPct (our lead as a share of their net worth, nil: not readable), killLead (our
-- kills minus theirs), aegis (we hold it), late (the late-even push: all five living, their ultimates ready), running
-- (on the way up). Returns ok, why ("few-alive", "five-alive", "towers-down", "nw", "kills"), need (the lead asked for).
function HgMany.Rule(s)
	if (s.theirs or 0) < HgMany.MANY then
		return true, "few-alive", 0
	end
	-- Five of theirs living: only with the Aegis (Q24).
	if s.theirs >= HgMany.ALL and not s.aegis then
		return false, "five-alive", 0
	end
	if s.baseTowers == 0 and (s.ours or 0) > s.theirs then
		return true, "towers-down", 0
	end
	-- Not behind is enough where the tier 3 is down, and for the late-even push.
	local strong = s.t3Up and not s.late
	local factor = s.aegis and HgMany.AEGIS or 1
	if s.nwPct ~= nil then
		local need = (strong and HgMany.NW_LEAD * factor or 0) - (s.running and HgMany.RUN_NW or 0)
		return s.nwPct >= need, "nw", need
	end
	local need = (strong and HgMany.KILL_LEAD * factor or 0) - (s.running and HgMany.RUN_KILLS or 0)
	return (s.killLead or 0) >= need, "kills", need
end

-- What a strength push just read for this team: both net worths (nil: not readable) and whether we hold the Aegis.
local notes = {}
function HgMany.Note(team, ourNw, theirNw, aegis, now)
	local pct = nil
	if ourNw ~= nil and theirNw ~= nil and theirNw > 0 then
		pct = (ourNw - theirNw) / theirNw
	end
	notes[team] = { nwPct = pct, aegis = aegis == true, at = now }
end

local TIER_3 = { [LANE_TOP or 1] = Tower.Top3, [LANE_MID or 2] = Tower.Mid3, [LANE_BOT or 3] = Tower.Bot3 }
local function towerStands(team, id)
	local tower = GetTower(team, id)
	return tower ~= nil and not tower:IsNull() and tower:IsAlive()
end
-- The living heroes and the deaths of a team.
local function heroes(team)
	local living, deaths = 0, 0
	for _, playerId in ipairs(GetTeamPlayers(team) or {}) do
		living = living + (IsHeroAlive(playerId) and 1 or 0)
		deaths = deaths + (GetHeroDeaths(playerId) or 0)
	end
	return living, deaths
end
-- Heroes, kills and towers for our team, read once a second.
local facts = {}
local function read(team)
	local now = DotaTime()
	local f = facts[team]
	if f ~= nil and now >= f.at and now - f.at < 1 then
		return f
	end
	local enemy = GetOpposingTeam()
	f = { at = now, tier3 = {}, baseTowers = 0, t4Up = 0 }
	for lane, id in pairs(TIER_3) do
		f.tier3[lane] = towerStands(enemy, id)
		f.baseTowers = f.baseTowers + (f.tier3[lane] and 1 or 0)
	end
	for _, id in ipairs({ Tower.Base1, Tower.Base2 }) do
		f.t4Up = f.t4Up + (towerStands(enemy, id) and 1 or 0)
	end
	f.baseTowers = f.baseTowers + f.t4Up
	local ours, ourDeaths = heroes(team)
	local theirs, theirDeaths = heroes(enemy)
	f.ours = ours
	f.theirs = theirs + KillWindow.EnemiesBackWithin(HgMany.BACK_SOON)
	f.killLead = theirDeaths - ourDeaths
	facts[team] = f
	return f
end
-- Their tier 3 and tier 4 towers still standing, 0 to 5.
function HgMany.BaseTowersUp(team)
	return read(team).baseTowers
end
-- Both of their T4 towers down (their Ancient can be hit), from the same once-a-second read.
function HgMany.T4sDown(team)
	return read(team).t4Up == 0
end

local lastLog = {}
local function log(team, lane, at, s, ok, why, need)
	local now = DotaTime()
	local key = string.format("%d/%d/%s", team, lane, at)
	local answer = why .. tostring(ok)
	local last = lastLog[key]
	if why == "few-alive" or last ~= nil and last.answer == answer and now - last.at < LOG_SECONDS then
		return
	end
	lastLog[key] = { answer = answer, at = now }
	print(
		string.format(
			"[SHy-PUSH] t=%.0f %s hg-many ok=%s why=%s at=%s lane=%d ours=%d theirs=%d t3=%s towers=%d nw=%s kills=%d need=%.2f aegis=%s late=%s",
			now,
			team == TEAM_RADIANT and "radiant" or "dire",
			tostring(ok),
			why,
			at,
			lane,
			s.ours,
			s.theirs,
			s.t3Up and "up" or "down",
			s.baseTowers,
			s.nwPct ~= nil and string.format("%.2f", s.nwPct) or "-",
			s.killLead,
			need,
			tostring(s.aegis == true),
			tostring(s.late == true)
		)
	)
end
-- May our team go up their high ground on this lane now? at: "start" (a strength push picks its lane), "run" (one is on
-- its way up) or "gate" (an ordinary push stands below); late: the late-even push. Returns ok, why.
local function inputs(team, lane, at, late)
	local f, note = read(team), notes[team]
	if note ~= nil and math.abs(DotaTime() - note.at) > NOTE_FRESH then
		note = nil
	end
	return {
		theirs = f.theirs,
		ours = f.ours,
		t3Up = f.tier3[lane],
		baseTowers = f.baseTowers,
		nwPct = note ~= nil and note.nwPct or nil,
		killLead = f.killLead,
		aegis = note ~= nil and note.aegis,
		late = late,
		running = at == "run",
	}
end
function HgMany.Allows(team, lane, at, late)
	local s = inputs(team, lane, at, late)
	local ok, why, need = HgMany.Rule(s)
	log(team, lane, at, s, ok, why, need)
	return ok, why
end
-- Five of theirs living (BACK_SOON counted) and no Aegis: HgMany.Rule's five-alive answer alone (Q24 of 2026-12-29), for
-- a strength push already past its high-ground go (strength_push.lua): the net worth / kills answers were settled at the
-- go and are not asked again. Logged as at=go. Returns refused.
function HgMany.FiveAliveRefuses(team, lane)
	local s = inputs(team, lane, "go", false)
	local ok, why, need = HgMany.Rule(s)
	if ok or why ~= "five-alive" then
		return false
	end
	log(team, lane, "go", s, ok, why, need)
	return true
end
-- The lanes a strength push may pick: without those whose next building is up the high ground (tier 3 and more, see
-- StrengthRules.HighGroundTier) while the answer is no. Returns them and how many were left out.
function HgMany.OpenLanes(team, entries, late)
	local open, refused = {}, 0
	for _, entry in ipairs(entries) do
		if (entry.tier or 0) < 3 or HgMany.Allows(team, entry.lane, "start", late) then
			open[#open + 1] = entry
		else
			refused = refused + 1
		end
	end
	return open, refused
end
return HgMany
