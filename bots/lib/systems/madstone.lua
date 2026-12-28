-- Each bot's Madstone estimate (#116; rules and sources: madstone_rules.lua). State on the bot: bot._madstone =
-- { est, held, open, readAt, bundleAt, clearAt, craftTier }. Read by the farm's camp pick (Site.GetBestNeutralCamp)
-- and lane-over-camp choice (mode_farm_generic.lua FarmMode.LaneOverCamp). Counted up by the bundles the bot takes
-- (the bundle watcher in item_purchase_generic.lua, Madstone.OnBundle) and by the farm's camp clear
-- (FarmMode.MadstoneClear), one count per camp (MadstoneRules.Credit).
--
-- Log: [SHy-NEUTRAL] t= <hero> madstone-est est= tier= open= need= why=bundle|clear|craft|open|back|skip, on each
-- change. why=bundle / clear print camp=; why=craft also prints estBefore= and cost= (the estimate when the engine
-- handed out the item, against the tier's cost), so a review can tell how low the estimate runs (the random-ally
-- shares it never sees). why=back: a counted bundle came back into the dropped-item list (gain taken back). why=skip
-- kind=bundle|clear skip=merged: the other kind already counted that camp.
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
local MadstoneRules = require(GetScriptDirectory() .. "/lib/systems/madstone_rules")

local Madstone = {}

-- The neutral slot (Item.GetInUseNeutralItemLevel reads the same slot).
Madstone.NEUTRAL_SLOT = 16
-- The slot is read at most this often (seconds).
Madstone.READ_EVERY = 1
-- How long a bundle lies on the ground (items.txt item_madstone_bundle die_time).
Madstone.BUNDLE_DIE_TIME = GameValues.Item.item_madstone_bundle.die_time

local function HeroName(bot)
	return (string.gsub(bot:GetUnitName(), "npc_dota_hero_", ""))
end

local function State(bot)
	local s = bot._madstone
	if s == nil then
		s = { est = 0, held = nil, open = nil, readAt = -math.huge }
		bot._madstone = s
	end
	return s
end

local function Log(bot, s, why, extra)
	local need = MadstoneRules.Need(DotaTime(), s.held, s.est, GameValues.NeutralTier)
	pcall(
		print,
		string.format(
			"[SHy-NEUTRAL] t=%.0f %s madstone-est est=%d tier=%d open=%d need=%d why=%s%s",
			DotaTime(),
			HeroName(bot),
			s.est,
			s.held or 0,
			s.open or 0,
			need,
			why,
			extra or ""
		)
	)
end

-- The tier of the item in the bot's neutral slot (0: none or not a listed trinket).
local function HeldTier(bot)
	local item = bot:GetItemInSlot(Madstone.NEUTRAL_SLOT)
	if item == nil or item:IsNull() then
		return 0
	end
	return GameValues.NeutralItemTier[item:GetName()] or 0
end

-- Every camp on the map as { x, y, type } (spawners do not move; shared by every bot).
local camps = nil
local function Camps()
	if camps == nil or #camps == 0 then
		camps = {}
		for _, spawner in pairs(GetNeutralSpawners() or {}) do
			if spawner ~= nil and spawner.location ~= nil then
				camps[#camps + 1] = { x = spawner.location.x, y = spawner.location.y, type = spawner.type }
			end
		end
	end
	return camps
end

-- Reads the slot (at most every READ_EVERY s) and the open tier. A higher tier than before means the engine crafted:
-- held (MadstoneRules.NoteCraft) until Madstone.OnScan settles it.
function Madstone.Refresh(bot)
	local s = State(bot)
	local now = DotaTime()
	if now - s.readAt < Madstone.READ_EVERY then
		return s
	end
	s.readAt = now
	local held = HeldTier(bot)
	if s.held == nil then
		s.held = held
	elseif held > s.held then
		MadstoneRules.NoteCraft(s, held)
		s.held = held
	elseif held < s.held then
		-- An item given away or dropped: follow the slot, no Madstone change.
		s.held = held
	end
	local open = MadstoneRules.OpenTier(now, GameValues.NeutralTier)
	if s.open ~= nil and open ~= s.open and open > (s.held or 0) then
		s.open = open
		Log(bot, s, "open")
	end
	s.open = open
	return s
end

-- The bundle watcher's scan (once a second, after it counted the bundles that went): reads the slot, then takes the
-- cost of a craft off (after the bundle that paid for it).
function Madstone.OnScan(bot)
	local s = Madstone.Refresh(bot)
	local before, cost = MadstoneRules.SettleCraft(s, GameValues.NeutralTier)
	if before ~= nil then
		Log(bot, s, "craft", string.format(" estBefore=%d cost=%d", before, cost))
	end
end

-- The Madstone the bot still needs for the open tier: need, cost (cost nil when it needs none).
function Madstone.Need(bot)
	local s = Madstone.Refresh(bot)
	local need, _, cost = MadstoneRules.Need(DotaTime(), s.held, s.est, GameValues.NeutralTier)
	return need, cost
end

-- The bot took a bundle at (x, y). Returns the Madstone counted (0: that camp was counted by a farm clear already),
-- for Madstone.OnBundleBack.
function Madstone.OnBundle(bot, x, y)
	local s = Madstone.Refresh(bot)
	local campType = MadstoneRules.CampTypeAt(Camps(), x, y)
	local gain = MadstoneRules.Credit(s, "bundle", DotaTime(), campType)
	if gain > 0 then
		Log(bot, s, "bundle", string.format(" camp=%s at=%.0f,%.0f", campType or "none", x, y))
	else
		Log(bot, s, "skip", string.format(" kind=bundle skip=merged camp=%s at=%.0f,%.0f", campType or "none", x, y))
	end
	return gain
end

-- A bundle counted at `at` with `gain` came back into the dropped-item list: it was not taken.
function Madstone.OnBundleBack(bot, gain, at)
	local s = Madstone.Refresh(bot)
	if (gain or 0) <= 0 then
		return
	end
	MadstoneRules.Uncredit(s, gain, at)
	Log(bot, s, "back", string.format(" gain=%d", gain))
end

-- The bot cleared a camp of campType itself (farm mode).
function Madstone.OnClear(bot, campType)
	local s = Madstone.Refresh(bot)
	if MadstoneRules.Credit(s, "clear", DotaTime(), campType) > 0 then
		Log(bot, s, "clear", " camp=" .. tostring(campType))
	else
		Log(bot, s, "skip", " kind=clear skip=merged camp=" .. tostring(campType))
	end
end

return Madstone
