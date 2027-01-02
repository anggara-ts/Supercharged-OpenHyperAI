-- Pure rules for Invoker's escape: Ghost Walk out of a lost fight and three Wex orbs while running (PR #593). No API
-- calls: bots/heroes/hero_invoker.lua passes plain values, so tests/test_invoker_escape_rules.lua can check them.
--
-- Live game on test/next 1207f6c (maintainer: "50:30 invoker did not use ghost walk or max wex to run away"),
-- t=3017-3031: Invoker left a lost duel with Terrorblade four times (`duel-leave why=loses`), HP 0.68 -> 0.39 -> 0.16,
-- and cast no Ghost Walk. The old Ghost Walk rule also needed him not to be in an attack swing (Fu.IsAttacking), which a
-- bot that just turned from a hit can fail. His orbs went to Exort (Exort level 8 over Wex 7, HP over 0.6), and the
-- Wex orders for a hurt retreat were queued (ActionQueue), where a new move order of the retreat may replace them
-- (unverified: act=wex-on / wex-lost on the escape line shows whether the pushed orbs land).
local Rules = {}

-- An enemy hero within this of Invoker that hit him in the last HIT_SECS makes the escape.
Rules.HIT_RADIUS = 1200
Rules.HIT_SECS = 2
-- Hurt without a retreat: HP at or under this share, outnumbered (enemies >= allies near).
Rules.HURT_HP = 0.4
-- A chaser this close: Ghost Walk is skipped when it leaves Invoker slower than the chaser.
Rules.CLOSE_CHASER = 300
-- The Wex orbs are set again at most this often (seconds).
Rules.ORB_EVERY = 0.8

-- Ghost Walk's own speed change against the slow it puts on a chaser within its 450 radius. Game file
-- npc_dota_hero_invoker.txt (2026-12-11), invoker_ghost_walk: self_slow "-20 -15 -10 -5 0 5 10 15 20" (levelkey
-- wexlevel), enemy_slow "-20 -25 ... -60" (levelkey quaslevel), area_of_effect 450; the datafeed (hero 74) agrees.
-- Slower: his own change is negative and below the chaser's. With both orbs trained that never happens (Wex 1 and
-- Quas 1 tie at -20), so the skip only guards a value that is off. The bot API's GetSpecialValueFloat does not follow
-- the levelkey (live game on test/next 089efa0: enemySlow=-20 at quas=2 and quas=3), so the hero file passes the
-- generated table's values at his orb levels (GameValues, tools/game-values.js MANIFEST.ability.keys).
function Rules.GhostWalkLeavesSlower(selfSlow, enemySlow)
	if type(selfSlow) ~= "number" or type(enemySlow) ~= "number" then
		return false
	end
	return selfSlow < 0 and selfSlow < enemySlow
end

-- Ghost Walk in the laning stage (#592 round 3; maintainer, live game on test/next 089efa0: "6:20 invoker ghost walk
-- then appear"). t=371 there: `escape act=ghost-walk why=running hp=0.69 chaser=weaver dist=695 wex=1`; the old
-- laning guard (HP under 0.7) let 0.69 through, Weaver (attack range 425) was out of reach and outside the 450 aura, and
-- at Wex 1 Ghost Walk slows Invoker himself by 20%; a second later he was at 0.80 HP and last-hitting at t=386. It cost
-- 175 mana, an Invoke and a 40 s cooldown for nothing. In the laning stage all of these must hold:
--   1. HP at or under LANE_HURT_HP, or LANE_GANK_HEROES enemy heroes within LANE_GANK_RADIUS;
--   2. a hero hit him in the last HIT_SECS from within its reach, max(LANE_MIN_REACH, its attack range + LANE_REACH_PAD);
--   3. while Ghost Walk slows him (self_slow < 0: Wex 1-4, game file), that hitter is inside the slow aura
--      (area_of_effect 450, npc_dota_hero_invoker.txt 2026-12-11), or two or more heroes hit him.
Rules.LANE_HURT_HP = 0.4
Rules.LANE_GANK_HEROES = 2
Rules.LANE_GANK_RADIUS = 900
Rules.LANE_MIN_REACH = 450
Rules.LANE_REACH_PAD = 150

-- s = {
--   hp, enemiesNear   -- HP share; enemy heroes within LANE_GANK_RADIUS
--   hitters           -- { { dist = , range = }, ... }: enemy heroes that hit him in the last HIT_SECS (range: their
--                        attack range)
--   selfSlow, aura    -- Ghost Walk's self_slow at his Wex level and its area_of_effect (the generated table)
-- }
-- Returns go, why (lane-hurt | lane-gank | lane-safe), over: the closest hitter's distance minus its reach (<= 0: in
-- reach; nil: nobody hit him).
function Rules.LaneGhostWalk(s)
	local hurt = s.hp ~= nil and s.hp <= Rules.LANE_HURT_HP
	local gank = (s.enemiesNear or 0) >= Rules.LANE_GANK_HEROES
	local over, inReach, inAura = nil, 0, false
	for _, hitter in ipairs(s.hitters or {}) do
		local reach = math.max(Rules.LANE_MIN_REACH, (hitter.range or 0) + Rules.LANE_REACH_PAD)
		local gap = (hitter.dist or math.huge) - reach
		if over == nil or gap < over then
			over = gap
		end
		if gap <= 0 then
			inReach = inReach + 1
			if s.aura ~= nil and (hitter.dist or math.huge) <= s.aura then
				inAura = true
			end
		end
	end
	if not hurt and not gank then
		return false, "lane-safe", over
	end
	if inReach == 0 then
		return false, "lane-safe", over
	end
	if type(s.selfSlow) == "number" and s.selfSlow < 0 and not inAura and inReach < 2 then
		return false, "lane-safe", over
	end
	return true, gank and "lane-gank" or "lane-hurt", over
end

-- s = {
--   running    -- a retreat over moderate desire (Fu.IsRetreating) or a fresh duel leave
--   hp         -- HP share
--   outnumbered-- enemy heroes near >= allied heroes near (the bot counted)
--   hitDist    -- distance to the nearest enemy hero that hit him in the last HIT_SECS (nil: none)
--   laning     -- laning stage: Rules.LaneGhostWalk(s.lane) decides instead of the HP guard it replaced
--   lane       -- LaneGhostWalk's facts
--   selfSlow, enemySlow -- Ghost Walk's values at his orb levels (see GhostWalkLeavesSlower)
-- }
-- Returns go, why, over (LaneGhostWalk's, in the laning stage). An attack swing does not stop it (the old rule's
-- `not isAttacking`).
function Rules.EscapeGhostWalk(s)
	local hurt = s.hp ~= nil and s.hp <= Rules.HURT_HP and s.outnumbered == true
	if not s.running and not hurt then
		return false, "not-running"
	end
	if s.hitDist == nil or s.hitDist > Rules.HIT_RADIUS then
		return false, "no-hit"
	end
	local why, over = s.running and "running" or "hurt", nil
	if s.laning then
		local go, laneWhy, laneOver = Rules.LaneGhostWalk(s.lane or {})
		if not go then
			return false, laneWhy, laneOver
		end
		why, over = laneWhy, laneOver
	end
	if s.hitDist <= Rules.CLOSE_CHASER and Rules.GhostWalkLeavesSlower(s.selfSlow, s.enemySlow) then
		return false, "self-slow", over
	end
	return true, why, over
end

-- The orb chooser's first branch while running: s = {
--   running    -- the retreat mode at any desire, Fu.IsRetreating, or a fresh duel leave
--   threat     -- an enemy hero within HIT_RADIUS, or a hit by a hero in the last 3 s
--   wexTrained
--   busy       -- casting, channelling, or an ability order already queued (an Invoke in progress needs its orbs)
--   nonWex     -- a Quas or Exort orb is up (all three Wex: nothing to do)
-- }
-- Returns own (the escape owns the orbs: the usual Quas / Exort choice waits), go (push three Wex now), why.
function Rules.EscapeWexOrbs(s)
	if not s.running then
		return false, false, "not-running"
	end
	if not s.wexTrained then
		return false, false, "no-wex"
	end
	if not s.threat then
		return false, false, "no-threat"
	end
	if s.busy then
		return true, false, "busy"
	end
	if not s.nonWex then
		return true, false, "all-wex"
	end
	return true, true, "run"
end

return Rules
