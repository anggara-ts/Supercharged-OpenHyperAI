-- OHA_MUTED (bots/lib/systems/global_overrides.lua): proven log lines are dropped before they are printed.
-- Real lines from games 038/039: the muted ones must not print, the ones still under watch must print.
local T = ...
local Stub = T.stub

local function capture()
	Stub.reset({ hero = "npc_dota_hero_lich" })
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	local printed = {}
	local raw = _G.OHA_RAW_PRINT
	_G.OHA_RAW_PRINT = function(msg)
		printed[#printed + 1] = msg
	end
	return printed, function()
		_G.OHA_RAW_PRINT = raw
	end
end

local MUTED = {
	"[SHy-FARM] t=631 alchemist enemy-half-withdraw why=outnumbered mode=16 at=-870,-657 to=822,918 alive=5/5",
	"[SHy-EVASIVE] t=54 kez enter hp=1.00 foes= casting= tracking= linear=mirana_arrow zones=",
	"[SHy-RETREAT] t=155 night_stalker over-evasive start hp=0.39 enemies=1 allies=1 hit=true mode=19 desire=1.25",
	"[SHy-PUSH] t=847 alchemist behind-stop lane=1 tier=2 alive=4/5 nw=13970/9020 lvl=6.8/7.8",
	"[SHy-FARM] t=1322 tusk base-siege-hold siege=5 at=-4640,-4144 dist=1280 farm=0.05",
	"[SHy-FARM] t=636 alchemist enemy-half-withdraw why=finish mode=17 at=-201,61 to=822,918 alive=5/5",
	"[SHy-ATTACK] t=172 kez follow-skip no-fight ally=tusk allyMode=3 dist=227",
	"[SHy-MONKEY_KING] t=111 spring-skip why=cannot-use-ability(using) active=none mods= hidden=false cd=0.0",
	"[SHy-NS] t=349 feast result started=true goldDelta=39 cdAt=0.1 reissues=0 dist=135 creepAlive=false",
	"[SHy-MEEPO] t=161 clone rune-skip body-in-fight dist=47",
	"[SHy-MEEPO] t=161 clone farm-skip body-in-fight dist=47 enemies=1 allies=1",
	"[SHy-LANE] t=16 alchemist harass-step by=tusk dist=238 step=150 hp=0.80",
	"[SHy-SHREDDER] t=82 retreat whirling-death enemies=1 allies=1 hp=0.48",
	"[SHy-EMBER_SPIRIT] t=496 retreat to remnant 1128 away (farthest toward fountain)",
	"[SHy-TUSK] t=3240 buddies-retreat chaser=keeper_of_the_light ally=shredder enemies=1",
	"[SHy-RETREAT] t=7 meepo healthy-fight-kept hp=1.00 allies=1 visible=1 recent=2 hit=false",
	"[SHy-FARM] t=541 obsidian_destroyer enemy-camp-uncovered lane=3 campToAncient=9903 waveToAncient=12591 at=3978,-5027",
	"[SHy-DEFEND] t=642 rubick chat-skip why=already-held lane=3 allies=3 enemies=2",
	"[SHy-HOLDSTILL] t=1212 dazzle why=rupture act=move reason=ending left=0.2 enemies=2 hp=0.40 cost=0 threat=10 walk=0 walkHp=0.00 mode=retreat grave=-1.0",
}
local KEPT = {
	"[SHy-KITE] t=134 rubick from monkey_king dist=238 step=250 since=0.43 window=0.42-0.94 spa=1.36",
	"[SHy-KITE] t=600 mirana result steps=12 hit-after=5 late-attack=1 window=61s",
	"[SHy-RETREAT] t=913 meepo hard-retreat hold hp=0.17 allies=2 pressure=3 mode=4",
	"[SHy-RETREAT] t=1115 meepo desire=0.70 line=201 hp=1.00 mp=0.97 enemies1200=2 allies1200=3",
	"[SHy-DEFEND] t=1321 kez group-up lane=mid siege=5 at=-4640,-4144 grouped=1 engaged=1 dist=587",
	"[SHy-FLIP] t=1521 rubick changes=26 moved=797 at=840,-3696 hp=1.00 enemies=0",
	"[SHy-ITEM] t=2374 rubick pull-check promote dust result=reverted slot=6 dest=4(mekansm)",
	"[SHy-FORAGE] t=1191 keeper_of_the_light eat item_foragers_health slot0",
	"[SHy-PUCK] t=73 jaunt why=solo-no-tower target=ember_spirit hp=0.58",
	"[SHy-RETREAT] t=1834 abaddon hard-retreat healthy-outnumbered hp=0.85 allies=1 visible=3 hit=true",
	"[SHy-PUSH] t=1834 abaddon wait-outside-tower why=backdoor tower=npc_dota_goodguys_tower2_mid dist=994 range=868",
	"[SHy-LANE] t=300 lion lasthit-skip why=low-hp creep=creep_goodguys_melee by=lina hp=0.35 walk=0",
	"[SHy-MEEPO] t=240 poof-skip why=no-target",
	"[SHy-BUYBACK] t=2326 meepo buyback why=enemies-at-base pos=2 anc=1.00 remaining=62 gold=1695",
	"[SHy-ERROR] t=11.2 meepo Think: attempt to index a nil value",
	-- #674 (maintainer, 2026-12-31): only reason=ending of the move line is muted; the other move reasons print.
	"[SHy-HOLDSTILL] t=1210 dazzle why=rupture act=move reason=danger left=6.0 enemies=2 hp=0.40 cost=150 threat=500 walk=150 walkHp=0.10 mode=retreat grave=-1.0",
	-- #375 (PR #662 item 1): the walk under Shallow Grave is not proven yet, so it prints (only reason=ending is muted).
	"[SHy-HOLDSTILL] t=1210 dazzle why=rupture act=move reason=grave left=6.0 enemies=2 hp=0.30 cost=600 threat=900 walk=600 walkHp=0.80 mode=retreat grave=3.5",
	-- A jump priced in the end-of-debuff move window still prints (headless game 347: the Jaunt line, #674).
	"[SHy-HOLDSTILL] t=2681 puck cast-skip why=jump-cost spell=puck_ethereal_jaunt cost=291 threat=0 hp=700 dist=529 rule=walk alt=100 share=0.55 act=move reason=ending",
	"[SHy-HOLDSTILL] t=1214 dazzle why=rupture act=stand reason=no-escape left=2.0 enemies=2 hp=0.30 cost=600 threat=900 walk=600 walkHp=0.80 mode=retreat grave=0.4",
}

T.test("OHA_MUTED drops the proven lines", function()
	local printed, restore = capture()
	for _, line in ipairs(MUTED) do
		print(line)
	end
	restore()
	T.eq(#printed, 0, "muted lines printed: " .. table.concat(printed, " | "))
end)

T.test("OHA_MUTED keeps the lines still under watch", function()
	local printed, restore = capture()
	for _, line in ipairs(KEPT) do
		print(line)
	end
	restore()
	T.eq(#printed, #KEPT, "kept lines printed")
end)

T.test("a team with a repeated hero: the bot's own lines name its position", function()
	local jug = "npc_dota_hero_juggernaut"
	Stub.reset({ hero = jug, allies = { jug, jug, jug, jug, jug } })
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	local printed = {}
	local raw = _G.OHA_RAW_PRINT
	_G.OHA_RAW_PRINT = function(msg)
		printed[#printed + 1] = msg
	end
	GetBot().assignedRole = 2
	print("[SHy-LH] t=42 juggernaut got creep-hp=40")
	print("[SHy-CS] t=600 juggernaut lh=36 dn=4 lvl=7 nw=3100")
	print("[SHy-LANE] t=50 juggernaut_x skip")
	print("[SHy-HARASS] t=83 lion engage target=juggernaut")
	_G.OHA_RAW_PRINT = raw
	T.eq(printed[1], "[SHy-LH] t=42 juggernaut.p2 got creep-hp=40", "own line tagged")
	T.eq(printed[2], "[SHy-CS] t=600 juggernaut.p2 lh=36 dn=4 lvl=7 nw=3100", "creep score tagged")
	T.eq(printed[3], "[SHy-LANE] t=50 juggernaut_x skip", "another name left alone")
	T.eq(printed[4], "[SHy-HARASS] t=83 lion engage target=juggernaut", "another hero's line left alone")
end)

T.test("no repeated hero: lines stay as they are", function()
	Stub.reset({ hero = "npc_dota_hero_lich" })
	require(GetScriptDirectory() .. "/lib/systems/global_overrides")
	local printed = {}
	local raw = _G.OHA_RAW_PRINT
	_G.OHA_RAW_PRINT = function(msg)
		printed[#printed + 1] = msg
	end
	GetBot().assignedRole = 5
	print("[SHy-LH] t=42 lich got creep-hp=40")
	_G.OHA_RAW_PRINT = raw
	T.eq(printed[1], "[SHy-LH] t=42 lich got creep-hp=40", "unchanged")
end)
