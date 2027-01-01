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

-- A walk must leave the bot this share of its HP (maintainer, game 227: "they may walk if it is safer than standing
-- still (eg when being attacked under enemy tower), just make sure the HP won't kill them").
Rules.WALK_MARGIN = 0.15
-- Share of the enemy heroes' damage a bot takes while it walks away (a chaser loses hits to the walk). A guess, not
-- measured: the [SHy-HOLDSTILL] lines of the next games (hp= on the decisions, hpLost= on the end lines) test it.
Rules.CHASE_SHARE = 0.5
-- Past an exit edge (tower reach, ground effect, minefield aura) the walk goes this much further.
Rules.EXIT_PAD = 50

-- Damage of walking `dist` units under `why` (Rules.MoveCost by distance instead of time).
function Rules.MoveCostDist(why, dist, magicResist)
	dist = math.max(0, dist or 0)
	if why == "rupture" then
		return dist * Rules.RUPTURE_MOVE_SHARE
	end
	if why == "minefield" then
		local resist = math.min(1, math.max(0, magicResist or 0))
		return dist * Rules.MINEFIELD_DAMAGE_PER_UNIT * (1 - resist)
	end
	return 0
end

-- The enemies' 5 s damage estimate: s.damage5s, else read back from s.threat (Rules.Threat over s.left).
local function damageIn5s(s)
	if type(s.damage5s) == "number" then
		return s.damage5s
	end
	local share = math.min(1, (s.left or 0) / Rules.THREAT_SECS)
	if share <= 0 then
		return 0
	end
	return (s.threat or 0) / share
end

-- What a walk of `dist` units costs the bot: the debuff's damage for the distance, the chasers' share of the enemy
-- heroes' damage while it walks, and the tower's hits while it walks out (s.towerHit).
function Rules.WalkCost(s, dist)
	dist = math.max(0, dist or 0)
	local secs = dist / math.max(100, s.speed or 300)
	local cost = Rules.MoveCostDist(s.why, dist, s.magicResist)
	cost = cost + Rules.CHASE_SHARE * Rules.Threat(damageIn5s(s), secs)
	if s.towerHit then
		cost = cost + (s.towerDps or 0) * secs
	end
	return cost
end

-- A walk that leaves the bot at least WALK_MARGIN of its HP.
function Rules.WalkSafe(walkCost, health)
	return (walkCost or 0) < (health or 0) * (1 - Rules.WALK_MARGIN)
end

-- The walk away from the enemies: to the edge of the debuff's area when it is known (s.exitDist: a seen minefield
-- sign), at most the minefield's radius (no point of the aura is further from its edge), else for the whole time left
-- (Rupture goes with the bot).
function Rules.EscapeDist(s)
	local full = math.max(0, s.speed or 0) * math.max(0, s.left or 0)
	if type(s.exitDist) == "number" then
		return math.min(full, math.max(0, s.exitDist))
	end
	if s.why == "minefield" then
		return math.min(full, Rules.MINEFIELD_AURA_RADIUS + Rules.EXIT_PAD)
	end
	return full
end

-- s: {
--   why = "rupture" | "minefield", left (seconds of the debuff left), health (the bot's HP), speed, magicResist,
--   threat (Rules.Threat of the visible enemy heroes within THREAT_RADIUS), damage5s (their 5 s estimate), enemies,
--   allies (heroes within THREAT_RADIUS, the bot counted in allies), recentlyHit (hit by an enemy hero in the last
--   1.5 s), towerHit (an enemy tower hits the bot and it is in the tower's reach), towerDps (that tower's damage per
--   second on the bot), towerOut (the walk out of its reach), inZone (inside an enemy damaging ground effect), zoneOut
--   (the walk out of it), exitDist (the walk out of the minefield, when its sign is seen), channelling (casting or
--   channelling: a TP home stands already), cost (Rules.MoveCost of walking the time left, for the log),
--   graveLeft (seconds of Shallow Grave left on the bot, nil: none; Rules.GraveWalk) }
-- Returns act ("stand" | "move" | nil: leave the bot alone), reason, and the walk cost the decision used (nil: none).
-- Every move needs a walk the bot survives (Rules.WalkSafe). A move reason whose walk it would not survive stands
-- ("no-escape"): running only kills it faster; it stands and hits back. Under Shallow Grave a ruptured no-escape walks
-- instead ("grave", Rules.GraveWalk).
function Rules.Decide(s)
	if s.channelling then
		return nil, "channel", nil
	end
	local left = s.left or 0
	if left < Rules.END_SECS then
		return "move", "ending", 0
	end
	local health = s.health or 0
	local blocked = nil
	if s.towerHit then
		-- The tower's hits while standing against the walk out of its reach.
		local walk = Rules.WalkCost(s, s.towerOut)
		if (s.towerDps or 0) * left > walk then
			if Rules.WalkSafe(walk, health) then
				return "move", "tower", walk
			end
			blocked = walk
		end
	end
	if s.inZone then
		-- The ground effect's damage is not known: a walk out the bot survives is taken.
		local walk = Rules.WalkCost(s, s.zoneOut)
		if Rules.WalkSafe(walk, health) then
			return "move", "zone", walk
		end
		blocked = blocked or walk
	end
	local threat = s.threat or 0
	local danger = threat >= health
	local fight = (s.enemies or 0) >= 2 and (s.enemies or 0) > math.max(1, s.allies or 1) and s.recentlyHit
	if danger or fight then
		-- Standing costs `threat`; the walk is taken when it costs less and the bot survives it.
		local walk = Rules.WalkCost(s, Rules.EscapeDist(s))
		if walk < threat and Rules.WalkSafe(walk, health) then
			return "move", danger and "danger" or "fight", walk
		end
		if danger then
			blocked = blocked or walk
		end
	end
	if blocked ~= nil then
		if Rules.GraveWalk(s) then
			return "move", "grave", blocked
		end
		return "stand", "no-escape", blocked
	end
	return "stand", "cheaper", nil
end

-- #375 (maintainer, 2026-12-29, Q13: "a hero in Shallow Grave (not False Promise) walks under Rupture, only when the
-- Rupture rule already says no escape"). Shallow Grave: "cannot die while under its protection" (abilities_english.txt,
-- DOTA_Tooltip_ability_dazzle_shallow_grave_Description), so Rupture's walk damage stops at 1 HP while it lasts. A
-- no-escape stand dies when the grave ends (games 256 t=3230, 257 t=1302: Dazzle stood under his own grave and died as
-- it ended); a walk at least gains ground toward allies or the fountain. False Promise is not a grave: it holds the
-- damage taken while walking and deals it at the end (s.graveLeft is read for Dazzle's modifier only).
-- The walk stops GRAVE_MIN_LEFT before the grave ends: the facts refresh every 0.2 s (hold_still.lua FACTS_GAP), so
-- a stop with 0.5 s left lands before the grave is gone.
Rules.GRAVE_MODIFIER = "modifier_dazzle_shallow_grave"
Rules.GRAVE_MIN_LEFT = 0.5
function Rules.GraveWalk(s)
	return s.why == "rupture" and type(s.graveLeft) == "number" and s.graveLeft > Rules.GRAVE_MIN_LEFT
end

-- Hysteresis: a "move" taken at prevAt holds MOVE_KEEP seconds against a new "stand". Returns the act to use. A move
-- out of a tower's reach or a ground effect (prevReason "tower" / "zone") is not held: once out, the bot stands, so
-- the walk stays the one whose cost was checked. A new "no-escape" (reason) is not held either: that walk kills.
function Rules.Settle(prevAct, prevAt, act, now, prevReason, reason)
	if prevReason == "tower" or prevReason == "zone" or reason == "no-escape" then
		return act
	end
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
-- think that saw it. Game 227 (t=1208, four bots): the hero modifier read left=0.5 for the whole field, an aura's
-- linger time, not the field's; a reading under AURA_LINGER counts as no duration.
Rules.AURA_LINGER = 1.0
function Rules.MinefieldLeft(modifierLeft, firstSeenAt, now)
	if type(modifierLeft) == "number" and modifierLeft >= Rules.AURA_LINGER then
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

-- While the bot stands it acts as if rooted (maintainer, game 227: "they could, just like being rooted. just make sure
-- not to cast skills that move the unit (charge, force staff, dawnbreaker 1st or 2nd skills, etc). they can TP when
-- needed"). A cast that moves the caster does not go out; a teleport does.
--
-- Source: local/game-data/2026-12-11 scripts/npc (heroes/*.txt, npc_abilities.txt, items.txt). Every ability and item
-- whose AbilityBehavior has DOTA_ABILITY_BEHAVIOR_ROOT_DISABLES (the game's own "cannot be cast while rooted" flag):
-- 68 names, 8 of them teleports (Rules.TELEPORTS), the other 60 here. Then 16 the flag does not carry, from their
-- tooltips (resource/localization/abilities_english.txt): Starbreaker ("Can be self-cast to move forward") and
-- Celestial Hammer (the maintainer named both; Converge, which pulls her to it, is flagged), Shield Crash ("jumps in
-- the air and slams back ... in front"), Earthshock ("leaps forward"), Bunny Hop ("Leaps backward"), Crystal Clone
-- ("Slides in a direction"), Life Break ("leaping at a target"), Omnislash ("leaps towards the target"), Waning Rift
-- ("Puck teleports to the target location"), Hookshot ("launches himself into the target"), Onslaught's release
-- ("Begins the rush"), Nether Swap ("swaps positions"), Infest ("infests the body of a target unit"), Concussive
-- Grenade ("knocking them and Sniper back"), Launch Snowball and Harpoon ("pulls you and the target closer").
-- Not listed (unverified that the caster moves): Kez's Echo Slash. Earthshaker's Enchant Totem leap (Scepter) is not
-- listed either: the same name self-casts in place, so hero_earthshaker.lua holds the leap itself while he stands.
Rules.MOVES_CASTER = {}
for _, name in ipairs({
	-- DOTA_ABILITY_BEHAVIOR_ROOT_DISABLES
	"antimage_blink",
	"chaos_knight_armageddon",
	"chaos_knight_reality_rift",
	"dawnbreaker_converge",
	"earth_spirit_rolling_boulder",
	"ember_spirit_activate_fire_remnant",
	"ember_spirit_sleight_of_fist",
	"enraged_wildkin_hurricane",
	"faceless_void_time_walk",
	"faceless_void_time_walk_reverse",
	"juggernaut_trinity",
	"juggernaut_vaulted_strike",
	"kez_grappling_claw",
	"lone_druid_spirit_bear_return",
	"magnataur_skewer",
	"marci_companion_run",
	"meepo_petrify",
	"mirana_leap",
	"monkey_king_primal_spring",
	"monkey_king_transfiguration",
	"monkey_king_tree_dance",
	"morphling_waveform",
	"necrolyte_death_seeker",
	"ogre_seal_flop",
	"pangolier_gyroshell",
	"pangolier_swashbuckle",
	"phantom_assassin_phantom_strike",
	"phantom_lancer_doppelwalk",
	"phoenix_icarus_dive",
	"phoenix_sun_ray_toggle_move",
	"primal_beast_onslaught",
	"puck_ethereal_jaunt",
	"queenofpain_blink",
	"riki_blink_strike",
	"ringmaster_summon_unicycle",
	"ringmaster_whoopee_cushion",
	"sandking_burrowstrike",
	"shredder_timber_chain",
	"slark_pounce",
	"spectre_reality",
	"spirit_breaker_charge_of_darkness",
	"spirit_breaker_nether_strike",
	"storm_spirit_ball_lightning",
	"techies_suicide",
	"tusk_drinking_buddies",
	"tusk_snowball",
	"viper_nose_dive",
	"void_spirit_astral_step",
	"void_spirit_dissimilate",
	"zuus_heavenly_jump",
	"item_arcane_blink",
	"item_blink",
	"item_fallen_sky",
	"item_flicker",
	"item_horizon",
	"item_ogre_seal_totem",
	"item_overwhelming_blink",
	"item_pogo_stick",
	"item_super_blink",
	"item_swift_blink",
	-- From the tooltips (above)
	"dawnbreaker_fire_wreath",
	"dawnbreaker_celestial_hammer",
	"pangolier_shield_crash",
	"ursa_earthshock",
	"enchantress_bunny_hop",
	"crystal_maiden_crystal_clone",
	"huskar_life_break",
	"juggernaut_omni_slash",
	"puck_waning_rift",
	"rattletrap_hookshot",
	"primal_beast_onslaught_release",
	"vengefulspirit_nether_swap",
	"life_stealer_infest",
	"sniper_concussive_grenade",
	"tusk_launch_snowball",
	"item_harpoon",
}) do
	Rules.MOVES_CASTER[name] = true
end
-- Moves the caster only when cast on himself: Force Staff / Force Boots ("Pushes any target unit"), Hurricane Pike
-- ("Can be cast on self or allies to push the target"), Firesnap Cookie ("feeds a potent cookie to Mortimer or an
-- ally, causing them to hop").
Rules.MOVES_CASTER_ON_SELF = {
	item_force_staff = true,
	item_force_boots = true,
	item_hurricane_pike = true,
	snapfire_firesnap_cookie = true,
}
-- Moves the caster when cast on an enemy: Hurricane Pike ("Pushes you and target enemy ... away from each other").
Rules.MOVES_CASTER_ON_ENEMY = {
	item_hurricane_pike = true,
}
-- Teleports stay allowed ("they can TP when needed"): the 8 ROOT_DISABLES teleports, Boots of Travel (an upgraded TP
-- Scroll), and the channelled or delayed relocations (Relocate, Solar Guardian, Trap Teleport).
Rules.TELEPORTS = {
	item_tpscroll = true,
	item_travel_boots = true,
	item_travel_boots_2 = true,
	furion_teleportation = true,
	tinker_keen_teleport = true,
	meepo_poof = true,
	abyssal_underlord_portal_warp = true,
	twin_gate_portal_warp = true,
	stone_of_recall_teleport = true,
	templar_assassin_hidden_gates = true,
	templar_assassin_trap_teleport = true,
	wisp_relocate = true,
	dawnbreaker_solar_guardian = true,
}
-- Is the unit standing still now (its hold, bot._holdStill, set by hold_still.lua)? The walking steps of the item think
-- (deflect walks, snake / maze / glyph walk-outs, tower deny, last-hit timing, deaggro, kiting, the roam last hit) ask
-- it first and do nothing while it is true, so the spells and items run as for a rooted hero.
function Rules.Standing(unit, now)
	local hold = unit ~= nil and unit._holdStill or nil
	return hold ~= nil and hold.untilAt ~= nil and (now or DotaTime()) < hold.untilAt
end

-- Bots standing now (bot -> true), kept by hold_still.lua: the IsFullyCastable patch in global_overrides.lua reads
-- it first, so it costs one next() per call while nobody stands. Not a rule: shared state, here because this file
-- requires nothing (global_overrides.lua loads it without a require loop).
Rules.STANDERS = {}
-- A unit- or point-target cast this far past the cast range would walk the bot into range: it does not go out.
Rules.RANGE_MARGIN = 75

function Rules.IsTeleport(name)
	return Rules.TELEPORTS[name] == true
end

-- Does casting `name` move the caster? onSelf: the target is the caster; onEnemy: the target is an enemy unit.
function Rules.CastMoves(name, onSelf, onEnemy)
	if name == nil or Rules.TELEPORTS[name] then
		return false
	end
	if Rules.MOVES_CASTER[name] then
		return true
	end
	if onSelf and Rules.MOVES_CASTER_ON_SELF[name] then
		return true
	end
	return onEnemy == true and Rules.MOVES_CASTER_ON_ENEMY[name] == true
end

-- Would the bot walk to cast? dist: to the target; castRange <= 0: no range known (no check).
function Rules.OutOfRange(dist, castRange)
	if type(dist) ~= "number" or type(castRange) ~= "number" or castRange <= 0 then
		return false
	end
	return dist > castRange + Rules.RANGE_MARGIN
end

-- Would an attack order walk the bot? Attack range is taken from the edges of both units (their bounding radii; not in
-- the game files, unverified), plus 25.
function Rules.AttackOutOfRange(dist, attackRange, ownRadius, targetRadius)
	if type(dist) ~= "number" or type(attackRange) ~= "number" then
		return false
	end
	return dist > attackRange + (ownRadius or 0) + (targetRadius or 0) + 25
end

-- The stand's own attack (hold_still.lua attackTarget): a target within the attack range taken from the edges of both
-- units, with no margin, so it is never looser than AttackOutOfRange (the guard the order passes). #510, live game
-- 86ce16f at 11:53: a centre-to-centre check against GetAttackRange() (150 for a melee hero) read the Bloodseeker next to
-- Earthshaker as out of range, and the stand hit a creep instead.
function Rules.AttackInReach(dist, attackRange, ownRadius, targetRadius)
	if type(dist) ~= "number" or type(attackRange) ~= "number" then
		return false
	end
	return dist <= attackRange + (ownRadius or 0) + (targetRadius or 0)
end

-- A spell cast while standing (#510, Earthshaker's Totem and Fissure) keeps the mana of a ready ultimate: reserve is
-- its mana cost when it is learned and off cooldown (0: not ready). A reserve the bot cannot pay now anyway keeps
-- nothing back (holding mana for a spell it cannot cast helps no one while it is being hit).
function Rules.AffordsWithReserve(mana, cost, reserve)
	if type(mana) ~= "number" or type(cost) ~= "number" then
		return false
	end
	reserve = type(reserve) == "number" and reserve or 0
	if reserve > 0 and mana >= reserve then
		return mana >= cost + reserve
	end
	return mana >= cost
end

-- A Blink under Rupture or in a minefield (#510, live game a1bff8d at 45:14). Rupture damages the whole Blink distance:
-- Puck's jump-probe read dist=1199 lost=661 (= 1199 x 0.55, level 3) within 0.5 s, with no enemy near, and she died. A
-- TP under Rupture cost nothing (Keeper of the Light, dist=5654 lost=-78 and dist=9831 lost=-113), so teleports stay
-- allowed (Rules.TELEPORTS). The minefield's cost for a Blink is not measured (unverified): the walk's rate is used.
-- Rupture's share by its level: GameValues.AbilityValue.bloodseeker_rupture.movement_damage_pct (45 / 50 / 55); the
-- highest when the caster's level is not seen (a fogged Bloodseeker, a Rubick).
Rules.RUPTURE_SHARE_MAX = 0.55

-- pct: movement_damage_pct of the caster's Rupture level (nil or 0: not known). Returns the share of the distance.
function Rules.RuptureShare(pct)
	if type(pct) == "number" and pct > 0 then
		return pct / 100
	end
	return Rules.RUPTURE_SHARE_MAX
end

-- What a Blink of `dist` units costs under why: share (Rules.RuptureShare) for Rupture; the minefield's walk rate after
-- magic resistance.
function Rules.JumpCost(why, dist, share, magicResist)
	dist = math.max(0, dist or 0)
	if why == "rupture" then
		return dist * (share or Rules.RUPTURE_SHARE_MAX)
	end
	return Rules.MoveCostDist(why, dist, magicResist)
end

-- Does the Blink stay in the bag? j: { cost (Rules.JumpCost), health, act (the hold's act: "stand" | "move" | nil),
-- standCost (the threat the hold weighed for standing), walkCost (the walk it weighed for a move; nil: none) }.
-- Returns nil (it goes), "hp" (it leaves the bot under WALK_MARGIN of its HP, as a walk would not be allowed) or
-- "stand" / "walk" (it costs more than what the hold chose: standing's threat, or the walk it weighed for the move).
-- The stand rule itself (Rules.Decide) is unchanged: this only compares the Blink with the option it already picked.
function Rules.JumpSkip(j)
	local cost = j.cost or 0
	if cost <= 0 then
		return nil
	end
	if not Rules.WalkSafe(cost, j.health) then
		return "hp"
	end
	if j.act == "move" and type(j.walkCost) == "number" then
		if cost > j.walkCost then
			return "walk"
		end
		return nil
	end
	if cost > (j.standCost or 0) then
		return "stand"
	end
	return nil
end

-- Maintainer, 2026-12-31 ("agree to all defaults", #674): a Blink Dagger may leave a no-escape stand when the jump costs
-- less than standing's threat and leaves the bot 15% of its HP (Rules.JumpSkip). Every other caster-moving cast stays
-- held while the bot stands.
Rules.STAND_BLINKS = {
	item_blink = true,
	item_overwhelming_blink = true,
	item_swift_blink = true,
	item_arcane_blink = true,
}
function Rules.StandLetsOut(name, reason)
	return reason == "no-escape" and Rules.STAND_BLINKS[name] == true
end

-- The distance a caster-moving cast takes the caster (#510, priced in the hold's move window with Rules.JumpCost).
-- kind: the cast guard's "location" | "tree" | "entity" | "none". targetDist: to the target point or unit; castRange:
-- the ability's (<= 0: none known); fixed: a distance from the game values (Rules.JUMP_KEYS, or an item's push length)
-- for a no-target or self cast. nil: not known (the cast is let go).
function Rules.CastJumpDist(kind, targetDist, castRange, fixed)
	if kind == "location" or kind == "tree" then
		if type(targetDist) ~= "number" then
			return nil
		end
		if type(castRange) == "number" and castRange > 0 then
			return math.min(targetDist, castRange)
		end
		return targetDist
	end
	if type(fixed) == "number" and fixed > 0 then
		return fixed
	end
	if kind == "entity" and type(targetDist) == "number" then
		return targetDist
	end
	return nil
end

-- Game-values keys that hold how far a no-target leap goes, first found wins (bots/lib/data/game_values.lua, from the
-- hero files: mirana_leap leap_distance 650, slark_pounce pounce_distance 700, ursa_earthshock hop_distance 250,
-- enchantress_bunny_hop hop_distance 500, pangolier_shield_crash jump_horizontal_distance 225, ...).
Rules.JUMP_KEYS = {
	"leap_distance",
	"pounce_distance",
	"hop_distance",
	"jump_horizontal_distance",
	"jump_distance",
	"max_travel_distance",
	"max_distance",
	"dash_range",
}

return Rules
