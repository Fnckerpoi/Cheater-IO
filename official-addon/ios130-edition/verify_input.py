"""Verify an audited 1.0.30 (523) or 1.1.1 (586) IPA without extracting files."""
import argparse
import hashlib
import json
import plistlib
import struct
from pathlib import Path
from zipfile import ZipFile


RELEASES = Path(__file__).resolve().parents[2] / 'official-apps/ios'
AUDITS = [json.loads((RELEASES / version / 'audit.json').read_text(encoding='utf-8'))
          for version in ('1.0.30', '1.1.1')]
# The original 523 audit pins App.framework by SHA only.
AUDITS[0]['appFrameworkUUID'] = '4f21b0b67f983f6486ac3532f757ab79'


def digest(file):
    sha = hashlib.sha256()
    for block in iter(lambda: file.read(1024 * 1024), b''):
        sha.update(block)
    return sha.hexdigest()


def image_uuid(file, member):
    header = file.read(32)
    magic, cpu, _, _, count, size = struct.unpack_from('<6I', header)
    if magic != 0xfeedfacf or cpu != 0x100000c or count > 1024 or size > 1024 * 1024:
        raise ValueError(f'{member} expected thin arm64 Mach-O')
    commands = file.read(size)
    offset, uuids, cryptids = 0, [], []
    for _ in range(count):
        cmd, length = struct.unpack_from('<II', commands, offset)
        if length < 8 or length % 8 or offset + length > len(commands):
            raise ValueError(f'{member} invalid load command')
        if cmd == 0x1b and length == 24:  # LC_UUID
            uuids.append(commands[offset+8:offset+24].hex())
        if cmd in (0x21, 0x2c) and length >= 20:  # LC_ENCRYPTION_INFO[_64]
            cryptids.append(struct.unpack_from('<I', commands, offset + 16)[0])
        offset += length
    if offset != size or len(uuids) != 1 or cryptids != [0]:
        raise ValueError(f'{member} requires a UUID and an explicit unencrypted marker')
    return uuids[0]


def verify(ipa):
    with ipa.open('rb') as source:
        sha = digest(source)
        audit = next((a for a in AUDITS if a['archive']['sha256'] == sha), None)
        if audit is None:
            raise ValueError('IPA SHA-256 mismatch')
        if source.tell() != audit['archive']['bytes']:
            raise ValueError('IPA size mismatch')
        source.seek(0)
        with ZipFile(source) as archive:
            root = 'Payload/Runner.app/'
            info = plistlib.loads(archive.read(root + 'Info.plist'))
            for key, expected in [('CFBundleIdentifier', audit['bundleID']),
                                  ('CFBundleExecutable', 'Runner'),
                                  ('CFBundleShortVersionString', audit['version']),
                                  ('CFBundleVersion', audit['build'])]:
                if info.get(key) != expected:
                    raise ValueError(f'{key} mismatch')
            for member, key in [('Runner', 'runner'),
                                ('Frameworks/App.framework/App', 'appFramework')]:
                with archive.open(root + member) as file:
                    if digest(file) != audit[key + 'SHA256']:
                        raise ValueError(f'{member} SHA-256 mismatch')
                with archive.open(root + member) as file:
                    uuid = image_uuid(file, member)
                if uuid != audit[key + 'UUID']:
                    raise ValueError(f'{member} UUID mismatch')
    return audit


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    default = RELEASES / AUDITS[0]['version'] / AUDITS[0]['archive']['name']
    parser.add_argument('ipa', type=Path, nargs='?', default=default)
    parser.add_argument('--json', action='store_true', help='print the matching audit after verification')
    args = parser.parse_args()
    audit = verify(args.ipa)
    if args.json:
        print(json.dumps(audit))
    else:
        print(f"Verified {audit['bundleID']} {audit['version']} ({audit['build']}), IPA, Runner and App.framework")
