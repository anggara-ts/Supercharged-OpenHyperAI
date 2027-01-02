-- Pure rules for stepping out of a two-hero kill lane (#448). No API calls: the API side (lane_burst.lua) passes plain
-- numbers, so tests/test_lane_burst_rules.lua can check them.
-- Games 170-172 (Wraith King / Crystal Maiden in the safelane against MudBot's Mars + Lion): the laning HP gates leave
-- at a fixed share (desire-zero why=low-hp under 40%, LaneTowerRules.STANDOFF_HP 0.45), but two heroes with a stun take
-- a laner from about half HP to 0 in one chain. Game 172 t=503-525: Wraith King kept hitting creeps at 41-52% HP with
-- Mars and Lion near, then went 29% -> 5% in 3 s (`last-will-none why=disabled` on both lines) and died; t=303-312 the
-- same from 53%. Games 170 and 171 lost the safelane to the same pair (3 and 4 deaths before 10:00).
-- Now, with two or more visible enemy heroes near, the laner steps out when its HP is below their summed burst times
-- LEAVE_FACTOR, and comes back only above BACK_FACTOR times it (or when only one hero is left near), after HOLD_MIN.
local BurstRules = {}

-- Enemy heroes within this of the bot count (a stun's cast range plus a step: Earth Spike 850 game data, Frostbite 600).
BurstRules.RADIUS = 900
-- Seconds of damage summed per hero: a stun chain of two disables at lane levels (the engine's estimate over this time).
BurstRules.DURATION = 3.0
-- At least this many enemy heroes near: one hero is a 1v1 trade, which the other laning rules handle.
BurstRules.MIN_HEROES = 2
-- Step out when HP < burst * LEAVE_FACTOR; come back when HP >= burst * BACK_FACTOR (hysteresis against a flip-flop).
-- Game 173: the engine's estimate read about half the real damage. Wraith King at t=129-134 had burst=220 (Mars 98 +
-- Lion 122) at 568-586 HP, lost about 330 HP in the next 4 s and died at 2:24; Crystal Maiden started at t=574 with
-- hp=820 burst=800 and died 2 s later. 1.2 / 1.5 became 2.0 / 2.6. In game 173's burst-check samples (2+ heroes near,
-- no step out) HP was under 2.0x the burst in about a quarter of them, under 1.2x in 6 of 82.
BurstRules.LEAVE_FACTOR = 2.0
BurstRules.BACK_FACTOR = 2.6
-- While out, heroes are counted this far (the stand-off spot is STANDOFF_DIST from the nearest one): counted only within
-- RADIUS, the step out ended with why=heroes as soon as it got there and started again on the way back (game 173 t=570-584:
-- Wraith King 4 starts in 14 s).
BurstRules.KEEP_RADIUS = 1500
-- Stay out at least this long once out (the enemy heroes walk on; a stun's cooldown does not come back in 1 s).
BurstRules.HOLD_MIN = 3
-- A step out lasts at most this long; after it a new one may start at once if the numbers still say so.
BurstRules.HOLD_MAX = 15
-- After an end, a new start in this window needs HP below the burst itself (no margin): no start / end / start loop.
BurstRules.REARM = 6
-- While out, the step out ends for want of heroes only after fewer than MIN_HEROES were near for this long. Game 174:
-- 25 ends why=heroes, most with heroes=1 (one of the two had walked out of sight for a moment), and Wraith King started
-- again 4 times in 21 s (t=299-320) with REARM 3.
BurstRules.FEW_HEROES_SECS = 3
-- Below this HP share the bot walks to our lane tower instead of the stand-off spot.
BurstRules.TOWER_HP = 0.4
-- The stand-off spot: this far from the nearest of those heroes, back along our lane.
BurstRules.STANDOFF_DIST = 1200
-- The spot is stepped back along the lane path (live game 177, 2:40-2:50: the straight line toward our fountain from
-- MudBot's Mars and Lion, past the bottom lane's corner, put Wraith King's and Crystal Maiden's spot ~1200 into our
-- jungle, and they stood there 8-11 s away from the wave). Steps of LANE_STEP of the lane, at most LANE_STEPS of them.
BurstRules.LANE_STEP = 0.01
BurstRules.LANE_STEPS = 40
-- A hero farther than this from the lane path is not on it: the bot's own place on the lane is the start instead; a bot
-- itself this far off the lane keeps the old straight line toward the fountain.
BurstRules.OFF_LANE = 1500

-- Stun chains (game 189, 5:00-5:06): Wraith King at 77-80% HP read burst-check burst=359/392 (Mars + Lion over 3 s)
-- skip=share, then went 0.80 -> 0.27 in 5 s (about 530 HP) to Impale and Spear of Mars back to back. DURATION covers
-- one stun, not two in a row. Now, with CHAIN_HEROES or more of those heroes holding a ready disable within its cast
-- range + CHAIN_RANGE_PAD of the bot, the burst is read over DURATION + the summed disable times (at most CHAIN_CAP).
BurstRules.CHAIN_HEROES = 2
BurstRules.CHAIN_RANGE_PAD = 300
BurstRules.CHAIN_CAP = 4.0
-- Under a chain the high-HP skip (SAFE_SHARE) holds only while HP beats the chain burst by this much: the engine's
-- estimate read about half the real damage in game 173 (LEAVE_FACTOR above), and in game 189 392 against about 530.
BurstRules.CHAIN_LETHAL = 1.25
-- With no chain the high-HP skip holds only while HP beats the burst by this much (maintainer, 2026-12-29, Q37 on #448;
-- it was 1.0, the live game 188 decision). Games 306-318: supports died at 61-83% HP right after a skip=share with HP
-- only 1.19-1.28x the burst (Io 401/328 game 307 2:52, Io 586/492 game 308 7:51, Dazzle 628/490 game 316 7:53). Over
-- every skip=share sample before 10:00, deaths within 10 s: 2 of 15 at 1.0-1.25x, 1 of 51 at 1.25-1.5x, 0 of 245 at
-- 1.5-2.0x. About 5 more step outs a game across the ten laners. The same line ends a step out at 60%+ HP (why=hp), so a
-- why=lethal start does not end again as soon as HOLD_MIN is over (game 307 t=158-161: Io out at 58%, back at 60% with HP
-- 1.23x the burst, dead 11 s later).
BurstRules.LETHAL = 1.5
-- Disables the chain counts besides chain_rules.lua's DISABLES (the API side reads both). Spear of Mars stuns only when
-- it pins, but in lane the tower, the trees or a creep line make that likely. Game files of 2026-12-11
-- (scripts/npc/heroes/npc_dota_hero_mars.txt mars_spear): stun_duration 1.3 1.6 1.9 2.2, spear_range 900-1200.
BurstRules.CHAIN_EXTRA = {
	mars_spear = { "stun_duration", 1.3 },
}

-- list: { { hero = <any key>, secs = <the disable's duration> }, ... } for each ready disable within reach. One disable
-- per hero counts (its longest). Returns the extra seconds of the burst window: 0 with fewer than CHAIN_HEROES heroes,
-- else the summed durations, at most CHAIN_CAP.
function BurstRules.ChainSecs(list)
	local best = {}
	local heroes = 0
	for _, entry in ipairs(list or {}) do
		local secs = entry.secs or 0
		if secs > 0 and entry.hero ~= nil then
			if best[entry.hero] == nil then
				heroes = heroes + 1
				best[entry.hero] = secs
			elseif secs > best[entry.hero] then
				best[entry.hero] = secs
			end
		end
	end
	if heroes < BurstRules.CHAIN_HEROES then
		return 0
	end
	local sum = 0
	for _, secs in pairs(best) do
		sum = sum + secs
	end
	return math.min(sum, BurstRules.CHAIN_CAP)
end

-- The window the burst is read over: DURATION plus the chain.
function BurstRules.Window(chain)
	return BurstRules.DURATION + math.max(0, chain or 0)
end

-- Standing by our tower with the wave (game 189, 1:01-2:44): the lane stand-off spot fell past our T1 every time (the
-- wave sat at the tower), so Wraith King stood TOWER_BACK behind it for about 56 s across 5 step outs, out of reach of
-- every creep, and took no last hit. Now, while our creeps sit within TOWER_WAVE of our T1, the spot is one in the bot's
-- reach of one of those creeps, inside the tower's cover (TOWER_COVER: a tower's AttackRange 700, game files of
-- 2026-12-11 scripts/npc/npc_units.txt) and outside every enemy hero's attack range + THREAT_PAD (the lh-prep rule's
-- distance, maintainer live game 180). The laning mode gives the last-hit orders while the bot stays within WAVE_LEASH
-- of it.
BurstRules.TOWER_WAVE = 900
BurstRules.TOWER_COVER = 650
BurstRules.THREAT_PAD = 100
BurstRules.WAVE_LEASH = 350
-- The ring of candidate points around each creep.
BurstRules.WAVE_DIRS = 12

local function dist2d(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- creeps: our lane creeps { x, y }; tower: our T1 { x, y }; threats: { x, y, r } (r: that hero's attack range +
-- THREAT_PAD); reach: how far from a creep the bot stands to hit it. Returns { x, y } or nil: for the creep nearest the
-- tower first, the candidate nearest the tower that lies within TOWER_COVER of it and outside every threat.
function BurstRules.TowerWaveSpot(creeps, tower, threats, reach)
	local sorted = {}
	for _, creep in ipairs(creeps or {}) do
		if dist2d(creep, tower) <= BurstRules.TOWER_WAVE then
			sorted[#sorted + 1] = creep
		end
	end
	table.sort(sorted, function(a, b)
		return dist2d(a, tower) < dist2d(b, tower)
	end)
	for _, creep in ipairs(sorted) do
		local best, bestDist = nil, math.huge
		for i = 0, BurstRules.WAVE_DIRS - 1 do
			local angle = 2 * math.pi * i / BurstRules.WAVE_DIRS
			local point = { x = creep.x + reach * math.cos(angle), y = creep.y + reach * math.sin(angle) }
			local towerDist = dist2d(point, tower)
			if towerDist <= BurstRules.TOWER_COVER and towerDist < bestDist then
				local safe = true
				for _, threat in ipairs(threats or {}) do
					if dist2d(point, threat) < (threat.r or 0) then
						safe = false
						break
					end
				end
				if safe then
					best, bestDist = point, towerDist
				end
			end
		end
		if best ~= nil then
			return best
		end
	end
	return nil
end

-- Which way along the lane is our side: -1 or 1 (the neighbouring point nearer our fountain). locAt(amount) -> {x, y}.
function BurstRules.LaneSign(locAt, amount, fountain)
	local lower = locAt(math.max(0, amount - 0.05))
	local upper = locAt(math.min(1, amount + 0.05))
	return dist2d(lower, fountain) <= dist2d(upper, fountain) and -1 or 1
end

-- The stand-off spot on the lane: from amount (the threat's or the bot's place on the lane) step toward our side (sign)
-- until the point is at least standoff from the threat. limit: our lane tower's amount, or nil; stepping past it returns
-- nil, "tower" (the caller stands behind the tower). Returns the point and its amount, or nil, "far" when no step is far
-- enough (the caller keeps the straight line).
function BurstRules.LaneSpot(locAt, amount, sign, threatLoc, standoff, limit)
	for i = 0, BurstRules.LANE_STEPS do
		local at = amount + sign * i * BurstRules.LANE_STEP
		if at < 0 or at > 1 then
			return nil, "far"
		end
		if limit ~= nil and (at - limit) * sign > 0 then
			return nil, "tower"
		end
		local point = locAt(at)
		if dist2d(point, threatLoc) >= standoff then
			return point, at
		end
	end
	return nil, "far"
end

-- damages: the engine's estimate for each visible enemy hero near (any order). The summed burst, or 0 with fewer than
-- MIN_HEROES heroes.
function BurstRules.Burst(damages)
	local count, sum = 0, 0
	for _, damage in ipairs(damages or {}) do
		count = count + 1
		sum = sum + math.max(0, damage or 0)
	end
	if count < BurstRules.MIN_HEROES then
		return 0
	end
	return sum
end

-- s: { active (a step out runs), hp (the bot's HP), share (its HP share; nil: no harass check), attackers (enemy heroes
-- attacking it), disabled (stunned / rooted / hexed), burst (Burst above), heroes (enemy heroes near), since (seconds since
-- the step out started, when active), fewFor (seconds with fewer than MIN_HEROES near, while active), sinceEnd (seconds since the last one ended, nil: none yet) }. Returns act
-- ("start" | "keep" | "end" | nil) and why: for start "burst", "burst-rearm", "lethal" (HP at most LETHAL times the burst
-- at a share the harass rule would skip) or "chain" (the same under a stun chain: CHAIN_LETHAL times the burst), for no
-- start at a harass "share", for end "heroes" (fewer than MIN_HEROES near), "hp" (HP back above BACK_FACTOR * burst, or
-- at SAFE_SHARE with HP over the lethal line), "safe" (the burst read fell below the start line: HP >= LEAVE_FACTOR * burst) or
-- "cap" (HOLD_MAX). s.chain: the chain seconds (ChainSecs), 0 or nil for none.
function BurstRules.Decide(s)
	local hp = s.hp or 0
	local burst = s.burst or 0
	local heroes = s.heroes or 0
	local chained = (s.chain or 0) > 0
	-- The HP the high-HP skip needs: LETHAL times the burst, or CHAIN_LETHAL times it under a chain.
	local lethalLine = burst * (chained and BurstRules.CHAIN_LETHAL or BurstRules.LETHAL)
	local shareSafe = s.share ~= nil
		and s.share >= BurstRules.SAFE_SHARE
		and (s.attackers or 0) < BurstRules.DANGER_ATTACKERS
		and not s.disabled
	if s.active then
		local since = s.since or 0
		if since >= BurstRules.HOLD_MAX then
			return "end", "cap"
		end
		if since < BurstRules.HOLD_MIN then
			return "keep"
		end
		if heroes < BurstRules.MIN_HEROES or burst <= 0 then
			if (s.fewFor or 0) >= BurstRules.FEW_HEROES_SECS then
				return "end", "heroes"
			end
			return "keep"
		end
		-- Game 189: Wraith King's step outs ended only by the cap or by the heroes leaving (t=76, 102, 128, 141, 164);
		-- back at 60% HP with no lethal burst, or once HP is over the start line, he goes back to the wave.
		if hp >= burst * BurstRules.BACK_FACTOR or (shareSafe and hp > lethalLine) then
			return "end", "hp"
		end
		if hp >= burst * BurstRules.LEAVE_FACTOR then
			return "end", "safe"
		end
		return "keep"
	end
	if heroes < BurstRules.MIN_HEROES or burst <= 0 then
		return nil
	end
	-- A burst that could kill the bot outright always steps out, whatever its HP share (maintainer, live game 188: "that's
	-- a good idea to protect squishy heroes"). Game 187 t=552: Crystal Maiden hp=584 (77%) against Mars + Lion burst=800
	-- logged skip=share and died 3 s later. "Lethal" is HP at most LETHAL times the burst (the engine reads low, Q37);
	-- above it the SAFE_SHARE skip stays as it was; a start the share would have skipped logs why=lethal (why=chain under a
	-- stun chain, game 189 5:00).
	if shareSafe and hp > lethalLine then
		return nil, "share"
	end
	if s.sinceEnd ~= nil and s.sinceEnd < BurstRules.REARM then
		if hp < burst then
			return "start", "burst-rearm"
		end
		return nil
	end
	if hp < burst * BurstRules.LEAVE_FACTOR then
		return "start", shareSafe and (chained and "chain" or "lethal") or "burst"
	end
	return nil
end

-- A harass, not a kill lane (maintainer, live game 180: "hugging tower when there are 2 enemies is still too far from the laning last hit i think. also that mechanism that
-- when harassed/hit by enemy, even only 1 hit will pull the hero toward nearby tower. that will keep away our bot from
-- laning. just stand by outside visible enemy attack range + safe distance (eg 100), and keep as close to the dying creep
-- when last hitting"). Game 180 before 10:00: 26 of 35 burst-back starts came at
-- 60%+ HP (Lion at 83% after a trade: hp=545 burst=296, 545 < 2.0 x 296), and the bots stood 1200 from the nearest enemy
-- hero for 349 s in all, with no last hits. Now no step out starts at SAFE_SHARE of max HP or more unless 2+ enemy heroes
-- are attacking the bot or it is disabled: the lh-prep spot (attack range + 100 from every visible enemy hero,
-- lane_lh_prep_rules.lua) keeps it out of their reach at the dying creep.
BurstRules.SAFE_SHARE = 0.6
BurstRules.DANGER_ATTACKERS = 2

-- Where to: "tower" (our lane T1, when it stands) under TOWER_HP, else "standoff".
function BurstRules.To(hpShare, hasTower)
	if hasTower and (hpShare or 0) < BurstRules.TOWER_HP then
		return "tower"
	end
	return "standoff"
end

return BurstRules
