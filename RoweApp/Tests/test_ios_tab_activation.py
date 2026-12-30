"""The actual iOS delegate and resource contracts. Hosted XCTest paints the control."""
import json
from pathlib import Path
import re
import struct
import unittest
import zlib

ROOT = Path(__file__).resolve().parents[1]
IOS = ROOT / 'RoweIOS'
SHELL = (IOS / 'Views/Shell/IOSRootShellView.swift').read_text()
PLAYER = (IOS / 'DesignSystem/IOSTabIconPlayback.swift').read_text()
BUNDLE = ROOT / 'RoweShared/Icons/Assets/RoweIconSe.bundle'


class TabActivationTests(unittest.TestCase):
    def test_all_real_tab_destinations_have_individual_authored_timelines(self):
        catalog = json.loads((BUNDLE / 'catalog.json').read_bytes())
        icons = re.findall(r'case \.\w+: "([^"]+)"', SHELL.split('var icon: String {', 1)[1].split('var label:', 1)[0])
        self.assertEqual(icons, ['house.fill', 'books.vertical.fill', 'pin.fill', 'checklist', 'calendar'])
        self.assertEqual((catalog['fps'], catalog['duration']), (60, 1400))
        stems = set()
        for icon in icons:
            alias = catalog['aliases'][icon.removesuffix('.fill')][0]
            _, standard, _, frames = catalog['glyphs'][alias]
            stems.add(standard)
            self.assertEqual(frames, 85)
            data = (BUNDLE / 'motion' / (standard + '.rpdf')).read_bytes()
            self.assertEqual(data[:4], b'RIS1')
            pdf = zlib.decompress(data[8:], -15)
            self.assertEqual(len(pdf), struct.unpack_from('<I', data, 4)[0])
            self.assertTrue(pdf.startswith(b'%PDF'))
            self.assertRegex(pdf, rb'/Count 85\b')
        self.assertEqual(len(stems), 5)

    def test_one_native_callback_no_restore_or_programmatic_replay(self):
        select = SHELL.split('didSelect viewController: UIViewController) {', 1)[1].split('\n        }\n', 1)[0]
        self.assertEqual(SHELL.count('iconPlayback.play('), 1)
        self.assertEqual(select.count('iconPlayback.play('), 1)
        self.assertEqual(select.count('IOSHaptics.shared.toggle()'), 1)
        self.assertEqual(select.count('IOSKeyboard.dismiss()'), 1)
        self.assertIn('if tab == parent.selectedTab', select)
        for key in ('home', 'classes', 'pinboard', 'calendar', 'events'):
            self.assertIn('parent.' + key + 'Path.removeAll()', select)
        self.assertEqual(select.count('parent.selectedTab = tab'), 1)
        self.assertRegex(SHELL, r'iconPlayback\.stop\(\)\s*uiViewController\.selectedIndex = targetIdx')
        self.assertNotIn('gesture', PLAYER.split('final class', 1)[1].lower())
        for forbidden in ('addSubview', 'subviews', 'gestureRecognizers', 'value(forKey:', 'layer.add(', 'animatedImage', 'Timer.'):
            self.assertNotIn(forbidden, PLAYER)

    def test_exact_one_shot_lifetime_all_policy_paths(self):
        self.assertEqual(PLAYER.count('CADisplayLink(target:'), 1)
        self.assertRegex(PLAYER, r'func play\([^\n]+\) \{\s*stop\(\)\s*guard allowed')
        self.assertIn('UIAccessibility.isReduceMotionEnabled', PLAYER)
        self.assertIn('UIAccessibility.reduceMotionStatusDidChangeNotification', PLAYER)
        self.assertIn('UIScene.willDeactivateNotification', PLAYER)
        self.assertIn('scene.activationState == .foregroundActive', PLAYER)
        self.assertIn('!host.tabBar.isHidden', PLAYER)
        self.assertIn('host.selectedViewController?.tabBarItem === item', PLAYER)
        self.assertIn('guard sender === link', PLAYER)
        self.assertIn('RoweIconSe.playbackFrame(elapsed: elapsed, frames: frameCount)', PLAYER)
        self.assertIn('RoweIconRenderer.tabBarSelectedFrame(', PLAYER)
        self.assertIn('link?.invalidate()', PLAYER)
        self.assertIn('NotificationCenter.default.removeObserver(token)', PLAYER)
        self.assertIn('item.selectedImage = restImage', PLAYER)
        self.assertNotIn('item.image =', PLAYER)
        self.assertIn('store.settings.iconPack == .iconSe && !store.settings.reduceAnimations', SHELL)
        self.assertIn('!artworkSuspended && !hidesTabBar && !tabArtworkObscured', SHELL)
        self.assertIn('static func dismantleUIViewController', SHELL)
        self.assertIn('if hidden { iconPlayback.stop() }', SHELL)
        self.assertIn('override func viewWillDisappear(_ animated: Bool)', SHELL)

    def test_persistent_buttons_keep_native_actions_and_use_local_epochs(self):
        search = (IOS / 'Views/Shell/IOSExpandableSearchBar.swift').read_text()
        self.assertIn('isActive: isFocused, authoredOnly: true', search)
        self.assertIn('searchText = ""', search)
        task = (IOS / 'Views/Tasks/IOSTaskEditorSheet.swift').read_text()
        editor = (IOS / 'Views/Editor/IOSDocumentEditorView.swift').read_text()
        glass = (IOS / 'DesignSystem/IOSGlassComponents.swift').read_text()
        for src, n in ((search, 1), (task, 2), (editor, 5), (glass, 2)):
            self.assertGreaterEqual(src.count('RoweIconActionButton {'), n)
            self.assertGreaterEqual(src.count('trigger: activation, authoredOnly: true)'), n)
        self.assertEqual(task.count('isPinned.toggle()'), 1)
        for offset in (-1, 1):
            self.assertEqual(editor.count(f'store.moveBlocks(in: document.id, blockIds: store.selectedBlockIds, offset: {offset})'), 1)


if __name__ == '__main__':
    unittest.main()
