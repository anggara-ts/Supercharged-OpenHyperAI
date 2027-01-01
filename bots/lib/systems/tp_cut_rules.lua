-- Pure rules for a TP the enemy heroes would kill the bot in (#676, from Keeper of the Light's rule in #378). Plain
-- numbers and names in, so tests/test_tp_cut_rules.lua checks them without the bot API. The API side (the HP samples,
-- the TP time left, which items and spells are ready, the casts) is bots/lib/systems/tp_cut.lua.
--
-- Maintainer, 2026-12-30 (game 335): "if possible, test for all enemy bots", so every bot runs it. Maintainer,
-- 2026-12-31 (#676; smoke game of 95ba2b1, t=907: Earthshaker cut a TP at diesEarly=0.2 with nothing to escape with,
-- walked 316 and died 2s later): walking out of a TP is worse than keeping it. So, for a TP he dies in before it lands:
--   1. an invisibility that ignores the channel is cast during the TP, no cut ("save");
--   2. otherwise the TP is cut only for an escape that is usable now, cast at once ("cut");
--   3. otherwise the TP goes on (tp-cut-skip why=no-escape).
local TpCutRules = {}

-- HP drops in the last second before a fast loss counts as a death (one nuke at high HP reads as a fast loss for a
-- second). The value of Keeper's channel danger rule (IlluminateRules.DANGER_DROPS, #378 game 122).
TpCutRules.DROPS = 2
-- The tp-cut-after line comes this long after the cut, and only when the bot's think ran again within AFTER_MAX.
TpCutRules.AFTER_SECS = 1.5
TpCutRules.AFTER_MAX = 5
-- The tp-save-after line: did the TP go on after the invisibility cast (channel=yes)? Glimmer Cape fades in 0.5s
-- (items.txt item_glimmer_cape initial_fade_delay 0.5).
TpCutRules.SAVE_AFTER_SECS = 0.5
-- At most one tp-cut-skip line per bot in this many seconds.
TpCutRules.SKIP_LOG_SECS = 3

-- Step 1: invisibility whose AbilityBehavior has DOTA_ABILITY_BEHAVIOR_IGNORE_CHANNEL (game files 2026-12-11,
-- scripts/npc/items.txt and heroes/*.txt), so a cast does not end the TP. cast "self": unit target on the bot (Glimmer
-- Cape and Shadow Amulet, cast range 600); "none": no target. Invoker's Ghost Walk only while it is in a slot (his
-- orbs and Invoke ignore the channel too, but the hero file has no helper another file can call to invoke it).
TpCutRules.INVIS = {
	{ name = "item_glimmer_cape", item = true, cast = "self" },
	{ name = "item_shadow_amulet", item = true, cast = "self" },
	{ name = "item_silver_edge", item = true, cast = "none" },
	{ name = "item_invis_sword", item = true, cast = "none" },
	{ name = "bounty_hunter_wind_walk", cast = "none" },
	{ name = "weaver_shukuchi", cast = "none" },
	{ name = "clinkz_wind_walk", cast = "none" },
	{ name = "invoker_ghost_walk", cast = "none" },
	{ name = "nyx_assassin_vendetta", cast = "none" },
}

-- Step 2: escape items that need the TP stopped (no IGNORE_CHANNEL in items.txt), in the order they are tried. The
-- hero's own saves (bots/lib/data/last_will_spells.lua, kind "save") come after the blinks and pushes. cast "escape":
-- a point away from the enemies toward our fountain at the cast range; "self": unit target on the bot; "none": no
-- target. move: ROOT_DISABLES in its AbilityBehavior (the blinks), so not while rooted. facing: Force Staff and
-- Hurricane Pike push the bot 600 the way it faces (items.txt push_length), so only when it faces the escape side.
-- vs: Ghost Scepter stops physical damage only, Black King Bar magic only.
TpCutRules.ESCAPE_ITEMS = {
	{ name = "item_overwhelming_blink", cast = "escape", move = true },
	{ name = "item_swift_blink", cast = "escape", move = true },
	{ name = "item_arcane_blink", cast = "escape", move = true },
	{ name = "item_blink", cast = "escape", move = true },
	{ name = "item_hurricane_pike", cast = "self", facing = true },
	{ name = "item_force_staff", cast = "self", facing = true },
	{ name = "item_wind_waker", cast = "self" },
	{ name = "item_cyclone", cast = "self" },
	{ name = "item_ghost", cast = "none", vs = "physical" },
	{ name = "item_black_king_bar", cast = "none", vs = "magic" },
	{ name = "item_manta", cast = "none" },
}
for _, entry in ipairs(TpCutRules.ESCAPE_ITEMS) do
	entry.item = true
end

-- Does he die before the TP lands? The test of LastWillRules.TpBreak: an enemy hero hit him in the last second, DROPS
-- HP drops, and he dies (LastWillRules.SecondsToDie) before the TP lands. No margin and no low-HP rule: a TP home at
-- low HP that lands in time takes him out of the fight (#378 game 240, t=2775-2783: Keeper TP'd for Roshan from the
-- Radiant base, three heroes took him from 0.95 to 0.56 during it, he died at t=2783). s: heroHit, ttd (nil: not
-- losing HP; the caller raises it to a Shallow Grave's time left), drops, tpLeft (the modifier_teleporting read; 0 or
-- less: unknown).
function TpCutRules.DiesFirst(s)
	if not s.heroHit or s.ttd == nil or s.tpLeft == nil or s.tpLeft <= 0 then
		return false
	end
	return (s.drops or 0) >= TpCutRules.DROPS and s.ttd < s.tpLeft
end

-- Can this escape (an ESCAPE_ITEMS entry, or a last-will save spell with item = false) be used now? ctx: physical
-- (an enemy hero right-clicks him, or none is seen while one hits him: the last will's read), rooted, muted (no
-- items), silenced (no spells), facingOk (he faces the escape side).
function TpCutRules.EscapeOk(entry, ctx)
	if entry.vs == "physical" and not ctx.physical or entry.vs == "magic" and ctx.physical then
		return false
	end
	if entry.move and ctx.rooted then
		return false
	end
	if entry.facing and not ctx.facingOk then
		return false
	end
	if entry.item then
		return not ctx.muted
	end
	return not ctx.silenced
end

-- What to do now, once DiesFirst holds. s: otherCancel (the retreat-TP or fight-TP cancel already stopped this TP and
-- waits for its result), invisible (he is invisible now), detected (true sight, Dust or a reveal on him), invis (the
-- name of a ready INVIS entry, or nil), moveCosts (moving costs HP: hold_still.lua's bot._holdStill, Rupture or a
-- Minefield Sign), escape (the name of a usable escape, or nil). Returns "save" (cast the invisibility, keep the TP)
-- or "cut" (stop the TP and cast the escape), or nil and the skip why:
--   other-cancel: another cancel is on it; invisible: already hidden and not seen (a save is working);
--   move-costs: under Rupture a walk or a blink costs HP and the TP is the stand (game 243, t=2410 and t=3817:
--   Keeper's cuts out of Bloodseeker's Rupture; at t=2410 the TP landed with him at 0.06 HP);
--   no-escape: nothing usable, the TP goes on (maintainer 2026-12-31).
-- The invisibility comes before move-costs: it does not move him.
function TpCutRules.Decide(s)
	if s.otherCancel then
		return nil, "other-cancel"
	end
	if not s.detected then
		if s.invisible then
			return nil, "invisible"
		end
		if s.invis ~= nil then
			return "save"
		end
	end
	if s.moveCosts then
		return nil, "move-costs"
	end
	if s.escape ~= nil then
		return "cut"
	end
	return nil, "no-escape"
end

return TpCutRules
