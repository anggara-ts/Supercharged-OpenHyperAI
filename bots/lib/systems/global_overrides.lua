-- Shared bot system: global overrides.

-- [SHy-*] diagnostics for behaviour already confirmed working in test games. Muted so the
-- console log shows what still needs work. Delete a line here to bring that log back.
local OHA_MUTED = {
	-- #421: the buyback reserve hold (187 lines in game 212; effect: huskar and puck held gold for buyback again once the cooldown ran out).
	"^%[SHy%-BUY%] t=%S+ %S+ hold%-for%-buyback",
	-- #520: the enemy-half withdraw (344 lines in game 243; effect: 23 of 26 tracked withdraws walked home).
	"^%[SHy%-FARM%] t=%S+ %S+ enemy%-half%-withdraw",
	-- #355: pre-horn river ward skip (830 lines in game 108; effect: no lone pre-horn death).
	"^%[SHy%-WARD%] t=%S+ %S+ ward%-skip why=pre%-horn",
	-- #532: the stand-still move line (313 [SHy-HOLDSTILL] lines in game 243; every PR item passed by game 243). The end
	-- line stays: it carries acted= and died=, and tests/test_hold_still_rules.lua reads it. Maintainer, 2026-12-31
	-- (#674, "agree to all defaults"): only the end-of-debuff move is muted (138 of 338 move lines in games 230-249);
	-- the tower, zone, danger, fight, cap and grave (#375) moves print, so the log says why a stand let go (live game
	-- a1bff8d, 45:13: Puck's Blink under Rupture came after a move whose reason was muted). Anchored to the move line
	-- itself: a jump's cast-skip / cast-go / cast-free line in the same window also ends in act=move reason=ending and prints.
	"^%[SHy%-HOLDSTILL%] t=%S+ %S+ why=%S+ act=move reason=ending",
	-- #356: the creep-aggro pull's own line ([SHy-AGGRO] pull and pull-result stay: game 109, 3 of 24 pulls turned a
	-- creep, so whether a pull works is not measured yet).
	"^%[SHy%-LANE%] t=%S+ %S+ aggro%-pull why=",
	-- #552: the split-defence read (944 lines in game 243; every PR item passed by game 243).
	"^%[SHy%-DEFEND%] t=%S+ %S+ split%-read",
	-- #361: Grip silence in fights (15 silence lines in game 109; effect verified). Keep grip why=kill / skip.
	"^%[SHy%-EARTHSPIRIT%] t=%S+ grip why=silence",
	-- #357: stack starts (22 in game 109). Keep skip why=group-up (rare defend/fight).
	"^%[SHy%-STACK%] t=%S+ %S+ start",
	-- #358: wait-camp while Roshan gather waits (proven game 109). Keep other ROSH call/commit lines.
	"^%[SHy%-ROSH%] t=%S+ %S+ wait%-camp ",
	-- #363: free-wave hit/stop/tower (43+ hits in game 111). Keep free-wave-error.
	"^%[SHy%-LANE%] t=%S+ %S+ free%-wave act=hit",
	"^%[SHy%-LANE%] t=%S+ %S+ free%-wave act=stop why=ours",
	"^%[SHy%-LANE%] t=%S+ %S+ free%-wave act=tower",
	-- #364: charge-cast allow during Charge (proven game 111). Keep rule=block (rare refuse).
	"^%[SHy%-SB%] t=%S+ %S+ charge%-cast%-block rule=allow",
	-- #366: bramble step-out (18 in game 111). Keep rooted / step-out-error.
	"^%[SHy%-BRAMBLE%] t=%S+ %S+ step%-out ",
	-- Only the 20s laning summary (standoff / last hits). lasthit-skip, harass-step, summons-step-back and
	-- go-home print again: the whole tag was muted, so game 037 could not show them working.
	"^%[SHy%-LANE%] t=%S+ %S+ pos=%d",
	-- #157: the last-hit overlay owning the swing (691 of 1707 [SHy-LH] lines in game 068, proven in games 064-068).
	"^%[SHy%-LH%] t=%S+ %S+ skip why=overlay%-owns",
	-- #223: a support's backup swing for its core (go / wait / result; 214 lines in game 105, proven in games 087-089).
	"^%[SHy%-LH%] t=%S+ %S+ backup ",
	"^%[SHy%-TUSK%] t=%S+ snowball%-launch", -- early launch (median 0.6s)
	"^%[SHy%-TUSK%] t=%S+ punch ", -- Tag Team before Punch
	"^%[SHy%-TUSK%] t=%S+ tag%-team ",
	"^%[SHy%-TUSK%] t=%S+ wave%-", -- Ice Shards / Snowball wave clear
	"^%[SHy%-TUSK%] t=%S+ escape%-snowball",
	"^%[SHy%-TECHIES%] t=%S+ combo ",
	"^%[SHy%-TECHIES%] t=%S+ tower ",
	"^%[SHy%-TECHIES%] t=%S+ tazer%-held",
	"^%[SHy%-ITEM%] t=%S+ %S+ grenade%-throw",
	-- grenade-moved unmuted: game 034, Abaddon's grenade ended in the backpack with a branch in the bag.
	"^%[SHy%-ITEM%] t=%S+ %S+ swap%-", -- engine ignores bot swaps; known
	"^%[SHy%-BUY%] t=%S+ %S+ recipe%-hold", -- courier waits, every 4s
	"^%[SHy%-FIGHT%] t=%S+ %S+ push %S+ lane=", -- post-kill push floor, every 4s
	"^%[SHy%-FIGHT%] t=%S+ %S+ rosh %S+ was=",
	"^%[SHy%-RETREAT%] t=%S+ %S+ summons",
	"^%[SHy%-MEDUSA%]",
	"^%[SHy%-WARLOCK%]",
	"^%[SHy%-QUILL%]",
	-- Proven in games 038/039 (PRs #4 and #5); muted 2026-11-18. Still printed: the triggers of the enemy-half
	-- withdraw, hard-retreat, group-up, flips/stuck (#12), swaps/pull-check/forage (#15), Puck (#36) and lasthit-skip.
	"^%[SHy%-EVASIVE%] t=%S+ %S+ enter", -- 193-212 per game, never without a cause
	"^%[SHy%-RETREAT%] t=%S+ %S+ over%-evasive",
	"^%[SHy%-PUSH%] t=%S+ %S+ behind%-stop", -- 152-211 per game
	"^%[SHy%-FARM%] t=%S+ %S+ base%-siege%-hold", -- 116-134 per game
	"^%[SHy%-FARM%] t=%S+ %S+ enemy%-half%-withdraw why=finish", -- the repeat while walking back
	"^%[SHy%-ATTACK%] t=%S+ %S+ follow%-skip",
	"^%[SHy%-MONKEY_KING%] t=%S+ spring%-skip", -- 127 per game
	"^%[SHy%-NS%] t=%S+ feast result",
	"^%[SHy%-MEEPO%] t=%S+ %S+ rune%-skip",
	"^%[SHy%-MEEPO%] t=%S+ %S+ farm%-skip",
	"^%[SHy%-LANE%] t=%S+ %S+ harass%-step",
	"^%[SHy%-SHREDDER%] t=%S+ retreat",
	"^%[SHy%-EMBER_SPIRIT%] t=%S+ retreat to remnant",
	"^%[SHy%-TUSK%] t=%S+ buddies%-retreat",
	-- Proven in game 040 (PR #20); muted 2026-11-18.
	"^%[SHy%-RETREAT%] t=%S+ %S+ healthy%-fight%-kept", -- 234 per game
	"^%[SHy%-FARM%] t=%S+ %S+ enemy%-camp%-uncovered", -- 622 per game
	-- Proven in game 043 (PR #57); muted 2026-11-18.
	"^%[SHy%-DEFEND%] t=%S+ %S+ chat%-skip why=already%-held", -- 1047 per game
	-- Proven in games 075-095 (PR #233, all items pass); muted 2026-11-30. Death, isolated-pick, farm-keep and camp-switch
	-- lines still print (rare decisions / read by open issues #165, #307).
	"^%[SHy%-DANGER%] t=%S+ %S+ farm%-skip", -- 1622 lines in game 095
	-- Proven in games 134-203 (PR #407, all items pass); muted 2026-12-19. The cast, combo, steer and result lines
	-- still print.
	"^%[SHy%-BEX%] t=%S+ %S+ madness%-read ", -- 212 lines in game 203
	"^%[SHy%-BEX%] t=%S+ %S+ horrors%-hold why=far%-past", -- 78 lines in game 203
}
-- A team with the same hero more than once (a mirror lineup, Allow_Repeated_Heroes): the bot's own hero name right
-- after t= in its [SHy-*] lines gets its position, "juggernaut" -> "juggernaut.p2" (maintainer, 2026-12-15: game
-- 158's five Juggernauts per side could not be told apart in the log). Worked out once per bot when its position is
-- set (bot.assignedRole); false: no repeat, the line stays as it is. A line about another unit is left alone.
local function heroPositionTag(bot)
	local tag = bot._logHeroTag
	if tag ~= nil then
		return tag
	end
	if bot.assignedRole == nil then
		return false
	end
	local name = bot:GetUnitName()
	local same = 0
	for _, playerId in ipairs(GetTeamPlayers(bot:GetTeam()) or {}) do
		if GetSelectedHeroName(playerId) == name then
			same = same + 1
		end
	end
	tag = same > 1 and { short = (string.gsub(name, "npc_dota_hero_", "")), pos = bot.assignedRole } or false
	bot._logHeroTag = tag
	return tag
end
local function tagHeroPosition(msg)
	local okBot, bot = pcall(GetBot)
	if not okBot or bot == nil or type(bot) ~= "table" and type(bot) ~= "userdata" then
		return msg
	end
	local okTag, tag = pcall(heroPositionTag, bot)
	if not okTag or not tag then
		return msg
	end
	local _, prefixEnd = string.find(msg, "^%[SHy%-[%w_]+%] t=%S+ ")
	if prefixEnd == nil then
		return msg
	end
	local nameEnd = prefixEnd + #tag.short
	if string.sub(msg, prefixEnd + 1, nameEnd) ~= tag.short then
		return msg
	end
	local after = string.sub(msg, nameEnd + 1, nameEnd + 1)
	if after ~= "" and after ~= " " then
		return msg
	end
	return string.sub(msg, 1, nameEnd) .. ".p" .. tostring(tag.pos) .. string.sub(msg, nameEnd + 1)
end
-- The [SHy-*] console switch (#538): Customize.Debug_Log in bots/customize/general.lua. Off, only the lines a bug
-- report needs print (the build, the match line, script errors); everything else is dropped before it reaches the
-- console. Unset: on in a git build or a test-game export (bots/customize/build_info.lua exists, so version.lua has a
-- commit), off in a Workshop copy. The tests' stub sets OHA_DEBUG_LOG to force it. Read once per Lua state.
local DEBUG_LOG_KEEP = { "[SHy-BUILD]", "[SHy-MATCH]", "[SHy-ERROR]" }
local debugLogOn = nil
local function ReadDebugLog()
	local forced = rawget(_G, "OHA_DEBUG_LOG")
	if forced ~= nil then
		return forced == true
	end
	local setting = nil
	local okSettings, settings = pcall(require, GetScriptDirectory() .. "/lib/systems/custom_loader")
	if okSettings and type(settings) == "table" and settings.Enable ~= false then
		setting = settings.Debug_Log
	end
	if setting == nil then
		local okVersion, version = pcall(require, GetScriptDirectory() .. "/customize/version")
		setting = okVersion and type(version) == "table" and version.commit ~= nil
	end
	return setting == true
end
local function DebugLogOn()
	if debugLogOn == nil then
		-- Quiet while the settings load, so a line printed by that load cannot ask again.
		debugLogOn = false
		local ok, on = pcall(ReadDebugLog)
		debugLogOn = ok and on == true
	end
	return debugLogOn
end
local function KeptWithoutDebugLog(msg)
	for i = 1, #DEBUG_LOG_KEEP do
		local keep = DEBUG_LOG_KEEP[i]
		if string.sub(msg, 1, #keep) == keep then
			return true
		end
	end
	return false
end
if _G.OHA_RAW_PRINT == nil then
	_G.OHA_RAW_PRINT = print
	print = function(msg, ...)
		if type(msg) == "string" and string.sub(msg, 1, 5) == "[SHy-" then
			if not DebugLogOn() and not KeptWithoutDebugLog(msg) then
				return
			end
			for i = 1, #OHA_MUTED do
				if string.find(msg, OHA_MUTED[i]) then
					return
				end
			end
			msg = tagHeroPosition(msg)
		end
		return _G.OHA_RAW_PRINT(msg, ...)
	end
end
if package and package.path then
	local scriptDirectory = GetScriptDirectory()
	if not string.find(package.path, scriptDirectory, 1, true) then
		package.path = package.path .. ";" .. scriptDirectory .. "/?.lua"
		package.path = package.path .. ";" .. scriptDirectory .. "/?/init.lua"
	end
end
local Utils = require(GetScriptDirectory() .. "/lib/systems/utils")
require(GetScriptDirectory() .. "/lib/systems/log")
local hasGetInfo = type(debug) == "table" and type(debug.getinfo) == "function"
local hasTraceback = type(debug) == "table" and type(debug.traceback) == "function"
local function getStackTrace(level)
	level = level or 2
	if hasTraceback then
		return tostring(debug.traceback("", 1 + level))
	end
	if hasGetInfo then
		local frames = {}
		local firstLevel = 1 + level
		for i = firstLevel, firstLevel + 8 do
			local info = debug.getinfo(i, "Sl")
			if not info then
				break
			end
			frames[#frames + 1] =
				string.format("  %s:%d", tostring(info.short_src or info.source), info.currentline or -1)
		end
		if #frames == 0 then
			return "<no frames>"
		end
		return "\n" .. table.concat(frames, "\n")
	end
	local _, errorMessage = pcall(error, "@", 2 + level)
	return tostring(errorMessage or "<no trace>")
end
function ShouldSkipBotThink(bot)
	return bot:IsInvulnerable() or not bot:IsHero() or not bot:IsAlive() or bot:IsIllusion()
end
function HandleIdleBotState(bot)
	local ok, result = pcall(function()
		return _HandleIdleBotStateInner(bot)
	end)
	if ok then
		return result
	end
	return false
end
function _HandleIdleBotStateInner(bot)
	if not bot:IsHero() or not bot:IsAlive() or bot:IsIllusion() then
		return false
	end
	-- #510: a bot standing still under Rupture / in a minefield is idle on purpose: no nudge to the lane front.
	local holdStill = bot._holdStill
	if holdStill ~= nil and holdStill.untilAt ~= nil and DotaTime() < holdStill.untilAt then
		if bot._idleCheck ~= nil then
			bot._idleCheck.idleSince = 0
		end
		return false
	end
	if bot._idleCheck == nil then
		bot._idleCheck = { lastTime = DotaTime(), lastPos = bot:GetLocation(), idleSince = 0 }
	end
	local idleCheck = bot._idleCheck
	local now = DotaTime()
	-- A hero file's hold stands still on purpose (Templar's Meld hide, up to ~6 s, #390): no idle nudge meanwhile.
	if bot._castHoldUntil ~= nil and now < bot._castHoldUntil then
		idleCheck.idleSince = 0
		return false
	end
	if now - idleCheck.lastTime < 1.0 then
		return false
	end
	idleCheck.lastTime = now
	local location = bot:GetLocation()
	if not location then
		return false
	end
	local movedDistance = GetUnitToLocationDistance(bot, idleCheck.lastPos)
	idleCheck.lastPos = location
	if movedDistance < 50 and bot:GetCurrentActionType() == BOT_ACTION_TYPE_IDLE then
		if idleCheck.idleSince == 0 then
			idleCheck.idleSince = now
		end
		local idleTime = now - idleCheck.idleSince
		if bot:IsInvulnerable() and bot:DistanceFromFountain() < 500 and idleTime > 3 then
			local lane = bot:GetAssignedLane() or LANE_MID
			local laneFront = GetLaneFrontLocation(GetTeam(), lane, 0)
			bot:Action_MoveToLocation(laneFront)
			idleCheck.idleSince = 0
			return true
		end
		if idleTime > 5 and not bot:IsInvulnerable() then
			local lane = bot:GetAssignedLane() or LANE_MID
			local laneFront = GetLaneFrontLocation(GetTeam(), lane, 0)
			bot:Action_MoveToLocation(laneFront)
			idleCheck.idleSince = 0
			local traceOk, trace = pcall(require, GetScriptDirectory() .. "/lib/systems/match_trace")
			if traceOk and trace.Event then
				trace.Event(bot, "idle", string.format("nudged after standing idle for %.0fs", idleTime))
			end
			return true
		end
	else
		idleCheck.idleSince = 0
	end
	return false
end
if BOT_MODE_WATCHER == nil then
	BOT_MODE_WATCHER = 28
end
if BOT_MODE_WISDOM_SHRINE == nil then
	BOT_MODE_WISDOM_SHRINE = 29
end
if BOT_MODE_LOTUS_POOL == nil then
	BOT_MODE_LOTUS_POOL = 30
end
BOT_MODE_DESIRE_NONE = 0
BOT_MODE_DESIRE_VERYLOW = 0.05
BOT_MODE_DESIRE_LOW = 0.175
BOT_MODE_DESIRE_MODERATE = 0.35
BOT_MODE_DESIRE_HIGH = 0.525
BOT_MODE_DESIRE_VERYHIGH = 0.6
BOT_MODE_DESIRE_ABSOLUTE = 0.7
BOT_DESIRE_OVERRIDE = 1.0
function GetAdjustedDesireValue(desire)
	if desire < 1 then
		return RemapValClamped(desire, 0, 1, 0, BOT_MODE_DESIRE_ABSOLUTE)
	end
	return desire
end
_G.NIL_ABILITY = {}
setmetatable(_G.NIL_ABILITY, {
	__index = function(proxy, key)
		local falseMethods = {
			IsFullyCastable = true,
			IsTrained = true,
			IsHidden = true,
			IsActivated = true,
			IsStealable = true,
			IsInAbilityPhase = true,
			IsChanneling = true,
			IsUltimate = true,
		}
		if falseMethods[key] then
			return function()
				return false
			end
		end
		local zeroMethods = {
			GetLevel = true,
			GetCastRange = true,
			GetCastPoint = true,
			GetManaCost = true,
			GetCooldown = true,
			GetCooldownTimeRemaining = true,
			GetDuration = true,
			GetAbilityDamage = true,
			GetSpecialValueInt = true,
			GetSpecialValueFloat = true,
			GetCurrentCharges = true,
			GetToggleState = true,
			GetAutoCastState = true,
		}
		if zeroMethods[key] then
			return function()
				return 0
			end
		end
		return function()
			return nil
		end
	end,
})
function SafeAbility(ability, abilityName, heroName)
	if ability == nil then
		if abilityName then
			log(
				'[WARN] %s ability "%s" is nil (removed/renamed/innate?) — using safe proxy',
				heroName or "unknown",
				abilityName
			)
		end
		return _G.NIL_ABILITY
	end
	return ability
end
local originalGetTeamPlayers = GetTeamPlayers
local cachedDirePlayers = nil
function GetTeamPlayers(team, useOriginal)
	if useOriginal then
		return originalGetTeamPlayers(team)
	end
	-- In the lobby no player is on a team yet and the engine returns nil (game 256: pairs(nil) here). An empty answer
	-- is not cached, so the Dire order is built once the players are there.
	local players = originalGetTeamPlayers(team)
	if players == nil or #players == 0 then
		return {}
	end
	if team == TEAM_DIRE then
		if cachedDirePlayers ~= nil then
			return cachedDirePlayers
		end
		local humanPlayers = {}
		for _, playerId in pairs(players) do
			if not IsPlayerBot(playerId) then
				table.insert(humanPlayers, playerId)
			end
		end
		if #humanPlayers > 0 then
			local direSlots = { 5, 6, 7, 8, 9 }
			players = {}
			for i = 1, #direSlots do
				table.insert(players, direSlots[i])
			end
			for i = 1, #humanPlayers do
				for j = 1, 5 do
					if humanPlayers[i] + 5 == direSlots[j] then
						players[j] = humanPlayers[i]
					end
				end
			end
			for i = #players, 1, -1 do
				local offset = 0
				if players[i] > 4 then
					for j = 1, #players do
						if players[j + i] ~= nil and players[j + i] < 5 then
							offset = offset + 1
						end
					end
					players[i] = players[i] + offset
				end
			end
		end
		cachedDirePlayers = players
	end
	return players
end
IsDebug = Utils.DebugMode
local SafeCallPerf = nil
local function LoadSafeCallPerf()
	if SafeCallPerf ~= nil then
		return SafeCallPerf
	end
	SafeCallPerf = false
	local ok, MatchTrace = pcall(require, GetScriptDirectory() .. "/lib/systems/match_trace")
	if ok and MatchTrace and MatchTrace.PerfEnabled and MatchTrace.PerfEnabled() and MatchTrace.PerfSample then
		SafeCallPerf = MatchTrace
	end
	return SafeCallPerf
end
-- Every Lua mode Think is also skipped while a tower-deflect walk-out moves the bot (#371, game 206 t=1503-1515: Sniper's walk-out under the
-- Radiant top T2 ran while push_tower_top, then attack, was the mode; the walk's move goes out from ItemUsageThink).
-- LaneTowerRules.DeflectWalkModeHold reads bot._deaggroWalk, the walk-out's state. One line per walk:
-- [SHy-AGGRO] t= <hero> tower-deflect-walk-yield mode=<the active mode, whose Think waits>. Loaded on first use.
-- Checked in OhaCastGuard (below) after the alive check, so it sits apart from the other guard edits.
local DeflectWalkRules = nil
local DeflectModeNames = nil
local function DeflectWalkHold(bot)
	if bot._deaggroWalk == nil then
		return false
	end
	if DeflectWalkRules == nil then
		local ok, rules = pcall(require, GetScriptDirectory() .. "/lib/systems/lane_tower_rules")
		DeflectWalkRules = ok and rules or false
	end
	if DeflectWalkRules == false then
		return false
	end
	local hold, first = DeflectWalkRules.DeflectWalkModeHold(bot._deaggroWalk, DotaTime())
	if first then
		if DeflectModeNames == nil then
			DeflectModeNames = {}
			for name, id in pairs(_G) do
				if type(name) == "string" and type(id) == "number" and string.sub(name, 1, 9) == "BOT_MODE_" then
					if string.sub(name, 1, 16) ~= "BOT_MODE_DESIRE_" then
						DeflectModeNames[id] = string.lower(string.sub(name, 10))
					end
				end
			end
		end
		local activeMode = bot:GetActiveMode()
		local mode = DeflectModeNames[activeMode] or tostring(activeMode)
		pcall(
			print,
			string.format(
				"[SHy-AGGRO] t=%.0f %s tower-deflect-walk-yield mode=%s",
				DotaTime(),
				(string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")),
				mode
			)
		)
	end
	return hold
end
-- A mode Think that runs during a cast point or a channel replaces it with its own order. Game 029,
-- 27:48: Techies' escape Blast Off (1s cast point) was cancelled while he was in a defend mode.
-- Every mode Think wrapped here (name ending in _Think) is skipped while the bot casts or
-- channels; farm, ward, Roshan and lotus Thinks call OhaCastGuard themselves.
-- Also skipped while the last-hit overlay owns a hit (#165, game 064: the mode's own move / push / attack order
-- replaced the overlay's swing; bots/lib/systems/last_hit_overlay.lua HoldModeThink). Loaded on first use.
local LastHitOverlay = nil
local function LastHitHold(bot)
	if bot._lhOwn == nil then
		return false
	end
	if LastHitOverlay == nil then
		local ok, overlay = pcall(require, GetScriptDirectory() .. "/lib/systems/last_hit_overlay")
		LastHitOverlay = ok and overlay or false
	end
	return LastHitOverlay ~= false and LastHitOverlay.HoldModeThink(bot)
end
-- A passing hit while walking (#392, bots/lib/systems/walk_hit.lua) holds the mode's Think until its attack point, so
-- the mode's move order does not cancel the wind-up. Loaded on first use.
local WalkHit = nil
local function WalkHitHold(bot)
	if bot._walkHit == nil then
		return false
	end
	if WalkHit == nil then
		local ok, walkHit = pcall(require, GetScriptDirectory() .. "/lib/systems/walk_hit")
		WalkHit = ok and walkHit or false
	end
	return WalkHit ~= false and WalkHit.HoldModeThink(bot)
end
function OhaCastGuard(bot)
	-- The last-hit overlay holds its hit (#165); checked first so it sits apart from other guard edits (#36).
	if bot ~= nil and bot:IsAlive() and LastHitHold(bot) then
		return true
	end
	if bot ~= nil and bot:IsAlive() and WalkHitHold(bot) then
		return true
	end
	if bot == nil or not bot:IsAlive() then
		return false
	end
	if DeflectWalkHold(bot) then
		return true
	end
	-- A hero file's own hold (Puck's Phase Shift: the API shows neither the channel nor the modifier, #36).
	if bot._castHoldUntil ~= nil and DotaTime() < bot._castHoldUntil then
		return true
	end
	-- Denying our own low tower (#521, bots/lib/systems/tower_deny.lua): no mode replaces the attack order.
	if bot._towerDenyUntil ~= nil and DotaTime() < bot._towerDenyUntil then
		return true
	end
	-- Standing still under Rupture / in an active minefield (#510, bots/lib/systems/hold_still.lua): no mode moves it.
	local holdStill = bot._holdStill
	if holdStill ~= nil and holdStill.untilAt ~= nil and DotaTime() < holdStill.untilAt then
		return true
	end
	return bot:IsCastingAbility() or bot:IsChanneling()
end
function SafeCall(fn, fallback, name)
	local isThink = type(name) == "string" and string.sub(name, -6) == "_Think"
	return function(...)
		if isThink then
			local guardOk, guarded = pcall(function()
				return OhaCastGuard(GetBot())
			end)
			if guardOk and guarded then
				return fallback
			end
		end
		local perf = LoadSafeCallPerf()
		local startTime = nil
		if perf and RealTime then
			startTime = RealTime()
		end
		local ok, result1, result2, result3 = pcall(fn, ...)
		if startTime ~= nil and perf then
			perf.PerfSample(name or "SafeCall", RealTime() - startTime)
		end
		if ok then
			return result1, result2, result3
		end
		local heroPrefix = ""
		pcall(function()
			heroPrefix = GetBot():GetUnitName() .. " "
		end)
		log("[ERROR] %s%s: %s", heroPrefix, name or "unknown", tostring(result1))
		-- log() is silent unless debug is on, so these errors were never seen. Print the first 3
		-- per wrapped function as [SHy-ERROR].
		_G.OHA_SAFECALL_ERRS = _G.OHA_SAFECALL_ERRS or {}
		local key = name or "unknown"
		local errorCount = (_G.OHA_SAFECALL_ERRS[key] or 0) + 1
		_G.OHA_SAFECALL_ERRS[key] = errorCount
		if errorCount <= 3 then
			pcall(print, string.format("[SHy-ERROR] t=%.1f %s%s: %s", DotaTime(), heroPrefix, key, tostring(result1)))
		end
		-- First error only: run it once more under xpcall to print the stack trace (the line
		-- above names only the innermost line, e.g. utils.lua:525). Kept off the hot path.
		if errorCount == 1 and debug ~= nil and debug.traceback ~= nil then
			local args = { ... }
			local argCount = select("#", ...)
			local unpackFn = unpack or table.unpack
			local retryOk, retryError = xpcall(function()
				return fn(unpackFn(args, 1, argCount))
			end, function(err)
				local tracebackOk, traceText = pcall(debug.traceback, tostring(err), 2)
				return tracebackOk and traceText or tostring(err)
			end)
			if not retryOk then
				pcall(print, "[SHy-ERROR] trace " .. key .. ": " .. (string.gsub(tostring(retryError), "\n", " | ")))
			end
		end
		return fallback
	end
end
local cachedIsLanMode = nil
function IsLanMode()
	if cachedIsLanMode ~= nil then
		return cachedIsLanMode
	end
	local ok, lanValue = pcall(function()
		return Convars:GetInt("sv_lan")
	end)
	if ok and lanValue ~= nil then
		cachedIsLanMode = lanValue == 1
	else
		cachedIsLanMode = false
	end
	return cachedIsLanMode
end
local originalGetUnitToUnitDistance = GetUnitToUnitDistance
function GetUnitToUnitDistance(unit, target)
	if not unit then
		return 1000
	end
	if target == nil or pcall(function()
		return target:GetLocation()
	end) == false then
		return 1000
	end
	return originalGetUnitToUnitDistance(unit, target)
end
local originalGetUnitToLocationDistance = GetUnitToLocationDistance
function GetUnitToLocationDistance(unit, location)
	if unit == nil then
		log("[OVERRIDE] GetUnitToLocationDistance nil unit\n%s", getStackTrace(2))
		return 1000
	end
	if location == nil or type(location) ~= "userdata" then
		log(
			"[OVERRIDE] GetUnitToLocationDistance bad location (type=%s) for %s\n%s",
			type(location),
			tostring(unit and unit.GetUnitName and unit:GetUnitName()),
			getStackTrace(2)
		)
		return 1000
	end
	return originalGetUnitToLocationDistance(unit, location)
end
-- WasRecentlyDamagedByAnyHero: nil for a unit that is not a hero; false, without the engine, for a hero not on our team
-- (#627: the engine refuses it with a console warning per call). bots/lib/systems/unit_read_guard.lua.
require(GetScriptDirectory() .. "/lib/systems/unit_read_guard").Install(CDOTA_Bot_Script, { log = DebugLogOn() })
-- GetIncomingTrackingProjectiles: one engine call per unit per frame (#543: every projectile the engine returns leaks
-- Lua memory, and nothing frees it). bots/lib/systems/projectile_reads.lua.
require(GetScriptDirectory() .. "/lib/systems/projectile_reads").Install(CDOTA_Bot_Script, { log = DebugLogOn() })
local originalGetNearbyTowers = CDOTA_Bot_Script.GetNearbyTowers
function CDOTA_Bot_Script:GetNearbyTowers(radius, isEnemy)
	if not self:IsHero() then
		return nil
	end
	return originalGetNearbyTowers(self, math.min(radius, 1600), isEnemy)
end
local originalIsIllusion = CDOTA_Bot_Script.IsIllusion
function CDOTA_Bot_Script:IsIllusion()
	if not self:IsHero() then
		return nil
	end
	if not self:CanBeSeen() then
		return nil
	end
	-- The engine only answers for teammates and logs a warning on every other call.
	if self:GetTeam() ~= GetTeam() then
		return self:HasModifier("modifier_illusion")
	end
	return originalIsIllusion(self)
end
local originalHasModifier = CDOTA_Bot_Script.HasModifier
function CDOTA_Bot_Script:HasModifier(modifierName)
	if not self:CanBeSeen() then
		return false
	end
	return originalHasModifier(self, modifierName)
end
-- Lotus pools report CanBeSeen() while fogged, then NumModifiers logs a warning.
local lotusPoolNumModifiers = CDOTA_Bot_Script.NumModifiers
function CDOTA_Bot_Script:NumModifiers()
	if self ~= nil and self.GetUnitName ~= nil and self:GetUnitName() == "npc_dota_lotus_pool" then
		return 0
	end
	return lotusPoolNumModifiers(self)
end
local originalGetLocation = CDOTA_Bot_Script.GetLocation
function CDOTA_Bot_Script:GetLocation()
	if self == nil or not self:IsBuilding() and not self:CanBeSeen() then
		return nil
	end
	return originalGetLocation(self)
end
local originalGetMagicResist = CDOTA_Bot_Script.GetMagicResist
function CDOTA_Bot_Script:GetMagicResist()
	if self == nil or not self:CanBeSeen() then
		return 1
	end
	return originalGetMagicResist(self)
end
local originalIsInvulnerable = CDOTA_Bot_Script.IsInvulnerable
function CDOTA_Bot_Script:IsInvulnerable()
	if not self:CanBeSeen() then
		return false
	end
	if self:HasModifier("modifier_dazzle_nothl_projection_soul_debuff") then
		return false
	end
	return originalIsInvulnerable(self)
end
local originalIsAttackImmune = CDOTA_Bot_Script.IsAttackImmune
function CDOTA_Bot_Script:IsAttackImmune()
	if not self:CanBeSeen() then
		return false
	end
	return originalIsAttackImmune(self)
end
local originalIsUsingAbility = CDOTA_Bot_Script.IsUsingAbility
function CDOTA_Bot_Script:IsUsingAbility()
	if not self:CanBeSeen() or not self:IsHero() then
		return false
	end
	return originalIsUsingAbility(self)
end
local originalIsChanneling = CDOTA_Bot_Script.IsChanneling
function CDOTA_Bot_Script:IsChanneling()
	if not self:CanBeSeen() then
		return false
	end
	return originalIsChanneling(self)
end
local originalGetAttackTarget = CDOTA_Bot_Script.GetAttackTarget
function CDOTA_Bot_Script:GetAttackTarget()
	if not self:CanBeSeen() then
		return nil
	end
	return originalGetAttackTarget(self)
end
local originalGetNearbyHeroes = CDOTA_Bot_Script.GetNearbyHeroes
function CDOTA_Bot_Script:GetNearbyHeroes(radius, isEnemy, botMode)
	if not self:CanBeSeen() then
		return nil
	end
	return originalGetNearbyHeroes(self, math.min(radius, 1600), isEnemy, botMode)
end
local originalIsMagicImmune = CDOTA_Bot_Script.IsMagicImmune
function CDOTA_Bot_Script:IsMagicImmune()
	if not self then
		return false
	end
	if self:CanBeSeen() then
		if
			originalIsMagicImmune(self)
			or self:HasModifier("modifier_magic_immune")
			or self:HasModifier("modifier_juggernaut_blade_fury")
			or self:HasModifier("modifier_life_stealer_rage")
			or self:HasModifier("modifier_black_king_bar_immune")
			or self:HasModifier("modifier_huskar_life_break_charge")
			or self:HasModifier("modifier_grimstroke_scepter_buff")
			or self:HasModifier("modifier_pangolier_rollup")
			or self:HasModifier("modifier_lion_mana_drain_immunity")
			or self:HasModifier("modifier_dawnbreaker_fire_wreath_magic_immunity_tooltip")
			or self:HasModifier("modifier_rattletrap_cog_immune")
			or self:HasModifier("modifier_legion_commander_press_the_attack_immunity")
		then
			return true
		end
	end
	return false
end
local originalRandomFloat = RandomFloat
local epsilon = 0.00000001
function RandomFloat(min, max)
	return min + math.random() * (max - min + epsilon)
end
local originalGetNearbyNeutralCreeps = CDOTA_Bot_Script.GetNearbyNeutralCreeps
function CDOTA_Bot_Script:GetNearbyNeutralCreeps(radius)
	return originalGetNearbyNeutralCreeps(self, math.min(radius, 1600))
end
local originalGetNearbyLaneCreeps = CDOTA_Bot_Script.GetNearbyLaneCreeps
function CDOTA_Bot_Script:GetNearbyLaneCreeps(radius, isEnemy)
	return originalGetNearbyLaneCreeps(self, math.min(radius, 1600), isEnemy)
end
local originalGetNearbyCreeps = CDOTA_Bot_Script.GetNearbyCreeps
function CDOTA_Bot_Script:GetNearbyCreeps(radius, isEnemy)
	return originalGetNearbyCreeps(self, math.min(radius, 1600), isEnemy)
end
local originalGetUnitName = CDOTA_Bot_Script.GetUnitName
function CDOTA_Bot_Script:GetUnitName()
	local unitName = originalGetUnitName(self)
	if string.find(unitName, "lone_druid_bear") then
		unitName = "npc_dota_hero_lone_druid_bear"
	end
	return unitName
end
local originalGetCastRange = CDOTABaseAbility_BotScript.GetCastRange
function CDOTABaseAbility_BotScript:GetCastRange()
	local bot = GetBot()
	if self then
		local castRange = self:GetSpecialValueInt("AbilityCastRange")
		if castRange == 0 then
			castRange = originalGetCastRange(self)
		end
		if bot then
			for i = 0, 7 do
				local ability = bot:GetAbilityInSlot(i)
				if ability and ability:IsTrained() then
					local abilityName = ability:GetName()
					if abilityName == "keeper_of_the_light_spirit_form" then
						if bot:HasModifier("modifier_keeper_of_the_light_spirit_form") then
							castRange = castRange + ability:GetSpecialValueInt("cast_range")
						end
					elseif abilityName == "rubick_arcane_supremacy" then
						castRange = castRange + ability:GetSpecialValueInt("cast_range")
					end
				end
			end
			local itemSlots = { 0, 1, 2, 3, 4, 5, 16, 17 }
			for i = 1, #itemSlots do
				local item = bot:GetItemInSlot(itemSlots[i])
				if item then
					local itemName = item:GetName()
					if itemName == "item_aether_lens" then
						castRange = castRange + item:GetSpecialValueInt("cast_range_bonus")
					elseif itemName == "item_ethereal_blade" then
						castRange = castRange + item:GetSpecialValueInt("bonus_cast_range")
					elseif itemName == "item_magnifying_monocle" then
						castRange = castRange + item:GetSpecialValueInt("bonus_cast_range")
					elseif itemName == "item_enhancement_keen_eyed" then
						castRange = castRange + item:GetSpecialValueInt("cast_range_bonus")
					elseif itemName == "item_enhancement_mystical" then
						castRange = castRange + item:GetSpecialValueInt("bonus_cast_range")
					elseif itemName == "item_enhancement_boundless" then
						castRange = castRange + item:GetSpecialValueInt("bonus_cast_range")
					elseif string.find(itemName, "item_dagon") then
						local hasAetherLens = false
						for slot = 0, 5 do
							local otherItem = bot:GetItemInSlot(slot)
							if
								otherItem
								and otherItem ~= item
								and string.find(otherItem:GetName(), "item_aether_lens")
							then
								hasAetherLens = true
								break
							end
						end
						if not hasAetherLens then
							castRange = castRange + item:GetSpecialValueInt("cast_range_bonus")
						end
					end
				end
			end
		end
		return castRange
	end
	return originalGetCastRange(self)
end
local originalGetAbilityByName = CDOTA_Bot_Script.GetAbilityByName
function CDOTA_Bot_Script:GetAbilityByName(abilityName)
	if abilityName == nil or abilityName == "" then
		return nil
	end
	return originalGetAbilityByName(self, abilityName)
end
local originalFindAbilityByName = FindAbilityByName
if originalFindAbilityByName then
	function FindAbilityByName(abilityName)
		if abilityName == nil or abilityName == "" then
			return nil
		end
		return originalFindAbilityByName(abilityName)
	end
end
-- Map and system abilities every hero carries hidden: outpost capture (ability_capture),
-- lamps, Twin Gates (twin_gate_portal_warp), Underlord portals, plus/seasonal. They are
-- meant to be cast while hidden; refusing them left heroes standing at an outpost forever.
-- Life Stealer's Consume has the hidden flag in the game file; the creep he is inside of casts it (#14).
local function IsHiddenByDesign(ability)
	local ok, name = pcall(function()
		return ability:GetName()
	end)
	if not ok or type(name) ~= "string" then
		return false
	end
	return string.sub(name, 1, 8) == "ability_"
		or name == "life_stealer_consume"
		or string.find(name, "_portal_warp", 1, true) ~= nil
		or string.sub(name, 1, 5) == "plus_"
		or string.sub(name, 1, 9) == "seasonal_"
end
-- Filled in below, once CastRefused exists.
local CastRefusedEarly = function() end
-- #510: while a bot stands still under Rupture / in a minefield (bots/lib/systems/hold_still.lua), a cast that moves
-- it or would walk it into range, and an attack that would walk it, do not go out ([SHy-HOLDSTILL] cast-skip).
-- Only units with a hold (bot._holdStill) load the module. Loaded on first use.
local HoldStill = nil
local function HoldStillBlocks(self, ability, target, kind)
	if self == nil or self._holdStill == nil then
		return false
	end
	if HoldStill == nil then
		local ok, module = pcall(require, GetScriptDirectory() .. "/lib/systems/hold_still")
		HoldStill = ok and module or false
	end
	if HoldStill == false then
		return false
	end
	local ok, blocked
	if kind == "attack" then
		ok, blocked = pcall(HoldStill.AttackBlocked, self, target)
	elseif kind == "sent" then
		-- The order goes out now: counted for the end line (casts=).
		pcall(HoldStill.CastSent, self, ability)
		return false
	else
		ok, blocked = pcall(HoldStill.CastBlocked, self, ability, target, kind)
	end
	return ok and blocked == true
end
local originalActionUseAbility = CDOTA_Bot_Script.Action_UseAbility
function CDOTA_Bot_Script:Action_UseAbility(ability)
	if ability == nil or ability:IsHidden() and not IsHiddenByDesign(ability) then
		CastRefusedEarly(self, ability, "Action_UseAbility")
		return nil
	end
	if HoldStillBlocks(self, ability, nil, "none") then
		return nil
	end
	-- The last cast order, for [SHy-STUCK] last= (#203, game 101 t=1660: action=6 using=true active=-).
	self._lastCastAbility, self._lastCastAt = ability, DotaTime()
	HoldStillBlocks(self, ability, nil, "sent")
	return originalActionUseAbility(self, ability)
end
local originalActionPushUseAbility = CDOTA_Bot_Script.ActionPush_UseAbility
function CDOTA_Bot_Script:ActionPush_UseAbility(ability)
	if ability == nil or ability:IsHidden() and not IsHiddenByDesign(ability) then
		CastRefusedEarly(self, ability, "ActionPush_UseAbility")
		return nil
	end
	if HoldStillBlocks(self, ability, nil, "none") then
		return nil
	end
	self._lastCastAbility, self._lastCastAt = ability, DotaTime()
	HoldStillBlocks(self, ability, nil, "sent")
	return originalActionPushUseAbility(self, ability)
end
-- Every targeted or queued cast refuses a hidden ability or a missing/wrong target before it
-- reaches the server. A hidden ability (Minefield Sign without Scepter) still reports
-- IsFullyCastable, so a hero kept ordering it every think and stood still.
local castRefusedAt = {}
local function CastRefused(self, ability, method, why)
	local name = "nil"
	if ability ~= nil then
		local ok, rawName = pcall(function()
			return ability:GetName()
		end)
		name = ok and tostring(rawName) or "?"
	end
	local hero = (string.gsub(tostring(self:GetUnitName()), "npc_dota_hero_", ""))
	local key = hero .. "|" .. name .. "|" .. why
	if DotaTime() < (castRefusedAt[key] or -999) then
		return
	end
	castRefusedAt[key] = DotaTime() + 30
	pcall(print, string.format("[SHy-CAST] t=%.0f %s %s %s refused=%s", DotaTime(), hero, method, name, why))
end
CastRefusedEarly = function(self, ability, method)
	CastRefused(self, ability, method, ability == nil and "nil-ability" or "hidden")
end
local function IsVector(value)
	if value == nil then
		return false
	end
	local ok, x = pcall(function()
		return value.x
	end)
	return ok and type(x) == "number"
end
-- [SHy-CURSE] (bots/lib/systems/curse_log.lua): a unit-target spell or item ordered on an enemy under Winter's Curse.
-- Log only, the cast goes on unchanged. Loaded on first use.
local CurseLog = nil
local function LogCurseCast(self, ability, target)
	if CurseLog == nil then
		local ok, curseLog = pcall(require, GetScriptDirectory() .. "/lib/systems/curse_log")
		CurseLog = ok and curseLog or false
	end
	if CurseLog then
		pcall(CurseLog.OnCast, self, ability, target)
	end
end
-- [SHy-CHAIN] (bots/lib/systems/chain_rules.lua, #228): a listed stun or hex ordered on an enemy hero whose running
-- stun outlasts the new one's landing is held (refused, the bot attacks him) until the time left is down to what it
-- needs, so the stuns follow each other instead of overlapping; one ordered on another hero while the team focuses
-- one goes to the focus hero (focus follow). Loaded on first use.
local ChainRules = nil
local function ChainHold(self, ability, target, targetKind)
	if ChainRules == nil then
		local ok, chain = pcall(require, GetScriptDirectory() .. "/lib/systems/chain_rules")
		ChainRules = ok and chain or false
	end
	if not ChainRules then
		return false
	end
	local ok, hold, redirect = pcall(ChainRules.OnCast, self, ability, target, targetKind)
	if not ok and not ChainRules.errorPrinted then
		-- Once per game: a broken hook would silently remove the rule.
		ChainRules.errorPrinted = true
		local hero = (string.gsub(tostring(self:GetUnitName()), "npc_dota_hero_", ""))
		pcall(print, string.format("[SHy-CHAIN] t=%.0f %s error where=cast err=%s", DotaTime(), hero, tostring(hold)))
	end
	return ok and hold == true, ok and redirect or nil
end
-- [SHy-FIGHT] wraith-skip (#482, bots/lib/systems/wraith_rules.lua): an enemy Wraith King in his Wraith form dies when
-- it ends, so no damage goes on him. A unit-target cast on him goes out only when it is a disable; an attack order
-- (Action_AttackUnit, ActionQueue_AttackUnit) goes to another enemy hero in reach, or is dropped (the bot's mode gives
-- its next order). Valve's own attack mode gives its orders in the engine, where no hook sees them. Loaded on first use.
local WraithRules = nil
local function WraithLoad()
	if WraithRules == nil then
		local ok, rules = pcall(require, GetScriptDirectory() .. "/lib/systems/wraith_rules")
		WraithRules = ok and rules or false
	end
	return WraithRules
end
local function IsEnemyHeroUnit(self, unit)
	local ok, yes = pcall(function()
		return unit:IsHero() and unit:GetTeam() ~= self:GetTeam() and unit:CanBeSeen() and unit:IsAlive()
	end)
	return ok and yes == true
end
local function IsWraithUnit(unit)
	local rules = WraithLoad()
	if not rules then
		return false
	end
	local ok, yes = pcall(rules.IsWraith, function(name)
		return unit:HasModifier(name)
	end)
	return ok and yes == true
end
local function WraithLog(self, kind, extra)
	if WraithLoad() then
		WraithRules.LogSkip(self:GetUnitName(), kind, extra)
	end
end
-- An attack order on an enemy Wraith: the other enemy hero in reach it goes to (nil: drop the order). handled is false
-- when the target is not a Wraith (the order goes out as given).
local function WraithAttackRedirect(self, target)
	if not IsEnemyHeroUnit(self, target) or not IsWraithUnit(target) then
		return false, nil
	end
	local reach = self:GetAttackRange()
	local candidates, units = {}, {}
	local okList, list = pcall(function()
		return self:GetNearbyHeroes(math.min(1600, reach + WraithRules.REDIRECT_PAD), true, BOT_MODE_NONE)
	end)
	for _, unit in ipairs(okList and list or {}) do
		if unit ~= target and IsEnemyHeroUnit(self, unit) then
			local okIll, illusion = pcall(function()
				return unit:IsIllusion()
			end)
			units[#units + 1] = unit
			candidates[#candidates + 1] = {
				dist = GetUnitToUnitDistance(self, unit),
				wraith = IsWraithUnit(unit),
				illusion = okIll and illusion == true,
			}
		end
	end
	local pick = WraithRules.PickRedirect(candidates, reach)
	if pick == nil then
		WraithLog(self, "attack", "to=none")
		return true, nil
	end
	local other = units[pick]
	WraithLog(
		self,
		"attack",
		string.format(
			"to=%s dist=%d",
			(string.gsub(tostring(other:GetUnitName()), "npc_dota_hero_", "")),
			math.floor(candidates[pick].dist)
		)
	)
	return true, other
end
-- #482: a queued attack on an enemy Wraith goes to another enemy hero in reach, or is not queued.
local originalActionQueueAttackUnit = CDOTA_Bot_Script.ActionQueue_AttackUnit
if originalActionQueueAttackUnit ~= nil then
	function CDOTA_Bot_Script:ActionQueue_AttackUnit(target, isOnce)
		if target ~= nil then
			local wraith, other = WraithAttackRedirect(self, target)
			if wraith then
				if other == nil then
					return
				end
				return originalActionQueueAttackUnit(self, other, isOnce)
			end
		end
		return originalActionQueueAttackUnit(self, target, isOnce)
	end
end
-- A unit-target cast on an enemy Wraith: true when it must not go out (not a disable).
local function WraithCastBlocked(self, ability, target)
	if not IsEnemyHeroUnit(self, target) then
		return false
	end
	if not IsWraithUnit(target) then
		return false
	end
	local okName, name = pcall(function()
		return ability:GetName()
	end)
	if okName and WraithRules.CastAllowed(name) then
		return false
	end
	WraithLog(self, "nuke", "spell=" .. tostring(okName and name or "?"))
	return true
end
local function GuardCast(method, targetKind)
	local original = CDOTA_Bot_Script[method]
	if original == nil then
		return
	end
	CDOTA_Bot_Script[method] = function(self, ability, target, ...)
		if ability == nil then
			CastRefused(self, ability, method, "nil-ability")
			return nil
		end
		local okHidden, hidden = pcall(function()
			return ability:IsHidden()
		end)
		if okHidden and hidden and not IsHiddenByDesign(ability) then
			CastRefused(self, ability, method, "hidden")
			return nil
		end
		if targetKind == "location" and not IsVector(target) then
			CastRefused(self, ability, method, target == nil and "nil-location" or "not-a-location")
			return nil
		end
		if targetKind == "entity" and (target == nil or IsVector(target)) then
			CastRefused(self, ability, method, target == nil and "nil-target" or "location-as-target")
			return nil
		end
		if targetKind == "tree" and target == nil then
			CastRefused(self, ability, method, "nil-tree")
			return nil
		end
		if targetKind == "entity" and WraithCastBlocked(self, ability, target) then
			return nil
		end
		-- #510: a standing bot casts nothing that moves it or walks it into range; before the cast stamp, which marks
		-- an order that goes out (hold_still.lua gives no stop or attack order right after it).
		if HoldStillBlocks(self, ability, target, targetKind) then
			return nil
		end
		self._lastCastAbility, self._lastCastAt = ability, DotaTime()
		if targetKind == "entity" then
			LogCurseCast(self, ability, target)
		end
		if targetKind == "entity" or targetKind == "location" then
			-- The chain may hold the disable, or send it to the team's focus hero (redirect: a unit or his spot).
			local hold, redirect = ChainHold(self, ability, target, targetKind)
			if hold then
				return nil
			end
			if redirect ~= nil then
				target = redirect
				-- #510: the focus hero may stand further away than the first target.
				if HoldStillBlocks(self, ability, target, targetKind) then
					return nil
				end
			end
		end
		HoldStillBlocks(self, ability, target, "sent")
		-- A no-target cast takes only the ability. Do not hand the engine an extra nil.
		if targetKind == "none" then
			return original(self, ability)
		end
		return original(self, ability, target, ...)
	end
end
for _, spec in ipairs({
	{ "Action_UseAbilityOnLocation", "location" },
	{ "ActionQueue_UseAbilityOnLocation", "location" },
	{ "ActionPush_UseAbilityOnLocation", "location" },
	{ "Action_UseAbilityOnEntity", "entity" },
	{ "ActionQueue_UseAbilityOnEntity", "entity" },
	{ "ActionPush_UseAbilityOnEntity", "entity" },
	{ "Action_UseAbilityOnTree", "tree" },
	{ "ActionQueue_UseAbilityOnTree", "tree" },
	{ "ActionPush_UseAbilityOnTree", "tree" },
	{ "ActionQueue_UseAbility", "none" },
}) do
	GuardCast(spec[1], spec[2])
end
local originalActionAttackUnit = CDOTA_Bot_Script.Action_AttackUnit
-- #348 (rc/v0.14 free game, t=1389): the engine refused attack orders on another bot's hero ("'CDOTA_Bot_Script::
-- Action_AttackUnit' called on an entity (npc_dota_hero_phantom_lancer ...) that isn't the currently running bot or
-- its minions!", twice, in-game console only), so some code path orders a hero it does not run. A hero or hero
-- illusion of another player is not ordered: the engine would refuse it anyway. Minions keep their own owner's
-- player ID (illusions, Meepo clones, Tempest Double), and non-hero units are not checked. One line per running
-- bot, unit and mode per 30 s names the path: `[SHy-API] foreign-order fn= bot= mode= unit= illusion= target=`.
local foreignOrderLogAt = {}
local function ForeignHeroOrder(self, fn, target)
	local ok, foreign, running = pcall(function()
		local bot = GetBot()
		if bot == nil or self == bot or not self:IsHero() then
			return false, bot
		end
		local own, mine = self:GetPlayerID(), bot:GetPlayerID()
		return type(own) == "number" and type(mine) == "number" and own ~= mine, bot
	end)
	if not ok or not foreign then
		return false
	end
	pcall(function()
		local mode = running:GetActiveMode()
		local key = running:GetUnitName() .. "|" .. self:GetUnitName() .. "|" .. tostring(mode)
		if (foreignOrderLogAt[key] or -999) + 30 <= DotaTime() then
			foreignOrderLogAt[key] = DotaTime()
			print(
				string.format(
					"[SHy-API] t=%.0f %s foreign-order fn=%s mode=%s unit=%s illusion=%s target=%s",
					DotaTime(),
					(string.gsub(running:GetUnitName(), "npc_dota_hero_", "")),
					fn,
					tostring(mode),
					(string.gsub(self:GetUnitName(), "npc_dota_hero_", "")),
					tostring(self:IsIllusion()),
					target ~= nil and tostring(target:GetUnitName()) or "-"
				)
			)
		end
	end)
	return true
end
function CDOTA_Bot_Script:Action_AttackUnit(target, isOnce)
	if ForeignHeroOrder(self, "Action_AttackUnit", target) then
		return
	end
	if target == nil then
		log(
			"[OVERRIDE] Action_AttackUnit nil target for %s\n%s",
			tostring(self and self:GetUnitName()),
			getStackTrace(2)
		)
		return
	end
	-- #510: a bot standing still under Rupture / in a minefield gives no attack order that walks it.
	if HoldStillBlocks(self, nil, target, "attack") then
		return
	end
	-- #482: no hits on an enemy Wraith: another enemy hero in reach takes the attack, or none goes out.
	local wraith, other = WraithAttackRedirect(self, target)
	if wraith then
		if other == nil then
			return
		end
		return originalActionAttackUnit(self, other, isOnce)
	end
	return originalActionAttackUnit(self, target, isOnce)
end
local originalGetAssignedLane = CDOTA_Bot_Script.GetAssignedLane
function CDOTA_Bot_Script:GetAssignedLane()
	if not self or self:GetTeam() ~= GetTeam() then
		log(
			"[OVERRIDE] GetAssignedLane on non-teammate: unit=%s unitTeam=%s runningTeam=%s\n%s",
			tostring(self and self:GetUnitName()),
			tostring(self and self:GetTeam()),
			tostring(GetTeam()),
			getStackTrace(2)
		)
		return LANE_NONE
	end
	return originalGetAssignedLane(self)
end
local originalGetTarget = CDOTA_Bot_Script.GetTarget
-- The engine answers GetTarget only for our own team ("called on an entity (...) that is not a teammate!" in the in-game
-- console, every think a script asks it about an enemy hero; #348, the 5v5 game after game 190). An enemy has no
-- readable mode target: nil, as for a non-bot.
function CDOTA_Bot_Script:GetTarget()
	if not self or not self:IsBot() or self:GetTeam() ~= GetTeam() then
		return nil
	end
	return originalGetTarget(self)
end
local originalGetAttackRange = CDOTA_Bot_Script.GetAttackRange
function CDOTA_Bot_Script:GetAttackRange()
	if not self:CanBeSeen() then
		return 200
	end
	return originalGetAttackRange(self)
end
local originalSwapItems = CDOTA_Bot_Script.ActionImmediate_SwapItems
-- The engine's own swap for the item swap probe (#218): it tests the bot API, not the rules below.
require(GetScriptDirectory() .. "/lib/systems/swap_probe").SetRawSwap(originalSwapItems)
-- Gap between two swaps of the same pair of items: the game puts an item moved out of the
-- backpack on a 6s cooldown, plus 5s, so two routines that want opposite slots for the same
-- items cannot ping-pong them and keep both on cooldown.
local swapPairGap = 6 + 5
-- Backpack items allowed into the main inventory during a fight (names without "item_").
local SWAP_IN_DURING_FIGHT = {
	dust = true,
	cheese = true,
	famango = true,
	great_famango = true,
	greater_famango = true,
	roshans_banner = true,
	refresher_shard = true,
	blood_grenade = true,
	foragers_health = true,
	foragers_stats = true,
	foragers_mana = true,
	gem = true,
}
local function SwapMovesBranchToBackpack(self, fromSlot, toSlot)
	if toSlot < 6 or toSlot > 8 then
		return false
	end
	local item = self:GetItemInSlot(fromSlot)
	if item == nil or item:GetName() ~= "item_branches" then
		return false
	end
	local other = self:GetItemInSlot(toSlot)
	-- The grenade is only throwable from the main inventory. A branch can sit in the backpack for it.
	if other ~= nil and other:GetName() == "item_blood_grenade" then
		return false
	end
	return true
end
local function SlotName(unit, slot)
	local item = unit:GetItemInSlot(slot)
	return item ~= nil and (string.gsub(item:GetName(), "^item_", "")) or "-"
end
-- [SHy-ITEM]: every swap that touches the blood grenade, and why a blocked one was refused.
-- Swaps logged: the grenade, and (game 031: the banner never left the backpack in 24 tries, with
-- nothing in the log) the banner, Dust and Forager mushrooms.
local SWAP_WATCH = {
	blood_grenade = true,
	roshans_banner = true,
	dust = true,
	foragers_health = true,
	foragers_stats = true,
	foragers_mana = true,
	cheese = true,
	famango = true,
	great_famango = true,
	greater_famango = true,
	refresher_shard = true,
	gem = true,
}
local function LogGrenadeSwap(self, slotA, slotB, result)
	local nameA, nameB = SlotName(self, slotA), SlotName(self, slotB)
	if not SWAP_WATCH[nameA] and not SWAP_WATCH[nameB] then
		return
	end
	if result ~= "ok" then
		local key = result .. slotA .. ":" .. slotB
		if self._grenadeSwapLogKey == key and DotaTime() < (self._grenadeSwapLogAt or -999) then
			return
		end
		self._grenadeSwapLogKey = key
		self._grenadeSwapLogAt = DotaTime() + 5
	end
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s swap %d(%s)<->%d(%s) %s",
			DotaTime(),
			(string.gsub(self:GetUnitName(), "npc_dota_hero_", "")),
			slotA,
			nameA,
			slotB,
			nameB,
			result
		)
	)
end
-- Checks the last swap half a second later: did the two items actually trade places?
-- Logged for every swap that touched the grenade, and for the first 6 other swaps per bot,
-- to show whether backpack swaps work at all. Call once per think.
function VerifyLastSwap(self)
	local check = self._swapCheck
	if check == nil or DotaTime() < check.at + 0.5 then
		return
	end
	self._swapCheck = nil
	if check.nameA == "-" and check.nameB == "-" then
		return
	end
	local done = SlotName(self, check.a) == check.nameB and SlotName(self, check.b) == check.nameA
	local grenade = check.nameA == "blood_grenade" or check.nameB == "blood_grenade"
	if not done and grenade and not check.reversed then
		self._swapTryReverse = true
	end
	self._swapChecksLogged = self._swapChecksLogged or 0
	if not grenade then
		if self._swapChecksLogged >= 6 then
			return
		end
		self._swapChecksLogged = self._swapChecksLogged + 1
	end
	pcall(
		print,
		string.format(
			"[SHy-ITEM] t=%.0f %s %s %d(%s)<->%d(%s)%s now=%s,%s",
			DotaTime(),
			(string.gsub(self:GetUnitName(), "npc_dota_hero_", "")),
			done and "swap-done" or "swap-noop",
			check.a,
			check.nameA,
			check.b,
			check.nameB,
			check.reversed and " reversed" or "",
			SlotName(self, check.a),
			SlotName(self, check.b)
		)
	)
end
function CDOTA_Bot_Script:ActionImmediate_SwapItems(slotA, slotB)
	-- Every swap order our code gives this bot (the swap probe, #218, tells our moves from the engine's by it).
	self._swapCalls = (self._swapCalls or 0) + 1
	local forced = self._swapDespiteEnemies
	self._swapDespiteEnemies = nil
	-- A swap that must not wait for the 11s gap (the banner at the enemy base).
	local urgent = self._swapDespiteCooldown
	self._swapDespiteCooldown = nil
	-- A branch parked for any other item gets pulled straight back, and that round trip
	-- leaves it on cooldown. The grenade is the exception: it has to stay throwable.
	if SwapMovesBranchToBackpack(self, slotA, slotB) or SwapMovesBranchToBackpack(self, slotB, slotA) then
		LogGrenadeSwap(self, slotA, slotB, "blocked-branch-rule")
		return nil
	end
	-- The gap is per pair of items. It used to be one timer for every swap, so a routine that kept
	-- retrying one pair held up all the others (game 033: a Clarity/Dust swap that never took
	-- effect restarted it every 6-13s for 26 minutes). A pair that has not swapped yet starts in
	-- the past, so the pregame swap of a grenade bought into a full bag goes through at once.
	local nameA, nameB = SlotName(self, slotA), SlotName(self, slotB)
	local pairKey = nameA < nameB and (nameA .. "|" .. nameB) or (nameB .. "|" .. nameA)
	self._swapPairTime = self._swapPairTime or {}
	-- Hold swaps only during a fight. An item that comes out of the backpack cannot be used for 6s
	-- and the one sent in cannot be used at all, so a fight is the wrong moment to reshuffle. Any
	-- enemy hero within 1000 used to block every swap, which meant almost none in the laning stage
	-- (game 032: 67 logged swaps refused for enemies).
	local enemies = #(self:GetNearbyHeroes(700, true, BOT_MODE_NONE) or {})
	local mode = self:GetActiveMode()
	local fighting = self:WasRecentlyDamagedByAnyHero(3.0)
		or enemies > 0
			and (mode == BOT_MODE_ATTACK or mode == BOT_MODE_RETREAT or mode == BOT_MODE_TEAM_ROAM or mode == BOT_MODE_DEFEND_ALLY)
	-- Items that are worth bringing in mid-fight: used once and soon, and never moved back out
	-- (they are all in sCanNotSwitchItems, so no other routine picks them to make room).
	local incoming = (slotA >= 6 and slotA <= 8 and slotB <= 5) and nameA
		or ((slotB >= 6 and slotB <= 8 and slotA <= 5) and nameB or nil)
	local fightOk = fighting and incoming ~= nil and SWAP_IN_DURING_FIGHT[incoming] == true
	local cooldown = swapPairGap - (DotaTime() - (self._swapPairTime[pairKey] or -1000))
	if (forced or not fighting or fightOk) and (cooldown < 0 or urgent) then
		self._swapPairTime[pairKey] = DotaTime()
		-- After a swap the engine ignored, try the slots the other way round once.
		local reversed = self._swapTryReverse == true
		self._swapTryReverse = nil
		LogGrenadeSwap(
			self,
			slotA,
			slotB,
			(forced and "ok-forced" or (fighting and "ok-fight" or "ok")) .. (reversed and "-reversed" or "")
		)
		self._swapCheck = { a = slotA, b = slotB, nameA = nameA, nameB = nameB, at = DotaTime(), reversed = reversed }
		if reversed then
			return originalSwapItems(self, slotB, slotA)
		end
		return originalSwapItems(self, slotA, slotB)
	end
	if cooldown >= 0 then
		LogGrenadeSwap(self, slotA, slotB, string.format("blocked-cooldown(%.0fs)", cooldown))
	else
		LogGrenadeSwap(self, slotA, slotB, string.format("blocked-fight(enemies=%d)", enemies))
	end
	return nil
end
local originalMethodGetUnitToLocationDistance = CDOTA_Bot_Script.GetUnitToLocationDistance
function CDOTA_Bot_Script:GetUnitToLocationDistance(unit, location)
	if location == nil then
		log("[WARN] GetUnitToLocationDistance nil location for %s", self:GetUnitName())
		return 200
	end
	return originalMethodGetUnitToLocationDistance(self, unit, location)
end
local originalGetHealth = CDOTA_Bot_Script.GetHealth
function CDOTA_Bot_Script:GetHealth()
	if self == nil or not self:CanBeSeen() then
		return 666
	end
	local health = originalGetHealth(self)
	if self ~= nil and self:GetUnitName() == "npc_dota_hero_medusa" and health > 0 then
		local mana = self:GetMana()
		local absorbRatio = 0.95
		if self:GetLevel() < 12 then
			absorbRatio = 0.5
		end
		local damagePerMana = 2.6
		local bonusHealth = mana * damagePerMana * absorbRatio
		return health + bonusHealth
	end
	return health
end
local originalGetMaxHealth = CDOTA_Bot_Script.GetMaxHealth
-- GetMaxHealth on a unit we cannot see is refused by the engine ("called on an entity (...) that cannot be seen!") and
-- every refusal prints to the in-game console (#348; games 133-134: the enemy barracks near the high ground, FPS ~30).
-- So an unseen unit gets its last seen max HP (kept per unit name; a building's name is unique per team) or, for a
-- building never seen, the base health of its npc_units.txt entry (game data 2026-12-11), and the engine is not asked.
-- A call that still gets here prints `[SHy-API] unseen-read` once per unit per call site.
local seenMaxHealth = {}
local unseenReadLogged = {}
local BUILDING_BASE_HEALTH = {
	{ "_tower1_", 1800 },
	{ "_tower2_", 2500 },
	{ "_tower3_", 2500 },
	{ "_tower4", 2600 },
	{ "melee_rax", 2200 },
	{ "range_rax", 1300 },
	{ "_fort", 4500 },
}
local function UnseenMaxHealth(unitName)
	local kept = seenMaxHealth[unitName]
	if kept ~= nil then
		return kept
	end
	for i = 1, #BUILDING_BASE_HEALTH do
		if string.find(unitName, BUILDING_BASE_HEALTH[i][1], 1, true) then
			return BUILDING_BASE_HEALTH[i][2]
		end
	end
	return 666 -- the unseen GetHealth value: a ratio of 1
end
local function LogUnseenRead(unitName)
	-- The game's bot VM has no debug library (game 136: 30 errors "attempt to index global 'debug'" from here).
	local info = hasGetInfo and debug.getinfo(3, "Sl") or nil
	local from = info and (info.short_src .. ":" .. tostring(info.currentline)) or "?"
	local key = unitName .. "@" .. from
	if not unseenReadLogged[key] then
		unseenReadLogged[key] = true
		print(string.format("[SHy-API] t=%.0f unseen-read fn=GetMaxHealth unit=%s from=%s", DotaTime(), unitName, from))
	end
end
function CDOTA_Bot_Script:GetMaxHealth()
	if self == nil then
		return originalGetMaxHealth(self)
	end
	local unitName = self:GetUnitName()
	if not self:CanBeSeen() then
		LogUnseenRead(unitName)
		return UnseenMaxHealth(unitName)
	end
	local maxHealth = originalGetMaxHealth(self)
	if unitName == "npc_dota_hero_medusa" then
		local absorbRatio = 0.95
		if self:GetLevel() < 12 then
			absorbRatio = 0.5
		end
		local damagePerMana = 2.6
		local bonusMaxHealth = self:GetMaxMana() * damagePerMana * absorbRatio
		return maxHealth + bonusMaxHealth
	end
	if seenMaxHealth[unitName] ~= maxHealth then
		seenMaxHealth[unitName] = maxHealth
	end
	return maxHealth
end
-- GetBoundingRadius on a unit we cannot see is refused the same way (#348, the 5v5 game after game 190: many lines per
-- second for both teams' bottom T1 from the lane tower-reach checks). An unseen unit is answered without the engine: the
-- value kept from a visible read of the same name, else (towers and barracks only) the value kept for its mirror (the
-- name without goodguys_ / badguys_: our own tower of the same tier and lane), else the engine's value for its hull
-- type below. A visible read is the engine call plus one table lookup; the first one of each name is kept.
-- The fixed values are the engine's own, from the one-shot hull probe below (2026-12-18, both teams, t=5:
-- `[SHy-API] hull-radius team=radiant tower1=144 rax_melee=144 rax_range=144 fort=298.726 filler=96 creep_melee=16
-- creep_ranged=8 heroes=phantom_lancer:8,storm_spirit:24,...`; Dire the same except fort=373.962). The two Ancients
-- differ, so a fort has no mirror and each keeps its own value. Hull types are from the game data
-- (local/game-data/2026-12-11/scripts/npc): towers DOTA_HULL_SIZE_TOWER, barracks BARRACKS, fillers FILLER, melee creeps
-- REGULAR, ranged creeps SMALL; heroes HERO (24) from npc_dota_hero_base.txt, except the six hero files with
-- "BoundsHullName" "DOTA_HULL_SIZE_SMALL" (8, Phantom Lancer confirmed by the probe). Siege creeps (DOTA_HULL_SIZE_SIEGE)
-- were not probed and keep the default 24 (not verified). An unseen read prints
-- `[SHy-API] unseen-read fn=GetBoundingRadius` once per unit per call site.
local originalGetBoundingRadius = CDOTA_Bot_Script.GetBoundingRadius
local radiusByName = {}
local UNSEEN_UNIT_RADIUS = 24
local FORT_RADIUS = { npc_dota_goodguys_fort = 298.726, npc_dota_badguys_fort = 373.962 }
local SMALL_HULL_HEROES = {
	npc_dota_hero_hoodwink = true,
	npc_dota_hero_lycan = true,
	npc_dota_hero_meepo = true,
	npc_dota_hero_monkey_king = true,
	npc_dota_hero_naga_siren = true,
	npc_dota_hero_phantom_lancer = true,
}
local function IsTowerOrBarracks(unitName)
	return string.find(unitName, "tower", 1, true) ~= nil or string.find(unitName, "_rax", 1, true) ~= nil
end
local function MirrorKey(unitName)
	return (string.gsub(unitName, "goodguys_", ""):gsub("badguys_", ""))
end
local function UnseenRadius(unitName)
	if FORT_RADIUS[unitName] ~= nil then
		return FORT_RADIUS[unitName]
	end
	if IsTowerOrBarracks(unitName) then
		return 144
	end
	if string.find(unitName, "filler", 1, true) then
		return 96
	end
	if SMALL_HULL_HEROES[unitName] then
		return 8
	end
	if string.find(unitName, "^npc_dota_creep_") then
		if string.find(unitName, "_ranged", 1, true) then
			return 8
		end
		if string.find(unitName, "_melee", 1, true) or string.find(unitName, "flagbearer", 1, true) then
			return 16
		end
	end
	return UNSEEN_UNIT_RADIUS
end
local function LogUnseenRadius(unitName)
	local info = hasGetInfo and debug.getinfo(3, "Sl") or nil
	local from = info and (info.short_src .. ":" .. tostring(info.currentline)) or "?"
	local key = "radius:" .. unitName .. "@" .. from
	if not unseenReadLogged[key] then
		unseenReadLogged[key] = true
		print(
			string.format(
				"[SHy-API] t=%.0f unseen-read fn=GetBoundingRadius unit=%s from=%s",
				DotaTime(),
				unitName,
				from
			)
		)
	end
end
function CDOTA_Bot_Script:GetBoundingRadius()
	if self == nil then
		return originalGetBoundingRadius(self)
	end
	local unitName = self:GetUnitName() or ""
	if self:CanBeSeen() then
		local radius = originalGetBoundingRadius(self)
		if radiusByName[unitName] == nil and radius ~= nil then
			radiusByName[unitName] = radius
			if IsTowerOrBarracks(unitName) then
				radiusByName[MirrorKey(unitName)] = radius
			end
		end
		return radius
	end
	LogUnseenRadius(unitName)
	local kept = radiusByName[unitName]
	if kept == nil and IsTowerOrBarracks(unitName) then
		kept = radiusByName[MirrorKey(unitName)]
	end
	return kept or UnseenRadius(unitName)
end
-- One-shot hull probe (#348): the radius of each hull type straight from the engine. It gave the fixed values above
-- (neither the game data, which only names the hull type, nor the online docs give the numbers) and re-checks them
-- after a patch: compare its line with the table above. Once per team, the first think after 0:05, from our own (always visible)
-- units through the engine's own call: `[SHy-API] t= hull-radius team= tower1= rax_melee= rax_range= fort= filler=
-- creep_melee= creep_ranged= heroes=<hero:radius,...>`; "-" for a unit it could not read.
local hullProbeDone = {}
local function HullRadiusOf(unit)
	if unit == nil then
		return "-"
	end
	local ok, radius = pcall(originalGetBoundingRadius, unit)
	if not ok or type(radius) ~= "number" then
		return "-"
	end
	return string.format("%g", radius)
end
local function FirstUnitNamed(listType, pattern)
	local ok, units = pcall(GetUnitList, listType)
	if not ok or type(units) ~= "table" then
		return nil
	end
	for _, unit in ipairs(units) do
		local okName, name = pcall(unit.GetUnitName, unit)
		if okName and type(name) == "string" and string.find(name, pattern) then
			return unit
		end
	end
	return nil
end
local function ProbeHullRadius()
	local team = GetTeam()
	if hullProbeDone[team] or DotaTime() <= 5 then
		return
	end
	hullProbeDone[team] = true
	local heroes = {}
	for slot = 1, 5 do
		local okMember, member = pcall(GetTeamMember, slot)
		if okMember and member ~= nil then
			local okName, name = pcall(member.GetUnitName, member)
			name = okName and string.gsub(tostring(name), "^npc_dota_hero_", "") or "?"
			heroes[#heroes + 1] = name .. ":" .. HullRadiusOf(member)
		end
	end
	local function read(getter, ...)
		local ok, unit = pcall(getter, ...)
		return HullRadiusOf(ok and unit or nil)
	end
	print(
		string.format(
			"[SHy-API] t=%.0f hull-radius team=%s tower1=%s rax_melee=%s rax_range=%s fort=%s filler=%s creep_melee=%s creep_ranged=%s heroes=%s",
			DotaTime(),
			team == TEAM_RADIANT and "radiant" or "dire",
			read(GetTower, team, TOWER_MID_1),
			read(GetBarracks, team, BARRACKS_MID_MELEE),
			read(GetBarracks, team, BARRACKS_MID_RANGED),
			read(GetAncient, team),
			HullRadiusOf(FirstUnitNamed(UNIT_LIST_ALLIED_BUILDINGS, "filler")),
			HullRadiusOf(FirstUnitNamed(UNIT_LIST_ALLIED_CREEPS, "^npc_dota_creep_%a+_melee")),
			HullRadiusOf(FirstUnitNamed(UNIT_LIST_ALLIED_CREEPS, "^npc_dota_creep_%a+_ranged")),
			table.concat(heroes, ",")
		)
	)
end
function CDOTA_Bot_Script:OriginalGetHealth()
	return originalGetHealth(self)
end
function CDOTA_Bot_Script:OriginalGetMaxHealth()
	return originalGetMaxHealth(self)
end
local originalGetMana = CDOTA_Bot_Script.GetMana
function CDOTA_Bot_Script:GetMana()
	if self ~= nil and self:GetUnitName() == "npc_dota_hero_huskar" then
		return 0
	end
	return originalGetMana(self)
end
local originalGetMaxMana = CDOTA_Bot_Script.GetMaxMana
function CDOTA_Bot_Script:GetMaxMana()
	if self ~= nil and self:GetUnitName() == "npc_dota_hero_huskar" then
		return 0
	end
	return originalGetMaxMana(self)
end
-- A team says the same chat text at most once per 30s (bots/lib/systems/chat_guard.lua, issue #56).
local ChatGuard = require(GetScriptDirectory() .. "/lib/systems/chat_guard")
if ChatGuard.originalChat == nil and CDOTA_Bot_Script.ActionImmediate_Chat ~= nil then
	ChatGuard.originalChat = CDOTA_Bot_Script.ActionImmediate_Chat
	ChatGuard.said = {}
	function CDOTA_Bot_Script:ActionImmediate_Chat(text, allChat)
		local key = tostring(self:GetTeam()) .. (allChat and "a:" or "t:") .. tostring(text)
		local allowed, since = ChatGuard.Allow(ChatGuard.said, key, DotaTime())
		if not allowed then
			if DotaTime() >= (self._chatDropLogAt or -999) then
				self._chatDropLogAt = DotaTime() + 5
				pcall(
					print,
					string.format(
						"[SHy-CHAT] t=%.0f %s drop-repeat since=%.0f text=%s",
						DotaTime(),
						(string.gsub(self:GetUnitName(), "npc_dota_hero_", "")),
						since or -1,
						tostring(text)
					)
				)
			end
			return
		end
		return ChatGuard.originalChat(self, text, allChat)
	end
end
-- Aeon Disk hold (#47): IsFullyCastable and the cast orders hold pure damage spells while the caster or the
-- enemy they are aimed at has the Aeon Disk buff (bots/lib/systems/aeon_hold.lua). After the cast guards above.
require(GetScriptDirectory() .. "/lib/systems/aeon_hold").Install()
-- #510: while a bot stands still under Rupture / in a minefield, IsFullyCastable reads false for a spell or item that
-- moves its caster (hold_still_rules.lua MOVES_CASTER), so the hero file's Consider skips it and goes on to its next
-- spell instead of ordering it every think into the cast guard (which drops it) and returning (game 227 review: a
-- dropped Celestial Hammer order would end Dawnbreaker's think before Solar Guardian). One next() per call while
-- nobody stands. Read on the caster's hold (ability:GetCaster, as aeon_hold.lua does), so an enemy's Blink stays
-- castable.
do
	local okRules, HoldRules = pcall(require, GetScriptDirectory() .. "/lib/systems/hold_still_rules")
	local AbilityClass = CDOTABaseAbility_BotScript
	if okRules and type(HoldRules) == "table" and AbilityClass ~= nil and AbilityClass.IsFullyCastable ~= nil then
		local originalIsFullyCastable = AbilityClass.IsFullyCastable
		AbilityClass.IsFullyCastable = function(self)
			local castable = originalIsFullyCastable(self)
			if not castable or next(HoldRules.STANDERS) == nil then
				return castable
			end
			local okName, name = pcall(self.GetName, self)
			if not okName or HoldRules.MOVES_CASTER[name] ~= true then
				return castable
			end
			local okCaster, caster = pcall(self.GetCaster, self)
			local hold = okCaster and caster ~= nil and caster._holdStill or nil
			if hold == nil or hold.untilAt == nil or DotaTime() >= hold.untilAt then
				return true
			end
			-- Maintainer, 2026-12-31: a Blink Dagger stays castable in a no-escape stand; its Consider and the cast guard
			-- price the jump (hold_still.lua JumpPrice) and let it out only when it costs less than standing.
			return HoldRules.StandLetsOut(name, hold.reason)
		end
	end
end
-- #348 (live game 3f2b3ab): log a leap, blink or TP ordered while the caster is rooted or leashed, which the engine
-- refuses ("(73) Ability can't be used while rooted"): [SHy-LEASH] order names the sender (bots/lib/systems/
-- leash_rules.lua). Log only, and only while the [SHy-*] lines print. Inside order_restrict.lua's wrapper.
if DebugLogOn() then
	pcall(function()
		require(GetScriptDirectory() .. "/lib/systems/leash_rules").InstallOrderWatch(originalHasModifier)
	end)
end
-- The orders of a unit Bex has swallowed are dropped: the engine refuses them (#348, game 138); a Mad unit's are
-- counted. Last, so it is the outermost order wrapper (bots/lib/systems/order_restrict.lua). The engine's own
-- HasModifier: the wrapper above answers false for a unit that can't be seen, and a swallowed unit is out of the world.
require(GetScriptDirectory() .. "/lib/systems/order_restrict").Install(originalHasModifier)
-- #543: count our orders and time our engine callbacks, outermost (after every order wrapper above), only while the
-- [SHy-*] lines print: a Workshop copy installs nothing.
if DebugLogOn() then
	pcall(function()
		require(GetScriptDirectory() .. "/lib/systems/perf_engine").Install(CDOTA_Bot_Script)
	end)
	-- #543: the tick's wall time, our script time and the team's state per game second ([SHy-PERFSEC]).
	pcall(function()
		require(GetScriptDirectory() .. "/lib/systems/perf_second").Install()
	end)
end
-- #348: a cooldown read on a spell or item that is not our team's is answered here (0, what the engine gave) instead of
-- asking the engine, which refuses it with a console warning (bots/lib/systems/ability_guard.lua). It wraps ability
-- methods, not orders.
pcall(function()
	require(GetScriptDirectory() .. "/lib/systems/ability_guard").Install(CDOTABaseAbility_BotScript)
end)
-- #348: GetCurrentActiveAbility on Roshan, a neutral creep or another team's non-hero answers nil here instead of
-- asking the engine, which refuses it with a console warning ("isn't a bot"; lib/systems/active_ability_guard.lua).
pcall(function()
	local ActiveAbilityGuard = require(GetScriptDirectory() .. "/lib/systems/active_ability_guard")
	ActiveAbilityGuard.Install(CDOTA_Bot_Script, { log = DebugLogOn() })
end)
local GlobalOverrides = {
	orig_GetTeamPlayers = originalGetTeamPlayers,
	GetTeamPlayers = GetTeamPlayers,
	ProbeHullRadius = ProbeHullRadius,
	-- #538: whether [SHy-*] lines print, and a reset so a test can read the switch again.
	DebugLogOn = DebugLogOn,
	ResetDebugLog = function()
		debugLogOn = nil
	end,
}
return GlobalOverrides
