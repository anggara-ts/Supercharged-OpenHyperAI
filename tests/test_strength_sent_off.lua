-- The strength push while the defend forecast sends bots home (#405, the decision the maintainer applied on
-- 2026-12-25): "when the defend forecast sends one bot home, the strength push goes on for the bots it keeps ... Only
-- the sent bot leaves, and the push ends by its own rules when too few are left". Until then a team pre-defend ended a
-- running window for all five (#388, live game 131).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_bloodseeker" })
	return require(GetScriptDirectory() .. "/lib/systems/strength_rules")
end

-- StrengthRules.EndWhy for a lead window that is clearly ahead at the end threshold, 20s after 2+ of ours reached the
-- lane front. over: the inputs that differ; state and now: another window.
local function endWhy(R, over, state, now)
	local i = {
		laning = false,
		baseThreat = false,
		defendPing = false,
		defendDesire = 0.1,
		aliveUs = 5,
		aliveThem = 5,
		ourNw = 80000,
		theirNw = 60000,
		ourLvl = 20,
		theirLvl = 18.8,
		aegis = false,
		factor = R.DEFAULTS.endFactor,
		targetAlive = true,
		enemiesAtFront = 1,
		alliesAtFront = 4,
	}
	for k, v in pairs(over or {}) do
		i[k] = v
	end
	return R.EndWhy(state or { startedAt = 100, aliveAtStart = 5, arrivedAt = 100 }, now or 120, i)
end

-- Game 246: `t=1516 radiant strength-push why=lead ... nw=33830/21470 ... lvl=12.4/9.6 ... alive=5/5 ... lane=2
-- target=badguys_tower4`, `t=1517 radiant forecast-lane lane=mid tier=1 enemies=3 ... trade=pre-defend ... pushers=4
-- sent=puck ... late=3`, `t=1518 radiant strength-end why=pre-defend ... held=3 gathered=- front=1/0 alive=5/5`.
-- Game 245: `t=1919 dire strength-push why=lead ... nw=37365/30565 ... lvl=13.2/12.2 ... alive=5/5`, `t=1921 dire
-- forecast-lane lane=top tier=1 enemies=3 ... trade=pre-defend ... sent=earthshaker`, `t=1922 dire strength-end
-- why=pre-defend ... held=3 gathered=- front=0/0 alive=5/5`.
T.test("strength sent-off: one bot sent home no longer ends a running push (games 245 and 246)", function()
	local R = rules()
	local g246 =
		{ ourNw = 33830, theirNw = 21470, ourLvl = 12.4, theirLvl = 9.6, enemiesAtFront = 0, alliesAtFront = 1 }
	g246.preDefend, g246.sentOff = true, 1
	T.eq(endWhy(R, g246, { startedAt = 1516, aliveAtStart = 5 }, 1518), nil, "game 246 t=1518: Puck sent, four go on")
	local g245 =
		{ ourNw = 37365, theirNw = 30565, ourLvl = 13.2, theirLvl = 12.2, enemiesAtFront = 0, alliesAtFront = 0 }
	g245.preDefend, g245.sentOff = true, 1
	T.eq(endWhy(R, g245, { startedAt = 1919, aliveAtStart = 5 }, 1922), nil, "game 245 t=1922: Earthshaker sent")
	T.eq(endWhy(R, { preDefend = true }), nil, "the team pre-defend alone (nobody counted as sent) ends nothing")
	T.eq(endWhy(R, { preDefend = true, sentOff = 1 }), nil, "a gathered window: four go on")
	-- The sent bot is alive: five against five is no lost fight, and real deaths still end the window.
	T.eq(endWhy(R, { sentOff = 1, aliveUs = 5, aliveThem = 5 }), nil, "the deaths rule counts the sent bot as alive")
	T.eq(endWhy(R, { sentOff = 1, aliveUs = 4, aliveThem = 5 }), "deaths", "one of ours dead against five")
	T.eq(endWhy(R, { sentOff = 1, aliveUs = 3, aliveThem = 3 }), "deaths", "two of ours dead")
end)

T.test("strength sent-off: fewer than three pushers left ends the window, why=few-pushers", function()
	local R = rules()
	T.eq(R.DEFAULTS.minPushers, 3, "a choice: three pushers")
	-- A keep-push trade split-sends up to two bots and never ended a window: three left go on.
	T.eq(endWhy(R, { sentOff = 2 }), nil, "two sent of five: three go on")
	T.eq(endWhy(R, { preDefend = true, sentOff = 2 }), nil, "also while the team pre-defends")
	T.eq(endWhy(R, { preDefend = true, sentOff = 3 }), "few-pushers", "three sent: two left")
	-- Game 245 t=2105-2107: `forecast-lane lane=mid tier=2 enemies=4 ... sent=earthshaker`, then Death Prophet, Shadow
	-- Demon and Keeper were sent at t=2106: one pusher left.
	T.eq(endWhy(R, { preDefend = true, sentOff = 4 }), "few-pushers", "game 245 t=2107: four sent")
	T.eq(endWhy(R, { sentOff = 3 }), "few-pushers", "the count ends it, whatever the trade")
	T.eq(endWhy(R, { aliveUs = 4, aliveThem = 4, sentOff = 1 }), nil, "four alive, one sent: three go on")
	T.eq(endWhy(R, { aliveUs = 4, aliveThem = 4, sentOff = 2 }), "few-pushers", "four alive, two sent: two left")
	-- The rules before it keep their reasons.
	T.eq(endWhy(R, { sentOff = 3, defendDesire = 0.5 }), "defend", "a lane to defend is named first")
	T.eq(endWhy(R, { sentOff = 3, targetAlive = false }), "building-down", "the building fell")
	T.eq(endWhy(R, { sentOff = 3 }, nil, 140), "timeout", "the hold ran out")
	local lateEven = { startedAt = 100, aliveAtStart = 5, arrivedAt = 100, kind = "late-even" }
	T.eq(endWhy(R, { sentOff = 1 }, lateEven), nil, "a late-even window goes on with four")
	T.eq(endWhy(R, { sentOff = 3 }, lateEven), "few-pushers", "and ends with two")
	T.eq(R.Cooldown("few-pushers"), 20, "the normal cooldown")
	T.eq(R.Cooldown("few-pushers", "late-even"), 60, "late-even: the retry, not the 90s of a lost fight")
end)

T.test("strength sent-off: outnumbered at the front reads the pushers, not the bots sent home", function()
	local R = rules()
	local front = { enemiesAtFront = 3, alliesAtFront = 2, aliveUs = 5, aliveThem = 3 }
	T.eq(endWhy(R, front), nil, "game 098: two more of us alive than them keeps the window")
	front.sentOff = 1
	T.eq(endWhy(R, front), "outnumbered", "one of the five sent home: four pushers are not two more than three")
	T.eq(
		endWhy(R, { enemiesAtFront = 2, alliesAtFront = 3, aliveUs = 5, aliveThem = 5, sentOff = 1 }),
		nil,
		"three pushers at the front against two: goes on"
	)
end)

T.test("strength sent-off: the start gate is unchanged, no new window while the team pre-defends", function()
	local R = rules()
	local i = {
		laning = false,
		baseThreat = false,
		defendPing = false,
		defendDesire = 0.1,
		aliveUs = 5,
		aliveThem = 5,
		ourNw = 80000,
		theirNw = 60000,
		ourLvl = 20,
		theirLvl = 17,
		aegis = false,
		ultsReady = 2,
		ultsTotal = 3,
	}
	T.eq((R.Decide(i)), true, "ahead with nothing to defend: a window starts")
	i.preDefend, i.sentOff = true, 1
	local ok, why = R.Decide(i)
	T.eq(ok, false, "the team pre-defends: no new window")
	T.eq(why, "pre-defend", "strength-skip why=pre-defend, as before")
end)
