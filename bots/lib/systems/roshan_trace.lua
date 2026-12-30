-- Roshan diagnostics (#404), read-only: they print lines, they change no decision.
--   [SHy-ROSH] <team> seen at=x,y place=radiant|dire|walking why=new|place|walk toRadiant= toDire= clockPit=
--     sinceSwitch= roshHp= by=<hero>: where Roshan is when the team sees him (a new sighting, a lair / walk change, and
--     every 5 s for 150 s after a lair change). Settles the clock-lair mapping, his walk time and whether a sighting
--     next to a lair is him in it (RoshanTraceRules.SeenPlace: walking only in his walk time after a lair change).
--   [SHy-ROSH] <team> <hero> empty-pit dist= src= unseen= sinceSwitch= clockPit= committed=: a bot in Roshan mode at
--     the take spot while Roshan is not seen (games 315 t=1840-1905, the #404 card's 50:30 game).
--   [SHy-ROSH] <team> <hero> called-elsewhere mode= modeDesire= desire= call= held= why= dist=: a bot called to Roshan
--     that another mode keeps (#404 game 188, Crystal Maiden at 40:18). desire= is the answer the engine got, call= the
--     Roshan mode's own answer before the wrappers, held= the wrapper that cut it (forecast, strength-keep) or "-".
-- Called from mode_roshan_generic.lua's last GetDesire wrapper. Per bot at most once a second: one handle check, a few
-- distances and the mode read; the prints are throttled (RoshanTraceRules).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
local RoshanRules = require(GetScriptDirectory() .. "/lib/systems/roshan_rules")
local RoshanTraceRules = require(GetScriptDirectory() .. "/lib/systems/roshan_trace_rules")

local RoshanTrace = {}

local TRACE_EVERY = 1
-- Per team: the seen trace (RoshanTraceRules.SeenLogDue's state).
local seenByTeam = {}

local function TeamName()
	return GetTeam() == TEAM_DIRE and "dire" or "radiant"
end
local function ShortName(unit)
	return (string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""))
end
local function ClockPitName()
	local clockPit = Fu.GetCurrentRoshanLocation()
	if clockPit == nil then
		return "-"
	end
	return (clockPit.x == Utils.RadiantRoshanLoc.x and clockPit.y == Utils.RadiantRoshanLoc.y) and "radiant" or "dire"
end
local function SinceSwitch(now)
	return RoshanTraceRules.SinceSwitch(now, RoshanRules.PIT_SWITCH_FIRST, RoshanRules.PIT_SWITCH_PERIOD)
end

local function NoteSeen(bot, now)
	local handle = Utils.GameStates ~= nil and Utils.GameStates.roshHandle or nil
	if not Utils.IsValidUnit(handle) then
		return
	end
	local team = GetTeam()
	local loc = handle:GetLocation()
	local since = SinceSwitch(now)
	local place, toRadiant, toDire = RoshanTraceRules.SeenPlace(loc, Utils.RadiantRoshanLoc, Utils.DireRoshanLoc, since)
	local state = seenByTeam[team]
	local due, why = RoshanTraceRules.SeenLogDue(state, now, place, since)
	state = state or {}
	state.seenAt = now
	if due then
		state.logAt = now
		state.place = place
		pcall(
			print,
			string.format(
				"[SHy-ROSH] t=%.0f %s seen at=%d,%d place=%s why=%s toRadiant=%d toDire=%d clockPit=%s sinceSwitch=%s roshHp=%.2f by=%s",
				now,
				TeamName(),
				math.floor(loc.x),
				math.floor(loc.y),
				place,
				why,
				math.floor(toRadiant),
				math.floor(toDire),
				ClockPitName(),
				since ~= nil and string.format("%.0f", since) or "-",
				handle:GetHealth() / math.max(handle:GetMaxHealth(), 1),
				ShortName(bot)
			)
		)
	end
	seenByTeam[team] = state
end

local function NoteEmptyPit(bot, now, final, inRoshan)
	if not inRoshan or (final or 0) < RoshanTraceRules.CALL_OFF then
		return
	end
	local RoshanWindow = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
	local takeLoc, src = RoshanWindow.TakeLocation(bot)
	if takeLoc == nil then
		return
	end
	local seenStates = Utils.GameStates ~= nil and Utils.GameStates.roshSeenLoc or nil
	local seen = seenStates ~= nil and seenStates[GetTeam()] or nil
	local seenAge = seen ~= nil and now - seen.at or nil
	local takeDist = GetUnitToLocationDistance(bot, takeLoc)
	local s = {
		inRoshan = inRoshan,
		desire = final,
		takeDist = takeDist,
		seenAge = seenAge,
		roshAlive = Fu.IsRoshanAlive(),
		now = now,
		logAt = bot._roshEmptyPitLogAt,
	}
	if not RoshanTraceRules.EmptyPitDue(s) then
		return
	end
	bot._roshEmptyPitLogAt = now
	local since = SinceSwitch(now)
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s %s empty-pit dist=%d src=%s unseen=%s sinceSwitch=%s clockPit=%s committed=%s at=%d,%d",
			now,
			TeamName(),
			ShortName(bot),
			math.floor(takeDist),
			tostring(src),
			seenAge ~= nil and string.format("%.0f", seenAge) or "never",
			since ~= nil and string.format("%.0f", since) or "-",
			ClockPitName(),
			tostring(bot._roshCommitUntil ~= nil and now < bot._roshCommitUntil),
			math.floor(bot:GetLocation().x),
			math.floor(bot:GetLocation().y)
		)
	)
end

local function NoteCalledElsewhere(bot, now, final, inRoshan, engineDesire, heldBy)
	bot._roshCalledTrace = bot._roshCalledTrace or {}
	if not RoshanTraceRules.CalledElsewhereDue(bot._roshCalledTrace, now, final, inRoshan) then
		return
	end
	local RoshanWindow = require(GetScriptDirectory() .. "/lib/systems/roshan_window")
	local takeLoc = RoshanWindow.TakeLocation(bot)
	pcall(
		print,
		string.format(
			"[SHy-ROSH] t=%.0f %s %s called-elsewhere mode=%s modeDesire=%.2f desire=%.2f call=%.2f held=%s why=%s dist=%d hp=%.2f",
			now,
			TeamName(),
			ShortName(bot),
			tostring(bot:GetActiveMode()),
			bot:GetActiveModeDesire() or -1,
			engineDesire or final or 0,
			final or 0,
			heldBy or "-",
			tostring(bot._roshWhy),
			takeLoc ~= nil and math.floor(GetUnitToLocationDistance(bot, takeLoc)) or -1,
			bot:GetHealth() / math.max(bot:GetMaxHealth(), 1)
		)
	)
end

-- bot: the thinking bot; final: the Roshan mode's own answer this think (the inner GetDesire, which the lines gate on);
-- engineDesire: the answer the engine got after the wrappers (nil: the same); heldBy: the wrapper that cut it, or nil.
function RoshanTrace.Think(bot, final, engineDesire, heldBy)
	if bot == nil then
		return
	end
	-- The time gate first: the rest runs at most once a second per bot.
	local now = DotaTime()
	if now < (bot._roshTraceAt or -math.huge) + TRACE_EVERY and now >= (bot._roshTraceAt or -math.huge) then
		return
	end
	bot._roshTraceAt = now
	if not bot:IsAlive() or bot:IsIllusion() or Fu.IsMeepoClone(bot) then
		return
	end
	local inRoshan = bot:GetActiveMode() == BOT_MODE_ROSHAN
	NoteSeen(bot, now)
	NoteEmptyPit(bot, now, final, inRoshan)
	NoteCalledElsewhere(bot, now, final, inRoshan, engineDesire, heldBy)
end

return RoshanTrace
