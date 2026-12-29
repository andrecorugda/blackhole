# The Black Hole format

**Format version 1. This document: 1.0, 2026-12-29.**

This document is frozen for format version 1: a file written to it opens in every later decoder, and
nothing here will change except to correct an error. A new capability gets a new block number or a
new parameter, never a new meaning for an old one. A change to anything below this line gets a new
version of this document and, if the bytes change meaning, a new format version byte.

The reference implementation is `lib/blackhole.bx` in Burxt, copied into `vendor/` at the commit
`PIN` names. This document was written from that code. If the two disagree, that is a defect in
one of them: report it. Until it is settled, the bytes the reference packer writes are the files
that exist, so a decoder should open what they say.

Contents:

1. [Conventions](#1-conventions)
2. [The container](#2-the-container)
3. [The checks made before decoding](#3-the-checks-made-before-decoding)
4. [The memory declaration](#4-the-memory-declaration)
5. [Decoding the nodes](#5-decoding-the-nodes)
6. [Block 0: stored](#6-block-0-stored)
7. [The shared pieces: range decoder, counters, squash and stretch](#7-the-shared-pieces)
8. [Block 1: copy](#8-block-1-copy)
9. [Block 2: predict](#9-block-2-predict)
10. [Block 3: join, untagged and tagged](#10-block-3-join)
11. [Two decoder profiles](#11-two-decoder-profiles)
12. [A worked example](#12-a-worked-example)

## 1. Conventions

- A **byte** is 8 bits, 0..255. All arithmetic is on integers; there is no floating point anywhere in
  the format.
- **Integers** in the pseudocode are signed and at least 64 bits wide. No intermediate value below
  exceeds 2^63 for any input a decoder accepts.
- `a >> n` is an arithmetic shift (rounds toward minus infinity) when `a` may be negative, and a
  plain shift otherwise; `a & b`, `a | b`, `a ^ b` are bitwise; `/` in section 9 is floor division of
  non-negative numbers.
- A **varint** is an unsigned integer in little-endian base 128: each byte carries 7 bits, low bits
  first, and every byte but the last has its top bit (128) set. In the container (sections 2-5) a
  varint has at most 9 bytes; a decoder refuses a tenth. Inside a tagged join (section 10) a varint
  has at most 5 bytes.
- "Refuse" means: stop, produce no output, and report the rule that was broken.

## 2. The container

A file is, in order:

| field | encoding | meaning |
|---|---|---|
| magic | 4 bytes `42 4B 48 4C` | the ASCII letters `BKHL` |
| version | 1 byte | `1` |
| mode | 1 byte | `0` fast, `1` dense, `2` max (section 11) |
| size | varint | the length of the output, in bytes |
| memory | varint | the declared peak memory, in cells (section 4) |
| node count | varint | 1..64 |
| nodes | see below | the recipe, in order |
| stream count | varint | 0..64 |
| stream lengths | one varint each | |
| streams | the bytes of each stream, one after another | |
| CRC | 4 bytes, little endian | CRC-32 of the output |

The CRC is the CRC-32 of zlib, gzip and PNG: reflected polynomial `0xEDB88320`, initial value
`0xFFFFFFFF`, final XOR `0xFFFFFFFF`. The CRC of no bytes is 0.

A **node** is:

| field | encoding |
|---|---|
| block | 1 byte: `0` stored, `1` copy, `2` predict, `3` join |
| parameter count | varint |
| parameters | one varint each |
| input count | varint |
| inputs | one varint each: an input id |
| node size | varint: the length of what this node writes |

**Ids.** With `S` stored streams, ids `0 .. S-1` name the stored streams in file order, and id `S + v`
names the output of node `v`. Node `v` may read only stored streams and nodes before it: every input
id of node `v` is below `S + v`. The output of the file is the output of the last node.

## 3. The checks made before decoding

A decoder makes every check in this section before it writes a single byte of output, in this
order. Where a refusal is quoted, that is how the reference decoder words it; the wording is advice
for people, not part of the format, and a decoder may word its refusals as it likes.

1. The file starts with `BKHL`. *"not a Black Hole file: it does not start with the bytes BKHL"*
2. The file is at least 10 bytes long.
3. The version byte is 1.
4. The mode byte is 0, 1 or 2 (a small-profile decoder also refuses 2, section 11).
5. `size`, `memory` and `node count` are complete varints. *"the header ends before its numbers do"*
6. `1 <= node count <= 64`.
7. For each node, in order:
   - the block byte, parameter count, parameters, input count, inputs and node size are all present
     and complete varints;
   - its parameters are valid for its block:

     | block | parameters | valid when |
     |---|---|---|
     | 0 stored | none | count is 0 |
     | 1 copy | 5: `lc lp pb model order2` | `lc <= 8`, `lp <= 4`, `lc + lp <= 8`, `pb <= 4`, `model` is 0 or 1, `8 <= order2 <= 24` |
     | 2 predict | 8: `tbits mask lr limit mmin mbits rate flags` | `12 <= tbits <= 24`, `0 <= mask < 65536`, `1 <= lr <= 255`, `1 <= limit <= 1023`, `2 <= mmin <= 32`, `8 <= mbits <= 24`, `2 <= rate <= 10`, `flags` is 0 or 1 |
     | 3 join | none (untagged) or 1 (tagged) | the one parameter, if present, is 1 |

     Any other block byte is refused.
   - its input count is 1, except an untagged join, which reads 1..64 inputs.
8. The stream count is present and at most 64, and each stream length is present.
9. The header, the recipe, the stream table, the streams and the 4-byte CRC account for the file's
   length **exactly**: no byte is missing and none is left over. *"the streams the table declares do
   not add up to the file's length"*
10. For each node `v`, in order:
    - every input id is below `S + v`; *"... which does not exist yet: a node may read only stored
      streams and earlier nodes"*
    - the input size is the sum of the sizes of its inputs (a stored stream's size is its length; a
      node's is its node size);
    - a stored node's size equals its input size;
    - an untagged join's size equals its input size.
11. The last node's size equals `size`.
12. The memory the recipe needs (section 4) is at most `memory`.
13. `memory` is within the caller's limit (section 4).

Checks made **while** decoding, each a refusal:

- a block's coded stream ends before the block's output is complete;
- a copy reaches back before the start of its output, or runs past its node size;
- a tagged join's input is malformed in any way section 10 lists;
- the CRC-32 of the output differs from the one the file carries.

A block never writes more than its node size: a decoder can allocate every output buffer from the
recipe before decoding.

A coded stream may have bytes left over after its block's output is complete. They are not refused.

## 4. The memory declaration

`memory` is a count of **cells**: one cell per byte of every stored stream and every node's output,
and one cell per value of every model. The file declares it so that a decoder can refuse a file
before decoding it rather than run out of memory partway through.

The memory a recipe **needs** is:

```
needed = (sum of all stream lengths)
       + for each node v:
             node size of v
           + copy cells       if v is a copy node
           + predict cells    if v is a predict node
           + input size of v  if v is a join node (tagged or not)

copy cells    = 1846 + 768 * 2^(lc + lp)
              + (66304 + 2 * 2^order2      if model = 1, otherwise 0)

predict cells = 66048 + 2^tbits + 2^mbits
              + 768 * ni + 32
              + 65792 * 33 + 33
              + 4096 + 33 + 1024
              + 2 * ni + 3 * na
    where na = the number of bits set in mask, and ni = na + 5
```

A file is refused unless `needed <= memory`. The packer writes `memory = needed`.

**The limit.** What a cell costs is the decoder's business, not the file's. The reference decoder
holds a cell in at most 8 bytes, so with a caller's limit of `L` bytes it refuses a file unless
`memory <= floor(L / 8)`. A decoder with a different representation may charge differently; it must
still refuse before decoding, never during.

## 5. Decoding the nodes

Decode the nodes in order. Each node reads the bytes of its inputs (for an untagged join, all of
them, one after another; for every other block, its one input) and writes exactly its node size.
Then compare the CRC-32 of the last node's output with the file's.

Nodes that read only stored streams depend on nothing but the file, so a decoder may decode them in
parallel. The reference native decoder does; the result is the same.

## 6. Block 0: stored

The output is the input, unchanged.

## 7. The shared pieces

### 7.1 The range decoder

Copy and predict both read their stream through one range decoder. A stream is `data[from .. end)`.

```
start:
    if node size = 0: the output is empty; read nothing.
    if end - from < 5: refuse ("shorter than the five bytes its coder starts with")
    if data[from] != 0: refuse
    range = 0xFFFFFFFF
    code  = data[from+1] << 24 | data[from+2] << 16 | data[from+3] << 8 | data[from+4]
    at    = from + 5
    if code >= range: refuse

next_byte():
    if at < end: return data[at++]
    overrun = true; return 0
```

`overrun` is checked after every instruction of the copy block and after every byte of the predict
block: if it is set, refuse. Three ways of decoding one bit use it:

```
bit11(p):                 # copy's adaptive bit; p is the probability of 0, out of 2048
    bound = (range >> 11) * p
    if code < bound: range = bound;                    p += (2048 - p) >> 5; bit = 0
    else:            code -= bound; range -= bound;    p -= p >> 5;           bit = 1
    if range < 2^24: range <<= 8; code = (code << 8) + next_byte()

bit12(p1):                # a bit at a given probability; p1 is the probability of 1, out of 4096
    bound = (range >> 12) * (4096 - p1)
    if code < bound: range = bound;                 bit = 0
    else:            code -= bound; range -= bound; bit = 1
    while range < 2^24: range <<= 8; code = (code << 8) + next_byte()

bit16(p):                 # the same with p, the probability of 1, out of 65536
    bound = (range >> 16) * (65536 - p)
    (as bit12, with a loop to renormalise)

direct(n):                # n bits at even odds, most significant first
    v = 0
    repeat n times:
        range >>= 1
        if code >= range: code -= range; bit = 1 else bit = 0
        v = 2v + bit
        if range < 2^24: range <<= 8; code = (code << 8) + next_byte()
    return v
```

Note the difference: `bit11` and `direct` renormalise once, `bit12` and `bit16` renormalise in a
loop.

### 7.2 Counters

A **counter** is one integer, `p * 1024 + n`: `p` a 16-bit probability that the next bit is 1, and
`n` how many times it has been updated, up to a limit. A new counter is `32768 * 1024` (even odds,
never seen). Its 12-bit probability is `counter >> 14`.

```
recip[n] = floor(131072 / (2n + 3))        # for n = 0 .. 63 (copy) or 0 .. 1023 (predict)

update(counter, bit, limit):
    p = counter >> 10;  n = counter & 1023
    p = p + (((bit * 65535) - p) * recip[n] >> 16)      # arithmetic shift
    if n < limit: n += 1
    return p * 1024 + n
```

### 7.3 Squash and stretch

```
points = [1, 2, 3, 6, 10, 16, 27, 45, 73, 120, 194, 310, 488, 747, 1101, 1546, 2047,
          2549, 2994, 3348, 3607, 3785, 3901, 3975, 4022, 4050, 4068, 4079, 4085, 4089,
          4092, 4093, 4094]

squash(d):                 # a logit d to a 12-bit probability
    if d > 2047:  return 4095
    if d < -2047: return 1
    x = d + 2048;  w = x & 127;  i = x >> 7
    return (points[i] * (128 - w) + points[i+1] * w + 64) >> 7

stretch[0 .. 4095]:        # its inverse, as a table
    next = 0
    for x = -2047 .. 2047:
        v = squash(x)
        while next <= v: stretch[next] = x; next += 1
    while next < 4096: stretch[next] = 2047; next += 1
```

## 8. Block 1: copy

The copy block decodes literals and back-references through the range decoder, with the model LZMA
made standard (Igor Pavlov). Its parameters are `lc lp pb model order2`.

### 8.1 The model

One array `P` of 11-bit probabilities, every one starting at 1024, at these offsets:

| offset | name | cells |
|---|---|---|
| 0 | IS_MATCH | 12 states x 16 |
| 192 | IS_REP | 12 |
| 204 | IS_REP_G0 | 12 |
| 216 | IS_REP_G1 | 12 |
| 228 | IS_REP_G2 | 12 |
| 240 | IS_REP0_LONG | 12 x 16 |
| 432 | SLOT | 4 length states x 64 |
| 688 | SPECIAL | 114 |
| 802 | ALIGN | 16 |
| 818 | LENGTH | 514 |
| 1332 | REP_LENGTH | 514 |
| 1846 | LITERAL | 768 x 2^(lc + lp) |

```
tree(base, bits):                 # bits read most significant first
    m = 1
    repeat bits times: m = 2m + bit11(P[base + m])
    return m - 2^bits

reverse_tree(base, bits):         # bits read least significant first
    m = 1; v = 0
    for i = 0 .. bits-1: b = bit11(P[base + m]); m = 2m + b; v += b << i
    return v

length(base, ps):
    if bit11(P[base]) = 0:     return      tree(base + 2   + ps * 8, 3)
    if bit11(P[base + 1]) = 0: return  8 + tree(base + 130 + ps * 8, 3)
    return                            16 + tree(base + 258, 8)

distance(len):
    slot = tree(432 + min(len - 2, 3) * 64, 6)
    if slot < 4: return slot
    c = (slot >> 1) - 1
    d = (2 + (slot & 1)) << c
    if slot < 14: return d + reverse_tree(688 + d - slot - 1, c)
    d += direct(c - 4) << 4
    return d + reverse_tree(802, 4)

after_literal(s) = 0 if s < 4, s - 3 if s < 10, else s - 6
after_match(s)   = 7  if s < 7 else 10
after_rep(s)     = 8  if s < 7 else 11
after_short(s)   = 9  if s < 7 else 11
```

### 8.2 Decoding

```
state = 0; rep0 = rep1 = rep2 = rep3 = 0; out = []
while len(out) < size:
    pos = len(out); ps = pos & (2^pb - 1)
    if bit11(P[0 + state * 16 + ps]) = 0:                     # a literal
        prev = out[pos - 1] if pos > 0 else 0
        base = 1846 + 768 * (((pos & (2^lp - 1)) << lc) + (prev >> (8 - lc)))
        if model = 1:   byte = mixed_literal()                # section 8.3
        elif state < 7: byte = tree(base, 8)
        else:           byte = matched_literal(base, out[pos - rep0 - 1])
        append byte; state = after_literal(state)
    else:
        if bit11(P[192 + state]) = 0:                         # a new distance
            len = 2 + length(818, ps)
            d = distance(len)
            rep3, rep2, rep1, rep0 = rep2, rep1, rep0, d
            state = after_match(state)
        elif bit11(P[204 + state]) = 0:                       # rep0
            if bit11(P[240 + state * 16 + ps]) = 0:
                len = 1; state = after_short(state)
            else:
                len = 2 + length(1332, ps); state = after_rep(state)
        else:
            if bit11(P[216 + state]) = 0: d = rep1
            else:
                if bit11(P[228 + state]) = 0: d = rep2
                else: d = rep3; rep3 = rep2
                rep2 = rep1
            rep1 = rep0; rep0 = d
            len = 2 + length(1332, ps); state = after_rep(state)
        if rep0 >= pos:        refuse ("a copy reaches back ... before the start of the output")
        if len > size - pos:   refuse ("... runs past the declared size")
        repeat len times: append out[len(out) - rep0 - 1]
    if overrun: refuse

matched_literal(base, match_byte):
    symbol = 1; offs = 256
    while symbol < 256:
        match_byte = match_byte * 2
        bit = offs
        offs = offs & match_byte
        b = bit11(P[base + offs + bit + symbol])
        symbol = 2 * symbol + b
        if b = 0: offs = offs ^ bit
    return symbol - 256
```

### 8.3 The mixed literal model (`model = 1`)

With `model = 1` every literal is decoded by this model instead (the `LITERAL` probabilities are
still allocated and charged, and unused). It keeps a second array `Q` of
`66304 + 2 * 2^order2` integers:

| offset | contents | initial value |
|---|---|---|
| 0 | order-0 counters, 256 | `32768 * 1024` |
| 256 | order-1 counters, 65,536 | `32768 * 1024` |
| 65792 | match counters, 256 | `32768 * 1024` |
| 66048 | 32 weight sets of 8 | in each set: five of 18000, then 0, 0, 0 |
| 66304 | order-2 counters, 2^order2 | `32768 * 1024` |
| 66304 + 2^order2 | order-3 counters, 2^order2 | `32768 * 1024` |

`recip` is the 64-entry table of section 7.2. For each literal:

```
prev1, prev2, prev3 = the three bytes before pos (0 where there is none)
expected = out[pos - rep0 - 1] if rep0 < pos else -1
slots  = 2^(order2 - 8) - 1
h2   = (((prev2 * 256 + prev1 + 1) * 40503) & slots) * 256
h3   = ((((prev3 * 65536 + prev2 * 256 + prev1 + 1) * 1597334677) >> 13) & slots) * 256
mask = 2^order2 - 1
symbol = 1; agree = (expected >= 0)
for i = 7 down to 0:
    c0 = symbol
    c1 = 256 + prev1 * 256 + symbol
    c2 = 66304 + ((h2 + symbol) & mask)
    c4 = 66304 + 2^order2 + ((h3 + symbol) & mask)
    c3 = 65792; set = i
    if state >= 7: set += 8
    if agree:
        eb = (expected >> i) & 1
        c3 = 65792 + 1 + (state * 2 + eb) * 8 + i
        set += 16
    w = 66048 + set * 8
    s_k = stretch[Q[c_k] >> 14]          for k = 0..4
    dot = Q[w]*s0 + Q[w+1]*s1 + Q[w+2]*s2 + Q[w+3]*s3 + Q[w+4]*s4 + Q[w+5]*256
    p = clamp(squash(dot >> 16), 1, 4095)
    bit = bit12(p)
    err = ((bit << 12) - p) * 3
    Q[w+k] += (s_k * err) >> 12          for k = 0..4
    Q[w+5] += (256 * err) >> 12
    Q[c0] = update(Q[c0], bit, 30)
    Q[c1] = update(Q[c1], bit, 14)
    Q[c2] = update(Q[c2], bit, 14)
    Q[c3] = update(Q[c3], bit, 30)
    Q[c4] = update(Q[c4], bit, 14)
    if agree and bit != eb: agree = false
    symbol = 2 * symbol + bit
byte = symbol - 256
```

## 9. Block 2: predict

The predict block codes every bit of the output through a context-mixing model in the manner of
Matt Mahoney's PAQ family: counters in up to eighteen contexts, three mixers and a final mixer,
two refinement stages, and a 16-bit binary arithmetic coder (`bit16`). Its parameters are
`tbits mask lr limit mmin mbits rate flags`.

### 9.1 State

```
hash:
    mix32(x) = a ^ (a >> 15)         where a = (x * 1597334677) & 0xFFFFFFFF
    hc(h, v) = mix32(h ^ ((v * 668265263 + 374761393) & 0xFFFFFFFF))

active = the bit numbers 0..15 set in mask, ascending;  na = len(active);  ni = na + 5
T  : 66048 + 2^tbits counters, all 32768 * 1024
     [0..255] order 0, [256..65791] order 1, [65792..66047] match, [66048..] hashed
M  : 2^mbits integers, all 0 (the repeat index)
W  : 768 * ni weights, all 16384; then 8 sets of 4: (21845, 21845, 21845, 0)
     fw = 768 * ni
A  : 65792 rows of 33, each row = [squash((z - 16) * 128) * 16 for z = 0..32]
recip: the 1024-entry table of section 7.2
c4 = c8 = 0; w0 = w1 = w2 = 0; line_start = prev_line = 0; indent = prev_indent = 0
leading = true; depth = 0; quoted = 0; classes = 0; mlen = 0; mptr = 0
code_words = ((flags & 1) = 1)
```

### 9.2 Per byte

For each output position `pos` from 0 to `size - 1`, with `hist` the output so far:

```
prev1 = c4 & 255
lre = lr + (lr * 4 * 8192) / (pos + 8192)

# context hashes: for each a with id = active[a], h = mix32(id + 1) then
  id 0:  hc(h, c4 & 0xFFFF)
  id 1:  hc(h, c4 & 0xFFFFFF)
  id 2:  hc(h, c4)
  id 3:  hc(hc(h, c4), c8 & 0xFF)
  id 4:  hc(hc(h, c4), c8 & 0xFFFF)
  id 5:  hc(hc(h, c4), c8)
  id 6:  hc(h, prev1 + 256) if w0 = 0 else hc(h, w0)
  id 7:  hc(hc(h, w0), w1)
  id 8:  hc(hc(h, w0), w2)
  id 9, 10: col = pos - line_start
         above = hist[prev_line + col] if prev_line + col < line_start else 0
         id 9:  hc(h, above * 256 + prev1)
         id 10: hc(h, above * 256 + min(col, 255))
  id 11: hc(h, ((min(indent, 63) * 64 + min(prev_indent, 63)) * 2 + leading) * 256 + prev1)
  id 12: hc(h, (c4 >> 8) & 0xFFFF)
  id 13: hc(h, c4 >> 16)
  id 14: hc(h, classes * 256 + prev1)
  id 15: hc(h, ((depth * 4 + quoted) * 256 + prev1) * 4 + (w0 & 3))
  hs[a] = the result

# the repeat
if mlen > 0:
    if hist[mptr] = prev1 and mptr + 1 < pos: mlen = min(mlen + 1, 65535); mptr += 1
    else: mlen = 0
if pos >= mmin:
    hm = 0
    for b = 1 .. mmin: hm = hc(hm, hist[pos - b])
    hm = hm & (2^mbits - 1)
    if mlen = 0 and M[hm] > 0:
        cand = M[hm]; l = 0
        while l < 64 and cand - 1 - l >= 0 and hist[cand - 1 - l] = hist[pos - 1 - l]: l += 1
        if l > 0: mlen = l; mptr = cand
    M[hm] = pos
expected = hist[mptr] if mlen > 0 else -1
lenb = 0 if mlen = 0; mlen if mlen < 16; else min(31, 16 + ((mlen - 16) >> 2))
```

### 9.3 Per bit

`c0 = 1`; for `bpos = 0 .. 7`:

```
if bpos = 0 or bpos = 4:                     # find each context's 16-cell bucket
    for each a:
        hb = hc(hs[a], 0) if bpos = 0 else hc(hs[a], c0)
        line  = 66048 + (hb & (2^tbits / 32 - 1)) * 32
        check = (hb >> 20) + 1
        if T[line] = check:           base[a] = line
        elif T[line + 16] = check:    base[a] = line + 16
        else:
            victim = line + 16 if (T[line + 1] & 1023) > (T[line + 17] & 1023) else line
            T[victim] = check; T[victim + 1 .. victim + 15] = 32768 * 1024
            base[a] = victim
    nib = 1

ix[0] = c0;  ix[1] = 256 + prev1 * 256 + c0;  ix[a + 2] = base[a] + nib
sv[g] = stretch[T[ix[g]] >> 14]                         for g = 0 .. na + 1
if expected >= 0:
    ebit = (expected >> (7 - bpos)) & 1;  agree = lenb
    ix[na + 2] = 65792 + lenb * 2 + ebit
    sv[na + 2] = stretch[T[ix[na + 2]] >> 14]
    sv[na + 3] = +min(mlen, 32) * 32 if ebit = 1 else -min(mlen, 32) * 32
else:
    agree = 0; sv[na + 2] = 0; sv[na + 3] = 0
sv[na + 4] = 256

wa = c0 * ni;  wb = 256 * ni + (agree * 8 + bpos) * ni;  wc = 512 * ni + prev1 * ni
da = clamp((sum over g of W[wa + g] * sv[g]) >> 16, -2047, 2047)     # likewise db with wb, dc with wc
pa, pb, pc = squash(da), squash(db), squash(dc)
wf = fw + bpos * 4
df = clamp((W[wf]*da + W[wf+1]*db + W[wf+2]*dc + W[wf+3]*256) >> 16, -2047, 2047)
pf = squash(df)

xi = df + 2048;  lo = xi >> 7;  wgt = xi & 127
a1 = c0 * 33 + lo;  a2 = (256 + prev1 * 256 + c0) * 33 + lo
p1 = (A[a1] * (128 - wgt) + A[a1 + 1] * wgt) >> 7          # A is the flat array of rows
p2 = (A[a2] * (128 - wgt) + A[a2 + 1] * wgt) >> 7
p  = clamp((pf * 32 + p1 + p2) >> 2, 32, 65504)
y  = bit16(p)

# learn
t = y << 12
W[wa + g] += (sv[g] * ((t - pa) * lre)) >> 16       for every g; likewise wb with pb, wc with pc
ef = (t - pf) * lre
W[wf] += (da * ef) >> 16;  W[wf+1] += (db * ef) >> 16;  W[wf+2] += (dc * ef) >> 16;  W[wf+3] += (256 * ef) >> 16
A[a1 + (wgt >> 6)] += ((y * 65535) - A[a1 + (wgt >> 6)]) >> rate
A[a2 + (wgt >> 6)] += ((y * 65535) - A[a2 + (wgt >> 6)]) >> rate
T[ix[0]] = update(T[ix[0]], y, 127)
T[ix[g]] = update(T[ix[g]], y, limit)               for g = 1 .. na + 1
if expected >= 0:
    T[ix[na + 2]] = update(T[ix[na + 2]], y, 255)
    if y != ebit: expected = -1
c0 = 2 * c0 + y;  nib = 2 * nib + y
```

All shifts of possibly negative values are arithmetic. After the eighth bit: if `overrun`, refuse.

### 9.4 After each byte

```
c = c0 - 256; append c to hist
c8 = ((c8 << 8) & 0xFFFFFFFF) | (c4 >> 24)
c4 = ((c4 << 8) & 0xFFFFFFFF) | c
word(c) = c in a..z or A..Z, or c >= 128, or (code_words and (c in 0..9 or c = '_'))
if word(c):     w0 = hc(w0, c + 32 if c in A..Z else c)
elif w0 != 0:   w2 = w1; w1 = w0; w0 = 0
class(c) = 1 a..z, 2 A..Z, 3 0..9, 4 space, 5 LF or CR, 6 tab, 7 c >= 128, otherwise 0
classes = (classes * 8 + class(c)) & 0xFFFFFF
if c = 10:      prev_line = line_start; line_start = pos + 1; prev_indent = indent; indent = 0; leading = true
elif leading:   if c = 32: indent += 1  elif c = 9: indent += 4  else: leading = false
if c in ( [ {:  depth = min(depth + 1, 15)
if c in ) ] }:  depth = max(depth - 1, 0)
if c = '"':     quoted ^= 1
if c = "'" and (prev1 = 32 or prev1 = 10 or quoted >= 2): quoted ^= 2
```

(`prev1` here is still the byte before `c`.)

## 10. Block 3: join

### 10.1 Untagged (no parameter)

The output is the bytes of its inputs, one after another, in the order listed. Its size equals the
sum of its inputs' sizes (checked before decoding).

### 10.2 Tagged (parameter 1)

A tagged join has exactly one input, and rebuilds its output by following tags. It knows no file
format: it copies bytes and counts. An encoder that understands a format chooses how to split it;
the decoder only follows. The input is:

| field | encoding |
|---|---|
| `m` | varint, 1..14: the number of regions; region 0 holds the tags |
| region lengths | `m` varints |
| field mask | varint: bit `k` set means region `k` is counted in **fields** |
| `E` | 1 byte: the escape |
| default chains | 256 chains, one for each byte value, in order |
| the regions | region 0, region 1, ... in order, each of its declared length |

A **field** is a run of bytes up to and including the first byte below 128 (a varint or LEB128).

A **chain** is a list of copies. Each copy is one byte `t = last << 7 | k << 3 | c`, where `k`
(0..15) is the region and `c` (0..7) the count; if `c = 0` a varint count follows the byte. The top
bit is set on the last copy of the chain. The byte 255 alone is the empty chain. (255 cannot begin
a non-empty chain: it would name region 15, and there are at most 14.)

Applying a copy `(k, count)`: from region `k`'s cursor, take `count` bytes, or `count` fields if
region `k` is counted in fields, and append them to the output. Region 0's cursor is the read
position in region 0 itself, so a copy from region 0 takes the bytes that follow.

```
read m, the lengths, the mask, E, then the 256 default chains
the regions start here; their lengths must account for the rest of the input exactly
cursor[k] = the start of region k
read a chain from region 0 (the opening chain) and apply it
loop:
    if len(out) = size: stop
    b = next byte of region 0
    if b != E: append b; apply default_chain[b]
    else:      read a chain from region 0; then l = next byte of region 0;
               append l; apply that chain
```

Refuse ("the tagged join's input is damaged") if: a varint is cut short or longer than 5 bytes;
`m` is outside 1..14; the input ends before the 256 chains or `E` do; the region lengths do not
account for the rest of the input exactly; a chain is cut short; a copy names a region `k >= m` (checked as each chain is read, so a bad
default chain is refused even if no literal ever applies it); a
copy would read past its region's end or write past `size`; region 0 runs out while a byte or a
chain is needed; or, when the output is complete, any region's cursor is not exactly at its end.

## 11. Two decoder profiles

The **full** profile opens every file above. The **small** profile is what a browser ships
(`js/blackhole.wasm`, 63,672 bytes as Burxt 1.14.1 builds it) and opens:

- mode 0 or 1 (it refuses mode 2 by its byte, naming the full decoder);
- blocks 0 stored, 1 copy and 3 tagged join, each node with exactly one input;
- not block 2 predict, and not an untagged join, both refused by name before decoding.

It makes every other check of section 3 unchanged, and charges a tagged join for its input as the
full profile does. A file both profiles open, they open to the same bytes.

The mode byte records the kind of file the packer kept, not the effort it was asked for: asked for
max, the reference packer keeps a dense or fast file when that is smaller (as it is for very small
inputs), and writes that file's mode byte. It writes predict blocks only in mode 2. Its entry
point `blackhole_pack`, which the `blackhole` tool calls, never writes an untagged join; a separate
entry point, `bh_pack_segments`, writes them, in mode 2. A fast or dense file the reference packer
writes always opens in the small profile.

## 12. A worked example

`js/example.txt.bh` (3,860 bytes), the start of which is:

```
42 4B 48 4C  01  00  DE 58  8A 9D 01  01  01  05  02 00 00 00 12  01  00  DE 58  01  F6 1D  00 05 09 ...
BKHL         v1  fast size  memory    1   copy 5  lc=2 lp=0 pb=0  1   id 0 size   1   3830  the stream
                      11358 20106     node     params  model=0    input     11358 stream bytes
                                                       order2=18
```

The memory check: one stream of 3,830 bytes, plus the node's 11,358 bytes, plus copy cells
`1846 + 768 * 2^(2+0) = 4918`, is 20,106, exactly what the file declares. The length check: the
fields before the stream take 26 bytes, so 26 + 3,830 + 4 (the CRC) = 3,860, the file's length.
`blackhole info js/example.txt.bh` prints the same reading.
