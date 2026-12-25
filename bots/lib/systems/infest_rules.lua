-- Life Stealer inside an allied hero (#14): when he comes out, and the orders tried for it. Pure, no API calls; the
-- reads and the orders are in infest_exit.lua.
--
-- While he is inside an allied hero the engine calls none of his functions but ItemPurchaseThink ([SHy-PERFSUM] of game
-- 249, t=1112: 9000 calls in 300 s, all of them ItemPurchaseThink), so his skill code never got to use Consume. All
-- four stays in the logs ended only when the host died: 2.2 min (game 219), 6.4, 8.6 and 13.5 min (game 249).
-- A creep host is his own unit: X.MinionThink in hero_life_stealer.lua moves it and ends the stay.
local Rules = {}

-- Allied heroes as hosts. false: creeps only (what is left if no order of TRIES gets him out).
Rules.ALLY_HOSTS = true

-- He is inside when his skill think has been silent for SILENT seconds after an Infest that landed (its cooldown runs).
-- An order that never landed is forgotten after LAND_SECONDS.
Rules.SILENT = 1.0
Rules.LAND_SECONDS = 5.0

-- Distances from the host. CLOSE: Consume's damage radius (radius 600, damage 150/275/400 in the 7.42 game file).
Rules.CLOSE = 600
Rules.NEAR = 1200

-- When to come out (choices, not game data). Infest heals 2/3/4% of his max HP per second (self_regen), but inside he
-- neither farms nor fights.
Rules.MIN_STAY = 1.0
Rules.QUIET_SECONDS = 2.5
Rules.QUIET_HP = 0.5
Rules.LONG_QUIET = 8.0
Rules.HEALED_HP = 0.9
Rules.FIGHT_HP = 0.6
Rules.MAX_STAY = 15.0
Rules.MAX_STAY_HP = 0.35
Rules.HARD_MAX = 30.0

-- The orders tried in one stay, TRY_GAP seconds apart. Which of them the engine takes while his think does not run is
-- not known; the [SHy-LIFESTEALER] infest-exit and infest-out lines answer it. "host": the host's own think gives the
-- order on his handle. After the last one the stay counts as stuck: no allied hero is a host any more that game, and
-- one plain order goes out every RETRY_GAP seconds.
Rules.TRIES = { "action", "action", "push", "queue", "host", "host" }
Rules.TRY_GAP = 0.7
Rules.RETRY_GAP = 10.0

-- s: now, skillsAt (his last skill think), landed (Infest is on cooldown).
function Rules.Inside(s)
	return s.landed == true and s.now - s.skillsAt >= Rules.SILENT
end

-- His HP share when it does not read inside a host: what he had at the order plus the regen since.
function Rules.HpNow(hpAtOrder, regenPct, secs)
	return math.min(1, (hpAtOrder or 0) + (regenPct or 0) / 100 * math.max(0, secs or 0))
end

-- Why he should come out now, or nil. s: secs (inside), hp (share), near and close (real enemy heroes within NEAR and
-- CLOSE of the host), allies (allied heroes within NEAR of the host, the host counted, he is not).
function Rules.ExitWhy(s)
	if s.secs < Rules.MIN_STAY then
		return nil
	end
	if s.secs >= Rules.HARD_MAX then
		return "hard-max"
	end
	if s.near == 0 then
		if s.secs >= Rules.QUIET_SECONDS and s.hp >= Rules.QUIET_HP then
			return "quiet"
		end
		return s.secs >= Rules.LONG_QUIET and "long-quiet" or nil
	end
	-- With enemies near he comes out only when his side is not outnumbered.
	if 1 + s.allies < s.near then
		return nil
	end
	if s.hp >= Rules.HEALED_HP then
		return "healed"
	end
	if s.close >= 1 and s.hp >= Rules.FIGHT_HP then
		return "fight"
	end
	return s.secs >= Rules.MAX_STAY and s.hp >= Rules.MAX_STAY_HP and "max-stay" or nil
end

-- What ended a stay. s: hostAlive, now, tryAt and try (the last order, nil: none).
function Rules.OutBy(s)
	if not s.hostAlive then
		return "host-died"
	end
	if s.try ~= nil and s.now - s.tryAt <= Rules.TRY_GAP + 0.5 then
		return s.try
	end
	return "itself"
end

return Rules
