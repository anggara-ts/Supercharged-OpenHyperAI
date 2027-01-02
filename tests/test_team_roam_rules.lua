-- bots/lib/systems/team_roam_rules.lua (#165, mode flip-flops): team roam's desire cut, which hunts stay a mode, the
-- running hunt's exit rules, when the last-hit overlay holds back, and the special-unit cap below retreat.
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_zuus" })
	return require(GetScriptDirectory() .. "/lib/systems/team_roam_rules")
end

T.test("team roam rules: desire cut as adjustDesire did", function()
	local R = rules()
	T.eq(R.AdjustDesire(1.5, true, false), 0.5, "snipe while pushing")
	T.eq(R.AdjustDesire(1.5, false, true), 0.72, "snipe in the laning phase")
	T.eq(R.AdjustDesire(1.5, true, true), 0.5, "pushing first")
	T.eq(R.AdjustDesire(0.64, false, true), 0.64, "the hunt's 0.64 is not cut in lane")
	T.eq(R.AdjustDesire(0.64, true, false), 0.5, "but is while pushing")
	T.eq(R.AdjustDesire(1.5, false, false), 1.5, "no cut")
end)

T.test("team roam rules: only hero and courier hunts need the mode", function()
	local R = rules()
	T.ok(R.HuntNeedsMode("hero"), "hero")
	T.ok(R.HuntNeedsMode("courier"), "courier")
	for _, kind in ipairs({ "lane", "deny", "neutral", "building", "ally", "?" }) do
		T.ok(not R.HuntNeedsMode(kind), kind .. ": overlay")
	end
end)

T.test("team roam rules: a running hunt keeps the mode until an exit rule", function()
	local R = rules()
	local ranged, melee = R.HuntKeepRange(600), R.HuntKeepRange(150)
	T.near(ranged, 1350, 0.01, "ranged keep range")
	T.near(melee, 675, 0.01, "melee keep range")
	T.eq(R.HuntExitWhy(true, 500, ranged, 2, 1), nil, "valid, close, not outnumbered: keep")
	T.eq(R.HuntExitWhy(true, 1200, ranged, 1, 1), nil, "even numbers: keep")
	T.eq(R.HuntExitWhy(false, 0, ranged, 2, 1), "lost", "dead / not visible")
	T.eq(R.HuntExitWhy(true, 1400, ranged, 2, 1), "range", "ran out of 1.5x range")
	T.eq(R.HuntExitWhy(true, 700, melee, 2, 1), "range", "melee range is shorter")
	T.eq(R.HuntExitWhy(true, 500, ranged, 1, 2), "outnumbered", "backup arrived")
	-- The sticky hero hunt starts at up to 1600: a melee hero at 1000 keeps it (1.5x the start distance).
	local meleeFar = R.HuntKeepRange(150, 1000)
	T.near(meleeFar, 1500, 0.01, "melee started at 1000")
	T.eq(R.HuntExitWhy(true, 1000, meleeFar, 2, 1), nil, "not ended on its first think")
	T.eq(R.HuntExitWhy(true, 1600, meleeFar, 2, 1), "range", "ran away")
end)

T.test("team roam rules: the last-hit overlay holds back", function()
	local R = rules()
	local function state(over)
		local s = { desire = 1.5, modeDesire = 0.6 }
		for k, v in pairs(over or {}) do
			s[k] = v
		end
		return s
	end
	T.eq(R.OverlaySkipWhy(state()), nil, "snipe 1.50 over farm 0.60: hit")
	T.eq(R.OverlaySkipWhy(state({ desire = 0.72, modeDesire = 0.95 })), "mode", "lane-cut snipe under attack 0.95")
	T.eq(R.OverlaySkipWhy(state({ desire = 1.5, modeDesire = 1.5 })), "mode", "tie with Vendetta's 1.50 hold")
	T.eq(R.OverlaySkipWhy(state({ retreat = true, modeDesire = 0.3 })), "retreat", "retreat at any desire")
	T.eq(R.OverlaySkipWhy(state({ evasive = true })), "evasive", "dodging")
	T.eq(R.OverlaySkipWhy(state({ invisible = true })), "invisible", "Skeleton Walk / Shadow Blade")
	T.eq(R.OverlaySkipWhy(state({ charging = true, modeDesire = 1.2 })), "charging", "Charge of Darkness")
	T.eq(R.OverlaySkipWhy(state({ channeling = true, busy = true })), "channel", "channeling before busy")
	T.eq(R.OverlaySkipWhy(state({ busy = true })), "busy", "casting")
	T.eq(R.OverlaySkipWhy(state({ heroFight = true })), "fight", "attack mode on an enemy hero in range")
	T.eq(R.OverlaySkipWhy(state({ charging = true, heroFight = true })), "charging", "a hunting spell first")
	T.eq(R.OverlaySkipWhy({ modeDesire = 0.6 }), "mode", "no desire")
end)

T.test("team roam rules: an enemy ward never pulls a bot out of retreat (#165, game 276)", function()
	local R = rules()
	-- Game 276 t=1761: Techies hp 0.30, retreat 0.70, the ward fallback's 1.15 on a Dire sentry.
	local d, why = R.WardDesire(1.15, 0.30, 0.70)
	T.eq(d, 0, "retreat 0.70: no ward")
	T.eq(why, "retreat", "why retreat")
	d, why = R.WardDesire(1.15, 0.9, R.WARD_RETREAT_OFF)
	T.eq(d, 0, "retreat at the threshold: no ward, even at full HP")
	T.eq(why, "retreat", "why retreat at the threshold")
	-- Game 276 t=1765: Io hp 0.11-0.13; retreat unknown here, the HP remap alone.
	d = R.WardDesire(1.15, 0.13, nil)
	T.ok(d < 0.1, "hp 0.13: almost nothing left: " .. tostring(d))
	d, why = R.WardDesire(1.15, 0.1, 0.2)
	T.eq(d, 0, "hp 0.1: 0")
	T.eq(why, "low-hp", "why low-hp")
	d, why = R.WardDesire(1.25, 1.0, 0.2)
	T.eq(d, 1.25, "full HP, low retreat: the deward desire kept")
	T.eq(why, nil, "taken")
	T.near((R.WardDesire(1.25, 0.45, nil)), 0.625, 0.001, "half way: half the desire")
	T.eq((R.WardDesire(0.95, 0.8, 0.49)), 0.95, "hp 0.8 and retreat under the threshold: full")
end)

T.test("special units: the ward fallback asks the deward rules (#165, game 276)", function()
	local special = T.read("bots/lib/hero/special_units.lua")
	local s = string.find(special, 'string.find(unitName, "sentry_wards") then', 1, true)
	T.ok(s ~= nil, "ward fallback found")
	local e = string.find(special, 'string.find(unitName, "phoenix_sun")', s, true)
	local fallback = string.sub(special, s, e)
	T.ok(string.find(fallback, "X.DewardJudge(", 1, true) ~= nil, "fallback uses DewardJudge")
	T.eq(string.find(fallback, "return 1.15", 1, true), nil, "no fixed 1.15")
	T.eq(string.find(fallback, "return 0.95", 1, true), nil, "no fixed 0.95")
	T.ok(string.find(special, '_specialUnitWhy = "ward"', 1, true) ~= nil, "a ward is tagged for team roam")
	local roam = T.read("bots/mode_team_roam_generic.lua")
	T.ok(string.find(roam, "RoamRules.WardDesire(", 1, true) ~= nil, "team roam scales a ward")
end)

T.test("team roam rules: special units never above retreat when outnumbered", function()
	local R = rules()
	-- Game 063, 15:38: Zeus, full HP, hard retreat 0.70 (2 allies, 4 enemies); a special unit at 0.96.
	local d, cut = R.SpecialUnitCap(0.96, 2, 4, 0.70, false)
	T.ok(cut and d < 0.70, "Zeus 15:38 capped below retreat: " .. tostring(d))
	T.near(d, 0.65, 0.001, "retreat - 0.05")
	d, cut = R.SpecialUnitCap(0.96, 1, 4, 1.0, false)
	T.ok(cut and d < 1.0, "alone, retreat 1.0")
	d, cut = R.SpecialUnitCap(0.96, 3, 2, 0.70, false)
	T.eq(d, 0.96, "we outnumber them: no cap")
	T.ok(not cut, "not cut")
	d, cut = R.SpecialUnitCap(0.96, 1, 3, 0, false)
	T.eq(d, 0.96, "retreat wants nothing: no cap")
	d, cut = R.SpecialUnitCap(0.96, 1, 3, nil, false)
	T.eq(d, 0.96, "retreat unknown: no cap")
	d, cut = R.SpecialUnitCap(1.2, 1, 3, 0.9, true)
	T.eq(d, 1.2, "serpent ward escape is exempt")
	d, cut = R.SpecialUnitCap(0.4, 1, 3, 0.9, false)
	T.eq(d, 0.4, "already below retreat")
	T.ok(not cut, "not cut")
	d = R.SpecialUnitCap(0.9, 1, 3, 0.03, false)
	T.eq(d, 0, "never negative")
end)

T.test("team roam rules: why the cap left a winning special unit uncut is named (#410 game 126)", function()
	local R = rules()
	-- Game 126 t=2015: Huskar, a land mine in reach (1), retreat 0.98. Outnumbered (2 v 3) the cap cuts it: nothing.
	local d, cut = R.SpecialUnitCap(1, 2, 3, 0.98, false)
	T.ok(cut, "outnumbered: cut")
	T.eq(R.SpecialUnitUncutWhy(d, 2, 3, 0.98, false), nil, "cut to 0.93 under retreat: nothing to name")
	-- A frame that counts as many of ours: no cut, the 1 beats 0.98.
	d, cut = R.SpecialUnitCap(1, 3, 3, 0.98, false)
	T.ok(not cut, "even: not cut")
	T.eq(R.SpecialUnitUncutWhy(d, 3, 3, 0.98, false), "even", "even counts")
	-- Game 265 t=3650: Naga Siren stood still under Rupture (hold_still), retreat published 0: no cut.
	d, cut = R.SpecialUnitCap(1, 3, 4, 0, false)
	T.ok(not cut, "retreat 0: not cut")
	T.eq(R.SpecialUnitUncutWhy(d, 3, 4, 0, false), "retreat-zero", "retreat published 0")
	T.eq(R.SpecialUnitUncutWhy(1, 3, 4, nil, false), "retreat-unknown", "retreat older than 1 s")
	T.eq(R.SpecialUnitUncutWhy(1.2, 1, 3, 0.9, true), "exempt", "exempt (serpent ward escape)")
	T.eq(R.SpecialUnitUncutWhy(0.72, 3, 3, nil, false), nil, "team roam's laning cut: under 0.9")
	T.eq(R.SpecialUnitUncutWhy(1, 3, 0, nil, false), nil, "no enemy near")
	T.eq(R.SpecialUnitUncutWhy(0.95, 3, 3, 0.98, false), nil, "even but under retreat")
end)

T.test("team roam rules: only a nearly dead priority Tombstone escapes the outnumbered cap", function()
	local R = rules()
	local function capFor(why, tomb, hp, hits, retreat, allies, enemies)
		local exempt = R.SpecialUnitCapExempt(why, tomb, hp, hits)
		return R.SpecialUnitCap(0.98, allies, enemies, retreat, exempt ~= nil), exempt
	end
	-- Game 069 37:39: Axe on a full Tombstone (8 hits), 3 allies vs 4 enemies: capped (he stayed on it, three died).
	local d, why = capFor(nil, true, 0.8, 8, 0.6, 3, 4)
	T.ok(d < 0.98, "8 hits left: capped")
	T.eq(why, nil, "not exempt")
	-- Game 068 t=506: Alchemist hp 0.97, 1 ally vs 3, 5 hits left: capped (no 2s hold any more).
	T.ok((capFor(nil, true, 0.97, 5, 0.6, 1, 3)) < 0.98, "5 hits left: capped")
	-- A nearly dead one keeps 0.98, whatever retreat wants, while the bot is above 40% HP.
	d, why = capFor(nil, true, 0.7, 3, 0.8, 1, 3)
	T.eq(d, 0.98, "3 hits left: exempt")
	T.eq(why, "tombstone", "exempt why")
	T.ok((capFor(nil, true, 0.39, 2, 0.8, 1, 3)) < 0.98, "under 40% HP: capped")
	T.ok((capFor(nil, false, 0.9, 1, 0.6, 1, 3)) < 0.98, "no priority: capped")
	T.eq(R.SpecialUnitCapExempt(nil, true, 0.9, nil), nil, "hits unknown: capped")
	T.eq(R.SpecialUnitCapExempt("serpent-escape", nil, 0.1, nil), "serpent-escape", "serpent escape kept")
end)

T.test("team roam rules: which modes the overlay can hold, and the snipe's path", function()
	local R = rules()
	for _, mode in ipairs({ "laning", "farm", "push_tower_mid", "assemble", "rune", "ward", "roshan", "team_roam" }) do
		T.ok(R.ModeHoldable(mode, false), mode .. ": Lua Think")
	end
	-- #165 (games 306-318): defend has our Think since #196, so a snipe there goes through the overlay.
	for _, mode in ipairs({ "defend_tower_top", "defend_tower_mid", "defend_tower_bot" }) do
		T.ok(R.ModeHoldable(mode, false), mode .. ": our defend Think")
	end
	for _, mode in ipairs({ "item", "side_shop", "roam", "defend_ally", "evasive_maneuvers", "retreat" }) do
		T.ok(not R.ModeHoldable(mode, false), mode .. ": Valve's Think")
	end
	T.ok(not R.ModeHoldable("attack", false), "Valve's attack mode")
	T.ok(not R.ModeHoldable("attack", nil), "Valve's attack mode (flag unset)")
	T.ok(R.ModeHoldable("attack", true), "our attack override")
	-- SnipePath(holdable, heroFight, hunting, modeWinRunning)
	T.eq(R.SnipePath(true, false, false, false), "overlay", "farm: the overlay")
	T.eq(R.SnipePath(true, false, false, false), "overlay", "defend: the overlay (#165)")
	T.eq(R.SnipePath(false, false, false, false), "mode", "Valve's attack mode: win the mode as before")
	T.eq(R.SnipePath(true, false, false, true), "mode", "team roam won it with the snipe: keep the mode")
	T.eq(R.SnipePath(false, true, false, false), "none", "attack on an enemy hero in range: no snipe")
	T.eq(R.SnipePath(true, false, true, true), "none", "hunting spell trace open: no snipe")
end)

-- #165: a mode with our Think wrapped as *_Think (OhaCastGuard skips it) is one the overlay can hold. The defend modes
-- got their Think in #196 and stayed off both lists, so a snipe in defend still flipped the mode for one hit.
T.test("team roam rules: the defend modes' own Think is held by the guard and named by the overlay", function()
	local R = rules()
	local overlay = T.read("bots/lib/systems/last_hit_overlay.lua")
	for _, lane in ipairs({ "top", "mid", "bot" }) do
		local src = T.read("bots/mode_defend_tower_" .. lane .. "_generic.lua")
		T.ok(src:find("function Think()", 1, true), lane .. ": defend mode has its own Think")
		T.ok(
			src:find('"DEFEND_TOWER_' .. string.upper(lane) .. '_Think"', 1, true),
			lane .. ": Think wrapped as *_Think"
		)
		T.ok(R.ModeHoldable("defend_tower_" .. lane, false), lane .. ": holdable")
		T.ok(
			overlay:find(
				"{ BOT_MODE_DEFEND_TOWER_" .. string.upper(lane) .. ', "defend_tower_' .. lane .. '" }',
				1,
				true
			),
			lane .. ": the overlay names the mode"
		)
	end
end)

T.test("team roam rules: the overlay's hold on a hit", function()
	local R = rules()
	local function hold(over)
		local o = { now = 100.2, since = 100, alive = true, lastAttack = 99, ownAttack = 99, windup = 0.35 }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return R.OverlayHoldWhy(o)
	end
	T.eq(hold(), nil, "walking to the creep: held")
	T.eq(hold({ lastAttack = 100.1 }), nil, "attack started 0.1s ago: in the wind-up, held")
	T.eq(hold({ lastAttack = 99.8 }), "hit", "attack 0.4s ago: released")
	T.eq(hold({ alive = false }), "dead", "the creep died")
	T.eq(hold({ free = true }), "free", "retreat / dodging")
	T.eq(hold({ now = 101.0 }), "cap", "1s without an attack")
	T.eq(hold({ now = 100.99 }), nil, "just under the cap")
	T.eq(R.HOLD_CAP, 1.0, "cap")
end)

T.test("team roam rules: no help-core deeper into their half after a push window (game 131 t=710-716, Lina)", function()
	local R = rules()
	-- t=714: `team_roam:0.77 (help-core)` toward Keeper at Dire's bottom T1 while the window-end withdraw ran.
	local s = { withdraw = true, deeper = true, coreDist = 1500, coreFights = true, stronger = false }
	local help, why = R.HelpCoreAfterWindow(s)
	T.ok(not help, "skip")
	T.eq(why, "enemy-half-after-window", "why")
	s.coreDist, s.stronger = 900, true
	T.eq(select(2, R.HelpCoreAfterWindow(s)), "core-wins", "the core fights near and the fight read wins")
	s.coreDist = 1500
	T.eq(select(2, R.HelpCoreAfterWindow(s)), "enemy-half-after-window", "a winning fight 1500 away: not within 1200")
	s.deeper = false
	T.eq(select(2, R.HelpCoreAfterWindow(s)), "not-deeper", "the target is on our side of the bot")
	T.eq(select(2, R.HelpCoreAfterWindow({ withdraw = false })), "no-withdraw", "no withdraw: as before")
end)

T.test("team roam rules: courier hunt in the laning phase (#165, game 067)", function()
	local R = rules()
	local function c(over)
		local base = {
			dist = 800,
			attackRange = 650,
			level = 5,
			laning = true,
			pushing = false,
			enemiesNearCourier = 0,
			retreating = false,
			onRune = false,
			hp = 0.9,
		}
		for k, v in pairs(over or {}) do
			base[k] = v
		end
		return base
	end
	-- Team roam's attack range 650 (+50 included) at level 5: the old range was 680; lane range is 1050.
	T.eq(R.CourierRange(650, 5, false), 680, "after laning: attack range + 2x level + 20")
	T.eq(R.CourierRange(650, 5, true), 1050, "in lane: attack range + 400")
	T.eq(R.CourierSkipWhy(c()), nil, "a courier 800 away in lane, nobody near it: hunt")
	T.eq(R.CourierSkipWhy(c({ dist = 1100 })), "range", "beyond attack range + 400")
	T.eq(R.CourierSkipWhy(c({ enemiesNearCourier = 1 })), "enemies", "an enemy hero by the courier")
	T.eq(R.CourierSkipWhy(c({ onRune = true })), "rune", "holding a rune spot")
	T.eq(R.CourierSkipWhy(c({ towerNearCourier = true })), "tower", "under an enemy tower in lane")
	T.eq(
		R.CourierSkipWhy(c({ laning = false, dist = 600, towerNearCourier = true })),
		nil,
		"after laning: no tower check"
	)
	T.eq(R.CourierSkipWhy(c({ retreating = true })), "retreat", "retreating")
	T.eq(R.CourierSkipWhy(c({ hp = 0.25 })), "hp", "low HP")
	T.eq(R.CourierSkipWhy(c({ pushing = true })), "pushing", "pushing")
	T.eq(R.CourierSkipWhy(c({ laning = false, dist = 800 })), "range", "after laning the old range holds")
	T.eq(
		R.CourierSkipWhy(c({ laning = false, dist = 600, enemiesNearCourier = 2 })),
		nil,
		"after laning: no enemy check"
	)
end)

T.test("team roam rules: a new overlay hit skips long hunt walks and snipes an allied core reaches first", function()
	local R = rules()
	T.eq(R.NewHitSkipWhy("hunt-carry/lane", 453, {}), "far", "a hunt-* walk of 453 (game 067 push misses)")
	T.eq(R.NewHitSkipWhy("hunt-support/lane", 72, {}), nil, "a short hunt-* walk")
	T.eq(R.NewHitSkipWhy("snipe", 453, {}), nil, "the walk cap is for hunt-* only")
	T.eq(R.NewHitSkipWhy("snipe", 200, { 50 }), "ally-first", "an allied core closer to its swing")
	-- Game 182: a snipe walk while the laning mode runs its own last-hit order.
	T.eq(R.NewHitSkipWhy("snipe", 294, {}, true), "laning-owns", "laning owns the last hit: no snipe walk")
	T.eq(R.NewHitSkipWhy("snipe", 0, {}, true), nil, "in range the snipe still swings")
	T.eq(R.NewHitSkipWhy("snipe", 294, {}, false), nil, "laning has no order: the snipe walks")
	T.eq(R.NewHitSkipWhy("hunt-carry/lane", 72, {}, true), nil, "hunt-* hits are not laning's")
	T.eq(R.NewHitSkipWhy("snipe", 200, { 250, 300 }), nil, "allied cores farther from their swing")
	T.eq(R.NewHitSkipWhy("snipe", 0, { -100 }), nil, "already in range: still swings")
	T.eq(R.NewHitSkipWhy("hunt-carry/lane", 100, { -100 }), nil, "ally-first is for the snipe only")
end)

T.test("team roam rules: creep aggro ends the last-hit hold (game 078, Winter Wyvern)", function()
	local R = rules()
	-- Game 078, 14:30: two lane creeps on Winter Wyvern.
	T.eq(R.CreepAggroWhy(2, 0, 900), "attackers", "two creeps on the bot")
	T.eq(R.CreepAggroWhy(1, 0, 900), nil, "one creep, no damage yet")
	-- One creep: 3s of the last second's loss against 15% of the HP now.
	T.eq(R.CreepAggroWhy(1, 40, 900), nil, "40/s: 120 in 3s, under 135")
	T.eq(R.CreepAggroWhy(1, 50, 900), "damage", "50/s: 150 in 3s, over 135")
	T.eq(R.CreepAggroWhy(1, 20, 300), "damage", "low HP: 60 in 3s over 45")
	T.eq(R.CreepAggroWhy(0, 200, 900), nil, "loss with no lane creep on the bot (neutrals, a DoT)")
	-- The latch keeps it on 2s after the rule last fired.
	T.eq(R.CreepAggroOn(100, nil), false, "never fired")
	T.eq(R.CreepAggroOn(101.5, 100), true, "1.5s later")
	T.eq(R.CreepAggroOn(102, 100), false, "2s later")
	-- A hold lets go on creep aggro, before a pending hit.
	local o = { now = 10, since = 9.8, alive = true, lastAttack = 9, ownAttack = 9, windup = 0.3 }
	T.eq(R.OverlayHoldWhy(o), nil, "no aggro: keep")
	o.creepAggro = true
	T.eq(R.OverlayHoldWhy(o), "creep-aggro", "aggro: let go")
	-- A new hit: creep aggro is checked last, where the hit would have gone.
	T.eq(R.OverlaySkipWhy({ desire = 1.5, modeDesire = 0.6, creepAggro = true }), "creep-aggro", "would have hit")
	T.eq(R.OverlaySkipWhy({ desire = 0.5, modeDesire = 0.6, creepAggro = true }), "mode", "the mode had it anyway")
	T.eq(R.OverlaySkipWhy({ desire = 1.5, modeDesire = 0.6, retreat = true, creepAggro = true }), "retreat", "retreat")
end)

T.test(
	"team roam rules: no overlay hit under an enemy tower while farm walks home (game 132 t=1762, Visage)",
	function()
		local R = rules()
		-- `overlay-hit rule=hunt-carry/lane unit=npc_dota_creep_badguys_flagbearer mode=farm des=0.64 modeDes=0.55` by
		-- Dire's mid T2 during the enemy-half withdraw; he died there at t=1769.
		T.eq(R.OverlaySkipWhy({ desire = 0.64, modeDesire = 0.55, withdrawTower = true }), "withdraw-tower", "skip")
		T.eq(R.OverlaySkipWhy({ desire = 0.64, modeDesire = 0.55 }), nil, "away from their tower: the hit")
		T.eq(
			R.OverlaySkipWhy({ desire = 0.5, modeDesire = 0.55, withdrawTower = true }),
			"mode",
			"the mode had it anyway"
		)
	end
)

T.test("team roam rules: HP lost in the last second", function()
	local R = rules()
	T.eq(R.RecentLoss({}, 10), 0, "no samples")
	local samples = { { t = 8.5, hp = 1000 }, { t = 9.2, hp = 900 }, { t = 9.6, hp = 860 }, { t = 10, hp = 820 } }
	T.eq(R.RecentLoss(samples, 10), 80, "900 at 9.2 to 820 now; 1000 at 8.5 is older than 1s")
	T.eq(R.RecentLoss({ { t = 9.5, hp = 800 }, { t = 10, hp = 850 } }, 10), 0, "healed")
end)

T.test("team roam rules: the laner skips count in other modes near the lane front (#71, live game 187)", function()
	local R = rules()
	T.eq(R.LanerActive(true, false, nil), true, "the laning mode")
	T.eq(R.LanerActive(false, true, 600), true, "live game 187 1:20: the rune mode in his lane")
	T.eq(R.LanerActive(false, true, 1700), false, "far from the lane front")
	T.eq(R.LanerActive(false, false, 300), false, "after the laning phase")
	T.eq(R.LanerActive(false, true, nil), false, "no lane front")
	T.eq(
		R.NewHitSkipWhy("snipe", -419, {}, false, { laning = R.LanerActive(false, true, 600), ranged = true }),
		"ranged-laner",
		"the t=80 snipe in the rune mode"
	)
end)

T.test("team roam rules: no snipe for a ranged laner, none during the no-wave back-off (#71, game 186)", function()
	local R = rules()
	-- Game 186: Sniper's snipes in range (gap -181..-418) started 6 deep orders; 8:19 a snipe right after no-wave-back.
	T.eq(
		R.NewHitSkipWhy("snipe", -382, {}, false, { laning = true, ranged = true }),
		"ranged-laner",
		"ranged, in range"
	)
	T.eq(R.NewHitSkipWhy("snipe", 120, {}, true, { laning = true, ranged = true }), "ranged-laner", "ranged, walk")
	T.eq(
		R.NewHitSkipWhy("snipe", -181, {}, false, { laning = true, ranged = false, backingOff = true }),
		"no-wave-back",
		"a melee laner backing off"
	)
	T.eq(R.NewHitSkipWhy("snipe", -181, {}, false, { laning = false, ranged = true }), nil, "ranged, not laning")
	T.eq(R.NewHitSkipWhy("snipe", 0, {}, false, { laning = true, ranged = false }), nil, "melee laner in range")
	T.eq(
		R.NewHitSkipWhy("hunt-carry/lane", 72, {}, false, { laning = true, ranged = true }),
		nil,
		"hunts are not snipes"
	)
end)
