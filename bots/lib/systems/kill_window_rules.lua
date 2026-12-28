-- Pure rules for kill_window.lua: an enemy death that a reincarnation will undo (#405, game 138 74:00).
-- IsHeroAlive reads false for the whole reincarnation delay, so an Aegis holder read dead for 5 s: Necrophos died at
-- t=4439 with the Aegis and stood up at 4444, and Dire's window opened at 4442 on `dead=3` that was really 2.
-- Such a death is held (the enemy still counts alive) for the delay + MARGIN; if he is still dead then, the death
-- counts from the time he fell. Every reader of kill_window's slots (the push `fresh` count, WindowLeft,
-- RespawningWithin, and DeadCounts / NthLongestLeft where present) inherits this, because the slot is not flipped.
local Rules = {}

-- Game data, client 7029 (local/game-data/2026-12-11):
--   scripts/npc/items.txt item_aegis: reincarnate_time 5.0, disappear_time 300.0 (turbo 240.0).
--   scripts/npc/heroes/npc_dota_hero_skeleton_king.txt skeleton_king_reincarnation: reincarnate_time 3.0,
--   AbilityCooldown 180 150 120 (special_bonus_scepter -10).
Rules.AEGIS_REINCARNATE = 5.0
Rules.AEGIS_LIFETIME = 300 -- the normal-mode value; in turbo a stale memory only holds a real death 5.5 s, then backdates
Rules.WK_REINCARNATE = 3.0
Rules.WK_COOLDOWN_MIN = 110 -- 120 at level 3 with Aghanim's Scepter: the shortest, so a ready one is never missed
Rules.WK_LEVEL = 6 -- the hero level the ultimate can first be learned (an enemy's ability level is not read)
Rules.MARGIN = 0.5
Rules.SCAN_EVERY = 1.0
-- Visible reads in a row without the Aegis before the memory is dropped: one failed read (a refused call, a missed
-- illusion) must not switch the rule off, while a false hold only delays a real death count by 5.5 s.
Rules.CLEAR_READS = 3

-- state: one table per enemy player (kept by kill_window). Fields:
--   aegisSince  first time this possession was seen (nil: not seen holding it)
--   misses      visible reads in a row without it since
--   level       hero level last seen
--   wkUsedAt    last observed Reincarnation of a Wraith King
--   apiAlive    the last IsHeroAlive answer
--   downAt      when IsHeroAlive went false
--   holdUntil / holdVia   a held death (nil: none)

-- A visible enemy was read: hasAegis (modifier or item read), level (GetLevel).
function Rules.NoteSighting(state, now, hasAegis, level)
	local before = state.aegisSince
	if hasAegis then
		state.misses = 0
		if state.aegisSince == nil then
			state.aegisSince = now
		end
	elseif state.aegisSince ~= nil then
		state.misses = (state.misses or 0) + 1
		if state.misses >= Rules.CLEAR_READS then
			state.aegisSince, state.misses = nil, 0
		end
	end
	if type(level) == "number" and level >= 1 then
		state.level = level
	end
	-- true when the Aegis read changed (for the aegis-seen line).
	return (before == nil) ~= (state.aegisSince == nil)
end

-- Which reincarnation a death now would be undone by: "aegis" / "wk" and the hold in seconds, or nil.
function Rules.Reincarnation(state, now, isWraithKing)
	if state.aegisSince ~= nil and now - state.aegisSince <= Rules.AEGIS_LIFETIME then
		return "aegis", Rules.AEGIS_REINCARNATE + Rules.MARGIN
	end
	if
		isWraithKing
		and (state.level or 0) >= Rules.WK_LEVEL
		and (state.wkUsedAt == nil or now - state.wkUsedAt >= Rules.WK_COOLDOWN_MIN)
	then
		return "wk", Rules.WK_REINCARNATE + Rules.MARGIN
	end
	return nil
end

-- A stand-up after downFor seconds used up which one: the delay tells (Aegis 5 s, Reincarnation 3 s).
local function Consume(state, now, downFor, isWraithKing)
	if isWraithKing and downFor < (Rules.WK_REINCARNATE + Rules.AEGIS_REINCARNATE) / 2 then
		state.wkUsedAt = now
		return "wk"
	end
	state.aegisSince, state.misses = nil, 0
	return "aegis"
end

-- One IsHeroAlive answer. Returns countedAlive, event, downFor:
--   event "hold"     he fell with a reincarnation: still counted alive
--   event "back"     he stood up inside the hold: never counted dead (downFor = seconds down)
--   event "expired"  the hold ran out and he is still dead: counted dead from state.downAt
function Rules.Step(state, now, apiAlive, isWraithKing)
	local was = state.apiAlive
	state.apiAlive = apiAlive
	if was == nil then
		return apiAlive
	end
	if was and not apiAlive then
		state.downAt = now
		local via, hold = Rules.Reincarnation(state, now, isWraithKing)
		if via ~= nil then
			state.holdVia, state.holdUntil = via, now + hold
			return true, "hold", 0
		end
		return false
	end
	if not was and apiAlive then
		local downFor = state.downAt ~= nil and now - state.downAt or nil
		if state.holdUntil ~= nil then
			state.holdUntil = nil
			state.holdVia = Consume(state, now, downFor or 0, isWraithKing)
			return true, "back", downFor
		end
		-- Not held but back as fast as a reincarnation: a Wraith King's that was not foreseen still starts its cooldown.
		if isWraithKing and downFor ~= nil and downFor <= Rules.WK_REINCARNATE + 1 then
			state.wkUsedAt = now
		end
		return true
	end
	if not apiAlive and state.holdUntil ~= nil then
		if now < state.holdUntil then
			return true
		end
		-- He did not stand up: whatever was read is gone (an Aegis does not outlive a death).
		state.holdUntil = nil
		if state.holdVia == "aegis" then
			state.aegisSince, state.misses = nil, 0
		end
		return false, "expired", now - (state.downAt or now)
	end
	return apiAlive
end

return Rules
