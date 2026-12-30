#!/usr/bin/env node
// Where the timed script time of a game goes (#543): by entry point, by part of ItemUsageThink, by named helper and
// by hero, in ms per server tick with all bots added up. Reads the 5-minute lines of bots/lib/systems/perf.lua:
// [SHy-PERFALL] (every entry point and every helper) and [SHy-PERFSUM] (the parts, and the totals).
//
//   node tools/perf-split.js <log> [<log> ...] [--from <game s>] [--to <game s>] [--rows 20]
//
// <log>    A split match log (local/match-logs/game-NNN_*.log) or a console log with one game in it. With several
//          logs every name gets its mean over the games and its lowest and highest game.
// --from, --to  Only the 5-minute windows inside these game seconds.
// --rows   Rows per table (20 by default).
//
// A log from before [SHy-PERFALL] has only the six biggest entry points and ten biggest helpers of each bot's line:
// the tool then says which share of the script time has a name. With [SHy-PERFALL] it is all of it.
// ms per tick = ms / (game seconds x 30). calls/s is per script instance (the seconds of every line added up): 30 for
// a call made on every tick.
// The first window of a game also holds the frames of the hero pick, when the game clock stands still (about 390 s of
// calls in a window that says 300 s), so a whole game reads about 3% high: --from 0 leaves that window out.
"use strict";
const fs = require("fs");

const args = process.argv.slice(2);
function option(name, fallback) {
	const i = args.indexOf(name);
	if (i < 0) return fallback;
	const value = args[i + 1];
	args.splice(i, 2);
	return Number(value);
}
const from = option("--from", -Infinity);
const to = option("--to", Infinity);
const rows = option("--rows", 20);
if (args.length === 0) {
	console.error("Usage: node tools/perf-split.js <log> [<log> ...] [--from <game s>] [--to <game s>] [--rows 20]");
	process.exit(1);
}

const SUM = /\[(?:SHy|OHA)-PERFSUM\] t=(-?\d+) (\S+) why=total ms\/s=([\d.]+) calls=(\d+) window=(\d+)s top=(\S+) parts=(\S+) detail=(\S+)/;
const ALL = /\[SHy-PERFALL\] t=(-?\d+) (\S+) kind=(\w+) window=(\d+)s line=\d+\/\d+ total=\d+ms list=(\S+)/;
const ENTRY = /^(.+)=([\d.]+)ms(?:\/(\d+))?$/;

function add(map, key, value) {
	map[key] = (map[key] || 0) + value;
}
function eat(text, map, calls) {
	let sum = 0;
	for (const entry of text.split(",")) {
		const m = ENTRY.exec(entry);
		if (!m) continue;
		add(map, m[1], Number(m[2]));
		if (calls && m[3] !== undefined) add(calls, m[1], Number(m[3]));
		sum += Number(m[2]);
	}
	return sum;
}

// Game seconds the windows cover, each second once. Not the windows of one name added up: a second script instance
// under the hero's name prints its own lines and would count its seconds twice (games 326 to 331: Dazzle's Nothl
// Projection, `[SHy-INSTANCE] dazzle second-instance`, read as a game 1.4 to 1.7 times its length).
function covered(windows) {
	windows.sort((a, b) => a[0] - b[0]);
	let seconds = 0;
	let end = -Infinity;
	for (const [start, stop] of windows) {
		if (stop <= end) continue;
		seconds += stop - Math.max(start, end);
		end = stop;
	}
	return seconds;
}

function readGame(file) {
	const game = { file, total: 0, windows: [], unitSeconds: 0, hero: {}, parts: {}, lines: 0 };
	const sum = { fn: {}, calls: {}, detail: {}, named: 0 };
	const all = { fn: {}, calls: {}, detail: {}, named: 0, lines: 0 };
	for (const line of fs.readFileSync(file, "latin1").split(/\r?\n/)) {
		let m = SUM.exec(line);
		if (m) {
			const t = Number(m[1]);
			const window = Number(m[5]);
			if (t - window < from || t > to) continue;
			const ms = Number(m[3]) * window;
			game.total += ms;
			game.lines++;
			add(game.hero, m[2], ms);
			game.windows.push([t - window, t]);
			game.unitSeconds += window;
			sum.named += eat(m[6], sum.fn, sum.calls);
			eat(m[7], game.parts);
			eat(m[8], sum.detail);
			continue;
		}
		m = ALL.exec(line);
		if (m) {
			const t = Number(m[1]);
			if (t - Number(m[4]) < from || t > to) continue;
			all.lines++;
			if (m[3] === "fn") all.named += eat(m[5], all.fn, all.calls);
			else if (m[3] === "detail") eat(m[5], all.detail);
		}
	}
	const full = all.lines > 0;
	const source = full ? all : sum;
	game.full = full;
	game.fn = source.fn;
	game.calls = source.calls;
	game.detail = full ? all.detail : sum.detail;
	game.named = source.named;
	game.gameSeconds = covered(game.windows);
	game.ticks = game.gameSeconds * 30;
	game.bots = Object.keys(game.hero).length;
	return game;
}

const games = args.map(readGame).filter((game) => {
	if (game.lines === 0) console.error(`${game.file}: no [SHy-PERFSUM] line, left out`);
	return game.lines > 0;
});
if (games.length === 0) process.exit(1);

const mean = (list) => list.reduce((a, b) => a + b, 0) / list.length;
const perTick = games.map((game) => game.total / game.ticks);
const spread = (list, digits) =>
	games.length > 1 ? ` (${Math.min(...list).toFixed(digits)} to ${Math.max(...list).toFixed(digits)})` : "";

console.log(
	`${games.length} game${games.length > 1 ? "s" : ""}: ${games.map((game) => `${(game.gameSeconds / 60).toFixed(0)} min, ${game.bots} bots`).join("; ")}`
);
console.log(`timed script per tick: ${mean(perTick).toFixed(2)} ms${spread(perTick, 2)}`);
const namedShare = games.map((game) => (100 * game.named) / game.total);
console.log(
	`entry points with a name: ${mean(namedShare).toFixed(0)}% of it` +
		(games.every((game) => game.full)
			? " ([SHy-PERFALL]: every entry point)"
			: " (a log without [SHy-PERFALL] names only the six biggest of each bot's 5 minutes)")
);

function table(title, key, extra) {
	const names = new Set();
	for (const game of games) for (const name of Object.keys(game[key])) names.add(name);
	const list = [...names]
		.map((name) => {
			const ms = games.map((game) => (game[key][name] || 0) / game.ticks);
			const share = games.map((game) => (100 * (game[key][name] || 0)) / game.total);
			return { name, ms, share, mean: mean(ms) };
		})
		.sort((a, b) => b.mean - a.mean);
	console.log(`\n${title} (${list.length} names; ms per tick, share of the timed script)`);
	for (const row of list.slice(0, rows)) {
		console.log(
			`  ${row.name.padEnd(32)} ${row.mean.toFixed(3)}${spread(row.ms, 3)}  ${mean(row.share).toFixed(1)}%` +
				(extra ? extra(row.name) : "")
		);
	}
	const rest = list.slice(rows);
	if (rest.length > 0) {
		console.log(`  the other ${rest.length}: ${rest.reduce((a, row) => a + row.mean, 0).toFixed(3)}`);
	}
}

table("By entry point", "fn", (name) => {
	const perSecond = [];
	const each = [];
	for (const game of games) {
		const calls = game.calls[name];
		if (!calls) continue;
		perSecond.push(calls / game.unitSeconds);
		each.push((1000 * game.fn[name]) / calls);
	}
	return perSecond.length > 0
		? `  ${mean(perSecond).toFixed(1)} calls/s a bot, ${mean(each).toFixed(0)} us each`
		: "";
});
table("Parts of ItemUsageThink", "parts");
table("Named helpers (inside the entry points above)", "detail");
table("By hero", "hero");
