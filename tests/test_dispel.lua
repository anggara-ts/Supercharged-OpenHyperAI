-- bots/lib/systems/dispel.lua: the self-dispel check runs at the end of every item think of every bot (#52).
-- Without a ready dispel item it must answer -1 without reading the bot's modifiers; with one it must still
-- answer as before.
-- #562: a dispel item is not used on a neutral creep's stun: it needs an enemy hero near, a hero's hit or a
-- hero-only debuff (bots/lib/systems/dispel_rules.lua). The ally Lotus Orb reads the same hero cause; the Manta dodge
-- skips a neutral creep's or our own team's projectile.
local T = ...

local function dispel()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/dispel")
end

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/dispel_rules")
end

-- A bot with only what the check reads. items: { [slot] = { name =, ready = } }, modifiers: { [name] = true }.
-- opts: enemies / allies (lists GetNearbyHeroes answers), heroHit (WasRecentlyDamagedByAnyHero), hitBy (#621: whose
-- player ID WasRecentlyDamagedByPlayer reads true for: "enemy" (the default with heroHit), "self", "ally" or "none"),
-- name, projectiles (GetIncomingTrackingProjectiles).
local function fakeBot(items, modifiers, opts)
	opts = opts or {}
	local reads = { modifiers = 0 }
	local bot = { reads = reads, _loc = Vector(0, 0, 0) }
	function bot:HasModifier(name)
		reads.modifiers = reads.modifiers + 1
		return modifiers[name] == true
	end
	function bot:FindItemSlot(name)
		for slot, item in pairs(items) do
			if item.name == name then
				return slot
			end
		end
		return -1
	end
	function bot:GetItemInSlot(slot)
		local item = items[slot]
		if item == nil then
			return nil
		end
		return {
			IsFullyCastable = function()
				return item.ready
			end,
		}
	end
	function bot:IsBot()
		return true
	end
	function bot:IsAlive()
		return true
	end
	function bot:GetTeam()
		return TEAM_RADIANT
	end
	function bot:GetUnitName()
		return opts.name or "npc_dota_hero_primal_beast"
	end
	function bot:GetHealth()
		return 800
	end
	function bot:GetMaxHealth()
		return 1000
	end
	function bot:GetNearbyHeroes(_, enemy)
		if enemy then
			return opts.enemies or {}
		end
		return opts.allies or {}
	end
	function bot:WasRecentlyDamagedByAnyHero()
		return opts.heroHit == true
	end
	-- #621: the stub's bot team is Radiant (ids 10-14), so the enemy is Dire (15-19); this bot is player 10.
	local hitBy = opts.hitBy or (opts.heroHit and "enemy" or "none")
	local hitPlayer = ({
		enemy = T.stub.PLAYER_IDS[TEAM_DIRE][2],
		self = T.stub.PLAYER_IDS[TEAM_RADIANT][1],
		ally = T.stub.PLAYER_IDS[TEAM_RADIANT][3],
	})[hitBy]
	reads.players = 0
	function bot:WasRecentlyDamagedByPlayer(playerId)
		reads.players = reads.players + 1
		return opts.heroHit == true and playerId == hitPlayer
	end
	function bot:GetIncomingTrackingProjectiles()
		return opts.projectiles or {}
	end
	function bot:GetModifierByName()
		return 0
	end
	function bot:GetModifierRemainingDuration()
		return 3
	end
	function bot:GetAbilityInSlot()
		return nil
	end
	function bot:GetPlayerID()
		return T.stub.PLAYER_IDS[TEAM_RADIANT][1]
	end
	return bot
end

-- A unit standing for an enemy hero in a GetNearbyHeroes answer (the checks only count them).
local ENEMY = {}

local function printed(pattern)
	for _, line in ipairs(T.stub.printed) do
		if string.find(line, pattern, 1, true) then
			return line
		end
	end
	return nil
end

T.test("self-dispel: no dispel item means -1 without reading a modifier", function()
	local Dispel = dispel()
	local bot = fakeBot({ [0] = { name = "item_blink", ready = true } }, { modifier_stunned = true })
	T.eq(Dispel.HasReadySelfDispelItem(bot), false, "no dispel item")
	T.eq(Dispel.ShouldUseSelfDispelItem(bot), -1, "answer")
	T.eq(bot.reads.modifiers, 0, "modifier reads")
end)

T.test("self-dispel: an item on cooldown means -1 without reading a modifier", function()
	local Dispel = dispel()
	local bot = fakeBot({ [2] = { name = "item_black_king_bar", ready = false } }, { modifier_stunned = true })
	T.eq(Dispel.ShouldUseSelfDispelItem(bot), -1, "answer")
	T.eq(bot.reads.modifiers, 0, "modifier reads")
end)

T.test("self-dispel: a ready item is still used on a real debuff, and kept without one", function()
	local Dispel = dispel()
	-- Stunned (severity 9, strong dispel only) with an enemy hero near: Black King Bar's slot.
	local stunned = fakeBot(
		{ [2] = { name = "item_black_king_bar", ready = true } },
		{ modifier_stunned = true },
		{ enemies = { ENEMY } }
	)
	T.eq(Dispel.HasReadySelfDispelItem(stunned), true, "ready item")
	T.eq(Dispel.ShouldUseSelfDispelItem(stunned), 2, "BKB slot while stunned")
	local clean = fakeBot({ [2] = { name = "item_black_king_bar", ready = true } }, {}, { enemies = { ENEMY } })
	T.eq(Dispel.ShouldUseSelfDispelItem(clean), -1, "nothing to dispel")
	T.ok(clean.reads.modifiers > 0, "the debuffs were read")
end)

T.test("AnalyzeDebuffs gives the same answer on every call (the debuff list is built once)", function()
	local Dispel = dispel()
	local bot = fakeBot({}, { modifier_stunned = true, modifier_bashed = true })
	local first = Dispel.AnalyzeDebuffs(bot)
	local second = Dispel.AnalyzeDebuffs(bot)
	T.eq(first.score, 18, "two severity-9 debuffs")
	T.eq(second.score, first.score, "second call")
	T.eq(first.worstSeverity, 9, "worst")
	T.eq(first.hasDisable, true, "disable")
	T.eq(first.canStrongDispel, true, "strong dispel")
	-- #562: both are the shared stun/bash modifiers a neutral creep applies too
	T.eq(first.heroDebuff, false, "no hero-only debuff")
	T.ok(first.worstName == "modifier_stunned" or first.worstName == "modifier_bashed", "worst name")
end)

T.test("AnalyzeDebuffs (#562): a hero's spell debuff reads as hero-only", function()
	local Dispel = dispel()
	local hexed = Dispel.AnalyzeDebuffs(fakeBot({}, { modifier_lion_voodoo = true }))
	T.eq(hexed.heroDebuff, true, "hex")
	T.eq(hexed.worstName, "modifier_lion_voodoo", "worst name")
	local clean = Dispel.AnalyzeDebuffs(fakeBot({}, {}))
	T.eq(clean.heroDebuff, false, "nothing")
	T.eq(clean.worstName, nil, "no worst")
end)

T.test("DispelRules.HeroCause (#562): an item needs a hero near, a hero's hit or a hero-only debuff", function()
	local Rules = rules()
	local cause, why = Rules.HeroCause({ enemies = 0, heroHit = false, heroDebuff = false })
	T.eq(cause, nil, "creep stun, nobody near")
	T.eq(why, "no-hero", "reason")
	T.eq(Rules.HeroCause({ enemies = 1 }), "near", "enemy hero near")
	T.eq(Rules.HeroCause({ enemies = 0, heroHit = true }), "hit", "a hero hit the bot (fog)")
	T.eq(Rules.HeroCause({ enemies = 0, heroDebuff = true }), "debuff", "hero-only debuff")
	T.eq(Rules.HeroCause({ enemies = 2, heroHit = true, heroDebuff = true }), "near", "near first")
end)

T.test("DispelRules.HitSource (#621): only an enemy player's damage is a hero hit", function()
	local Rules = rules()
	T.eq(Rules.HitSource({}), "n", "no hero hit")
	T.eq(Rules.HitSource({ anyHero = false, enemy = true }), "n", "player reads only count after the any-hero read")
	T.eq(Rules.HitSource({ anyHero = true, enemy = true }), "enemy", "an enemy (in fog too)")
	T.eq(Rules.HitSource({ anyHero = true, enemy = true, self = true }), "enemy", "enemy first")
	T.eq(Rules.HitSource({ anyHero = true, self = true }), "self", "own damage (Bloodrage)")
	T.eq(Rules.HitSource({ anyHero = true, ally = true }), "ally", "an ally's damage")
	T.eq(Rules.HitSource({ anyHero = true }), "unknown", "no player matched")
	-- Roshan's bash, no enemy hero near, the bot's own Bloodrage the only hero damage: no hero cause.
	for _, src in ipairs({ "self", "ally", "unknown", "n" }) do
		local cause, why = Rules.HeroCause({ enemies = 0, heroHit = src == "enemy", heroDebuff = false })
		T.eq(cause, nil, "no item at Roshan: " .. src)
		T.eq(why, "no-hero", "reason: " .. src)
	end
end)

T.test("DispelRules.DodgeCaster (#562): Manta skips a neutral creep's or our own projectile only", function()
	local Rules = rules()
	-- DodgeCaster(known, isOwnTeam, isNeutral)
	T.eq(Rules.DodgeCaster(false), "fog", "caster does not read")
	T.eq(Rules.DodgeCaster(true, false, false), "enemy", "enemy team (hero, summon or dominated creep)")
	local src, why = Rules.DodgeCaster(true, false, true)
	T.eq(src, nil, "neutral creep")
	T.eq(why, "neutral", "creep reason")
	src, why = Rules.DodgeCaster(true, true, false)
	T.eq(src, nil, "our own team")
	T.eq(why, "ally", "ally reason")
end)

T.test("self-dispel (#562): a creep's stun with no hero near or hitting keeps the item", function()
	local Dispel = dispel()
	-- Primal Beast at the Ogre camp (game of 2026-12-24, t=4231): stunned, no enemy hero, no hero hit.
	local bot = fakeBot({ [2] = { name = "item_black_king_bar", ready = true } }, { modifier_stunned = true })
	T.eq(Dispel.ShouldUseSelfDispelItem(bot), -1, "BKB kept")
	local line = printed("self-skip why=no-hero")
	T.ok(line ~= nil, "skip line")
	T.ok(string.find(line, "primal_beast self-skip", 1, true) ~= nil, "short hero name")
	T.ok(string.find(line, "item=item_black_king_bar worst=modifier_stunned", 1, true) ~= nil, "skip fields")
	-- Throttled: the next think's skip prints nothing new.
	local before = #T.stub.printed
	T.eq(Dispel.ShouldUseSelfDispelItem(bot), -1, "still kept")
	T.eq(#T.stub.printed, before, "no second skip line")
end)

T.test("self-dispel (#562): a hero near, a hero's hit or a hero-only debuff still uses the item", function()
	local Dispel = dispel()
	local near = fakeBot(
		{ [2] = { name = "item_black_king_bar", ready = true } },
		{ modifier_stunned = true },
		{ enemies = { ENEMY } }
	)
	T.eq(Dispel.ShouldUseSelfDispelItem(near), 2, "enemy hero near")
	local line = printed("self-item item=item_black_king_bar")
	T.ok(line ~= nil, "cast line")
	T.ok(string.find(line, "why=modifier_stunned enemies=1 heroHit=n cause=near", 1, true) ~= nil, "cast fields")
	T.eq(near.reads.players, 0, "no player reads without an any-hero hit")
	local hit = fakeBot(
		{ [2] = { name = "item_black_king_bar", ready = true } },
		{ modifier_stunned = true },
		{ heroHit = true }
	)
	T.eq(Dispel.ShouldUseSelfDispelItem(hit), 2, "a hero hit the bot from fog")
	T.ok(printed("enemies=0 heroHit=enemy cause=hit") ~= nil, "hit line")
	local hexed = fakeBot(
		{ [2] = { name = "item_black_king_bar", ready = true } },
		{ modifier_sheepstick_debuff = true }
	)
	T.eq(Dispel.ShouldUseSelfDispelItem(hexed), 2, "hexed by a hero's item, nobody seen")
	T.ok(printed("cause=debuff") ~= nil, "debuff line")
end)

T.test("ally Lotus (#562): not on an ally's creep stun, still on a hero's", function()
	local Dispel = dispel()
	local ally = fakeBot({}, { modifier_stunned = true }, { name = "npc_dota_hero_techies" })
	local bot = fakeBot({ [1] = { name = "item_lotus_orb", ready = true } }, {}, { allies = { ally } })
	local slot, target = Dispel.ShouldUseAllyDispelItem(bot)
	T.eq(slot, -1, "Lotus kept")
	T.eq(target, nil, "no ally")
	T.ok(printed("ally-skip why=no-hero item=item_lotus_orb ally=techies") ~= nil, "skip line")
	local hitAlly = fakeBot({}, { modifier_stunned = true }, { name = "npc_dota_hero_techies", heroHit = true })
	local bot2 = fakeBot({ [1] = { name = "item_lotus_orb", ready = true } }, {}, { allies = { hitAlly } })
	slot, target = Dispel.ShouldUseAllyDispelItem(bot2)
	T.eq(slot, 1, "Lotus slot")
	T.eq(target, hitAlly, "the stunned ally")
	T.ok(printed("ally-item item=item_lotus_orb ally=techies why=modifier_stunned cause=hit") ~= nil, "cast line")
end)

T.test("self-dispel (#621): Roshan's bash with only the bot's own or an ally's damage keeps the item", function()
	local Dispel = dispel()
	local bkb = { [2] = { name = "item_black_king_bar", ready = true } }
	-- Bloodseeker at Roshan (live game 6ef1f7d, t=2646): bashed, no enemy hero, his own Bloodrage read as a hero hit.
	local own = fakeBot(
		bkb,
		{ modifier_bashed = true },
		{ name = "npc_dota_hero_bloodseeker", heroHit = true, hitBy = "self" }
	)
	T.eq(Dispel.ShouldUseSelfDispelItem(own), -1, "BKB kept on own damage")
	T.ok(
		printed(
			"bloodseeker self-skip why=no-hero item=item_black_king_bar worst=modifier_bashed enemies=0 heroHit=self"
		) ~= nil,
		"self skip line"
	)
	local ally = fakeBot(
		bkb,
		{ modifier_bashed = true },
		{ name = "npc_dota_hero_sven", heroHit = true, hitBy = "ally" }
	)
	T.eq(Dispel.ShouldUseSelfDispelItem(ally), -1, "BKB kept on an ally's damage")
	T.ok(
		printed("sven self-skip why=no-hero item=item_black_king_bar worst=modifier_bashed enemies=0 heroHit=ally")
			~= nil,
		"ally skip line"
	)
	local unmatched = fakeBot(
		bkb,
		{ modifier_bashed = true },
		{ name = "npc_dota_hero_ursa", heroHit = true, hitBy = "none" }
	)
	T.eq(Dispel.ShouldUseSelfDispelItem(unmatched), -1, "BKB kept when no player matched")
	T.ok(
		printed("ursa self-skip why=no-hero item=item_black_king_bar worst=modifier_bashed enemies=0 heroHit=unknown")
			~= nil,
		"unknown skip line"
	)
	-- An enemy hero hitting from fog at Roshan still gets the item.
	local fogged = fakeBot(
		bkb,
		{ modifier_bashed = true },
		{ name = "npc_dota_hero_slark", heroHit = true, hitBy = "enemy" }
	)
	T.eq(Dispel.ShouldUseSelfDispelItem(fogged), 2, "BKB on an enemy's hit from fog")
	T.ok(
		printed("slark self-item item=item_black_king_bar why=modifier_bashed enemies=0 heroHit=enemy cause=hit") ~= nil,
		"enemy cast line"
	)
end)

-- A tracking spell projectile 100 away at speed 1000 (0.1 s to impact, inside the Manta window).
local function projectile(caster)
	return {
		is_attack = false,
		is_dodgeable = true,
		location = Vector(100, 0, 0),
		speed = 1000,
		caster = caster,
		ability = {
			GetName = function()
				return "mud_golem_hurl_boulder"
			end,
		},
	}
end

local function caster(name, isHero, team)
	return {
		IsNull = function()
			return false
		end,
		IsHero = function()
			return isHero
		end,
		GetTeam = function()
			return team
		end,
		GetUnitName = function()
			return name
		end,
	}
end

-- Manta (#562): not a neutral creep's or our own team's projectile; an enemy-team one (hero or summon) or a fogged one
-- still gets it.
T.test("Manta dodge (#562): not a neutral creep's or our own projectile", function()
	local Dispel = dispel()
	local manta = { [0] = { name = "item_manta", ready = true } }
	local creep = caster("npc_dota_neutral_mud_golem_split", false, TEAM_NEUTRAL or 4)
	T.eq(Dispel.ShouldMantaDodge(fakeBot(manta, {}, { projectiles = { projectile(creep) } })), -1, "creep")
	T.ok(printed("manta-skip why=neutral spell=mud_golem_hurl_boulder") ~= nil, "creep skip line")
	local friend = caster("npc_dota_hero_abaddon", true, TEAM_RADIANT)
	T.eq(Dispel.ShouldMantaDodge(fakeBot(manta, {}, { projectiles = { projectile(friend) } })), -1, "ally")
	local enemy = caster("npc_dota_hero_lion", true, TEAM_DIRE)
	T.eq(Dispel.ShouldMantaDodge(fakeBot(manta, {}, { projectiles = { projectile(enemy) } })), 0, "enemy hero")
	T.ok(printed("manta-dodge spell=mud_golem_hurl_boulder caster=lion src=enemy") ~= nil, "dodge line")
	local brewling = caster("npc_dota_brewmaster_earth_1", false, TEAM_DIRE)
	T.eq(Dispel.ShouldMantaDodge(fakeBot(manta, {}, { projectiles = { projectile(brewling) } })), 0, "enemy summon")
	T.eq(Dispel.ShouldMantaDodge(fakeBot(manta, {}, { projectiles = { projectile(nil) } })), 0, "caster in fog")
end)

-- #621 (headless game 294): a passive proc's projectile (Rattlecage) is no reason for Manta; a real spell still is.
T.test("Manta dodge (#621): not on a passive proc's projectile (Rattlecage)", function()
	local Dispel = dispel()
	local manta = { [0] = { name = "item_manta", ready = true } }
	local enemy = caster("npc_dota_hero_invoker", true, TEAM_DIRE)
	local cage = projectile(enemy)
	cage.ability = {
		GetName = function()
			return "item_rattlecage"
		end,
	}
	T.stub.printed = {}
	T.eq(Dispel.ShouldMantaDodge(fakeBot(manta, {}, { projectiles = { cage } })), -1, "Rattlecage: Manta kept")
	T.ok(printed("dodge-skip why=passive-proc spell=item_rattlecage") ~= nil, "skip line")
	T.ok(printed("manta-dodge") == nil, "no manta-dodge line")
	T.eq(
		Dispel.ShouldMantaDodge(fakeBot(manta, {}, { projectiles = { cage, projectile(enemy) } })),
		0,
		"spell behind it"
	)
end)
