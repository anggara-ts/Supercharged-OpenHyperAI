-- Pure rules for the team's disable focus (#228). No API calls: chain_rules.lua (the cast guard) passes plain values,
-- so tests/test_focus_rules.lua can check them.
-- Maintainer, game 174 7:52 ("not only root-follow. if the gank focused on a hero, any disable chain should follow.
-- unless there is valid reason to split disables"): Crystal Maiden's Frostbite rooted Lion, the hero Wraith King was
-- going on, and Wraith King's Wraithfire Blast went to Mars. Now a listed disable ordered on another enemy hero while
-- the team focuses one goes to the focus hero instead (chained in time by chain_rules), unless a split reason holds.
local FocusRules = {}

-- A gank: at least this many votes on one enemy hero (our heroes attacking him or going on him, CLAIM_VOTES for a
-- teammate's disable on its way to him).
FocusRules.MIN_VOTES = 2
FocusRules.CLAIM_VOTES = 2
-- The focus hero may stand this far past the disable's cast range (a step in, as the hero files' own picks allow).
FocusRules.STEP = 200
-- An ally below this HP share that the aimed hero is hitting: the disable saves him (a split).
FocusRules.SAVE_HP = 0.3

-- entries: list of { name =, votes =, hp = (HP left) }. The focus hero's name: the most votes (at least MIN_VOTES),
-- a tie to the lower HP. nil: no focus.
function FocusRules.Pick(entries)
	local best = nil
	for _, entry in ipairs(entries or {}) do
		if (entry.votes or 0) >= FocusRules.MIN_VOTES then
			if
				best == nil
				or entry.votes > best.votes
				or (entry.votes == best.votes and (entry.hp or math.huge) < (best.hp or math.huge))
			then
				best = entry
			end
		end
	end
	return best and best.name or nil
end

-- s = {
--   aimedIsFocus   the order is on the focus hero already;
--   aimedChannel   the hero the order is on channels (stop it);
--   aimedSave      he is hitting an ally below SAVE_HP;
--   aimedCasting   he is casting (a cast point running);
--   focusImmune    the focus hero is magic immune;
--   focusDist, castRange   the bot's distance to the focus hero and the disable's cast range;
--   lockLeft       the focus hero's stun / hex time left (or a teammate's reserved one), nil: none;
--   killTime       seconds our heroes on him need to kill him, nil: unknown;
--   point          a point order; focusHeld: the focus hero cannot move (root, stun, hex) }.
-- Returns "follow" (the order goes to the focus hero) or "keep", and why: focus (already on him), channel, save,
-- casting, immune, range, locked (his lock outlasts the kill: a second disable is not needed there), aim (a point
-- order on a moving focus hero: the bot aimed its skillshot at another spot), or follow's "focus".
function FocusRules.Split(s)
	s = s or {}
	if s.aimedIsFocus then
		return "keep", "focus"
	end
	if s.aimedChannel then
		return "keep", "channel"
	end
	if s.aimedSave then
		return "keep", "save"
	end
	if s.aimedCasting then
		return "keep", "casting"
	end
	if s.focusImmune then
		return "keep", "immune"
	end
	if s.castRange ~= nil and s.focusDist ~= nil and s.focusDist > s.castRange + FocusRules.STEP then
		return "keep", "range"
	end
	if s.lockLeft ~= nil and s.killTime ~= nil and s.lockLeft >= s.killTime then
		return "keep", "locked"
	end
	if s.point and not s.focusHeld then
		return "keep", "aim"
	end
	return "follow", "focus"
end

-- Seconds to kill: hp over the summed burst per second of our heroes on him (burst over seconds), nil when unknown.
function FocusRules.KillTime(hp, burst, seconds)
	if hp == nil or burst == nil or burst <= 0 then
		return nil
	end
	return hp * (seconds or 3) / burst
end

return FocusRules
