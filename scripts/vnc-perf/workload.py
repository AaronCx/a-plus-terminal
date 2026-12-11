#!/usr/bin/env python3
"""Deterministic screen workload for the VNC performance test server.

Runs inside the container as the ONLY X client of Xtigervnc (no window
manager) and loops two phases that stand in for the PR A scenario:

  scroll  a browser-like window whose long page (dense text, inline
          photographs, a code block) scrolls at a fixed number of pixels per
          frame under a static toolbar;
  drag    a window (title bar + photograph, a third of the screen) moving on
          a circle over a static desktop with a photographic wallpaper.

Each phase is PHASE_FRAMES frames: 10 s at the 60 Hz target. The picture is
a function of the frame index only, never of the wall clock: when the X
server cannot keep up, the animation slows down instead of skipping, and the
achieved rate is logged once per phase.

Frame marker, top-left corner (sizes are multiplied by the scale factor,
screen height // 1080 and at least 1, so 1920x1080 uses 1 and 5120x2880
uses 2):

  x 0..7, full height    stripe; colour = lowest octal digit of the index
  x 8..387, y 0..35      block: four 24 px cells at x 14, 44, 74 and 104
                         (y 6..29) = the four octal digits of the index, most
                         significant first, then the index in decimal, the
                         phase name and the loop count

A digit d is drawn as the colour whose red, green and blue channels are 255
where bits 4, 2 and 1 of d are set and 0 otherwise (0 black, 1 blue, 2 green,
3 cyan, 4 red, 5 magenta, 6 yellow, 7 white), so it survives lossy captures:
threshold each channel at 128. The index runs 0..1199 (0..599 scroll,
600..1199 drag).

What the marker proves. Both scenes and the marker are items of ONE canvas,
and Tk puts a redrawn canvas on the screen with a single X request, which the
VNC server cannot sample half-way. So on the server every frame is whole: the
stripe is one colour from top to bottom, and stripe, block and picture carry
the same index. A capture in which the stripe has two colours along its
height, or in which stripe, block and picture disagree, is a tear made by the
client. A frame index that never appears in a capture is a skipped frame, but
see README.md: the server itself merges a few frames before any client does.

Everything is generated here from SEED: no downloads, no assets.
"""

import math
import random
import sys
import time
import tkinter as tk

FPS = 60                    # target frame rate
PHASE_FRAMES = 10 * FPS     # frames per phase: 10 s at the target rate
LOOP_FRAMES = 2 * PHASE_FRAMES
SCROLL_STEP = 12            # page pixels per frame (x scale): 720 px/s
DRAG_REV_FRAMES = 150       # frames per revolution of the dragged window
SEED = 105                  # every random choice derives from this

# Marker geometry in unscaled pixels.
STRIPE_W = 8
CELL = 24
PAD = 6
MARK_W = 380
MARK_H = CELL + 2 * PAD

WORDS = (
    "lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod "
    "tempor incididunt ut labore et dolore magna aliqua enim ad minim veniam "
    "quis nostrud exercitation ullamco laboris nisi aliquip ex ea commodo "
    "consequat duis aute irure in reprehenderit voluptate velit esse cillum "
    "fugiat nulla pariatur excepteur sint occaecat cupidatat non proident "
    "sunt culpa qui officia deserunt mollit anim id est laborum"
).split()


def log(message):
    print("workload: " + message, file=sys.stderr, flush=True)


def digit_colour(digit):
    return "#%02x%02x%02x" % (
        255 if digit & 4 else 0,
        255 if digit & 2 else 0,
        255 if digit & 1 else 0,
    )


# --- procedural imagery ----------------------------------------------------


def make_photo(width, height, seed):
    """A procedural "photograph" as a binary PPM.

    A vertical sky gradient, three layers of curved colour waves, two shaded
    ridge silhouettes and film grain: soft gradients, hard edges and tens of
    thousands of distinct colours, which is what makes a Tight server pick
    JPEG. Built from whole-row and whole-plane byte operations (translate
    tables, big-integer adds that never carry because the per-layer maxima
    sum to 255) so that even a 5120x2880 wallpaper takes about a second
    without numpy.
    """
    rng = random.Random(seed)
    count = width * height
    acc = [0, 0, 0]

    # Sky gradient: 30..100 per channel.
    for channel in range(3):
        top, bottom = rng.randrange(30, 101), rng.randrange(30, 101)
        column = bytes(
            top + (bottom - top) * y // max(1, height - 1) for y in range(height)
        )
        plane = b"".join([column[y:y + 1] * width for y in range(height)])
        acc[channel] += int.from_bytes(plane, "little")

    # Wave layers: value = table[(u(x) + v(y)) mod 256], at most 45 each.
    for _ in range(3):
        fx = rng.uniform(0.7, 2.5) * 256.0 / width
        fy = rng.uniform(0.7, 2.5) * 256.0 / height
        wx, wy = rng.uniform(20, 70), rng.uniform(20, 70)
        kx = rng.uniform(1.5, 5.0) * 2 * math.pi / width
        ky = rng.uniform(1.5, 5.0) * 2 * math.pi / height
        px, py = rng.uniform(0, 2 * math.pi), rng.uniform(0, 2 * math.pi)
        u = bytes(
            int(fx * x + wx * math.sin(kx * x + px)) & 255 for x in range(width)
        )
        v = [int(fy * y + wy * math.sin(ky * y + py)) & 255 for y in range(height)]
        for channel in range(3):
            amplitude = rng.randrange(25, 46)
            phase = rng.uniform(0, 2 * math.pi)
            table = bytes(
                int(amplitude * (0.5 + 0.5 * math.sin(2 * math.pi * i / 256 + phase)))
                for i in range(256)
            ) * 2
            shifted = [table[s:s + 256] for s in range(256)]
            plane = b"".join([u.translate(shifted[s]) for s in v])
            acc[channel] += int.from_bytes(plane, "little")

    planes = [bytearray(value.to_bytes(count, "little")) for value in acc]
    del acc

    # Ridges: per column, everything below the crest is replaced by a
    # vertical gradient lit by the slope. At most 235.
    for depth in (0, 1):
        base = height * (0.50 + 0.22 * depth)
        a1, a2 = height * 0.13, height * 0.035
        k1 = rng.uniform(1.0, 2.5) * 2 * math.pi / width
        k2 = rng.uniform(6.0, 14.0) * 2 * math.pi / width
        p1, p2 = rng.uniform(0, 2 * math.pi), rng.uniform(0, 2 * math.pi)
        crest = []
        light = []
        for x in range(width):
            crest.append(
                min(height, max(0, int(
                    base + a1 * math.sin(k1 * x + p1) + a2 * math.sin(k2 * x + p2)
                )))
            )
            slope = (
                a1 * k1 * math.cos(k1 * x + p1) + a2 * k2 * math.cos(k2 * x + p2)
            ) * width / height
            light.append(min(15, max(0, int(8 + 3.0 * slope))))
        for channel in range(3):
            near, far = rng.randrange(60, 150), rng.randrange(30, 90)
            if depth:
                near, far = near * 2 // 3, far * 2 // 3
            column = bytes(
                near + (far - near) * y // max(1, height - 1) for y in range(height)
            )
            shades = [
                bytes(min(235, value * (9 + s) // 16) for value in range(256))
                for s in range(16)
            ]
            plane = planes[channel]
            for x in range(width):
                top = crest[x]
                if top < height:
                    plane[top * width + x::width] = column[top:].translate(
                        shades[light[x]]
                    )

    # Film grain, 0..8, the same on every channel.
    grain_table = bytes(i * 9 // 256 for i in range(256))
    grain = int.from_bytes(rng.randbytes(count).translate(grain_table), "little")
    rgb = bytearray(3 * count)
    for channel in range(3):
        rgb[channel::3] = (
            int.from_bytes(planes[channel], "little") + grain
        ).to_bytes(count, "little")
    return b"P6\n%d %d\n255\n" % (width, height) + bytes(rgb)


def photo(width, height, seed, keep):
    image = tk.PhotoImage(data=make_photo(width, height, seed), format="ppm")
    keep.append(image)  # Tk drops an image nobody references
    return image


# --- text ------------------------------------------------------------------


def sentence(rng, low=7, high=17):
    words = [rng.choice(WORDS) for _ in range(rng.randrange(low, high))]
    return " ".join(words).capitalize() + "."


def paragraph(rng, sentences):
    return " ".join(sentence(rng) for _ in range(sentences))


def code_lines(rng, count):
    lines = []
    for number in range(1, count + 1):
        a, b, c = (rng.choice(WORDS) for _ in range(3))
        lines.append(
            "%02d    let %s_%s = %s(%d, 0x%04x)    // %s"
            % (number, a, b, c, rng.randrange(10, 9999), rng.randrange(65536),
               sentence(rng, 4, 9))
        )
    return "\n".join(lines)


# --- scene 1: browser with a long page -------------------------------------


def build_scroll_scene(cv, width, height, scale, rng, keep):
    """The article (tags "scroll" and "page"), then the static toolbar above
    it (tag "scroll"). Returns the page height in pixels."""
    bar_h = 64 * scale
    left = int(width * 0.11)
    column = width - 2 * left
    gap = 18 * scale
    f_head = ("DejaVu Sans", -30 * scale, "bold")
    f_body = ("DejaVu Sans", -15 * scale)
    f_small = ("DejaVu Sans", -12 * scale)
    f_mono = ("DejaVu Sans Mono", -13 * scale)
    tags = ("scroll", "page")

    wide = [
        photo(column, int(column * 0.36), SEED + 10 + k, keep) for k in range(3)
    ]
    half_w = int(column * 0.46)
    half = [
        photo(half_w, int(half_w * 0.62), SEED + 20 + k, keep) for k in range(2)
    ]

    def put(x, y, text, font, fill, wrap):
        item = cv.create_text(x, y, text=text, font=font, fill=fill, width=wrap,
                              anchor="nw", tags=tags)
        return cv.bbox(item)[3]

    # Long enough that the last frame of the phase still shows a full screen.
    bottom_needed = (PHASE_FRAMES - 1) * SCROLL_STEP * scale + height
    y = bar_h + 24 * scale
    section = 0
    while y < bottom_needed:
        y = put(left, y, sentence(rng, 5, 9), f_head, "#111114", column)
        y = put(left, y + 4 * scale,
                "Section %d  -  %s" % (section + 1, sentence(rng, 4, 8)),
                f_small, "#6b7280", column) + gap
        for _ in range(3):
            y = put(left, y, paragraph(rng, 12), f_body, "#1b1b1f", column) + gap

        image = wide[section % len(wide)]
        cv.create_image(left, y, image=image, anchor="nw", tags=tags)
        y += image.height() + 6 * scale
        y = put(left, y, "Figure %d. %s" % (2 * section + 1, sentence(rng, 6, 12)),
                f_small, "#6b7280", column) + gap

        for _ in range(2):
            y = put(left, y, paragraph(rng, 12), f_body, "#1b1b1f", column) + gap

        image = half[section % len(half)]
        cv.create_image(left, y, image=image, anchor="nw", tags=tags)
        text_x = left + half_w + 24 * scale
        bottom = put(text_x, y, paragraph(rng, 22), f_body, "#1b1b1f",
                     left + column - text_x)
        y = max(y + image.height(), bottom) + gap

        lines = code_lines(rng, 10)
        block_top = y
        y = put(left + 12 * scale, y + 10 * scale, lines, f_mono, "#24292f", 0)
        y += 10 * scale
        cv.tag_lower(
            cv.create_rectangle(left, block_top, left + column, y,
                                fill="#f1f2f4", outline="#d9dadd", tags=tags)
        )
        y += gap

        y = put(left, y, paragraph(rng, 14), f_body, "#1b1b1f", column) + gap
        cv.create_line(left, y, left + column, y, fill="#d9dadd", tags=tags)
        y += 2 * gap
        section += 1
    page_h = y - bar_h

    # Toolbar: created after the page, so it is drawn over what scrolls under
    # it. Its contents sit to the right of the frame marker.
    cv.create_rectangle(0, 0, width, bar_h, fill="#e6e6ea", outline="",
                        tags="scroll")
    x = (STRIPE_W + MARK_W + 24) * scale
    for k, colour in enumerate(("#ff5f57", "#febc2e", "#28c840")):
        cx, cy, r = x + 20 * scale * k, 18 * scale, 6 * scale
        cv.create_oval(cx - r, cy - r, cx + r, cy + r, fill=colour, outline="",
                       tags="scroll")
    cv.create_rectangle(x + 80 * scale, 4 * scale, x + 360 * scale, 32 * scale,
                        fill="#f6f6f8", outline="#c9c9ce", tags="scroll")
    cv.create_text(x + 94 * scale, 18 * scale, anchor="w", fill="#2a2a2e",
                   font=("DejaVu Sans", -13 * scale), tags="scroll",
                   text="Long read  -  frame marker test")
    cv.create_rectangle(x, 36 * scale, width - 24 * scale, 58 * scale,
                        fill="#ffffff", outline="#c9c9ce", tags="scroll")
    cv.create_text(x + 12 * scale, 47 * scale, anchor="w", fill="#3a3a3e",
                   font=("DejaVu Sans", -13 * scale), tags="scroll",
                   text="https://example.com/articles/long-read")
    cv.create_line(0, bar_h - 1, width, bar_h - 1, fill="#c9c9ce", tags="scroll")
    return page_h


# --- scene 2: desktop with a dragged window --------------------------------


def build_drag_scene(cv, width, height, scale, rng, keep):
    """The static desktop (tag "drag"), then the window (tags "drag" and
    "win") at the origin. Returns the centre and radius of its circle."""
    cv.create_image(0, 0, anchor="nw", tags="drag",
                    image=photo(width, height, SEED + 30, keep))

    bar_h = 26 * scale
    cv.create_rectangle(0, 0, width, bar_h, fill="#ececf0", outline="",
                        tags="drag")
    cv.create_text((STRIPE_W + MARK_W + 24) * scale, bar_h // 2, anchor="w",
                   fill="#1d1d1f", font=("DejaVu Sans", -13 * scale, "bold"),
                   tags="drag",
                   text="Desktop      File      Edit      View      Window      Help")

    tile, space, tiles = 52 * scale, 10 * scale, 9
    dock_w = tiles * tile + (tiles + 1) * space
    dock_x, dock_y = (width - dock_w) // 2, height - tile - 3 * space
    cv.create_rectangle(dock_x, dock_y, dock_x + dock_w,
                        dock_y + tile + 2 * space,
                        fill="#d8dae0", outline="#a9acb5", tags="drag")
    for k in range(tiles):
        x = dock_x + space + k * (tile + space)
        cv.create_rectangle(x, dock_y + space, x + tile, dock_y + space + tile,
                            fill="#%06x" % rng.randrange(0x202020, 0xE0E0E0),
                            outline="", tags="drag")
    for k in range(4):
        x, y = width - 110 * scale, (70 + 110 * k) * scale
        cv.create_rectangle(x, y, x + 64 * scale, y + 64 * scale,
                            fill="#%06x" % rng.randrange(0x202020, 0xE0E0E0),
                            outline="#f4f4f6", tags="drag")
        cv.create_text(x + 32 * scale, y + 76 * scale, fill="#ffffff",
                       font=("DejaVu Sans", -12 * scale, "bold"), tags="drag",
                       text=rng.choice(WORDS).capitalize())

    tags = ("drag", "win")
    win_w, win_h, title_h = int(width * 0.66), int(height * 0.5), 30 * scale
    cv.create_rectangle(0, 0, win_w - 1, win_h - 1, fill="#f4f4f6",
                        outline="#3c3c41", tags=tags)
    cv.create_rectangle(0, 0, win_w - 1, title_h, fill="#dcdce1",
                        outline="#3c3c41", tags=tags)
    for k, colour in enumerate(("#ff5f57", "#febc2e", "#28c840")):
        cx, cy, r = (18 + 20 * k) * scale, title_h // 2, 6 * scale
        cv.create_oval(cx - r, cy - r, cx + r, cy + r, fill=colour,
                       outline="", tags=tags)
    cv.create_text(win_w // 2, title_h // 2, fill="#2a2a2e", tags=tags,
                   font=("DejaVu Sans", -13 * scale, "bold"),
                   text="Photograph  -  dragged on a circle")
    cv.create_image(1, title_h + 1, anchor="nw", tags=tags,
                    image=photo(win_w - 2, win_h - title_h - 2, SEED + 31, keep))

    slack_x = (width - win_w) / 2
    slack_y = (height - bar_h - win_h) / 2
    radius = min(slack_x, slack_y) - 4 * scale
    return (slack_x, bar_h + slack_y), radius


# --- frame marker ----------------------------------------------------------


def build_marker(cv, height, scale):
    """Stripe, block, cells and texts, above everything else. Returns the
    item ids step() recolours."""
    stripe = cv.create_rectangle(0, 0, STRIPE_W * scale, height,
                                 fill=digit_colour(0), outline="")
    x0 = STRIPE_W * scale
    cv.create_rectangle(x0, 0, x0 + MARK_W * scale, MARK_H * scale,
                        fill="#303030", outline="")
    cells = []
    for k in range(4):
        x = x0 + (PAD + k * (CELL + PAD)) * scale
        cells.append(cv.create_rectangle(
            x, PAD * scale, x + CELL * scale, (PAD + CELL) * scale,
            fill=digit_colour(0), outline=""))
    text_x = x0 + (PAD + 4 * (CELL + PAD) + 4) * scale
    number = cv.create_text(text_x, MARK_H * scale // 2, anchor="w",
                            fill="#ffffff", text="0000",
                            font=("DejaVu Sans Mono", -24 * scale, "bold"))
    caption = cv.create_text(text_x + 70 * scale, MARK_H * scale // 2,
                             anchor="w", fill="#d0d0d0", text="",
                             font=("DejaVu Sans", -13 * scale))
    return stripe, cells, number, caption


# --- main loop -------------------------------------------------------------


def main():
    root = tk.Tk()
    width, height = root.winfo_screenwidth(), root.winfo_screenheight()
    scale = max(1, height // 1080)
    root.geometry("%dx%d+0+0" % (width, height))
    root.configure(bg="#000000", cursor="left_ptr")

    started = time.monotonic()
    rng = random.Random(SEED)
    keep = []

    # ONE canvas holds both scenes and the marker. Tk redraws a canvas into
    # an off-screen pixmap and puts it on the screen with a single XCopyArea,
    # and an X request is atomic for the VNC server, so every frame, phase
    # changes included, appears on the server in one piece: scene, stripe and
    # block always carry the same index.
    cv = tk.Canvas(root, width=width, height=height, bg="#ffffff",
                   highlightthickness=0, borderwidth=0)
    cv.place(x=0, y=0)
    page_h = build_scroll_scene(cv, width, height, scale, rng, keep)
    centre, radius = build_drag_scene(cv, width, height, scale, rng, keep)
    stripe, cells, number, caption = build_marker(cv, height, scale)
    cv.itemconfigure("drag", state="hidden")

    scrolled = [0]
    window_at = [0, 0]

    def step(n):
        index = n % LOOP_FRAMES
        if index < PHASE_FRAMES:
            if index == 0:
                cv.itemconfigure("drag", state="hidden")
                cv.itemconfigure("scroll", state="normal")
            target = index * SCROLL_STEP * scale
            cv.move("page", 0, scrolled[0] - target)
            scrolled[0] = target
        else:
            if index == PHASE_FRAMES:
                cv.itemconfigure("scroll", state="hidden")
                cv.itemconfigure("drag", state="normal")
            angle = 2 * math.pi * (index - PHASE_FRAMES) / DRAG_REV_FRAMES
            x = round(centre[0] + radius * math.cos(angle))
            y = round(centre[1] + radius * math.sin(angle))
            cv.move("win", x - window_at[0], y - window_at[1])
            window_at[0], window_at[1] = x, y
        cv.itemconfigure(stripe, fill=digit_colour(index & 7))
        for k, cell in enumerate(cells):
            cv.itemconfigure(cell, fill=digit_colour((index >> (9 - 3 * k)) & 7))
        cv.itemconfigure(number, text="%04d" % index)
        cv.itemconfigure(caption, text="%s   loop %d" % (
            "scroll" if index < PHASE_FRAMES else "drag", n // LOOP_FRAMES + 1))

    state = {"n": 0, "deadline": 0.0, "phase_start": 0.0, "last": 0.0,
             "worst": 0.0}

    def tick():
        slack = state["deadline"] - time.monotonic()
        if slack > 0:
            time.sleep(slack)
        n = state["n"]
        step(n)
        root.update_idletasks()
        # A round trip: returns once the X server has drawn the frame, so the
        # workload cannot queue frames faster than the server renders them.
        root.winfo_pointerx()
        now = time.monotonic()
        state["worst"] = max(state["worst"], now - state["last"])
        state["last"] = now
        n += 1
        state["n"] = n
        if n % PHASE_FRAMES == 0:
            elapsed = now - state["phase_start"]
            log("loop %d %s: %d frames in %.2f s = %.1f fps, longest frame %.1f ms"
                % ((n - 1) // LOOP_FRAMES + 1,
                   "scroll" if (n - 1) % LOOP_FRAMES < PHASE_FRAMES else "drag",
                   PHASE_FRAMES, elapsed, PHASE_FRAMES / elapsed,
                   state["worst"] * 1000))
            state["phase_start"] = now
            state["worst"] = 0.0
        # Fixed cadence, no catch-up: a frame that overran starts a new
        # schedule instead of being made up for with a burst.
        deadline = state["deadline"] + 1.0 / FPS
        if deadline < now:
            deadline = now
        state["deadline"] = deadline
        root.after(max(0, int((deadline - now) * 1000) - 1), tick)

    step(0)
    root.update()
    log("running: %dx%d scale %d, page %d px, %d px/frame, circle radius %d px, "
        "%d images, set up in %.1f s"
        % (width, height, scale, page_h, SCROLL_STEP * scale, radius, len(keep),
           time.monotonic() - started))
    state["deadline"] = state["phase_start"] = state["last"] = time.monotonic()
    root.after(0, tick)
    root.mainloop()


if __name__ == "__main__":
    main()
