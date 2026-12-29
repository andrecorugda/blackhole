/* Round-trips files through the C library and checks it against the command-line tool.
 *
 *     test <file> <tool-packed.bh>...    (pairs: an original, then the tool's fast file of it)
 *
 * For each original: packs it fast, dense and max through bh_pack, requires the fast file to be
 * byte-identical to the tool's, and opens every one through bh_unpack to the original bytes. Then
 * the refusals: a limit below what the file needs, a buffer too small, a damaged file, a NULL with
 * a length; each must fail with a message, and the host must still be running at the end. Prints
 * one line per check and "all agree", or exits 1. Plain C, linked against blackhole.o, no Burxt main.
 */
#include "blackhole.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>

static int failed = 0;
static void bad(const char *what, const char *name) {
    printf("not ok %s: %s (%s)\n", name, what, bh_last_error() ? bh_last_error() : "no error set");
    failed = 1;
}

static unsigned char *slurp(const char *path, int64_t *n) {
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); exit(1); }
    fseek(f, 0, SEEK_END); long len = ftell(f); fseek(f, 0, SEEK_SET);
    unsigned char *b = malloc(len ? len : 1);
    if (len && fread(b, 1, len, f) != (size_t)len) { perror(path); exit(1); }
    fclose(f);
    *n = len;
    return b;
}

static const char *base(const char *p) { const char *s = strrchr(p, '/'); return s ? s + 1 : p; }

int main(int argc, char **argv) {
    const int64_t limit = (int64_t)2 << 30;
    for (int i = 1; i + 1 < argc; i += 2) {
        int64_t n, tn;
        unsigned char *data = slurp(argv[i], &n), *tool = slurp(argv[i + 1], &tn);
        const char *name = base(argv[i]);
        for (int mode = 0; mode <= 2; mode++) {
            int64_t cap = bh_pack_bound(n);
            unsigned char *packed = malloc(cap);
            int64_t pn = bh_pack(data, n, mode, packed, cap);
            if (bh_last_error()) { bad("bh_pack failed", name); continue; }
            if (mode == 0 && (pn != tn || memcmp(packed, tool, pn) != 0)) { bad("the fast file differs from the tool's", name); }
            int64_t size = bh_unpack_size(packed, pn, limit);
            if (bh_last_error() || size != n) { bad("bh_unpack_size", name); continue; }
            unsigned char *out = malloc(size ? size : 1);
            int64_t got = bh_unpack(packed, pn, out, size, limit);
            if (bh_last_error() || got != n || memcmp(out, data, n) != 0) { bad("bh_unpack did not give back the original", name); continue; }
            printf("ok %s %s %lld -> %lld -> %lld, needs memory %lld\n", name, mode == 0 ? "fast" : mode == 1 ? "dense" : "max",
                   (long long)n, (long long)pn, (long long)got, (long long)bh_unpack_memory(packed, pn));
            free(out); free(packed);
        }
        /* Refusals, on the tool's fast file. */
        if (tn > 0 && n > 0) {
            int64_t need = bh_unpack_memory(tool, tn);
            unsigned char *out = malloc(n);
            if (bh_unpack(tool, tn, out, n, need - 1) != 0 || !bh_last_error() || !strstr(bh_last_error(), "the limit given is"))
                bad("a limit one byte too small was not refused by name", name);
            else if (bh_unpack(tool, tn, out, n, need) != n || bh_last_error())
                bad("exactly the needed limit was refused", name);
            if (bh_unpack(tool, tn, out, n - 1, limit) != 0 || !bh_last_error() || !strstr(bh_last_error(), "buffer holds"))
                bad("a buffer one byte too small was not refused", name);
            unsigned char *hurt = malloc(tn);
            int refused = 0, same = 0;
            for (int64_t at = 6; at < tn; at += 97) {
                memcpy(hurt, tool, tn); hurt[at] ^= 0x5a;
                int64_t g = bh_unpack(hurt, tn, out, n, limit);
                if (bh_last_error()) refused++;
                else if (g == n && memcmp(out, data, n) == 0) same++;
                else bad("a damaged file opened to different bytes", name);
            }
            printf("ok %s damaged at every 97th byte: %d refused, %d opened to the original, none to different bytes\n", name, refused, same);
            free(hurt); free(out);
        }
        free(data); free(tool);
    }
    if (bh_unpack(NULL, 5, NULL, 0, 1 << 20) != 0 || !bh_last_error()) bad("NULL with a length was not refused", "null");
    else printf("ok NULL with a length refused: %s\n", bh_last_error());
    if (bh_unpack("BKHX", 4, NULL, 0, 1 << 20) != 0 || !strstr(bh_last_error() ? bh_last_error() : "", "BKHL")) bad("not a Black Hole file", "magic");
    else printf("ok not a Black Hole file refused: %s\n", bh_last_error());
    struct rusage u; getrusage(RUSAGE_SELF, &u);
    printf("ok the host is still running; peak memory %ld KB\n", u.ru_maxrss);
    puts(failed ? "FAILED" : "all agree");
    return failed;
}
