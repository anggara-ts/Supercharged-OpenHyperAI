-- Wraith King's Wraith form (#482). Datafeed hero_id=42, skeleton_king_vampiric_spirit (innate): "When slain Wraith
-- King turns into a free pathing Wraith with Bonus Attack and Movement Speed for a short duration, delaying his death.
-- Wraith King cannot reincarnate after being a Wraith." Duration 4.25 s, +0.25 every 6 levels
-- (npc_dota_hero_skeleton_king.txt, client 7029). He dies when it ends whatever we do, so damage on him is wasted;
-- a disable still stops his hits (maintainer, game 187: "can we make bots ignore hitting WK's wraith ... the damage
-- would be wasted and better focusing other heroes. but bots can still disable wraith to prevent it hitting").
--
-- The modifier: modifier_skeleton_king_reincarnation_scepter_active ("Death Delay" in abilities_english.txt, client
-- 7029: "Became a wraith to delay death, but will die shortly."). Confirmed in game 188 (t=2782): the probe line
-- `wraith-probe mods=modifier_skeleton_king_reincarnation_scepter_active wraith=true hp=1` on an enemy Wraith King at
-- 1 HP, so the probe is gone.
--
-- Where the check runs (a damage target is never picked on a Wraith; disables still go out):
-- - global_overrides.lua: the unit-target cast guard, and Action_AttackUnit / ActionQueue_AttackUnit (an attack order
--   on him goes to another enemy hero in reach, or is dropped): `wraith-skip kind=nuke|attack`.
-- - Fu.ConsiderTarget (targeting.lua) retargets off him; the team roam hero hunt (mode_team_roam_generic.lua) does not
--   pick him and ends a running hunt on him: `wraith-skip kind=hunt`; our attack mode override
--   (override_generic/mode_attack_generic.lua) scores him 0: `wraith-skip kind=attack`.
-- - Not reachable from a script: Valve's own attack mode (most heroes) chooses its target and gives its attack orders
--   in the engine, so neither the order hook nor a script picker sees them (game 188: no wraith-skip kind=attack while
--   Lion's attack mode stayed on the Wraith at t=2784).
--
-- Pure rules (no API calls at load): tests/test_wraith_rules.lua. The game side is in global_overrides.lua (the cast
-- guard and the attack order) and Fu.IsWraithForm / Fu.IsDamageWasted (general_utils/hero_state.lua).
local WraithRules = {}

WraithRules.MODIFIERS = { "modifier_skeleton_king_reincarnation_scepter_active" }

-- An attack on a Wraith goes to another enemy hero within the bot's attack range + this, when there is one.
WraithRules.REDIRECT_PAD = 300
-- [SHy-FIGHT] wraith-skip at most once per this many seconds per bot and kind.
WraithRules.LOG_GAP = 3

-- Disables that still go out on a Wraith: the disable list of the enemy spell tracker (ConcoctionRules.DISABLE_NAMES)
-- and the stuns and hexes of the chain rule (Chain.DISABLES), plus the roots and disarms below, without the nukes in
-- those lists whose disable is only a mini-stun or a slow (EXCLUDE).
WraithRules.EXTRA = {
	crystal_maiden_frostbite = true,
	naga_siren_ensnare = true,
	item_rod_of_atos = true,
	item_heavens_halberd = true,
	item_ethereal_blade = true,
	item_nullifier = true,
	bex_eldritch_grasp = true,
}
WraithRules.EXCLUDE = {
	sniper_assassinate = true,
	zuus_lightning_bolt = true,
	silencer_glaives_of_wisdom = true,
	spectre_haunt = true,
	visage_summon_familiars = true,
	venomancer_latent_poison = true,
	arc_warden_spark_wraith = true,
	antimage_mana_void = true,
	techies_suicide = true,
	techies_sticky_bomb = true,
	huskar_life_break = true,
}

local allowSet = nil

-- The names of the disables allowed on a Wraith. sources: optional { set, set, ... } for tests; by default the two
-- lists above, loaded on first use.
function WraithRules.AllowSet(sources)
	if sources == nil and allowSet ~= nil then
		return allowSet
	end
	local set = {}
	local lists = sources
	if lists == nil then
		lists = {}
		local okC, concoction = pcall(require, GetScriptDirectory() .. "/lib/systems/concoction_rules")
		if okC and type(concoction) == "table" and type(concoction.DISABLE_NAMES) == "table" then
			lists[#lists + 1] = concoction.DISABLE_NAMES
		end
		local okH, chain = pcall(require, GetScriptDirectory() .. "/lib/systems/chain_rules")
		if okH and type(chain) == "table" and type(chain.DISABLES) == "table" then
			lists[#lists + 1] = chain.DISABLES
		end
	end
	for _, list in ipairs(lists) do
		for name in pairs(list) do
			set[name] = true
		end
	end
	for name in pairs(WraithRules.EXTRA) do
		set[name] = true
	end
	for name in pairs(WraithRules.EXCLUDE) do
		set[name] = nil
	end
	if sources == nil then
		allowSet = set
	end
	return set
end

-- May this spell or item be cast on a Wraith? Only the disables.
function WraithRules.CastAllowed(spellName, set)
	if spellName == nil then
		return true
	end
	return (set or WraithRules.AllowSet())[spellName] == true
end

-- Does this unit carry the Wraith modifier? hasModifier(name) answers for one modifier name.
function WraithRules.IsWraith(hasModifier)
	for _, name in ipairs(WraithRules.MODIFIERS) do
		if hasModifier(name) then
			return true
		end
	end
	return false
end

-- Where an attack on a Wraith goes instead. candidates: { { dist=, wraith=bool, illusion=bool }, ... } (the enemy
-- heroes near the bot); reach: the bot's attack range. Returns the index of the closest real hero that is not a Wraith
-- within reach + REDIRECT_PAD, or nil (no attack: the bot's mode decides its next order).
function WraithRules.PickRedirect(candidates, reach)
	local best, bestDist = nil, math.huge
	local limit = (reach or 0) + WraithRules.REDIRECT_PAD
	for i, c in ipairs(candidates or {}) do
		if not c.wraith and not c.illusion and c.dist ~= nil and c.dist <= limit and c.dist < bestDist then
			best, bestDist = i, c.dist
		end
	end
	return best
end

-- Log throttle for `[SHy-FIGHT] wraith-skip`: true when a line for this key is due at `now` (and books the next one).
function WraithRules.LogDue(logAt, key, now)
	if now < (logAt[key] or -math.huge) then
		return false
	end
	logAt[key] = now + WraithRules.LOG_GAP
	return true
end

local skipLogAt = {}

-- `[SHy-FIGHT] t= <hero> wraith-skip target=skeleton_king why=wraith kind=<hunt|attack|nuke> <extra>`, at most once per
-- LOG_GAP per hero and kind. Called at run time only (DotaTime, print).
function WraithRules.LogSkip(heroName, kind, extra)
	local hero = (string.gsub(tostring(heroName), "npc_dota_hero_", ""))
	local now = DotaTime()
	if not WraithRules.LogDue(skipLogAt, hero .. "|" .. tostring(kind), now) then
		return
	end
	pcall(
		print,
		string.format(
			"[SHy-FIGHT] t=%.0f %s wraith-skip target=skeleton_king why=wraith kind=%s %s",
			now,
			hero,
			tostring(kind),
			tostring(extra or "")
		)
	)
end

return WraithRules
