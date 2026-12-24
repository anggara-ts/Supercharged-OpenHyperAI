#!/usr/bin/env node
// The ward spots a human recorded with `!wardrec` in a game (#523): the [SHy-WARDREC] spot lines of a match log.
//
//   node tools/ward-spots.js [<log>] [--game NNN] [--lua] [--role R] [--no-write] [--self-test]
//
// <log>       A match log or console log. Default: --game NNN's local/match-logs/game-NNN_*.log, else the newest
//             match log there. A console log can hold several games: only the last one is read (last [SHy-BUILD] on).
// --lua       Also print the spots as entries in the format of the spot tables in bots/lib/systems/ward.lua. Two
//             fields need a decision before they go in: `role` is --role, "TODO" by default (ward.lua reads early /
//             uber / contest / hunt / lane, and an "early" spot skips the too-deep filter), and `side` is the map half
//             by the river diagonal, while ward.lua's tables set it by hand (e.g. direEarlyWardSpots[4] at -5305,4281
//             says "dire" on the Radiant half of the diagonal). The comment says the kind (obs / sentry), the time,
//             who pinged it and the nearest known spot.
// --no-write  Do not write local/ward-spots/game-NNN.json (default: write it when the game has spots).
// Spots on the enemy half are listed as pinged (half=, side=enemy): nothing is mirrored.
"use strict";
const fs = require("fs");
const path = require("path");
const { LOCAL_DIR, normTags } = require("./shared");

function parseArgs(argv) {
	const o = { role: "TODO", write: true };
	for (let i = 0; i < argv.length; i++) {
		const a = argv[i];
		const next = () => {
			if (i + 1 >= argv.length) throw new Error(`${a} needs a value`);
			return argv[++i];
		};
		if (a === "--game") o.game = next();
		else if (a === "--lua") o.lua = true;
		else if (a === "--role") o.role = next();
		else if (a === "--no-write") o.write = false;
		else if (a === "--self-test") o.selfTest = true;
		else if (a === "-h" || a === "--help") o.help = true;
		else if (a.startsWith("--")) throw new Error(`unknown option ${a}`);
		else o.log = a;
	}
	return o;
}

function matchLogs() {
	const dir = path.join(LOCAL_DIR, "match-logs");
	if (!fs.existsSync(dir)) return [];
	return fs
		.readdirSync(dir)
		.map((f) => ({ f, m: /^game-(\d+)_.*\.log$/.exec(f) }))
		.filter((x) => x.m)
		.map((x) => ({ file: path.join(dir, x.f), game: Number(x.m[1]) }))
		.sort((a, b) => a.game - b.game);
}

function pickLog(o) {
	if (o.log) return o.log;
	const logs = matchLogs();
	if (o.game !== undefined) {
		const hit = logs.find((x) => x.game === Number(o.game));
		if (!hit) throw new Error(`no local/match-logs/game-${o.game}_*.log`);
		return hit.file;
	}
	if (logs.length === 0) throw new Error("no match log in local/match-logs (run node tools/after-game.js first)");
	return logs[logs.length - 1].file;
}

// The lines of the last game in `text` (a console log can hold several).
function lastGame(lines) {
	let start = 0;
	for (let i = lines.length - 1; i >= 0; i--) {
		if (/\[SHy-BUILD\]/.test(lines[i])) {
			start = i;
			while (start > 0 && /\[SHy-BUILD\]/.test(lines[start - 1])) start--;
			break;
		}
	}
	return lines.slice(start);
}

function fields(text) {
	const out = {};
	for (const m of text.matchAll(/(\w+)=(\S+)/g)) out[m[1]] = m[2];
	return out;
}

// One [SHy-WARDREC] spot line -> { n, t, bot, by, kind, x, y, z, near, nearDist, half, side, team }, else null.
function parseSpot(line) {
	const m = /\[SHy-WARDREC\] t=(-?\d+) (\S+) spot (.*)$/.exec(normTags(line));
	if (!m) return null;
	const f = fields(m[3]);
	const at = String(f.at || "").split(",").map(Number);
	if (at.length < 2 || at.some((v) => !Number.isFinite(v))) return null;
	const near = String(f.near || "-").split(":");
	return {
		n: Number(f.n),
		t: Number(m[1]),
		bot: m[2],
		by: f.by,
		kind: f.kind,
		x: at[0],
		y: at[1],
		z: at[2] || 0,
		near: near[0],
		nearDist: near.length > 1 ? Number(near[1]) : null,
		half: f.half,
		side: f.side,
		team: f.team,
	};
}

// One [SHy-WARDREC] note line (a chat line typed while recording) -> { n, t, by, chat, text }, else null.
function parseNote(line) {
	const m = /\[SHy-WARDREC\] t=(-?\d+) (\S+) note n=(\d+) chat=(\S+) text=(.*)$/.exec(normTags(line));
	if (!m) return null;
	return { t: Number(m[1]), by: m[2], n: Number(m[3]), chat: m[4], text: m[5].trim() };
}

// Spots with the notes typed after each one (a note carries the number of the last spot recorded before it; n=0
// notes, typed before the first ping, go to spots.looseNotes).
function readSpots(text) {
	const spots = [];
	const loose = [];
	for (const line of lastGame(text.split(/\r?\n/))) {
		const spot = parseSpot(line);
		if (spot) {
			spot.notes = [];
			spots.push(spot);
			continue;
		}
		const note = parseNote(line);
		if (!note) continue;
		let owner = null;
		for (let i = spots.length - 1; i >= 0 && owner === null; i--) if (spots[i].n === note.n) owner = spots[i];
		if (owner) owner.notes.push(note);
		else loose.push(note);
	}
	spots.looseNotes = loose;
	return spots;
}

function noteText(s) {
	return (s.notes || []).map((x) => `${clock(x.t)} ${x.text}`).join(" | ");
}

function clock(t) {
	const sign = t < 0 ? "-" : "";
	const s = Math.abs(t);
	return `${sign}${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, "0")}`;
}

function table(spots) {
	if (spots.length === 0) return "no [SHy-WARDREC] spots in this game (type !wardrec in team chat, then ping)";
	const rows = spots.map((s) =>
		[
			String(s.n).padStart(3),
			clock(s.t).padStart(6),
			(s.kind === "sentry" ? "sentry" : "obs").padEnd(6),
			`${s.x},${s.y}`.padEnd(13),
			`${s.half}/${s.side}`.padEnd(14),
			`${s.near}:${s.nearDist === null ? "-" : s.nearDist}`.padEnd(20),
			`${s.by} (${s.team})`,
		].join("  ")
	);
	const out = ["  n    time  kind    at             half/side       near                  by"];
	spots.forEach((s, i) => {
		out.push(rows[i]);
		for (const x of s.notes || []) out.push(`         note ${clock(x.t)} (${x.chat}): ${x.text}`);
	});
	for (const x of spots.looseNotes || []) out.push(`  note before any spot ${clock(x.t)} (${x.chat}): ${x.text}`);
	return out.join("\n");
}

// Entries in the format of the spot tables in bots/lib/systems/ward.lua.
function lua(spots, role) {
	return spots
		.map(
			(s) =>
				`\t{ location = Vector(${s.x}, ${s.y}, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "${role}", ` +
				`side = "${s.half}" }, -- spot ${s.n} (${s.kind === "sentry" ? "sentry" : "obs"}) ${clock(s.t)} by ` +
				`${s.by} (${s.team}, ${s.side} half), near ${s.near}:${s.nearDist === null ? "-" : s.nearDist}` +
				((s.notes || []).length > 0 ? ` -- note: ${noteText(s)}` : "")
		)
		.join("\n");
}

function selfTest() {
	const text = [
		"12/20 06:00:00 [VScript] [SHy-BUILD] version=old team=radiant",
		"12/20 06:00:01 [VScript] [SHy-WARDREC] t=5 lion spot n=1 by=x kind=observer at=1,2,3 near=uber1:9 half=dire side=enemy team=radiant",
		"12/20 07:00:00 [VScript] [SHy-BUILD] version=new team=radiant",
		"12/20 07:00:00 [VScript] [SHy-BUILD] version=new team=dire",
		"12/20 07:01:00 [VScript] [SHy-WARDREC] t=40 juggernaut mode=on spots=0 team=radiant",
		"12/20 07:01:05 [VScript] [SHy-WARDREC] t=45 lion spot n=1 by=juggernaut kind=observer at=-1386,-171,128 near=radiantEarly1:0 half=radiant side=own team=radiant",
		"12/20 07:01:06 [VScript] [SHy-WARDREC] t=46 lion dup n=1 kind=observer at=-1380,-171",
		"12/20 07:01:07 [VScript] [SHy-WARDREC] t=47 juggernaut note n=1 chat=all text=own side, before 3:00 = early",
		"12/20 07:01:09 [VScript] [OHA-WARDREC] t=125 lion spot n=2 by=juggernaut kind=sentry at=632,-281,128 near=direEarly3:4 half=dire side=enemy team=radiant",
	].join("\n");
	const spots = readSpots(text);
	const check = (ok, what) => {
		if (!ok) throw new Error(`self-test failed: ${what}`);
	};
	check(spots.length === 2, `two spots of the last game, got ${spots.length}`);
	check(spots[0].kind === "observer" && spots[0].x === -1386 && spots[0].y === -171, "first spot");
	check(spots[0].notes.length === 1 && spots[0].notes[0].text === "own side, before 3:00 = early", "note on spot 1");
	check(spots[0].notes[0].chat === "all" && spots[1].notes.length === 0, "note chat and spot 2 without a note");
	check(spots[1].kind === "sentry" && spots[1].side === "enemy" && spots[1].nearDist === 4, "second spot (old tag)");
	check(clock(125) === "2:05" && clock(-30) === "-0:30", "clock");
	const out = lua(spots, "TODO");
	check(
		out.split("\n")[1].startsWith(
			'\t{ location = Vector(632, -281, 0), plant_time_obs = 0, plant_time_sentry = 0, role = "TODO", side = "dire" },'
		),
		"lua entry"
	);
	check(parseArgs(["x.log", "--lua", "--game", "7"]).game === "7", "args");
	console.log("ward-spots self-test: ok");
}

function main() {
	const o = parseArgs(process.argv.slice(2));
	if (o.help) {
		console.log(fs.readFileSync(__filename, "utf8").split("\n").slice(1, 15).join("\n"));
		return;
	}
	if (o.selfTest) return selfTest();
	const file = pickLog(o);
	const spots = readSpots(fs.readFileSync(file, "utf8"));
	const gameMatch = /game-(\d+)_/.exec(path.basename(file));
	console.log(`${path.basename(file)}: ${spots.length} ward spot(s)`);
	console.log(table(spots));
	if (o.lua && spots.length > 0) {
		console.log("\n-- For a spot table in bots/lib/systems/ward.lua. Set role (--role) and check side (map half by x + y) first:");
		console.log(lua(spots, o.role));
	}
	if (o.write && spots.length > 0) {
		const dir = path.join(LOCAL_DIR, "ward-spots");
		fs.mkdirSync(dir, { recursive: true });
		const name = gameMatch ? `game-${gameMatch[1]}.json` : `${path.basename(file).replace(/\.[^.]*$/, "")}.json`;
		const out = path.join(dir, name);
		const data = { log: path.basename(file), game: gameMatch ? Number(gameMatch[1]) : null, spots, looseNotes: spots.looseNotes };
		fs.writeFileSync(out, JSON.stringify(data, null, "\t") + "\n");
		console.log(`\nwrote ${path.relative(path.join(__dirname, ".."), out)}`);
	}
}

try {
	main();
} catch (err) {
	console.error(`ward-spots: ${err.message}`);
	process.exit(1);
}
