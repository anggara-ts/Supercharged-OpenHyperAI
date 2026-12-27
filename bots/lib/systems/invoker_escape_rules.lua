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
-- In the laning stage Ghost Walk keeps the old guard: only under this HP.
Rules.LANING_HP = 0.7
-- A chaser this close: Ghost Walk is skipped when it leaves Invoker slower than the chaser.
Rules.CLOSE_CHASER = 300
-- The Wex orbs are set again at most this often (seconds).
Rules.ORB_EVERY = 0.8

-- Ghost Walk's own speed change against the slow it puts on a chaser within its 450 radius. Game file
-- npc_dota_hero_invoker.txt (2026-12-11), invoker_ghost_walk: self_slow "-20 -15 -10 -5 0 5 10 15 20" (levelkey
-- wexlevel), enemy_slow "-20 -25 ... -60" (levelkey quaslevel), area_of_effect 450; the datafeed (hero 74) agrees.
-- Slower: his own change is negative and below the chaser's. With both orbs trained that never happens (Wex 1 and
-- Quas 1 tie at -20), so the skip only guards a read that is off (whether the bot API's GetSpecialValueFloat follows
-- the levelkey is unverified: the escape line prints both reads).
function Rules.GhostWalkLeavesSlower(selfSlow, enemySlow)
	if type(selfSlow) ~= "number" or type(enemySlow) ~= "number" then
		return false
	end
	return selfSlow < 0 and selfSlow < enemySlow
end

-- s = {
--   running    -- a retreat over moderate desire (Fu.IsRetreating) or a fresh duel leave
--   hp         -- HP share
--   outnumbered-- enemy heroes near >= allied heroes near (the bot counted)
--   hitDist    -- distance to the nearest enemy hero that hit him in the last HIT_SECS (nil: none)
--   laning     -- laning stage
--   selfSlow, enemySlow -- Ghost Walk's reads (see GhostWalkLeavesSlower)
-- }
-- Returns go, why. An attack swing does not stop it (the old rule's `not isAttacking`).
function Rules.EscapeGhostWalk(s)
	local hurt = s.hp ~= nil and s.hp <= Rules.HURT_HP and s.outnumbered == true
	if not s.running and not hurt then
		return false, "not-running"
	end
	if s.hitDist == nil or s.hitDist > Rules.HIT_RADIUS then
		return false, "no-hit"
	end
	if s.laning and (s.hp == nil or s.hp >= Rules.LANING_HP) then
		return false, "laning"
	end
	if s.hitDist <= Rules.CLOSE_CHASER and Rules.GhostWalkLeavesSlower(s.selfSlow, s.enemySlow) then
		return false, "self-slow"
	end
	return true, s.running and "running" or "hurt"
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
