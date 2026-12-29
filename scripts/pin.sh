#!/bin/bash
# Pins the Black Hole library from a Burxt release into vendor/, with the tag and commit it came from.
#
#     scripts/pin.sh <burxt checkout> <tag>     copy that tag's lib/blackhole.bx and what it uses, write PIN
#     scripts/pin.sh <burxt checkout> --check   refuse unless vendor/ is exactly the files of the tag
#                                               PIN names, and that tag is still the commit PIN names
#
# lib/blackhole.bx in Burxt is the single source of truth. Nothing under vendor/ is edited here:
# a change to Black Hole is made in Burxt, released there, and pinned again.
set -euo pipefail
burxt_repo="${1:?usage: scripts/pin.sh <burxt checkout> <tag> | --check}"
arg="${2:?usage: scripts/pin.sh <burxt checkout> <tag> | --check}"
here="$(cd "$(dirname "$0")/.." && pwd)"
# The modules the tool and the decoder use, and everything they import. Listed, then verified
# against the files' own `use` lines below, so a new import in Burxt is a refusal here, not a gap.
files="blackhole.bx files.bx hash.bx option.bx os.bx result.bx string.bx"
# SHA-256 of standard input: GNU coreutils on Linux, shasum on macOS.
sha() { if command -v sha256sum > /dev/null; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
if [ "$arg" = "--check" ]; then
    tag="$(sed -n 's/^burxt-tag //p' "$here/PIN")"
    pinned="$(sed -n 's/^burxt-commit //p' "$here/PIN")"
else
    tag="$arg"
    pinned=""
fi
case "$tag" in v[0-9]*) ;; *) echo "pin: \"$tag\" is not a release tag (v1.2.3); pin a release, not a branch or a hash" >&2; exit 1;; esac
commit="$(git -C "$burxt_repo" rev-parse --verify --quiet "$tag^{commit}")" \
    || { echo "pin: $burxt_repo has no tag $tag; fetch its tags (git fetch --tags)" >&2; exit 1; }
if [ -n "$pinned" ] && [ "$commit" != "$pinned" ]; then
    echo "pin: $tag is commit $commit in $burxt_repo, but PIN says $pinned: the tag moved" >&2; exit 1
fi
for f in $files; do
    if ! git -C "$burxt_repo" cat-file -e "$commit:lib/$f" 2>/dev/null; then
        echo "pin: lib/$f is not in Burxt $tag" >&2; exit 1
    fi
    for used in $(git -C "$burxt_repo" show "$commit:lib/$f" | sed -n 's/^use "\(std\/\)\{0,1\}\([^"]*\)";.*/\2/p'); do
        case " $files " in *" $used "*) ;; *)
            echo "pin: lib/$f uses $used, which is not in this script's list; add it to \`files\`" >&2; exit 1;;
        esac
    done
done
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/vendor"
for f in $files; do git -C "$burxt_repo" show "$commit:lib/$f" > "$scratch/vendor/$f"; done
{
    echo "burxt-tag $tag"
    echo "burxt-commit $commit"
    (cd "$scratch/vendor" && for f in $files; do printf '%s  %s\n' "$(sha < "$f")" "$f"; done)
} > "$scratch/PIN"
if [ "$arg" = "--check" ]; then
    if diff -r "$scratch/vendor" "$here/vendor" > /dev/null && diff "$scratch/PIN" "$here/PIN" > /dev/null; then
        echo "pin: vendor/ is Burxt $tag ($commit), unchanged"
        exit 0
    fi
    echo "pin: vendor/ differs from Burxt $tag; run scripts/pin.sh $burxt_repo $tag" >&2
    exit 1
fi
rm -rf "$here/vendor"
cp -r "$scratch/vendor" "$here/vendor"
cp "$scratch/PIN" "$here/PIN"
echo "pinned Burxt $tag ($commit): $files"
