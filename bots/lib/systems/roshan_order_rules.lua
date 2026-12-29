-- Shared bot system: a human's Roshan order and the take's numbers rule (#306; pure rule tested in
-- tests/test_roshan_order_rules.lua, plus its throttled log line).
-- Live game 314 (build 3f2b3ab, the maintainer on Dire): his Roshan ping at t=2476 went (`human-order-power ok=yes
-- n=4`, `verdict=go`); Puck, Earthshaker and Primal Beast gathered for 19 s and committed `grouped=4/4 by=full` at 2495,
-- then dropped in the same second as `even(4v5)`: the fresh-take numbers rule (mode_roshan_generic.lua FreshTakeNumbers)
-- had passed at the ping only because a Radiant hero who had just respawned still counted as walking back from his
-- fountain (KillWindow.EnemiesInTransit, at most 20 s), and the order then ran out at 2501 with no reply. The ping's own
-- checks (human_order_rules.lua Check: too early, too few alive, outnumbered at the pit) and the living team's power
-- read (Rules.RoshanPower) are the numbers a human's order is held to. So while his order runs for a bot (an agreed
-- ping or a forced order), and for the take it committed to under one (the order may time out during the take), the
-- bots' own numbers reasons below do not drop it. A contested pit, a pit their team held lately, the commit fit at the
-- pit and every finish rule still apply.
-- Q19 (maintainer, 2026-12-29: "a roshan ping indicates human invitation or response to invitation. but human may or
-- may not come to roshan, the bots can still continue to roshan when the gather timed out and 4 of them can finish
-- roshan"): when his order runs out (an asked order lasts 25 s) before the gather committed, the take is carried on
-- (order=carry) instead of falling back to the numbers rule, if the bots there can take Roshan by themselves: the
-- gather's commit fit (mode_roshan_generic.lua GroupFitAt: the bots in Roshan mode within RoshanRules.COMMIT_RANGE,
-- heroes under 45% HP left out) and the damage read (Fu.HasEnoughDPSForRoshan) on the same heroes, the ordering human
-- left out. Read by the team on the first think after his order ran out, then held for that order once it says yes
-- (Rules.Carry). A no then ends the take when the numbers are against the bots (they leave the gather at once, and a
-- later read finds them gone); the read is retried once a second only while the numbers still hold. Only a timeout
-- carries (roshan_invite_rules.lua NoteOrderGone), not an order that was cancelled, replaced or refused; an X-ping
-- (danger) of his or another order of his stops it, also after a yes.
-- Log: [SHy-ROSH] t= <team> <hero> order-numbers why=<the numbers reason> src=desire|think|take
-- order=ping|order|commit|carry (at most once per 10 s per bot); [SHy-ROSH] t= <team> <hero> order-timeout-carry go|no
-- why=fit|no-fit|dps|danger|other-order|stale power=yes|no n= tank= half= dps= need= id= ago= (on each change of the team's answer
-- for an order: at most two lines per order).
-- Cost: one string compare when a numbers check has already failed; nothing otherwise. The carry: one table read per
-- think while a gather that counted the ordering human runs; the fit (two loops over the five allies) at most once a
-- second per team, only after his order ran out.
local Rules = {}

-- The reasons of the bots' own numbers rule (FreshTakeNumbers and GetDesireHelper's outnumbered drop).
Rules.NUMBERS_WHY = { "even(", "enemies4(", "enemies3(", "outnumbered" }
Rules.LOG_SECONDS = 10
-- The carry lasts at most this long after his order ran out: the gather commits by its own 40 s cap (it started before
-- the order ended), and the commit then holds the take (order=commit). A safety bound.
Rules.CARRY_SECONDS = 45
-- A "no" is read again after this many seconds (only matters while the numbers hold: otherwise the bots have left);
-- a "yes" holds for the order unless he X-pings or gives another order.
Rules.CARRY_RECHECK = 1
-- team -> { id = the order id, go =, why =, at = DotaTime() of the read } (Rules.Carry).
Rules.carries = {}

-- Does a human's Roshan order keep the take past this reason? orderTake: his order runs for this bot or its take was
-- committed under one. why: the safety or numbers reason that failed. Returns true for a numbers reason only.
function Rules.OrderSkips(orderTake, why)
	if not orderTake or type(why) ~= "string" then
		return false
	end
	for _, prefix in ipairs(Rules.NUMBERS_WHY) do
		if string.sub(why, 1, #prefix) == prefix then
			return true
		end
	end
	return false
end

-- The take under a human's order, for the mode's think: his order runs for this bot (why: GetDesire's last reason,
-- "ping" or "order") or the take this bot committed under one still runs (orderCommit, commitUntil, now). Returns
-- "ping" / "order" / "commit" (the log's order=), else "carry" while GetDesire carries the take after his order ran
-- out (carryUntil, Q19), else false.
function Rules.OrderTake(why, orderCommit, commitUntil, now, carryUntil)
	if why == "ping" or why == "order" then
		return why
	end
	if orderCommit == true and type(commitUntil) == "number" and type(now) == "number" and now < commitUntil then
		return "commit"
	end
	if type(carryUntil) == "number" and type(now) == "number" and now < carryUntil then
		return "carry"
	end
	return false
end

-- Does a commit made now hold the take like one made under his order (order=commit afterwards)? thinkOrder:
-- Rules.OrderTake's answer.
function Rules.CommitUnderOrder(thinkOrder)
	return thinkOrder == "ping" or thinkOrder == "order" or thinkOrder == "carry"
end

-- Q19: does the take go on after the human's Roshan order ended? p: { timedOut = it ran out (not cancelled, replaced
-- or refused), ago = seconds since it ended, blocked = "danger" (an X-ping of his runs) | "other-order" (another order
-- of his runs) | nil, powerOk = the bots there fit Roshan and have the damage (nil: not read), powerWhy = "no-fit" |
-- "dps" when not }. Returns go, why.
function Rules.TimeoutCarries(p)
	if p == nil or p.timedOut ~= true then
		return false, "not-timeout"
	end
	if type(p.ago) ~= "number" or p.ago < 0 or p.ago > Rules.CARRY_SECONDS then
		return false, "stale"
	end
	if p.blocked then
		return false, tostring(p.blocked)
	end
	if p.powerOk ~= true then
		return false, p.powerWhy or "no-fit"
	end
	return true, "fit"
end

-- The runtime read for GetDesire (Q19). Only called while this bot's gather counted the ordering human, his order no
-- longer runs for it and it has not committed. rec: the team's last human Roshan order (roshan_invite_rules.lua
-- humanOrders[team]). blocked: "danger" | "other-order" | nil (Rules.TimeoutCarries). powerFn(): the bots' fit and damage without him, returns ok and
-- { why = "fit" | "no-fit" | "dps", n =, tank =, half =, dps =, need = }. log: the mode's RoshLog. Returns go.
function Rules.Carry(rec, blocked, powerFn, log)
	if rec == nil or rec.timedOut ~= true then
		return false
	end
	local team, now = GetTeam(), DotaTime()
	local ago = now - (rec.goneAt or now)
	local d = Rules.carries[team]
	local same = d ~= nil and d.id == rec.id
	if
		same
		and not blocked
		and now >= d.at
		and (d.go or now - d.at < Rules.CARRY_RECHECK)
		and ago <= Rules.CARRY_SECONDS
	then
		return d.go
	end
	local powerOk, info = nil, nil
	if not blocked and ago <= Rules.CARRY_SECONDS then
		powerOk, info = powerFn()
	end
	info = info or {}
	local go, why = Rules.TimeoutCarries({
		timedOut = true,
		ago = ago,
		blocked = blocked,
		powerOk = powerOk,
		powerWhy = info.why,
	})
	if not same or d.go ~= go then
		log(
			"order-timeout-carry %s why=%s power=%s n=%d tank=%.0f half=%.0f dps=%.0f need=%.0f id=%s ago=%.0f",
			go and "go" or "no",
			why,
			powerOk == true and "yes" or "no",
			info.n or 0,
			info.tank or -1,
			info.half or -1,
			info.dps or 0,
			info.need or 0,
			tostring(rec.id),
			ago
		)
	end
	Rules.carries[team] = { id = rec.id, go = go, why = why, at = now }
	return go
end

-- The log line (throttled per bot by bot._roshOrderNumbersLogAt).
function Rules.Log(bot, why, src, order)
	local now = DotaTime()
	if bot == nil or now < (bot._roshOrderNumbersLogAt or -999) then
		return
	end
	bot._roshOrderNumbersLogAt = now + Rules.LOG_SECONDS
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s %s order-numbers why=%s src=%s order=%s",
			now,
			GetTeam() == TEAM_DIRE and "dire" or "radiant",
			(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
			tostring(why),
			tostring(src),
			tostring(order)
		)
	)
end

return Rules
