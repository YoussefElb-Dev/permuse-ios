"""Offline IPA validation, including the actual Mach-O header (not just the plist)."""
import argparse
import hashlib
from pathlib import Path
import plistlib
import re
import stat
import struct
import zipfile


def release_version():
    # This XcodeGen spec keeps one quoted, literal value for each setting.
    spec = (Path(__file__).resolve().parents[1] / 'project.yml').read_text(encoding='utf-8')
    values = []
    for key in ('MARKETING_VERSION', 'CURRENT_PROJECT_VERSION'):
        matches = re.findall(r'^ +' + key + r': "([0-9]+(?:\.[0-9]+)*)" *$', spec, re.MULTILINE)
        if len(matches) != 1:
            raise ValueError(f'expected one literal {key} in project.yml')
        values.append(matches[0])
    return tuple(values)


def check_binary(archive, binary_path):
    mode = archive.getinfo(binary_path).external_attr >> 16
    assert mode & stat.S_IXUSR, 'executable bit not preserved'
    binary = archive.read(binary_path)
    magic, cpu, _, kind, ncmds, szcmd, _, _ = struct.unpack_from('<8I', binary)
    assert (magic, cpu, kind) == (0xFEEDFACF, 0x0100000C, 2), 'expected thin arm64 executable'
    end = 32 + szcmd; pos = 32; platforms = []
    assert end <= len(binary)
    for _ in range(ncmds):
        cmd, length = struct.unpack_from('<II', binary, pos)
        assert length >= 8 and pos + length <= end
        assert cmd != 0x1d, 'unexpected LC_CODE_SIGNATURE'
        if cmd == 0x32: platforms.append(struct.unpack_from('<I', binary, pos + 8)[0])
        pos += length
    assert pos == end and platforms == [2], 'not a device iOS Mach-O (expected LC_BUILD_VERSION platform 2)'


def inspect(path):
    with zipfile.ZipFile(path) as archive:
        members = archive.namelist()
        assert archive.testzip() is None, "invalid ZIP CRC"
        assert len(set(members)) == len(members), "duplicate paths"
        prefix = 'Payload/Permuse.app/'
        assert all(n == 'Payload/' or n.startswith(prefix) for n in members), 'invalid IPA layout'
        assert not any('..' in n.split('/') or '\\' in n for n in members)
        assert not any('_CodeSignature' in n or n.endswith('.mobileprovision') for n in members)
        plist = plistlib.loads(archive.read(prefix + 'Info.plist'))
        assert plist['CFBundlePackageType'] == 'APPL' and plist['CFBundleIdentifier'] == 'app.permuse.iphone'
        assert plist['CFBundleSupportedPlatforms'] == ['iPhoneOS'] and plist['MinimumOSVersion'] == '17.0'
        version, build = release_version()
        expected = {'UIDeviceFamily': [1], 'CFBundleShortVersionString': version, 'CFBundleVersion': build}
        for key, value in expected.items():
            assert plist.get(key) == value, f'{key}: expected {value!r}, got {plist.get(key)!r}'
        assert int(plist['DTSDKName'].removeprefix('iphoneos').split('.')[0]) >= 26, 'release requires the Liquid Glass SDK'
        for usage in ('NSLocationWhenInUseUsageDescription', 'NSCameraUsageDescription', 'NSMicrophoneUsageDescription',
                      'NSSpeechRecognitionUsageDescription', 'NSCalendarsFullAccessUsageDescription', 'NSRemindersFullAccessUsageDescription'):
            assert isinstance(plist.get(usage), str) and plist[usage].strip(), 'missing purpose string: ' + usage
        assert 'location' not in plist.get('UIBackgroundModes', []) and 'NSLocationAlwaysAndWhenInUseUsageDescription' not in plist
        assert plist.get('NSSupportsLiveActivities') is True
        assert any('permuse' in item.get('CFBundleURLSchemes', []) for item in plist.get('CFBundleURLTypes', []))
        for name, suffix, point in [('PermuseShare', 'share', 'com.apple.share-services'),
                                    ('PermuseWidgets', 'widgets', 'com.apple.widgetkit-extension')]:
            ext = prefix + 'PlugIns/' + name + '.appex/'
            extension = plistlib.loads(archive.read(ext + 'Info.plist'))
            assert extension['NSExtension']['NSExtensionPointIdentifier'] == point
            assert extension['CFBundleIdentifier'] == 'app.permuse.iphone.' + suffix
            assert extension['CFBundleExecutable'] == name
            assert (extension['CFBundleShortVersionString'], extension['CFBundleVersion']) == (version, build)
            check_binary(archive, ext + name)
        check_binary(archive, prefix + plist['CFBundleExecutable'])
        assert prefix + 'Assets.car' in members and prefix + 'PrivacyInfo.xcprivacy' in members
        return plist

if __name__ == '__main__':
    parser = argparse.ArgumentParser(); parser.add_argument('ipa', type=Path); args = parser.parse_args()
    info = inspect(args.ipa)
    print(f"{info['CFBundleIdentifier']} {info['CFBundleShortVersionString']} ({info['CFBundleVersion']}); arm64 iPhoneOS, unsigned, minimum iOS {info['MinimumOSVersion']}")
    print(f"SHA-256 {hashlib.sha256(args.ipa.read_bytes()).hexdigest()}  {args.ipa.name} ({args.ipa.stat().st_size:,} bytes)")
