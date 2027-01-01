# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy", "pillow"]
# ///
"""Exercise the probe reader with drawn light and dark buttons and a short encoded video."""

import subprocess
import tempfile
import unittest
from pathlib import Path

import numpy as np
from bar_probe_video import Step, analyze_step, measure, summarize, video_info
from PIL import Image, ImageDraw, ImageFilter

SCALE = 3
BACK = (38, 40)
FORWARD = (94, 40)


def draw(dark=False, pressed=False, blur=False, neighbour=False, forward=True, wide=False):
    background, glass, arrow = (30, 75, 250) if dark else (235, 190, 5)
    if pressed:
        arrow = 145 if dark else 85
    image = Image.new("RGB", (432, 240), (background,) * 3)
    pen = ImageDraw.Draw(image)
    for centre, present in [(BACK, True), (FORWARD, forward)]:
        if not present:
            continue
        x, y = (v * SCALE for v in centre)
        radius = (25 if wide else 22) * SCALE
        pen.ellipse((x - radius, y - 22 * SCALE, x + radius, y + 22 * SCALE), fill=(glass,) * 3)
        pen.line(
            [(x + 5 * SCALE, y - 7 * SCALE), (x - 3 * SCALE, y), (x + 5 * SCALE, y + 7 * SCALE)],
            fill=(arrow,) * 3,
            width=8,
        )
    if neighbour:
        # A stronger neighbouring rim at 34 points must not become Forward's left rim.
        x = round((FORWARD[0] - 34) * SCALE)
        pen.rectangle((x - 1, 0, x + 1, 239), fill=(0 if dark else 255,) * 3)
    if blur:
        image = image.filter(ImageFilter.GaussianBlur(radius=4))
    return np.asarray(image)


class ProbeTest(unittest.TestCase):
    def test_arrow_and_rim(self):
        for dark in (False, True):
            with self.subTest(dark=dark):
                rest = measure(draw(dark, neighbour=True), FORWARD, SCALE)
                self.assertAlmostEqual(rest.width, 44, delta=1)
                self.assertGreater(rest.sharpness, 0.9)
                self.assertGreater(measure(draw(dark, pressed=True), BACK, SCALE).sharpness, 0.9)
                self.assertLess(measure(draw(dark, blur=True), FORWARD, SCALE).sharpness, 0.3)
                self.assertIsNone(measure(draw(dark, forward=False), FORWARD, SCALE).sharpness)
                self.assertAlmostEqual(measure(draw(dark, wide=True), BACK, SCALE).width, 50, delta=1)

    def test_missing_is_separate(self):
        rest = measure(draw(), FORWARD, SCALE)
        missing = measure(draw(forward=False), FORWARD, SCALE)
        blurred = measure(draw(blur=True), FORWARD, SCALE)
        samples = [(0, 0, "before", rest), (1, 1, "change", missing), (2, 2, "change", blurred), (3, 3, "after", rest)]
        stats = summarize(samples, True, True)
        self.assertEqual(stats["missing"], 1)
        self.assertEqual(stats["not_at_rest"], 1)
        self.assertEqual(stats["worst_index"], 1)

    def test_decoded_frames(self):
        with tempfile.TemporaryDirectory() as path:
            folder = Path(path)
            video = folder / "test.mp4"
            # Back and Forward blur between steady frames. Encode with the same codec as simctl.
            sequence = [draw()] * 10 + [draw(blur=True)] * 10 + [draw()] * 10
            subprocess.run(
                [
                    "ffmpeg",
                    "-v",
                    "error",
                    "-f",
                    "rawvideo",
                    "-pixel_format",
                    "rgb24",
                    "-video_size",
                    "432x240",
                    "-framerate",
                    "10",
                    "-i",
                    "pipe:0",
                    "-c:v",
                    "libx264",
                    "-pix_fmt",
                    "yuv420p",
                    str(video),
                ],
                input=b"".join(frame.tobytes() for frame in sequence),
                check=True,
            )
            width, height, duration = video_info(video)
            self.assertAlmostEqual(duration, 3)
            step = Step("drawn", 0, 1, 2, 3, 144, (BACK, FORWARD), (BACK, FORWARD), "OK")
            rows = analyze_step(video, folder, step, 0, width, height)
            for row in rows:
                self.assertEqual(row["frames"], 30)
                self.assertLess(row["min_sharp"], 0.4)
                self.assertGreater(row["before_sharp"], 0.8)
                self.assertTrue((folder / f"drawn-{row['button']}.png").exists())


if __name__ == "__main__":
    unittest.main()
