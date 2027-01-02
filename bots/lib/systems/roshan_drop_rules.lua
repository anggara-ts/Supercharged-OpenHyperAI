-- Who takes the Aegis, and which item it puts aside for it (#15). Pure, no bot API calls, so
-- tests/test_roshan_drop_rules.lua can load it. bots/lib/systems/item.lua feeds it the team and the bag.
--
-- 7.42 game file (scripts/npc/items.txt, item_aegis): AllowedInBackpack 0, SpeciallyBannedFromNeutralSlot 1,
-- ItemDroppable 0, disappear_time 300. So the Aegis goes into a main slot only: with the six main slots full
-- the pick-up fails ("Can't pick up item, no room in inventory", game 070 at 31:09), and once taken it can't be
-- passed on. Maintainer (2026-12-13, replacing 2026-12-03 "aegis to core first unless inventory full"): "still give
-- it to the most kill in the team. should the carry/mid underfarmed, give it to the offlaner. also in previous game
-- i see the most kill didn't take aegis, probably because the inventory is full when actually they had null
-- tallisman and could have dropped/moved it to the backpack to spare slot for aegis." Game 133, t=2192: Visage
-- (pos 3, 2 kills, free slot) got it over Necrophos (pos 2, 9 kills, full bag). So: among the cores (pos 1-3) that
-- can stay, the most kills (then KDA, then the nearer); full main slots are no reason to pass a hero over (an item is
-- put aside for him); an underfarmed pos 1/2 (net worth under the offlaner's) hands it to the offlaner; supports only
-- when no core can take it. Maintainer (game 138, 61:25): "bex dropped chasm stone to take aegis instead of giving it
-- to TA that has empty backpack slot". With all nine slots full the item put aside can't come back (one item stays
-- on the ground), so a core whose nine slots are full (bagFull) goes after a core with any free slot. An item put aside is the cheapest one the bot can spare (boots or a passive like
-- Octarine Core only if it must), and it is never sold.
-- Maintainer (2027-01-02, open question 5, "apply the default answers to the delegated questions"): the underfarmed
-- hand-over applies only when the offlaner is within UNDERFARMED_DIST (800) of the Aegis; farther away the normal
-- claim order picks the taker. Games 398 (t=2364, dist=3321) and 407 (t=4563, dist=3802): the underfarmed claim went
-- to Kunkka 3300-3800 away while four allies stood at the Aegis, and it was left on the ground.
local RoshanDropRules = {}

-- Allies within this range of the Aegis count as near (the walking range the claim already used).
RoshanDropRules.NEAR = 4000
-- A claimer keeps the claim while within this range; a new pick only happens when it is released.
RoshanDropRules.KEEP = 6000
-- Game 084, 35:00: the claim went to Lina (best KDA) at 23% HP, 1091 from the Aegis, in retreat, while Lone Druid
-- stood 207 from it; she put her Null Talisman down, teleported home for a heal and the Aegis and the Talisman were
-- lost. A claimer that can stay comes first: HP at least FIT_HP, not retreating, within FIT_DIST of the Aegis.
RoshanDropRules.FIT_HP = 0.35
RoshanDropRules.FIT_DIST = 800
-- The underfarmed hand-over only to an offlaner this close to the Aegis (maintainer, 2027-01-02, open question 5:
-- "only within 800"). A value of the decision, not game data; the same number as FIT_DIST, kept apart on purpose.
RoshanDropRules.UNDERFARMED_DIST = 800
-- The claimer so far hands the claim over when it has to leave (retreating, or HP under LEAVE_HP: lower than
-- FIT_HP, so a claimer hit once at the pit doesn't flip it) and an ally who can stay is there.
RoshanDropRules.LEAVE_HP = 0.25
-- An item is put on the ground for a Roshan item only this close to it (game 084: Lina dropped hers on the way).
RoshanDropRules.DROP_RANGE = 300

-- 7.42 game file: ItemDroppable 0. These can't be put on the ground, so they are never the item put aside.
RoshanDropRules.UNDROPPABLE = {
	item_aegis = true,
	item_eldwurms_edda = true,
	item_black_grimoire = true,
	item_grisgris = true,
}

function RoshanDropRules.Kda(kills, deaths, assists)
	return ((kills or 0) + (assists or 0)) / math.max(1, deaths or 0)
end

local function IsCore(c)
	return (c.pos or 3) <= 3
end

-- Why this candidate has to leave the pit: "retreat", "low-hp", or nil (it can stay).
function RoshanDropRules.Leaving(c)
	if c.retreating then
		return "retreat"
	end
	if (c.hp or 1) < RoshanDropRules.LEAVE_HP then
		return "low-hp"
	end
	return nil
end

-- Healthy, staying and at the Aegis: the first choice for a new claim.
function RoshanDropRules.Fit(c)
	return not c.retreating
		and (c.hp or 1) >= RoshanDropRules.FIT_HP
		and (c.dist or math.huge) <= RoshanDropRules.FIT_DIST
end

-- Why a candidate is picked when nothing else decides: "most-kills" (a core: a free main slot no longer matters),
-- "support-free" (pos 4-5 with a free main slot) or "put-aside" (pos 4-5, the six main slots are full: an item has
-- to be put aside for it).
function RoshanDropRules.Rank(c)
	if IsCore(c) then
		return "most-kills"
	end
	return c.freeSlot == true and "support-free" or "put-aside"
end

-- a goes before b: one with a free slot (main or backpack) before one whose nine slots are full (bagFull: an item
-- would stay on the ground), then a core (pos 1-3) before a support, then the most kills, then the higher KDA, then
-- the nearer to the Aegis, then the lower position, then the lower player ID, so every bot of the team computes the
-- same order. A support with room goes before a core whose bag is full (maintainer, 2026-12-13, game 138: "give aegis
-- to supports if all 3 cores items are full including their backpack. this case is rarely happen, 3 cores should have
-- spare slot"); a core with room still goes before every support.
function RoshanDropRules.Before(a, b)
	if (a.bagFull == true) ~= (b.bagFull == true) then
		return b.bagFull == true
	end
	if IsCore(a) ~= IsCore(b) then
		return IsCore(a)
	end
	if (a.kills or 0) ~= (b.kills or 0) then
		return (a.kills or 0) > (b.kills or 0)
	end
	if math.abs((a.kda or 0) - (b.kda or 0)) > 1e-6 then
		return (a.kda or 0) > (b.kda or 0)
	end
	if math.abs((a.dist or 0) - (b.dist or 0)) > 1 then
		return (a.dist or 0) < (b.dist or 0)
	end
	if (a.pos or 3) ~= (b.pos or 3) then
		return (a.pos or 3) < (b.pos or 3)
	end
	return (a.id or 99) < (b.id or 99)
end

local function Best(cands, accept)
	local best = nil
	for _, c in ipairs(cands) do
		if accept(c) and (best == nil or RoshanDropRules.Before(c, best)) then
			best = c
		end
	end
	return best
end

-- cands: one entry per allied hero: { id, kills, nw (net worth), kda, pos, dist (to the Aegis), alive, human, canTake (a free main
-- slot or an item it can put aside), freeSlot (a free main slot: nothing has to be put aside), bagFull (all nine
-- slots full: the item put aside can't come back; nil counts as not full), hp (0-1), retreating }. o: { current = id of the claimer so far, excluded = { [id] = true } released claimers,
-- humanWait = true while a human near still gets the first go }. Every tier below picks the first by Before (a
-- core, then the most kills, then KDA, then the nearer).
-- Returns the claimer's entry (nil: nobody), why, and on a handover why the claimer so far left (Leaving); on
-- why "underfarmed" the fourth value is the pos 1/2 entry that was passed over. The fifth value: the offlaner the
-- underfarmed hand-over would have picked but for his distance (farther than UNDERFARMED_DIST), else nil. Before puts
-- a core with a free slot ahead of a bagFull core in every tier (fit, handover, walk, weak, far):
--   kept       the claimer so far, still alive, able and within KEEP (staying, or nobody fit to take over)
--   handover   the claimer so far has to leave and a fit bot near takes over; the caller excludes the old one
--   human      a human ally is near and still gets the first go (bots leave it to the player)
--   most-kills, support-free, put-aside
--              the first of the fit bots (Fit: HP, not retreating, within FIT_DIST); why is its Rank
--   underfarmed that first bot is pos 1 or 2 with a net worth under the offlaner's (pos 3, alive, able, near,
--              staying, within UNDERFARMED_DIST): the offlaner takes it, unless his nine slots are full and the
--              first bot's are not. Farther than UNDERFARMED_DIST, the first bot keeps its rank (fifth value)
--   walk       nobody fit: the first of the bots near that can stay (further than FIT_DIST)
--   weak       nobody near can stay: the first of the bots near (one that has to leave still beats nobody)
--   far        nobody near can take it: the first of the rest within KEEP
-- This is the claim rule on its own. Callers ask RoshanDropRules.AegisClaimer (below), which puts the contest on top.
local function ClaimByRule(cands, o)
	o = o or {}
	local excluded = o.excluded or {}
	local function able(c)
		return c.alive and c.canTake and not excluded[c.id]
	end
	local function nearBot(c)
		return not c.human and able(c) and (c.dist or math.huge) <= RoshanDropRules.NEAR
	end
	local function fitBot(c)
		return nearBot(c) and RoshanDropRules.Fit(c)
	end
	if o.current ~= nil then
		for _, c in ipairs(cands) do
			if
				c.id == o.current
				and able(c)
				and (c.dist or math.huge) <= RoshanDropRules.KEEP
				and (not c.human or o.humanWait)
			then
				local leaving = not c.human and RoshanDropRules.Leaving(c) or nil
				if leaving ~= nil then
					local successor = Best(cands, function(other)
						return other ~= c and fitBot(other)
					end)
					if successor ~= nil then
						return successor, "handover", leaving
					end
				end
				return c, "kept"
			end
		end
	end
	if o.humanWait then
		local human = Best(cands, function(c)
			return c.human and c.alive and not excluded[c.id] and (c.dist or math.huge) <= RoshanDropRules.NEAR
		end)
		if human ~= nil then
			return human, "human"
		end
	end
	local fit = Best(cands, fitBot)
	if fit ~= nil then
		if fit.pos == 1 or fit.pos == 2 then
			local offlaner = Best(cands, function(c)
				return c.pos == 3 and nearBot(c) and RoshanDropRules.Leaving(c) == nil
			end)
			if
				offlaner ~= nil
				and (fit.nw or 0) < (offlaner.nw or 0)
				and not (offlaner.bagFull == true and fit.bagFull ~= true)
			then
				if (offlaner.dist or math.huge) <= RoshanDropRules.UNDERFARMED_DIST then
					return offlaner, "underfarmed", nil, fit
				end
				-- Only the distance bars him (2027-01-02, open question 5): the normal order; the caller logs the skip.
				return fit, RoshanDropRules.Rank(fit), nil, nil, offlaner
			end
		end
		return fit, RoshanDropRules.Rank(fit)
	end
	local staying = Best(cands, function(c)
		return nearBot(c) and RoshanDropRules.Leaving(c) == nil
	end)
	if staying ~= nil then
		return staying, "walk"
	end
	local near = Best(cands, nearBot)
	if near ~= nil then
		return near, "weak"
	end
	local far = Best(cands, function(c)
		return not c.human and able(c) and (c.dist or math.huge) <= RoshanDropRules.KEEP
	end)
	if far ~= nil then
		return far, "far"
	end
	return nil, "nobody"
end

-- The contest (#15; maintainer, 2026-12-25: "apply default answer for open decisions"). The default it applies: "when an
-- enemy hero is seen within about 1200 of the Aegis, or the claimer is disabled, the nearest ally with a free slot takes
-- it at once (the claim rule keeps deciding when nobody contests it)". The reason given with it: who holds the Aegis
-- matters less than the team holding it, and the hand-overs so far (stuck 10 s, retreating, low, dead, no room) had no
-- case for a contest. Game 245, t=2257-2264 (Dire killed Roshan): `aegis-claim hero=death_prophet ... why=most-kills
-- ... dist=447` while Earthshaker (193), Windrunner (204) and Keeper of the Light (274) stood closer and stepped away
-- (`aegis-guard`); Puck blinked in at t=2259 and had the Aegis by t=2262 (`aegis-taken hero=none claimer=death_prophet
-- lost=yes`).
-- Settled from the code, inside that decision:
--   an enemy hero seen   alive and in sight within CONTEST_RADIUS of the Aegis, now or in the last CONTEST_SECONDS
--                        (item.lua AegisContestEnemy; the sighting is kept for the team)
--   disabled             the claim rule's pick is in a cyclone, stunned, hexed, rooted or asleep (item.lua
--                        AegisDisabledWhy); a silence does not count
--   with a free slot     canTake (a main slot for it: free, or made by putting a main item aside; 7.42 items.txt,
--                        item_aegis, AllowedInBackpack 0) and not bagFull (Item.RoshanHasRoom, the room check: any
--                        free slot of the nine, so what is put aside has a slot to come back to)
--   the nearest ally     a bot, alive, not released before, not disabled, not in retreat mode (its retreat walks it
--                        away, and it puts nothing aside for the Aegis then), within NEAR; by its distance to the
--                        Aegis, then the lower player ID
-- The claimer so far counts: while it can take it, it keeps the claim unless the nearest is more than CONTEST_STEP
-- nearer, so two allies at about the same distance do not swap the claim every think. Low HP alone bars nobody: the
-- decision names no HP, so a claimer under LEAVE_HP that stays keeps the claim in a contest while it is the nearest.
-- Not covered by the decision and left to the claim rule (asked, each with this default):
--   a human's first go (HUMAN_TAKER_WAIT) holds in a contest too;
--   a pick whose nine slots are full keeps the claim while no ally with a free slot is nearer than it (the claim
--   only moves towards the Aegis: such a pick still takes it by putting an item on the ground).
RoshanDropRules.CONTEST_RADIUS = 1200
-- Judgement values, not game data. The seconds: an enemy that blinks or steps into the fog still counts. The step:
-- half a second of walking, and what the stuck check of item.lua counts as progress.
RoshanDropRules.CONTEST_SECONDS = 3
RoshanDropRules.CONTEST_STEP = 150
-- A cyclone the hero may be in (Eul's Scepter or Wind Waker, its own or another hero's): the two names the game
-- prints for one. The cyclone tracker of ability_item_usage_generic.lua (CYCLONE_MODIFIERS there) printed, in games
-- 240-246, 122 `cyclone-end mod=modifier_eul_cyclone held=2.5` lines (game 245, t=2262 is one) and 25 `cyclone-end
-- mod=modifier_wind_waker held=2.5` lines. Its third name, "modifier_item_wind_waker", was on none of them, so it is
-- left out here: what it stands for is not known, and a name that a Wind Waker holder carried all the time would keep
-- that hero off the Aegis. 7.42 items.txt: item_cyclone and item_wind_waker, cyclone_duration 2.5.
RoshanDropRules.CYCLONE_MODIFIERS = { "modifier_eul_cyclone", "modifier_wind_waker" }

-- Can this candidate take the Aegis now, in a contest? excluded: { [id] = true } released claimers (may be nil).
function RoshanDropRules.ContestCanTake(c, excluded)
	return not c.human
		and c.alive
		and c.canTake
		and c.bagFull ~= true
		and not (excluded ~= nil and excluded[c.id])
		and not c.disabled
		and not c.retreating
		and (c.dist or math.huge) <= RoshanDropRules.NEAR
end

-- a is nearer to the Aegis than b (both passed ContestCanTake, so both have a distance); a tie goes to the lower ID.
local function Nearer(a, b)
	if a.dist ~= b.dist then
		return a.dist < b.dist
	end
	return (a.id or 99) < (b.id or 99)
end

-- In a contest a taker with a free main slot goes before one that has to put an item aside first, when it is at most
-- CONTEST_STEP further from the Aegis (#119 item 9, game 374, t=2213-2214): Riki had the claim (most kills, 184 from
-- the Aegis, no free main slot: two room drops) and Beastmaster, about as near with a free main slot, took
-- it through Valve's item mode a second later (`[SHy-RETREAT] beastmaster aegis-stay ... mode=21`, then `aegis-taken
-- hero=beastmaster claimer=riki match=no`). An enemy hero was in sight of the allies at the pit, so none of them
-- stepped out (item.lua RoshanGuardSpot), and the engine's item mode gives the Aegis to the first hero there with a
-- main slot for it (7.42 items.txt, item_aegis: AllowedInBackpack 0). The reason is that: with the guard off the engine
-- hands the Aegis to the free-slot hero, so the claim names him and the other one drops nothing for an Aegis he loses.
-- Not time: claim to aegis-taken in games 300-413, 150-300 from the Aegis, took 1.39 s with a free main slot (n=31) and
-- 1.61 s without (n=196), so putting items aside costs about 0.2-0.3 s, less than the 150 of walking (about 0.45 s).
-- 150 is CONTEST_STEP, kept as it is (decision D11b, 2027-01-02: no wider allowance). True: a goes before b for that
-- reason (both passed ContestCanTake).
function RoshanDropRules.FreeSlotFirst(a, b)
	return a ~= nil
		and b ~= nil
		and a ~= b
		and a.freeSlot == true
		and b.freeSlot ~= true
		and (a.dist or math.huge) - (b.dist or math.huge) <= RoshanDropRules.CONTEST_STEP
end

-- Who takes the Aegis: the claim rule (ClaimByRule above: cands, o and what it returns), with the contest on top.
-- For the contest a cands entry also carries disabled (what holds the hero now: "cyclone", "stun", "hex", "root" or
-- "sleep"; nil when it can act), and o carries contest (true while an enemy hero was seen within CONTEST_RADIUS of the
-- Aegis in the last CONTEST_SECONDS, or a disabled claimer lost the claim in that time). The contest only acts when
-- another ally can take it (ContestCanTake) and is nearer; otherwise the claim rule's answer stands. Its answers:
--   contest    an ally that can take it is nearer than the claim rule's pick: it takes the claim. Third value
--              "contest", fourth the claimer so far (nil: there was none). Bars nobody: the caller does not exclude
--              the one that lost the claim, so it takes the claim back when it is the nearest by CONTEST_STEP again.
--   disabled   the claim rule's pick is disabled: the nearest that can take it does. Third value what holds the pick
--              (its `disabled`), fourth the pick's entry. Bars nobody either.
--   handover   the claim rule hands the claim over (the claimer so far has to leave) and another ally than its
--              successor is the nearest: that one takes over. The caller excludes the old claimer as before.
--   kept       the claimer so far can take it and the nearest is not more than CONTEST_STEP nearer.
-- "The nearest" in a contest: the nearest taker, or a taker with a free main slot at most CONTEST_STEP further when the
-- nearest has to put an item aside (FreeSlotFirst). Against such a taker, neither the pick's own walk nor `kept` holds
-- the claim for a pick or claimer that has to put an item aside, unless the pick's nine slots are full (it keeps the
-- claim while no ally is nearer).
-- The fifth value (the offlaner a far underfarmed hand-over skipped, ClaimByRule) comes only with the claim rule's own
-- pick; a contest answer drops it.
function RoshanDropRules.AegisClaimer(cands, o)
	o = o or {}
	local pick, why, leaving, passed, skipped = ClaimByRule(cands, o)
	if pick == nil or pick.human then
		return pick, why, leaving, passed, skipped
	end
	local held = pick.disabled or nil
	if not o.contest and held == nil then
		return pick, why, leaving, passed, skipped
	end
	local current, nearest = nil, nil
	for _, c in ipairs(cands) do
		if o.current ~= nil and c.id == o.current then
			current = c
		end
		if RoshanDropRules.ContestCanTake(c, o.excluded) and (nearest == nil or Nearer(c, nearest)) then
			nearest = c
		end
	end
	-- A taker with a free main slot about as near goes before a nearest that has to put an item aside.
	local free = nil
	for _, c in ipairs(cands) do
		if
			c.freeSlot == true
			and RoshanDropRules.ContestCanTake(c, o.excluded)
			and (free == nil or Nearer(c, free))
		then
			free = c
		end
	end
	if RoshanDropRules.FreeSlotFirst(free, nearest) then
		nearest = free
	end
	if nearest == nil or nearest == pick then
		return pick, why, leaving, passed, skipped
	end
	-- The pick goes for it itself (it is only left out of the takers for a full bag, or it ties with the nearest):
	-- the claim does not move away from the Aegis. Unless a taker with a free main slot goes first (FreeSlotFirst) and
	-- the pick has room for what it puts aside; a pick whose nine slots are full keeps the claim until an ally is
	-- nearer (the 2026-12-25 default, above).
	if
		held == nil
		and not pick.retreating
		and nearest.dist >= (pick.dist or math.huge)
		and not (pick.bagFull ~= true and RoshanDropRules.FreeSlotFirst(nearest, pick))
	then
		return pick, why, leaving, passed, skipped
	end
	if
		current ~= nil
		and RoshanDropRules.ContestCanTake(current, o.excluded)
		and current.dist - nearest.dist <= RoshanDropRules.CONTEST_STEP
		and not RoshanDropRules.FreeSlotFirst(nearest, current)
	then
		return current, "kept"
	end
	if why == "handover" then
		return nearest, "handover", leaving
	end
	if held ~= nil then
		return nearest, "disabled", held, pick
	end
	local loser = current ~= nil and current.alive and not current.human and current or nil
	return nearest, "contest", "contest", loser
end

-- items: the six main slots, { slot, name, cost, keep } for each filled one (keep: an item the bag code never
-- moves out, e.g. Black King Bar, Gem, wards, Divine Rapier). Returns the entry to put aside so the Aegis fits:
-- the cheapest that is not a keep item, else the cheapest keep item; never one that can't be dropped. nil when
-- a main slot is free (nothing to put aside) or every item is undroppable.
function RoshanDropRules.AsideItem(items)
	local filled = 0
	local best = nil
	for _, it in ipairs(items) do
		filled = filled + 1
		if not RoshanDropRules.UNDROPPABLE[it.name] then
			local itKeep, bestKeep = it.keep == true, best ~= nil and best.keep == true
			local cost, bestCost = it.cost or 0, best ~= nil and (best.cost or 0) or 0
			if
				best == nil
				or (bestKeep and not itKeep)
				or (bestKeep == itKeep and (cost < bestCost or (cost == bestCost and it.slot < best.slot)))
			then
				best = it
			end
		end
	end
	if filled < 6 then
		return nil
	end
	return best
end

-- Which items put down for a Roshan item come back, once the bot fetches them (#15, game 128, 44:09-44:49: Sniper
-- took the Aegis with all nine slots full, the refill chain put four items down, three came back and the Magic Wand
-- could not fit; he sent a pick-up order every think for 29 s, "Can't pick up item, no room", and stood still until
-- the 30 s timeout). A bag that is full when the chain starts always leaves one item behind: it has to be the
-- cheapest, and it is let go at once instead of after 30 s.
-- waiting: the items on the ground, { cost = } each (other fields kept); free: empty slots 0-8; spares: the costs of
-- the backpack items that may be left on the ground to make room (Item's RoshanFetchRoom). Room is free + #spares:
-- the dearest items of both sets fit (a spare before a waiting item of the same cost), the rest stay down.
-- Returns fetch (the waiting items that fit, dearest first) and leave (the waiting items that don't).
function RoshanDropRules.FetchPlan(waiting, free, spares)
	local pool = {}
	for index, it in ipairs(waiting or {}) do
		pool[#pool + 1] = { cost = it.cost or 0, waiting = it, order = index }
	end
	for index, cost in ipairs(spares or {}) do
		pool[#pool + 1] = { cost = cost or 0, order = index }
	end
	table.sort(pool, function(a, b)
		if a.cost ~= b.cost then
			return a.cost > b.cost
		end
		if (a.waiting == nil) ~= (b.waiting == nil) then
			return a.waiting == nil
		end
		return a.order < b.order
	end)
	local room = math.max(0, free or 0) + #(spares or {})
	local fetch, leave = {}, {}
	for rank, it in ipairs(pool) do
		if it.waiting ~= nil then
			if rank <= room then
				fetch[#fetch + 1] = it.waiting
			else
				leave[#leave + 1] = it.waiting
			end
		end
	end
	return fetch, leave
end

-- Match 9142687804 ~43:25: the claimer dropped staff_of_wizardry for the Aegis, the drop never landed (still in a
-- main slot), and within 1s RoshanReturnTarget treated it as picked-up why=gone; RoshanRestoreDue then cleared the
-- aside with already-main hadAegis=no, so drop-again never ran and the Aegis was lost. Hold completing an Aegis
-- aside/return until the bot has held the Aegis, or the Aegis is confirmed gone and the claim is no longer pending.
-- o: { forAegis, hadAegis, slot (-1 absent, 0-5 main, 6+ pack), aegisOnGround, claiming }.
-- Returns "still-held" | "await-aegis" to keep the entry, or nil to allow the normal done path.
function RoshanDropRules.AsideHoldWhy(o)
	o = o or {}
	if not o.forAegis or o.hadAegis then
		return nil
	end
	local slot = o.slot or -1
	if (o.aegisOnGround or o.claiming) and slot >= 0 and slot <= 5 then
		return "still-held"
	end
	if o.aegisOnGround or o.claiming then
		return "await-aegis"
	end
	return nil
end

-- The items a bot put aside for the Aegis: bot._roshAside = { { name, at, hadAegis }, ... } in drop order, nil when
-- empty. One record per item: games 256 (t=4926, Travel Boots then Manta) and 264 (t=2487, Quelling Blade then Power
-- Treads) put two main items down for one Aegis (an engine-moved backpack item that may not go down refilled the
-- slot), and the single record kept only the second, so the first never got an aegis-restore / aegis-aside-clear
-- line and stayed in the backpack. A second drop of the same item replaces its record. Returns the list.
function RoshanDropRules.AsideAdd(list, name, at)
	list = list or {}
	for index = #list, 1, -1 do
		if list[index].name == name then
			table.remove(list, index)
		end
	end
	list[#list + 1] = { name = name, at = at }
	return list
end

-- The list without the record for name, or nil once it is empty.
function RoshanDropRules.AsideRemove(list, name)
	if list == nil then
		return nil
	end
	for index = #list, 1, -1 do
		if list[index].name == name then
			table.remove(list, index)
		end
	end
	return #list > 0 and list or nil
end

-- The record of the last item put aside (the current Aegis claim's), or nil. The hold and drop-again read its
-- hadAegis: an older record (an item still waiting from an earlier Aegis) must not end the hold for this one.
function RoshanDropRules.AsideNewest(list)
	local newest = nil
	for _, record in ipairs(list or {}) do
		if newest == nil or (record.at or 0) >= (newest.at or 0) then
			newest = record
		end
	end
	return newest
end

-- Game 215, 77:04 and 63:44: two bots put down a Magic Wand next to each other at the pit (one for a Cheese, one for
-- the Aegis). The fetch matched the ground by name and place only, so Techies picked up Bloodseeker's Wand as well as
-- his own (`drop-foreign item=item_magic_wand owner=bloodseeker slot=8`), and Bloodseeker's was lost
-- (`room lost magic_wand why=no-room`). A ground item is this bot's to fetch when it is the very handle it put down,
-- or its owner is this bot or unknown; another player's item of the same name is left alone.
-- o: { sameHandle, ownerPid (number or nil), botPid }.
function RoshanDropRules.OwnDrop(o)
	o = o or {}
	if o.sameHandle then
		return true
	end
	if type(o.ownerPid) ~= "number" or type(o.botPid) ~= "number" or o.ownerPid < 0 then
		return true
	end
	return o.ownerPid == o.botPid
end

-- Is an item put down at the pit back in the bag? By count, not by name: a bot that still holds (or picked up)
-- another copy of that name read "back" while its own lay on the ground (game 215, Techies' two Wands).
-- countBefore: copies of the name in slots 0-8 before the drop (nil reads as 1); countNow: copies now.
function RoshanDropRules.BackInBag(countBefore, countNow)
	return (countNow or 0) >= math.max(1, countBefore or 1)
end

-- Who takes a Cheese or a Refresher Shard: 1 a core with a free main slot, 2 a support with one, 3 anyone with a
-- full main row (an item goes down for it), 4 last: the Aegis holder or a bot with items still on the ground from
-- the put-aside (game 215, 77:07-77:12: Bloodseeker took the Aegis, then the Shard and the Cheese, put down Blade
-- Mail and Sange and Yasha for them, and lost his Wand: four items shuffled in 12 s).
-- o: { mainFree (bool), pos (1-5), busy (bool), madeRoom (bool) }. madeRoom: the bot already put an item down for
-- this very item, so it counts as a free main slot (the room is on its way) and a full-row ally does not take the
-- claim over in the meantime (live game 2026-12-24, see BusyFor).
function RoshanDropRules.ConsumableTier(o)
	o = o or {}
	if not (o.mainFree or o.madeRoom) then
		return o.busy and 4 or 3
	end
	return (o.pos or 3) <= 3 and 1 or 2
end

-- Is a bot busy (ConsumableTier) for this Roshan item? Only a put-aside made for something else counts. Live game
-- 2026-12-24 (build e2219b5): the bot that had just put an item down for a Cheese or Shard read as busy for that same
-- item while its main row still read full (the drop had not landed, or the engine had moved a backpack item into the
-- freed slot), so tier 4. An ally with a full main row up to 4000 away won the claim (Puck, about 3900 from the pit at
-- t=3840). The bot then took its item back (`room picked-up ... why=gone`) and put it down again 3 s later: Techies 4
-- times while Roshan hit him (t=3837-3847), Primal Beast 36 times (t=4070-4175).
-- forItems: per put-aside entry of the bot, the Roshan item it was made for ("-": an entry for none, e.g. a backpack
-- move). The Aegis holder stays busy through ConsumableTier's caller.
function RoshanDropRules.BusyFor(forItems, itemName)
	for _, forItem in ipairs(forItems or {}) do
		if forItem ~= itemName then
			return true
		end
	end
	return false
end

-- An item put down at the pit is not lost to a fight (maintainer, 2026-12-23: "user may drop items in roshan pit to
-- free slot. they don't take their dropped items later. when they fight and aegis used, they'll essentially lose
-- their item and never take back or buy again"). Games 227-236: 15 of 15 pit drops came back within 1-3 s; the loss
-- is a fight, a death or a walk away between the drop and the pick-up, after which the item was forgotten (room lost
-- why=timeout / too-far). Such an item is now remembered with its spot until it is back: fetched when it is safe and
-- near, or bought again once the spot is in sight and the item is not on the ground.
-- Ground items: the 7.42 items.txt has no lifetime for an ordinary item on the ground (only the Madstone bundle has a
-- die_time); whether one can be destroyed or taken by an enemy is unverified, so "gone" is read from the ground.
-- Not called for an item left because it can't fit back (why=no-room): the bag holds dearer items then.
RoshanDropRules.LOST_FETCH_RANGE = 3000
RoshanDropRules.LOST_FETCH_HP = 0.5
RoshanDropRules.LOST_SAFE_RADIUS = 1600
-- Bought again only after it was seen missing this long: games 083 and 206 had the item back in the bag a second or
-- two after `room lost ... why=gone`, and in games 133, 136 and 215 an ally's item mode took it and put it down
-- again within a few seconds (`drop-foreign ... owner=<the hero>`).
RoshanDropRules.LOST_REBUY_WAIT = 15
RoshanDropRules.LOST_MAX = 6
-- A walk back that has not got the item after this long is given up for LOST_FETCH_BACKOFF (the old return window
-- ended at 30 s for the same reason: game 128, a pick-up order the engine refused every think), at most
-- LOST_FETCH_GIVEUPS times; the item is still remembered (seen gone: bought again).
RoshanDropRules.LOST_FETCH_SECONDS = 20
RoshanDropRules.LOST_FETCH_BACKOFF = 60
RoshanDropRules.LOST_FETCH_GIVEUPS = 3
-- Not bought again: used up anyway, or sold by the full-bag rules before long (the starting consumables).
RoshanDropRules.NO_REBUY = {
	item_tango = true,
	item_tango_single = true,
	item_clarity = true,
	item_flask = true,
	item_faerie_fire = true,
	item_enchanted_mango = true,
	item_branches = true,
	item_ward_observer = true,
	item_ward_sentry = true,
	item_ward_dispenser = true,
	item_smoke_of_deceit = true,
	item_dust = true,
	item_tpscroll = true,
	item_blood_grenade = true,
}

-- Is it safe to walk back for a remembered item? Returns nil (go) or why not.
-- o: { alive, hp (0-1), retreating, hit (hit by a hero in the last 3 s), enemiesNearBot, enemiesNearSpot,
-- roshan (RoshanDanger at the item's spot, or nil) }.
function RoshanDropRules.LostFetchBlock(o)
	o = o or {}
	if not o.alive then
		return "dead"
	end
	if o.retreating then
		return "retreat"
	end
	if o.roshan ~= nil then
		return "roshan"
	end
	if (o.hp or 0) < RoshanDropRules.LOST_FETCH_HP then
		return "hp"
	end
	if o.hit then
		return "hit"
	end
	if (o.enemiesNearBot or 0) > 0 or (o.enemiesNearSpot or 0) > 0 then
		return "enemies"
	end
	return nil
end

-- The next step for a remembered item.
-- o: { back (in the bag again), onGround (on the ground: at its spot, or its own handle / owner anywhere),
-- seenMissingFor (seconds since the spot was seen in sight without it; nil: never seen so, e.g. in the fog),
-- dist (bot to the item), block (LostFetchBlock), room (a free slot 0-8), fetchBlocked (a walk given up lately) }.
-- Returns "back" | "fetch" | "gone" | "wait".
function RoshanDropRules.LostStep(o)
	o = o or {}
	if o.back then
		return "back"
	end
	if o.onGround then
		if
			o.block == nil
			and o.room
			and not o.fetchBlocked
			and (o.dist or math.huge) <= RoshanDropRules.LOST_FETCH_RANGE
		then
			return "fetch"
		end
		return "wait"
	end
	if o.seenMissingFor ~= nil and o.seenMissingFor >= RoshanDropRules.LOST_REBUY_WAIT then
		return "gone"
	end
	return "wait"
end

-- Is a gone item bought again? A shop item (cost > 0) that is not a consumable and can be dropped (an undroppable
-- one was never put down). partOfCurrent: it is a part of the item being bought; the purchase think's rebuild
-- re-buys a missing part of that item by itself, so a rebuy would buy it twice.
function RoshanDropRules.Rebuyable(name, cost, partOfCurrent)
	return type(name) == "string"
		and (cost or 0) > 0
		and not partOfCurrent
		and not RoshanDropRules.NO_REBUY[name]
		and not RoshanDropRules.UNDROPPABLE[name]
end

-- Where the item goes in the bot's purchase list (purchaseListInReverseOrder: the last entry is bought next, and it
-- is popped when bought). While an item is being bought (it is the last entry), the rebuy goes just below it, so the
-- pop takes the item it should; otherwise it goes on top and is bought next.
function RoshanDropRules.RebuyIndex(listLen, buying)
	listLen = listLen or 0
	if buying and listLen >= 1 then
		return listLen
	end
	return listLen + 1
end

-- A live Roshan at a pit item (live game 2026-12-24, build e2219b5, t=3837-3847): Techies peeked, saw Roshan alive,
-- and stayed in the pit for a Cheese / Shard left from the t=3281 kill, putting his Wand down four times while Roshan
-- hit him (`[SHy-RETREAT] roshan-aggro`, `rosh-leave why=danger hp=0.23`). Team roam's 1.02 for the put-aside item
-- outbid retreat's 0.96, and he died at t=3847. No room drop, no walk to a pit item and no desire for it while:
--   hit:  a visible Roshan targeted the bot in the last ROSH_HIT_HOLD seconds, with no Roshan kill since;
--   near: a visible, alive Roshan is within ROSH_NEAR of the bot or of the item;
--   seen: Roshan was seen alive within ROSH_NEAR of the item, with no kill and no day/night change since: a bot that
--         saw him and stepped back would otherwise walk in again as soon as he is out of sight. He moves between his
--         two lairs at the day/night change after 15:00 (Fu.GetCurrentRoshanLocation), which ends the sighting.
-- The Aegis is never asked: it lies only at a kill, and the kill time read lags the drop by a frame (t=3281:
-- `room dropped` printed before `kill-time`). The distances are judgement values, not game data.
-- o: { hitAgo, visible (a live Roshan in sight), distBot, distSpot, seenAgo, seenSameHalf (no day/night change
-- since the sighting), seenDistSpot } (nil: unknown).
-- Returns "hit" | "near" | "seen" | nil.
RoshanDropRules.ROSH_NEAR = 1000
RoshanDropRules.ROSH_HIT_HOLD = 2
function RoshanDropRules.RoshanDanger(o)
	o = o or {}
	if o.hitAgo ~= nil and o.hitAgo >= 0 and o.hitAgo <= RoshanDropRules.ROSH_HIT_HOLD then
		return "hit"
	end
	local near = RoshanDropRules.ROSH_NEAR
	if o.visible and ((o.distBot or math.huge) <= near or (o.distSpot or math.huge) <= near) then
		return "near"
	end
	if (o.seenAgo or -1) >= 0 and o.seenSameHalf and (o.seenDistSpot or math.huge) <= near then
		return "seen"
	end
	return nil
end

-- Room drops for one Cheese or Shard before the bot gives it up for GIVE_UP_SECONDS (`room give-up why=loop`), so
-- the claim passes on. A try is a fresh drop or a drop-again of an item still held; a drop-again of a backpack item
-- the engine moved into the freed slot (why=refilled) is progress, not a try: Primal Beast's only success in the
-- live game was such a chain (t=4175-4181: Splintmail, Chasm Stone, Wand, then the Shard).
RoshanDropRules.DROP_TRIES = 2
RoshanDropRules.GIVE_UP_SECONDS = 60
function RoshanDropRules.LoopGiveUp(tries)
	return (tries or 0) >= RoshanDropRules.DROP_TRIES
end

-- How far a bot walks to a Banner, Cheese or Refresher Shard it claims (Item's RoshanDropRange; the Aegis: KEEP).
RoshanDropRules.WALK_RANGE = 4500

-- The pick-up after a room drop for a Cheese or Shard holds the bot above push and attack (game 244, t=3146:
-- Bloodseeker put his Wraith Band down at dist=0 for the Refresher Shard, was 1,400 away in attack mode within 6 s
-- (`[SHy-DEATH] ... mode=attack/1.35`), and the Shard lay in the pit for 129 s). Valve's attack mode bid up to 1.35
-- there (1.60 in recent logs), above team roam's 1.02, and that mode can't be held from Lua. So the hold bids
-- HOLD_ABOVE over the highest attack or push desire seen as the active mode during the hold (top), at least base.
-- It never takes a win from retreat: no hold while retreat is the active mode, while retreat bids base or more (a
-- strong retreat: over-evasive 1.10, 1.25), or while retreat bids more than both top and the bot's own desire
-- without the hold (normal), i.e. retreat would have won anyway. Bounded: HOLD_SECONDS after the last room drop,
-- only while the Roshan item or the bot's own put-down item lies within DROP_RANGE, not under LEAVE_HP, not with a
-- live Roshan at it. HOLD_SECONDS and HOLD_ABOVE are judgement values, not game data.
-- o: { since (s since the last room drop), near (an item to pick up within DROP_RANGE), roshan (RoshanDanger why or
-- nil), hp (0-1), retreating (the active mode is retreat), retreatDesire (retreat's last desire, nil: not read),
-- top (highest attack / push desire seen this hold, 0: none), normal (the desire without the hold), base,
-- onGround (the Roshan item is still on the ground, anywhere) }.
-- Returns desire, nil or nil, why ("timeout" | "done" | "far" | "roshan" | "hp" | "retreat"). "far": nothing to pick
-- up within DROP_RANGE while the Roshan item still lies on the ground, i.e. the bot walked off it (headless game 305,
-- t=3369-3370: Bloodseeker's hold ended as "done", took=no, with the Cheese still in the pit).
RoshanDropRules.HOLD_SECONDS = 3
RoshanDropRules.HOLD_ABOVE = 0.05
function RoshanDropRules.PickupHold(o)
	o = o or {}
	if (o.since or math.huge) > RoshanDropRules.HOLD_SECONDS then
		return nil, "timeout"
	end
	if not o.near then
		return nil, o.onGround and "far" or "done"
	end
	if o.roshan ~= nil then
		return nil, "roshan"
	end
	if (o.hp or 0) < RoshanDropRules.LEAVE_HP then
		return nil, "hp"
	end
	local base = o.base or 1.02
	local top = o.top or 0
	local retreat = o.retreatDesire or 0
	if o.retreating or retreat >= base or retreat > math.max(top, o.normal or 0) then
		return nil, "retreat"
	end
	return math.max(base, top + RoshanDropRules.HOLD_ABOVE), nil
end

-- The room drop's order was replaced before it landed: the bot walked DROP_REPLACED_MOVE or more from where it put the
-- item down (a drop at its own feet does not move it). Headless game 305, t=3369: Bloodseeker put his Blade Mail down
-- for the Cheese in team roam (1.02); Valve's attack mode (1.14) won the next think, before the hold had seen its
-- desire, and its chase order replaced the drop. Back in team roam at 1.19, the 3 s wait for the drop issued no order,
-- so he went on walking after Techies, was more than DROP_RANGE from the Cheese 0.9 s later (hold-end), and the
-- Blade Mail never left his bag (`room picked-up blade_mail why=still-held`). Then the wait ends at once and the same
-- item goes down again (drop-again why=still-held), which also stops the walk. 100 is a judgement value: above a
-- standing hero's own jitter, well inside DROP_RANGE. moved: distance from the drop spot, nil: unknown.
RoshanDropRules.DROP_REPLACED_MOVE = 100
function RoshanDropRules.DropOrderReplaced(moved)
	return moved ~= nil and moved >= RoshanDropRules.DROP_REPLACED_MOVE
end

-- A bot with all nine slots full near a Cheese or Shard passes it on (`room pass`). Game 244, t=3200: Techies passed
-- the Refresher Shard and no ally took it (Bloodseeker, Puck and Wisp were dead or far); he took it himself at
-- t=3275, once a slot had come free. When no ally takes it (none can, or the one that would is beyond WALK_RANGE and
-- never walks to it), the passer makes room itself: it leaves its cheapest backpack item worth less than the
-- Roshan item on the ground (remembered, fetched once a slot is free, like any item put down at the pit), then makes
-- room as usual. SELF_ROOM_MAX_COST: the ItemCost of item_cheese and item_refresher_shard (1000 each, 7.42
-- scripts/npc/items.txt). An item of unknown value (cost 0, e.g. a neutral item) is never left.
-- o: { takerDist (the ally that would take it: its distance; nil: none), spare (a spare to leave, see SelfRoomSpare) }.
-- Returns self (bool), why ("taker" | "no-spare" | "no-taker" | "taker-far").
RoshanDropRules.SELF_ROOM_MAX_COST = 1000
function RoshanDropRules.SelfRoom(o)
	o = o or {}
	if o.takerDist ~= nil and o.takerDist <= RoshanDropRules.WALK_RANGE then
		return false, "taker"
	end
	if o.spare == nil then
		return false, "no-spare"
	end
	return true, o.takerDist == nil and "no-taker" or "taker-far"
end
-- A human ally gets the first go at an Aegis, Cheese, Refresher Shard or Banner for HUMAN_TAKER_WAIT seconds after the
-- team first sees it on the ground. After that the claim passes over humans, and so does a full bag's `room pass` (its
-- taker is the claim's winner), so the passer makes room itself instead of leaving the item in the pit. Maintainer
-- (2026-12-24, #119): "lower the timeout from 15s to 5s to prevent snatching". The Aegis had its own wait of 15 s
-- (AEGIS_HUMAN_WAIT in item.lua) until the decision of 2026-12-25 (#119, "apply default answer for open decisions"):
-- Item.AegisClaim asks HumanFirstGo too, so this is the one constant for all four items.
RoshanDropRules.HUMAN_TAKER_WAIT = 5
-- seenAgo: seconds since the team first saw the item on the ground. True while a human still gets the first go.
function RoshanDropRules.HumanFirstGo(seenAgo)
	return (seenAgo or 0) < RoshanDropRules.HUMAN_TAKER_WAIT
end
-- The wait at the Aegis while a human holds its claim (#119; live game 2026-12-27, b1e1ed2, t=2066-2089: the human
-- Largo had the claim (`aegis-claim why=human dist=421`), Invoker, Terrorblade, Earthshaker and Primal Beast stepped out
-- of the pit (`aegis-guard ... dist=117-244`) and went farming at t=2068; nobody of the team saw the pit any more, the
-- claim was worked out again from scratch when Largo came back (t=2078, a second 5 s first go) and Invoker took the
-- Aegis from 2218 away at t=2089, 23 s after the kill). Judgement values, not game data:
--   HUMAN_HOLD_RADIUS  a waiting bot this far from the Aegis or nearer waits (it may have stepped out already);
--   HUMAN_HOLD_DIST    within this it stands where it is (inside the pit it sees the Aegis: from the 1250 of the
--                      guard step outside the pit wall the team did not); further out it walks to HUMAN_HOLD_STEP.
-- Picking an item up takes an order (Action_PickUpItem), and team roam bids 1.02 for the wait, over Valve's item mode
-- (1.00 at Roshan drops), so a bot standing next to the Aegis should not take it by itself. That the 1.02 wins the tie
-- is unverified: the live game shows `[SHy-STUCK] ... mode=team_roam/1.02` at t=2067 with the guards 117-244 from the
-- Aegis and no item mode in their FLIP lines, but those bots were walking away. #119 item 9 (match!=no) catches a bot
-- that takes it.
RoshanDropRules.HUMAN_HOLD_RADIUS = 2000
RoshanDropRules.HUMAN_HOLD_DIST = 600
RoshanDropRules.HUMAN_HOLD_STEP = 450
-- Does this bot wait near the Aegis for the human's first go to end? o: { humanGo (a human holds the claim and his
-- first go runs, or the Aegis went out of sight while he held it), pos, next (the claim line's next=: the rule's
-- taker after him), hp (0-1), dist (to the Aegis) }. The cores wait, and the next taker when that is a support, so the
-- taker is at the Aegis when the 5 s end. Not under LEAVE_HP (an enemy hero near ends it in item.lua RoshanGuardSpot).
-- Returns true, or false and why not: "no-human", "not-core", "low-hp", "far".
function RoshanDropRules.HumanHold(o)
	if not o.humanGo then
		return false, "no-human"
	end
	if (o.pos or 3) > 3 and not o.next then
		return false, "not-core"
	end
	if (o.hp or 1) < RoshanDropRules.LEAVE_HP then
		return false, "low-hp"
	end
	if (o.dist or math.huge) > RoshanDropRules.HUMAN_HOLD_RADIUS then
		return false, "far"
	end
	return true
end
-- How long an Aegis claim is kept while the team does not see the Aegis (GetDroppedItemList holds only what the team
-- sees, docs/BOT_API_RUNTIME.md). The live game 2026-12-27 (b1e1ed2) lost sight of it from about t=2068 to t=2078: the
-- claim was thrown away after 5 s, `aegis-taken hero=none lost=yes` printed at t=2071 with the Aegis still in the pit,
-- and the human got a second first go. Now the claim stays while the Aegis is out of sight, for this long since it was
-- last seen; `lost=yes` only when its spot is in sight and it is not there (or this ran out: `lost=unseen`). How long
-- an Aegis lies on the ground before it goes is not in the game files read for this (unverified): a judgement value,
-- longer than the 40 s the guard keeps away from it (AEGIS_GUARD_SECONDS in item.lua).
RoshanDropRules.AEGIS_UNSEEN_KEEP = 60
-- The Aegis claim state, kept or new? o: { sameSpot (the Aegis lies where the state's did, within 100), unseenFor
-- (seconds since the team last saw it), reported (its aegis-taken line printed) }. True: start a new state.
function RoshanDropRules.AegisNewClaim(o)
	if not o.sameSpot then
		return true
	end
	if (o.unseenFor or 0) <= 5 then
		return false
	end
	return o.reported == true or (o.unseenFor or 0) > RoshanDropRules.AEGIS_UNSEEN_KEEP
end
-- The aegis-taken line, now or not yet? o: { taker (an ally holds it), unseenFor (seconds since the team last saw it on
-- the ground), spotVisible (its spot is in the team's sight now) }. Returns nil (not yet), "taken" or "lost" or "unseen".
function RoshanDropRules.AegisTakenNow(o)
	local unseen = o.unseenFor or 0
	if unseen < 0.5 then
		return nil
	end
	if o.taker then
		return "taken"
	end
	if unseen < 3 then
		return nil
	end
	if o.spotVisible then
		return "lost"
	end
	if unseen > RoshanDropRules.AEGIS_UNSEEN_KEEP then
		return "unseen"
	end
	return nil
end
-- The backpack item a full bag leaves for a Cheese or Shard (SelfRoom), or nil: the cheapest one that can be dropped,
-- is not a keep item and costs more than 0 and less than SELF_ROOM_MAX_COST.
-- spares: { { name, cost, keep (keep item, undroppable or put aside for the Aegis) }, ... }.
function RoshanDropRules.SelfRoomSpare(spares)
	local best = nil
	for _, spare in ipairs(spares or {}) do
		local cost = spare.cost or 0
		if
			not spare.keep
			and cost > 0
			and cost < RoshanDropRules.SELF_ROOM_MAX_COST
			and (best == nil or cost < (best.cost or 0))
		then
			best = spare
		end
	end
	return best
end

-- A backpack move (Item.BackpackMoveDue) waits while the courier carries items for the bot: a delivered item lands in
-- the first free main slot, so the item put down comes back into the backpack. Game 314 (t=2426): Puck put his
-- famango down with mainFree=1, and the Ring of Health on its way since t=2410 (`[SHy-COURIER] deliver ...
-- courierValue=700`) took slot 3 at t=2427: `backpack-move-result ... result=backpack why=gone`. courierValue:
-- bot:GetCourierValue(), the gold value of the items on the courier for this bot. Returns "courier" or nil.
function RoshanDropRules.BackpackMoveWait(courierValue)
	if (courierValue or 0) > 0 then
		return "courier"
	end
	return nil
end

-- A backpack move also waits while the bot is busy with an order of its own: the drop order does not land, or the
-- teleport takes the bot away from the item (#119 item 40). In the logs of games 252-385, 18 of 22 backpack moves that
-- started within 3 s after a TP scroll ended `result=backpack why=still-held` (the fountain TP out: games 349 t=2948,
-- 372 t=1673, 385 t=2775), against 11 of 181 with no TP. Game 341, t=2848: Io's Glimmer Cape hold around the Relocate
-- return sent a move every think (`glimmer-hold ... moves=88`) and the drop never went down either; her next try, at
-- t=2856, landed (`result=main`). o: { channeling (bot:IsChanneling(): a TP scroll), casting (IsUsingAbility or
-- IsCastingAbility), castHold (a hero file's cast hold is on, bot._castHoldUntil: its own orders go out every think),
-- teleporting (modifier_teleporting), relocate (modifier_wisp_relocate_return: Io goes back within 12 s,
-- relocate_rules.lua) }. Returns "channel", "cast", "cast-hold", "teleport", "relocate" or nil (not busy).
function RoshanDropRules.BackpackMoveBusy(o)
	o = o or {}
	if o.channeling then
		return "channel"
	end
	if o.teleporting then
		return "teleport"
	end
	if o.castHold then
		return "cast-hold"
	end
	if o.casting then
		return "cast"
	end
	if o.relocate then
		return "relocate"
	end
	return nil
end

return RoshanDropRules
