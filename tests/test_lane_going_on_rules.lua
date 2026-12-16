-- bots/lib/systems/lane_going_on_rules.lua: the laning mode hands a lane hero to the attack mode only when the chase is
-- won (#469, game 183 0:48-0:56: Crystal Maiden and Wraith King chased MudBot's half-HP Mars past our wave and lost).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_crystal_maiden" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_going_on_rules")
end

-- A won chase: full HP, 2v1, we kill in 5 s, they kill us in 20 s, no tower.
local function facts(extra)
	local s = {
		hp = 0.9,
		targetHp = 0.5,
		ours = 2,
		theirs = 1,
		ourDamage = 300,
		theirDamage = 150,
		targetHealth = 300,
		health = 600,
		targetNearTower = false,
	}
	for key, value in pairs(extra or {}) do
		s[key] = value
	end
	return s
end

T.test("going-on: a won chase hands over to the attack mode", function()
	local R = rules()
	local allow, why = R.Decide(facts())
	T.eq(allow, true)
	T.eq(why, nil)
end)

T.test("going-on: game 183 0:50, Crystal Maiden at 62% vs Mars at 58%, losing the race: laning keeps her", function()
	local R = rules()
	-- duel-lane-stay hp=0.62 targetHp=0.66 toKill=15.2 toDie=11.7; 2v2 with Mars and Lion.
	local allow, why = R.Decide(facts({
		hp = 0.62,
		targetHp = 0.58,
		ours = 2,
		theirs = 2,
		targetHealth = 500,
		ourDamage = 500 / 15.2 * 5,
		health = 370,
		theirDamage = 370 / 11.7 * 5,
	}))
	T.eq(allow, false)
	T.eq(why, "hp", "62% is not 10% above 58%")
	-- The same race with her 12% ahead on HP: the duel still keeps her laning.
	allow, why = R.Decide(facts({
		hp = 0.62,
		targetHp = 0.5,
		ours = 2,
		theirs = 2,
		targetHealth = 500,
		ourDamage = 500 / 15.2 * 5,
		health = 370,
		theirDamage = 370 / 11.7 * 5,
	}))
	T.eq(allow, false)
	T.eq(why, "duel")
end)

T.test("going-on: our HP too low or not ahead of the target's", function()
	local R = rules()
	T.eq(select(2, R.Decide(facts({ hp = 0.45 }))), "hp", "under 0.5")
	T.eq(select(2, R.Decide(facts({ hp = 0.55, targetHp = 0.5 }))), "hp", "not 0.1 ahead")
	T.eq(select(1, R.Decide(facts({ hp = 0.61, targetHp = 0.5 }))), true, "0.11 ahead")
end)

T.test("going-on: outnumbered or a target by their tower", function()
	local R = rules()
	T.eq(select(2, R.Decide(facts({ ours = 1, theirs = 2 }))), "count")
	T.eq(select(2, R.Decide(facts({ targetNearTower = true }))), "tower")
end)

T.test("going-on: no damage on the target never wins the race", function()
	local R = rules()
	T.eq(R.SecondsToKill(300, 0), math.huge)
	T.near(R.SecondsToKill(300, 300), 5, 1e-9)
	T.eq(select(2, R.Decide(facts({ ourDamage = 0 }))), "duel")
end)
