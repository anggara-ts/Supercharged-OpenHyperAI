-- bots/lib/systems/lane_lh_scan_rules.lua: how far the last-hit pick looks for enemy lane creeps (#71, live game 184:
-- Sniper's lh-prep spots topped out at 793 and their ranged creeps behind the melee line were never candidates).
local T = ...

local function rules()
	T.stub.reset({ hero = "npc_dota_hero_sniper" })
	return require(GetScriptDirectory() .. "/lib/systems/lane_lh_scan_rules")
end

T.test("lh scan: a melee hero keeps the old 800", function()
	local R = rules()
	T.eq(R.Radius(150), 800)
	T.eq(R.Radius(nil), 800, "unread range: the old 800")
end)

T.test("lh scan: a ranged hero looks attack range + 450 out", function()
	local R = rules()
	T.eq(R.Radius(550), 1000, "Sniper at level 1 (550)")
	T.eq(R.Radius(600), 1050)
end)

T.test("lh scan: capped at the deny list's 1200", function()
	local R = rules()
	T.eq(R.Radius(710), 1160, "Sniper with Take Aim (710)")
	T.eq(R.Radius(900), 1200)
end)

T.test("lh scan: counts the candidates the old scan missed", function()
	local R = rules()
	T.eq(R.FarCount({ 400, 800, 801, 1150 }), 2)
	T.eq(R.FarCount({}), 0)
	T.eq(R.FarCount(nil), 0)
end)
