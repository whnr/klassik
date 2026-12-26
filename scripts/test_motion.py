"""Tests for the motion check: python3 -m unittest discover -s scripts -p "test_motion.py"."""

from __future__ import annotations

import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import motion_lint  # noqa: E402


class MotionLintTests(unittest.TestCase):
    def lines(self, source: str, name: str = "Klassik/View.swift") -> list[int]:
        return [line for line, _ in motion_lint.findings(source, name)]

    def test_refuses_a_motion_without_a_type(self):
        for source in (
            "withAnimation { open = true }",
            "withAnimation(.easeOut(duration: 0.2)) { open = true }",
            "withAnimation(.default) { open = true }",
            "withAnimation(\n    .spring) { open = true }",
            "view.animation(.smooth, value: open)",
            "view.animation(Animation.linear(duration: 1), value: open)",
            "view.animation(own, value: open)",
            "$open.animation()",
            "transaction.animation = .snappy",
            "Transaction(animation: .default)",
            "let own = Spring.bouncy",
            "UIView.animate(withDuration: 0.3) { view.alpha = 0 }",
            "UIView.animate(springDuration: 0.5) { view.alpha = 0 }",
            "UIViewPropertyAnimator(duration: 0.4, curve: .easeOut) { view.alpha = 0 }",
            "let fade = CABasicAnimation(keyPath: path)",
            "view.phaseAnimator([1, 2]) { $0 }",
        ):
            self.assertTrue(self.lines(source), source)

    def test_accepts_the_types_and_no_animation(self):
        for source in (
            "withAnimation(Motion.open.animation(reduceMotion: reduceMotion)) { open = true }",
            "withAnimation(\n    Motion.rise.animation(from: a, to: b, speed: c, reduceMotion: d)\n) { open = true }",
            "view.animation(pulled == 0 ? Motion.rise.animation(reduceMotion: reduceMotion) : nil, value: pulled)",
            "content.animation(motion.animation(reduceMotion: reduceMotion), value: value)",
            "view.motion(.inPlace, value: open)",
            "Motion.glide.animate(from: 0, to: 9, speed: 2, reduceMotion: false) {} completion: {}",
            "view.transaction { $0.animation = nil }",
            "list.setContentOffset(point, animated: true)",
            "let light = Self.linear(red) + LinearGradient(stops: []).opacity",
            "// withAnimation(.easeOut) is not allowed",
        ):
            self.assertEqual(self.lines(source), [], source)

    def test_names_the_line(self):
        self.assertEqual(self.lines("let a = 1\n\nwithAnimation { a = 2 }"), [3])

    def test_the_hand_over_file_takes_its_values_from_the_tokens(self):
        name = motion_lint.HANDOVER
        self.assertEqual(self.lines("UIView.animate(withDuration: Self.reducedDuration, delay: 0) {}", name), [])
        self.assertEqual(self.lines("UIView.animate(withDuration: 0.3, delay: 0) {}", name), [1])
        self.assertEqual(self.lines("UIView.animate(springDuration: d, bounce: 0.2) {}", name), [1])
        self.assertEqual(self.lines("let own = Animation.easeOut", name), [1])


if __name__ == "__main__":
    unittest.main()
