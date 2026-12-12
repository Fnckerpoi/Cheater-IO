"""Verify the release input before building for iOS 1.0.30 (523)."""
import argparse
import hashlib
import json
import plistlib
from pathlib import Path
from zipfile import ZipFile


RELEASE = Path(__file__).resolve().parents[2] / 'official-apps/ios/1.0.30'


def digest(file):
    sha = hashlib.sha256()
    for block in iter(lambda: file.read(1024 * 1024), b''):
        sha.update(block)
    return sha.hexdigest()


def verify(ipa, audit):
    with ipa.open('rb') as source:
        if digest(source) != audit['archive']['sha256']:
            raise ValueError('IPA SHA-256 mismatch')
        source.seek(0)
        with ZipFile(source) as archive:
            root = 'Payload/Runner.app/'
            info = plistlib.loads(archive.read(root + 'Info.plist'))
            for key, expected in [('CFBundleIdentifier', audit['bundleID']),
                                  ('CFBundleShortVersionString', audit['version']),
                                  ('CFBundleVersion', audit['build'])]:
                if info.get(key) != expected:
                    raise ValueError(f'{key} mismatch')
            for member, key in [('Runner', 'runnerSHA256'),
                                ('Frameworks/App.framework/App', 'appFrameworkSHA256')]:
                with archive.open(root + member) as file:
                    if digest(file) != audit[key]:
                        raise ValueError(f'{member} SHA-256 mismatch')


if __name__ == '__main__':
    audit = json.loads((RELEASE / 'audit.json').read_text())
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ipa', type=Path, nargs='?', default=RELEASE / audit['archive']['name'])
    args = parser.parse_args()
    verify(args.ipa, audit)
    print(f"Verified {audit['bundleID']} {audit['version']} ({audit['build']}), IPA, Runner and App.framework")
