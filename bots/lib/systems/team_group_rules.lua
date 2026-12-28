-- Shared bot system: pure rules for a team that must not walk into a grouped enemy one bot at a time (#303), plus a
-- few thin readers of the bot API. The rules take plain numbers, so tests/test_team_group_rules.lua can pin them with
-- game values; the readers at the end (PresentAllies, PresentList, Log) are the only code that calls the bot API.
--
-- Registered once on Fu (bots/lib/func_utils.lua) as Fu.TeamGroup, so a mode or hero file adds no top-level local.
--
-- What the numbers are: choices of the maintainer's review (2026-11-29), not game data. Every one is a field of the
-- returned table so a test or a later change can read it.
--   * A human counts as present only within PRESENT_RADIUS (1600, the radius of defend.lua's defendRadius): a human
--     who farms another lane is not at the tower, and the bots must not count on them.
--   * A push of GROUP_ENEMIES (3) or more heroes at a T1 / T2 is a grouped push; below that the old lane rules run.
--   * A bot goes in (initiates) when the allies grouped around it can follow up (FollowersNeeded), or the tower is
--     about to fall (TOWER_FALLING_HP; alone against 4+ it holds, game 121), or the old rules read the fight as ours
--     (stronger / ancient low) with at least StrongerNeeded allies grouped (live game 56070de: Dark Willow initiated
--     alone into five on "stronger"; game 120: three grouped against five on "stronger", all of them dead).
--   * Until then it holds HOLD_BEHIND units behind the tower on the fountain side (FAR_HOLD_BEHIND against 4+ heroes
--     with too few of us there), lets its own spell rules cast from there, and right-clicks only a hero already in
--     attack range while it stands behind the tower at its hold point (ChipAct). It never walks to reach a target.
local TeamGroupRules = {}

-- A human is present within this distance of the point asked about (units).
TeamGroupRules.PRESENT_RADIUS = 1600
-- Enemy heroes at a tower that make it a grouped push.
TeamGroupRules.GROUP_ENEMIES = 3
-- Allies this close to a bot count as grouped with it (they can follow up on an initiate).
TeamGroupRules.FOLLOW_RADIUS = 900
-- Fewest grouped allies (the bot included) that can start a fight.
TeamGroupRules.MIN_FOLLOWERS = 2
-- Grouped allies needed = enemies - INITIATE_SLACK (at least MIN_FOLLOWERS); one less while committed.
TeamGroupRules.INITIATE_SLACK = 1
TeamGroupRules.COMMIT_SLACK = 1
-- A fight started stays started this long, so one death does not flip the team back to holding (#165).
TeamGroupRules.COMMIT_SECONDS = 6
-- A T1 / T2 under this HP ratio with a grouped push at it is about to fall: go in. defend.lua gives the lane up under
-- 0.25 ("tower-low-or-no-tp"), the Glyph saves under 0.36 (glyph_rules.lua TOWER_SAVE_HP).
TeamGroupRules.TOWER_FALLING_HP = 0.35
-- A tower about to fall sends a bot in only with at least this many grouped (the bot included) against
-- BIG_PUSH_ENEMIES or more (game 121, build e305f34: 16 of 32 tower-falling initiates went in alone against 4-6 heroes,
-- e.g. Dark Willow t=1103 enemies=6 grouped=1, Dazzle t=1228 / t=1233 enemies=5 / 4 grouped=1, rooted in the lane fight
-- and dead at t=1243). Alone, it holds instead (floor=tower-falling); its spell rules still cast from the hold point.
-- Map-scale choice, not game data.
TeamGroupRules.TOWER_FALLING_MIN_GROUPED = 2
-- Where a holding bot waits: this far behind the tower, toward the fountain.
TeamGroupRules.HOLD_BEHIND = 700
-- Against FAR_HOLD_ENEMIES or more heroes with fewer of us at the tower than need, it waits FAR_HOLD_BEHIND back:
-- out of their initiation range (live game 56070de, 19:59: Sniper and Dark Willow at 700 behind the mid T2 were caught
-- by all five Dire heroes in a second).
TeamGroupRules.FAR_HOLD_ENEMIES = 4
TeamGroupRules.FAR_HOLD_BEHIND = 1500
-- A holding bot right-clicks a chip target only while this close to its hold point (and behind the tower).
TeamGroupRules.CHIP_LEASH = 300
-- The walk to a point behind a T1 / T2 with enemy heroes at it (WalkRoute; live game 56070de: Sniper and Dark Willow at
-- 19:5x, the Dire five at 25:2x-27:0x came in on the enemy side of the tower and died one at a time). A walk is blocked
-- by an enemy hero it passes closer than ROUTE_RADIUS (about one cast range plus a step, as GROUP_UP_BLOCK_RADIUS in
-- defend_lane_rules.lua), or closer than the end point itself is to that hero (less ROUTE_SLACK). Waypoints sit
-- ROUTE_SIDE from the enemy group's centre at ROUTE_ANGLES degrees either side of the direction to our fountain.
-- A bot further than FRONT_MARGIN in front of the tower (from our fountain) walks to the hold point before the tower.
-- Map-scale choices, not game data.
TeamGroupRules.ROUTE_RADIUS = 1200
TeamGroupRules.ROUTE_SLACK = 100
TeamGroupRules.ROUTE_SIDE = 1700
TeamGroupRules.ROUTE_ANGLES = { 45, 90, 135 }
TeamGroupRules.FRONT_MARGIN = 400
-- An enemy hero closer than this to a holding bot is a threat: step back instead of chipping.
TeamGroupRules.DANGER_RADIUS = 600
-- Chip reach: at least CHIP_REACH, or the bot's attack range plus CHIP_BUFFER (a ranged hero's spells reach about as
-- far as its attack range or a little more). A melee hero's reach is the minimum, so it holds.
TeamGroupRules.CHIP_REACH = 700
TeamGroupRules.CHIP_BUFFER = 100
-- A decision line repeats at most this often while it does not change (seconds).
TeamGroupRules.LOG_SECONDS = 5
-- Against BIG_PUSH_ENEMIES or more heroes no initiate goes in with fewer than BIG_PUSH_MIN_GROUPED grouped, neither on
-- a "stronger" read nor while a started fight is kept (games 114-115, build 100b45d: of 32 lane initiates of two
-- grouped against four, three ended in a death within 10s (game 115 t=826 spectre, t=1575 leshrac, t=1711 riki: his
-- "stronger" initiate started the commit and the commit then asked only two). The "tower-falling" initiates (48 two
-- short, no death) keep their rule, except a bot alone against 4+ (TOWER_FALLING_MIN_GROUPED, game 121); three
-- against five on "stronger" holds since game 120 (StrongerNeeded), a kept (committed) three-against-five fight goes
-- on. The one exception is "join-fight" (JOIN_ENGAGED, live game 138): enough of us at the tower and others already
-- fighting there, so a bot with two grouped joins them (not one alone, JOIN_MIN_GROUPED, game 212). Map-scale
-- choices, not game data.
TeamGroupRules.BIG_PUSH_ENEMIES = 4
TeamGroupRules.BIG_PUSH_MIN_GROUPED = 3
-- The fog guard for a lone bot: no other of ours at the tower and none grouped with it (Lone; games 114-115: game 114
-- t=1513 Spirit Breaker answered a defend ping alone, walked to the wave in front of the mid T2 with no enemy hero in
-- sight, four came out of the fog at t=1516 and he died at t=1520; the farm had read danger=3 missing=0 at that wave at
-- t=1509). The fog count is the enemies seen in the last N seconds that could reach the tower soon
-- (danger_map_rules.lua Danger, its radius and look-ahead):
--   * no enemy hero in sight, FOG_ENEMIES or more seen in the last FOG_SEEN seconds (not missing: the danger map's
--     MISSING_AFTER): clear the wave only from behind the tower, from creeps no more than FOG_CREEP_FRONT in front of it
--     (the melee creeps that hit the tower); the tower takes the rest;
--   * one or two in sight: the group rules count the ones seen in the last FOG_COUNT_SEEN seconds too (a shorter bound:
--     it turns a fight into a hold), so the bot holds behind the tower as against a grouped push. Since game 122 this
--     count (LaneEnemies) is used by every bot at the tower, not only a lone one.
TeamGroupRules.FOG_ENEMIES = 3
TeamGroupRules.FOG_SEEN = 10
TeamGroupRules.FOG_COUNT_SEEN = 5
TeamGroupRules.FOG_CREEP_FRONT = 150
-- Joining a fight already on at the tower (live game 138, build 64496b0, t=846, Dire mid T1: Huskar, Templar Assassin
-- and Dazzle fought four Radiant heroes in the river in front of the tower while Bex, enemies=4 present=3 grouped=2
-- need=3, held 700 behind it on "waiting-for-group"; maintainer: "min 14 bex standing behind mid t1 when her allies in
-- team fight"; Dazzle died at t=850). With enough of us at the tower (present >= need) and at least JOIN_ENGAGED other
-- allies there engaged (IsEngaged: attacking an enemy hero, or hit by a hero in the last ENGAGED_SECONDS while neither
-- retreating nor holding behind the tower itself), a bot not grouped with them goes to the fight instead of waiting for
-- them to come to it. This goes in with fewer than BIG_PUSH_MIN_GROUPED grouped against 4+ (the others at the tower
-- are already in), but not with fewer than JOIN_MIN_GROUPED (below): a bot alone against 4+ holds, at a falling tower
-- too (the game 121 hold). Map-scale choices, not game data; the engaged read is unverified until a game.
TeamGroupRules.JOIN_ENGAGED = 1
TeamGroupRules.ENGAGED_SECONDS = 2
-- Since game 212 a bot alone (fewer than JOIN_MIN_GROUPED grouped, the bot included) does not join against
-- BIG_PUSH_ENEMIES or more: it holds (why=waiting-for-group, floor=join-alone, or floor=tower-falling at a falling
-- tower). Game 212 (build 5037a70): Puck t=868 (top T1, tower_hp=0.23) and Primal Beast t=2534 (mid T2, tower_hp=0.17),
-- each `lane-initiate why=join-fight enemies=4 grouped=1 need=3`, walked alone into four. Two grouped still join
-- (the live game 138 Bex case, grouped=2). Map-scale choice, not game data.
TeamGroupRules.JOIN_MIN_GROUPED = 2
-- The forecast's enemy count at a tower, read here again (#303, game 212): the enemy heroes last seen within
-- FORECAST_RADIUS of the tower in the last FORECAST_SEEN seconds. These are the numbers of the defend forecast's own
-- count (defend_forecast_rules.lua NEAR_RADIUS / SEEN_AGE, #388; that module has no reader for its count, and this PR
-- does not depend on it). Game 212 t=1349: the forecast read 5 at the Radiant top T2 while the lane fog count
-- (FOG_COUNT_SEEN, the danger map's 1200 radius) read 4 at t=1352. LaneEnemies takes the larger.
TeamGroupRules.FORECAST_RADIUS = 2500
TeamGroupRules.FORECAST_SEEN = 10
-- A real power=no (LaneStronger's weaker) keeps holding this long after the last such read (PowerNoHeld, game 212):
-- from the hold point 1500 back the read can stop counting the enemies at the tower (raw_r=1600), and a read that
-- counts nobody is not a "yes", so the group would walk straight back in on the head count. Choice, not game data
-- (the 5s the lane fog count keeps an enemy).
TeamGroupRules.POWER_NO_SECONDS = 5
-- LaneStronger (game 213 fix): an estimate within this of our power is a tie, and a tie is theirs (float rounding of a
-- blind read with as many of ours as counted, 4v4 at t=1427: allyRaw=661 against 4 x 661 / 4).
TeamGroupRules.EST_TIE = 0.001

-- Is a unit at dist from the point present? A bot is present within radius; a human only within PRESENT_RADIUS too.
function TeamGroupRules.IsPresent(isHuman, dist, radius)
	if dist == nil then
		return false
	end
	local limit = radius or TeamGroupRules.PRESENT_RADIUS
	if isHuman then
		limit = math.min(limit, TeamGroupRules.PRESENT_RADIUS)
	end
	return dist <= limit
end

-- Count entries { human = bool, dist = number }: returns present, humans present, humans not present.
function TeamGroupRules.Count(entries, radius)
	local present, humansNear, humansFar = 0, 0, 0
	for _, entry in ipairs(entries or {}) do
		if TeamGroupRules.IsPresent(entry.human, entry.dist, radius) then
			present = present + 1
			if entry.human then
				humansNear = humansNear + 1
			end
		elseif entry.human then
			humansFar = humansFar + 1
		end
	end
	return present, humansNear, humansFar
end

-- The least grouped allies any "stronger" or "allies-grouped" initiate needs against this many enemies: MIN_FOLLOWERS,
-- or BIG_PUSH_MIN_GROUPED against a big push.
function TeamGroupRules.GroupedFloor(enemies)
	if (enemies or 0) >= TeamGroupRules.BIG_PUSH_ENEMIES then
		return math.max(TeamGroupRules.MIN_FOLLOWERS, TeamGroupRules.BIG_PUSH_MIN_GROUPED)
	end
	return TeamGroupRules.MIN_FOLLOWERS
end

-- Allies grouped around the bot that an initiate needs, the bot included. committed = a fight already started.
function TeamGroupRules.FollowersNeeded(enemies, committed)
	local slack = TeamGroupRules.INITIATE_SLACK
	if committed then
		slack = slack + TeamGroupRules.COMMIT_SLACK
	end
	return math.max(TeamGroupRules.GroupedFloor(enemies), (enemies or 0) - slack)
end

-- Grouped allies (the bot included) that "stronger" needs to start a fight: as many as an even initiate needs, always
-- from the uncommitted count, so a committed bot does not chain 2-against-5 initiates. A "stronger" read alone no longer
-- lets a group one short go in: the read is local (Fu.WeAreStronger counts our heroes within 2500, spread or not, the
-- tower, and only the enemies in sight; defend.lua also reads a head count at the tower, present >= enemies, as
-- "stronger"), and it read 1-against-5 as ours (live game 56070de). Game 120 t=1900-1902, Dire top T2: KotL and Huskar
-- initiated with enemies=5 grouped=3 on "stronger" (one fewer than the 4 an even initiate needs); KotL, Dazzle and
-- Templar Assassin died at t=1907, Huskar at t=1912, then the T2, T3 and barracks fell. Against 3 or 4 enemies this
-- equals the old need (GroupedFloor); it changes the five-enemy case only.
function TeamGroupRules.StrongerNeeded(enemies)
	return TeamGroupRules.FollowersNeeded(enemies, false)
end

-- How many grouped allies an initiate is short of the uncommitted need (FollowersNeeded(enemies, false) - grouped; 0 or
-- less = enough). Logged on every lane-initiate line as short= (game 120 fix).
function TeamGroupRules.Short(enemies, grouped)
	return TeamGroupRules.FollowersNeeded(enemies, false) - (grouped or 0)
end

-- The lane decision at a T1 / T2 with enemy heroes at it. s = {
--   enemies    enemy heroes at the tower
--   present    our heroes at the tower (a human only within PRESENT_RADIUS), the bot included
--   grouped    our heroes within FOLLOW_RADIUS of the bot, the bot included
--   towerHp    the tower's HP ratio (nil: unknown)
--   stronger   the old lane rules read the fight as ours (Fu.WeAreStronger, or the Ancient is low); it initiates only
--              with StrongerNeeded allies grouped
--   committed  a fight this bot started is still on
--   order      a human's defend order is on (#222): it goes in against a grouped push too
--   engaged    other allies at the tower already in the fight (EngagedAllies; nil = 0)
--   weaker     the power read (Fu.WeAreStronger) saw the enemies and reads the fight as theirs (LaneStronger's 4th
--              value: power=no, not blind)
-- }
-- Returns action, why, need, floor. action is "hold" or "initiate"; nil (why "small") when fewer than GROUP_ENEMIES
-- enemy heroes are at the tower, so the old lane rules decide. A hold's why is "far-hold" (FAR_HOLD_ENEMIES or more, too
-- few of us there: HoldBehind is FAR_HOLD_BEHIND), "outnumbered" or "waiting-for-group" (enough of us there, not
-- grouped). floor is "stronger" or "committed" on a hold that only the big-push floor (BIG_PUSH_MIN_GROUPED) made: the
-- rules before games 114-115 would have gone in; "stronger-short" on a hold against 5 with the floor met (3 grouped) that
-- only the game 120 StrongerNeeded made; "tower-falling" on a hold of a bot alone (fewer than TOWER_FALLING_MIN_GROUPED
-- grouped) against BIG_PUSH_ENEMIES or more at a tower about to fall (game 121); nil otherwise. With
-- TOWER_FALLING_MIN_GROUPED or more grouped, short of the need and not stronger, that hold's why is
-- "tower-falling-outnumbered" (game 133; it waits FAR_HOLD_BEHIND back like a far-hold). Where it would be
-- "waiting-for-group" (enough of us at the tower, not grouped) and JOIN_ENGAGED or more of the others there are already
-- in the fight, it is an initiate with why "join-fight" (live game 138); the other holds do not change. Against
-- BIG_PUSH_ENEMIES or more a bot with fewer than JOIN_MIN_GROUPED grouped does not join (game 212): it stays
-- "waiting-for-group", floor "join-alone" (or "tower-falling"). Against BIG_PUSH_ENEMIES or more, a power read that saw
-- them and reads the fight as theirs (weaker; since game 213 also a read that saw fewer than counted and whose estimate,
-- LaneStronger's estRaw, is theirs) holds with why "power-no" (FAR_HOLD_BEHIND back) before any initiate:
-- stronger (the head count), allies-grouped and join-fight (game 212 t=1352: Techies and Puck went in on
-- stronger_src=count power=no allyRaw=759 enemyRaw=780 enemies=4 grouped=4 need=3; four of ours died at t=1354-1360).
-- At a falling tower too since game 213 (floor "power-falling" on the hold line; "tower-falling" stays the name of the
-- game 121 and 133 holds): t=2067-2068 at the top T1 (tower_hp=0.22, enemies=5, grouped=4 need=4) the floor skipped
-- the power hold and four went in on allies-grouped / stronger; Techies, Io, Primal Beast and Puck died at t=2071-2090.
-- Not on a human's order; a fight the bot already started (committed) holds too, or one initiate think would keep it in
-- for COMMIT_SECONDS whatever the read.
-- weaker stays on POWER_NO_SECONDS after the last real no (PowerNoHeld), so a flicker near even does not flip it.
function TeamGroupRules.LaneDecision(s)
	local enemies = s.enemies or 0
	local need = TeamGroupRules.FollowersNeeded(enemies, s.committed)
	if enemies < TeamGroupRules.GROUP_ENEMIES then
		return nil, "small", need
	end
	if s.order then
		return "initiate", "order", need
	end
	local floor = nil
	if s.towerHp ~= nil and s.towerHp <= TeamGroupRules.TOWER_FALLING_HP then
		if enemies < TeamGroupRules.BIG_PUSH_ENEMIES then
			return "initiate", "tower-falling", need
		end
		-- Against 4+ the tower alone no longer sends two or three in (game 133: 10 initiates at the mid T2, enemies=5
		-- present=3 grouped=2 need=4, then 8 deaths in 3 minutes and the tower fell anyway): the stronger read and
		-- the grouped need below decide, else it holds out of the tower's reach (tower-falling-outnumbered).
		floor = "tower-falling"
	end
	if s.weaker and enemies >= TeamGroupRules.BIG_PUSH_ENEMIES then
		return "hold", "power-no", need, floor == "tower-falling" and "power-falling" or nil
	end
	if s.stronger and (s.grouped or 0) >= TeamGroupRules.StrongerNeeded(enemies) then
		return "initiate", "stronger", need
	end
	if (s.grouped or 0) >= need then
		return "initiate", "allies-grouped", need
	end
	if floor == nil and enemies >= TeamGroupRules.BIG_PUSH_ENEMIES then
		local grouped, minimum = s.grouped or 0, TeamGroupRules.MIN_FOLLOWERS
		local slack = TeamGroupRules.INITIATE_SLACK + (s.committed and TeamGroupRules.COMMIT_SLACK or 0)
		if s.stronger and grouped >= math.max(minimum, enemies - TeamGroupRules.INITIATE_SLACK - 1) then
			floor = grouped >= TeamGroupRules.GroupedFloor(enemies) and "stronger-short" or "stronger"
		elseif s.committed and grouped >= math.max(minimum, enemies - slack) then
			floor = "committed"
		end
	end
	if floor == "tower-falling" and (s.grouped or 0) >= TeamGroupRules.TOWER_FALLING_MIN_GROUPED then
		return "hold", "tower-falling-outnumbered", need, floor
	end
	if (s.present or 0) < need then
		if enemies >= TeamGroupRules.FAR_HOLD_ENEMIES then
			return "hold", "far-hold", need, floor
		end
		return "hold", "outnumbered", need, floor
	end
	if (s.engaged or 0) >= TeamGroupRules.JOIN_ENGAGED then
		if enemies < TeamGroupRules.BIG_PUSH_ENEMIES or (s.grouped or 0) >= TeamGroupRules.JOIN_MIN_GROUPED then
			return "initiate", "join-fight", need
		end
		floor = floor or "join-alone"
	end
	return "hold", "waiting-for-group", need, floor
end

-- Is an ally in the fight? attacking: its attack target is an enemy hero; hit: a hero damaged it in the last
-- ENGAGED_SECONDS; retreating: its active mode is retreat; holding: it holds behind the tower itself this second
-- (LaneGroupHold's bot._laneChipState). Hit while running away, or poked while holding (Templar Assassin at t=847 of
-- live game 138, `lane-hold ... pressed_by=techies`), is not a fight to join: two poked holders would otherwise read
-- each other as engaged and walk in spread. Neither is a holder's chip right-click from behind the tower (ChipAct).
function TeamGroupRules.IsEngaged(attacking, hit, retreating, holding)
	if holding then
		return false
	end
	if attacking then
		return true
	end
	return hit == true and not retreating
end

-- Is the bot alone? No other of ours at the tower (othersPresent) and none grouped with it (grouped counts the bot):
-- a group walking in reads present=0 grouped=4 (game 115 t=1298) and is not alone.
function TeamGroupRules.Lone(othersPresent, grouped)
	return (othersPresent or 0) == 0 and (grouped or 1) <= 1
end

-- The enemy count the lane rules use: the heroes in sight, or the fog count (enemies seen in the last FOG_COUNT_SEEN
-- seconds that could reach the tower) when it is higher. For every bot since game 122, not only a lone one (game 122
-- t=1897: Huskar, Keeper of the Light and Templar Assassin, present=3 grouped=3, went in at the Dire top T2 on three
-- heroes in sight, 4s after five killed Dazzle there, t=1893 `death ... enemies=5`). Caveat from that case: two of the
-- five (Techies, Viper) had teleported home by then, so it was 3 against 3, lost to a team ahead on net worth. The count
-- keeps an enemy where it was last seen for up to FOG_COUNT_SEEN seconds, so it holds a group a few seconds too long
-- against an enemy that left (a teleport) and protects it against one that stepped into the fog. forecast: the
-- forecast's count (ForecastCount, game 212); the largest of the three is used.
function TeamGroupRules.LaneEnemies(visible, fog, forecast)
	return math.max(visible or 0, fog or 0, forecast or 0)
end

-- Which count made LaneEnemies: "seen" (the heroes in sight), "fog" or "forecast" (the larger, fog on a tie).
function TeamGroupRules.LaneSrc(visible, fog, forecast)
	local count = TeamGroupRules.LaneEnemies(visible, fog, forecast)
	if (visible or 0) >= count then
		return "seen"
	end
	if (fog or 0) >= count then
		return "fog"
	end
	return "forecast"
end

-- A real power=no holds POWER_NO_SECONDS after the last one (game 212). lastNoAt: when the last weaker read came (nil:
-- none). Returns held (weaker now, or within POWER_NO_SECONDS of the last) and the new lastNoAt.
function TeamGroupRules.PowerNoHeld(lastNoAt, weaker, now)
	if weaker then
		return true, now
	end
	if lastNoAt ~= nil and now - lastNoAt <= TeamGroupRules.POWER_NO_SECONDS then
		return true, lastNoAt
	end
	return false, lastNoAt
end

-- PowerNoHeld on the bot, per lane: bot._lanePowerNo = { at, lane, held } (held: kept on by an earlier read, for the
-- lane-hold line's power_src=held). Returns the weaker to give LaneDecision.
function TeamGroupRules.PowerNo(bot, weaker, lane)
	local state = bot._lanePowerNo
	if state == nil then
		state = {}
		bot._lanePowerNo = state
	end
	if state.lane ~= lane then
		state.at, state.lane = nil, lane
	end
	local held, at = TeamGroupRules.PowerNoHeld(state.at, weaker == true, DotaTime())
	state.at, state.held = at, held and weaker ~= true
	return held
end

-- The forecast's count at a tower (FORECAST_RADIUS, FORECAST_SEEN): enemies = the danger map's entries { x =, y =,
-- unseen = seconds since seen, at the last-seen spot }, x / y the tower.
function TeamGroupRules.ForecastCount(enemies, x, y)
	local count, radius2 = 0, TeamGroupRules.FORECAST_RADIUS * TeamGroupRules.FORECAST_RADIUS
	for _, e in ipairs(enemies or {}) do
		local dx, dy = (e.x or 0) - (x or 0), (e.y or 0) - (y or 0)
		if (e.unseen or 0) <= TeamGroupRules.FORECAST_SEEN and dx * dx + dy * dy <= radius2 then
			count = count + 1
		end
	end
	return count
end

-- The enemy power of a read that counted fewer enemy heroes than the tower count (game 213 fix): its enemyRaw plus, for
-- each enemy counted at the tower but not in the read, the average of those it saw, or our average hero (allyRaw /
-- allies, the tower's share included) when it saw none: a guess, as the team board's EnemyPower (#466). counted: the
-- enemies at the tower (LaneEnemies). Returns the estimate and the unseen count (0: the read saw them all).
function TeamGroupRules.UnseenEnemyRaw(read, counted)
	read = read or {}
	local seen, enemyRaw = read.enemies or 0, read.enemyRaw or 0
	local unseen = math.max(0, (counted or 0) - seen)
	if unseen == 0 then
		return enemyRaw, 0
	end
	-- A blind read with as many of ours as counted gives allyRaw back (a tie, within EST_TIE of rounding).
	if seen >= 1 and enemyRaw > 0 then
		return enemyRaw + enemyRaw * unseen / seen, unseen
	end
	return enemyRaw + (read.allyRaw or 0) * unseen / math.max(1, read.allies or 1), unseen
end

-- Does the lane read the fight at the tower as ours? s = {
--   present     our heroes at the tower (the bot included)
--   enemies     the enemy heroes at the tower (LaneEnemies: in sight, or seen there in the last FOG_COUNT_SEEN s)
--   ancientLow  our Ancient is under half
--   power       Fu.WeAreStronger(bot, 2500)
--   read        its raws (bot._weAreStrongerRead): enemies = enemy heroes it counted, enemyRaw = their power
-- }
-- Returns stronger, src, the power read as used, weaker and estRaw: src is count (present >= enemies), ancient, power,
-- power-blind (a power read that counted no enemy hero while enemies are at the tower: Fu.WeAreStronger counts only the
-- enemies in sight around the bot, not the tower; game 122: 40 of 64 lane-initiate lines had stronger_src=power
-- raw_enemies=0) or no; power is "yes", "no", "blind" or "blind-partial". With 3+ enemies at the tower this changes only
-- labels (LaneDecision's "stronger" needs as many grouped as "allies-grouped" does); it decides with 1-2 there (the old
-- rules: walk in or step back).
-- weaker (game 212): the power read is false and saw the enemies (read.enemies >= 1 and enemyRaw > 0, with enemies at
-- the tower): a real "no", not one that counted nobody. LaneDecision holds on it against BIG_PUSH_ENEMIES or more.
-- A read that counted fewer than BIG_PUSH_ENEMIES or more at the tower (game 213 fix): its enemy side is UnseenEnemyRaw
-- (estRaw, nil otherwise). Not above allyRaw: weaker, and power "blind-partial" (it saw some) or "blind" (none). Above:
-- a yes stays a yes (it saw some), a blind read stays blind and not weaker. Against 4+ a weaker read also beats the head
-- count (present >= enemies), so src is "power-blind" or "no", not "count". Game 213 (build 437cde2): t=2067-2068, top
-- T1, enemies=5: Primal Beast and Puck initiated on `stronger_src=power power=yes allyRaw=852 enemyRaw=226
-- raw_enemies=1 raw_r=1600` (est 1130); t=1427, mid T2, four at 4v4 on `stronger_src=count power=blind allyRaw=661
-- raw_allies=4 raw_enemies=0` (est 661), held on `power=no allyRaw=692 enemyRaw=843 raw_enemies=4` at t=1430. Both
-- fights lost three or four of ours. A read with no ally side (allyRaw 0, no read) is left as before.
function TeamGroupRules.LaneStronger(s)
	local enemies = s.enemies or 0
	local power = s.power == true
	local read = s.read or {}
	local blind = false
	if power and enemies >= 1 then
		blind = (read.enemies or 0) < 1 or (read.enemyRaw or 0) <= 0
	end
	local powerTag = blind and "blind" or (power and "yes" or "no")
	local weaker = false
	if s.power == false and enemies >= 1 then
		weaker = (read.enemies or 0) >= 1 and (read.enemyRaw or 0) > 0
	end
	local estRaw = nil
	if enemies >= TeamGroupRules.BIG_PUSH_ENEMIES and (read.allyRaw or 0) > 0 then
		local est, unseen = TeamGroupRules.UnseenEnemyRaw(read, enemies)
		if unseen > 0 then
			estRaw = est
			if read.allyRaw <= est + TeamGroupRules.EST_TIE then
				weaker = true
				if (read.enemies or 0) < 1 or (read.enemyRaw or 0) <= 0 then
					blind, powerTag = true, "blind"
				elseif power then
					blind, powerTag = true, "blind-partial"
				end
			end
		end
	end
	local headCount = (s.present or 0) >= enemies
	if headCount and not (weaker and enemies >= TeamGroupRules.BIG_PUSH_ENEMIES) then
		return true, "count", powerTag, weaker, estRaw
	end
	if s.ancientLow then
		return true, "ancient", powerTag, weaker, estRaw
	end
	if power and not blind then
		return true, "power", powerTag, weaker, estRaw
	end
	return false, blind and "power-blind" or "no", powerTag, weaker, estRaw
end

-- The fog guard (no enemy hero in sight at the tower): on for a lone bot while FOG_ENEMIES or more could reach it.
function TeamGroupRules.FogGuard(lone, fog)
	return lone == true and (fog or 0) >= TeamGroupRules.FOG_ENEMIES
end

-- May a fog-guarded bot hit this creep? Only one at most FOG_CREEP_FRONT in front of the tower (distances to our
-- fountain).
function TeamGroupRules.FogCreepOk(creepToFountain, towerToFountain)
	return creepToFountain ~= nil
		and towerToFountain ~= nil
		and creepToFountain <= towerToFountain + TeamGroupRules.FOG_CREEP_FRONT
end

-- How far a holding bot may chip from, given its attack range.
function TeamGroupRules.ChipReach(attackRange)
	return math.max(TeamGroupRules.CHIP_REACH, (attackRange or 0) + TeamGroupRules.CHIP_BUFFER)
end

-- The one enemy to chip: the nearest of entries { unit = handle, dist = number } within reach (the one nearest to us
-- is the one that stands away from its group; the rest stay out of reach). nil when none is within reach.
function TeamGroupRules.ChipTarget(entries, reach)
	local best = nil
	for _, entry in ipairs(entries or {}) do
		if entry.dist ~= nil and entry.dist <= reach and (best == nil or entry.dist < best.dist) then
			best = entry
		end
	end
	return best
end

-- How far behind the tower a holding bot waits, for the hold's why.
function TeamGroupRules.HoldBehind(why)
	if why == "far-hold" or why == "tower-falling-outnumbered" or why == "power-no" then
		return TeamGroupRules.FAR_HOLD_BEHIND
	end
	return TeamGroupRules.HOLD_BEHIND
end

-- Is a bot behind its tower (on the fountain side)? Distances to our fountain, of the bot and of the tower.
function TeamGroupRules.IsBehind(botToFountain, towerToFountain)
	return botToFountain ~= nil and towerToFountain ~= nil and botToFountain <= towerToFountain
end

-- What a holding bot does about a chip target (maintainer, 2026-12-05: "chipping when defending must be in safe
-- distance. he could just cast skill area and walk back waiting other backups"). s = {
--   behind      the bot is behind the tower (IsBehind)
--   toHold      the bot's distance to its hold point
--   targetDist  the bot's distance to the chip target
--   attackRange the bot's attack range
-- }
-- Returns act, why: "back" (in front of the tower, or off its hold point: walk to the hold point; its spell rules may
-- still cast), "attack" (behind the tower, at the hold point, the target already in attack range: a right-click with no
-- step toward it), or "hold" (stand at the hold point and let the spell rules cast; the target is out of attack range).
-- Re-asked every think, so an attack order never turns into a chase: the target leaving attack range, or the bot
-- leaving its hold point, sends it back.
function TeamGroupRules.ChipAct(s)
	if not s.behind then
		return "back", "front"
	end
	if (s.toHold or 0) > TeamGroupRules.CHIP_LEASH then
		return "back", "off-hold"
	end
	if s.targetDist ~= nil and s.attackRange ~= nil and s.targetDist <= s.attackRange then
		return "attack", "in-range"
	end
	return "hold", "out-of-range"
end

-- Is a bot in front of its tower by more than FRONT_MARGIN (further from our fountain than the tower)?
function TeamGroupRules.IsInFront(botToFountain, towerToFountain)
	return botToFountain ~= nil
		and towerToFountain ~= nil
		and botToFountain > towerToFountain + TeamGroupRules.FRONT_MARGIN
end

local function distance2d(a, b)
	return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
end

-- Distance from point p to the segment a-b (x / y only).
local function segmentDistance(a, b, p)
	local dx, dy = b.x - a.x, b.y - a.y
	local lengthSq = dx * dx + dy * dy
	local t = 0
	if lengthSq > 0 then
		t = math.max(0, math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSq))
	end
	return math.sqrt((a.x + t * dx - p.x) ^ 2 + (a.y + t * dy - p.y) ^ 2)
end

-- Enemy heroes (positions) that block the walk a-b: it passes one closer than ROUTE_RADIUS and closer than the end
-- point b is to it (less ROUTE_SLACK). The end point's own closeness does not block: a hold point 700 behind a tower
-- is 700 from the heroes at the tower, and a walk from the fountain side reaches it without passing nearer.
function TeamGroupRules.WalkBlockers(a, b, enemies, radius)
	radius = radius or TeamGroupRules.ROUTE_RADIUS
	local n = 0
	for _, enemy in ipairs(enemies or {}) do
		local limit = math.min(radius, distance2d(b, enemy) - TeamGroupRules.ROUTE_SLACK)
		if limit > 0 and segmentDistance(a, b, enemy) < limit then
			n = n + 1
		end
	end
	return n
end

-- How a bot walks to point to (behind a tower) with enemy heroes at it. Positions are tables with x / y (a Vector
-- works). enemies = the heroes' positions, center = their centre, fountain = our fountain.
-- Returns route, waypoint, blockedBy, angle:
--   "direct"     the straight walk is clear (waypoint nil)
--   "behind"     through the waypoint ROUTE_SIDE from the centre, the one nearest our fountain side (smallest angle,
--                then the shortest walk) that the bot reaches without passing an enemy hero; asked again as the bot
--                walks, so a front-side bot goes round the group in one or two waypoints
--   "stand-off"  no clear waypoint: keep ROUTE_SIDE from the centre on the bot's own side (stay when already further)
-- blockedBy = enemy heroes on the straight walk; angle = the waypoint's angle from the fountain direction (degrees).
function TeamGroupRules.WalkRoute(from, to, enemies, center, fountain, radius)
	local blockedBy = TeamGroupRules.WalkBlockers(from, to, enemies, radius)
	if blockedBy == 0 then
		return "direct", nil, 0, nil
	end
	local ux, uy = fountain.x - center.x, fountain.y - center.y
	local length = math.sqrt(ux * ux + uy * uy)
	if length > 0 then
		ux, uy = ux / length, uy / length
	else
		ux, uy = 1, 0
	end
	local side = TeamGroupRules.ROUTE_SIDE
	local best, bestAngle, bestLength = nil, nil, nil
	for _, angle in ipairs(TeamGroupRules.ROUTE_ANGLES) do
		for _, sign in ipairs({ 1, -1 }) do
			local r = math.rad(angle * sign)
			local dx, dy = ux * math.cos(r) - uy * math.sin(r), ux * math.sin(r) + uy * math.cos(r)
			local waypoint = { x = center.x + dx * side, y = center.y + dy * side }
			if TeamGroupRules.WalkBlockers(from, waypoint, enemies, radius) == 0 then
				local walk = distance2d(from, waypoint) + distance2d(waypoint, to)
				if best == nil or angle < bestAngle or (angle == bestAngle and walk < bestLength) then
					best, bestAngle, bestLength = waypoint, angle, walk
				end
			end
		end
	end
	if best ~= nil then
		return "behind", best, blockedBy, bestAngle
	end
	local away = distance2d(from, center)
	if away >= side then
		return "stand-off", { x = from.x, y = from.y }, blockedBy, nil
	end
	local ax, ay = from.x - center.x, from.y - center.y
	if away > 0 then
		ax, ay = ax / away, ay / away
	else
		ax, ay = ux, uy
	end
	return "stand-off", { x = center.x + ax * side, y = center.y + ay * side }, blockedBy, nil
end

-- Is an enemy this far from a holding bot too close to stand and chip?
function TeamGroupRules.IsPressed(nearestEnemyDist)
	return nearestEnemyDist ~= nil and nearestEnemyDist < TeamGroupRules.DANGER_RADIUS
end

-- The weight of one hero in the team push lane's cost (push.lua WhichLaneToPush). A support's lane counts less (x1.5
-- cost); a core counts the same for a human and a bot. Before #303 a human core's cost was x0.2, so the team push
-- lane was wherever the human stood and the bots walked there one by one.
function TeamGroupRules.LaneCostWeight(isCore)
	if isCore then
		return 1
	end
	return 1.5
end

-- Do the cohesion boosts of push.lua (the 8s lane lock, the push floors, the supports following a lane, the push
-- after a defend) apply to this team? They did only when no human played on either team. Now they apply to every team
-- with at least one bot, a human or not. botCount = bots on the team.
function TeamGroupRules.CohesionBoosts(botCount)
	return (botCount or 0) >= 1
end

local function formatValue(value)
	if type(value) == "number" then
		if value == math.floor(value) then
			return string.format("%d", value)
		end
		return string.format("%.2f", value)
	end
	return tostring(value)
end

-- One decision line: [SHy-DEFEND] t=<s> <hero> lane-<kind> key=value ... (fields = { { key, value }, ... }).
-- kind: hold, chip, initiate (a decision) or count (a human changed a count).
function TeamGroupRules.Format(now, hero, kind, fields)
	local parts = {}
	for _, field in ipairs(fields or {}) do
		parts[#parts + 1] = field[1] .. "=" .. formatValue(field[2])
	end
	return string.format("[SHy-DEFEND] t=%.0f %s lane-%s %s", now, hero, kind, table.concat(parts, " "))
end

-- state = { key, at }: print when the key changed or LOG_SECONDS passed. Updates state when it says yes.
function TeamGroupRules.ShouldLog(state, key, now)
	if state.key ~= key or now - (state.at or -999) >= TeamGroupRules.LOG_SECONDS then
		state.key, state.at = key, now
		return true
	end
	return false
end

-- Bot API readers (not tested with the stub).

-- Our alive heroes (not illusions) near a location: how many are present (a human only within PRESENT_RADIUS of it),
-- how many of those are humans, and how many humans are alive but not present. radius limits the bots.
function TeamGroupRules.PresentAllies(location, radius)
	local entries = {}
	if location == nil then
		return 0, 0, 0
	end
	for i = 1, #GetTeamPlayers(GetTeam()) do
		local member = GetTeamMember(i)
		if member ~= nil and member:IsAlive() and not member:IsIllusion() then
			entries[#entries + 1] = { human = not member:IsBot(), dist = GetUnitToLocationDistance(member, location) }
		end
	end
	return TeamGroupRules.Count(entries, radius)
end

-- The heroes of a list (already within some radius of location) without the humans who are not present there.
function TeamGroupRules.PresentList(heroes, location)
	local kept = {}
	for _, hero in ipairs(heroes or {}) do
		local human = hero.IsBot ~= nil and not hero:IsBot()
		if not human or TeamGroupRules.IsPresent(true, GetUnitToLocationDistance(hero, location)) then
			kept[#kept + 1] = hero
		end
	end
	return kept
end

-- The others of allies (our heroes at the tower, our team members) already in the fight there (IsEngaged), live game
-- 138. Returns the count, the enemy hero to join on (an engaged ally's attack target, else the enemy of enemies nearest
-- that ally; of those, the one nearest the bot; nil when none) and the engaged ally nearest the bot (nil when none).
-- isValidHero checks every enemy handle read (defend.lua passes Fu.IsValidHero). The attack target works on an ally's
-- handle, a human's too (docs/BOT_API_RUNTIME.md); WasRecentlyDamagedByAnyHero is read on the ally's own handle (on an
-- enemy's handle the by-hero read never reads true, same doc).
function TeamGroupRules.EngagedAllies(bot, allies, enemies, isValidHero)
	local count, target, targetDist, nearAlly, nearAllyDist = 0, nil, math.huge, nil, math.huge
	local team, now = GetTeam(), DotaTime()
	for _, ally in ipairs(allies or {}) do
		if ally ~= bot and ally ~= nil and not ally:IsNull() and ally:IsAlive() then
			local attackTarget = ally:GetAttackTarget()
			local attacking = isValidHero(attackTarget) and attackTarget:GetTeam() ~= team
			local isBot = ally:IsBot()
			local retreating = isBot and ally:GetActiveMode() == BOT_MODE_RETREAT
			local chipState = ally._laneChipState
			local holding = chipState ~= nil and now <= (chipState.untilTime or -999)
			local hit = ally:WasRecentlyDamagedByAnyHero(TeamGroupRules.ENGAGED_SECONDS)
			if TeamGroupRules.IsEngaged(attacking, hit, retreating, holding) then
				count = count + 1
				local allyDist = GetUnitToUnitDistance(bot, ally)
				if allyDist < nearAllyDist then
					nearAlly, nearAllyDist = ally, allyDist
				end
				local foe = attacking and attackTarget or nil
				if foe == nil then
					local foeDist = math.huge
					for _, enemy in ipairs(enemies or {}) do
						if isValidHero(enemy) then
							local d = GetUnitToUnitDistance(ally, enemy)
							if d < foeDist then
								foe, foeDist = enemy, d
							end
						end
					end
				end
				if foe ~= nil then
					local d = GetUnitToUnitDistance(bot, foe)
					if d < targetDist then
						target, targetDist = foe, d
					end
				end
			end
		end
	end
	return count, target, nearAlly
end

-- Print one decision line for the bot, at most every LOG_SECONDS per kind while its why does not change. stateKey
-- (default kind) keeps a separate throttle, e.g. one per lane-chip act, so acts that alternate still print once per 5s.
function TeamGroupRules.Log(bot, kind, why, fields, stateKey)
	local key = stateKey or kind
	bot._teamGroupLog = bot._teamGroupLog or {}
	bot._teamGroupLog[key] = bot._teamGroupLog[key] or {}
	if not TeamGroupRules.ShouldLog(bot._teamGroupLog[key], why, DotaTime()) then
		return
	end
	local hero = string.gsub(bot:GetUnitName(), "npc_dota_hero_", "")
	pcall(print, TeamGroupRules.Format(DotaTime(), hero, kind, fields))
end

-- A holding bot's own spell rules cast while it holds (defend.lua's Think returns while the bot casts): log it as
-- lane-chip act=cast. bot._laneChipState = { untilTime, lane, pos } is set by LaneGroupHold while it holds.
function TeamGroupRules.LogChipCast(bot)
	local state = bot._laneChipState
	if state == nil or DotaTime() > (state.untilTime or -999) or not bot:IsCastingAbility() then
		return
	end
	local ability = bot:GetCurrentActiveAbility()
	TeamGroupRules.Log(bot, "chip", "cast", {
		{ "act", "cast" },
		{ "lane", tostring(state.lane) },
		{ "ability", ability ~= nil and ability:GetName() or "-" },
		{ "pos", tostring(state.pos) },
		{ "why", "spell-rules" },
	}, "chip:cast")
end

-- The team's lead from the strength push's last compare (bots/lib/systems/strength_push.lua, State(team).lead): nwPct
-- (net worth (ours - theirs) / theirs, nil when unknown) and lvlLead (average level difference); nil, nil before the
-- first compare. Required lazily, as push.lua does, so this module loads without it.
function TeamGroupRules.TeamLead()
	local ok, StrengthPush = pcall(require, GetScriptDirectory() .. "/lib/systems/strength_push")
	if not ok or type(StrengthPush) ~= "table" or StrengthPush.State == nil then
		return nil, nil
	end
	local lead = StrengthPush.State(GetTeam()).lead
	if lead == nil then
		return nil, nil
	end
	return lead.nwPct, lead.lvlLead
end

local function rounded(value)
	if type(value) ~= "number" then
		return "-"
	end
	return math.floor(value + 0.5)
end

-- The estimate of a read that counted fewer than the 4+ at the tower (LaneStronger's estRaw, game 213 fix), appended to a
-- lane-initiate or lane-hold line: unseen= (enemies at the tower the read did not count) and estRaw=. Nothing when estRaw
-- is nil (the read saw them all, or fewer than BIG_PUSH_ENEMIES at the tower).
function TeamGroupRules.AppendEstimate(fields, enemies, read, estRaw)
	if estRaw == nil then
		return fields
	end
	fields[#fields + 1] = { "unseen", math.max(0, (enemies or 0) - ((read or {}).enemies or 0)) }
	fields[#fields + 1] = { "estRaw", rounded(estRaw) }
	return fields
end

-- The inputs behind a lane initiate, appended to its log fields (#303, game 120: 19 "stronger" initiates, 6-7 ended with
-- the initiator dead within 15s, and the line did not say what made the read). src is what made "stronger" true in
-- defend.lua (LaneStronger): count (present >= enemies at the tower), ancient (our Ancient under half), power
-- (Fu.WeAreStronger), power-blind or no. power is the Fu.WeAreStronger(bot, 2500) read as used (yes, no or blind) and
-- read its raws (bot._weAreStrongerRead): allyRaw / enemyRaw, the heroes it counted (raw_allies / raw_enemies; enemies
-- only while seen) and raw_r, the radius of that read (the answer is cached for 0.5s whatever the radius, so a 1600
-- read can stand in). nwLead / lvlLead: the team's lead (TeamLead). short: grouped
-- allies missing to the uncommitted need (Short; 0 or less = enough). estRaw (LaneStronger's 5th value, game 213 fix):
-- when the read counted fewer than the 4+ at the tower, its estimate of their power and unseen= (enemies - raw_enemies).
function TeamGroupRules.AppendInitiateRead(fields, enemies, grouped, src, power, read, estRaw)
	fields[#fields + 1] = { "short", TeamGroupRules.Short(enemies, grouped) }
	fields[#fields + 1] = { "stronger_src", src or "no" }
	fields[#fields + 1] = { "power", type(power) == "string" and power or (power == true and "yes" or "no") }
	read = read or {}
	fields[#fields + 1] = { "allyRaw", rounded(read.allyRaw) }
	fields[#fields + 1] = { "enemyRaw", rounded(read.enemyRaw) }
	fields[#fields + 1] = { "raw_allies", read.allies or "-" }
	fields[#fields + 1] = { "raw_enemies", read.enemies or "-" }
	fields[#fields + 1] = { "raw_r", read.radius or "-" }
	local nwPct, lvlLead = TeamGroupRules.TeamLead()
	fields[#fields + 1] = { "nwLead", nwPct ~= nil and string.format("%.2f", nwPct) or "-" }
	fields[#fields + 1] = { "lvlLead", lvlLead ~= nil and string.format("%.1f", lvlLead) or "-" }
	TeamGroupRules.AppendEstimate(fields, enemies, read, estRaw)
	return fields
end

return TeamGroupRules
