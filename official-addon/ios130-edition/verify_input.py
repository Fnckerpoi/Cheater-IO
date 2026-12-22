"""Verify an audited 523, 586 or read-only 609 IPA without extracting files."""
import argparse
import hashlib
import json
import plistlib
import struct
from pathlib import Path
from zipfile import ZipFile


RELEASES = Path(__file__).resolve().parents[2] / 'official-apps/ios'


def load_audit(version):
    audit = json.loads((RELEASES / version / 'audit.json').read_text(encoding='utf-8'))
    if version == '1.0.30':
        # The original 523 audit pins App.framework by SHA only.
        audit['appFrameworkUUID'] = '4f21b0b67f983f6486ac3532f757ab79'
    return audit


def digest(file):
    sha = hashlib.sha256()
    for block in iter(lambda: file.read(1024 * 1024), b''):
        sha.update(block)
    return sha.hexdigest()


def image_uuid(file, member, *, require_signature_data=False):
    header = file.read(32)
    magic, cpu, _, _, count, size = struct.unpack_from('<6I', header)
    if magic != 0xfeedfacf or cpu != 0x100000c or count > 1024 or size > 1024 * 1024:
        raise ValueError(f'{member} expected thin arm64 Mach-O')
    commands = file.read(size)
    offset, uuids, cryptids = 0, [], []
    signatures = 0
    for _ in range(count):
        cmd, length = struct.unpack_from('<II', commands, offset)
        if length < 8 or length % 8 or offset + length > len(commands):
            raise ValueError(f'{member} invalid load command')
        if cmd == 0x1d and length == 16:  # LC_CODE_SIGNATURE, presence only
            signatures += 1
        if cmd == 0x1b and length == 24:  # LC_UUID
            uuids.append(commands[offset+8:offset+24].hex())
        if cmd in (0x21, 0x2c) and length >= 20:  # LC_ENCRYPTION_INFO[_64]
            cryptids.append(struct.unpack_from('<I', commands, offset + 16)[0])
        offset += length
    if offset != size or len(uuids) != 1 or cryptids != [0]:
        raise ValueError(f'{member} requires a UUID and an explicit unencrypted marker')
    if require_signature_data and signatures != 1:
        raise ValueError(f'{member} expected original signature data')
    return uuids[0]


def verify(ipa, *, versions=('1.1.5', '1.1.1', '1.0.30')):
    with ipa.open('rb') as source:
        sha = digest(source)
        audit = next((a for a in map(load_audit, versions) if a['archive']['sha256'] == sha), None)
        if audit is None:
            raise ValueError('IPA SHA-256 mismatch')
        if source.tell() != audit['archive']['bytes']:
            raise ValueError('IPA size mismatch')
        source.seek(0)
        with ZipFile(source) as archive:
            root = 'Payload/Runner.app/'
            info = plistlib.loads(archive.read(root + 'Info.plist'))
            if audit.get('readOnly'):
                if (info.get('MinimumOSVersion') != audit['minimumOSVersion'] or
                        info.get('UIDeviceFamily') != audit['deviceFamily'] or
                        info.get('UIRequiredDeviceCapabilities') != audit['requiredCapabilities']):
                    raise ValueError('Device requirements mismatch')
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


def standard609(ipa, stock):
    audit = verify(ipa, versions=('1.1.5',))
    if audit.get('readOnly') is not True or audit['build'] != '609':
        raise ValueError('Expected read-only 609 source')
    with stock.open('rb') as source:
        firmware_sha = digest(source)
    if firmware_sha != '329f84036737fbb76c21f9837bb9c01fc550f7ad185039ce97271fc02a1468d5':
        raise ValueError('Expected stock Strix OS 1.0.8.22')
    images = set()
    with ZipFile(ipa) as archive:
        for item in archive.infolist():
            if item.is_dir():
                continue
            with archive.open(item) as stream:
                if stream.read(4) != bytes.fromhex('cffaedfe'):
                    continue
            with archive.open(item) as stream:
                images.add(image_uuid(stream, item.filename, require_signature_data=True))
    if len(images) != 108:
        raise ValueError('Unexpected 609 image inventory')
    return dict(audit, machOImages=len(images), codeSignaturesRemaining=len(images),
                encryptedMachOImages=0, stockSHA256=firmware_sha)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('ipa', type=Path, nargs='?')
    parser.add_argument('--json', action='store_true', help='print the matching audit after verification')
    parser.add_argument('--stock609', type=Path, help='verify all 609 images and the reference stock ZIP')
    args = parser.parse_args()
    if args.ipa is None:
        args.ipa = RELEASES / '1.0.30' / load_audit('1.0.30')['archive']['name']
    audit = standard609(args.ipa, args.stock609) if args.stock609 else verify(args.ipa)
    if args.json:
        print(json.dumps(audit))
    else:
        scope = ' (read-only)' if audit.get('readOnly') else ''
        print(f"Verified {audit['bundleID']} {audit['version']} ({audit['build']}), IPA, Runner and App.framework{scope}")
