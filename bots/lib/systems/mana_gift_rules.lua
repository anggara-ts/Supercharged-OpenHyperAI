-- Lion gives mana (#48, from game 249): Mana Drain on an ally fills the ally's mana. Pure rules;
-- bots/heroes/hero_lion.lua reads the units, gives the order and logs it ([SHy-LION] mana-gift / mana-gift-skip /
-- mana-gift-end).
--
-- Maintainer, 2026-12-25: "lion only to gift mana to low mana ally, when the surrounding is safe and not in any urgency."
-- and "we can't "bound" them to lion with mana drain, as it may mess with the positioning or their action". So the ally is
-- never told to stay: Lion picks one who already stands still close to him, in peace. Game 251: three of four gifts broke
-- after 0.5 to 1.5 s, two of them with the ally 750 to 800 away at the start.
-- Game 252, 44:13 (maintainer: "i'm low on mana and near lion. he ignored me not giving mana"): Lion had 1004 of 1378, Sniper
-- 369 of 1443. He used to give only from 80% of his mana on, a number of ours; 37 of that game's 58 skips were that bar.
-- Now he keeps what his two disables cost. Finger of Death (600 at level 3) is not kept: with it he would need 91% at level 18.
-- A human may walk (maintainer, 2026-12-25: "yes when walking nearby. the mana gift won't break as long as inside the
-- range"): he sees the beam and can stop. At most START_RANGE away he has 500 of room, 1.5 s when he walks straight away.
-- If he walks out of it anyway, Lion waits RETRY_SECONDS (WalkedOff). A bot cannot be told to stop, so it has to stand.
--
-- Game file npc_dota_hero_lion.txt (2026-12-11), lion_mana_drain: ally_pct 50 of mana_per_second 20 / 40 / 60 / 120,
-- duration 5, AbilityCastRange 850, break_distance 1100 (Shard +200). It lists only enemies as the spell's target team,
-- but the spell's text names allies (abilities_english.txt: "Can target allies to give them mana and movement speed") and
-- game 251 took all four orders. MAX_FAILS stays as the guard: a refused order would be sent again on every think.
local ManaGiftRules = {}

-- Choices, not game data.
ManaGiftRules.MAX_ALLY = 0.5 -- an ally under this mana share is low
ManaGiftRules.MIN_AMOUNT = 100 -- mana of one whole channel (level 1 gives 50 for 5 s of standing still)
ManaGiftRules.START_RANGE = 600 -- the ally is this near when a gift starts: 500 of room until the channel breaks
ManaGiftRules.STILL_SECONDS = 2 -- and has stood still this long ...
ManaGiftRules.STILL_DISTANCE = 100 -- ... within this distance of one spot
ManaGiftRules.LOOK_SECONDS = 0.5 -- he looks for an ally, and at where they stand, at most this often
ManaGiftRules.LOOK_GAP = 1.2 -- after a longer pause between two looks at an ally the count starts again
ManaGiftRules.SAFE_RANGE = 2000 -- no enemy hero this near to Lion or to the ally ...
ManaGiftRules.TOWER_RANGE = 1600 -- ... or this near to a tower of ours near them ...
ManaGiftRules.SEEN_SECONDS = 8 -- ... in sight now, or lost from sight there this recently
ManaGiftRules.HIT_SECONDS = 5 -- no hero hit Lion or the ally in this time
ManaGiftRules.STOP_RANGE = 1200 -- a real enemy hero this near to Lion or to the ally ends a gift
ManaGiftRules.FULL = 0.95 -- the ally needs no more
ManaGiftRules.START_SECONDS = 1.5 -- an order without a channel by then failed (cast point 0.3 s, and the turn)
ManaGiftRules.FAIL_ORDERS = 5 -- fewer orders than this in that time: something else took over, not a refusal
ManaGiftRules.RETRY_SECONDS = 20 -- the pause after a gift that never channelled, or that a walking human left
ManaGiftRules.MAX_FAILS = 2 -- refused gifts after which he stops for the game
ManaGiftRules.SKIP_LOG_SECONDS = 10 -- one mana-gift-skip line in this time

-- A think sees the channel start and end a little late.
local TIME_SLACK = 0.4
local RANGE_SLACK = 100

-- The mana one whole channel gives an ally.
function ManaGiftRules.Amount(manaPerSecond, allyPct, duration)
	return (manaPerSecond or 0) * (allyPct or 0) / 100 * (duration or 0)
end

-- The allies who are low on mana, emptiest first: a share under MAX_ALLY, and the whole gift fits into the empty part.
-- allies: a list of { mana, maxMana, ... }.
function ManaGiftRules.LowAllies(allies, amount)
	local low = {}
	for _, ally in ipairs(allies or {}) do
		if
			ally.maxMana > 0
			and ally.mana / ally.maxMana < ManaGiftRules.MAX_ALLY
			and ally.maxMana - ally.mana >= (amount or 0)
		then
			low[#low + 1] = ally
		end
	end
	table.sort(low, function(a, b)
		return a.mana / a.maxMana < b.mana / b.maxMana
	end)
	return low
end

-- How long an ally has stood still, and how long he has been watched without a gap (seconds). tracks: a table the caller
-- keeps, one entry per ally: { x, y (the spot he is measured from), since (when he got there), from (when this watch
-- began), at (the last look) }.
function ManaGiftRules.Stand(tracks, key, x, y, now)
	local track = tracks[key]
	if track == nil or now < track.at or now - track.at > ManaGiftRules.LOOK_GAP then
		track = { x = x, y = y, since = now, from = now }
		tracks[key] = track
	elseif (x - track.x) ^ 2 + (y - track.y) ^ 2 >= ManaGiftRules.STILL_DISTANCE ^ 2 then
		track.x, track.y, track.since = x, y, now
	end
	track.at = now
	return now - track.since, now - track.from
end

-- Why Lion has nothing to give, or nil. o:
--   fails       refused gifts this game (ManaGiftRules.Refused)
--   wait        seconds left of the pause after a gift that never channelled
--   own         his mana
--   keep        what Earth Spike and Hex cost now: he has that much left after the gift
--   amount      ManaGiftRules.Amount (what he pays, too: game 249, 5 s at level 2: ally +117, Lion -83, both with regen)
function ManaGiftRules.OwnWhy(o)
	if (o.fails or 0) >= ManaGiftRules.MAX_FAILS then
		return "refused"
	end
	if (o.wait or 0) > 0 then
		return "wait"
	end
	if (o.own or 0) - (o.amount or 0) < (o.keep or 0) then
		return "own-mana"
	end
	if (o.amount or 0) < ManaGiftRules.MIN_AMOUNT then
		return "small"
	end
	return nil
end

-- What a hero is at that comes before mana, or nil. o: true for each of these. order: he carries out a human's order or
-- backs off from a danger ping; roshan: the take has begun; roam: a team roam with a target. Laning, farming, pushing and
-- gathering (for Roshan too) are not here: they are fine while no enemy hero is near (EnemyWhy).
local URGENT = { "order", "retreat", "dodge", "attack", "defend", "roshan", "tormentor", "roam" }
function ManaGiftRules.UrgentWhy(o)
	for _, what in ipairs(URGENT) do
		if o[what] then
			return what
		end
	end
	return nil
end

-- Why it is no quiet moment where Lion stands, or nil. o:
--   enemies     enemy heroes within 1600 (images too), towers: enemy towers within 1000
--   hit         a hero hit him in the last HIT_SECONDS; hurt: a tower or a creep in the last 2 s
--   fight       a team fight near him
--   urgent      ManaGiftRules.UrgentWhy of him
--   baseSiege   our base is under siege; towerSiege: enemy lane creeps hit a tower of ours near him
function ManaGiftRules.PlaceWhy(o)
	if (o.enemies or 0) > 0 then
		return "enemy"
	end
	if (o.towers or 0) > 0 then
		return "enemy-tower"
	end
	if o.hit then
		return "hit"
	end
	if o.hurt then
		return "hurt"
	end
	if o.fight then
		return "fight"
	end
	if o.urgent ~= nil then
		return o.urgent
	end
	if o.baseSiege then
		return "base-siege"
	end
	if o.towerSiege then
		return "tower-siege"
	end
	return nil
end

-- Whether an ally walks, or has not stood for STILL_SECONDS yet. o: running, still (ManaGiftRules.AllyWhy).
function ManaGiftRules.Walks(o)
	return o.running == true or (o.still or 0) < ManaGiftRules.STILL_SECONDS
end

-- Whether a gift ended (endWhy, ManaGiftRules.EndWhy) because a human who walked when it started walked on.
function ManaGiftRules.WalkedOff(walk, endWhy)
	return walk == true and endWhy == "range"
end

-- Why this ally gets nothing now, or nil. o:
--   share, leftShare  his mana share now, and Lion's after the gift: Lion never ends emptier than he was
--   dist, range       how far he is, and how far he may be
--   running           he walks right now
--   still, watched    ManaGiftRules.Stand
--   human             a human plays him: he may walk
--   busy              he channels, is invulnerable, at the fountain, or no target for a spell
--   hit               a hero hit him in the last HIT_SECONDS
--   urgent            ManaGiftRules.UrgentWhy of him
-- "looking" is no reason to report: he was noticed less than STILL_SECONDS ago.
function ManaGiftRules.AllyWhy(o)
	if (o.share or 0) > (o.leftShare or 1) then
		return "ally-fuller"
	end
	if (o.dist or 0) > (o.range or ManaGiftRules.START_RANGE) then
		return "far"
	end
	if not o.human and ManaGiftRules.Walks(o) then
		return not o.running and (o.watched or 0) < ManaGiftRules.STILL_SECONDS and "looking" or "moving"
	end
	if o.busy then
		return "ally-busy"
	end
	if o.hit then
		return "ally-hit"
	end
	if o.urgent ~= nil then
		return "ally-" .. o.urgent
	end
	return nil
end

-- The first spot with an enemy hero at it, and how many seconds ago he was seen there, or nil. spots: a list of
-- { x, y, range, why }; enemies: a list of { x, y, ago } (ago 0: in sight).
function ManaGiftRules.EnemyWhy(spots, enemies)
	for _, spot in ipairs(spots or {}) do
		for _, enemy in ipairs(enemies or {}) do
			if
				enemy.ago <= ManaGiftRules.SEEN_SECONDS
				and (enemy.x - spot.x) ^ 2 + (enemy.y - spot.y) ^ 2 <= spot.range ^ 2
			then
				return spot.why, enemy.ago
			end
		end
	end
	return nil
end

-- Whether a gift that never channelled was refused by the game: he kept ordering it and nothing of ours called it off.
-- o: orders (sent for this gift), stopWhy (why we dropped it, or nil).
function ManaGiftRules.Refused(o)
	return o.stopWhy == nil and (o.orders or 0) >= ManaGiftRules.FAIL_ORDERS
end

-- Why a running gift ends early, or nil. o: enemyNear (a real enemy hero within STOP_RANGE of Lion or the ally), urgent
-- (ManaGiftRules.UrgentWhy of Lion), allyAlive, allyShare (the ally's mana share now).
function ManaGiftRules.StopWhy(o)
	if o.enemyNear then
		return "enemy"
	end
	if o.urgent ~= nil then
		return o.urgent
	end
	if not o.allyAlive then
		return "ally-gone"
	end
	if (o.allyShare or 0) >= ManaGiftRules.FULL then
		return "full"
	end
	return nil
end

-- How a gift ended. Before, every channel we did not stop ourselves read "done", also one that broke after 0.5 s. o:
-- stopWhy (why we ended it, or nil), channelled, secs (of the channel), duration (of a whole one), allyAlive, allyShare,
-- dist (to the ally now), breakRange (the channel breaks there), disabled (Lion was stunned, silenced or killed).
--   done        a whole channel
--   ally-gone   the ally died or cannot be seen
--   full        the ally needs no more
--   range       the ally went out of the channel's range
--   disabled    an enemy's spell stopped Lion
--   cut         another order of Lion's replaced it (mode= and act= of the end line)
--   no-channel  the order never became a channel
function ManaGiftRules.EndWhy(o)
	if o.stopWhy ~= nil then
		return o.stopWhy
	end
	if not o.channelled then
		return "no-channel"
	end
	if (o.secs or 0) >= (o.duration or 0) - TIME_SLACK then
		return "done"
	end
	if not o.allyAlive then
		return "ally-gone"
	end
	if (o.allyShare or 0) >= ManaGiftRules.FULL then
		return "full"
	end
	if (o.breakRange or 0) > 0 and (o.dist or 0) >= o.breakRange - RANGE_SLACK then
		return "range"
	end
	if o.disabled then
		return "disabled"
	end
	return "cut"
end

return ManaGiftRules
