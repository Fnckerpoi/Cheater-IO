"""Private preparation derivative. Preserve every audited member except two URL strings.

Requires the ordinary package's existing allowlist audit first. Never signs,
installs, alters firmware, reads credentials or starts an OTA operation.
"""
import hashlib
import json
import pathlib
import re
import subprocess
import sys
import zipfile

ORIGINAL = '78214ba0e1057871315da1cee17d860415c8b913521e59afc2748e45ead64c6c'
PATCHED = '851e0c59babc656e4eb4f47e00f3947605c3ddba530eeef4b65e7942e2898541'
NATIVE = 'lib/arm64-v8a/libapp.so'
MARKER = 'assets/turboio/official-ota-preparation.txt'
VALUE = b'ANDROID-105-OFFICIAL-OTA-PREPARE-01\n'
SLOTS = [(0x86e1f5, b'/xrlauncherapi/v1/signApi/gray/upgrade', b'http://127.0.0.1:18794/g/xxxxxxxA78p2M'),
         (0xd95b8, b'/xrlauncherhwapi/v1/signApi/gray/upgrade', b'http://127.0.0.1:18794/g/xxxxxxxxxxCCXhB')]
root = pathlib.Path(__file__).resolve().parent


def digest(data):
    return hashlib.sha256(data).hexdigest()


def native_profile(source):
    source_sha = digest(source.read_bytes())
    profiles = json.loads((root/'native-source-profiles.json').read_text(encoding='utf-8'))
    matches = [p for p in profiles if p['hostSha256'] == source_sha]
    if len(matches) != 1:
        raise ValueError('Unsupported host APK SHA256')
    return matches[0]


def string_hash(data):
    h = 0
    for c in data:
        h = ((h+c)*1025) & 0xffffffff
        h ^= h >> 6
    h = (h*9) & 0xffffffff
    h ^= h >> 11
    h = (h*32769) & 0xffffffff
    return (h & 0x3fffffff) or 1


def patch_native(before, profile):
    if digest(before) != profile['sha256']:
        raise ValueError('Native library SHA256 does not match host profile')
    expected = bytearray(before)
    for slot in profile['slots']:
        offset = slot['offset']
        old, replacement = (slot[k].encode('ascii') for k in ('text', 'replacement'))
        if len(old) != len(replacement) or string_hash(old) != string_hash(replacement) or before.find(old) != offset or before.find(old, offset+1) != -1:
            raise ValueError('Serialized URL position, uniqueness or size mismatch')
        if before[offset-1] != 128+len(old)*2:
            raise ValueError('Serialized URL length/CID mismatch')
        expected[offset:offset+len(old)] = replacement
    return bytes(expected)


def check_zip(archive):
    names = archive.namelist()
    if len(names) != len(set(names)) or archive.testzip() is not None:
        raise ValueError('Duplicate entries or corrupt ZIP')
    return names


def audit_prepared(base, prepared, new, marker, value):
    with zipfile.ZipFile(base) as z, zipfile.ZipFile(prepared) as d:
        before, after = check_zip(z), check_zip(d)
        if after != before+[marker] or d.read(marker) != value:
            raise ValueError('Prepared member order, allowlist or marker mismatch')
        if d.read(NATIVE) != new:
            raise ValueError('Prepared native mismatch')
        for name in before:
            if name != NATIVE and z.read(name) != d.read(name):
                raise ValueError('Non-native payload changed: '+name)


def audited_hook_slots(original, base, receipt):
    report = json.loads(receipt.read_text(encoding='utf-8'))
    checks = report.get('checks', {})
    slots = report.get('hookDex')
    if (report.get('sourceSha256') != digest(original.read_bytes()) or
            report.get('outputSha256') != digest(base.read_bytes()) or
            not all(checks.get(key) is True for key in ('admission', 'hostAbi', 'hookPlan', 'verifyApk')) or
            not isinstance(slots, list) or not slots or
            any(not isinstance(slot, str) or not re.fullmatch(r'classes(?:[2-9]|[1-9][0-9]+)?\.dex', slot) for slot in slots) or
            len(slots) != len(set(slots))):
        raise ValueError('Invalid or mismatched base audit receipt')
    return slots


def prepare(original, base, patched_lib, out, guarded=False, node='node', hook_slots=None, auto=False):
    import os
    import tempfile
    receipt = out.with_suffix('.audit.json')
    inputs = {p.resolve() for p in (original, base, patched_lib) if p is not None}
    if out.exists() or receipt.exists() or out.resolve() in inputs or receipt.resolve() in inputs:
        raise ValueError('Refuse to overwrite an existing artifact or an input')
    admission = subprocess.run([node, str(root/'admit-tmig1.mjs'), str(original)], check=True, capture_output=True, text=True)
    admitted = json.loads(admission.stdout)
    profile = native_profile(original)
    if any(admitted[k] != profile[k] for k in ('version', 'code', 'adapterId')) or admitted['sha256'] != profile['hostSha256']:
        raise ValueError('Host admission/native contract mismatch')
    hook_args = [arg for slot in (hook_slots or []) for arg in ('--hook-dex', slot)]
    subprocess.run([sys.executable, str(root/'verify_apk.py'), str(original), str(base), '--public-assets', *hook_args], check=True, env={**os.environ, 'PYTHONUTF8':'1'})
    new = None if auto else patched_lib.read_bytes()
    marker = 'assets/turboio/official-ota-'+('guarded.txt' if guarded else 'preparation.txt')
    value = ('ANDROID-'+profile['version'].replace('.', '')+'-OFFICIAL-OTA-'+('GUARD-02' if guarded else 'PREPARE-01')+'\n').encode('ascii')
    with zipfile.ZipFile(original) as source, zipfile.ZipFile(base) as z:
        check_zip(source)
        names = check_zip(z)
        before = z.read(NATIVE)
        if source.read(NATIVE) != before:
            raise ValueError('Native is not the exact allowed two-slot replacement')
        if not auto and patch_native(before, profile) != new:
            raise ValueError('Native is not the exact allowed two-slot replacement')
        if auto:
            new = patch_native(before, profile)
        if any(n in names for n in ('assets/turboio/official-ota-preparation.txt', 'assets/turboio/official-ota-guarded.txt')):
            raise ValueError('Already prepared/guarded input')
        with tempfile.TemporaryDirectory(prefix='.prepare-', dir=out.parent) as folder:
            candidate = pathlib.Path(folder)/'candidate.apk'
            with zipfile.ZipFile(candidate, 'x') as dest:
                for info in z.infolist():
                    dest.writestr(info, new if info.filename == NATIVE else z.read(info))
                dest.writestr(marker, value)
            audit_prepared(base, candidate, patch_native(before, profile), marker, value)
            report = {'profile':admitted, 'mode':'OFFICIAL-OTA-GUARD-02' if guarded else 'OFFICIAL-OTA-PREPARE-01',
                      'sourceSha256':digest(original.read_bytes()), 'baseSha256':digest(base.read_bytes()),
                      'sha256':digest(candidate.read_bytes()), 'modifiedLibrary':NATIVE,
                      'originalLibrarySHA256':profile['sha256'], 'librarySHA256':digest(new),
                      'changesOnlyTwoSerializedURLs':True, 'allOtherPayloadsByteIdentical':True,
                      'marker':marker, 'upgradeSendingEnabled':False, 'oneTimeAuthorizationAvailable':bool(guarded),
                      'installed':False, 'deviceValidated':False}
            if auto:
                report['auto'] = True
            staged_receipt = pathlib.Path(folder)/'receipt.json'
            staged_receipt.write_text(json.dumps(report, indent=2)+'\n', encoding='utf-8')
            created = False
            try:
                os.link(staged_receipt, receipt)
                created = True
                os.link(candidate, out)
            except BaseException:
                if created:
                    receipt.unlink()
                raise
    return report


if __name__ == '__main__':
    arguments = sys.argv[1:]
    guarded = bool(arguments and arguments[0] == '--guarded')
    if guarded:
        arguments = arguments[1:]
    auto = '--auto' in arguments
    if auto:
        arguments = [arg for arg in arguments if arg != '--auto']
        if not guarded:
            raise SystemExit('--auto requires --guarded')
        if '--patch-slots' in arguments:
            raise SystemExit('--auto cannot be combined with --patch-slots')
    receipt_path = None
    if '--receipt' in arguments:
        at = arguments.index('--receipt')
        if at + 1 >= len(arguments):
            raise SystemExit('--receipt needs a package-report path')
        receipt_path = pathlib.Path(arguments[at + 1])
        del arguments[at:at + 2]
    if auto:
        if len(arguments) not in (3, 4):
            raise SystemExit('Expected --auto source base output [node] [--receipt package-report.json]')
        original, base, out = map(pathlib.Path, arguments[:3])
        library = None
    else:
        if len(arguments) not in (4, 5):
            raise SystemExit('Expected [--guarded] source base patched-lib output [node] [--receipt package-report.json]')
        original, base, library, out = map(pathlib.Path, arguments[:4])
    slots = audited_hook_slots(original, base, receipt_path) if receipt_path else None
    print(json.dumps(prepare(original, base, library, out, guarded, arguments[4] if len(arguments) == 5 else 'node', slots, auto=auto), indent=2))
