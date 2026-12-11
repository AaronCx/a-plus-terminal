#!/usr/bin/env python3
"""Check App Store screenshots before upload: pixel size, no alpha, PNG or JPEG.

Usage:
    check-store-shots.py --canvas SLOT[,SLOT...] PATH [PATH...]

SLOT is the App Store Connect screenshot slot the files are meant for, with
every pixel size that slot takes, upright or on its side:

    iphone     1320x2868, 1290x2796 or 1260x2736
    duo-inner  2007x2853
    duo-outer  1398x2034

The sizes are the ones on Apple's "Screenshot specifications" page (App Store
Connect Help) on 2026-12-11; `iphone` is its "iPhone with Dynamic Island
(large display)" row.

Give --canvas more than once, or comma-separated, when the paths hold more
than one slot. Each PATH is a file or a folder. A folder is searched all the
way down, and every file in it and in its subfolders is checked. Only names
that start with a dot are skipped (.DS_Store and the like).

It prints one line per problem and exits 1 when:

  - a file is not a PNG or JPEG, or cannot be read;
  - a file is cut short or corrupt (what that covers is below);
  - a file's pixel size matches none of the given slots;
  - a PNG has an alpha channel (colour type 4 or 6) or a tRNS chunk;
  - a folder given as a PATH holds no images, or a subfolder cannot be
    searched;
  - one folder holds more than 10 images for one slot, whether the folder
    was given or its files were named one by one.

With nothing wrong it prints one OK line with the count and sizes.

How far "corrupt" goes. A PNG is read the way a decoder reads it, short of
drawing it: every chunk's length and checksum, a legal header, and pixel data
that inflates to exactly the rows the header calls for. A JPEG is only walked
marker by marker to its end-of-image marker, and must hold a frame header and
a scan; the scan's compressed data is not decoded, so a JPEG damaged inside
its scan still passes.

Standard library only: the files are parsed by hand, so this runs as
`python3 -I scripts/check-store-shots.py` with no virtualenv.
"""
import argparse
import os
import struct
import sys
import zlib

SLOTS = {
    "iphone": ((1320, 2868), (2868, 1320), (1290, 2796), (2796, 1290),
               (1260, 2736), (2736, 1260)),
    "duo-inner": ((2007, 2853), (2853, 2007)),
    "duo-outer": ((1398, 2034), (2034, 1398)),
}
MAX_PER_SLOT = 10

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
# PNG colour type: (the bit depths it allows, samples per pixel).
PNG_COLOUR_TYPES = {
    0: ((1, 2, 4, 8, 16), 1),    # greyscale
    2: ((8, 16), 3),             # RGB
    3: ((1, 2, 4, 8), 1),        # palette
    4: ((8, 16), 2),             # greyscale with alpha
    6: ((8, 16), 4),             # RGBA
}
PNG_ALPHA_TYPES = {4: "greyscale with alpha", 6: "RGBA"}
# The seven passes of an interlaced PNG: first column, first row, column step, row step.
PNG_ADAM7 = ((0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8), (2, 0, 4, 4),
             (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2))
JPEG_SIGNATURE = b"\xff\xd8\xff"
# Start-of-frame markers carry the pixel size. C4, C8 and CC are not frames.
JPEG_SOF = set(range(0xC0, 0xD0)) - {0xC4, 0xC8, 0xCC}
JPEG_SOS = 0xDA
# Markers with no length field: stuffed FF00, TEM, and the restart markers.
JPEG_BARE = {0x00, 0x01} | set(range(0xD0, 0xD8))


class BadImage(Exception):
    pass


def read_png(data):
    """Return ((width, height), alpha) for a PNG, walking every chunk to IEND.

    `alpha` is a description of the file's transparency, or None.
    """
    pos, header, alpha, palette, idat, idat_over = len(PNG_SIGNATURE), None, None, False, [], False
    while True:
        if pos + 8 > len(data):
            raise BadImage("truncated PNG: the file ends before its IEND chunk")
        length, kind = struct.unpack(">I4s", data[pos:pos + 8])
        name = kind.decode("latin-1")
        end = pos + 12 + length
        if end > len(data):
            raise BadImage(f"truncated PNG: the file ends inside its {name} chunk")
        if zlib.crc32(data[pos + 4:end - 4]) != struct.unpack(">I", data[end - 4:end])[0]:
            raise BadImage(f"corrupt PNG: bad checksum on the {name} chunk")
        if header is None:
            if kind != b"IHDR" or length != 13:
                raise BadImage("corrupt PNG: no IHDR header")
            header = struct.unpack(">IIBBBBB", data[pos + 8:end - 4])
        elif kind == b"IHDR":
            raise BadImage("corrupt PNG: a second IHDR header")
        elif kind == b"PLTE":
            palette = not idat           # it only counts ahead of the pixels
        elif kind == b"tRNS":
            alpha = "transparency (PNG tRNS chunk)"
        elif kind == b"IDAT":
            if idat_over:
                raise BadImage("corrupt PNG: image data split by another chunk")
            idat.append(data[pos + 8:end - 4])
        elif kind == b"IEND":
            break
        idat_over = bool(idat) and kind != b"IDAT"
        pos = end

    width, height, depth, colour, compression, filtering, interlace = header
    depths, samples = PNG_COLOUR_TYPES.get(colour, ((), 0))
    if depth not in depths:
        raise BadImage(f"corrupt PNG: colour type {colour} at bit depth {depth} is not a PNG format")
    if not width or not height or compression or filtering or interlace > 1:
        raise BadImage("corrupt PNG: bad IHDR header")
    if colour == 3 and not palette:
        raise BadImage("corrupt PNG: palette image with no palette")
    if colour in PNG_ALPHA_TYPES:
        alpha = f"alpha channel (PNG colour type {colour}, {PNG_ALPHA_TYPES[colour]})"
    if not idat:
        raise BadImage("corrupt PNG: no image data")
    check_png_pixels(b"".join(idat), width, height, depth * samples, interlace)
    return (width, height), alpha


def check_png_pixels(stream, width, height, bits_per_pixel, interlace):
    """Inflate a PNG's pixel data and check it is exactly the rows the header calls for."""
    if interlace:
        passes = [(len(range(x, width, dx)), len(range(y, height, dy)))
                  for x, y, dx, dy in PNG_ADAM7]
    else:
        passes = [(width, height)]
    # Each row is a filter-type byte, then its pixels packed into whole bytes.
    rows = [(down, 1 + (across * bits_per_pixel + 7) // 8)
            for across, down in passes if across and down]
    expected = sum(count * stride for count, stride in rows)
    inflater = zlib.decompressobj()
    try:
        # One byte past what is expected shows a stream that runs long. The
        # cap is for a header that claims a size no file could hold.
        pixels = inflater.decompress(stream, min(expected + 1, sys.maxsize))
    except zlib.error:
        raise BadImage("corrupt PNG: image data does not decompress")
    if len(pixels) > expected:
        raise BadImage(f"corrupt PNG: more image data than {width}x{height} needs")
    if len(pixels) < expected:
        raise BadImage(f"corrupt PNG: image data ends early ({len(pixels)} of {expected} bytes)")
    if not inflater.eof:
        raise BadImage("corrupt PNG: compressed image data is cut short")
    start = 0
    for count, stride in rows:
        if max(pixels[start:start + count * stride:stride]) > 4:
            raise BadImage("corrupt PNG: bad row filter in the image data")
        start += count * stride


def read_jpeg(data):
    """Return (width, height) from a JPEG's frame header, walking markers to EOI."""
    truncated = BadImage("truncated JPEG: the file ends before its end-of-image marker")
    pos, size, scan = 2, None, False
    while True:
        # Works in the headers and in scan data alike: stuffed bytes and
        # restart markers inside a scan are in JPEG_BARE.
        pos = data.find(b"\xff", pos)
        if pos < 0 or pos + 1 >= len(data):
            raise truncated
        marker = data[pos + 1]
        if marker == 0xFF:               # fill byte before a marker
            pos += 1
            continue
        pos += 2
        if marker in JPEG_BARE:
            continue
        if marker == 0xD9:               # end of image
            break
        if pos + 2 > len(data):
            raise truncated
        length = struct.unpack(">H", data[pos:pos + 2])[0]
        if length < 2 or pos + length > len(data):
            raise truncated
        if marker in JPEG_SOF and size is None:
            if length < 8:
                raise BadImage("corrupt JPEG: frame header too short")
            height, width = struct.unpack(">HH", data[pos + 3:pos + 7])
            size = (width, height)
        elif marker == JPEG_SOS and size is not None:
            scan = True
        pos += length
    if size is None:
        raise BadImage("corrupt JPEG: no frame header")
    if not scan:
        raise BadImage("corrupt JPEG: no image data")
    return size


def inspect(path):
    """Return ((width, height), alpha) for a PNG or JPEG file, or raise BadImage."""
    try:
        with open(path, "rb") as handle:
            data = handle.read()
    except OSError as exc:
        raise BadImage(f"cannot read: {exc.strerror or exc}")
    if data.startswith(PNG_SIGNATURE):
        return read_png(data)
    if data.startswith(JPEG_SIGNATURE):
        return read_jpeg(data), None     # JPEG has no alpha
    raise BadImage("not a PNG or JPEG" + ("" if data else " (empty file)"))


def describe(slots):
    return "; ".join(
        f"{slot} " + " or ".join(f"{w}x{h}" for w, h in SLOTS[slot]) for slot in slots)


def check_file(path, slots, problems, checked):
    """Check one file, once however many times it is named; True if it is an image.

    `checked` maps each file's real path to (path, slot, size), with slot None
    when the size fits none of `slots`, or to None when it is not a readable
    image.
    """
    real = os.path.realpath(path)
    if real not in checked:
        try:
            size, alpha = inspect(path)
        except BadImage as exc:
            problems.append(f"{path}: {exc}")
            checked[real] = None
            return False
        if alpha:
            problems.append(f"{path}: has {alpha}; App Store screenshots must have none")
        slot = next((s for s in slots if size in SLOTS[s]), None)
        if slot is None:
            problems.append(
                f"{path}: {size[0]}x{size[1]} is the wrong size (expected {describe(slots)})")
        checked[real] = (path, slot, size)
    return checked[real] is not None


def files_under(folder, problems):
    """Every file in `folder` and its subfolders, in name order.

    Names that start with a dot are skipped. Nothing else is skipped quietly:
    a subfolder that cannot be listed, or that is a link (links to folders are
    not followed), is a problem.
    """
    def unreadable(exc):
        problems.append(f"{exc.filename}: cannot read: {exc.strerror or exc}")

    found = []
    for parent, folders, names in os.walk(folder, onerror=unreadable):
        folders[:] = sorted(name for name in folders if not name.startswith("."))
        for name in folders:
            if os.path.islink(os.path.join(parent, name)):
                problems.append(f"{os.path.join(parent, name)}: a link to a folder, which is "
                                "not searched; give the folder itself as a PATH")
        found += [os.path.join(parent, name) for name in sorted(names) if not name.startswith(".")]
    return found


def main():
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--canvas", action="append", required=True, metavar="SLOT",
                        help="expected slot: " + ", ".join(SLOTS)
                             + "; repeat or comma-separate to allow several")
    parser.add_argument("paths", nargs="+", metavar="PATH", help="image file or folder")
    args = parser.parse_args()

    slots = []
    for name in ",".join(args.canvas).split(","):
        name = name.strip()
        if name not in SLOTS:
            parser.error(f"unknown --canvas {name!r} (choose from {', '.join(SLOTS)})")
        if name not in slots:
            slots.append(name)

    problems, checked = [], {}
    for path in args.paths:
        if os.path.isdir(path):
            held = [check_file(file, slots, problems, checked)
                    for file in files_under(path, problems)]
            if True not in held:
                problems.append(f"{path}: no images in this folder")
        elif os.path.exists(path):
            check_file(path, slots, problems, checked)
        else:
            problems.append(f"{path}: no such file or folder")
    images = [image for image in checked.values() if image]

    # At most 10 per slot, counted by the folder a file is in, however the
    # file was reached.
    folders = {}
    for real, image in checked.items():
        if image:
            folders.setdefault(os.path.dirname(real), []).append(image)
    for held in folders.values():
        for slot in slots:
            count = sum(1 for _, found, _ in held if found == slot)
            if count > MAX_PER_SLOT:
                problems.append(f"{os.path.dirname(held[0][0]) or '.'}: {count} {slot} images; "
                                f"a slot takes at most {MAX_PER_SLOT}")

    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    tally = {}
    for _, slot, size in images:
        tally[slot, size] = tally.get((slot, size), 0) + 1
    sizes = ", ".join(
        f"{count} x {slot} {w}x{h}" for (slot, (w, h)), count in sorted(tally.items()))
    print(f"OK: {len(images)} screenshot(s), PNG or JPEG, no alpha: {sizes}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
