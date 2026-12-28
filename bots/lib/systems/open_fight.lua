-- An opened fight and who goes into it (#228): the API side of open_fight_rules.lua, where the rules and the maintainer's
-- words are. While a bot is in one, bot._openFightUntil (DotaTime) lies ahead. What it changes:
--   mode_retreat_generic.lua (HardRetreatDesire): nobody in it leaves for being outnumbered, the opener included.
--   hold_cover.lua: a bot that waits or backs off on a defend step goes for a hero there instead.
-- Log, once per fight and bot:
--   [SHy-OPENFIGHT] t= <hero> join|skip why= caught= free= all= ours= dist= hp= mode=   (skip: near, but not in it)
-- and once per fight with two of ours there:
--   [SHy-OPENFIGHT] t= <hero> result side= at= caught= ours= all= in= kills= deaths=
-- and once per team and game while the A/B is on (open_fight_rules.lua Arm, Customize.OpenFight_AB):
--   [SHy-OPENFIGHT] t= ab arm=new|old team=radiant|dire
-- caught: disabled at once; free / all: theirs who can fight now / with the disabled ones; in: bots that went in;
-- kills, deaths: our team's, 10 s on. Whether a bot hurt an enemy hero cannot be read (docs/BOT_API_RUNTIME.md:
-- WasRecentlyDamagedByHero on an enemy never reads true; a hit= key here was 0 in all 25 fights of game 254).
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/open_fight_rules")

local OpenFight = {}
OpenFight.Rules = Rules
-- The A/B switch (temporary, see Rules.Arm): read once, and only in a dev build.
local function AbSetting()
	local okSettings, settings = pcall(require, GetScriptDirectory() .. "/lib/systems/custom_loader")
	local okVersion, version = pcall(require, GetScriptDirectory() .. "/customize/version")
	local devBuild = okVersion and type(version) == "table" and version.commit ~= nil
	if not okSettings or type(settings) ~= "table" or settings.Enable == false then
		return nil, devBuild
	end
	return settings.OpenFight_AB, devBuild
end
local abSetting, abDevBuild = AbSetting()
-- The enemy heroes are read this often per team.
OpenFight.READ_EVERY = 0.1

-- Per team: readAt, the opened fight or nil, and the fights whose result line is due.
local teams = {}

local function ShortName(unit)
	return (string.gsub(unit:GetUnitName() or "?", "npc_dota_hero_", ""))
end

local function TeamScore(read)
	local sum = 0
	for _, playerId in pairs(GetTeamPlayers(GetTeam())) do
		sum = sum + (read(playerId) or 0)
	end
	return sum
end

local function EnemyHeroes()
	local heroes = {}
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			heroes[#heroes + 1] = enemy
		end
	end
	return heroes
end

-- Who is at the fight now: fight.ours, fight.free, fight.all.
local function Count(fight)
	local spot = Vector(fight.x, fight.y, 0)
	local weak, disabled = {}, {}
	for _, enemy in ipairs(EnemyHeroes()) do
		local playerId = enemy:GetPlayerID()
		weak[playerId] = Fu.GetHP(enemy) < Rules.FIGHT_HP
		disabled[playerId] = Fu.IsDisabled(enemy)
	end
	fight.free, fight.all = 0, 0
	for _, playerId in pairs(Fu.GetLastSeenEnemiesNearLoc(spot, Rules.REACH)) do
		if not weak[playerId] then
			fight.all = fight.all + 1
			if not disabled[playerId] then
				fight.free = fight.free + 1
			end
		end
	end
	fight.ours = 0
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if
			member ~= nil
			and Fu.IsValidHero(member)
			and GetUnitToLocationDistance(member, spot) <= Rules.REACH
			and Fu.GetHP(member) >= Rules.FIGHT_HP
			and not Fu.IsDisabled(member)
		then
			fight.ours = fight.ours + 1
		end
	end
end

local function Size(set)
	local count = 0
	for _ in pairs(set) do
		count = count + 1
	end
	return count
end

local function LogResult(bot, fight, now)
	print(
		string.format(
			"[SHy-OPENFIGHT] t=%.0f %s result side=%s at=%.0f caught=%d ours=%d all=%d in=%d kills=%d deaths=%d",
			now,
			ShortName(bot),
			GetTeam() == TEAM_RADIANT and "radiant" or "dire",
			fight.at,
			fight.caught,
			fight.oursAtStart,
			fight.allAtStart,
			Size(fight.joined),
			TeamScore(GetHeroKills) - fight.kills,
			TeamScore(GetHeroDeaths) - fight.deaths
		)
	)
end

-- The team's opened fight, read again every READ_EVERY s; nil: none.
local function Read(bot, now)
	local side = GetTeam()
	local team = teams[side]
	if team == nil then
		local sideName = side == TEAM_RADIANT and "radiant" or "dire"
		team = { readAt = -math.huge, due = {}, arm = Rules.Arm(abSetting, abDevBuild, sideName) }
		teams[side] = team
		if team.arm ~= nil then
			print(string.format("[SHy-OPENFIGHT] t=%.0f ab arm=%s team=%s", now, team.arm, sideName))
		end
	end
	if now - team.readAt < OpenFight.READ_EVERY then
		return team.fight
	end
	team.readAt = now
	local spots = {}
	for _, enemy in pairs(GetUnitList(UNIT_LIST_ENEMY_HEROES) or {}) do
		if Fu.IsDisabled(enemy) and Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			spots[#spots + 1] = enemy:GetLocation()
		end
	end
	local count, x, y = Rules.Pack(spots)
	local fight, opened = Rules.Update(team.fight, count, x, y, now)
	team.fight = fight
	if fight ~= nil then
		if opened then
			fight.joined = {}
			fight.kills, fight.deaths = TeamScore(GetHeroKills), TeamScore(GetHeroDeaths)
			team.due[#team.due + 1] = fight
		end
		Count(fight)
		if opened then
			fight.oursAtStart, fight.allAtStart = fight.ours, fight.all
		end
	end
	for i = #team.due, 1, -1 do
		local due = team.due[i]
		if now >= due.at + Rules.RESULT then
			table.remove(team.due, i)
			if due.oursAtStart >= Rules.MIN_OURS then
				LogResult(bot, due, now)
			end
		end
	end
	return fight
end

-- Is the bot in an opened fight? Also keeps bot._openFightUntil.
function OpenFight.Joins(bot)
	local now = DotaTime()
	local fight = Read(bot, now)
	if fight == nil then
		return false
	end
	local joined = bot._openFightAt == fight.at
	local dist, hp = GetUnitToLocationDistance(bot, Vector(fight.x, fight.y, 0)), Fu.GetHP(bot)
	local go, why = Rules.Decide({
		joined = joined,
		caught = fight.caught,
		dist = dist,
		hp = hp,
		ours = fight.ours,
		free = fight.free,
		all = fight.all,
		arm = teams[GetTeam()].arm,
	})
	bot._openFightUntil = go and fight.untilAt or nil
	if go and not joined or not go and why ~= "far" and not joined and bot._openFightSkipAt ~= fight.at then
		if go then
			bot._openFightAt = fight.at
			fight.joined[bot:GetPlayerID()] = bot
		else
			bot._openFightSkipAt = fight.at
		end
		print(
			string.format(
				"[SHy-OPENFIGHT] t=%.0f %s %s why=%s caught=%d free=%d all=%d ours=%d dist=%.0f hp=%.2f mode=%d",
				now,
				ShortName(bot),
				go and "join" or "skip",
				why,
				fight.caught,
				fight.free,
				fight.all,
				fight.ours,
				dist,
				hp,
				bot:GetActiveMode() or -1
			)
		)
	end
	return go
end

-- For a bot in an opened fight: the enemy hero there it goes for (Rules.Pick), the nearest of ours at the fight and the
-- fight; nil when it is in none, or when nobody there can be attacked.
function OpenFight.Foe(bot)
	if not OpenFight.Joins(bot) then
		return nil
	end
	local fight = teams[GetTeam()].fight
	local spot = Vector(fight.x, fight.y, 0)
	local units, foes = {}, {}
	for _, enemy in ipairs(EnemyHeroes()) do
		if Fu.CanBeAttacked(enemy) and GetUnitToLocationDistance(enemy, spot) <= Rules.LEASH then
			units[#units + 1] = enemy
			foes[#foes + 1] = { dist = GetUnitToUnitDistance(bot, enemy), health = enemy:GetHealth() }
		end
	end
	local index = Rules.Pick(foes, bot:GetAttackRange() + 400)
	if index == nil then
		return nil
	end
	local ally, allyDist = nil, nil
	for slot = 1, 5 do
		local member = GetTeamMember(slot)
		if member ~= nil and member ~= bot and Fu.IsValidHero(member) then
			local dist = GetUnitToLocationDistance(member, spot)
			if allyDist == nil or dist < allyDist then
				ally, allyDist = member, dist
			end
		end
	end
	if ally == nil then
		return nil
	end
	return units[index], ally, fight
end

return OpenFight
