import hashlib
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[1]

class AssemblyTest(unittest.TestCase):
    def test_case_distinct_resources_are_preserved(self):
        self.assemble(False)

    def test_vendor_classes4_is_preserved(self):
        self.assemble(True)

    def test_hooks_in_multiple_dex_slots_are_packaged(self):
        self.assemble(True, ('classes2.dex', 'classes3.dex'))

    def test_local_guard_adds_only_the_marker_to_the_normal_523_build(self):
        from BackgroundManifestTest import _base_manifest

        with tempfile.TemporaryDirectory(prefix='turbo-local-guard-test-') as directory:
            root = pathlib.Path(directory)
            # Use the ordinary CLI with a private host registry and small public assets.
            scripts = root / 'android-addon'
            scripts.mkdir()
            for module in ('assemble_apk', 'verify_apk', 'dex_slot', 'addon_assets',
                           'dsh_manifest', 'background_manifest', 'tts_manifest'):
                shutil.copyfile(ROOT / (module + '.py'), scripts / (module + '.py'))
            assets = scripts / 'assets'
            shutil.copytree(ROOT / 'assets', assets, ignore=shutil.ignore_patterns('aa'))
            shutil.copytree(ROOT.parent / 'app-gallery', root / 'app-gallery')
            env = {**os.environ, 'TURBOIO_AA_PAYLOAD_DIR': str(root / 'empty-aa')}
            source = root / 'stock.apk'
            native = 'lib/arm64-v8a/libapp.so'
            marker = 'assets/turboio/official-ota-local-guard.txt'
            old_marker = 'assets/turboio/official-ota-r2-guard.txt'
            with zipfile.ZipFile(source, 'w') as archive:
                archive.writestr('AndroidManifest.xml', _base_manifest())
                archive.writestr(native, b'original vendor network sources')
                archive.writestr('META-INF/services/keep', b'vendor service')
                for name in ('classes.dex', 'classes2.dex', 'classes3.dex', 'classes4.dex'):
                    archive.writestr(name, b'dex\nstock')
            profiles = scripts / 'profiles'
            profiles.mkdir()
            registry = json.loads((ROOT / 'profiles/registry.json').read_text(encoding='utf-8'))
            profile = next(p for p in registry['profiles'] if p['id'] == 'rayneo-1.0.30-523')
            profile['sha256'] = hashlib.sha256(source.read_bytes()).hexdigest()
            (profiles / 'registry.json').write_text(json.dumps(registry), encoding='utf-8')
            hooks = root / 'hooks.apk'
            with zipfile.ZipFile(hooks, 'w') as archive:
                bridge = b'Lcom/turboio/addon/OfficialOtaBridge;\0'
                archive.writestr('classes3.dex', b'dex\n' + bridge + b'turboioOriginal_s\0turboioOriginal_w\0allowQueue\0allowFile\0')
                archive.writestr('classes4.dex', b'dex\n' + bridge + b'turboioOriginal_E\0observe\0')
            dex = root / 'addon.dex'
            old_dex = b'dex\n' + bridge + b'official-ota-r2-guard.txt\0'
            dex.write_bytes(old_dex + b'official-ota-local-guard.txt\0')
            normal, guard = root / 'normal.apk', root / 'guard.apk'
            options = ['--public-assets', '--hook-dex', 'classes3.dex', '--hook-dex', 'classes4.dex']
            flag = '--official-ota-local-guard'
            old_flag = '--crown2-r2-guard'

            def run(script, *args, ok=True):
                result = subprocess.run([sys.executable, '-B', str(scripts / (script + '.py')), *args],
                                        cwd=root, env=env, capture_output=True, text=True)
                if ok: self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                else: self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                return result.stdout + result.stderr

            run('assemble_apk', source, hooks, dex, normal, *options)
            run('assemble_apk', source, hooks, dex, guard, *options, flag)
            run('verify_apk', source, guard, *options, flag)
            with zipfile.ZipFile(normal) as plain, zipfile.ZipFile(guard) as protected:
                self.assertEqual(set(protected.namelist()) - set(plain.namelist()), {marker})
                for member in plain.namelist():
                    self.assertEqual(plain.read(member), protected.read(member), member)
                self.assertEqual(protected.read(native), b'original vendor network sources')
                self.assertEqual(protected.read('classes5.dex'), dex.read_bytes())
                self.assertEqual([n for n in protected.namelist() if n.startswith('assets/turboio/official-ota-')], [marker])
            r2 = root / 'old-cli.apk'
            run('assemble_apk', source, hooks, dex, r2, *options, old_flag)
            with zipfile.ZipFile(normal) as plain, zipfile.ZipFile(r2) as previous:
                self.assertEqual(set(previous.namelist()) - set(plain.namelist()), {old_marker})
                self.assertEqual(previous.read(old_marker), b'CROWN2-R2\n')
                for member in plain.namelist():
                    self.assertEqual(plain.read(member), previous.read(member), member)
            run('verify_apk', source, r2, *options, old_flag)
            run('verify_apk', source, r2, *options, flag, ok=False)
            run('verify_apk', source, guard, *options, old_flag, ok=False)
            legacy = root / 'previous-edition.apk'
            with zipfile.ZipFile(guard) as good, zipfile.ZipFile(legacy, 'w') as previous:
                for info in good.infolist():
                    if info.filename == marker:
                        previous.writestr(old_marker, b'CROWN2-R2\n')
                    else:
                        previous.writestr(info, old_dex if info.filename == 'classes5.dex' else good.read(info))
            run('verify_apk', source, legacy, *options, old_flag)
            run('verify_apk', source, legacy, *options, flag, ok=False)
            run('verify_apk', source, guard, *options, ok=False)
            run('verify_apk', source, normal, *options, flag, ok=False)
            for name in (native, marker, 'classes5.dex', 'classes3.dex', 'META-INF/services/keep'):
                bad = root / 'bad.apk'
                with zipfile.ZipFile(guard) as good, zipfile.ZipFile(bad, 'w') as broken:
                    for info in good.infolist():
                        data = b'dex\nturboioOriginal_stale' if info.filename == name else good.read(info)
                        broken.writestr(info, data)
                run('verify_apk', source, bad, *options, flag, ok=False)
            rejected = root / 'rejected.apk'
            run('assemble_apk', normal, hooks, dex, rejected, *options, flag, ok=False)
            self.assertIn('523', run('verify_apk', normal, guard, *options, flag, ok=False))
            stale = root / 'old-addon.dex'
            stale.write_bytes(old_dex)
            self.assertIn('marker', run('assemble_apk', source, hooks, stale, rejected, *options, flag, ok=False))
            with zipfile.ZipFile(hooks, 'a') as archive:
                archive.writestr('classes2.dex', b'dex\nturboioOriginal_extra\0')
            more_slots = [*options, '--hook-dex', 'classes2.dex']
            run('assemble_apk', source, hooks, dex, rejected, *more_slots, flag, ok=False)
            with zipfile.ZipFile(guard) as good, zipfile.ZipFile(root / 'extra-slot.apk', 'w') as broken:
                for info in good.infolist():
                    data = b'dex\nturboioOriginal_extra\0' if info.filename == 'classes2.dex' else good.read(info)
                    broken.writestr(info, data)
            run('verify_apk', source, root / 'extra-slot.apk', *more_slots, flag, ok=False)
            self.assertFalse(rejected.exists())

    def assemble(self, vendor4, hooks=('classes2.dex',)):
        with tempfile.TemporaryDirectory(prefix='turbo-apk-test-') as temporary:
            root = pathlib.Path(temporary)
            source, assembled, addon, output = [root / x for x in ('source.apk','assembled.apk','addon.dex','output.apk')]
            files = {'classes.dex': b'dex\noriginal1', 'classes2.dex': b'dex\noriginal2',
                     'classes3.dex': b'dex\noriginal3', 'classes4.dex': b'dex\nofficial4', 'res/A.xml': b'UPPER',
                     'res/a.xml': b'lower', 'AndroidManifest.xml': b'manifest',
                     'resources.arsc': b'arsc', 'lib/arm64-v8a/libflutter.so': b'native',
                     'META-INF/VENDOR.SF': b'old signature', 'META-INF/services/keep': b'keep'}
            if not vendor4: del files['classes4.dex']
            addon_slot = 'classes5.dex' if vendor4 else 'classes4.dex'
            with zipfile.ZipFile(source, 'w') as archive:
                for name, data in files.items(): archive.writestr(name, data)
            patched = {name: b'dex\nturboioOriginal_' + name.encode() for name in hooks}
            with zipfile.ZipFile(assembled, 'w') as archive:
                for name, data in patched.items(): archive.writestr(name, data)
            addon.write_bytes(b'dex\naddon')
            hook_args = [part for name in hooks for part in ('--hook-dex', name)]
            assemble = [sys.executable,str(ROOT/'assemble_apk.py'),str(source),str(assembled),str(addon)]
            verify = [sys.executable,str(ROOT/'verify_apk.py'),str(source)]
            subprocess.run([*assemble,str(output),*hook_args],check=True,capture_output=True)
            with zipfile.ZipFile(output) as archive:
                for name, data in files.items():
                    if name in hooks or name == 'META-INF/VENDOR.SF': continue
                    self.assertEqual(archive.read(name), data)
                for name, data in patched.items(): self.assertEqual(archive.read(name), data)
                self.assertEqual(archive.read(addon_slot), b'dex\naddon')
                self.assertNotIn('META-INF/VENDOR.SF',archive.namelist())
            subprocess.run([*verify,str(output),*hook_args],check=True,capture_output=True)
            failure = subprocess.run([*assemble,str(source),*hook_args],capture_output=True)
            self.assertNotEqual(failure.returncode,0)
            if len(hooks) > 1:
                for command in ([*assemble,str(root/'undeclared.apk')], [*verify,str(output)]):
                    self.assertNotEqual(subprocess.run([*command,'--hook-dex',hooks[0]],capture_output=True).returncode,0)
            for slot in hooks:
                bad_assembled = root / ('missing-' + slot + '.apk')
                with zipfile.ZipFile(bad_assembled, 'w') as archive:
                    for name, data in patched.items():
                        if name != slot: archive.writestr(name, data)
                self.assertNotEqual(subprocess.run([sys.executable,str(ROOT/'assemble_apk.py'),str(source),str(bad_assembled),str(addon),str(root/'rejected.apk'),*hook_args],capture_output=True).returncode,0)
            for mutation in ('missing-addon', 'changed-vendor-dex'):
                bad = root / (mutation + '.apk')
                with zipfile.ZipFile(output) as good, zipfile.ZipFile(bad, 'w') as broken:
                    for info in good.infolist():
                        if mutation == 'missing-addon' and info.filename == addon_slot: continue
                        content = b'dex\ntampered' if mutation == 'changed-vendor-dex' and info.filename == ('classes4.dex' if vendor4 else 'classes3.dex') else good.read(info)
                        broken.writestr(info, content)
                failure = subprocess.run([*verify,str(bad),*hook_args],capture_output=True)
                self.assertNotEqual(failure.returncode,0,mutation)

if __name__ == '__main__': unittest.main()
