-- Pure rules for Io's Relocate save (#47): plain numbers in, so tests/test_relocate_rules.lua can check them without
-- the bot API. 7.42 game file (pak01_dir.vpk scripts/npc/heroes/npc_dota_hero_wisp.txt, wisp_relocate): POINT,
-- cast point 0, cast_delay 3.5 / 3.25 / 3.0 (special_bonus_unique_wisp_relocate_delay -2.0), return_time 12,
-- cooldown 90/80/70, mana 175. wisp_tether radius 1000 (the tether breaks past it). Tooltip notes (abil_en.txt):
-- "If Io is disabled during the cast delay, Relocate is cancelled"; "If an allied hero is Tethered, that hero will
-- teleport along with you. You can break the tether at any time to prevent that hero from teleporting with you."
-- Io has no ability to cancel or redirect the return (only modifier_wisp_relocate_return, "About to return to
-- previous location"), so Io always goes back.
local RelocateRules = {}

RelocateRules.CAST_DELAY = { 3.5, 3.25, 3.0 }
RelocateRules.TALENT_DELAY = 2.0
RelocateRules.RETURN_TIME = 12
RelocateRules.TETHER_RADIUS = 1000
-- The ally must still be tethered when the teleport happens: cast only with this much room under the 1000 radius.
RelocateRules.TETHER_SAFE = 850
-- Save when the HP left runs out within the cast delay plus this margin (maintainer's card: "~0.5s").
RelocateRules.MARGIN = 0.5
-- Too late when the HP left runs out before this share of the cast delay: the ally would die before the teleport
-- happens (game 231: Techies died 2s into the 3.5s delay at t=1306; Primal Beast saved at 15% HP at t=2263 and both
-- died), so Io keeps Relocate.
RelocateRules.TOO_LATE_SHARE = 0.8
-- The damage-rate path only below this HP: one 20% nuke inside the window reads as ~16%/s and would spend a 70-90s
-- ultimate on a healthy hero.
RelocateRules.DPS_MAX_HP = 0.7
-- A burst read early (game 216: 8 damage-rate saves, Techies saved 0 of 4). Techies lost ~0.3 of his HP a second
-- under 3-4 heroes, from full to dead in about the cast delay, and the 1.25s average reads such a burst late: from
-- full HP it first says ttd <= delay + MARGIN at ~0.76 HP, and the 0.7 cap above held the casts to 0.63-0.69 with ttd
-- 2.1-3.0 already under the delay. The newest SHORT_WINDOW s give the rate sooner (ttd <= delay + MARGIN at 0.85-0.89
-- HP for the same burst). A short window also reads one nuke as a steep rate (20% in one step = 0.4/s), so the short
-- rate counts only when the HP fell in RAMP_DROPS or more separate steps of DROP_MIN+ (a loss that keeps going,
-- not one spell), and the HP cap rises to DPS_EARLY_MAX_HP only with that and EARLY_ENEMIES+ enemy heroes near (a
-- gank, not one hero's nuke). These numbers are a choice from game 216, not from game data.
RelocateRules.SHORT_WINDOW = 0.5
RelocateRules.DROP_MIN = 0.01
RelocateRules.RAMP_DROPS = 2
RelocateRules.DPS_EARLY_MAX_HP = 0.9
RelocateRules.EARLY_ENEMIES = 2
RelocateRules.FOCUS_HP = 0.45
RelocateRules.LOW_HP = 0.2
-- After the return the ally goes back with Io only when healed this far.
RelocateRules.RETURN_KEEP_HP = 0.7
-- An ally Io brought into a fight that chases one lone enemy with less HP than its own stays from this HP on; any other
-- chase needs RETURN_KEEP_HP (a choice).
RelocateRules.CHASE_MIN_HP = 0.4
-- An order is re-sent every think until the cooldown shows the cast; after this long it counts as lost. Games 075-078:
-- 34 lost orders, all after the difficulty layer (#234) came into the build (none in 070, 072-074; one in 071). Its
-- reaction hold sends a cast only when the same order is asked again within 0.6s, and Io asked once. Each skip roll
-- holds the cast for its reaction delay + 1s, then a new decision waits its reaction delay again: two skips in a row
-- take 4.4s at Easy (0.8s delay, 35% skip: ~12% of orders) and 3.2s at Medium, so the wait is 5s. A pending
-- offensive order is re-checked every think meanwhile (RescueCheck, the ally alive, no enemy near Io); three skips
-- at Easy (~4%) still log as lost.
-- Counted over the thinks where Io could cast (castable, not silenced / stunned / hexed / busy with its own order):
-- game 083 t=3056 (Unfair, no difficulty layer) logged a loss with disabled=true at the end (which disable is
-- unverified: the line had no breakdown), so the time under a disable was counted as a lost order.
RelocateRules.ORDER_WAIT = 5.0
-- A pending order is given up after this long in all, disables included (`relocate-order-dropped why=disabled`).
RelocateRules.ORDER_MAX_PENDING = 10.0
-- In games 081 and 083 every one of 29 casts went out on the first order (sends=1). An order still not cast after
-- this much free time is held against other orders: a short cast hold (bot._castHoldUntil: the Lua mode Thinks and
-- the item think's own orders pause), renewed with each re-send, at most ORDER_HOLD_MAX in all. Game 083 t=3051-3056:
-- 25 sends, no cast, Io's action was an attack (push mode) when the order was called lost; whether another order
-- replaced the cast is unverified, the hold tests it (`relocate-cast ... held=` > 0 with the cast going out). Only in
-- an Unfair game: below it the difficulty layer (#234) can withhold the order itself, and that time counts as free.
RelocateRules.ORDER_HOLD_AFTER = 0.5
RelocateRules.ORDER_HOLD_STEP = 0.25
RelocateRules.ORDER_HOLD_MAX = 2.0

-- What happens to an order not cast yet. p: kind ("save" | "rescue" | "join"), allySave (the save is for the
-- tethered ally, not Io), allyAlive, selfNeeded (SaveNeeded for Io itself), targetAlive (the ally a rescue / join
-- goes to), enemyNear (an enemy hero near Io), tooLate (RescueCheck says too late), free (s Io could cast
-- meanwhile), total (s since the first order). Returns "lost" | "disabled" | a drop reason ("ally-dead",
-- "target-dead", "enemy-near", "too-late") | nil (send it again). A save goes on whatever Io is doing; one for an
-- ally that died meanwhile goes on only when Io needs it itself (game 083 t=3054: Wyvern died while Io's save for
-- her waited, and Io at 30% HP under 4 heroes still needed it).
function RelocateRules.PendingVerdict(p)
	if p.free > RelocateRules.ORDER_WAIT then
		return "lost"
	end
	if p.total > RelocateRules.ORDER_MAX_PENDING then
		return "disabled"
	end
	if p.kind == "save" then
		if p.allySave and not p.allyAlive and not p.selfNeeded then
			return "ally-dead"
		end
		return nil
	end
	if not p.targetAlive then
		return "target-dead"
	end
	if p.enemyNear then
		return "enemy-near"
	end
	if p.tooLate then
		return "too-late"
	end
	return nil
end

-- Whether this re-send also holds other orders off (see ORDER_HOLD_AFTER): free = s Io could cast since the first
-- order, held = s of hold already used on it.
function RelocateRules.HoldWanted(free, held)
	return free >= RelocateRules.ORDER_HOLD_AFTER and held < RelocateRules.ORDER_HOLD_MAX
end

-- The cast delay at Relocate level 1-3, minus the talent when it is trained (game file values above).
function RelocateRules.CastDelay(level, talent)
	local delay = RelocateRules.CAST_DELAY[math.max(1, math.min(3, level or 1))]
	if talent then
		delay = delay - RelocateRules.TALENT_DELAY
	end
	return delay
end

-- Adds an HP sample (hp as a ratio 0..1) at most every 0.1s and drops those older than 2.5s.
function RelocateRules.AddSample(samples, now, hp)
	local last = samples[#samples]
	if last ~= nil and now - last.t < 0.1 then
		return samples
	end
	samples[#samples + 1] = { t = now, hp = hp }
	while #samples > 0 and now - samples[1].t > 2.5 do
		table.remove(samples, 1)
	end
	return samples
end

-- HP ratio lost per second over the last `window` seconds (default 1.25): the newest sample against the newest one at
-- least `window` old (else the oldest). 0 when the span is under 0.5s (too little history) or over 2s (a gap).
-- Healing in between lowers it: the net loss is what decides whether the HP lasts.
-- The index of the sample LossRate measures from: the newest one at least `window` old, else the oldest.
local function refIndex(samples, window)
	local last = samples[#samples]
	for i = #samples, 1, -1 do
		if last.t - samples[i].t >= window then
			return i
		end
	end
	return 1
end

function RelocateRules.LossRate(samples, window)
	window = window or 1.25
	local last = samples[#samples]
	if last == nil then
		return 0
	end
	local ref = samples[refIndex(samples, window)]
	local span = last.t - ref.t
	if span < 0.5 or span > 2.0 then
		return 0
	end
	return math.max(0, (ref.hp - last.hp) / span)
end

-- The rate over the newest SHORT_WINDOW s (LossRate's rules) and in how many sample steps of that span the HP fell by
-- DROP_MIN or more (one nuke is one step). Returns { rate = ratio/s, drops = n } for SaveNeeded's `short`.
function RelocateRules.ShortLoss(samples)
	local rate = RelocateRules.LossRate(samples, RelocateRules.SHORT_WINDOW)
	local drops = 0
	if rate > 0 then
		for i = refIndex(samples, RelocateRules.SHORT_WINDOW) + 1, #samples do
			if samples[i - 1].hp - samples[i].hp >= RelocateRules.DROP_MIN then
				drops = drops + 1
			end
		end
	end
	return { rate = rate, drops = drops }
end

-- Does the hero need the save now? hp: HP ratio (0..1); dps: HP ratio lost per second (LossRate); delay: the cast
-- delay in seconds; enemiesNear: enemy heroes within 1200 of the hero; short (optional): ShortLoss's answer. Returns
-- needed, why, ttd (seconds of HP left at the rate used, nil when it is not losing HP), ramp (true when the short
-- rate was used):
--   "dps"   the HP runs out within delay + MARGIN (only at or under DPS_MAX_HP; DPS_EARLY_MAX_HP for a spread loss
--           with EARLY_ENEMIES+ enemy heroes near). A spread short-window loss above the 1.25s rate is used instead
--           of it (a burst that is speeding up).
--   "focus" at or under FOCUS_HP with 2+ enemy heroes on it
--   "low"   at or under LOW_HP with an enemy hero near (the old rule)
-- and "too-late" (never a save) when the HP runs out before TOO_LATE_SHARE of the delay: the ally dies before the
-- teleport.
function RelocateRules.SaveNeeded(hp, dps, delay, enemiesNear, short)
	local rate = dps or 0
	local spread = short ~= nil and (short.drops or 0) >= RelocateRules.RAMP_DROPS
	local ramp = false
	if spread and (short.rate or 0) > rate then
		rate = short.rate
		ramp = true
	end
	local ttd = nil
	if rate > 0 then
		ttd = hp / rate
	end
	if (enemiesNear or 0) < 1 then
		return false, nil, ttd, ramp
	end
	if ttd ~= nil and ttd < delay * RelocateRules.TOO_LATE_SHARE then
		return false, "too-late", ttd, ramp
	end
	local hpCap = RelocateRules.DPS_MAX_HP
	if spread and enemiesNear >= RelocateRules.EARLY_ENEMIES then
		hpCap = RelocateRules.DPS_EARLY_MAX_HP
	end
	if ttd ~= nil and hp <= hpCap and ttd <= delay + RelocateRules.MARGIN then
		return true, "dps", ttd, ramp
	end
	if hp <= RelocateRules.FOCUS_HP and enemiesNear >= 2 then
		return true, "focus", ttd, ramp
	end
	if hp <= RelocateRules.LOW_HP then
		return true, "low", ttd, ramp
	end
	return false, nil, ttd, ramp
end

-- Cores before supports (maintainer, 2026-12-26: "Io can skip saving a support. core is more crucial"). A support under
-- SUPPORT_SKIP_HP with SUPPORT_SKIP_ENEMIES or more enemy heroes near gets no Relocate: 10 of 13 allies in that state
-- died before the teleport. A core is always tried.
RelocateRules.SUPPORT_SKIP_HP = 0.3
RelocateRules.SUPPORT_SKIP_ENEMIES = 2
function RelocateRules.SkipsSupport(isCore, hp, enemiesNear)
	return not isCore
		and hp < RelocateRules.SUPPORT_SKIP_HP
		and (enemiesNear or 0) >= RelocateRules.SUPPORT_SKIP_ENEMIES
end

-- Shortly before the return: does the tethered ally go back with Io? o.allyAlive, o.tetherUp, o.allyHp (ratio),
-- o.alliesAtOrigin (allied heroes near the spot they return to, not counting Io and the ally), o.enemiesAtOrigin
-- (enemy heroes there: the visible ones, or more when the last-seen info since Io left says so; by then the spot is
-- often fogged because the allies there died: games 071 t=1164 and 073 t=1272). Returns "keep" (both go back), "break"
-- (break the tether so the ally stays where it is) or "none" (no tethered ally to decide for), and why.
-- o.offense: Io jumped into a fight (join, rescue), so "where it is" is that fight, not our fountain:
--   an ally in a chase it can finish without Io stays (ChaseStays, #47);
--   any other hurt ally goes back with Io. The healing rule left it there: game 243 t=4864, Primal Beast at 64% HP,
--   11,900 from our fountain, died alone 7 s later.
function RelocateRules.ReturnDecision(o)
	if not o.allyAlive or not o.tetherUp then
		return "none", "no-tether"
	end
	local hurt = o.allyHp < RelocateRules.RETURN_KEEP_HP
	if o.offense then
		if RelocateRules.ChaseStays(o) then
			return "break", "chase"
		end
	elseif hurt then
		return "break", "hp"
	end
	if (o.enemiesAtOrigin or 0) > 2 + (o.alliesAtOrigin or 0) then
		return "break", "outnumbered"
	end
	return "keep", hurt and "hurt" or "healed"
end

-- Whether the ally's chase goes on without Io: o.chasing (it is after an enemy hero) and no more enemy heroes near it
-- (o.enemiesThere) than the ally and the allied heroes near it, Io not counted (o.alliesThere). It needs RETURN_KEEP_HP,
-- or CHASE_MIN_HP when the only enemy there has a smaller share of its HP left (o.preyHp).
function RelocateRules.ChaseStays(o)
	local enemies = o.enemiesThere or 0
	if o.chasing ~= true or enemies < 1 or 1 + (o.alliesThere or 0) < enemies then
		return false
	end
	if o.allyHp >= RelocateRules.RETURN_KEEP_HP then
		return true
	end
	return enemies == 1 and o.allyHp >= RelocateRules.CHASE_MIN_HP and (o.preyHp or 1) < o.allyHp
end

-- Glimmer Cape on Io herself just before the forced return (maintainer, 2026-12-26: "io should still save cores, even if
-- sacrificing her. probably build glimmer so that when the relocate almost ends, she can use it on herself"). In games
-- 200-253 she died within 8 s of 11 of 90 returns: 10 of the 38 with an enemy at the return spot, 1 of the 52 without.
-- item_glimmer_cape (game data 2026-12-11): initial_fade_delay 0.5, secondary_fade_delay 0.5 (after another cast, such
-- as the tether break), duration 5, barrier_block 375. Ordered GLIMMER_LEAD before the return, half a second before the
-- tether decision (RETURN_DECIDE), it has faded by the landing and lasts about 3.5 s after it.
-- o = { left = seconds to the return, have = the item is in a main slot, ready = it can be cast (cooldown, mana),
-- on = its invisibility is already on her, enemies = enemy heroes at the return spot (seen now, or since Io left) }.
-- Returns cast, why: true "enemies"; false "early" | "late" | "no-item" | "on" | "no-enemy" | "not-ready".
RelocateRules.RETURN_DECIDE = 1.0
RelocateRules.GLIMMER_LEAD = 1.5
RelocateRules.GLIMMER_LAST = 0.1
-- Seconds after the return until the log says whether Io lived through it.
RelocateRules.RETURN_WATCH = 8
function RelocateRules.GlimmerReturn(o)
	local left = o.left or math.huge
	if left > RelocateRules.GLIMMER_LEAD then
		return false, "early"
	end
	if left <= RelocateRules.GLIMMER_LAST then
		return false, "late"
	end
	if not o.have then
		return false, "no-item"
	end
	if o.on then
		return false, "on"
	end
	if (o.enemies or 0) < 1 then
		return false, "no-enemy"
	end
	if not o.ready then
		return false, "not-ready"
	end
	return true, "enemies"
end

-- The glimmer hold: from the Cape's order until the relocate-back line reads her invisibility (GLIMMER_HOLD_AFTER s
-- after the return), Io gives move orders only, no attack and no cast. Game 256: 2 of 4 returns with the Cape read
-- invisible=false, after the defend mode's attack-move / attack orders (t=3092, t=6002-6005) and her own Tether
-- (t=3093) within 2 s of the Cape. What breaks the Cape's invisibility is unverified: items.txt (2026-12-11) and the
-- datafeed (item 254) name only initial_fade_delay 0.5 and secondary_fade_delay 0.5, not the breakers; the hold
-- assumes an attack or a cast does, as for the other invisibility items. The tether break (RelocateRules.ReturnDecision)
-- still goes out: the ally stays home only by it.
-- o = { ordered = the Cape was ordered on this Relocate, orderAt = when its cast showed (else the first order),
-- done = the cast is settled, cast = it went off, on = her invisibility or the Cape's modifier is on, alive, now,
-- returnAt }.
-- Returns hold, why: true "invisible" | "fading"; false "none" | "dead" | "not-cast" | "landed" | "gone".
RelocateRules.GLIMMER_HOLD_AFTER = 1.5
-- Seconds from the order in which neither the modifier nor the invisibility shows yet (initial_fade_delay 0.5 + thinks;
-- datafeed item 254, 2027-01-03: initial_fade_delay 0.5, AbilityCooldown 15).
RelocateRules.GLIMMER_FADE_GRACE = 0.8
-- The cast hold (bot._castHoldUntil) is set this far ahead, every think: it runs out by itself if her think stops.
RelocateRules.GLIMMER_HOLD_STEP = 0.3
function RelocateRules.GlimmerHold(o)
	if not o.ordered then
		return false, "none"
	end
	if not o.alive then
		return false, "dead"
	end
	if o.done and not o.cast then
		return false, "not-cast"
	end
	if o.now >= (o.returnAt or 0) + RelocateRules.GLIMMER_HOLD_AFTER then
		return false, "landed"
	end
	if o.on then
		return true, "invisible"
	end
	if o.now - (o.orderAt or o.now) <= RelocateRules.GLIMMER_FADE_GRACE then
		return true, "fading"
	end
	return false, "gone"
end

-- The glimmer-lost "never" line waits until the Cape's fade can be over: at the return, or GLIMMER_FADE_GRACE after the
-- cast when that is later. Game 439 t=2877: the Cape was ordered 0.4 s before the return (its 15 s cooldown, datafeed
-- item 254, had run from a Cape on herself 1 s before the Relocate), the line fired at the landing while the fade still
-- ran, and the later loss of the invisibility was never printed.
function RelocateRules.GlimmerNeverDue(now, returnAt, orderAt)
	return now >= math.max(returnAt or 0, (orderAt or -math.huge) + RelocateRules.GLIMMER_FADE_GRACE)
end

-- Is Io hidden by her Cape after the return, and if not, did an enemy reveal her (#47, game 439)? The verdict of the
-- glimmer-hold end and relocate-back lines (hidden= reveal=). Games 258-439: 31 of 216 Cape returns ended with
-- invisible=false; of the 20 with a glimmer-lost line, 18 had an enemy Dust on her (game 439 t=3858: primal_beast
-- "use why=about-to-fade on=wisp"). Game 439 t=2878: no Dust, no True Sight modifier read, she landed where she left,
-- near the Radiant bottom T3 she had been pushing (likely, not measured), and Primal Beast, who had blinked onto her,
-- was hitting her 1 s later. Towers reveal: the game's
-- modifier_tower_truesight_aura reads "Reveals nearby invisible units" (resource/localization/abilities_english.txt,
-- game files 2026-12-23); npc_units.txt gives the towers no ability and no radius for it, so TOWER_TRUESIGHT is
-- unverified and the lines print the raw towerDist= as well. modifier_truesight read false on all 27 glimmer-lost
-- lines, so a sentry or Gem may not show under that name.
-- o = { cast = her Cape went off on this Relocate, invisible = IsInvisible(), dust, truesight = the reveal modifiers on
-- her, towerDist = the nearest enemy tower (-1: none within 1600) }.
-- Returns hidden, reveal: "-" "-" (no Cape); "true" "-"; "revealed" "dust" | "truesight" | "tower"; "false" "-" (not
-- hidden and no reveal read: ours to find).
RelocateRules.TOWER_TRUESIGHT = 700
function RelocateRules.CapeHidden(o)
	if not o.cast then
		return "-", "-"
	end
	if o.invisible then
		return "true", "-"
	end
	if o.dust then
		return "revealed", "dust"
	end
	if o.truesight then
		return "revealed", "truesight"
	end
	local towerDist = o.towerDist or -1
	if towerDist >= 0 and towerDist <= RelocateRules.TOWER_TRUESIGHT then
		return "revealed", "tower"
	end
	return "false", "-"
end

-- Rescue Relocate (maintainer, 2026-11-22: tether a healthy, ready ally and Relocate onto a gank in another lane,
-- like Nature's Prophet's save-teleport). wisp_tether AbilityCastRange 1600 (7.42 game file): the partner must be
-- within it.
RelocateRules.TETHER_CAST_RANGE = 1600
RelocateRules.RESCUE_MIN_DIST = 3000
RelocateRules.PARTNER_MIN_HP = 0.7
-- The ganked ally must still be alive this long after the cast delay (it is what we are going for).
RelocateRules.RESCUE_SURVIVE_MARGIN = 1.0
-- A gank speeds up after it starts (more heroes join, the disables chain), so the time to die read from the last
-- 1.25s is too long. Games 071-074, the 11 rescue casts: 7 targets died, 5 of them 2-4s after the cast (before or as
-- Io landed) with ttd 12.5, 12.2, 7.0, 5.7 and none; the 4 that lived had ttd 70.3, 20.1 or none at 82%+ HP. A
-- rescue goes only when ttd / RESCUE_RAMP still covers the cast delay + RESCUE_SURVIVE_MARGIN (3.5s delay: ttd 13.5+;
-- 3.0s: 12+), which skips all 5 early deaths and keeps all 4 survivors.
RelocateRules.RESCUE_RAMP = 3
-- No damage rate (not losing HP over the window, or too few samples): go only at this HP or more (game 073 t=2768:
-- 74% with no rate, dead 4s after the cast; 82% and 98% lived).
RelocateRules.RESCUE_NO_RATE_HP = 0.8
-- A too-late verdict on an ally holds this long: the rate read flips within 1-2s (games 071 582 -> 584 and 073
-- 2688 -> 2689: too-late, then a cast on the same ally, which died anyway).
RelocateRules.RESCUE_TOO_LATE_HOLD = 3.0

-- Every offensive Relocate (rescue and the far-teamfight join) lands only when our side after the landing (Io, the
-- tethered partner, allied heroes near the landing point) + this margin >= the enemy heroes seen near it
-- (maintainer, 2026-11-22: "not too outnumbered like 2v5"): 2v5 and 2v4 skip, 3v4, 2v3 and 1v1 go.
RelocateRules.OUTNUMBER_MARGIN = 1

function RelocateRules.NumbersOk(ours, enemies)
	return ours + RelocateRules.OUTNUMBER_MARGIN >= enemies
end

-- Is the ally being ganked, and will it still be alive when Io lands? o.hp (ratio), o.dps (ratio lost per second),
-- o.delay (cast delay), o.damaged (hit by an enemy hero in the last 1.5s), o.enemies (enemy heroes seen near it),
-- o.alliesThere (allied heroes near it, not counting it). Returns ok, why ("go" | "no-gank" | "too-late"), ttd (nil
-- when not losing HP). The numbers after the landing are NumbersOk's job.
--   a gank: hit by a hero, 2+ enemy heroes, and they outnumber it and its allies there;
--   it lives through the delay + RESCUE_SURVIVE_MARGIN even when the damage speeds up RESCUE_RAMP times; with no
--   damage rate it needs RESCUE_NO_RATE_HP. o.delay is CastDelay's (Valve datafeed hero_id=91, wisp_relocate
--   cast_delay 3.5 / 3.25 / 3.0, special_bonus_unique_wisp_relocate_delay -2).
function RelocateRules.RescueCheck(o)
	local ttd = nil
	if o.dps ~= nil and o.dps > 0 then
		ttd = o.hp / o.dps
	end
	local alliesThere = o.alliesThere or 0
	if not o.damaged or o.enemies < 2 or o.enemies <= alliesThere + 1 then
		return false, "no-gank", ttd
	end
	if ttd == nil then
		if o.hp < RelocateRules.RESCUE_NO_RATE_HP then
			return false, "too-late", nil
		end
	elseif ttd < RelocateRules.RESCUE_RAMP * (o.delay + RelocateRules.RESCUE_SURVIVE_MARGIN) then
		return false, "too-late", ttd
	end
	return true, "go", ttd
end

-- A partner's fight power, or nil when it doesn't qualify. o.hp (ratio), o.dist (from Io), o.ultReady (its
-- ultimate castable now, cooldown and mana), o.readySpells (non-passive, non-toggle damage / disable spells castable
-- now, the ultimate included), o.channeling, o.inFight (enemy heroes near it or hit by one), o.laneUnderTower (its
-- lane pushed under our tower). Needs HP >= PARTNER_MIN_HP and the ultimate or 2+ spells ready. Higher is better.
function RelocateRules.PartnerScore(o)
	if o.dist > RelocateRules.TETHER_CAST_RANGE or o.hp < RelocateRules.PARTNER_MIN_HP then
		return nil
	end
	if o.channeling or o.inFight or o.laneUnderTower then
		return nil
	end
	if not o.ultReady and (o.readySpells or 0) < 2 then
		return nil
	end
	return (o.readySpells or 0) + (o.ultReady and 2 or 0) + o.hp
end

-- The relocated ally's own think: rec = { teleportAt, returnAt, released } from Io's cast. Holds TPs from the cast (and pulls the
-- ally back to Io when farther than 700, so the tether holds for the return) from the teleport until the return,
-- while the ally is at its fountain (distFountain under 2500: it really came along) and Io has not let it go
-- (released: Io broke the tether, the ally stays home). Returns holdTp, moveBack.
-- Also during the cast delay, before the teleport: the ally does not start a TP of its own then, since the Relocate
-- takes it home anyway (live game 2026-12-26 16:44: Magnus at 15% HP began a TP home 1 s after Io's Relocate cast; it
-- was cancelled for another reason and the Relocate landed). A cancelled Relocate clears the record, so the hold ends.
function RelocateRules.AllyHold(rec, now, distFountain, distIo)
	if rec == nil or rec.released or now >= rec.returnAt then
		return false, false
	end
	if now < rec.teleportAt then
		return true, false
	end
	if distFountain >= 2500 then
		return false, false
	end
	return true, distIo ~= nil and distIo > 700
end

-- Tether choice (#47, game 240 78:07: Io stayed tethered to a full-HP Techies while Bloodseeker was at 36% HP, and the
-- tether took the first ally in range, not the most hurt one). 7.42 game file (npc_dota_hero_wisp.txt, wisp_tether):
-- cooldown 12 from the cast, mana 40, cast range 1600 (TETHER_CAST_RANGE above).
-- Switch off a tethered ally at TETHER_SWITCH_FULL_HP or more for one under TETHER_SWITCH_HURT_HP, at most once per
-- TETHER_SWITCH_EVERY seconds.
RelocateRules.TETHER_SWITCH_FULL_HP = 0.9
RelocateRules.TETHER_SWITCH_HURT_HP = 0.5
RelocateRules.TETHER_SWITCH_EVERY = 5

-- Who gets the tether: the index of the lowest-HP entry of candidates ({ hp = ratio, coreInDanger }, ...), or nil for
-- an empty list. A core in danger (TetherRules.InDanger) goes before everybody else (maintainer, 2026-12-26: "core is
-- more crucial"). A tie keeps the earlier entry.
function RelocateRules.TetherPick(candidates)
	local best, bestHp, bestCore = nil, math.huge, false
	for i, candidate in ipairs(candidates or {}) do
		local hp, core = candidate.hp or 1, candidate.coreInDanger == true
		if core and not bestCore or core == bestCore and hp < bestHp then
			best, bestHp, bestCore = i, hp, core
		end
	end
	return best
end

-- Break the tether so the next think tethers a hurt ally instead? o.tetheredHp / o.tetheredFighting (the ally on the
-- tether now), o.hurtHp / o.hurtFighting (the most hurt other ally in cast range; hurtHp nil when none), o.sinceSwitch
-- (seconds since the last switch, nil: never), o.breakReady (the break is castable), o.tetherReady (the tether's 12s
-- cooldown is over and Io has its 40 mana, so the new tether goes out at once). o.coreInDanger: a support is on the
-- tether and a core in cast range is in danger; he goes first, whatever the support is doing. Returns switch, why.
function RelocateRules.TetherSwitch(o)
	if not o.coreInDanger then
		if o.hurtHp == nil then
			return false, "no-hurt"
		end
		if (o.tetheredHp or 0) < RelocateRules.TETHER_SWITCH_FULL_HP or o.tetheredFighting then
			return false, "tethered-busy"
		end
		if o.hurtHp >= RelocateRules.TETHER_SWITCH_HURT_HP or o.hurtFighting then
			return false, "hurt-busy"
		end
	end
	if o.sinceSwitch ~= nil and o.sinceSwitch < RelocateRules.TETHER_SWITCH_EVERY then
		return false, "throttle"
	end
	if not o.breakReady or not o.tetherReady then
		return false, "not-ready"
	end
	return true, o.coreInDanger and "core" or "hurt"
end

return RelocateRules
