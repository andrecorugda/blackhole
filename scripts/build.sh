#!/bin/bash
# Builds everything this repository ships from the pinned library in vendor/:
#
#     dist/blackhole-<os>-<arch>   the command-line tool, for the machine running this script
#     js/blackhole.wasm            the browser decoder (src/open.bx, linked exactly as comet links it)
#     js/example.txt.bh            the file js/example.html opens
#
#     scripts/build.sh            build all three
#     scripts/build.sh --check    build into a scratch folder and refuse if the committed
#                                 js/blackhole.wasm or js/example.txt.bh differ from what the sources build
#
# Needs Burxt 1.13.0 or later (`burxt` on PATH, or BURXT=/path/to/burxt) and, for the wasm decoder,
# rust-lld or wasm-ld (BH_LLD=/path/to/rust-lld to choose one). The compiler resolves `std/...`
# against vendor/ only (BURXT_LIB), so nothing outside this
# repository's pinned copy of the library is compiled in.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
burxt="${BURXT:-burxt}"
export BURXT_LIB="$here/vendor"
check="${1:-}"

# Burxt 1.13.0 or later: the release vendor/ is pinned from, and the compiler its bytes are checked
# against (an older compiler writes a different, still correct, binary). The compiler is part of what a binary is, so its version is printed.
version="$("$burxt" --version 2>/dev/null | sed -n 's/^burxt \([0-9][0-9.]*\).*/\1/p' | head -1)"
if [ -z "$version" ] || [ "$(printf '%s\n1.13.0\n' "$version" | sort -t. -k1,1n -k2,2n -k3,3n | head -1)" != "1.13.0" ]; then
    echo "build: needs Burxt 1.13.0 or later; \`$burxt --version\` says \"${version:-nothing}\". Set BURXT=/path/to/burxt" >&2
    exit 1
fi
echo "compiler: burxt $version ($(command -v "$burxt" || echo "$burxt"))"
[ -f PIN ] || { echo "build: no PIN; run scripts/pin.sh <burxt checkout> first" >&2; exit 1; }
tag="$(sed -n 's/^burxt-tag //p' PIN)"
sha() { if command -v sha256sum > /dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
size() { wc -c < "$1" | tr -d ' '; }
while read -r want f; do
    case "$want" in burxt-*) continue;; esac
    [ "$(sha < "vendor/$f")" = "$want" ] || { echo "build: vendor/$f does not match PIN; run scripts/pin.sh <burxt checkout> $tag" >&2; exit 1; }
done < PIN
printf '// Written by scripts/build.sh from PIN: the Burxt release vendor/ was copied from.\nconst BH_PINNED: String = "Burxt %s";\n' "$tag" > src/pin.bx

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

# The command-line tool, natively.
os="$(uname -s | tr 'A-Z' 'a-z')"; arch="$(uname -m)"
tool="dist/blackhole-$os-$arch"
mkdir -p dist
if [ "$check" != "--check" ]; then
    (cd "$scratch" && "$burxt" build "$here/src/cli.bx" -o "$here/$tool" > build.log 2>&1) || { cat "$scratch/build.log" >&2; exit 1; }
    echo "built $tool: $(size "$tool") bytes"
fi

# The browser decoder: comet's flags, so the same library gives the same bytes.
# The linker is part of the decoder's bytes too: js/blackhole.wasm was checked with LLD 22.1.6
# (rust-lld of Rust 1.97.1). BH_LLD names a rust-lld to use; otherwise the first one rustup has,
# otherwise wasm-ld.
lld="${BH_LLD:-$(ls "$HOME"/.rustup/toolchains/*/lib/rustlib/*/bin/rust-lld 2>/dev/null | head -1 || true)}"
if [ -z "$lld" ]; then lld="wasm-ld"; flavor=""; else flavor="-flavor wasm"; fi
echo "linker: $($lld $flavor --version 2>/dev/null | head -1) ($lld)"
(cd "$scratch" && "$burxt" build "$here/src/open.bx" --target wasm32-unknown-unknown -o "$scratch/open.o" > wasm.log 2>&1) || { cat "$scratch/wasm.log" >&2; exit 1; }
$lld $flavor --no-entry --allow-undefined --gc-sections \
    --export=bx.bh_open --export=burxt.alloc --export=memory \
    -z stack-size=1048576 --initial-memory=4194304 --max-memory=1073741824 \
    "$scratch/open.o" -o "$scratch/blackhole.wasm"
wasm_size="$(size "$scratch/blackhole.wasm")"
if [ "$wasm_size" -ge 65536 ]; then
    echo "build: the decoder is $wasm_size bytes; Black Hole's limit is 65,536" >&2; exit 1
fi

# The example the page opens, packed by the tool just built (or, when checking, a scratch build).
if [ "$check" = "--check" ]; then
    (cd "$scratch" && "$burxt" build "$here/src/cli.bx" -o "$scratch/blackhole" > cli.log 2>&1) || { cat "$scratch/cli.log" >&2; exit 1; }
    "$scratch/blackhole" pack --fast js/example.txt "$scratch/example.txt.bh" > /dev/null
    stale=0
    cmp -s "$scratch/blackhole.wasm" js/blackhole.wasm || { echo "build: js/blackhole.wasm is stale; run scripts/build.sh" >&2; stale=1; }
    cmp -s "$scratch/example.txt.bh" js/example.txt.bh || { echo "build: js/example.txt.bh is stale; run scripts/build.sh" >&2; stale=1; }
    [ "$stale" = 0 ] && echo "build: js/blackhole.wasm ($wasm_size bytes) and js/example.txt.bh are what the sources build"
    exit "$stale"
fi
cp "$scratch/blackhole.wasm" js/blackhole.wasm
echo "built js/blackhole.wasm: $wasm_size bytes, $(gzip -9c js/blackhole.wasm | wc -c) gzipped"
"$tool" pack --fast js/example.txt js/example.txt.bh
