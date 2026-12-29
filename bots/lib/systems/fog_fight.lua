-- The bot API side of fog_fight_rules.lua (#330, #325): enemy heroes near a fight that the team knows of but does not
-- see in its hero list, and a probe of the enemy casts the cast callback reports while the caster is out of sight.
--
-- Probe (log only, answers "does the API place a fogged caster?"): for each enemy hero cast reported by the shared cast
-- callback (EnemySpells.AddCastListener; one callback per team's Lua state, never a second one) while that hero is not
-- in our team's sight (its handle nil / null, or CanBeSeen() false), one line per caster every FOGCAST_EVERY seconds:
--   [SHy-FOGCAST] t= <our team> caster= spell= loc=<x,y|-> locVisible=yes|no|- casterPos=<x,y|-> casterRead=ok|null|err
--                 nearOurs=<distance from loc (else casterPos) to our nearest hero|-> lastSeen=<s ago|-> skipped=N
--                 range=<the spell's cast range|-> beh=no-target|target|-
--   beh: the ability handle's GetBehavior() read (FogFightRules.NoTarget; "-" when it does not read). A no-target cast
--   keeps no spot for the count (game 216: 3 of 459 no-target item casts carried a stale loc); loc= still prints the
--   reported one, so the line shows what was dropped.
--   skipped: fogged casts of that caster not printed since its last line. range: the fogged caster's ability is never
--   asked for GetCastRange() - the engine refuses it ("called on an ability that cannot be seen") and returns -1 - so
--   it prints "-". An in-sight caster would be read (through global_overrides.lua's wrapper, which adds our own bot's
--   cast-range items), but such casts return above.
--   A cast spot places its caster only for a short range (FogFightRules.SpotPlaces; game 216 t=1701, Nimbus).
-- The same cast is kept (FogFight.casts) for the fight count (FogFight.Known, the cast-vis / cast-fog sources).
-- A REACH_SPELLS cast (Haunt, Assassinate, Teleportation, Relocate; FogFightRules header) is kept apart instead
-- (FogFight.reach, so a later cast does not replace it), in sight or not, with one line per cast (long cooldowns):
--   [SHy-FOGCAST] t= <our team> reach caster= spell= kind=haunt|reach|arrive loc=<x,y|-> inSight=yes|no
--                 nearOurs=<distance from loc to our nearest hero|->
-- The enemy heroes in sight are sampled every TRACK_EVERY seconds (FogFight.track: HP share, spot, the spot before) for
-- FogFightRules.Leaving (a lastseen hero that was leaving does not count; game 216 t=1361).
-- A Roshan kill (Fu.GetRoshanKillTime, read once a second in FogFight.Tick) is kept with whether one of our heroes
-- was near the pit then (the pit source):
--   [SHy-FOGCAST] t= <our team> rosh-kill pit=<x,y> by=enemy|ours ours=<our nearest hero's distance|->
local FogFightRules = require(GetScriptDirectory() .. "/lib/systems/fog_fight_rules")
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")

local FogFight = {}

FogFight.FOGCAST_EVERY = 3

local installed = false
local ourTeam = nil
FogFight.casts = {} -- hero name -> { at, spell, loc, locVisible, casterPos, castRange }
FogFight.reach = {} -- hero name -> { at, spell, loc }: its last REACH_SPELLS cast
local logState = {} -- hero name -> { at, skipped }
FogFight.roshan = nil -- { at, pit, byEnemy }: the last Roshan kill
FogFight.OURS_AT_PIT = 2000 -- one of our heroes this near the pit when the kill is read: our kill (a choice)
local roshanReadAt = -999
FogFight.TRACK_EVERY = 0.5
FogFight.track = {} -- hero name -> { at, hp, loc, prevLoc }
local trackReadAt = -999

local function Xy(loc)
	if not FogFightRules.Placed(loc) then
		return "-"
	end
	return string.format("%d,%d", math.floor(loc.x), math.floor(loc.y))
end

local function EnemyPid(heroName)
	local ok, players = pcall(GetTeamPlayers, GetOpposingTeam())
	for _, pid in ipairs(ok and players or {}) do
		local okName, name = pcall(GetSelectedHeroName, pid)
		if okName and name == heroName then
			return pid
		end
	end
	return nil
end

local function LastSeen(pid)
	if pid == nil then
		return nil, nil
	end
	local ok, info = pcall(GetHeroLastSeenInfo, pid)
	local last = ok and type(info) == "table" and info[1] or nil
	if last == nil then
		return nil, nil
	end
	return last.time_since_seen, last.location
end

-- The behaviour of a cast's ability handle: a number, else nil.
local function Behavior(ability)
	if ability == nil or type(ability) == "string" then
		return nil
	end
	local ok, behavior = pcall(function()
		return ability:GetBehavior()
	end)
	if ok and type(behavior) == "number" then
		return behavior
	end
	return nil
end

-- The cast range of a spell by name, from the game files (bots/lib/data/game_values.lua, #535), never from the
-- engine: this path runs for an unseen caster, and the engine refuses GetCastRange on its ability (a Developer warning
-- and -1; game 231: all 518 [SHy-FOGCAST] lines read range=- after the engine read was kept to seen casters). The
-- highest level, since the caster's level cannot be read either; a talent or Aether Lens reach is not counted
-- (unverified). nil for an unknown spell or a no-target one (0).
local function CastRange(spellName)
	if type(spellName) ~= "string" then
		return nil
	end
	local range = GameValues.CastRange(spellName)
	if type(range) == "number" and range > 0 then
		return range
	end
	return nil
end

local function NearestOurs(loc)
	if not FogFightRules.Placed(loc) then
		return nil
	end
	local ok, allies = pcall(GetUnitList, UNIT_LIST_ALLIED_HEROES)
	local best = nil
	for _, ally in ipairs(ok and allies or {}) do
		local okRead, dist = pcall(function()
			if ally:IsNull() or not ally:IsAlive() or ally:IsIllusion() then
				return nil
			end
			-- By hand: loc may be a plain { x, y } table (a pit), not a Vector.
			local at = ally:GetLocation()
			local dx, dy = at.x - loc.x, at.y - loc.y
			return math.sqrt(dx * dx + dy * dy)
		end)
		if okRead and dist ~= nil and (best == nil or dist < best) then
			best = dist
		end
	end
	return best
end

-- The shared cast listener: cast = { spell, caster, heroName, team, ability, location } (enemy_spell_tracker.lua).
function FogFight.OnCast(cast)
	if ourTeam == nil or cast == nil or cast.team == nil or cast.team == ourTeam then
		return
	end
	local heroName = cast.heroName
	if type(heroName) ~= "string" or string.find(heroName, "^npc_dota_hero_") == nil then
		return
	end
	local caster = cast.caster
	local casterRead, casterPos, canSee = "null", nil, nil
	if caster ~= nil then
		local ok, isNull = pcall(function()
			return caster:IsNull()
		end)
		if not ok then
			casterRead = "err"
		elseif not isNull then
			local okLoc, loc = pcall(function()
				return caster:GetLocation()
			end)
			casterRead = okLoc and "ok" or "err"
			casterPos = okLoc and loc or nil
			local okSee, see = pcall(function()
				return caster:CanBeSeen()
			end)
			canSee = okSee and see or nil
		end
	end
	local kind = cast.spell ~= nil and FogFightRules.REACH_SPELLS[cast.spell] or nil
	if kind ~= nil then
		local now = DotaTime()
		local loc = FogFightRules.Placed(cast.location) and cast.location or nil
		FogFight.reach[heroName] = { at = now, spell = cast.spell, loc = loc }
		local near = NearestOurs(loc)
		pcall(
			print,
			string.format(
				"[SHy-FOGCAST] t=%.0f %s reach caster=%s spell=%s kind=%s loc=%s inSight=%s nearOurs=%s",
				now,
				ourTeam == TEAM_RADIANT and "radiant" or "dire",
				(string.gsub(heroName, "npc_dota_hero_", "")),
				tostring(cast.spell),
				kind,
				Xy(loc),
				(casterRead == "ok" and canSee == true) and "yes" or "no",
				near ~= nil and string.format("%d", math.floor(near)) or "-"
			)
		)
		return
	end
	if casterRead == "ok" and canSee == true then
		return
	end
	local now = DotaTime()
	local ago = LastSeen(EnemyPid(heroName))
	local reported = FogFightRules.Placed(cast.location) and cast.location or nil
	local noTarget = FogFightRules.NoTarget(Behavior(cast.ability))
	-- A no-target cast gives no spot (it can be stale); an unreadable behaviour keeps the spot and the range gate.
	local loc = noTarget ~= true and reported or nil
	local locVisible = nil
	if loc ~= nil then
		local ok, visible = pcall(IsLocationVisible, loc)
		locVisible = ok and visible == true or false
	end
	-- The range by spell name from the game files (CastRange above): the caster is unseen here, so no engine read.
	local castRange = CastRange(cast.spell)
	FogFight.casts[heroName] = {
		at = now,
		spell = cast.spell,
		loc = loc,
		locVisible = locVisible,
		casterPos = FogFightRules.Placed(casterPos) and casterPos or nil,
		castRange = castRange,
	}
	local state = logState[heroName]
	if state == nil then
		state = { at = -999, skipped = 0 }
		logState[heroName] = state
	end
	if now < state.at + FogFight.FOGCAST_EVERY then
		state.skipped = state.skipped + 1
		return
	end
	local near = NearestOurs(reported or casterPos)
	pcall(
		print,
		string.format(
			"[SHy-FOGCAST] t=%.0f %s caster=%s spell=%s loc=%s locVisible=%s casterPos=%s casterRead=%s nearOurs=%s lastSeen=%s skipped=%d range=%s beh=%s",
			now,
			ourTeam == TEAM_RADIANT and "radiant" or "dire",
			(string.gsub(heroName, "npc_dota_hero_", "")),
			tostring(cast.spell),
			Xy(reported),
			locVisible == nil and "-" or locVisible and "yes" or "no",
			Xy(casterPos),
			casterRead,
			near ~= nil and string.format("%d", math.floor(near)) or "-",
			ago ~= nil and string.format("%.1f", ago) or "-",
			state.skipped,
			castRange ~= nil and string.format("%d", math.floor(castRange)) or "-",
			noTarget == nil and "-" or noTarget and "no-target" or "target"
		)
	)
	state.at = now
	state.skipped = 0
end

-- Installs the listener once per team's Lua state; called from a bot's think (our team read there, not in the
-- callback).
function FogFight.Ensure()
	if installed then
		return
	end
	installed = true
	ourTeam = GetTeam()
	local ok, EnemySpells = pcall(require, GetScriptDirectory() .. "/lib/systems/enemy_spell_tracker")
	if ok and EnemySpells ~= nil and EnemySpells.AddCastListener ~= nil then
		pcall(EnemySpells.AddCastListener, FogFight.OnCast)
	end
end

-- Samples the enemy heroes in sight (FogFight.track, see the header): only a real hero in sight with a max HP read (an
-- unseen hero's HP reads as our wrapper's 666, DuelRules.SkipRead), no illusion. Several units with one hero name
-- (illusions the checks miss: Naga Siren's Mirror Image, live game bebd18b t=1754) give one sample, of the unit
-- FogFightRules.PickTrack picks: the one nearest the hero's last-seen spot. While the hero itself is out of sight
-- (FogFightRules.SampleSeen: its GetHeroLastSeenInfo older than SAMPLE_SEEN_SECONDS, or for a lone visible unit near its
-- last-seen spot older than VISIBLE_SECONDS) the units in sight with its name are images, or the hero invisible: no
-- sample (an image left at the fight would keep a fled hero's sample fresh and its HP the image's; whether that is what
-- kept Naga counted at t=1768 is unverified). [SHy-FOGCAST] t= <our team> track-pick hero= why=pick|lag|unseen
-- units= hp= dist= other= ago= reason= invis= invisBy=: on several units, an unseen hero or a sample through the lag
-- rule (why=lag), at most every 10 s per hero. dist= is from the nearest unit to the last-seen spot; invis= 1|0|- (no
-- read), invisBy= what read it (FogFight.InvisibleRead).
FogFight.TRACK_PICK_LOG_EVERY = 10
-- An enemy unit's invisible read (FogFightRules.SampleSeen): IsInvisible(), or a modifier that makes the hero invisible
-- (the reveal code's list, Fu.IsUnitWillGoInvisible, plus Ghost Walk and Smoke). true / false; nil when IsInvisible
-- errors and no modifier reads. Whether IsInvisible() answers on an enemy handle is unverified (invis= on the
-- track-pick lines). The second value names what read it (`invisBy=` on the track-pick lines, #330 item 113): "api"
-- (IsInvisible), else the first modifier of INVIS_BY the unit has (the "modifier_" prefix cut), "list" (the reveal
-- code's list said so and none of INVIS_BY matched), "-" (not invisible or no read).
-- Games 279-283: 112 track-pick why=unseen reason=invisible lines, 62 of them at ago under 0.5, all on Wisp, Sniper,
-- Techies, Magnus and Invoker; each hero's first one came after a Shadow Amulet bought by himself (Wisp: Glimmer Cape,
-- Sniper: Shadow Blade) or by the Wisp (Shadow Amulet and Glimmer Cape can be cast on an ally; that the Wisp did is
-- unverified). The reveal code's list also holds the bare item names (modifier_item_glimmer_cape, _shadow_amulet,
-- _invisibility_edge, _silver_edge), and only the _fade / _windwalk names have a tooltip
-- (resource/localization/abilities_english.txt of the 2026-12-11 game files): whether a bare name is the held item's
-- own modifier (a false read on a hero in sight) or the invisibility itself is unverified. The same games argue
-- against a carried item: Io and Sniper still read invis=0 after the item reached them (game 283: Io at t=1548 and
-- t=3109, Sniper at t=3109), so those lines are likely casts. invisBy= tells which one read true; the active buffs come
-- first in INVIS_BY.
FogFight.INVIS_BY = {
	"modifier_invoker_ghost_walk_self",
	"modifier_smoke_of_deceit",
	"modifier_item_glimmer_cape_fade",
	"modifier_item_shadow_amulet_fade",
	"modifier_item_invisibility_edge_windwalk",
	"modifier_item_silver_edge_windwalk",
	"modifier_item_trickster_cloak_invis",
	"modifier_item_glimmer_cape",
	"modifier_item_shadow_amulet",
	"modifier_item_invisibility_edge",
	"modifier_item_silver_edge",
	"modifier_weaver_shukuchi",
	"modifier_bounty_hunter_wind_walk",
	"modifier_clinkz_wind_walk",
	"modifier_windrunner_windrun_invis",
	"modifier_oracle_false_promise_invis",
	"modifier_mirana_moonlight_shadow",
	"modifier_sandking_sand_storm",
	"modifier_windrunner_windrun",
	"modifier_oracle_false_promise",
}
function FogFight.InvisibleRead(unit, Fu)
	if unit == nil then
		return nil, "-"
	end
	local invisible = nil
	local okInvis, invis = pcall(function()
		return unit:IsInvisible()
	end)
	if okInvis then
		invisible = invis == true
	end
	if invisible == true then
		return true, "api"
	end
	local okMod, mod = pcall(function()
		return unit:HasModifier("modifier_invoker_ghost_walk_self")
			or unit:HasModifier("modifier_smoke_of_deceit")
			or (Fu ~= nil and Fu.IsUnitWillGoInvisible ~= nil and Fu.IsUnitWillGoInvisible(unit))
	end)
	if not (okMod and mod) then
		return invisible, "-"
	end
	for _, name in ipairs(FogFight.INVIS_BY) do
		local okHas, has = pcall(function()
			return unit:HasModifier(name)
		end)
		if okHas and has then
			return true, (string.gsub(name, "^modifier_", ""))
		end
	end
	return true, "list"
end
local trackPickLogAt = {}
function FogFight.Sample(now)
	local ok, enemies = pcall(GetUnitList, UNIT_LIST_ENEMY_HEROES)
	local okFu, Fu = pcall(require, GetScriptDirectory() .. "/lib/func_utils")
	local byName, order = {}, {}
	for _, enemy in ipairs(ok and enemies or {}) do
		pcall(function()
			if enemy == nil or enemy:IsNull() or not enemy:IsAlive() or enemy:IsIllusion() or not enemy:CanBeSeen() then
				return
			end
			if okFu and Fu ~= nil and Fu.IsSuspiciousIllusion ~= nil then
				local okIllusion, illusion = pcall(Fu.IsSuspiciousIllusion, enemy)
				if okIllusion and illusion then
					return
				end
			end
			local maxHealth = enemy:GetMaxHealth()
			if type(maxHealth) ~= "number" or maxHealth <= 1 then
				return
			end
			local name = enemy:GetUnitName()
			local at = enemy:GetLocation()
			local cands = byName[name]
			if cands == nil then
				cands = {}
				byName[name] = cands
				order[#order + 1] = name
			end
			cands[#cands + 1] = { hp = enemy:GetHealth() / maxHealth, loc = { x = at.x, y = at.y }, unit = enemy }
		end)
	end
	-- The hero's own last sighting, by name (one GetTeamPlayers loop): ago and spot.
	local lastInfo = {}
	if #order > 0 then
		local okPlayers, players = pcall(GetTeamPlayers, GetOpposingTeam())
		for _, pid in ipairs(okPlayers and players or {}) do
			local okName, heroName = pcall(GetSelectedHeroName, pid)
			if okName and heroName ~= nil and byName[heroName] ~= nil then
				local ago, loc = LastSeen(pid)
				lastInfo[heroName] = { ago = ago, loc = loc }
			end
		end
	end
	for _, name in ipairs(order) do
		local cands = byName[name]
		local info = lastInfo[name] or {}
		local lastLoc = info.loc
		-- The hero itself is out of sight (FogFightRules.SampleSeen): the units in sight with its name are images, or
		-- the hero is invisible, so no sample.
		local near = #cands > 1 and FogFightRules.PickTrack(cands, lastLoc) or 1
		local nearDist = nil
		if lastLoc ~= nil then
			local dx, dy = cands[near].loc.x - lastLoc.x, cands[near].loc.y - lastLoc.y
			nearDist = math.sqrt(dx * dx + dy * dy)
		end
		-- The invisible read only where SampleSeen asks it: a lone unit past the fresh bound.
		local invisRead, invisBy = nil, "-"
		if #cands == 1 and info.ago ~= nil and info.ago > FogFightRules.SAMPLE_SEEN_SECONDS then
			invisRead, invisBy = FogFight.InvisibleRead(cands[1].unit, okFu and Fu or nil)
		end
		local seen, reason = FogFightRules.SampleSeen(info.ago, #cands, invisRead, nearDist)
		local unseen = not seen
		local pick = seen and near or nil
		if (unseen or #cands > 1 or reason == "lag") and now >= (trackPickLogAt[name] or -999) then
			trackPickLogAt[name] = now + FogFight.TRACK_PICK_LOG_EVERY
			local others = {}
			for i, c in ipairs(cands) do
				if i ~= pick then
					others[#others + 1] = string.format("%.2f", c.hp)
				end
			end
			local dist = nearDist ~= nil and string.format("%d", math.floor(nearDist)) or "-"
			pcall(
				print,
				string.format(
					"[SHy-FOGCAST] t=%.0f %s track-pick hero=%s why=%s units=%d hp=%s dist=%s other=%s ago=%s reason=%s invis=%s invisBy=%s",
					now,
					GetTeam() == TEAM_RADIANT and "radiant" or "dire",
					(string.gsub(name, "npc_dota_hero_", "")),
					unseen and "unseen" or reason == "lag" and "lag" or "pick",
					#cands,
					pick ~= nil and string.format("%.2f", cands[pick].hp) or "-",
					dist,
					#others > 0 and table.concat(others, ",") or "-",
					info.ago ~= nil and string.format("%.1f", info.ago) or "-",
					reason,
					invisRead == nil and "-" or invisRead and "1" or "0",
					invisBy or "-"
				)
			)
		end
		if pick ~= nil then
			local c = cands[pick]
			local old = FogFight.track[name]
			local prevLoc = nil
			if old ~= nil and now - old.at <= FogFightRules.TRACK_GAP_MAX then
				prevLoc = old.loc
			end
			FogFight.track[name] = { at = now, hp = c.hp, loc = c.loc, prevLoc = prevLoc }
		end
	end
end

-- The hard retreat's pressure by HP (FogFightRules.OthersWeight): enemy heroes last seen within radius of from in the
-- last maxAgo seconds, other than excludeName. Returns the weight sum, the count and the per-hero string.
function FogFight.OthersNear(from, radius, maxAgo, excludeName)
	local exclude = excludeName ~= nil and { [excludeName] = true } or nil
	return FogFightRules.OthersWeight(DotaTime(), FogFight.Enemies(), from, radius, maxAgo, exclude)
end

-- Ensure, the samples of the enemy heroes in sight every TRACK_EVERY, then once a second per team's Lua state: a new
-- Roshan kill and who was at the pit.
function FogFight.Tick()
	FogFight.Ensure()
	local now = DotaTime()
	if now >= trackReadAt + FogFight.TRACK_EVERY then
		trackReadAt = now
		FogFight.Sample(now)
	end
	if now < roshanReadAt + 1 then
		return
	end
	roshanReadAt = now
	local ok, Fu = pcall(require, GetScriptDirectory() .. "/lib/func_utils")
	if not ok or Fu == nil or Fu.GetRoshanKillTime == nil then
		return
	end
	local okKill, killAt = pcall(Fu.GetRoshanKillTime)
	if not okKill or type(killAt) ~= "number" or killAt <= 0 then
		return
	end
	if FogFight.roshan ~= nil and FogFight.roshan.at == killAt then
		return
	end
	local pit = FogFightRules.CurrentPit(killAt)
	local near = NearestOurs(pit)
	FogFight.roshan = { at = killAt, pit = pit, byEnemy = near == nil or near > FogFight.OURS_AT_PIT }
	pcall(
		print,
		string.format(
			"[SHy-FOGCAST] t=%.0f %s rosh-kill pit=%s by=%s ours=%s",
			now,
			ourTeam == TEAM_RADIANT and "radiant" or "dire",
			Xy(pit),
			FogFight.roshan.byEnemy and "enemy" or "ours",
			near ~= nil and string.format("%d", math.floor(near)) or "-"
		)
	)
end

-- The enemy records FogFightRules.Count takes, read from the API.
function FogFight.Enemies()
	local enemies = {}
	local ok, players = pcall(GetTeamPlayers, GetOpposingTeam())
	for _, pid in ipairs(ok and players or {}) do
		local okName, name = pcall(GetSelectedHeroName, pid)
		local okAlive, alive = pcall(IsHeroAlive, pid)
		if okName and name ~= nil then
			local ago, loc = LastSeen(pid)
			enemies[#enemies + 1] = {
				name = name,
				alive = okAlive and alive == true,
				visible = ago ~= nil and ago <= FogFightRules.VISIBLE_SECONDS,
				loc = loc,
				ago = ago,
				cast = FogFight.casts[name],
				reach = FogFight.reach[name],
				track = FogFight.track[name],
			}
		end
	end
	return enemies
end

-- Enemies near `spot` that are not in `exclude` (a set of hero names): FogFightRules.Count's answer. from: our hero's
-- spot (FogFightRules.Leaving).
function FogFight.Known(spot, exclude, from)
	local now = DotaTime()
	return FogFightRules.Count(
		spot,
		now,
		FogFight.Enemies(),
		exclude,
		{ FogFightRules.CurrentPit(now) },
		FogFight.roshan,
		from
	)
end

return FogFight
