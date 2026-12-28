// Shared by the tools: where the local data lives, the log tag rename of #221, and the game files' KeyValues reader.
"use strict";
const path = require("path");

// Git-ignored local data: match logs, the verify tracker, generated reports and caches (#221).
const LOCAL_DIR = path.join(__dirname, "..", "local");

// The bots print [SHy-<TAG>] since #221; before that the same tags had the OHA prefix. Old match logs, tracker items
// and the "How to verify in game" lists of older PRs quote the old form, so every tool that reads a log line or a
// pattern passes it through normTags first and then only knows [SHy-...]. The old prefix is written so that it is not
// itself an old tag (tools/restructure.js --check).
const OLD_PREFIX = /\[OHA(?=-)/g;
const OLD_LUA_PREFIX = /%\[OHA(?=%-)/g;

function normTags(text) {
	return String(text).replace(OLD_PREFIX, "[SHy").replace(OLD_LUA_PREFIX, "%[SHy");
}

// Valve KeyValues (KV1), as in the game's scripts/npc/*.txt: "key" "value" pairs and "key" { ... } blocks, quoted or
// bare tokens, // comments, "#base" lines (skipped: the caller reads the included files itself), backslash escapes in
// quoted strings and [$PLATFORM] conditionals after a value (skipped). A block whose key repeats is merged into the
// first one. Used by tools/game-values.js, tools/item-builds/game-items.js and tools/skill-builds/gen-fixture.js.
function parseKeyValues(text) {
	let at = 0;
	const size = text.length;
	const skip = () => {
		for (;;) {
			while (at < size && /\s/.test(text[at])) at++;
			if ((text[at] === "/" && text[at + 1] === "/") || text[at] === "#") {
				while (at < size && text[at] !== "\n") at++;
				continue;
			}
			return;
		}
	};
	const token = () => {
		skip();
		if (at >= size) return null;
		const ch = text[at];
		if (ch === "{" || ch === "}") {
			at++;
			return ch;
		}
		if (ch === '"') {
			let end = at + 1;
			let value = "";
			while (end < size && text[end] !== '"') {
				if (text.charCodeAt(end) === 92) {
					value += text[end + 1];
					end += 2;
					continue;
				}
				value += text[end++];
			}
			at = end + 1;
			return { value };
		}
		let end = at;
		while (end < size && !/[\s{}"]/.test(text[end])) end++;
		const value = text.slice(at, end);
		at = end;
		return { value };
	};
	const block = () => {
		const out = {};
		for (;;) {
			const key = token();
			if (key === null || key === "}") return out;
			const value = token();
			if (value === null) return out;
			if (value === "{") {
				const child = block();
				out[key.value] = typeof out[key.value] === "object" ? Object.assign(out[key.value], child) : child;
			} else if (value !== "}") {
				out[key.value] = value.value;
			}
			skip();
			if (text[at] === "[") {
				while (at < size && text[at] !== "]") at++;
				at++;
			}
		}
	};
	return block();
}

module.exports = { LOCAL_DIR, normTags, parseKeyValues };
