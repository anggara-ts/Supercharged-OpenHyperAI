-- An opened fight and who goes into it (#228): pure rules with plain values; the API side is open_fight.lua. Tests:
-- tests/test_open_fight.lua.
-- Maintainer, game 253: "min 39 ES initiation did not followed up by others". 39:13, Dire's top T1: Earthshaker slammed
-- three of four heroes. The same second Life Stealer and Lion, 700 away at full HP, were sent 1650 back
-- (`forecast-hold why=hold-only`) and Earthshaker left his own slam (`hard-retreat healthy-outnumbered allies=2
-- visible=4`); he died at 39:17. The rules that send a bot away count heads, and a stunned hero is a head to them.
-- Games 215-253, an Echo Slam on three or more with an ally near: when one of ours backed off (23 times) 1.39 kills and
-- 0.74 own deaths in the next 10 s, when nobody did (57) 1.89 and 0.21. Worse fights are left more often, so that is a
-- hint, not a proof; open_fight.lua's result line counts the same for every opened fight.
-- All limits below are choices, not game data.
local OpenFightRules = {}

-- Open: this many enemy heroes disabled at once within PACK of one of them, whoever did it, a human too.
OpenFightRules.MIN_DISABLED = 2
OpenFightRules.PACK = 700
-- It stays open this long after the last moment they were.
OpenFightRules.KEEP = 3
-- Who goes in: within REACH of the pack, at HP or more; one who is in it stays down to STAY_HP.
OpenFightRules.REACH = 1400
OpenFightRules.HP = 0.5
OpenFightRules.STAY_HP = 0.35
-- Two of ours at least, not fewer of us than of theirs who can fight now, and at most More() more of them once the
-- disables end: none with two caught, two with three or more. Game 254: with three of ours there, bots twice went in on
-- two caught of five (t=1666, 2386) and lost three heroes for no kill; with three or more caught a fight gave 2.0 kills
-- for 0.6 deaths. Game 255: two caught and one more of theirs than ours still lost, 6 fights, 8 kills for 11 deaths
-- (t=2236: four in on five, 0 kills, 5 deaths); two caught and no more of theirs gave 4 kills for 2 deaths (7 fights),
-- three or more caught and one or two more of theirs 16 for 9 (14 fights).
OpenFightRules.MIN_OURS = 2
function OpenFightRules.More(caught)
	if caught <= 2 then
		return 0
	end
	return math.min(2, caught - 1)
end
-- An enemy hero under FIGHT_HP is not counted.
OpenFightRules.FIGHT_HP = 0.25
-- One of ours counts from the HP at which he would go in (HP), or stay in once he is in it (STAY_HP). Games 256-307: of
-- 334 fights where only some of ours went in, those left out stayed out for HP 322 times, so a bot at 25-50% counted as
-- one of ours there and did not come (maintainer, 2026-12-28: "agree for all fable decisions"). A plain HP for both
-- would read two bots in it at 35-50% as alone.
function OpenFightRules.OursHp(joined)
	return joined and OpenFightRules.STAY_HP or OpenFightRules.HP
end
-- The hero a bot goes for stands within LEASH of the pack's middle.
OpenFightRules.LEASH = 1000
-- Kills and deaths are counted this long after the fight opened.
OpenFightRules.RESULT = 10

-- The largest pack of the disabled heroes ({ x, y }): how many, and their middle.
function OpenFightRules.Pack(heroes)
	local best, x, y = 0, nil, nil
	for _, a in ipairs(heroes) do
		local count, sumX, sumY = 0, 0, 0
		for _, b in ipairs(heroes) do
			if (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 <= OpenFightRules.PACK ^ 2 then
				count, sumX, sumY = count + 1, sumX + b.x, sumY + b.y
			end
		end
		if count > best then
			best, x, y = count, sumX / count, sumY / count
		end
	end
	return best, x, y
end

-- The team's opened fight after a read. fight: the last one, nil: none; count, x, y: Pack's answer. Returns the fight
-- { at (when it opened), untilAt, x, y, caught (the most disabled at once) } or nil, and whether it opened now.
function OpenFightRules.Update(fight, count, x, y, now)
	if fight ~= nil and now > fight.untilAt then
		fight = nil
	end
	if count < OpenFightRules.MIN_DISABLED then
		return fight, false
	end
	local opened = fight == nil
	if fight == nil then
		fight = { at = now, caught = 0 }
	end
	fight.untilAt, fight.x, fight.y = now + OpenFightRules.KEEP, x, y
	fight.caught = math.max(fight.caught, count)
	return fight, opened
end

-- Does this bot go in, or stay in? s = {
--   joined  it is in this fight already
--   dist    its distance to the pack; hp: its HP ratio
--   caught  the most of theirs disabled at once
--   ours    our heroes there who can fight (OursHp), the bot included
--   free    theirs there who can fight now; all: the disabled ones too
-- }. Returns go and why: "in", or "far", "hp", "alone", "outnumbered".
function OpenFightRules.Decide(s)
	if s.dist > OpenFightRules.REACH then
		return false, "far"
	end
	if s.hp < (s.joined and OpenFightRules.STAY_HP or OpenFightRules.HP) then
		return false, "hp"
	end
	if s.ours < OpenFightRules.MIN_OURS then
		return false, "alone"
	end
	if not s.joined and (s.free > s.ours or s.all > s.ours + OpenFightRules.More(s.caught)) then
		return false, "outnumbered"
	end
	return true, "in"
end

-- Which of the enemy heroes there ({ dist (to the bot), health }) it goes for: the one of lowest health within reach,
-- else the nearest. Returns the index, nil with none.
function OpenFightRules.Pick(foes, reach)
	local low, near = nil, nil
	for i, foe in ipairs(foes) do
		if foe.dist <= reach and (low == nil or foe.health < foes[low].health) then
			low = i
		end
		if near == nil or foe.dist < foes[near].dist then
			near = i
		end
	end
	return low or near
end

return OpenFightRules
