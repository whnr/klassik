"""Refuses a motion with its own curve or duration in the app's Swift code.

Every motion takes one of the four types of `Motion`. The generated Klassik/Tokens.swift holds their values, and
Klassik/Motion.swift hands over the speed of a finger. iOS moves its own parts, such as sheets, by itself.

python3 scripts/motion_lint.py [files...]
"""

from __future__ import annotations

import pathlib
import re
import sys

from layout_lint import argument_end, strip

ROOT = pathlib.Path(__file__).resolve().parent.parent
TOKENS = "Klassik/Tokens.swift"
HANDOVER = "Klassik/Motion.swift"

CURVES = (
    r"(?:easeInOut|easeIn|easeOut|linear|timingCurve|spring|smooth|snappy|bouncy|interactiveSpring|interpolatingSpring)"
)
# A curve by name, or a call that starts an animation without a motion type.
OWN = re.compile(
    rf"(?<![\w)\]])\.{CURVES}\b"
    rf"|\b(?:Animation|Spring)\.\w+"
    r"|\.curve(?:EaseInOut|EaseIn|EaseOut|Linear)\b"
    r"|\bUIView\.(?:animate|animateKeyframes|transition)\b"
    r"|\bUI(?:ViewPropertyAnimator|SpringTimingParameters|CubicTimingParameters)\b"
    r"|\bCA(?:Basic|Keyframe|Spring)Animation\b|\bCATransition\b|\bCAMediaTimingFunction\b"
    r"|\b(?:phaseAnimator|keyframeAnimator|PhaseAnimator|KeyframeAnimator)\b"
)
# The hand-over file needs these calls. Their values still come from the token file.
HANDOVER_CALLS = {".interpolatingSpring", "UIView.animate", ".curveLinear"}
HANDOVER_VALUE = re.compile(r"\b(?:duration|\w+Duration|bounce|delay):\s*(?!0\b(?!\.))[\d.]+")

# The places that name an animation: a call with its first argument, or a transaction.
NAMED = re.compile(
    r"\bwithAnimation\b\s*(?P<open>\(|\{)|\.animation\((?P<modifier>)|\.animation\s*=(?!=)\s*(?P<value>[^\n;}]+)"
)
TRANSACTION = re.compile(r"\bTransaction\(animation:\s*")
TYPE = re.compile(r"\b(?:Motion\.\w+|motion)\.animation\(")
# `Motion.rise.animation(...)` itself: the function of the token file, not the view modifier.
TOKEN_CALL = re.compile(r"\s*(?:reduceMotion|from):")


def first_argument(text: str, start: int) -> str:
    return text[start : argument_end(text, start, stop_at_comma=True)].strip()


def is_typed(argument: str) -> bool:
    """A motion type, no animation, or a choice between the two."""
    return argument == "nil" or bool(TYPE.search(argument))


def findings(source: str, name: str = "") -> list[tuple[int, str]]:
    """Each motion without a type: line number and the trimmed source line."""
    if name == TOKENS:
        return []
    originals = source.splitlines()
    text = "\n".join(strip(line) for line in originals)
    starts = []
    for match in OWN.finditer(text):
        if not (name == HANDOVER and match[0] in HANDOVER_CALLS):
            starts.append(match.start())
    if name == HANDOVER:
        starts += [match.start() for match in HANDOVER_VALUE.finditer(text)]
    for match in NAMED.finditer(text):
        if match["value"] is not None:
            typed = is_typed(match["value"].strip())
        elif match["open"] == "{":
            typed = False
        else:
            typed = is_typed(first_argument(text, match.end()))
            if match["modifier"] is not None:
                typed = typed or bool(TOKEN_CALL.match(text, match.end()))
        if not typed:
            starts.append(match.start())
    starts += [m.start() for m in TRANSACTION.finditer(text) if not is_typed(first_argument(text, m.end()))]
    lines = sorted({text.count("\n", 0, start) + 1 for start in starts})
    return [(line, originals[line - 1].strip()) for line in lines]


def main(argv: list[str]) -> int:
    paths = [pathlib.Path(arg).resolve() for arg in argv] or sorted((ROOT / "Klassik").rglob("*.swift"))
    failures = 0
    for path in paths:
        name = path.relative_to(ROOT).as_posix()
        for line, code in findings(path.read_text(encoding="utf-8"), name):
            failures += 1
            print(f"{name}:{line}: a motion has its own curve or duration; use a type of Motion: {code}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
