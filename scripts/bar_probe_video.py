# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy", "pillow"]
# ///
"""Measure the bar probe recording, one short interval and one decoded frame at a time.

Usage: uv run --script scripts/bar_probe_video.py WALK_DIR OUTPUT_DIR
Read screens.log (or screens-console.txt), bar-probe.mp4 and video-{start,end}.txt.
The CSV reports measurements only. The PNGs preserve the worst frame of each button.
"""

import csv
import json
import re
import subprocess
import sys
import threading
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path
from queue import Queue

import numpy as np
from PIL import Image


@dataclass(frozen=True)
class Button:
    width: float | None
    sharpness: float | None


def measure(frame, centre, scale):
    """Measure an arrow and both glass rims within 28 points of its centre."""
    x, y = (round(value * scale) for value in centre)
    radius = round(28 * scale)
    core = round(12 * scale)
    band = round(2 * scale)
    if x - radius < 1 or x + radius + 1 >= frame.shape[1] or y - core < 0 or y + core + 1 >= frame.shape[0]:
        return Button(None, None)
    # Work on the local region in signed arithmetic, so gradients cannot wrap.
    pixels = frame[y - core : y + core + 2, x - radius - 1 : x + radius + 2].sum(axis=2, dtype=np.int16)
    mid = radius + 1
    arrow = pixels[: 2 * core + 1, mid - core : mid + core + 1]
    contrast = int(arrow.max()) - int(arrow.min())
    if contrast <= 90:
        return Button(None, None)
    dx = np.abs(np.diff(arrow, axis=1))
    dy = np.abs(np.diff(arrow, axis=0))
    sharpness = float(max(dx.max(), dy.max())) / contrast
    rows = pixels[core - band : core + band + 1]
    gradients = np.abs((rows[:, 2:] - rows[:, :-2]).mean(axis=0))
    left = gradients[: radius - core + 1]
    right = gradients[radius + core :]
    left_index, right_index = int(left.argmax()), int(right.argmax()) + radius + core
    low, high = sorted((gradients[left_index], gradients[right_index]))
    width = (right_index - left_index) / scale if low > 60 and low * 2 > high else None
    return Button(width, sharpness)


@dataclass(frozen=True)
class Step:
    name: str
    begin: float
    gesture: float
    settled: float
    end: float
    width: float
    before: tuple
    after: tuple
    route: str


def centre(value):
    return None if value == "none" else tuple(map(float, value.split(",")))


def read_steps(directory):
    steps = {}
    pattern = re.compile(
        r"Probe video (\S+) ([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) ([\d.]+) (\S+) (\S+) (\S+) (\S+) (OK|NOCHANGE)"
    )
    for file in ("screens.log", "screens-console.txt"):
        path = directory / file
        if not path.exists():
            continue
        with path.open(errors="replace") as log:
            for line in log:
                if match := pattern.search(line):
                    name, begin, gesture, settled, end, width, b, f, b2, f2, route = match.groups()
                    steps[name] = Step(
                        name,
                        float(begin),
                        float(gesture),
                        float(settled),
                        float(end),
                        float(width),
                        (centre(b), centre(f)),
                        (centre(b2), centre(f2)),
                        route,
                    )
    return sorted(steps.values(), key=lambda step: step.begin)


def video_info(video):
    data = json.loads(
        subprocess.check_output(
            [
                "ffprobe",
                "-v",
                "error",
                "-select_streams",
                "v:0",
                "-show_entries",
                "stream=width,height,duration:format=duration",
                "-of",
                "json",
                str(video),
            ]
        )
    )
    stream = data["streams"][0]
    return stream["width"], stream["height"], float(stream.get("duration") or data["format"]["duration"])


def frames(video, start, duration, width, height):
    """Keep the original video samples and presentation times, including variable frame intervals."""
    process = subprocess.Popen(
        [
            "ffmpeg",
            "-nostdin",
            "-hide_banner",
            "-loglevel",
            "info",
            "-threads",
            "2",
            "-ss",
            str(start),
            "-i",
            str(video),
            "-t",
            str(duration),
            "-an",
            "-filter_threads",
            "1",
            "-vf",
            "showinfo",
            "-fps_mode",
            "passthrough",
            "-pix_fmt",
            "rgb24",
            "-threads",
            "1",
            "-f",
            "rawvideo",
            "pipe:1",
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    times = Queue()

    def read_times():
        for line in process.stderr:
            match = re.search(rb"\bn:\s*\d+\s+pts:\s*-?\d+\s+pts_time:([\d.eE+-]+)", line)
            if match:
                times.put(float(match.group(1)))
        times.put(None)

    reader = threading.Thread(target=read_times, daemon=True)
    reader.start()
    try:
        index = 0
        while raw := process.stdout.read(width * height * 3):
            if len(raw) != width * height * 3:
                raise RuntimeError("Incomplete video frame")
            timestamp = times.get()
            if timestamp is None:
                raise RuntimeError("Missing video timestamp")
            yield index, start + timestamp, np.frombuffer(raw, np.uint8).reshape(height, width, 3)
            index += 1
        if process.wait():
            raise RuntimeError("Video decode failed")
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        reader.join()
        process.stdout.close()
        process.stderr.close()


def reference(samples):
    widths = [item.width for item in samples if item.width is not None]
    sharpness = [item.sharpness for item in samples if item.sharpness is not None]
    return Button(float(np.median(widths)) if widths else None, float(np.median(sharpness)) if sharpness else None)


def summarize(samples, before, after):
    """Keep missing arrows separate from changes of measurable arrows."""
    pre = reference([value for _, _, phase, value in samples if phase == "before"])
    post = reference([value for _, _, phase, value in samples if phase == "after"])
    rests = [rest for rest, present in [(pre, before), (post, after)] if present]
    widths = [rest.width for rest in rests if rest.width is not None]
    edges = [rest.sharpness for rest in rests if rest.sharpness is not None]
    present = [value for _, _, _, value in samples if value.sharpness is not None]
    missing = len(samples) - len(present)
    changed = 0
    worst = None
    worst_score = -1.0
    worst_time = None
    for index, timestamp, phase, value in samples:
        if value.sharpness is None:
            # An absent arrow during an insertion or removal is expected.
            expected = (before and after) or (phase == "before" and before) or (phase == "after" and after)
            score = 100.0 if expected else -1.0
        else:
            width_score = (
                min(abs(value.width - rest) for rest in widths) if value.width is not None and widths else 10.0
            )
            edge_score = max(0.0, min(edges) - value.sharpness) / 0.1 if edges else 10.0
            score = max(width_score, edge_score)
            if score > 1:
                changed += 1
        if score > worst_score:
            worst_score, worst, worst_time = score, index, timestamp
    valid_widths = [value.width for value in present if value.width is not None]

    def minimum(values):
        return min(values) if values else None

    def maximum(values):
        return max(values) if values else None

    return {
        "frames": len(samples),
        "missing": missing,
        "not_at_rest": changed,
        "change_frames": sum(phase == "change" for _, _, phase, _ in samples),
        "max_gap_ms": max((1000 * (right[1] - left[1]) for left, right in zip(samples, samples[1:])), default=None),
        "before_frames": sum(phase == "before" for _, _, phase, _ in samples),
        "after_frames": sum(phase == "after" for _, _, phase, _ in samples),
        "before_missing": sum(phase == "before" and val.sharpness is None for _, _, phase, val in samples),
        "after_missing": sum(phase == "after" and val.sharpness is None for _, _, phase, val in samples),
        "before_width": pre.width,
        "after_width": post.width,
        "before_sharp": pre.sharpness,
        "after_sharp": post.sharpness,
        "min_width": minimum(valid_widths),
        "max_width": maximum(valid_widths),
        "min_sharp": minimum([value.sharpness for value in present]),
        "missing_rim": len(present) - len(valid_widths),
        "worst_index": worst,
        "worst_epoch": worst_time,
    }


def analyze_step(video, output, step, origin, width, height):
    start = max(0, step.begin - origin)
    duration = step.end - origin - start
    scale = width / step.width
    samples = defaultdict(list)
    for index, pts, frame in frames(video, start, duration, width, height):
        timestamp = pts + origin
        phase = "before" if timestamp < step.gesture - 0.3 else "after" if timestamp > step.settled + 0.3 else "change"
        for button, before, after in zip(("back", "forward"), step.before, step.after):
            location = (after or before) if phase == "after" else (before or after)
            if location is not None:
                samples[button].append((index, timestamp, phase, measure(frame, location, scale)))
    rows = []
    keep = defaultdict(list)
    for button, before, after in zip(("back", "forward"), step.before, step.after):
        stats = summarize(samples[button], before is not None, after is not None)
        worst = stats.pop("worst_index")
        row = dict(step=step.name, route=step.route, button=button, before=before, after=after, **stats)
        rows.append(row)
        if worst is not None:
            keep[worst].append(button)
    if keep:
        # Decode the same short interval again to save exact samples without holding the video in memory.
        for index, _pts, frame in frames(video, start, duration, width, height):
            for button in keep.pop(index, []):
                Image.fromarray(frame).save(output / f"{step.name}-{button}.png")
            if not keep:
                break
    return rows


def main(directory, output):
    output.mkdir(parents=True, exist_ok=True)
    video = directory / "bar-probe.mp4"
    width, height, duration = video_info(video)
    started = float((directory / "video-start.txt").read_text())
    ended = float((directory / "video-end.txt").read_text())
    # The recorder starts asynchronously. Its last sample is close to the interrupt time.
    origin = ended - duration
    print(f"Video {width}x{height}, {duration:.3f}s; estimated start delay {origin - started:.3f}s")
    ready = directory / "video-ready.txt"
    if ready.exists():
        ready_time = float(ready.read_text())
        print(f"Recorder ready {ready_time - started:.3f}s after invocation.")
        print(f"Ready mark differs from the end-based start by {ready_time - origin:.3f}s.")
    print("Inspect quiet endpoint frames and the baseline to validate clock alignment.")
    steps = read_steps(directory)
    print(f"Read {len(steps)} marked gestures; expected 324 including control.")
    with (output / "measurements.csv").open("w", newline="") as file:
        writer = None
        for step in steps:
            if not started <= step.begin < step.end <= ended:
                print(f"Outside recording: {step.name}")
                continue
            rows = analyze_step(video, output, step, origin, width, height)
            if writer is None:
                writer = csv.DictWriter(file, fieldnames=rows[0].keys())
                writer.writeheader()
            writer.writerows(rows)
            file.flush()
            print(
                step.name,
                [(row["button"], row["frames"], row["missing"], row["min_sharp"]) for row in rows],
                flush=True,
            )


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
