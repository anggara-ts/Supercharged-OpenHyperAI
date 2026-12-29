-- bots/lib/systems/push_dive_rules.lua: no dive into five unseen enemies, and a pushing bot's chase of a lone hurt
-- enemy (#12, #333; maintainer decisions 2026-12-29 on the game 314 live notes).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/push_dive_rules")
end

T.test("push dive: five alive and none seen near the tower is a fog five", function()
	local R = rules()
	-- Made-up rows shaped like game 314's approach to Dire's mid T1 (831,847): the defenders 1300-1400 behind it, two
	-- unseen for about a minute (Bloodseeker and Puck: [SHy-FOGCAST] lastSeen=60-75), none in sight in the last 3 s.
	-- (The real thinks of t=816-829 had Earthshaker or Life Stealer in sight at times: see the next test.)
	local near, away = R.FogCounts({
		{ ago = 68, dist = 1300 },
		{ ago = 62, dist = 1400 },
		{ ago = 9, dist = 1300 },
		{ ago = 4, dist = 1275 },
		{ ago = 12, dist = 2500 },
	})
	T.eq(near, 0, "seen near")
	T.eq(away, 0, "seen far")
	local fog, why = R.FogFive({ alive = 5, total = 5, seenNear = near, away = away })
	T.eq(fog, true)
	T.eq(why, "fog-five")
end)

T.test("push dive: one enemy seen at the tower, or one dead, is no fog five; one seen far away is", function()
	local R = rules()
	-- Game 314 t=820: `push-keep ... visible=2` (two in sight near the lane): the decided rule ("none in sight") does not
	-- fire on that think.
	local near = R.FogCounts({ { ago = 0, dist = 900 }, { ago = 0, dist = 1200 }, { ago = 60 }, {}, {} })
	T.eq(near, 2)
	T.eq((R.FogFive({ alive = 5, total = 5, seenNear = near, away = 0 })), false)
	T.eq(select(2, R.FogFive({ alive = 5, total = 5, seenNear = 1, away = 0 })), "seen")
	-- One seen 6000 away 2 s ago: counted for the log (away=), no exception to the decided rule.
	local _, away = R.FogCounts({ { ago = 2, dist = 6000 } })
	T.eq(away, 1)
	T.eq(select(2, R.FogFive({ alive = 5, total = 5, seenNear = 0, away = away })), "fog-five")
	-- One dead (a kill window is another system's).
	T.eq(select(2, R.FogFive({ alive = 4, total = 5, seenNear = 0, away = 0 })), "dead")
	-- Seen far but long ago, or between the radii: neither count.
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
