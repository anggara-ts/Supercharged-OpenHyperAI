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
-- No enemy hero this close to the helper (its own lane needs it, or it is the one in danger).
Rules.HELPER_ENEMY_RADIUS = 1200
-- Closer than this to the landing: walking is about as fast as the channel plus the cast, so no TP.
Rules.MIN_DIST = 3000

-- Ally gates.
-- An enemy hero this close to the ally that attacks or targets it makes it engaged (or a hero hit in HIT_SECS).
Rules.ENGAGE_RADIUS = 900
Rules.HIT_SECS = 2
-- Enemy heroes counted around the ally: never TP into more than MAX_ENEMIES.
Rules.ENEMY_RADIUS = 1200
Rules.MAX_ENEMIES = 2
-- "Near our tower": the ally within this of an allied tower, or running toward the nearest one.
Rules.TOWER_NEAR = 1600
-- The landing (the TP point nearest the ally's spot PREDICT seconds ahead) at most this far from the ally now.
Rules.PREDICT = 3
Rules.LAND_MAX = 1500

-- Team claim per chased ally: one helper, for CLAIM_SECS. A position 3 helper waits POS3_WAIT seconds after the chase
-- was first seen, so a position 4 or 5 helper that qualifies claims first.
Rules.CLAIM_SECS = 15
Rules.POS3_WAIT = 0.6
-- The result line comes this long after the channel ends.
Rules.RESULT_AFTER = 8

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

-- The helper's own gates. h: { pos, laning, hp, enemyNear (bool), retreating (bool), partnerHit (bool, its lane
-- partner hit by a hero in the last 2 s), dist (helper to the landing) }. Returns a reason or nil.
function Rules.HelperBlock(h)
	if not Rules.HelperPosOk(h.pos, h.laning) then
		return "pos"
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

-- The ally's gates, once it is engaged. a: { pos, enemies (heroes within ENEMY_RADIUS), towerNear (bool),
-- towardTower (bool), ttd (seconds, nil: unknown yet), channel (seconds), landToAlly }. Returns a reason or nil.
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
		return "no-tower"
	end
	if a.ttd == nil then
		return "ttd-unknown"
	end
	if a.ttd <= (a.channel or Rules.TP_CHANNEL) + Rules.TTD_MARGIN then
		return "late"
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
