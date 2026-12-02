#!/usr/bin/env node
// Print the [SHy-*] lines of a game log inside a game-time window, filtered by tag, hero and text.
// It is for live-event checks and reviews: it reads only what was asked and prints short lines, so a check costs less
// than grepping the whole console.
//
//   node tools/log-slice.js [--log <file> | --game NNN] [--from T] [--to T] [--around T [--span S]]
//                           [--tags DW,SB,...] [--heroes a,b] [--grep RE] [--not RE] [--max N] [--count]
//                           [--all-games] [--untimed] [--raw] [--self-test]
//
// T is game time: seconds (-8, 650) or m:ss (-0:08, 10:50).
//   --around T sets --from T-span and --to T+span (span 45 s by default; AGENTS.md workflow step 7).
// --log     A file to read. --game NNN reads local/match-logs/game-NNN_*.log. The default is the newest console*.log in
//           the Dota folder (the running game).
// --tags    Tag names with or without the prefix: DW, SHy-DW, OHA-DW (old logs). Case is ignored.
// --heroes  Keep lines that name one of these heroes (spirit_breaker, sniper; the npc_dota_hero_ prefix may be left out).
// --grep    Keep lines that match this regular expression. --not drops lines that match.
// --count   Instead of the lines, count them per tag and first word after the hero (what kind of line it is).
// --max     At most this many lines, 300 by default. The rest are counted at the end.
// A console log can hold several games: only the last one is read (the last [SHy-BUILD] line on) unless --all-games.
// Lines without t= (engine output) are left out unless --untimed. The wall-clock prefix is cut unless --raw.
// Digit runs of 9 or more (the Steam account in some engine lines) are always replaced by #.
"use strict";
const fs = require("fs");
const path = require("path");
const { LOCAL_DIR, normTags } = require("./shared");

const DEFAULT_DOTA = "C:/Program Files (x86)/Steam/steamapps/common/dota 2 beta/game/dota";

function parseTime(text) {
	const s = String(text).trim();
	const m = /^(-)?(\d+):(\d{1,2}(?:\.\d+)?)$/.exec(s);
	if (m) return (m[1] ? -1 : 1) * (Number(m[2]) * 60 + Number(m[3]));
	const n = Number(s);
	if (!Number.isFinite(n)) throw new Error(`not a game time: ${text}`);
	return n;
}

function parseArgs(argv) {
	const o = { from: -Infinity, to: Infinity, tags: null, heroes: null, grep: null, not: null, max: 300, span: 45 };
	for (let i = 0; i < argv.length; i++) {
		const a = argv[i];
		const next = () => {
			if (i + 1 >= argv.length) throw new Error(`${a} needs a value`);
			return argv[++i];
		};
		if (a === "--log") o.log = next();
		else if (a === "--game") o.game = next();
		else if (a === "--from" || a === "--time-start") o.from = parseTime(next());
		else if (a === "--to" || a === "--time-end") o.to = parseTime(next());
		else if (a === "--around") o.around = parseTime(next());
		else if (a === "--span") o.span = Number(next());
		else if (a === "--tags") o.tags = next().split(",").map((t) => t.trim().toUpperCase().replace(/^(SHY|OHA)-/, "")).filter(Boolean);
		else if (a === "--heroes")
			o.heroes = next().split(",").map((h) => h.trim().toLowerCase().replace(/^npc_dota_hero_/, "")).filter(Boolean);
		else if (a === "--grep") o.grep = new RegExp(next());
		else if (a === "--not") o.not = new RegExp(next());
		else if (a === "--max") o.max = Number(next());
		else if (a === "--count") o.count = true;
		else if (a === "--all-games") o.allGames = true;
		else if (a === "--untimed") o.untimed = true;
		else if (a === "--raw") o.raw = true;
		else if (a === "--self-test") o.selfTest = true;
		else if (a === "-h" || a === "--help") o.help = true;
		else throw new Error(`unknown option ${a}`);
	}
	if (o.around !== undefined) {
		o.from = o.around - o.span;
		o.to = o.around + o.span;
	}
	return o;
}

function newestConsole(dir) {
	const files = fs
		.readdirSync(dir)
		.filter((f) => /^console.*\.log$/i.test(f))
		.map((f) => ({ f: path.join(dir, f), m: fs.statSync(path.join(dir, f)).mtimeMs }))
		.sort((a, b) => b.m - a.m);
	if (files.length === 0) throw new Error(`no console*.log in ${dir}`);
	return files[0].f;
}

function gameLog(num) {
	const dir = path.join(LOCAL_DIR, "match-logs");
	const want = `game-${String(num).padStart(3, "0")}_`;
	const hit = fs.readdirSync(dir).find((f) => f.startsWith(want) && f.endsWith(".log"));
	if (!hit) throw new Error(`no ${want}*.log in ${dir}`);
	return path.join(dir, hit);
}

const TAG_RE = /\[SHy-([A-Za-z0-9_]+)\]/;
const TIME_RE = /(?:^|[\s/])t=(-?\d+(?:\.\d+)?)/;

// One log line -> { tag, t, text } (text without the wall-clock prefix), or null for a line that is not a bot line.
function parseLine(line, raw) {
	const norm = normTags(line);
	const tagM = TAG_RE.exec(norm);
	const tm = TIME_RE.exec(norm);
	let text = norm;
	if (!raw) {
		const i = norm.indexOf("[SHy-");
		if (i >= 0) text = norm.slice(i);
		else text = norm.replace(/^\d\d\/\d\d \d\d:\d\d:\d\d\s+(\[VScript\]\s+)?/, "");
	}
	text = text.replace(/\d{9,}/g, "#");
	return { tag: tagM ? tagM[1].toUpperCase() : null, t: tm ? Number(tm[1]) : null, text };
}

function keep(p, o) {
	if (p.t === null) {
		if (!o.untimed) return false;
	} else if (p.t < o.from || p.t > o.to) return false;
	if (o.tags && (!p.tag || !o.tags.includes(p.tag))) return false;
	if (o.heroes) {
		const low = p.text.toLowerCase();
		if (!o.heroes.some((h) => new RegExp(`(^|[^a-z_])${h}([^a-z_]|$)`).test(low))) return false;
	}
	if (o.grep && !o.grep.test(p.text)) return false;
	if (o.not && o.not.test(p.text)) return false;
	return true;
}

// The kind of a line for --count: the tag and the first word after "t=... <hero>" (e.g. "SB charge-skip").
function kind(p) {
	const m = /t=-?[\d.]+\s+(?:[a-z_]+\s+)?([a-z][a-z0-9_-]*)/.exec(p.text);
	return `${p.tag || "-"} ${m ? m[1] : "?"}`;
}

function slice(lines, o) {
	let start = 0;
	if (!o.allGames) {
		for (let i = lines.length - 1; i >= 0; i--) {
			if (/\[(SHy|OHA)-BUILD\]/.test(lines[i])) {
				start = i;
				// Both teams print a BUILD line; take the first of the pair.
				while (start > 0 && /\[(SHy|OHA)-BUILD\]/.test(lines[start - 1])) start--;
				break;
			}
		}
	}
	const out = [];
	const counts = new Map();
	let matched = 0;
	for (let i = start; i < lines.length; i++) {
		const p = parseLine(lines[i], o.raw);
		if (!p.tag && !o.untimed) continue;
		if (!keep(p, o)) continue;
		matched++;
		if (o.count) counts.set(kind(p), (counts.get(kind(p)) || 0) + 1);
		else if (out.length < o.max) out.push(p.text);
	}
	return { out, counts, matched };
}

function selfTest() {
	const sample = [
		"12/02 06:38:58 [VScript] [SHy-BUILD] version=x commit=abc team=radiant",
		"12/02 06:38:58 [VScript] [SHy-BUILD] version=x commit=abc team=dire",
		"12/02 06:40:13 [VScript] [SHy-FIGHT] t=137 dark_willow duel-take why=team-wins target=spirit_breaker",
		"12/02 06:40:14 [VScript] [SHy-SB] t=140 spirit_breaker charge-skip why=outnumbered",
		"12/02 06:40:15 [VScript] [SHy-RUNE] zuus/d t=-7.9 xy=1,2 why=water-walk",
		"12/02 06:40:16 Script function 'GetDesire' on bot npc_dota_hero_dark_willow took 3.668ms",
		"12/02 06:40:17 [VScript] [OHA-DW] t=200 dark_willow shadow-realm-cast steam=123456789012",
	];
	const run = (args) => slice(sample, parseArgs(args));
	const eq = (a, b, what) => {
		if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${what}: got ${JSON.stringify(a)}, want ${JSON.stringify(b)}`);
	};
	eq(parseTime("-0:08"), -8, "m:ss negative");
	eq(parseTime("10:50"), 650, "m:ss");
	eq(run(["--from", "130", "--to", "150"]).out.length, 2, "window");
	eq(run(["--tags", "sb"]).out, ["[SHy-SB] t=140 spirit_breaker charge-skip why=outnumbered"], "tag filter");
	eq(run(["--heroes", "spirit_breaker", "--tags", "FIGHT"]).out.length, 1, "hero in the text");
	eq(run(["--around", "0", "--span", "10"]).out.length, 1, "around, /d t= form");
	eq(run(["--tags", "DW"]).out, ["[SHy-DW] t=200 dark_willow shadow-realm-cast steam=#"], "old tag, digits");
	eq(run(["--untimed", "--grep", "took"]).out.length, 1, "untimed");
	eq([...run(["--count"]).counts.keys()].sort(), ["DW shadow-realm-cast", "FIGHT duel-take", "RUNE xy", "SB charge-skip"], "count");
	console.log("log-slice self-test: ok");
}

function main() {
	const o = parseArgs(process.argv.slice(2));
	if (o.help) {
		console.log(fs.readFileSync(__filename, "utf8").split("\n").slice(1, 22).join("\n"));
		return;
	}
	if (o.selfTest) return selfTest();
	const file = o.log || (o.game ? gameLog(o.game) : newestConsole(DEFAULT_DOTA));
	const lines = fs.readFileSync(file, "utf8").split(/\r?\n/);
	const { out, counts, matched } = slice(lines, o);
	if (o.count) {
		for (const [k, n] of [...counts.entries()].sort((a, b) => b[1] - a[1])) console.log(`${String(n).padStart(6)}  ${k}`);
	} else {
		for (const l of out) console.log(l);
	}
	if (matched > out.length && !o.count) console.log(`... ${matched - out.length} more line(s); narrow the window or raise --max`);
	console.error(`(${path.basename(file)}: ${matched} line(s) matched)`);
}

try {
	main();
} catch (err) {
	console.error(`log-slice: ${err.message}`);
	process.exit(1);
}
