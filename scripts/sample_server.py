"""Hands the login of the sample server to the next build: writes Config/SampleServer.xcconfig from the environment.

Reads KLASSIK_SAMPLE_SERVER_URL, KLASSIK_SAMPLE_SERVER_USERNAME and KLASSIK_SAMPLE_SERVER_PASSWORD. The build puts them
into Info.plist, and Welcome then offers Try the Sample Server. Unless all three are set, it writes no file and removes
an old one. It never prints a value.

Usage: python3 scripts/sample_server.py
"""

import os
import pathlib
import re
import sys

KEYS = ("KLASSIK_SAMPLE_SERVER_URL", "KLASSIK_SAMPLE_SERVER_USERNAME", "KLASSIK_SAMPLE_SERVER_PASSWORD")
FILE = pathlib.Path(__file__).resolve().parent.parent / "Config/SampleServer.xcconfig"
# An xcconfig file has no quotes and no escapes: a dollar sign, a space or a quote changes the value without an error.
ALLOWED = re.compile(r"[A-Za-z0-9._~:/?#@!%&*+=,^-]+")


def settings(environment):
    """The lines of the file, or None unless every value is there. ValueError names a key whose value does not fit."""
    values = {key: environment.get(key, "") for key in KEYS}
    if not all(values.values()):
        return None
    for key, value in values.items():
        if not ALLOWED.fullmatch(value):
            raise ValueError(f"{key} holds a character that a build setting cannot hold (allowed: {ALLOWED.pattern})")
    # Two slashes start a comment. The empty setting `$()` keeps them apart.
    return "".join(f"{key} = {value.replace('/', '/$()')}\n" for key, value in values.items())


def main(environment=os.environ, file=FILE):
    try:
        text = settings(environment)
    except ValueError as error:
        print(f"::error::{error}")
        return 1
    if text is None:
        file.unlink(missing_ok=True)
        missing = [key for key in KEYS if not environment.get(key)]
        print(f"No sample server in this build. Not set: {', '.join(missing)}")
        return 0
    file.write_text(text)
    file.chmod(0o600)
    print("The build holds the login of the sample server.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
