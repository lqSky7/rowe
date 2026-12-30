#!/usr/bin/env python3
"""Mac source wiring checks; not a substitute for the native rendering/VoiceOver QA."""
import hashlib
import re
import unittest
from pathlib import Path

MAC = Path(__file__).resolve().parents[1] / "RoweMacOS"
LABEL = "DesignSystem/RoweMacIconLabel.swift"

def read(path):
    return (MAC / path).read_text(encoding="utf-8")

class IconPackWiringTests(unittest.TestCase):
    def test_all_app_owned_glyphs_use_pack_aware_components(self):
        # Only the centralized label fallback / retained SF lock appearance
        # may make raw system Images. Native menus need real Label + Image.
        for p in MAC.rglob("*.swift"):
            if p == MAC / LABEL:
                continue
            if p == MAC / "Views/Connections/ConnectionsView.swift":
                # Preserve the released credential-management screen exactly.
                data = p.read_bytes()
                self.assertEqual(hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest(), "688fa85be3435687ada1de6275f103ab9a337f52")
                continue
            with self.subTest(path=p.relative_to(MAC)):
                source = p.read_text(encoding="utf-8")
                self.assertNotRegex(source, r"\b(?:NS)?Image\s*\(\s*(?:systemName|systemSymbolName)\s*:")
                self.assertNotRegex(source, r"\b(?:Label|Button)\s*\([^{}\n]*?\bsystemImage\s*:")
        label = read(LABEL)
        self.assertIn("Label { title } icon: { image }", label)
        self.assertIn("RoweIconRenderer.nsImage(systemName: systemName, size: size, pack: pack)", label)
        self.assertIn("return Image(systemName: systemName)", label)

    def test_existing_native_lock_appearance_is_unchanged_for_sf_users(self):
        wrapper = read(LABEL)
        self.assertIn("if pack == .sfSymbols {", wrapper)
        self.assertIn("Image(systemName: name)", wrapper)
        self.assertIn(".font(.system(size: size, weight: .semibold))", wrapper)
        self.assertIn("reduceMotion ? .identity : .symbolEffect(.replace)", wrapper)
        self.assertIn("size: 24, reduceMotion: macMotionReduced", read("Views/Auth/PinLockSheet.swift"))
        self.assertIn("size: 13.5, reduceMotion: reduceMotion", read("Views/Editor/DocumentEditorView.swift"))

    def test_default_scene_and_standalone_hud_observe_preferences(self):
        for p in ("App/RoweApp.swift", "Views/Focus/FocusNudgeHUDController.swift"):
            with self.subTest(path=p):
                source = read(p)
                for setting, field in (("roweIconPack", "iconPack"), ("roweAppReduceMotion", "reduceAnimations")):
                    self.assertIn(r".environment(\." + setting + ", store.settings." + field + ")", source)

    def test_detached_editor_rows_update_without_rebuilding_the_entire_scroll_view(self):
        source = read("Views/Editor/DocumentEditorView.swift")
        for key, environment in (("iconPack", "roweIconPack"), ("reduceMotion", "roweAppReduceMotion")):
            self.assertIn("h.combine(" + key + ")", source)
            self.assertIn(r".environment(\." + environment + ", " + key + ")", source)
        # A pack change belongs to each mounted row's signature, not the
        # scroll restoration identity, which would discard measured heights.
        style = re.search(r'let styleKey = ([^\n]+)', source).group(1)
        self.assertNotIn("iconPack", style)
        self.assertNotIn("reduceMotion", style)

    def test_nested_scroll_host_carries_the_environment_on_create_and_update(self):
        block = read("Views/Editor/BlockRowView.swift")
        self.assertIn(r"content.environment(\.self, environment)", block)
        self.assertIn("NSHostingView(rootView: root(in: context))", block)
        self.assertIn("hosting.rootView = root(in: context)", block)
        self.assertIn("environment: context.environment", block)

    def test_icon_only_buttons_keep_action_names_separate_from_the_glyph(self):
        # Target the native editor lock, reusable circle action, and inspector
        # segments: a decorative icon is deliberately hidden from accessibility.
        for p, phrases in {
            "DesignSystem/GlassComponents.swift": ["helpText"],
            "Views/Editor/DocumentEditorView.swift": ["helpLabel"],
            "Views/Editor/RightInspectorView.swift": ["actionLabel"],
            "Views/Auth/PinLockSheet.swift": ['"Delete last digit"'],
            "Views/Sidebar/DocumentSidebarView.swift": ['"Previous match"', '"Next match"'],
        }.items():
            source = read(p)
            for phrase in phrases:
                with self.subTest(path=p, phrase=phrase):
                    self.assertIn(".accessibilityLabel(Text(" + phrase + "))", source)

    def test_toolbar_hover_and_committed_actions_share_one_native_button(self):
        source = read("DesignSystem/GlassComponents.swift")
        helper = read("DesignSystem/RoweMacInteractionButton.swift")
        self.assertIn("if selection != false { requestCommit() }", helper)
        self.assertIn("if now { requestCommit() } else { pulse.cancel() }", helper)
        self.assertIn("guard eligible, pack == .iconSe", helper)
        self.assertIn("hasIcon && isEnabled && !reduceMotion && !suspended && scenePhase == .active", helper)
        self.assertIn("if pack != .iconSe && !legacyHover", helper)
        self.assertIn("RoweKineticIcon(name,", helper)
        self.assertIn("glyph(systemImage, size: iconSize, legacySize: 15)", source)
        self.assertIn("glyph(systemImage, size: 12)", source)
        self.assertNotIn("onTapGesture", helper)
        self.assertNotIn("simultaneousGesture", helper)

    def test_settings_describes_only_shipped_packs(self):
        source = read("Views/Settings/SettingsView.swift")
        self.assertIn("iconSe, MingCute Fill, or SF Symbols", source)
        self.assertNotRegex(source, r"MingCute \((Line|Duotone)|flat Pastel icons")

if __name__ == "__main__":
    unittest.main()
