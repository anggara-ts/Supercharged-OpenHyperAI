-- bots/lib/systems/push_dive_rules.lua: no dive into five unseen enemies, and a pushing bot's chase of a lone hurt
-- enemy (#12, #333; maintainer decisions 2026-12-29 on the game 314 live notes).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/push_dive_rules")
end

T.test("push dive: five alive and 3 or more of them unaccounted for is a fog five", function()
	local R = rules()
	-- Made-up rows shaped like game 314's approach to Dire's mid T1 (831,847): the defenders 1300-1400 behind it, two
	-- unseen for about a minute (Bloodseeker and Puck: [SHy-FOGCAST] lastSeen=60-75), none in sight in the last 3 s.
	-- The one seen 4 s ago is accounted (FOG_ACCOUNTED_SECONDS 5), the other four are not.
	local near, away, unaccounted = R.FogCounts({
		{ ago = 68, dist = 1300 },
		{ ago = 62, dist = 1400 },
		{ ago = 9, dist = 1300 },
		{ ago = 4, dist = 1275 },
		{ ago = 12, dist = 2500 },
	})
	T.eq(near, 0, "seen near")
	T.eq(away, 0, "seen far")
	T.eq(unaccounted, 4, "unaccounted")
	local fog, why = R.FogFive({ alive = 5, total = 5, unaccounted = unaccounted, seenNear = near, away = away })
	T.eq(fog, true)
	T.eq(why, "fog-five")
end)

T.test("push dive: 2 seen near and 3 hidden gives up; 3 seen anywhere and 2 hidden does not", function()
	local R = rules()
	-- Game 314 t=820: `push-keep ... visible=2` (two in sight near the lane, three hidden): the refined rule
	-- (maintainer, #665: 3 or more unaccounted) fires on that think; the first rule ("none in sight") did not.
	local near, _, unaccounted =
		R.FogCounts({ { ago = 0, dist = 900 }, { ago = 0, dist = 1200 }, { ago = 60 }, {}, {} })
	T.eq(near, 2)
	T.eq(unaccounted, 3, "never seen and long unseen count")
	T.eq((R.FogFive({ alive = 5, total = 5, unaccounted = unaccounted, seenNear = near })), true)
	-- Three seen (one near, one 2500 away between the log radii, one 6000 away), two hidden: no give-up.
	local near3, away3, unaccounted3 =
		R.FogCounts({ { ago = 1, dist = 900 }, { ago = 1, dist = 2500 }, { ago = 2, dist = 6000 }, { ago = 30 }, {} })
	T.eq(near3, 1)
	T.eq(away3, 1, "only the 6000 one is away=")
	T.eq(unaccounted3, 2, "the 2000-3000 one is accounted too")
	T.eq(select(2, R.FogFive({ alive = 5, total = 5, unaccounted = unaccounted3 })), "seen")
	-- The boundary: exactly 3 fires, 2 does not; a sighting 5 s old is accounted, 5.5 s is not.
	T.eq((R.FogFive({ alive = 5, total = 5, unaccounted = 3 })), true)
	T.eq((R.FogFive({ alive = 5, total = 5, unaccounted = 2 })), false)
	T.eq(select(3, R.FogCounts({ { ago = 5, dist = 6000 }, { ago = 5.5, dist = 6000 } })), 1)
	-- Every bucket the log prints is accounted: seen within 5 s anywhere, dist unknown included.
	T.eq(select(3, R.FogCounts({ { ago = 3 }, { ago = 0, dist = 100 }, { ago = 5, dist = 9000 } })), 0)
	-- One dead (a kill window is another system's): no give-up even with 3 unaccounted.
	T.eq(select(2, R.FogFive({ alive = 4, total = 5, unaccounted = 3 })), "dead")
	-- Seen far but long ago, or between the radii: neither counts for the log.
	T.eq(select(2, R.FogCounts({ { ago = 8, dist = 6000 }, { ago = 1, dist = 2500 } })), 0)
end)

T.test("push dive: a dive is inside the tower's reach with no creep wave, outside a finish hold", function()
	local R = rules()
	-- Game 314 t=822-824: Magnus at 335 and Wisp at 520-601 from the T1 with 1 of their creeps there, then 0.
	T.eq((R.Dive({ dist = 335, range = 700, creeps = 1 })), true)
	T.eq((R.Dive({ dist = 1090, range = 700, creeps = 0 })), true, "inside range + margin")
	T.eq(select(2, R.Dive({ dist = 1200, range = 700, creeps = 0 })), "far")
	T.eq(select(2, R.Dive({ dist = 500, range = 700, creeps = 3 })), "creeps")
	T.eq(select(2, R.Dive({ dist = 500, range = 700, creeps = 0, finishing = true })), "finishing")
end)

T.test("push dive: a hurt bot skips a real push into a fog five", function()
	local R = rules()
	-- Game 314 t=802: Sniper's `strength-join ... desire=0.78 hp=0.49`.
	T.eq(R.HurtSkip(0.49, 0.78, true), true)
	T.eq(R.HurtSkip(0.72, 0.78, true), false, "Techies at 0.72 joins")
	T.eq(R.HurtSkip(0.49, 0.78, false), false, "enemies seen: not such a dive")
	T.eq(R.HurtSkip(0.49, 0.3, true), false, "no real push")
	T.eq(R.Cap(0.78), R.PUSH_CAP)
	T.eq(R.Cap(0.1), 0.1)
end)

T.test("push chase: a lone hurt enemy we kill first is chased, the read holds looser while it runs", function()
	local R = rules()
	-- Game 314 t=2248: Life Stealer at about 60% HP after Invoker's Cold Snap (hpLost=1516), 700-930 from Invoker with
	-- two allies by him (`snap ... allies=2`).
	local start = { hp = 1.0, targetHp = 0.55, others = 0, covered = false, toKill = 3.2, toDie = 9.0, dist = 930 }
	T.eq((R.ChaseStart(start)), true)
	local function with(over)
		local s = {}
		for k, v in pairs(start) do
			s[k] = v
		end
		for k, v in pairs(over) do
			s[k] = v
		end
		return s
	end
	T.eq(select(2, R.ChaseStart(with({ targetHp = 0.8 }))), "healthy")
	T.eq(select(2, R.ChaseStart(with({ hp = 0.35 }))), "low")
	T.eq(select(2, R.ChaseStart(with({ others = 1 }))), "others")
	T.eq(select(2, R.ChaseStart(with({ covered = true }))), "tower")
	T.eq(select(2, R.ChaseStart(with({ towerHit = true }))), "tower-hit")
	T.eq(select(2, R.ChaseKeep({ alive = true, seen = true, hp = 0.9, towerHit = true })), "tower-hit")
	T.eq(select(2, R.ChaseStart(with({ dist = 1500 }))), "far")
	T.eq(select(2, R.ChaseStart(with({ toKill = 6.5, toDie = 20 }))), "slow")
	T.eq(select(2, R.ChaseStart(with({ toKill = 4, toDie = 5 }))), "loses", "4 > 0.7 x 5")
	-- Running: 4 against 5 keeps (margin 1.0), so the swing that refused the start does not end it.
	local keep = { alive = true, seen = true, hp = 0.8, others = 0, toKill = 4, toDie = 5, dist = 1000, lasted = 3 }
	T.eq((R.ChaseKeep(keep)), true)
	keep.toKill = 5.5
	T.eq(select(2, R.ChaseKeep(keep)), "loses")
	T.eq(select(2, R.ChaseKeep({ alive = false })), "kill")
	T.eq(select(2, R.ChaseKeep({ alive = true, seen = false })), "unseen")
	T.eq(select(2, R.ChaseKeep({ alive = true, seen = true, hp = 0.2 })), "low")
	T.eq(select(2, R.ChaseKeep({ alive = true, seen = true, hp = 0.9, toKill = 1, toDie = 9, dist = 2000 })), "far")
	T.eq(
		select(2, R.ChaseKeep({ alive = true, seen = true, hp = 0.9, toKill = 1, toDie = 9, dist = 900, lasted = 11 })),
		"time"
	)
	T.near(R.Travel(930, 600, 330), 1.0, 1e-6, "330 to walk at 330")
	T.eq(R.Travel(400, 600, 330), 0)
end)

T.test("push chase: the bait case, no chase while 3 or more enemies are unaccounted for or a give-up runs", function()
	local R = rules()
	-- Maintainer, #665 issuecomment-8193583012. One hurt enemy seen in front of the tower (in sight now), the other
	-- four alive: three hidden (two long unseen, one never seen) and one seen 2 s ago across the map.
	local _, _, unaccounted = R.FogCounts({ { ago = 0, dist = 600 }, { ago = 40 }, { ago = 75 }, {}, { ago = 2 } })
	T.eq(unaccounted, 3)
	-- "others" counts only heroes seen near him in the last 3 s, so he reads as lone: only the gate refuses.
	local start = { hp = 1.0, targetHp = 0.4, others = 0, covered = false, toKill = 2.5, toDie = 9.0, dist = 800 }
	local function merge(base, over)
		local s = {}
		for k, v in pairs(base) do
			s[k] = v
		end
		for k, v in pairs(over) do
			s[k] = v
		end
		return s
	end
	local function with(over)
		return merge(start, over)
	end
	T.eq((R.ChaseStart(with({ unaccounted = unaccounted }))), false)
	T.eq(select(2, R.ChaseStart(with({ unaccounted = unaccounted }))), "unaccounted")
	-- One hidden (the others seen within 5 s anywhere): the chase is allowed.
	local _, _, oneHidden =
		R.FogCounts({ { ago = 0, dist = 600 }, { ago = 1 }, { ago = 4 }, { ago = 2 }, { ago = 30 } })
	T.eq(oneHidden, 1)
	T.eq((R.ChaseStart(with({ unaccounted = oneHidden }))), true)
	T.eq((R.ChaseStart(with({ unaccounted = 2 }))), true, "2 unaccounted is below the give-up's 3")
	-- The count needs no all-five-alive: 4 alive with 3 hidden still refuses (FogFive would say "dead").
	local _, _, fourAlive = R.FogCounts({ { ago = 0, dist = 600 }, { ago = 20 }, {}, { ago = 9 } })
	T.eq(select(2, R.ChaseStart(with({ unaccounted = fourAlive }))), "unaccounted")
	-- The team's give-up on the lane blocks the start; unaccounted reads first, so give-up lines have fewer than 3.
	T.eq(select(2, R.ChaseStart(with({ unaccounted = 1, giveUp = true }))), "give-up")
	T.eq(select(2, R.ChaseStart(with({ unaccounted = 3, giveUp = true }))), "unaccounted")
	T.eq(select(2, R.ChaseGate({})), "open", "no read: open")
	-- A running chase ends on either, and a kill still reads as a kill.
	local keep = { alive = true, seen = true, hp = 0.8, others = 0, toKill = 2, toDie = 9, dist = 800, lasted = 2 }
	T.eq((R.ChaseKeep(merge(keep, { unaccounted = 1 }))), true)
	T.eq(select(2, R.ChaseKeep(merge(keep, { unaccounted = 1, giveUp = true }))), "give-up")
	T.eq(select(2, R.ChaseKeep(merge(keep, { unaccounted = 3 }))), "unaccounted")
	T.eq(select(2, R.ChaseKeep({ alive = false, unaccounted = 4, giveUp = true })), "kill")
end)

T.test("push dive: a chase ends why=mode once another mode has the bot (game 326 t=1045)", function()
	local R = rules()
	-- Game 326: Dazzle's chase-start on Sniper (lane=2), and defend_tower_mid took him the same second; the chase stayed
	-- "running" 7.7 s with no cast, then read result=kill when the others had killed Sniper.
	T.eq(R.ChaseModeKept(BOT_MODE_PUSH_TOWER_MID, LANE_MID), true, "the push of its own lane keeps it")
	T.eq(R.ChaseModeKept(BOT_MODE_DEFEND_TOWER_MID, LANE_MID), false, "defend_tower_mid ends it")
	T.eq(R.ChaseModeKept(BOT_MODE_RETREAT, LANE_MID), false, "retreat ends it")
	T.eq(R.ChaseModeKept(BOT_MODE_PUSH_TOWER_TOP, LANE_MID), false, "the push of another lane ends it")
	T.eq(R.ChaseModeKept(BOT_MODE_PUSH_TOWER_TOP, LANE_TOP), true)
	T.eq(R.ChaseModeKept(BOT_MODE_PUSH_TOWER_BOT, LANE_BOT), true)
	T.eq(R.ChaseModeKept(nil, LANE_MID), false, "no mode read: ends")
	T.eq(R.ChaseModeKept(BOT_MODE_PUSH_TOWER_MID, 99), false, "no such lane")
end)
