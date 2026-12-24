-- Ward spot recording from human pings (#523; rules in bots/lib/systems/ward_record_rules.lua). Shared by the team's
-- bots, as human_orders.lua is. The team chat command `!wardrec` (human_orders.lua Orders.OnChat) toggles it; while it
-- is on, Orders.Tick hands each new human ping here instead of starting an order, and the other ping readers (rune
-- claims and danger pings in mode_rune_generic.lua, the attack follow in mode_attack_generic.lua) ignore pings.
-- Logs: [SHy-WARDREC] t= <human hero> mode=on|off spots= (each toggle); t= <bot> spot n= by= kind=observer|sentry
-- at=x,y,z near=<ward.lua spot label>:<dist> half=radiant|dire side=own|enemy team= (each spot); t= <bot> dup n= ...
-- (the same spot clicked again within 3s, not recorded); t= <human hero> note n= chat=team|all text= (WardRecord.Note).
local Rules = require(GetScriptDirectory() .. "/lib/systems/ward_record_rules")
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")

local WardRecord = {}
WardRecord.Rules = Rules

local state = { count = 0, last = nil, knownSpots = nil }
WardRecord.state = state

local function Short(name)
	return (string.gsub(tostring(name or "-"), "npc_dota_hero_", ""))
end

local function TeamName()
	return GetTeam() == TEAM_RADIANT and "radiant" or "dire"
end

-- The flag lives on Utils.GameStates (as `!chatty`'s does), so the mode files can read it without a new require.
function WardRecord.IsOn()
	return type(Utils.GameStates) == "table" and Utils.GameStates.wardRecord == true
end

WardRecord.IsCommand = Rules.IsCommand

-- `!wardrec` from an ally human (the caller checked the sender): flips the mode. Returns the team chat answer.
function WardRecord.Toggle(senderId)
	Utils.GameStates = Utils.GameStates or {}
	local on = not WardRecord.IsOn()
	Utils.GameStates.wardRecord = on
	local ok, heroName = pcall(GetSelectedHeroName, senderId)
	pcall(
		print,
		string.format(
			"[SHy-WARDREC] t=%.0f %s mode=%s spots=%d team=%s",
			DotaTime(),
			Short(ok and heroName or senderId),
			on and "on" or "off",
			state.count,
			TeamName()
		)
	)
	return Rules.ToggleReply(on, state.count)
end

local function KnownSpots()
	if state.knownSpots == nil then
		local ok, Ward = pcall(require, GetScriptDirectory() .. "/lib/systems/ward")
		state.knownSpots = ok and type(Ward) == "table" and Ward.KnownSpots ~= nil and Ward.KnownSpots() or {}
	end
	return state.knownSpots
end

-- One human ping while recording. `bot`: the bot that read it; `human`: the pinging hero. Returns the team chat answer
-- ("spot 3 (obs)"), or nil when the ping was the last spot clicked again.
function WardRecord.Record(bot, human, ping)
	local loc = ping.location
	local spot = { time = ping.time, x = loc.x, y = loc.y, kind = Rules.Kind(ping.normal_ping) }
	local botName = Short(bot:GetUnitName())
	if Rules.IsDuplicate(state.last, spot) then
		pcall(
			print,
			string.format(
				"[SHy-WARDREC] t=%.0f %s dup n=%d kind=%s at=%.0f,%.0f",
				DotaTime(),
				botName,
				state.count,
				spot.kind,
				loc.x,
				loc.y
			)
		)
		return nil
	end
	state.count = state.count + 1
	state.last = spot
	local near, nearDist = Rules.Nearest(KnownSpots(), loc.x, loc.y)
	local half = Rules.Half(loc.x, loc.y)
	local team = TeamName()
	pcall(
		print,
		Rules.SpotLine({
			t = DotaTime(),
			hero = botName,
			n = state.count,
			by = Short(human ~= nil and not human:IsNull() and human:GetUnitName() or nil),
			kind = spot.kind,
			x = loc.x,
			y = loc.y,
			z = loc.z,
			near = near,
			nearDist = nearDist,
			half = half,
			side = Rules.Side(half, team),
			team = team,
		})
	)
	return Rules.SpotReply(state.count, spot.kind)
end

-- A chat line from the recording human (team or all chat, not a `!` command) while recording: a note on the last spot
-- (#523: "which side, and when to put it"). Logged as [SHy-WARDREC] t= <human hero> note n=<last spot> chat=team|all
-- text=<the line, last on the line so tools/ward-spots.js reads it whole>.
function WardRecord.Note(senderId, text, teamOnly)
	if type(text) ~= "string" then
		return
	end
	local clean = Rules.NoteText(text)
	if clean == nil then
		return
	end
	local ok, heroName = pcall(GetSelectedHeroName, senderId)
	pcall(
		print,
		string.format(
			"[SHy-WARDREC] t=%.0f %s note n=%d chat=%s text=%s",
			DotaTime(),
			Short(ok and heroName or senderId),
			state.count,
			teamOnly and "team" or "all",
			clean
		)
	)
end

return WardRecord
