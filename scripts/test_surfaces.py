"""Fast contracts for integrations that need an Apple SDK at runtime."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]


def source(path):
    file = ROOT / path
    return file.read_text(encoding='utf-8') if file.exists() else ''


class Surfaces(unittest.TestCase):
    def test_embedded_and_packaged(self):
        spec = source('project.yml')
        self.assertIn('- target: PermuseWidgets', spec)
        self.assertEqual(spec.count('Shared/WidgetContract.swift'), 2)
        for field in ('NSSupportsLiveActivities: true', 'CFBundleURLSchemes: [permuse]',
                      'com.apple.widgetkit-extension', 'app.permuse.iphone.widgets'):
            self.assertIn(field, spec)
        for path in ('scripts/package.sh', 'scripts/verify_ipa.py', 'scripts/signed_export.py'):
            self.assertIn('PermuseWidgets', source(path), path)

    def test_themes_and_both_docks(self):
        appearance = source('Permuse/Appearance.swift')
        for control in ('OLED', 'Warm light', 'Sepia', 'ColorPicker', 'Slider', 'AppearancePanel', 'TabLayout'):
            self.assertIn(control, appearance)
        app = source('Permuse/PermuseApp.swift')
        self.assertNotIn('preferredColorScheme(.dark)', app)
        self.assertIn('ForEach(tabs', app)
        self.assertIn('tabs.map', app)
        self.assertIn('glassStrength', source('Permuse/Design.swift'))

    def test_privacy_boundary(self):
        shared = source('Shared/WidgetContract.swift')
        widgets = source('WidgetExtension/PermuseWidgets.swift')
        for token in ('favorite', 'recent', 'prompt', 'voice', 'camera', 'temporary'):
            self.assertIn(token, shared)
        for token in ('UserDefaults', 'ChatThread', 'Keychain', 'APIKey', 'ShelfDisk', 'SharedInbox'):
            self.assertNotIn(token, widgets + shared)
        for token in ('DynamicIsland', 'ActivityConfiguration', '.accessoryCircular', '.accessoryRectangular', '.systemMedium'):
            self.assertIn(token, widgets)
        app = source('Permuse/PermuseApp.swift')
        self.assertIn('.onOpenURL', app)
        self.assertIn('WorkspaceSurfaces', app)
        route = source('Permuse/WorkspaceSurfaces.swift')
        self.assertIn('requestOpen', route)
        self.assertIn('requestNewChat', route)
        self.assertNotIn('.send(', route)

    def test_activity_lifecycle(self):
        live = source('Permuse/LiveStatus.swift')
        for token in ('ActivityAuthorizationInfo', 'staleDate:', 'dismissalPolicy: .immediate',
                      'ephemeral', 'protectedProjects', 'working', 'lockLibrary'):
            self.assertIn(token, live)
        self.assertIn('session.turns.phase', source('Permuse/LiveVoiceView.swift'))
        for path in ('LiveVoiceView', 'ImageStudioView'):
            self.assertIn('liveStatus', source('Permuse/' + path + '.swift'))


if __name__ == '__main__':
    unittest.main()
