-- Pure rules for the harass "reset" hit (#469). No API calls: bots/lib/systems/lane_reset_gate.lua passes plain
-- numbers, so tests/test_lane_reset_gate_rules.lua can check them. (lane_harass_rules.lua holds the reset's own gates;
-- an open PR edits that file, so this gate lives here.)
--
-- The reset: a ranged laner with fresh enemy creeps near hits an enemy hero once, then steps back so the creeps that
-- turned on it lose it. Game 183 0:30-0:37 (maintainer: "0:34 she hit Mars to reset creep aggro -- why would she do
-- that past creep wave? both enemy should be healty by then"): `[SHy-LANE] crystal_maiden ahead-of-wave why=hero ours=4
-- covering=0 enemyHero=646` at 0:33, then `[SHy-HARASS] crystal_maiden hit target=mars why=reset hp=0.86 fresh=1
-- hitting=0 range=600 dist=420` at 0:34 with MudBot's Mars and Lion both close, and `reset-end ... hit=no ... hp=0.66`
-- at 0:37: the hit never landed and she lost 20% HP. Now no reset hit while the bot stands ahead of our wave, or with
-- two or more enemy heroes near, unless our creeps cover it well and it is near full HP.
local Rules = {}

-- Enemy heroes counted within this of the bot.
Rules.HERO_RADIUS = 1000
-- This many enemy heroes near stop the reset ...
Rules.HEROES_MAX = 2
-- ... unless at least this many of our lane creeps cover the bot ...
Rules.COVER_MIN = 3
-- ... and its HP share is at least this.
Rules.SAFE_HP = 0.9
-- Skip lines at most this often per bot (seconds).
Rules.LOG_GAP = 5

-- s: { ahead (the bot stands ahead of our front-most lane creep), covering (our lane creeps covering the bot), heroes
-- (visible enemy heroes within HERO_RADIUS), hp (HP share) }. Returns nil (the reset may go) or why: "ahead" | "heroes".
function Rules.Block(s)
	local safe = (s.covering or 0) >= Rules.COVER_MIN and (s.hp or 0) >= Rules.SAFE_HP
	if safe then
		return nil
	end
	if s.ahead or (s.covering or 0) == 0 then
		return "ahead"
	end
	if (s.heroes or 0) >= Rules.HEROES_MAX then
		return "heroes"
	end
	return nil
end

return Rules
