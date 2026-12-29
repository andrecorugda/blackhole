// Unpacks one file with js/blackhole.mjs: `node tests/js-unpack.mjs in.bh out` (or `deno run
// --allow-read --allow-write tests/js-unpack.mjs in.bh out`). Exit 1 and the refusal on stderr when
// the decoder refuses the file.
import blackhole from "../js/blackhole.mjs";
const isDeno = typeof Deno !== "undefined";
const args = isDeno ? Deno.args : process.argv.slice(2);
const read = isDeno ? (p) => Deno.readFile(p) : async (p) => new Uint8Array(await (await import("node:fs/promises")).readFile(p));
const write = isDeno ? (p, b) => Deno.writeFile(p, b) : async (p, b) => (await import("node:fs/promises")).writeFile(p, b);
try {
  const bytes = await blackhole.unpack(await read(args[0]));
  await write(args[1], bytes);
} catch (refused) {
  console.error(String(refused.message || refused));
  if (isDeno) Deno.exit(1); else process.exit(1);
}
