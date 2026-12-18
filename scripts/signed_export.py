"""Generate local Xcode export options and check the final exported signatures."""
import argparse
from datetime import datetime, timezone
from pathlib import Path
import plistlib
import re
import subprocess

from verify_ipa import release_version


APP_ID = 'app.permuse.iphone'
GROUP = 'group.app.permuse.iphone'
GROUP_KEY = 'com.apple.security.application-groups'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def export_options(team):
    return dict(method='app-store-connect', destination='export', teamID=team,
                signingStyle='automatic', manageAppVersionAndBuildNumber=False)


def check_identity(team, bundle_id, signed, profile):
    allowed = profile['Entitlements']
    app_id = signed['application-identifier']
    require(app_id == allowed['application-identifier'] and
            any(app_id == prefix + '.' + bundle_id for prefix in profile['ApplicationIdentifierPrefix']),
            'profile/signature application identifier mismatch')
    require(team in profile['TeamIdentifier'] and
            signed.get('com.apple.developer.team-identifier') == team, 'wrong signing team')
    if bundle_id == APP_ID + '.widgets':
        require(not signed.get(GROUP_KEY), 'widgets must not access the inbox')
    else:
        require(signed.get(GROUP_KEY) == [GROUP] and GROUP in allowed.get(GROUP_KEY, []),
                'missing or incorrect App Group')
    require(not signed.get('get-task-allow') and not allowed.get('get-task-allow') and
            'ProvisionedDevices' not in profile and not profile.get('ProvisionsAllDevices'),
            'expected App Store distribution provisioning')
    require(profile['ExpirationDate'] > datetime.now(timezone.utc).replace(tzinfo=None), 'expired provisioning profile')


def verify(team, app):
    versions = release_version()
    for bundle, identifier in [(app / 'PlugIns/PermuseShare.appex', APP_ID + '.share'),
                               (app / 'PlugIns/PermuseWidgets.appex', APP_ID + '.widgets'), (app, APP_ID)]:
        info = plistlib.loads((bundle / 'Info.plist').read_bytes())
        require(info['CFBundleIdentifier'] == identifier and
                (info['CFBundleShortVersionString'], info['CFBundleVersion']) == versions,
                f'{bundle.name}: unexpected bundle ID or version')
        subprocess.run(['codesign', '--verify', '--deep', '--strict', str(bundle)], check=True)
        signed = plistlib.loads(subprocess.check_output(['codesign', '-d', '--entitlements', '-', str(bundle)]))
        profile = plistlib.loads(subprocess.check_output(['security', 'cms', '-D', '-i',
                                                          str(bundle / 'embedded.mobileprovision')]))
        check_identity(team, identifier, signed, profile)
        print(f'{identifier} {versions[0]} ({versions[1]}): signature, profile and entitlements checked')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['options', 'verify'])
    parser.add_argument('team')
    parser.add_argument('path', type=Path)
    args = parser.parse_args()
    if not re.fullmatch('[A-Z0-9]{10}', args.team):
        parser.error('expected a 10-character Apple Developer Team ID')
    if args.action == 'options':
        args.path.write_bytes(plistlib.dumps(export_options(args.team)))
    else:
        verify(args.team, args.path)
