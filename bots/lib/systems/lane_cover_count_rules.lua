-- Shared bot system: pure rules for which of our lane creeps cover a laning bot (#71). No bot API calls, so they are
-- tested with plain numbers (tests/test_lane_cover_count_rules.lua). The runtime part is
-- bots/lib/systems/lane_cover_count.lua.
--
-- Why (maintainer, after game 177): "do bots also check the ally creep count around them whether in front or behind
-- them? for example a bot may stand still thinking he's safe because ally creep count is high while in fact he's the
-- front most and vulnerable while ally creep is behind them". Until now the wave-won engage, the enemy-tower hit and
-- retreat's "tower hit with no creeps" counted every lane creep of ours near the bot, ahead of it or behind it.
--
-- A creep covers the bot when it stands level with the bot or ahead of it toward the enemy, along the lane: its
-- projection on the lane direction is at least the bot's minus LEVEL_PAD. The bot is ahead of our wave when it is
-- past every one of our creeps by more than LEVEL_PAD. Light by design (maintainer: "if the improvement is light we
-- can go"): one lane direction per bot per frame, plain dot products for the creeps.
local Rules = {}

-- Level with the bot: a creep this far behind it along the lane still counts as cover (a melee creep next to it).
Rules.LEVEL_PAD = 100
-- The step back when the bot is ahead of our wave: an enemy hero this close, or this many enemy lane creeps this close.
Rules.HERO_RADIUS = 900
Rules.CREEP_RADIUS = 600
Rules.CREEPS_MIN = 2
-- Where the step back goes: our lane front, this far back toward our side.
Rules.BACK_BEHIND = 150
-- The ahead-of-wave line at most this often per bot (seconds).
Rules.LOG_GAP = 3
-- The lane direction is read from the lane points this share of the lane on each side of the bot's lane amount.
Rules.DIR_STEP = 0.02

-- The lane direction toward the enemy side at the bot, from the lane points before (p0) and after (p1) its lane
-- amount and our fountain: the end farther from our fountain is ahead. Points are tables { x =, y = }. Returns a unit
-- vector dx, dy, or nil when the points coincide.
function Rules.Direction(p0, p1, fountain)
	if p0 == nil or p1 == nil or fountain == nil then
		return nil
	end
	local dx, dy = p1.x - p0.x, p1.y - p0.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then
		return nil
	end
	local d0 = (p0.x - fountain.x) ^ 2 + (p0.y - fountain.y) ^ 2
	local d1 = (p1.x - fountain.x) ^ 2 + (p1.y - fountain.y) ^ 2
	if d1 < d0 then
		dx, dy = -dx, -dy
	end
	return dx / len, dy / len
end

-- The two lane amounts to read the direction from, kept inside 0..1.
function Rules.DirAmounts(amount)
	local a0 = math.max(0, math.min(1, (amount or 0.5) - Rules.DIR_STEP))
	local a1 = math.max(0, math.min(1, (amount or 0.5) + Rules.DIR_STEP))
	return a0, a1
end

-- Counts our creeps that cover the bot. dx, dy: the lane direction toward the enemy (unit); bot: { x =, y = };
-- creeps: list of { x =, y = }. Returns covering, ours, ahead (the bot past every one of them by more than LEVEL_PAD;
-- false with none of ours).
function Rules.Count(dx, dy, bot, creeps)
	local ours, covering = 0, 0
	local botProj = dx * bot.x + dy * bot.y
	local maxProj = nil
	for _, c in ipairs(creeps or {}) do
		ours = ours + 1
		local p = dx * c.x + dy * c.y
		if p >= botProj - Rules.LEVEL_PAD then
			covering = covering + 1
		end
		if maxProj == nil or p > maxProj then
			maxProj = p
		end
	end
	local ahead = maxProj ~= nil and botProj > maxProj + Rules.LEVEL_PAD
	return covering, ours, ahead
end

-- Whether a bot ahead of our wave steps back now. Returns the reason ("hero" / "creeps") or nil.
--   s.ahead           Count's ahead
--   s.enemyHeroDist   the nearest visible enemy hero's distance (nil: none)
--   s.enemyCreeps     enemy lane creeps within CREEP_RADIUS of the bot
--   s.swing           a last hit / deny being timed or held (LastHitTiming)
--   s.engage          a running wave-won engage
function Rules.StepBack(s)
	if not s.ahead or s.swing or s.engage then
		return nil
	end
	if s.enemyHeroDist ~= nil and s.enemyHeroDist <= Rules.HERO_RADIUS then
		return "hero"
	end
	if (s.enemyCreeps or 0) >= Rules.CREEPS_MIN then
		return "creeps"
	end
	return nil
end

return Rules
