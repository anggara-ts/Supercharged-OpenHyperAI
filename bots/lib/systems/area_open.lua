-- Area initiators open into packed enemies (#228): the bot reads behind AreaOpenRules (area_open_rules.lua, the rule
-- and the hero table). Called where a hero's opener was held by the count rule or by "no fight yet": the generic
-- Blink initiate (ability_item_usage_generic.lua item_blink, AreaOpen.BlinkOpen) and the area heroes' own files
-- (AreaOpen.Try). Lines:
--   [SHy-AREAOPEN] t= <hero> open via= spell= caught= followers= radius= dist= board= eta= limit=   the opener goes
--     (3s per bot)
--   [SHy-AREAOPEN] t= <hero> hold via= why= spell= caught= followers= eta= limit=        a near miss: the spell is
--     ready and 2+ enemy heroes stand at the spot, but the rule or the hero's own check holds it (10s per bot and via;
--     why= caught | followers | occupied | passable | the hero check's reason)
--   limit= the follower time that applied (Rules.FollowSeconds): 3.5 on a path that lands by Blink (via=blink*), 2 on
--     any other. eta= the seconds the nearest ally who may follow (above half HP, not retreating) needs to the
--     landing point, whatever the limit; "-" when no ally may follow, and on a hold with fewer than MIN_CAUGHT caught
--     (the followers are not read then, so followers=0 there is "not read" too).
-- AreaOpen.Charge is the charge path (#515, Primal Beast's Onslaught at heroes): the same follower read with the
-- charge time as the limit; its lines are the hero file's ([SHy-PRIMAL_BEAST] onslaught why=engage / onslaught-skip).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/area_open_rules")
local FogFight = require(GetScriptDirectory() .. "/lib/systems/fog_fight")

local AreaOpen = {}
AreaOpen.Rules = Rules
AreaOpen.OPEN_LOG_EVERY = 3
AreaOpen.HOLD_LOG_EVERY = 10

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

-- The range of a ready Blink in a hero's main slots (Rules.BlinkRange), or nil.
function AreaOpen.ReadyBlinkRange(unit)
	for slot = 0, 5 do
		local item = unit:GetItemInSlot(slot)
		if item ~= nil then
			local range = Rules.BlinkRange(item:GetName())
			if range ~= nil and item:IsFullyCastable() then
				return range
			end
		end
	end
	return nil
end

-- An ally that hits a building stays on it while the opener goes in. Game 252 t=2019: `open via=blink-slam caught=4
-- followers=2` counted Lion and Life Stealer, both on the melee barracks, and Earthshaker died alone 2 s later.
function AreaOpen.OnBuilding(member)
	local ok, onBuilding = pcall(function()
		local target = member:GetAttackTarget()
		return target ~= nil and target:IsBuilding()
	end)
	return ok and onBuilding == true
end

-- How many allied heroes can follow an opener at loc within limit seconds (Rules.IsFollower), and the eta of the
-- nearest ally who may follow (Rules.NearestEta, nil with none): team slots 1-5, humans too, not the opener.
function AreaOpen.Followers(bot, loc, limit)
	local allies = {}
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(i)
		if member ~= nil and member ~= bot and Fu.IsValidHero(member) then
			local okBlink, blinkRange = pcall(AreaOpen.ReadyBlinkRange, member)
			allies[#allies + 1] = {
				alive = true,
				illusion = member:IsIllusion(),
				hp = Fu.GetHP(member),
				retreating = Fu.IsRetreating(member),
				onBuilding = AreaOpen.OnBuilding(member),
				dist = GetUnitToLocationDistance(member, loc),
				speed = member:GetCurrentMovementSpeed(),
				blinkRange = okBlink and blinkRange or nil,
			}
		end
	end
	return Rules.CountFollowers(allies, limit), Rules.NearestEta(allies)
end

-- PR #514's team board (bots/lib/systems/team_board.lua; not on main when this was written, so it is optional in
-- tests/test_requires.lua). When it is in the build, the opener's spell joins its TeamBoardRules.OPENERS for the
-- board's cast window (OPENER_CAST_WINDOW, + BOARD_MARGIN): the defend engage call's opener-cast read (an ally at the
-- defended spot cast a listed opener in the last few seconds) then posts the go, and the followers there commit with
-- role=follower. That read runs only at a defended tower. The listing ends after the window (ExpireBoard, at the next
-- Try or BlinkOpen of any bot), so the board's readiness read, which names a listed castable spell as the defend
-- call's opener first, does not start preferring these heroes; while listed the spell is on cooldown, so that read
-- skips it (a listing nobody expires before the spell is ready again lasts until the next read). A spell the board
-- lists itself is left as it is. Without the board nothing else changes: the followers use the normal fight
-- logic. Returns "on" or "off" for the line.
AreaOpen.board = nil
AreaOpen.boardUntil = {}
AreaOpen.BOARD_MARGIN = 1
function AreaOpen.BoardOpeners()
	if AreaOpen.board == nil then
		local ok, TeamBoard = pcall(require, GetScriptDirectory() .. "/lib/systems/team_board")
		local boardRules = ok and type(TeamBoard) == "table" and TeamBoard.Rules or nil
		if type(boardRules) == "table" and type(boardRules.OPENERS) == "table" then
			AreaOpen.board = boardRules.OPENERS
			AreaOpen.boardWindow = (tonumber(boardRules.OPENER_CAST_WINDOW) or 3) + AreaOpen.BOARD_MARGIN
		else
			AreaOpen.board = false
		end
	end
	return AreaOpen.board
end
-- Ends the board listings whose window has passed.
function AreaOpen.ExpireBoard(now)
	if next(AreaOpen.boardUntil) == nil or not AreaOpen.board then
		return
	end
	for spell, untilAt in pairs(AreaOpen.boardUntil) do
		if now > untilAt then
			AreaOpen.board[spell] = nil
			AreaOpen.boardUntil[spell] = nil
		end
	end
end
function AreaOpen.PostBoard(spell, now)
	local openers = AreaOpen.BoardOpeners()
	if not openers then
		return "off"
	end
	if openers[spell] and AreaOpen.boardUntil[spell] == nil then
		return "on"
	end
	openers[spell] = true
	AreaOpen.boardUntil[spell] = (now or DotaTime()) + AreaOpen.boardWindow
	return "on"
end

function AreaOpen.LogOpen(bot, via, info)
	local now = DotaTime()
	if now < (bot._areaOpenLogAt or -999) then
		return
	end
	bot._areaOpenLogAt = now + AreaOpen.OPEN_LOG_EVERY
	pcall(
		print,
		string.format(
			"[SHy-AREAOPEN] t=%.0f %s open via=%s spell=%s caught=%d followers=%d radius=%d dist=%d board=%s eta=%s limit=%s",
			now,
			ShortName(bot),
			via,
			info.spell,
			info.caught,
			info.followers,
			info.radius,
			info.dist,
			info.board or "off",
			Rules.EtaText(info.eta),
			Rules.LimitText(info.limit)
		)
	)
end

function AreaOpen.LogHold(bot, via, info)
	local now = DotaTime()
	bot._areaHoldLogAt = bot._areaHoldLogAt or {}
	if now < (bot._areaHoldLogAt[via] or -999) then
		return
	end
	bot._areaHoldLogAt[via] = now + AreaOpen.HOLD_LOG_EVERY
	pcall(
		print,
		string.format(
			"[SHy-AREAOPEN] t=%.0f %s hold via=%s why=%s spell=%s caught=%d followers=%d eta=%s limit=%s",
			now,
			ShortName(bot),
			via,
			info.why,
			info.spell,
			info.caught,
			info.followers,
			Rules.EtaText(info.eta),
			Rules.LimitText(info.limit)
		)
	)
end

-- May this bot open with its area spell now (Rules.Verdict)? via names the path in the lines; reach is how far the
-- landing point may be (the Blink's range, or the spell's cast range; 0 with opts.at). opts:
--   needsBlink, blinkReady  the path lands by Blink (blinkReady: the caller's Blink is castable now). Such a path
--                           gives its followers Rules.FOLLOW_SECONDS_BLINK to reach the landing point, any other
--                           path Rules.FOLLOW_SECONDS (maintainer, 2026-12-25; Rules.FollowSeconds)
--   at                      the landing point; default: the best spot for the spell within reach (FindAoELocation)
--   delay                   FindAoELocation's look-ahead (the spell's cast point)
--   minDist                 a spot closer than this is not this path's (no line)
--   check(loc, caught)      the hero's own extra rule: nil, or the reason it holds the open (printed as why=)
-- Returns ok, the landing point and the read { spell, radius, caught, followers, dist, why, board, eta, limit }
-- (eta: the nearest ally who may follow, nil with none or when the followers were not read; limit: the follower time
-- that applied). Heroes not in Rules.SPELLS get false at once; a spell on cooldown, a missing Blink or a retreat give
-- false with no line.
function AreaOpen.Try(bot, via, reach, opts)
	opts = opts or {}
	AreaOpen.ExpireBoard(DotaTime())
	local entry = Rules.Spell(bot:GetUnitName())
	if entry == nil then
		return false
	end
	local ability = bot:GetAbilityByName(entry.ability)
	if ability == nil or ability:IsNull() or not ability:IsTrained() then
		return false
	end
	local radius = Rules.Radius(entry, ability:GetLevel())
	if radius == nil then
		return false
	end
	local read = {
		retreating = Fu.IsRetreating(bot),
		spellReady = ability:IsFullyCastable(),
		needsBlink = opts.needsBlink == true,
		blinkReady = opts.blinkReady == true,
		caught = 0,
		followers = 0,
	}
	local ok, why = Rules.Verdict(read)
	if why == "retreat" or why == "spell" or why == "blink" then
		return false
	end
	local loc = opts.at
	if loc == nil then
		-- Nothing to open into without MIN_CAUGHT enemy heroes in sight near the bot (before the AoE search).
		local near = Fu.GetNearbyHeroes(bot, math.min(1600, (reach or 0) + radius), true, BOT_MODE_NONE) or {}
		if #near < Rules.MIN_CAUGHT then
			return false
		end
		local aoe = bot:FindAoELocation(true, true, bot:GetLocation(), reach or 0, radius, opts.delay or 0, 0)
		loc = aoe ~= nil and aoe.targetloc or nil
	end
	if loc == nil then
		return false
	end
	local dist = GetUnitToLocationDistance(bot, loc)
	if opts.minDist ~= nil and dist < opts.minDist then
		return false
	end
	read.caught = #(Fu.GetEnemiesNearLoc(loc, radius) or {})
	-- A path that lands by Blink gives its followers 3.5 s, any other path 2 s (maintainer, 2026-12-25).
	local limit = Rules.FollowSeconds(read.needsBlink)
	local eta = nil
	if read.caught >= Rules.MIN_CAUGHT then
		read.followers, eta = AreaOpen.Followers(bot, loc, limit)
	end
	ok, why = Rules.Verdict(read)
	if ok then
		if Fu.IsLocationInChrono(loc) or Fu.IsLocationInBlackHole(loc) then
			ok, why = false, "occupied"
		elseif read.needsBlink and not IsLocationPassable(loc) then
			ok, why = false, "passable"
		elseif opts.check ~= nil then
			local held = opts.check(loc, read.caught)
			if held ~= nil then
				ok, why = false, held
			end
		end
	end
	local info = {
		spell = entry.ability,
		radius = radius,
		caught = read.caught,
		followers = read.followers,
		dist = dist,
		why = why,
		eta = eta,
		limit = limit,
	}
	if not ok then
		if read.caught >= Rules.MIN_CAUGHT - 1 then
			AreaOpen.LogHold(bot, via, info)
		end
		return false, loc, info
	end
	info.board = AreaOpen.PostBoard(entry.ability, DotaTime())
	AreaOpen.LogOpen(bot, via, info)
	return true, loc, info
end

-- The generic Blink initiate's exception (ability_item_usage_generic.lua item_blink): the count rule (allies near the
-- target against enemies near it, and the fight read) held the Blink onto the bot's target. A hero of Rules.SPELLS
-- marked generic may still Blink there, onto the spot the plain initiate uses, when Try allows it; a hero file's veto
-- (bot._blinkInitiateGate) holds it too. Returns a desire and the landing point.
function AreaOpen.BlinkOpen(bot, castRange, target)
	AreaOpen.ExpireBoard(DotaTime())
	local entry = Rules.Spell(bot:GetUnitName())
	if entry == nil or not entry.generic or not Fu.IsValidHero(target) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	if bot._blinkInitiateGate ~= nil and not bot._blinkInitiateGate(target) then
		return BOT_ACTION_DESIRE_NONE, nil
	end
	local spot = Fu.GetUnitTowardDistanceLocation(bot, target, math.min(castRange, GetUnitToUnitDistance(bot, target)))
	local ok = AreaOpen.Try(bot, "blink", castRange, { needsBlink = true, blinkReady = true, at = spot })
	if ok then
		return BOT_ACTION_DESIRE_HIGH, spot
	end
	return BOT_ACTION_DESIRE_NONE, nil
end

-- A charge path (#515, Rules.ChargeVerdict): may Primal Beast's Onslaught at heroes land at loc? chargeSeconds is the
-- charge time (Rules.ChargeSeconds: wind-up + travel), the followers' limit. The reads go cheapest first and each one
-- runs only while the verdict so far allows the charge: HP; ours and the enemy heroes in sight within
-- Rules.CHARGE_RADIUS of the landing; the fogged ones (FogFight.Known: out of sight, last seen near the spot or placed
-- there by a cast, fog_fight_rules.lua; its own radii); the followers (AreaOpen.Followers). readAll: make every read
-- anyway, for a skip line about to print. Returns ok and the read { why, hp, allies, seen, fogged, fogHeroes,
-- followers, eta, limit } (a read not made is nil).
function AreaOpen.Charge(bot, loc, chargeSeconds, readAll)
	local read = { hp = Fu.GetHP(bot), limit = chargeSeconds }
	-- Each stage is read when the stages before it pass (the order of Rules.ChargeVerdict's reasons), or with readAll.
	local pass = read.hp >= Rules.CHARGE_HP
	if pass or readAll then
		read.allies = #(Fu.GetAlliesNearLoc(loc, Rules.CHARGE_RADIUS) or {})
		read.seen = #(Fu.GetEnemiesNearLoc(loc, Rules.CHARGE_RADIUS) or {})
		pass = pass and read.allies >= read.seen
	end
	if pass or readAll then
		read.fogged = 0
		local okFog, known = pcall(FogFight.Known, loc, nil, bot:GetLocation())
		if okFog and type(known) == "table" then
			read.fogged = known.unseen or 0
			read.fogHeroes = known.heroes
		end
		pass = pass and read.allies >= read.seen + read.fogged
	end
	if pass or readAll then
		read.followers, read.eta = AreaOpen.Followers(bot, loc, chargeSeconds)
	end
	local ok, why = Rules.ChargeVerdict(read)
	read.why = why
	return ok, read
end

return AreaOpen
