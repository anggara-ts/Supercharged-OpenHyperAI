-- Who counts as "with" a bot for one lane's push (#12, game 183 9:41-9:51). The alone gate (PushRules.AloneGate) counted
-- every ally within 1600 of the bot, wherever the push lane was: Crystal Maiden stood at the bottom lane with Wraith King
-- near her while the top push group was 15562 away (`push-gate lane=1 why=alone-join ... dist=15562`); 4 s later the
-- join ended as met (`push-join-arrived lane=1 ... allies=2`) although she had not moved lanes, she stayed in push_top
-- at 0.95, hit the bottom wave alone and died to Mars at t=591. Now an ally near the bot counts for lane L only when the
-- bot itself is near L's front, or that ally is near L's front or in L's push mode (walking there together).
local X = {}

-- Within this distance of the lane front a bot is at that lane (the push group's front radius, push.lua JOIN_FRONT_RADIUS).
X.NEAR_FRONT = 3000
-- A joiner has met its group only within this distance of where the group stands.
X.ARRIVE_RADIUS = 1600

-- s.botFrontDist: the bot's distance to the lane front
-- s.allies: the allies within 1600 of the bot, the bot itself included, each { frontDist = , onLaneMode = bool, self = bool }
-- Returns the number to use as "allies near" for this lane's push (the bot included), and whether the bot is far from
-- the lane (true: allies near it were not counted because they are not on this lane).
function X.LaneAlliesNear(s)
	local allies = s.allies or {}
	if (s.botFrontDist or 0) <= X.NEAR_FRONT then
		return #allies, false
	end
	local count = 0
	for _, ally in ipairs(allies) do
		if ally.self or ally.onLaneMode or (ally.frontDist or math.huge) <= X.NEAR_FRONT then
			count = count + 1
		end
	end
	return math.max(count, 1), count < #allies
end

-- Whether a joiner has met its group: 2+ allies with it for this lane and within ARRIVE_RADIUS of the group's spot
-- (spotDist nil: the spot is unknown, the old rule).
function X.Arrived(laneAllies, spotDist)
	if (laneAllies or 0) < 2 then
		return false
	end
	return spotDist == nil or spotDist <= X.ARRIVE_RADIUS
end

return X
