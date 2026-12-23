-- #348: the engine refuses a cooldown read on an ability or item that is not a teammate's ("'CDOTABaseAbility_BotScript::
-- GetCooldownTimeRemaining' called on an ability that is not a teammate!", live game 236 when enemies came into sight)
-- and the read gives 0 anyway (docs/BOT_API_RUNTIME.md). Source checks: no cooldown read on an enemy hero's handle.
local T = ...

T.test("enemy cooldowns: Alchemist reads no cooldown on an enemy's spells or items", function()
	local src = T.read("bots/heroes/hero_alchemist.lua")
	T.ok(src:find("ability:GetLevel(), ability:GetCooldownTimeRemaining()", 1, true) == nil, "spells")
	T.ok(src:find("check(item:GetName(), 1, item:GetCooldownTimeRemaining()", 1, true) == nil, "items")
	T.ok(
		src:find('EnemySpells.State(enemyHero:GetUnitName(), item:GetName(), DotaTime()) ~= "cooldown"', 1, true) ~= nil,
		"Blink"
	)
end)

T.test("enemy cooldowns: no enemyHero:<item or spell>:GetCooldownTimeRemaining in the bot scripts", function()
	for _, path in ipairs(T.files("^bots/.*%.lua$")) do
		local src = T.read(path)
		T.ok(src:find("enemyHero:GetItemInSlot%([^)]*%):GetCooldownTimeRemaining") == nil, path)
		T.ok(src:find("enemyHero:GetAbilityByName%([^)]*%):GetCooldownTimeRemaining") == nil, path)
	end
end)
