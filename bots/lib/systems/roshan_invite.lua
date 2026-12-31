-- Shared bot system: the bots ask the human for Roshan (#306, maintainer 2026-12-27; the rules and their reasons are in
-- bots/lib/systems/roshan_invite_rules.lua). Called from mode_roshan_generic.lua:
--   * Invite.Step: where the team with a human would call Roshan by itself (the timer, Roshan first, a kill
--     window). One bot pings the pit and asks in team chat, if the living team is strong enough (the human orders'
--     power read); while the question waits no bot goes to the pit (desire 0: they keep pushing or farming).
--   * Invite.Watch: on every bot's Roshan think, before its own checks, reads the answer of an open question.
-- Logs (once per question, team-wide state; invite-hold once per bot and question; invite-skip every 10 s at most):
--   [SHy-ROSH] t= <team> <hero> invite-ask why=timer|aegis-first|kill-window ping=yes chat=yes there=yes|no
--     free= alive= cooldown= answer= since=<seconds since the team's last question, 9999: none> asker=picked|fallback
--     at=x,y power=yes|skip dps= need= order=<seconds since the human's last Roshan order, 9999: none>
--   [SHy-ROSH] t= <team> <hero> invite-hold why=waiting mode=<this bot's active mode> ask=<the question's why>
--   [SHy-ROSH] t= <team> <hero> invite-skip why=too-weak ask= power=<the read's why> dps= need= tank= half= n=
--   [SHy-ROSH] t= <team> <hero> invite-skip why=human-order age=<seconds since his Roshan order, 9999: none> id=
--     gather=yes|no ask= mode= (once per order: a question was due right after his own Roshan order, round 8)
--   [SHy-ROSH] t= <team> <hero> human-go by=ping|chat|came after=<seconds since the question> verdict= id=
--     (by=came also prints the request's why=)
--   [SHy-ROSH] t= <team> <hero> invite-end why=went|refused|danger|other-order|no-answer|window-closed after=
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local HumanOrders = require(GetScriptDirectory() .. "/lib/systems/human_orders")
local Localization = require(GetScriptDirectory() .. "/lib/systems/localization")
local RoshanRules = require(GetScriptDirectory() .. "/lib/systems/roshan_rules")
local Rules = require(GetScriptDirectory() .. "/lib/systems/roshan_invite_rules")
local KillWindow = require(GetScriptDirectory() .. "/lib/systems/kill_window")
local RoamStats = require(GetScriptDirectory() .. "/lib/systems/roam_stats")

local Invite = { Rules = Rules }

local function Short(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end

local function Log(bot, fmt, ...)
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s %s " .. fmt,
			DotaTime(),
			GetTeam() == TEAM_DIRE and "dire" or "radiant",
			Short(bot),
			...
		)
	)
end

local function Dist(a, b)
	local dx, dy = a.x - b.x, a.y - b.y
	return math.sqrt(dx * dx + dy * dy)
end

-- Our living humans, how many of them stand within HUMAN_AT_PIT_RANGE of the pit (with one of them), and one living
-- human (the one at the pit first).
local function HumansAt(pit)
	local alive, near, nearest, any = 0, 0, nil, nil
	for slot = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(slot)
		if member ~= nil and HumanOrders.IsHumanUnit(member) and member:IsAlive() then
			alive = alive + 1
			any = any or member
			if pit ~= nil and GetUnitToLocationDistance(member, pit) <= RoshanRules.HUMAN_AT_PIT_RANGE then
				near = near + 1
				nearest = member
			end
		end
	end
	return alive, near, nearest, nearest or any
end

-- Our living heroes, the bots that could answer a yes (Rules.MIN_FREE: the yes is a forced order, so the bots a forced
-- order takes: not channelling, at the forced order's low-HP line or more; busy bots count) and the asker candidates.
local function TeamFacts(pit)
	local aliveAllies, freeBots, members = 0, 0, {}
	local lowHp = HumanOrders.Rules.FORCE_MIN_HP or 0.2
	for slot = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(slot)
		if member ~= nil and member:IsAlive() then
			aliveAllies = aliveAllies + 1
			if not HumanOrders.IsHumanUnit(member) and not Fu.IsMeepoClone(member) then
				if not member:IsChanneling() and Fu.GetHP(member) >= lowHp then
					freeBots = freeBots + 1
				end
				members[#members + 1] = {
					id = member:GetPlayerID(),
					core = Fu.IsCore(member),
					dist = pit ~= nil and GetUnitToLocationDistance(member, pit) or math.huge,
				}
			end
		end
	end
	return aliveAllies, freeBots, members
end

local function End(bot, invite, why, extra)
	invite.endedAt = DotaTime()
	invite.endWhy = why
	Log(bot, "invite-end why=%s after=%.0f%s", why, invite.endedAt - invite.at, extra or "")
end

-- Reads the answer of the team's open question (Rules.AnswerOf). One table read when no question is open, and one for
-- the human's Roshan order: its start is noted (Rules.NoteHumanOrder), so no question comes right after it (round 8).
function Invite.Watch(bot)
	local order = HumanOrders.state.order
	if order ~= nil and order.kind == "rosh" and HumanOrders.TeamRoshCall() ~= false then
		Rules.NoteHumanOrder(GetTeam(), order, DotaTime())
	else
		-- Gone: did it run out (#306 Q19, roshan_order_rules.lua Carry)?
		Rules.NoteOrderGone(GetTeam(), DotaTime())
	end
	local invite = Rules.invites[GetTeam()]
	if invite == nil or invite.endedAt ~= nil then
		return
	end
	local now = DotaTime()
	local pit = Fu.GetCurrentRoshanLocation()
	-- A kill-window question ends when the window closes (the enemies are back: no answer makes it a take again).
	if invite.why == "kill-window" and pit ~= nil then
		local open = (KillWindow.Tick().fresh or 0) >= 1
			or KillWindow.EnemiesInTransit(KillWindow.TransitGrace(pit)) >= 1
		if Rules.WindowClosed(invite, now, open) then
			End(bot, invite, "window-closed")
			return
		end
	end
	local s = {}
	if order ~= nil and (order.startedAt or -1) >= invite.at then
		if order.kind == "rosh" then
			s.calledVia = order.via
		elseif order.loc == nil or pit == nil or Dist(order.loc, pit) > Rules.DANGER_RANGE then
			-- An order near the pit that is not a Roshan one (a ping beside it reads as a camp or a move) leaves the
			-- question open: he may still ping the pit or come.
			s.otherOrder = order.kind
		end
	end
	local _, ping = HumanOrders.NewestHumanPing()
	if ping ~= nil and ping.location ~= nil and pit ~= nil and (ping.time or 0) >= invite.gameAt then
		local pingDist = Dist(ping.location, pit)
		if ping.normal_ping == false and pingDist <= Rules.DANGER_RANGE then
			s.danger = true
		elseif
			ping.normal_ping ~= false
			and pingDist <= (HumanOrders.Rules.ROSHAN_RADIUS or 600)
			and GameTime() - ping.time > Rules.PING_GRACE
		then
			-- A ping on Roshan himself (what the human orders read as a Roshan ping) that started no Roshan order.
			s.refused = true
		end
	end
	local _, near, nearest = HumansAt(pit)
	s.came = Rules.CameAfterInvite(invite, now, near)
	local answer, by = Rules.AnswerOf(invite, now, s)
	if answer == nil then
		return
	end
	if answer == "went" then
		invite.answered = true
		Log(bot, "human-go by=%s after=%.0f verdict=go id=%d", by, now - invite.at, order.id or -1)
		End(bot, invite, "went", " by=" .. by)
	elseif answer == "came" then
		-- The human walked to the pit: a yes like his ping. It starts the same Roshan request (asks the whole team, its
		-- checks run), so the RoshCalled path of the mode takes the bots there.
		invite.answered = true
		local ok, started, verdict, why = pcall(HumanOrders.Start, "rosh", "came", nearest, pit, {}, bot, "ask", 1)
		verdict = ok and verdict or "error"
		Log(
			bot,
			"human-go by=came after=%.0f verdict=%s why=%s id=%d",
			now - invite.at,
			tostring(verdict),
			tostring(ok and why or started),
			ok and type(started) == "table" and started.id or -1
		)
		End(bot, invite, (ok and verdict ~= "refuse") and "went" or "refused", " by=came")
	else
		End(bot, invite, answer)
	end
end

-- Holds the bot off the pit while the question waits (maintainer, 2026-12-27: "wait for human answer, and while
-- waiting, push or farm"): desire 0, so its push, farm or other job goes on. Not a reason the strength push raises
-- (strength_rules.lua ROSH_BOOSTABLE) or the Roshan window does (roshan_window.lua RAISABLE).
local function Hold(bot, invite)
	invite.held = invite.held or {}
	local id = bot:GetPlayerID()
	if not invite.held[id] and not Fu.IsMeepoClone(bot) then
		invite.held[id] = true
		Log(
			bot,
			"invite-hold why=waiting mode=%s ask=%s",
			RoamStats.ModeName(bot:GetActiveMode()),
			tostring(invite.why)
		)
	end
	return BOT_MODE_DESIRE_NONE, "human-invite-hold"
end

-- The question, where a team with a human would call Roshan by itself. ready: Roshan is up, the team has the damage
-- and it is past the team's own Roshan time or a kill window is on (the caller's other checks passed);
-- why: "timer", "aegis-first" or "kill-window"; push: an advantage push runs. Returns the desire and its
-- reason, or nil: no question now and none running (the caller returns no desire).
function Invite.Step(bot, ready, why, push)
	local team, now = GetTeam(), DotaTime()
	local turbo = Fu.IsModeTurbo()
	local invite = Rules.invites[team]
	local phase = Rules.Phase(invite, now, turbo)
	if phase == "open" then
		return Hold(bot, invite)
	end
	if phase == "cooldown" then
		return BOT_MODE_DESIRE_NONE, "human-cooldown"
	end
	if not ready then
		return nil
	end
	local pit = Fu.GetCurrentRoshanLocation()
	if pit == nil then
		return nil
	end
	local humansAlive, near, _, human = HumansAt(pit)
	local aliveAllies, freeBots, members = TeamFacts(pit)
	local orderAge = Rules.OrderAge(team, now)
	local humanGather = Rules.GatherRunning(team, now)
	local whyNot = Rules.InviteWhy(invite, now, turbo, {
		humansAlive = humansAlive,
		order = HumanOrders.state.order ~= nil,
		push = push,
		aliveAllies = aliveAllies,
		freeBots = freeBots,
		orderAge = orderAge,
		humanGather = humanGather,
	})
	if whyNot == "human-order" and not Fu.IsMeepoClone(bot) then
		-- Once per human order (the team's state).
		local rec = Rules.humanOrders[team]
		local key = rec ~= nil and rec.id or -1
		if Rules.skipLogged[team] ~= key then
			Rules.skipLogged[team] = key
			Log(
				bot,
				"invite-skip why=human-order age=%.0f id=%s gather=%s ask=%s mode=%s",
				orderAge or 9999,
				tostring(key),
				humanGather and "yes" or "no",
				tostring(why),
				RoamStats.ModeName(bot:GetActiveMode())
			)
		end
	end
	if whyNot ~= nil then
		return BOT_MODE_DESIRE_NONE, "human-ask-" .. whyNot
	end
	local pend = Rules.pending[team]
	if pend == nil or now - pend.seen > Rules.ASKER_GRACE then
		pend = { since = now, seen = now }
		Rules.pending[team] = pend
	end
	pend.seen = now
	local picked = Rules.PickAsker(members) == bot:GetPlayerID()
	if Fu.IsMeepoClone(bot) or not Rules.ShouldAsk(picked, pend.since, now) then
		return BOT_MODE_DESIRE_NONE, "human-ask-wait"
	end
	-- The last gate: the living team's power, the same read a human's Roshan order gets (human_orders.lua RoshanPower:
	-- the damage and the group fit of the living allies that could join; maintainer, 2026-12-27: the question is gated
	-- on the full check). Too weak: no question, and no new read for TOO_WEAK_RECHECK seconds. Not checked (nil): ask.
	if now < (Rules.weakUntil[team] or -math.huge) then
		return BOT_MODE_DESIRE_NONE, "human-ask-too-weak"
	end
	local okPower, power, powerWhy, info = pcall(HumanOrders.RoshanPower, human, bot)
	info = okPower and type(info) == "table" and info or {}
	if not okPower then
		power, powerWhy = nil, "error"
	end
	if power == false then
		Rules.weakUntil[team] = now + Rules.TOO_WEAK_RECHECK
		Rules.pending[team] = nil
		Log(
			bot,
			"invite-skip why=too-weak ask=%s power=%s dps=%.0f need=%.0f tank=%.0f half=%.0f n=%d",
			tostring(why),
			tostring(powerWhy),
			info.dps or 0,
			info.need or 0,
			info.tank or 0,
			info.half or 0,
			info.n or 0
		)
		return BOT_MODE_DESIRE_NONE, "human-ask-too-weak"
	end
	Rules.pending[team] = nil
	Rules.invites[team] = { at = now, gameAt = GameTime(), there = near >= 1, why = why, windowSeen = now }
	-- A normal ping (true): a danger ping would add the game's own "caution" chat line (docs/BOT_API_RUNTIME.md).
	-- The question is for the human, so it is plain team chat, not a narrated decision (ChatRules.SayDecision).
	pcall(bot.ActionImmediate_Ping, bot, pit.x, pit.y, true)
	pcall(bot.ActionImmediate_Chat, bot, Localization.Get("say_roshan_ask"), false)
	Log(
		bot,
		"invite-ask why=%s ping=yes chat=yes there=%s free=%d alive=%d cooldown=%d answer=%d since=%.0f asker=%s at=%.0f,%.0f power=%s dps=%.0f need=%.0f order=%.0f",
		tostring(why),
		near >= 1 and "yes" or "no",
		freeBots,
		aliveAllies,
		Rules.Cooldown(turbo),
		Rules.ANSWER_SECONDS,
		invite ~= nil and now - invite.at or 9999,
		picked and "picked" or "fallback",
		pit.x,
		pit.y,
		power == true and "yes" or "skip",
		info.dps or 0,
		info.need or 0,
		orderAge or 9999
	)
	return Hold(bot, Rules.invites[team])
end

return Invite
