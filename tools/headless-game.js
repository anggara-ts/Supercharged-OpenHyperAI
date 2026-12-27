#!/usr/bin/env node
// Runs all-bot games on headless Dota servers (no client, no rendering), sped up, and stops each server when its game
// ends. The games play whatever is in Dota's vscripts/bots: run `node tools/export-bots.js --test-game` first.
// Steps and what was found: docs/HEADLESS_GAME.md.
//
//   node tools/headless-game.js [--instance 1] [--timescale 4] [--minutes 30] [--dota <dir>] [--dry-run] [--force]
//
//   --instance N    servers to run side by side (default 1). One server keeps one CPU core busy, so N games run in
//                   about the time of one while N stays below the core count.
//   --timescale N   host_timescale (default 4; 1 = real time). The CPU sets the real pace: about 3.4x on the
//                   maintainer's laptop at 4 and at 10 alike, with every tick still played
//   --minutes M     wall-clock cap in minutes (default 30); a server is stopped then, ended game or not
//   --dota <dir>    the "dota 2 beta/game/dota" folder, when it is not found automatically
//   --dry-run       print the command lines and exit
//   --force         start even when a dota2.exe is already running
//   --allow-sleep   do not keep the PC awake (by default the PC and its screen stay on while a server runs: a laptop in
//                   Modern Standby froze both servers of a night run, 2026-12-27)
//   --self-test     check the console reader and the log line format
//
// Each server's console (its stdout) goes to <dota>/console.<id>.log, the name Dota gives a match's console, so
// split-console.js and after-game.js read the game like a lobby game. The id is 1<epoch ms><instance> (15 digits,
// never a real match id); every line gets the date / time prefix and script lines the [VScript] tag of a -condebug log.
"use strict";

const cp = require("child_process");
const fs = require("fs");
const path = require("path");
const { findDota } = require("./export-bots");

const IS_WINDOWS = process.platform === "win32";
const BASE_PORT = 27015;

// -fill_with_bots puts 5 bots on each team; dota_bot_populate on the command line runs before the map exists and
// adds none (2026-12-27: three tries, only this one gave ten bots). sv_cheats comes before the host_* commands that
// need it; host_force_frametime_to_equal_tick_interval makes each server frame one 1/30 s tick whatever the wall time,
// so host_timescale speeds the game up without skipping ticks. dota_surrender_on_disconnect 0: a game with no human
// otherwise kills a fort after 60 s ("Players are all disconnected, looking for their fort"). Each server gets its own
// -port and no SourceTV (tv_enable 0), so two can run side by side.
function commandLine(timescale, instance) {
	return [
		"-dedicated",
		"-console",
		"-insecure",
		"-port",
		String(BASE_PORT + 10 * (instance - 1)),
		"-fill_with_bots",
		"+sv_cheats",
		"1",
		"+host_force_frametime_to_equal_tick_interval",
		"1",
		"+host_timescale",
		String(timescale),
		"+sv_hibernate_when_empty",
		"0",
		"+sv_lan",
		"1",
		"+tv_enable",
		"0",
		"+dota_force_gamemode",
		"1",
		"+dota_surrender_on_disconnect",
		"0",
		"+map",
		"dota",
	];
}

function pad(n) {
	return String(n).padStart(2, "0");
}

// One stdout line as a -condebug console line: "MM/DD hh:mm:ss <text>", and "[VScript] " before a script line (our
// [SHy-*] / [OHA-*] lines and Lua errors), which split-console.js keys on.
function logLine(text, at) {
	const stamp = `${pad(at.getMonth() + 1)}/${pad(at.getDate())} ${pad(at.getHours())}:${pad(at.getMinutes())}:${pad(at.getSeconds())}`;
	const script = /^\[(SHy|OHA)-|attempt to |stack traceback|Script Runtime Error/.test(text) && !text.startsWith("[VScript]");
	return `${stamp} ${script ? "[VScript] " : ""}${text}`;
}

// What a console text says about the game: the states entered, the last game time a bot line printed, the build,
// script errors, and whether the game is over.
function readConsole(text) {
	const states = [];
	for (const match of text.matchAll(/entering state '(DOTA_GAMERULES_STATE_[A-Z_]+)'/g)) states.push(match[1]);
	let lastT = null;
	for (const match of text.matchAll(/\[SHy-[A-Z0-9]+\] t=(-?\d+)/g)) lastT = Number(match[1]);
	const build = (text.match(/\[SHy-BUILD\] version=(\S+)/) || [])[1] || null;
	const errors = (text.match(/\[SHy-ERROR\]|attempt to |stack traceback/g) || []).length;
	const bots = (text.match(/create new player controller \[[^\]]*\(Bot\)\]/g) || []).length;
	const over = states.includes("DOTA_GAMERULES_STATE_POST_GAME") || states.includes("DOTA_GAMERULES_STATE_DISCONNECT");
	return { states, lastT, build, errors, bots, over };
}

function selfTest() {
	const sample = [
		"12/27 01:01:36 ClientPutInServer create new player controller [pos1 (Bot)]",
		"12/27 01:01:36 ClientPutInServer create new player controller [pos2 (Bot)]",
		"12/27 01:01:36 S:Gamerules: entering state 'DOTA_GAMERULES_STATE_HERO_SELECTION'",
		"12/27 01:01:36 [VScript] [SHy-BUILD] version=2026.12.26-bebd18b commit=bebd18b branch=test/next",
		"12/27 01:02:58 [VScript] [SHy-PERF] t=-5 earthshaker why=baseline",
		"12/27 01:03:04 S:Gamerules: entering state 'DOTA_GAMERULES_STATE_PRE_GAME'",
	].join("\n");
	const read = readConsole(sample);
	const at = new Date(2026, 11, 27, 1, 2, 3);
	const checks = [
		[read.bots === 2, "bots"],
		[read.lastT === -5, "lastT"],
		[read.build === "2026.12.26-bebd18b", "build"],
		[read.errors === 0, "errors"],
		[!read.over, "not over"],
		[readConsole(sample + "\nentering state 'DOTA_GAMERULES_STATE_POST_GAME'").over, "over"],
		[
			commandLine(4, 1).join(" ").includes("-port 27015 ") && commandLine(4, 2).join(" ").includes("-port 27025 "),
			"ports",
		],
		[commandLine(4, 1).join(" ").includes("+host_timescale 4 "), "timescale"],
		[logLine("[SHy-PERF] t=5 x", at) === "12/27 01:02:03 [VScript] [SHy-PERF] t=5 x", "script line"],
		[logLine("S:Gamerules: entering state 'X'", at) === "12/27 01:02:03 S:Gamerules: entering state 'X'", "engine line"],
	];
	const failed = checks.filter(([ok]) => !ok).map(([, name]) => name);
	console.log(failed.length ? `self-test FAILED: ${failed.join(", ")}` : "self-test ok");
	process.exit(failed.length ? 1 : 0);
}

function dotaRunning() {
	try {
		if (IS_WINDOWS) {
			const out = cp.execFileSync("tasklist", ["/FI", "IMAGENAME eq dota2.exe", "/NH"], { encoding: "utf8" });
			return /dota2\.exe/i.test(out);
		}
		cp.execFileSync("pgrep", ["-x", "dota2"], { stdio: "ignore" });
		return true;
	} catch {
		return false;
	}
}

// Keeps Windows awake while the servers run: a PowerShell child holds SetThreadExecutionState(ES_CONTINUOUS |
// ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED). The display flag too, because on a Modern Standby laptop the screen going
// off is what starts standby. It ends with the run, or by itself when this process is gone. Elsewhere: nothing
// (use caffeinate / systemd-inhibit by hand).
function keepAwake() {
	if (!IS_WINDOWS) return null;
	const script = [
		'$sig = \'[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);\'',
		"$k = Add-Type -MemberDefinition $sig -Name Awake -Namespace HeadlessGame -PassThru",
		"[void]$k::SetThreadExecutionState([uint32]2147483651)",
		`while (Get-Process -Id ${process.pid} -ErrorAction SilentlyContinue) { Start-Sleep -Seconds 20 }`,
	].join("; ");
	try {
		const child = cp.spawn("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", script], {
			stdio: "ignore",
			windowsHide: true,
		});
		child.on("error", () => {});
		return child;
	} catch {
		return null;
	}
}

function stopServer(child) {
	if (child.exitCode !== null) return;
	if (IS_WINDOWS) {
		try {
			cp.execFileSync("taskkill", ["/PID", String(child.pid), "/T", "/F"], { stdio: "ignore" });
		} catch {
			// already gone
		}
	} else {
		child.kill("SIGKILL");
	}
}

function arg(args, name, fallback) {
	const at = args.indexOf(name);
	return at >= 0 && args[at + 1] !== undefined ? args[at + 1] : fallback;
}

// Starts one server; its stdout and stderr lines go to logFile in the console format. Returns its state.
function startServer(exe, bin, line, logFile) {
	const out = fs.createWriteStream(logFile, { flags: "w" });
	const child = cp.spawn(exe, line, { cwd: bin, stdio: ["ignore", "pipe", "pipe"], windowsHide: true });
	const server = { child, logFile, out, text: "", rest: "", endedAt: null, done: false, lastSample: null };
	const take = (chunk) => {
		const lines = (server.rest + chunk.toString("utf8")).split(/\r?\n/);
		server.rest = lines.pop();
		const now = new Date();
		for (const text of lines) {
			if (text === "") continue;
			const written = logLine(text, now);
			out.write(written + "\n");
			server.text += written + "\n";
		}
	};
	child.stdout.on("data", take);
	child.stderr.on("data", take);
	return server;
}

function main() {
	const args = process.argv.slice(2);
	if (args.includes("--self-test")) return selfTest();
	const instances = Math.floor(Number(arg(args, "--instance", "1")));
	const timescale = Number(arg(args, "--timescale", "4"));
	const minutes = Number(arg(args, "--minutes", "30"));
	if (!(instances >= 1) || !(timescale > 0) || !(minutes > 0)) {
		throw new Error("--instance, --timescale and --minutes take a number above 0");
	}
	const dota = arg(args, "--dota", null) || findDota();
	if (!dota || !fs.existsSync(dota)) throw new Error('Dota not found: pass --dota "<...>/dota 2 beta/game/dota"');
	const bin = path.join(dota, "..", "bin", IS_WINDOWS ? "win64" : "linuxsteamrt64");
	const exe = path.join(bin, IS_WINDOWS ? "dota2.exe" : "dota2");
	if (args.includes("--dry-run")) {
		console.log(`cd "${bin}"`);
		for (let i = 1; i <= instances; i++) {
			console.log(`${IS_WINDOWS ? ".\\dota2.exe" : "./dota2"} ${commandLine(timescale, i).join(" ")}`);
		}
		return;
	}
	if (!fs.existsSync(path.join(dota, "scripts", "vscripts", "bots", "hero_selection.lua"))) {
		throw new Error("no bot scripts in vscripts/bots: run node tools/export-bots.js --test-game first");
	}
	if (dotaRunning() && !args.includes("--force")) {
		throw new Error("dota2 is already running (a client or another server): close it, or pass --force");
	}
	const stamp = Date.now();
	const servers = [];
	const awake = args.includes("--allow-sleep") ? null : keepAwake();
	if (awake) console.log("keeping the PC and its screen awake while the servers run (--allow-sleep to skip)");
	for (let i = 1; i <= instances; i++) {
		const logFile = path.join(dota, `console.1${stamp}${i}.log`);
		servers.push(startServer(exe, bin, commandLine(timescale, i), logFile));
		console.log(`instance ${i}: port ${BASE_PORT + 10 * (i - 1)}, log ${path.basename(logFile)}`);
	}
	console.log(`timescale ${timescale}, cap ${minutes} min`);
	const started = Date.now();
	let lastReport = 0;
	const timer = setInterval(() => {
		const wall = (Date.now() - started) / 1000;
		const report = Date.now() - lastReport >= 60000;
		for (let i = 0; i < servers.length; i++) {
			const server = servers[i];
			if (server.done) continue;
			const read = readConsole(server.text);
			if (read.over && server.endedAt === null) server.endedAt = Date.now();
			const capped = wall >= minutes * 60;
			const done =
				server.child.exitCode !== null || capped || (server.endedAt !== null && Date.now() - server.endedAt > 10000);
			if (done || report) {
				const state = (read.states[read.states.length - 1] || "-").replace("DOTA_GAMERULES_STATE_", "");
				let speed = "";
				if (server.lastSample && read.lastT !== null && wall > server.lastSample.wall) {
					const rate = (read.lastT - server.lastSample.t) / (wall - server.lastSample.wall);
					speed = ` (${rate.toFixed(1)}x since the last line)`;
				}
				if (read.lastT !== null) server.lastSample = { wall, t: read.lastT };
				console.log(
					`#${i + 1} wall ${Math.round(wall)}s  state ${state}  game t=${read.lastT ?? "-"}${speed}  bots ${read.bots}  errors ${read.errors}  build ${read.build || "-"}`
				);
			}
			if (done) {
				server.done = true;
				stopServer(server.child);
				server.out.end();
				const why = read.over ? "the game ended" : capped ? `the ${minutes} min cap` : "the server exited";
				console.log(`#${i + 1} stopped: ${why}`);
			}
		}
		if (report) lastReport = Date.now();
		if (servers.every((server) => server.done)) {
			clearInterval(timer);
			if (awake && awake.exitCode === null) awake.kill();
			console.log("all stopped. Next: node tools/after-game.js (one review per game: --game NNN)");
		}
	}, 2000);
}

if (require.main === module) {
	try {
		main();
	} catch (error) {
		console.error(error.message);
		process.exit(1);
	}
}

module.exports = { commandLine, readConsole, logLine };
