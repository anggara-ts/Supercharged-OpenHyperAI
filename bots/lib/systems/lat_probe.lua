-- PROBE, remove after the measurement (#71 / #72, game 103 fix). Does GetLastAttackTime() mark the start of a bot's
-- wind-up or the release (the projectile launch)? KiteRules.Window does not know, so it assumes the worst of both and
-- may start every kite step one wind-up late.
-- For a ranged bot's own attacks: the wind-up starts on the first frame GetAnimActivity() is the attack activity (1503,
-- docs/BOT_API_RUNTIME.md "Attack timing") after another activity, or when GetAnimCycle() falls back (a new swing
-- straight after the last one). A sample is the GameTime when GetLastAttackTime() changes value minus that start, next
-- to the expected wind-up GetAttackPoint() / GetAttackSpeed(). Samples where a frame was missed around the start are
-- dropped. One line per bot at 20 samples and one at 60, then the probe stops for that bot:
-- [SHy-KITE] lat-probe n= gapAvg= gapMin= gapMax= windupAvg= ratio= latAvg=
--   ratio = gapAvg / windupAvg: near 1, the time marks the release; near 0, it marks the start.
--   latAvg = the new GetLastAttackTime() value minus the start (the value itself, not when it was seen).
local X = {}

X.ATTACK_ACTIVITY = 1503
X.REPORT_AT = { [20] = true, [60] = true }
X.STOP_AT = 60
-- A start is only timed when the frame before it was seen at most this long ago (a skipped frame blurs the start).
X.MAX_FRAME_GAP = 0.1
-- A GetLastAttackTime change this long before a seen start still pairs with it (the value may move first).
X.EARLY_PAIR = 0.1
-- A start with no change within this many wind-ups (plus 0.3s) was cancelled or missed: dropped.
X.LATE_WINDUPS = 2

-- One frame of one bot. st is the bot's own state table (empty at first). Returns gap, lat, windup when this frame
-- completes a sample, else nil. Pure: the caller passes the readings.
function X.Observe(st, now, activity, cycle, lastAttack, windup)
	local prevAt = st.at
	local framesOk = prevAt ~= nil and now - prevAt <= X.MAX_FRAME_GAP
	local attacking = activity == X.ATTACK_ACTIVITY
	local newSwing = attacking
		and prevAt ~= nil
		and (st.activity ~= X.ATTACK_ACTIVITY or (st.cycle ~= nil and cycle < st.cycle - 0.2))
	local changed = st.lastAttack ~= nil and lastAttack ~= st.lastAttack
	local sample = nil
	if newSwing then
		st.start = framesOk and now or nil
		st.windup = windup
		-- The value moved just before the start was seen (it marks the start, or our frame came late).
		if st.start ~= nil and st.changeAt ~= nil and now - st.changeAt <= X.EARLY_PAIR then
			sample = { st.changeAt - st.start, st.changeLat - st.start, windup }
			st.start = nil
		end
		st.changeAt = nil
	end
	if changed then
		if st.start ~= nil and sample == nil then
			if now - st.start <= X.LATE_WINDUPS * st.windup + 0.3 then
				sample = { now - st.start, lastAttack - st.start, st.windup }
			end
			st.start = nil
		elseif sample == nil then
			st.changeAt, st.changeLat = now, lastAttack
		end
	end
	if st.start ~= nil and now - st.start > X.LATE_WINDUPS * st.windup + 0.3 then
		st.start = nil
	end
	st.at, st.activity, st.cycle, st.lastAttack = now, activity, cycle, lastAttack
	if sample ~= nil then
		return sample[1], sample[2], sample[3]
	end
	return nil
end

-- Adds one sample to acc (empty at first). Returns the summary when the count reaches a report point, else nil.
function X.Add(acc, gap, lat, windup)
	acc.n = (acc.n or 0) + 1
	acc.gapSum = (acc.gapSum or 0) + gap
	acc.latSum = (acc.latSum or 0) + lat
	acc.windupSum = (acc.windupSum or 0) + windup
	acc.gapMin = math.min(acc.gapMin or gap, gap)
	acc.gapMax = math.max(acc.gapMax or gap, gap)
	if not X.REPORT_AT[acc.n] then
		return nil
	end
	local windupAvg = acc.windupSum / acc.n
	local gapAvg = acc.gapSum / acc.n
	return {
		n = acc.n,
		gapAvg = gapAvg,
		gapMin = acc.gapMin,
		gapMax = acc.gapMax,
		windupAvg = windupAvg,
		ratio = windupAvg > 0 and gapAvg / windupAvg or 0,
		latAvg = acc.latSum / acc.n,
	}
end

-- Per frame for every bot (ability_item_usage_generic.lua, the watchers). Ranged bots only; stops after STOP_AT.
function X.Tick(bot)
	local acc = bot._latProbe
	if acc == nil then
		if bot:GetAttackRange() <= 326 then
			bot._latProbe = { done = true }
			return
		end
		acc = { st = {} }
		bot._latProbe = acc
	end
	if acc.done or not bot:IsAlive() then
		return
	end
	local windup = bot:GetAttackPoint() / math.max(0.1, bot:GetAttackSpeed())
	local gap, lat, w =
		X.Observe(acc.st, GameTime(), bot:GetAnimActivity(), bot:GetAnimCycle(), bot:GetLastAttackTime(), windup)
	if gap == nil then
		return
	end
	local summary = X.Add(acc, gap, lat, w)
	if acc.n >= X.STOP_AT then
		acc.done = true
	end
	if summary ~= nil then
		print(
			string.format(
				"[SHy-KITE] t=%.0f %s lat-probe n=%d gapAvg=%.3f gapMin=%.3f gapMax=%.3f windupAvg=%.3f ratio=%.2f latAvg=%.3f",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				summary.n,
				summary.gapAvg,
				summary.gapMin,
				summary.gapMax,
				summary.windupAvg,
				summary.ratio,
				summary.latAvg
			)
		)
	end
end

return X
