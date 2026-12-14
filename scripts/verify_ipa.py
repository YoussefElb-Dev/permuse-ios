"""Offline IPA validation, including the actual Mach-O header (not just the plist)."""
import argparse
import hashlib
from pathlib import Path
import plistlib
import stat
import struct
import zipfile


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
        expected = {'UIDeviceFamily': [1], 'CFBundleShortVersionString': '1.7.0', 'CFBundleVersion': '8'}
        for key, value in expected.items():
            assert plist.get(key) == value, f'{key}: expected {value!r}, got {plist.get(key)!r}'
        assert int(plist['DTSDKName'].removeprefix('iphoneos').split('.')[0]) >= 26, 'release requires the Liquid Glass SDK'
        for usage in ('NSLocationWhenInUseUsageDescription', 'NSCameraUsageDescription', 'NSMicrophoneUsageDescription',
                      'NSSpeechRecognitionUsageDescription', 'NSCalendarsFullAccessUsageDescription', 'NSRemindersFullAccessUsageDescription'):
            assert isinstance(plist.get(usage), str) and plist[usage].strip(), 'missing purpose string: ' + usage
        assert 'location' not in plist.get('UIBackgroundModes', []) and 'NSLocationAlwaysAndWhenInUseUsageDescription' not in plist
        ext = prefix + 'PlugIns/PermuseShare.appex/'
        extension = plistlib.loads(archive.read(ext + 'Info.plist'))
        assert extension['NSExtension']['NSExtensionPointIdentifier'] == 'com.apple.share-services' and extension['CFBundleVersion'] == plist['CFBundleVersion']
        assert ext + extension['CFBundleExecutable'] in members
        binary_path = prefix + plist['CFBundleExecutable']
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
        assert prefix + 'Assets.car' in members and prefix + 'PrivacyInfo.xcprivacy' in members
        return plist

if __name__ == '__main__':
    parser = argparse.ArgumentParser(); parser.add_argument('ipa', type=Path); args = parser.parse_args()
    info = inspect(args.ipa)
    print(f"{info['CFBundleIdentifier']} {info['CFBundleShortVersionString']} ({info['CFBundleVersion']}); arm64 iPhoneOS, unsigned, minimum iOS {info['MinimumOSVersion']}")
    print(f"SHA-256 {hashlib.sha256(args.ipa.read_bytes()).hexdigest()}  {args.ipa.name} ({args.ipa.stat().st_size:,} bytes)")
