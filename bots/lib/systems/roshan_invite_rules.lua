-- Shared bot system: pure rules of the bots' Roshan question to the human (#306; no bot API calls, tested in
-- tests/test_roshan_invite_rules.lua). The runtime half is bots/lib/systems/roshan_invite.lua.
-- Maintainer, 2026-12-27 (live): "when doing roshan i think bots should invite like tormentor, confirming to human first
-- using ping". With a human on the team the bots never took Roshan by themselves (only a kill window does): they stood a
-- silent 15 s "soft invite" now and then, and nobody told the human. Now, when the team would call Roshan by itself,
-- one bot pings the pit and asks in team chat. The human's yes: a ping on the pit or `!rosh` (the human order of #222),
-- or coming to the pit within ANSWER_SECONDS. His no: an X-ping (danger) at the pit, or no answer in that time; the
-- question also ends when he gives another order away from the pit, or his Roshan ping is refused (nobody free). After
-- any end the team does not ask again for COOLDOWN seconds. Modelled on the Tormentor's question (#495).
-- Maintainer, 2026-12-27 (round 4): "kill window for roshan should be like tormentor. wait for human answer, and while
-- waiting, push or farm". Every call the team would make by itself asks him first, the kill window and the team call
-- too (they went at once before); while the question is open no bot walks to the pit (the Roshan desire is 0, the bots
-- keep their push or farm); his yes is a forced order (AnswerTier: the bots asked, so busy bots come too); a kill-window
-- question ends when the window closes (WindowClosed); no question when the living team is too weak (the human orders'
-- power read, TOO_WEAK_RECHECK).
local Rules = {}

-- How long the human has to answer. A choice (the plan's 30 s; the Tormentor's question waits 60 s).
Rules.ANSWER_SECONDS = 30
-- No new question this long after the last one ended: the old soft invite's cooldown (3 min, turbo 2 min).
Rules.COOLDOWN = 3 * 60
Rules.COOLDOWN_TURBO = 2 * 60
-- An X-ping (danger) this close to the pit is a no. A map estimate, the same as RoshanRules.HUMAN_AT_PIT_RANGE.
Rules.DANGER_RANGE = 1800
-- A normal ping on the pit that started no Roshan order this long after it was refused (nobody free). Pings are read
-- by the human orders' tick on some bot's think, so the read waits a moment for it.
Rules.PING_GRACE = 1.5
-- The picked asker (PickAsker) may be held by another check of its own Roshan mode (a wave watch, a failed fit). After
-- this long another bot that is ready asks instead.
Rules.ASKER_GRACE = 2
-- The question needs this many bots that could answer a yes. The yes is a forced order (AnswerTier), so a bot counts
-- when a forced order takes it (human_order_rules.lua Rules.ForceAnswer): alive, not channelling, at FORCE_MIN_HP or
-- more; busy and retreating bots count. A choice: a take with one bot and the human is not one to ask for.
Rules.MIN_FREE = 2
-- A kill-window question ends this long after the window was last seen open (KillWindow: a fresh kill or an enemy in
-- transit). The same 8 s the Roshan mode latches a kill-window call for: the counts flicker.
Rules.WINDOW_GRACE = 8
-- After the power read found the living team too weak, no new read (and no question) for this long.
Rules.TOO_WEAK_RECHECK = 10
-- A human Roshan request is refused with fewer than 3 heroes of ours alive (human_order_rules.lua Rules.Check), so the
-- question is not asked then either.
Rules.MIN_ALIVE = 3
-- team -> the last question: { at = DotaTime(), gameAt = GameTime() (ping times are GameTime), there = a human stood at
-- the pit when it came and has not left since, answered = true once a yes was taken, endedAt = DotaTime(), endWhy = }
Rules.invites = {}
-- team -> { since =, seen = } (DotaTime()): the first and the last time a bot was ready to ask (ASKER_GRACE).
Rules.pending = {}
-- team -> DotaTime() until which no power read runs (TOO_WEAK_RECHECK).
Rules.weakUntil = {}

function Rules.Cooldown(turbo)
	return turbo and Rules.COOLDOWN_TURBO or Rules.COOLDOWN
end

-- "open": the question waits for its answer; "cooldown": it ended less than Cooldown seconds ago; nil: neither.
function Rules.Phase(invite, now, turbo)
	if invite == nil then
		return nil
	end
	if invite.endedAt == nil then
		return "open"
	end
	if now >= invite.endedAt and now - invite.endedAt < Rules.Cooldown(turbo) then
		return "cooldown"
	end
	return nil
end

-- Why no bot asks now, or nil to ask. s: humansAlive (living humans of the team), order (a human order of any kind
-- runs), push (an advantage push runs), aliveAllies (our living heroes, humans included), freeBots (see MIN_FREE).
function Rules.InviteWhy(invite, now, turbo, s)
	local phase = Rules.Phase(invite, now, turbo)
	if phase ~= nil then
		return phase
	end
	if (s.humansAlive or 0) == 0 then
		return "human-dead"
	end
	if s.order then
		return "order"
	end
	if s.push then
		return "push"
	end
	if (s.aliveAllies or 0) < Rules.MIN_ALIVE then
		return "too-few-alive"
	end
	if (s.freeBots or 0) < Rules.MIN_FREE then
		return "busy"
	end
	return nil
end

-- Who asks: the living bot core (pos 1-3) nearest the pit, else the nearest living bot. members: { id =, core =, dist = }.
-- Returns the id, or nil for an empty list.
function Rules.PickAsker(members)
	local best = nil
	for _, m in ipairs(members or {}) do
		if
			best == nil
			or (m.core and not best.core)
			or (m.core == best.core and (m.dist or math.huge) < (best.dist or math.huge))
		then
			best = m
		end
	end
	return best ~= nil and best.id or nil
end

-- Does this bot ask now? picked: it is the PickAsker choice; pendingSince: when the first bot was ready.
function Rules.ShouldAsk(picked, pendingSince, now)
	if picked then
		return true
	end
	return pendingSince ~= nil and now - pendingSince >= Rules.ASKER_GRACE
end

-- Did the human come to the pit after the question? humansNear: living humans of ours within HUMAN_AT_PIT_RANGE. One who
-- stood there already when it came has to ping, or to leave and come back (invite.there, cleared here): he may only be
-- farming the triangle beside it. The same rule as the Tormentor's (TormentorRules.CameAfterInvite, #495).
function Rules.CameAfterInvite(invite, now, humansNear)
	if invite == nil or now < invite.at or now - invite.at > Rules.ANSWER_SECONDS then
		return false
	end
	if (humansNear or 0) == 0 then
		invite.there = false
		return false
	end
	return not invite.there
end

-- The tier of a human Roshan order: a yes to the team's open question goes as force near (for Roshan that is the whole
-- living team, human_order_rules.lua PickResponders), whatever it came as; a stronger tier stays. Else unchanged.
function Rules.AnswerTier(invite, now, tier)
	if
		(tier == nil or tier == "ask")
		and invite ~= nil
		and invite.endedAt == nil
		and now >= (invite.at or math.huge)
	then
		return "force-near"
	end
	return tier
end

-- Has the kill window of a kill-window question closed? open: the window reads open now (a fresh kill or an enemy in
-- transit). Notes when it was last seen open (invite.windowSeen, from the question's start) and returns true once it
-- has been shut WINDOW_GRACE seconds. A question for another reason never closes this way.
function Rules.WindowClosed(invite, now, open)
	if invite == nil or invite.why ~= "kill-window" or invite.endedAt ~= nil then
		return false
	end
	if open then
		invite.windowSeen = now
		return false
	end
	return now - (invite.windowSeen or invite.at or now) >= Rules.WINDOW_GRACE
end

-- How a human Roshan order says yes: "ping" (a ping or pings in a row), "chat" (`!rosh`), "came", else its own via.
function Rules.By(via)
	if via == "ping" or via == "insist" then
		return "ping"
	end
	return tostring(via or "-")
end

-- The answer to an open question, or nil while it waits. s: calledVia (the via of a human Roshan order started after
-- the question), otherOrder (the kind of another human order started after it), danger (an X-ping within DANGER_RANGE
-- of the pit after it), came (CameAfterInvite), refused (a normal ping on the pit after it that started no order,
-- PING_GRACE). Returns "went" (with Rules.By of the order), "other-order", "danger", "came", "refused", "no-answer".
function Rules.AnswerOf(invite, now, s)
	if invite == nil or invite.endedAt ~= nil then
		return nil
	end
	if s.calledVia ~= nil then
		return "went", Rules.By(s.calledVia)
	end
	if s.danger then
		return "danger"
	end
	if s.otherOrder ~= nil then
		return "other-order"
	end
	if s.came then
		return "came"
	end
	if s.refused then
		return "refused"
	end
	if now - invite.at > Rules.ANSWER_SECONDS then
		return "no-answer"
	end
	return nil
end

return Rules
