"""Offline derivative audit; never reads account state or prints asset contents."""
import hashlib
import json
import re
import sys
import zipfile
from addon_assets import APK_V1_SIGNATURE, asset_bytes, check_local_guard_dex, local_guard_asset, take_local_guard_marker
from dex_slot import addon_dex_slot

source, output = sys.argv[1:3]
flags = sys.argv[3:]
extra = {}
if '--public-assets' in flags:
    from addon_assets import assets, aa_assets, manifest_patch
    aa = aa_assets()
    patch_manifest = manifest_patch(bool(aa))
    extra = {**assets(), **aa}
    flags.remove('--public-assets')
marker_name = take_local_guard_marker(flags)
if marker_name and not extra:
    raise SystemExit('Local OTA guard requires --public-assets')
slots = []
while flags:
    if len(flags) < 2 or flags.pop(0) != '--hook-dex':
        raise SystemExit('Unknown audit option')
    slot = flags.pop(0)
    if not re.fullmatch(r'classes(?:[2-9]|[1-9][0-9]+)?\.dex', slot):
        raise SystemExit('Invalid hook DEX slot')
    slots.append(slot)
slots = slots or ['classes2.dex']
if len(slots) != len(set(slots)):
    raise SystemExit('Duplicate hook DEX slot')
with zipfile.ZipFile(source) as original, zipfile.ZipFile(output) as derivative:
    before = {f.filename for f in original.infolist() if not f.is_dir()}
    after = {f.filename for f in derivative.infolist() if not f.is_dir()}
    if marker_name:
        extra.update(local_guard_asset(source, marker_name))
    for archive in (original, derivative):
        names = [f.filename for f in archive.infolist()]
        if len(names) != len(set(names)):
            raise SystemExit('Duplicate ZIP entries')
        if archive.testzip() is not None:
            raise SystemExit('ZIP integrity failed')
    removed = sorted(before - after)
    added = sorted(after - before)
    changed = sorted(name for name in before & after
                     if hashlib.sha256(original.read(name)).digest()
                     != hashlib.sha256(derivative.read(name)).digest())
    addon_slot = addon_dex_slot(before)
    unexpected = [name for name in removed if not name.startswith('META-INF/')]
    if addon_slot not in after or not derivative.read(addon_slot).startswith(b'dex\n'):
        unexpected.append(addon_slot)
    unexpected += [name for name in added if name != addon_slot and name not in extra and not name.startswith('META-INF/')]
    unexpected += [name for name, value in extra.items() if name not in after or derivative.read(name) != asset_bytes(value)]
    expected_manifest = bool(extra) and derivative.read('AndroidManifest.xml') == patch_manifest(original.read('AndroidManifest.xml'))
    if marker_name:
        unexpected += [name for name in (*removed, *added, *changed)
                       if name.startswith('META-INF/') and not APK_V1_SIGNATURE.fullmatch(name)]
        if not expected_manifest and 'AndroidManifest.xml' not in changed:
            unexpected.append('AndroidManifest.xml')
        if addon_slot in after:
            check_local_guard_dex(derivative.read(addon_slot), {slot: derivative.read(slot) for slot in slots if slot in after}, marker_name)
    for slot in slots:
        if slot not in before or slot not in after or slot not in changed:
            unexpected.append(slot)
            continue
        if not derivative.read(slot).startswith(b'dex\n') or b'turboioOriginal' not in derivative.read(slot):
            unexpected.append(slot)
        if b'turboioOriginal' in original.read(slot):
            unexpected.append(slot)
    unexpected += [name for name in changed if name not in slots and not (name == 'AndroidManifest.xml' and expected_manifest)
                   and not name.startswith('META-INF/')]
    print(json.dumps({'added': added, 'changed': changed, 'hook_dex_slots': slots, 'removed_signature_entries': len(removed),
                     'resources_native_libraries_preserved': not unexpected,
                     'manifest_only_tts_and_background_added': expected_manifest,
                     'unexpected_paths': unexpected}, ensure_ascii=False))
    raise SystemExit(bool(unexpected))
