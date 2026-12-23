-- Each bot's Madstone estimate (#116; rules and sources: madstone_rules.lua). State on the bot: bot._madstone =
-- { est, held, open, readAt }. Read by the farm's camp pick (Site.GetBestNeutralCamp) and lane-over-camp choice
-- (mode_farm_generic.lua FarmMode.LaneOverCamp), counted up by the farm's camp clear (FarmMode.MadstoneClear).
--
-- Log: [SHy-NEUTRAL] t= <hero> madstone-est est= tier= open= need= why=clear|craft|open, on each change.
-- why=craft also prints estBefore= and cost= (the estimate when the engine handed out the item, against the tier's
-- cost), so a review can tell how low the estimate runs (the random-ally shares it never sees).
local GameValues = require(GetScriptDirectory() .. "/lib/data/game_values")
local MadstoneRules = require(GetScriptDirectory() .. "/lib/systems/madstone_rules")

local Madstone = {}

-- The neutral slot (Item.GetInUseNeutralItemLevel reads the same slot).
Madstone.NEUTRAL_SLOT = 16
-- The slot is read at most this often (seconds).
Madstone.READ_EVERY = 1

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

-- Reads the slot (at most every READ_EVERY s) and the open tier; a higher tier than before means the engine crafted.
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
		local before = s.est
		s.est = MadstoneRules.AfterCraft(s.est, held, GameValues.NeutralTier)
		s.held = held
		local tier = GameValues.NeutralTier[held]
		Log(bot, s, "craft", string.format(" estBefore=%d cost=%d", before, tier ~= nil and tier.craft_cost or -1))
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

-- The Madstone the bot still needs for the open tier: need, cost (cost nil when it needs none).
function Madstone.Need(bot)
	local s = Madstone.Refresh(bot)
	local need, _, cost = MadstoneRules.Need(DotaTime(), s.held, s.est, GameValues.NeutralTier)
	return need, cost
end

-- The bot cleared a camp of campType itself.
function Madstone.OnClear(bot, campType)
	local s = Madstone.Refresh(bot)
	s.est = MadstoneRules.AfterClear(s.est, campType)
	Log(bot, s, "clear", " camp=" .. tostring(campType))
end

return Madstone
