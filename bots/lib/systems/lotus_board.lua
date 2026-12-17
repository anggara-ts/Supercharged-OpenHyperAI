-- Team lotus board (#32, maintainer, game 183: "yes lotus pool check can go to team blackboard too. save the pool side
-- (top/bottom), last check time, last lotus gotten time"). One record per pool side, shared by the team's bots: the
-- game runs one Lua state per team (docs/BOT_API_RUNTIME.md), so a module table is a team blackboard. The team key
-- keeps a test (both teams in one state) apart. Issue #466 (the team blackboard design) can absorb this module later.
--
-- A record (per team, per side):
--   side       "top" | "bottom"
--   checkedAt  DotaTime() of our last check: a pickup there, or a stand in the pool that ended (nothing more to take). The stock cannot be read (the pool unit's modifiers flood a developer warning in fog,
--              MapObjectives.LotusCountOnUnit), so seeing the pool tells nothing about it; only a stand does.
--   count      lotuses estimated in the pool at checkedAt (0 after a stand, the estimate - 1 after a pickup), or nil
--              when never checked
--   seenAt     DotaTime() when one of our heroes last saw the pool (its spot visible, or a hero within SEEN_DIST)
--   takenAt    when one of our heroes last took a lotus there
--   goneAt     when one of our stands found nothing while the estimate said there was one (an enemy took it)
--   foesAt     when an enemy hero was last seen within FOES_DIST of the pool
--
-- Game 183 shows why the estimate matters: the 6:00 lotus was given up at 6:06 (two enemy heroes at the pool) and
-- nobody looked again; at 9:07 Crystal Maiden picked up two lotuses in one stand (`taken-leave ... taken=2`), so the
-- 6:00 lotus was still there at 7:20.
local LotusBoard = {}

-- A pool stores one lotus per spawn (every LotusInterval: 3:00, 6:00, ...; 7.42 npc_abilities.txt ability_lotus_pool).
-- UNVERIFIED: the maximum stock is not in the game files; 3 is a guess (the same guess as PR #190's LOTUS_STOCK_CAP).
LotusBoard.STOCK_CAP = 3
-- Seen: one of our heroes this close to the pool, or the pool spot visible.
LotusBoard.SEEN_DIST = 600
-- Enemy heroes this close to the pool count as at the pool (the lotus mode's own poolFoes radius).
-- 1200, not 1600 (game 185 5:09-5:19: Mars at 1595 from the bottom pool, standing by their T1, skipped every check-in
-- with why=foes; #475 uses 1200 off a spawn mark too, and 2000 within 20 s of one).
LotusBoard.FOES_DIST = 1200
-- A give-up to enemy heroes at the pool is re-checked (CheckIn) once none has been seen there for this long.
LotusBoard.RECHECK_AFTER = 10
-- The board line is printed at most this often per bot.
LotusBoard.LOG_EVERY = 10

local boards = {}

-- A bot's Healing Lotuses counted in Healing Lotuses, so a pickup that merges three into a Great Healing Lotus still
-- raises it (7.42 items_all.txt: item_great_famango is the recipe of 3 item_famango, item_greater_famango of 2
-- item_great_famango; the recipes consume the charges). Main slots, backpack and stash.
LotusBoard.LOTUS_VALUE = { item_famango = 1, item_great_famango = 3, item_greater_famango = 6 }
function LotusBoard.LotusValue(bot)
	local total = 0
	for slot = 0, 16 do
		local item = bot:GetItemInSlot(slot)
		local value = item ~= nil and item.GetName ~= nil and LotusBoard.LOTUS_VALUE[item:GetName()] or nil
		if value ~= nil then
			local charges = item.GetCurrentCharges ~= nil and item:GetCurrentCharges() or 1
			total = total + value * math.max(1, type(charges) == "number" and charges or 1)
		end
	end
	return total
end

function LotusBoard.Side(loc)
	if loc == nil or loc.y == nil then
		return nil
	end
	return loc.y > 0 and "top" or "bottom"
end

-- The team's record for the pool at loc (created empty). nil for a nil loc.
function LotusBoard.Get(team, loc)
	local side = LotusBoard.Side(loc)
	if side == nil then
		return nil
	end
	boards[team] = boards[team] or {}
	local rec = boards[team][side]
	if rec == nil then
		rec = { side = side }
		boards[team][side] = rec
	end
	return rec
end

-- Clears every team's board (tests).
function LotusBoard.Reset()
	boards = {}
end

-- The spawn marks that happened in (from, to]: the first mark is at `interval`, none at 0.
function LotusBoard.MarksBetween(from, to, interval)
	local a = math.floor(math.max(0, from) / interval)
	local b = math.floor(math.max(0, to) / interval)
	return math.max(0, b - a)
end

-- Pure: the lotuses expected in the pool now. A known count plus the spawn marks passed since it (MarksSince); with no count, the spawns since
-- the game start. Enemy takes are not seen, so this is an upper bound (goneAt lowers it once a stand finds nothing).
function LotusBoard.ExpectedStock(rec, now, interval, cap)
	cap = cap or LotusBoard.STOCK_CAP
	local count, from = 0, 0
	if rec ~= nil and rec.count ~= nil and rec.checkedAt ~= nil and rec.checkedAt <= now then
		count, from = rec.count, rec.checkedAt
	end
	return math.max(0, math.min(cap, count + LotusBoard.MarksBetween(from, now, interval)))
end

-- Check-in (maintainer, game 183: "hero near lotus pool will check if the nearby pool last check was long time ago and
-- they are not in the middle of other priority desire"). A hero within CHECK_DIST of a pool walks in and stands (a take,
-- or LotusPluckStalled's few seconds with nothing to take) when:
--   a lotus spawn mark passed since the team's last check (maintainer, game 183: "not has seen it for 60s, but based on
--   lotus time mark (multiple of 3). if the last check was minute 4, no need to check in minute 5. check by minute 6 or
--   more"): floor(now / interval) > floor(checkedAt / interval); never checked counts as stale once the first lotus
--   spawned,
--   no enemy hero is at it now and none was for RECHECK_AFTER s (the re-check after a give-up to enemy heroes, game 183
--   6:06),
--   no other hero of ours holds the claim (one hero per pool), and
--   its active mode's desire is not above CHECK_DESIRE (laning with a last hit, retreat, fights, pulls, stacks, wards,
--   defend and push all win; the rune mode that runs the lotus walk is not counted against it).
-- The walk safety checks (walk_safety.lua LotusBlock) apply as for every lotus walk.
LotusBoard.CHECK_DIST = 1800
LotusBoard.CHECK_DESIRE = 0.28
-- A claim lasts this long and is renewed on every think of the hero walking for it.
LotusBoard.CLAIM_FOR = 3

-- Pure. f: { rec, now, interval, dist (to the pool), foesNow (enemy heroes at it now), me (player id), activeDesire,
-- activeIsLotus (the active mode is the one running the lotus walk) }. Returns ok, why, marks (spawn marks passed since
-- our last check, or nil when never checked).
function LotusBoard.CheckIn(f)
	local rec = f.rec
	local marks = nil
	if rec ~= nil and rec.checkedAt ~= nil then
		marks = LotusBoard.MarksBetween(rec.checkedAt, f.now, f.interval)
	end
	if f.now < f.interval - 1 then
		return false, "no-spawn", marks
	end
	if f.dist == nil or f.dist > LotusBoard.CHECK_DIST then
		return false, "far", marks
	end
	if marks ~= nil and marks < 1 then
		return false, "fresh", marks
	end
	if (f.foesNow or 0) > 0 then
		return false, "foes", marks
	end
	if rec ~= nil and rec.foesAt ~= nil and f.now - rec.foesAt < LotusBoard.RECHECK_AFTER then
		return false, "foes-recent", marks
	end
	if rec ~= nil and rec.claimBy ~= nil and rec.claimBy ~= f.me and f.now < (rec.claimUntil or -999) then
		return false, "claimed", marks
	end
	if not f.activeIsLotus and (f.activeDesire or 0) > LotusBoard.CHECK_DESIRE then
		if LotusBoard.PushNear(f) then
			local held = LotusBoard.PushNearHeld(rec, f.me, f.now)
			if held ~= nil then
				return false, held, marks
			end
			return true, "push-near", marks
		end
		return false, "busy", marks
	end
	return true, "stale", marks
end

-- Live game 188, 12:45 (maintainer: "when pushing bot lane, no radiant bot take lotus"): every bot pushing bottom
-- walked past the bottom pool with a lotus on it (marks=1) and logged `check-skip ... mode=10 why=busy`, because the
-- push (0.61-0.95) is above CHECK_DESIRE. A push of the pool's own lane is not "busy" for one hero when it is within
-- CHECK_DIST of the pool (checked before), nobody of theirs is at the pool now or was in the last RECHECK_AFTER s
-- (checked before; the walk's own LotusBlock covers the path), its HP is PUSH_NEAR_HP or more and it is the team's
-- pick (PushNearPick: pos 5, then pos 4, then the nearest). Fights, retreat, Roshan and the rest stay busy; a defend
-- never gets here (MapObjectives' lotus desire returns 0 while defending).
-- Game 189 (#472 item 8): 12 push-near check-ins, 0 takes; Lion checked in at t=735 near 0.6 HP and the walk's own
-- HP check (walk_safety_rules.lua LOTUS_MIN_HP 0.6) stopped him (`skip why=hp`). The check-in now asks for
-- LOTUS_MIN_HP plus a margin, so a walk that will be stopped by its own HP check is not started.
LotusBoard.PUSH_NEAR_HP = 0.7
-- Game 189, top pool t=1734-1760: Mars and Lion checked in on one frame, Lion's walk stopped on the wave
-- (`skip why=wave` t=1739), he checked in again at t=1746 and t=1756, and Crystal Maiden at t=1760 once his 3 s claim
-- ran out; none took a lotus. A push-near check-in holds the pool for PUSH_NEAR_HOLD s: for the others from the check-in
-- (rec.pushHoldBy / pushHoldUntil), and for everyone once its walk was stopped (rec.pushGiveUpUntil).
LotusBoard.PUSH_NEAR_HOLD = 30
-- A push-near walk already under way keeps its reason down to the walk's own HP floor (walk_safety_rules.lua
-- LOTUS_MIN_HP), so it is not dropped between 0.6 and PUSH_NEAR_HP before its own check would stop it.
LotusBoard.PUSH_NEAR_KEEP_HP = 0.6

-- Pure. Why a push-near check-in at rec is held for me now ("held-claim" | "held-giveup"), or nil.
function LotusBoard.PushNearHeld(rec, me, now)
	if rec == nil then
		return nil
	end
	if now < (rec.pushGiveUpUntil or -999) then
		return "held-giveup"
	end
	if rec.pushHoldBy ~= nil and rec.pushHoldBy ~= me and now < (rec.pushHoldUntil or -999) then
		return "held-claim"
	end
	return nil
end

-- A push-near check-in starts: the pool is this hero's for PUSH_NEAR_HOLD s (renewed only by a new check-in).
function LotusBoard.PushNearClaim(rec, me, now)
	if rec ~= nil and (rec.pushHoldBy ~= me or now >= (rec.pushHoldUntil or -999)) then
		rec.pushHoldBy = me
		rec.pushHoldUntil = now + LotusBoard.PUSH_NEAR_HOLD
	end
end

-- A push-near walk was stopped by its walk checks (walk_safety.lua LotusBlock): no push-near check-in at the pool for
-- PUSH_NEAR_HOLD s, for anyone.
function LotusBoard.PushNearGiveUp(rec, now)
	if rec ~= nil then
		rec.pushGiveUpUntil = now + LotusBoard.PUSH_NEAR_HOLD
		rec.pushHoldBy = nil
	end
end

-- The push mode of the pool's lane ("top" -> push top, "bottom" -> push bot); nil for another side.
function LotusBoard.PushModeFor(side)
	if side == "top" then
		return BOT_MODE_PUSH_TOWER_TOP
	elseif side == "bottom" then
		return BOT_MODE_PUSH_TOWER_BOT
	end
	return nil
end

-- Pure. f.activeMode, f.pushMode (LotusBoard.PushModeFor of the pool), f.hp, f.isPick.
function LotusBoard.PushNear(f)
	return f.pushMode ~= nil
		and f.activeMode == f.pushMode
		and (f.hp or 0) >= LotusBoard.PUSH_NEAR_HP
		and f.isPick == true
end

-- Pure. cands: { { id, pos, dist } } of the heroes that may go (the caller filters: pushing the pool's lane, within
-- CHECK_DIST, HP PUSH_NEAR_HP or more). The pos 5 goes, else the pos 4, else the nearest. Returns its id, or nil.
function LotusBoard.PushNearPick(cands)
	local best, bestKey = nil, nil
	for _, c in ipairs(cands or {}) do
		local rank = c.pos == 5 and 0 or (c.pos == 4 and 1 or 2)
		local key = rank * 100000 + (c.dist or 99999)
		if bestKey == nil or key < bestKey then
			best, bestKey = c.id, key
		end
	end
	return best
end

-- The hero walking for this pool holds it for the team (renewed each think).
function LotusBoard.Claim(rec, me, now)
	if rec ~= nil then
		rec.claimBy = me
		rec.claimUntil = now + LotusBoard.CLAIM_FOR
	end
end

-- [SHy-LOTUS] t= <hero> check pool= marks= desire=<active mode's desire> mode=<active mode> why=stale, or check-skip why=busy|unsafe|claimed|...: at most every
-- LOG_EVERY s per bot, and only for a hero within CHECK_DIST (a far hero says nothing).
function LotusBoard.LogCheck(bot, rec, now, ok, why, marks, desire, mode)
	if rec == nil or now < (bot._lotusCheckLogAt or -999) then
		return
	end
	bot._lotusCheckLogAt = now + LotusBoard.LOG_EVERY
	print(
		string.format(
			"[SHy-LOTUS] t=%.0f %s %s pool=%s marks=%s desire=%.2f mode=%s why=%s",
			now,
			(string.gsub(bot:GetUnitName() or "?", "npc_dota_hero_", "")),
			ok and "check" or "check-skip",
			rec.side,
			marks ~= nil and tostring(marks) or "never",
			desire or 0,
			tostring(mode),
			why
		)
	)
end

-- Writes: one of our heroes read the pool (seen = within SEEN_DIST or its spot visible; foes = enemy heroes at it).
function LotusBoard.NoteSeen(team, loc, now, seen, foes)
	local rec = LotusBoard.Get(team, loc)
	if rec == nil then
		return nil
	end
	if seen then
		rec.seenAt = now
	end
	if (foes or 0) > 0 then
		rec.foesAt = now
	end
	return rec
end

-- One of our heroes picked up a lotus at the pool: one fewer than the estimate, counted as a check (a stand cut short
-- after a take, by a fight or a retreat, does not leave the next stand reading our take as an enemy's).
function LotusBoard.NoteTaken(team, loc, now, interval)
	local rec = LotusBoard.Get(team, loc)
	if rec ~= nil then
		rec.count = math.max(0, LotusBoard.ExpectedStock(rec, now, interval) - 1)
		rec.checkedAt = now
		rec.takenAt = now
	end
	return rec
end

-- One of our stands ended (no pickup for a while): the pool is empty now. tookAny: this stand picked one up. A stand
-- that found nothing while the estimate said there was one marks it gone (an enemy took it).
function LotusBoard.NoteEmpty(team, loc, now, interval, tookAny)
	local rec = LotusBoard.Get(team, loc)
	if rec == nil then
		return nil
	end
	if not tookAny and LotusBoard.ExpectedStock(rec, now, interval) >= 1 then
		rec.goneAt = now
	end
	rec.count = 0
	rec.checkedAt = now
	return rec
end

local function Age(now, at)
	if at == nil then
		return "-"
	end
	return string.format("%.0f", now - at)
end

-- [SHy-LOTUS] t= <hero> board ...: when a decision used the board, at most every LOG_EVERY s per bot.
function LotusBoard.Log(bot, rec, now, interval, use, result)
	if rec == nil or now < (bot._lotusBoardLogAt or -999) then
		return
	end
	bot._lotusBoardLogAt = now + LotusBoard.LOG_EVERY
	print(
		string.format(
			"[SHy-LOTUS] t=%.0f %s board pool=%s use=%s result=%s count=%s expect=%d checked=%s seen=%s taken=%s gone=%s foes=%s",
			now,
			(string.gsub(bot:GetUnitName() or "?", "npc_dota_hero_", "")),
			rec.side,
			use,
			tostring(result),
			rec.count ~= nil and tostring(rec.count) or "?",
			LotusBoard.ExpectedStock(rec, now, interval),
			Age(now, rec.checkedAt),
			Age(now, rec.seenAt),
			Age(now, rec.takenAt),
			Age(now, rec.goneAt),
			Age(now, rec.foesAt)
		)
	)
end

return LotusBoard
