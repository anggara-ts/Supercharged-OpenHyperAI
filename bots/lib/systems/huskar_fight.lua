-- Huskar's fight read on the bot API (#410): the inputs of bots/lib/systems/huskar_rules.lua, its log lines, the
-- wrap around the retreat mode's desire, his hit-back order and the gates of his HP-cost spells
-- (bots/heroes/hero_huskar.lua).
--
-- Maintainer, 2026-12-12:
--   "we should test a few game for huskar 60% hp rule. early game it does make sense to leave with 60% hp, but late
--    game 60% is too big"  -> HuskarRules.EARLY_LEAVE_HP, laning stage only, `why=early-two`
--   "make mana always full but we must gate low HP rule"  -> Fu.GetMP reads 1 for a hero without a mana pool; the
--    low-HP gate is on Life Break, Inner Fire and the hit-back spear (LifeBreakGate / InnerFireGate / HitBack)
--   "make huskar's last will is to fight to death instead of running"  -> verdict=stand: no HP retreat
--    (`[SHy-RETREAT] huskar rule-skip`), he hits the hero he kills fastest in reach (HuskarFight.HitBack). Since
--    game 128 a stand needs a hero inside his attack range and a reason (HuskarRules.FightRead); the last will
--    (bots/lib/systems/last_will.lua) only reports the read (`[SHy-CORNERED] huskar last-will-stand | -skip`)
--   live game (build df7ed7d, about 5:00): "huskar and TA don't fight creep wave back when being chased and hit by
--    them. only running from them but sometimes stopped moving and stand still being hit"  -> the enemy lane creeps
--    on him are in the read (creeps=), and in a trade with no creep of ours near he hits back (`hit-back`)
--
-- Maintainer, 2026-12-13 (game on build 77ed2d5; t=2654 `life-break skip why=floor target=death_prophet hp=1420
-- hpAfter=880 floor=2325 entryDps=657 ... enemies=1 tower=0`, four such skips against a lone Death Prophet):
--   "that's not how huskar play. on mid/late game and more if he has armlet against solo he must use the ulti."
--    -> HuskarRules.SoloEntry (`life-break cast why=solo`), the commit after that cast (verdict=kill why=commit
--    until HuskarRules.CommitEnd, `commit-end why=`), and a read that trusts his measured loss over the engine's
--    estimate against one hero (`fight-read ... solo=true`)
--
-- Log lines:
--   [SHy-HUSKAR] t= huskar fight-read verdict=kill|stand|leave|trade|generic why= hp= hpr= floor= runDmg= runSecs=
--                dps= dpsMeas= regen= toDie= toKill= on= enemies= creeps= allyCreeps= idle= ms= lane= mode= near=
--                toDieAll= inRange=
--                on a change, at most once a second (a trade at most every 5 s); idle= seconds since his last attack;
--                near= / toDieAll= every enemy hero within 1200, on him or not; inRange= a hero inside attack range;
--                solo= one enemy hero near and a measured loss: dpsMeas decides, not dps (build 77ed2d5)
--                ... ours= foes= noTarget=    (game 129) he and our heroes within 900; the enemy heroes within 1200,
--                seen or seen in the last 4 s (foes >= ours + 2: no kill verdict, and the floor counts them all);
--                noTarget= a trade with no enemy hero in his reach and no creep on him: the shared retreat rules
--                keep their say (no `rule-skip`)
--   [SHy-HUSKAR] t= huskar fight-read-result verdict=leave|stand secs= hpStart= hpEnd= died= kills= idleMax= why=
--                when a leave or a stand ends: did the leave get him out, did the stand get a kill, and the longest
--                time without an attack of his inside it (a stand that stands still is the bug); why= is the reason
--                it began with (a leave that began as no-exit was dead by the estimate either way)
--   [SHy-RETREAT] t= huskar rule-skip rule= verdict= desire= hp= tag=      a percentage retreat rule the read
--                overruled, at most every 3 s
--   [SHy-HUSKAR] t= huskar hit-back verdict= target= kind=hero|creep spear=yes|no hp= floor= creeps= allyCreeps=
--                idle= mode=      his own attack order, on a new target and at most every 3 s
--   [SHy-HUSKAR] t= huskar life-break cast|skip why= target= hp= hpAfter= floor= entryDps= toKill= verdict=
--                why=stand (game 129): in a stand the jump always goes, asked by HuskarFight.StandTarget
--   [SHy-HUSKAR] t= huskar inner-fire cast|skip why= hp= cost= floor= verdict=
--   [SHy-HUSKAR] t= huskar life-break ... enemies= tower=      (game 128) the heroes near the target, a tower on it
--                ... others= solo= aegis=    (build 77ed2d5) enemy heroes near him that are not at the target, the
--                solo rule's answer (yes, or what is missing: enemies|others|tower|early|break|dies-first), and
--                whether the target holds the Aegis
--                ... hidden= alliesNear=    (game 130) enemy heroes out of sight that could be at the target, our
--                heroes near: solo=hidden and `skip why=solo-hidden` with two hidden and none of ours (t=3478)
--   [SHy-HUSKAR] t= huskar fight-read ... why=early-fast      (game 130) a lane leave before the 60% line: two heroes
--                around, one on him, none in his reach, the line within 3 s of his loss
--   [SHy-HUSKAR] t= huskar leave-stuck moved= secs= hp= verdict= why= mode= action= creepsClose= towerDist= ms=
--                (game 130) a leave, or the retreat mode with something on him, that did not walk: he orders his own
--                walk to the fountain for 1.5 s
--   [SHy-HUSKAR] t= huskar leave-walk-result moved= secs= hp= verdict= mode=      how far that walk got him
--   [SHy-HUSKAR] t= huskar commit-start why=solo|lb-group target= others= othersDist= toKill= slow=      a Life Break
--                that went out starts a commit (lb-group: two or more enemy heroes there, live game 7132d75 40:00)
--   [SHy-HUSKAR] t= huskar commit-end why=break|target-dead|out-of-reach|outnumbered|damage|timeout target=
--                secs= hp= dpsMeas= toKill= toDie= dmgTaken= window= others= dist=      a commit is over; why=damage:
--                his time to die above his floor on the HP he measured losing over `window` seconds (dmgTaken a
--                second) is not longer than toKill + 1 s (HuskarRules.CommitEnd)
--   [SHy-RETREAT] t= huskar hard-retreat-skip|hard-retreat-keep why=huskar-read verdict= read= toKill= toDie=
--                dmgTaken= hp= tag=      the hard retreat deferred to the damage read (HuskarRules.OutTrades), at most
--                every 3 s each
--   [SHy-HUSKAR] t= huskar life-break-result why= target= killed=yes|no died=yes|no secs= aegis=yes|no armlet=
--                commit=      one per Life Break the gate let through: the target died, he died, or 10 s passed
--   [SHy-HUSKAR] t= huskar life-break-armlet state=off after= why= target=      he holds an Armlet and it was not
--                on a second after the cast (why= is the Armlet rule's last reason)
--   [SHy-CORNERED] t= huskar last-will-stand | last-will-skip why=<verdict>|break ttd= hp= lastSecs= target=
--                instead of `last-will-none why=no-list`: the read alone decides whether it is a stand (game 128)
local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
local Rules = require(GetScriptDirectory() .. "/lib/systems/huskar_rules")
-- The team's last-seen model of the enemy heroes (#227): the solo rule's hidden count (HiddenNear).
local DangerMap = require(GetScriptDirectory() .. "/lib/systems/danger_map")

local HuskarFight = {}

local HUSKAR = "npc_dota_hero_huskar"
-- Enemy heroes within this radius are read (the largest radius GetNearbyHeroes is used with in this code base).
local READ_RADIUS = 1600
-- Lane creeps within this radius are read (lane_aggro_step.lua's ATTACKER_RADIUS).
local CREEP_RADIUS = 900
-- Break on him: Berserker's Blood is off. Viper Strike breaks passives (hero_viper.lua, Valve datafeed); the name
-- is the one bots/lib/systems/dispel.lua lists. Silver Edge's debuff name is not seen in a game log yet (unverified).
local BREAK_MODIFIERS = { "modifier_viper_viper_strike_slow", "modifier_silver_edge_debuff" }

local function Say(line)
	pcall(print, line)
end

-- A whole number for a %d field.
local function Int(value)
	if type(value) ~= "number" or value ~= value then
		return 0
	end
	return math.floor(math.max(-999999, math.min(999999, value)))
end

local SPEAR_BURN = "modifier_huskar_burning_spear_debuff"

local function Short(unit)
	if unit == nil then
		return "none"
	end
	local ok, name = pcall(function()
		return (string.gsub(string.gsub(unit:GetUnitName(), "npc_dota_hero_", ""), "npc_dota_", ""))
	end)
	return ok and name or "?"
end

local function IsBroken(bot)
	for _, modifierName in ipairs(BREAK_MODIFIERS) do
		if bot:HasModifier(modifierName) then
			return true
		end
	end
	return false
end

local function Ability(bot, name)
	local ability = bot:GetAbilityByName(name)
	if ability == nil or ability:IsNull() or not ability:IsTrained() then
		return nil
	end
	return ability
end

-- Seconds since his last attack.
local function Idle(bot)
	local last = bot:GetLastAttackTime()
	if type(last) ~= "number" or last <= 0 then
		return 99
	end
	return math.max(0, GameTime() - last)
end

-- Damage per second from one unit on another over the engine's 3 s estimate (attacks plus ready spells).
local function EstimateDps(from, to)
	return (from:GetEstimatedDamageToTarget(true, to, 3.0, DAMAGE_TYPE_ALL) or 0) / 3
end

-- Seconds for Huskar and the allies hitting `target` to kill it, after `upfront` damage (Life Break).
function HuskarFight.KillSeconds(bot, target, upfront)
	local dps = EstimateDps(bot, target)
	for _, ally in pairs(bot:GetNearbyHeroes(1200, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() and ally:GetAttackTarget() == target then
			dps = dps + EstimateDps(ally, target)
		end
	end
	return math.max(0, target:GetHealth() - (upfront or 0)) / math.max(1, dps)
end

local function Kills(bot)
	local ok, kills = pcall(function()
		return GetHeroKills(bot:GetPlayerID())
	end)
	return ok and type(kills) == "number" and kills or 0
end

-- Armlet of Mordiggian: Unholy Strength's modifier (the name ability_item_usage_generic.lua reads), and whether he
-- holds one in a main slot.
local ARMLET_ON = "modifier_item_armlet_unholy_strength"
local function HoldsArmlet(bot)
	local slot = bot:FindItemSlot("item_armlet")
	return type(slot) == "number" and slot >= 0 and slot <= 5
end

-- By player ID: an enemy hero's handle can read IsNull() once it leaves vision (docs/BOT_API_RUNTIME.md).
local function HeroAlive(playerId)
	local ok, alive = pcall(IsHeroAlive, playerId)
	return not ok or alive ~= false
end
-- nil when the count cannot be read (unverified for an enemy player ID; IsHeroAlive is asked too).
local function Deaths(playerId)
	local ok, deaths = pcall(GetHeroDeaths, playerId)
	return ok and type(deaths) == "number" and deaths or nil
end
-- Where a hero was last seen, and how long ago.
local function LastSeen(playerId)
	local ok, info = pcall(GetHeroLastSeenInfo, playerId)
	local entry = ok and type(info) == "table" and info[1] or nil
	if entry == nil or entry.location == nil then
		return nil, nil
	end
	return entry.location, entry.time_since_seen or 99
end

-- Enemy heroes that are alive and not in seenIds (player IDs of the heroes in the read), seen within the last
-- UNSEEN_SECONDS: { { loc =, playerId = }, ... }. A hero just out of his 1600 radius or just into the fog still
-- counts for "is this enemy alone".
local UNSEEN_SECONDS = 4
local function UnseenSpots(seenIds)
	local spots = {}
	for _, playerId in pairs(GetTeamPlayers(GetOpposingTeam()) or {}) do
		if not seenIds[playerId] and HeroAlive(playerId) then
			local loc, age = LastSeen(playerId)
			if loc ~= nil and age <= UNSEEN_SECONDS then
				spots[#spots + 1] = { loc = loc, playerId = playerId }
			end
		end
	end
	return spots
end

-- Enemy heroes out of sight that could be within ENTRY_COUNT_RADIUS of the target now (game 130 t=3478: Visage and
-- Muerta in the fog, unseen for more than UNSEEN_SECONDS, were on him 2 s after a solo jump). The team's danger map
-- holds where each was last seen, for how long, and its speed (a respawned one at its fountain); the reach is the
-- danger map's own (DangerMap.Rules.Reach: last-seen time capped at 10 s, no look-ahead). placed: player IDs the gate
-- already counted or sees; the target is not counted.
local function HiddenNear(target, placed)
	local snap = DangerMap.Snapshot()
	local targetId = target:GetPlayerID()
	local loc = target:GetLocation()
	local hidden = 0
	for _, entry in ipairs(snap ~= nil and snap.enemies or {}) do
		if entry.pid ~= targetId and not placed[entry.pid] then
			local dx, dy = entry.x - loc.x, entry.y - loc.y
			local reach = DangerMap.Rules.Reach(entry.unseen, entry.speed, 0)
			if math.sqrt(dx * dx + dy * dy) - reach <= Rules.ENTRY_COUNT_RADIUS then
				hidden = hidden + 1
			end
		end
	end
	return hidden
end

-- One Life Break the gate let through, from its cast to its result line.
local GATE_SECONDS = 2
local RESULT_SECONDS = 10
local ARMLET_CHECK_SECONDS = 1
local COMMIT_UNSEEN_SECONDS = 1.5

local function EndBreak(bot, now, killed, died)
	local cast = bot._huskarBreak
	if cast == nil then
		return
	end
	bot._huskarBreak = nil
	Say(
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar life-break-result why=%s target=%s killed=%s died=%s secs=%.1f aegis=%s armlet=%s commit=%s",
			now,
			tostring(cast.why),
			tostring(cast.name),
			killed and "yes" or "no",
			died and "yes" or "no",
			now - cast.start,
			cast.aegis and "yes" or "no",
			cast.armlet or "unknown",
			cast.commitEnd or (cast.commit and "running" or "none")
		)
	)
end

-- The Life Break cooldown just started: the gate's last yes becomes the cast (a yes without a cast starts nothing).
local function StartBreak(bot, now)
	local gate = bot._huskarGate
	bot._huskarGate = nil
	if gate == nil or now - gate.at > GATE_SECONDS then
		return
	end
	EndBreak(bot, now, false, false)
	local kind = gate.why == "solo" and "solo" or gate.group and "lb-group" or nil
	bot._huskarBreak = {
		why = gate.why,
		target = gate.target,
		name = gate.name,
		playerId = gate.playerId,
		aegis = gate.aegis,
		start = now,
		commit = kind ~= nil,
		deaths = Deaths(gate.playerId),
	}
	if kind ~= nil then
		Say(
			string.format(
				"[SHy-HUSKAR] t=%.0f huskar commit-start why=%s target=%s others=%d othersDist=%d toKill=%.1f slow=%.1f",
				now,
				kind,
				tostring(gate.name),
				gate.others or 0,
				Int(gate.othersDist or -1),
				gate.toKill or -1,
				gate.slow or -1
			)
		)
	end
end

-- Every think while a cast is open: the Armlet check, the commit's end (HuskarRules.CommitEnd) and the result
-- line. enemies: the read's enemy list; unseen: UnseenSpots. Returns true while the commit runs.
local function UpdateBreak(bot, now, enemies, unseen, health, measuredLoss, broken, outnumbered, laning)
	local cast = bot._huskarBreak
	if cast.armlet == nil and now - cast.start >= ARMLET_CHECK_SECONDS then
		-- The Armlet rule (ability_item_usage_generic.lua) turns it on for an enemy hero target within attack
		-- range + 300, or + 600 while going on someone: that covers the leap. This line shows when it did not.
		if not HoldsArmlet(bot) then
			cast.armlet = "none"
		elseif bot:HasModifier(ARMLET_ON) then
			cast.armlet = "on"
		else
			cast.armlet = "off"
			Say(
				string.format(
					"[SHy-HUSKAR] t=%.0f huskar life-break-armlet state=off after=%.1f why=%s target=%s",
					now,
					now - cast.start,
					tostring(bot._armletWhy),
					tostring(cast.name)
				)
			)
		end
	end
	local deaths = Deaths(cast.playerId)
	local killed = not HeroAlive(cast.playerId) or (deaths ~= nil and cast.deaths ~= nil and deaths > cast.deaths)
	if cast.commit then
		local target = cast.target
		local seen = Fu.IsValidHero(target)
		local dist = nil
		if seen then
			dist = GetUnitToUnitDistance(bot, target)
		else
			local loc, age = LastSeen(cast.playerId)
			if loc ~= nil and age <= COMMIT_UNSEEN_SECONDS then
				dist = GetUnitToLocationDistance(bot, loc)
			end
		end
		local radius = Rules.COMMIT_OTHERS_RADIUS
		local others = 0
		for _, enemy in ipairs(enemies) do
			if
				enemy.unit ~= target
				and (enemy.dist <= radius or seen and GetUnitToUnitDistance(enemy.unit, target) <= radius)
			then
				others = others + 1
			end
		end
		for _, spot in ipairs(unseen or {}) do
			if
				spot.playerId ~= cast.playerId
				and (
					GetUnitToLocationDistance(bot, spot.loc) <= radius
					or seen and GetUnitToLocationDistance(target, spot.loc) <= radius
				)
			then
				others = others + 1
			end
		end
		local toKill = seen and HuskarFight.KillSeconds(bot, target, 0) or nil
		-- Ended by the damage he takes, not by who hits him (maintainer, 2026-12-13): `others` is on the line only.
		local why, toDie = Rules.CommitEnd({
			now = now,
			start = cast.start,
			broken = broken,
			targetAlive = not killed,
			targetDist = dist,
			outnumbered = outnumbered,
			health = health,
			measured = measuredLoss,
			toKill = toKill,
			laning = laning,
		})
		if why ~= nil then
			cast.commit = false
			cast.commitEnd = why
			-- The span his measured loss was taken over (HuskarRules.LossRate: up to HP_WINDOW).
			local first = bot._huskarHp ~= nil and bot._huskarHp[1] or nil
			local window = first ~= nil and math.max(0, now - first.t) or 0
			Say(
				string.format(
					"[SHy-HUSKAR] t=%.0f huskar commit-end why=%s target=%s secs=%.1f hp=%d dpsMeas=%d toKill=%.1f toDie=%.1f dmgTaken=%d window=%.1f others=%d dist=%d",
					now,
					why,
					tostring(cast.name),
					now - cast.start,
					Int(health),
					Int(measuredLoss or 0),
					toKill or -1,
					toDie or 99,
					Int(measuredLoss or 0),
					window,
					others,
					Int(dist or -1)
				)
			)
		end
	end
	if killed then
		EndBreak(bot, now, true, false)
	elseif not cast.commit and now - cast.start >= RESULT_SECONDS then
		EndBreak(bot, now, false, false)
	end
	return bot._huskarBreak ~= nil and bot._huskarBreak.commit == true
end

-- His own HP costs since the last think, for the measured loss (HuskarRules.CostNote): a Life Break or an Inner
-- Fire whose cooldown just started, and a Burning Spear attack (autocast on, a spear the hit-back ordered, or an
-- attack on a hero that carries the spear's burn: hero_huskar.lua orders its spears one by one with autocast off,
-- and counted as damage they were most of the "100 a second" he measured against a lone hero in game 77ed2d5; each
-- costs 2% of his max HP, datafeed hero_id=59 max_health_cost).
local function NoteCosts(bot, now, health, maxHealth)
	local costs = bot._huskarCosts
	local seen = bot._huskarCostSeen
	if seen == nil then
		seen = {}
		bot._huskarCostSeen = seen
	end
	-- Life Break pays at the end of the leap, not when its cooldown starts: the cost is noted on the think his HP
	-- drops (HuskarRules.LandedCost). Noted at the cast, a late drop read as about 200 HP a second of damage two
	-- seconds later.
	local lifeBreak = Ability(bot, "huskar_life_break")
	if lifeBreak ~= nil then
		local onCooldown = (lifeBreak:GetCooldownTimeRemaining() or 0) > 0
		if onCooldown and seen.lifeBreak == false then
			seen.pending = {
				at = now,
				share = Rules.LifeBreakShare(
					lifeBreak:GetSpecialValueFloat("health_cost_percent"),
					lifeBreak:GetLevel()
				),
			}
			StartBreak(bot, now)
		end
		seen.lifeBreak = onCooldown
	end
	if seen.pending ~= nil then
		local landed, awaited = Rules.LandedCost(seen.pending, now, seen.health or health, health)
		if landed ~= nil then
			costs = Rules.CostNote(costs, now, landed)
		end
		if not awaited then
			seen.pending = nil
		end
	end
	local innerFire = Ability(bot, "huskar_inner_fire")
	if innerFire ~= nil then
		local onCooldown = (innerFire:GetCooldownTimeRemaining() or 0) > 0
		if onCooldown and seen.innerFire == false then
			costs = Rules.CostNote(costs, now, innerFire:GetSpecialValueInt("health_cost") or 0)
		end
		seen.innerFire = onCooldown
	end
	local lastAttack = bot:GetLastAttackTime()
	if type(lastAttack) == "number" and seen.attack ~= nil and lastAttack > seen.attack then
		local spear = Ability(bot, "huskar_burning_spear")
		if spear ~= nil then
			local attacked = bot:GetAttackTarget()
			if
				spear:GetAutoCastState() == true
				or now < (bot._huskarSpearUntil or -999)
				or Fu.IsValidHero(attacked) and attacked:HasModifier(SPEAR_BURN)
			then
				costs = Rules.CostNote(costs, now, Rules.SPEAR_COST_SHARE * maxHealth)
			end
		end
	end
	seen.attack = type(lastAttack) == "number" and lastAttack or seen.attack
	seen.health = health
	costs = Rules.CostNote(costs, now, nil)
	bot._huskarCosts = costs
	return costs
end

-- The end of a leave or a stand: one result line.
local function EndEpisode(bot, now, died)
	local episode = bot._huskarEpisode
	if episode == nil then
		return
	end
	bot._huskarEpisode = nil
	Say(
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar fight-read-result verdict=%s secs=%.1f hpStart=%d hpEnd=%d died=%s kills=%d idleMax=%.1f why=%s",
			now,
			episode.verdict,
			now - episode.start,
			Int(episode.hp),
			died and 0 or Int(bot:GetHealth()),
			died and "yes" or "no",
			Kills(bot) - episode.kills,
			episode.idleMax or 0,
			tostring(episode.why)
		)
	)
end

local function TrackEpisode(bot, now, read)
	local episode = bot._huskarEpisode
	local live = read.verdict == "leave" or read.verdict == "stand"
	if episode ~= nil and (not live or episode.verdict ~= read.verdict) then
		EndEpisode(bot, now, false)
		episode = nil
	end
	if episode == nil and live then
		episode = {
			verdict = read.verdict,
			why = read.why,
			start = now,
			hp = read.health,
			kills = Kills(bot),
			idleMax = 0,
		}
		bot._huskarEpisode = episode
	elseif episode ~= nil and now - episode.start >= 1 and read.canHit and (read.idle or 0) < 99 then
		-- From the second second on (the first may still be the walk the stand replaced), and only while he has
		-- somebody in reach and may attack: a stand with nobody to hit is left to the shared rules. Never longer
		-- than the episode itself (HuskarRules.IdleIn).
		episode.idleMax = math.max(episode.idleMax or 0, Rules.IdleIn(read.idle, now, episode.start))
	end
end

local function LogRead(bot, now, read)
	local key = read.verdict
	if read.verdict == "clear" then
		bot._huskarReadKey = key
		return
	end
	-- A trade against neutral creeps alone (farming) is no fight: not printed.
	if read.verdict == "trade" and read.onUs == 0 and (read.creeps or 0) == 0 and not read.tower then
		return
	end
	if key == bot._huskarReadKey or now < (bot._huskarReadLogAt or -999) then
		if read.verdict ~= "trade" or now < (bot._huskarTradeLogAt or -999) then
			return
		end
	end
	bot._huskarReadKey = key
	bot._huskarReadLogAt = now + 1
	bot._huskarTradeLogAt = now + 5
	Say(
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar fight-read verdict=%s why=%s hp=%d hpr=%.2f floor=%d runDmg=%d runSecs=%.1f dps=%d dpsMeas=%d regen=%.0f toDie=%.1f toKill=%.1f on=%d enemies=%d creeps=%d allyCreeps=%d idle=%.1f ms=%d lane=%s mode=%d near=%d toDieAll=%.1f inRange=%s solo=%s ours=%d foes=%d noTarget=%s",
			now,
			read.verdict,
			tostring(read.why),
			Int(read.health),
			read.hpRatio,
			Int(read.floor),
			Int(read.runDmg),
			read.runSecs,
			Int(read.dps),
			Int(read.measured),
			read.regen or 0,
			read.toDie,
			read.toKill or -1,
			read.onUs,
			read.near or 0,
			read.creeps or 0,
			read.allyCreeps or 0,
			read.idle or 0,
			Int(read.moveSpeed),
			tostring(read.laning),
			Int(bot:GetActiveMode() or -1),
			read.nearHeroes or 0,
			read.toDieAll or 99,
			tostring(read.targetInRange == true),
			tostring(read.solo == true),
			read.ours or 1,
			read.foes or 0,
			tostring(read.noTarget == true)
		)
	)
end

-- What one enemy hero can do to him per second: the engine's 3 s estimate, or its plain attacks (AttackDps) when
-- that is more (game 128 t=2798: five heroes near a Life Break target read as 24 damage a second in all; the
-- estimate of a hero that is not fighting him yet is close to nothing).
local function AttackDps(bot, enemy)
	return (bot:GetActualIncomingDamage(enemy:GetAttackDamage() or 0, DAMAGE_TYPE_PHYSICAL) or 0)
		/ math.max(0.1, enemy:GetSecondsPerAttack() or 1.7)
end

-- Is this enemy hero hitting a building or a creep (not a hero)? Then its 3 s estimate on him is not what waits for
-- him there (game 77ed2d5: Death Prophet at a tower read as 595-690 a second).
local function HitsNonHero(enemy)
	local attacked = enemy:GetAttackTarget()
	return attacked ~= nil and not attacked:IsNull() and (attacked:IsBuilding() or attacked:IsCreep())
end

local function Compute(bot, frame)
	local now = DotaTime()
	local health = bot:GetHealth()
	local maxHealth = math.max(1, bot:GetMaxHealth())
	local moveSpeed = bot:GetCurrentMovementSpeed() or 300
	local regen = bot:GetHealthRegen() or 0
	local laning = now < Rules.LANING_SECONDS
	-- A change of his max HP (Armlet on or off, a level, a strength steal) moves his HP without any damage: the
	-- measured loss starts over.
	if bot._huskarMaxHp ~= nil and math.abs(bot._huskarMaxHp - maxHealth) >= 1 then
		bot._huskarHp = nil
	end
	bot._huskarMaxHp = maxHealth
	bot._huskarHp = Rules.HpSample(bot._huskarHp, now, health)
	local costs = NoteCosts(bot, now, health, maxHealth)
	local heroHit = bot:WasRecentlyDamagedByAnyHero(2.0)
	local towerHit = bot:WasRecentlyDamagedByTower(2.0)
	local creepHit = bot:WasRecentlyDamagedByCreep(2.0)
	local attackRange = bot:GetAttackRange() or 400
	local attackReach = attackRange + Rules.REACH_BUFFER
	local enemies, near = {}, 0
	local nearHeroes, nearDps = 0, 0
	local seenIds = {}
	-- The hero he kills fastest: one inside his attack range first (a stand needs it), else one within his reach.
	local target, targetKill = nil, nil
	local rangeTarget, rangeKill = nil, nil
	for _, enemy in pairs(bot:GetNearbyHeroes(READ_RADIUS, true, BOT_MODE_NONE) or {}) do
		if Fu.IsValidHero(enemy) and not Fu.IsSuspiciousIllusion(enemy) then
			near = near + 1
			local dist = GetUnitToUnitDistance(bot, enemy)
			local onUs = enemy:GetAttackTarget() == bot or heroHit and bot:WasRecentlyDamagedByHero(enemy, 2.0) == true
			local estimate = EstimateDps(enemy, bot)
			local attack = AttackDps(bot, enemy)
			local potential = math.max(estimate, attack)
			seenIds[enemy:GetPlayerID()] = true
			enemies[#enemies + 1] = {
				unit = enemy,
				dist = dist,
				reach = enemy:GetAttackRange() or 150,
				moveSpeed = enemy:GetCurrentMovementSpeed() or 300,
				onUs = onUs,
				dps = estimate,
				attack = attack,
				potential = potential,
				busy = not onUs and HitsNonHero(enemy),
			}
			if dist <= Rules.NEAR_RADIUS then
				nearHeroes = nearHeroes + 1
				nearDps = nearDps + potential
			end
			if dist <= attackReach and not enemy:IsAttackImmune() and not enemy:IsInvulnerable() then
				local kill = enemy:GetHealth() / math.max(1, EstimateDps(bot, enemy))
				if targetKill == nil or kill < targetKill then
					target, targetKill = enemy, kill
				end
				if dist <= attackRange + Rules.STAND_SLACK and (rangeKill == nil or kill < rangeKill) then
					rangeTarget, rangeKill = enemy, kill
				end
			end
		end
	end
	local targetInRange = rangeTarget ~= nil
	if targetInRange then
		target = rangeTarget
	end
	-- His side of the numbers: he and our heroes within ALLY_RADIUS (asked only with an enemy hero near).
	local ours = 1
	if near > 0 then
		for _, ally in pairs(bot:GetNearbyHeroes(Rules.ALLY_RADIUS, false, BOT_MODE_NONE) or {}) do
			if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
				ours = ours + 1
			end
		end
	end
	-- Enemy lane creeps whose attack target he is (also one that chases and has not hit yet), and the weakest of them
	-- in his reach: the creep he hits back.
	local creeps, creepDps = 0, 0
	local creepTarget, creepTargetHp = nil, nil
	for _, creep in pairs(bot:GetNearbyLaneCreeps(CREEP_RADIUS, true) or {}) do
		if Fu.IsValid(creep) and creep:GetAttackTarget() == bot then
			creeps = creeps + 1
			creepDps = creepDps
				+ bot:GetActualIncomingDamage(creep:GetAttackDamage() or 0, DAMAGE_TYPE_PHYSICAL)
					/ math.max(0.1, creep:GetSecondsPerAttack() or 1)
			local creepHp = creep:GetHealth()
			if
				GetUnitToUnitDistance(bot, creep) <= attackReach
				and not creep:IsAttackImmune()
				and (creepTargetHp == nil or creepHp < creepTargetHp)
			then
				creepTarget, creepTargetHp = creep, creepHp
			end
		end
	end
	local allyCreeps = 0
	if creeps > 0 then
		for _, creep in pairs(bot:GetNearbyLaneCreeps(CREEP_RADIUS, false) or {}) do
			if Fu.IsValid(creep) then
				allyCreeps = allyCreeps + 1
			end
		end
	end
	local towerDps, towerSecs = 0, 0
	if towerHit then
		local tower = (bot:GetNearbyTowers(900, true) or {})[1]
		if Fu.IsValidBuilding(tower) then
			-- The tower's damage and interval from the game files (#348), never the engine.
			towerDps = bot:GetActualIncomingDamage(Fu.TowerValues.Damage(tower) or 0, DAMAGE_TYPE_PHYSICAL)
				/ math.max(0.1, Fu.TowerValues.SecondsPerAttack(tower) or 1)
			towerSecs = math.max(
				0,
				(tower:GetAttackRange() or 700) + Rules.REACH_BUFFER - GetUnitToUnitDistance(bot, tower)
			) / math.max(1, moveSpeed)
		end
	end
	local safetySecs = nil
	if laning and (near > 0 or creeps > 0) then
		local ownTower = (bot:GetNearbyTowers(READ_RADIUS, false) or {})[1]
		if Fu.IsValidBuilding(ownTower) then
			safetySecs = math.max(0, GetUnitToUnitDistance(bot, ownTower) - Rules.SAFETY_RADIUS)
				/ math.max(1, moveSpeed)
		end
	end
	local toKill = nil
	if target ~= nil then
		toKill = HuskarFight.KillSeconds(bot, target, 0)
	end
	local broken = IsBroken(bot)
	-- His measured loss: his own costs are out of it (NoteCosts), the Armlet's drain too, and the last one is kept
	-- while his samples start over (HuskarRules.Measured).
	local measuredLoss
	measuredLoss, bot._huskarMeasLast, bot._huskarMeasAt = Rules.Measured(
		Rules.LossRate(bot._huskarHp, now, health, costs),
		now,
		bot._huskarMeasLast,
		bot._huskarMeasAt,
		bot:HasModifier(ARMLET_ON)
	)
	if not (heroHit or towerHit or creepHit) then
		measuredLoss = nil
	end
	-- Enemy heroes he does not see now but saw a moment ago, while it matters (somebody is near, a cast is open, or
	-- lane creeps are on him: game 129 t=436, five creeps and no hero in sight a second before two were on him).
	local unseen = nil
	if near > 0 or bot._huskarBreak ~= nil or laning and creeps > 0 then
		unseen = UnseenSpots(seenIds)
	end
	local unseenNear = 0
	for _, spot in ipairs(unseen or {}) do
		if GetUnitToLocationDistance(bot, spot.loc) <= Rules.COMMIT_OTHERS_RADIUS then
			unseenNear = unseenNear + 1
		end
	end
	-- The solo rule (maintainer, 2026-12-13): one enemy hero, mid/late game or an Armlet.
	local solo = near == 1 and unseenNear == 0 and (now >= Rules.SOLO_TIME or HoldsArmlet(bot))
	local commit = false
	if bot._huskarBreak ~= nil then
		local outnumbered = nearHeroes + unseenNear >= ours + Rules.OUTNUMBER
		local ok, running =
			pcall(UpdateBreak, bot, now, enemies, unseen, health, measuredLoss, broken, outnumbered, laning)
		if ok then
			commit = running == true
		else
			-- A broken tracker must not take the read with it: the cast is dropped, once a line.
			bot._huskarBreak = nil
			if not bot._huskarBreakErr then
				bot._huskarBreakErr = true
				Say(string.format("[SHy-HUSKAR] t=%.0f huskar life-break-track error=%s", now, tostring(running)))
			end
		end
	end
	local read = Rules.FightRead({
		health = health,
		maxHealth = maxHealth,
		regen = regen,
		moveSpeed = moveSpeed,
		laning = laning,
		broken = broken,
		enemies = enemies,
		measuredLoss = measuredLoss,
		solo = solo,
		commit = commit,
		towerDps = towerDps,
		towerSecs = towerSecs,
		creepDps = creepDps,
		creeps = creeps,
		allyCreeps = allyCreeps,
		ours = ours,
		foes = nearHeroes + unseenNear,
		safetySecs = safetySecs,
		toKill = toKill,
		heroHit = heroHit,
		nearHeroes = nearHeroes,
		nearDps = nearDps,
		targetInRange = targetInRange,
		rooted = bot:IsRooted(),
	})
	read.targetInRange = targetInRange
	read.ours = ours
	read.unseen = unseen
	read.broken = broken
	read.measuredKnown = measuredLoss ~= nil
	read.frame = frame
	read.maxHealth = maxHealth
	read.regen = regen
	read.moveSpeed = moveSpeed
	read.laning = laning
	read.near = near
	read.enemies = enemies
	read.target = target
	read.creepTarget = creepTarget
	read.allyCreeps = allyCreeps
	read.tower = towerDps > 0
	read.canHit = (target ~= nil or creepTarget ~= nil)
		and not (bot:IsStunned() or bot:IsDisarmed() or bot:IsHexed() or bot:IsNightmared())
	read.idle = Idle(bot)
	local state = bot._huskarState
	if state == nil then
		state = {}
		bot._huskarState = state
	end
	read.raw = read.verdict
	-- A hero that hit him in the last 2 s counts as near, seen or not: a think without a visible attacker must not
	-- drop a leave.
	read.verdict, read.why = Rules.Settle(state, now, read, math.max(near, heroHit and 1 or 0))
	LogRead(bot, now, read)
	TrackEpisode(bot, now, read)
	return read
end

-- The read of this frame (one GameTime value), or nil when the bot is not Huskar or is dead.
function HuskarFight.Read(bot)
	if bot == nil or bot:GetUnitName() ~= HUSKAR or not bot:IsAlive() then
		return nil
	end
	local frame = GameTime()
	local cached = bot._huskarRead
	if cached ~= nil and cached.frame == frame then
		return cached
	end
	local ok, read = pcall(Compute, bot, frame)
	if not ok then
		if not bot._huskarReadErr then
			-- Once per bot: a broken read must not take the retreat desire or the spells down with it.
			bot._huskarReadErr = true
			Say(string.format("[SHy-HUSKAR] t=%.0f huskar fight-read error=%s", DotaTime(), tostring(read)))
		end
		read = { frame = frame, verdict = "clear", why = "error", health = bot:GetHealth(), floor = 0, runDmg = 0 }
	end
	bot._huskarRead = read
	return read
end

-- Does the read keep him in the fight (a percentage rule should not send him out)?
function HuskarFight.Stays(bot)
	local read = HuskarFight.Read(bot)
	return read ~= nil and (read.verdict == "stand" or read.verdict == "trade" or read.verdict == "kill")
end

-- Whom he hits back: in a stand the hero he kills fastest in reach (attack range + REACH_BUFFER, no chase), in a
-- trade a hero only inside his attack range (he does not walk up to one), else the weakest lane creep that hits him.
local function HitBackTarget(bot, read)
	local hero = read.target
	if Fu.IsValidHero(hero) and not hero:IsAttackImmune() and not hero:IsInvulnerable() then
		if read.verdict == "stand" or GetUnitToUnitDistance(bot, hero) <= (bot:GetAttackRange() or 400) + 50 then
			return hero, "hero"
		end
	end
	local creep = read.creepTarget
	if Fu.IsValid(creep) then
		return creep, "creep"
	end
	return nil, nil
end

-- The hero of his stand (nil outside one): Life Break is asked for it there (hero_huskar.lua ConsiderR), because a
-- stand is not an attack mode and the ultimate was only considered in one (game 129).
function HuskarFight.StandTarget(bot)
	local read = HuskarFight.Read(bot)
	if read == nil or read.verdict ~= "stand" then
		return nil
	end
	local target = HitBackTarget(bot, read)
	if Fu.IsValidHero(target) then
		return target
	end
	return nil
end

local function RetreatDesire(bot, desire)
	local now = DotaTime()
	if not bot:IsAlive() then
		EndEpisode(bot, now, true)
		if bot._huskarBreak ~= nil then
			EndBreak(bot, now, not HeroAlive(bot._huskarBreak.playerId), true)
		end
		bot._huskarState, bot._huskarHp, bot._huskarRead = nil, nil, nil
		bot._huskarCosts, bot._huskarCostSeen, bot._huskarHit, bot._huskarMaxHp = nil, nil, nil, nil
		bot._huskarGate, bot._huskarMeasLast, bot._huskarMeasAt, bot._huskarWalk = nil, nil, nil, nil
		return desire
	end
	local read = HuskarFight.Read(bot)
	if read == nil then
		return desire
	end
	local tag = bot._retreatLineNow or 0
	-- A stand with nobody in his reach (a ranged hero kites him; he does not chase): there is nothing to fight, so
	-- the shared rules keep their say.
	if read.verdict == "stand" and HitBackTarget(bot, read) == nil then
		if desire > 0 and now >= (bot._huskarNoTargetLogAt or -999) then
			bot._huskarNoTargetLogAt = now + 5
			Say(
				string.format(
					"[SHy-HUSKAR] t=%.0f huskar stand-no-target desire=%.2f tag=%d hp=%d enemies=%d creeps=%d",
					now,
					desire,
					Int(tag),
					Int(read.health),
					read.near or 0,
					read.creeps or 0
				)
			)
		end
		return desire
	end
	-- The damage read (live game 7132d75, maintainer 2026-12-13): the hard retreat and a lift outside the rules defer
	-- to it. measured: only a loss he really measured (never the engine's estimate).
	local measured = read.measuredKnown and read.measured or nil
	local outTrades, toDie = Rules.OutTrades({
		health = read.health,
		measured = measured,
		toKill = read.toKill,
		inRange = read.targetInRange,
		outnumbered = read.outnumbered,
		foes = read.foes,
		laning = read.laning,
		commit = read.why == "commit",
	})
	-- The retreat rules' own desire this think (mode_retreat_generic.lua sets it before the wraps around it).
	local inner = bot._retreatDesireAt == now and bot._retreatDesireNow or nil
	local out, rule = Rules.RetreatDesire(read.verdict, tag, desire, read.noTarget, outTrades, inner)
	local hardRetreat = Rules.HP_RULES[tag] == "hard-retreat"
	if
		hardRetreat
		and desire > 0
		and (read.verdict == "trade" or read.verdict == "kill" or read.verdict == "stand")
		and not (read.verdict == "trade" and read.noTarget)
	then
		local skipped = rule ~= nil
		local logKey = skipped and "_huskarHardSkipLogAt" or "_huskarHardKeepLogAt"
		if now >= (bot[logKey] or -999) then
			bot[logKey] = now + 3
			Say(
				string.format(
					"[SHy-RETREAT] t=%.0f huskar %s why=huskar-read verdict=%s read=%s toKill=%.1f toDie=%.1f dmgTaken=%d hp=%d tag=%d",
					now,
					skipped and "hard-retreat-skip" or "hard-retreat-keep",
					read.verdict,
					tostring(read.why),
					read.toKill or -1,
					toDie or 99,
					Int(measured or 0),
					Int(read.health),
					Int(tag)
				)
			)
		end
	end
	-- A hard retreat skipped in a trade prints only the line above (game 128's check: no `rule-skip
	-- rule=hard-retreat verdict=trade`, the skip of the old rule).
	if rule ~= nil and not (hardRetreat and read.verdict == "trade") and now >= (bot._huskarSkipLogAt or -999) then
		bot._huskarSkipLogAt = now + 3
		Say(
			string.format(
				"[SHy-RETREAT] t=%.0f huskar rule-skip rule=%s verdict=%s desire=%.2f hp=%.2f tag=%d",
				now,
				rule,
				read.verdict,
				desire,
				read.hpRatio or 0,
				Int(tag)
			)
		)
	end
	return out
end

-- Wraps the retreat mode's GetDesire (mode_retreat_generic.lua), outside its holds: a leave is LEAVE_DESIRE, and in
-- a stand / trade / kill the percentage rules (over-evasive, creep-low, creep-aggro, the fountain line, the HP
-- formula, a held or lifted desire) give no retreat. The hard retreat, and a lift added outside the retreat rules on a
-- tag that is no HP rule (the duel rules' leave lift of PR #330), defer to the damage read (HuskarRules.OutTrades,
-- live game 7132d75): a stand or a commit overrules them, a kill unless the damage he measured says he loses, a trade
-- only while it says he out-trades the hero in his attack range (game 128: in a trade by the estimate alone it keeps
-- its say). Every other hero passes through.
function HuskarFight.WrapRetreat(getDesire)
	if getDesire == nil then
		return getDesire
	end
	return function(...)
		local desire = getDesire(...)
		if type(desire) ~= "number" then
			return desire
		end
		local bot = GetBot()
		if bot == nil or bot:GetUnitName() ~= HUSKAR then
			return desire
		end
		local ok, out = pcall(RetreatDesire, bot, desire)
		if ok and type(out) == "number" then
			return out
		end
		if not ok and not bot._huskarWrapErr then
			bot._huskarWrapErr = true
			Say(string.format("[SHy-HUSKAR] t=%.0f huskar retreat-wrap error=%s", DotaTime(), tostring(out)))
		end
		return desire
	end
end

-- His own attack order (HuskarRules.HitsBack): in a stand, and in a trade while enemy lane creeps hit him with no
-- creep of ours near. Called every think by hero_huskar.lua and by the laning mode before its creep-aggro step (the
-- step and the wait spot would walk him off again). Burning Spear goes on the target when his HP pays for it
-- (HuskarRules.CostGate, the floor: this replaces a fixed HP share and a "no creep of ours" rule for that state).
-- Returns true while he has a target: the caller gives no other order this frame.
-- Open (game 128 t=3100-3103): the order is given from his ability think, and the active mode's own Think can
-- still take the frame (retreat is Valve's Think, which no script can wrap; defend mid gave its own orders): three
-- hit-back orders, no attack for 2.4 s. The `hit-back ... idle= mode=` line shows it.
function HuskarFight.HitBack(bot)
	local read = HuskarFight.Read(bot)
	if read == nil or not Rules.HitsBack(read.verdict, read.creeps, read.allyCreeps) then
		return false
	end
	-- Outside a stand the order gives way to a tower that shoots him and to a retreat that is already running (the
	-- tower escape, the enemy-base run, a leave): those walk him out, and an attack order would stop the walk.
	if read.verdict ~= "stand" and (read.tower or bot:GetActiveMode() == BOT_MODE_RETREAT) then
		return false
	end
	local target, kind = HitBackTarget(bot, read)
	if target == nil then
		return false
	end
	if bot:IsChanneling() or bot:IsUsingAbility() or bot:IsCastingAbility() then
		return true
	end
	local now = DotaTime()
	local hit = bot._huskarHit
	if hit == nil then
		hit = {}
		bot._huskarHit = hit
	end
	bot:SetTarget(target)
	local spear = Ability(bot, "huskar_burning_spear")
	local useSpear = spear ~= nil
		and spear:GetAutoCastState() ~= true
		and spear:IsFullyCastable()
		and not bot:IsDisarmed()
		and not target:IsMagicImmune()
		and Rules.CostGate({
			verdict = read.verdict,
			health = read.health,
			cost = Rules.SPEAR_COST_SHARE * (read.maxHealth or 0),
			floor = read.floor,
			runDmg = read.runDmg,
			commit = read.why == "commit",
		})
	local ordered = false
	if useSpear then
		-- One spear per attack: the order again once the last one is out.
		if now >= (hit.spearAt or -999) then
			hit.spearAt = now + math.max(0.4, bot:GetSecondsPerAttack() or 1)
			bot._huskarSpearUntil = now + 1.5
			bot:Action_UseAbilityOnEntity(spear, target)
			ordered = true
		end
	elseif bot:GetAttackTarget() ~= target and now >= (hit.attackAt or -999) then
		hit.attackAt = now + 0.5
		bot:Action_AttackUnit(target, false)
		ordered = true
	end
	if ordered and (hit.target ~= target or now >= (hit.logAt or -999)) then
		hit.target, hit.logAt = target, now + 3
		Say(
			string.format(
				"[SHy-HUSKAR] t=%.0f huskar hit-back verdict=%s target=%s kind=%s spear=%s hp=%d floor=%d creeps=%d allyCreeps=%d idle=%.1f mode=%d",
				now,
				read.verdict,
				Short(target),
				kind,
				useSpear and "yes" or "no",
				Int(read.health),
				Int(read.floor),
				read.creeps or 0,
				read.allyCreeps or 0,
				read.idle or 0,
				Int(bot:GetActiveMode() or -1)
			)
		)
	end
	return true
end

-- A walk out that does not walk (HuskarRules.LeaveStuck, game 130 t=493-502: retreat mode for 9 s from 96% HP, 66
-- units moved, the tower and three creeps on him; Valve's retreat Think gave a move order, unverified why it did not
-- walk). Watched: a leave, or the retreat mode with something on him (HuskarRules.LeaveWatched). Every
-- LEAVE_STUCK_SECONDS of it he checks how far he got; when stuck he orders his own walk to the fountain every think
-- for LEAVE_WALK_SECONDS. Called every think by hero_huskar.lua before his spells, which may still take the frame (a
-- cast replaces the move for its cast point; disabled: no order then). Returns true while that walk runs. Lines:
-- `[SHy-HUSKAR] leave-stuck` when it starts, `leave-walk-result moved=` when it ends.
-- Open: whether an order from his ability think wins the frame over the retreat Think (game 128 t=3100: three
-- hit-back orders, no attack); the result line shows it.
function HuskarFight.LeaveWalk(bot)
	local read = HuskarFight.Read(bot)
	local walk = bot._huskarWalk
	local now = DotaTime()
	local loc = bot:GetLocation()
	local retreating = bot:GetActiveMode() == BOT_MODE_RETREAT
	local watched = read ~= nil and Rules.LeaveWatched(read.verdict, retreating)
	if walk ~= nil and walk.walkUntil ~= nil and (not watched or now >= walk.walkUntil) then
		local dx, dy = loc.x - walk.fromX, loc.y - walk.fromY
		Say(
			string.format(
				"[SHy-HUSKAR] t=%.0f huskar leave-walk-result moved=%d secs=%.1f hp=%d verdict=%s mode=%d",
				now,
				Int(math.sqrt(dx * dx + dy * dy)),
				now - walk.fromAt,
				Int(bot:GetHealth()),
				read ~= nil and tostring(read.verdict) or "none",
				Int(bot:GetActiveMode() or -1)
			)
		)
		walk.walkUntil = nil
		walk.at, walk.x, walk.y = now, loc.x, loc.y
	end
	if not watched then
		bot._huskarWalk = nil
		return false
	end
	if walk == nil then
		walk = { at = now, x = loc.x, y = loc.y }
		bot._huskarWalk = walk
	end
	local disabled = bot:IsRooted()
		or bot:IsStunned()
		or bot:IsHexed()
		or bot:IsNightmared()
		or bot:IsChanneling()
		or bot:IsCastingAbility()
		or bot:IsUsingAbility()
	if walk.walkUntil == nil and now - walk.at >= Rules.LEAVE_STUCK_SECONDS then
		local dx, dy = loc.x - walk.x, loc.y - walk.y
		local moved = math.sqrt(dx * dx + dy * dy)
		if Rules.LeaveStuck(read.verdict, moved, now - walk.at, disabled, retreating) then
			walk.walkUntil = now + Rules.LEAVE_WALK_SECONDS
			walk.fromX, walk.fromY, walk.fromAt = loc.x, loc.y, now
			local tower = (bot:GetNearbyTowers(900, true) or {})[1]
			Say(
				string.format(
					"[SHy-HUSKAR] t=%.0f huskar leave-stuck moved=%d secs=%.1f hp=%d verdict=%s why=%s mode=%d action=%d creepsClose=%d towerDist=%d ms=%d",
					now,
					Int(moved),
					now - walk.at,
					Int(read.health),
					tostring(read.verdict),
					tostring(read.why),
					Int(bot:GetActiveMode() or -1),
					Int(bot:GetCurrentActionType() or -1),
					#(bot:GetNearbyLaneCreeps(200, true) or {}),
					Fu.IsValidBuilding(tower) and Int(GetUnitToUnitDistance(bot, tower)) or -1,
					Int(read.moveSpeed)
				)
			)
		end
		walk.at, walk.x, walk.y = now, loc.x, loc.y
	end
	if walk.walkUntil ~= nil and not disabled then
		bot:Action_MoveToLocation(Fu.GetTeamFountain())
		return true
	end
	return false
end

-- The last will of a hero with no last-will spell (bots/lib/systems/last_will.lua, `why=no-list`). His last will
-- is a stand (maintainer, 2026-12-12), but the read alone decides whether this is one: the last will's own "about to
-- die" comes from raw HP samples that hold his Life Break cost, and in game 128 it started stands at 44-49% HP right
-- after a jump (t=891, 1441, 2799) and replaced a leave (t=1354). So this only prints what the read says:
-- `last-will-stand` when the verdict is a stand, `last-will-skip why=<verdict>|break` otherwise. will: the last
-- will's state ({ ttd, hp, ... }), printed only. Returns true for Huskar, false for every other hero.
function HuskarFight.LastWill(bot, will)
	local read = HuskarFight.Read(bot)
	if read == nil then
		return false
	end
	local now = DotaTime()
	if now < (bot._huskarWillLogAt or -999) then
		return true
	end
	bot._huskarWillLogAt = now + 3
	local stands = read.verdict == "stand"
	local why = read.verdict
	if read.verdict == "generic" then
		why = "break"
	elseif read.why == "error" then
		why = "read-error"
	end
	local lastSecs = (read.measured or 0) > 0 and (read.health or 0) / read.measured or 99
	Say(
		string.format(
			"[SHy-CORNERED] t=%.0f huskar %s why=%s ttd=%.2f hp=%.2f lastSecs=%.1f runDmg=%d target=%s inRange=%s",
			now,
			stands and "last-will-stand" or "last-will-skip",
			stands and tostring(read.why) or why,
			will ~= nil and will.ttd or -1,
			read.hpRatio or 0,
			lastSecs,
			Int(read.runDmg),
			Short(read.target),
			tostring(read.targetInRange == true)
		)
	)
	return true
end

-- Inner Fire (health_cost 75 / 100 / 125 / 150, datafeed hero_id=59). Returns ok, standCast:
--   ok         false: his HP does not pay for it now (HuskarRules.CostGate)
--   standCast  in a stand, an enemy hero within the radius is attacking him and can be disarmed: cast now
function HuskarFight.InnerFireGate(bot, cost, radius)
	local read = HuskarFight.Read(bot)
	if read == nil then
		return true, false
	end
	local ok, why = Rules.CostGate({
		verdict = read.verdict,
		health = read.health,
		cost = cost,
		floor = read.floor,
		runDmg = read.runDmg,
		commit = read.why == "commit",
	})
	local standCast = false
	local inRadius = 0
	for _, enemy in ipairs(read.enemies or {}) do
		if enemy.dist <= (radius or 500) - 32 and Fu.IsValidHero(enemy.unit) then
			inRadius = inRadius + 1
			if
				ok
				and read.verdict == "stand"
				and enemy.unit:GetAttackTarget() == bot
				and not enemy.unit:IsDisarmed()
				and Fu.CanCastOnNonMagicImmune(enemy.unit)
			then
				standCast = true
			end
		end
	end
	if not ok and inRadius > 0 then
		local now = DotaTime()
		if now >= (bot._huskarFireSkipLogAt or -999) then
			bot._huskarFireSkipLogAt = now + 5
			Say(
				string.format(
					"[SHy-HUSKAR] t=%.0f huskar inner-fire skip why=%s hp=%d cost=%d floor=%d verdict=%s enemies=%d",
					now,
					why,
					Int(read.health),
					Int(cost),
					Int(read.floor),
					read.verdict,
					inRadius
				)
			)
		end
	end
	return ok, standCast
end

-- One line per Inner Fire cast (hero_huskar.lua calls it when it queues the cast).
function HuskarFight.LogInnerFire(bot, cost, reason)
	local read = HuskarFight.Read(bot)
	local now = DotaTime()
	if now < (bot._huskarFireLogAt or -999) then
		return
	end
	bot._huskarFireLogAt = now + 1
	Say(
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar inner-fire cast why=%s hp=%d cost=%d floor=%d verdict=%s",
			now,
			tostring(reason or "-"),
			Int(bot:GetHealth()),
			Int(cost),
			Int(read ~= nil and read.floor or 0),
			read ~= nil and read.verdict or "-"
		)
	)
end

-- Inner Fire on creeps (farm / push / defend): the HP share left after the cost (HuskarRules.SpamGate). The mana
-- rule (Fu.IsAllowedToSpam) never passed for him: he has no mana pool.
function HuskarFight.CanSpam(bot, cost)
	return Rules.SpamGate(bot:GetHealth(), bot:GetMaxHealth(), cost)
end

-- Life Break on a hero (HuskarRules.EntryGate): the cast and the stay / leave decision share one read. Returns ok.
-- Game data (Valve datafeed herodata hero_id=59, huskar_life_break): he pays health_cost_percent 0.32 / 0.38 / 0.44
-- of his current HP, the target loses health_damage 0.32 / 0.38 / 0.44 of its current HP (magical, damage 2; it
-- pierces debuff immunity, immunity 3), then movespeed -60% and attack_speed 60 / 100 / 140 slower for 3 / 4 / 5 s;
-- the leap is 1200 units a second over a 550 cast range, cooldown 15 / 13 / 11 s. Berserker's Blood (same feed):
-- up to 170 / 220 / 270 / 320 attack speed, 25 / 40 / 55 / 70% of his strength as HP regen and 15 / 20 / 25 / 30%
-- magic resistance, all of it at 10% HP. So low HP is no reason to hold the jump against one hero.
function HuskarFight.LifeBreakGate(bot, target, ability)
	local read = HuskarFight.Read(bot)
	if read == nil or not Fu.IsValidHero(target) then
		return true
	end
	local now = DotaTime()
	local level = ability:GetLevel()
	local costShare = Rules.LifeBreakShare(ability:GetSpecialValueFloat("health_cost_percent"), level)
	local damageShare = Rules.LifeBreakShare(ability:GetSpecialValueFloat("health_damage"), level)
	local cost = read.health * costShare
	-- Life Break deals its share of the target's current HP as magical damage (datafeed: damage 2).
	local upfront = target:GetActualIncomingDamage(target:GetHealth() * damageShare, DAMAGE_TYPE_MAGICAL)
	local toKill = HuskarFight.KillSeconds(bot, target, upfront)
	-- Every visible enemy hero near the target counts in full, on him or not (game 128 t=2798: only the heroes
	-- already on him did, and the sum was shared with our heroes: entryDps=24 for a jump into five). One that is
	-- hitting a building or a creep counts with its plain attacks (game 77ed2d5).
	local potential, onUs, enemiesThere, others = 0, 0, 0, 0
	-- The nearest enemy hero to him other than the target, among those counted (the group commit's line).
	local othersDist = nil
	local function NoteOther(dist)
		if othersDist == nil or dist < othersDist then
			othersDist = dist
		end
	end
	-- The enemy heroes the counts below place (in sight, or seen a moment ago near him or the target): the rest are the
	-- solo rule's hidden ones (HiddenNear).
	local placed = {}
	for _, enemy in ipairs(read.enemies or {}) do
		if Fu.IsValidHero(enemy.unit) then
			placed[enemy.unit:GetPlayerID()] = true
			if enemy.onUs then
				onUs = onUs + enemy.dps
			end
			local toTarget = enemy.unit == target and 0 or GetUnitToUnitDistance(enemy.unit, target)
			if toTarget <= Rules.ENTRY_RADIUS then
				potential = potential + (enemy.busy and enemy.attack or enemy.potential or enemy.dps)
			end
			if toTarget <= Rules.ENTRY_COUNT_RADIUS then
				enemiesThere = enemiesThere + 1
				if enemy.unit ~= target then
					NoteOther(enemy.dist)
				end
			elseif enemy.dist <= Rules.COMMIT_OTHERS_RADIUS then
				others = others + 1
				NoteOther(enemy.dist)
			end
		end
	end
	-- Enemy heroes seen a moment ago (fog, or just outside his 1600 radius) count for the numbers too.
	for _, spot in ipairs(read.unseen or {}) do
		if GetUnitToLocationDistance(target, spot.loc) <= Rules.ENTRY_COUNT_RADIUS then
			enemiesThere = enemiesThere + 1
			placed[spot.playerId] = true
			NoteOther(GetUnitToLocationDistance(bot, spot.loc))
		elseif GetUnitToLocationDistance(bot, spot.loc) <= Rules.COMMIT_OTHERS_RADIUS then
			others = others + 1
			placed[spot.playerId] = true
			NoteOther(GetUnitToLocationDistance(bot, spot.loc))
		end
	end
	-- ours: he and our heroes within ENTRY_ALLY_RADIUS of the target; alliesNear: our heroes within SOLO_ALLY_RADIUS
	-- of him or ENTRY_ALLY_RADIUS of the target (the solo rule's "nobody of ours near").
	local ours, alliesNear = 1, 0
	for _, ally in pairs(bot:GetNearbyHeroes(READ_RADIUS, false, BOT_MODE_NONE) or {}) do
		if ally ~= bot and Fu.IsValidHero(ally) and not ally:IsIllusion() then
			local atTarget = GetUnitToUnitDistance(ally, target) <= Rules.ENTRY_ALLY_RADIUS
			if atTarget then
				ours = ours + 1
			end
			if atTarget or GetUnitToUnitDistance(ally, bot) <= Rules.SOLO_ALLY_RADIUS then
				alliesNear = alliesNear + 1
			end
		end
	end
	local hidden = HiddenNear(target, placed)
	-- An enemy tower that covers the target shoots him after the jump (game 128 t=807).
	local towerDps = 0
	for _, tower in pairs(bot:GetNearbyTowers(READ_RADIUS, true) or {}) do
		if
			Fu.IsValidBuilding(tower)
			and GetUnitToUnitDistance(tower, target) <= (tower:GetAttackRange() or 700) + 100
		then
			towerDps = towerDps
				+ bot:GetActualIncomingDamage(Fu.TowerValues.Damage(tower) or 0, DAMAGE_TYPE_PHYSICAL)
					/ math.max(0.1, Fu.TowerValues.SecondsPerAttack(tower) or 1)
		end
	end
	-- The Aegis on the target does not hold the jump (maintainer, 2026-12-13: against solo he "must use the ulti");
	-- it is on the line. Unverified that FindItemSlot reads an enemy's inventory: guarded, "no" when it cannot.
	local okAegis, hasAegis = pcall(Fu.IsHaveAegis, target)
	local aegis = okAegis and hasAegis == true
	local ok, why, floor, hpAfter, entryDps, solo = Rules.EntryGate({
		verdict = read.verdict,
		health = read.health,
		maxHealth = read.maxHealth,
		cost = cost,
		share = costShare,
		regen = read.regen,
		laning = read.laning,
		entryDps = math.max(onUs, potential),
		towerDps = towerDps,
		enemies = enemiesThere,
		ours = ours,
		others = others,
		late = now >= Rules.SOLO_TIME,
		armlet = HoldsArmlet(bot),
		broken = read.broken == true or read.verdict == "generic",
		measured = read.measuredKnown and read.measured or nil,
		toKill = toKill,
		hidden = hidden,
		alliesNear = alliesNear,
	})
	if ok then
		-- A jump into two or more enemy heroes commits too when the target dies within the slow plus 2 s, whoever
		-- hits him (live game 7132d75 40:00; maintainer, 2026-12-13: "i think huskar can solo or 1v2").
		local slow = Rules.LifeBreakSlow(ability:GetSpecialValueFloat("slow_duration_tooltip"), level)
		local group = Rules.GroupCommit({
			why = why,
			enemies = enemiesThere,
			others = others,
			toKill = toKill,
			slow = slow,
			late = now >= Rules.SOLO_TIME,
			armlet = HoldsArmlet(bot),
			laning = read.laning,
		})
		-- The cast itself is seen by its cooldown (NoteCosts): this yes becomes the cast then.
		bot._huskarGate = {
			at = now,
			why = why,
			target = target,
			name = Short(target),
			playerId = target:GetPlayerID(),
			aegis = aegis,
			group = group,
			others = math.max(0, enemiesThere - 1) + others,
			othersDist = othersDist,
			toKill = toKill,
			slow = slow,
		}
	end
	local logAt = ok and "_huskarBreakCastLogAt" or "_huskarBreakSkipLogAt"
	if now >= (bot[logAt] or -999) then
		bot[logAt] = now + (ok and 1 or 3)
		Say(
			string.format(
				"[SHy-HUSKAR] t=%.0f huskar life-break %s why=%s target=%s hp=%d hpAfter=%d floor=%d entryDps=%d toKill=%.1f verdict=%s ours=%d enemies=%d tower=%d others=%d solo=%s aegis=%s hidden=%d alliesNear=%d",
				now,
				ok and "cast" or "skip",
				why,
				Short(target),
				Int(read.health),
				Int(hpAfter),
				Int(floor),
				Int(entryDps),
				toKill,
				read.verdict,
				ours,
				enemiesThere,
				Int(towerDps),
				others,
				tostring(solo),
				aegis and "yes" or "no",
				hidden,
				alliesNear
			)
		)
	end
	return ok
end

-- Burning Spear on a hero holds his other orders until the swing is out (live game 132, maintainer at about 4:00:
-- "huskar attack cancelling to a hero, not actually hit muerta"; values and reasons in huskar_rules.lua SpearHoldSeconds).
-- The hold is the shared cast hold (bot._castHoldUntil): global_overrides.lua OhaCastGuard skips our mode Thinks (the
-- laning wait spot, lh-prep and harass reset, team roam, the attack override) and the item think returns before the
-- last-hit timing, the last-hit overlay, the kite step, his items and his spells; it calls hero_huskar.lua
-- X.CastHoldTick, which runs HuskarFight.SpearTick. The retreat mode's Think is not paused, so a retreat ends the hold.
-- Log: [SHy-HUSKAR] t= huskar spear-result target= hit=yes|no by=debuff|hp|- why= dist0= secs= hold= end= swing= hp0= hp=
--   once per spear on a hero: when it lands, or SpearResultSeconds after the order (end= why the hold ended:
--   hit|dead|unseen|leave|retreat|time|next, or "none" when no hold was set: a leave read at the order; swing=yes: his
--   last attack time moved after the order, so hit=no swing=no is a swing that never came, swing=yes a missed one or a
--   target that walked off after it)

-- The burn on the target: present, stack count, seconds left.
local function BurnState(target)
	local index = target:GetModifierByName(SPEAR_BURN)
	if index == nil or index < 0 then
		return false, 0, 0
	end
	return true, target:GetModifierStackCount(index) or 0, target:GetModifierRemainingDuration(index) or 0
end

local function ReleaseSpearHold(bot, watch, now, why)
	if not watch.held then
		return
	end
	watch.held = false
	watch.endWhy = why
	watch.endAt = now
	-- Only our own hold: another hold set since then keeps its time.
	if bot._castHoldUntil == watch.holdUntil then
		bot._castHoldUntil = nil
	end
end

-- resolved: read at its time (SpearResultSeconds), not cut short by a spear on another unit or the target's death. Only
-- such a read with no hit is a miss (the SPEAR_RETRY_SECONDS wait on that hero).
local function SpearResult(bot, watch, now, endWhy, resolved)
	ReleaseSpearHold(bot, watch, now, endWhy)
	bot._huskarSpear = nil
	if resolved and watch.hitBy == nil then
		bot._huskarSpearMiss = { target = watch.target, at = now }
	end
	local lastAttack = bot:GetLastAttackTime()
	local swung = type(lastAttack) == "number"
		and type(watch.lastAttack0) == "number"
		and lastAttack > watch.lastAttack0
	Say(
		string.format(
			"[SHy-HUSKAR] t=%.0f huskar spear-result target=%s hit=%s by=%s why=%s dist0=%d secs=%.1f hold=%.2f end=%s swing=%s hp0=%d hp=%d",
			now,
			watch.name,
			watch.hitBy ~= nil and "yes" or "no",
			watch.hitBy or "-",
			tostring(watch.why),
			Int(watch.dist0),
			now - watch.at,
			watch.hold,
			watch.endWhy or "none",
			swung and "yes" or "no",
			Int(watch.hp0),
			Int(watch.hp or -1)
		)
	)
end

-- A spear on this unit is still watched (ordered, not read yet): hero_huskar.lua does not order it again, so the
-- clear + queue of a new order cannot cut a swing that is a frame late, and the result stays with the spear that landed.
function HuskarFight.SpearPending(bot, target)
	local watch = bot._huskarSpear
	return watch ~= nil and target ~= nil and watch.target == target
end

-- hero_huskar.lua calls this after a spear order. target: the spear's target; why: the reason name of its log line.
-- On a hero it starts the watch for the result line and, unless the read says leave, the hold.
function HuskarFight.SpearOrdered(bot, target, why)
	if target == nil or target:IsNull() or not target:IsHero() then
		return
	end
	local now = DotaTime()
	local watch = bot._huskarSpear
	if watch ~= nil then
		-- A new spear before the last one was read (another unit): the old one is read now, and is no miss.
		SpearResult(bot, watch, now, "next", false)
	end
	local dist = GetUnitToUnitDistance(bot, target)
	local range = bot:GetAttackRange() or 400
	local hold = Rules.SpearHoldSeconds(dist, range, bot:GetCurrentMovementSpeed())
	local has, stacks, left = BurnState(target)
	watch = {
		target = target,
		name = Short(target),
		why = why,
		at = now,
		dist0 = dist,
		hold = hold,
		swingAt = now + Rules.SpearSwingSeconds(hold),
		lastAttack0 = bot:GetLastAttackTime(),
		hp0 = target:GetHealth(),
		has0 = has,
		stacks0 = stacks,
		left0 = left,
		resolveAt = now + Rules.SpearResultSeconds(hold, range),
	}
	bot._huskarSpear = watch
	local read = HuskarFight.Read(bot)
	if read ~= nil and read.verdict == "leave" then
		return
	end
	watch.held = true
	watch.holdUntil = now + hold
	bot._castHoldUntil = watch.holdUntil
end

-- Every think, from the top of hero_huskar.lua SkillsComplement and from X.CastHoldTick while the hold is on: is the
-- spear in, does the hold end, is it time for the result line.
function HuskarFight.SpearTick(bot)
	local watch = bot._huskarSpear
	if watch == nil then
		return
	end
	local now = DotaTime()
	local target = watch.target
	local gone = target == nil or target:IsNull() or not target:IsAlive()
	local unseen = not gone and not target:CanBeSeen()
	if not gone and not unseen and watch.hitBy == nil then
		local has, stacks, left = BurnState(target)
		watch.hp = target:GetHealth()
		-- The HP to compare: hers when his swing can be out (damage taken during his walk is not his spear).
		local swingOut = now >= watch.swingAt
		if swingOut and watch.hpSwing == nil then
			watch.hpSwing = watch.hp
		end
		watch.hitBy = Rules.SpearHit({
			has0 = watch.has0,
			stacks0 = watch.stacks0,
			left0 = watch.left0,
			hp0 = watch.hpSwing,
			has = has,
			stacks = stacks,
			left = left,
			hp = watch.hp,
			swingOut = swingOut,
		})
	end
	if watch.held then
		local read = HuskarFight.Read(bot)
		local why = Rules.SpearHoldEnd({
			now = now,
			holdUntil = watch.holdUntil,
			gone = gone,
			unseen = unseen,
			hit = watch.hitBy ~= nil,
			verdict = read ~= nil and read.verdict or nil,
			retreating = bot:GetActiveMode() == BOT_MODE_RETREAT,
		})
		if why ~= nil then
			ReleaseSpearHold(bot, watch, now, why)
		end
	end
	if watch.hitBy ~= nil or gone or now >= watch.resolveAt then
		SpearResult(bot, watch, now, gone and "dead" or nil, not gone)
	end
end

-- Is a harass spear on this hero held back (HuskarRules.SpearHarassSkip)? Returns the reason or nil.
function HuskarFight.SpearHarassSkip(bot, target)
	local read = HuskarFight.Read(bot)
	local miss = bot._huskarSpearMiss
	return Rules.SpearHarassSkip(
		read ~= nil and read.verdict or nil,
		miss ~= nil and miss.target == target,
		DotaTime(),
		miss ~= nil and miss.at or nil
	)
end

-- Every hook is guarded: an error in one must not take his casts, the laning think or the last will with it. One
-- line per bot and hook: [SHy-HUSKAR] t= huskar <hook> error=.
local function Guarded(name, fn, fallback, fallback2)
	return function(bot, ...)
		local ok, first, second = pcall(fn, bot, ...)
		if ok then
			return first, second
		end
		if bot ~= nil then
			local seen = bot._huskarHookErr
			if seen == nil then
				seen = {}
				bot._huskarHookErr = seen
			end
			if not seen[name] then
				seen[name] = true
				Say(string.format("[SHy-HUSKAR] t=%.0f huskar %s error=%s", DotaTime(), name, tostring(first)))
			end
		end
		return fallback, fallback2
	end
end
HuskarFight.HitBack = Guarded("hit-back", HuskarFight.HitBack, false)
HuskarFight.LeaveWalk = Guarded("leave-walk", HuskarFight.LeaveWalk, false)
HuskarFight.LastWill = Guarded("last-will", HuskarFight.LastWill, false)
HuskarFight.InnerFireGate = Guarded("inner-fire-gate", HuskarFight.InnerFireGate, true, false)
HuskarFight.LogInnerFire = Guarded("inner-fire-log", HuskarFight.LogInnerFire)
HuskarFight.CanSpam = Guarded("spam-gate", HuskarFight.CanSpam, false)
HuskarFight.LifeBreakGate = Guarded("life-break-gate", HuskarFight.LifeBreakGate, true)
HuskarFight.StandTarget = Guarded("stand-target", HuskarFight.StandTarget)
HuskarFight.SpearOrdered = Guarded("spear-hold", HuskarFight.SpearOrdered)
HuskarFight.SpearTick = Guarded("spear-tick", HuskarFight.SpearTick)
HuskarFight.SpearHarassSkip = Guarded("spear-harass-skip", HuskarFight.SpearHarassSkip)
HuskarFight.SpearPending = Guarded("spear-pending", HuskarFight.SpearPending, false)

return HuskarFight
