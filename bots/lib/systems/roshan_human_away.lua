-- The human who ordered Roshan, then stayed away from the pit (#306 round 9, game 276 t=2721-2764: his Roshan ping went
-- with n=5, four bots gathered ~1000 from the pit and waited for him while he fought Sniper 4000-7400 away, until
-- enemies came at t=2764). Maintainer, 2026-12-28: "bots can go without human confirmation if they can fit 4 and no
-- urgency for other mode". The gather (mode_roshan_generic.lua Think, RoshanGather) asks Skip every think while it
-- counts the ordering human: once he is away (RoshanRules.HumanAway: outside the grouped ring, not closer for 10 s), the
-- gather stops waiting for him when the bots fit Roshan without him (the commit fit, GroupFitAt, with him left out)
-- and no other mode is urgent (a base defence the Roshan window would yield to, a defend ping, an enemy hero at our
-- Ancient). The go gate is the commit fit plus the damage check the gather's weak-group drop reads, both without him,
-- read again every second until a bot commits on a go; that go then holds for the take, until he comes closer or no
-- gather counts him. A failed fit or an urgent defence keeps the old wait (the 40 s cap, then the commit fit). The X-ping near
-- Roshan is not handled here (#576).
-- Log, on each change of the decision per human: [SHy-ROSH] t= <team> <hero> human-away go|wait|end why=fit|no-fit|
--   urgent|closer hero=<human> dist= best=<closest so far> still=<seconds not closer> urgent=<why|-> fit=<the fit's why>
-- Cost: nothing while no gather counts a human; then one distance per human per think and the fit at most once a second
-- per team.
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local RoshanRules = require(GetScriptDirectory() .. "/lib/systems/roshan_rules")
local GatherCampRules = require(GetScriptDirectory() .. "/lib/systems/gather_camp_rules")

local HumanAway = {}
-- The decision is read again after this many seconds.
HumanAway.RECHECK = 1
-- An enemy hero this close to our Ancient is urgent (roshan_window.lua BASE_HERO_RADIUS).
HumanAway.BASE_RADIUS = 2200

-- team -> { tracks = { [pid] = RoshanRules.HumanAwayTrack }, decisions = { [pid] = { go =, why =, at =, track = } } }
local states = {}

local function TeamState(team)
	local s = states[team]
	if s == nil then
		s = { tracks = {}, decisions = {} }
		states[team] = s
	end
	return s
end

-- Why another mode is urgent, or nil: the same base-defence read the Roshan window's call yields to
-- (roshan_window.lua DefendNeeded, TempoRules.CALL_DEFEND), a defend ping in the last 5 s, an enemy hero at our Ancient.
local function Urgent(team)
	local TempoRules = require(GetScriptDirectory() .. "/lib/systems/tempo_rules")
	local DefendSplit = require(GetScriptDirectory() .. "/lib/systems/defend_split")
	local okDesire, desire = pcall(DefendSplit.DefendDesire, TempoRules.CALL_DEFEND, team)
	if okDesire and type(desire) == "number" and desire >= TempoRules.CALL_DEFEND then
		return "defend"
	end
	local gameStates = Fu.Utils.GameStates
	if
		gameStates ~= nil
		and gameStates.defendPings ~= nil
		and GameTime() - (gameStates.defendPings.pingedTime or -999) <= 5
	then
		return "defend-ping"
	end
	local ancient = GetAncient(team)
	if ancient ~= nil and Fu.Utils.CountEnemyHeroesNear(ancient:GetLocation(), HumanAway.BASE_RADIUS) >= 1 then
		return "base"
	end
	return nil
end

local function Short(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

-- The ordering humans the gather goes without now: { [pid] = true }, or nil. humanSet: the gather's humans whose
-- Roshan order ran (RoshanGather). fitFn(skip): the commit fit with `skip` left out, returns ok, why. log: the mode's
-- RoshLog. committed: the calling bot's commit runs (a go then holds until he comes closer or the track goes stale).
function HumanAway.Skip(pit, humanSet, fitFn, log, committed)
	if pit == nil or humanSet == nil or next(humanSet) == nil then
		return nil
	end
	local team, now = GetTeam(), DotaTime()
	local s = TeamState(team)
	local ring = GatherCampRules.GROUP_RING
	local skip = nil
	for slot = 1, #GetTeamPlayers(team) do
		local ally = GetTeamMember(slot)
		local pid = ally ~= nil and ally:GetPlayerID() or nil
		if pid ~= nil and humanSet[pid] and ally:IsAlive() then
			local dist = GetUnitToLocationDistance(ally, pit)
			local track = RoshanRules.HumanAwayTrack(s.tracks[pid], dist, now)
			s.tracks[pid] = track
			local d = s.decisions[pid]
			if RoshanRules.HumanAway(track, dist, now, ring) then
				-- A go a bot committed on stays for the take: the fit is a commit-time read, and Roshan's hits on the
				-- group would fail it mid-fight and put the human back into the gather's wait.
				if d ~= nil and d.go and d.track == track and committed then
					d.latched = true
				end
				local latched = d ~= nil and d.latched == true and d.track == track
				if not latched and (d == nil or d.track ~= track or now < d.at or now - d.at >= HumanAway.RECHECK) then
					local urgent = Urgent(team)
					local fitOk, fitWhy = false, "-"
					if urgent == nil then
						fitOk, fitWhy = fitFn({ [pid] = true })
					end
					local go, why = RoshanRules.GoWithoutHuman(fitOk, urgent)
					if d == nil or d.track ~= track or d.go ~= go or d.why ~= why then
						log(
							"human-away %s why=%s hero=%s dist=%.0f best=%.0f still=%.0f urgent=%s fit=%s",
							go and "go" or "wait",
							why,
							Short(ally),
							dist,
							track.best,
							now - track.at,
							tostring(urgent or "-"),
							tostring(fitWhy)
						)
					end
					d = { go = go, why = why, at = now, track = track }
					s.decisions[pid] = d
				end
				if d.go then
					skip = skip or {}
					skip[pid] = true
				end
			elseif d ~= nil and d.track == track then
				-- He came closer (or into the ring): the gather waits for him again.
				log(
					"human-away end why=closer hero=%s dist=%.0f best=%.0f was=%s",
					Short(ally),
					dist,
					track.best,
					d.go and "go" or "wait"
				)
				s.decisions[pid] = nil
			end
		end
	end
	return skip
end

return HumanAway
