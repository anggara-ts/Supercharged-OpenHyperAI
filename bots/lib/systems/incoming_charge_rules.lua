-- Pure rules for an enemy Spirit Breaker's Charge of Darkness coming at one of our heroes (#343). No bot API calls,
-- so tests/test_incoming_charge_rules.lua drives them with plain numbers; Fu.IncomingCharge
-- (bots/lib/general_utils/projectile.lua) gathers the numbers.
--
-- The bot API never shows the charge's target modifiers on the charged hero: neither
-- modifier_spirit_breaker_charge_of_darkness_target nor ..._vision read on Dark Willow when she was charged (games
-- 102-103, docs/BOT_API_RUNTIME.md). What reads is Spirit Breaker's own modifier_spirit_breaker_charge_of_darkness, his
-- velocity and the distance to him, so a charge "at" a hero is read from those: (moved here from Dark Willow's
-- #203 fallback, maintainer after game 103: "willow should handle any incoming stuns, on the other hand all
-- spiritbreaker enemy hero should handle incoming charges").
--   heading: his velocity points at the hero within HEADING_DEG (a speed under MIN_SPEED reads no heading: a zero
--            velocity must not pass);
--   closing: the last CLOSE_SAMPLES distances (each SAMPLE_GAP or more apart) fall at every step by CLOSE_STEP or
--            more, at CLOSE_RATIO or more of his speed when it is known (cos 25 degrees: a charge at someone near the
--            hero's line closes slower);
--   both only within MAX_DIST (game 103: charges at a creep 5789 away and at Lina 5976 away read as "at her", and the
--   charge at Lina still pointed at her within 6 degrees at 5354). About 3s of a full-speed charge (~850/s measured
--   in charge_rules.lua); a charge from farther leaves time to react later.
-- Judgement values, not game data.
local Rules = {}

Rules.MAX_DIST = 2500
Rules.HEADING_DEG = 20
Rules.MIN_SPEED = 100
Rules.SAMPLE_GAP = 0.15
Rules.CLOSE_SAMPLES = 3
Rules.CLOSE_STEP = 40
Rules.CLOSE_RATIO = 0.9
-- A TP is not started when the charge lands before the channel ends plus this margin. The channel is 3s (datafeed
-- itemdata item 46, item_tpscroll AbilityChannelTime 3); the handle's own GetChannelTime is read first.
Rules.TP_CHANNEL = 3
Rules.TP_MARGIN = 0.3
-- One dodge per charge (game 104 fix): after an item answered a charge at a hero (the charge read or the
-- tracking-projectile read, which also lists the charge), no other item of that bot answers it for DODGED_HOLD seconds. The
-- charge ends at the landing or when its target turns invulnerable (game 104 t=1295: a self-Eul's, then
-- charge-end-read took=0.7 at 192 from her). Judgement value.
Rules.DODGED_HOLD = 2.0

-- Keeps the last CLOSE_SAMPLES { t, d } samples; one closer than SAMPLE_GAP to the last is skipped.
function Rules.Sample(samples, now, dist)
	local last = samples[#samples]
	if last ~= nil and now - last.t < Rules.SAMPLE_GAP then
		return
	end
	samples[#samples + 1] = { t = now, d = dist }
	while #samples > Rules.CLOSE_SAMPLES do
		table.remove(samples, 1)
	end
end

-- Is the charging Spirit Breaker coming at the hero? h: vx, vy (his velocity), dx, dy (from him to the hero), speed
-- (his move speed, nil: unknown), samples (Sample's list). Returns the verdict ("heading" | "closing" | nil), the
-- angle between his velocity and the hero (degrees, nil: no velocity) and the closing rate (units per second, nil:
-- too few samples).
function Rules.HeadedAt(h)
	local angle = nil
	local speed2d = math.sqrt((h.vx or 0) ^ 2 + (h.vy or 0) ^ 2)
	local gap = math.sqrt((h.dx or 0) ^ 2 + (h.dy or 0) ^ 2)
	if speed2d >= Rules.MIN_SPEED and gap >= 1 then
		local cosine = (h.vx * h.dx + h.vy * h.dy) / (speed2d * gap)
		angle = math.deg(math.acos(math.max(-1, math.min(1, cosine))))
	end
	local rate = nil
	local samples = h.samples or {}
	local closingSteps = #samples >= Rules.CLOSE_SAMPLES
	if #samples >= 2 then
		local first, last = samples[1], samples[#samples]
		if last.t > first.t then
			rate = (first.d - last.d) / (last.t - first.t)
		end
		for i = 2, #samples do
			if samples[i - 1].d - samples[i].d < Rules.CLOSE_STEP then
				closingSteps = false
			end
		end
	end
	if gap > Rules.MAX_DIST then
		return nil, angle, rate
	end
	if angle ~= nil and angle <= Rules.HEADING_DEG then
		return "heading", angle, rate
	end
	if closingSteps and rate ~= nil then
		local speed = h.speed
		if speed == nil or speed < Rules.MIN_SPEED or rate >= speed * Rules.CLOSE_RATIO then
			return "closing", angle, rate
		end
	end
	return nil, angle, rate
end

-- Seconds until the charge reaches the hero dist away: at the measured closing rate, else his move speed (the charge
-- bonus is part of it while he charges). nil when neither is known.
function Rules.Eta(dist, rate, speed)
	if rate ~= nil and rate >= Rules.MIN_SPEED then
		return math.max(0, dist) / rate
	end
	if speed ~= nil and speed >= Rules.MIN_SPEED then
		return math.max(0, dist) / speed
	end
	return nil
end

-- True when a TP started now would still be channelling when the charge lands (channel: the TP's channel time).
function Rules.TpBlocked(eta, channel)
	if eta == nil then
		return false
	end
	return eta <= (channel or Rules.TP_CHANNEL) + Rules.TP_MARGIN
end

-- True while a dodge made at dodgedAt (nil: none) still covers the charge.
function Rules.DodgedRecently(dodgedAt, now)
	return dodgedAt ~= nil and now >= dodgedAt and now - dodgedAt < Rules.DODGED_HOLD
end

return Rules
