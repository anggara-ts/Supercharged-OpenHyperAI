-- bots/lib/systems/lane_no_wave_rules.lua: a laning bot whose own wave is gone backs off out of the enemy creeps'
-- acquisition range before the hits (#386, maintainer live game 122).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_templar_assassin" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_no_wave_rules")
end

-- Enemy lane creeps: melee acquire 500, ranged 600 (scripts/npc/npc_units.txt, LaneTowerRules.AGGRO_ACQUIRE).
local function state(extra)
	local s = {
		enemies = { { dist = 450, acquire = 500 }, { dist = 650, acquire = 600 } },
		ours = {},
		enemyHit = 21,
		active = false,
		guarded = true,
		underTower = false,
		deliberate = false,
		swingOut = false,
		denyLast = false,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("no wave: no creep of ours with the enemy wave, inside a creep's acquisition range: back off", function()
	local R = rules()
	local r = R.Decide(state())
	T.eq(r.act, "back")
	T.eq(r.gone, true)
	T.eq(r.wave, "none")
	T.eq(r.near, 2)
	T.eq(r.nearest, 450)
	T.eq(r.lastHp, nil)
end)

T.test("no wave: already past every creep's acquisition range: hold there (no wait spot walk-in)", function()
	local R = rules()
	local r = R.Decide(state({ enemies = { { dist = 560, acquire = 500 }, { dist = 700, acquire = 600 } } }))
	T.eq(r.act, "hold")
	T.eq(r.gone, true)
end)

T.test("no wave: our last creep within two enemy creep hits counts as gone, above that it does not", function()
	local R = rules()
	local r = R.Decide(state({ ours = { { hp = 42 } } }))
	T.eq(r.act, "back", "42 <= 2 x 21")
	T.eq(r.wave, "dying")
	T.eq(r.lastHp, 42)
	r = R.Decide(state({ ours = { { hp = 43 } } }))
	T.eq(r.act, nil, "43 > 2 x 21")
	T.eq(r.why, "wave-back")
	T.eq(r.gone, false)
	r = R.Decide(state({ ours = { { hp = 10 }, { hp = 40 } } }))
	T.eq(r.act, "back", "two creeps of ours, both within two hits: the wave is being last hit (game 133)")
	T.eq(r.wave, "dying")
	r = R.Decide(state({ ours = { { hp = 10 }, { hp = 300 } } }))
	T.eq(r.act, nil, "one creep above the line: the wave is there")
	T.eq(r.why, "wave-back")
	r = R.Decide(state({ ours = { { hp = 60 } }, heroHit = 30 }))
	T.eq(r.act, "back", "60 <= 2 x 30: an enemy hero near last hits it with one more hit")
	r = R.Decide(state({ ours = { { hp = 10 } }, enemyHit = 0 }))
	T.eq(r.act, nil, "no enemy damage read: not dying")
end)

T.test("no wave: the deny of our last creep goes first, then the back-off", function()
	local R = rules()
	local r = R.Decide(state({ ours = { { hp = 30 } }, denyLast = true }))
	T.eq(r.act, "pause")
	T.eq(r.why, "deny")
	T.eq(r.gone, true)
	T.eq(R.Decide(state({ ours = { { hp = 30 } } })).act, "back", "no deny pick: back off")
end)

T.test("no wave: a swing going out and a deliberate aggro pause it; under our tower it ends", function()
	local R = rules()
	local r = R.Decide(state({ swingOut = true }))
	T.eq(r.act, "pause")
	T.eq(r.why, "swing")
	r = R.Decide(state({ deliberate = true }))
	T.eq(r.act, "pause")
	T.eq(r.why, "busy")
	r = R.Decide(state({ underTower = true }))
	T.eq(r.act, nil)
	T.eq(r.why, "tower")
	T.eq(r.gone, true, "the wait spot holds it under the tower")
end)

T.test("no wave: starts within 900, holds within 1500, ends when no enemy creep is near", function()
	local R = rules()
	local far = { enemies = { { dist = 1000, acquire = 500 } } }
	local r = R.Decide(state(far))
	T.eq(r.act, nil, "1000 away: no start")
	T.eq(r.why, "no-enemy")
	far.active = true
	r = R.Decide(state(far))
	T.eq(r.act, "hold", "already backing: 1000 still holds")
	r = R.Decide(state({ active = true, enemies = { { dist = 1501, acquire = 800 } } }))
	T.eq(r.act, nil)
	T.eq(r.why, "no-enemy")
	r = R.Decide(state({ enemies = {} }))
	T.eq(r.why, "no-enemy")
	T.eq(r.gone, false)
end)

T.test("no wave: no enemy hero near and the laner wins the fight: no back-off, the free wave hits that wave", function()
	local R = rules()
	local r = R.Decide(state({ guarded = false, wins = true }))
	T.eq(r.act, nil)
	T.eq(r.why, "free")
	T.eq(r.gone, false, "no tower hold either")
	r = R.Decide(state({ guarded = false, wins = true, active = true }))
	T.eq(r.why, "free", "ends a running back-off")
end)

T.test("no wave: no enemy hero near but the laner loses the fight: back off anyway (game 133 Visage t=236)", function()
	local R = rules()
	local r = R.Decide(state({ guarded = false, wins = false }))
	T.eq(r.act, "back")
	T.eq(r.gone, true)
	r = R.Decide(state({ guarded = false }))
	T.eq(r.act, "back", "no fight answer: back off")
	r = R.Decide(state({ guarded = false, wins = false, underTower = true }))
	T.eq(r.why, "tower")
end)

T.test("no wave: our wave back with theirs ends a running back-off only after it has been there 0.5 s", function()
	local R = rules()
	local r = R.Decide(state({ active = true, ours = { { hp = 550 }, { hp = 300 } }, realFor = 0.5 }))
	T.eq(r.act, nil)
	T.eq(r.why, "wave-back")
	r = R.Decide(state({ active = true, ours = { { hp = 550 }, { hp = 300 } }, realFor = 0.2 }))
	T.eq(r.act, "back", "a creep above the dying line seen 0.2 s: keep backing (game 133 Necrophos t=254)")
	r = R.Decide(state({ active = true, ours = { { hp = 550 } } }))
	T.eq(r.act, "back", "first look at it (no realFor): keep backing")
	r = R.Decide(state({ active = true, ours = { { hp = 20 }, { hp = 30 } }, realFor = 9 }))
	T.eq(r.act, "back", "all dying: the old reading of a real wave does not end it")
	r = R.Decide(state({ ours = { { hp = 550 } } }))
	T.eq(r.why, "wave-back", "not backing off yet: no start")
end)

T.test("no wave: start lines at most every 3 s", function()
	local R = rules()
	T.eq(R.ShouldLogStart(100, nil), true)
	T.eq(R.ShouldLogStart(102.9, 100), false)
	T.eq(R.ShouldLogStart(103, 100), true)
end)

T.test("no wave: a losing wave with an enemy hero near counts as gone before the last creep dies (game 171)", function()
	local R = rules()
	local four = {
		{ dist = 450, acquire = 500 },
		{ dist = 500, acquire = 500 },
		{ dist = 650, acquire = 600 },
		{ dist = 700, acquire = 600 },
	}
	local r = R.Decide(state({ enemies = four, ours = { { hp = 300 }, { hp = 250 } } }))
	T.eq(r.act, "back", "2 of ours against 4 of theirs, a hero near: losing")
	T.eq(r.wave, "losing")
	T.eq(r.gone, true)
	r = R.Decide(state({ enemies = four, ours = { { hp = 300 }, { hp = 250 } }, guarded = false, wins = false }))
	T.eq(r.wave, "ours", "no enemy hero near: not losing (the creeps alone, the old rules)")
	T.eq(r.why, "wave-back")
	r = R.Decide(state({ enemies = four, ours = { { hp = 300 }, { hp = 250 }, { hp = 200 } } }))
	T.eq(r.why, "wave-back", "3 of ours: not losing")
	r = R.Decide(state({ ours = { { hp = 300 }, { hp = 250 } } }))
	T.eq(r.why, "wave-back", "2 against 2: not losing")
	r = R.Decide(state({ ours = { { hp = 300 } }, enemies = { four[1], four[2], four[3] } }))
	T.eq(r.wave, "losing", "1 against 3")
	T.eq(r.act, "back")
	T.eq(R.Losing(0, 5, true), false, "none of ours left is the old wave=none")
	T.eq(R.Losing(2, 3, true), false, "2 against 3 is not losing")
	T.eq(R.Losing(2, 4, true), true)
end)

T.test("no wave: two enemy heroes near a gone wave: walk to our tower, not hold (game 171)", function()
	local R = rules()
	local clearOut = { { dist = 560, acquire = 500 }, { dist = 700, acquire = 600 } }
	local r = R.Decide(state({ enemies = clearOut, heroes = 2 }))
	T.eq(r.act, "back", "out of the creeps' range but two heroes: back to the tower")
	T.eq(r.toTower, true)
	r = R.Decide(state({ enemies = clearOut, heroes = 1 }))
	T.eq(r.act, "hold", "one hero: the old hold")
	T.eq(r.toTower, false)
	r = R.Decide(state({ enemies = clearOut, heroes = 2, underTower = true }))
	T.eq(r.act, nil, "under our tower it ends")
	T.eq(r.why, "tower")
end)

T.test("no wave: a back-off that reached our tower holds behind it until our wave is back (game 176)", function()
	local R = rules()
	-- Start: gone at our tower, no fresh creep of ours near.
	T.eq(R.Hold({ active = false, start = true, towerUp = true, fresh = 0, time = 139 }), "start")
	T.eq(
		R.Hold({ active = false, start = false, towerUp = true, fresh = 0, time = 139 }),
		nil,
		"no back-off ended there"
	)
	T.eq(R.Hold({ active = false, start = true, towerUp = false, fresh = 0, time = 139 }), nil, "no tower: no hold")
	T.eq(R.Hold({ active = false, start = true, towerUp = true, fresh = 0, time = 601 }), nil, "after laning")
	-- Keep until our next wave is near, a creep of ours is with theirs, or time.
	T.eq(R.Hold({ active = true, since = 5, towerUp = true, fresh = 1, time = 150 }), "keep", "one fresh creep")
	local act, why = R.Hold({ active = true, since = 5, towerUp = true, fresh = R.HOLD_WAVE_MIN, time = 150 })
	T.eq(act, "end")
	T.eq(why, "wave")
	act, why = R.Hold({ active = true, since = 5, towerUp = true, fresh = 0, waveBack = true, time = 150 })
	T.eq(why, "creep")
	act, why = R.Hold({ active = true, since = R.HOLD_MAX, towerUp = true, fresh = 0, time = 175 })
	T.eq(why, "time")
	act, why = R.Hold({ active = true, since = 5, towerUp = false, fresh = 0, time = 150 })
	T.eq(why, "tower")
end)

T.test("no wave: the hold spot is behind the tower, toward our fountain", function()
	local R = rules()
	-- Radiant top T1 and fountain (approximate): the spot is HOLD_BEHIND from the tower, on the fountain side.
	local tower, fountain = { x = -6200, y = 1800 }, { x = -7100, y = -6600 }
	local spot = R.BehindTower(tower, fountain)
	local function dist(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
	end
	T.near(dist(spot, tower), R.HOLD_BEHIND, 0.5)
	T.ok(dist(spot, fountain) < dist(tower, fountain), "closer to our fountain than the tower")
	local same = R.BehindTower(tower, tower)
	T.eq(same.x, tower.x, "tower on the fountain: the tower itself")
end)

T.test("no wave: no enemy hero seen, the hold hugs the tower on its lane side (live game 179)", function()
	local R = rules()
	local function dist(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
	end
	-- Radiant mid T1 and fountain (approximate): the lane side is away from the fountain.
	local tower, fountain = { x = -1600, y = -1500 }, { x = -7100, y = -6600 }
	local spot, kind = R.HugSpot(tower, fountain, nil, nil)
	T.eq(kind, "hug")
	T.near(dist(spot, tower), R.HUG_DIST, 0.5)
	T.ok(dist(spot, fountain) > dist(tower, fountain), "on the lane side, not behind")
	-- A melee bot (no reach) hugs the tower even with a creep at it.
	local _, meleeKind = R.HugSpot(tower, fountain, { x = -1200, y = -1100 }, nil)
	T.eq(meleeKind, "hug")
end)

T.test("no wave: a ranged hold moves within reach of the creep the tower hits, at most 250 in front", function()
	local R = rules()
	local function dist(a, b)
		return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
	end
	-- Along the x axis: tower at 0, fountain at -5000, so "in front" is +x.
	local tower, fountain = { x = 0, y = 0 }, { x = -5000, y = 0 }
	-- A creep 500 beside the tower: the hug spot (150, 0) is 522 away, inside a 660 reach: no move.
	local spot, kind = R.HugSpot(tower, fountain, { x = 0, y = 500 }, 660)
	T.eq(kind, "lh-tower")
	T.near(spot.x, R.HUG_DIST, 0.5)
	-- A ranged creep 700 in front: the spot moves toward it but stops HUG_MAX_FRONT in front of the tower.
	spot = R.HugSpot(tower, fountain, { x = 700, y = 0 }, 400)
	T.near(spot.x, R.HUG_MAX_FRONT, 0.5)
	-- A creep 600 off to the side: the spot is within reach of it, still at most 250 in front.
	spot = R.HugSpot(tower, fountain, { x = 100, y = 800 }, 500)
	T.ok(dist(spot, { x = 100, y = 800 }) <= 500.5, "within reach")
	T.ok(spot.x <= R.HUG_MAX_FRONT + 0.5, "not past 250 in front")
end)

T.test(
	"no wave: a ranged hold aimed at our tower's own target reaches it at the tower's range edge (#386 item 40)",
	function()
		local R = rules()
		local function dist(a, b)
			return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
		end
		local tower, fountain = { x = 0, y = 0 }, { x = -5000, y = 0 }
		-- The tower's target can be 700 (its attack range) + the two hull radii out: 800, straight out or off to the side.
		for _, range in ipairs({ 400, 500, 550, 600 }) do
			local reach = range - R.HUG_REACH_PAD
			for _, angle in ipairs({ 0, 30, 60, 90 }) do
				local a = math.rad(angle)
				local creep = { x = 800 * math.cos(a), y = 800 * math.sin(a) }
				local spot, kind = R.HugSpot(tower, fountain, creep, reach, R.LH_TOWER_MAX_FRONT)
				T.eq(kind, "lh-tower")
				T.ok(
					dist(spot, creep) <= reach + 0.5,
					string.format("range %d, creep at %d degrees: %.0f from it", range, angle, dist(spot, creep))
				)
				T.ok(spot.x <= R.LH_TOWER_MAX_FRONT + 0.5, "not past LH_TOWER_MAX_FRONT in front")
				T.ok(spot.x < 700, "inside the tower's 700 attack range")
			end
		end
		-- The old cap (a creep hitting the tower, not its target) leaves a 500-range bot out of reach of a creep 800 out.
		local old = R.HugSpot(tower, fountain, { x = 800, y = 0 }, 450)
		T.ok(dist(old, { x = 800, y = 0 }) > 450, "250 in front is 550 from it")
	end
)

T.test("no wave: the hold aims at our tower's target first and logs the tower's shots (#386 item 40)", function()
	local src = T.read("bots/lib/systems/lane_no_wave.lua")
	T.ok(src:find("local function towerTarget(ourT1, enemyUnits)", 1, true) ~= nil, "towerTarget")
	T.ok(src:find('creep, tgt, maxFront = { x = loc.x, y = loc.y }, "tower", Rules.LH_TOWER_MAX_FRONT', 1, true) ~= nil)
	T.ok(src:find("tower-shot target=%s hp=%d dmg=%d spa=%.2f gap=%.2f err=%.2f", 1, true) ~= nil, "tower-shot line")
	T.ok(src:find("hold=%s tgt=%s toCreep=%d range=%d", 1, true) ~= nil, "no-wave-hold tgt= toCreep= range=")
end)

T.test(
	"no-wave hold: with an enemy hero seen, stand near the creep out of every hero's reach + 100 (live game 180)",
	function()
		local R = rules()
		local creep, fountain = { x = 0, y = 0 }, { x = -1000, y = 0 }
		-- Ranged (reach 660), an enemy Sniper (550, needs 650) past the creep: in range on our side of it.
		local spot = R.NearCreepSpot(creep, fountain, 660, { { x = 500, y = 0, range = 550 } })
		T.near(spot.x, -660, 0.01)
		T.near(spot.y, 0, 0.01)
		-- Melee: next to the creep, outside Mars's 150 + 100.
		spot = R.NearCreepSpot(creep, fountain, nil, { { x = 300, y = 0, range = 150 } })
		T.near(spot.x, -R.NEAR_MELEE, 0.01)
		-- No point within NEAR_OUT past the reach is out of his reach: none (the caller hugs the tower).
		T.eq(R.NearCreepSpot(creep, fountain, 660, { { x = -400, y = 0, range = 2000 } }), nil)
		T.eq(R.NearCreepSpot(nil, fountain, 660, {}), nil, "no creep")
		T.eq(R.OutOfReach(0, 0, { { x = 250, y = 0, range = 150 } }), false, "250 is not past 150 + 100")
		T.eq(R.OutOfReach(0, 0, { { x = 251, y = 0, range = 150 } }), true)
	end
)
