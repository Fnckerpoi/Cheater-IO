"""Explicit public asset allowlist, shared with packager and derivative auditor.

No directory walks: private bootstrap/config files can never be bundled here.
"""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ART = ROOT / 'android-addon/assets/art'
HOME = ROOT / 'android-addon/assets/art'
GALLERY = ROOT / 'app-gallery'

AA_PAYLOAD = 'assets/turboio/aa/aa-embedded-payload.apk'
AA_SIDECAR = 'assets/turboio/aa/payload.json'
AA_ENTRY = 'com.agentsanywhere.embedded.PayloadEntry'
APK_V1_SIGNATURE = re.compile(r'META-INF/(?:MANIFEST\.MF|[^/]+\.(?:SF|RSA|DSA|EC))', re.I)
LOCAL_GUARD_NAME = 'official-ota-local-guard.txt'
LEGACY_R2_NAME = 'official-ota-r2-guard.txt'
GUARD_MARKERS = {
    '--official-ota-local-guard': LOCAL_GUARD_NAME,
    '--crown2-r2-guard': LEGACY_R2_NAME,
}


def take_local_guard_marker(flags):
    selected = [option for option in GUARD_MARKERS if option in flags]
    if len(selected) > 1:
        raise SystemExit('Choose one local OTA guard mode')
    if not selected:
        return None
    option = selected[0]
    flags.remove(option)
    return GUARD_MARKERS[option]


def asset_bytes(value):
    return value if isinstance(value, bytes) else value.read_bytes()


def local_guard_asset(source, marker_name):
    import hashlib
    profiles = json.loads((ROOT / 'android-addon/profiles/registry.json').read_text(encoding='utf-8'))
    with Path(source).open('rb') as apk:
        digest = hashlib.sha256()
        for block in iter(lambda: apk.read(1024 * 1024), b''):
            digest.update(block)
    if not any(p['id'] == 'rayneo-1.0.30-523' and p['status'] == 'approved'
               and p['sha256'] == digest.hexdigest() for p in profiles['profiles']):
        raise ValueError('Local OTA guard requires the approved stock 1.0.30 (523) APK')
    value = b'LOCAL-OTA-GUARD\n' if marker_name == LOCAL_GUARD_NAME else b'CROWN2-R2\n'
    return {'assets/turboio/' + marker_name: value}


def check_local_guard_dex(addon, hooks, marker_name):
    bridge = b'Lcom/turboio/addon/OfficialOtaBridge;\0'
    if bridge not in addon or marker_name.encode('ascii') + b'\0' not in addon:
        raise ValueError('Addon DEX lacks the local OTA guard marker or bridge')
    required = {
        'classes3.dex': (bridge, b'turboioOriginal_s\0', b'turboioOriginal_w\0', b'allowQueue\0', b'allowFile\0'),
        'classes4.dex': (bridge, b'turboioOriginal_E\0', b'observe\0'),
    }
    if hooks.keys() != required.keys():
        raise ValueError('Local OTA guard for host 523 requires exactly classes3.dex and classes4.dex hooks')
    for slot, names in required.items():
        if not all(name in hooks[slot] for name in names):
            raise ValueError('Missing 523 OTA hook references in ' + slot)

def aa_assets(directory=None):
    """Embedded AA workbench payload from TURBOIO_AA_PAYLOAD_DIR, else android-addon/assets/aa.

    Kept outside assets(): the ~20 MB payload does not count against the public asset budget.
    An absent directory yields no payload; a present one must validate completely.
    """
    import hashlib, io, os, zipfile
    directory = Path(directory or os.environ.get('TURBOIO_AA_PAYLOAD_DIR') or ROOT / 'android-addon/assets/aa')
    payload, sidecar = directory / 'aa-embedded-payload.apk', directory / 'payload.json'
    if not payload.exists() and not sidecar.exists():
        return {}
    data = payload.read_bytes()
    doc = json.loads(sidecar.read_text(encoding='utf-8'))
    if doc != {'schemaVersion': 1, 'abiVersion': 1, 'entry': AA_ENTRY, 'sha256': hashlib.sha256(data).hexdigest()}:
        raise ValueError('AA payload sidecar mismatch')
    with zipfile.ZipFile(io.BytesIO(data)) as apk:
        names = apk.namelist()
        if len(names) != len(set(names)):
            raise ValueError('Duplicate AA payload members')
        if 'resources.arsc' not in names or 'classes.dex' not in names:
            raise ValueError('AA payload lacks resources or DEX')
        if any(n.startswith('lib/') and n.endswith('.so') for n in names):
            raise ValueError('AA payload native libraries are unsupported')
    return {AA_PAYLOAD: payload, AA_SIDECAR: sidecar}

def manifest_patch(embedded):
    from dsh_manifest import shared_patch
    if not embedded:
        return shared_patch
    from embed_manifest import patch as embed
    return lambda data: embed(shared_patch(data))

def assets():
    result = {}
    for name in ('hero-glass-v5','hero-sequence-v5','settings'):
        result[f'assets/turboio/art/{name}.png'] = ART / f'{name}.png'
    for name in ('dashboard-editor','app-gallery'):
        result[f'assets/turboio/art/{name}.png'] = HOME / f'{name}.png'
    result['assets/turboio/gallery/catalog.json'] = GALLERY / 'catalog.json'
    result['assets/turboio/card.schema.json'] = ROOT / 'android-addon/assets/card.schema.json'
    maps = ROOT / 'android-addon/assets/maps'
    for name in ('shenzhen.json', 'hongkong.json', 'replay.json', 'README.md'):
        result[f'assets/turboio/maps/{name}'] = maps / name
    catalog = json.loads((GALLERY / 'catalog.json').read_text(encoding='utf-8'))
    import hashlib
    if len(catalog['entries']) != 20:
        raise ValueError('Expected reviewed 20-template catalog')
    for item in catalog['entries']:
        name = item['resource']
        import re
        if not re.fullmatch(r'Gallery_[a-z_]+', name):
            raise ValueError('Unsafe resource path')
        path = GALLERY / (name + '.zip')
        if hashlib.sha256(path.read_bytes()).hexdigest() != item['sha256']:
            raise ValueError('Catalog/package digest mismatch')
        result[f'assets/turboio/gallery/{name}.zip'] = path
    if sum(p.stat().st_size for p in result.values()) > 24 * 1024 * 1024:
        raise ValueError('Asset budget exceeded')
    return result
