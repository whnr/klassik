"""Check the draft probe captured samples during every measured gap."""
import re
import sys
from pathlib import Path

report, threads = (Path(arg).read_text() for arg in sys.argv[1:])
samples = {}
for match in re.finditer(
    r"trial=(\d+) kind=(\w+) sample=(\d+) heartbeat=(\d+) state=(-?\d+) "
    r"running=(-?\d+) threads=(-?\d+) resident=(\d+) frames=(\d+) stable=(\d+)",
    threads,
):
    trial, kind, timestamp, _, state, running, _, _, frames, stable = match.groups()
    if int(state) > 0 and int(running) >= 0 and int(frames) > 0 and stable == "1":
        samples.setdefault((trial, kind), []).append(int(timestamp))

summaries = re.findall(r"^trial=(\d+) kind=(\w+) samples=", threads, re.MULTILINE)
assert len(set(summaries)) == 40, "Missing thread sampler report"
missing = 0
for match in re.finditer(
    r"trial=(\d+) kind=(\w+) variant=(\S+) gap-start=(\d+) gap-end=(\d+) wall-ns=(\d+)",
    report,
):
    trial, kind, variant, start, end, wall = match.groups()
    if int(wall) <= 100_000_000:
        continue
    captured = sum(int(start) <= sample <= int(end) for sample in samples.get((trial, kind), []))
    print(f"trial={trial} kind={kind} variant={variant} gap={wall}ns samples={captured}")
    missing += captured == 0
assert missing == 0, f"{missing} gaps lack a valid sample"
