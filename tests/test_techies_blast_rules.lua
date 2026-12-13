-- bots/lib/systems/techies_blast_rules.lua (#376): Blast Off to save an ally and onto two heroes without a kill.
-- Numbers from the sparring game t=2065-2071: Techies 0.87 HP, Viper rooted at 0.65 and hit by Beastmaster and
-- Earthshaker (2v2), `blast-skip why=no-kill`, Viper died at t=2071.
local T = ...

local function load()
	T.stub.reset({ hero = "npc_dota_hero_techies" })
	return require(GetScriptDirectory() .. "/lib/systems/techies_blast_rules")
end

local function pair(ok, why)
	return tostring(ok) .. " " .. tostring(why)
end

T.test("techies blast: save an ally being hit", function()
	local R = load()
	local function save(over)
		local o = {
			techiesHp = 0.87,
			allyHp = 0.65,
			allyDisabled = true,
			hitters = 2,
			caught = 2,
			allyDist = 300,
			allies = 2,
			enemies = 2,
		}
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return pair(R.Save(o))
	end
	T.eq(save(), "true save", "t=2067: Viper rooted at 0.65, both hitters caught, 2v2")
	T.eq(save({ allyDisabled = false, allyHp = 0.57 }), "true save", "t=2067 later: Viper at 0.57")
	T.eq(save({ allyDisabled = false }), "false ally-ok", "0.65 and free: she can walk")
	T.eq(save({ caught = 1 }), "true save", "one hitter caught is enough")
	T.eq(save({ caught = 0 }), "false no-catch", "the landing stuns nobody")
	T.eq(save({ hitters = 0 }), "false not-hit", "nobody on her")
	T.eq(save({ techiesHp = 0.34 }), "false low-hp", "Techies too low for the 20% cost")
	T.eq(save({ allies = 2, enemies = 5 }), "false outnumbered", "into three more enemies")
	T.eq(save({ allies = 2, enemies = 4 }), "true save", "two more enemies still allowed")
	T.eq(save({ allyDist = 1300 }), "false ally-far", "ally too far from the landing")
end)

T.test("techies blast: onto two heroes without a kill", function()
	local R = load()
	local function go(over)
		local o = { techiesHp = 0.87, enemiesIn = 2, allies = 2, enemies = 2 }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return pair(R.Initiate2(o))
	end
	T.eq(go(), "true initiate-2", "t=2067: Beastmaster and Earthshaker together, Techies and Viper")
	T.eq(go({ enemiesIn = 1 }), "false one-hero", "one hero in the radius")
	T.eq(go({ enemies = 3 }), "false outnumbered", "a third enemy near")
	T.eq(go({ techiesHp = 0.3 }), "false low-hp", "Techies too low")
end)

-- Game 132: t=1750 a blast on Keeper of the Light's farming Illuminate 196 from the Dire tower (Techies alone, died at
-- t=1752); t=1067 a blast into his Illuminate with five Dire heroes near (died at t=1069).
T.test("techies blast: only onto a channel worth the jump", function()
	local R = load()
	local function go(over)
		local o = { teleporting = false, abilityName = "pudge_dismember", allies = 2, enemies = 2, kills = false }
		for k, v in pairs(over or {}) do
			o[k] = v
		end
		return pair(R.Channel(o))
	end
	T.eq(go(), "true channel", "Dismember 2v2, no tower")
	T.eq(
		go({ abilityName = "keeper_of_the_light_illuminate" }),
		"false channel-low-value",
		"t=1750: a farming Illuminate"
	)
	-- false stands for no ability: a nil in the override table would keep the default name.
	T.eq(go({ abilityName = false }), "false channel-low-value", "the API gave no ability")
	T.eq(go({ abilityName = false, teleporting = true }), "true channel", "a TP scroll")
	T.eq(go({ abilityName = "shadow_shaman_shackles" }), "true channel", "Shackles hold our hero")
	T.eq(go({ abilityName = "tinker_rearm" }), "false channel-low-value", "Rearm hurts nobody")
	T.eq(
		go({ teleporting = true, towerDist = 196, towerHp = 1, allies = 1, enemies = 1 }),
		"false channel-tower",
		"t=1750 spot: 196 from a full-HP tower, Techies alone"
	)
	T.eq(go({ towerDist = 196, towerHp = 1, allies = 3, enemies = 2 }), "true channel", "three of ours lift the tower")
	T.eq(go({ teleporting = true, allies = 1, enemies = 5 }), "false channel-outnumbered", "t=1067: 1 v 5")
	T.eq(go({ teleporting = true, allies = 1, enemies = 2, kills = true }), "true channel", "the combo kills him")
	T.eq(
		go({ teleporting = true, towerDist = 196, towerHp = 1, allies = 1, enemies = 1, kills = true }),
		"false channel-tower",
		"a kill does not lift the tower"
	)
end)

T.test("techies blast: no landing under a healthy enemy tower", function()
	local R = load()
	T.eq(R.TowerBlocks({ towerDist = 700, towerHp = 1, allies = 2 }), true, "2v2 under a full-HP tower")
	T.eq(R.TowerBlocks({ towerDist = 1000, towerHp = 1, allies = 2 }), false, "tower out of reach")
	T.eq(R.TowerBlocks({ towerDist = nil, allies = 1 }), false, "no tower")
	T.eq(R.TowerBlocks({ towerDist = 700, towerHp = 0.2, allies = 1 }), false, "tower below 25%")
	T.eq(R.TowerBlocks({ towerDist = 700, towerHp = 1, allies = 3 }), false, "three of ours near")
end)

T.test("techies blast: post-blast mines need a stunned hero near him", function()
	local R = load()
	T.eq(R.PostBlastPlant({ stunnedNear = 0 }), false, "t=1350: only creeps around, heroes 500 away")
	T.eq(R.PostBlastPlant({ stunnedNear = 1 }), true, "one stunned hero near")
end)
