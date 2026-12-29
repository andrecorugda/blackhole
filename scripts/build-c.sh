#!/bin/bash
# Builds the C library from the pinned library in vendor/ and tests it:
#
#     scripts/build-c.sh            writes dist/c/blackhole.o, dist/c/libblackhole.a, dist/c/blackhole.h
#     scripts/build-c.sh --test     and then runs c/test.c against the command-line tool
#
# Needs a Burxt with `burxt build --library` (Burxt's A10.0; not in a release before 1.14.0), a C
# compiler, and Linux: the C boundary is built and tested only there so far.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
burxt="${BURXT:-burxt}"
cc="${CC:-cc}"
export BURXT_LIB="$here/vendor"
case "$(uname -s)" in Linux) ;; *) echo "build-c: Burxt's C boundary is Linux-only for now (its spec A10.0 §7)" >&2; exit 1;; esac
mkdir -p dist/c
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
if ! "$burxt" build --library src/c.bx -o dist/c/blackhole.o > "$scratch/log" 2>&1; then
    cat "$scratch/log" >&2
    if grep -q -- "--library\|export" "$scratch/log"; then
        echo "build-c: this Burxt ($("$burxt" --version | head -1)) cannot build a C library; it needs \`burxt build --library\` (Burxt 1.14.0, or develop from 66849d2, which also holds a loop of calls to flat memory)" >&2
    fi
    exit 1
fi
ar rcs dist/c/libblackhole.a dist/c/blackhole.o
cp c/blackhole.h dist/c/blackhole.h
echo "built dist/c/blackhole.o: $(wc -c < dist/c/blackhole.o | tr -d ' ') bytes; exports: $(nm -g --defined-only dist/c/blackhole.o | awk '{print $3}' | tr '\n' ' ')"
[ "${1:-}" = "--test" ] || exit 0

tool="$(ls dist/blackhole-* 2>/dev/null | head -1)"
[ -x "$tool" ] || { echo "build-c: no dist/blackhole-*; run scripts/build.sh first" >&2; exit 1; }
"$cc" -O2 -Wall -Wextra -Werror -o "$scratch/test" c/test.c -Ldist/c -lblackhole -lpthread
pairs=()
printf '' > "$scratch/empty"
for f in LICENSE-APACHE js/blackhole.wasm vendor/string.bx vendor/blackhole.bx "$scratch/empty"; do
    "$tool" pack --fast "$f" "$scratch/$(basename "$f").bh" > /dev/null
    pairs+=("$f" "$scratch/$(basename "$f").bh")
done
"$scratch/test" "${pairs[@]}"
