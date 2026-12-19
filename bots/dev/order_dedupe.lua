-- MEASUREMENT BUILD ONLY (#507): does leaving out repeated identical move orders lower the engine's time between our
-- bot calls? Development-only (bots/dev/: never in a Workshop copy). PR #508 does not merge with this file in it: if
-- the rule is kept, the wrapper moves to bots/lib/systems/ without the switch and the counters.
--
-- Why: game 208's [SHy-CPUGAP] lines put the growing time outside our timers in the hand-over from one bot's last
-- call to the next bot's first call, and that growth matches the order rate (#489: about 70% of moves repeat the
-- last one within a second). A move order may make the engine plan a path again; the cost of a repeat was never
-- measured. The A/B harness can't measure it (it times our Lua, the path work runs after), so this switches by
-- game minute, as #499's test load did, and the bot window is read from [SHy-CPU] / [SHy-CPUGAP]
-- (bots/dev/cpu_outside.lua) and the CapFrameX frame times.
--
-- The rule (bots/lib/systems/order_dedupe_rules.lua): a bot's own Action_MoveToLocation / Action_MoveDirectly /
-- Action_AttackMove is left out when it repeats the bot's last sent order (same method, within 50, at most 0.2 s
-- ago, no other order between) and the bot is still carrying that order out. Every other order, every order to an
-- illusion or a minion, and every queued or pushed order goes through unchanged.
--
-- The switch: on in odd game minutes from 1:00 (1:00-1:59, 3:00-3:59, ...), off in the even ones and before 1:00. The
-- rule is evaluated in both, so the wrapper costs the same Lua in both arms; only the skip differs.
--
-- [SHy-ORDERDEDUP] t= <hero> team= on=0|1 sent= skipped= wouldSkip= match= busyNo= orders= window=30s
--   once per 30 s per team (one Lua state per team), windows cut at :00 and :30 so each line is one arm.
--   sent= the bots' own move orders (the three methods) that reached the engine; skipped= the ones left out;
--   wouldSkip= the ones the rule would leave out (= skipped when on=1); match= same method, place, time and no order
--   between; busyNo= of those, the bot's action was no longer that order (sent); orders= every order of the bots.
-- [SHy-ORDERDEDUP] t= <hero> first-skip method= age= dist=  once per team, the first order left out.
-- [SHy-ORDERDEDUP] installed / error  once.
local Rules = require(GetScriptDirectory() .. "/lib/systems/order_dedupe_rules")

local OrderDedupe = {}

OrderDedupe.WINDOW = 30
OrderDedupe.PERIOD = 60

-- Is the skip on at game time `now` (DotaTime)? Odd minutes from 1:00. (Lua: math.floor(-30 / 60) % 2 is 1, so the
-- pregame is excluded first.)
function OrderDedupe.IsOn(now)
	if now == nil or now < OrderDedupe.PERIOD then
		return false
	end
	return math.floor(now / OrderDedupe.PERIOD) % 2 == 1
end

-- Per bot: the last sent move order { method, x, y, at }, nil after any other order. Weak keys: a handle that goes
-- away takes its entry with it.
local lastSent = setmetatable({}, { __mode = "k" })

local function newWindow(slot)
	return {
		slot = slot,
		on = OrderDedupe.IsOn(slot * OrderDedupe.WINDOW),
		sent = 0,
		skipped = 0,
		wouldSkip = 0,
		match = 0,
		busyNo = 0,
		orders = 0,
	}
end

local W = nil
local firstSkipSaid = false
local errorSaid = false

local function heroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

function OrderDedupe.Format(now, hero, team, w)
	return string.format(
		"[SHy-ORDERDEDUP] t=%.0f %s team=%s on=%d sent=%d skipped=%d wouldSkip=%d match=%d busyNo=%d orders=%d window=%ds",
		now,
		hero,
		team,
		w.on and 1 or 0,
		w.sent,
		w.skipped,
		w.wouldSkip,
		w.match,
		w.busyNo,
		w.orders,
		OrderDedupe.WINDOW
	)
end

-- The window for game time `now`; prints the one that ended.
local function window(now, bot)
	local slot = math.floor(now / OrderDedupe.WINDOW)
	if W == nil then
		W = newWindow(slot)
	elseif W.slot ~= slot then
		local team = GetTeam() == TEAM_RADIANT and "radiant" or "dire"
		print(OrderDedupe.Format(now, heroName(bot), team, W))
		W = newWindow(slot)
	end
	return W
end

-- One order of unit `self` by method `method` (first argument `a`). Returns true when the order is to be left out.
local function Observe(self, method, a)
	local bot = GetBot()
	if bot == nil or self ~= bot then
		-- An illusion's or a minion's order: not this rule's, and it does not end the bot's chain.
		return false
	end
	local w = window(DotaTime(), bot)
	w.orders = w.orders + 1
	if Rules.MOVES[method] == nil or a == nil then
		lastSent[self] = nil
		return false
	end
	local x, y = a.x, a.y
	local now = GameTime()
	local last = lastSent[self]
	if Rules.Matches(last, method, x, y, now) then
		w.match = w.match + 1
		if Rules.Busy(method, self:GetCurrentActionType()) then
			w.wouldSkip = w.wouldSkip + 1
			if w.on then
				w.skipped = w.skipped + 1
				if not firstSkipSaid then
					firstSkipSaid = true
					local dx, dy = x - last.x, y - last.y
					print(
						string.format(
							"[SHy-ORDERDEDUP] t=%.0f %s first-skip method=%s age=%.3f dist=%.0f",
							DotaTime(),
							heroName(bot),
							method,
							now - last.at,
							math.sqrt(dx * dx + dy * dy)
						)
					)
				end
				-- The last sent order stays as it was: the next repeat is compared with it, not with this one.
				return true
			end
			-- Off: the order is sent, but the reference stays as the on-minutes would keep it, so wouldSkip= counts
			-- exactly what the rule would leave out (not a chain of refreshed references).
			w.sent = w.sent + 1
			return false
		else
			w.busyNo = w.busyNo + 1
		end
	end
	if last == nil then
		last = {}
		lastSent[self] = last
	end
	last.method, last.x, last.y, last.at = method, x, y, now
	w.sent = w.sent + 1
	return false
end

-- For the tests.
function OrderDedupe.Reset()
	W, firstSkipSaid, errorSaid = nil, false, false
	lastSent = setmetatable({}, { __mode = "k" })
end

local installedOn = nil

-- Wraps every order method of the unit class (global_overrides.lua, where #489's order counts were: before the Aeon
-- Disk hold, so an order that hold refuses never reaches this wrapper and does not end a chain). The wrapped
-- method calls whatever was there before; an error in the rule sends the order.
function OrderDedupe.Install(unitClass)
	if unitClass == nil or installedOn == unitClass then
		return false
	end
	installedOn = unitClass
	local wrapped = 0
	for _, method in ipairs(Rules.ORDERS) do
		local original = unitClass[method]
		if type(original) == "function" then
			wrapped = wrapped + 1
			unitClass[method] = function(self, a, ...)
				local ok, skip = pcall(Observe, self, method, a)
				if ok and skip then
					return nil
				end
				if not ok and not errorSaid then
					errorSaid = true
					print(
						string.format("[SHy-ORDERDEDUP] t=%.0f error method=%s %s", DotaTime(), method, tostring(skip))
					)
				end
				return original(self, a, ...)
			end
		end
	end
	print(
		string.format(
			"[SHy-ORDERDEDUP] t=%.0f installed methods=%d window=%ds sameDist=%d sameSecs=%.1f",
			DotaTime(),
			wrapped,
			OrderDedupe.WINDOW,
			Rules.SAME_DIST,
			Rules.WINDOW
		)
	)
	return true
end

return OrderDedupe
