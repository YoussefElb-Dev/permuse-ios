"""Create and boot a disposable iPhone; stdout contains only its simctl UDID."""
import argparse
import json
from pathlib import Path
import subprocess
import sys
from uuid import UUID


PROFILES = {'native': ('26.2', 'iPhone-17'), 'fallback': ('18.5', 'iPhone-16-Pro')}


def run(*args, capture=False, timeout=None):
    return subprocess.run(args, check=True, text=True, timeout=timeout,
                          stdout=subprocess.PIPE if capture else sys.stderr).stdout


def create(profile):
    version, model = PROFILES[profile]
    runtime = 'com.apple.CoreSimulator.SimRuntime.iOS-' + version.replace('.', '-')
    device_type = 'com.apple.CoreSimulator.SimDeviceType.' + model

    def available():
        items = json.loads(run('xcrun', 'simctl', 'list', 'runtimes', '-j', capture=True))['runtimes']
        return [item['identifier'] for item in items if item['isAvailable']]

    if runtime not in available():
        print(f'Installing the missing iOS {version} runtime.', file=sys.stderr)
        run('xcodebuild', '-downloadPlatform', 'iOS', '-buildVersion', version)
        installed = available()
        if runtime not in installed:
            raise RuntimeError(f'iOS {version} is still unavailable. Available runtimes: {installed}')

    label = f'Permuse {model.replace("-", " ")} (iOS {version})'
    device = run('xcrun', 'simctl', 'create', label, device_type, runtime, capture=True).strip()
    UUID(device)  # Do not target a name or a generic platform placeholder.
    print(f'Booting {label}: {device}', file=sys.stderr)
    try:
        run('xcrun', 'simctl', 'bootstatus', device, '-b', timeout=420)
        # Seed only the disposable simulator, never a developer's own photo library.
        assets = Path(__file__).resolve().parents[1] / 'Permuse' / 'Assets.xcassets'
        run('xcrun', 'simctl', 'addmedia', device,
            str(assets / 'Lunar.imageset' / 'Lunar.jpg'), str(assets / 'Bloom.imageset' / 'Bloom.jpg'))
    except (subprocess.SubprocessError, KeyboardInterrupt):
        subprocess.run(['xcrun', 'simctl', 'delete', device], stdout=sys.stderr, check=False)
        raise
    return device


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('profile', choices=PROFILES)
    try:
        print(create(parser.parse_args().profile))
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        sys.exit(f'Simulator setup failed: {error}')
