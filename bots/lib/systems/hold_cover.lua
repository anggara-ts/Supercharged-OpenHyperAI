-- The hold cover (#294): a bot that waits on a defend step attacks the enemy hero who is on an ally near it, then goes
-- back to its wait. The rules and the maintainer's words are in hold_cover_rules.lua; defend.lua's DefendStep asks on
-- every step.
--
-- A fight one of ours just opened (two or more of theirs disabled, open_fight.lua, #228) comes first: the bot goes in,
-- also from a step that backs off, and its leash is counted from that fight (kind "open").
--
-- While it runs bot._holdCover = { foe, ally, anchor, kind, at, untilAt, seenAt } and Fu.IsGoingOnSomeone(bot) is true
-- (bot_mode.lua), so spells and items are used on him as in the attack mode.
--
-- Logs: [SHy-DEFEND] t= <hero> hold-cover step= why= ally= allyHp= allyDist= enemy= enemyHp= src=hit|target|open dist=
-- enemies= allies= hp= (once per cover), hold-cover-end why=dead|lost|far|hp|quiet|outnumbered|step|mode enemy= ally=
-- allyAlive= secs= hp=, and hold-cover-skip why=hp|poke|outnumbered|unseen|far (at most every SKIP_LOG_EVERY s).
local HoldCover = {}

local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/hold_cover_rules")
local OpenFight = require(GetScriptDirectory() .. "/lib/systems/open_fight")

HoldCover.SKIP_LOG_EVERY = 5

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

local function InLeash(kind, anchor, enemy)
	if kind == "base" then
		local ancient = GetAncient(GetTeam())
		return ancient ~= nil and GetUnitToUnitDistance(enemy, ancient) <= Rules.LEASH.base
	end
	return GetUnitToLocationDistance(enemy, anchor) <= (kind == "open" and OpenFight.Rules.LEASH or Rules.LEASH.lane)
end

-- The read of a cover into an opened fight; nil: nobody there can be attacked. spot: the fight's middle.
local function OpenRead(bot)
	local foe, ally, fight = OpenFight.Foe(bot)
	if foe == nil then
		return nil
	end
	return {
		ally = ally,
		dist = GetUnitToUnitDistance(bot, ally),
		hp = Fu.GetHP(ally),
		foe = foe,
		src = "open",
		enemies = fight.all,
		allies = fight.ours,
		spot = Vector(fight.x, fight.y, 0),
	}
end

-- Who is on this ally: of the enemy heroes in sight that hit him in the last HIT s or attack him now, the nearest one's
-- distance to him, and the one of lowest health the bot may attack inside the leash (src= says how he was read).
local function OnAlly(ally, near, kind, anchor)
	local foe, foeDist, src = nil, nil, "-"
	for _, enemy in ipairs(near) do
		local hit = ally:WasRecentlyDamagedByHero(enemy, Rules.HIT) == true
		if hit or enemy:GetAttackTarget() == ally then
			local dist = GetUnitToUnitDistance(enemy, ally)
			foeDist = math.min(foeDist or dist, dist)
			if
				Fu.CanBeAttacked(enemy)
				and InLeash(kind, anchor, enemy)
				and (foe == nil or enemy:GetHealth() < foe:GetHealth())
			then
				foe, src = enemy, hit and "hit" or "target"
			end
		end
	end
	return foe, foeDist, src
end

-- The hit allies near the bot, lowest HP first; the first one the rules send it to. Returns that read, or nil and the
-- first refused one (nil: nobody near is hit).
local function Look(bot, kind, anchor)
	local pid = bot:GetPlayerID()
	local hits = {}
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and member:GetPlayerID() ~= pid
			and member:IsAlive()
			and member:WasRecentlyDamagedByAnyHero(Rules.HIT)
		then
			local dist = GetUnitToUnitDistance(bot, member)
			if dist <= Rules.REACH[kind] then
				hits[#hits + 1] = { ally = member, dist = dist, hp = Fu.GetHP(member) }
			end
		end
	end
	table.sort(hits, function(a, b)
		return a.hp < b.hp
	end)
	local refused = nil
	for _, read in ipairs(hits) do
		local ally = read.ally
		local loc = ally:GetLocation()
		local near = Fu.GetEnemiesNearLoc(loc, Rules.NEAR)
		local foeDist
		read.foe, foeDist, read.src = OnAlly(ally, near, kind, anchor)
		read.enemies = math.max(#near, #Fu.GetLastSeenEnemiesNearLoc(loc, Rules.NEAR))
		read.allies = #Fu.GetAlliesNearLoc(loc, Rules.NEAR) + (read.dist > Rules.NEAR and 1 or 0)
		local go
		go, read.why = Rules.Decide({
			kind = kind,
			hp = Fu.GetHP(bot),
			allyHp = read.hp,
			disabled = Fu.IsDisabled(ally),
			fighting = Fu.IsValidHero(ally:GetAttackTarget()),
			foe = read.foe ~= nil,
			foeDist = foeDist,
			enemies = read.enemies,
			allies = read.allies,
		})
		if go then
			return read, nil
		end
		refused = refused or read
	end
	return nil, refused
end

local function LogRead(bot, what, step, stepWhy, read, now)
	local foe = read.foe
	print(
		string.format(
			"[SHy-DEFEND] t=%.0f %s %s step=%s why=%s ally=%s allyHp=%.2f allyDist=%d enemy=%s enemyHp=%.2f src=%s dist=%d enemies=%d allies=%d hp=%.2f",
			now,
			ShortName(bot),
			what,
			tostring(step),
			tostring(stepWhy),
			ShortName(read.ally),
			read.hp,
			math.floor(read.dist),
			foe ~= nil and ShortName(foe) or "-",
			foe ~= nil and Fu.GetHP(foe) or -1,
			read.src,
			foe ~= nil and math.floor(GetUnitToUnitDistance(bot, foe)) or -1,
			read.enemies,
			read.allies,
			Fu.GetHP(bot)
		)
	)
end

local function End(bot, why, now)
	local cover = bot._holdCover
	if cover == nil then
		return
	end
	bot._holdCover = nil
	-- The next think may look again at once (another enemy hero on the same ally), not after a chase to the leash.
	bot._holdCoverLookAt = why == "far" and now + Rules.BACK or nil
	if bot:GetTarget() == cover.foe then
		bot:SetTarget(nil)
	end
	print(
		string.format(
			"[SHy-DEFEND] t=%.0f %s hold-cover-end why=%s enemy=%s ally=%s allyAlive=%s secs=%.1f hp=%.2f",
			now,
			ShortName(bot),
			why,
			cover.foeName,
			cover.allyName,
			tostring(not cover.ally:IsNull() and cover.ally:IsAlive()),
			now - cover.at,
			Fu.GetHP(bot)
		)
	)
end

-- Where the bot waits: its step's own spot when it is there, else where it stands.
local function WaitSpot(bot, order, target)
	if order ~= "attack" and GetUnitToLocationDistance(bot, target) <= Rules.AT_SPOT then
		return target
	end
	return bot:GetLocation()
end

-- The enemy hero this waiting bot attacks instead of its step's order, or nil. step, why, order, target: what the defend
-- step would do.
function HoldCover.Target(bot, step, why, order, target, now)
	local kind = Rules.Kind(step, why)
	local open = OpenFight.Joins(bot) and Rules.LeftForOpen(step, why)
	if kind == nil and not open or (order == "attack" and Fu.IsValidHero(target)) then
		End(bot, "step", now)
		return nil
	end
	local cover = bot._holdCover
	if cover ~= nil and now - cover.seenAt > 1 then
		-- Another mode had the bot in between.
		End(bot, "mode", now)
		cover = nil
	end
	if now >= (bot._holdCoverLookAt or -999) or open and cover == nil then
		bot._holdCoverLookAt = now + Rules.SCAN
		local anchor = cover ~= nil and cover.anchor or WaitSpot(bot, order, target)
		local read, refused = nil, nil
		if open then
			read = OpenRead(bot)
		end
		if read == nil and kind ~= nil then
			read, refused = Look(bot, kind, anchor)
		end
		if read ~= nil then
			if cover == nil then
				cover = {
					foe = read.foe,
					foeName = ShortName(read.foe),
					ally = read.ally,
					allyName = ShortName(read.ally),
					anchor = read.spot or anchor,
					kind = read.spot ~= nil and "open" or kind,
					at = now,
				}
				bot._holdCover = cover
				LogRead(bot, "hold-cover", step, why, read, now)
			end
			cover.untilAt = now + Rules.KEEP
		elseif refused ~= nil then
			if cover ~= nil and refused.why == "outnumbered" then
				End(bot, "outnumbered", now)
				return nil
			end
			if cover == nil and now >= (bot._holdCoverSkipLogAt or -999) then
				bot._holdCoverSkipLogAt = now + HoldCover.SKIP_LOG_EVERY
				LogRead(bot, "hold-cover-skip", step, refused.why .. ":" .. tostring(why), refused, now)
			end
		end
	end
	if cover == nil then
		return nil
	end
	local foe = cover.foe
	local alive = not foe:IsNull() and foe:IsAlive()
	local endWhy = Rules.EndWhy({
		alive = alive,
		seen = alive and Fu.CanBeAttacked(foe),
		inLeash = alive and InLeash(cover.kind, cover.anchor, foe),
		hp = Fu.GetHP(bot),
		left = cover.untilAt - now,
	})
	if endWhy ~= nil then
		End(bot, endWhy, now)
		return nil
	end
	cover.seenAt = now
	if bot:GetTarget() ~= foe then
		bot:SetTarget(foe)
	end
	return foe
end

return HoldCover
