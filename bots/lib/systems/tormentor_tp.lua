-- Tormentor TPs (#495, game 244): the shared read of the TP hold, the stamp of a TP cast to the Tormentor, and the watch
-- that cancels that TP's channel when the call no longer needs it. The rules are in tormentor_take_rules.lua
-- (TpHoldWhy, TpCancelWhy, TpCancelHeld; tests/test_tormentor_take_rules.lua); this file reads the game.
--
-- Game 244, t=2566-2576: Dire's late call had all five in our mode, Keeper of the Light TP'd at t=2571 (call age 5),
-- three allies went to a base defence at t=2574, and the call was given up `why=declined` at t=2576; Keeper walked back
-- to the top rim until t=2590. Game 243 had 4 such TPs.
--
-- Two paths TP to the Tormentor: the TP-scroll rule (ability_item_usage_generic.lua, castReason "tormentor") and the
-- mode's own travel (mode_assemble_with_humans_generic.lua X.TravelGo, ObjectiveTravel.Go). Both read the mode's ack
-- read (M.AckRead) for the hold and stamp the cast (M.Stamp); M.Tick runs every ItemUsageThink, before its gates (the
-- item rules are off while the bot channels, and the mode's Think stops once the call ends).
--
-- Logs:
--   [SHy-TORMENTOR] t= <hero> tp-cancel why=call-off|defend|few-allies answered= need= mode= threat= age= left=
--   [SHy-TORMENTOR] t= <hero> tp-cancel-result stopped=yes|no after=   0.5 s after the cancel
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/tormentor_take_rules")
local GatherRules = require(GetScriptDirectory() .. "/lib/systems/tormentor_rules")

local M = {}

-- The channel must show within START_WAIT of the stamp, or the watch ends (the cast did not go). The watch also ends
-- WATCH_MAX after the stamp: the TP scroll's 3s channel (items.txt `item_tpscroll` AbilityChannelTime 3.0) and slack.
-- READ_FRESH: the mode's ack read counts this long (it is read every frame while the call goes on). Choices.
M.START_WAIT = 1
M.WATCH_MAX = 5
M.CHECK_EVERY = 0.2
M.READ_FRESH = 1

local function HeroName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

-- The mode's ack read (X.ReadAcks): answered and committed allies, the bot included. nil, nil when the mode has not
-- read the acks in the last READ_FRESH seconds or a hold restarted them (X.RestartAcks clears the call's start).
function M.AckRead(bot, now)
	local at = bot._tormentorAckAt
	if at == nil or bot._tormentorCallAt == nil or now < at or now - at > M.READ_FRESH then
		return nil, nil
	end
	return bot._tormentorAnswered, bot._tormentorCommitted
end

-- The tp-hold line's throttle: each reason at most once per 10s per bot, so why=commit prints although
-- why=waiting-answers printed a few seconds before it. Shared by both TP paths.
function M.HoldLogDue(bot, why, now)
	local stamps = bot._tormentorTpHoldLog
	if stamps == nil then
		stamps = {}
		bot._tormentorTpHoldLog = stamps
	end
	if now < (stamps[why] or -999) then
		return false
	end
	stamps[why] = now + 10
	return true
end

-- The call's corner (#495, game 303): X.AimCorner in the mode publishes it on the bot every GetDesire
-- (bot._tormentorHalf "day" / "night", bot._tormentorStays: they hit it there). The TP-scroll rule reads the spot from
-- it, not from the time of day, so both TP paths go to the corner the call aims at.
function M.Spot(bot)
	return Fu.GetTormentorLocation(GetTeam(), bot._tormentorHalf)
end

-- The TP waits when the call leaves that corner before the bot can be there (Rules.TpCornerOk): returns the seconds
-- until it moves, or nil to TP. eta: the bot's travel time (ObjectiveTravel.Best). Both paths log the wait as
-- `[SHy-TORMENTOR] tp-hold why=corner left= eta= via=item|travel` (HoldLogDue).
function M.CornerHold(bot, now, eta)
	if Rules.TpCornerOk(bot._tormentorHalf, now, eta, bot._tormentorStays == true) then
		return nil
	end
	return GatherRules.CornerLeft(now)
end

local function Clear(bot)
	bot._tormentorTpAt, bot._tormentorTpSeen, bot._tormentorTpWhySince = nil, nil, nil
	bot._tormentorTpCheckAt, bot._tormentorTpCancelAt = nil, nil
end

-- A TP to the Tormentor was cast (only while the bot's call is on). _tormentorTpCall: the call it was cast for (the
-- call's go mark, bot._tormentorCallOn); the channel watch's Clear keeps it, so the allies' ack read (X.ReadAcks,
-- TakeRules.WentAck) counts the bot as gone for that call until the call ends (headless 314: Techies' TP at t=3452).
function M.Stamp(bot)
	Clear(bot)
	bot._tormentorTpCall = bot._tormentorCallOn
	bot._tormentorTpAt = DotaTime()
	M.Commit(bot, DotaTime())
end

-- The call is committed (#495, game 306): a TP for it, or the mode's commit read (TpHoldWhy says go). The strength push
-- reads it (M.CommitBy, Rules.CommitHolds) and holds while it lasts.
function M.Commit(bot, now)
	bot._tormentorCommitAt = now
end

-- The latest due time of the living bots on the call (bot.tormentor_due_at, X.TrackClock), nil when none: the hold
-- lasts until it (Rules.CommitHoldUntil, question A on PR #497).
function M.LatestDue()
	local due = nil
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and member:IsAlive()
			and member.tormentor_state == true
			and type(member.tormentor_due_at) == "number"
		then
			due = math.max(due or -math.huge, member.tormentor_due_at)
		end
	end
	return due
end

-- The bot of our team whose call commit holds the strength push now (Rules.CommitHolds), with the seconds since the
-- commit and the second the hold ends; nil when none. Two five-slot reads, only when a caller asks.
function M.CommitBy(now)
	local due = M.LatestDue()
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and member:IsAlive()
			and Rules.CommitHolds(member.tormentor_state == true, member._tormentorCommitAt, now, due)
		then
			return member, now - member._tormentorCommitAt, Rules.CommitHoldUntil(member._tormentorCommitAt, due)
		end
	end
	return nil
end

-- The strength push's hold (bots/lib/systems/strength_push.lua: no window starts, at=start, and a window that is on
-- takes no bot on the call, at=join): true while a commit holds (M.CommitBy). Log, every 10s per team:
-- [SHy-PUSH] strength-hold why=tormentor-call at=start|join by=<the committed bot> secs=<since the commit> hold=<its length>
M.holdLogAt = {}
function M.StrengthHold(team, now, at)
	local by, secs, untilAt = M.CommitBy(now)
	if by == nil then
		return false
	end
	if now >= (M.holdLogAt[team] or -999) then
		M.holdLogAt[team] = now + 10
		print(
			string.format(
				"[SHy-PUSH] t=%.0f %s strength-hold why=tormentor-call at=%s by=%s secs=%.0f hold=%.0f",
				now,
				team == TEAM_RADIANT and "radiant" or "dire",
				at,
				HeroName(by),
				secs,
				untilAt - by._tormentorCommitAt
			)
		)
	end
	return true
end

-- The Roshan mode's hold (#495 Q31, Rules.RoshanHoldWhy; mode_roshan_generic.lua wraps its GetDesire with it): while a
-- commit holds (M.CommitBy) no Roshan call starts and none takes a bot, unless a human ordered Roshan for the team or
-- this bot's take is committed. Reads only when the desire is above 0. Returns the desire the engine gets. Log, every
-- 10 s per team: [SHy-ROSH] t= <team> <hero> tormentor-hold why=tormentor-call by=<the committed bot> secs= hold= was=
M.roshLogAt = {}
function M.RoshanHold(bot, now, desire)
	if type(desire) ~= "number" or desire <= 0 then
		return desire
	end
	local by, secs, untilAt = M.CommitBy(now)
	if by == nil then
		return desire
	end
	local okOrder, order = pcall(function()
		return require(GetScriptDirectory() .. "/lib/systems/human_orders").TeamRoshCall()
	end)
	local humanOrder = okOrder and order ~= false and order ~= nil
	-- A take under way: its commit runs (25 s, renewed while 2+ hit with no enemy near, mode_roshan_generic.lua), or the
	-- bot is in the Roshan mode hitting him (a commit can run out mid-take with an enemy near or one hitter).
	local taking = bot._roshCommitUntil ~= nil and now < bot._roshCommitUntil
		or bot:GetActiveMode() == BOT_MODE_ROSHAN and Fu.IsRoshan(bot:GetAttackTarget())
	local why = Rules.RoshanHoldWhy(desire, true, humanOrder, taking)
	if why == nil then
		return desire
	end
	local team = GetTeam()
	if now >= (M.roshLogAt[team] or -999) then
		M.roshLogAt[team] = now + 10
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s %s tormentor-hold why=%s by=%s secs=%.0f hold=%.0f was=%.2f",
				now,
				team == TEAM_RADIANT and "radiant" or "dire",
				HeroName(bot),
				why,
				HeroName(by),
				secs,
				untilAt - by._tormentorCommitAt,
				desire
			)
		)
	end
	return 0
end

-- The lane push's hold (#495 item 22, Rules.PushHoldCap; StrengthPush.LaneDesire calls it for every push mode): while a
-- commit holds (M.CommitBy), a bot on the call whose own Tormentor desire (bot._tormentorDesireNow / _tormentorDesireAt,
-- published by the mode's GetDesire) is fresh and above 0 gets its push desire under it, so the group push
-- (`group-join`) does not take it off the call it TP'd to. Not held: a human's push order for the bot (it goes first, as
-- for the Roshan hold), and the team's advantage window (Aegis or enemies dead, Push.AdvantageActive: the window push
-- closes the game). The commit read (two five-slot reads) and the exceptions are read only when the push would outbid
-- the call. Returns the desire and whether it was held. Log, every 5 s per bot while held:
-- [SHy-PUSH] t= <hero> push-hold why=tormentor-call lane= desire= was= call= by=<the committed bot> secs= hold=
function M.PushHold(bot, lane, desire)
	if bot.tormentor_state ~= true then
		return desire, false
	end
	local now = DotaTime()
	local cap = Rules.PushHoldCap(desire, bot._tormentorDesireNow, bot._tormentorDesireAt, now)
	if cap == nil then
		return desire, false
	end
	local by, secs, untilAt = M.CommitBy(now)
	if by == nil then
		return desire, false
	end
	local okOrder, order = pcall(function()
		return require(GetScriptDirectory() .. "/lib/systems/human_orders").Responding(bot)
	end)
	if okOrder and type(order) == "table" and order.kind == "push" then
		return desire, false
	end
	local okAdv, advantage = pcall(function()
		return require(GetScriptDirectory() .. "/lib/systems/push").AdvantageActive(GetTeam())
	end)
	if okAdv and advantage == true then
		return desire, false
	end
	if now >= (bot._tormentorPushHoldLogAt or -999) then
		bot._tormentorPushHoldLogAt = now + 5
		pcall(
			print,
			string.format(
				"[SHy-PUSH] t=%.0f %s push-hold why=tormentor-call lane=%s desire=%.2f was=%.2f call=%.2f by=%s secs=%.0f hold=%.0f",
				now,
				HeroName(bot),
				tostring(lane),
				cap,
				desire,
				bot._tormentorDesireNow,
				HeroName(by),
				secs,
				untilAt - by._tormentorCommitAt
			)
		)
	end
	return cap, true
end

-- The renewal of a committed call's hold (#495 Q50, Rules.GoRenews): the mode's Think calls it on every frame of its go
-- side while the bot stands in the gather's ring. It stamps the bot's go (this call's go mark) and, at most once a
-- second per bot, counts the bots of the team at go: GO_RENEW_MIN of them on a call committed in this call renew the
-- commit (M.Commit), so the strength push and the Roshan call stay held while they are there. One five-slot read a
-- second. Log, every 10 s per team:
-- [SHy-TORMENTOR] t= <hero> commit-renew go=<bots at go> since=<seconds since the team's last commit before this one>
M.renewLogAt = {}
function M.RenewGo(bot, now)
	local callOn = bot._tormentorCallOn
	if bot.tormentor_state ~= true or callOn == nil then
		return false
	end
	bot._tormentorGoAt, bot._tormentorGoCall = now, callOn
	if now < (bot._tormentorRenewCheckAt or -999) then
		return false
	end
	bot._tormentorRenewCheckAt = now + 1
	local go, committed, lastCommit = 0, false, nil
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if member ~= nil and member:IsAlive() and member.tormentor_state == true then
			if Rules.GoFresh(member._tormentorGoAt, member._tormentorGoCall, member._tormentorCallOn, now) then
				go = go + 1
			end
			if Rules.CommittedThisCall(member._tormentorCommitAt, member._tormentorCallOn) then
				committed = true
				lastCommit = math.max(lastCommit or -math.huge, member._tormentorCommitAt)
			end
		end
	end
	if not Rules.GoRenews(go, committed) then
		return false
	end
	M.Commit(bot, now)
	local team = GetTeam()
	if now >= (M.renewLogAt[team] or -999) then
		M.renewLogAt[team] = now + 10
		pcall(
			print,
			string.format(
				"[SHy-TORMENTOR] t=%.0f %s commit-renew go=%d since=%.0f",
				now,
				HeroName(bot),
				go,
				lastCommit ~= nil and now - lastCommit or -1
			)
		)
	end
	return true
end

-- Every think: while the stamped TP channels, read every CHECK_EVERY seconds whether the call still needs it
-- (Rules.TpCancelWhy, held Rules.TpCancelHeld). A cancel clears the bot's actions, then moves it 300 toward our
-- fountain: a move order alone did not end a bot's TP (#328's team-fight cancel, 6 of 6 `tp-cancel-result
-- stopped=no`), the clear and the move did (#328's retreat cancel, 44 of 44 `stopped=yes` in games 187-244). A
-- cancelled TP still spends the scroll and its cooldown (game 243: Primal Beast cancelled at t=495, bought a new scroll
-- in that second, and his next TP came at t=574, 80s after the cast), so the cancel saves the walk back from the
-- Tormentor and keeps the bot where the defence is.
function M.Tick(bot)
	local stampAt = bot._tormentorTpAt
	if stampAt == nil then
		return
	end
	local now = DotaTime()
	if bot._tormentorTpCancelAt ~= nil then
		if now - bot._tormentorTpCancelAt >= 0.5 or now < bot._tormentorTpCancelAt then
			pcall(
				print,
				string.format(
					"[SHy-TORMENTOR] t=%.0f %s tp-cancel-result stopped=%s after=%.1f",
					now,
					HeroName(bot),
					bot:HasModifier("modifier_teleporting") and "no" or "yes",
					now - bot._tormentorTpCancelAt
				)
			)
			Clear(bot)
		end
		return
	end
	if now < stampAt or now - stampAt > M.WATCH_MAX or not bot:IsAlive() then
		Clear(bot)
		return
	end
	if not bot:HasModifier("modifier_teleporting") then
		-- Not started yet, or the channel ended (landed or broken).
		if bot._tormentorTpSeen or now - stampAt > M.START_WAIT then
			Clear(bot)
		end
		return
	end
	bot._tormentorTpSeen = true
	if now < (bot._tormentorTpCheckAt or -999) then
		return
	end
	bot._tormentorTpCheckAt = now + M.CHECK_EVERY
	local answered = M.AckRead(bot, now)
	local mode = bot:GetActiveMode()
	local threat = Fu.OurLaneThreatened()
	local defend = Rules.DEFEND_MODES[mode] == true or threat ~= nil
	local why = Rules.TpCancelWhy(bot.tormentor_state == true, answered, defend)
	local cancel
	cancel, bot._tormentorTpWhySince = Rules.TpCancelHeld(why, bot._tormentorTpWhySince, now)
	if not cancel then
		return
	end
	local left = Fu.GetModifierTime(bot, "modifier_teleporting") or 0
	local here = bot:GetLocation()
	local home = Fu.GetTeamFountain()
	bot:Action_ClearActions(true)
	bot:Action_MoveToLocation(here + (home - here):Normalized() * 300)
	bot._tormentorTpCancelAt = now
	pcall(
		print,
		string.format(
			"[SHy-TORMENTOR] t=%.0f %s tp-cancel why=%s answered=%s need=%d mode=%s threat=%s age=%.1f left=%.1f",
			now,
			HeroName(bot),
			why,
			tostring(answered or "-"),
			Rules.TP_NEED,
			mode == Rules.MODE and "tormentor" or Rules.MODE_LABEL[mode] or tostring(mode),
			tostring(threat or "-"),
			now - stampAt,
			left
		)
	)
end

return M
