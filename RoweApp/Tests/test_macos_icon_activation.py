#!/usr/bin/env python3
"""Source wiring and shipped-vector checks; native behavior is exercised by the Swift fixture."""
import json
import re
import struct
import unittest
import zlib
from pathlib import Path

APP = Path(__file__).resolve().parents[1]
MAC = APP / "RoweMacOS"
BUNDLE = APP / "RoweShared/Icons/Assets/RoweIconSe.bundle"
CAT = json.loads((BUNDLE / "catalog.json").read_text())


class MacIconActivation(unittest.TestCase):
    def test_all_open_tab_destinations_use_released_motion(self):
        tabs = (MAC / "Views/Sidebar/SidebarTabsSection.swift").read_text()
        mappings = re.findall(r'case \.(\w+):[^\n"]*"([^"]+)"', tabs)
        self.assertEqual(len(set(key for key, _ in mappings)), 12)
        doc_sidebar = (MAC / "Views/Sidebar/DocumentSidebarView.swift").read_text()
        doc_icons = doc_sidebar.split("var icon: String {", 1)[1].split("var title: String", 1)[0]
        document_tabs = re.findall(r'case \.(\w+): "([^"]+)"', doc_icons)
        self.assertEqual(len(set(key for key, _ in document_tabs)), 5)
        for _, symbol in mappings + document_tabs:
            with self.subTest(name=symbol):
                record = CAT["glyphs"][CAT["aliases"][symbol][0]]
                self.assertEqual(record[3], 85)
                for stem in set(record[:3]):
                    blob = (BUNDLE / "motion" / (stem + ".rpdf")).read_bytes()
                    self.assertEqual(blob[:4], b"RIS1")
                    pdf = zlib.decompress(blob[8:], -15)
                    self.assertEqual(len(pdf), struct.unpack("<I", blob[4:8])[0])
                    self.assertTrue(pdf.startswith(b"%PDF-"))
        self.assertIn('RoweMacInteractionButton(selection: isActive)', tabs)
        self.assertNotIn('.onTapGesture', tabs)
        self.assertEqual(tabs.count('store.switchToTab(index: index)'), 1)
        self.assertEqual(tabs.count('store.closeTab(id: tab.id)'), 1)
        self.assertIn('.accessibilityAddTraits(isActive ? .isSelected : [])', tabs)

    def test_shared_reduce_motion_is_inherited_at_mac_host_boundaries(self):
        for file, flag in [("App/RoweApp.swift", "store.settings.reduceAnimations"),
                           ("DesignSystem/CraftWindowShell.swift", "store.settings.reduceAnimations"),
                           ("Views/Focus/FocusNudgeHUDController.swift", "store.settings.reduceAnimations"),
                           ("Views/Editor/DocumentEditorView.swift", "reduceMotion")]:
            with self.subTest(file=file):
                source = (MAC / file).read_text()
                self.assertIn(r".environment(\.roweAppReduceMotion, " + flag + ")", source)
                self.assertIn(r".environment(\.roweReduceAnimations, " + flag + ")", source)

    def test_native_tab_host_propagates_the_real_lifecycle(self):
        lens = (APP / "RoweShared/DesignSystem/RoweLiquidGlassLens.swift").read_text()
        self.assertTrue(lens.startswith("#if os(macOS)"))
        for key in ("roweIconPack", "isEnabled", "scenePhase", "roweArtworkSuspended", "roweReduceAnimations", "roweMacLensIconInput"):
            self.assertIn('.environment(\\.' + key + ',', lens)
        self.assertIn("if selectionChanged && !descriptorsChanged && !iconEnvironmentChanged && !lifecycleChanged", lens)
        self.assertIn("renderedIconPack == .iconSe, forwardedPhase == .active", lens)
        self.assertIn("inputEnabled, !artworkSuspended, !reduceMotionFlag", lens)
        self.assertIn("guard inputEnabled, let pressedIndex", lens)
        tracker = lens[lens.index('func trackSelection('):lens.index('private func updateVisualLayout(animation:', lens.index('func trackSelection('))]
        self.assertEqual(tracker.count('recordIconCommit('), 1)
        self.assertEqual(tracker.count('onSelectIndex?('), 1)
        self.assertLess(tracker.index("if next.type == .leftMouseUp"), tracker.index("recordIconCommit("))
        self.assertLess(tracker.index("recordIconCommit("), tracker.index("onSelectIndex?("))
        self.assertIn("func mouseDown(with event: NSEvent)", lens)
        self.assertIn("trackSelection(from: convert(event.locationInWindow, from: nil))", lens)

    def test_navigation_and_persistent_actions_do_not_attach_second_gestures(self):
        for path, minimum in [
            ("Views/Sidebar/WorkspaceSidebarView.swift", 5),
            ("Views/Settings/SettingsView.swift", 1),
        ]:
            self.assertGreaterEqual((MAC / path).read_text().count("RoweMacInteractionButton("), minimum)
        for path, minimum in [
            ("Views/Sidebar/DocumentSidebarView.swift", 4),
            ("Views/Editor/RightInspectorView.swift", 5),
            ("Views/Editor/DocumentEditorView.swift", 2),
            ("DesignSystem/GlassComponents.swift", 2),
        ]:
            source = (MAC / path).read_text()
            self.assertGreaterEqual(source.count("RoweIconActionButton"), minimum)
            self.assertGreaterEqual(source.count("authoredOnly: true"), minimum)
        pulse = (MAC / "DesignSystem/RoweMacIconPulse.swift").read_text()
        for forbidden in ("TimelineView(", "Task {", "Timer.", "NSEvent.", ".onAppear", ".onTapGesture"):
            self.assertNotIn(forbidden, pulse)
        helper = (MAC / "DesignSystem/RoweMacInteractionButton.swift").read_text()
        self.assertNotIn("onTapGesture", helper)
        self.assertNotIn("simultaneousGesture", helper)
        self.assertEqual(helper.count("            action()"), 1)


if __name__ == '__main__':
    unittest.main()
