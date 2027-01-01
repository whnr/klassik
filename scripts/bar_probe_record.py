"""Record a normal speed simulator video with host clock marks and a bounded shutdown."""

import signal
import subprocess
import sys
import time
from pathlib import Path


def main(udid, output):
    # A shell background job can inherit an ignored SIGINT. Restore it for simctl.
    signal.signal(signal.SIGINT, signal.default_int_handler)
    (output / "video-start.txt").write_text(str(time.time()))
    recorder = subprocess.Popen(
        ["xcrun", "simctl", "io", udid, "recordVideo", "--codec=h264", str(output / "bar-probe.mp4")],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        start_new_session=True,
    )

    def stop(signum, frame):
        (output / "video-end.txt").write_text(str(time.time()))
        recorder.send_signal(signal.SIGINT)
        try:
            recorder.wait(timeout=30)
        except subprocess.TimeoutExpired:
            recorder.kill()
            print("Recorder did not stop in 30 seconds.", flush=True)

    signal.signal(signal.SIGTERM, stop)
    for line in recorder.stdout:
        now = time.time()
        print(f"{now}: {line.rstrip()}", flush=True)
        if "recording started" in line.lower():
            (output / "video-ready.txt").write_text(str(now))
    if recorder.wait():
        print(f"Recorder exit: {recorder.returncode}", flush=True)


if __name__ == "__main__":
    main(sys.argv[1], Path(sys.argv[2]))
