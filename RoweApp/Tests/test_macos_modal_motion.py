#!/usr/bin/env python3
"""Guard the Mac root modal wiring: shorter easing is not a Reduce Motion fallback."""
from pathlib import Path
import re
import unittest

SHELL = (Path(__file__).resolve().parents[1] / "RoweMacOS/DesignSystem/CraftWindowShell.swift").read_text()


class ModalMotionTests(unittest.TestCase):
    def test_either_preference_replaces_geometry_with_opacity(self):
        self.assertRegex(SHELL, r"shellReducedMotion: Bool\s*\{\s*store\.settings\.reduceAnimations\s*\|\|\s*systemReduceMotion\s*\}")
        self.assertRegex(SHELL, r"modalTransition: AnyTransition\s*\{\s*shellReducedMotion\s*\?\s*\.opacity\s*:\s*\.roweConvergeUnblur\s*\}")

    def test_each_presented_panel_uses_the_policy(self):
        for view in ("QuickOpenPanel", "LoginModalView", "PinLockSheet"):
            with self.subTest(view=view):
                # Check this panel's own transition, not a later sibling.
                match = re.search(r"\b" + view + r"\(store: store\b[\s\S]*?\.transition\(([^)]+)\)", SHELL)
                self.assertIsNotNone(match)
                self.assertEqual(match.group(1), "modalTransition")


if __name__ == "__main__":
    unittest.main()
