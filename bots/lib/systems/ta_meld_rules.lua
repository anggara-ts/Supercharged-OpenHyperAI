-- Pure rules for Templar Assassin's Meld hide while she retreats (#390, maintainer, live game 132: "do TA use meld
-- invisibility as an escape mechanism? she can stay invisible and dont move but if the enemy has dust/sentry or vision
-- then TA can leave meld to run away when damaged"). No API calls: bots/heroes/hero_templar_assassin.lua passes plain
-- values, so tests/test_ta_trap_rules.lua can check them.
--
-- Game data (npc_dota_hero_templar_assassin.txt, 2026-12-11, templar_assassin_meld): DOTA_ABILITY_BEHAVIOR_NO_TARGET,
-- AbilityCastPoint 0, AbilityCooldown 11/9/7/5, AbilityManaCost 35/40/45/50; the tooltip: invisible as long as she
-- remains still. Towers carry true sight, so no hide near an enemy tower.
local MeldHide = {}

-- Start: an enemy hero chases her within CHASE_RANGE, none within MIN_GAP (it would bump into her or hit her at once),
-- no enemy tower within TOWER_RANGE.
MeldHide.CHASE_RANGE = 900
MeldHide.MIN_GAP = 250
MeldHide.TOWER_RANGE = 900
-- Break: an enemy within NEAR (it walks into her or AoEs her); damage after GRACE (an attack already in flight at the
-- cast still lands on an invisible hero, so a hit in the first GRACE seconds proves nothing); MAX_TIME at most; once
-- no enemy hero is within CLEAR_RANGE after MIN_TIME, the chasers have turned away.
MeldHide.NEAR = 150
MeldHide.GRACE = 0.6
MeldHide.MAX_TIME = 6
MeldHide.MIN_TIME = 1.5
MeldHide.CLEAR_RANGE = 1200
-- An HP drop of more than HP_DROP since the last tick counts as damage (regeneration only raises it).
MeldHide.HP_DROP = 5

-- s: {
--   retreating  she is in the retreat mode; meldReady  Meld is castable; invisible  she is invisible already
--   revealed    "truesight" | "dust" | nil (a reveal modifier on her); gemNear  an enemy with a Gem within CHASE_RANGE
--   towerNear   an enemy tower within TOWER_RANGE
--   enemies     { { dist, chasing } } visible enemy heroes near her (chasing: it runs at her or attacks her)
-- }
-- Returns start (bool), why: start | not-retreating | no-meld | invisible | truesight | dust | gem | tower | no-chaser
-- | too-close; and the nearest enemy's distance (math.huge with none).
function MeldHide.ShouldStart(s)
	local nearest, chasers = math.huge, 0
	for _, enemy in ipairs(s.enemies or {}) do
		local d = enemy.dist or math.huge
		nearest = math.min(nearest, d)
		if enemy.chasing and d <= MeldHide.CHASE_RANGE then
			chasers = chasers + 1
		end
	end
	local why
	if not s.retreating then
		why = "not-retreating"
	elseif not s.meldReady then
		why = "no-meld"
	elseif s.invisible then
		why = "invisible"
	elseif s.revealed ~= nil then
		why = s.revealed
	elseif s.gemNear then
		why = "gem"
	elseif s.towerNear then
		why = "tower"
	elseif chasers == 0 then
		why = "no-chaser"
	elseif nearest <= MeldHide.MIN_GAP then
		why = "too-close"
	end
	return why == nil, why or "start", nearest
end

-- s: {
--   secs       seconds since the Meld order; melded  the Meld modifier is on her; invisible  bot:IsInvisible()
--   hp, lastHp her HP now and at the last tick; heroHit  WasRecentlyDamagedByAnyHero(0.3)
--   revealed   "truesight" | "dust" | nil; gemNear (as ShouldStart)
--   nearest    the nearest visible enemy hero's distance (math.huge with none)
-- }
-- Returns brk (bool), why: lost (the Meld is gone: she moved or attacked) | damaged | truesight | dust | gem | visible
-- (IsInvisible false while melded) | near | timeout | clear (no enemy hero within CLEAR_RANGE) | hold.
function MeldHide.ShouldBreak(s)
	local secs = s.secs or 0
	if not s.melded then
		-- The modifier shows a moment after the order (cast point 0): only a Meld that was on and went is lost.
		if secs >= 0.5 then
			return true, "lost"
		end
		return false, "hold"
	end
	if secs >= MeldHide.GRACE and (s.heroHit or (s.hp or 0) < (s.lastHp or 0) - MeldHide.HP_DROP) then
		return true, "damaged"
	end
	if s.revealed ~= nil then
		return true, s.revealed
	end
	if s.gemNear then
		return true, "gem"
	end
	if secs >= 0.3 and s.invisible == false then
		return true, "visible"
	end
	if (s.nearest or math.huge) <= MeldHide.NEAR then
		return true, "near"
	end
	if secs >= MeldHide.MAX_TIME then
		return true, "timeout"
	end
	if secs >= MeldHide.MIN_TIME and (s.nearest or math.huge) > MeldHide.CLEAR_RANGE then
		return true, "clear"
	end
	return false, "hold"
end

return MeldHide
