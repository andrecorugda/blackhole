#!/bin/bash
# Round-trips a corpus through the command-line tool and the JavaScript decoder, and requires every
# answer to be the original, byte for byte, from both. Then damages packed files and requires both
# to refuse them.
#
#     tests/roundtrip.sh                 node; and deno when it is on PATH
#
# The corpus: files written here from fixed rules (so no download), and this repository's own
# sources and decoder. Prints one line per check and `all agree` at the end, or exits 1.
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
tool="$(ls dist/blackhole-* 2>/dev/null | head -1)"
[ -x "$tool" ] || { echo "no dist/blackhole-*; run scripts/build.sh" >&2; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/corpus"
python3 - "$work/corpus" <<'PY'
import sys, os
d = sys.argv[1]
open(os.path.join(d, "empty"), "wb").write(b"")
open(os.path.join(d, "one"), "wb").write(b"x")
open(os.path.join(d, "run"), "wb").write(b"a" * 5000)
open(os.path.join(d, "allbytes"), "wb").write(bytes(range(256)) * 4)
x = 12345
noise = bytearray()
for _ in range(20000):
    x = (x * 1103515245 + 12345) & 0x7fffffff
    noise.append(x >> 16 & 255)
open(os.path.join(d, "noise"), "wb").write(bytes(noise))
words = "lossless every byte comes back the decoder refuses a hostile file before it unpacks one".split()
x = 7
text = []
for _ in range(30000):
    x = (x * 1103515245 + 12345) & 0x7fffffff
    text.append(words[(x >> 16) % len(words)])
open(os.path.join(d, "words"), "w").write(" ".join(text))
PY
cp vendor/blackhole.bx "$work/corpus/blackhole.bx"
cp vendor/string.bx "$work/corpus/string.bx"
cp js/blackhole.wasm "$work/corpus/blackhole.wasm"
cp LICENSE-APACHE "$work/corpus/LICENSE-APACHE"
runtimes="node"
command -v deno > /dev/null && runtimes="node deno"
failed=0
say() { echo "$1"; }
bad() { echo "not ok $1"; failed=1; }
for f in "$work"/corpus/*; do
    name="$(basename "$f")"
    for mode in fast dense max; do
        packed="$work/$name.$mode.bh"
        "$tool" pack --$mode "$f" "$packed" > /dev/null || { bad "$name $mode: pack failed"; continue; }
        "$tool" unpack "$packed" "$work/$name.$mode.cli" > /dev/null || { bad "$name $mode: the tool refused its own file"; continue; }
        cmp -s "$f" "$work/$name.$mode.cli" || { bad "$name $mode: the tool gave back different bytes"; continue; }
        line="ok $name $mode $(wc -c < "$f" | tr -d " ") -> $(wc -c < "$packed" | tr -d " ") cli"
        written="$(od -An -tu1 -j5 -N1 "$packed" | tr -d ' ')"
        for rt in $runtimes; do
            if [ "$rt" = node ]; then js=(node tests/js-unpack.mjs); else js=(deno run --allow-read --allow-write tests/js-unpack.mjs); fi
            if [ "$written" = 2 ]; then
                # A max file: the browser decoder must refuse it by name, never decode it wrongly.
                if "${js[@]}" "$packed" "$work/$name.$mode.$rt" 2> "$work/why"; then bad "$name $mode: $rt opened a max file"; continue 2; fi
                grep -q "mode byte is 2" "$work/why" || { bad "$name $mode: $rt refused a max file without naming the mode: $(cat "$work/why")"; continue 2; }
                line="$line, $rt refuses (max)"
            else
                "${js[@]}" "$packed" "$work/$name.$mode.$rt" 2> "$work/why" || { bad "$name $mode: $rt refused: $(cat "$work/why")"; continue 2; }
                cmp -s "$work/$name.$mode.cli" "$work/$name.$mode.$rt" || { bad "$name $mode: $rt and the tool disagree"; continue 2; }
                line="$line = $rt"
            fi
        done
        say "$line"
    done
done
# Damage: every 97th byte of two packed files changed in turn; each copy must be refused by both, or
# (if the change lands where it cannot matter) give back the original. Never different bytes.
for name in words blackhole.wasm; do
    packed="$work/$name.fast.bh"
    size="$(wc -c < "$packed" | tr -d " ")"
    refused=0; same=0
    for ((at = 6; at < size; at += 97)); do
        python3 -c "import sys; b=bytearray(open(sys.argv[1],'rb').read()); b[int(sys.argv[2])]^=0x5a; open(sys.argv[3],'wb').write(b)" "$packed" "$at" "$work/hurt.bh"
        rm -f "$work/hurt.cli" "$work/hurt.js"
        tool_ok=0; node_ok=0
        "$tool" unpack "$work/hurt.bh" "$work/hurt.cli" > /dev/null 2>&1 && tool_ok=1
        node tests/js-unpack.mjs "$work/hurt.bh" "$work/hurt.js" 2> /dev/null && node_ok=1
        if [ "$tool_ok" != "$node_ok" ]; then
            bad "$name: damage at byte $at: the tool and node disagree on whether to open it"
        elif [ "$tool_ok" = 1 ]; then
            cmp -s "$work/hurt.cli" "$work/corpus/$name" && cmp -s "$work/hurt.js" "$work/corpus/$name" && same=$((same + 1)) \
                || bad "$name: damage at byte $at opened to different bytes"
        else
            refused=$((refused + 1))
        fi
    done
    say "ok $name damaged at every 97th byte: $refused refused by both the tool and node, $same opened by both to the original, none to different bytes"
done
if [ "$failed" = 0 ]; then echo "all agree"; else echo "FAILED"; exit 1; fi
