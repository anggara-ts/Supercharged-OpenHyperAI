-- Shared bot system: pure rules for whether a bot walks to an enemy ward to hit it (#15). No bot API calls, so they are
-- tested with plain numbers (tests/test_deward_rules.lua). The runtime part is X.GetDewardDesire in
-- bots/lib/hero/special_units.lua.
--
-- Why (live game 183, 9:20-9:44, maintainer: "CM go forward after pulling towards lion dewarding sentry. no ally
-- hero/creep nearby vs many enemy creeps and hero"): after her pull Crystal Maiden walked ~1000 toward a revealed enemy
-- ward next to MudBot's Lion (team roam special-unit 0.95, capped to 0.60 with one enemy near: `[SHy-DEWARD]
-- capped-enemies-near foes=1 dist=998`), fought Lion under his creeps (creep-aggro-step attackers=3) and fell to 78%
-- with Mars arriving. The deward desire only left the ward below 50% HP with 2+ foes or after a hero hit, or when
-- outnumbered around the bot; it never looked at the way there or at the creeps and heroes at the ward.
local Rules = {}

-- A ward this close (attack range + this) is hit from where the bot stands: no walk to judge.
Rules.IN_REACH = 50
-- Enemy creeps (the lane creep lists, as walk_safety reads them) within this of the ward ...
Rules.CREEP_RADIUS = 700
-- ... this many or more, and none of ours there: the ward sits in their wave ("creeps").
Rules.CREEP_MIN = 3
-- An enemy hero within its attack range + this of the ward guards it.
Rules.HERO_PAD = 300
-- Skip lines at most this often per bot (seconds).
Rules.LOG_GAP = 5

-- Why the bot should not walk to this ward, or nil.
--   s.dist         bot to the ward
--   s.attackRange  the bot's attack range
--   s.heroHit      an enemy hero hit the bot in the last 2 s
--   s.risk         walk_safety's answer for the way to the ward ("path-hero" | "path-front" | nil)
--   s.enemyCreeps  enemy lane creeps within CREEP_RADIUS of the ward
--   s.ourCreeps    our lane creeps within CREEP_RADIUS of the ward
--   s.guards       enemy heroes within their attack range + HERO_PAD of the ward
--   s.allies       our heroes within 1200 of the bot, the bot included
function Rules.Skip(s)
	if (s.dist or math.huge) <= (s.attackRange or 0) + Rules.IN_REACH and not s.heroHit then
		return nil
	end
	if s.risk ~= nil then
		return s.risk
	end
	if (s.enemyCreeps or 0) >= Rules.CREEP_MIN and (s.ourCreeps or 0) == 0 then
		return "creeps"
	end
	if (s.guards or 0) >= 1 and (s.allies or 1) < s.guards then
		return "hero"
	end
	return nil
end

return Rules
