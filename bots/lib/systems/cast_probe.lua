-- Diagnostic lines for a hero spell whose cast the game logs never showed (#47, all-heroes sweep games 372-389:
-- Clockwerk's Jetpack, Tinker's Warp Grenade, Earth Spirit's Enchant Remnant and Mars' Bulwark, no [SHy-CASTS] count
-- in two games each although the hero owned the Shard / Scepter; the cast callback behind [SHy-CASTS] misses some
-- casts, e.g. Visage's Summon Familiars). Two lines per spell:
--   [SHy-<TAG>] t= <hero> <spell>-ready level= cd= mana=   once per bot, the first time the hero's rule sees the
--                                                          spell castable (the handle works and the Shard / Scepter
--                                                          made it usable)
--   [SHy-<TAG>] t= <hero> <spell>-cast <detail>            each order the rule gives, at most every CAST_EVERY
--                                                          seconds per spell
-- No ready line in a game where the hero owned the upgrade: the spell never became castable for the bot. A ready line
-- and no cast line: the rule's conditions never held.
local CastProbe = {}

CastProbe.CAST_EVERY = 3

local function heroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

function CastProbe.Ready(bot, tag, spell, ability)
	bot._castProbeReady = bot._castProbeReady or {}
	if bot._castProbeReady[spell] then
		return
	end
	bot._castProbeReady[spell] = true
	print(
		string.format(
			"[SHy-%s] t=%.0f %s %s-ready level=%d cd=%.0f mana=%.0f",
			tag,
			DotaTime(),
			heroName(bot),
			spell,
			ability ~= nil and ability:GetLevel() or -1,
			ability ~= nil and ability:GetCooldown() or -1,
			ability ~= nil and ability:GetManaCost() or -1
		)
	)
end

function CastProbe.Cast(bot, tag, spell, detail)
	bot._castProbeAt = bot._castProbeAt or {}
	local now = DotaTime()
	if now < (bot._castProbeAt[spell] or -99) then
		return
	end
	bot._castProbeAt[spell] = now + CastProbe.CAST_EVERY
	print(string.format("[SHy-%s] t=%.0f %s %s-cast %s", tag, now, heroName(bot), spell, detail or ""))
end

return CastProbe
