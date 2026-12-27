-- Life Stealer inside a creep (#14): one line every EVERY seconds that says how the stay goes. His ability think, his
-- items and his modes stand still in there, and `infest-out` comes only when a stay ends: in game 253 he went into one
-- of our own creeps at t=2640 and nothing was logged for the 186 s until the game was over. The item purchase think is
-- the one that still runs (docs/BOT_API_RUNTIME.md), so it calls this. Log: [SHy-LIFESTEALER] t= life_stealer
-- infest-inside host= kind= secs= hp= hostAlive=yes|no|gone hostHp= moved=<how far the creep is from where he went in>
-- thinks=<of the creep> thinkAgo=<seconds since the last one> tries=<orders to come out>
local InfestWatch = {}

InfestWatch.EVERY = 20

function InfestWatch.Tick(bot)
	local stay = bot._infestStay
	if stay == nil or stay.skillsAt == nil or not bot:IsAlive() then
		return
	end
	local now = DotaTime()
	-- His own ability think stamps skillsAt; it is silent while he is inside.
	local secs = now - stay.skillsAt
	if secs < InfestWatch.EVERY or now < (stay.insideLogAt or -math.huge) then
		return
	end
	stay.insideLogAt = now + InfestWatch.EVERY
	local host = stay.host
	local alive, hostHp, moved = "gone", -1, -1
	if host ~= nil and not host:IsNull() then
		alive = host:IsAlive() and "yes" or "no"
		hostHp = host:GetHealth() / math.max(1, host:GetMaxHealth())
		moved = stay.from ~= nil and GetUnitToLocationDistance(host, stay.from) or -1
	end
	print(
		string.format(
			"[SHy-LIFESTEALER] t=%.0f life_stealer infest-inside host=%s kind=%s secs=%.0f hp=%.2f hostAlive=%s "
				.. "hostHp=%.2f moved=%.0f thinks=%d thinkAgo=%.1f tries=%d",
			now,
			tostring(stay.name),
			tostring(stay.kind),
			secs,
			bot:GetHealth() / math.max(1, bot:GetMaxHealth()),
			alive,
			hostHp,
			moved,
			stay.thinks or 0,
			stay.thinkAt ~= nil and now - stay.thinkAt or -1,
			stay.tries or 0
		)
	)
end

return InfestWatch
