# Black Hole

Black Hole is a lossless compressor written in [Burxt](https://github.com/andrecorugda/burxt). Its
decoder checks a file completely before it writes a byte of output. The file declares how much
memory it will need, and the decoder refuses it if that is over your limit. Every reference stays
inside its bounds, and the output's CRC-32 has to match. A damaged or hostile file is refused, and
the refusal names the rule it broke. It can't make the decoder read out of bounds or use more memory
than it declared.

There are three ways to use it:

| | what | size |
|---|---|---|
| **`blackhole`** | a command-line tool: pack, unpack, describe, for Linux and Windows | 206,688 bytes (Linux x86-64) |
| **`js/`** | the decoder in WebAssembly, plus a JavaScript wrapper with no dependencies, for browsers and node (Deno untested) | 63,672 + 6,624 bytes; 18,796 + 2,689 gzipped |
| **`vendor/blackhole.bx`** | the library itself, for Burxt programs | |
| **`dist/c/`** (release: `blackhole-c-linux-x86_64.tar.gz`) | a C library: `blackhole.h`, `libblackhole.a`, five functions, Linux only. See [C](#c) | |

The format is specified in [FORMAT.md](FORMAT.md), format version 1, frozen. Someone who had read
only that document wrote a working decoder from it (see [What was tested](#what-was-tested)).

## Where it wins, and where it doesn't

These numbers come from `node tests/compare.mjs <files>`, on an Intel Core Ultra 7 155H laptop
(WSL2, node 20.20), on 2026-12-30, with the decoder Burxt 1.14.1 to 1.14.3 build (the same bytes). The files are in this repository, so you can run the same
command and check them. Sizes are in bytes. Times are the median decode in node, after warm-up.

| file | bytes | gzip -9 | brotli -q11 | bh fast | bh dense | bh max¹ | brotli ms | bh fast ms |
|---|---|---|---|---|---|---|---|---|
| `LICENSE-APACHE` | 11,358 | 3,928 | **3,056** | 3,860 | 3,753 | 3,072 | 0.08 | 1.90 |
| `vendor/string.bx` | 90,897 | 27,220 | 23,086 | 24,753 | 24,082 | **19,123** | 0.32 | 4.10 |
| `vendor/blackhole.bx` | 196,254 | 42,446 | 34,416 | 35,421 | 34,639 | **26,481** | 0.43 | 5.78 |
| `js/blackhole.wasm` | 63,672 | 19,082 | 15,242 | 14,544 | 14,109 | **12,734** | 0.19 | 3.66 |

¹ Only the native tool opens max files, not the browser decoder. Packing max is slow and needs a
lot of memory: `vendor/blackhole.bx` took 17.7 s and 2.2 GB to pack, and 0.62 s to unpack. Packing
fast took 0.32 s, and unpacking it was too quick for `time` to measure.

A larger module also ran through the same script. That file is not in this repository: it is
comet's `web/playground.wasm`, 923,125 bytes. Brotli -q11 gives 154,124 bytes, Black Hole fast
132,873 and dense 129,907. Decode takes 2.25 ms with brotli and 30.65 ms with Black Hole fast.

**Where brotli wins:**

- **Text, in the browser.** On every text file above, brotli -q11 is smaller than Black Hole fast or
  dense, the two modes a browser can open. Brotli also decodes 12 to 33 times faster, inside the
  browser, with no decoder to download.
- **Small files.** On an 11 KB file, brotli is 19% smaller than dense. Even max is no smaller than
  brotli there.
- **Fast connections.** Black Hole decodes in JavaScript's WebAssembly, not natively, so a smaller
  file helps only when the bytes it saves take longer to download than the extra decode time. For
  the 923 KB module above, fast saves 21,251 bytes and costs about 28 ms more to decode:
  21,251 × 8 bits ÷ 0.028 s ≈ 6 Mbit/s. On connections slower than that, Black Hole arrives first;
  on faster ones, brotli does. On a first visit the page must also download the decoder (18,796
  bytes gzipped) and compile it, which cancels most of the saving.

**Where Black Hole wins:**

- **WebAssembly modules**: 4.6% to 14% smaller than brotli -q11 in fast mode. The packer parses
  the module and splits it into streams; the decoder knows no format. It only follows the tags the
  packer wrote (FORMAT.md §10.2).
- **Source code with the native tool**: max is 17% to 23% smaller than brotli -q11 on the two Burxt
  files above.
- **Untrusted input**: every file is checked before decoding, and the memory limit is yours to set.

## Install

Each release attaches the command-line tool for **Linux x86-64** (`blackhole-linux-x86_64`) and
**Windows x86-64** (`blackhole-windows-x86_64.exe`). Copy it onto your PATH as `blackhole`, or
`blackhole.exe` on Windows. Neither needs Burxt installed.

**Building it yourself.** Black Hole is plain Burxt, so the tool builds anywhere Burxt runs. Install
Burxt ([Linux, macOS, Windows](https://burxt-lang.org/install/)): 1.13.0 or later on Linux, 1.14.3
or later on Windows, where earlier releases could not link `std/os.bx` and read files in text mode,
which damaged binary data. Then, in this repository:

```sh
BURXT_LIB="$PWD/vendor" burxt build src/cli.bx -o blackhole      # blackhole.exe on Windows
```

Linux x86-64 and Windows x86-64 are built and tested in CI. macOS is untested, and this repository
ships no binary for it. `scripts/build.sh` needs bash and avoids GNU-only tools, but has only been
run on Linux; the single command above needs nothing but Burxt.

**JavaScript.** Copy `js/blackhole.mjs` and `js/blackhole.wasm` into one folder. The wrapper finds
the decoder beside itself.

## Use

### Command line

```
blackhole pack [--fast | --dense | --max] <in> <out>
blackhole unpack [--memory <bytes>] <in> <out>
blackhole info <file>
```

- `pack`: fast is the default. Dense is 2% to 3% smaller and decodes about three times slower
  (`vendor/blackhole.bx`: 5.7 ms fast, 18.7 ms dense, in node). Max is much smaller on text, but the browser decoder can't open it (see the
  footnote under the table).
- `unpack`: the default limit is 2 GiB of memory. `--memory 512M` (or `K`, `G`) changes it.
  Over-limit files are refused before anything is decoded.
- `info`: prints the mode, the sizes, the declared memory and what it costs, every node and its
  block, and whether a browser can open the file. It decodes nothing.

Exit codes: `0` done, `1` the file was refused, `2` the command line was wrong, `3` a file couldn't
be read or written. A refusal says what to do next:

```
$ blackhole unpack --memory 1M page.bh page
blackhole: page.bh was refused: the file declares 2909654 bytes of memory, which costs 23277232 here; the limit given is 1048576
  this file needs more memory than allowed: pass --memory with a larger number of bytes, such as --memory 8G, if you trust it
```

### JavaScript

```js
import blackhole from "./blackhole.mjs";
const bytes = await blackhole.unpack(packed, { memoryLimit: 256 * 1024 * 1024 });
```

`packed` can be a `Uint8Array`, an `ArrayBuffer`, or a URL to fetch. If the file is refused, the
promise is rejected with the decoder's reason. The wrapper only moves bytes in and out. Every check
and every step of decoding runs inside `blackhole.wasm`, which is Burxt compiled to WebAssembly.

Serve `js/` over HTTP and open `js/example.html` to see the 19-line example page. It unpacks
`example.txt.bh` and shows the text.

`js/blackhole.wasm` is the same decoder the comet playground ships. Comet's own build script
(`blackhole/build.bx`), run on the library pinned here, writes these exact bytes.

### Burxt

```burxt
use "std/blackhole.bx";

let packed: [u8] = blackhole_pack(data, BH_FAST);              // BH_DENSE, BH_MAX
match blackhole_unpack_any(packed, 268435456) {                // limit in bytes
    Ok(bytes) => { ... }
    Error(why) => { print_error(why); }
}
```

`blackhole_unpack` is the small decoder that the browser build uses (fast and dense files only), and
`blackhole_unpack_any` opens everything. The library has shipped with Burxt itself since 1.9.0.
`vendor/` is a pinned copy of it, not a fork.

## How this repository relates to Burxt

`lib/blackhole.bx` in Burxt is the only source of Black Hole. This repository never edits it:

- `scripts/pin.sh <burxt checkout> <tag>` copies the library and its imports from that release tag
  into `vendor/`, and writes `PIN` with the tag, its commit and each file's SHA-256. It refuses
  anything that is not a release tag.
- `scripts/pin.sh <burxt checkout> --check` refuses if `vendor/` is not exactly what `PIN` names, or
  if the tag now points at a different commit.
- `scripts/build.sh` refuses to build unless `vendor/` matches `PIN`.
- `scripts/build.sh --check` refuses if the committed `js/blackhole.wasm` or `js/example.txt.bh`
  differ from what the sources build.

A change to Black Hole is made in Burxt, released there, then pinned here again.

The current pin is Burxt `v1.14.3` (commit `e2db8ffc`). `blackhole --version` prints it.

## What was tested

CI (`.github/workflows/ci.yml`) installs Burxt from its GitHub release, checked against the
release's `SHA256SUMS`. It runs `scripts/pin.sh --check` against Burxt at the pinned tag,
`scripts/build.sh --check`, and the round trip below. A second job builds the tool on Windows with
Burxt's own installer and runs the same round trip there, from Git Bash. The release workflow
(`.github/workflows/release.yml`) does all of it on a `v*` tag, then attaches the Linux and Windows
tools, the C library, the decoder and the wrapper, with their SHA-256 sums. It builds no macOS tool,
since none has been built in CI yet.

The decoder's bytes depend on the linker as well as the compiler. `js/blackhole.wasm` was checked
with LLD 22.1.6 (the `rust-lld` of Rust 1.97.1), and CI uses that same linker.

`tests/roundtrip.sh` packs a corpus in all three modes with the tool. It then opens every file with
both the tool and the JavaScript decoder (in node), and checks that each result matches the original
byte for byte. It also changes one byte at a time, every 97th byte, in two packed files, and checks
that the tool and node always agree: either both refuse, or both give back the original. The last
run passed on the Linux machine above. Deno wasn't installed, so it wasn't tested.

The example page was opened in headless Chrome 158 through Playwright. It showed the unpacked text,
and with a 1,000-byte limit it showed the refusal.

FORMAT.md was tested by handing it to a separate agent, along with packed files and their originals
and no access to the source. That agent wrote a full decoder in Python from the document alone. It
opened every test file correctly the first time: fast, dense and max, a tagged join, a hand-made
untagged join, and empty files. It also refused damaged ones. It reported four places where the
document was unclear, and all four were fixed. Its test files never used predict `flags = 1`,
predict context 4, or any copy parameters except `lc 2, lp 0, pb 0`.

## C

Linux only, for now: `c/blackhole.h` declares five functions over the decoder and packer, built
from `src/c.bx` with `burxt build --library` (Burxt's spec A10.0, released in Burxt 1.14.1). Each
release attaches it prebuilt, and CI builds and tests it on every push.

```sh
scripts/build-c.sh --test   # dist/c/blackhole.o, libblackhole.a, blackhole.h
cc -O2 your.c -Ldist/c -lblackhole -lpthread
```

```c
#include "blackhole.h"

int64_t size = bh_unpack_size(file, n, 256 << 20);         /* every check, nothing decoded */
if (bh_last_error()) { /* refused: bh_last_error() says why */ }
unsigned char *out = malloc(size ? size : 1);
bh_unpack(file, n, out, size, 256 << 20);                  /* bytes written, or 0 and an error */

int64_t cap = bh_pack_bound(len);                          /* len + 64 */
int64_t packed = bh_pack(data, len, BH_FAST, buf, cap);
```

- **Memory is the caller's.** Every answer goes into a buffer the caller passes, with its capacity.
  Nothing is returned for the caller to free. `memory_limit` refuses a file before decoding, as
  `--memory` does, and `bh_unpack_memory` says what limit a file needs.
- **Failure returns 0**, and `bh_last_error()` gives the message. After a success it returns NULL,
  which is how an empty output is told apart from a refusal. A refusal, a damaged file or a runtime
  error inside Burxt returns to the caller, and the host keeps running.
- `c/test.c` links the library from plain C, with no Burxt `main`. It packs five files in all three
  modes, and requires each fast file to be byte-identical to the tool's and every file to open to
  its original. It also checks the refusals: a limit one byte too small, a buffer one byte too
  small, every 97th byte damaged, NULL with a length, and a file that isn't Black Hole.

**Memory across calls**, measured on 2026-12-29 with Burxt develop `66849d2`, the fix released in
Burxt 1.14.1: resident memory of a
C host after 1 call, then after 20 (200 for the refusal loop).

| what the host does | after 1 call | after 20 calls |
|---|---|---|
| unpacks a fast 923 KB file | +3.7 MB | +3.7 MB |
| unpacks a dense 91 KB file | +13 MB | +13 MB |
| unpacks a max 91 KB file | +59 MB | +59 MB |
| refuses a damaged fast file, every other call | +0.3 MB | +0.3 MB after 200 calls |

All four stay flat. Before Burxt's fix (develop `e0d3f79`), the max row grew by about 50 MB a call
and the refusal row reached +37 MB. The cause was Burxt's runtime, not this library: an oversized
chunk's slot was overwritten on every call, and a failed call never rewound. The whole C test peaked
at 466 MB resident after the fix, against 5.3 GB before it.

## Licence

Black Hole is dual-licensed under the MIT licence ([LICENSE-MIT](LICENSE-MIT)) and the Apache
License 2.0 ([LICENSE-APACHE](LICENSE-APACHE)), at your option, like Burxt.
