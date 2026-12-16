-- Pure rules for the TP cover (#228): a support teleports to the tower nearest a core of ours that enemy heroes chase
-- near our tower. No bot API calls: bots/lib/systems/tp_cover.lua reads the game and passes plain values, so
-- tests/test_tp_cover_rules.lua checks them with numbers.
--
-- Maintainer (after game 177): "helper can TP to other lane if to cover ally core if enemy chase near our tower. TP to
-- nearest point to the running ally."
local Rules = {}

-- The TP Scroll's channel: 3 s (Valve datafeed itemdata item 46, item_tpscroll AbilityChannelTime 3, as cited in
-- incoming_charge_rules.lua). The runtime reads the item handle's GetChannelTime first and falls back to this.
Rules.TP_CHANNEL = 3
-- The ally has to live this much longer than the channel, or the helper lands on a corpse.
Rules.TTD_MARGIN = 1

-- Helper gates.
Rules.HELPER_MIN_HP = 0.7
-- No enemy hero this close to the helper (its own lane needs it, or it is the one in danger). 1600, was 1200: live game
-- 178 t=481 Crystal Maiden TP'd out with two enemy heroes near her (`tpscroll ... foes=2`).
Rules.HELPER_ENEMY_RADIUS = 1600
-- Its lane partner (an ally within PARTNER_RADIUS of the helper) is threatened: hit by a hero in the last 2 s, under
-- PARTNER_MIN_HP, or an enemy hero within PARTNER_ENEMY_RADIUS of it. Live game 178 t=478-481: Crystal Maiden left
-- Wraith King at 31% HP with two enemy heroes on him to TP to a healthy Mars.
Rules.PARTNER_RADIUS = 1600
Rules.PARTNER_MIN_HP = 0.5
Rules.PARTNER_ENEMY_RADIUS = 1200
-- One tp-cover per helper per this many seconds.
Rules.HELPER_COOLDOWN = 90
-- Closer than this to the landing: walking is about as fast as the channel plus the cast, so no TP.
Rules.MIN_DIST = 3000

-- Ally gates.
-- An enemy hero this close to the ally that attacks or targets it makes it engaged (or a hero hit in HIT_SECS).
Rules.ENGAGE_RADIUS = 900
Rules.HIT_SECS = 2
-- Enemy heroes counted around the ally: never TP into more than MAX_ENEMIES.
Rules.ENEMY_RADIUS = 1200
Rules.MAX_ENEMIES = 2
-- "At our tower": the ally within this of the allied tower nearest it (it may fight under it), else it has to run
-- toward that tower. An ally farther out that is not running back is ahead in its lane (live game 178 8:00, maintainer:
-- "ally is not threatened and they are far in front of top t1"): skip why=forward. Was 1600 with no running check.
Rules.TOWER_NEAR = 1200
-- A threatened ally: dies within THREAT_TTD seconds at its recent loss rate (and after the channel plus the margin), or
-- is under LOW_HP with an enemy hero attacking or targeting it. Live game 178: every cover went to an ally at 0.65-0.94
-- HP with ttd 21 s to inf (t=481 Mars 0.76, ttd 53.6). skip why=safe.
Rules.THREAT_TTD = 10
Rules.LOW_HP = 0.45
-- The landing (the TP point nearest the ally's spot PREDICT seconds ahead) at most this far from the ally now.
Rules.PREDICT = 3
Rules.LAND_MAX = 1500

-- Team claim per chased ally: one helper, for CLAIM_SECS. A position 3 helper waits POS3_WAIT seconds after the chase
-- was first seen, so a position 4 or 5 helper that qualifies claims first.
Rules.CLAIM_SECS = 15
Rules.POS3_WAIT = 0.6
-- The result line comes RESULT_AFTER s after the helper arrives (within ARRIVE_DIST of the landing). Not there
-- ARRIVE_WAIT s after the cast (the TP was held, cancelled or interrupted): the line says tp=cancelled. Live game 178:
-- the old timer ran from the decision and was only checked by the throttled TP rule (after=80..295).
Rules.RESULT_AFTER = 8
Rules.ARRIVE_DIST = 800
Rules.ARRIVE_WAIT = 6

-- HP samples for the ally's time to die: one every SAMPLE_STEP, kept for SAMPLE_KEEP seconds; the loss rate is read
-- from the oldest sample between RATE_MIN_SPAN and SAMPLE_KEEP seconds back (an average over a second or more, so one
-- nuke does not read as a death in a moment).
Rules.SAMPLE_STEP = 0.25
Rules.SAMPLE_KEEP = 2.5
Rules.RATE_MIN_SPAN = 1.0

-- Which positions may help: 3, 4 and 5 in the laning phase (the mid and the carry keep farming), any but 1 after.
function Rules.HelperPosOk(pos, laning)
	if pos == 1 then
		return false
	end
	if laning and pos == 2 then
		return false
	end
	return true
end

-- A core of ours: positions 1 to 3.
function Rules.IsCore(pos)
	return pos == 1 or pos == 2 or pos == 3
end

-- Its lane partner is threatened (see PARTNER_*). p: { hit (bool), hp, enemyNear (bool) }.
function Rules.PartnerThreatened(p)
	return p.hit == true or (p.hp or 1) < Rules.PARTNER_MIN_HP or p.enemyNear == true
end

-- The helper's own gates. h: { pos, laning, hp, enemyNear (bool), retreating (bool), partnerHit (bool, its lane
-- partner threatened: Rules.PartnerThreatened), dist (helper to the landing), sinceLast (seconds since its last
-- tp-cover, nil: none) }. Returns a reason or nil.
function Rules.HelperBlock(h)
	if not Rules.HelperPosOk(h.pos, h.laning) then
		return "pos"
	end
	if h.sinceLast ~= nil and h.sinceLast < Rules.HELPER_COOLDOWN then
		return "cooldown"
	end
	if (h.hp or 0) < Rules.HELPER_MIN_HP then
		return "hp"
	end
	if h.retreating then
		return "retreat"
	end
	if h.enemyNear then
		return "enemy-near"
	end
	if h.partnerHit then
		return "partner"
	end
	if (h.dist or 0) <= Rules.MIN_DIST then
		return "walk"
	end
	return nil
end

-- Engaged: an enemy hero within ENGAGE_RADIUS attacks or targets the ally, or a hero hit it in the last HIT_SECS.
function Rules.Engaged(attackers, recentHit)
	return (attackers or 0) >= 1 or recentHit == true
end

-- Threatened: dies within THREAT_TTD at its recent loss rate, or under LOW_HP with an attacker on it.
function Rules.Threatened(ttd, hp, attackers)
	if ttd ~= nil and ttd <= Rules.THREAT_TTD then
		return true
	end
	return (hp or 1) < Rules.LOW_HP and (attackers or 0) >= 1
end

-- The ally's gates, once it is engaged. a: { pos, enemies (heroes within ENEMY_RADIUS), towerNear (bool: within
-- TOWER_NEAR of the allied tower nearest it), towardTower (bool: moving and facing that tower), ttd (seconds, nil:
-- unknown yet), hp, attackers (enemy heroes attacking or targeting it), channel (seconds), landToAlly }. Returns a
-- reason or nil.
function Rules.AllyBlock(a)
	if not Rules.IsCore(a.pos) then
		return "not-core"
	end
	if (a.enemies or 0) < 1 then
		return "no-enemy"
	end
	if a.enemies > Rules.MAX_ENEMIES then
		return "outnumbered"
	end
	if not a.towerNear and not a.towardTower then
		return "forward"
	end
	if a.ttd == nil then
		return "ttd-unknown"
	end
	if a.ttd <= (a.channel or Rules.TP_CHANNEL) + Rules.TTD_MARGIN then
		return "late"
	end
	if not Rules.Threatened(a.ttd, a.hp, a.attackers) then
		return "safe"
	end
	if (a.landToAlly or math.huge) > Rules.LAND_MAX then
		return "land-far"
	end
	return nil
end

-- A position 3 helper waits a moment for a support; 4 and 5 go at once.
function Rules.PosReady(pos, chaseAge)
	if pos == 3 then
		return (chaseAge or 0) >= Rules.POS3_WAIT
	end
	return true
end

-- The result line's state for a cover. c: { castAt, arrivedAt (nil: not yet) }; now; helperToLanding. Returns
-- "arrived" (the helper just got there: set arrivedAt), "result" (print the result), "cancelled" (never got there) or
-- nil (wait).
function Rules.ResultStep(c, now, helperToLanding)
	if c.arrivedAt == nil then
		if (helperToLanding or math.huge) <= Rules.ARRIVE_DIST then
			return "arrived"
		end
		if now - c.castAt > Rules.ARRIVE_WAIT then
			return "cancelled"
		end
		return nil
	end
	if now - c.arrivedAt >= Rules.RESULT_AFTER then
		return "result"
	end
	return nil
end

-- Adds a { t, hp } sample (health points) to the list, oldest first; drops old ones. A clock that went back starts a
-- new list. Returns the list.
function Rules.HpSample(samples, now, health)
	samples = samples or {}
	local last = samples[#samples]
	if last ~= nil and now < last.t then
		samples = {}
		last = nil
	end
	if last == nil or now - last.t >= Rules.SAMPLE_STEP - 1e-6 then
		samples[#samples + 1] = { t = now, hp = health }
	end
	while #samples > 1 and now - samples[1].t > Rules.SAMPLE_KEEP + 1e-6 do
		table.remove(samples, 1)
	end
	return samples
end

-- Seconds until death at the average loss rate since the oldest sample at least RATE_MIN_SPAN old. nil: no sample
-- old enough yet. math.huge: no HP lost over that span.
function Rules.TimeToDie(samples, now, health)
	local oldest = nil
	for _, sample in ipairs(samples or {}) do
		local span = now - sample.t
		if span >= Rules.RATE_MIN_SPAN - 1e-6 and span <= Rules.SAMPLE_KEEP + 1e-6 then
			oldest = sample
			break
		end
	end
	if oldest == nil then
		return nil
	end
	local rate = (oldest.hp - health) / (now - oldest.t)
	if rate <= 0 then
		return math.huge
	end
	return math.max(0, health) / rate
end

return Rules
