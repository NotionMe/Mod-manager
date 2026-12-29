"""Turns a recording into a film: compose.py <name> <shots> <out.webp>.

Puts the recorded window on the banner's backdrop and adds the camera, the mouse pointer and the click ripples.
"""

import json
import math
import shutil
import subprocess
import sys
from multiprocessing import Pool
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

NAME, SHOTS, OUT = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
LOG = json.loads((SHOTS / f"{NAME}.json").read_text())
FRAMES = SHOTS / f"{NAME}_frames"

FPS = 20  # as in film.dart
WINDOW = (1400, 900)
RECORDED = (2800, 1800)
WIDTH, HEIGHT = 1200, 798
AT_REST = 0.905 * WIDTH / WINDOW[0]  # the window's scale when the camera shows all of it

# Lower leaves blocky smudges behind where something faded out.
QUALITY = 82
FADE = 8  # frames in which the end becomes the start


def backdrop():
    y, x = np.mgrid[0:HEIGHT, 0:WIDTH].astype(np.float32)
    image = np.ones((HEIGHT, WIDTH, 3), np.float32) * np.array([13, 14, 16], np.float32)
    glows = [(0.82, 0.15, 0.75, (169, 139, 255), 0.42), (0.08, 0.95, 0.6, (107, 69, 217), 0.38)]
    for cx, cy, radius, colour, strength in glows:
        distance = np.hypot((x - cx * WIDTH) / (radius * WIDTH), (y - cy * HEIGHT) / (radius * WIDTH * 0.8))
        glow = (np.clip(1 - distance, 0, 1) ** 1.6 * strength)[..., None]
        image = image * (1 - glow) + np.array(colour, np.float32) * glow
    step = 15.6
    dots = np.clip(2 - np.hypot(x % step - step / 2, y % step - step / 2), 0, 1)[..., None] * 0.1
    image = image * (1 - dots) + 255 * dots
    image += np.random.default_rng(1).normal(0, 0.6, image.shape)  # against banding
    return Image.fromarray(np.clip(image, 0, 255).astype(np.uint8)).convert("RGBA")


def rounded(size, radius):
    mask = Image.new("L", (size[0] * 2, size[1] * 2), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size[0] * 2 - 1, size[1] * 2 - 1), radius * 2, fill=255)
    return mask.resize(size, Image.LANCZOS)


def pointer(scale):
    """The mouse pointer, and how far its tip is from the picture's corner."""
    big = scale * 8
    outline = [(0, 0), (0, 17.2), (3.9, 13.6), (6.6, 19.8), (9.5, 18.5), (6.9, 12.5), (12.2, 12.2)]
    points = [((x + 3) * big, (y + 3) * big) for x, y in outline]
    size = (int(20 * big), int(28 * big))
    shadow = Image.new("RGBA", size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).polygon([(x + big, y + 1.8 * big) for x, y in points], fill=(0, 0, 0, 150))
    image = shadow.filter(ImageFilter.GaussianBlur(1.6 * big))
    draw = ImageDraw.Draw(image)
    draw.line(points + points[:2], fill=(12, 12, 16, 255), width=int(2.4 * big), joint="curve")
    draw.polygon(points, fill=(255, 255, 255, 255))
    return image.resize((size[0] // 8, size[1] // 8), Image.LANCZOS), 3 * scale


def cameras():
    """Where the camera is in each frame: x, y and zoom. It follows its target on a critically damped spring."""
    stiffness, steps = 8, 10

    def target(frame):
        camera = frame["camera"]
        return np.array([camera["x"], camera["y"], math.log(camera["zoom"])], float)

    at, speed, path = target(LOG[0]), np.zeros(3), []
    for frame in LOG:
        to = target(frame)
        for _ in range(steps):
            speed += (stiffness**2 * (to - at) - 2 * stiffness * speed) / FPS / steps
            at = at + speed / FPS / steps
        # Stand still once it is there: a camera that creeps makes every frame new, and the file twice as big.
        if abs(to - at)[:2].max() < 0.35 and abs(to[2] - at[2]) < 0.0006:
            at, speed = to, np.zeros(3)
        path.append((at[0], at[1], math.exp(at[2])))
    return path


BACKDROP = backdrop()
WINDOW_MASK = rounded(RECORDED, 24)
WINDOW_EDGE = Image.new("RGBA", RECORDED, (0, 0, 0, 0))
ImageDraw.Draw(WINDOW_EDGE).rounded_rectangle(
    (1, 1, RECORDED[0] - 2, RECORDED[1] - 2), 24, outline=(255, 255, 255, 42), width=3
)
CAMERAS = cameras()
CLICKS = [i for i, frame in enumerate(LOG) if frame["down"] and not LOG[i - 1]["down"]]


def clamp(centre, view, full, margin):
    """Keeps the camera from showing more backdrop beside the window than it does at rest."""
    low, high = view / 2 - margin, full - view / 2 + margin
    return (low + high) / 2 if low > high else min(max(centre, low), high)


def draw_shadow(image, box):
    small = 8
    shadow = Image.new("L", (WIDTH // small, HEIGHT // small), 0)
    ImageDraw.Draw(shadow).rounded_rectangle([side / small for side in box], 1.2, fill=170)
    shadow = shadow.filter(ImageFilter.GaussianBlur(26 / small)).resize((WIDTH, HEIGHT), Image.BICUBIC)
    image.paste((0, 0, 0, 255), (0, 0), shadow)


def draw_window(image, recorded, left, top, scale):
    window = Image.frombytes("RGBA", RECORDED, recorded)
    window.alpha_composite(WINDOW_EDGE)
    window.putalpha(WINDOW_MASK)
    # Empty room around it, so that its edges move smoothly.
    room = 40
    padded = Image.new("RGBA", (RECORDED[0] + 2 * room, RECORDED[1] + 2 * room), (30, 31, 36, 0))
    padded.paste(window, (room, room))
    x0, y0 = max(0, math.floor(left - 4)), max(0, math.floor(top - 4))
    x1 = min(WIDTH, math.ceil(left + WINDOW[0] * scale + 4))
    y1 = min(HEIGHT, math.ceil(top + WINDOW[1] * scale + 4))
    back = RECORDED[0] / WINDOW[0] / scale
    box = ((x0 - left) * back + room, (y0 - top) * back + room, (x1 - left) * back + room, (y1 - top) * back + room)
    image.alpha_composite(padded.resize((x1 - x0, y1 - y0), Image.LANCZOS, box=box), (x0, y0))


def draw_ripple(image, x, y, age, zoom):
    """The ring around a click. [age] runs from 0 to 1. It ends while it can still be seen, since a faint one leaves smudges."""
    radius = (6 + 30 * (1 - (1 - age) ** 3)) * zoom
    layer = Image.new("RGBA", (WIDTH * 2, HEIGHT * 2), (0, 0, 0, 0))
    ImageDraw.Draw(layer).ellipse(
        [2 * (x - radius), 2 * (y - radius), 2 * (x + radius), 2 * (y + radius)],
        fill=(201, 184, 255, int(34 + 36 * (1 - age))),
        outline=(222, 211, 255, int(90 + 140 * (1 - age))),
        width=4,
    )
    image.alpha_composite(layer.resize((WIDTH, HEIGHT), Image.LANCZOS))


def draw_pointer(image, x, y, zoom, down):
    picture, tip = pointer(1.15 * zoom**0.6 * (0.86 if down else 1))
    x, y = x - tip, y - tip
    picture = picture.transform(picture.size, Image.AFFINE, (1, 0, -(x % 1), 0, 1, -(y % 1)), Image.BICUBIC)
    layer = Image.new("RGBA", (WIDTH, HEIGHT), (0, 0, 0, 0))
    layer.paste(picture, (math.floor(x), math.floor(y)))
    image.alpha_composite(layer)


def compose(job):
    index, recorded = job
    x, y, zoom = CAMERAS[index]
    scale = AT_REST * zoom
    x = clamp(x, WIDTH / scale, WINDOW[0], (WIDTH - WINDOW[0] * AT_REST) / 2 / scale)
    y = clamp(y, HEIGHT / scale, WINDOW[1], (HEIGHT - WINDOW[1] * AT_REST) / 2 / scale)
    left, top = WIDTH / 2 - x * scale, HEIGHT / 2 - y * scale

    image = BACKDROP.copy()
    draw_shadow(image, (left, top + 22, left + WINDOW[0] * scale, top + 22 + WINDOW[1] * scale))
    draw_window(image, recorded, left, top, scale)
    for click in CLICKS:
        age = (index - click) / (FPS * 0.45)
        if 0 <= age < 1:
            draw_ripple(image, left + LOG[click]["x"] * scale, top + LOG[click]["y"] * scale, age, zoom)
    frame = LOG[index]
    draw_pointer(image, left + frame["x"] * scale, top + frame["y"] * scale, zoom, frame["down"])
    image.convert("RGB").save(FRAMES / f"{index:04d}.png", compress_level=1)


def recorded_frames():
    command = ["ffmpeg", "-nostdin", "-loglevel", "error", "-i", SHOTS / f"{NAME}.mkv"]
    decoder = subprocess.Popen([*command, "-f", "rawvideo", "-pix_fmt", "rgba", "-"], stdout=subprocess.PIPE)
    for index in range(len(LOG)):
        yield index, decoder.stdout.read(RECORDED[0] * RECORDED[1] * 4)


def fade_into_start():
    first = Image.open(FRAMES / "0000.png")
    for step in range(FADE):
        file = FRAMES / f"{len(LOG) - FADE + step:04d}.png"
        amount = (step + 1) / (FADE + 1)
        amount = amount * amount * (3 - 2 * amount)
        Image.blend(Image.open(file), first, amount).save(file, compress_level=1)


def encode():
    rounded((WIDTH, HEIGHT), 20).save(FRAMES / "mask.png")
    subprocess.run([
        *"ffmpeg -nostdin -y -loglevel error -framerate".split(), str(FPS), "-i", FRAMES / "%04d.png",
        "-loop", "1", "-i", FRAMES / "mask.png",
        "-filter_complex", "[0][1]alphamerge,format=yuva420p", "-frames:v", str(len(LOG)),
        *f"-c:v libwebp_anim -q:v {QUALITY} -compression_level 4 -loop 0".split(), OUT,
    ], check=True)


if __name__ == "__main__":
    shutil.rmtree(FRAMES, ignore_errors=True)
    FRAMES.mkdir()
    with Pool(8) as pool:
        for _ in pool.imap(compose, recorded_frames()):
            pass
    fade_into_start()
    encode()
    print(f"{OUT}: {len(LOG) / FPS:.1f} s, {OUT.stat().st_size / 1e6:.1f} MB")
