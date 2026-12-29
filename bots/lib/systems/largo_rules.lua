-- Pure rules for Largo (#198): plain values in and out, so tests/test_largo_rules.lua can check them without the
-- bot API. Game data (Valve datafeed hero_id=155 and the 7.42 npc_dota_hero_largo.txt in pak01_dir.vpk):
-- Amphibian Rhapsody is a toggle (cooldown 1.5, no mana) with rhythm_interval 1 (one beat a second),
-- rhythm_grace_period 0.4, max_stacks of Groovin' 4/5/6 by Rhapsody level since 7.42a (5 before; stack_duration 5:
-- the stacks linger 5s after the song ends), radius 800. The three songs cost 25/35/45 mana and share one 0.2s cooldown (AbilitySharedCooldown "largo_songs").
-- With Scepter (double_song 1) two songs can be strummed on one beat.
local LargoRules = {}

LargoRules.BEAT = 1
LargoRules.GRACE = 0.4
LargoRules.MAX_STACKS = 5
-- The Groovin' cap by Rhapsody level when the ability's max_stacks reads 0: datafeed hero_id=155 (2026-11-26, 7.42a)
-- max_stacks [4,5,6]. Games 081/082 (server 6993) still went 4 -> 5 stacks at level 1; game 083 (server 6996) stopped
-- at 4: 102 level-1 strums read before=4 after=4 hit=miss against the old fixed cap of 5, two misses in a row moved a
-- proven beat (reanchor=yes), the next beat lost a stack and the song went off as silent and came back (t=1657-1722,
-- every 6s; 44 silent toggle-offs, 29 of 61 top-up songs under 5s).
LargoRules.MAX_STACKS_BY_LEVEL = { 4, 5, 6 }
-- The cap for a strum: the ability's own max_stacks when it reads, else the 7.42a value for its level, else MAX_STACKS.
function LargoRules.MaxStacks(readValue, level)
	if readValue ~= nil and readValue > 0 then
		return readValue
	end
	return LargoRules.MAX_STACKS_BY_LEVEL[level or 0] or LargoRules.MAX_STACKS
end
LargoRules.SONG_SHARED_COOLDOWN = 0.2
-- A strum goes out on the first think at or after the beat, never before it, and at most this late. Inside the
-- grace either way: the game data does not say whether the 0.4s grace lies before, after or around the beat.
LargoRules.LATE = 0.25
-- After a strum that gained no Groovin' stack (below the cap), the beat is assumed this far later: three misses walk
-- the phase through a whole beat, so a 0.4s window is found within a few beats wherever it lies.
LargoRules.REANCHOR_SHIFT = 0.3
-- Shifts with no hit at all before the stacks are taken to say nothing (3 x 0.3s: a whole beat swept).
LargoRules.MAX_REANCHORS = 3
-- The song ends after this many beats in a row with no song going out (blocked, or a cast that never happened),
-- and is not started again for NO_CAST_HOLD seconds: Largo is disarmed while it is on.
LargoRules.NO_CAST_BEATS = 3
LargoRules.NO_CAST_HOLD = 20
-- The song ends after this many seconds with no reason to sing (the stacks linger 5s anyway).
LargoRules.TOGGLE_OFF_AFTER = 3
-- Turn the song on only with mana for this many beats of the chosen songs.
LargoRules.TOGGLE_ON_BEATS = 3

-- The beat that is due now, or nil. anchor: a time that is a beat (the toggle-on time, moved by re-anchors);
-- lastBeat: the beat strummed last (the anchor itself at toggle-on, so the first strum is one beat later).
function LargoRules.BeatDue(now, anchor, lastBeat, beat, late)
	beat = beat or LargoRules.BEAT
	late = late or LargoRules.LATE
	if now < anchor then
		return nil
	end
	local index = math.floor((now - anchor) / beat + 1e-6)
	if index < 1 then
		return nil
	end
	local beatTime = anchor + index * beat
	if beatTime <= lastBeat + beat * 0.5 then
		return nil
	end
	if now - beatTime > late then
		return nil
	end
	return beatTime
end

-- What a strum did, from the Groovin' stacks before it and a moment after it:
--   "hit"  the stacks rose;
--   "max"  they were at the cap and stayed there (a hit can't show, and it is not a miss);
--   "miss" anything else.
function LargoRules.StrumResult(before, after, maxStacks)
	maxStacks = maxStacks or LargoRules.MAX_STACKS
	if after > before then
		return "hit"
	end
	if before >= maxStacks and after >= before then
		return "max"
	end
	return "miss"
end

-- The anchor after a strum's result: a miss of a strum that really went out moves the beat later; a hit or a strum
-- that never went out (no mana, a cast that failed) keeps it.
function LargoRules.Reanchor(anchor, result, castWentOut, shift)
	if result == "miss" and castWentOut then
		return anchor + (shift or LargoRules.REANCHOR_SHIFT)
	end
	return anchor
end

-- Whether a miss may move the beat. A beat that has hit (the stacks work) moves only after two on-time misses in a row
-- (game 071: one lost or late order moved a proven beat); before any hit, for MAX_REANCHORS shifts.
function LargoRules.MayReanchor(reanchors, hits, missStreak)
	if hits > 0 then
		return (missStreak or 0) >= 2
	end
	return reanchors < LargoRules.MAX_REANCHORS
end

-- A strum order that has not gone out yet is pushed again while the beat's window lasts (LATE + 0.1s after the beat,
-- inside the 0.4s grace), at most MAX_PUSHES times.
LargoRules.MAX_PUSHES = 6
function LargoRules.ShouldRepush(sinceBeat, attempts)
	return sinceBeat <= LargoRules.LATE + 0.1 and attempts < LargoRules.MAX_PUSHES
end

-- Whether a beat with no song out counts toward the no-cast toggle-off. Not while he runs (game 071: the song went off
-- in a retreat, when the run and heal songs mattered), not for a block by the shared cooldown (a song just went out).
function LargoRules.CountsAsNoCast(castWentOut, blockedWhy, escaping)
	if escaping or castWentOut then
		return false
	end
	return blockedWhy ~= "cooldown"
end

-- Heal thresholds (#198, maintainer game 071): under HEAL_URGENT the heal beats every song; outside a fight it tops
-- the group up while the lowest ally is under TOP_UP_HP or the group misses TOP_UP_STRUMS strums of healing, with
-- TOP_UP_MP mana or more.
LargoRules.HEAL_URGENT = 0.35
LargoRules.TOP_UP_HP = 0.8
LargoRules.TOP_UP_STRUMS = 5
LargoRules.TOP_UP_MP = 0.4
-- Once the song is on (s.singing), the top-up goes on until the group is nearly full: a looser bar than the one that
-- starts it. Game 074: 35 of 74 top-up songs went off as idle within 5s (t=987-990, 1209-1213: held=3.3-3.4, so the
-- reason was gone within about 0.3s of the toggle-on, and the 3s idle tail ended the song). One bar both started and
-- ended the song, so a group just across it flips it: 3 strums missing was 222 HP on two heroes at 30 a strum (t=1146
-- song-change why=top-up lowest=0.88). Which value crossed back in those cases is not logged; the toggle lines now
-- carry lowest= / missing= / mp=. The start bar is now 5 strums; once on, the song heals to 90% / under 2 strums.
LargoRules.TOP_UP_KEEP_HP = 0.9
LargoRules.TOP_UP_KEEP_STRUMS = 2
LargoRules.TOP_UP_KEEP_MP = 0.3
-- After a song ended with no reason (idle) or with no song going out (silent), no new top-up for this long. Games 081
-- and 083: 5 top-up songs started 1.5-2.0s after an idle toggle-off: likely a camp's hit on Largo (083
-- t=1800-1801: lowest 0.98 -> 0.80, healers=1), the fight going on (083 t=1893-1895), allies walking in (081 t=1630,
-- 083 t=3297), mana back over the bar (083 t=982-984). None urgent (the urgent and in-fight heals don't wait), and a
-- wait under the 5s stack_duration keeps the lingering Groovin' stacks (datafeed hero_id=155).
LargoRules.TOP_UP_REST = 3.5

-- The out-of-fight top-up: the lowest ally's HP ratio, the strums the group misses, Largo's mana ratio, whether the
-- song is on already (then the KEEP bars: no on / idle-off loop around one threshold), and the seconds since the last
-- idle or silent toggle-off (nil: none yet).
function LargoRules.TopUpWanted(lowestHp, strumsNeeded, mpRatio, singing, sinceRestOff)
	if not singing and sinceRestOff ~= nil and sinceRestOff < LargoRules.TOP_UP_REST then
		return false
	end
	local hpBar = singing and LargoRules.TOP_UP_KEEP_HP or LargoRules.TOP_UP_HP
	local strumBar = singing and LargoRules.TOP_UP_KEEP_STRUMS or LargoRules.TOP_UP_STRUMS
	local mpBar = singing and LargoRules.TOP_UP_KEEP_MP or LargoRules.TOP_UP_MP
	return mpRatio >= mpBar and (lowestHp < hpBar or strumsNeeded >= strumBar)
end

-- Which songs to play. s (all optional):
--   enemies     enemy heroes inside the song radius (800)
--   fighting    Largo or an ally inside the radius is fighting (going on someone, or a team fight)
--   hurtHp      the lowest HP ratio of a healable ally hero inside the radius (Largo included), 1 when none
--   escaping    Largo or an ally inside the radius runs from enemies that hit it
--   chasing     an ally inside the radius chases a target that is getting away
--   objective   allies inside the radius hit Roshan or a Tormentor
--   double      Scepter: two songs per beat
--   singing     the song is on now (the top-up keeps going on the looser KEEP bars)
--   sinceRestOff seconds since the last idle or silent toggle-off (a new top-up waits TOP_UP_REST)
-- Returns first, second, why ("fight" | "vibes" | "time", second only with double), or nil when there is no reason.
--   Good Vibrations (heal): someone below 30% first of all, below 50% above a fight, below 75% in a fight.
--   Double Time (move speed, slow resistance): an escape, then a chase.
--   Fight Song (burst damage, spell amp, attack magic damage): enemies inside the radius and someone fighting, or
--   Roshan / a Tormentor.
function LargoRules.ChooseSongs(s)
	local scores = {}
	local reasons = {}
	local hurtHp = s.hurtHp or 1
	local enemies = s.enemies or 0
	local function offer(song, score, why)
		if scores[song] == nil or score > scores[song] then
			scores[song] = score
			reasons[song] = why
		end
	end
	-- Good Vibrations by the group's need (game 071 ~26:00: allies at 60-75% got no heal). strumsNeeded: strums to top
	-- the group up (missing HP / (heal per strum x heroes healed)).
	local perStrum = (s.healPerStrum or 0) * math.max(1, s.healCount or 0)
	local strumsNeeded = perStrum > 0 and (s.missing or 0) / perStrum or 0
	local inFight = enemies >= 1 and s.fighting or s.objective
	if hurtHp < LargoRules.HEAL_URGENT then
		-- Someone is about to die: beats the run song too.
		offer("vibes", 3, "hurt")
	elseif inFight then
		if hurtHp < 0.5 then
			offer("vibes", 2.2, "hurt")
		elseif (s.under65 or 0) >= 2 then
			offer("vibes", 2.1, "group-hurt")
		elseif hurtHp < 0.75 then
			offer("vibes", 1.8, "hurt")
		end
	elseif s.escaping then
		if hurtHp < 0.75 then
			offer("vibes", 1.8, "hurt")
		end
	elseif LargoRules.TopUpWanted(hurtHp, strumsNeeded, s.mpRatio or 0, s.singing, s.sinceRestOff) then
		-- After a fight: top the group up while the mana lasts, stop when it is full.
		offer("vibes", 1.5, "top-up")
	end
	if s.escaping then
		offer("time", 2.5, "escape")
	elseif s.chasing then
		offer("time", 1.6, "chase")
	end
	if enemies >= 1 and s.fighting then
		offer("fight", 2, "fight")
	elseif s.objective then
		offer("fight", 1.5, "objective")
	end
	local order = { "vibes", "time", "fight" }
	local first, second
	for _, song in ipairs(order) do
		if scores[song] ~= nil and (first == nil or scores[song] > scores[first]) then
			first = song
		end
	end
	if first == nil then
		return nil, nil, nil
	end
	local why = reasons[first]
	if s.double then
		for _, song in ipairs(order) do
			if song ~= first and scores[song] ~= nil and (second == nil or scores[song] > scores[second]) then
				second = song
			end
		end
		if second ~= nil then
			why = why .. "+" .. reasons[second]
		end
	end
	return first, second, why
end

-- Whether to end the song now: "mana" (not enough mana for one song), "no-cast" (noCastBeats beats in a row with no
-- song going out), "idle" (no reason to sing for holdSeconds), or nil to keep singing.
-- silentFor: seconds he could strum and gave no song order (game 071 23:10: a song on for 6s with nothing played);
-- "silent" after SILENT_AFTER.
LargoRules.SILENT_AFTER = 1.6
function LargoRules.ToggleOffReason(now, lastReasonAt, canAffordSong, holdSeconds, noCastBeats, silentFor)
	if not canAffordSong then
		return "mana"
	end
	if (noCastBeats or 0) >= LargoRules.NO_CAST_BEATS then
		return "no-cast"
	end
	if (silentFor or 0) >= LargoRules.SILENT_AFTER then
		return "silent"
	end
	if now - lastReasonAt >= (holdSeconds or LargoRules.TOGGLE_OFF_AFTER) then
		return "idle"
	end
	return nil
end

-- Whether a toggle order (on or off) may go out now. orderAt: the last toggle order; flipAt: when the song last came
-- on or went off. An order that took (a flip after it) frees the next one after 0.5s. One that did not take yet is not
-- sent again for the toggle's 1.5s cooldown (datafeed hero_id=155): game 073 t=2142-2143, two off orders 1s apart under
-- Winter's Curse, then rhapsody-off and rhapsody-on in one think with no toggle-on order (both orders went through).
LargoRules.TOGGLE_RESEND = 1.5
function LargoRules.ToggleOrderReady(now, orderAt, flipAt)
	local since = now - (orderAt or -math.huge)
	if (flipAt or -math.huge) >= (orderAt or -math.huge) then
		return since >= 0.5
	end
	return since >= LargoRules.TOGGLE_RESEND
end

-- Enough mana to turn the song on: `beats` beats of the chosen songs (songCost each, songsPerBeat per beat).
function LargoRules.CanStartSong(mana, songCost, songsPerBeat, beats)
	return mana >= songCost * (songsPerBeat or 1) * (beats or LargoRules.TOGGLE_ON_BEATS)
end

-- Croak of Genius: on whom (#198, maintainer 2026-11-22). Datafeed hero_id=155: mana_cost_reduction 15%, Croak costs
-- 40, duration 15/20/25/30 against a 25s cooldown (from level 3 the buff lasts the whole cooldown), damage_portion_pct
-- 25-40% reverberated over 5s, "Only applies to damage sources affected by spell amplification" (not attacks); an
-- ally's buff loses duration_reduction 0.5s per mana spend, Largo's own does not. Aghanim's Shard (on the innate
-- Encore: "HasShardUpgrade" "1" under largo_encore in the 7.42 npc_dota_hero_largo.txt; datafeed shard text):
-- "Whenever Largo applies a Unit Target buff to a friendly hero, he also gets the buff. If Largo targets himself, the
-- buff is also applied to the nearest allied hero within the cast range."
-- o: level; hasShard; allyFighting (an ally going on a hero); spellAlly (one of them deals spell damage,
-- IsSpellDamageAlly); selfHasBuff; selfWants (singing, about to sing, or a Lick + Frogstomp combo); alone.
-- Returns "ally" | "self" | nil and why:
--   shard-share  Shard and an ally fighting: the ally (spell damage first), Largo gets it too;
--   ally-nuker   a spell-damage ally going into a fight (never a physical core: the reverb skips attacks);
--   self-upkeep  from level 3, on Largo whenever it is ready (his songs, Lick and Frogstomp are magical);
--   self-mana    levels 1-2: on Largo when he sings, is about to, or starts a combo.
-- Level 3+ with the Shard (maintainer 2026-11-22: "always cast on nearby magic hero or self when mana is high"),
-- first, no fight needed: on a magic hero in cast range (magicAllyNear: MAGIC_KIT magical / pure spells), Largo gets it
-- too; else on Largo with SHARD_UPKEEP_MP mana or more (the nearest ally gets it too). why=shard-upkeep. With less
-- mana the upkeep waits; the fight and song casts below still go.
-- o adds: magicAllyNear, mpRatio.
LargoRules.CROAK_UPKEEP_LEVEL = 3
LargoRules.SHARD_UPKEEP_MP = 0.6
LargoRules.MAGIC_KIT = 2
function LargoRules.CroakTarget(o)
	local shardUpkeep = o.hasShard and (o.level or 0) >= LargoRules.CROAK_UPKEEP_LEVEL
	if shardUpkeep and o.magicAllyNear then
		return "ally", "shard-upkeep"
	end
	if shardUpkeep and not o.selfHasBuff and (o.mpRatio or 0) >= LargoRules.SHARD_UPKEEP_MP then
		return "self", "shard-upkeep"
	end
	if o.hasShard and o.allyFighting then
		return "ally", "shard-share"
	end
	if o.spellAlly and o.allyFighting then
		return "ally", "ally-nuker"
	end
	if o.selfHasBuff then
		return nil, nil
	end
	if (o.level or 0) >= LargoRules.CROAK_UPKEEP_LEVEL and not shardUpkeep then
		return "self", "self-upkeep"
	end
	if o.selfWants then
		return "self", "self-mana"
	end
	return nil, nil
end

-- Whether an ally's damage is mostly spells (the part Croak's reverb takes): its 5s magic estimate against its
-- physical one (GetEstimatedDamageToTarget), or a kit of 2+ magical / pure spells with at least half as much magic.
function LargoRules.IsSpellDamageAlly(magicDamage, physicalDamage, spellKitCount)
	if magicDamage <= 0 then
		return false
	end
	if magicDamage >= physicalDamage then
		return true
	end
	return (spellKitCount or 0) >= 2 and magicDamage >= physicalDamage * 0.5
end

-- Frogstomp as lane harass (#198, game 071). o: mpRatio, manaAfterOk (after the cast still the mana for Lick and
-- Croak, Fu.GetManaThreshold), inEnemyTowerRange (Largo), enemiesNear / alliesNear (heroes within 1200, Largo
-- counted), retreating. Returns ok and, when not ok, the first gate that stops it.
LargoRules.HARASS_MP = 0.8
function LargoRules.LaneStompOk(o)
	if o.retreating then
		return false, "retreating"
	end
	if o.mpRatio < LargoRules.HARASS_MP then
		return false, "mana"
	end
	if not o.manaAfterOk then
		return false, "reserve"
	end
	if o.inEnemyTowerRange then
		return false, "tower"
	end
	if o.enemiesNear > o.alliesNear then
		return false, "outnumbered"
	end
	return true, nil
end

-- Whether a Catchy Lick or Frogstomp is worth ending the song for (game 071, maintainer: "he could turn off ulti and
-- use lick when needed"). reason: the spell rule's why; stacks: Groovin' now (they linger stack_duration 5s after the
-- song, and the toggle has a 1.5s cooldown); count: heroes a stomp catches; alliesNear: other ally heroes within 900.
--   Always: a kill, an ally save, an ally dispel, a channel stopped, a stomp on 3+ heroes.
--   Below BREAK_STACKS stacks only (little to lose): a stomp on 2 heroes, a pull of the enemy into our fight (Largo's
--   chase lick with an ally near, or an engage lick).
LargoRules.BREAK_STACKS = 3
-- songHasReason false: no song is worth playing now (no one hurt, no enemy in the radius, no escape), so any play
-- beats the idle song (game 071 23:10).
function LargoRules.BreakSongFor(reason, stacks, count, alliesNear, songHasReason)
	if reason == nil then
		return false
	end
	if songHasReason == false then
		return true
	end
	if reason == "kill" or reason == "ally-save" or reason == "channel" or string.find(reason, "^ally%-dispel") then
		return true
	end
	local cheap = stacks < LargoRules.BREAK_STACKS
	if reason == "fight-aoe" then
		return (count or 0) >= 3 or (count or 0) >= 2 and cheap
	end
	if reason == "ally-engage" or reason == "chase" and (alliesNear or 0) >= 1 then
		return cheap
	end
	return false
end

-- Catchy Lick pulls an ally pullDistance (375) toward Largo. A dispel lick on an ally that is fighting in range of its
-- target would drag it out of range: only when the debuff already stops it fighting (sleep, stun) or it is not
-- in range of its target anyway. distToTarget nil: no target.
function LargoRules.DispelPullOk(allyFighting, distToTarget, attackRange, pullDistance, debuffStopsFighting)
	if debuffStopsFighting or not allyFighting or distToTarget == nil then
		return true
	end
	-- In range now and out of it after the pull (pulled straight away from the target, the worst case).
	if distToTarget <= attackRange + 100 and distToTarget + pullDistance > attackRange + 100 then
		return false
	end
	return true
end

-- The direction of a dispel lick (pull_distance_ally 375 toward Largo, datafeed hero_id=155; game files: "pulling it
-- back a short distance, applying a basic dispel"). Game 206 61:23: Puck at 15% ran to our fountain ahead of Largo,
-- and a Fatal Bonds dispel licked it back toward the enemies. For an ally that is retreating, or that has an enemy
-- hero nearer to it than to Largo (enemyNearerAlly), the pulled spot may not be nearer to the nearest enemy hero
-- (within DISPEL_ENEMY_RADIUS of the ally) than the ally is now. allyGap / pulledGap: math.huge with no enemy hero
-- seen. In that game no enemy hero was in sight of Puck (puck duel-gap why=none-near enemies=0) while the Fatal Bonds
-- caster chased it, so with no enemy hero seen a retreating ally is not pulled farther from our fountain either
-- (homeDist / pulledHomeDist: the ally's distance to it now and after the pull).
-- Returns ok, why ("pull-toward-enemy" | "pull-from-home").
LargoRules.DISPEL_ENEMY_RADIUS = 1600
function LargoRules.DispelDirectionOk(allyRetreating, enemyNearerAlly, allyGap, pulledGap, homeDist, pulledHomeDist)
	if not allyRetreating and not enemyNearerAlly then
		return true, nil
	end
	if allyGap == math.huge then
		if allyRetreating and homeDist ~= nil and pulledHomeDist ~= nil and pulledHomeDist > homeDist then
			return false, "pull-from-home"
		end
		return true, nil
	end
	if pulledGap < allyGap then
		return false, "pull-toward-enemy"
	end
	return true, nil
end

-- The engage lick (pulls an ally chasing a hero 375 toward Largo, datafeed hero_id=155; with Largo on the line from
-- the ally to its target the pull goes toward the enemy). Live game 61:20 (maintainer: "largo still lick ally closer
-- to the enemy"): t=3676 Puck, Largo and Bloodseeker all hard-retreat (healthy-outnumbered, why=fast-death); t=3681
-- bloodseeker last-will-none ttd=1.34 hp=0.46, then lick-cast target=bloodseeker why=ally-engage, and Bloodseeker
-- back in retreat (desire 0.98) a second later, with Puck fleeing at 18%. o (EngageLickState): meRetreating, allyHp,
-- allyHit (hit by a hero in the last 2s), enemiesNearAlly / alliesNearAlly (heroes within ENGAGE_RADIUS of the ally,
-- the ally and Largo counted), teamBreaking (a bot ally near Largo retreats under ENGAGE_BREAK_HP).
--   engage-retreat      Largo retreats, or the team is breaking off: no one follows the pull up.
--   engage-low-hp       the ally is under ENGAGE_MIN_HP, or under ENGAGE_HIT_HP while heroes hit it: the pull puts it
--                       375 deeper into a fight it then has to win, and at 46% with heroes on it Bloodseeker had 1.3s
--                       to live. 0.5 is the bar the heal song treats as hurt in a fight; 0.6 with hero damage on it
--                       leaves a margin for the burst that comes with it.
--   engage-outnumbered  more enemy heroes than ours around the ally.
-- Returns ok, why.
LargoRules.ENGAGE_RADIUS = 1200
LargoRules.ENGAGE_MIN_HP = 0.5
LargoRules.ENGAGE_HIT_HP = 0.6
LargoRules.ENGAGE_BREAK_HP = 0.3
function LargoRules.EngageLickOk(o)
	if o.meRetreating or o.teamBreaking then
		return false, "engage-retreat"
	end
	local hp = o.allyHp or 1
	if hp < LargoRules.ENGAGE_MIN_HP or o.allyHit and hp < LargoRules.ENGAGE_HIT_HP then
		return false, "engage-low-hp"
	end
	if (o.enemiesNearAlly or 0) > (o.alliesNearAlly or 0) then
		return false, "engage-outnumbered"
	end
	return true, nil
end

-- An engage pull must bring the ally at least ENGAGE_PULL_GAIN closer to its target (gap before minus gap after), so
-- Largo standing to the side or behind doesn't pull a chasing ally back (live game a725c4a ~16:20: Bloodseeker
-- chasing Huskar was licked back and Huskar escaped).
LargoRules.ENGAGE_PULL_GAIN = 100
function LargoRules.EngagePullCloser(gapBefore, gapAfter)
	if type(gapBefore) ~= "number" or type(gapAfter) ~= "number" then
		return false
	end
	return gapBefore - gapAfter >= LargoRules.ENGAGE_PULL_GAIN
end

-- The save lick (pulls a retreating ally pull_distance_ally 375 toward Largo, datafeed hero_id=155). Game 081 35:07
-- (maintainer: "largo licked me to near enemy when i run away"): t=2107 lick-cast target=vengefulspirit why=ally-save
-- on the human, toward enemies. Never on a human (they steer their own escape), not with an enemy hero within
-- SAVE_ENEMY_RADIUS of Largo, and only when the pulled spot is farther from the nearest enemy hero than the ally is now.
-- Returns ok, why ("human" | "enemy-near-me" | "not-safer").
LargoRules.SAVE_ENEMY_RADIUS = 800
function LargoRules.SaveLickOk(isHuman, enemiesNearMe, allyEnemyGap, pulledEnemyGap)
	if isHuman then
		return false, "human"
	end
	if (enemiesNearMe or 0) > 0 then
		return false, "enemy-near-me"
	end
	if pulledEnemyGap <= allyEnemyGap then
		return false, "not-safer"
	end
	return true, nil
end

-- Catchy Lick as a last hit on a lane or neutral creep (#198, maintainer 2026-12-29: "the lick can be used to last hit
-- a creep and heal him for a small amount"). Game files (npc_dota_hero_largo.txt, 2026-12-11): largo_catchy_lick
-- deals 85/170/255/340 magical damage to an enemy unit, costs 80/85/90/95 mana, cooldown 15/12/9/6; a kill gives Largo
-- dispel_hp_regen 2.5/5/7.5/10 HP/s for buff_duration 8s (20/40/60/80 HP; x2.5 with the level-10 talent largo_2 he
-- takes). Lick is his save, so the last hit only goes out when:
--   killDamage >= creepHp     the damage after the creep's magic resistance (GetActualIncomingDamage) kills it;
--   not attackCanKill         his own attack can't take it now (the last-hit mode gets that one for free);
--   no fight                  no team fight, no hero target, not retreating, no hero hit on him or an ally near in 3s;
--   mana - cost >= reserve    reserve = one more Lick (the save) + the ultimate's start (songCost x TOGGLE_ON_BEATS,
--                             0 before he learns it);
--   sinceLast >= cooldown     at most one last-hit Lick per cooldown, also with the two charges of the level-20 talent.
-- o: creepHp, killDamage, attackCanKill, fight, retreating, mana, cost, songReserve, sinceLast, cooldown.
-- Returns ok, why.
function LargoRules.LickReserve(cost, songReserve)
	return (cost or 0) + (songReserve or 0)
end
function LargoRules.LickLastHitOk(o)
	if (o.killDamage or 0) < (o.creepHp or math.huge) then
		return false, "no-kill"
	end
	if o.attackCanKill then
		return false, "attack"
	end
	if o.retreating then
		return false, "retreating"
	end
	if o.fight then
		return false, "fight"
	end
	if (o.sinceLast or math.huge) < (o.cooldown or 0) then
		return false, "cooldown"
	end
	if (o.mana or 0) - (o.cost or 0) < LargoRules.LickReserve(o.cost, o.songReserve) then
		return false, "reserve"
	end
	return true, nil
end

-- Catchy Lick steals a power rune (#198, maintainer 2026-12-29: "largo can lick runes so yes he can steal rune from
-- enemy when needed"). Game files: largo_catchy_lick has DOTA_ABILITY_BEHAVIOR_RUNE_TARGET, tooltip note "Can lick runes
-- to pull them", cast range 700 (+100 talent). The bot API has no cast-on-rune order, so the order is the ability on
-- the rune's spot (GetRuneSpawnLocation). Only when an enemy hero heading for the rune would reach it first (its
-- distance / its move speed below Largo's), the rune is a power rune in cast range, he is not retreating, no hero hit
-- him or an ally near in 3s (he may need the Lick as a save), and the save's mana (LickReserve) stays after the cast.
-- A try waits RUNE_STEAL_HOLD after the last one, and after RUNE_STEAL_FAILS orders that never went out (no cooldown,
-- no mana spent) he stops for the game: the order does not work then.
-- o: runeType, myDist, castRange, myEta, enemyEta (nil: no enemy heading there), retreating, heroHit, mana, cost,
-- songReserve, sinceTry, failures. Returns ok, why.
LargoRules.RUNE_STEAL_HOLD = 3
LargoRules.RUNE_STEAL_FAILS = 3
-- Power rune types (RUNE_DOUBLEDAMAGE 0, HASTE 1, ILLUSION 2, INVISIBILITY 3, REGENERATION 4, ARCANE 6, SHIELD 9;
-- docs/BOT_API_RUNTIME.md): not bounty 5, water 7, wisdom 8.
LargoRules.POWER_RUNE_TYPES = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [6] = true, [9] = true }
function LargoRules.RuneStealOk(o)
	if (o.failures or 0) >= LargoRules.RUNE_STEAL_FAILS then
		return false, "failed"
	end
	if (o.sinceTry or math.huge) < LargoRules.RUNE_STEAL_HOLD then
		return false, "hold"
	end
	if o.runeType == nil or not LargoRules.POWER_RUNE_TYPES[o.runeType] then
		return false, "not-power"
	end
	if (o.myDist or math.huge) > (o.castRange or 0) then
		return false, "range"
	end
	if o.enemyEta == nil then
		return false, "no-enemy"
	end
	if (o.myEta or math.huge) <= o.enemyEta then
		return false, "mine-first"
	end
	if o.retreating then
		return false, "retreating"
	end
	if o.heroHit then
		return false, "save"
	end
	if (o.mana or 0) - (o.cost or 0) < LargoRules.LickReserve(o.cost, o.songReserve) then
		return false, "reserve"
	end
	return true, nil
end

return LargoRules
