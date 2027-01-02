#!/usr/bin/env node
// Where the timed script time of a game goes (#543): by entry point, by part of ItemUsageThink, by named helper and
// by hero, in ms per server tick with all bots added up. Reads the 5-minute lines of bots/lib/systems/perf.lua:
// [SHy-PERFALL] (every entry point and every helper) and [SHy-PERFSUM] (the parts, and the totals). With
// [SHy-PERFALLOC] lines it adds which code allocates: kb of Lua memory per game second, all bots added up.
//
//   node tools/perf-split.js <log> [<log> ...] [--from <game s>] [--to <game s>] [--rows 20] [--windows]
//
// <log>    A split match log (local/match-logs/game-NNN_*.log) or a console log with one game in it. With several
//          logs every name gets its mean over the games and its lowest and highest game.
// --from, --to  Only the 5-minute windows inside these game seconds.
// --rows   Rows per table (20 by default).
// --windows  Instead of the tables over the whole game: tables with a column for every 5 game minutes (the minute
//          the window ends at), per game. For the entry points: ms per tick, the total ms of the window, the calls
//          in it and the time of one call (us), all bots added up. For the parts of ItemUsageThink: ms per tick
//          (the parts have no call count). It shows whether a name's time grows as the game goes on, and whether
//          that is more calls or slower calls. A last window shorter than 5 minutes is added to the column before
//          it, so that column's totals and calls are for more than 5 minutes.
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
function flag(name) {
	const i = args.indexOf(name);
	if (i < 0) return false;
	args.splice(i, 1);
	return true;
}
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
const byWindow = flag("--windows");
if (args.length === 0) {
	console.error(
		"Usage: node tools/perf-split.js <log> [<log> ...] [--from <game s>] [--to <game s>] [--rows 20] [--windows]"
	);
	process.exit(1);
}

const SUM = /\[(?:SHy|OHA)-PERFSUM\] t=(-?\d+) (\S+) why=total ms\/s=([\d.]+) calls=(\d+) window=(\d+)s top=(\S+) parts=(\S+) detail=(\S+)/;
const ALL = /\[SHy-PERFALL\] t=(-?\d+) (\S+) kind=(\w+) window=(\d+)s line=\d+\/\d+ total=\d+ms list=(\S+)/;
const ENTRY = /^(.+)=([\d.]+)ms(?:\/(\d+))?$/;
const ALLOC = /\[SHy-PERFALLOC\] t=(-?\d+) (\S+) kind=(\w+) window=(\d+)s line=\d+\/\d+ total=\d+kb list=(\S+)/;
const ENTRY_KB = /^(.+)=(\d+)kb(?:\/(\d+))?$/;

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

// One [SHy-PERFALLOC] list: kb into `map`, the calls a collection freed in into `swept`.
function eatKb(text, map, swept) {
	for (const entry of text.split(",")) {
		const m = ENTRY_KB.exec(entry);
		if (!m) continue;
		add(map, m[1], Number(m[2]));
		if (swept && m[3] !== undefined) add(swept, m[1], Number(m[3]));
	}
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

// Seconds of one --windows column: what one script instance covered, as the median over the hero names. The
// union of all the column's windows is too long when the lines do not end together: the two teams' lines end up to
// 14 s apart, and a second instance's lines (above) end anywhere (game 356: 55 s later, so every column from
// minute 29 on read 355 s instead of 300 and its ms per tick 15% low).
function columnSeconds(spansByName) {
	const seconds = Object.values(spansByName)
		.map(covered)
		.sort((a, b) => a - b);
	return seconds.length > 0 ? seconds[Math.floor((seconds.length - 1) / 2)] : 0;
}

function readGame(file) {
	const game = { file, total: 0, windows: [], unitSeconds: 0, hero: {}, parts: {}, lines: 0 };
	const sum = { fn: {}, calls: {}, detail: {}, named: 0 };
	const all = { fn: {}, calls: {}, detail: {}, named: 0, lines: 0 };
	const alloc = { fn: {}, swept: {}, part: {}, detail: {}, lines: 0 };
	// --windows: the same sums per 5-minute column. The teams' windows end a second or two apart, and a game's last
	// window is short: both land in the column of the nearest 5-minute mark.
	const columns = {};
	const column = (t) => {
		const key = Math.max(1, Math.round(t / 300));
		columns[key] = columns[key] || { total: 0, spans: {}, parts: {}, sumFn: {}, sumCalls: {}, allFn: {}, allCalls: {}, end: t };
		columns[key].end = Math.max(columns[key].end, t);
		return columns[key];
	};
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
			const col = column(t);
			col.total += ms;
			(col.spans[m[2]] = col.spans[m[2]] || []).push([t - window, t]);
			eat(m[6], col.sumFn, col.sumCalls);
			eat(m[7], col.parts);
			eat(m[8], sum.detail);
			continue;
		}
		m = ALL.exec(line);
		if (m) {
			const t = Number(m[1]);
			if (t - Number(m[4]) < from || t > to) continue;
			all.lines++;
			if (m[3] === "fn") {
				all.named += eat(m[5], all.fn, all.calls);
				const col = column(t);
				eat(m[5], col.allFn, col.allCalls);
			} else if (m[3] === "detail") eat(m[5], all.detail);
			continue;
		}
		m = ALLOC.exec(line);
		if (m) {
			const t = Number(m[1]);
			if (t - Number(m[4]) < from || t > to) continue;
			alloc.lines++;
			if (m[3] === "fn") eatKb(m[5], alloc.fn, alloc.swept);
			else if (m[3] === "part") eatKb(m[5], alloc.part);
			else if (m[3] === "detail") eatKb(m[5], alloc.detail);
		}
	}
	game.alloc = alloc;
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
	game.columns = Object.keys(columns)
		.map(Number)
		.sort((a, b) => a - b)
		.map((key) => {
			const col = columns[key];
			return {
				end: col.end,
				total: col.total,
				ticks: columnSeconds(col.spans) * 30,
				fn: full ? col.allFn : col.sumFn,
				calls: full ? col.allCalls : col.sumCalls,
				parts: col.parts,
			};
		});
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

// --windows: one row per name, one column per 5 game minutes, all bots added up. `measure` turns a name's ms and
// calls in a column into the cell; a name the column does not have prints "-".
const MEASURES = {
	tick: { title: "ms per tick", cell: (ms, calls, col) => (ms / col.ticks).toFixed(2) },
	total: { title: "total ms in the window", cell: (ms) => ms.toFixed(0) },
	calls: { title: "calls in the window", cell: (ms, calls) => (calls > 0 ? String(calls) : "-") },
	each: { title: "us per call", cell: (ms, calls) => (calls > 0 ? ((1000 * ms) / calls).toFixed(0) : "-") },
};
function windowTable(game, title, key, measureName) {
	const measure = MEASURES[measureName];
	const sums = {};
	for (const col of game.columns) for (const [name, ms] of Object.entries(col[key])) add(sums, name, ms);
	const names = Object.keys(sums).sort((a, b) => sums[b] - sums[a]);
	const callsOf = (col, list) => (key === "fn" ? list.reduce((a, name) => a + (col.calls[name] || 0), 0) : 0);
	const msOf = (col, list) => list.reduce((a, name) => a + (col[key][name] || 0), 0);
	const line = (label, list) =>
		`  ${label.padEnd(28)}${game.columns.map((col) => measure.cell(msOf(col, list), callsOf(col, list), col).padStart(7)).join("")}`;
	console.log(`\n${title}: ${measure.title} (${names.length} names; column = the game minute its 5 minutes end at)`);
	console.log(`  ${"".padEnd(28)}${game.columns.map((col) => String(Math.round(col.end / 60)).padStart(7)).join("")}`);
	if (key === "fn" && (measureName === "tick" || measureName === "total")) {
		console.log(
			`  ${"timed script".padEnd(28)}${game.columns.map((col) => measure.cell(col.total, 0, col).padStart(7)).join("")}`
		);
	}
	for (const name of names.slice(0, rows)) console.log(line(name, [name]));
	const rest = names.slice(rows);
	if (rest.length > 0 && measureName !== "each") console.log(line(`the other ${rest.length}`, rest));
}
if (byWindow) {
	for (const game of games) {
		if (games.length > 1) console.log(`\n${game.file}`);
		for (const measureName of ["tick", "total", "calls", "each"]) windowTable(game, "By entry point", "fn", measureName);
		windowTable(game, "Parts of ItemUsageThink", "parts", "tick");
	}
	process.exit(0);
}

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

// Which code allocates ([SHy-PERFALLOC]): kb per game second with all bots added up. `whole` gives the kb a share is
// taken of, per game.
function allocTable(title, key, whole, extra) {
	const with_ = games.filter((game) => Object.keys(game.alloc[key]).length > 0);
	if (with_.length === 0) return;
	const names = new Set();
	for (const game of with_) for (const name of Object.keys(game.alloc[key])) names.add(name);
	const range = (list, digits) =>
		with_.length > 1 ? ` (${Math.min(...list).toFixed(digits)} to ${Math.max(...list).toFixed(digits)})` : "";
	const list = [...names]
		.map((name) => {
			const kb = with_.map((game) => (game.alloc[key][name] || 0) / game.gameSeconds);
			const share = with_.map((game) => (100 * (game.alloc[key][name] || 0)) / whole(game));
			return { name, kb, share, mean: mean(kb) };
		})
		.sort((a, b) => b.mean - a.mean);
	console.log(`\n${title} (${list.length} names; kb per game second, share)`);
	for (const row of list.slice(0, rows)) {
		console.log(
			`  ${row.name.padEnd(32)} ${row.mean.toFixed(0)}${range(row.kb, 0)}  ${mean(row.share).toFixed(1)}%` +
				(extra ? extra(row.name, with_) : "")
		);
	}
	const rest = list.slice(rows);
	if (rest.length > 0) console.log(`  the other ${rest.length}: ${rest.reduce((a, row) => a + row.mean, 0).toFixed(0)}`);
}
const sumOf = (map) => Object.values(map).reduce((a, b) => a + b, 0);
const withAlloc = games.filter((game) => game.alloc.lines > 0);
if (withAlloc.length > 0) {
	const perSecond = withAlloc.map((game) => sumOf(game.alloc.fn) / game.gameSeconds);
	const sweptShare = withAlloc.map((game) => (100 * sumOf(game.alloc.swept)) / sumOf(game.calls));
	console.log(
		`\nLua memory allocated inside the timed calls: ${mean(perSecond).toFixed(0)} kb per game second, all bots` +
			` (${withAlloc.length} game${withAlloc.length > 1 ? "s" : ""}). A lower bound: ${mean(sweptShare).toFixed(1)}% of the calls ended with` +
			" less memory than they started with (a collection freed in them) and are not in it."
	);
	allocTable("Memory by entry point", "fn", (game) => sumOf(game.alloc.fn), (name, list) => {
		const share = list
			.filter((game) => game.calls[name] > 0)
			.map((game) => (100 * (game.alloc.swept[name] || 0)) / game.calls[name]);
		return share.length > 0 ? `  ${mean(share).toFixed(1)}% of its calls left out` : "";
	});
	allocTable("Memory by part of ItemUsageThink (share of ItemUsageThink's)", "part", (game) => game.alloc.fn.ItemUsageThink || 1);
	allocTable("Memory by step of a desire (share of all)", "detail", (game) => sumOf(game.alloc.fn));
}
