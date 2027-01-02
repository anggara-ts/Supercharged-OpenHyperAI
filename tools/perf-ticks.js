#!/usr/bin/env node
// Reads the [SHy-PERFTICK] lines of a game (#543, bots/lib/systems/perf_tick.lua): a team's timed script time per
// server tick, with the desire rounds and heavy item thinks that tick carried. It answers "how uneven is the script
// time from tick to tick, and is a dear tick one that carries several bots' desire rounds, several heavy item thinks,
// or a collection?".
//
//   node tools/perf-ticks.js <log> [--game N] [--from <game s>] [--to <game s>]
//
// <log>     A console log or a split match log (local/match-logs/game-NNN_*.log).
// --game N  A console log can hold several games; the last one is read, --game 1 is the first.
// --from, --to  Only the window lines that end in this span of game seconds, and the samples inside it.
//
// What it prints, per team:
//   spread    ticks, mean ms a tick, its standard deviation, and the share of ticks of 4 ms / 8 ms and more.
//   explained how much of that variance lies between the groups of ticks with the same number of desire rounds, the
//             same number of heavy item thinks, or the same pair. "Rounds explain 60%" means: if every tick carried
//             the same share of the desire work, 60% of the tick-to-tick variance would be gone. The rest is inside
//             the groups (what the calls of one tick cost, and collections).
//   rounds    ticks by the number of bots whose modes were asked for a desire in them: share, mean ms, and the
//             share a team whose bots' rounds fell on ticks independently of each other would show (a binomial of
//             five bots, worked out per window line with that window's rate and added up: the rate changes over a
//             game). More ticks with 0 and with many rounds than that: the rounds come in clumps.
//   heavy     ticks by the number of bots whose item think ran its heavy part. No "if independent" column: a bot in
//             danger runs it on every tick and a calm one on every third, so no single rate describes them.
//   phase     from the sampled seconds: of the ticks with a heavy think, how many were followed by two ticks without
//             one (the N,0,0 pattern of calm bots that run the heavy part on the same tick).
//   dear      the ticks of 4 / 8 ms and more: mean ms, mean rounds, mean heavy thinks, share with a collection,
//             next to the same means over all ticks.
// And from the sampled seconds, where both teams printed the same ticks:
//   both teams per tick: the standard deviation of each team and of their sum, and what the sum's would be if the
//             two teams' dear ticks were independent. A sum above that: both teams are dear on the same ticks.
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
const FROM = Number(option("--from", -Infinity));
const TO = Number(option("--to", Infinity));
const file = args[0];
if (!file) {
	console.error("usage: node tools/perf-ticks.js <log> [--game N] [--from <game s>] [--to <game s>]");
	process.exit(2);
}

// One game = the lines up to the point where a team's game time goes backwards.
function readGames(text) {
	const games = [[]];
	const lastT = {};
	for (const raw of text.split(/\r?\n/)) {
		const at = raw.indexOf("[SHy-PERFTICK]");
		if (at < 0) continue;
		const body = raw.slice(at);
		const kv = {};
		for (const m of body.matchAll(/(\w+)=(\S+)/g)) kv[m[1]] = m[2];
		const t = Number(kv.t);
		if (kv.team === undefined || !Number.isFinite(t)) continue;
		if (lastT[kv.team] !== undefined && t < lastT[kv.team]) {
			games.push([]);
			for (const key of Object.keys(lastT)) delete lastT[key];
		}
		lastT[kv.team] = t;
		kv.kind = / window /.test(body) ? "window" : / sample /.test(body) ? "sample" : null;
		if (kv.kind) games[games.length - 1].push(kv);
	}
	return games.filter((g) => g.length > 0);
}

const list = (text) => String(text || "").split(",").map(Number);
const pct = (part, whole) => (whole > 0 ? ((100 * part) / whole).toFixed(1) + "%" : "-");
const fixed = (value, digits) => (Number.isFinite(value) ? value.toFixed(digits) : "-");

function choose(n, k) {
	let out = 1;
	for (let i = 1; i <= k; i++) out = (out * (n - k + i)) / i;
	return out;
}

// The window lines of one team added up.
function addWindows(lines) {
	const sum = { frames: 0, ms: 0, sq: 0, desire: 0, gcN: 0, gcMs: 0, over: {}, cells: {}, expected: {} };
	for (const kv of lines) {
		const frames = Number(kv.frames);
		const mean = Number(kv.ms);
		const sd = Number(kv.sd);
		if (!(frames > 0)) continue;
		sum.frames += frames;
		sum.ms += mean * frames;
		sum.sq += (sd * sd + mean * mean) * frames;
		sum.desire += Number(kv.desireMs) * frames;
		const gc = String(kv.gc).split("/").map(Number);
		sum.gcN += gc[0];
		sum.gcMs += gc[0] * gc[1];
		for (const key of Object.keys(kv)) {
			if (!/^over\d+$/.test(key)) continue;
			const [n, ms, rounds, heavy, withGc] = kv[key].split("/").map(Number);
			const o = (sum.over[key] = sum.over[key] || { n: 0, ms: 0, rounds: 0, heavy: 0, gc: 0 });
			o.n += n;
			o.ms += n * ms;
			o.rounds += n * rounds;
			o.heavy += n * heavy;
			o.gc += withGc;
		}
		if (kv.cells && kv.cells !== "-") {
			let rounds = 0;
			for (const cell of kv.cells.split(",")) {
				const [pair, n, ms] = cell.split(":");
				const c = (sum.cells[pair] = sum.cells[pair] || { n: 0, ms: 0 });
				c.n += Number(n);
				c.ms += Number(n) * Number(ms);
				rounds += Number(pair.split(".")[0]) * Number(n);
			}
			// What five bots would show in this window if each one's round fell on a tick independently of the others.
			const p = Math.min(1, rounds / frames / 5);
			for (let k = 0; k <= 5; k++) {
				sum.expected[k] = (sum.expected[k] || 0) + frames * choose(5, k) * p ** k * (1 - p) ** (5 - k);
			}
		}
	}
	return sum;
}

// Groups the cells by a key (rounds, heavy or the pair): [{ key, n, ms }] and the variance between the groups.
function grouped(sum, keyOf) {
	const groups = {};
	for (const [pair, cell] of Object.entries(sum.cells)) {
		const [rounds, heavy] = pair.split(".").map(Number);
		const key = keyOf(rounds, heavy);
		const g = (groups[key] = groups[key] || { key, n: 0, ms: 0 });
		g.n += cell.n;
		g.ms += cell.ms;
	}
	const mean = sum.ms / sum.frames;
	let between = 0;
	for (const g of Object.values(groups)) between += g.n * (g.ms / g.n - mean) ** 2;
	return { rows: Object.values(groups).sort((a, b) => a.key - b.key), between: between / sum.frames };
}

// expected: ticks per count that independent bots would show (desire rounds only), or null for no such column.
function countTable(title, rows, expected) {
	const total = rows.reduce((a, g) => a + g.n, 0);
	const perTick = rows.reduce((a, g) => a + g.key * g.n, 0) / total;
	console.log(`  ${title}: ${fixed(perTick, 2)} a tick (${fixed(perTick * 30, 1)} a second)`);
	console.log("    count   ticks    share" + (expected ? "   if independent" : "") + "   mean ms");
	for (const g of rows) {
		console.log(
			"    " +
				String(g.key).padStart(5) +
				String(g.n).padStart(8) +
				pct(g.n, total).padStart(9) +
				(expected ? pct(expected[g.key] || 0, total).padStart(17) : "") +
				fixed(g.ms / g.n, 2).padStart(10),
		);
	}
}

function report(team, lines) {
	const sum = addWindows(lines);
	if (sum.frames === 0) return;
	const mean = sum.ms / sum.frames;
	const variance = Math.max(0, sum.sq / sum.frames - mean * mean);
	console.log(`\nteam ${team}: ${lines.length} window lines`);
	const over = Object.keys(sum.over).sort((a, b) => Number(a.slice(4)) - Number(b.slice(4)));
	console.log(
		`  spread: ${sum.frames} ticks, mean ${fixed(mean, 2)} ms, sd ${fixed(Math.sqrt(variance), 2)} ms` +
			over.map((key) => `, ${key.slice(4)} ms and more ${pct(sum.over[key].n, sum.frames)}`).join("") +
			`; inside GetDesire calls ${fixed(sum.desire / sum.frames, 2)} ms a tick (${pct(sum.desire, sum.ms)})`,
	);
	const byRounds = grouped(sum, (rounds) => rounds);
	const byHeavy = grouped(sum, (_, heavy) => heavy);
	const byPair = grouped(sum, (rounds, heavy) => rounds * 10 + heavy);
	console.log(
		`  explained: rounds ${pct(byRounds.between, variance)}, heavy item thinks ${pct(byHeavy.between, variance)}, ` +
			`both ${pct(byPair.between, variance)} of the variance (${fixed(variance, 2)} ms2); ` +
			`sd left inside the groups ${fixed(Math.sqrt(Math.max(0, variance - byPair.between)), 2)} ms`,
	);
	countTable("desire rounds", byRounds.rows, sum.expected);
	countTable("heavy item thinks", byHeavy.rows, null);
	const allRounds = byRounds.rows.reduce((a, g) => a + g.key * g.n, 0) / sum.frames;
	const allHeavy = byHeavy.rows.reduce((a, g) => a + g.key * g.n, 0) / sum.frames;
	console.log("  dear ticks      ticks   mean ms   rounds   heavy   with a collection");
	console.log(
		"    all       " +
			String(sum.frames).padStart(8) +
			fixed(mean, 2).padStart(10) +
			fixed(allRounds, 2).padStart(9) +
			fixed(allHeavy, 2).padStart(8) +
			pct(sum.gcN, sum.frames).padStart(12),
	);
	for (const key of over) {
		const o = sum.over[key];
		console.log(
			`    ${(">=" + key.slice(4) + " ms").padEnd(10)}` +
				String(o.n).padStart(8) +
				fixed(o.ms / o.n, 2).padStart(10) +
				fixed(o.rounds / o.n, 2).padStart(9) +
				fixed(o.heavy / o.n, 2).padStart(8) +
				pct(o.gc, o.n).padStart(12),
		);
	}
	console.log(`    a collection: ${sum.gcN} ticks, mean ${fixed(sum.gcMs / sum.gcN, 2)} ms`);
}

function sd(values) {
	const mean = values.reduce((a, b) => a + b, 0) / values.length;
	return Math.sqrt(values.reduce((a, b) => a + (b - mean) ** 2, 0) / values.length);
}

// Calm bots run the heavy part on every third tick. If they do it on the same tick, a sampled second reads N,0,0.
function heavyPhase(samples) {
	for (const team of [...new Set(samples.map((kv) => kv.team))].sort()) {
		let withHeavy = 0;
		let thenTwoEmpty = 0;
		let ticks = 0;
		let seconds = 0;
		for (const kv of samples) {
			if (kv.team !== team) continue;
			const heavy = list(kv.heavy);
			seconds += 1;
			ticks += heavy.length;
			for (let i = 0; i + 2 < heavy.length; i++) {
				if (heavy[i] > 0) {
					withHeavy += 1;
					if (heavy[i + 1] === 0 && heavy[i + 2] === 0) thenTwoEmpty += 1;
				}
			}
		}
		if (seconds === 0) continue;
		console.log(
			`  phase, team ${team}: ${seconds} sampled seconds, ${ticks} ticks; of ${withHeavy} ticks with a heavy item think, ` +
				`${pct(thenTwoEmpty, withHeavy)} were followed by two ticks without one`,
		);
	}
}

// Both teams' sampled ticks joined by game second and the tick's place in it.
function bothTeams(samples) {
	const teams = [...new Set(samples.map((kv) => kv.team))].sort();
	if (teams.length !== 2) return;
	const ticks = {};
	for (const kv of samples) {
		const at = list(kv.at);
		const ms = list(kv.ms);
		for (let i = 0; i < at.length; i++) {
			const key = kv.sec + ":" + at[i];
			(ticks[key] = ticks[key] || {})[kv.team] = ms[i];
		}
	}
	const a = [];
	const b = [];
	for (const tick of Object.values(ticks)) {
		if (tick[teams[0]] === undefined || tick[teams[1]] === undefined) continue;
		a.push(tick[teams[0]]);
		b.push(tick[teams[1]]);
	}
	if (a.length < 30) return;
	const both = a.map((value, i) => value + b[i]);
	const meanA = a.reduce((x, y) => x + y, 0) / a.length;
	const meanB = b.reduce((x, y) => x + y, 0) / b.length;
	const cov = a.reduce((x, value, i) => x + (value - meanA) * (b[i] - meanB), 0) / a.length;
	const sdA = sd(a);
	const sdB = sd(b);
	console.log(
		`\nboth teams per tick (${a.length} sampled ticks in both teams' lines, ${Object.keys(ticks).length} in either):`,
	);
	console.log(
		`  team ${teams[0]} mean ${fixed(meanA, 2)} sd ${fixed(sdA, 2)} ms; team ${teams[1]} mean ${fixed(meanB, 2)} sd ${fixed(sdB, 2)} ms`,
	);
	console.log(
		`  sum mean ${fixed(meanA + meanB, 2)} sd ${fixed(sd(both), 2)} ms; if independent ${fixed(Math.sqrt(sdA * sdA + sdB * sdB), 2)} ms; ` +
			`correlation ${fixed(cov / (sdA * sdB), 2)}`,
	);
	const sorted = [...both].sort((x, y) => x - y);
	const median = sorted[Math.floor(sorted.length / 2)];
	const above = (ms) => pct(both.filter((value) => value >= median + ms).length, both.length);
	console.log(`  sum median ${fixed(median, 2)} ms; 5 ms or more above it ${above(5)}, 8 ms or more ${above(8)}`);
}

const games = readGames(fs.readFileSync(file, "latin1"));
if (games.length === 0) {
	console.log("no [SHy-PERFTICK] line in " + file + " (the probe is in builds with #543's per-tick probe, console lines on)");
	process.exit(0);
}
const game = games[gameIndex ? Number(gameIndex) - 1 : games.length - 1];
if (!game) {
	console.error(`--game ${gameIndex}: the log has ${games.length} game(s)`);
	process.exit(2);
}
const inSpan = (kv) => Number(kv.t) >= FROM && Number(kv.t) <= TO;
const windows = game.filter((kv) => kv.kind === "window" && inSpan(kv));
const samples = game.filter((kv) => kv.kind === "sample" && inSpan(kv));
console.log(`${file}: game ${gameIndex || games.length} of ${games.length}, ${windows.length} window lines, ${samples.length} sampled seconds`);
for (const team of [...new Set(windows.map((kv) => kv.team))].sort()) {
	report(team, windows.filter((kv) => kv.team === team));
}
console.log("");
heavyPhase(samples);
bothTeams(samples);
