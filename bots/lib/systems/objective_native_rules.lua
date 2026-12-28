-- Pure rules for the Valve lotus pool / wisdom shrine trial (#456). No API calls: objective_native.lua passes plain
-- values, so tests/test_objective_native_rules.lua can check them.
local R = {}

-- Seconds out of the mode before a visit counts as ended (a one-think flip to another mode does not end it).
R.GRACE = 1.0

-- The visit kind for an active mode: "lotus", "wisdom" or nil.
function R.Kind(mode, lotusMode, wisdomMode)
	if mode ~= nil and mode == lotusMode then
		return "lotus"
	end
	if mode ~= nil and mode == wisdomMode then
		return "wisdom"
	end
	return nil
end

-- s: { visitKind (the running visit's kind, nil: none), kind (Kind of the active mode now), alive, now, leftAt (when
-- the bot left the visit's mode, nil: still in it) }. Returns act, why:
--   "enter"            a visit starts;
--   "keep"             in the visit's mode;
--   "away"             out of it for less than GRACE (the caller sets leftAt when nil);
--   "exit", why        the visit ends: why = "dead" | "left" (out for GRACE) | "switch" (now in the other kind's mode:
--                      the caller starts that visit next think);
--   nil                no visit and none to start.
function R.Step(s)
	if s.visitKind == nil then
		if s.kind ~= nil and s.alive then
			return "enter"
		end
		return nil
	end
	if not s.alive then
		return "exit", "dead"
	end
	if s.kind == s.visitKind then
		return "keep"
	end
	if s.kind ~= nil then
		return "exit", "switch"
	end
	if s.leftAt ~= nil and (s.now or 0) - s.leftAt >= R.GRACE then
		return "exit", "left"
	end
	return "away"
end

-- What the visit got. before / after: { lotus (Healing Lotus charges held), needed (GetXPNeededToLevel), level }.
-- Lotus: "lotus+N" or "none". Wisdom: "xp+N" (same level: the drop in XP still needed), "xp-lvlup" (a level gained:
-- the bot API has no total XP read, so the amount is not known), or "none".
function R.Result(kind, before, after)
	before, after = before or {}, after or {}
	if kind == "lotus" then
		local gain = (after.lotus or 0) - (before.lotus or 0)
		if gain > 0 then
			return string.format("lotus+%d", gain)
		end
		return "none"
	end
	if before.level ~= nil and after.level ~= nil and after.level > before.level then
		return "xp-lvlup"
	end
	local gain = (before.needed or 0) - (after.needed or 0)
	if gain > 0 then
		return string.format("xp+%d", gain)
	end
	return "none"
end

return R
