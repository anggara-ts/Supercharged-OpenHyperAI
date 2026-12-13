-- Pure rules for the "last will" cast (#48): a bot that will die in a moment casts its self-save, or a disable on
-- the attacker, before it does. Plain numbers and tables in, so tests/test_last_will_rules.lua checks them without the
-- bot API. The API side (HP samples, spell handles, the cast) is bots/lib/systems/last_will.lua; the spell lists are
-- bots/lib/data/last_will_spells.lua.
--
-- Game 112, 14:36-14:39 (maintainer: "cast any spell to enemy when the bot know they wont make it and gonna die"):
-- Muerta TP'd out at 23% HP, Slark (unseen in Shadow Dance) took her 0.23 -> 0.14 -> 0.03 in about a second, and she
-- died channelling the TP with Pierce the Veil ready. The 2s-average estimate of #330's retreat rules read ttd=33.5 at
-- 0.23 and 0.3 only at 0.04: a burst after flat HP is hidden by the average. This estimate takes the fastest loss
-- over the last second instead. Once #330 (RetreatRules.SecondsToDie) is on main, the two can share one sampler.
local LastWillRules = {}

-- A sample every HP_SAMPLE_STEP, kept for HP_KEEP seconds.
LastWillRules.HP_SAMPLE_STEP = 0.1
LastWillRules.HP_KEEP = 1.2
-- The loss rate is read over spans of RATE_MIN_SPAN to RATE_MAX_SPAN seconds back from now, and the fastest one
-- counts: 0.4s is under one attack of a fast right-clicker (Slark's hits came about 0.5s apart in game 112), 1.0s
-- still sees a slow attacker's two hits.
LastWillRules.RATE_MIN_SPAN = 0.4
LastWillRules.RATE_MAX_SPAN = 1.0
-- The trigger: dead within DYING_SECONDS at that rate, HP at most DYING_MAX_HP (a single big nuke at high HP is not
-- a death yet), and an enemy hero hit the bot in the last second (creep and tower deaths are the creep-low rule's).
LastWillRules.DYING_SECONDS = 1.5
LastWillRules.DYING_MAX_HP = 0.5

-- Adds a { t, hp } sample (hp in health points) to the list, oldest first, and drops the old ones. A clock that went
-- back (a new game, a reload) starts a new list. Returns the list.
function LastWillRules.HpSample(samples, now, health)
	samples = samples or {}
	local last = samples[#samples]
	if last ~= nil and now < last.t then
		samples = {}
		last = nil
	end
	if last == nil or now - last.t >= LastWillRules.HP_SAMPLE_STEP - 1e-6 then
		samples[#samples + 1] = { t = now, hp = health }
	end
	while #samples > 1 and now - samples[1].t > LastWillRules.HP_KEEP do
		table.remove(samples, 1)
	end
	return samples
end

-- Seconds until death at the fastest HP loss rate seen over the last RATE_MIN_SPAN..RATE_MAX_SPAN seconds. nil when
-- no sample is old enough or no HP was lost.
function LastWillRules.SecondsToDie(samples, now, health)
	local fastest = 0
	for _, sample in ipairs(samples or {}) do
		local span = now - sample.t
		if span >= LastWillRules.RATE_MIN_SPAN - 1e-6 and span <= LastWillRules.RATE_MAX_SPAN + 1e-6 then
			local rate = (sample.hp - health) / span
			if rate > fastest then
				fastest = rate
			end
		end
	end
	if fastest <= 0 then
		return nil
	end
	return math.max(0, health) / fastest
end

-- Separate HP drops (a sample lower than the one before it) over the last RATE_MAX_SPAN, the current health against
-- the newest sample included. One nuke is one drop: SecondsToDie still reads it as a fast loss for up to a second
-- after the damage stopped, so the trigger wants two drops (a right-clicker's hits, a damage over time) unless HP is
-- already under ONE_HIT_HP, where the next hit kills anyway.
LastWillRules.MIN_DROPS = 2
LastWillRules.ONE_HIT_HP = 0.2
function LastWillRules.Drops(samples, now, health)
	local drops, previous = 0, nil
	for _, sample in ipairs(samples or {}) do
		if now - sample.t <= LastWillRules.RATE_MAX_SPAN + 1e-6 then
			if previous ~= nil and sample.hp < previous then
				drops = drops + 1
			end
			previous = sample.hp
		end
	end
	if previous ~= nil and health < previous then
		drops = drops + 1
	end
	return drops
end

-- Is the bot dying? ttd: SecondsToDie (nil: not losing HP); hp: HP ratio; heroHit: hit by an enemy hero in the last
-- second; drops: LastWillRules.Drops. Returns dying, why (for the skip reason in tests).
function LastWillRules.Dying(ttd, hp, heroHit, drops)
	if ttd == nil then
		return false, "no-loss"
	end
	if ttd > LastWillRules.DYING_SECONDS then
		return false, "slow"
	end
	if hp > LastWillRules.DYING_MAX_HP then
		return false, "hp"
	end
	if not heroHit then
		return false, "no-hero"
	end
	if (drops or 0) < LastWillRules.MIN_DROPS and hp >= LastWillRules.ONE_HIT_HP then
		return false, "one-hit"
	end
	return true, nil
end

-- A TP that is still channelling: break it for a last-will cast only when the bot dies before it lands.
function LastWillRules.TpBreak(ttd, tpLeft)
	return ttd ~= nil and tpLeft ~= nil and ttd < tpLeft
end

-- Does the spell's "vs" fit the damage the bot takes? vs = "physical": a save from attacks (ethereal, untargetable,
-- physical immunity) or a disarm, useful only while an enemy hero right-clicks the bot (or an unseen hero hits it:
-- invisible attackers are right-clickers, Slark in game 112). vs = "magic": debuff immunity or a silence, useful
-- only when no enemy hero right-clicks it. nil: any damage.
function LastWillRules.VsFits(vs, physical)
	if vs == "physical" then
		return physical == true
	end
	if vs == "magic" then
		return not physical
	end
	return true
end

-- Picks the spell to cast. options: a list in the order of the hero's list, each
--   { kind = "save" | "disable", vs, ready (trained, castable, not marked failed), delay (seconds until it works:
--     cast point plus transform or projectile time), inRange (a disable reaches its target; a save: true),
--     targetOk (the disable can affect the target: not magic immune unless it pierces; a save: true) }
-- ctx: { ttd, physical }. Saves come first (any ready save beats every disable), then disables, each in list order.
-- Returns the index of the option, or nil and why: "none-ready", "too-slow", "vs", "out-of-range", "immune".
function LastWillRules.Pick(options, ctx)
	local why = "none-ready"
	local rank = { ["none-ready"] = 0, ["vs"] = 1, ["immune"] = 2, ["out-of-range"] = 3, ["too-slow"] = 4 }
	local function note(reason)
		if rank[reason] > rank[why] then
			why = reason
		end
	end
	for _, pass in ipairs({ "save", "disable" }) do
		for index, option in ipairs(options or {}) do
			if option.kind == pass and option.ready then
				if not LastWillRules.VsFits(option.vs, ctx.physical) then
					note("vs")
				elseif not option.inRange then
					note("out-of-range")
				elseif not option.targetOk then
					note("immune")
				elseif ctx.ttd ~= nil and (option.delay or 0) >= ctx.ttd then
					note("too-slow")
				else
					return index, nil
				end
			end
		end
	end
	return nil, why
end

-- The result of a cast (the last-will-result line). Game 120: judged 1.5s after the cast, inside Shallow Grave or
-- Refraction, alive=yes said nothing (9 of 12 casters died within 6s), and a death was printed only after the
-- respawn (the dead bot does not think). So:
--   a spell with a named buff (spec.buff) that the bot was seen with: judged BUFF_GRACE after the buff ends;
--   otherwise (no buff, or the buff never seen: a wrong name): RESULT_TIMER after the cast;
--   never later than RESULT_CAP after the cast (False Promise lasts up to 10s);
--   dead (IsHeroAlive false) before that: alive=no at once, read from any bot of the team;
--   alive again with the death counter moved (nobody saw the death: the whole team was dead): dropped.
LastWillRules.RESULT_TIMER = 4
LastWillRules.BUFF_GRACE = 1
LastWillRules.RESULT_CAP = 12

-- entry: { at, buff (modifier name or nil), buffSeenAt, buffGoneAt } (the buff fields are written here).
-- read: { alive, deathsMoved, own (the caster's own think: buffOn is read), buffOn }.
-- Returns "wait", "alive", "dead" or "drop", and how it was judged ("buff", "timer", "cap", "death", "respawn").
function LastWillRules.Verdict(entry, now, read)
	if not read.alive then
		return "dead", "death"
	end
	if read.deathsMoved then
		return "drop", "respawn"
	end
	if not read.own then
		return "wait", nil
	end
	if entry.buff ~= nil then
		if read.buffOn then
			entry.buffSeenAt = entry.buffSeenAt or now
			entry.buffGoneAt = nil
		elseif entry.buffSeenAt ~= nil and entry.buffGoneAt == nil then
			entry.buffGoneAt = now
		end
	end
	if now - entry.at >= LastWillRules.RESULT_CAP then
		return "alive", "cap"
	end
	if entry.buffGoneAt ~= nil then
		if now - entry.buffGoneAt >= LastWillRules.BUFF_GRACE then
			return "alive", "buff"
		end
		return "wait", nil
	end
	if entry.buffSeenAt ~= nil then
		return "wait", nil
	end
	if now - entry.at >= LastWillRules.RESULT_TIMER then
		return "alive", "timer"
	end
	return "wait", nil
end

return LastWillRules
