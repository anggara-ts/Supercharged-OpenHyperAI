-- Pure rules for Naga Siren's save Song of the Siren (#589, game 256): no save Song right after an allied hero's
-- ultimate, big area spell or blink lands on the enemies the Song would put to sleep. No bot API calls, so
-- tests/test_naga_song_rules.lua drives them with plain values; the hero file (bots/heroes/hero_naga_siren.lua) records
-- the casts from the shared cast listener (EnemySpells.AddCastListener, both teams) and calls NagaSongRules.SkipFor.
--
-- Why: "All enemies in range of the Naga Siren are put into a magical stasis where they cannot act or be attacked"
-- (Valve datafeed herodata hero_id=89, naga_siren_song_of_the_siren, read 2026-12-26). Game 256 (maintainer: "she
-- often ulti when i blink in to echo slam"): 4 of her 6 Songs came within 3 s of the human Earthshaker's Echo Slam.
-- After the Echo (t=2760 / Song 2762, t=3206 / Song 3207) it shielded the enemies our team had just hit. The other two
-- Songs came before the Echo (Song 3526 / Blink 3527 / Echo 3528; Song 4259 / Echo 4262), before any cast this rule
-- can see.
local NagaSongRules = {}

-- How long after the cast the save Song stays off. Judgement values from game 256 (Song 1-3 s after the Echo, 1-2 s
-- before it); a blink is followed by the spell within about a second.
NagaSongRules.ULT_WINDOW = 3
NagaSongRules.BLINK_WINDOW = 2

-- The blink items: Blink Dagger and its three upgrades (bots/lib/data/item_names.lua lists the four).
NagaSongRules.BLINKS = {
	item_blink = true,
	item_overwhelming_blink = true,
	item_swift_blink = true,
	item_arcane_blink = true,
}
-- Big area spells that are not ultimates: the initiator basic spell of bots/lib/hero/special_units.lua
-- (INITIATOR_SPELLS: Axe's Berserker's Call; the other listed initiators start with their ultimate).
NagaSongRules.AREA_SPELLS = { axe_berserkers_call = true }
-- Ultimates that are no fight spell and nearly always castable (special_units.lua NOT_TEAMFIGHT_ULTIMATES).
NagaSongRules.NOT_FIGHT_ULTIMATES = { invoker_invoke = true, rubick_spell_steal = true }

-- What an allied cast is for this rule: "blink", "ult" (an ultimate or a big area spell) or nil (ignored).
-- isUltimate: the ability handle's IsUltimate() (docs/BOT_API_RUNTIME.md lists it), false for items.
function NagaSongRules.Kind(spell, isUltimate)
	if type(spell) ~= "string" then
		return nil
	end
	if NagaSongRules.BLINKS[spell] then
		return "blink"
	end
	if NagaSongRules.AREA_SPELLS[spell] then
		return "ult"
	end
	if isUltimate == true and not NagaSongRules.NOT_FIGHT_ULTIMATES[spell] then
		return "ult"
	end
	return nil
end

-- Whether a reported cast spot is a real place: a vector with x and y, not the unset (0,0).
function NagaSongRules.Placed(loc)
	if loc == nil then
		return false
	end
	local ok, x, y = pcall(function()
		return loc.x, loc.y
	end)
	if not ok or type(x) ~= "number" or type(y) ~= "number" then
		return false
	end
	return math.abs(x) >= 1 or math.abs(y) >= 1
end

local function Window(kind)
	return kind == "blink" and NagaSongRules.BLINK_WINDOW or NagaSongRules.ULT_WINDOW
end

-- The casts still inside their window at `now` (a new list; casts = { { at, kind, spell, by, x, y }, ... }).
function NagaSongRules.Prune(casts, now)
	local kept = {}
	for _, cast in ipairs(casts or {}) do
		if now - cast.at <= Window(cast.kind) then
			kept[#kept + 1] = cast
		end
	end
	return kept
end

-- The newest allied cast that turns the save Song off now, and how long ago it was: a cast inside its window whose
-- spot (the blink's landing or the spell's target point, else the caster's spot) lies within `reach` (the Song
-- radius) of one of the enemy heroes the Song would catch (foes = { { x, y }, ... }). nil when there is none.
-- exceptBy: the low ally the Song would save (short hero name). His own cast does not count: a blink away or an
-- Infest is his escape, not a spell on the enemies.
function NagaSongRules.SkipFor(casts, now, foes, reach, exceptBy)
	local best, bestAgo = nil, nil
	for _, cast in ipairs(casts or {}) do
		local ago = now - cast.at
		if
			ago >= 0
			and ago <= Window(cast.kind)
			and (exceptBy == nil or cast.by ~= exceptBy)
			and (bestAgo == nil or ago < bestAgo)
		then
			for _, foe in ipairs(foes or {}) do
				local dx, dy = foe.x - cast.x, foe.y - cast.y
				if dx * dx + dy * dy <= reach * reach then
					best, bestAgo = cast, ago
					break
				end
			end
		end
	end
	return best, bestAgo
end

return NagaSongRules
