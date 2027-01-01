// Split Dota's -condebug logs into one file per game.
//
// Usage:
//   node split-console.js [path\to\dota\game\dota] [--out <dir>]
//   node split-console.js --self-test   (checks the match order on fake consoles in a temp folder)
//
// Once a match gets an ID, Dota stops writing console.log and continues in
// console.<matchid>.log ("Tearing off console log, will continue using suffix").
// console.log itself only holds the menu and signon, so this reads the per-match files.
//
// The bots print these markers (bots/lib/systems/match_trace.lua):
//   [SHy-MATCH] start team=radiant ...   hero selection began
//   [SHy-MATCH] game  team=radiant ... radiant=a,b,c,d,e dire=f,g,h,i,j
//   [SHy-MATCH] end   team=radiant ... winner=dire
//
// The bots' "end" marker often never prints, so the engine's own end lines also close a
// game: "Building: npc_dota_goodguys_fort destroyed at <t>", "winning_team: ..." and
// "match_outcome: k_EMatchOutcome_...Victory".
//
// Each team prints its own markers, and every bot prints "game", so repeats are normal.
// A new game opens on a start/game marker when no game is open, the open game has
// ended, or that team goes back a phase (start < game < end). Lines before the first
// marker are dropped; lines after "end" stay with that game until the next game opens.
//
// The per-match logs are read in the order their matches started (the first line's "MM/DD hh:mm:ss"
// stamp), so game numbers stay put when an old console is written to again.
// Every run re-reads all the per-match logs and rewrites the game-*.log files.
// Each game also gets a game-NNN_*.summary.txt: buildings lost, deaths, buybacks,
// low-health pushes, kill pushes held for a base threat, base-defense desires
// ([SHy-DEFEND]), Roshan boosts, lotus trips, stuck runes, and grouped script errors.
// The full log stays beside it for a line-level look.

const fs = require("fs");
const path = require("path");

const DEFAULT_DIR = "C:\\Program Files (x86)\\Steam\\steamapps\\common\\dota 2 beta\\game\\dota";
const { LOCAL_DIR, normTags } = require("./shared.js");
const MARKER = /\[SHy-MATCH\] (start|game|end) team=(\w+)(.*)$/;
const PHASE_RANK = { start: 0, game: 1, end: 2 };
const BUILDING = /Building: npc_dota_(goodguys|badguys)_(\w+) destroyed at (\d+(?:\.\d+)?)/;
const WINNING_TEAM = /winning_team: DOTA_GC_TEAM_(GOOD|BAD)_GUYS/;
const MATCH_OUTCOME = /match_outcome: k_EMatchOutcome_(Rad|Dire)Victory/;

// The engine's end-of-game lines. Returns { winner, t } or null.
function engineEnd(line) {
	let m = line.match(BUILDING);
	if (m && m[2] === "fort") {
		return { winner: m[1] === "goodguys" ? "dire" : "radiant", t: Number(m[3]), by: "fort" };
	}
	m = line.match(WINNING_TEAM);
	if (m) {
		return { winner: m[1] === "GOOD" ? "radiant" : "dire", t: null, by: "winning_team" };
	}
	m = line.match(MATCH_OUTCOME);
	if (m) {
		return { winner: m[1] === "Rad" ? "radiant" : "dire", t: null, by: "match_outcome" };
	}
	return null;
}

function parseArgs(argv) {
	let dir = null;
	let out = path.join(LOCAL_DIR, "match-logs");
	for (let i = 0; i < argv.length; i++) {
		if (argv[i] === "--out") {
			out = path.resolve(argv[++i]);
		} else if (dir === null) {
			dir = path.resolve(argv[i]);
		}
	}
	return { dir: dir || DEFAULT_DIR, out };
}

// The first "MM/DD hh:mm:ss " line prefix of a console (the client's console starts with a BOM).
const STAMP = /^\uFEFF?(\d\d)\/(\d\d) (\d\d):(\d\d):(\d\d) /m;
const HEAD_BYTES = 4096;
const DAY_MS = 24 * 3600 * 1000;

// A "MM/DD hh:mm:ss" stamp (local time, no year) as epoch ms. The year is the one of referenceMs (the file's
// mtime: a match starts before its console's last write); a stamp more than a day after it is from the year
// before (a game that started on 12/31 and was still written on 01/01).
function stampTime(parts, referenceMs) {
	const [month, day, hour, minute, second] = parts.map(Number);
	const year = new Date(referenceMs).getFullYear();
	const t = new Date(year, month - 1, day, hour, minute, second).getTime();
	return t > referenceMs + DAY_MS ? new Date(year - 1, month - 1, day, hour, minute, second).getTime() : t;
}

// When the match started: the stamp of the console's first dated line. Reads only the first 4 KB (a traced
// game's console can be 500+ MB). No dated line: the file's birth time, then its mtime.
function startTime(file) {
	const stat = fs.statSync(file);
	const buffer = Buffer.alloc(HEAD_BYTES);
	const fd = fs.openSync(file, "r");
	let bytes = 0;
	try {
		bytes = fs.readSync(fd, buffer, 0, HEAD_BYTES, 0);
	} finally {
		fs.closeSync(fd);
	}
	const m = buffer.toString("utf8", 0, bytes).match(STAMP);
	if (m) {
		return stampTime(m.slice(1), stat.mtimeMs);
	}
	return stat.birthtimeMs > 0 ? stat.birthtimeMs : stat.mtimeMs;
}

// console.<matchid>.log, oldest match first, so game numbers follow match order. Sorted by when the match
// started, not by mtime: the client stays in the menu after a lobby game and keeps writing that match's
// console, so its mtime moved past headless consoles written later and a re-split renumbered the games
// (2026-12-28). Matches that started in the same second (headless servers side by side) keep the order they
// had before, by mtime, then by name.
function matchLogs(dir) {
	return fs
		.readdirSync(dir)
		.filter((name) => /^console\.\d+\.log$/.test(name))
		.map((name) => {
			const file = path.join(dir, name);
			return { name, time: startTime(file), mtime: fs.statSync(file).mtimeMs };
		})
		.sort((a, b) => a.time - b.time || a.mtime - b.mtime || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0))
		.map((entry) => path.join(dir, entry.name));
}

// node split-console.js --self-test: the match order, on fake consoles in a temp folder.
function selfTest() {
	const os = require("os");
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), "split-console-"));
	const failed = [];
	const check = (ok, what) => {
		if (!ok) failed.push(what);
	};
	const write = (name, text, mtime) => {
		const file = path.join(dir, name);
		fs.writeFileSync(file, text, "utf8");
		fs.utimesSync(file, mtime, mtime);
		return file;
	};
	try {
		// The bug: the lobby game started first but its console was written last (client in the menu).
		write("console.9175764855.log", "\uFEFF12/28 22:57:22 [Server] PR:\n", new Date(2026, 11, 29, 1, 0, 0));
		write("console.117984704359912.log", "12/28 23:07:16 Steam AppId(570)\n", new Date(2026, 11, 28, 23, 40));
		// Headless servers started in the same second: the one written last goes last, then name order.
		write("console.117984778301302.log", "12/29 00:10:30 Steam AppId(570)\n", new Date(2026, 11, 29, 0, 50));
		write("console.117984778301301.log", "12/29 00:10:30 Steam AppId(570)\n", new Date(2026, 11, 29, 0, 55));
		write("console.117984778301304.log", "12/29 00:10:30 Steam AppId(570)\n", new Date(2026, 11, 29, 0, 58));
		write("console.117984778301303.log", "12/29 00:10:30 Steam AppId(570)\n", new Date(2026, 11, 29, 0, 58));
		// Not a match console: skipped.
		write("console.log", "12/28 20:00:00 menu\n", new Date(2026, 11, 28, 20, 0));
		const order = matchLogs(dir).map((file) => path.basename(file));
		check(
			order.join(",") ===
				"console.9175764855.log,console.117984704359912.log,console.117984778301302.log,console.117984778301301.log," +
					"console.117984778301303.log,console.117984778301304.log",
			`order by start (got ${order.join(",")})`
		);
		// The BOM before the first stamp.
		const bom = write("console.1.log", "\uFEFF12/28 22:57:22 x\n", new Date(2026, 11, 29, 3, 0));
		check(startTime(bom) === new Date(2026, 11, 28, 22, 57, 22).getTime(), "stamp after a BOM");
		// New Year: a 12/31 start written until January is from the year before, and sorts before a 01/01 start.
		check(
			stampTime(["12", "31", "23", "50", "00"], new Date(2027, 0, 1, 0, 40).getTime()) ===
				new Date(2026, 11, 31, 23, 50).getTime(),
			"12/31 start with a January mtime"
		);
		check(
			stampTime(["01", "01", "00", "05", "00"], new Date(2027, 0, 1, 0, 30).getTime()) ===
				new Date(2027, 0, 1, 0, 5).getTime(),
			"01/01 start with a January mtime"
		);
		// No dated line in the first 4 KB: birth time or mtime, never NaN.
		const plain = write("console.2.log", "no stamp here\n" + "x".repeat(HEAD_BYTES) + "\n12/28 10:00:00 late\n", 0);
		const stat = fs.statSync(plain);
		const fallback = startTime(plain);
		check(
			Number.isFinite(fallback) && fallback === (stat.birthtimeMs > 0 ? stat.birthtimeMs : stat.mtimeMs),
			"fallback without a stamp"
		);
	} finally {
		fs.rmSync(dir, { recursive: true, force: true });
	}
	console.log(failed.length ? `self-test FAILED: ${failed.join(", ")}` : "self-test ok");
	process.exit(failed.length ? 1 : 0);
}

function field(text, name) {
	const m = text.match(new RegExp("\\b" + name + "=(\\S+)"));
	return m ? m[1] : null;
}

function newGame(number) {
	return {
		number,
		lines: [],
		rank: {},
		ended: false,
		winner: null,
		endBy: null,
		endClock: null,
		version: null,
		radiant: null,
		dire: null,
	};
}

function vscript(line) {
	const at = line.indexOf("[VScript]");
	if (at < 0) {
		return null;
	}
	return line.slice(at + "[VScript]".length).trim();
}

function clockOf(text) {
	const m = text.match(/\bt=(-?\d+(?:\.\d+)?)/);
	return m ? Number(m[1]) : null;
}

function fmtClock(t) {
	if (t == null || Number.isNaN(t)) {
		return "?";
	}
	const sign = t < 0 ? "-" : "";
	const abs = Math.abs(t);
	const m = Math.floor(abs / 60);
	const s = Math.floor(abs % 60);
	return sign + m + ":" + String(s).padStart(2, "0");
}

function otherTeam(team) {
	return team === "radiant" ? "dire" : "radiant";
}

function parseFight(body) {
	const t = clockOf(body);
	let m = body.match(/\[SHy-FIGHT\] t=[-\d.]+ (\w+) death (\w+) respawn=(\S+) known=(\w+)/);
	if (m) {
		return { kind: "death", t, observer: m[1], hero: m[2], respawn: m[3], known: m[4] };
	}
	m = body.match(/\[SHy-FIGHT\] t=[-\d.]+ (\w+) (buyback|aegis|early-respawn) (\w+) deadFor=(\S+)/);
	if (m) {
		return { kind: m[2], t, observer: m[1], hero: m[3], deadFor: m[4] };
	}
	m = body.match(
		/\[SHy-FIGHT\] t=[-\d.]+ (\w+) push (\w+) lane=(\d+) was=([-\d.]+) floor=([-\d.]+) dead=(\d+) \(([^)]*)\) allies=(\d+) enemies=(\d+) hp=([-\d.]+)/
	);
	if (m) {
		return {
			kind: "push",
			t,
			observer: m[1],
			hero: m[2],
			lane: m[3],
			floor: Number(m[5]),
			dead: m[6],
			names: m[7],
			allies: m[8],
			enemies: m[9],
			hp: Number(m[10]),
		};
	}
	m = body.match(/\[SHy-FIGHT\] t=[-\d.]+ (\w+) push-held (\w+) lane=(\d+) dead=(\d+) \(([^)]*)\) why=(\S+)/);
	if (m) {
		return { kind: "push-held", t, observer: m[1], hero: m[2], lane: m[3], dead: m[4], names: m[5], why: m[6] };
	}
	m = body.match(/\[SHy-FIGHT\] t=[-\d.]+ (\w+) rosh (\w+) was=([-\d.]+) floor=([-\d.]+) dead=(\d+) \(([^)]*)\)/);
	if (m) {
		return { kind: "rosh", t, observer: m[1], hero: m[2], floor: m[4], dead: m[5], names: m[6] };
	}
	return null;
}

function summarize(g) {
	const bodies = [];
	let vscriptCount = 0;
	const tags = {};
	const errors = new Map();
	// Old logs print [OHA-...]: read every line in the new form (tools/shared.js normTags). // restructure:keep
	for (const line of g.lines.map(normTags)) {
		const body = vscript(line);
		if (body) {
			vscriptCount++;
			bodies.push(body);
			const tag = body.match(/\[(SHy-[A-Z]+|ROSH|WARN)\]/);
			if (tag) {
				tags[tag[1]] = (tags[tag[1]] || 0) + 1;
			}
		}
		// [SHy-ERROR]: errors caught by the OHA_Guard wrappers (game 034: six were missed here).
		if (/Script Runtime|\[WARN\]|\[SHy-ERROR\]|expected hscript|parameter \d+:/.test(line)) {
			const key = (body || line.replace(/^\S+ \S+ /, "")).replace(/t=[-\d.]+ /, "").slice(0, 160);
			errors.set(key, (errors.get(key) || 0) + 1);
		}
	}

	const buildings = [];
	for (const line of g.lines) {
		const m = line.match(BUILDING);
		if (m) {
			buildings.push({ side: m[1] === "goodguys" ? "radiant" : "dire", name: m[2], t: Number(m[3]) });
		}
	}

	const fights = bodies.map(parseFight).filter(Boolean);
	const deaths = fights.filter((f) => f.kind === "death");
	const returns = fights.filter((f) => f.kind === "buyback" || f.kind === "aegis" || f.kind === "early-respawn");
	const pushes = fights.filter((f) => f.kind === "push");
	const roshes = fights.filter((f) => f.kind === "rosh");
	const clocks = bodies.map(clockOf).filter((t) => t != null);
	// A loop, not Math.min(...clocks): a traced game has millions of lines and the spread overflows the stack
	// (headless game with Customize.Debug_Meepo_Trace, 2026-12-28: RangeError: Maximum call stack size exceeded).
	let t0 = null;
	let t1 = null;
	for (const t of clocks) {
		if (t0 === null || t < t0) t0 = t;
		if (t1 === null || t > t1) t1 = t;
	}
	if (g.endClock != null && (t1 == null || g.endClock > t1)) {
		t1 = g.endClock;
	}

	const out = [];
	out.push(`match ${g.matchId || "?"}`);
	out.push(`version ${g.version || "?"}`);
	out.push(
		`result ${g.ended ? g.winner || "unknown" : "unfinished"}` +
			(g.ended ? `  (from ${g.endBy || "?"}${g.endClock != null ? " at " + fmtClock(g.endClock) : ""})` : "")
	);
	out.push(`radiant ${g.radiant || "?"}`);
	out.push(`dire ${g.dire || "?"}`);
	out.push(`clock ${fmtClock(t0)} .. ${fmtClock(t1)}`);
	out.push(`lines ${g.lines.length}  vscript ${vscriptCount}`);
	out.push(`tags ${Object.entries(tags).map(([k, v]) => k + "=" + v).join(" ") || "none"}`);
	out.push("");

	// Scoreboard: the engine's end-of-match player stats (kills/deaths/assists per player slot;
	// slots 0-4 are Radiant and 128-132 Dire, in the lineup order of the "game" marker).
	// [SHy-FIGHT] death lines are not a death count: kill_window logs only some enemy deaths
	// (game 033: 26 of 125).
	const board = [];
	{
		let cur = {};
		for (const line of g.lines) {
			const m = line.match(
				/^\S+ \S+\s+(kills|deaths|assists|net_worth|player_slot|last_hits|denies|misses|gold_per_min|xp_per_minute|level|outposts_captured): (\d+)\s*$/
			);
			if (!m) continue;
			// "level" can appear in nested blocks too: the player's own comes first.
			if (m[1] === "level" && cur.level != null) continue;
			cur[m[1]] = Number(m[2]);
			if (m[1] === "player_slot") {
				if (cur.kills != null && cur.deaths != null) board.push(cur);
				cur = {};
			}
		}
	}
	const lineups = { radiant: (g.radiant || "").split(","), dire: (g.dire || "").split(",") };
	out.push(`scoreboard ${board.length ? "" : "(no end-of-match stats in this log)"}`);
	const seen = new Set();
	for (const p of board) {
		if (seen.has(p.player_slot)) continue;
		seen.add(p.player_slot);
		const side = p.player_slot >= 128 ? "dire" : "radiant";
		const hero = lineups[side][p.player_slot % 128] || "slot" + p.player_slot;
		out.push(
			`  ${side.padEnd(7)} ${hero.padEnd(20)} ${String(p.kills).padStart(2)}/${String(p.deaths).padStart(2)}/${String(p.assists ?? "?").padStart(2)}  net_worth=${p.net_worth ?? "?"}` +
				// Creep stats from the same end-of-match block (#71): last hits, denies, the engine's count of
				// missed last hits, gold and XP per minute, outposts captured.
				(p.last_hits != null
					? `  lvl=${p.level ?? "?"} lh=${p.last_hits} dn=${p.denies ?? "?"} miss=${p.misses ?? "?"} gpm=${p.gold_per_min ?? "?"} xpm=${p.xp_per_minute ?? "?"} outposts=${p.outposts_captured ?? "?"}`
					: "")
		);
	}
	out.push("");

	// [SHy-DEATH]: one line per bot death with its state just before (bots/lib/systems/match_trace.lua).
	const botDeaths = bodies
		.map((b) => b.match(/\[SHy-DEATH\] t=([-\d.]+) (\w+) deaths=(\d+) (.*)$/))
		.filter(Boolean);
	out.push(`deaths ${botDeaths.length}${botDeaths.length ? "" : "  (no [SHy-DEATH] lines: build before 2026.11.17-093)"}`);
	for (const m of botDeaths) {
		out.push(`  ${fmtClock(Number(m[1]))}  ${m[2]} #${m[3]}  ${m[4]}`);
	}
	out.push("");
	void deaths;
	void otherTeam;
	out.push("");

	const lost = { radiant: 0, dire: 0 };
	for (const b of buildings) {
		lost[b.side]++;
	}
	out.push(`buildings ${buildings.length}  radiant lost ${lost.radiant}, dire lost ${lost.dire}`);
	for (const b of buildings) {
		out.push(`  ${fmtClock(b.t)}  ${b.side} ${b.name}`);
	}
	out.push("");

	out.push(`returns ${returns.length}`);
	for (const r of returns) {
		out.push(`  ${fmtClock(r.t)}  ${r.kind} ${otherTeam(r.observer)} ${r.hero}  deadFor=${r.deadFor}`);
	}
	out.push("");

	const waves = [];
	for (const p of pushes) {
		if (p.hp >= 0.5 && p.floor < 0.99) {
			continue;
		}
		const prev = waves[waves.length - 1];
		if (
			prev &&
			prev.observer === p.observer &&
			prev.names === p.names &&
			prev.floor === p.floor &&
			p.t - prev.t1 <= 12
		) {
			prev.t1 = p.t;
			prev.n++;
			if (p.hp < prev.minHp) {
				prev.minHp = p.hp;
				prev.minHero = p.hero;
			}
			continue;
		}
		waves.push({
			observer: p.observer,
			names: p.names,
			floor: p.floor,
			dead: p.dead,
			lane: p.lane,
			allies: p.allies,
			enemies: p.enemies,
			t0: p.t,
			t1: p.t,
			n: 1,
			minHp: p.hp,
			minHero: p.hero,
		});
	}
	out.push(`pushes ${pushes.length}  waves ${waves.length} (hp under 0.50, or floor 0.99, merged per team)`);
	for (const w of waves) {
		const why = w.minHp < 0.5 ? "low-hp" : "multi-kill";
		const range = w.t0 === w.t1 ? fmtClock(w.t0) : `${fmtClock(w.t0)}-${fmtClock(w.t1)}`;
		out.push(
			`  ${range}  ${why}  ${w.observer} floor=${w.floor.toFixed(2)} lane=${w.lane} dead=${w.dead} (${w.names}) allies=${w.allies} enemies=${w.enemies} lowest=${w.minHero} ${w.minHp.toFixed(2)} x${w.n}`
		);
	}
	out.push("");

	// Kill-push floors held back because our own base was being hit.
	const held = [];
	for (const f of fights) {
		if (f.kind !== "push-held") {
			continue;
		}
		const prev = held[held.length - 1];
		if (prev && prev.observer === f.observer && prev.why === f.why && f.t - prev.t1 <= 12) {
			prev.t1 = f.t;
			prev.n++;
			prev.heroes.add(f.hero);
			continue;
		}
		held.push({ observer: f.observer, why: f.why, names: f.names, t0: f.t, t1: f.t, n: 1, heroes: new Set([f.hero]) });
	}
	out.push(`push held for base ${held.reduce((n, h) => n + h.n, 0)}  spans ${held.length}`);
	for (const h of held) {
		const range = h.t0 === h.t1 ? fmtClock(h.t0) : `${fmtClock(h.t0)}-${fmtClock(h.t1)}`;
		out.push(`  ${range}  ${h.observer} why=${h.why} dead=(${h.names}) heroes=${[...h.heroes].join(",")} x${h.n}`);
	}
	out.push("");

	// Base defense: every bot's three lane desires while our base was being hit.
	const defend = bodies.filter((b) => b.includes("[SHy-DEFEND]"));
	out.push(`base defense ${defend.length}`);
	for (const b of defend.slice(0, 80)) {
		out.push(`  ${fmtClock(clockOf(b))}  ${b.replace(/\[SHy-DEFEND\] t=[-\d.]+ /, "")}`);
	}
	if (defend.length > 80) {
		out.push(`  ... ${defend.length - 80} more`);
	}
	out.push("");

	const spans = [];
	for (const r of roshes) {
		const prev = spans[spans.length - 1];
		if (prev && prev.observer === r.observer && prev.names === r.names && prev.floor === r.floor && r.t - prev.t1 <= 20) {
			prev.t1 = r.t;
			prev.n++;
		} else {
			spans.push({ observer: r.observer, names: r.names, floor: r.floor, dead: r.dead, t0: r.t, t1: r.t, n: 1 });
		}
	}
	out.push(`roshan boosts ${roshes.length}  spans ${spans.length}`);
	for (const s of spans) {
		const range = s.t0 === s.t1 ? fmtClock(s.t0) : `${fmtClock(s.t0)}-${fmtClock(s.t1)}`;
		out.push(`  ${range}  ${s.observer} dead=${s.dead} (${s.names}) floor=${s.floor} x${s.n}`);
	}
	out.push("");

	// Purchases: each hero's buy order, plus recipe holds, stray recipes and dropped items.
	const buyOrder = new Map();
	const buyEvents = [];
	for (const b of bodies) {
		const m = b.match(/\[SHy-BUY\] t=[-\d.]+ (\S+) (\S+) (\S+)/);
		if (!m) {
			continue;
		}
		const [, hero, kind, item] = m;
		if (kind === "bought") {
			if (!buyOrder.has(hero)) {
				buyOrder.set(hero, []);
			}
			buyOrder.get(hero).push(item);
		} else {
			buyEvents.push(`  ${fmtClock(clockOf(b))}  ${b.replace(/\[SHy-BUY\] t=[-\d.]+ /, "")}`);
		}
	}
	out.push(`purchases ${[...buyOrder.values()].reduce((n, l) => n + l.length, 0)}  recipe/drop events ${buyEvents.length}`);
	for (const [hero, items] of buyOrder) {
		out.push(`  ${hero}: ${items.slice(0, 40).join(" ")}${items.length > 40 ? " ..." : ""}`);
	}
	out.push(...buyEvents.slice(0, 60));
	if (buyEvents.length > 60) {
		out.push(`  ... ${buyEvents.length - 60} more`);
	}
	out.push("");

	const items = bodies.filter((b) => b.includes("[SHy-ITEM]"));
	out.push(`item swaps ${items.length}`);
	for (const b of items.slice(0, 60)) {
		out.push(`  ${fmtClock(clockOf(b))}  ${b.replace(/\[SHy-ITEM\] t=[-\d.]+ /, "")}`);
	}
	if (items.length > 60) {
		out.push(`  ... ${items.length - 60} more`);
	}
	out.push("");

	// Teleports: reason, from, to, and which lane the target was on vs the bot's lane.
	const tps = bodies.filter((b) => b.includes("[SHy-TP]"));
	out.push(`teleports ${tps.length}`);
	for (const b of tps.slice(0, 80)) {
		out.push(`  ${fmtClock(clockOf(b))}  ${b.replace(/\[SHy-TP\] (t=[-\d.]+ )?/, "")}`);
	}
	if (tps.length > 80) {
		out.push(`  ... ${tps.length - 80} more`);
	}
	out.push("");

	// Tusk escape snowballs (with what triggered each), wave clears and Tag Team.
	const tusk = bodies.filter((b) => b.includes("[SHy-TUSK]"));
	out.push(`tusk ${tusk.length}`);
	for (const b of tusk.slice(0, 40)) {
		out.push(`  ${fmtClock(clockOf(b))}  ${b.replace(/\[SHy-TUSK\] t=[-\d.]+ /, "")}`);
	}
	out.push("");

	// Casts the bots tried but the guard refused: hidden abilities, missing or wrong targets.
	const casts = bodies.filter((b) => b.includes("[SHy-CAST]"));
	out.push(`refused casts ${casts.length}`);
	for (const b of casts.slice(0, 60)) {
		out.push(`  ${fmtClock(clockOf(b))}  ${b.replace(/\[SHy-CAST\] t=[-\d.]+ /, "")}`);
	}
	if (casts.length > 60) {
		out.push(`  ... ${casts.length - 60} more`);
	}
	out.push("");

	// Roshan calls: when each bot's desire turned on or off and why, gather status, commits.
	const rosh = bodies.filter((b) => b.includes("[SHy-ROSH]"));
	out.push(`roshan calls ${rosh.length}`);
	for (const b of rosh.slice(0, 150)) {
		out.push(`  ${fmtClock(clockOf(b))}  ${b.replace(/\[SHy-ROSH\] t=[-\d.]+ /, "")}`);
	}
	if (rosh.length > 150) {
		out.push(`  ... ${rosh.length - 150} more`);
	}
	out.push("");

	const lane = bodies.filter((b) => b.includes("[SHy-LANE]"));
	out.push(`laning ${lane.length}`);
	for (const b of lane.slice(0, 160)) {
		out.push(`  ${fmtClock(clockOf(b))}  ${b.replace(/\[SHy-LANE\] t=[-\d.]+ /, "")}`);
	}
	if (lane.length > 160) {
		out.push(`  ... ${lane.length - 160} more`);
	}
	out.push("");

	const lotus = bodies.filter((b) => b.includes("[SHy-LOTUS]"));
	out.push(`lotus ${lotus.length}`);
	for (const b of lotus) {
		const t = clockOf(b);
		out.push(`  ${fmtClock(t)}  ${b.replace("[SHy-LOTUS] ", "")}`);
	}
	out.push("");

	const stuck = [];
	let runeLines = 0;
	for (const b of bodies) {
		if (!b.includes("[SHy-RUNE]")) {
			continue;
		}
		runeLines++;
		const m = b.match(/\[SHy-RUNE\] (\S+) t=[-\d.]+ .*stuck=(\d+)/);
		const t = clockOf(b);
		if (m && Number(m[2]) > 0 && t != null && t > 0) {
			stuck.push(`  ${fmtClock(t)}  ${m[1]} stuck=${m[2]}  ${b.replace(/\[SHy-RUNE\] \S+ /, "")}`);
		}
	}
	out.push(`runes ${runeLines}  stuck after horn ${stuck.length}`);
	out.push(...stuck.slice(0, 40));
	if (stuck.length > 40) {
		out.push(`  ... ${stuck.length - 40} more`);
	}
	out.push("");

	out.push(`script errors ${[...errors.values()].reduce((n, c) => n + c, 0)}`);
	const ranked = [...errors.entries()].sort((a, b) => b[1] - a[1]);
	for (const [key, count] of ranked.slice(0, 12)) {
		out.push(`  x${count}  ${key}`);
	}
	out.push("");
	return out.join("\n") + "\n";
}

async function main() {
	if (process.argv.includes("--self-test")) {
		selfTest();
		return;
	}
	const { dir, out } = parseArgs(process.argv.slice(2));
	const logs = fs.existsSync(dir) ? matchLogs(dir) : [];
	if (logs.length === 0) {
		console.error(`No console.<matchid>.log files in ${dir}`);
		console.error("Pass the folder: node split-console.js <path\\to\\dota\\game\\dota>");
		process.exit(1);
	}
	fs.mkdirSync(out, { recursive: true });
	for (const name of fs.readdirSync(out)) {
		if (/^game-\d+.*\.(log|summary\.txt)$/.test(name)) {
			fs.unlinkSync(path.join(out, name));
		}
	}

	const index = [];
	let count = 0;
	let current = null;
	// Write a game and drop its lines as soon as the next one opens (its result is known by then), so memory holds
	// one game at a time. One console at a time was not enough: every game's lines kept until the end ran out of
	// memory at 2.9 GB of consoles (game 343, #687); all of them as one list of lines already did at 1.5 GB (2026-12-27).
	const flush = (g) => {
		const num = String(g.number).padStart(3, "0");
		const result = g.ended ? `${g.winner || "unknown"}-win` : "unfinished";
		const file = `game-${num}_${result}.log`;
		const summary = `game-${num}_${result}.summary.txt`;
		fs.writeFileSync(path.join(out, file), g.lines.join("\n") + "\n", "utf8");
		fs.writeFileSync(path.join(out, summary), summarize(g), "utf8");
		index.push(
			`${file}\tlines=${g.lines.length}\tmatch=${g.matchId || "?"}\tversion=${g.version || "?"}\tradiant=${g.radiant || "?"}\tdire=${g.dire || "?"}\tsummary=${summary}`
		);
		g.lines = null;
	};
	for (const log of logs) {
		const id = path.basename(log).match(/^console\.(\d+)\.log$/)[1];
		for (const line of fs.readFileSync(log, "utf8").split(/\r?\n/)) {
			const m = normTags(line).match(MARKER);
			if (m) {
				const [, phase, team, rest] = m;
				const rank = PHASE_RANK[phase];
				const wentBack = current !== null && current.rank[team] !== undefined && rank < current.rank[team];
				if (phase !== "end" && (current === null || current.ended || wentBack)) {
					if (current !== null) {
						flush(current);
					}
					count += 1;
					current = newGame(count);
				}
				if (current !== null) {
					current.rank[team] = Math.max(current.rank[team] ?? rank, rank);
					current.matchId = current.matchId || id;
					current.version = current.version || field(rest, "version");
					if (phase === "game") {
						current.radiant = current.radiant || field(rest, "radiant");
						current.dire = current.dire || field(rest, "dire");
					} else if (phase === "end") {
						current.ended = true;
						current.winner = current.winner || field(rest, "winner");
						current.endBy = current.endBy || "bot marker";
					}
				}
			}
			if (current !== null) {
				const end = engineEnd(line);
				if (end) {
					current.ended = true;
					if (!current.winner || current.winner === "unknown") {
						current.winner = end.winner;
					}
					current.endBy = current.endBy || end.by;
					if (end.t != null) {
						current.endClock = end.t;
					}
				}
				current.lines.push(line);
				current.matchId = current.matchId || id;
			}
		}
	}

	if (current !== null) {
		flush(current);
	}
	fs.writeFileSync(path.join(out, "index.txt"), index.join("\n") + "\n", "utf8");
	console.log(`${count} game(s) written to ${out}`);
	for (const row of index) {
		console.log("  " + row);
	}
}

if (require.main === module) {
	main().catch((err) => {
		console.error(err);
		process.exit(1);
	});
}

module.exports = { matchLogs, startTime, stampTime };
