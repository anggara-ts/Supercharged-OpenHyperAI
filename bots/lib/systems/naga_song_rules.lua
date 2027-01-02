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

-- Whether our team already holds enough of the enemies the save Song would catch (stunned, hexed, in a Black Hole,
-- a Chronosphere or a Ravage): a Song now would free them from it, whatever the cast time was (a long ultimate such as
-- Black Hole lasts 4 s, AbilityChannelTime 4.0 in npc_dota_hero_enigma.txt, past the 3 s cast window), and a cast
-- the listener never saw still counts (maintainer, 2026-12-26: "what about enigma black hole without blink").
-- A root is not counted: her own Ensnare roots, and a rooted hero still hits the ally. foes: the enemy heroes in the
-- Song radius; held: how many of them are held. Two foes: one held is enough; more: at least half.
function NagaSongRules.FoesHeld(foes, held)
	if type(foes) ~= "number" or type(held) ~= "number" or held < 1 then
		return false
	end
	return held * 2 >= foes
end

-- Ending the Song early (her Song End, naga_siren_song_of_the_siren_cancel; the Song lasts 7 s, "duration" in
-- npc_dota_hero_naga_siren.txt). The sleeping enemies cannot be attacked or hit, so a Song that has done its job only
-- gives them free safety (maintainer, 2026-12-26: "also can she stop the song earlier?").
NagaSongRules.SAVE_MIN_SECONDS = 2 -- a save Song runs at least this long before it can end for the save
NagaSongRules.SAVE_HEALED_HP = 0.6 -- the saved ally is healed
NagaSongRules.SAVE_AWAY_DIST = 1200 -- the saved ally is this far from the nearest sleeping enemy
-- The enemy heroes the Song holds carry this modifier ("Sleeping, invulnerable.",
-- DOTA_Tooltip_modifier_naga_siren_song_of_the_siren in resource/localization/abilities_english.txt; Note0 of the
-- ability: "Units affected by Song of the Siren are invulnerable"). Fu.IsValidHero leaves out invulnerable units
-- (Utils.IsValidUnit), so a list built with it never holds a sleeper (#589, game 272).
NagaSongRules.SLEEP_MODIFIER = "modifier_naga_siren_song_of_the_siren"

-- The saved ally's distance to the nearest enemy of the Song (foes = { { x, y }, ... }; ax, ay: the ally's spot), or
-- nil when no enemy is seen: an empty list is no distance, so it can not end the Song as save-away.
function NagaSongRules.NearestFoeDist(ax, ay, foes)
	if type(ax) ~= "number" or type(ay) ~= "number" then
		return nil
	end
	local best = nil
	for _, foe in ipairs(foes or {}) do
		local dx, dy = foe.x - ax, foe.y - ay
		local dist = math.sqrt(dx * dx + dy * dy)
		if best == nil or dist < best then
			best = dist
		end
	end
	return best
end

-- song = { at, reason }: when and why she sang ("save", "ambush", "escape").
-- facts = { now, allyHp, allyFoeDist, allyCast } where allyHp / allyFoeDist describe the saved ally (nil: unknown or
-- dead) and allyCast is an allied ultimate or blink seen after the Song began, within the Song radius of a sleeping
-- enemy (from SkipFor on the casts after song.at). Returns the reason to end now, or nil.
function NagaSongRules.EndWhy(song, facts)
	-- (allyFoeDist nil: no enemy of the Song seen, see NagaSongRules.NearestFoeDist.)
	if type(song) ~= "table" or type(facts) ~= "table" or type(facts.now) ~= "number" then
		return nil
	end
	-- An ally's big spell is coming into the sleepers: end at once so it can land.
	if facts.allyCast ~= nil then
		return "ally-spell"
	end
	if song.reason ~= "save" or facts.now - (song.at or facts.now) < NagaSongRules.SAVE_MIN_SECONDS then
		return nil
	end
	if type(facts.allyHp) == "number" and facts.allyHp >= NagaSongRules.SAVE_HEALED_HP then
		return "save-healed"
	end
	if type(facts.allyFoeDist) == "number" and facts.allyFoeDist >= NagaSongRules.SAVE_AWAY_DIST then
		return "save-away"
	end
	return nil
end

return NagaSongRules
