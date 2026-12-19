-- Shared bot system: chain disables (#228, "the next stun lands as the last one ends").
--
-- Two of our stuns on one enemy hero at once waste the second one: the stun times overlap instead of adding up.
-- The rule sits in the cast guard (global_overrides.lua GuardCast), so every hero file and the item code get it
-- without a change of their own:
--   * A listed disable (DISABLES below) ordered on an enemy hero who is stunned or hexed for longer than the new
--     disable needs to land (its cast point + delay + travel + walk into range + MARGIN) is refused. The bot
--     attacks that hero instead, and the hero file orders the disable again on a later think; it goes through
--     once the time left is down to what it needs.
--   * A unit-target disable that goes through (or a point one into a running stun) reserves the hero for the team
--     (Chain.claims) until it lands: a second bot whose own disable would land in that window holds it too. Bots
--     that ordered at the same moment used to stun together; now the second one waits for the first stun to end.
--   * A root (Frostbite, Ensnare: DISABLES entries with holdOnly) is held the same way while the hero is stunned,
--     hexed or reserved by a teammate's stun, so it lands as the stun ends instead of under it. It reserves nothing
--     and never counts as disabled itself. Games 170-172: our Wraithfire Blast and Frostbite went out on one laner
--     in the same second 6 times.
--   * Root follow (#228, game 174 7:52): a stun or hex ordered on a hero held by a listed root (ROOT_MODIFIERS:
--     Frostbite, Ensnare) is held until it lands as the root ends, so the two add up. It goes at once when the hero
--     channels (the root does not stop a channel or a cast), when he is below ROOT_KILL_HP (a kill: stop his spells
--     now), or for the usual blocks (retreat, our HP, far, HOLD_CAP). Stun picks use Fu.IsHardDisabled, which leaves
--     a rooted or disarmed hero a target (before, Wraith King's picks skipped the frostbitten Lion and stunned Mars).
--   * Focus follow (#228, maintainer game 174: "if the gank focused on a hero, any disable chain should follow. unless
--     there is valid reason to split disables"): a listed disable (DISABLES, and FOCUS_ONLY: Spear of Mars) ordered on
--     an enemy hero while the team focuses another one (Chain.FocusHero: our heroes within FOCUS_RADIUS attacking or
--     going on him, a teammate's disable on its way to him) goes to the focus hero instead, and the rules above time
--     it. It stays on its own hero for a split reason (focus_rules.lua FocusRules.Split: he channels, casts or is
--     about to kill an ally; the focus hero is magic immune, out of range, locked for the whole kill, or a point
--     order would have to hit a moving focus hero). Logs "... focus-follow hero= from= spell= why=" and
--     "... focus-split hero= focus= spell= why=" (throttled).
--   * A fast line stun (claimFree: Earth Spike, Impale, Burrowstrike) aimed at a free hero reserves him too: at
--     2800 / 1600 / 2000 speed it rarely misses in lane, and a teammate's Hex, Wraithfire Blast or Frostbite ordered
--     in that window would land under it. A delayed area stun on a free hero (Torrent, Light Strike Array, Split
--     Earth, Ice Path) still reserves nothing: it can miss. Spear of Mars is not listed (it stuns only when it pins).
--   * Most hero files never order a disable on a hero Fu.IsDisabled already calls disabled (they wait for the
--     stun to end, then pay their own cast point). For a bot that holds a disable on a hero, Fu.IsDisabled
--     (general_utils/hero_state.lua) calls that hero free once the time left is down to the bot's need, so the
--     file orders the disable in time (Chain.ReleaseEarly). Only for that bot, that hero, while the hold lives.
-- No hold on a channelling hero (the stun ends the TP / channel), while the bot retreats or is below 30% HP, from
-- farther than HOLD_RANGE / attack range + ATTACK_BUFFER (the attack order would walk it in; not for a NO_ATTACK
-- modifier such as Cold Embrace, where the hold sends no attack), or for longer than HOLD_CAP. Only stuns and hexes
-- count as disabled (roots, silences and slows leave the hero able to act or blink), and only a time left read from a
-- listed modifier counts: an unread time means no hold.
-- Cost: one GetName per targeted cast order; the rest only for a listed disable on an enemy hero. No scan of
-- nearby units; Fu.IsDisabled pays one compare (Chain.live) while no bot holds.
--
-- Logs: "[SHy-CHAIN] t= <bot> hold hero= spell= left= need= gap= dist= far= atk= src=" (throttled), "... cast hero=
-- spell= left= need= gap= dist= far= atk= held= real= why= mod=" (far= the hold's distance limit, - for none; atk= the
-- attack range read that set it; a cast line is a disable cast into a running disable, once per bot, spell and hero
-- every 3s; why=held after a hold, chain without one, blocked / far / cap when the rule did not wait),
-- "... unknown hero= spell= n= mods=" (stunned or hexed but no listed modifier: the list misses a name; n= counts
-- the unlisted names, disable-looking ones first, at most UNKNOWN_CAP shown), "... off"
-- (the time left did not count down: the rule switches itself off for the game), "... error" (once per game).
local Chain = {}

local FocusRules = require(GetScriptDirectory() .. "/lib/systems/focus_rules")

Chain.MARGIN = 0.25 -- s: turn to face the target plus order latency (the ability think runs every 1-3 frames)
Chain.MIN_HOLD = 0.15 -- s: a shorter wait is not worth an order
Chain.MAX_LEFT = 6 -- s: a longer read is not a stun we chain into (a misread or a permanent modifier)
Chain.HOLD_CAP = 4 -- s: one hold never lasts longer
Chain.CLAIM_GRACE = 0.3 -- s: a reservation counts this long past its landing time, then the modifier read rules
Chain.CLAIM_MAX = 2.5 -- s: a reservation never lasts longer (a cancelled cast)
Chain.LOW_HP = 0.3
-- Root follow: below this HP share the rooted hero is stunned at once (a kill), not after the root.
Chain.ROOT_KILL_HP = 0.35
-- No hold when the bot stands farther from the hero than this or its attack range + ATTACK_BUFFER: the hold's attack
-- order would walk it in from Fissure / Torrent / Ice Path range.
Chain.HOLD_RANGE = 700
Chain.ATTACK_BUFFER = 350
Chain.POINT_MATCH = 300 -- a point cast counts for the bot's target when it is this close to the point
Chain.LOG_GAP = 3

-- Disables the rule covers, from the 7.42 game files (pak01_dir.vpk scripts/npc/heroes/npc_dota_hero_<name>.txt and
-- scripts/npc/items.txt, read 2026-11-19). kind: the cast the guard sees (unit = entity order, point = location
-- order). speed / delay / duration: the ability's special-value keys, read from the caster's own handle; the
-- numbers after them are the game-file values, used when a read gives 0. No-target stuns (Hoof Stomp, Ravage,
-- Reverse Polarity) and channelled ones (Shackles, Fiend's Grip, Dismember) are left out on purpose.
Chain.DISABLES = {
	-- Unit target, projectile: bolt_speed 1000, bolt_stun_duration 1.0-1.75.
	sven_storm_bolt = { unit = true, speed = { "bolt_speed", 1000 }, duration = { "bolt_stun_duration", 1 } },
	-- magic_missile_speed 1350, magic_missile_stun 1.2-1.8.
	vengefulspirit_magic_missile = {
		unit = true,
		speed = { "magic_missile_speed", 1350 },
		duration = { "magic_missile_stun", 1.2 },
	},
	-- blast_speed 1200, blast_stun_duration 1.2-1.8.
	skeleton_king_hellfire_blast = {
		unit = true,
		speed = { "blast_speed", 1200 },
		duration = { "blast_stun_duration", 1.2 },
	},
	-- chaos_bolt_speed 900; the stun is random between stun_min and stun_max: the shorter one is reserved.
	chaos_knight_chaos_bolt = { unit = true, speed = { "chaos_bolt_speed", 900 }, duration = { "stun_min", 1.25 } },
	-- projectile_speed 1600 (Elder Dragon Form range), stun_duration 1.8-2.4.
	dragon_knight_dragon_tail = {
		unit = true,
		speed = { "projectile_speed", 1600 },
		duration = { "stun_duration", 1.8 },
	},
	-- Instant: stun_duration 1.2.
	ogre_magi_fireblast = { unit = true, duration = { "stun_duration", 1.2 } },
	ogre_magi_unrefined_fireblast = { unit = true, duration = { "stun_duration", 1.2 } },
	-- Instant hexes: duration 2-3.2 (Lion), 2-2.9 (Shadow Shaman), sheep_duration 2.8 (Scythe of Vyse).
	lion_voodoo = { unit = true, duration = { "duration", 2 } },
	shadow_shaman_voodoo = { unit = true, duration = { "duration", 2 } },
	item_sheepstick = { unit = true, duration = { "sheep_duration", 2.8 } },
	-- Instant: stun_duration 1.6 (Abyssal Blade active).
	item_abyssal_blade = { unit = true, duration = { "stun_duration", 1.6 } },
	-- Primal Roar: duration 3-4.
	beastmaster_primal_roar = { unit = true, duration = { "duration", 3 } },
	-- Point, delayed: light_strike_array_delay_time 0.5, light_strike_array_stun_duration 1.2-2.4.
	lina_light_strike_array = {
		point = true,
		delay = { "light_strike_array_delay_time", 0.5 },
		duration = { "light_strike_array_stun_duration", 1.2 },
	},
	-- delay 0.35, duration 1.7.
	leshrac_split_earth = { point = true, delay = { "delay", 0.35 }, duration = { "duration", 1.7 } },
	-- path_delay 0.2, stun_duration 1.25-2.
	jakiro_ice_path = { point = true, delay = { "path_delay", 0.2 }, duration = { "stun_duration", 1.25 } },
	-- No delay after the 0.69 cast point: stun_duration 1-1.6.
	earthshaker_fissure = { point = true, duration = { "stun_duration", 1 } },
	-- delay 1.6, stun_duration 1.4.
	kunkka_torrent = { point = true, delay = { "delay", 1.6 }, duration = { "stun_duration", 1.4 } },
	-- Lines: speed 2800 / duration 1.3-2.2 (Earth Spike, also unit target), speed 1600 / duration 1.25-2 (Impale),
	-- burrow_speed 2000 / burrow_duration 1.2-1.8 (Burrowstrike). claimFree: they reserve a free hero too (header).
	lion_impale = {
		point = true,
		unit = true,
		claimFree = true,
		speed = { "speed", 2800 },
		duration = { "duration", 1.3 },
	},
	nyx_assassin_impale = {
		point = true,
		claimFree = true,
		speed = { "speed", 1600 },
		duration = { "duration", 1.25 },
	},
	sandking_burrowstrike = {
		point = true,
		claimFree = true,
		speed = { "burrow_speed", 2000 },
		duration = { "burrow_duration", 1.2 },
	},
	-- Roots (holdOnly: held for a running or reserved stun, reserve nothing; header). Game files of 2026-12-11
	-- (scripts/npc/heroes/npc_dota_hero_<name>.txt): Frostbite UNIT_TARGET, cast point 0.3, instant, duration 1.5-3;
	-- Ensnare UNIT_TARGET, cast point 0.3, net_speed 1500, duration 2.75-5.
	crystal_maiden_frostbite = { unit = true, holdOnly = true, duration = { "duration", 1.5 } },
	naga_siren_ensnare = {
		unit = true,
		holdOnly = true,
		speed = { "net_speed", 1500 },
		duration = { "duration", 2.75 },
	},
}

-- Modifiers whose time left is the time a hero stays stunned or hexed. Names from the game's localization
-- (resource/localization/abilities_english.txt: DOTA_Tooltip_<name>, tooltips "Stunned" / "Hexed"). Most stuns
-- use the shared modifier_stunned; the rest carry their own.
Chain.MODIFIERS = {
	modifier_stunned = true,
	modifier_bashed = true,
	modifier_hexxed = true,
	modifier_sheepstick_debuff = true,
	modifier_lion_voodoo = true,
	modifier_shadow_shaman_voodoo = true,
	modifier_item_princes_knife_hex = true,
	modifier_lion_impale = true,
	modifier_nyx_assassin_impale = true,
	modifier_sandking_impale = true,
	modifier_kunkka_torrent = true,
	modifier_jakiro_ice_path_stun = true,
	modifier_earthshaker_fissure_stun = true,
	modifier_tiny_avalanche_stun = true,
	modifier_tidehunter_ravage = true,
	modifier_magnataur_reverse_polarity_stun = true,
	modifier_mars_spear_stun = true,
	modifier_rubick_telekinesis_stun = true,
	modifier_monkey_king_boundless_strike_stun = true,
	modifier_pangolier_gyroshell_stunned = true,
	modifier_dawnbreaker_fire_wreath_smash_stun = true,
	modifier_dawnbreaker_solar_guardian_landing_stun = true,
	modifier_faceless_void_chronosphere_freeze = true,
	modifier_faceless_void_timelock_freeze = true,
	modifier_techies_stasis_trap_stunned = true,
	modifier_spirit_breaker_greater_bash = true,
	-- Dream Coil's break stun (game 088 [SHy-CHAIN] unknown lines; datafeed hero_id 13: coil_stun_duration 1.5-2.5).
	modifier_puck_coil_break_stun = true,
	-- Cold Embrace freezes the enemy Wyvern's ally solid for 4s (datafeed hero_id 112: duration 4): the engine
	-- calls him stunned (game 088 t=1445: Rubick inside it read as stunned with no listed modifier). A stun that
	-- lands inside it is wasted, so the next one waits for its end. The cocoon blocks physical damage: the hold
	-- does not attack him (NO_ATTACK).
	modifier_winter_wyvern_cold_embrace = true,
}

-- Focus follow only (no hold, no reservation): Spear of Mars stuns only when it pins (header), but on the focus hero it
-- still slows his escape and adds damage. Point order (scripts/npc/heroes/npc_dota_hero_mars.txt: POINT).
Chain.FOCUS_ONLY = {
	mars_spear = { point = true },
}
-- Our heroes this far from the casting bot vote for the focus hero.
Chain.FOCUS_RADIUS = 1600

-- Roots a stun follows (root follow, header). Names from the game's localization (resource/localization/
-- abilities_english.txt of 2026-12-11: DOTA_Tooltip_modifier_crystal_maiden_frostbite "Frostbite",
-- DOTA_Tooltip_modifier_naga_siren_ensnare "Ensnare"); durations 1.5-3 and 2.75-5 (DISABLES above).
Chain.ROOT_MODIFIERS = {
	modifier_crystal_maiden_frostbite = true,
	modifier_naga_siren_ensnare = true,
}

-- Listed modifiers whose hero takes no physical damage: a hold on them sends no attack. A bot out of cast range walks
-- toward the hero; one in range gets no order (its mode keeps it where it is, ready to cast when the cocoon ends:
-- a move order every think would walk a ranged caster up to the frozen hero, next to the Wyvern).
Chain.NO_ATTACK = {
	modifier_winter_wyvern_cold_embrace = true,
}

-- The unknown line names at most UNKNOWN_CAP modifiers; names that look like a disable come first, so a long list
-- (auras, item buffs, trackers) does not cut the one the MODIFIERS list misses.
Chain.UNKNOWN_CAP = 16
Chain.DISABLE_WORDS = { "stun", "hex", "voodoo", "bash", "freeze", "frozen", "sleep", "embrace", "coil", "impale" }

Chain.enabled = true
Chain.live = 0 -- bots with a live hold stamp (Fu.IsDisabled's fast path)
Chain.claims = {} -- [team][hero name] = { caster =, landsAt =, endsAt = }
Chain.stamps = {} -- [bot] = { hero =, spell =, need =, startedAt =, untilAt = }
Chain.check = { pass = 0, fail = 0 } -- countdown self-check of the time-left read

-- Pure rules ---------------------------------------------------------------------------------------------------

-- Seconds from the order until the disable lands, plus MARGIN.
function Chain.Need(castPoint, delay, distance, speed, castRange, moveSpeed)
	local need = math.max(0, castPoint or 0) + math.max(0, delay or 0)
	if speed ~= nil and speed > 0 and distance ~= nil then
		need = need + math.min(distance, math.max(castRange or distance, 0)) / speed
	end
	if distance ~= nil and castRange ~= nil and castRange > 0 and distance > castRange then
		need = need + (distance - castRange) / math.max(100, moveSpeed or 300)
	end
	return need + Chain.MARGIN
end

-- A time left to trust: a number in (0, MAX_LEFT], else nil.
function Chain.SaneLeft(left)
	if type(left) ~= "number" or left ~= left or left <= 0 or left > Chain.MAX_LEFT then
		return nil
	end
	return left
end

-- "hold" while the running disable outlasts the new one's landing by more than MIN_HOLD, else "cast".
-- heldFor: how long this bot has held already (HOLD_CAP ends it). blocked: a reason not to hold at all.
function Chain.Decide(left, need, heldFor, blocked)
	if blocked or left == nil or need == nil then
		return "cast"
	end
	if (heldFor or 0) >= Chain.HOLD_CAP then
		return "cast"
	end
	if left - need > Chain.MIN_HOLD then
		return "hold"
	end
	return "cast"
end

-- Root follow (header): "hold" while the root outlasts the stun's landing by more than MIN_HOLD, else "cast", and why:
-- hold, channel (stun now: the root does not stop it), kill (hp under ROOT_KILL_HP), blocked, far, cap, end.
-- s = { channel =, hp = (the rooted hero's HP share), blocked =, far = }.
function Chain.RootFollow(rootLeft, need, heldFor, s)
	s = s or {}
	if s.channel then
		return "cast", "channel"
	end
	if s.hp ~= nil and s.hp < Chain.ROOT_KILL_HP then
		return "cast", "kill"
	end
	if s.blocked then
		return "cast", "blocked"
	end
	if s.far then
		return "cast", "far"
	end
	if (heldFor or 0) >= Chain.HOLD_CAP then
		return "cast", "cap"
	end
	if rootLeft ~= nil and need ~= nil and rootLeft - need > Chain.MIN_HOLD then
		return "hold", "hold"
	end
	return "cast", "end"
end

-- Kill focus (#228, game 174 7:52: Wraith King went on Lion, 58% of 800 HP, but his team-fight pick stunned Mars,
-- the hero with the most damage). list = { { hp = HP left, burst = our nearby team's estimated damage to him,
-- target = true for the hero the bot is going on }, ... } (heroes the stun can reach and may stun). Returns the index
-- of the hero to stun first and why: "target" (the bot's own target), "kill" (the lowest HP whose HP our burst
-- covers), or nil: no kill target, the caller keeps its own pick.
function Chain.KillFocus(list)
	for index, entry in ipairs(list or {}) do
		if entry.target then
			return index, "target"
		end
	end
	local best, bestHp = nil, nil
	for index, entry in ipairs(list or {}) do
		local hp = entry.hp or math.huge
		if (entry.burst or 0) >= hp and (bestHp == nil or hp < bestHp) then
			best, bestHp = index, hp
		end
	end
	if best ~= nil then
		return best, "kill"
	end
	return nil
end

-- The farthest the bot may stand from the hero and still hold, or nil for no limit. The limit exists because the
-- hold's attack order would walk the bot in from Fissure / Torrent range. A hero in a NO_ATTACK modifier gets no attack
-- order (and a bot out of cast range walks only as far as the cast itself would take it), so there is no limit
-- (#228, game 091 t=1666: Lion held Earth Spike on a Wyvern in Cold Embrace with 2.20s left, released it 0.33s later
-- as why=far at dist=801, and 0.74s of the stun landed on the cocoon).
function Chain.FarLimit(attackRange, noAttack)
	if noAttack then
		return nil
	end
	return math.max(Chain.HOLD_RANGE, (attackRange or 0) + Chain.ATTACK_BUFFER)
end

-- The time left a teammate's reservation promises (nil when there is none, it is the caster's own, or it lapsed).
function Chain.ClaimLeft(claim, now, me)
	if claim == nil or claim.caster == me then
		return nil
	end
	if now > claim.landsAt + Chain.CLAIM_GRACE or now > claim.madeAt + Chain.CLAIM_MAX then
		return nil
	end
	return math.max(0, claim.endsAt - now)
end

-- Whether a disable that goes through reserves the hero for the team: a unit-target order, a point order into a
-- running stun, or a fast line (claimFree) on a free hero; never a root (holdOnly). running: a stun or hex was read.
function Chain.Reserves(spec, kind, running)
	if spec == nil or spec.holdOnly then
		return false
	end
	return kind == "entity" or running == true or spec.claimFree == true
end

-- Countdown self-check: two reads of one modifier dt apart should drop by dt. Returns "yes", "no" or nil (too
-- close together, or the time went up: a new stun refreshed it).
function Chain.Countdown(left1, t1, left2, t2)
	local dt = t2 - t1
	if dt < 0.3 or left1 == nil or left2 == nil or left2 > left1 + 0.05 then
		return nil
	end
	return math.abs((left1 - left2) - dt) <= 0.25 and "yes" or "no"
end

-- Off after two failed self-checks and no passed one: the read does not count down, so a hold could last forever.
function Chain.Record(verdict)
	if verdict == "yes" then
		Chain.check.pass = Chain.check.pass + 1
	elseif verdict == "no" then
		Chain.check.fail = Chain.check.fail + 1
	end
	if Chain.enabled and Chain.check.fail >= 2 and Chain.check.pass == 0 then
		Chain.enabled = false
		return true
	end
	return false
end

-- The unlisted modifier names for the unknown line: disable-looking names first (in their order), then the rest,
-- cut at cap. Returns the joined names and the total count.
function Chain.UnknownNames(names, cap)
	local first, rest = {}, {}
	for _, name in ipairs(names or {}) do
		local looks = false
		for _, word in ipairs(Chain.DISABLE_WORDS) do
			if string.find(name, word, 1, true) then
				looks = true
				break
			end
		end
		local into = looks and first or rest
		into[#into + 1] = name
	end
	for _, name in ipairs(rest) do
		first[#first + 1] = name
	end
	return table.concat(first, ",", 1, math.min(#first, cap or Chain.UNKNOWN_CAP)), #first
end

-- Game side ----------------------------------------------------------------------------------------------------

local function short(name)
	return (string.gsub(tostring(name), "^npc_dota_hero_", ""))
end

local function call(unit, method, ...)
	local fn = unit and unit[method]
	if fn == nil then
		return nil
	end
	local ok, value = pcall(fn, unit, ...)
	if ok then
		return value
	end
	return nil
end

-- The stun or hex time left on hero (the longest listed modifier), its modifier name, and the unlisted modifier
-- names when the engine says stunned / hexed but none is listed. nil when the hero is neither.
function Chain.ReadLeft(hero)
	if not call(hero, "IsStunned") and not call(hero, "IsHexed") then
		return nil
	end
	local count = call(hero, "NumModifiers")
	if type(count) ~= "number" then
		return nil
	end
	local best, bestName, others = nil, nil, nil
	for i = 0, count - 1 do
		local name = call(hero, "GetModifierName", i)
		if name ~= nil and Chain.MODIFIERS[name] then
			local left = Chain.SaneLeft(call(hero, "GetModifierRemainingDuration", i))
			if left ~= nil and (best == nil or left > best) then
				best, bestName = left, name
			end
		elseif name ~= nil and name ~= "" then
			others = others or {}
			others[#others + 1] = name
		end
	end
	return best, bestName, best == nil and others or nil
end

-- The root time left on hero (the longest ROOT_MODIFIERS modifier) and its name; nil when he is not rooted.
function Chain.ReadRootLeft(hero)
	if not call(hero, "IsRooted") then
		return nil
	end
	local count = call(hero, "NumModifiers")
	if type(count) ~= "number" then
		return nil
	end
	local best, bestName = nil, nil
	for i = 0, count - 1 do
		local name = call(hero, "GetModifierName", i)
		if name ~= nil and Chain.ROOT_MODIFIERS[name] then
			local left = Chain.SaneLeft(call(hero, "GetModifierRemainingDuration", i))
			if left ~= nil and (best == nil or left > best) then
				best, bestName = left, name
			end
		end
	end
	return best, bestName
end

local function special(ability, spec)
	if spec == nil then
		return 0
	end
	local value = call(ability, "GetSpecialValueFloat", spec[1])
	if type(value) ~= "number" or value <= 0 then
		return spec[2]
	end
	return value
end

local function TeamClaims(team)
	Chain.claims[team] = Chain.claims[team] or {}
	return Chain.claims[team]
end

local function SetStamp(bot, stamp)
	if Chain.stamps[bot] == nil then
		Chain.live = Chain.live + 1
	end
	Chain.stamps[bot] = stamp
end

local function ClearStamp(bot)
	if Chain.stamps[bot] ~= nil then
		Chain.stamps[bot] = nil
		Chain.live = math.max(0, Chain.live - 1)
	end
end

local lineAt = {}
local function Throttled(key, now, gap)
	if now < (lineAt[key] or -math.huge) then
		return false
	end
	lineAt[key] = now + (gap or Chain.LOG_GAP)
	return true
end

local function Fmt(value)
	return type(value) == "number" and string.format("%.2f", value) or "?"
end

-- Countdown self-check on a hold's modifier reads: the first read, then one 0.3s+ later. Returns true when the
-- check switched the rule off.
local function CheckCountdown(stamp, left, now, botName)
	if left == nil or stamp.checked ~= nil then
		return false
	end
	if stamp.firstLeft == nil then
		stamp.firstLeft, stamp.firstAt = left, now
		return false
	end
	local verdict = Chain.Countdown(stamp.firstLeft, stamp.firstAt, left, now)
	if verdict == nil then
		return false
	end
	stamp.checked = verdict
	if Chain.Record(verdict) then
		print(
			string.format(
				"[SHy-CHAIN] t=%.0f %s off reason=no-countdown pass=%d fail=%d",
				now,
				short(botName),
				Chain.check.pass,
				Chain.check.fail
			)
		)
		return true
	end
	return false
end

-- The enemy hero a cast is aimed at: the unit of an entity order, or the bot's target at a point order's spot.
local function AimedHero(bot, target, kind)
	local hero = target
	if kind == "location" then
		hero = call(bot, "GetTarget")
		if hero == nil then
			return nil
		end
		local okD, dist = pcall(GetUnitToLocationDistance, hero, target)
		if not okD or type(dist) ~= "number" or dist > Chain.POINT_MATCH then
			return nil
		end
	end
	if hero == nil or call(hero, "IsNull") or not call(hero, "IsHero") or call(hero, "IsIllusion") then
		return nil
	end
	if call(hero, "GetTeam") == call(bot, "GetTeam") or not call(hero, "IsAlive") then
		return nil
	end
	return hero
end

-- Our heroes that vote for the focus hero (tests replace it).
local function DefaultAllyHeroes()
	local ok, list = pcall(GetUnitList, UNIT_LIST_ALLIED_HEROES)
	return ok and list or {}
end
Chain.AllyHeroes = DefaultAllyHeroes

local function EnemyHeroOf(bot, unit)
	if unit == nil or call(unit, "IsNull") or not call(unit, "IsHero") or call(unit, "IsIllusion") then
		return false
	end
	return call(unit, "GetTeam") ~= call(bot, "GetTeam")
		and call(unit, "IsAlive") == true
		and call(unit, "CanBeSeen") ~= false
end

-- The enemy hero our team focuses (FocusRules.Pick over votes), and the heroes voting for him; nil: no focus. A
-- teammate's disable on its way counts, the bot's own does not (its own earlier pick is not the team's focus). One
-- answer per bot and game time (the cast guard may ask several times in one frame).
local focusCache = {}
function Chain.FocusHero(bot, now)
	local team = call(bot, "GetTeam")
	local botName = call(bot, "GetUnitName")
	local cached = focusCache[bot]
	if cached ~= nil and cached.at == now then
		return cached.hero, cached.voters
	end
	local byName, entries = {}, {}
	local function vote(unit, votes, voter)
		local name = call(unit, "GetUnitName")
		if name == nil then
			return
		end
		local entry = byName[name]
		if entry == nil then
			entry = { name = name, votes = 0, hp = call(unit, "GetHealth"), unit = unit, voters = {} }
			byName[name] = entry
			entries[#entries + 1] = entry
		end
		entry.votes = entry.votes + votes
		if voter ~= nil then
			entry.voters[#entry.voters + 1] = voter
		end
	end
	for _, claim in pairs(TeamClaims(team)) do
		if
			claim.unit ~= nil
			and claim.caster ~= botName
			and now <= claim.landsAt + Chain.CLAIM_GRACE
			and now <= claim.madeAt + Chain.CLAIM_MAX
			and EnemyHeroOf(bot, claim.unit)
		then
			vote(claim.unit, FocusRules.CLAIM_VOTES)
		end
	end
	for _, ally in pairs(Chain.AllyHeroes(bot) or {}) do
		if ally ~= nil and call(ally, "IsAlive") and not call(ally, "IsIllusion") and call(ally, "GetTeam") == team then
			local okD, dist = pcall(GetUnitToUnitDistance, bot, ally)
			if okD and type(dist) == "number" and dist <= Chain.FOCUS_RADIUS then
				local aim = call(ally, "GetAttackTarget")
				if not EnemyHeroOf(bot, aim) and call(ally, "GetActiveMode") == BOT_MODE_ATTACK then
					aim = call(ally, "GetTarget")
				end
				if EnemyHeroOf(bot, aim) then
					vote(aim, 1, ally)
				end
			end
		end
	end
	local name = FocusRules.Pick(entries)
	local entry = name and byName[name] or nil
	focusCache[bot] = { at = now, hero = entry and entry.unit or nil, voters = entry and entry.voters or nil }
	return focusCache[bot].hero, focusCache[bot].voters
end

-- Whether hero is hitting an ally hero below FocusRules.SAVE_HP.
local function HittingLowAlly(bot, hero)
	local victim = call(hero, "GetAttackTarget")
	if victim == nil or not call(victim, "IsHero") or call(victim, "GetTeam") ~= call(bot, "GetTeam") then
		return false
	end
	local hp = (call(victim, "GetHealth") or 0) / math.max(1, call(victim, "GetMaxHealth") or 1)
	return hp < FocusRules.SAVE_HP
end

local function short2(unit)
	return short(call(unit, "GetUnitName") or "?")
end

-- Focus follow (header): the focus hero when the order should go to him (with the new target: the unit, or his spot
-- for a point order), else nil. Logs focus-follow / focus-split.
local function FocusRedirect(bot, ability, spellName, hero, kind, now)
	local focus, voters = Chain.FocusHero(bot, now)
	if focus == nil or focus == hero then
		return nil
	end
	local botName = call(bot, "GetUnitName") or "?"
	local okD, focusDist = pcall(GetUnitToUnitDistance, bot, focus)
	local lockLeft = Chain.ReadLeft(focus)
	local claimLeft = Chain.ClaimLeft(TeamClaims(call(bot, "GetTeam"))[call(focus, "GetUnitName") or "?"], now, botName)
	if claimLeft ~= nil and (lockLeft == nil or claimLeft > lockLeft) then
		lockLeft = claimLeft
	end
	local killTime = nil
	if lockLeft ~= nil then
		local burst = 0
		for _, voter in ipairs(voters or {}) do
			local ok, damage = pcall(voter.GetEstimatedDamageToTarget, voter, true, focus, 3.0, DAMAGE_TYPE_ALL)
			if ok and type(damage) == "number" then
				burst = burst + damage
			end
		end
		killTime = FocusRules.KillTime(call(focus, "GetHealth"), burst, 3)
	end
	local decision, why = FocusRules.Split({
		aimedChannel = call(hero, "IsChanneling") == true,
		aimedSave = HittingLowAlly(bot, hero),
		aimedCasting = call(hero, "IsCastingAbility") == true,
		focusImmune = call(focus, "IsMagicImmune") == true,
		focusDist = okD and focusDist or nil,
		castRange = call(ability, "GetCastRange"),
		lockLeft = lockLeft,
		killTime = killTime,
		point = kind == "location",
		focusHeld = call(focus, "IsRooted") == true
			or call(focus, "IsStunned") == true
			or call(focus, "IsHexed") == true,
	})
	if decision == "follow" then
		if Throttled(botName .. "|focus|" .. spellName, now) then
			print(
				string.format(
					"[SHy-CHAIN] t=%.0f %s focus-follow hero=%s from=%s spell=%s attackers=%d why=%s",
					now,
					short(botName),
					short2(focus),
					short2(hero),
					spellName,
					#(voters or {}),
					why
				)
			)
		end
		if kind == "location" then
			return focus, call(focus, "GetLocation")
		end
		return focus, focus
	end
	if Throttled(botName .. "|split|" .. spellName .. "|" .. why, now) then
		print(
			string.format(
				"[SHy-CHAIN] t=%.0f %s focus-split hero=%s focus=%s spell=%s why=%s lock=%s kill=%s",
				now,
				short(botName),
				short2(hero),
				short2(focus),
				spellName,
				why,
				Fmt(lockLeft),
				Fmt(killTime)
			)
		)
	end
	return nil
end

-- From the cast guard (global_overrides.lua GuardCast, entity and location orders): returns hold (true = refuse this
-- order) and redirect (a new target for the order: the focus hero, or his spot for a point order; nil: unchanged).
function Chain.OnCast(bot, ability, target, kind)
	if not Chain.enabled or ability == nil or target == nil then
		return false
	end
	local spellName = call(ability, "GetName")
	local spec = spellName and (Chain.DISABLES[spellName] or Chain.FOCUS_ONLY[spellName])
	if spec == nil or (kind == "entity" and not spec.unit) or (kind == "location" and not spec.point) then
		return false
	end
	local hero = AimedHero(bot, target, kind)
	if hero == nil then
		return false
	end
	local now = DotaTime()
	local okFocus, focusHero, newTarget = pcall(FocusRedirect, bot, ability, spellName, hero, kind, now)
	local redirect = nil
	if okFocus and focusHero ~= nil and newTarget ~= nil then
		hero, target, redirect = focusHero, newTarget, newTarget
	elseif not okFocus and Throttled("focus-error", now, 600) then
		print(string.format("[SHy-CHAIN] t=%.0f - error where=focus err=%s", now, tostring(focusHero)))
	end
	if Chain.FOCUS_ONLY[spellName] then
		return false, redirect
	end
	local heroName = call(hero, "GetUnitName") or "?"
	local botName = call(bot, "GetUnitName") or "?"
	local claims = TeamClaims(call(bot, "GetTeam"))
	local maxHp = call(bot, "GetMaxHealth") or 1
	local blocked = call(hero, "IsChanneling")
		or call(bot, "GetActiveMode") == BOT_MODE_RETREAT
		or (call(bot, "GetHealth") or 0) < Chain.LOW_HP * math.max(1, maxHp)
	-- The running disable: the engine's modifier, or a teammate's disable that is on its way.
	local left, modName, unlisted = Chain.ReadLeft(hero)
	local modLeft = left
	local src = left and "modifier" or nil
	local claimLeft = Chain.ClaimLeft(claims[heroName], now, botName)
	if claimLeft ~= nil and (left == nil or claimLeft > left) then
		left, src = claimLeft, "claim"
	end
	if unlisted ~= nil and left == nil and Throttled(botName .. "|unknown", now, 30) then
		local mods, count = Chain.UnknownNames(unlisted)
		print(
			string.format(
				"[SHy-CHAIN] t=%.0f %s unknown hero=%s spell=%s n=%d mods=%s",
				now,
				short(botName),
				short(heroName),
				spellName,
				count,
				mods
			)
		)
	end
	-- Root follow: only a stun or hex (not a root) on a hero with no stun running or reserved.
	local rootLeft, rootMod = nil, nil
	if left == nil and not spec.holdOnly then
		rootLeft, rootMod = Chain.ReadRootLeft(hero)
	end
	local distance = nil
	if kind == "location" then
		local okD, d = pcall(GetUnitToLocationDistance, bot, target)
		distance = okD and d or nil
	else
		local okD, d = pcall(GetUnitToUnitDistance, bot, hero)
		distance = okD and d or nil
	end
	-- GetCastRange is a heavy wrapper (items, talents): only when a hold is possible.
	local castRange = (left ~= nil or rootLeft ~= nil) and call(ability, "GetCastRange") or nil
	local need = Chain.Need(
		call(ability, "GetCastPoint") or 0,
		special(ability, spec.delay),
		distance,
		spec.speed and special(ability, spec.speed) or nil,
		castRange,
		call(bot, "GetCurrentMovementSpeed")
	)
	local stamp = Chain.stamps[bot]
	if stamp ~= nil and (stamp.hero ~= heroName or stamp.spell ~= spellName or now > stamp.untilAt) then
		ClearStamp(bot)
		stamp = nil
	end
	if stamp ~= nil and src == "modifier" and CheckCountdown(stamp, modLeft, now, botName) then
		ClearStamp(bot)
		return false
	end
	local heldFor = (stamp ~= nil and stamp.passedAt == nil) and (now - stamp.startedAt) or 0
	-- The cocoon read on the hero (also when a teammate's claim outlasts it): no attack, no far limit.
	local noAttack = modName ~= nil and Chain.NO_ATTACK[modName] == true
	local far, farLimit, attackRange = false, nil, nil
	if (left ~= nil or rootLeft ~= nil) and distance ~= nil then
		attackRange = call(bot, "GetAttackRange")
		farLimit = Chain.FarLimit(attackRange, noAttack)
		far = farLimit ~= nil and distance > farLimit
	end
	if rootLeft ~= nil then
		local channel = call(hero, "IsChanneling") == true
		local heroHp = (call(hero, "GetHealth") or 0) / math.max(1, call(hero, "GetMaxHealth") or 1)
		local decision, why =
			Chain.RootFollow(rootLeft, need, heldFor, { channel = channel, hp = heroHp, blocked = blocked, far = far })
		if Throttled(botName .. "|root|" .. decision .. "|" .. heroName, now) then
			print(
				string.format(
					"[SHy-CHAIN] t=%.0f %s root-follow hero=%s spell=%s rootLeft=%s need=%s channel=%s hp=%.2f held=%s why=%s mod=%s",
					now,
					short(botName),
					short(heroName),
					spellName,
					Fmt(rootLeft),
					Fmt(need),
					channel and "yes" or "no",
					heroHp,
					Fmt(heldFor),
					why,
					tostring(rootMod)
				)
			)
		end
		if decision == "hold" then
			-- The usual hold below: attack him meanwhile; the stamp keeps the hold's time.
			left, src, modName = rootLeft, "root", rootMod
		end
	end
	if Chain.Decide(left, need, heldFor, blocked or far) == "hold" then
		if stamp == nil or stamp.passedAt ~= nil then
			-- A new hold (a stamp that already let its disable through ends here).
			ClearStamp(bot)
			stamp = { hero = heroName, spell = spellName, startedAt = now }
			SetStamp(bot, stamp)
			if src == "modifier" then
				stamp.firstLeft, stamp.firstAt = modLeft, now
			end
		end
		stamp.need = need
		stamp.untilAt = now + math.min(Chain.HOLD_CAP - heldFor, left - need) + 1
		if Throttled(botName .. "|hold|" .. spellName, now) then
			print(
				string.format(
					"[SHy-CHAIN] t=%.0f %s hold hero=%s spell=%s left=%s need=%s gap=%s dist=%.0f far=%s atk=%s src=%s mod=%s",
					now,
					short(botName),
					short(heroName),
					spellName,
					Fmt(left),
					Fmt(need),
					Fmt(left - need),
					distance or -1,
					farLimit and string.format("%.0f", farLimit) or "-",
					attackRange and string.format("%.0f", attackRange) or "-",
					src,
					tostring(modName or "-")
				)
			)
		end
		-- The hero file may have cleared the queue (Fu.SetQueuePtToINT) and queued Soul Ring / a Treads switch:
		-- one plain attack order on the disabled hero replaces them, so the bot hits him instead of standing.
		-- A hero who takes no physical damage (Cold Embrace): no attack; walk toward him only from out of cast range.
		if noAttack then
			if castRange ~= nil and castRange > 0 and distance ~= nil and distance > castRange then
				pcall(bot.Action_MoveToUnit, bot, hero)
			end
		else
			pcall(bot.Action_AttackUnit, bot, hero, false)
		end
		return true
	end
	-- The order goes through. A cast into a running disable is a chain: log it. why=held after a hold of this bot,
	-- chain without one; blocked / far / cap: a cast the rule let through without waiting.
	if left ~= nil and Throttled(botName .. "|cast|" .. spellName .. "|" .. heroName, now) then
		local why = "chain"
		if blocked then
			why = "blocked"
		elseif far then
			why = "far"
		elseif heldFor >= Chain.HOLD_CAP then
			why = "cap"
		elseif heldFor > 0 then
			why = "held"
		end
		print(
			string.format(
				"[SHy-CHAIN] t=%.0f %s cast hero=%s spell=%s left=%s need=%s gap=%s dist=%.0f far=%s atk=%s held=%s real=%s src=%s why=%s mod=%s",
				now,
				short(botName),
				short(heroName),
				spellName,
				Fmt(left),
				Fmt(need),
				Fmt(left - need),
				distance or -1,
				farLimit and string.format("%.0f", farLimit) or "-",
				attackRange and string.format("%.0f", attackRange) or "-",
				Fmt(heldFor),
				stamp and stamp.checked or "?",
				tostring(src),
				why,
				tostring(modName or "-")
			)
		)
	end
	-- A stamp that let its disable through stays until the disable has landed, so Fu.IsDisabled keeps calling the
	-- hero free for this bot and the re-issued order (every think until the cast starts) is not replaced.
	if stamp ~= nil and stamp.passedAt == nil then
		stamp.passedAt = now
		stamp.untilAt = now + need + 0.5
	end
	-- Reserve the hero until this disable lands (the caster's own order re-issued every think keeps its first one).
	-- Unit-target orders, a point order into a running stun, or a fast line stun (claimFree): a delayed skillshot on a
	-- free hero can miss, and its reservation (up to 2.3s for Torrent) would hold a teammate's sure Hex for nothing.
	-- A root (holdOnly) reserves nothing (Chain.Reserves).
	local claim = claims[heroName]
	local reserves = Chain.Reserves(spec, kind, modLeft ~= nil)
	if reserves and (claim == nil or claim.caster ~= botName or now > claim.landsAt + Chain.CLAIM_GRACE) then
		local landsAt = now + need - Chain.MARGIN
		claims[heroName] = {
			unit = hero,
			caster = botName,
			madeAt = now,
			landsAt = landsAt,
			endsAt = landsAt + special(ability, spec.duration),
		}
	end
	return false, redirect
end

-- From Fu.IsDisabled (enemy heroes) while Chain.live > 0: true = call hero free for this bot, because the bot
-- holds a disable on him and his time left is down to what the disable needs to land.
function Chain.ReleaseEarly(bot, hero)
	local stamp = bot and Chain.stamps[bot]
	if stamp == nil then
		return false
	end
	local now = DotaTime()
	if now > stamp.untilAt or not Chain.enabled then
		ClearStamp(bot)
		return false
	end
	if call(hero, "GetUnitName") ~= stamp.hero then
		return false
	end
	-- One read per frame: Fu.IsDisabled is asked many times per think.
	local frame = GameTime()
	if stamp.readFrame ~= frame then
		stamp.readFrame = frame
		stamp.readLeft = Chain.ReadLeft(hero)
		if stamp.passedAt == nil and CheckCountdown(stamp, stamp.readLeft, now, call(bot, "GetUnitName")) then
			ClearStamp(bot)
			return false
		end
	end
	return stamp.readLeft ~= nil and stamp.readLeft <= stamp.need + Chain.MIN_HOLD
end

-- Tests: a clean state.
function Chain.Reset()
	Chain.enabled = true
	Chain.live = 0
	Chain.claims = {}
	Chain.stamps = {}
	Chain.check = { pass = 0, fail = 0 }
	Chain.AllyHeroes = DefaultAllyHeroes
	focusCache = {}
	lineAt = {}
end

return Chain
