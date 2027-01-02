#!/usr/bin/env node
// Reads the [SHy-PERFSEC] lines of a game (#543, bots/lib/systems/perf_second.lua): per game second, the wall time of
// the second, both teams' timed script time and what was on the map. It answers "is a second with a fight, or with
// more enemies in sight, dearer than its neighbours, and is the extra time ours?".
//
//   node tools/perf-seconds.js <log> [--game N] [--block 300] [--timescale 4] [--json <file>]
//
// <log>     A console log or a split match log (local/match-logs/game-NNN_*.log).
// --game N  A console log can hold several games; the last one is read, --game 1 is the first.
// --block   Game seconds per row of the first table and per baseline of the others (300 by default).
// --timescale  The server's host_timescale (4 by default, as tools/headless-game.js sets it). A game second cannot take
//           less wall time than 1000 / timescale ms: seconds at that floor are capped by the clock, not by the CPU, so
//           their tick ms is too high. The share of such seconds is printed; it must be near zero.
// --json    Also write one row per game second, e.g. to join a frame capture.
//
// What the columns mean:
//   tick ms    wall time of the second / 30 ticks. Only a headless game (docs/HEADLESS_GAME.md) runs as fast as the CPU
//              allows, so only there is it the cost of a server tick. A lobby game plays in real time: it reads 33.3.
//   script ms  both teams' timed script time per tick (every Perf.Wrap call).
//   rest ms    tick ms less script ms: the engine's own share (headless only). The probe's own read is in it.
//   probe ms   what reading the state cost per tick (probeMs=): the probe's own cost, in rest ms and in no other line.
//   near       heroes with an enemy hero within 1600, both teams added up (0 to 10): the fight marker.
//   push, def, lane, farm  bots in a push-tower, defend-tower, laning or farm mode, both teams added up.
//   seen       enemy heroes in the two teams' unit lists, added up (illusions and clones are in the list, so it can
//              pass 10).
// A line whose seconds are not one game second each (span differs from n: a stall or a skipped second) is left out.
// The class tables compare each second with the median of its own block, so a game's slow growth does not count as
// a fight effect. A class's value is the median of those differences, not the mean: a second with a collection or one
// long call is many times dearer than its neighbours and would lift every class's mean. "+-" is the standard error
// of that median, from the median absolute deviation.
"use strict";
const fs = require("fs");

const args = process.argv.slice(2);
function option(name, fallback) {
	const i = args.indexOf(name);
	if (i < 0) return fallback;
	const value = args[i + 1];
	args.splice(i, 2);
	return value;
}
const gameIndex = option("--game", null);
const BLOCK = Number(option("--block", 300));
const TIMESCALE = Number(option("--timescale", 4));
const jsonOut = option("--json", null);
const file = args[0];
if (!file) {
	console.error("usage: node tools/perf-seconds.js <log> [--game N] [--block 300] [--timescale 4] [--json <file>]");
	process.exit(2);
}

const LISTS = ["wallMs", "ms", "calls", "peakMs", "gc", "probeMs", "alive", "atk", "ret", "push", "def", "lane", "farm", "hit", "near", "eHeroes", "eUnits"];

// One game = the lines up to the point where a team's game time goes backwards.
function readGames(text) {
	const games = [[]];
	const lastT = {};
	for (const raw of text.split(/\r?\n/)) {
		const at = raw.indexOf("[SHy-PERFSEC]");
		if (at < 0) continue;
		const kv = {};
		for (const m of raw.slice(at).matchAll(/(\w+)=(\S+)/g)) kv[m[1]] = m[2];
		const team = kv.team;
		const t = Number(kv.t);
		if (team === undefined || !Number.isFinite(t)) continue;
		if (lastT[team] !== undefined && t < lastT[team]) {
			games.push([]);
			for (const key of Object.keys(lastT)) delete lastT[key];
		}
		lastT[team] = t;
		const line = { team, from: Number(kv.from), n: Number(kv.n), span: Number(kv.span), wall: Number(kv.wall) };
		for (const key of LISTS) line[key] = String(kv[key] || "").split(",").map(Number);
		games[games.length - 1].push(line);
	}
	return games.filter((g) => g.length > 0);
}

// Per game second: both teams' values added up; the wall time is the mean of the teams' readings of it.
function seconds(lines) {
	const bySecond = new Map();
	const teams = new Set();
	let gapped = 0;
	for (const line of lines) {
		teams.add(line.team);
		if (Math.abs(line.span - line.n) > 0.5) {
			gapped++;
			continue;
		}
		for (let i = 0; i < line.n; i++) {
			const sec = line.from + i;
			let row = bySecond.get(sec);
			if (!row) {
				row = { sec, teams: 0, wallMs: 0, ms: 0, calls: 0, peakMs: 0, gc: 0, probe: 0, alive: 0, atk: 0, ret: 0, push: 0, def: 0, lane: 0, farm: 0, hit: 0, near: 0, seen: 0, eUnits: 0, unread: false };
				bySecond.set(sec, row);
			}
			row.teams++;
			row.wallMs += line.wallMs[i];
			row.ms += line.ms[i];
			row.calls += line.calls[i];
			row.peakMs = Math.max(row.peakMs, line.peakMs[i]);
			row.gc += line.gc[i];
			row.probe += line.probeMs[i] || 0;
			if (line.alive[i] < 0) row.unread = true;
			for (const [to, key] of [["alive", "alive"], ["atk", "atk"], ["ret", "ret"], ["push", "push"], ["def", "def"], ["lane", "lane"], ["farm", "farm"], ["hit", "hit"], ["near", "near"], ["seen", "eHeroes"], ["eUnits", "eUnits"]]) {
				row[to] += Math.max(0, line[key][i] || 0);
			}
		}
	}
	const rows = [...bySecond.values()].sort((a, b) => a.sec - b.sec);
	for (const row of rows) {
		row.wallMs /= row.teams;
		row.tick = row.wallMs / 30;
		row.script = row.ms / 30;
		row.probe /= 30;
		row.rest = row.tick - row.script;
	}
	return { rows, teams: teams.size, gapped };
}

const mean = (xs) => (xs.length ? xs.reduce((a, b) => a + b, 0) / xs.length : NaN);
function median(xs) {
	if (!xs.length) return NaN;
	const s = [...xs].sort((a, b) => a - b);
	const mid = s.length >> 1;
	return s.length % 2 ? s[mid] : (s[mid - 1] + s[mid]) / 2;
}
// Standard error of the median of xs, from the median absolute deviation (robust to the few very long seconds).
function medianError(xs) {
	if (xs.length < 2) return NaN;
	const m = median(xs);
	const mad = median(xs.map((x) => Math.abs(x - m)));
	return (1.2533 * 1.4826 * mad) / Math.sqrt(xs.length);
}
function correlation(xs, ys) {
	const mx = mean(xs);
	const my = mean(ys);
	let sxy = 0;
	let sxx = 0;
	let syy = 0;
	for (let i = 0; i < xs.length; i++) {
		sxy += (xs[i] - mx) * (ys[i] - my);
		sxx += (xs[i] - mx) ** 2;
		syy += (ys[i] - my) ** 2;
	}
	return sxx > 0 && syy > 0 ? sxy / Math.sqrt(sxx * syy) : NaN;
}
const fmt = (x, d = 2) => (Number.isFinite(x) ? x.toFixed(d) : "-");
const signed = (x, d = 2) => (Number.isFinite(x) ? (x >= 0 ? "+" : "") + x.toFixed(d) : "-");
const clock = (sec) => `${sec < 0 ? "-" : ""}${Math.floor(Math.abs(sec) / 60)}:${String(Math.abs(sec) % 60).padStart(2, "0")}`;
function table(head, body) {
	const all = [head, ...body];
	const width = head.map((_, c) => Math.max(...all.map((r) => String(r[c]).length)));
	for (const r of all) console.log(r.map((cell, c) => String(cell).padStart(width[c])).join("  "));
}

const games = readGames(fs.readFileSync(file, "utf8"));
if (!games.length) {
	console.log("no [SHy-PERFSEC] line in " + file + " (the probe is in builds with #543's per-second probe, console lines on)");
	process.exit(1);
}
const picked = gameIndex === null ? games.length : Number(gameIndex);
const { rows: allRows, teams, gapped } = seconds(games[picked - 1] || games[games.length - 1]);
// Seconds both teams reported and the game was running in (a pause or a stall makes one second very long).
const typical = median(allRows.map((r) => r.wallMs));
const rows = allRows.filter((r) => r.teams === teams && r.sec >= 0 && r.wallMs < typical * 3);
const headless = typical < 900;
console.log(`game ${picked} of ${games.length}: ${allRows.length} game seconds from ${clock(allRows[0].sec)} to ${clock(allRows[allRows.length - 1].sec)}, ${teams} team(s) reporting`);
console.log(`kept ${rows.length} (from 0:00 on, every team reporting, wall time under 3x the median); lines left out for a gap: ${gapped}`);
console.log(
	headless
		? `median wall time per game second ${fmt(typical, 0)} ms: a sped-up game (${fmt(1000 / typical, 1)}x), tick ms is the cost of a server tick`
		: `median wall time per game second ${fmt(typical, 0)} ms: a real-time game, tick ms says nothing here; read script ms and join a frame capture (--json)`
);
if (headless) {
	const floor = 1000 / TIMESCALE;
	const capped = rows.filter((r) => r.wallMs < floor * 1.03).length;
	console.log(
		`seconds at the clock's floor (${fmt(floor, 0)} ms at host_timescale ${TIMESCALE}): ${capped} of ${rows.length} (${fmt((100 * capped) / Math.max(1, rows.length), 1)}%)` +
			(capped > rows.length * 0.02 ? " - TOO MANY: the server waited for the clock in those, their tick ms is too high and the quiet baseline is cut off" : "")
	);
}

for (const row of rows) row.block = Math.floor(row.sec / BLOCK);
const blocks = new Map();
for (const row of rows) {
	if (!blocks.has(row.block)) blocks.set(row.block, []);
	blocks.get(row.block).push(row);
}
console.log(`\nPer ${BLOCK} game seconds (medians of the seconds; near, seen, alive and units are means)`);
table(
	["from", "seconds", "tick ms", "script ms", "rest ms", "probe ms", "peak call ms", "alive", "near", "seen", "enemy units"],
	[...blocks.entries()].map(([block, list]) => [
		clock(block * BLOCK),
		list.length,
		fmt(median(list.map((r) => r.tick))),
		fmt(median(list.map((r) => r.script))),
		fmt(median(list.map((r) => r.rest))),
		fmt(mean(list.map((r) => r.probe)), 3),
		fmt(median(list.map((r) => r.peakMs)), 1),
		fmt(mean(list.map((r) => r.alive)), 1),
		fmt(mean(list.map((r) => r.near)), 1),
		fmt(mean(list.map((r) => r.seen)), 1),
		fmt(mean(list.map((r) => r.eUnits)), 0),
	])
);

// Each second against the median of its own block.
for (const list of blocks.values()) {
	const base = { tick: median(list.map((r) => r.tick)), script: median(list.map((r) => r.script)), rest: median(list.map((r) => r.rest)) };
	for (const row of list) row.dev = { tick: row.tick - base.tick, script: row.script - base.script, rest: row.rest - base.rest };
}
function classTable(title, key, classes) {
	console.log(`\n${title} (median difference from the median of the second's own ${BLOCK} s block, ms per tick)`);
	table(
		["class", "seconds", "tick", "+-", "script", "+-", "rest", "+-"],
		classes.map(([label, low, high]) => {
			const list = rows.filter((r) => r[key] >= low && r[key] <= high);
			const cells = [label, list.length];
			for (const part of ["tick", "script", "rest"]) {
				const xs = list.map((r) => r.dev[part]);
				cells.push(signed(median(xs)), fmt(medianError(xs)));
			}
			return cells;
		})
	);
}
const THIRDS = [["0-2", 0, 2], ["3-6", 3, 6], ["7+", 7, Infinity]];
classTable("By heroes with an enemy hero within 1600 (near)", "near", THIRDS);
classTable("By enemy heroes the two teams see (seen)", "seen", THIRDS);
classTable("By heroes an enemy hero damaged in the last second (hit)", "hit", [["0", 0, 0], ["1-2", 1, 2], ["3+", 3, Infinity]]);
classTable("By bots in a push-tower mode (push)", "push", THIRDS);
classTable("By bots in a defend-tower mode (def)", "def", THIRDS);
classTable("By bots in laning mode (lane)", "lane", THIRDS);
classTable("By bots in farm mode (farm)", "farm", THIRDS);
classTable("By heroes alive", "alive", [["0-6", 0, 6], ["7-9", 7, 9], ["10", 10, 10]]);

console.log("\nCorrelation over the kept seconds (difference from the block median)");
const dev = (part) => rows.map((r) => r.dev[part]);
table(
	["", "tick", "script", "rest"],
	[["near", "near"], ["seen", "seen"], ["hit", "hit"], ["push", "push"], ["def", "def"], ["lane", "lane"], ["farm", "farm"], ["enemy units", "eUnits"], ["script ms", "script"]].map(([label, key]) => [
		label,
		fmt(correlation(rows.map((r) => r[key]), dev("tick"))),
		key === "script" ? "-" : fmt(correlation(rows.map((r) => r[key]), dev("script"))),
		fmt(correlation(rows.map((r) => r[key]), dev("rest"))),
	])
);
if (!headless) console.log("\n(real-time game: the tick and rest columns are noise around 33.3 ms; only the script columns mean something)");

if (jsonOut) {
	fs.writeFileSync(jsonOut, JSON.stringify(rows.map(({ dev: _dev, block: _block, ...row }) => row)));
	console.log(`\nwrote ${rows.length} rows to ${jsonOut}`);
}
