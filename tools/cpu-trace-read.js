// Reads a CPU sample trace made by tools/cpu-trace.bat (#543: which part of dota2.exe carries a tick frame).
//   node tools/cpu-trace-read.js local/cpu-trace/trace-m12.etl                 one recording: processes, then modules
//                                                                              and threads of dota2.exe
//   node tools/cpu-trace-read.js <first.etl> <second.etl>                      two recordings side by side
//   --proc <name>   another process than dota2.exe        --top <n>   rows per table (default 18)
//   --thread-top <n>   modules listed per thread (default 6)
// An .etl is turned into a .csv next to it with Windows' own tracerpt (kept, reused while it is newer than the .etl).
// The CSV holds command lines and account names of every process on the PC: it stays in local/ and is never posted
// or committed.
// One sample = one profile interrupt on a busy core (1 ms at the default rate); idle cores take almost none.
const fs = require("fs");
const path = require("path");
const readline = require("readline");
const { execFileSync } = require("child_process");

const args = process.argv.slice(2);
const opt = { proc: "dota2.exe", top: 18, threadTop: 6 };
const files = [];
for (let i = 0; i < args.length; i++) {
	if (args[i] === "--proc") opt.proc = args[++i].toLowerCase();
	else if (args[i] === "--top") opt.top = Number(args[++i]);
	else if (args[i] === "--thread-top") opt.threadTop = Number(args[++i]);
	else files.push(args[i]);
}
if (files.length < 1 || files.length > 2) {
	console.error("usage: node tools/cpu-trace-read.js <trace.etl|csv> [<second.etl|csv>] [--proc dota2.exe] [--top 18]");
	process.exit(1);
}

function toCsv(file) {
	if (/\.csv$/i.test(file)) return file;
	const csv = file.replace(/\.etl$/i, ".csv");
	if (fs.existsSync(csv) && fs.statSync(csv).mtimeMs >= fs.statSync(file).mtimeMs) return csv;
	execFileSync("tracerpt", [file, "-o", csv, "-of", "CSV", "-y"], { stdio: "ignore" });
	return csv;
}

const USER_DATA = 19; // first user-data column of a tracerpt CSV line
const KERNEL_FROM = 0xffff800000000000n;
const baseName = (p) => p.replace(/^.*[\\/]/, "").toLowerCase();

async function eachLine(csv, fn) {
	const rl = readline.createInterface({ input: fs.createReadStream(csv, { encoding: "utf8" }), crlfDelay: Infinity });
	for await (const line of rl) {
		const comma = line.indexOf(",");
		if (comma < 0) continue;
		const second = line.indexOf(",", comma + 1);
		fn(line.slice(0, comma).trim(), line.slice(comma + 1, second).trim(), line);
	}
}
const cols = (line, n) => line.split(",", USER_DATA + n).map((x) => x.trim());
const quoted = (line) => [...line.matchAll(/"([^"]*)"/g)].map((m) => m[1]);

async function analyze(file) {
	const csv = toCsv(file);
	const procName = new Map(); // pid -> exe name
	const threadPid = new Map(); // tid -> pid
	const threadName = new Map(); // tid -> name
	const images = new Map(); // pid -> [{ base, end, name }]
	// Pass 1: who is who. Any start, end or rundown event names the thing; ids reused inside one minute are rare.
	await eachLine(csv, (name, type, line) => {
		if (name === "Process" && /^(DCStart|Start|DCEnd|End)$/.test(type)) {
			const c = cols(line, 2);
			const q = quoted(line);
			if (q.length >= 2) procName.set(parseInt(c[USER_DATA + 1], 16), q[1].toLowerCase());
		} else if (name === "Thread" && /^(DCStart|Start|DCEnd|End)$/.test(type)) {
			const c = cols(line, 2);
			threadPid.set(parseInt(c[USER_DATA + 1], 16), parseInt(c[USER_DATA], 16));
		} else if (name === "Thread" && type === "SetName") {
			const c = cols(line, 2);
			const q = quoted(line);
			if (q.length) threadName.set(parseInt(c[USER_DATA + 1], 16), q[q.length - 1]);
		} else if (name === "Image" && /^(DCStart|Load|DCEnd|UnLoad)$/.test(type)) {
			const c = cols(line, 3);
			const q = quoted(line);
			if (!q.length) return;
			const base = BigInt(c[USER_DATA]);
			const pid = Number(c[USER_DATA + 2]);
			if (!images.has(pid)) images.set(pid, new Map());
			images.get(pid).set(base, { base, end: base + BigInt(c[USER_DATA + 1]), name: baseName(q[q.length - 1]) });
		}
	});
	const sorted = new Map();
	for (const [pid, m] of images) sorted.set(pid, [...m.values()].sort((a, b) => (a.base < b.base ? -1 : 1)));
	const find = (pid, ip) => {
		const list = sorted.get(pid);
		if (!list) return null;
		let lo = 0;
		let hi = list.length - 1;
		while (lo <= hi) {
			const mid = (lo + hi) >> 1;
			if (ip < list[mid].base) hi = mid - 1;
			else if (ip >= list[mid].end) lo = mid + 1;
			else return list[mid].name;
		}
		return null;
	};
	// Pass 2: the samples.
	const r = { file: path.basename(file), samples: 0, first: null, last: null, byProc: new Map(), byModule: new Map(), byThread: new Map(), target: 0, unresolved: 0 };
	const add = (m, k, n) => m.set(k, (m.get(k) || 0) + n);
	await eachLine(csv, (name, type, line) => {
		if (name !== "PerfInfo" || type !== "SampleProf") return;
		const c = cols(line, 3);
		const count = Number(c[USER_DATA + 2]) || 1;
		const tid = Number(c[USER_DATA + 1]);
		const at = Number(BigInt(c[16]) / 10000n); // ms
		if (r.first === null) r.first = at;
		r.last = at;
		r.samples += count;
		const pid = tid === 0 ? 0 : threadPid.get(tid);
		const proc = tid === 0 ? "(idle)" : pid === undefined ? "(thread not known)" : procName.get(pid) || "pid " + pid;
		add(r.byProc, proc, count);
		if (proc !== opt.proc) return;
		r.target += count;
		const ip = BigInt(c[USER_DATA]);
		// Kernel and driver images are listed under pid 0 whatever process the thread belongs to.
		let mod = ip >= KERNEL_FROM ? find(0, ip) : find(pid, ip);
		if (mod === null) {
			mod = ip >= KERNEL_FROM ? "(kernel, image not known)" : "(no image: generated code)";
			r.unresolved += count;
		}
		add(r.byModule, mod, count);
		if (!r.byThread.has(tid)) r.byThread.set(tid, { total: 0, name: threadName.get(tid) || "", mods: new Map() });
		const t = r.byThread.get(tid);
		t.total += count;
		add(t.mods, mod, count);
	});
	r.seconds = r.first === null ? 0 : (r.last - r.first) / 1000;
	return r;
}

const pad = (s, n) => String(s).padEnd(n);
const num = (x, n, d = 1) => x.toFixed(d).padStart(n);
const topOf = (m, n) => [...m.entries()].sort((a, b) => b[1] - a[1]).slice(0, n);

function printOne(r) {
	console.log(`\n== ${r.file}: ${r.samples} samples in ${r.seconds.toFixed(1)} s`);
	console.log("\nProcesses (CPU ms per second of the recording; 1000 = one core fully busy)");
	for (const [name, n] of topOf(r.byProc, 10)) console.log(`  ${pad(name, 34)} ${num(n / r.seconds, 8)} ms/s  ${num((100 * n) / r.samples, 5)}%`);
	if (!r.target) {
		console.log(`\n${opt.proc} has no sample in this recording (was it running?).`);
		return;
	}
	console.log(`\n${opt.proc}: ${r.target} samples = ${(r.target / r.seconds).toFixed(0)} ms of CPU per second, ${((100 * (r.target - r.unresolved)) / r.target).toFixed(1)}% with a module name`);
	console.log("\nBy module");
	for (const [name, n] of topOf(r.byModule, opt.top)) console.log(`  ${pad(name, 38)} ${num(n / r.seconds, 8)} ms/s  ${num((100 * n) / r.target, 5)}%`);
	console.log("\nBy thread (the busiest six, each with its top modules)");
	const threads = [...r.byThread.entries()].sort((a, b) => b[1].total - a[1].total).slice(0, 6);
	for (const [tid, t] of threads) {
		console.log(`  thread ${tid}${t.name ? ' "' + t.name + '"' : ""}: ${(t.total / r.seconds).toFixed(0)} ms/s`);
		for (const [name, n] of topOf(t.mods, opt.threadTop)) console.log(`      ${pad(name, 34)} ${num(n / r.seconds, 8)} ms/s  ${num((100 * n) / t.total, 5)}%`);
	}
}

function printTwo(a, b) {
	console.log(`\n== ${opt.proc} by module, CPU ms per second: ${a.file} against ${b.file}`);
	const names = new Set([...a.byModule.keys(), ...b.byModule.keys()]);
	const rows = [...names].map((n) => {
		const x = (a.byModule.get(n) || 0) / a.seconds;
		const y = (b.byModule.get(n) || 0) / b.seconds;
		return { n, x, y, d: y - x };
	});
	rows.sort((p, q) => Math.abs(q.d) - Math.abs(p.d));
	console.log(`  ${pad("module", 38)} ${"first".padStart(8)} ${"second".padStart(8)} ${"change".padStart(8)}`);
	for (const row of rows.slice(0, opt.top)) console.log(`  ${pad(row.n, 38)} ${num(row.x, 8)} ${num(row.y, 8)} ${(row.d >= 0 ? "+" : "") + row.d.toFixed(1)}`.replace(/(\S+)$/, (m) => m.padStart(8)));
	const ta = a.target / a.seconds;
	const tb = b.target / b.seconds;
	console.log(`  ${pad("all of " + opt.proc, 38)} ${num(ta, 8)} ${num(tb, 8)} ${((tb >= ta ? "+" : "") + (tb - ta).toFixed(1)).padStart(8)}`);
}

(async () => {
	const results = [];
	for (const f of files) results.push(await analyze(f));
	for (const r of results) printOne(r);
	if (results.length === 2 && results[0].target && results[1].target) printTwo(results[0], results[1]);
})();
