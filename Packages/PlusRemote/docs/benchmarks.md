# Decoder benchmarks

How fast PlusRFB's decoders fill a whole frame, at 1920 by 1080 and at 5120
by 2880, each against a yardstick timed in the same process on the same
machine. The ratio of the two is the decoder's own cost: it says the same
on any machine, where the milliseconds do not.

**These are not device numbers.** Every figure below was measured on one Mac,
in an optimised build of the package's tests, with another workflow building
and testing on the same machine. Nothing here ran on an iPhone, in the
simulator, against a real Mac or against Windows. A phone's figures are its
own and have to be read from the phone.

## How it is measured

`Tests/PlusRFBTests/DecoderBenchmarks.swift`. Each case makes its picture
when the test runs, from a fixed seed, and encodes it with the tests' own
encoders, which are written from `docs/protocol/rfb.md` and from nothing
else: nothing large is in the repository. One rectangle covers the whole
frame. Its bytes go through the real decoders into a real surface, in pieces
of 256 KiB, the most the client reads from the network at once; the
surface is locked for writing at the first rectangle and unlocked at the
end, as for an update. The first frame is compared with the picture pixel
for pixel. Then the decoder and its yardstick run by turns, so that both see
the same machine: at least 7 times each, and as many as fit in two seconds,
up to 51. The table has the median of each.

The pictures:

- **a desktop**: a flat background, a sidebar and three windows with title
  bars and lines of text-like strokes (one and two pixels wide, some with a
  lighter pixel beside them, as smoothed type has), a band with a gradient,
  and an area of photograph: waves of colour with grain;
- **solid tiles**: flat panels whose edges lie on the encoding's own grid (16
  for Hextile, 64 for ZRLE), so every tile has one colour;
- for ZRLE's palette and run tiles, the desktop without the gradient and the
  photograph: a few colours in every tile;
- for ZRLE's raw tiles, the photograph over the whole frame.

ZRLE uses the system's zlib at level 6. Its "a desktop, mixed tiles" case
sends each tile in a kind drawn at random among those that can carry it.
CopyRect moves the whole screen up by 37 rows, drawn before each run and
not timed.

The yardsticks, from the design the client was written to:

| Case | Yardstick |
|---|---|
| Raw at 32 bits | `memcpy` of the same bytes |
| Raw at 16 and 8 bits, Hextile | `memcpy` of the output (4 bytes a pixel) |
| CopyRect | `memmove` of the rows |
| ZRLE | `inflate` alone, on a new stream of the same bytes |

A case fails above its limit, in an optimised build only. A limit is the
first figure measured times about two, and never looser than the target
the design set: where twice the first figure was above that target, the
target is the limit. A debug build prints the figures and holds none of
them against a limit. An ordinary run, continuous integration included,
decodes every case once at 64 by 64 and compares the picture, and times
nothing.

To run it, in the package's folder:

```sh
PLUSRFB_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter DecoderBenchmarks
```

It prints one line beginning `bench-row:` for each row of the table below.
Whoever changes a decoder runs it, replaces the table, and says in the pull
request what moved.

## The last table

Measured on 2026-12-16 on an Apple M4 Mac mini (4 performance and 6
efficiency cores, 16 GB of memory), macOS 27.2.1, Xcode 27.2, Swift 6.4.2,
with the decoders as they are at commit `2bff6bc` (the commit that adds this
file changes no decoder). The one-minute load average was 27.2 when the run
began and 25.7 when it ended: another workflow was building and running
tests on the same Mac.

Times in milliseconds for one whole frame. "Within" is whether the ratio is
within its limit. The last column, for ZRLE only, is the ratio to `inflate`
and a `memcpy` of the output together; it is printed for the reason in the
next section and is not held against any limit.

| Case | Size | Decoder | Mpixel/s | Yardstick | Yardstick ms | Ratio | Limit | Within | Ratio to inflate and output copy |
|---|---|---|---|---|---|---|---|---|---|
| Raw, 32 bits | 1920 x 1080 | 0.16 | 12910 | memcpy of the same bytes | 0.15 | 1.10 | 2.0 | yes | - |
| Raw, 32 bits | 5120 x 2880 | 1.69 | 8719 | memcpy of the same bytes | 1.57 | 1.08 | 2.0 | yes | - |
| Raw, 16 bits | 1920 x 1080 | 0.52 | 3961 | memcpy of the output | 0.25 | 2.13 | 5.0 | yes | - |
| Raw, 16 bits | 5120 x 2880 | 3.52 | 4188 | memcpy of the output | 1.58 | 2.23 | 5.0 | yes | - |
| Raw, 8 bits | 1920 x 1080 | 0.46 | 4470 | memcpy of the output | 0.21 | 2.21 | 5.0 | yes | - |
| Raw, 8 bits | 5120 x 2880 | 3.94 | 3741 | memcpy of the output | 1.83 | 2.16 | 5.0 | yes | - |
| CopyRect, scrolled by 37 rows | 1920 x 1080 | 0.26 | 7847 | memmove of the rows | 0.20 | 1.31 | 1.5 | yes | - |
| CopyRect, scrolled by 37 rows | 5120 x 2880 | 2.64 | 5585 | memmove of the rows | 2.53 | 1.04 | 1.5 | yes | - |
| Hextile, solid tiles | 1920 x 1080 | 0.28 | 7417 | memcpy of the output | 0.21 | 1.31 | 3.0 | yes | - |
| Hextile, solid tiles | 5120 x 2880 | 2.70 | 5454 | memcpy of the output | 1.90 | 1.42 | 3.0 | yes | - |
| Hextile, a desktop, mixed tiles | 1920 x 1080 | 0.72 | 2870 | memcpy of the output | 0.23 | 3.11 | 7.0 | yes | - |
| Hextile, a desktop, mixed tiles | 5120 x 2880 | 3.77 | 3916 | memcpy of the output | 1.68 | 2.25 | 7.0 | yes | - |
| ZRLE, 32 bits, raw tiles | 1920 x 1080 | 18.16 | 114 | inflate alone on the same stream | 12.35 | 1.47 | 2.0 | yes | 1.44 |
| ZRLE, 32 bits, raw tiles | 5120 x 2880 | 124.10 | 119 | inflate alone on the same stream | 89.56 | 1.39 | 2.0 | yes | 1.36 |
| ZRLE, 32 bits, solid tiles | 1920 x 1080 | 0.16 | 13260 | inflate alone on the same stream | 0.00 | 197.44 | 2.0 | no | 0.76 |
| ZRLE, 32 bits, solid tiles | 5120 x 2880 | 2.62 | 5635 | inflate alone on the same stream | 0.01 | 390.04 | 2.0 | no | 1.39 |
| ZRLE, 32 bits, packed palette tiles | 1920 x 1080 | 1.30 | 1593 | inflate alone on the same stream | 0.15 | 8.57 | 2.0 | no | 4.17 |
| ZRLE, 32 bits, packed palette tiles | 5120 x 2880 | 9.21 | 1601 | inflate alone on the same stream | 0.83 | 11.12 | 2.0 | no | 4.05 |
| ZRLE, 32 bits, plain run tiles | 1920 x 1080 | 1.77 | 1173 | inflate alone on the same stream | 0.23 | 7.70 | 2.0 | no | 4.02 |
| ZRLE, 32 bits, plain run tiles | 5120 x 2880 | 7.23 | 2041 | inflate alone on the same stream | 0.86 | 8.36 | 2.0 | no | 2.93 |
| ZRLE, 32 bits, palette run tiles | 1920 x 1080 | 1.58 | 1309 | inflate alone on the same stream | 0.17 | 9.13 | 2.0 | no | 4.56 |
| ZRLE, 32 bits, palette run tiles | 5120 x 2880 | 6.38 | 2312 | inflate alone on the same stream | 0.63 | 10.12 | 2.0 | no | 2.89 |
| ZRLE, 32 bits, a desktop, mixed tiles | 1920 x 1080 | 6.91 | 300 | inflate alone on the same stream | 3.47 | 1.99 | 2.0 | yes | 1.89 |
| ZRLE, 32 bits, a desktop, mixed tiles | 5120 x 2880 | 45.03 | 327 | inflate alone on the same stream | 23.24 | 1.94 | 2.0 | yes | 1.82 |
| ZRLE, 16 bits, raw tiles | 1920 x 1080 | 10.81 | 192 | inflate alone on the same stream | 8.44 | 1.28 | 2.0 | yes | 1.25 |
| ZRLE, 16 bits, raw tiles | 5120 x 2880 | 76.27 | 193 | inflate alone on the same stream | 59.11 | 1.29 | 2.0 | yes | 1.26 |
| ZRLE, 16 bits, solid tiles | 1920 x 1080 | 0.28 | 7279 | inflate alone on the same stream | 0.00 | 325.57 | 2.0 | no | 0.95 |
| ZRLE, 16 bits, solid tiles | 5120 x 2880 | 2.61 | 5649 | inflate alone on the same stream | 0.01 | 467.47 | 2.0 | no | 1.46 |
| ZRLE, 16 bits, packed palette tiles | 1920 x 1080 | 1.40 | 1479 | inflate alone on the same stream | 0.19 | 7.45 | 2.0 | no | 3.46 |
| ZRLE, 16 bits, packed palette tiles | 5120 x 2880 | 9.54 | 1546 | inflate alone on the same stream | 0.91 | 10.51 | 2.0 | no | 4.01 |
| ZRLE, 16 bits, plain run tiles | 1920 x 1080 | 1.78 | 1168 | inflate alone on the same stream | 0.20 | 8.79 | 2.0 | no | 4.50 |
| ZRLE, 16 bits, plain run tiles | 5120 x 2880 | 7.29 | 2023 | inflate alone on the same stream | 0.76 | 9.54 | 2.0 | no | 2.96 |
| ZRLE, 16 bits, palette run tiles | 1920 x 1080 | 1.61 | 1284 | inflate alone on the same stream | 0.18 | 9.13 | 2.0 | no | 4.37 |
| ZRLE, 16 bits, palette run tiles | 5120 x 2880 | 6.33 | 2329 | inflate alone on the same stream | 0.62 | 10.26 | 2.0 | no | 2.97 |
| ZRLE, 16 bits, a desktop, mixed tiles | 1920 x 1080 | 4.86 | 427 | inflate alone on the same stream | 2.35 | 2.07 | 2.0 | no | 1.89 |
| ZRLE, 16 bits, a desktop, mixed tiles | 5120 x 2880 | 31.28 | 471 | inflate alone on the same stream | 15.43 | 2.03 | 2.0 | no | 1.84 |

Two earlier runs the same day, at one-minute load averages between 4.6 and
27.3, gave the same rows within and outside their limits, except that ZRLE's
mixed desktop at 32 bits was at 2.61 once (and at 1.97 and 1.93 in the
other run), and CopyRect at 1920 by 1080 ranged from 1.23 to 1.45: both lie
close to their limits, and a busy machine moves them across.

## What does not pass, and why

Raw, CopyRect, Hextile, ZRLE's raw tiles and its mixed desktop at 32 bits
are within their limits. ZRLE's solid, packed palette, plain run and palette
run tiles, at both pixel formats, and its mixed desktop at 16 bits are not,
and the release run fails on them: 18 assertions in 9 of the 18 tests, in
each of the three runs made with these limits.

For **solid, palette and run tiles the yardstick cannot be met by any
decoder.** Their compressed stream is small and inflates in a fraction of a
millisecond, while the decoder still has to write every pixel of the frame:
8 MB at 1920 by 1080 and 59 MB at 5120 by 2880. A frame of solid tiles is
filled at 5,600 to 13,300 megapixels a second, about as fast as `memcpy`
writes the same bytes, and is still 200 to 470 times its `inflate`. The
yardstick fits tiles whose decompressed bytes are most of the work: raw
tiles, at 1.3 to 1.5.

Against `inflate` and a copy of the output together, the work any ZRLE
decoder has to do, solid tiles come to 0.8 to 1.5, the mixed desktop to 1.8
to 1.9 and raw tiles to 1.3 to 1.4, while **packed palette, plain run and
palette run tiles stay at 2.9 to 4.6**. They are drawn at 1,200 to 2,300
megapixels a second, against 2,900 to 3,900 for Hextile's mixed desktop.
What is known about why, from reading `Sources/PlusRFB/Decode/ZRLEDecoder.swift`
and not from a profile: every tile is measured and then drawn, so its bytes
are walked twice; a packed tile takes each pixel's index out of its byte
with a shift and checks it against the palette; each run is one call to the
canvas, which checks it against the tile, and the text of these pictures is
made of short runs. None of this has been changed or timed apart.

So the limits of ZRLE are the design's target, 2.0 times `inflate`, as the
rule above says, and the release run fails on them until one of these is
decided: a yardstick that includes the output, a limit of its own for each
kind of tile, or faster palette and run loops. The ordinary run, which
continuous integration does, is not affected: it times nothing.

## What these figures are not

- Not a device's. An iPhone has other cores, other memory and another
  system; the first device figures are owed and are not here.
- Not the client's. They time one decoder on one thread, with no socket, no
  framer, no inbox and no sink. A whole update costs more.
- Not a comparison with any other client.
- Not steady: the Mac was shared, and figures below a millisecond move by a
  third between runs.
