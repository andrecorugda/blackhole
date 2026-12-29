/* Black Hole for C: pack and unpack Black Hole (.bh) files.
 *
 * Link blackhole.o (built by scripts/build-c.sh from src/c.bx) into your program; it needs only
 * libc and libpthread. Linux only for now: Burxt's C boundary (its A10.0) is built and tested there.
 *
 * Memory is the caller's. Every answer is written into a buffer you pass, with its capacity, and
 * nothing is returned for you to free. Inside a call the library holds a copy of the input and,
 * while decoding, at most what the file declares; memory_limit (bytes) refuses a file whose
 * declaration is larger, before anything is decoded. A call that fails returns 0 and
 * bh_last_error() says why; after a call that succeeds it returns NULL, which is how an empty output
 * (size 0) is told from a refusal. The host keeps running after any failure.
 *
 * State is per thread: call from any thread, and read bh_last_error() on the thread that called.
 * Memory the library takes for a call is not handed back to the system afterwards (see README, "C").
 */
#ifndef BLACKHOLE_H
#define BLACKHOLE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Every check made before decoding; nothing decoded. Answers the size the file opens to. */
int64_t bh_unpack_size(const void *file, int64_t n, int64_t memory_limit);

/* The memory_limit, in bytes, this file needs: pass it to bh_unpack if you trust the file. */
int64_t bh_unpack_memory(const void *file, int64_t n);

/* Opens file[0..n) into out[0..capacity). Refused, with nothing decoded, if the file declares more
 * memory than memory_limit bytes allow or opens to more than capacity bytes. Answers the bytes
 * written. Opens every mode (fast, dense, max). */
int64_t bh_unpack(const void *file, int64_t n, void *out, int64_t capacity, int64_t memory_limit);

/* The most bh_pack can write for n input bytes (n + 64). */
int64_t bh_pack_bound(int64_t n);

/* Packs data[0..n) into out[0..capacity); mode 0 fast, 1 dense, 2 max. Answers the bytes written.
 * The packer opens its own file before answering. */
#define BH_FAST 0
#define BH_DENSE 1
#define BH_MAX 2
int64_t bh_pack(const void *data, int64_t n, int64_t mode, void *out, int64_t capacity);

/* Why the last call on this thread failed, or NULL if it succeeded. Valid until the next call. */
const char *burxt_last_error(void);
static inline const char *bh_last_error(void) { return burxt_last_error(); }

#ifdef __cplusplus
}
#endif

#endif
