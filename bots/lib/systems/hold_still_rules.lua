-- Pure rules for standing still under Bloodseeker's Rupture or inside an active Techies Minefield Sign area (#510).
-- The engine side (facts, orders, logs) is bots/lib/systems/hold_still.lua; tests: tests/test_hold_still_rules.lua.
--
-- Game data (local/game-data/2026-12-11: scripts/npc/heroes/npc_dota_hero_bloodseeker.txt, npc_dota_hero_techies.txt,
-- resource/localization/abilities_english.txt):
-- * bloodseeker_rupture: duration 7 / 9 / 11, movement_damage_pct 45 / 50 / 55 (pure damage, a share of the distance
--   moved), hp_pct 10 (+5 Scepter) on cast, damage_cap_amount 200 (the file gives no interval for the cap: what it caps
--   is unverified), not dispellable. Tooltip modifier_bloodseeker_rupture: "Deals a percentage of the distance you move
--   as damage".
-- * techies_minefield_sign (Scepter): aura_radius 1000, trigger_radius 200, minefield_duration 10, lifetime 240,
--   scepter_move_damage 300 (magical) per scepter_move_amt 200 units moved. Tooltip: an enemy hero within 200 of the
--   sign turns the 1000 area around it into a minefield for 10 s, "dealing damage to enemy Heroes any time they move
--   within its area". Tooltip modifiers: modifier_techies_minefield_sign_scepter_aura ("Active Minefield: You will take
--   magic damage when moving!", on the hero) and modifier_techies_minefield_sign_scepter ("Damaging enemies who walk
--   nearby", on the sign). Neither name is confirmed in the engine yet: the [SHy-HOLDSTILL] probe line logs them.
local Rules = {}

Rules.RUPTURE_MODIFIER = "modifier_bloodseeker_rupture"
Rules.MINEFIELD_HERO_MODIFIER = "modifier_techies_minefield_sign_scepter_aura"
Rules.MINEFIELD_SIGN_MODIFIER = "modifier_techies_minefield_sign_scepter"
Rules.MINEFIELD_SIGN_UNIT = "npc_dota_techies_minefield_sign"
-- Rupture's movement damage: the middle level (50%; 45 / 50 / 55 by level, the enemy's level is not known).
Rules.RUPTURE_MOVE_SHARE = 0.5
-- Minefield: 300 magical damage per 200 units moved.
Rules.MINEFIELD_DAMAGE_PER_UNIT = 300 / 200
Rules.MINEFIELD_AURA_RADIUS = 1000
Rules.MINEFIELD_DURATION = 10
-- Longest stand: Rupture lasts at most 11 s, a minefield 10 s; a hold older than this ends (a stale modifier read).
Rules.MAX_STAND = { rupture = 12, minefield = 11 }
-- Enemy heroes this close count for the threat (they reach the bot within a few seconds).
Rules.THREAT_RADIUS = 1200
-- The damage estimate's window (GetEstimatedDamageToTarget over 5 s).
Rules.THREAT_SECS = 5
-- A move decision is kept this long before the bot may stand again (no flip-flop on a threat at the edge).
Rules.MOVE_KEEP = 1.0
-- A debuff with less than this left: let the modes move again.
Rules.END_SECS = 0.3

-- Damage the bot takes by walking for `seconds` at `speed` under `why` ("rupture" | "minefield"). magicResist: 0..1
-- (the minefield is magical; Rupture is pure).
function Rules.MoveCost(why, speed, seconds, magicResist)
	speed = math.max(0, speed or 0)
	seconds = math.max(0, seconds or 0)
	if why == "rupture" then
		return speed * seconds * Rules.RUPTURE_MOVE_SHARE
	end
	if why == "minefield" then
		local resist = math.min(1, math.max(0, magicResist or 0))
		return speed * seconds * Rules.MINEFIELD_DAMAGE_PER_UNIT * (1 - resist)
	end
	return 0
end

-- The enemies' damage on a standing bot before the debuff ends: their 5 s estimate, cut to the time left.
function Rules.Threat(damage5s, left)
	if (damage5s or 0) <= 0 or (left or 0) <= 0 then
		return 0
	end
	return damage5s * math.min(1, left / Rules.THREAT_SECS)
end

-- s: {
--   why = "rupture" | "minefield", left (seconds of the debuff left), health (the bot's HP),
--   threat (Rules.Threat of the visible enemy heroes within THREAT_RADIUS), enemies, allies (heroes within
--   THREAT_RADIUS, the bot counted in allies), recentlyHit (hit by an enemy hero in the last 1.5 s),
--   inTowerReach (inside an enemy tower's attack reach), inZone (inside an enemy damaging ground effect),
--   channelling (casting or channelling: a TP home stands already), cost (Rules.MoveCost of walking the time left) }
-- Returns act ("stand" | "move" | nil: leave the bot alone) and reason.
function Rules.Decide(s)
	if s.channelling then
		return nil, "channel"
	end
	if (s.left or 0) < Rules.END_SECS then
		return "move", "ending"
	end
	if s.inTowerReach then
		return "move", "tower"
	end
	if s.inZone then
		return "move", "zone"
	end
	if (s.threat or 0) >= (s.health or 0) then
		-- Walking out costs more than the bot has: running only kills it faster; it stands and hits back.
		if (s.cost or 0) >= (s.health or 0) then
			return "stand", "no-escape"
		end
		return "move", "danger"
	end
	if (s.enemies or 0) >= 2 and (s.enemies or 0) > math.max(1, s.allies or 1) and s.recentlyHit then
		return "move", "fight"
	end
	return "stand", "cheaper"
end

-- Hysteresis: a "move" taken at prevAt holds MOVE_KEEP seconds against a new "stand". Returns the act to use.
function Rules.Settle(prevAct, prevAt, act, now)
	if prevAct == "move" and act == "stand" and type(prevAt) == "number" and now - prevAt < Rules.MOVE_KEEP then
		return "move"
	end
	return act
end

-- The longest hold for why, in seconds.
function Rules.MaxStand(why)
	return Rules.MAX_STAND[why] or 11
end

-- A second Rupture on the bot (Scepter: 2 charges) refreshes the modifier: its time left went up. The hold's clock
-- (and so the MaxStand cap) restarts then.
function Rules.Refreshed(lastLeft, left)
	return type(lastLeft) == "number" and type(left) == "number" and left > lastLeft + 0.5
end

-- The minefield's time left when the hero modifier gives no duration (an aura): MINEFIELD_DURATION from the first
-- think that saw it.
function Rules.MinefieldLeft(modifierLeft, firstSeenAt, now)
	if type(modifierLeft) == "number" and modifierLeft > 0 then
		return modifierLeft
	end
	if type(firstSeenAt) ~= "number" or type(now) ~= "number" then
		return Rules.MINEFIELD_DURATION
	end
	return math.max(0, Rules.MINEFIELD_DURATION - (now - firstSeenAt))
end

-- Which debuffs the enemy lineup can put on the bot: Rupture from Bloodseeker or a Rubick (stolen spell), the
-- minefield from Techies. names: the enemy heroes' unit names.
function Rules.Sources(names)
	local rupture, minefield = false, false
	for _, name in ipairs(names or {}) do
		if name == "npc_dota_hero_bloodseeker" or name == "npc_dota_hero_rubick" then
			rupture = true
		elseif name == "npc_dota_hero_techies" then
			minefield = true
		end
	end
	return rupture, minefield
end

return Rules
