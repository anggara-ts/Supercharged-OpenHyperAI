-- Order counts per bot (#486, #52): how many orders the scripts hand the engine, and how many repeat the order the
-- unit already got. A diagnostic, no decision changes.
--
-- Why: our timers ([SHy-PERF]) see every Lua entry point, but not the engine work an order starts after the Lua returns
-- (a move or attack order makes the engine find a path). Captures of the same PC (CapFrameX, 2026-12-18): a local game
-- of Valve's default bots kept the CPU at about 16 ms a frame for 42 minutes, our bots went from about 18 ms to 25-28 ms,
-- while our own timed script time stayed flat (about 22 ms/s per bot). Something our bots cause grows outside the
-- timers; a move order sent again every think is the first suspect.
--
-- [SHy-ORDERS] t= <hero> secs= perSec= move= moveSame= attack= attackSame= cast= queue= clear= other= minion=
--   minionSame= frameMax=  once per 30 s per bot, for the orders given while that bot's scripts ran (MinionThink
--   included, so its illusions and summons count under minion=).
--   same: the same order kind to the same unit with the same target, or a point within SAME_DIST, less than SAME_SECS
--   after the last one, in a later frame. frameMax: most orders one unit got in a single frame (later ones replace the
--   earlier ones, unless queued).
local OrderStats = {}

OrderStats.WINDOW = 30
OrderStats.SAME_SECS = 1.0
OrderStats.SAME_DIST = 50

-- Order kinds by method name prefix. Queue and push orders are counted apart: they add to the unit's queue.
local KINDS = {
	Action_MoveToLocation = "move",
	Action_MoveDirectly = "move",
	Action_MovePath = "move",
	Action_MoveToUnit = "move",
	Action_AttackMove = "move",
	Action_AttackUnit = "attack",
	Action_UseAbility = "cast",
	Action_UseAbilityOnLocation = "cast",
	Action_UseAbilityOnEntity = "cast",
	Action_UseAbilityOnTree = "cast",
	Action_ClearActions = "clear",
	Action_PickUpItem = "other",
	Action_PickUpRune = "other",
	Action_DropItem = "other",
	Action_Delay = "other",
	ActionQueue_MoveToLocation = "queue",
	ActionQueue_MoveDirectly = "queue",
	ActionQueue_AttackUnit = "queue",
	ActionQueue_AttackMove = "queue",
	ActionQueue_UseAbility = "queue",
	ActionQueue_UseAbilityOnLocation = "queue",
	ActionQueue_UseAbilityOnEntity = "queue",
	ActionQueue_UseAbilityOnTree = "queue",
	ActionQueue_PickUpRune = "queue",
	ActionQueue_Delay = "queue",
	ActionPush_MoveToLocation = "queue",
	ActionPush_AttackUnit = "queue",
	ActionPush_UseAbility = "queue",
	ActionPush_UseAbilityOnLocation = "queue",
	ActionPush_UseAbilityOnEntity = "queue",
}

-- The methods whose first argument is a point (a Vector); the others take a unit, an ability or nothing.
local AT_POINT = {
	Action_MoveToLocation = true,
	Action_MoveDirectly = true,
	Action_AttackMove = true,
	ActionQueue_MoveToLocation = true,
	ActionQueue_MoveDirectly = true,
	ActionQueue_AttackMove = true,
	ActionPush_MoveToLocation = true,
}

-- Pure: is this order the same as the last one the unit got? last / now: { kind, target (a handle or nil), x, y, at,
-- frame }. Exposed for tests.
function OrderStats.IsSame(last, now)
	if last == nil or last.kind ~= now.kind or last.frame == now.frame then
		return false
	end
	if now.at - last.at >= OrderStats.SAME_SECS then
		return false
	end
	if now.target ~= nil or last.target ~= nil then
		return now.target == last.target
	end
	if now.x == nil or last.x == nil then
		return now.x == last.x
	end
	local dx, dy = now.x - last.x, now.y - last.y
	return dx * dx + dy * dy <= OrderStats.SAME_DIST * OrderStats.SAME_DIST
end

local stats = {} -- per bot (the GetBot() of the script that gave the order)
local lastOrder = setmetatable({}, { __mode = "k" }) -- per unit handle
local spare = setmetatable({}, { __mode = "k" }) -- per unit handle: the record the next order is written into
local frameCount = setmetatable({}, { __mode = "k" }) -- per unit handle: { frame, n }

local function NewStats(now)
	return {
		from = now,
		move = 0,
		moveSame = 0,
		attack = 0,
		attackSame = 0,
		cast = 0,
		queue = 0,
		clear = 0,
		other = 0,
		minion = 0,
		minionSame = 0,
		frameMax = 0,
	}
end

local function Print(owner, s, now)
	local secs = math.max(1, now - s.from)
	local total = s.move + s.attack + s.cast + s.queue + s.clear + s.other + s.minion
	pcall(function()
		print(
			string.format(
				"[SHy-ORDERS] t=%.0f %s secs=%.0f perSec=%.1f move=%d moveSame=%d attack=%d attackSame=%d cast=%d queue=%d clear=%d other=%d minion=%d minionSame=%d frameMax=%d",
				DotaTime(),
				(string.gsub(owner:GetUnitName(), "npc_dota_hero_", "")),
				secs,
				total / secs,
				s.move,
				s.moveSame,
				s.attack,
				s.attackSame,
				s.cast,
				s.queue,
				s.clear,
				s.other,
				s.minion,
				s.minionSame,
				s.frameMax
			)
		)
	end)
end

local function Count(unit, kind, atPoint, a)
	local owner = GetBot()
	if owner == nil then
		return
	end
	local now = DotaTime()
	local frame = GameTime()
	local s = stats[owner]
	if s == nil then
		s = NewStats(now)
		stats[owner] = s
	elseif now - s.from >= OrderStats.WINDOW then
		Print(owner, s, now)
		s = NewStats(now)
		stats[owner] = s
	end
	-- Reused per unit (no table per order): the scratch record is compared, then swapped in.
	local last = lastOrder[unit]
	local order = spare[unit] or {}
	order.kind, order.at, order.frame = kind, now, frame
	if atPoint and a ~= nil then
		order.x, order.y, order.target = a.x, a.y, nil
	else
		order.x, order.y, order.target = nil, nil, a
	end
	local same = OrderStats.IsSame(last, order)
	lastOrder[unit], spare[unit] = order, last
	local fc = frameCount[unit]
	if fc == nil then
		fc = { frame = frame, n = 0 }
		frameCount[unit] = fc
	elseif fc.frame ~= frame then
		fc.frame, fc.n = frame, 0
	end
	fc.n = fc.n + 1
	if unit ~= owner then
		s.minion = s.minion + 1
		if same and (kind == "move" or kind == "attack") then
			s.minionSame = s.minionSame + 1
		end
		return
	end
	if fc.n > s.frameMax then
		s.frameMax = fc.n
	end
	s[kind] = s[kind] + 1
	if same and kind == "move" then
		s.moveSame = s.moveSame + 1
	elseif same and kind == "attack" then
		s.attackSame = s.attackSame + 1
	end
end

-- Wraps every order method the unit class has. Call once, after every other override of these methods (it counts,
-- then calls whatever was there).
local installedOn = nil

function OrderStats.Install(unitClass)
	if unitClass == nil or installedOn == unitClass then
		return
	end
	installedOn = unitClass
	for name, kind in pairs(KINDS) do
		local original = unitClass[name]
		local atPoint = AT_POINT[name] == true
		if type(original) == "function" then
			unitClass[name] = function(self, a, ...)
				local ok = pcall(Count, self, kind, atPoint, a)
				if not ok then
					unitClass[name] = original
				end
				return original(self, a, ...)
			end
		end
	end
end

return OrderStats
