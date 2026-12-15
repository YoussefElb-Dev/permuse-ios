"""Local smoke checks; no Apple services, signing assets, Xcode or network."""
from copy import deepcopy
from datetime import datetime
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest

from signed_export import APP_ID, GROUP, GROUP_KEY, check_identity
from verify_ipa import release_version


ROOT = Path(__file__).resolve().parents[1]
TEAM = 'TEST123456'


class Packaging(unittest.TestCase):
    def test_export_plist(self):
        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / 'options.plist'
            subprocess.run([sys.executable, ROOT / 'scripts/signed_export.py', 'options', TEAM, out], check=True)
            options = plistlib.loads(out.read_bytes())
            self.assertEqual((options['method'], options['destination'], options['teamID'], options['signingStyle']),
                             ('app-store-connect', 'export', TEAM, 'automatic'))
            self.assertIs(options['manageAppVersionAndBuildNumber'], False)

    def test_share_identity(self):
        identifier = APP_ID + '.share'
        signed = {'application-identifier': 'LEGACY1234.' + identifier,
                  'com.apple.developer.team-identifier': TEAM, GROUP_KEY: [GROUP]}
        profile = dict(TeamIdentifier=[TEAM], ApplicationIdentifierPrefix=['LEGACY1234'],
                       Entitlements=deepcopy(signed), ExpirationDate=datetime(2099, 1, 1))
        check_identity(TEAM, identifier, signed, profile)
        for bad in (dict(profile, ProvisionedDevices=['device']), dict(profile, TeamIdentifier=['OTHER']),
                    dict(profile, Entitlements=dict(signed, **{GROUP_KEY: ['group.other']})),
                    dict(profile, Entitlements=dict(signed, **{'application-identifier': 'LEGACY1234.' + APP_ID})),
                    dict(profile, ExpirationDate=datetime(2000, 1, 1))):
            with self.assertRaises(ValueError):
                check_identity(TEAM, identifier, signed, bad)
        with self.assertRaises(ValueError):
            check_identity(TEAM, identifier, dict(signed, **{GROUP_KEY: []}), profile)

    def test_both_targets_use_runtime_group_and_shared_version(self):
        spec = (ROOT / 'project.yml').read_text()
        self.assertEqual(spec.count('CODE_SIGN_ENTITLEMENTS: Shared/Permuse.entitlements'), 2)
        self.assertEqual(plistlib.loads((ROOT / 'Shared/Permuse.entitlements').read_bytes())[GROUP_KEY], [GROUP])
        self.assertIn('"' + GROUP + '"', (ROOT / 'Shared/SharedInbox.swift').read_text(encoding='utf-8'))
        self.assertEqual(spec.count('CFBundleVersion: $(CURRENT_PROJECT_VERSION)'), 2)
        self.assertEqual(spec.count('CFBundleShortVersionString: $(MARKETING_VERSION)'), 2)
        self.assertEqual(len(release_version()), 2)

    def test_unsigned_and_signed_refuse_dirty_tree_before_build(self):
        bash = shutil.which('bash')
        if os.name == 'nt':
            bash = Path(shutil.which('git')).parents[1] / 'bin/bash.exe'
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            shutil.copytree(ROOT / 'scripts', root / 'scripts')
            subprocess.run(['git', 'init', '-q'], cwd=root, check=True)
            subprocess.run(['git', '-c', 'user.email=smoke@example.invalid', '-c', 'user.name=Smoke',
                            '-c', 'commit.gpgsign=false', 'commit', '-qm', 'fixture', '--allow-empty'], cwd=root, check=True)
            for args, code, message in [(['package-signed.sh'], 2, 'Usage:'),
                                        (['package-signed.sh', '--team-id', 'invalid'], 2, 'Usage:'),
                                        (['package-signed.sh', '--team-id', TEAM], 1, 'clean checkout'),
                                        (['package.sh'], 1, 'clean checkout')]:
                result = subprocess.run([bash, 'scripts/' + args[0], *args[1:]], cwd=root, capture_output=True, text=True)
                self.assertEqual(result.returncode, code, result.stderr)
                self.assertIn(message, result.stderr)


if __name__ == '__main__':
    unittest.main()
