# /// script
# requires-python = ">=3.12"
# dependencies = ["mutagen==1.47.0"]
# ///
"""Generate continuous-signal pairs, or serve them with a test-controlled final-byte barrier.

Run only in CI. The iTunSMPB fixture uses ffmpeg AAC packets with an Apple-style timing tag;
it does not claim to reproduce a proprietary encoder's audio output.
"""

import http.server
import pathlib
import subprocess
import sys
import threading
import urllib.parse

from mutagen.mp4 import MP4, MP4FreeForm

RATE = 44100
LENGTHS = (176401, 154357)
FORMATS = {
    "mp3": ("mp3", ["-c:a", "libmp3lame", "-b:a", "192k", "-write_xing", "1"]),
    "mp3-bare": ("mp3", ["-c:a", "libmp3lame", "-b:a", "192k", "-write_xing", "0"]),
    "flac": ("flac", ["-c:a", "flac"]),
    "aac": ("m4a", ["-c:a", "aac", "-b:a", "192k"]),
    "aac-smpb": ("m4a", ["-c:a", "aac", "-b:a", "192k", "-use_editlist", "0"]),
    "alac": ("m4a", ["-c:a", "alac"]),
    "wav": ("wav", ["-c:a", "pcm_s16le"]),
    "aiff": ("aiff", ["-c:a", "pcm_s16be"]),
    "opus": ("opus", ["-c:a", "libopus", "-b:a", "192k"]),
    "vorbis": ("ogg", ["-c:a", "libvorbis", "-q:a", "6"]),
}


def generate(root):
    root.mkdir(parents=True, exist_ok=True)
    for name, (extension, options) in FORMATS.items():
        for index, length in enumerate(LENGTHS):
            start = sum(LENGTHS[:index])
            t = f"(t+{start}/{RATE})"
            source = (
                f"aevalsrc=0.3*sin(2*PI*(300*{t}+25*{t}*{t}))"
                f"+0.15*sin(2*PI*(691*{t}+13*{t}*{t})):s={RATE}:d={length / RATE + 1},"
                f"atrim=end_sample={length}"
            )
            path = root / f"scope-{name}-{index + 1}.{extension}"
            subprocess.run(
                ["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", source, "-map_metadata", "-1"]
                + options
                + [str(path)],
                check=True,
            )
            if name == "aac-smpb":
                # AAC encodes 1024-frame packets, with one priming packet from this encoder.
                padding = (-(length + 1024)) % 1024
                audio = MP4(path)
                audio["----:com.apple.iTunes:iTunSMPB"] = [
                    MP4FreeForm(f" 00000000 00000400 {padding:08X} {length:016X}".encode())
                ]
                audio.save()
            print(f"{path.name}: source_frames={length}, bytes={path.stat().st_size}", flush=True)


def serve(root):
    releases = {}
    lock = threading.Lock()

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            parsed = urllib.parse.urlparse(self.path)
            name = pathlib.PurePosixPath(parsed.path).name
            with lock:
                barrier = releases.setdefault(name, threading.Event())
            if parsed.path.startswith("/release/"):
                barrier.set()
                self.send_response(204)
                self.end_headers()
                return
            path = root / name
            if not name.startswith("scope-") or not path.is_file():
                self.send_error(404)
                return
            data = path.read_bytes()
            first, last = 0, len(data) - 1
            ranged = self.headers.get("Range")
            if ranged:
                bounds = ranged.removeprefix("bytes=").split("-", 1)
                first = int(bounds[0])
                last = min(int(bounds[1]) if bounds[1] else last, last)
            self.send_response(206 if ranged else 200)
            self.send_header("Content-Length", str(last - first + 1))
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("ETag", '"scope-v1"')
            if ranged:
                self.send_header("Content-Range", f"bytes {first}-{last}/{len(data)}")
            self.end_headers()
            try:
                if ranged or parsed.query == "download":
                    self.wfile.write(data[first : last + 1])
                else:
                    # Supply enough for the start threshold, while withholding encoded audio at the end.
                    cut = len(data) * 3 // 4
                    self.wfile.write(data[:cut])
                    self.wfile.flush()
                    if not barrier.wait(60):
                        raise TimeoutError("The test did not release its final-byte barrier")
                    self.wfile.write(data[cut:])
            except (BrokenPipeError, ConnectionResetError):
                pass

    http.server.ThreadingHTTPServer(("127.0.0.1", 8743), Handler).serve_forever()


if __name__ == "__main__":
    {"generate": generate, "serve": serve}[sys.argv[1]](pathlib.Path(sys.argv[2]))
