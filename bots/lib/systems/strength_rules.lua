-- Shared bot system: pure rules of the strength push (#12, no bot API calls, tested with plain numbers in
-- tests/test_strength_rules.lua). bots/lib/systems/strength_push.lua reads the game and calls these.
--
-- Game 074 (45:30-47:00): Radiant's bots farmed jungle camps with Dire's mid T3 and mid ranged barracks down; a push
-- only started after kills / Aegis, a pushed wave or a ping. The strength push compares the teams (levels, net worth
-- as far as it is readable, our ultimates, alive counts, Aegis) and, when clearly ahead with nothing to defend,
-- sends the group to one lane for a window of ~40s. Game 074 itself was NOT such a case: Radiant was behind
-- (avg level 17 vs 19.6, bot net worth 50.4k + a human vs 69.1k), so the rule must hold back there.
local StrengthRules = {}

-- Thresholds. The lead thresholds (nwLeadPct, lvlLead*) are multiplied by the scale (StrengthRules.SetScale), the
-- knob a difficulty profile can turn: under 1 pushes on a smaller lead, over 1 needs a bigger one.
-- Conservative on purpose (maintainer, 2026-11-23: a human can order a push with !push, #225; "need more data"):
-- only a clear lead fires, and the strength-skip / strength-compare lines give the numbers to tune these.
StrengthRules.DEFAULTS = {
	nwLeadPct = 0.2, -- net worth lead (our - their) / their
	lvlLeadAlone = 2.5, -- average level lead that is enough on its own (net worth not behind)
	lvlLeadWithNw = 1.0, -- average level lead needed next to a net worth lead (net worth reads are a lower bound)
	nwBehindPct = -0.05, -- net worth this far behind blocks the level route
	lvlBehind = -1.0, -- average level this far behind: always skip
	aegisFactor = 0.6, -- with the Aegis the lead thresholds are this much of normal
	endFactor = 0.5, -- during a window the lead may drop to this much of the start threshold
	minAlive = 4, -- our alive heroes at least
	-- #405 (maintainer, 2026-12-25): how many of ours must take part in a running window while the team pre-defends, the
	-- bots the defend forecast sent home left out (StrengthRules.EndWhy "few-pushers"). Three is a choice: with one or two of
	-- five sent the others go on; minAlive (4) would end it on the second send.
	minPushers = 3,
	defendDesire = 0.4, -- any GetDefendLaneDesire at or above this: defend first
	holdSeconds = 40, -- window length from the arrival at the lane front (the card asks ~30-45s)
	gatherSeconds = 45, -- no 2+ allies at the lane front this long after the start: end
	extendSeconds = 20, -- extra hold while the target is still losing HP
	hgGoSeconds = 45, -- a target inside their base: no high-ground go this long after the arrival ends it (a choice)
	cooldown = 20, -- seconds after an end before a new window
	cooldownAfterFall = 5, -- after the target fell (chain to the next building)
	maxNwAge = 120, -- an enemy net worth read older than this is stale
	-- Stale enemy reads still count with their last value (items never shrink, so it is a lower bound), up to this many
	-- heroes; more stale heroes than this is unknown. Game 081: Dire led 37.6k to 30.9k but skipped the push 28 times
	-- from 24:43 (why=no-lead-nw-unknown) because one Radiant hero had not been seen for 2 minutes (maintainer: "minute
	-- 32 bots still farms. is the networth based push not kick off?").
	maxStaleHeroes = 2,
}
local scale = 1
function StrengthRules.SetScale(value)
	value = tonumber(value) or 1
	scale = math.max(0.5, math.min(2, value))
	return scale
end
function StrengthRules.GetScale()
	return scale
end
local D = StrengthRules.DEFAULTS

-- An enemy's item read (#533, game 243). Returns value, peak. value is the latest read while it has items, else the
-- earlier value (a read with no items must not drop him to 0). peak is the highest read ever, kept for the log only.
-- The old compare used the peak against our own current read: at t=5102-5138 Radiant read itself 103,125 and Dire's
-- read of Radiant was 109,895; Dire read itself 104,545-108,935 and Radiant's read of Dire was 110,515. Each team read
-- the other 5-7% richer than it read itself (sold, consumed and dropped items stay in a peak).
function StrengthRules.EnemyItemsRead(items, prev)
	local prevValue = prev ~= nil and prev.value or 0
	local peak = math.max(items or 0, prev ~= nil and (prev.peak or prevValue) or 0)
	if (items or 0) > 0 then
		return items, peak
	end
	return prevValue, peak
end

-- Team net worth from per-player reads. reads = { [pid] = { value=, at= } } for every player of the team, a missing
-- or stale (older than maxAge) entry makes the total unknown (nil): an unread hero must not count as 0.
-- Sum of the reads of playerIds. A hero never read (or read as 0) makes it unknown (nil). A read older than maxAge is
-- stale: with maxStale nil any stale read makes it unknown; else up to maxStale stale reads count with their last
-- value. Returns total (or nil), the number of stale reads counted.
function StrengthRules.TeamTotal(playerIds, reads, now, maxAge, maxStale)
	local total, stale = 0, 0
	for _, pid in ipairs(playerIds or {}) do
		local read = reads and reads[pid]
		if read == nil or read.value == nil or read.value <= 0 then
			return nil, stale
		end
		if maxAge ~= nil and now ~= nil and now - (read.at or -math.huge) > maxAge then
			stale = stale + 1
			if maxStale == nil or stale > maxStale then
				return nil, stale
			end
		end
		total = total + read.value
	end
	return total, stale
end

-- The lead. i = { ourNw, theirNw (nil = unknown), ourLvl, theirLvl, aegis, factor (1 = start, endFactor = in a
-- window) }. Returns ok, lead ("nw" | "lvl"), why (when not ok), nwPct (nil when unknown), lvlLead.
function StrengthRules.Lead(i)
	local factor = (i.factor or 1) * scale
	if i.aegis then
		factor = factor * D.aegisFactor
	end
	local lvlLead = (i.ourLvl or 0) - (i.theirLvl or 0)
	local nwPct = nil
	if i.ourNw ~= nil and i.theirNw ~= nil and i.theirNw > 0 then
		nwPct = (i.ourNw - i.theirNw) / i.theirNw
	end
	if lvlLead <= D.lvlBehind then
		return false, nil, "behind-lvl", nwPct, lvlLead
	end
	if nwPct ~= nil and nwPct <= D.nwBehindPct then
		return false, nil, "behind-nw", nwPct, lvlLead
	end
	if nwPct ~= nil and nwPct >= D.nwLeadPct * factor and lvlLead >= D.lvlLeadWithNw * factor then
		return true, "nw", nil, nwPct, lvlLead
	end
	if lvlLead >= D.lvlLeadAlone * factor then
		return true, "lvl", nil, nwPct, lvlLead
	end
	return false, nil, nwPct == nil and "no-lead-nw-unknown" or "no-lead", nwPct, lvlLead
end

-- Whether the team may start (or keep) a strength push. i = the Lead inputs plus
--   laning (bool), baseThreat (bool: enemy heroes or creeps at our base), defendDesire (max over lanes),
--   defendPing (bool), preDefend (bool: the defend forecast holds the team, DefendForecast.TeamPreDefend), aliveUs,
--   aliveThem, ultsReady, ultsTotal (our cores with a learned ultimate), and for the
--   late-even push now, teamSize, ultsReadyAll (StrengthRules.LateEven).
-- Returns ok, why (the skip reason, or the kind when ok: "nw", "lvl" or "late-even"), nwPct, lvlLead, lateWhy (the
-- LateEven verdict when there was no lead).
function StrengthRules.Decide(i)
	if i.laning then
		return false, "laning"
	end
	if i.baseThreat and not i.baseCreepsCovered then
		return false, "base"
	end
	if i.defendPing then
		return false, "defend-ping"
	end
	if (i.defendDesire or 0) >= D.defendDesire then
		return false, "defend"
	end
	-- #388 (live game 131): the defend forecast's sent bots hold their defend lift (DefendForecast.TeamPreDefend).
	if i.preDefend then
		return false, "pre-defend"
	end
	local aliveUs, aliveThem = i.aliveUs or 0, i.aliveThem or 0
	if aliveUs < D.minAlive or aliveUs < aliveThem then
		return false, "alive"
	end
	local ok, lead, why, nwPct, lvlLead = StrengthRules.Lead(i)
	if not ok then
		-- No lead: the late-game push of an even game (StrengthRules.LateEven) may still go.
		local lateOk, lateWhy = StrengthRules.LateEven(i, nwPct, lvlLead)
		if lateOk then
			return true, "late-even", nwPct, lvlLead, lateWhy
		end
		return false, why, nwPct, lvlLead, lateWhy
	end
	-- Our core ultimates: at least half of the learned ones ready (passives count as ready). The enemy's are unknown.
	local total = i.ultsTotal or 0
	if total > 0 and (i.ultsReady or 0) * 2 < total then
		return false, "ults", nwPct, lvlLead
	end
	return true, lead, nwPct, lvlLead
end

-- Late-game push of an even game (#12, games 083 and 084, maintainer: "min 42 bots are farming instead of pushing",
-- "minute 44 no team pushes", "the bot farms too long is the most users reported and boring"). Neither team led by
-- the 20% / 2.5 levels above (083: Radiant 56.5k vs 52.9k, levels 17.6 vs 17.8; 084: 47.2k vs 50.8k, 17.2 vs 18.2),
-- so nobody pushed from 35:00 to 50:00. After lateEvenTime, with all of us alive and 3+ of our ultimates ready (all
-- heroes, not only the cores), the group pushes the weakest enemy lane anyway, unless clearly behind (the even band:
-- net worth not under lateEvenNwBehind, levels not under lateEvenLvlBehind). The window ends on a lost fight (2 of us
-- dead, StrengthRules.EndWhy "deaths") and re-arms after lateEvenCooldown. i = the Decide inputs plus now (DotaTime),
-- teamSize, ultsReadyAll. Returns ok, why ("late-even", "late-even-nolvl" or the reason it does not apply).
-- From lateEvenNoLvlTime the level gap no longer blocks (#533, a trial; maintainer 2026-12-24: "#533 let's try to not
-- counting level"). Game 243: from t=4036 to t=5085 Radiant was 2.6-3.4 levels behind at -2% to -9% net worth, often
-- with all five alive and 5/5 ultimates ready (t=5085: `strength-skip why=behind-lvl nw=102125/110515 lvl=26.4/29.0
-- late=late-behind-lvl`), and never pushed again; Dire's levels kept climbing toward the cap, so the gap did not close.
-- The verdict is "late-even-nolvl" when the level check would have refused. The net worth band still applies; with net
-- worth unknown (nwPct nil) there is no band, so the level check stays.
-- An enemy not seen for maxNwAge counts with the items he had then, so the read is too low (i.nwStale: how many such
-- enemies are in it). Each one takes lateEvenStaleMargin off the band ("late-nw-stale"). Game 251 t=2716: Radiant read
-- nw=52280/59145 nwsrc=items-stale1 (-12%) and pushed; Dire's own total made it -19%. Over games 243 to 251 one read in
-- ten was 9% or more too low with one such enemy in it, 5% with none.
D.lateEvenTime = 35 * 60
D.lateEvenUlts = 3
D.lateEvenNwBehind = -0.12
D.lateEvenStaleMargin = 0.05
D.lateEvenLvlBehind = -1.5
D.lateEvenNoLvlTime = 60 * 60
D.lateEvenCooldown = 90 -- after a lost fight (deaths, outnumbered)
D.lateEvenRetry = 60 -- after a timeout or any other end
function StrengthRules.LateEven(i, nwPct, lvlLead)
	if (i.now or 0) < D.lateEvenTime then
		return false, "late-early"
	end
	if (i.aliveUs or 0) < (i.teamSize or 5) then
		return false, "late-alive"
	end
	if (i.ultsReadyAll or 0) < D.lateEvenUlts then
		return false, "late-ults"
	end
	if nwPct ~= nil and nwPct < D.lateEvenNwBehind then
		return false, "late-behind-nw"
	end
	if nwPct ~= nil and nwPct < D.lateEvenNwBehind + D.lateEvenStaleMargin * (i.nwStale or 0) then
		return false, "late-nw-stale"
	end
	if (lvlLead or 0) < D.lateEvenLvlBehind then
		if nwPct ~= nil and (i.now or 0) >= D.lateEvenNoLvlTime then
			return true, "late-even-nolvl"
		end
		return false, "late-behind-lvl"
	end
	return true, "late-even"
end

-- The lane to push. lanes = list of { lane=, tier= (1-3 tower, 4 barracks / T4 / Ancient), hp= (target HP ratio),
-- allyDist= (average distance of our alive cores to the lane front) }; entries without a target are left out by the
-- caller. An open enemy high ground (T3 down) comes first, then the weakest outer building (lowest tier, then lowest
-- HP), and the lane closest to our cores breaks ties: cost = allyDist + 3000 * hp + 1500 * (tier - 1), minus 6000
-- for an open high ground. Returns the chosen entry (nil without lanes).
-- kind "late-even" (StrengthRules.LateEven, #12): the weakest outer building first, an open high ground last
-- (+1500 per tier, tier 4 included): an even team takes towers, it does not go up the high ground.
function StrengthRules.LaneCost(entry, kind)
	local tier = entry.tier or 1
	local cost = (entry.allyDist or 0) + 3000 * (entry.hp or 1)
	if tier >= 4 and kind ~= "late-even" then
		cost = cost - 6000
	else
		cost = cost + 1500 * (tier - 1)
	end
	return cost
end
function StrengthRules.PickLane(lanes, kind)
	local best, bestCost = nil, math.huge
	for _, entry in ipairs(lanes or {}) do
		local cost = StrengthRules.LaneCost(entry, kind)
		if cost < bestCost then
			best, bestCost = entry, cost
		end
	end
	return best
end

-- Whether a running window ends. state = { startedAt, aliveAtStart, arrivedAt (nil until 2+ allies reached the lane
-- front), kind ("late-even" or nil) }, i = the Decide inputs at the end threshold (factor = endFactor) plus targetAlive (bool), targetDropping
-- (the target lost HP since the last tick), enemiesAtFront, alliesAtFront (visible heroes near the lane front).
-- sentOff (#405): our alive bots the defend forecast sent home (DefendForecast.SentOff). They are alive but not
-- pushers: alliesAtFront comes without them, and while the team pre-defends (preDefend) fewer than minPushers taking
-- part in the push ends the window ("few-pushers"). pushing: how many of ours take part (strength_push.lua PushingNow);
-- nil: not read, every alive hero that is not sent counts.
-- The hold clock runs from the arrival, so the walk does not eat the window; gatherSeconds without an arrival ends
-- it, and a target still losing HP at the end of the hold gets up to extendSeconds more. Our ultimates are not
-- checked here: they are cast in the fight the push starts. Returns the end reason or nil.
-- A strength-push target whose hold clock runs from the high-ground go (StrengthRules.EndWhy state.highGround): a tier 3
-- tower, or tier 4 (barracks, T4, Ancient; strength_push.lua LaneTarget). Game 105 fix A.3: at t=1613 a strength push
-- on badguys_tower3_mid got its go at t=1637 and ended why=timeout at t=1658 (hgGo=21: the clock had run from the
-- arrival); Earth Spirit and Death Prophet died at that T3 at t=1675-1682.
function StrengthRules.HighGroundTier(tier)
	return (tier or 0) >= 3
end
function StrengthRules.EndWhy(state, now, i)
	if not i.targetAlive then
		return "building-down"
	end
	if state.arrivedAt == nil then
		if now - (state.startedAt or now) >= D.gatherSeconds then
			return "no-gather"
		end
	else
		-- A target inside their base (state.highGround): the hold clock starts at the high-ground go (state.hgGoAt, game
		-- 104 fix 6), not at the arrival below it; without a go hgGoSeconds after the arrival: "no-hg-go".
		local clockAt = state.arrivedAt
		if state.highGround then
			if state.hgGoAt == nil then
				if now - state.arrivedAt >= D.hgGoSeconds then
					return "no-hg-go"
				end
				clockAt = nil
			else
				clockAt = math.max(state.arrivedAt, state.hgGoAt)
			end
		end
		local held = clockAt ~= nil and now - clockAt or 0
		if
			clockAt ~= nil
			and held >= D.holdSeconds
			and not (i.targetDropping and held < D.holdSeconds + D.extendSeconds)
		then
			return "timeout"
		end
	end
	local aliveUs, aliveThem = i.aliveUs or 0, i.aliveThem or 0
	if aliveUs < (state.aliveAtStart or 0) - 1 or aliveUs < aliveThem or aliveUs < D.minAlive then
		return "deaths"
	end
	-- #405: the bots the defend forecast sent home are alive (the deaths rule above counts them: 5 against 5 with one
	-- sent is no lost fight) but they do not push.
	local pushers = aliveUs - (i.sentOff or 0)
	-- 2+ more of us alive keeps the window (game 098 t=3179: `strength-end why=outnumbered ... target=badguys_fort
	-- front=0/3 alive=5/3`, both T4s down; TempoRules.LaneFrontBlocks "alive-lead").
	if
		(i.enemiesAtFront or 0) >= 2
		and (i.enemiesAtFront or 0) > (i.alliesAtFront or 0)
		and pushers < aliveThem + 2
	then
		return "outnumbered"
	end
	if i.baseThreat and not i.baseCreepsCovered then
		return "base"
	end
	if i.defendPing then
		return "defend-ping"
	end
	if (i.defendDesire or 0) >= D.defendDesire then
		return "defend"
	end
	-- #405 (the decision the maintainer applied on 2026-12-25: "when the defend forecast sends one bot home, the strength
	-- push goes on for the bots it keeps ... Only the sent bot leaves, and the push ends by its own rules when too few
	-- are left"): a team pre-defend (i.preDefend) alone no longer ends the window. Games 245 and 246: `strength-end
	-- why=pre-defend ... held=3 ... alive=5/5` at t=1922 and t=1518, one bot sent (`forecast-lane ... sent=earthshaker`,
	-- `sent=puck`) and the others on act=keep-push. Too few: fewer than minPushers take part. Until game 249 every alive
	-- hero that was not sent counted, so two windows went on with one bot pushing (t=985 and t=2376, `pushers=3` with a
	-- farming bot and an absent human in it).
	-- Only while the team pre-defends, where the old rule ended the window and Decide starts no new one. Without a team
	-- pre-defend (a keep-push trade's split bots) nothing ended a window before, and Decide would start the next one
	-- after the cooldown only to end it at its first tick.
	if i.preDefend and (i.pushing or pushers) < D.minPushers then
		return "few-pushers"
	end
	-- A late-even window (StrengthRules.LateEven) started without a lead: no lead check.
	if state.kind == "late-even" then
		return nil
	end
	local ok, _, why = StrengthRules.Lead(i)
	-- An enemy not seen for a while makes net worth unknown; that alone does not end a running window.
	if not ok and why ~= "no-lead-nw-unknown" then
		return why
	end
	return nil
end

-- Seconds to wait after an end before a new window. kind: the window's kind ("late-even", or nil for a lead window).
function StrengthRules.Cooldown(endWhy, kind)
	if endWhy == "roshan-first" then
		return 0
	end
	if endWhy == "building-down" then
		return D.cooldownAfterFall
	end
	if kind == "late-even" then
		return (endWhy == "deaths" or endWhy == "outnumbered") and D.lateEvenCooldown or D.lateEvenRetry
	end
	return D.cooldown
end

-- Roshan first (maintainer: "would they take aegis first when available?"; on #87: "Aegis first rather than forcing a
-- 5v5 high-ground push"). When a strength window would open (or is open) and Roshan is up and takeable by our side,
-- the push waits for the Aegis; with the Aegis it starts at once (the Aegis thresholds apply).
-- "Takeable" is the Roshan mode's own verdict (mode_roshan_generic.lua, bot._roshWhy): these reasons are returned
-- only after its safety checks passed (numbers edge, pit not contested, enough damage).
StrengthRules.ROSH_PAST_SAFETY = {
	["team-call"] = true,
	["timer"] = true,
	["kill-window"] = true,
	["finishing"] = true,
	["ping"] = true,
	["too-early-no-kill"] = true,
	["human-invite"] = true,
	["human-invite-expired"] = true,
	["human-cooldown"] = true,
	-- The team's Roshan window call (#12, bots/lib/systems/roshan_window.lua): Roshan before a group push.
	["rosh-window"] = true,
}
-- Of those, the ones where the Roshan mode would not call the take itself (or only at a low desire): the strength
-- push raises the Roshan desire of its bots for these (StrengthPush.RoshanDesire).
StrengthRules.ROSH_BOOSTABLE = {
	["timer"] = true,
	["too-early-no-kill"] = true,
	["human-invite"] = true,
	["human-invite-expired"] = true,
	["human-cooldown"] = true,
}
-- The Roshan mode's reason without a "+..." suffix: #87 reports a timer take with creep pressure as "timer+pressure".
function StrengthRules.RoshBase(why)
	return type(why) == "string" and (why:match("^[^+]+") or why) or ""
end
D.roshGiveUpIdle = 90 -- no ally in Roshan mode this long after Roshan first started: give up
D.roshGiveUpMax = 150 -- give up after this long whatever happens (unless finishing)
D.roshBlockSeconds = 180 -- after giving up, no Roshan first for this long
D.roshKeepTargetHp = 0.4 -- a running window whose building is under this HP finishes it first

-- r = { aegis (we hold it), roshAlive, contested (2+ enemies seen at the pit), whys (list of our alive bots'
-- Roshan reasons), blockedUntil, now }. Returns on, why.
function StrengthRules.RoshanFirst(r)
	if r.aegis then
		return false, "have-aegis"
	end
	if not r.roshAlive then
		return false, "rosh-dead"
	end
	if (r.now or 0) < (r.blockedUntil or -math.huge) then
		return false, "gave-up"
	end
	if r.contested then
		return false, "contested"
	end
	local whys = r.whys or {}
	local past, refusal = 0, nil
	for _, why in ipairs(whys) do
		if StrengthRules.ROSH_PAST_SAFETY[StrengthRules.RoshBase(why)] then
			past = past + 1
		elseif refusal == nil then
			refusal = why
		end
	end
	if past >= 2 or past >= 1 and #whys == 1 then
		return true, "rosh-ok"
	end
	return false, "rosh-" .. tostring(refusal or "no-bots")
end

-- Whether a running Roshan first is given up: since = when it started, inRoshan = our bots in Roshan mode now,
-- finishing = one of them is finishing Roshan.
function StrengthRules.RoshanGiveUp(since, now, inRoshan, finishing)
	if finishing then
		return false
	end
	local waited = now - since
	return waited >= D.roshGiveUpMax or waited >= D.roshGiveUpIdle and (inRoshan or 0) == 0
end

return StrengthRules
