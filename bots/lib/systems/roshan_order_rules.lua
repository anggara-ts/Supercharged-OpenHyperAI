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
-- Log: [SHy-ROSH] t= <team> <hero> order-numbers why=<the numbers reason> src=desire|think|take order=ping|order|commit
-- (at most once per 10 s per bot).
-- Cost: one string compare when a numbers check has already failed; nothing otherwise.
local Rules = {}

-- The reasons of the bots' own numbers rule (FreshTakeNumbers and GetDesireHelper's outnumbered drop).
Rules.NUMBERS_WHY = { "even(", "enemies4(", "enemies3(", "outnumbered" }
Rules.LOG_SECONDS = 10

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
-- "ping" / "order" / "commit" (the log's order=), else false.
function Rules.OrderTake(why, orderCommit, commitUntil, now)
	if why == "ping" or why == "order" then
		return why
	end
	if orderCommit == true and type(commitUntil) == "number" and type(now) == "number" and now < commitUntil then
		return "commit"
	end
	return false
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
