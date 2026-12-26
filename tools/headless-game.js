#!/usr/bin/env node
// Runs one all-bot game on a headless Dota server (no client, no rendering), sped up, and stops the server when the
// game ends. The game plays whatever is in Dota's vscripts/bots: run `node tools/export-bots.js --test-game` first.
// Steps and what was found: docs/HEADLESS_GAME.md.
//
//   node tools/headless-game.js [--timescale 10] [--minutes 30] [--dota <dir>] [--dry-run] [--force]
//
//   --timescale N   host_timescale (default 10; 1 = real time). The CPU sets the real pace: about 3.4x on the
//                   maintainer's laptop at 4 and at 10 alike (one core busy), with every tick still played
//   --minutes M     wall-clock cap in minutes (default 30); the server is stopped then, ended game or not
//   --dota <dir>    the "dota 2 beta/game/dota" folder, when it is not found automatically
//   --dry-run       print the command line and exit
//   --force         start even when a dota2.exe is already running (both would write the same console.log)
//   --self-test     check the console reader
//
// The console goes to <dota>/console.log (-condebug), the file after-game.js and split-console.js read. A console.log
// that already holds a match is kept first as console.headless-prev-<time>.log, so no unsplit game is overwritten.
"use strict";

const cp = require("child_process");
const fs = require("fs");
const path = require("path");
const { findDota } = require("./export-bots");

const IS_WINDOWS = process.platform === "win32";

// -fill_with_bots puts 5 bots on each team; dota_bot_populate on the command line runs before the map exists and
// adds none (2026-12-27: three tries, only this one gave ten bots). sv_cheats comes before the host_* commands that
// need it; host_force_frametime_to_equal_tick_interval makes each server frame one 1/30 s tick whatever the wall time,
// so host_timescale speeds the game up without longer frames. dota_surrender_on_disconnect 0: a game with no human
// otherwise kills a fort after 60 s ("Players are all disconnected, looking for their fort").
function commandLine(timescale) {
	return [
		"-dedicated",
		"-console",
		"-insecure",
		"-condebug",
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
		"+dota_force_gamemode",
		"1",
		"+dota_surrender_on_disconnect",
		"0",
		"+map",
		"dota",
	];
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
	const checks = [
		[read.bots === 2, "bots"],
		[read.lastT === -5, "lastT"],
		[read.build === "2026.12.26-bebd18b", "build"],
		[read.errors === 0, "errors"],
		[!read.over, "not over"],
		[readConsole(sample + "\nentering state 'DOTA_GAMERULES_STATE_POST_GAME'").over, "over"],
		[commandLine(10).join(" ").includes("+host_timescale 10 "), "timescale"],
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

function main() {
	const args = process.argv.slice(2);
	if (args.includes("--self-test")) return selfTest();
	const timescale = Number(arg(args, "--timescale", "10"));
	const minutes = Number(arg(args, "--minutes", "30"));
	if (!(timescale > 0) || !(minutes > 0)) throw new Error("--timescale and --minutes take a number above 0");
	const dota = arg(args, "--dota", null) || findDota();
	if (!dota || !fs.existsSync(dota)) throw new Error('Dota not found: pass --dota "<...>/dota 2 beta/game/dota"');
	const bin = path.join(dota, "..", "bin", IS_WINDOWS ? "win64" : "linuxsteamrt64");
	const exe = path.join(bin, IS_WINDOWS ? "dota2.exe" : "dota2");
	const line = commandLine(timescale);
	if (args.includes("--dry-run")) {
		console.log(`cd "${bin}"`);
		console.log(`${IS_WINDOWS ? ".\\dota2.exe" : "./dota2"} ${line.join(" ")}`);
		return;
	}
	if (!fs.existsSync(path.join(dota, "scripts", "vscripts", "bots", "hero_selection.lua"))) {
		throw new Error("no bot scripts in vscripts/bots: run node tools/export-bots.js --test-game first");
	}
	if (dotaRunning() && !args.includes("--force")) {
		throw new Error("dota2 is already running (a client or another server): close it, or pass --force");
	}
	const consoleLog = path.join(dota, "console.log");
	if (fs.existsSync(consoleLog) && /\[SHy-MATCH\] start/.test(fs.readFileSync(consoleLog, "utf8"))) {
		const stamp = new Date(fs.statSync(consoleLog).mtimeMs).toISOString().replace(/[-:]/g, "").slice(0, 15);
		const kept = path.join(dota, `console.headless-prev-${stamp}.log`);
		fs.renameSync(consoleLog, kept);
		console.log(`kept the old console (it holds a match): ${path.basename(kept)}`);
	}
	console.log(`starting: timescale ${timescale}, cap ${minutes} min, ${exe}`);
	const child = cp.spawn(exe, line, { cwd: bin, stdio: "ignore", windowsHide: true });
	const started = Date.now();
	let lastReport = 0;
	let lastSample = null; // { wall, t } at the last report, for the speed since then
	let endedAt = null;
	const timer = setInterval(() => {
		const text = fs.existsSync(consoleLog) ? fs.readFileSync(consoleLog, "utf8") : "";
		const read = readConsole(text);
		const wall = (Date.now() - started) / 1000;
		if (read.over && endedAt === null) endedAt = Date.now();
		const capped = wall >= minutes * 60;
		const done = child.exitCode !== null || capped || (endedAt !== null && Date.now() - endedAt > 10000);
		if (done || Date.now() - lastReport >= 60000) {
			lastReport = Date.now();
			const state = (read.states[read.states.length - 1] || "-").replace("DOTA_GAMERULES_STATE_", "");
			let speed = "";
			if (lastSample && read.lastT !== null && wall > lastSample.wall) {
				speed = ` (${((read.lastT - lastSample.t) / (wall - lastSample.wall)).toFixed(1)}x since the last line)`;
			}
			if (read.lastT !== null) lastSample = { wall, t: read.lastT };
			console.log(
				`wall ${Math.round(wall)}s  state ${state}  game t=${read.lastT ?? "-"}${speed}  bots ${read.bots}  errors ${read.errors}  build ${read.build || "-"}`
			);
		}
		if (done) {
			clearInterval(timer);
			stopServer(child);
			const why = read.over ? "the game ended" : capped ? `the ${minutes} min cap` : "the server exited";
			console.log(`stopped: ${why}. Next: node tools/after-game.js`);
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

module.exports = { commandLine, readConsole };
