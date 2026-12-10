#!/usr/bin/env bash
# Select Forge tests from a reverse Solidity import graph (src/ + test/).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

SELF_CHECK=0
BASE_REF="origin/main"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --self-check)
      SELF_CHECK=1
      shift
      ;;
    --base)
      BASE_REF="${2:?}"
      shift 2
      ;;
    -h | --help)
      echo "Usage: $0 [--base REF] [--self-check]" >&2
      exit 0
      ;;
    *)
      BASE_REF="$1"
      shift
      ;;
  esac
done

if [[ "$SELF_CHECK" -eq 1 ]]; then
  export AFFECTED_TESTS_SELF_CHECK=1
  exec node --input-type=commonjs - "$ROOT" <<'NODE'
const fs = require("fs");
const path = require("path");
const { buildGraph, selectTests } = require(path.join(process.argv[2], "scripts/affected-tests-lib.cjs"));

const root = process.argv[2];
const seed = [path.join(root, "src/finance/ERC4626/ERC4626.sol")];
const tests = selectTests(root, seed);
const required = ["test/finance/ERC4626.t.sol", "test/finance/ERC7540.t.sol"];
for (const r of required) {
  if (!tests.includes(r)) {
    console.error(`self-check failed: missing ${r} in ${tests.join(", ")}`);
    process.exit(1);
  }
}
console.error("self-check ok:", tests.join(", "));
NODE
fi

# Library module is embedded via separate file for maintainability — created below in same commit
export AFFECTED_BASE_REF="$BASE_REF"
export AFFECTED_LOCAL="${AFFECTED_LOCAL:-1}"

node --input-type=commonjs - "$ROOT" <<'NODE'
const { execSync } = require("child_process");
const fs = require("fs");
const path = require("path");

const root = process.argv[2];
const { buildGraph, selectTests, toMatchPathGlob, isGlobalPath } = require(path.join(root, "scripts/affected-tests-lib.cjs"));

function gitLines(cmd) {
  try {
    return execSync(cmd, { cwd: root, encoding: "utf8" })
      .split("\n")
      .map((l) => l.trim())
      .filter(Boolean);
  } catch {
    return [];
  }
}

function collectChanged(baseRef, local) {
  const files = new Set();
  const base = baseRef.trim();
  if (base && !/^0+$/.test(base)) {
    for (const f of gitLines(`git diff --name-only ${base}...HEAD`)) files.add(f);
    for (const f of gitLines(`git diff --name-only ${base}..HEAD`)) files.add(f);
  }
  if (local === "1" || local === "true") {
    for (const f of gitLines("git diff --name-only")) files.add(f);
    for (const f of gitLines("git diff --name-only --cached")) files.add(f);
  }
  return [...files];
}

const baseRef = process.env.AFFECTED_BASE_REF || "origin/main";
const local = process.env.AFFECTED_LOCAL || "0";
const changed = collectChanged(baseRef, local);

if (changed.length === 0) {
  console.log("NONE");
  process.exit(0);
}

for (const f of changed) {
  if (isGlobalPath(f)) {
    console.log("FULL");
    process.exit(0);
  }
}

const solChanged = changed.filter((f) => f.endsWith(".sol") && (f.startsWith("src/") || f.startsWith("test/")));
const nonSol = changed.filter((f) => !f.endsWith(".sol"));

if (solChanged.length === 0) {
  console.log("NONE");
  process.exit(0);
}

// script/, package files, docs without .sol -> already NONE above
for (const f of changed) {
  if (f.endsWith(".sol") && !f.startsWith("src/") && !f.startsWith("test/")) {
    console.log("FULL");
    process.exit(0);
  }
}

const seeds = solChanged.map((f) => path.join(root, f));
const tests = selectTests(root, seeds);

if (tests.length === 0) {
  console.log("FULL");
  process.exit(0);
}

const glob = toMatchPathGlob(tests);
console.log(`--match-path ${glob}`);
NODE