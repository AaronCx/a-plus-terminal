#!/usr/bin/env python3
"""Compose an App Store screenshot card: headline, accent rule, subtitle, device shot.

The seven original 1.0.3 screenshots were made outside this repo and no
generator survived, so the geometry below was measured back off the live
assets (shot-01-hero-real.png) rather than guessed:

    canvas      1320x2868
    background  vertical gradient #1A2230 -> #0D1117
    headline    SF Pro Bold ~96px, white, centred, up to two lines
    accent rule 180x8, #2DD4BF, centred, y=343
    subtitle    SF Pro Regular ~38px, #9FB0C3, centred, baseline band y=400
    device      1024px wide, top y=600, rounded corners, hairline border

That is `--canvas iphone`, the default. It uses those constants as they are,
so its output is byte-for-byte what this script produced before `--canvas`
existed.

`--canvas duo-inner` (2007x2853) and `--canvas duo-outer` (1398x2034) are the
iPhone Duo screenshot sizes. Both displays are much squarer than an iPhone
(width:height 0.70 and 0.69 against 0.46), so one scale factor cannot place
both the header and a full-display shot: scaled by width alone, the shot runs
off the bottom of the card. The Duo cards therefore use two steps:

  - The header scales by s = canvas width / 1320: type sizes, ink tops,
    leading, accent rule, wrap margins, corner radius and border. The
    headline is the same share of the card's width as on the iPhone card.
  - The frame starts at 600*s and is at most 1024*s wide. It narrows, staying
    centred, until the whole shot fits above a bottom margin of 43*s. 43 px
    is what a full-display 1320x2868 shot leaves under the frame on the
    iPhone card.

Numbers for a full-display shot of each canvas's own display, in pixels:

    canvas     size       s       headline  frame top  frame      side  bottom
    iphone     1320x2868  1       96        600        1024x2225  148   43
    duo-inner  2007x2853  1.5205  146       912        1319x1875  344   66
    duo-outer  1398x2034  1.0591  102       635        930x1353   234   46

So a Duo card is the iPhone card's header over a narrower frame: about 66% of
the card's width, where the iPhone card's frame is 78%.

Usage:
    store-shot-card.py [--canvas iphone|duo-inner|duo-outer] \\
        OUT.png SHOT.png "Headline text" "Subtitle text"

Requires Pillow. Any source resolution works, and the output is RGB with no
alpha channel. The shot is never cropped or stretched. A shot too tall for
the card is an error instead: on `iphone` the frame stays 1024 px wide, so
that is a shot more than 2266 px high at that width; on the Duo canvases it
is a shot that would push the frame under half of 1024*s.

Colour: the card is saved with no colour profile, which viewers read as sRGB.
A shot with no embedded profile, or with an sRGB one, is pasted as it is. A
shot that embeds any other profile (Display P3, say) is converted to sRGB
first, on every canvas; that needs Pillow's LittleCMS support, which its
wheels include. The script used to paste such a shot's numbers unconverted,
which mutes its colours, so this is the one input for which `--canvas iphone`
no longer gives the bytes it gave before `--canvas` existed.
"""
import argparse
import io
from types import SimpleNamespace

from PIL import Image, ImageChops, ImageCms, ImageDraw, ImageFont

CANVAS = (1320, 2868)
CANVASES = {"iphone": CANVAS, "duo-inner": (2007, 2853), "duo-outer": (1398, 2034)}
BG_TOP = (26, 34, 48)
BG_BOTTOM = (13, 17, 23)
HEADLINE_RGB = (255, 255, 255)
ACCENT_RGB = (45, 212, 191)
SUBTITLE_RGB = (159, 176, 195)

HEADLINE_SIZE = 96
HEADLINE_INK_TOP = 141       # measured: ink (not ascender box) starts here
HEADLINE_LEADING = 97        # measured line-to-line advance
HEADLINE_MARGIN = 150        # wrap margin, each side
SUBTITLE_INK_TOP = 400       # measured
SUBTITLE_SIZE = 38
SUBTITLE_MARGIN = 130        # wrap margin, each side
ACCENT_Y = 343
ACCENT_W, ACCENT_H = 180, 8
FRAME_TOP = 600
FRAME_W = 1024
FRAME_RADIUS = 52
FRAME_BOTTOM_MARGIN = 43     # 2868 - (600 + 2225): under a full-display 1320x2868 shot
BORDER_W = 2
BORDER_RGB = (58, 74, 94)

SF = "/System/Library/Fonts/SFNS.ttf"


def layout(name):
    """Pixel geometry for one canvas.

    `iphone` gets the measured constants themselves, never a value that went
    through the scale factor. The Duo canvases get each constant times
    canvas width / 1320, rounded to a whole pixel.
    """
    width, height = CANVASES[name]
    if name == "iphone":
        def px(value):
            return value
    else:
        def px(value):
            return round(value * width / CANVAS[0])
    g = SimpleNamespace(
        name=name, width=width, height=height,
        headline_size=px(HEADLINE_SIZE), headline_ink_top=px(HEADLINE_INK_TOP),
        headline_leading=px(HEADLINE_LEADING), headline_margin=px(HEADLINE_MARGIN),
        subtitle_size=px(SUBTITLE_SIZE), subtitle_ink_top=px(SUBTITLE_INK_TOP),
        subtitle_margin=px(SUBTITLE_MARGIN),
        accent_y=px(ACCENT_Y), accent_w=px(ACCENT_W), accent_h=px(ACCENT_H),
        frame_top=px(FRAME_TOP), frame_w=px(FRAME_W), frame_radius=px(FRAME_RADIUS),
        border=px(BORDER_W),
    )
    if name == "iphone":
        # The measured frame, never resized. Only the border has to stay on the card.
        g.frame_min_w = g.frame_w
        g.frame_room = height - g.frame_top - g.border
    else:
        g.frame_w -= (width - g.frame_w) % 2     # equal left and right margins
        g.frame_min_w = g.frame_w / 2
        g.frame_room = height - g.frame_top - px(FRAME_BOTTOM_MARGIN)
    return g


def font(size, weight):
    try:
        f = ImageFont.truetype(SF, size)
        f.set_variation_by_name(weight)
    except Exception as exc:
        # Carrying on would draw the card at the font's default weight.
        raise SystemExit(f"cannot set SF Pro {weight!r} from {SF}: {exc!r}")
    return f


def wrap(draw, text, fnt, max_width):
    """Greedy wrap to at most two lines — the template has room for no more."""
    words, lines, current = text.split(), [], ""
    for w in words:
        trial = f"{current} {w}".strip()
        if draw.textlength(trial, font=fnt) <= max_width or not current:
            current = trial
        else:
            lines.append(current)
            current = w
    if current:
        lines.append(current)
    return lines


def centred_ink(draw, canvas_w, text, fnt, ink_top, fill):
    """Place text so its *ink* starts at `ink_top`.

    PIL positions from the ascender box, which sits well above the visible
    glyphs — the first pass drew the headline low enough to collide with the
    accent rule. Measuring the bbox and correcting is what makes the output
    line up with the seven originals.
    """
    box = draw.textbbox((0, 0), text, font=fnt)
    draw.text(((canvas_w - (box[2] - box[0])) / 2 - box[0], ink_top - box[1]),
              text, font=fnt, fill=fill)


def frame_width(shot_path, shot_size, g):
    """Widest frame, up to `g.frame_w`, that holds the whole shot on the card."""
    shot_w, shot_h = shot_size

    def framed_height(width):
        return round(shot_h * width / shot_w)    # as rounded_shot() rounds it

    width = g.frame_w
    while framed_height(width) > g.frame_room:
        width -= 2                               # keeps the margins equal
        if width < g.frame_min_w:
            raise SystemExit(
                f"{shot_path}: {shot_w}x{shot_h} is too tall for the {g.name} card: "
                f"a frame {g.frame_w} px wide would be {framed_height(g.frame_w)} px high, "
                f"only {g.frame_room} px fit below y={g.frame_top}, "
                f"and the frame may not go under {round(g.frame_min_w)} px wide")
    return width


def in_srgb(shot_path, shot):
    """The shot as RGB pixels in sRGB, which is what the untagged card is read as.

    A shot that embeds another colour profile holds numbers for that colour
    space, so it is converted. One with no embedded profile is taken to be
    sRGB already.

    sRGB to sRGB is not an exact no-op in the colour engine: it moves a
    channel by one level here and there. A conversion that moves nothing
    further than that is dropped and the shot's own pixels are kept, so a
    shot with an sRGB profile gives the same card as one with none.
    """
    rgb = shot.convert("RGB")
    profile = shot.info.get("icc_profile")
    if not profile:
        return rgb
    try:
        converted = ImageCms.profileToProfile(
            rgb, ImageCms.ImageCmsProfile(io.BytesIO(profile)), ImageCms.createProfile("sRGB"))
    except (ImageCms.PyCMSError, OSError) as exc:
        raise SystemExit(f"{shot_path}: cannot convert from its colour profile to sRGB: {exc}")
    moved = max(high for _low, high in ImageChops.difference(rgb, converted).getextrema())
    return converted if moved > 1 else rgb


def rounded_shot(shot, width, radius):
    """Scale the screenshot to `width` and round its corners."""
    height = round(shot.height * width / shot.width)
    shot = shot.convert("RGB").resize((width, height), Image.LANCZOS)
    mask = Image.new("L", (width, height), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, width - 1, height - 1], radius=radius, fill=255)
    out = Image.new("RGBA", (width, height))
    out.paste(shot, (0, 0))
    out.putalpha(mask)
    return out


def build(shot_path, headline, subtitle, canvas_name="iphone"):
    g = layout(canvas_name)
    canvas = Image.new("RGB", (g.width, g.height), BG_TOP)
    draw = ImageDraw.Draw(canvas)

    # Vertical gradient, one row at a time.
    for y in range(g.height):
        t = y / (g.height - 1)
        draw.line(
            [(0, y), (g.width, y)],
            fill=tuple(round(BG_TOP[i] + (BG_BOTTOM[i] - BG_TOP[i]) * t) for i in range(3)),
        )

    head_font = font(g.headline_size, "Bold")
    lines = wrap(draw, headline, head_font, g.width - 2 * g.headline_margin)
    if len(lines) > 2:
        raise SystemExit(f"headline wraps to {len(lines)} lines; shorten it: {headline!r}")
    for i, line in enumerate(lines):
        centred_ink(draw, g.width, line, head_font,
                    g.headline_ink_top + i * g.headline_leading, HEADLINE_RGB)

    # Accent rule sits at a fixed y in the original, under a two-line headline.
    accent_y = g.accent_y - (g.headline_leading if len(lines) == 1 else 0)
    x0 = (g.width - g.accent_w) / 2
    draw.rounded_rectangle(
        [x0, accent_y, x0 + g.accent_w, accent_y + g.accent_h],
        radius=g.accent_h / 2, fill=ACCENT_RGB,
    )

    sub_font = font(g.subtitle_size, "Regular")
    sub_lines = wrap(draw, subtitle, sub_font, g.width - 2 * g.subtitle_margin)
    if len(sub_lines) > 1:
        raise SystemExit(
            f"subtitle wraps to {len(sub_lines)} lines; the originals are all one line: {subtitle!r}")
    sub_top = g.subtitle_ink_top - (g.headline_leading if len(lines) == 1 else 0)
    centred_ink(draw, g.width, sub_lines[0], sub_font, sub_top, SUBTITLE_RGB)

    shot = Image.open(shot_path)
    width = frame_width(shot_path, shot.size, g)
    device = rounded_shot(in_srgb(shot_path, shot), width, g.frame_radius)
    x = (g.width - width) // 2
    # Hairline border, drawn under the shot so the corners stay clean.
    ImageDraw.Draw(canvas).rounded_rectangle(
        [x - g.border, g.frame_top - g.border,
         x + width + g.border - 1, g.frame_top + device.height + g.border - 1],
        radius=g.frame_radius + g.border, outline=BORDER_RGB, width=g.border,
    )
    canvas.paste(device, (x, g.frame_top), device)
    return canvas


if __name__ == "__main__":
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--canvas", choices=list(CANVASES), default="iphone",
                        help="card size: iphone 1320x2868 (default), "
                             "duo-inner 2007x2853, duo-outer 1398x2034")
    parser.add_argument("out", metavar="OUT.png")
    parser.add_argument("shot", metavar="SHOT.png")
    parser.add_argument("headline", metavar="HEADLINE")
    parser.add_argument("subtitle", metavar="SUBTITLE")
    args = parser.parse_args()
    build(args.shot, args.headline, args.subtitle, args.canvas).save(args.out)
    print(f"wrote {args.out}")
