-- Ward spot recording from human pings (#523), the pure part. A development tool: the team chat command `!wardrec`
-- toggles it (off by default). While it is on, a human's ping is not an order (bots/lib/systems/human_orders.lua)
-- but a ward spot: a normal ping is an observer spot, any other ping (the danger ping) a sentry spot.
-- `node tools/ward-spots.js` lists the recorded [SHy-WARDREC] spots of a game and prints them as spot-table entries
-- for bots/lib/systems/ward.lua.
local Rules = {}

Rules.COMMAND = "!wardrec"
-- A second ping of the same kind within this many seconds and this many units of the last recorded spot is the same
-- spot clicked twice: not recorded again.
Rules.DUP_SECONDS = 3
Rules.DUP_RADIUS = 150

function Rules.IsCommand(text)
	if type(text) ~= "string" then
		return false
	end
	return text:lower():match("^%s*(.-)%s*$") == Rules.COMMAND
end

-- A normal ping is an observer spot, a danger ping (normal_ping false) a sentry spot (issue #523).
function Rules.Kind(normalPing)
	return normalPing == false and "sentry" or "observer"
end

function Rules.ShortKind(kind)
	return kind == "sentry" and "sentry" or "obs"
end

-- Which half of the map a point is on, by the river diagonal x + y = 0 (Radiant bottom-left, Dire top-right). It is a
-- rough line: the river does not follow it exactly near the corners, so a spot by the top-left twin gate
-- (-6244, 7147) reads "dire" although ward.lua's table calls it Radiant's.
function Rules.Half(x, y)
	return (x or 0) + (y or 0) < 0 and "radiant" or "dire"
end

-- "own" when the spot is on the recording team's half, else "enemy". `team` is "radiant" or "dire".
function Rules.Side(half, team)
	return half == team and "own" or "enemy"
end

-- The nearest of `spots` ({ label =, x =, y = } each) to (x, y): label, distance; nil when the list is empty.
function Rules.Nearest(spots, x, y)
	local bestLabel, bestDist = nil, nil
	for _, spot in ipairs(spots or {}) do
		local dx, dy = spot.x - x, spot.y - y
		local dist = math.sqrt(dx * dx + dy * dy)
		if bestDist == nil or dist < bestDist then
			bestLabel, bestDist = spot.label, dist
		end
	end
	return bestLabel, bestDist
end

-- Is `spot` the last recorded spot `prev` clicked again? Both: { time =, x =, y =, kind = } (time: GameTime()).
function Rules.IsDuplicate(prev, spot)
	if prev == nil or spot == nil or prev.kind ~= spot.kind then
		return false
	end
	local age = spot.time - prev.time
	if age < 0 or age > Rules.DUP_SECONDS then
		return false
	end
	local dx, dy = spot.x - prev.x, spot.y - prev.y
	return dx * dx + dy * dy <= Rules.DUP_RADIUS * Rules.DUP_RADIUS
end

-- The team chat answer to a recorded spot: "spot 3 (obs)".
function Rules.SpotReply(n, kind)
	return string.format("spot %d (%s)", n, Rules.ShortKind(kind))
end

-- The answer to `!wardrec`. `count`: spots recorded so far this game.
function Rules.ToggleReply(on, count)
	if on then
		return "wardrec ON: ping = obs, danger ping = sentry. !wardrec again to stop."
	end
	return string.format("wardrec OFF (%d spots).", count or 0)
end

-- The [SHy-WARDREC] line of one recorded spot (tools/ward-spots.js reads it). `s`: { t =, hero =, n =, by =, kind =,
-- x =, y =, z =, near =, nearDist =, half =, side =, team = }.
function Rules.SpotLine(s)
	return string.format(
		"[SHy-WARDREC] t=%.0f %s spot n=%d by=%s kind=%s at=%.0f,%.0f,%.0f near=%s:%.0f half=%s side=%s team=%s",
		s.t or 0,
		tostring(s.hero),
		s.n or 0,
		tostring(s.by),
		tostring(s.kind),
		s.x or 0,
		s.y or 0,
		s.z or 0,
		tostring(s.near or "-"),
		s.nearDist or 0,
		tostring(s.half),
		tostring(s.side),
		tostring(s.team)
	)
end

-- A chat line as a spot note: control characters become spaces, outer spaces go, at most 200 characters. nil for an
-- empty line or a `!` command (those are commands, not notes).
function Rules.NoteText(text)
	if type(text) ~= "string" then
		return nil
	end
	local clean = (string.gsub(text, "%c+", " "))
	clean = clean:match("^%s*(.-)%s*$")
	if clean == "" or clean:sub(1, 1) == "!" then
		return nil
	end
	return clean:sub(1, 200)
end

return Rules
