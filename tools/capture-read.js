// Reads a CapFrameX capture of a Local Host lobby game without any line of our script (#543), so a game with Valve's
// default bots and a game with ours are read the same way.
//   node tools/capture-read.js <capture.json> <HH:MM:SS of the horn> [<HH:MM:SS of the end>] [--at <t,t,...>] [--curve]
// The two times are the console's stamps (local time, the capture's day) of
//   S:Gamerules: entering state 'DOTA_GAMERULES_STATE_GAME_IN_PROGRESS'   and   ..._POST_GAME'
// Per five game minutes: FPS, the frames that carry a server tick (about 30 a second) and the light frames between
// them, the CPU time of each kind, GPU time, long frames. --at adds the same figures for the 60 seconds from each
// given game second (the seconds a CPU recording covers, tools/cpu-trace.bat).
// --curve adds three reads per game second (docs/TICK_AND_PERFORMANCE.md, "Why a fight drops the FPS with our bots
// and hardly with Valve's"): the FPS by the second's tick-frame CPU time, the busiest tenth of seconds against the
// calmer half of their five minutes, and the step at each sunrise (every ten game minutes).
// A frame carries a tick when its CPU time lies above the valley of the CPU-time histogram (printed: check that the
// tick frames come to about 30 a second). A run of 3 or more seconds under 24 frames is the client out of focus
// (it sleeps 20 ms a frame there) and is left out.
const fs = require("fs");

const args = process.argv.slice(2);
const times = [];
let at = [];
let curve = false;
let file = null;
for (let i = 0; i < args.length; i++) {
	if (args[i] === "--at") at = args[++i].split(",").map(Number);
	else if (args[i] === "--curve") curve = true;
	else if (/^\d\d?:\d\d:\d\d$/.test(args[i])) times.push(args[i]);
	else file = args[i];
}
if (!file || times.length < 1) {
	console.error(
		"usage: node tools/capture-read.js <capture.json> <HH:MM:SS horn> [<HH:MM:SS end>] [--at <t,t,...>] [--curve]"
	);
	process.exit(1);
}

const capture = JSON.parse(fs.readFileSync(file, "utf8").replace(/^\uFEFF/, ""));
const data = capture.Runs[0].CaptureData;
const T = data.TimeInSeconds;
const frameMs = data.MsBetweenPresents;
const cpuMs = data.CpuActive;
const gpuMs = data.GpuActive;
const count = T.length;
const length = T[count - 1];

// the capture's file time is its end; a console stamp becomes a capture second through it
const endDate = new Date(capture.Info.CreationDate);
const startMs = endDate.getTime() - length * 1000;
function captureSecond(stamp) {
	const [h, m, s] = stamp.split(":").map(Number);
	const d = new Date(endDate);
	d.setHours(h, m, s, 0);
	const second = (d.getTime() - startMs) / 1000;
	return second > length + 60 ? second - 86400 : second; // a stamp from the evening before the capture's end
}
const horn = captureSecond(times[0]);
const end = times[1] ? captureSecond(times[1]) : length;

const median = (a) => (a.length ? [...a].sort((x, y) => x - y)[Math.floor(a.length / 2)] : NaN);
const mean = (a) => (a.length ? a.reduce((x, y) => x + y, 0) / a.length : NaN);
const cell = (x, digits, width) => (x == null || !isFinite(x) ? "-" : x.toFixed(digits)).padStart(width);

// the tick line: the emptiest 1 ms bin between the light frames' peak and the tick frames' peak
const hist = new Array(60).fill(0);
for (let i = 1; i < count; i++) if (T[i] > horn && T[i] < end) hist[Math.min(59, Math.floor(cpuMs[i]))]++;
let lightPeak = 1;
for (let i = 1; i < 8; i++) if (hist[i] > hist[lightPeak]) lightPeak = i;
let tickPeak = 10;
for (let i = 10; i < 60; i++) if (hist[i] > hist[tickPeak]) tickPeak = i;
let valley = lightPeak + 1;
for (let i = lightPeak + 1; i < tickPeak; i++) if (hist[i] < hist[valley]) valley = i;
const tickLine = valley + 0.5;

// seconds out of focus
const framesIn = new Map();
for (let i = 1; i < count; i++) {
	const s = Math.floor(T[i] - horn);
	framesIn.set(s, (framesIn.get(s) || 0) + 1);
}
const lastSecond = Math.floor(end - horn);
const skipped = new Set();
let run = [];
function closeRun() {
	if (run.length >= 3) for (const s of run) for (const k of [s - 1, s, s + 1]) skipped.add(k);
	run = [];
}
for (let s = 0; s <= lastSecond; s++) {
	if ((framesIn.get(s) || 0) < 24) run.push(s);
	else closeRun();
}
closeRun();

function figures(from, to) {
	const o = { seconds: new Set(), frames: 0, tickCpu: [], lightCpu: [], gpu: [], cpuSum: 0, over33: 0, over45: 0 };
	for (let i = 1; i < count; i++) {
		const g = T[i] - horn;
		if (g < from || g >= to || T[i] >= end) continue;
		const s = Math.floor(g);
		if (skipped.has(s)) continue;
		o.seconds.add(s);
		o.frames++;
		o.cpuSum += cpuMs[i];
		if (gpuMs) o.gpu.push(gpuMs[i]);
		(cpuMs[i] >= tickLine ? o.tickCpu : o.lightCpu).push(cpuMs[i]);
		if (frameMs[i] >= 33.4) o.over33++;
		if (frameMs[i] >= 45) o.over45++;
	}
	return o;
}
const HEAD =
	"  seconds    FPS  tick frames/s  light frames/s  tick CPU ms (median, mean)  light CPU ms  GPU ms  CPU ms/s  frames >=33.4 ms  >=45 ms";
function row(label, o) {
	const n = o.seconds.size;
	return (
		label +
		cell(n, 0, 9) +
		cell(o.frames / n, 1, 7) +
		cell(o.tickCpu.length / n, 1, 15) +
		cell(o.lightCpu.length / n, 1, 16) +
		cell(median(o.tickCpu), 1, 20) +
		cell(mean(o.tickCpu), 1, 8) +
		cell(median(o.lightCpu), 1, 14) +
		cell(median(o.gpu), 1, 8) +
		cell(o.cpuSum / n, 0, 10) +
		cell(o.over33, 0, 18) +
		cell(o.over45, 0, 9)
	);
}

console.log(
	`${file.replace(/^.*[\\/]/, "")}: ${length.toFixed(0)} s, horn at capture second ${horn.toFixed(1)}, game ${(end - horn).toFixed(0)} s`
);
console.log(
	`CPU time of a frame: light frames peak at ${lightPeak} ms, tick frames at ${tickPeak} ms, tick line ${tickLine} ms; ` +
		`${[...skipped].filter((s) => s >= 0 && s <= lastSecond).length} seconds left out as out of focus`
);
console.log("\nminute" + HEAD);
for (let from = 0; from <= lastSecond; from += 300) {
	const o = figures(from, from + 300);
	if (o.seconds.size >= 60) console.log(row(String(from / 60).padStart(6), o));
}
console.log(row("  game", figures(0, lastSecond + 1)));
if (at.length) {
	console.log("\n60 seconds from game second");
	console.log("     t" + HEAD);
	for (const t of at) console.log(row(String(t).padStart(6), figures(t, t + 60)));
}

if (curve) {
	// one record per game second in focus: frames, mean CPU time of its tick frames and of its light frames, GPU time
	const bySecond = new Map();
	for (let i = 1; i < count; i++) {
		const g = T[i] - horn;
		if (g < 0 || T[i] >= end) continue;
		const s = Math.floor(g);
		if (skipped.has(s)) continue;
		let o = bySecond.get(s);
		if (!o) bySecond.set(s, (o = { s, fps: 0, tick: 0, ticks: 0, last: 0, light: 0, lights: 0, gpu: 0 }));
		o.fps++;
		if (gpuMs) o.gpu += gpuMs[i];
		if (cpuMs[i] >= tickLine) {
			o.tick += cpuMs[i];
			o.last += frameMs[i];
			o.ticks++;
		} else {
			o.light += cpuMs[i];
			o.lights++;
		}
	}
	// a second in which every frame carries a tick has no light frame: it stays in, its light time is left out
	const seconds = [...bySecond.values()]
		.filter((o) => o.ticks >= 25)
		.map((o) => ({
			s: o.s,
			fps: o.fps,
			tick: o.tick / o.ticks,
			last: o.last / o.ticks,
			light: o.lights ? o.light / o.lights : NaN,
			gpu: o.gpu / o.fps,
		}));
	const avg = (rows, key) => mean(rows.map((r) => r[key]).filter((x) => isFinite(x)));
	const signed = (x, digits) => (x >= 0 ? "+" : "") + x.toFixed(digits);

	console.log("\nFPS by the tick-frame CPU time of the second (bins of 15 seconds or more)");
	console.log("  tick CPU ms  seconds    FPS  a tick frame lasts ms");
	const bins = new Map();
	for (const r of seconds) {
		const k = Math.floor(r.tick);
		if (!bins.has(k)) bins.set(k, []);
		bins.get(k).push(r);
	}
	for (const k of [...bins.keys()].sort((a, b) => a - b)) {
		const rows = bins.get(k);
		if (rows.length < 15) continue;
		console.log(
			(String(k).padStart(5) + " to " + String(k + 1).padEnd(3)).padEnd(13) +
				cell(rows.length, 0, 9) +
				cell(avg(rows, "fps"), 1, 7) +
				cell(avg(rows, "last"), 1, 12)
		);
	}

	// busy against calm inside one five-minute window, so the growth over game time and the day and night are out
	const windows = new Map();
	for (const r of seconds) {
		const k = Math.floor(r.s / 300);
		if (!windows.has(k)) windows.set(k, []);
		windows.get(k).push(r);
	}
	const sum = { calm: {}, busy: {} };
	let used = 0;
	for (const rows of windows.values()) {
		if (rows.length < 100) continue;
		rows.sort((a, b) => a.tick - b.tick);
		const part = { calm: rows.slice(0, Math.floor(rows.length / 2)), busy: rows.slice(Math.floor(rows.length * 0.9)) };
		used++;
		for (const which of ["calm", "busy"])
			for (const key of ["fps", "tick", "light", "gpu"])
				sum[which][key] = (sum[which][key] || 0) + avg(part[which], key);
	}
	if (used) {
		const at = (which, key) => sum[which][key] / used;
		const change = (key) => at("busy", key) - at("calm", key);
		console.log(
			`\nThe busiest tenth of seconds against the calmer half of their five minutes (${used} windows): tick frame CPU ` +
				`${at("calm", "tick").toFixed(1)} -> ${at("busy", "tick").toFixed(1)} ms (${signed(change("tick"), 1)}), FPS ` +
				`${at("calm", "fps").toFixed(1)} -> ${at("busy", "fps").toFixed(1)} (${signed(change("fps"), 1)}), light frame CPU ` +
				`${signed(change("light"), 1)} ms, GPU ${signed(change("gpu"), 1)} ms a frame`
		);
	}

	// the day starts at the horn and lasts five minutes, the night five: a sunrise every ten minutes
	console.log("\nSunrise: the 90 s after it against the 90 s before it, 10 s left out on each side");
	const bySec = new Map(seconds.map((r) => [r.s, r]));
	const span = (from, to) => {
		const rows = [];
		for (let s = from; s < to; s++) if (bySec.has(s)) rows.push(bySec.get(s));
		return rows;
	};
	const steps = [];
	for (let mark = 600; mark + 100 <= lastSecond; mark += 600) {
		const before = span(mark - 100, mark - 10);
		const after = span(mark + 10, mark + 100);
		if (before.length < 60 || after.length < 60) {
			console.log(
				`  ${String(mark / 60).padStart(3)}:00  not read: ${before.length} and ${after.length} of 90 seconds in focus`
			);
			continue;
		}
		const step = { tick: avg(after, "tick") - avg(before, "tick"), fps: avg(after, "fps") - avg(before, "fps") };
		steps.push(step);
		console.log(
			`  ${String(mark / 60).padStart(3)}:00  tick frame CPU ${avg(before, "tick").toFixed(1)} -> ${avg(after, "tick").toFixed(1)} ms ` +
				`(${signed(step.tick, 2)}), FPS ${avg(before, "fps").toFixed(1)} -> ${avg(after, "fps").toFixed(1)} (${signed(step.fps, 1)})`
		);
	}
	if (steps.length > 1) {
		const spread = (key) => {
			const m = avg(steps, key);
			return Math.sqrt(steps.reduce((x, r) => x + (r[key] - m) ** 2, 0) / (steps.length - 1) / steps.length);
		};
		console.log(
			`  mean of ${steps.length}: tick frame CPU ${signed(avg(steps, "tick"), 2)} +- ${spread("tick").toFixed(2)} ms, ` +
				`FPS ${signed(avg(steps, "fps"), 2)} +- ${spread("fps").toFixed(2)} (a fight in a window moves it: read the rows)`
		);
	}
}
