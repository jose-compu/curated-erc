"use strict";

const fs = require("fs");
const path = require("path");

const GLOBAL_PATTERNS = [
  /^foundry\.toml$/,
  /^foundry\.lock$/,
  /^remappings\.txt$/,
  /^\.gitmodules$/,
  /^lib\//,
  /^\.github\/workflows\//,
  /^scripts\/affected-tests\.sh$/,
];

function isGlobalPath(rel) {
  return GLOBAL_PATTERNS.some((re) => re.test(rel.replace(/\\/g, "/")));
}

function readRemappings(root) {
  const file = path.join(root, "remappings.txt");
  if (!fs.existsSync(file)) return [];
  return fs
    .readFileSync(file, "utf8")
    .split("\n")
    .map((l) => l.trim())
    .filter((l) => l && !l.startsWith("#") && l.includes("="))
    .map((l) => {
      const eq = l.indexOf("=");
      return { prefix: l.slice(0, eq), target: l.slice(eq + 1) };
    })
    .sort((a, b) => b.prefix.length - a.prefix.length);
}

function listSolFiles(root) {
  const out = [];
  for (const dir of ["src", "test"]) {
    walk(path.join(root, dir), (p) => {
      if (p.endsWith(".sol")) out.push(p);
    });
  }
  return out;
}

function walk(dir, cb) {
  if (!fs.existsSync(dir)) return;
  for (const ent of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, ent.name);
    if (ent.isDirectory()) walk(p, cb);
    else cb(p);
  }
}

function parseImports(content) {
  const specs = [];
  const re = /import\s+(?:[^;]*?\s+from\s+)?["']([^"']+)["']\s*;/gs;
  let m;
  while ((m = re.exec(content)) !== null) specs.push(m[1]);
  return specs;
}

function resolveImport(root, remappings, importerAbs, spec) {
  let p = spec;
  for (const { prefix, target } of remappings) {
    if (p.startsWith(prefix)) {
      p = target + p.slice(prefix.length);
      break;
    }
  }
  let abs;
  if (p.startsWith(".")) {
    abs = path.normalize(path.join(path.dirname(importerAbs), p));
  } else if (p.startsWith("src/") || p.startsWith("test/")) {
    abs = path.normalize(path.join(root, p));
  } else {
    return null;
  }
  if (!abs.endsWith(".sol")) abs += ".sol";
  if (!abs.startsWith(root)) return null;
  const rel = path.relative(root, abs).replace(/\\/g, "/");
  if (!rel.startsWith("src/") && !rel.startsWith("test/")) return null;
  if (!fs.existsSync(abs)) {
    const alt = abs.replace(/\.sol$/, "");
    if (fs.existsSync(alt + ".sol")) return alt + ".sol";
    return null;
  }
  return abs;
}

function buildGraph(root) {
  const remappings = readRemappings(root);
  const files = listSolFiles(root);
  const forward = new Map();
  const reverse = new Map();

  for (const abs of files) {
    forward.set(abs, []);
    reverse.set(abs, []);
  }

  for (const abs of files) {
    const content = fs.readFileSync(abs, "utf8");
    for (const spec of parseImports(content)) {
      const dep = resolveImport(root, remappings, abs, spec);
      if (!dep || !forward.has(dep)) continue;
      forward.get(abs).push(dep);
      reverse.get(dep).push(abs);
    }
  }

  return { forward, reverse, files };
}

function selectTests(root, seedAbsPaths) {
  const { reverse, files } = buildGraph(root);
  const fileSet = new Set(files.map((f) => path.normalize(f)));
  const visited = new Set();
  const queue = [];

  for (const s of seedAbsPaths) {
    const n = path.normalize(s);
    if (!fileSet.has(n)) continue;
    visited.add(n);
    queue.push(n);
  }

  while (queue.length) {
    const cur = queue.pop();
    for (const importer of reverse.get(cur) || []) {
      if (visited.has(importer)) continue;
      visited.add(importer);
      queue.push(importer);
    }
  }

  const tests = [];
  for (const abs of visited) {
    const rel = path.relative(root, abs).replace(/\\/g, "/");
    if (rel.startsWith("test/") && rel.endsWith(".t.sol")) tests.push(rel);
  }
  return [...new Set(tests)].sort();
}

function toMatchPathGlob(testRelPaths) {
  if (testRelPaths.length === 1) return testRelPaths[0];
  const inner = testRelPaths.map((t) => t.replace(/^test\//, "").replace(/\.t\.sol$/, ""));
  return `test/{${inner.join(",")}}.t.sol`;
}

module.exports = {
  isGlobalPath,
  buildGraph,
  selectTests,
  toMatchPathGlob,
};