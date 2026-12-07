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
