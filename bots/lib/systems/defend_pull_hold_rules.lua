-- Shared bot system: the heroes-pull hold of the base rims (#294). Pure rules, no bot API calls, so the tests replay
-- game numbers. DefendLaneRules.PlanRims runs it during a hero pull, after PoolGroupRims and before LoneRimHold.
--
-- Maintainer decision (2026-12-24, on PR #548 item 3, built here because the pull code is on #346's branch): "hold a
-- heroes-pull move about 5 s unless the heroes leave the old rim". Game 242, t=2764-2781: five enemy heroes walked
-- between the Radiant top and mid rims, and Io's rim went top, mid, top, mid, top, mid (`base-assign-move ...
-- why=heroes-pull` at 2764, 2768, 2769, 2770, 2776, 2781), about 1800 to walk each time. A hero pull was never held
-- before. Now a bot whose last move was a heroes-pull move (RimMoves' pullAt) keeps its rim PULL_HOLD seconds, unless
-- PullHoldWhy names a release:
--   first        no heroes-pull move yet (pullAt nil): the move into the pull is never held
--   expired      PULL_HOLD seconds passed since that move
--   base         the new rim is the base rim by our Ancient (maintainer 2026-12-24, "use your and fable defaults": a
--                move to the Ancient is never held; 8 of 23 base-rim moves in games 242-243 came within 5 s of the
--                bot's last move)
--   off          the bot was out of the defence (dead, under 30% HP) since then
--   gone         the old rim is not a rim any more
--   heroes-left  no enemy hero at the old rim and none reaching it soon (DefendLaneRules' HeroesArriving)
--   retreat      the bot is in the retreat mode (its own survival rules hold it; it is not kept on a rim)
--   low-hp       under LOW_HP (mode_retreat_generic.lua HardRetreatDesire retreats an outnumbered bot under 60%)
-- and PullHold adds one:
--   alone        no other bot would stay on the old rim (game 242 t=2769: Primal Beast alone on the mid rim with three
--                heroes, `group-up-skip why=hit-alone hp=0.43 hitBy=2 allies=0`; the hold must not keep a bot there)
-- PULL_HOLD is the decided "about 5 s". The game's flips were 1-6 s apart.
local DefendPullHoldRules = {}

DefendPullHoldRules.PULL_HOLD = 5
DefendPullHoldRules.LOW_HP = 0.6

-- Heroes at a rim when the caller gives no test (the tests' fixtures; PlanRims passes HeroesArriving).
local function AnyHeroes(rim)
	return (rim.heroes or 0) > 0 or (rim.heroesOnWay or 0) > 0
end
local function ById(a, b)
	return tostring(a.id) < tostring(b.id)
end
-- A heroes-pull move under PULL_HOLD seconds old (a release then is logged: pull-hold-end).
local function Early(entry, now)
	return entry.pullAt ~= nil and now >= entry.pullAt and now - entry.pullAt < DefendPullHoldRules.PULL_HOLD
end

-- Why a bot's heroes-pull move from its rim is let through (nil: held).
--   entry     the bot's RimMoves entry ({ lane, on, pull, pullAt })
--   from, to  the old and the new rim (nil: not a rim this second)
--   bot       its BaseAssignment entry ({ hp, retreat }; optional)
--   arriving  function(rim): enemy heroes at the rim or reaching it soon (optional)
function DefendPullHoldRules.PullHoldWhy(entry, from, to, now, bot, arriving)
	if entry == nil or entry.pullAt == nil then
		return "first"
	end
	local age = now - entry.pullAt
	if age < 0 or age >= DefendPullHoldRules.PULL_HOLD then
		return "expired"
	end
	if to ~= nil and to.lane == "base" then
		return "base"
	end
	if not entry.on then
		return "off"
	end
	if from == nil then
		return "gone"
	end
	if not (arriving or AnyHeroes)(from) then
		return "heroes-left"
	end
	bot = bot or {}
	if bot.retreat then
		return "retreat"
	end
	if bot.hp ~= nil and bot.hp < DefendPullHoldRules.LOW_HP then
		return "low-hp"
	end
	return nil
end

-- Puts a held bot back on its old rim (assign, count and s.pooled changed in place; since[id].pullHeld marks it).
--   since  RimMoves' table
--   s      { pull = a hero pull this second, arriving = PullHoldWhy's test, pooled = PoolGroupRims' answer }
-- Returns the holds { id, from, to, left } and the ends { id, from, to, why, age }: a held bot let go (its release, or
-- "pull-over" when the pull ended), and every heroes-pull move let through under PULL_HOLD seconds after the last one.
function DefendPullHoldRules.PullHold(rims, assign, count, since, bots, now, s)
	s = s or {}
	since = since or {}
	assign = assign or {}
	local holds, ends = {}, {}
	if not s.pull then
		for id, entry in pairs(since) do
			if entry.pullHeld then
				entry.pullHeld = nil
				ends[#ends + 1] = { id = id, from = entry.lane, why = "pull-over", age = now - (entry.pullAt or now) }
			end
		end
		table.sort(ends, ById)
		return holds, ends
	end
	local byLane, byId = {}, {}
	for _, rim in ipairs(rims or {}) do
		byLane[rim.lane] = rim
	end
	for _, b in ipairs(bots or {}) do
		byId[b.id] = b
	end
	local held, stay = {}, {}
	for id, lane in pairs(assign) do
		stay[lane] = (stay[lane] or 0) + 1
		local entry = since[id]
		if entry ~= nil and lane ~= entry.lane then
			local why =
				DefendPullHoldRules.PullHoldWhy(entry, byLane[entry.lane], byLane[lane], now, byId[id], s.arriving)
			if why == nil then
				held[#held + 1] = {
					id = id,
					from = entry.lane,
					to = lane,
					left = DefendPullHoldRules.PULL_HOLD - (now - entry.pullAt),
				}
			elseif entry.pullHeld or Early(entry, now) then
				ends[#ends + 1] =
					{ id = id, from = entry.lane, to = lane, why = why, age = now - (entry.pullAt or now) }
			end
			entry.pullHeld = nil
		elseif entry ~= nil and entry.pullHeld and not Early(entry, now) then
			entry.pullHeld = nil
			ends[#ends + 1] = { id = id, from = entry.lane, to = lane, why = "expired", age = now - entry.pullAt }
		end
	end
	-- A bot that left the defence: its hold ends with it (no line; a move when it comes back reads why=off).
	for id, entry in pairs(since) do
		if entry.pullHeld and assign[id] == nil then
			entry.pullHeld = nil
		end
	end
	for _, h in ipairs(held) do
		stay[h.from] = (stay[h.from] or 0) + 1
	end
	for _, h in ipairs(held) do
		if stay[h.from] <= 1 then
			local entry = since[h.id]
			ends[#ends + 1] = { id = h.id, from = h.from, to = h.to, why = "alone", age = now - entry.pullAt }
		else
			holds[#holds + 1] = h
		end
	end
	table.sort(holds, ById)
	table.sort(ends, ById)
	for _, h in ipairs(holds) do
		assign[h.id] = h.from
		count[h.to] = (count[h.to] or 1) - 1
		count[h.from] = (count[h.from] or 0) + 1
		since[h.id].pullHeld = true
		local pooled = s.pooled ~= nil and s.pooled[h.to] or nil
		for i = #(pooled or {}), 1, -1 do
			if pooled[i] == h.id then
				table.remove(pooled, i)
			end
		end
	end
	return holds, ends
end

return DefendPullHoldRules
