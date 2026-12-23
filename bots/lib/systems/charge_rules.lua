-- Pure rules for Spirit Breaker's long Charge of Darkness (#47): save an ally ganked in another lane, or join a
-- teamfight far away. No bot API calls, so tests/test_charge_rules.lua drives them with plain numbers;
-- bots/heroes/hero_spirit_breaker.lua (X.ConsiderChargeOfDarkness) gathers the numbers and calls them.
--
-- Game data (Valve datafeed herodata hero_id=71, 2026-11-22): spirit_breaker_charge_of_darkness
--   movement_speed 275/325/375/425  bonus move speed on top of his own
--   windup_time 1.5, min_movespeed_bonus_pct 25  the charge starts at 25% of the bonus and reaches all of it after 1.5s
--   AbilityCastPoint 0.1, global (cast range 0), cooldown 22/19/16/13, mana 80/90/100/110
--   target team enemy, does not pierce debuff immunity (immunity 4); if the target dies he retargets the nearest enemy
--   unit to that spot. The datafeed says nothing about cancelling the charge or about the move speed cap.
-- Tower attack range 700: scripts/npc/units.txt (npc_dota_goodguys_tower1_top AttackRange, 7.42 pak01_dir.vpk).
local Rules = {}

-- A target this close is the near rules' job (channel interrupt, engage, an ally's target at 600-1900).
Rules.FAR_DIST = 1600
-- The charge is not held to the 550 move speed cap (there was a MAX_SPEED = 550 here): his move speed + the bonus
-- is used uncapped. Measured, not in the game data (the datafeed and the hero file name no cap): the charges that
-- reached the target in games 074-078 took 2.8s against an estimate of 4.5, 5.5 against 6.4 and 10.9 against 16.6
-- ([SHy-SB] charge-land took= vs eta=); 074 t=3416 covered about 8800 in 10.9s, ~850/s after the windup.
-- 7.42 hero file (pak01_dir.vpk npc_dota_hero_spirit_breaker.txt): the same values, a +50 charge speed talent
-- (special_bonus_unique_spirit_breaker_increased_charge_speed; whether GetSpecialValueInt("movement_speed")
-- includes it is unverified: the charge line logs bonus=) and ROOT_DISABLES.
-- A teamfight charge that lands later than this is likely too late (fights end; no duration estimate exists).
Rules.MAX_FIGHT_ETA = 7
-- A save charge that lands later than this is skipped as too far (game 099 t=141: eta=25.0 for Zeus, cancelled 5s
-- later as ally-safe; game 100 t=143 eta=25.5 and t=475 eta=28.5, both cancelled on the way): the lane is left and
-- the 13-22s cooldown spent for a gank that is over long before he lands. A judgement value inside the card's 8-10s;
-- the estimate runs long (charge-land took= is shorter than eta=), so 9 is about 6-8s of real travel.
Rules.MAX_SAVE_ETA = 9
-- Charges at a target already in sight ("engage": his own fight, "ally-target": an ally's target 600-1900 away):
-- no distance or travel-time rule, only his HP, the retreat, the side that outnumbers at the landing and the tower.
Rules.NEAR_KINDS = { engage = true, ["ally-target"] = true, peel = true }
-- "peel" (#136 game 102, maintainer at 3:10: "spirit breaker don't charge enemy to save huskar when he's quite
-- healthy"): an ally within reach is ganked next to him (Huskar ~500 away, 0.76 to dead in 4s at t=191-195 to Bramble
-- Maze, Shadow Realm and Sniper; no charge rule covered it: save is for 1600+ only, ally-target needs the ally
-- attacking). The bash interrupts the attacker. The target must be PEEL_MIN_DIST or more away (the charge needs a
-- run-up; closer, he is about in melee range already) and no more than FAR_DIST (beyond it the save rule decides).
Rules.PEEL_MIN_DIST = 600
-- Spirit Breaker himself below this HP ratio does not charge into a fight or a gank.
Rules.SELF_HP_MIN = 0.4
-- No engage charge (his own fight, the target in sight) under this HP ratio while an enemy hero hit him in the last
-- ENGAGE_HIT_WINDOW seconds (#136 game 102, 12:10: `charge why=engage target=lina hit=yes hp=0.64`, he landed at 0.24
-- and died 5s later). Judgement values from the game 102 review, not game data.
Rules.ENGAGE_HIT_HP = 0.65
-- The one "hit" window (#136 game 110 t=119, 251, 872): the charge line's hit= (and the escape test) read 1.5s while
-- the hit-low gate read 2s, so a skip with hit=yes and a cast with hit=no came within one second. Both read this now.
Rules.ENGAGE_HIT_WINDOW = 2
-- After a hit-low skip the verdict holds this long (the hero file keeps the time): the last hit aging out of the
-- window flipped skip to cast within a second (game 110 t=872: engage skip hit=yes hp=0.57, then the charge at hp=0.56
-- with hit=no). A judgement value.
Rules.HIT_LOW_HOLD = 1.0
-- A push or farm charge at a creep is skipped while an enemy hero was seen within CREEP_ENEMY_RADIUS of him in the
-- last CREEP_ENEMY_SEEN seconds (#136 game 102: a kobold charge 10s before the 22:41 death). Judgement values.
Rules.CREEP_ENEMY_RADIUS = 2000
Rules.CREEP_ENEMY_SEEN = 5
Rules.TOWER_RANGE = 700
-- A save needs the ally in real danger (game 072 t=863: a 14.5s charge for an ally at ttd=99 ran him into four
-- heroes under their tier 1): dying within DANGER_MARGIN seconds after he lands, or under DANGER_HP while hit.
Rules.DANGER_MARGIN = 5
Rules.DANGER_HP = 0.5
-- The start margin of a save or peel charge (#136 game 106; judgement values from the game 106 review, not game data).
-- The ally's time to die is read from its HP lost over the last 0.5-1.5s, which lags a burst: game 106 t=799 a peel
-- for Huskar at ttd=3.3 eta=2.9 hitBy=3, t=1611 for Keeper at ttd=1.8 eta=1.6, t=1738 for Huskar at ttd=3.5 eta=2.2
-- hitBy=4 and t=1485 a save for Templar Assassin at ttd=5.4 eta=2.4 hitBy=4. Huskar (twice) and Templar Assassin died
-- 1s or less after the cast, before he landed; Keeper lived, but the charge was cancelled at once and he died at t=1615
-- next to three heroes with it on cooldown. A charge needs ttd >= eta + START_MARGIN, and with BURST_HIT_BY or more heroes on the ally also
-- ttd >= BURST_RATIO x eta (why=thin-margin).
Rules.START_MARGIN = 1.0
Rules.BURST_HIT_BY = 3
Rules.BURST_RATIO = 1.5
-- With BURST_HIT_BY or more heroes on the ally, the attackers' own damage estimate is read too (burstTtd: the ally's HP
-- over the sum of their GetEstimatedDamageToTarget for BURST_WINDOW seconds, per second): under eta + START_MARGIN,
-- why=burst. The two rules above stop t=799 and t=1611 only; t=1738 and t=1485 pass them (ttd 3.5 vs 3.3, 5.4 vs 3.6),
-- so this one is the try for those. Unverified: how close the engine's estimate comes to the real burst (the lines
-- print burst=).
Rules.BURST_WINDOW = 3.0
-- A team fight around the ally (#136 game 107; judgement values from the game 107 review, not game data): FIGHT_MIN or
-- more of our heroes (him included) and FIGHT_MIN or more enemy heroes near the ally. Game 107 t=1510 (5 v 5) and
-- t=1721 (4 v 4): peels for Templar Assassin at ttd=4.4 eta=2.2 burst=3.9 and ttd=3.8 eta=2.2 burst=4.0 (hitBy=3)
-- passed the rules above, and she died 1-2s after the cast. In a fight the HP-loss rate and the attackers' estimate
-- both run behind: the burst then counts every visible enemy hero within FIGHT_BURST_RADIUS of the ally (not only
-- those that hit it already), and both the ttd and that burst read need FIGHT_RATIO x eta (why=fight-margin).
Rules.FIGHT_MIN = 3
Rules.FIGHT_RATIO = 2.0
Rules.FIGHT_BURST_RADIUS = 900
-- A save or peel for an ally already this low on HP needs more spare travel time (#136 game 109 ~4:45: save for
-- Huskar at allyHp=0.15 eta=7.4 ttd=9.0; cancelled ally-dying at since=0.7 with allyTtd=2.3, CD 22s for took=0.8).
-- The HP-loss rate read 9s left while he was at 15%; the charge never arrived. Judgement values: under CRITICAL_HP,
-- ttd must leave CRITICAL_MARGIN after eta (why=won't-arrive), and a burstTtd read (any hitBy) must still clear
-- eta + START_MARGIN (why=burst). DYING_GRACE stays 0.5: the start gate is preferred over cancelling later in the
-- windup (lead, game 109).
Rules.CRITICAL_HP = 0.25
Rules.CRITICAL_MARGIN = 3.0
-- An ally-dying cancel waits this long after the charge started (game 106: all 5 ally-dying cancels came 0.2-0.3s
-- after the cast, read with the windup's slow speed). Judgement value.
Rules.DYING_GRACE = 0.5
-- A running long charge is re-checked (CancelWhy) until he is this close to the target: then he is committed.
Rules.COMMIT_DIST = 600
-- The tower cancel must come before he is inside the tower's range + this margin.
Rules.TOWER_MARGIN = 300
-- The ally counts as safe (save no longer needed) after it has looked safe this long.
Rules.SAFE_FOR = 1.0
-- HP-loss samples: kept for KEEP seconds; the rate is read from a sample MIN_AGE..MAX_AGE seconds old.
Rules.SAMPLE_KEEP = 2.0
Rules.SAMPLE_MIN_AGE = 0.5
Rules.SAMPLE_MAX_AGE = 1.5

-- Seconds from the cast to the arrival over dist. moveSpeed = his move speed now, bonus = movement_speed at his
-- level. The windup is assumed linear (from minPct% of the bonus to all of it over windup seconds): unverified.
-- maxSpeed: an optional cap (the hero file passes none, see the note above Rules.MAX_FIGHT_ETA).
function Rules.ChargeEta(dist, moveSpeed, bonus, windup, minPct, castPoint, maxSpeed)
	windup = windup or 1.5
	minPct = minPct or 25
	castPoint = castPoint or 0.1
	local top = moveSpeed + bonus
	local start = moveSpeed + bonus * minPct / 100
	if maxSpeed ~= nil then
		top = math.min(top, maxSpeed)
		start = math.min(start, maxSpeed)
	end
	if top <= 0 then
		return math.huge
	end
	local windupDist = (start + top) / 2 * windup
	if dist <= windupDist then
		local accel = windup > 0 and (top - start) / windup or 0
		if accel <= 0 then
			return castPoint + dist / math.max(start, 1)
		end
		-- dist = start * t + accel * t^2 / 2
		return castPoint + (-start + math.sqrt(start * start + 2 * accel * dist)) / accel
	end
	return castPoint + windup + (dist - windupDist) / top
end

-- Seconds left to the landing of a running charge (#136 game 106: his move speed read during the windup gave eta-left
-- 9.1 for a 6.4 charge). moveSpeed: his speed before the cast (without the bonus), since: seconds since the charge
-- started. The windup's speed share at `since` is the linear one ChargeEta assumes; the rest of the windup and the full
-- speed after it as in ChargeEta, with no cast point.
function Rules.ChargeEtaLeft(distLeft, moveSpeed, bonus, since, windup, minPct)
	windup = windup or 1.5
	minPct = minPct or 25
	since = math.max(0, since or 0)
	local windupLeft = math.max(0, windup - since)
	local pctNow = 100
	if windup > 0 and since < windup then
		pctNow = minPct + (100 - minPct) * since / windup
	end
	return Rules.ChargeEta(distLeft, moveSpeed, bonus, windupLeft, pctNow, 0)
end

-- Why a save or peel charge is skipped for its start margin, or nil (see START_MARGIN). ttd: the ally's time to die
-- from its HP loss, eta: the charge's, hitBy: enemy heroes hitting the ally, burstTtd: the ally's HP over the
-- attackers' estimated damage per second (nil: not read), teamFight: a team fight around the ally (IsTeamFight; then
-- burstTtd counts every visible enemy hero within FIGHT_BURST_RADIUS of it), allyHpRatio: the ally's HP ratio
-- (CRITICAL_HP / CRITICAL_MARGIN when already critical on a long charge).
function Rules.MarginWhy(ttd, eta, hitBy, burstTtd, teamFight, allyHpRatio)
	if ttd < eta + Rules.START_MARGIN then
		return "thin-margin"
	end
	-- #136 game 109: ally already critical on a long eta — the rate lags; do not burn the charge for a cancel
	local critical = (allyHpRatio or 1) < Rules.CRITICAL_HP
	if critical and ttd ~= math.huge and ttd < eta + Rules.CRITICAL_MARGIN then
		return "won't-arrive"
	end
	-- #136 game 107: in a team fight both reads of the ally's time to die must leave FIGHT_RATIO x eta
	if teamFight and ttd ~= math.huge then
		if ttd < Rules.FIGHT_RATIO * eta or burstTtd ~= nil and burstTtd < Rules.FIGHT_RATIO * eta then
			return "fight-margin"
		end
	end
	if (hitBy or 0) >= Rules.BURST_HIT_BY then
		if ttd < Rules.BURST_RATIO * eta then
			return "thin-margin"
		end
		if burstTtd ~= nil and burstTtd < eta + Rules.START_MARGIN then
			return "burst"
		end
	elseif critical and burstTtd ~= nil and burstTtd < eta + Rules.START_MARGIN then
		-- critical ally: the burst read counts at any hitBy (game 109: hitBy=2 burst=1.8 vs eta=7.4)
		return "burst"
	end
	return nil
end

-- The ally's time to die from the attackers' estimated damage over BURST_WINDOW seconds (damage: their sum), or nil
-- when there is none.
function Rules.BurstTtd(allyHp, damage)
	if damage == nil or damage <= 0 or allyHp == nil then
		return nil
	end
	return allyHp / (damage / Rules.BURST_WINDOW)
end

-- A team fight around the ganked ally: ours (our heroes there, him included) and enemies (enemy heroes there) both
-- FIGHT_MIN or more.
function Rules.IsTeamFight(ours, enemies)
	return (ours or 0) >= Rules.FIGHT_MIN and (enemies or 0) >= Rules.FIGHT_MIN
end

-- HP history of one hero: an array of { t = seconds, hp = health }, oldest first.
function Rules.PushSample(samples, now, hp)
	samples[#samples + 1] = { t = now, hp = hp }
	while #samples > 1 and now - samples[1].t > Rules.SAMPLE_KEEP do
		table.remove(samples, 1)
	end
end

-- HP lost per second, from the oldest sample that is SAMPLE_MIN_AGE..SAMPLE_MAX_AGE old to hpNow (0 when healing).
-- nil when no sample is old enough (the hero was not sampled long enough: the caller must not guess).
function Rules.LossRate(samples, now, hpNow)
	for _, sample in ipairs(samples) do
		local age = now - sample.t
		if age <= Rules.SAMPLE_MAX_AGE and age >= Rules.SAMPLE_MIN_AGE then
			return math.max(0, (sample.hp - hpNow) / age)
		end
	end
	return nil
end

-- Seconds until an ally at hp dies at rate HP/s (math.huge when it is not losing HP).
function Rules.TimeToDie(hp, rate)
	if rate == nil or rate <= 0 then
		return math.huge
	end
	return hp / rate
end

-- Why Spirit Breaker does not charge, or nil to charge. s:
--   kind        "save" (an ally ganked in another lane), "fight" (a teamfight far away), or a NEAR_KINDS charge
--               ("engage", "ally-target": the target in sight, no near / travel-time rule; "peel": an ally ganked
--               next to him, the save's gank and danger tests without the travel time, PEEL_MIN_DIST..FAR_DIST)
--   selfHp      his HP ratio; retreating: his mode is retreat
--   hitRecent   (engage) an enemy hero hit him in the last ENGAGE_HIT_WINDOW seconds: under ENGAGE_HIT_HP, no engage
--               (save, peel: not read; under ENGAGE_HIT_HP into a landing his side does not outnumber, hit-low
--               with or without a hit, game 110; see below)
--   hit         an enemy hero hit him in the last ~1.5s; away: the charge heads away from those attackers (IsAway)
--               Being hit does not block a long charge (maintainer, #208: the charge's speed carries him out too);
--               under 40% HP or retreating it goes only when it doubles as his escape (hit and away).
--   dist, eta   to the charge target (ChargeEta)
--   allies      our heroes at the landing spot without him (the ganked ally counts); enemies: enemy heroes there
--               (seen or last seen). LandingWhy(allies+1, enemies) matches CancelWhy's ours / enemies. Save/peel also
--               take the worse of the target spot and the ally spot (WorseLanding; #136 game 109).
--   hitBy       (save, peel) enemy heroes that hit the ally recently
--   allyHp, lossRate   (save, peel) the ally's health and HP lost per second (LossRate; nil = no sample yet)
--   allyHpRatio (save, peel) the ally's HP ratio; under CRITICAL_HP, MarginWhy asks CRITICAL_MARGIN after eta
--               (why=won't-arrive) and applies the burst read at any hitBy
--   burstTtd    (save, peel) the ally's HP over its attackers' estimated damage per second (BurstTtd; nil: not read),
--               read by MarginWhy with BURST_HIT_BY or more on the ally, a critical ally, or in a team fight
--   teamFight   (save, peel) a team fight around the ally (IsTeamFight): burstTtd then counts every visible enemy
--               hero within FIGHT_BURST_RADIUS of the ally, and MarginWhy asks FIGHT_RATIO x eta (why=fight-margin)
--   tower       the target stands in a standing enemy tower's range
function Rules.ChargeSkipWhy(s)
	-- first: not a gank at all (the caller doesn't log this one: lane harass on any ally would flood the log)
	if s.kind == "save" or s.kind == "peel" then
		-- ganked: 2+ heroes on it, or 1+ hitting it while their side outnumbers ours there (without him: the peel
		-- uses the save's test as asked on #136; lane harass in a 2 v 2 passes it, the danger test below stops that)
		local ganked = s.hitBy >= 2 or s.hitBy >= 1 and s.enemies > s.allies
		if not ganked then
			return "no-gank"
		end
	end
	local escape = s.hit and s.away
	if s.selfHp < Rules.SELF_HP_MIN and not escape then
		return "low-hp"
	end
	if s.retreating and not escape then
		return "retreat"
	end
	-- engage only: hurt and being hit, his own fight is not worth the charge (hitRecent: hit in the last
	-- ENGAGE_HIT_WINDOW seconds; the 1.5s `hit` drives the escape test above)
	if s.kind == "engage" and s.hitRecent and s.selfHp < Rules.ENGAGE_HIT_HP then
		return "hit-low"
	end
	-- #136 game 107 t=375: `charge why=peel ally=huskar ... ours=2 enemies=2 hit=yes hp=0.45`, rooted by Bramble Maze
	-- where he landed and dead at t=381. A save or peel under ENGAGE_HIT_HP into a landing his side does not outnumber
	-- (him + the allies there <= the enemies) is skipped too; a charge away from his attackers (escape) still goes
	-- (#208). #136 game 110 2:48: `charge why=peel ally=huskar ... ours=2 enemies=2 hit=no hp=0.44`, rooted by Bramble
	-- Maze on landing and dead at t=172: not hit in the last 2s, so the old "while hit" test let it go. No hit needed
	-- any more: hurt and not outnumbering is enough.
	if
		(s.kind == "save" or s.kind == "peel")
		and not escape
		and s.selfHp < Rules.ENGAGE_HIT_HP
		and (s.allies or 0) + 1 <= (s.enemies or 0)
	then
		return "hit-low"
	end
	local near = Rules.NEAR_KINDS[s.kind] == true
	if not near and s.dist <= Rules.FAR_DIST then
		return "near"
	end
	if s.kind == "peel" then
		if s.dist < Rules.PEEL_MIN_DIST then
			return "too-close"
		end
		if s.dist > Rules.FAR_DIST then
			return "far"
		end
		if s.lossRate == nil then
			return "no-sample"
		end
		-- danger: dying within DANGER_MARGIN seconds, or under DANGER_HP while losing HP (the save's values; no
		-- travel-time term: he lands in about 1-2.5s). No HP lost over the last 0.5-1.5s: no danger at any HP.
		local ttd = Rules.TimeToDie(s.allyHp, s.lossRate)
		-- #136 game 105 8:33: `charge why=peel ally=huskar eta=2.8 ttd=1.6`; Huskar died at 8:37 and he landed alone
		-- next to Dark Willow and Sniper (dead at 8:44). The save's too-late test: the ally dies before he lands.
		if ttd <= s.eta then
			return "too-late"
		end
		-- #136 game 106: the start margin (START_MARGIN; the rate lags a burst)
		-- #136 game 109: critical ally + long eta (CRITICAL_HP / CRITICAL_MARGIN; why=won't-arrive|burst)
		local marginWhy = Rules.MarginWhy(ttd, s.eta, s.hitBy, s.burstTtd, s.teamFight, s.allyHpRatio)
		if marginWhy ~= nil then
			return marginWhy
		end
		if ttd == math.huge then
			return "no-danger"
		end
		if ttd > Rules.DANGER_MARGIN and (s.allyHpRatio or 1) >= Rules.DANGER_HP then
			return "no-danger"
		end
	end
	if s.kind == "save" then
		if s.lossRate == nil then
			return "no-sample"
		end
		local ttd = Rules.TimeToDie(s.allyHp, s.lossRate)
		if ttd <= s.eta then
			return "too-late"
		end
		-- #136 game 106: the start margin (START_MARGIN; the rate lags a burst)
		-- #136 game 109: critical ally + long eta (CRITICAL_HP / CRITICAL_MARGIN; why=won't-arrive|burst)
		local marginWhy = Rules.MarginWhy(ttd, s.eta, s.hitBy, s.burstTtd, s.teamFight, s.allyHpRatio)
		if marginWhy ~= nil then
			return marginWhy
		end
		-- no HP lost over the last 0.5-1.5s (the charge line's ttd=99): no danger at any HP (game 099 t=141: Zeus
		-- at 34% HP, ttd=99, a 25s charge cancelled as ally-safe 5s later)
		if ttd == math.huge then
			return "no-danger"
		end
		if ttd > s.eta + Rules.DANGER_MARGIN and (s.allyHpRatio or 1) >= Rules.DANGER_HP then
			return "no-danger"
		end
		if s.eta > Rules.MAX_SAVE_ETA then
			return "too-far"
		end
	elseif s.kind == "fight" and s.eta > Rules.MAX_FIGHT_ETA then
		return "too-far"
	end
	-- after he lands: him + the allies there not outnumbered / not under a tower unless already winning
	-- (Rules.LandingWhy: the same test as CancelWhy, so a charge never starts in a state its first re-check would
	-- cancel; maintainer, #208 game 072: "ours < enemies" cancels)
	return Rules.LandingWhy((s.allies or 0) + 1, s.enemies, s.tower)
end

-- Shared landing gate for start (ChargeSkipWhy) and cancel (CancelWhy): ours includes him. Same formula so the two
-- never disagree when given the same counts (#136 game 109 t=1580/1849: start passed, cancel outnumbered at since=0).
-- Returns "outnumbered", "tower", or nil.
function Rules.LandingWhy(ours, enemies, tower)
	ours, enemies = ours or 0, enemies or 0
	if ours < enemies then
		return "outnumbered"
	end
	-- a tower in range of the landing spot: only when our side already wins there without him
	if tower and ours - 1 <= enemies then
		return "tower"
	end
	return nil
end

-- The start gate of a save or peel charge (#136 game 110): his side must outnumber the enemies at the landing by
-- SAVE_START_MARGIN (ours >= enemies + 1), on top of LandingWhy. Game 110 t=1043 (3 v 3) and t=2149 (2 v 2): peels
-- cancelled why=outnumbered 0.0-0.6s after the cast, because Charge of Darkness shares the target's vision and one
-- more enemy hero came into sight there; t=168 a 2 v 2 peel ended in his death 4s after landing. The cancel keeps
-- ours < enemies (CancelWhy): the margin is the gap between starting and cancelling, so one hero revealed by the
-- charge's vision no longer cancels it at once. Called by the hero file after ChargeSkipWhy and again at cast time.
-- Returns LandingWhy's "outnumbered" / "tower", "even" (save / peel without the margin), or nil. Other kinds: LandingWhy.
Rules.SAVE_START_MARGIN = 1
function Rules.StartLandingWhy(kind, ours, enemies, tower)
	ours, enemies = ours or 0, enemies or 0
	local why = Rules.LandingWhy(ours, enemies, tower)
	if why ~= nil then
		return why
	end
	if (kind == "save" or kind == "peel") and ours < enemies + Rules.SAVE_START_MARGIN then
		return "even"
	end
	return nil
end

-- A fresh Bramble Maze at the landing (#136 game 110 2:48: Dark Willow cast it at t=167 around Sniper, the peel
-- charge onto Sniper went at t=168 and he was rooted where he landed at t=170, castDist=137; dead at t=172).
-- Datafeed 7.42 (npc_dota_hero_dark_willow.txt, as in bots/lib/systems/bramble_probe.lua): placement_range 500,
-- latch_range 90, placement_duration 12. The cast spot comes from the enemy cast callback (reported in time in games
-- 101, 102 and 110). mazes: array of { at, x, y }. True when one cast MAZE_FRESH seconds ago or less lies within
-- MAZE_RADIUS of (x, y).
Rules.MAZE_RADIUS = 590
Rules.MAZE_FRESH = 12
function Rules.InFreshMaze(mazes, now, x, y)
	for _, maze in ipairs(mazes or {}) do
		if now - maze.at <= Rules.MAZE_FRESH then
			local dx, dy = maze.x - x, maze.y - y
			if dx * dx + dy * dy <= Rules.MAZE_RADIUS * Rules.MAZE_RADIUS then
				return true
			end
		end
	end
	return false
end

-- The worse of two landing pictures (ours includes him): lower ours - enemies. A save/peel reads the target spot and
-- the ganked ally's spot (#136 game 109: Charge of Darkness shares the target's vision, so the first cancel often
-- saw more enemies than the start counted around a lone visible target; the ally was already in that fight).
function Rules.WorseLanding(oursA, enemiesA, oursB, enemiesB)
	oursA, enemiesA = oursA or 0, enemiesA or 0
	if oursB == nil then
		return oursA, enemiesA
	end
	oursB, enemiesB = oursB or 0, enemiesB or 0
	if oursA - enemiesA <= oursB - enemiesB then
		return oursA, enemiesA
	end
	return oursB, enemiesB
end

-- Why a push or farm charge at a creep is skipped, or nil to charge. seenDist: the nearest enemy hero seen within
-- the last CREEP_ENEMY_SEEN seconds, from him (nil: none). Other kinds (escape, laning, Roshan) are never skipped here.
function Rules.CreepChargeSkipWhy(kind, seenDist)
	if kind ~= "push" and kind ~= "farm" then
		return nil
	end
	if seenDist ~= nil and seenDist <= Rules.CREEP_ENEMY_RADIUS then
		return "enemy-near"
	end
	return nil
end

-- The escape charge (#136 game 103): he charged a creep 5804 away in any direction that was nearer home (t=947,
-- rooted on the way and dead at 958) and one 8301 away at 0.06 HP (t=1594, dead the same second). The charge targets
-- enemy units only (datafeed hero 71: target_team 2), so an allied unit cannot be the target: the target is an enemy
-- creep whose direction from him is within ESCAPE_MAX_ANGLE of the direction home. Judgement values.
Rules.ESCAPE_MAX_ANGLE = 60
-- The shortest run an escape charge takes (the windup's slow start is in ChargeEta): he is out of a chaser's attack
-- and most cast ranges once this far. The skip compares his time to die (his own HP loss) with the charge's arrival
-- at the creep (the plan of the game 103 review; game 103 t=947: about 10s for 5804 against 4-6s to die), and never
-- with less than this run. A judgement value.
Rules.ESCAPE_CLEAR_DIST = 1200
-- #136 game 110: four deaths right after `charge-skip kind=escape why=no-target cands=0` (8:52, 25:50, 32:37) or
-- why=too-slow (21:57). Candidates had to be over 1600 away and 1000 nearer the escape spot than he is: at the 60
-- degree edge a creep 1200 away is only ~550 nearer a spot 10000 away. Now ESCAPE_MIN_DIST (the clear run) and
-- ESCAPE_MIN_GAIN nearer; the angle rule still keeps them toward home. The escape is also asked earlier: retreating
-- under ESCAPE_HP with an enemy hero within ESCAPE_ENEMY_RANGE (was 0.5 and 500). Judgement values.
Rules.ESCAPE_MIN_DIST = 1200
Rules.ESCAPE_MIN_GAIN = 500
Rules.ESCAPE_HP = 0.6
Rules.ESCAPE_ENEMY_RANGE = 800
-- Why a unit dist away from him, escDist from the escape spot (his own: myEscDist) is no escape candidate: "close"
-- (under ESCAPE_MIN_DIST), "back" (not ESCAPE_MIN_GAIN nearer the escape spot), or nil (a candidate).
function Rules.EscapeCandidateWhy(dist, escDist, myEscDist)
	if dist < Rules.ESCAPE_MIN_DIST then
		return "close"
	end
	if escDist > myEscDist - Rules.ESCAPE_MIN_GAIN then
		return "back"
	end
	return nil
end
-- Degrees between the direction from me to p and the direction from me to home (tables with x, y); 180 when either
-- direction has no length.
function Rules.AngleFrom(me, home, p)
	local ax, ay = home.x - me.x, home.y - me.y
	local bx, by = p.x - me.x, p.y - me.y
	local la, lb = math.sqrt(ax * ax + ay * ay), math.sqrt(bx * bx + by * by)
	if la < 1 or lb < 1 then
		return 180
	end
	local cosine = (ax * bx + ay * by) / (la * lb)
	return math.deg(math.acos(math.max(-1, math.min(1, cosine))))
end
-- The escape charge's target among candidates ({ angle = AngleFrom, eta = seconds to reach it }): the quickest one
-- within ESCAPE_MAX_ANGLE. clear: seconds until the charge has carried him ESCAPE_CLEAR_DIST (ChargeEta); ttd: his
-- time to die (math.huge or nil: not losing HP). Returns the index, or nil and why: "no-target" (no candidate),
-- "off-path" (none toward home), "too-slow" (he dies before the charge reaches the pick, or before clear).
function Rules.EscapePick(candidates, clear, ttd)
	local best, bestEta = nil, math.huge
	for i, c in ipairs(candidates or {}) do
		if c.angle <= Rules.ESCAPE_MAX_ANGLE and c.eta < bestEta then
			best, bestEta = i, c.eta
		end
	end
	if best == nil then
		return nil, (#(candidates or {}) == 0) and "no-target" or "off-path"
	end
	if ttd ~= nil and ttd < math.max(bestEta, clear or 0) then
		return nil, "too-slow"
	end
	return best
end

-- Why a running long charge should be cancelled now, or nil to keep charging. c:
--   kind        "save" or "fight"; distLeft: him to the target
--   allyDead    (save) the ally died; allySafeFor: seconds the ally has looked safe (no enemy hero near it, or not
--               hit and not losing HP above DANGER_HP, or back home)
--   ours        our heroes within reach of the target when he lands, him included; enemies: enemy heroes seen or
--               last seen there
--   tower       the target stands in a standing enemy tower's range; towerDist: him to that tower
--   allyDying   (save, peel) the ganked ally is counted in ours but will not be alive when he lands (its time to die
--               is not longer than the time left to the landing): without it, ours - 1 < enemies cancels as
--               "ally-dying". #136 game 105 25:16: a save for Zeus (ttd=8.4, eta=4.3, 2 v 2 at the start) landed at
--               25:20 next to Lina and Earth Spirit while Zeus, at 0.18 HP by 25:18, had fled; dead at 25:27.
--   sinceStart  seconds since the charge started (nil: not known): no ally-dying cancel under DYING_GRACE
function Rules.CancelWhy(c)
	local towerEdge = Rules.TOWER_RANGE + Rules.TOWER_MARGIN
	if c.tower and c.towerDist ~= nil and c.towerDist <= towerEdge then
		-- already inside the tower's range + margin: cancelling now leaves him under the tower anyway
		return nil
	end
	if c.distLeft < Rules.COMMIT_DIST then
		return nil
	end
	if c.kind == "save" then
		if c.allyDead then
			return "ally-dead"
		end
		if (c.allySafeFor or 0) >= Rules.SAFE_FOR then
			return "ally-safe"
		end
	end
	if
		(c.kind == "save" or c.kind == "peel")
		and c.allyDying
		and c.ours - 1 < c.enemies
		and (c.sinceStart == nil or c.sinceStart >= Rules.DYING_GRACE)
	then
		return "ally-dying"
	end
	-- outnumbered / tower: same LandingWhy as ChargeSkipWhy (same ours/enemies inputs when the hero file counts the
	-- same way at cast and on the re-check)
	return Rules.LandingWhy(c.ours, c.enemies, c.tower)
end

-- Does a ganked ally still need the save? Safe when no enemy hero is near it, it is back home, or nobody hit it
-- lately, it is not losing HP and it is at DANGER_HP or more. lossRate nil (no sample): not safe on that count.
function Rules.AllySafe(enemiesNear, atHome, hitRecently, lossRate, hpRatio)
	if enemiesNear == 0 or atHome then
		return true
	end
	return not hitRecently and lossRate ~= nil and lossRate <= 0 and hpRatio >= Rules.DANGER_HP
end

-- Clearance between an attacker and the charge's path: bash_radius 275 (datafeed) plus room for his hit box.
Rules.PATH_CLEAR = 400

local function segmentDist(ax, ay, bx, by, px, py)
	local dx, dy = bx - ax, by - ay
	local len2 = dx * dx + dy * dy
	local u = 0
	if len2 > 0 then
		u = math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy) / len2))
	end
	local cx, cy = ax + u * dx - px, ay + u * dy - py
	return math.sqrt(cx * cx + cy * cy)
end

-- The distance from p to the charge's path, the straight line from me to target (tables with x, y).
function Rules.DistToPath(me, target, p)
	return segmentDist(me.x, me.y, target.x, target.y, p.x, p.y)
end

-- Shadow Walk on the way in (#136 game 102, maintainer: "bulldoze and silver edge/lothar do not cancel charge"; the
-- datafeed says nothing about the items and the charge either way). Shadow Blade / Silver Edge go out during a charge
-- at a hero when more than CHARGE_ITEM_MIN_LEFT seconds are left (an earlier cast keeps him untargetable on the way;
-- the fade time and the hit at the end come after) and an enemy hero other than the target stands within
-- CHARGE_ITEM_RADIUS of the path or of the target (no enemy near: a save across the map needs no invisibility).
-- Both are judgement values from the coordinator's request, not game data.
Rules.CHARGE_ITEM_MIN_LEFT = 2
Rules.CHARGE_ITEM_RADIUS = 1200
-- nil to cast, else why not: "short" (little time left), "alone" (no other enemy hero near the path or the target).
function Rules.ChargeItemWhyNot(left, enemiesNearPath)
	if left == nil or left <= Rules.CHARGE_ITEM_MIN_LEFT then
		return "short"
	end
	if (enemiesNearPath or 0) < 1 then
		return "alone"
	end
	return nil
end

-- Does a charge from me to target (tables with x, y) head away from the attackers (array of {x, y})? Away when, for
-- every attacker, the target is farther from it than I am and the straight path never passes within PATH_CLEAR of
-- it (he runs through units, so crossing them means charging into them). No attackers: not an escape (false).
function Rules.IsAway(me, target, attackers)
	if #attackers == 0 then
		return false
	end
	for _, a in ipairs(attackers) do
		local mine = math.sqrt((me.x - a.x) ^ 2 + (me.y - a.y) ^ 2)
		local theirs = math.sqrt((target.x - a.x) ^ 2 + (target.y - a.y) ^ 2)
		if theirs <= mine then
			return false
		end
		-- an attacker already closer than PATH_CLEAR: the path must not get any closer to it than he is now
		if segmentDist(me.x, me.y, target.x, target.y, a.x, a.y) < math.min(Rules.PATH_CLEAR, mine) - 1 then
			return false
		end
	end
	return true
end

-- The peel target among the enemy heroes near a ganked ally. Each candidate: dist (him to it), hits (it attacks /
-- recently damaged the ally), damage (its estimated damage to the ally over a few seconds), distToAlly. Only
-- candidates PEEL_MIN_DIST..FAR_DIST from him count: the attacker hurting the ally most, else (none hits it) the
-- nearest one to the ally. Returns the index, or nil and why: "too-close" (only candidates under PEEL_MIN_DIST),
-- "far" (only beyond FAR_DIST), "no-target" (none).
function Rules.PeelPick(candidates)
	local best, bestHits, bestDamage, bestDist = nil, false, -1, math.huge
	local tooClose, far = false, false
	for i, c in ipairs(candidates) do
		if c.dist < Rules.PEEL_MIN_DIST then
			tooClose = true
		elseif c.dist > Rules.FAR_DIST then
			far = true
		else
			local hits = c.hits == true
			local damage = c.damage or 0
			local better
			if hits ~= bestHits then
				better = hits
			elseif hits then
				better = damage > bestDamage or damage == bestDamage and c.distToAlly < bestDist
			else
				better = c.distToAlly < bestDist
			end
			if best == nil or better then
				best, bestHits, bestDamage, bestDist = i, hits, damage, c.distToAlly
			end
		end
	end
	if best ~= nil then
		return best
	end
	return nil, tooClose and "too-close" or far and "far" or "no-target"
end

-- Which enemy hero to charge (higher is better). t:
--   hp          HP ratio; core: a core (pos 1-3)
--   hitsAlly    (save) it attacks / recently damaged the ganked ally
--   distToSpot  to the ally (save) or the fight centre (fight)
function Rules.TargetScore(t)
	local score = (1 - t.hp) * 100 - (t.distToSpot or 0) / 20
	if t.core then
		score = score + 30
	end
	if t.hitsAlly then
		score = score + 1000
	end
	return score
end

return Rules
