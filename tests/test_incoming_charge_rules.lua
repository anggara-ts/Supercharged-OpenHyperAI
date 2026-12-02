-- bots/lib/systems/incoming_charge_rules.lua and Fu.IncomingCharge (#343): every hero reads an enemy Spirit Breaker's
-- charge at it from his own charge modifier, his heading and the closing distance (the charge's target modifiers do
-- not read on the charged hero, docs/BOT_API_RUNTIME.md), and answers it: no TP the charge lands in, and BKB / Eul's
-- at the landing.
local T = ...
local Stub = T.stub

local function rules()
	Stub.reset({ hero = "npc_dota_hero_lich" })
	return require(GetScriptDirectory() .. "/lib/systems/incoming_charge_rules")
end

T.test("incoming charge rules: heading, closing and the 2500 cap", function()
	local R = rules()
	local function headed(vx, vy, dx, dy, samples, speed)
		return R.HeadedAt({ vx = vx, vy = vy, dx = dx, dy = dy, samples = samples or {}, speed = speed })
	end
	T.eq(headed(600, 0, 829, 0), "heading", "straight at her")
	T.eq(headed(600, 200, 829, 0), "heading", "18 degrees off")
	T.eq(headed(600, 300, 829, 0), nil, "27 degrees off, no samples")
	T.eq(headed(0, 0, 829, 0), nil, "no velocity: no heading")
	T.eq(headed(50, 0, 829, 0), nil, "under 100 speed: no heading")
	local closing = { { t = 10, d = 1500 }, { t = 10.2, d = 1380 }, { t = 10.4, d = 1260 } }
	T.eq(headed(0, 0, 1260, 0, closing, 650), "closing", "600/s against 650: at her")
	T.eq(headed(0, 0, 1260, 0, closing, nil), "closing", "speed unknown: the falling distance is enough")
	T.eq(headed(0, 0, 1260, 0, closing, 900), nil, "600/s against 900: a charge at someone near her line")
	T.eq(headed(0, 0, 1260, 0, { closing[1], closing[2] }, 650), nil, "two samples: too few")
	local stall = { { t = 10, d = 1500 }, { t = 10.2, d = 1380 }, { t = 10.4, d = 1370 } }
	T.eq(headed(0, 0, 1370, 0, stall, nil), nil, "a step under 40: no")
	-- game 103 t=2146: heading at 6 degrees and closing fast, but 5354 away (a charge at Lina)
	local far = { { t = 10, d = 5800 }, { t = 10.2, d = 5590 }, { t = 10.4, d = 5380 } }
	T.eq(headed(800, 0, 5354, 0, far, 800), nil, "5354 away: none")
	T.eq(headed(800, 0, 2500, 0), "heading", "2500 away: heading")
	T.eq(headed(800, 0, 2501, 0), nil, "just beyond 2500: none")
	local samples = {}
	R.Sample(samples, 10, 1500)
	R.Sample(samples, 10.1, 1450)
	T.eq(#samples, 1, "0.1s after: skipped")
	R.Sample(samples, 10.2, 1380)
	R.Sample(samples, 10.4, 1260)
	R.Sample(samples, 10.6, 1140)
	T.eq(#samples, 3, "three kept")
end)

T.test("incoming charge rules: the ETA and the TP block", function()
	local R = rules()
	T.near(R.Eta(1600, 800, 300), 2, 1e-9, "the measured rate first")
	T.near(R.Eta(1500, nil, 750), 2, 1e-9, "his speed without a rate")
	T.eq(R.Eta(1500, nil, nil), nil, "nothing known")
	T.eq(R.TpBlocked(2.5, 3), true, "lands inside a 3s channel")
	T.eq(R.TpBlocked(3.3, 3), true, "within the 0.3s margin")
	T.eq(R.TpBlocked(3.4, 3), false, "lands after the channel: TP")
	T.eq(R.TpBlocked(3.2, nil), true, "no channel read: the datafeed's 3s")
	T.eq(R.TpBlocked(nil, 3), false, "no ETA: no block")
end)

-- A charging Spirit Breaker `dist` in front of the bot, moving at it at `speed`.
local function charging(bot, dist, speed)
	local breaker = Stub.teams[bot._team == TEAM_RADIANT and TEAM_DIRE or TEAM_RADIANT][1]
	for _, hero in ipairs(Stub.heroes) do
		if hero ~= bot then
			hero._loc = bot._loc + Vector(9000, 9000, 0)
		end
	end
	breaker._loc = bot._loc + Vector(dist, 0, 0)
	breaker.HasModifier = function(_, name)
		return name == "modifier_spirit_breaker_charge_of_darkness"
	end
	breaker.GetVelocity = function()
		return Vector(-speed, 0, 0)
	end
	breaker.GetCurrentMovementSpeed = function()
		return speed
	end
	return breaker
end

T.test("incoming charge: Fu.IncomingCharge and Fu.IsDisableIncoming", function()
	local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 600 })
	local Fu = require(GetScriptDirectory() .. "/lib/func_utils")
	T.eq(Fu.IncomingCharge(bot), nil, "no charge")
	T.eq(Fu.IsDisableIncoming(bot, 1200), false, "nothing incoming")
	local breaker = charging(bot, 1600, 800)
	local who, eta, verdict = Fu.IncomingCharge(bot)
	T.eq(who, breaker, "the charging Spirit Breaker")
	T.near(eta, 2, 1e-6, "1600 at 800")
	T.eq(verdict, "heading", "heading at the bot")
	T.eq(Fu.IsDisableIncoming(bot, 2000), true, "within range")
	T.eq(Fu.IsDisableIncoming(bot, 1200), false, "beyond the range asked")
	-- moving away: none
	Stub.time = 600.5
	breaker.GetVelocity = function()
		return Vector(800, 0, 0)
	end
	T.eq(Fu.IncomingCharge(bot), nil, "charging away")
	-- 3000 away: none
	Stub.time = 601
	breaker._loc = bot._loc + Vector(3000, 0, 0)
	breaker.GetVelocity = function()
		return Vector(-800, 0, 0)
	end
	T.eq(Fu.IncomingCharge(bot), nil, "beyond 2500")
end)

T.test(
	"incoming charge: BKB and Eul's at the landing, no TP into it ([SHy-DODGE] why=charge, [SHy-TP] tp-skip)",
	function()
		local bot = Stub.reset({ hero = "npc_dota_hero_lich", time = 600 })
		local ok, Usage = Stub.load("ability_item_usage_generic")
		T.ok(ok, "ability_item_usage_generic loads: " .. tostring(Usage))
		charging(bot, 1600, 800)
		local bkb = Stub.newAbility("item_black_king_bar", bot, false)
		T.eq((Usage.ConsiderItemDesire["item_black_king_bar"](bkb)), BOT_ACTION_DESIRE_NONE, "2s away: too early")
		-- a TP started now would still channel when he lands
		local tp = Stub.newAbility("item_tpscroll", bot, false)
		Stub.printed = {}
		T.eq(Usage.ChargeBlocksTp(tp, "test"), true, "no TP into the charge")
		local tpLine = Stub.printed[#Stub.printed] or ""
		T.ok(string.find(tpLine, "tp-skip why=charge eta=2.0", 1, true), tpLine)
		-- 300 away at 800: lands in 0.375s, within BKB's reaction time plus the slack
		Stub.time = 600.5
		local breaker = charging(bot, 300, 800)
		-- a fresh read (no closing rate from the jump between the two set-ups): 300 at his 800 speed
		bot._incomingCharge = nil
		Stub.printed = {}
		T.eq((Usage.ConsiderItemDesire["item_black_king_bar"](bkb)), BOT_ACTION_DESIRE_HIGH, "BKB at the landing")
		local line = Stub.printed[#Stub.printed] or ""
		T.ok(string.find(line, "item=black_king_bar target=self", 1, true), line)
		T.ok(string.find(line, "why=charge kind=charge", 1, true), line)
		-- Eul's in a later think
		Stub.time = 600.6
		bot._dodgeChosen = nil
		breaker._loc = bot._loc + Vector(300, 0, 0)
		local euls = Stub.newAbility("item_cyclone", bot, false)
		local desire, target = Usage.ConsiderItemDesire["item_cyclone"](euls)
		T.eq(desire, BOT_ACTION_DESIRE_HIGH, "Eul's on self at the landing")
		T.eq(target, bot, "self")
	end
)
