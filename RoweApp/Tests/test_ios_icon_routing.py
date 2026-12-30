"""iOS icon routing contracts. Run directly; no network or SDK required.
These source checks complement, not replace, the Release build and native QA.
"""
from pathlib import Path
import hashlib
import re
import unittest

IOS = Path(__file__).resolve().parents[1] / "RoweIOS"
SHELL = (IOS / "Views/Shell/IOSRootShellView.swift").read_text()
APP = (IOS / "App/RoweIOSApp.swift").read_text()
BRIDGE = (IOS / "DesignSystem/IOSGlassComponents.swift").read_text()
VIEWS = {p: p.read_text() for directory in ("App", "Views", "DesignSystem")
         for p in (IOS / directory).rglob("*.swift")}


class IOSIconRoutingTests(unittest.TestCase):
    def test_concrete_native_images_without_bypassing_pack(self):
        for file, source in VIEWS.items():
            if file == IOS / "Views/Connections/IOSConnectionsView.swift":
                # Preserve the released credential-management screen exactly.
                # Its existing native labels/buttons are outside the migration scope.
                data = file.read_bytes()
                self.assertEqual(hashlib.sha1(f"blob {len(data)}\0".encode() + data).hexdigest(), "c35be0737ab158a5112d6a53c56a590543735e07")
                continue
            with self.subTest(file=file.name):
                # Never replace native Menu or Button: bridge their label image.
                self.assertNotRegex(source, r'\b(Button|Menu|Label)\(\s*[^,\n]*,\s*systemImage:')
                if file.name != "IOSGlassComponents.swift":
                    self.assertNotRegex(source, r'\b(?:UI)?Image\s*\(\s*systemName\s*:')
        self.assertRegex(BRIDGE, r'pack == \.sfSymbols\s*\{\s*Label\s*\{ title \} icon: \{ Image\(systemName: symbol\)')
        self.assertIn('RoweIconRenderer.uiImage(systemName: symbol, size: iconSize, pack: pack)', BRIDGE)
        self.assertIn('Image(uiImage: uiImage).renderingMode(.template)', BRIDGE)
        self.assertIn('self.init(role: role, action: action)', BRIDGE)
        self.assertIn('self.init(content: content)', BRIDGE)

    def test_presentation_boundaries_observe_preferences(self):
        self.assertRegex(APP, r'\.environment\(\\\.roweIconPack, store\.settings\.iconPack\)\s*\}')
        self.assertIn('UIHostingController(rootView: IOSHostedTabPreferences(', SHELL)
        self.assertEqual(SHELL.count('UIHostingController(rootView:'), 1)
        for tab in ('home', 'classes', 'pinboard', 'calendar', 'events'):
            self.assertRegex(SHELL, r'makeTabHostingController\(\s*tab: \.' + tab + r', bridge: bridge,')
        self.assertIn('.environment(\\.roweIconPack, store.settings.iconPack)', SHELL)
        self.assertIn('.environment(\\.roweReduceAnimations, store.settings.reduceAnimations)', SHELL)
        self.assertIn('bridge.artworkSuspended || bridge.activeTab != tab', SHELL)
        self.assertIn('coord.bridge.activeTab = selectedTab', SHELL)
        self.assertIn('coord.bridge.artworkSuspended = artworkSuspended', SHELL)

    def test_native_tab_items_keep_both_states_and_names(self):
        self.assertIn('let item = UITabBarItem(title: nil, image: imgs.image, selectedImage: imgs.selectedImage)', SHELL)
        self.assertIn('item.accessibilityLabel = tab.label', SHELL)
        self.assertRegex(SHELL, r'if coord\.lastIconPack != store\.settings\.iconPack \|\| coord\.lastIconScale != displayScale\s*\{[\s\S]*?vc\.tabBarItem\.image = imgs\.image\s*vc\.tabBarItem\.selectedImage = imgs\.selectedImage')

    def test_contextual_actions_and_accessible_media_controls(self):
        for helper in ("inlineCameraIconButton", "docPhotoOverlayButton", "floatingIconButton",
                       "overlayCircleButton", "photoOverlayButton", "taskPhotoOverlayButton"):
            bodies=[body.split("private func " + helper + "(", 1)[1].split("\n    }", 1)[0]
                    for body in VIEWS.values() if "private func " + helper + "(" in body]
            self.assertEqual(len(bodies), 1, helper)
            self.assertIn('.accessibilityLabel(Text(item.title))', bodies[0], helper)
            self.assertIn('.frame(width: 44, height: 44)', bodies[0], helper)
        editor=(IOS / "Views/Editor/IOSDocumentEditorView.swift").read_text()
        for action in ('Focus cell above', 'Move row up', 'Insert row below', 'Delete row',
                       'Move column right', 'Insert column to the right', 'Delete column'):
            self.assertIn('title: "' + action + '"', editor)
        self.assertIn('.accessibilityLabel("Locked Document")', APP)

    def test_widget_keeps_its_small_extension_boundary(self):
        spec=(IOS / "project.yml").read_text().split('  RoweWidgetExtension:', 1)[1].split('  RoweDeviceActivityMonitor:', 1)[0]
        self.assertNotIn('RoweShared', spec)
        for file in (IOS / "WidgetExtension").glob("*.swift"):
            self.assertNotRegex(file.read_text(), r'\bRowe(?:IconRenderer|Icon|KineticIcon)\b')


if __name__ == "__main__":
    unittest.main()
