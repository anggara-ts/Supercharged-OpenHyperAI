#!/usr/bin/env node
// Extract files from Dota's VPK (version 2) into a folder, for /patch-update (docs/PATCH_UPDATE.md, step 2).
//
//   node tools/vpk-extract.js <pak01_dir.vpk> <out folder> [prefix ...]
//
// Prefixes select paths by their start, e.g. scripts/npc/ resource/localization/abilities_english.txt
// scripts/shops.txt. Without a prefix it lists every path instead of extracting.
// Format (Valve Developer Community, "VPK file format"): header (signature 0x55aa1234, version 2, tree size, file data,
// archive MD5, other MD5 and signature section sizes), then a tree of extension / path / name strings, each entry with
// CRC, preload bytes, archive index, offset and length; archive index 0x7fff means the data follows the tree in the
// _dir file, else it is in <name>_<index:000>.vpk.
"use strict";
const fs = require("fs");
const path = require("path");

const [dirFile, outDir, ...prefixes] = process.argv.slice(2);
if (!dirFile) {
	console.error("usage: node tools/vpk-extract.js <pak01_dir.vpk> <out folder> [prefix ...]");
	process.exit(2);
}
const buf = fs.readFileSync(dirFile);
if (buf.readUInt32LE(0) !== 0x55aa1234) {
	throw new Error("not a VPK file: " + dirFile);
}
const version = buf.readUInt32LE(4);
const treeSize = buf.readUInt32LE(8);
const headerSize = version === 2 ? 28 : 12;
let pos = headerSize;
const treeEnd = headerSize + treeSize;
function readString() {
	const end = buf.indexOf(0, pos);
	const text = buf.toString("utf8", pos, end);
	pos = end + 1;
	return text;
}
const entries = [];
while (pos < treeEnd) {
	const ext = readString();
	if (ext === "") break;
	for (;;) {
		const dir = readString();
		if (dir === "") break;
		for (;;) {
			const name = readString();
			if (name === "") break;
			const preloadBytes = buf.readUInt16LE(pos + 4);
			const archiveIndex = buf.readUInt16LE(pos + 6);
			const offset = buf.readUInt32LE(pos + 8);
			const length = buf.readUInt32LE(pos + 12);
			pos += 18;
			const preloadAt = pos;
			pos += preloadBytes;
			const full = (dir === " " ? "" : dir + "/") + name + (ext === " " ? "" : "." + ext);
			entries.push({ full, preloadAt, preloadBytes, archiveIndex, offset, length });
		}
	}
}
if (prefixes.length === 0) {
	for (const e of entries) console.log(e.full);
	process.exit(0);
}
const base = dirFile.replace(/_dir\.vpk$/, "");
const archives = new Map();
function archive(index) {
	if (!archives.has(index)) {
		archives.set(index, fs.openSync(`${base}_${String(index).padStart(3, "0")}.vpk`, "r"));
	}
	return archives.get(index);
}
let count = 0;
for (const e of entries) {
	if (!prefixes.some((p) => e.full.startsWith(p))) continue;
	const parts = [buf.subarray(e.preloadAt, e.preloadAt + e.preloadBytes)];
	if (e.length > 0) {
		const data = Buffer.alloc(e.length);
		if (e.archiveIndex === 0x7fff) {
			buf.copy(data, 0, treeEnd + e.offset, treeEnd + e.offset + e.length);
		} else {
			fs.readSync(archive(e.archiveIndex), data, 0, e.length, e.offset);
		}
		parts.push(data);
	}
	const target = path.join(outDir, e.full);
	fs.mkdirSync(path.dirname(target), { recursive: true });
	fs.writeFileSync(target, Buffer.concat(parts));
	count++;
}
for (const fd of archives.values()) fs.closeSync(fd);
console.log(`${count} file(s) written to ${outDir}`);
