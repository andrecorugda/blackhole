// Sizes and decode times, Black Hole against gzip and brotli, on files you name. Everything it
// prints can be reproduced on your machine:
//
//     node tests/compare.mjs file...
//
// Black Hole files are written by dist/blackhole-* (fast, dense and max; a max file opens only in
// the native tool) and opened by js/blackhole.mjs,
// the browser decoder; gzip -9 and brotli -q11 come from node's own zlib. Decode times are the
// median of 15 runs after 3 warm-up runs, in this process: a page's first load also compiles the
// decoder (about 20-30 ms more on the machine the README names), which this does not count.
import { execFileSync } from "node:child_process";
import { readFileSync, readdirSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, basename } from "node:path";
import zlib from "node:zlib";
import blackhole from "../js/blackhole.mjs";

const tool = join("dist", readdirSync("dist").find((f) => f.startsWith("blackhole-")));
const work = mkdtempSync(join(tmpdir(), "bh-compare-"));
async function time(fn) {
  for (let i = 0; i < 3; i++) await fn();
  const t = [];
  for (let i = 0; i < 15; i++) { const a = performance.now(); await fn(); t.push(performance.now() - a); }
  return t.sort((x, y) => x - y)[7];
}
const rows = [["file", "bytes", "gzip -9", "brotli -q11", "bh fast", "bh dense", "bh max (native only)", "brotli ms", "bh fast ms"]];
for (const path of process.argv.slice(2)) {
  const data = readFileSync(path);
  const gz = zlib.gzipSync(data, { level: 9 });
  const br = zlib.brotliCompressSync(data, { params: { [zlib.constants.BROTLI_PARAM_QUALITY]: 11, [zlib.constants.BROTLI_PARAM_SIZE_HINT]: data.length } });
  const sizes = {};
  for (const mode of ["fast", "dense", "max"]) {
    const out = join(work, basename(path) + "." + mode);
    execFileSync(tool, ["pack", "--" + mode, path, out]);
    sizes[mode] = readFileSync(out);
  }
  const back = await blackhole.unpack(sizes.fast);
  if (Buffer.compare(Buffer.from(back), data) !== 0) throw new Error(path + ": the browser decoder gave different bytes");
  const brMs = await time(() => zlib.brotliDecompressSync(br));
  const bhMs = await time(() => blackhole.unpack(sizes.fast));
  rows.push([basename(path), data.length, gz.length, br.length, sizes.fast.length, sizes.dense.length, sizes.max.length, brMs.toFixed(2), bhMs.toFixed(2)]);
}
rmSync(work, { recursive: true });
for (const r of rows) console.log("| " + r.join(" | ") + " |");
