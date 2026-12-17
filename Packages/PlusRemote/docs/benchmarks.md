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
| ZRLE | `inflate`, on a new stream of the same bytes, and a `memcpy` of the output |

ZRLE's yardstick has two parts because its decoder has two jobs. A frame of
solid, palette or run tiles inflates in a fraction of a millisecond, and
every pixel of it still has to be written: 8 MB at 1920 by 1080 and 59 MB at
5120 by 2880. Against `inflate` alone, as the design first had it, no decoder
could have met a limit on such tiles. The two parts are timed one after the
other in each round, and their medians are added.

A case fails above its limit, in an optimised build only. A limit is the
largest figure first measured for its kind of case times about two; where the
design has a target of its own below that, the target is the limit (Raw at 32
bits, CopyRect, and ZRLE's raw tiles, solid tiles and mixed desktop, at 2.0).
**One limit is looser than the design's:** it holds every kind of ZRLE tile to
2.0, and palette and run tiles, at 3.0 to 4.8 here, have 9. That keeps them
from getting slower unnoticed, and does not say that they are fast enough.

A debug build prints the figures and holds none of them against a limit. An
ordinary run, continuous integration included, decodes every case once at 64
by 64 and compares the picture, and times nothing.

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
with the decoders as they are in the commit that adds this table. The
one-minute load average was 4.3 when the run began and when it ended.

Times in milliseconds for one whole frame. "Within" is whether the ratio is
within its limit. The last column, for ZRLE only, is the part of the
yardstick that `inflate` took.

| Case | Size | Decoder | Mpixel/s | Yardstick | Yardstick ms | Ratio | Limit | Within | Inflating alone, ms |
|---|---|---|---|---|---|---|---|---|---|
| Raw, 32 bits | 1920 x 1080 | 0.12 | 18012 | memcpy of the same bytes | 0.11 | 1.02 | 2.0 | yes | - |
| Raw, 32 bits | 5120 x 2880 | 1.58 | 9338 | memcpy of the same bytes | 1.46 | 1.08 | 2.0 | yes | - |
| Raw, 16 bits | 1920 x 1080 | 0.46 | 4536 | memcpy of the output | 0.14 | 3.18 | 5.0 | yes | - |
| Raw, 16 bits | 5120 x 2880 | 3.28 | 4492 | memcpy of the output | 1.40 | 2.34 | 5.0 | yes | - |
| Raw, 8 bits | 1920 x 1080 | 0.46 | 4549 | memcpy of the output | 0.21 | 2.13 | 5.0 | yes | - |
| Raw, 8 bits | 5120 x 2880 | 3.26 | 4523 | memcpy of the output | 1.55 | 2.11 | 5.0 | yes | - |
| CopyRect, scrolled by 37 rows | 1920 x 1080 | 0.15 | 13583 | memmove of the rows | 0.14 | 1.13 | 1.5 | yes | - |
| CopyRect, scrolled by 37 rows | 5120 x 2880 | 1.36 | 10834 | memmove of the rows | 1.26 | 1.08 | 1.5 | yes | - |
| Hextile, solid tiles | 1920 x 1080 | 0.24 | 8566 | memcpy of the output | 0.15 | 1.57 | 3.0 | yes | - |
| Hextile, solid tiles | 5120 x 2880 | 2.07 | 7122 | memcpy of the output | 1.41 | 1.47 | 3.0 | yes | - |
| Hextile, a desktop, mixed tiles | 1920 x 1080 | 0.69 | 3013 | memcpy of the output | 0.16 | 4.20 | 7.0 | yes | - |
| Hextile, a desktop, mixed tiles | 5120 x 2880 | 3.49 | 4224 | memcpy of the output | 1.39 | 2.51 | 7.0 | yes | - |
| ZRLE, 32 bits, raw tiles | 1920 x 1080 | 15.88 | 131 | inflate on the same stream and memcpy of the output | 11.41 | 1.39 | 2.0 | yes | 11.24 |
| ZRLE, 32 bits, raw tiles | 5120 x 2880 | 113.53 | 130 | inflate on the same stream and memcpy of the output | 81.50 | 1.39 | 2.0 | yes | 80.13 |
| ZRLE, 32 bits, solid tiles | 1920 x 1080 | 0.13 | 16163 | inflate on the same stream and memcpy of the output | 0.15 | 0.83 | 2.0 | yes | 0.00 |
| ZRLE, 32 bits, solid tiles | 5120 x 2880 | 1.86 | 7919 | inflate on the same stream and memcpy of the output | 1.40 | 1.33 | 2.0 | yes | 0.00 |
| ZRLE, 32 bits, packed palette tiles | 1920 x 1080 | 1.47 | 1414 | inflate on the same stream and memcpy of the output | 0.31 | 4.73 | 9.0 | yes | 0.15 |
| ZRLE, 32 bits, packed palette tiles | 5120 x 2880 | 10.37 | 1421 | inflate on the same stream and memcpy of the output | 2.23 | 4.65 | 9.0 | yes | 0.85 |
| ZRLE, 32 bits, plain run tiles | 1920 x 1080 | 1.67 | 1245 | inflate on the same stream and memcpy of the output | 0.37 | 4.48 | 9.0 | yes | 0.21 |
| ZRLE, 32 bits, plain run tiles | 5120 x 2880 | 6.83 | 2157 | inflate on the same stream and memcpy of the output | 2.20 | 3.11 | 9.0 | yes | 0.82 |
| ZRLE, 32 bits, palette run tiles | 1920 x 1080 | 1.60 | 1298 | inflate on the same stream and memcpy of the output | 0.34 | 4.68 | 9.0 | yes | 0.17 |
| ZRLE, 32 bits, palette run tiles | 5120 x 2880 | 6.17 | 2389 | inflate on the same stream and memcpy of the output | 1.99 | 3.10 | 9.0 | yes | 0.62 |
| ZRLE, 32 bits, a desktop, mixed tiles | 1920 x 1080 | 6.81 | 304 | inflate on the same stream and memcpy of the output | 3.61 | 1.89 | 2.0 | yes | 3.44 |
| ZRLE, 32 bits, a desktop, mixed tiles | 5120 x 2880 | 43.96 | 335 | inflate on the same stream and memcpy of the output | 23.94 | 1.84 | 2.0 | yes | 22.60 |
| ZRLE, 16 bits, raw tiles | 1920 x 1080 | 10.32 | 201 | inflate on the same stream and memcpy of the output | 8.10 | 1.27 | 2.0 | yes | 7.93 |
| ZRLE, 16 bits, raw tiles | 5120 x 2880 | 72.91 | 202 | inflate on the same stream and memcpy of the output | 56.89 | 1.28 | 2.0 | yes | 55.59 |
| ZRLE, 16 bits, solid tiles | 1920 x 1080 | 0.13 | 16205 | inflate on the same stream and memcpy of the output | 0.14 | 0.92 | 2.0 | yes | 0.00 |
| ZRLE, 16 bits, solid tiles | 5120 x 2880 | 1.85 | 7951 | inflate on the same stream and memcpy of the output | 1.40 | 1.32 | 2.0 | yes | 0.00 |
| ZRLE, 16 bits, packed palette tiles | 1920 x 1080 | 1.47 | 1406 | inflate on the same stream and memcpy of the output | 0.32 | 4.66 | 9.0 | yes | 0.16 |
| ZRLE, 16 bits, packed palette tiles | 5120 x 2880 | 10.35 | 1425 | inflate on the same stream and memcpy of the output | 2.23 | 4.64 | 9.0 | yes | 0.86 |
| ZRLE, 16 bits, plain run tiles | 1920 x 1080 | 1.72 | 1206 | inflate on the same stream and memcpy of the output | 0.36 | 4.78 | 9.0 | yes | 0.20 |
| ZRLE, 16 bits, plain run tiles | 5120 x 2880 | 6.86 | 2150 | inflate on the same stream and memcpy of the output | 2.11 | 3.25 | 9.0 | yes | 0.73 |
| ZRLE, 16 bits, palette run tiles | 1920 x 1080 | 1.57 | 1319 | inflate on the same stream and memcpy of the output | 0.34 | 4.65 | 9.0 | yes | 0.18 |
| ZRLE, 16 bits, palette run tiles | 5120 x 2880 | 6.22 | 2371 | inflate on the same stream and memcpy of the output | 2.06 | 3.02 | 9.0 | yes | 0.61 |
| ZRLE, 16 bits, a desktop, mixed tiles | 1920 x 1080 | 4.57 | 453 | inflate on the same stream and memcpy of the output | 2.41 | 1.90 | 2.0 | yes | 2.23 |
| ZRLE, 16 bits, a desktop, mixed tiles | 5120 x 2880 | 30.49 | 484 | inflate on the same stream and memcpy of the output | 16.36 | 1.86 | 2.0 | yes | 15.01 |

All 18 tests pass, as they did in a run just before. Between runs the ratio
of a small frame moves by up to about 1, and CopyRect at 1920 by 1080 was
between 1.12 and 1.45 in the runs of that day. It and ZRLE's mixed desktop
lie close to their limits, so a busy machine can move them across. A third
run, at a load average of 16, passed too, with the mixed desktop at 1.89 to
1.93.

## What the table says about ZRLE

Raw tiles cost 1.3 to 1.4 times the yardstick and the mixed desktop 1.8 to
1.9: there, inflating is most of the work, and the decoder adds little.
Solid tiles are filled about as fast as `memcpy` writes the same bytes.

**Packed palette, plain run and palette run tiles stay at 3.0 to 4.8.** They
are drawn at 1,200 to 2,400 megapixels a second, against 3,000 to 4,200 for
Hextile's mixed desktop. What is known about why, from reading
`Sources/PlusRFB/Decode/ZRLEDecoder.swift` and not from a profile: every tile
is measured and then drawn, so its bytes are walked twice; a packed tile
takes each pixel's index out of its byte with a shift and checks it against
the palette; each run is one call to the canvas, which checks it against the
tile, and the text of these pictures is made of short runs. None of this has
been changed or timed apart. A whole frame of such tiles takes 6 to 11 ms at
5120 by 2880, where a frame of raw tiles takes 73 to 114 ms.

## The account login's arithmetic

The account login of a Mac (`docs/protocol/rfb.md`, section 15) raises two
numbers to a power modulo the host's prime, and now and then a few more
(section 15.3, row 7). `Tests/PlusRFBTests/BigUIntTests.swift` times one
`BigUInt.modPow` with an exponent as long as the modulus, which is what a
login's private value is, at three sizes: 15 runs each, the median. The
limits are absolute and are held in an optimised build only: 10 and 40 ms
at 1,024 and 2,048 bits are the design's, 200 ms at 4,096 bits is ours. A
debug build prints the figures and holds none of them. An ordinary run
times one power at 2,048 bits, unoptimised in a debug build, prints it, and
fails above a second: the package cannot turn the optimiser on for this code
without an unsafe flag, so this is what a debug build of an app costs.

```sh
PLUSRFB_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter BigUIntTests
```

It prints one line beginning `login-row:` for each size. Measured on
2026-12-16, at the commit that added `BigUInt`, on an Apple M4 Mac mini with
macOS 27.2.1 and Swift 6.4.2, with another workflow building on the same
machine (load average 7 to 9):

| Modulus and exponent | Optimised | Not optimised | Limit, optimised |
|---|---|---|---|
| 1,024 bits | 0.33 ms | 6.5 ms | 10 ms |
| 2,048 bits | 2.3 ms | 50 ms | 40 ms |
| 4,096 bits | 18.9 ms | 385 ms | 200 ms |

So in an optimised build, as every TestFlight and App Store build is, a
login's arithmetic costs a few milliseconds at the key sizes these figures
cover; in a debug build about a tenth of a second at 2,048 bits and most of a
second at the largest key size the client accepts. The time of a whole login
is in the pull request that added it; neither figure is a phone's.

## What these figures are not

- Not a device's. An iPhone has other cores, other memory and another
  system; the first device figures are owed and are not here.
- Not the client's. They time one decoder on one thread, with no socket, no
  framer, no inbox and no sink. A whole update costs more.
- Not a comparison with any other client.
- Not steady: the Mac was shared, and figures below a millisecond move by a
  third between runs.
