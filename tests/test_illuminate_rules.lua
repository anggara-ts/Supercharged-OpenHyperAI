-- bots/lib/systems/illuminate_rules.lua: Keeper of the Light's Illuminate and Spirit Form rules (#378).
-- Datafeed hero 90 (7.42): Illuminate range 1550, radius 400, speed 900, max_channel_time 3; Spirit Form mana
-- 75/125/175, Illuminate mana 100/125/150/175.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_keeper_of_the_light" })
	return require(GetScriptDirectory() .. "/lib/systems/illuminate_rules")
end

T.test("illuminate: Spirit Form for a fight with two enemy heroes near", function()
	local R = rules()
	local s = {
		enemies = 2,
		fight = true,
		pushDefend = false,
		laneCreeps = 0,
		mana = 400,
		maxMana = 800,
		spiritCost = 75,
		illuminateCost = 125,
	}
	T.eq(R.SpiritFormWhy(s), "fight", "2 heroes and a fight")
	s.enemies = 1
	T.eq(R.SpiritFormWhy(s), nil, "one hero is not a fight for Spirit Form")
	s.enemies, s.fight = 3, false
	T.eq(R.SpiritFormWhy(s), nil, "heroes near but no fight, defend or push")
	s.fight, s.mana = true, 150
	T.eq(R.SpiritFormWhy(s), nil, "mana for one Illuminate is kept after the cast (150 - 75 < 125)")
end)

T.test("illuminate: Spirit Form for a push or defend wave clear when mana allows", function()
	local R = rules()
	local s = {
		enemies = 0,
		fight = true,
		pushDefend = true,
		laneCreeps = 4,
		mana = 600,
		maxMana = 1000,
		spiritCost = 125,
		illuminateCost = 150,
	}
	T.eq(R.SpiritFormWhy(s), "wave", "4 creeps, 47.5% mana after the cast")
	s.laneCreeps = 3
	T.eq(R.SpiritFormWhy(s), nil, "3 creeps are not worth it")
	s.laneCreeps, s.mana = 5, 500
	T.eq(R.SpiritFormWhy(s), nil, "37.5% mana after the cast is under the 40% floor")
	s.pushDefend = false
	s.mana = 900
	T.eq(R.SpiritFormWhy(s), nil, "creeps but no push or defend")
end)

T.test("illuminate: a wave clear aims where a marching wave will be", function()
	local R = rules()
	local origin = { x = 0, y = 0 }
	-- Four creeps 900-1000 out along +x, marching up along +y by 600 before the wave reaches them.
	local units = {}
	for i = 0, 3 do
		local x = 900 + i * 40
		units[#units + 1] = { now = { x = x, y = 0 }, later = { x = x, y = 600 } }
	end
	local aim, later, score = R.BestWaveAim(units, origin, 1550, 400)
	T.ok(aim ~= nil, "an aim")
	T.eq(later, 4, "all four covered where they will be")
	T.eq(score, 8, "and where they are now")
	-- A wave walking straight at Keeper, predicted past him: aimed at the creeps where they are, never behind him.
	local coming = {}
	for i = 0, 3 do
		local x = 600 + i * 40
		coming[#coming + 1] = { now = { x = x, y = 0 }, later = { x = x - 1300, y = 0 } }
	end
	local comingAim, _, _, comingNow = R.BestWaveAim(coming, origin, 1550, 400)
	T.ok(comingAim.x > 0, "aimed forward, at the wave")
	T.eq(comingNow, 4, "all four covered where they are now")
	-- Standing creeps: now and later are the same point.
	local still = { { now = { x = 500, y = 0 }, later = { x = 500, y = 0 } } }
	local _, laterStill = R.BestWaveAim(still, origin, 1550, 400)
	T.eq(laterStill, 1, "a creep standing still")
	T.eq(
		R.BestWaveAim({ { now = { x = 3000, y = 0 }, later = { x = 3000, y = 0 } } }, origin, 1550, 400),
		nil,
		"out of reach"
	)
end)

T.test("illuminate: damage so far follows the channel", function()
	local R = rules()
	T.near(R.DamageSoFar(1.5, 3, 400), 200, 1e-9, "half the channel")
	T.near(R.DamageSoFar(5, 3, 400), 400, 1e-9, "capped at the total")
	T.near(R.DamageSoFar(-1, 3, 400), 0, 1e-9, "not before the start")
end)

T.test("illuminate: a wave clear releases once half the creeps die to it", function()
	local R = rules()
	local s = { elapsed = 1.2, maxChannel = 3, inPath = 4, kills = 1, leavingSoon = 0 }
	T.eq(R.WaveReleaseWhy(s), nil, "1 of 4: keep charging")
	s.kills = 2
	T.eq(R.WaveReleaseWhy(s), "kills", "2 of 4")
	s.kills, s.leavingSoon = 0, 3
	T.eq(R.WaveReleaseWhy(s), "leaving", "3 of 4 about to walk out")
	s.leavingSoon = 2
	T.eq(R.WaveReleaseWhy(s), nil, "half leaving is not most")
	T.eq(R.WaveReleaseWhy({ elapsed = 0.6, maxChannel = 3, inPath = 0, kills = 0, leavingSoon = 0 }), "empty", "empty")
	T.eq(R.WaveReleaseWhy({ elapsed = 0.2, maxChannel = 3, inPath = 0, kills = 0, leavingSoon = 0 }), nil, "too soon")
	T.eq(
		R.WaveReleaseWhy({ elapsed = 1, maxChannel = 3, inPath = 0, kills = 0, leavingSoon = 0, coming = 3 }),
		nil,
		"a marching wave still walking into the path"
	)
	T.eq(
		R.WaveReleaseWhy({ elapsed = 2.95, maxChannel = 3, inPath = 4, kills = 4, leavingSoon = 0 }),
		nil,
		"ends anyway"
	)
end)

T.test("illuminate: an engage wave charges at least a second unless it kills", function()
	local R = rules()
	local s = {
		elapsed = 0.3,
		maxChannel = 3,
		valid = true,
		killable = false,
		sideSoon = 380,
		alongSoon = 900,
		radius = 400,
		length = 1550,
	}
	T.eq(R.EngageReleaseWhy(s), nil, "at the edge after 0.3s: keep charging")
	s.killable = true
	T.eq(R.EngageReleaseWhy(s), "kill", "a kill goes at once")
	s.killable, s.elapsed = false, 1.2
	T.eq(R.EngageReleaseWhy(s), "leaving", "about to step out of the path after 1.2s")
	s.sideSoon = 200
	T.eq(R.EngageReleaseWhy(s), nil, "still well inside")
	s.alongSoon = 1600
	T.eq(R.EngageReleaseWhy(s), "leaving", "past the end of the wave")
	s.alongSoon, s.valid = 900, false
	T.eq(R.EngageReleaseWhy(s), "gone", "the target died or vanished")
end)

T.test("illuminate: base defend only near our base and with no enemy hero close", function()
	local R = rules()
	local s = { defending = true, retreating = false, baseDist = 9000, closest = 900, spirit = false }
	T.ok(R.BaseDefendOn(s), "a defend anywhere")
	s.closest = 500
	T.ok(not R.BaseDefendOn(s), "an enemy hero 500 from Keeper: no channel")
	s.spirit = true
	T.ok(R.BaseDefendOn(s), "in Spirit Form the spirit channels")
	s = { defending = false, retreating = true, baseDist = 2000, closest = 1000, spirit = false }
	T.ok(R.BaseDefendOn(s), "a retreat at our high ground")
	s.baseDist = 4000
	T.ok(not R.BaseDefendOn(s), "a retreat far from our base")
	s.retreating = false
	s.baseDist = 1000
	T.ok(not R.BaseDefendOn(s), "neither defending nor retreating")
end)

T.test("illuminate: base defend aims through the most heroes, creeps break the tie", function()
	local R = rules()
	local origin = { x = 0, y = 0 }
	local heroes = { { x = 1000, y = 0 }, { x = 1200, y = 200 }, { x = 0, y = 1000 } }
	local aim, inHeroes = R.BestHeroAim(heroes, {}, origin, 1550, 400, 2)
	T.ok(aim ~= nil and aim.x > 900, "aimed along +x")
	T.eq(inHeroes, 2, "two heroes in one path")
	T.eq(
		R.BestHeroAim({ { x = 1000, y = 0 }, { x = 0, y = 1000 } }, {}, origin, 1550, 400, 2),
		nil,
		"no two in one path"
	)
	-- One hero on each side; three creeps behind the one along -x.
	local creeps = { { x = -900, y = 0 }, { x = -1000, y = 50 }, { x = -1100, y = 0 } }
	local tieAim = R.BestHeroAim({ { x = 800, y = 0 }, { x = -800, y = 0 } }, creeps, origin, 1550, 400, 1)
	T.ok(tieAim.x < 0, "the creeps break the tie")
	T.eq(R.GroupReleaseWhy({ elapsed = 0.5, maxChannel = 3, inPath = 2, kills = 0, leavingSoon = 2 }), nil, "too soon")
	T.eq(
		R.GroupReleaseWhy({ elapsed = 1.2, maxChannel = 3, inPath = 2, kills = 0, leavingSoon = 2 }),
		"leaving",
		"leaving"
	)
	T.eq(
		R.GroupReleaseWhy({ elapsed = 0.5, maxChannel = 3, inPath = 2, kills = 1, leavingSoon = 0 }),
		"kills",
		"a kill"
	)
end)

T.test("illuminate: danger releases the channel and drops the hold", function()
	local R = rules()
	-- Game 122 t=933-938: cast at 0.99 HP, three heroes on him, 0.07 at t=938 (about 0.23 HP ratio a second).
	T.eq(R.ChannelLeft(nil, 934, 3), 3, "not started: the whole channel")
	T.near(R.ChannelLeft(933.5, 935, 3), 1.5, 1e-6, "1.5s of the channel left")
	T.eq(R.ChannelLeft(930, 935, 3), 0, "over")
	local s = { heroHit = true, hp = 0.75, ttd = 3.3, drops = 3, remaining = 2.0 }
	T.eq(R.DangerWhy(s), nil, "0.75 HP, dies in 3.3s, 2s left: keep charging")
	s.hp, s.ttd, s.remaining = 0.45, 2.0, 0.5
	T.eq(R.DangerWhy(s), "hp", "under half HP with heroes on him")
	-- A burst: 0.9 -> 0.6 in half a second, about 1s to die with 2.5s of channel left.
	s.hp, s.ttd, s.remaining = 0.6, 1.0, 2.5
	T.eq(R.DangerWhy(s), "ttd", "dies before the channel ends")
	s.drops = 1
	T.eq(R.DangerWhy(s), nil, "one nuke at 0.6 HP is not yet a death")
	s.drops, s.heroHit = 3, false
	T.eq(R.DangerWhy(s), nil, "no enemy hero hit him (creeps, a tower)")
	s.heroHit, s.hp, s.ttd = true, 0.8, nil
	T.eq(R.DangerWhy(s), nil, "not losing HP")
	s.hp = 0.3
	T.eq(R.DangerWhy(s), "hp", "under half HP and hit: no HP sample needed")
end)

T.test("illuminate: a TP he would die in is cut, one that lands first is kept (game 240)", function()
	local R = rules()
	-- Game 240 t=2782: three heroes on him in a TP for Roshan, 0.95 -> 0.56 in about a second (ttd about 1.4s).
	local s = { heroHit = true, ttd = 1.4, drops = 3, tpLeft = 2.5 }
	T.eq(R.TpAbortWhy(s), "ttd", "dies before the TP lands")
	s.tpLeft = 1.0
	T.eq(R.TpAbortWhy(s), nil, "the TP lands first: keep it")
	s.tpLeft, s.drops = 2.5, 1
	T.eq(R.TpAbortWhy(s), nil, "one nuke is not yet a death")
	s.drops, s.heroHit = 3, false
	T.eq(R.TpAbortWhy(s), nil, "no enemy hero hit him (creeps, a tower)")
	s.heroHit, s.ttd = true, nil
	T.eq(R.TpAbortWhy(s), nil, "not losing HP")
	s.ttd, s.tpLeft = 1.4, 0
	T.eq(R.TpAbortWhy(s), nil, "no TP time read: keep")
	s.tpLeft = -2
	T.eq(R.TpAbortWhy(s), nil, "a negative read is unknown: keep")
	-- A TP home at low HP that lands in time: the Illuminate rule would drop it, the TP rule keeps it.
	s = { heroHit = true, enemyNear = true, hp = 0.15, ttd = 3.0, drops = 2, tpLeft = 1.5, remaining = 1.5 }
	T.ok(R.DangerWhy(s) ~= nil, "DangerWhy (hp, low-near) would drop it")
	T.eq(R.TpAbortWhy(s), nil, "low HP with an enemy near, the TP lands first: keep")
	s.ttd = 1.6
	T.eq(R.TpAbortWhy(s), nil, "no margin: he would die 0.1s after it lands, keep")
end)

T.test("illuminate: no TP cut while moving costs HP (game 243, Rupture)", function()
	local R = rules()
	-- Game 243 t=2410: Bloodseeker on him under Rupture, ttd 0.8, TP left 1.1, 3 drops; the TP landed at 0.06 HP.
	local s = { heroHit = true, ttd = 0.8, drops = 3, tpLeft = 1.1, moveCosts = true }
	local why, skipWhy = R.TpAbortWhy(s)
	T.eq(why, nil, "t=2410: Rupture on him, keep the TP")
	T.eq(skipWhy, "move-costs", "t=2410: the skip says why")
	-- t=3817: the ttd came from the HP he lost walking under Rupture (no enemy hero within 1200, hp 0.84).
	s = { heroHit = true, ttd = 2.4, drops = 2, tpLeft = 2.8, moveCosts = true }
	why, skipWhy = R.TpAbortWhy(s)
	T.eq(why, nil, "t=3817: Rupture on him, keep the TP")
	T.eq(skipWhy, "move-costs", "t=3817: the skip says why")
	s.moveCosts = false
	T.eq(R.TpAbortWhy(s), "ttd", "the same numbers without Rupture: cut")
	s.tpLeft, s.moveCosts = 2.0, true
	why, skipWhy = R.TpAbortWhy(s)
	T.eq(skipWhy, nil, "the TP lands first: no skip line either")
end)

T.test("illuminate: low HP with an enemy near, and spirit heals (game 133)", function()
	local R = rules()
	-- t=2467: 0.14 HP, retreat, visage and shadow_demon near, no hit in the last second.
	local s = { heroHit = false, enemyNear = true, hp = 0.14, ttd = nil, drops = 0, remaining = 3 }
	T.eq(R.DangerWhy(s), "low-near", "0.14 HP with an enemy near drops the hold without a hit")
	s.enemyNear = false
	T.eq(R.DangerWhy(s), nil, "no enemy near: no danger")
	s.enemyNear, s.hp = true, 0.3
	T.eq(R.DangerWhy(s), nil, "0.3 HP, no hit: not low enough")
	T.eq(R.SpiritHealSkipWhy({ hp = 0.14, enemyNear = true, retreat = true }), "low-near", "game 133 t=2467")
	T.eq(R.SpiritHealSkipWhy({ hp = 0.35, enemyNear = false, retreat = true }), "retreat", "retreat under 0.4")
	T.eq(R.SpiritHealSkipWhy({ hp = 0.35, enemyNear = true, retreat = false }), nil, "0.35 with no retreat: heal")
	T.eq(R.SpiritHealSkipWhy({ hp = 0.9, enemyNear = true, retreat = true }), nil, "healthy: heal")
end)

T.test("illuminate: a cast checks what its release checks (game 130)", function()
	local R = rules()
	T.ok(R.CAST_HIT_WINDOW > 1.0, "the cast looks back further than the release's last second")
	-- Game 130 t=3670-3671: hit at 0.35 HP, the next hit came after the 1s window lapsed. Over 2s it is still a hit.
	local s = { castWhy = "wave", heroHit = true, hp = 0.35, ttd = 17.4, drops = 2, remaining = 3 }
	local why, dangerWhy = R.CastSkipWhy(s)
	T.eq(why, "danger", "a wave under half HP with heroes on him")
	T.eq(dangerWhy, "hp", "the danger why comes along")
	s.hp = 0.9
	T.eq(R.CastSkipWhy(s), nil, "a wave at 0.9 HP: only lane harass releases on a plain hit")
	s.castWhy = "lane-harass"
	T.eq(R.CastSkipWhy(s), "hit", "game 130 t=146, 374, 490: lane harass hit before the cast")
	s.heroHit = false
	T.eq(R.CastSkipWhy(s), nil, "not hit: cast")
	-- The release's hit window never reaches back past the cast.
	T.eq(R.ReleaseHitWindow(nil), nil, "not started")
	T.eq(R.ReleaseHitWindow(0), nil, "the cast frame itself")
	T.near(R.ReleaseHitWindow(0.4), 0.4, 1e-6, "0.4s in: only the hits since the cast")
	T.eq(R.ReleaseHitWindow(2.5), 1.0, "later: the last second")
end)

T.test("illuminate: a held cast waits for the hold, then goes", function()
	local R = rules()
	T.eq(R.HoldStep(false, 0.1, 0.4), "wait", "Valve's mode, just asked")
	T.eq(R.HoldStep(true, 0.1, 0.4), "cast", "the hold is on")
	T.eq(R.HoldStep(false, 0.4, 0.4), "cast", "waited long enough: cast anyway")
	T.eq(R.HoldStep(false, 0.8, 0.4), "drop", "too old")
end)

T.test("illuminate: lane harass needs a safe spot, HP and mana", function()
	local R = rules()
	local s = {
		targetDist = 1300,
		hp = 0.9,
		margin = 200,
		underTower = false,
		mana = 400,
		maxMana = 500,
		cost = 100,
		keepCost = 125,
	}
	T.eq(R.LaneHarassOn(s), true, "safe, high mana")
	s.targetDist = 1500
	T.eq(R.LaneHarassOn(s), false, "too far")
	s.targetDist = 1300
	s.margin = 0
	T.eq(R.LaneHarassOn(s), false, "an enemy hero can reach him")
	s.margin = 200
	s.underTower = true
	T.eq(R.LaneHarassOn(s), false, "under an enemy tower")
	s.underTower = false
	s.hp = 0.4
	T.eq(R.LaneHarassOn(s), false, "low HP")
	s.hp = 0.9
	s.mana, s.cost = 300, 100
	T.eq(R.LaneHarassOn(s), true, "mana after 0.4 of max, enough for the others")
	s.mana = 250
	T.eq(R.LaneHarassOn(s), false, "mana after under 0.35")
	s.mana, s.keepCost = 600, 550
	s.maxMana = 800
	T.eq(R.LaneHarassOn(s), false, "not enough left for Blinding Light and Chakra")
	-- Game 130: a hero hit him just before; the release's hit rule would end the channel at once.
	s.mana, s.keepCost, s.maxMana = 400, 125, 500
	T.eq(R.LaneHarassOn(s), true, "back on")
	s.heroHit = true
	local on, why = R.LaneHarassOn(s)
	T.eq(on, false, "hit just before the cast")
	T.eq(why, "hit", "named, for the illuminate-skip line")
	s.margin = 0
	on, why = R.LaneHarassOn(s)
	T.eq(why, nil, "another rule stops it first: no hit skip line")
end)

T.test("illuminate: lane harass charges the full channel unless the target leaves or dies", function()
	local R = rules()
	local s = { elapsed = 1.0, maxChannel = 3, engageWhy = nil }
	T.eq(R.LaneHarassReleaseWhy(s), nil, "safe: keep charging, the damage grows")
	s.elapsed = 2.5
	T.eq(R.LaneHarassReleaseWhy(s), nil, "still no early release")
	s.elapsed, s.engageWhy = 0.4, "kill"
	T.eq(R.LaneHarassReleaseWhy(s), "kill", "the damage so far kills him")
	s.elapsed, s.engageWhy = 1.5, "leaving"
	T.eq(R.LaneHarassReleaseWhy(s), "leaving", "out of the path when the wave arrives")
	s.elapsed = 2.95
	T.eq(R.LaneHarassReleaseWhy(s), nil, "the channel ends by itself")
end)

T.test("illuminate: a lane harass whose hero leaves turns into a wave clear on the creeps in its path", function()
	local R = rules()
	-- Game 335, 12:53: the hero leaves at 1.0s with 4 enemy creeps in the path; the wave rule says keep charging.
	local s = { elapsed = 1.0, maxChannel = 3, engageWhy = "leaving", creepsInPath = 4, waveWhy = nil }
	local why, switchNow = R.LaneHarassReleaseWhy(s)
	T.eq(why, nil, "creeps still in the path: keep charging")
	T.eq(switchNow, true, "it turns into a wave clear now")
	s.waveWhy = "kills"
	why, switchNow = R.LaneHarassReleaseWhy(s)
	T.eq(why, "kills", "the wave rule may release at the switch")
	T.eq(switchNow, true, "still named as the switch")
	-- Once turned, the wave rule decides, whatever the hero does.
	s.switched, s.waveWhy, s.engageWhy, s.elapsed = true, nil, nil, 2.0
	why, switchNow = R.LaneHarassReleaseWhy(s)
	T.eq(why, nil, "switched: the full charge")
	T.eq(switchNow, nil, "no second switch")
	s.waveWhy = "empty"
	T.eq(R.LaneHarassReleaseWhy(s), "empty", "switched: the creeps are gone")
	s.engageWhy, s.waveWhy = "kill", nil
	T.eq(R.LaneHarassReleaseWhy(s), "kill", "the hero kill still releases at once")
	s.elapsed = 2.95
	T.eq(R.LaneHarassReleaseWhy(s), nil, "the channel ends by itself")
	-- No creeps of the cast in the path: the old release.
	s = { elapsed = 1.2, maxChannel = 3, engageWhy = "leaving", creepsInPath = 0, waveWhy = "empty" }
	why, switchNow = R.LaneHarassReleaseWhy(s)
	T.eq(why, "leaving", "no creeps: released when the hero leaves")
	T.eq(switchNow, nil, "no switch")
	-- A target that died or vanished switches too (maintainer 2026-12-30: a hero walking back in is still hit).
	s = { elapsed = 1.2, maxChannel = 3, engageWhy = "gone", creepsInPath = 3, waveWhy = nil }
	why, switchNow = R.LaneHarassReleaseWhy(s)
	T.eq(why, nil, "gone with creeps in the path: keep charging for them")
	T.eq(switchNow, true, "gone: it turns into a wave clear now")
	s.creepsInPath = 0
	why, switchNow = R.LaneHarassReleaseWhy(s)
	T.eq(why, "gone", "gone and no creeps: released as before")
	T.eq(switchNow, nil, "gone and no creeps: no switch")
end)

T.test("illuminate: the switch line names why the hero part ended", function()
	local R = rules()
	T.eq(R.SwitchCause("leaving", true), "leaving", "walked out of the path")
	T.eq(R.SwitchCause("gone", false), "dead", "the target died")
	T.eq(R.SwitchCause("gone", true), "unseen", "alive but out of sight")
	T.eq(R.SwitchCause(nil, true), nil, "no switch cause")
end)

T.test("illuminate: a defend looks for the wave up to its reach, a push keeps 1200", function()
	local R = rules()
	T.eq(R.WaveSearchRange(false), 1200, "push, lane, farm")
	T.eq(R.WaveSearchRange(true), 1600, "defend")
	T.ok(R.WaveSearchRange(true) <= 1550 + 400, "inside the wave's reach (range + radius)")
	local origin = { x = 0, y = 0 }
	local creeps = { { x = 1500, y = 0 }, { x = 1450, y = 60 }, { x = 1520, y = -60 } }
	T.eq(R.CountInWave(creeps, origin, { x = 1500, y = 0 }, 1550, 400), 3, "a wave 1500 out is in the path")
end)
