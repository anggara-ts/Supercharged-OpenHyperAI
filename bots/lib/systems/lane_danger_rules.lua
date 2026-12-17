-- Pure rules for the laning danger zone (#71, live game 188). No API calls: plain numbers in and out, so
-- tests/test_lane_danger_rules.lua can check them. The runtime side is lane_danger.lua.
--
-- Live game 188, 7:40 (maintainer: "sniper still chase front creep/enemy into tower range, not hitting tower or get
-- back. he could have go back or take runes instead. if the front creep or heroes went behind their tower, bot should
-- not chase except when commit engaging with ally heroes"). Mid Sniper followed our front to the Dire mid T1
-- (t=454 `follow-front front=335,186`), stood inside its range (t=459 `in-enemy-tower holders=4`) and was 213 from it
-- at t=462. Then (maintainer: "'His waiting spot may sit inside enemy tower range' this is what we must gate. no
-- waiting spot in dangerous area"): no laning wait spot inside a danger zone, whichever rule made it, and no
-- exception for our creeps holding the tower.
--
-- A danger zone is a circle: centre x, y and reach (centre to centre, LaneTowerRules.Reach). Today the zones are the
-- enemy towers' reach + PAD. More kinds (an enemy hero's known threat range) go into the same list later; every
-- check here only reads x, y and reach.
local Rules = {}

-- Margin past a tower's reach (centre to centre). Not a game value: one step of a walking hero.
Rules.PAD = 150
-- A clamped spot lies this much further out, so the next think is outside the zone.
Rules.EDGE = 25
-- A creep within our attack range + this is a swing under way (no walk needed): the attack goes out.
Rules.SWING_PAD = 50

local function len(x, y)
	return math.sqrt(x * x + y * y)
end

-- The zone this point lies in, or nil.
function Rules.InDanger(x, y, zones)
	for _, zone in ipairs(zones or {}) do
		local r = zone.reach + Rules.PAD
		local dx, dy = x - zone.x, y - zone.y
		if dx * dx + dy * dy < r * r then
			return zone
		end
	end
	return nil
end

-- A point just outside one zone, on our side: between "away from the zone centre" and "toward our fountain"
-- (homeX, homeY), as the tower step-out does. A point past the centre (farther from our fountain than the zone
-- centre is) goes straight to our side.
function Rules.ClampOut(x, y, zone, homeX, homeY)
	local r = zone.reach + Rules.PAD + Rules.EDGE
	local hx, hy = homeX - zone.x, homeY - zone.y
	local homeLen = len(hx, hy)
	if homeLen < 1 then
		hx, hy, homeLen = 1, 0, 1
	end
	hx, hy = hx / homeLen, hy / homeLen
	local ax, ay = x - zone.x, y - zone.y
	local awayLen = len(ax, ay)
	local past = len(x - homeX, y - homeY) > homeLen
	local dx, dy = hx, hy
	if awayLen >= 1 and not past then
		dx, dy = ax / awayLen + hx, ay / awayLen + hy
		local dirLen = len(dx, dy)
		if dirLen < 0.3 then
			dx, dy = hx, hy
		else
			dx, dy = dx / dirLen, dy / dirLen
		end
	end
	return zone.x + dx * r, zone.y + dy * r
end

-- The point itself when it is safe, else a point outside every zone (overlapping zones: up to 6 steps).
-- Returns x, y, clamped (bool), the first zone it was in.
function Rules.Clamp(x, y, zones, homeX, homeY)
	local first = nil
	for _ = 1, 6 do
		local zone = Rules.InDanger(x, y, zones)
		if zone == nil then
			return x, y, first ~= nil, first
		end
		first = first or zone
		x, y = Rules.ClampOut(x, y, zone, homeX, homeY)
	end
	return x, y, true, first
end

-- Where an attack on a unit at (tx, ty) is made from, walking in from (bx, by) with this attack range: the point at
-- range from the target on the bot's side. Already within range + SWING_PAD: the bot's own spot (no walk).
function Rules.AttackSpot(bx, by, tx, ty, range)
	local dx, dy = bx - tx, by - ty
	local dist = len(dx, dy)
	if dist <= range + Rules.SWING_PAD or dist < 1 then
		return bx, by, false
	end
	return tx + dx / dist * range, ty + dy / dist * range, true
end

-- An attack on a creep (not a hero, not a building) during laning: nil when it may go out, else the spot to walk to
-- instead (outside the zones). A swing that needs no walk always goes out (a last hit or deny under way); a walk-in
-- whose attack spot is in a zone does not.
function Rules.GuardAttack(bx, by, tx, ty, range, zones, homeX, homeY)
	local ax, ay, walks = Rules.AttackSpot(bx, by, tx, ty, range)
	if not walks or Rules.InDanger(ax, ay, zones) == nil then
		return nil
	end
	local cx, cy = Rules.Clamp(ax, ay, zones, homeX, homeY)
	return cx, cy
end

return Rules
