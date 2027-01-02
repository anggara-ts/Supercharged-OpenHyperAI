#!/usr/bin/env node
// Game values for the bots, generated from the game files (#535): tower stats by tier and every hero ability's cast
// range and radius/range values per level, written to bots/lib/data/game_values.lua.
//
//   node tools/game-values.js [<game-data folder>]           write bots/lib/data/game_values.lua
//   node tools/game-values.js --check [<game-data folder>]   compare the file and the code's citing comments
//                                                            with the game files; exit 1 on a difference
//
// <game-data folder> is a copy extracted by tools/vpk-extract.js (local/game-data/<date>, holding scripts/npc/...).
// Without one the newest local/game-data/* is used (of the main clone when run in a worktree). The output only
// depends on the game files: rerun it after a patch and the git diff of game_values.lua is the changed-value list.
//
// --check lists:
//   - stale: game_values.lua differs from what the folder gives (rerun without --check), or a newer folder exists;
//   - mismatch: a comment in bots/ that names a manifest key next to a number the game files no longer have, e.g.
//     "-- magnataur_skewer range 800/900/1000/1100" or "-- npc_units.txt: tower AttackRange 700". The key has to be
//     written as the game names it (AbilityCastRange, radius, skewer_radius, AttackRange, ...).
//
// New tables of game values go into MANIFEST below, not into hand-written literals in bots/ (AGENTS.md).
"use strict";
const fs = require("fs");
const path = require("path");
const { execFileSync } = require("child_process");
const { LOCAL_DIR, parseKeyValues } = require("./shared");

const ROOT = path.join(__dirname, "..");
const OUT = path.join(ROOT, "bots", "lib", "data", "game_values.lua");

// What goes into game_values.lua. Keys are written as the game files name them.
const MANIFEST = {
	// neutral_items.txt (#116): per tier its start time (seconds), craft_cost and recraft_cost, the tier of every
	// trinket in its item pools (enhancements left out: one name sits in several tiers), and the time the Madstone
	// limit ends. Optional: a game-data folder without the file writes empty tables.
	// items: items.txt values of the neutral items, written into Item[] with MANIFEST.item's (same key rule):
	// item_madstone_bundle die_time, how long a camp's Madstone bundle lies on the ground (the bundle watcher).
	neutral: {
		file: "neutral_items.txt",
		tierKeys: ["craft_cost", "recraft_cost"],
		items: { item_madstone_bundle: ["die_time"] },
	},
	// npc_units.txt: npc_dota_goodguys_tower1_top .. npc_dota_badguys_tower4. Every lane and both teams must agree
	// within a tier (the tool stops when they do not); missing keys come from npc_dota_units_base.
	tower: {
		tiers: [1, 2, 3, 4],
		keys: [
			"AttackDamageMin",
			"AttackDamageMax",
			"AttackRate",
			"BaseAttackSpeed",
			"AttackRange",
			"AttackAcquisitionRange",
			"ArmorPhysical",
			"MagicalResistance",
			"StatusHealth",
		],
	},
	// items.txt: blink_range of the four Blinks, written as the flat table BlinkRange[item] (one number per item; #228:
	// how far an ally can follow an area opener by its own Blink, bots/lib/systems/area_open_rules.lua).
	blink: {
		key: "blink_range",
		items: ["item_arcane_blink", "item_blink", "item_overwhelming_blink", "item_swift_blink"],
	},
	// Abilities: every hero's AbilityN slots and AbilityDefinitions (heroes/npc_dota_hero_*.txt, npc_abilities.txt),
	// talents (special_bonus_*) left out, plus the extra non-hero abilities below. Per ability: AbilityCastRange
	// (top level or in AbilityValues) and the AbilityValues keys that match valueKey.
	ability: {
		castRangeKey: "AbilityCastRange",
		valueKey: /^(?:[a-z0-9_]+_)?(?:radius|range|aoe|width|distance)$/i,
		// AbilityValues keys valueKey misses, per ability (name -> keys), added by abilityTable: Epicenter's radius is
		// epicenter_radius_base (it grows per pulse; bots/lib/systems/area_open_rules.lua, #228).
		extraKeys: { sandking_epicenter: ["epicenter_radius_base"] },
		skip: /^(?:special_bonus_|generic_hidden$|dota_empty_ability$)/,
		extra: ["roshan_slam", "twin_gate_portal_warp"],
	},
	// items.txt: item values only where the code needs them (name -> keys, same key rule as abilities). The neutral
	// items' values are listed in neutral.items.
	item: {},
};

// Set after the table so other branches' MANIFEST entries merge cleanly (#592).
// More keys for named abilities, read from AbilityValues or the ability's top level, where a hero file needs a value
// the key rule above leaves out (added to Ability[] by render(), so the header's ability count stays the count of
// abilities with a cast range or radius). Invoker's spells (#592 round 3): most values follow an orb level (levelkey
// quaslevel / wexlevel / exortlevel), and the bot API reads them at level 1 (live game on test/next 089efa0:
// enemySlow=-20 at quas=2 and quas=3), so the hero file reads them here at the orb's level.
MANIFEST.ability.keys = {
	invoker_alacrity: ["bonus_attack_speed", "bonus_damage", "duration"],
	invoker_cold_snap: ["duration", "freeze_cooldown", "freeze_damage", "freeze_duration", "damage_trigger"],
	invoker_deafening_blast: ["damage"],
	invoker_forge_spirit: [
		"spirit_damage",
		"spirit_duration",
		"spirit_hp",
		"extra_spirit_count_quas",
		"extra_spirit_count_exort",
	],
	invoker_ghost_walk: ["duration", "self_slow", "enemy_slow", "area_of_effect"],
	invoker_invoke: ["AbilityCooldown", "cooldown_reduction_per_orb"],
	invoker_sun_strike: ["damage", "delay"],
	invoker_tornado: ["lift_duration"],
};
// npc_units.txt: non-hero units by name -> keys (include_keys_from and npc_dota_units_base resolved), written as
// GameValues.Unit at the end of the file.
MANIFEST.unit = {
	npc_dota_invoker_forged_spirit: ["MovementSpeed", "AttackRate", "AttackAnimationPoint", "ProjectileSpeed"],
};

// ---------------------------------------------------------------------------------------------------------------
// Reading the game files

function gameDataDirs() {
	const dirs = [path.join(LOCAL_DIR, "game-data")];
	try {
		// In a worktree local/ is the main clone's (git-ignored, not checked out).
		const common = execFileSync("git", ["rev-parse", "--path-format=absolute", "--git-common-dir"], {
			cwd: ROOT,
			encoding: "utf8",
		}).trim();
		dirs.push(path.join(path.dirname(common), "local", "game-data"));
	} catch (err) {
		// not a git checkout: only LOCAL_DIR
	}
	return dirs;
}

function newestFolder() {
	for (const dir of gameDataDirs()) {
		if (!fs.existsSync(dir)) continue;
		const names = fs
			.readdirSync(dir)
			.filter((name) => fs.statSync(path.join(dir, name)).isDirectory())
			.sort();
		if (names.length > 0) return path.join(dir, names[names.length - 1]);
	}
	return null;
}

function npcDir(folder) {
	const dir = [path.join(folder, "scripts", "npc"), path.join(folder, "npc"), folder].find((d) =>
		fs.existsSync(path.join(d, "npc_units.txt")),
	);
	if (!dir) throw new Error("no npc_units.txt under " + folder + " (expected <folder>/scripts/npc)");
	return dir;
}

function readKv(file) {
	return parseKeyValues(fs.readFileSync(file, "utf8"));
}

function loadGame(folder) {
	const npc = npcDir(folder);
	const units = readKv(path.join(npc, "npc_units.txt")).DOTAUnits || {};
	const abilities = {};
	const addAbility = (name, value) => {
		if (typeof value === "object") abilities[name] = Object.assign(abilities[name] || {}, value);
	};
	for (const [name, value] of Object.entries(readKv(path.join(npc, "npc_abilities.txt")).DOTAAbilities || {})) {
		addAbility(name, value);
	}
	const heroes = {};
	const heroDir = path.join(npc, "heroes");
	for (const file of fs.readdirSync(heroDir).sort()) {
		if (!/^npc_dota_hero_.*\.txt$/.test(file)) continue;
		const root = readKv(path.join(heroDir, file));
		for (const [name, value] of Object.entries(root.DOTAAbilities || {})) addAbility(name, value);
		for (const [name, value] of Object.entries(root.DOTAHeroes || {})) {
			if (typeof value !== "object" || name === "npc_dota_hero_base") continue;
			for (const [abilityName, ability] of Object.entries(value.AbilityDefinitions || {})) {
				addAbility(abilityName, ability);
			}
			heroes[name] = Object.assign(heroes[name] || {}, value);
		}
	}
	let items = {};
	const itemsFile = path.join(npc, "items.txt");
	if (fs.existsSync(itemsFile)) items = readKv(itemsFile).DOTAAbilities || {};
	return { units, abilities, heroes, items };
}

// ---------------------------------------------------------------------------------------------------------------
// Values

// "1.800000" -> 1.8, "800 900 1000" -> [800, 900, 1000], the same value on every level -> one number; anything
// that is not a plain number list (e.g. "FIELD_FLOAT", "=", "") -> undefined.
function numbers(raw) {
	if (raw && typeof raw === "object") raw = raw.value;
	if (typeof raw !== "string") return undefined;
	const parts = raw.trim().split(/\s+/);
	if (parts.length === 0 || parts[0] === "") return undefined;
	const values = [];
	for (const part of parts) {
		if (!/^[-+]?(?:\d+\.?\d*|\.\d+)$/.test(part)) return undefined;
		values.push(Number(part));
	}
	return values.every((v) => v === values[0]) ? values[0] : values;
}

function resolveUnit(units, name, seen = new Set()) {
	const entry = units[name];
	if (typeof entry !== "object") return null;
	if (seen.has(name)) throw new Error("include_keys_from loop at " + name);
	seen.add(name);
	const base = entry.include_keys_from
		? resolveUnit(units, entry.include_keys_from, seen)
		: Object.assign({}, units.npc_dota_units_base || {});
	return Object.assign(base || {}, entry);
}

// "65:00" -> 3900 (game seconds), a plain number as it is, anything else -> undefined.
function clockSeconds(raw) {
	if (typeof raw !== "string") return undefined;
	const m = raw.trim().match(/^(\d+):(\d{2})$/);
	if (m) return Number(m[1]) * 60 + Number(m[2]);
	return numbers(raw);
}

function neutralTables(neutral) {
	const tiers = {};
	const itemTier = {};
	for (const [tierKey, tier] of Object.entries(neutral.neutral_tiers || {})) {
		const index = Number(tierKey);
		if (!Number.isInteger(index) || typeof tier !== "object") continue;
		const entry = { start_time: clockSeconds(tier.start_time) };
		for (const key of MANIFEST.neutral.tierKeys) {
			const value = numbers(tier[key]);
			if (value !== undefined) entry[key] = value;
		}
		if (entry.start_time === undefined || entry.craft_cost === undefined) {
			throw new Error(MANIFEST.neutral.file + ": tier " + tierKey + " has no start_time or craft_cost");
		}
		tiers[index] = entry;
		for (const pool of Object.values(tier.item_pools || {})) {
			for (const name of Object.keys((pool && pool.items) || {})) itemTier[name] = index;
		}
	}
	const limits = neutral.madstone_limits || {};
	return { tiers, itemTier, noLimitTime: clockSeconds(limits.madstone_no_limit_time) };
}

// The neutral tables of a game-data folder (read from render(), so generate() needs no change for them).
const neutralCache = new Map();
function neutralValues(folder) {
	if (!neutralCache.has(folder)) {
		const file = path.join(npcDir(folder), MANIFEST.neutral.file);
		const kv = fs.existsSync(file) ? readKv(file).neutral_items || {} : {};
		neutralCache.set(folder, neutralTables(kv));
	}
	return neutralCache.get(folder);
}

function towerTable(units) {
	const out = {};
	for (const tier of MANIFEST.tower.tiers) {
		const names = [];
		for (const team of ["goodguys", "badguys"]) {
			if (tier === 4) names.push(`npc_dota_${team}_tower4`);
			else for (const lane of ["top", "mid", "bot"]) names.push(`npc_dota_${team}_tower${tier}_${lane}`);
		}
		let first = null;
		for (const name of names) {
			const unit = resolveUnit(units, name);
			if (!unit) throw new Error("npc_units.txt has no " + name);
			const values = {};
			for (const key of MANIFEST.tower.keys) {
				const value = numbers(unit[key]);
				if (value === undefined) throw new Error(`${name} has no number for ${key}`);
				values[key] = value;
			}
			if (first === null) first = { name, values };
			else if (JSON.stringify(values) !== JSON.stringify(first.values)) {
				throw new Error(`tier ${tier} towers differ: ${first.name} and ${name}; keep them per lane in the manifest`);
			}
		}
		out[tier] = first.values;
	}
	return out;
}

function abilityValues(ability, valueKey) {
	const values = {};
	const top = numbers(ability[MANIFEST.ability.castRangeKey]);
	if (top !== undefined) values[MANIFEST.ability.castRangeKey] = top;
	for (const [key, raw] of Object.entries(ability.AbilityValues || {})) {
		if (key !== MANIFEST.ability.castRangeKey && !valueKey.test(key)) continue;
		const value = numbers(raw);
		if (value !== undefined) values[key] = value;
	}
	return values;
}

// items.txt: AbilityCastRange of these items, written as ItemRange[name] after GameValues.Get (#15: the Urn family;
// the Urn rule used 950). Set here, next to its reader, so other branches' MANIFEST entries merge cleanly.
MANIFEST.itemCastRange = ["item_urn_of_shadows", "item_spirit_vessel", "item_essence_distiller"];

// ItemRange: name -> AbilityCastRange (one number, or a list per level) of each MANIFEST.itemCastRange item.
function itemCastRangeTable(items) {
	const out = {};
	for (const name of MANIFEST.itemCastRange) {
		const item = items[name];
		if (!item) throw new Error("items.txt has no " + name);
		const range = abilityValues(item, /^$/)[MANIFEST.ability.castRangeKey];
		if (range === undefined) throw new Error("items.txt: " + name + " has no AbilityCastRange");
		out[name] = range;
	}
	return out;
}

function itemCastRanges(folder) {
	const file = path.join(npcDir(folder), "items.txt");
	return itemCastRangeTable(fs.existsSync(file) ? readKv(file).DOTAAbilities || {} : {});
}

// npc_abilities.txt: AbilityValues keys of non-hero abilities that the code reads, written as AbilityValue[name][key]
// (#388: the Tormentor's shield, for the defend objective hold). Set here, next to its reader, so other branches'
// MANIFEST entries merge cleanly.
MANIFEST.abilityValue = {
	miniboss_unyielding_shield: [
		"damage_absorb",
		"absorb_bonus_per_interval",
		"regen_per_second",
		"regen_bonus_per_interval",
	],
};
// heroes/npc_dota_hero_sniper.txt (#629): how long a Shrapnel area lasts and when it starts, for the one-at-a-time rule
// at Roshan and the Tormentor (bots/lib/systems/sniper_lane_shrapnel_rules.lua).
MANIFEST.abilityValue.sniper_shrapnel = ["duration", "damage_delay"];

// AbilityValue: name -> { key -> number (or a list per level) } of each MANIFEST.abilityValue ability, read from
// npc_abilities.txt and the hero files here (loadGame, as itemCastRanges reads items.txt), so generate() is not changed
// by this table.
function abilityValueTables(folder) {
	const abilities = loadGame(folder).abilities;
	const out = {};
	for (const [name, keys] of Object.entries(MANIFEST.abilityValue)) {
		const ability = abilities[name];
		if (!ability) throw new Error("npc_abilities.txt and heroes/*.txt have no " + name);
		const values = abilityValues(ability, new RegExp("^(?:" + keys.join("|") + ")$"));
		for (const key of keys) {
			if (values[key] === undefined) throw new Error(name + " has no number for " + key);
		}
		delete values[MANIFEST.ability.castRangeKey];
		out[name] = values;
	}
	return out;
}

function abilityNames(game) {
	const names = new Set(MANIFEST.ability.extra);
	for (const hero of Object.values(game.heroes)) {
		for (const [key, value] of Object.entries(hero)) {
			if (/^Ability\d+$/.test(key) && typeof value === "string" && value !== "") names.add(value);
		}
		for (const [name, value] of Object.entries(hero.AbilityDefinitions || {})) {
			if (typeof value === "object") names.add(name);
		}
	}
	return [...names].filter((name) => !MANIFEST.ability.skip.test(name)).sort();
}

function abilityTable(game, stats) {
	const out = {};
	for (const name of abilityNames(game)) {
		const ability = game.abilities[name];
		if (!ability) {
			stats.unresolved.push(name);
			continue;
		}
		const values = abilityValues(ability, MANIFEST.ability.valueKey);
		for (const key of MANIFEST.ability.extraKeys[name] || []) {
			const value = numbers((ability.AbilityValues || {})[key]);
			if (value !== undefined) values[key] = value;
		}
		if (Object.keys(values).length > 0) out[name] = values;
		else stats.empty++;
	}
	// MANIFEST.ability.keys (#592), kept apart until render() adds them to Ability[].
	stats.named = namedAbilityValues(game);
	return out;
}

// BlinkRange[item] of a game-data folder: items.txt read on its own by render(), so generate() needs no change for it.
function blinkTable(folder) {
	const file = path.join(npcDir(folder), "items.txt");
	const items = fs.existsSync(file) ? readKv(file).DOTAAbilities || {} : {};
	const out = {};
	for (const name of MANIFEST.blink.items) {
		const value = items[name] ? numbers((items[name].AbilityValues || {})[MANIFEST.blink.key]) : undefined;
		if (typeof value !== "number") throw new Error(`items.txt has no number for ${name} ${MANIFEST.blink.key}`);
		out[name] = value;
	}
	return out;
}

function itemTable(game) {
	const out = {};
	for (const [name, keys] of Object.entries({ ...MANIFEST.item, ...MANIFEST.neutral.items })) {
		const item = game.items[name];
		if (!item) throw new Error("items.txt has no " + name);
		const values = abilityValues(item, new RegExp("^(?:" + keys.join("|") + ")$"));
		out[name] = values;
	}
	return out;
}

// ---------------------------------------------------------------------------------------------------------------
// Lua output (one field per line, sorted, so StyLua leaves it as it is and the diff is per value)

const LUA_KEYWORDS = new Set(
	"and break do else elseif end false for function goto if in local nil not or repeat return then true until while".split(
		" ",
	),
);

function luaKey(key) {
	if (typeof key === "number") return `[${key}]`;
	return /^[A-Za-z_][A-Za-z0-9_]*$/.test(key) && !LUA_KEYWORDS.has(key) ? key : `["${key}"]`;
}

function luaValue(value) {
	return Array.isArray(value) ? `{ ${value.join(", ")} }` : String(value);
}

function luaTable(table, indent, keyOrder) {
	const lines = [];
	for (const key of keyOrder || Object.keys(table).sort()) {
		const value = table[key];
		const pad = "\t".repeat(indent);
		if (value && typeof value === "object" && !Array.isArray(value) && Object.keys(value).length === 0) {
			lines.push(`${pad}${luaKey(key)} = {},`);
		} else if (value && typeof value === "object" && !Array.isArray(value)) {
			lines.push(`${pad}${luaKey(key)} = {`);
			lines.push(...luaTable(value, indent + 1));
			lines.push(`${pad}},`);
		} else {
			lines.push(`${pad}${luaKey(key)} = ${luaValue(value)},`);
		}
	}
	return lines;
}

// "GameValues.<name> = { ... }" lines, or "= {}" for an empty table (StyLua's form).
function luaAssign(name, table, keyOrder) {
	const body = luaTable(table, 1, keyOrder);
	return body.length === 0 ? [`GameValues.${name} = {}`] : [`GameValues.${name} = {`, ...body, "}"];
}

// MANIFEST.ability.keys of a game: name -> { key = value }, AbilityValues first, else the ability's top level (e.g.
// invoker_invoke's AbilityCooldown).
function namedAbilityValues(game) {
	const names = new Set(abilityNames(game));
	const out = {};
	for (const [name, keys] of Object.entries(MANIFEST.ability.keys)) {
		const ability = game.abilities[name];
		if (!ability || !names.has(name)) throw new Error("MANIFEST.ability.keys names " + name + ", which no hero has");
		const values = {};
		for (const key of keys) {
			const fromValues = ability.AbilityValues ? numbers(ability.AbilityValues[key]) : undefined;
			const value = fromValues !== undefined ? fromValues : numbers(ability[key]);
			if (value === undefined) throw new Error(`MANIFEST.ability.keys: ${name} has no number for ${key}`);
			values[key] = value;
		}
		out[name] = values;
	}
	return out;
}

// Unit[name] of MANIFEST.unit from npc_units.txt's units.
function unitTable(units) {
	const out = {};
	for (const [name, keys] of Object.entries(MANIFEST.unit)) {
		const unit = resolveUnit(units, name);
		if (!unit) throw new Error("npc_units.txt has no " + name);
		const values = {};
		for (const key of keys) {
			const value = numbers(unit[key]);
			if (value === undefined) throw new Error(`${name} has no number for ${key}`);
			values[key] = value;
		}
		out[name] = values;
	}
	return out;
}

function render(folder, data, stats) {
	const source = path.basename(path.resolve(folder));
	const towers = {};
	for (const tier of MANIFEST.tower.tiers) towers[tier] = data.tower[tier];
	// #592: the named ability keys join Ability[] here, after the header's count (the abilities with a cast range or
	// radius), and the units are read here from npc_units.txt, so generate() needs no change for them.
	const named = stats.named || {};
	const namedOnly = Object.keys(named).filter((name) => !data.ability[name]).length;
	for (const [name, values] of Object.entries(named)) data.ability[name] = Object.assign(data.ability[name] || {}, values);
	const units = unitTable(readKv(path.join(npcDir(folder), "npc_units.txt")).DOTAUnits || {});
	const lines = [
		`-- Generated by tools/game-values.js from the game files extracted to local/game-data/${source} (#535).`,
		"-- Do not edit by hand: after a patch extract the new files (tools/vpk-extract.js), run",
		"-- `node tools/game-values.js`, and read the git diff of this file as the list of changed values.",
		"-- New tables of game values go into the tool's MANIFEST, not into literals in bots/.",
		"--",
		"-- Tower[tier]: scripts/npc/npc_units.txt, npc_dota_goodguys_tower<tier>_<lane> (both teams, every lane alike).",
		"-- Ability[name]: AbilityCastRange and the radius / range / aoe / width / distance values of AbilityValues",
		"-- (base value, talents and Shard / Scepter bonuses not included) from scripts/npc/heroes/npc_dota_hero_*.txt and",
		`-- npc_abilities.txt; a list is per ability level, one number is the same on every level. ${stats.count} abilities.`,
		"local GameValues = {}",
		"",
		`GameValues.source = "${source}"`,
		"",
		"-- BlinkRange[item]: blink_range of the Blinks from scripts/npc/items.txt (a cast past it lands short).",
		...luaAssign("BlinkRange", blinkTable(folder)),
		"",
		...luaAssign("Tower", towers, MANIFEST.tower.tiers),
		"",
		"-- NeutralTier[tier]: scripts/npc/neutral_items.txt neutral_tiers (start_time in game seconds, craft_cost and",
		"-- recraft_cost in Madstone). NeutralItemTier[item]: the tier of each trinket in the tiers' item pools.",
		"-- MadstoneNoLimitTime: madstone_limits madstone_no_limit_time in game seconds (nil: not in the file).",
		...luaAssign("NeutralTier", neutralValues(folder).tiers, Object.keys(neutralValues(folder).tiers).map(Number).sort((a, b) => a - b)),
		"",
		...luaAssign("NeutralItemTier", neutralValues(folder).itemTier),
		"",
		`GameValues.MadstoneNoLimitTime = ${neutralValues(folder).noLimitTime === undefined ? "nil" : neutralValues(folder).noLimitTime}`,
		"",
		...luaAssign("Ability", data.ability),
		"",
		...luaAssign("Item", data.item),
		"",
		"local function atLevel(value, level)",
		'\tif type(value) ~= "table" then',
		"\t\treturn value",
		"\tend",
		"\tif level == nil or level > #value then",
		"\t\treturn value[#value]",
		"\tend",
		"\treturn value[math.max(1, math.floor(level))]",
		"end",
		"",
		"-- An ability's value by game key at an ability level (nil: the highest level), or nil when the game files have",
		"-- none. Base values only: talents, Shard, Scepter and items (e.g. Aether Lens) are not in it.",
		"function GameValues.Get(abilityName, key, level)",
		"\tlocal ability = GameValues.Ability[abilityName]",
		"\tif ability == nil then",
		"\t\treturn nil",
		"\tend",
		"\treturn atLevel(ability[key], level)",
		"end",
		"",
		"-- ItemRange[name]: scripts/npc/items.txt AbilityCastRange of the items in the tool's MANIFEST.itemCastRange (#15).",
		...luaAssign("ItemRange", itemCastRanges(folder)),
		"",
		"-- An item's base AbilityCastRange at a level (nil: the highest), or nil when the manifest does not list it.",
		"-- Aether Lens and other cast range bonuses are not in it.",
		"function GameValues.ItemCastRange(itemName, level)",
		"\treturn atLevel(GameValues.ItemRange[itemName], level)",
		"end",
		"",
		"-- AbilityValue[name][key]: scripts/npc/npc_abilities.txt AbilityValues of the abilities in the tool's",
		"-- MANIFEST.abilityValue (#388: the Tormentor's shield; #629: sniper_shrapnel, from heroes/npc_dota_hero_sniper.txt).",
		...luaAssign("AbilityValue", abilityValueTables(folder)),
		"",
		"-- A MANIFEST.abilityValue ability's value by game key at a level (nil: the highest), or nil when it is not listed.",
		"function GameValues.Value(abilityName, key, level)",
		"\tlocal ability = GameValues.AbilityValue[abilityName]",
		"\tif ability == nil then",
		"\t\treturn nil",
		"\tend",
		"\treturn atLevel(ability[key], level)",
		"end",
		"",
		"-- AbilityCastRange at a level (nil: the highest level). nil when the ability has none (e.g. a point skill whose",
		'-- reach is an AbilityValues key such as "range"); 0 for a no-target or self skill that lists 0.',
		"function GameValues.CastRange(abilityName, level)",
		'\treturn GameValues.Get(abilityName, "AbilityCastRange", level)',
		"end",
		"",
		"-- A tower's damage per second against an unarmoured target: average damage times attacks per second, where",
		"-- attacks per second = BaseAttackSpeed / 100 / AttackRate (the usual attack speed rule, applied to the tower's",
		"-- own BaseAttackSpeed; unverified for towers). nil for an unknown tier.",
		"function GameValues.TowerDps(tier)",
		"\tlocal tower = GameValues.Tower[tier]",
		"\tif tower == nil then",
		"\t\treturn nil",
		"\tend",
		"\tlocal damage = (tower.AttackDamageMin + tower.AttackDamageMax) / 2",
		"\treturn damage * (tower.BaseAttackSpeed / 100) / tower.AttackRate",
		"end",
		"",
		`-- Ability[] also holds the tool's MANIFEST.ability.keys: ${Object.keys(named).length} abilities, ${namedOnly} of them only for these keys (not in the`,
		"-- count above). Invoker's are per orb level (quas / wex / exort level, the game's levelkey), not per ability level.",
		"-- Unit[name]: scripts/npc/npc_units.txt, the non-hero units the code names (the tool's MANIFEST.unit).",
		...luaAssign("Unit", units),
		"",
		"return GameValues",
		"",
	];
	return lines.join("\n");
}

function generate(folder) {
	const game = loadGame(folder);
	const stats = { unresolved: [], empty: 0, count: 0 };
	const data = { tower: towerTable(game.units), ability: abilityTable(game, stats), item: itemTable(game) };
	stats.count = Object.keys(data.ability).length;
	return { text: render(folder, data, stats), data, stats };
}

// ---------------------------------------------------------------------------------------------------------------
// --check: citing comments in bots/

function luaFiles(dir) {
	const out = [];
	for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
		const full = path.join(dir, entry.name);
		if (entry.isDirectory()) out.push(...luaFiles(full));
		else if (/\.lua$/.test(entry.name) && full !== OUT) out.push(full);
	}
	return out;
}

// Comment blocks: consecutive lines with a -- comment, as { text, lines: [line number per character offset] }.
function commentBlocks(source) {
	const blocks = [];
	let current = null;
	source.split(/\r?\n/).forEach((line, index) => {
		const at = line.indexOf("--");
		if (at < 0) {
			current = null;
			return;
		}
		const text = line.slice(at + 2);
		if (!current) {
			current = { text: "", starts: [] };
			blocks.push(current);
		}
		current.starts.push({ offset: current.text.length, line: index + 1 });
		current.text += text + "\n";
	});
	return blocks;
}

function lineText(block, offset) {
	let from = 0;
	for (const start of block.starts) if (start.offset <= offset) from = start.offset;
	const to = block.text.indexOf("\n", from);
	return block.text.slice(from, to < 0 ? undefined : to);
}

function lineAt(block, offset) {
	let line = block.starts[0].line;
	for (const start of block.starts) if (start.offset <= offset) line = start.line;
	return line;
}

const NUMBER_LIST = String.raw`(-?\d+(?:\.\d+)?(?:\s*/\s*-?\d+(?:\.\d+)?)*)`;

function citedValues(text) {
	return text.split("/").map((part) => Number(part.trim()));
}

function agrees(cited, actual) {
	const levels = Array.isArray(actual) ? actual : [actual];
	if (cited.length === 1) return levels.includes(cited[0]);
	if (!Array.isArray(actual)) return cited.every((v) => v === actual);
	return cited.length === levels.length && cited.every((v, i) => v === levels[i]);
}

// A cited value belongs to the closest name before it in the comment (at most OWNER_REACH characters back): an
// ability of the table, or another name that is not a value key (an item_ / npc_ name, a non-hero ability), which
// then hides the ability named before it. "cast range N" in prose counts as AbilityCastRange. A tower value is checked only on a comment line that says "tower".
const OWNER_REACH = 200;

function alternation(words) {
	return [...words].sort((a, b) => b.length - a.length || (a < b ? -1 : 1)).join("|");
}

function checkComments(data, folder) {
	const itemCastRange = folder ? itemCastRanges(folder) : {};
	const mismatches = [];
	let checked = 0;
	const allKeys = new Set();
	for (const values of Object.values(data.ability)) for (const key of Object.keys(values)) allKeys.add(key);
	const nameRe = /\b[a-z][a-z0-9]*(?:_[a-z0-9]+)+\b/g;
	const keyRe = new RegExp(String.raw`\b(${alternation([...allKeys, "cast range"])})\b\s*[=:]?\s*` + NUMBER_LIST, "g");
	const towerRe = new RegExp(String.raw`\b(${alternation(MANIFEST.tower.keys)})\b\s*[=:]?\s*` + NUMBER_LIST, "g");
	for (const file of luaFiles(path.join(ROOT, "bots"))) {
		const rel = path.relative(ROOT, file).replace(/\\/g, "/");
		for (const block of commentBlocks(fs.readFileSync(file, "utf8"))) {
			const owners = [];
			let m;
			nameRe.lastIndex = 0;
			while ((m = nameRe.exec(block.text))) {
				if (data.ability[m[0]] || /^(?:item|npc)_/.test(m[0]) || !allKeys.has(m[0])) {
					owners.push({ name: m[0], at: m.index });
				}
			}
			keyRe.lastIndex = 0;
			while ((m = keyRe.exec(block.text))) {
				const at = m.index;
				const owner = owners.filter((o) => o.at < at).pop();
				const itemRange = owner && itemCastRange[owner.name];
				const values =
					owner && (data.ability[owner.name] || (itemRange !== undefined ? { AbilityCastRange: itemRange } : null));
				if (!owner || at - owner.at > OWNER_REACH || !values) continue;
				const key = m[1] === "cast range" ? MANIFEST.ability.castRangeKey : m[1];
				const actual = values[key];
				if (actual === undefined) continue;
				checked++;
				if (!agrees(citedValues(m[2]), actual)) {
					mismatches.push(`${rel}:${lineAt(block, at)} ${owner.name} ${key} ${m[2]} -> game ${luaValue(actual)}`);
				}
			}
			towerRe.lastIndex = 0;
			while ((m = towerRe.exec(block.text))) {
				if (!/\btower/i.test(lineText(block, m.index))) continue;
				checked++;
				const cited = citedValues(m[2]);
				const tiers = MANIFEST.tower.tiers.filter((tier) => agrees(cited, data.tower[tier][m[1]]));
				if (tiers.length === 0) {
					const game = MANIFEST.tower.tiers.map((tier) => `T${tier} ${data.tower[tier][m[1]]}`).join(", ");
					mismatches.push(`${rel}:${lineAt(block, m.index)} tower ${m[1]} ${m[2]} -> game ${game}`);
				}
			}
		}
	}
	return { checked, mismatches };
}

// ---------------------------------------------------------------------------------------------------------------

function main() {
	const args = process.argv.slice(2);
	const check = args.includes("--check");
	const given = args.find((arg) => !arg.startsWith("--"));
	const newest = newestFolder();
	let folder = given || newest;
	if (check && !given && fs.existsSync(OUT)) {
		// Check against the folder the file was made from; a newer one is reported as stale.
		const source = (fs.readFileSync(OUT, "utf8").match(/^GameValues\.source = "([^"]+)"/m) || [])[1];
		if (source && newest && path.basename(newest) !== source) {
			const sibling = path.join(path.dirname(newest), source);
			if (fs.existsSync(sibling)) folder = sibling;
		}
	}
	if (!folder) {
		console.error("usage: node tools/game-values.js [--check] [<game-data folder>]");
		console.error("no local/game-data/* found: extract the game files first (node tools/vpk-extract.js)");
		process.exit(2);
	}
	const { text, data, stats } = generate(folder);
	const unresolved = stats.unresolved.length
		? ` (${stats.unresolved.length} listed but not defined: ${stats.unresolved.join(", ")})`
		: "";
	if (!check) {
		fs.writeFileSync(OUT, text);
		console.log(
			`${path.relative(ROOT, OUT)}: ${(Buffer.byteLength(text) / 1024).toFixed(1)} KB from ${folder}, ` +
				`4 tower tiers, ${stats.count} abilities, ${stats.empty} without a cast range or radius${unresolved}`,
		);
		return;
	}
	let failed = false;
	const committed = fs.existsSync(OUT) ? fs.readFileSync(OUT, "utf8") : "";
	const squash = (s) => s.replace(/\s+/g, "");
	if (squash(committed) !== squash(text)) {
		failed = true;
		console.log(`stale: ${path.relative(ROOT, OUT)} differs from ${folder}; run node tools/game-values.js ${folder}`);
	} else {
		console.log(`up to date: ${path.relative(ROOT, OUT)} matches ${folder}`);
	}
	if (newest && path.basename(newest) > path.basename(path.resolve(folder))) {
		failed = true;
		console.log(`stale: a newer game-data folder exists: ${newest}`);
	}
	const { checked, mismatches } = checkComments(data, folder);
	console.log(`comments: ${checked} cited values checked, ${mismatches.length} differ from the game files`);
	for (const line of mismatches) console.log("  mismatch: " + line);
	if (mismatches.length) failed = true;
	process.exit(failed ? 1 : 0);
}

if (require.main === module) {
	try {
		main();
	} catch (err) {
		console.error("game-values: " + err.message);
		process.exit(2);
	}
}

module.exports = { MANIFEST, generate, numbers };
