-- bots/lib/systems/tp_cover_rules.lua: a support TPs to cover a core of ours chased near our tower (#228).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lion" })
	return require(GetScriptDirectory() .. "/lib/systems/tp_cover_rules")
end

local function helper(over)
	local h = {
		pos = 4,
		laning = true,
		hp = 0.9,
		enemyNear = false,
		retreating = false,
		partnerHit = false,
		dist = 6000,
	}
	for k, v in pairs(over or {}) do
		h[k] = v
	end
	return h
end

local function ally(over)
	local a = {
		pos = 1,
		enemies = 2,
		hp = 0.35,
		onIt = true,
		towerDist = 800,
		towardTower = false,
		enemyToTower = 600,
		ttd = 8,
		channel = 3,
		landToAlly = 600,
	}
	for k, v in pairs(over or {}) do
		a[k] = v
	end
	return a
end

T.test("tp cover: helper positions 3-5 in the laning phase, any but the carry after", function()
	local R = rules()
	T.eq(R.HelperPosOk(1, true), false)
	T.eq(R.HelperPosOk(2, true), false)
	T.eq(R.HelperPosOk(3, true), true)
	T.eq(R.HelperPosOk(5, true), true)
	T.eq(R.HelperPosOk(2, false), true)
	T.eq(R.HelperPosOk(1, false), false)
end)

T.test("tp cover: the helper's gates", function()
	local R = rules()
	T.eq(R.HelperBlock(helper()), nil)
	T.eq(R.HelperBlock(helper({ pos = 1 })), "pos")
	T.eq(R.HelperBlock(helper({ hp = 0.6 })), "hp")
	T.eq(R.HelperBlock(helper({ retreating = true })), "retreat")
	T.eq(R.HelperBlock(helper({ enemyNear = true })), "enemy-near")
	T.eq(R.HelperBlock(helper({ partnerHit = true })), "partner")
	T.eq(R.HelperBlock(helper({ dist = 2500 })), "walk")
	T.eq(R.HelperBlock(helper({ sinceLast = 30 })), "cooldown")
	T.eq(R.HelperBlock(helper({ sinceLast = 95 })), nil)
end)

T.test("tp cover: the lane partner is threatened when hit, low or with an enemy hero near (live game 178)", function()
	local R = rules()
	T.eq(R.PartnerThreatened({ hit = false, hp = 0.9, enemyNear = false }), false)
	T.eq(R.PartnerThreatened({ hit = true, hp = 0.9, enemyNear = false }), true)
	-- t=478: Wraith King at 31% HP with two enemy heroes on him.
	T.eq(R.PartnerThreatened({ hit = false, hp = 0.31, enemyNear = true }), true)
	T.eq(R.PartnerThreatened({ hit = false, hp = 0.9, enemyNear = true }), true)
end)

T.test("tp cover: only an ally under 40% HP with an enemy hero on it (maintainer, live game 178)", function()
	local R = rules()
	-- t=481: Mars at 76% HP, ttd 53.6 s, far from his tower.
	T.eq(R.AllyBlock(ally({ hp = 0.76, ttd = 53.6, towerDist = 1400 })), "safe")
	T.eq(R.AllyBlock(ally({ hp = 0.45 })), "safe")
	T.eq(R.AllyBlock(ally({ hp = 0.35, onIt = false })), "safe")
	-- Under 40%, the enemy 600 from our tower: cover.
	T.eq(R.AllyBlock(ally({ hp = 0.35, enemyToTower = 600 })), nil)
end)

T.test("tp cover: near our tower, or running to it", function()
	local R = rules()
	T.eq(R.AllyBlock(ally({ towerDist = 1200 })), nil)
	T.eq(R.AllyBlock(ally({ towerDist = 1700, towardTower = true })), nil)
	T.eq(R.AllyBlock(ally({ towerDist = 1700, towardTower = false })), "forward")
	T.eq(R.AllyBlock(ally({ towerDist = 1900, towardTower = true })), "forward")
end)

T.test("tp cover: the chasing enemy has to be overcommitted at our tower", function()
	local R = rules()
	-- The enemy 1500 in front of our tower: not committed.
	T.eq(R.AllyBlock(ally({ hp = 0.35, enemyToTower = 1500 })), "not-committed")
	T.eq(R.AllyBlock(ally({ enemyToTower = 1000 })), nil)
	T.eq(R.AllyBlock(ally({ enemyToTower = 1001 })), "not-committed")
end)

T.test("tp cover: the result line runs from the arrival, or says cancelled", function()
	local R = rules()
	local c = { castAt = 100 }
	T.eq(R.ResultStep(c, 101, 9000), nil)
	T.eq(R.ResultStep(c, 103.5, 500), "arrived")
	c.arrivedAt = 103.5
	T.eq(R.ResultStep(c, 110, 300), nil)
	T.eq(R.ResultStep(c, 111.5, 300), "result")
	local held = { castAt = 200 }
	T.eq(R.ResultStep(held, 207, 9000), "cancelled")
end)

T.test("tp cover: engaged by an attacker or a recent hero hit", function()
	local R = rules()
	T.eq(R.Engaged(1, false), true)
	T.eq(R.Engaged(0, true), true)
	T.eq(R.Engaged(0, false), false)
end)

T.test("tp cover: the ally's gates (core, 1-2 enemies, near or toward our tower, lives past the channel)", function()
	local R = rules()
	T.eq(R.AllyBlock(ally()), nil)
	T.eq(R.AllyBlock(ally({ pos = 4 })), "not-core")
	T.eq(R.AllyBlock(ally({ enemies = 0 })), "no-enemy")
	T.eq(R.AllyBlock(ally({ enemies = 3 })), "outnumbered")
	T.eq(R.AllyBlock(ally({ towerDist = 1500 })), "forward")
	T.eq(R.AllyBlock(ally({ towerDist = 1500, towardTower = true })), nil)
	local unknown = ally()
	unknown.ttd = nil
	T.eq(R.AllyBlock(unknown), "ttd-unknown")
	T.eq(R.AllyBlock(ally({ ttd = 4 })), "late")
	T.eq(R.AllyBlock(ally({ ttd = 4.5 })), nil)
	T.eq(R.AllyBlock(ally({ landToAlly = 1600 })), "land-far")
end)

T.test("tp cover: a position 3 helper waits for a support a moment", function()
	local R = rules()
	T.eq(R.PosReady(4, 0), true)
	T.eq(R.PosReady(3, 0.2), false)
	T.eq(R.PosReady(3, 0.7), true)
end)

T.test("tp cover: time to die from the average HP loss over a second or more", function()
	local R = rules()
	local s = nil
	s = R.HpSample(s, 10.0, 600)
	T.eq(R.TimeToDie(s, 10.0, 600), nil, "no sample old enough")
	s = R.HpSample(s, 10.5, 550)
	s = R.HpSample(s, 11.0, 500)
	-- 100 HP lost in 1 s: 500 HP left lasts 5 s.
	T.near(R.TimeToDie(s, 11.0, 500), 5, 0.01)
	-- No loss: never dies at this rate.
	local flat = R.HpSample(R.HpSample(nil, 20, 400), 21.2, 400)
	T.eq(R.TimeToDie(flat, 21.2, 400), math.huge)
	-- Old samples drop out after SAMPLE_KEEP.
	s = R.HpSample(s, 14.0, 500)
	T.ok(s[1].t >= 14.0 - R.SAMPLE_KEEP - 1e-6, "old samples dropped")
end)
