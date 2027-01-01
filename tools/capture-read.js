// Reads a CapFrameX capture of a Local Host lobby game without any line of our script (#543), so a game with Valve's
// default bots and a game with ours are read the same way.
//   node tools/capture-read.js <capture.json> <HH:MM:SS of the horn> [<HH:MM:SS of the end>] [--at <t,t,...>]
// The two times are the console's stamps (local time, the capture's day) of
//   S:Gamerules: entering state 'DOTA_GAMERULES_STATE_GAME_IN_PROGRESS'   and   ..._POST_GAME'
// Per five game minutes: FPS, the frames that carry a server tick (about 30 a second) and the light frames between
// them, the CPU time of each kind, GPU time, long frames. --at adds the same figures for the 60 seconds from each
// given game second (the seconds a CPU recording covers, tools/cpu-trace.bat).
// A frame carries a tick when its CPU time lies above the valley of the CPU-time histogram (printed: check that the
// tick frames come to about 30 a second). A run of 3 or more seconds under 24 frames is the client out of focus
// (it sleeps 20 ms a frame there) and is left out.
const fs = require("fs");

const args = process.argv.slice(2);
const times = [];
let at = [];
let file = null;
for (let i = 0; i < args.length; i++) {
	if (args[i] === "--at") at = args[++i].split(",").map(Number);
	else if (/^\d\d?:\d\d:\d\d$/.test(args[i])) times.push(args[i]);
	else file = args[i];
}
if (!file || times.length < 1) {
	console.error("usage: node tools/capture-read.js <capture.json> <HH:MM:SS horn> [<HH:MM:SS end>] [--at <t,t,...>]");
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
