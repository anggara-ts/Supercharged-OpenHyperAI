-- Repeated identical move orders (#507, #486): when may a bot's new move order be left out because the engine is
-- still carrying out the same order? Pure rules, no API calls; the order wrapper of the measurement build
-- (bots/dev/order_dedupe.lua) asks them.
--
-- A new Action_MoveToLocation / Action_MoveDirectly / Action_AttackMove may be skipped only when all hold:
--   - it is the same order method as the bot's last order that reached the engine;
--   - its point is within SAME_DIST of that order's point;
--   - that order was sent at most WINDOW game seconds ago;
--   - no other order came between them (the wrapper forgets the last order on any other order of the bot);
--   - the bot is still executing it: its current action is that order's action type (Busy).
-- The comparison is always with the last order that was sent, never with a skipped one: a skip refreshes neither the
-- time nor the point, so a slowly moving target is sent again at least every WINDOW and never drifts 50 at a time.
local Rules = {}

Rules.SAME_DIST = 50
Rules.WINDOW = 0.2

-- The order methods that may be skipped, and the action type a unit reports while it carries one out
-- (docs/BOT_API_RUNTIME.md: BOT_ACTION_TYPE_MOVE_TO = 2, MOVE_TO_DIRECTLY = 3, ATTACKMOVE = 5). Game 206's
-- [SHy-STUCK] action= values: 2 on 248 lines (walking bots), 5 on 46 (all in push / defend modes, which attack-move),
-- 3 once. MOVE_TO for Action_MoveToLocation is also what ability_item_usage_generic.lua reads; MOVE_TO_DIRECTLY for
-- Action_MoveDirectly is by name (one line, unconfirmed).
Rules.MOVES = {
	Action_MoveToLocation = 2,
	Action_MoveDirectly = 3,
	Action_AttackMove = 5,
}

-- Every unit order method of the API dump (tests/stub_api.lua's list): any of them between two moves ends the chain.
-- ActionImmediate_* (chat, buying, glyph, level up, ...) are not unit orders and are left alone.
Rules.ORDERS = {
	"Action_AttackMove",
	"Action_AttackUnit",
	"Action_ClearActions",
	"Action_Delay",
	"Action_DropItem",
	"Action_MoveDirectly",
	"Action_MovePath",
	"Action_MoveToLocation",
	"Action_MoveToUnit",
	"Action_PickUpItem",
	"Action_PickUpRune",
	"Action_UseAbility",
	"Action_UseAbilityOnEntity",
	"Action_UseAbilityOnLocation",
	"Action_UseAbilityOnTree",
	"Action_UseShrine",
	"ActionPush_AttackMove",
	"ActionPush_AttackUnit",
	"ActionPush_Delay",
	"ActionPush_DropItem",
	"ActionPush_MoveDirectly",
	"ActionPush_MovePath",
	"ActionPush_MoveToLocation",
	"ActionPush_MoveToUnit",
	"ActionPush_PickUpItem",
	"ActionPush_PickUpRune",
	"ActionPush_UseAbility",
	"ActionPush_UseAbilityOnEntity",
	"ActionPush_UseAbilityOnLocation",
	"ActionPush_UseAbilityOnTree",
	"ActionPush_UseShrine",
	"ActionQueue_AttackMove",
	"ActionQueue_AttackUnit",
	"ActionQueue_Delay",
	"ActionQueue_DropItem",
	"ActionQueue_MoveDirectly",
	"ActionQueue_MovePath",
	"ActionQueue_MoveToLocation",
	"ActionQueue_MoveToUnit",
	"ActionQueue_PickUpItem",
	"ActionQueue_PickUpRune",
	"ActionQueue_UseAbility",
	"ActionQueue_UseAbilityOnEntity",
	"ActionQueue_UseAbilityOnLocation",
	"ActionQueue_UseAbilityOnTree",
	"ActionQueue_UseShrine",
}

-- last: the bot's last sent order { method, x, y, at } or nil (forgotten after any other order). method, x, y: the
-- new order; now: GameTime(). True when the new order repeats the last one in kind, place and time.
function Rules.Matches(last, method, x, y, now)
	if last == nil or Rules.MOVES[method] == nil or last.method ~= method then
		return false
	end
	if x == nil or y == nil or last.x == nil or last.y == nil or now == nil or last.at == nil then
		return false
	end
	local age = now - last.at
	if age < 0 or age > Rules.WINDOW then
		return false
	end
	local dx, dy = x - last.x, y - last.y
	return dx * dx + dy * dy <= Rules.SAME_DIST * Rules.SAME_DIST
end

-- Is the bot still carrying out an order of this method? actionType: bot:GetCurrentActionType().
function Rules.Busy(method, actionType)
	local want = Rules.MOVES[method]
	return want ~= nil and actionType == want
end

-- Matches and Busy together: may the new order be left out?
function Rules.ShouldSkip(last, method, x, y, now, actionType)
	return Rules.Matches(last, method, x, y, now) and Rules.Busy(method, actionType)
end

return Rules
