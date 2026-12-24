-- bots/lib/systems/push_rules.lua / push.lua: a bot on a wave claim is no joiner of an all-alive group push
-- (PushRules.GroupJoinClaimSkip, Push.WaveClaimJoinSkip; #12, game 243 t=1302-1315, build e2219b5).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_wisp" })
	return require(GetScriptDirectory() .. "/lib/systems/push_rules")
end

local function skipLine()
	local found = nil
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, "group-join-skip", 1, true) then
			found = line
		end
	end
	return found
end

T.test("group-join skip: Io on its TP'd wave claim is not raised into the mid push (game 243 t=1302-1304)", function()
	local R = rules()
	-- t=1302: `wave-claim lane=top tier=1 ... how=tp creeps=9` and `tpscroll why=wave-claim`; t=1304, inside the TP's
	-- 3 s channel: `group-join lane=2 why=ahead+outer desire=0.75 rank=1/4`. The claim was taken (acked) at t=1302.
	local s = { claimAcked = true, teleporting = true, claimAge = 0 }
	T.eq(R.GroupJoinClaimSkip(s), "wave-claim", "t=1304: the claim is taken, the TP is channelling")
	-- t=1305-1315: landed at our top T1 (`arrived=3`), on the way to the wave; the claim still holds.
	s.teleporting = false
	T.eq(R.GroupJoinClaimSkip(s), "wave-claim", "landed, walking to the wave")
	-- The claim ended inside the channel (e.g. why=late): out until the TP lands.
	s.claimAcked, s.teleporting, s.claimAge = false, true, 1.5
	T.eq(R.GroupJoinClaimSkip(s), "wave-claim-tp", "the claim ended mid-channel")
	s.claimAge = R.JOIN_CLAIM_TP_SECONDS + 0.5
	T.eq(R.GroupJoinClaimSkip(s), nil, "a TP well after the claim is not the claim's")
	s.teleporting, s.claimAge = false, 1
	T.eq(R.GroupJoinClaimSkip(s), nil, "landed and the claim is over: may join")
	T.eq(R.GroupJoinClaimSkip({ teleporting = true }), nil, "never held a claim")
	T.eq(R.GroupJoinClaimSkip(nil), nil, "no input")
end)

T.test("group-join skip: push.lua reads the held claim and does not take it", function()
	T.stub.reset({ hero = "npc_dota_hero_wisp", time = 1304 })
	local Push = require(GetScriptDirectory() .. "/lib/systems/push")
	local WaveWatch = require(GetScriptDirectory() .. "/lib/systems/wave_watch")
	local bot = GetBot()
	local claim = { lane = LANE_TOP, tier = 1, unitName = bot:GetUnitName(), acked = true, ackAt = 1302, at = 1301 }
	WaveWatch.byTeam[GetTeam()] = { claims = { [LANE_TOP] = claim }, skip = {}, skipLogAt = {}, enemyCreeps = {} }
	T.eq(Push.WaveClaimJoinSkip(bot, LANE_MID), true, "a taken claim: left out of the mid push")
	local line = skipLine()
	T.ok(
		line ~= nil
			and string.find(line, "wisp group-join-skip why=wave-claim lane=2 claimLane=1 tier=1 age=2.0", 1, true),
		"the line: " .. tostring(line)
	)
	-- Once per 5 s per bot.
	local printed = #T.stub.printed
	T.eq(Push.WaveClaimJoinSkip(bot, LANE_MID), true, "still left out")
	T.eq(#T.stub.printed, printed, "no second line within 5 s")
	-- A claim the farm mode has not taken yet stays the farm's to take (its no-ack drop): no skip, not taken here.
	claim.acked = false
	T.eq(Push.WaveClaimJoinSkip(bot, LANE_MID), false, "not taken yet: may join")
	T.eq(claim.acked, false, "the push mode did not take the claim")
	WaveWatch.byTeam[GetTeam()].claims = {}
	T.eq(Push.WaveClaimJoinSkip(bot, LANE_MID), false, "no claim: may join")
	-- The claim ended while its TP channels: still out.
	bot._waveClaimTpAt = 1302.5
	bot.HasModifier = function(_, name)
		return name == "modifier_teleporting"
	end
	T.eq(Push.WaveClaimJoinSkip(bot, LANE_MID), true, "the claim's TP is still channelling")
end)
