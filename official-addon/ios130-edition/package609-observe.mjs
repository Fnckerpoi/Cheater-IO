#!/usr/bin/env node
// 609 observer packaging: read-only observation host for 1.1.5/609 with the T10822 candidate gate.
// Identity pins come from official-apps/ios/1.1.5/audit.json. No DRM decryption, no OTA write, no install.
import fs from 'node:fs';
import path from 'node:path';
import { execFileSync as exec } from 'node:child_process';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { inspectMachO } from './macho-embed.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const digest = b => createHash('sha256').update(b).digest('hex');
const run = (program, args, options = {}) => exec(program, args, { stdio: ['pipe', 'pipe', 'pipe'], ...options });

const PROFILE_CODE = `import sys,plistlib,json,hashlib,subprocess
p=plistlib.loads(subprocess.check_output(["security","cms","-D","-i",sys.argv[1]],stderr=subprocess.DEVNULL))
certs=[hashlib.sha1(c).hexdigest().upper() for c in p.get("DeveloperCertificates",[])]
out={"entitlements":p.get("Entitlements",{}),"expires":p["ExpirationDate"].isoformat()+"Z","devices":p.get("ProvisionedDevices",[]),"certs":certs,"uuid":str(p.get("UUID"))}
print(json.dumps(out))`;

function main() {
  if (process.argv.includes('--help')) { console.log('node package609-observe.mjs --ipa /abs/1.1.5-source.ipa --addon /abs/build/ota609-observe/TurboIOPrivateAddon.dylib --profile /abs/profile.mobileprovision --identity CERT_SHA1 --device HARDWARE_UDID --out /abs/new-output [--bundle com.duriea.CheaterIO]'); return; }
  const args = process.argv.slice(2);
  const o = { bundle: 'com.duriea.CheaterIO' };
  if (args.length % 2) throw Error('expected_named_arguments');
  const allowed = ['ipa', 'addon', 'profile', 'identity', 'device', 'out', 'bundle'];
  const seen = new Set();
  for (let i = 0; i < args.length; i += 2) {
    const k = args[i].slice(2);
    if (!args[i].startsWith('--') || !allowed.includes(k) || seen.has(k)) throw Error('unknown_or_duplicate_argument');
    seen.add(k); o[k] = args[i + 1];
  }
  for (const k of ['ipa', 'addon', 'profile', 'out']) if (typeof o[k] !== 'string' || !path.isAbsolute(o[k])) throw Error('absolute_path_required:' + k);
  if (typeof o.identity !== 'string' || typeof o.device !== 'string') throw Error('identity_and_device_required');
  if (!/^[a-f0-9]{40}$/i.test(o.identity)) throw Error('identity_sha1_required');
  if (!/^[0-9A-Fa-f]{8}-[0-9A-Fa-f-]{16,32}$/.test(o.device)) throw Error('device_udid_format');
  if (fs.existsSync(o.out)) throw Error('output_must_not_exist');

  const audit = JSON.parse(fs.readFileSync(path.join(here, '..', '..', 'official-apps', 'ios', '1.1.5', 'audit.json'), 'utf8'));
  if (audit.readOnly !== true || audit.version !== '1.1.5' || audit.build !== '609' || audit.projectBundleID !== o.bundle) throw Error('audit_pin_mismatch');

  const ipa = fs.readFileSync(o.ipa);
  if (ipa.length !== audit.archive.bytes || digest(ipa) !== audit.archive.sha256) throw Error('ipa_identity_mismatch');

  const profile = JSON.parse(run('python3', ['-c', PROFILE_CODE, o.profile], { encoding: 'utf8', maxBuffer: 16 * 1024 * 1024 }));
  if (Date.parse(profile.expires) <= Date.now()) throw Error('profile_expired');
  if (!profile.certs.includes(o.identity.toUpperCase())) throw Error('profile_certificate_mismatch');
  if (!profile.devices.includes(o.device)) throw Error('profile_device_mismatch');
  const appID = profile.entitlements['application-identifier'];
  if (typeof appID !== 'string' || !appID.endsWith('.' + o.bundle)) throw Error('profile_bundle_mismatch');

  const stage = o.out + '.stage';
  if (fs.existsSync(stage)) throw Error('stage_must_not_exist');
  fs.mkdirSync(stage, { recursive: true });
  run('ditto', ['-x', '-k', o.ipa, stage]);
  const source = path.join(stage, 'Payload', 'Runner.app');
  const info = JSON.parse(run('plutil', ['-convert', 'json', '-o', '-', path.join(source, 'Info.plist')], { encoding: 'utf8' }));
  if (info.CFBundleIdentifier !== audit.bundleID || info.CFBundleShortVersionString !== audit.version || String(info.CFBundleVersion) !== audit.build) throw Error('host_plist_mismatch');
  const runner = fs.readFileSync(path.join(source, 'Runner'));
  const appImage = fs.readFileSync(path.join(source, 'Frameworks', 'App.framework', 'App'));
  if (digest(runner) !== audit.runnerSHA256 || digest(appImage) !== audit.appFrameworkSHA256) throw Error('host_binary_identity_mismatch');

  const app = path.join(o.out, 'Payload', 'Runner.app');
  fs.mkdirSync(path.dirname(app), { recursive: true });
  run(process.execPath, [path.join(here, 'macho-embed.mjs'), source, app, o.addon, o.bundle], { stdio: 'inherit' });

  const ep = path.join(o.out, 'signing-entitlements.plist');
  run('python3', ['-c', 'import sys,json,plistlib; plistlib.dump(json.load(sys.stdin),open(sys.argv[1],"wb"))', ep], { input: JSON.stringify(profile.entitlements) });
  fs.chmodSync(ep, 0o600);
  fs.copyFileSync(o.profile, path.join(app, 'embedded.mobileprovision'));

  const nested = [];
  (function walk(dir) {
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const p = path.join(dir, entry.name);
      if (entry.isSymbolicLink()) throw Error('symlink_requires_review');
      if (entry.isDirectory()) { walk(p); if (entry.name.endsWith('.framework')) nested.push(p); }
      else if (entry.name.endsWith('.dylib')) nested.push(p);
    }
  })(path.join(app, 'Frameworks'));
  const isFrameworkCode = p => { const n = path.basename(p).replace(/\.framework$/, ''); return fs.existsSync(path.join(p, n)) || fs.existsSync(path.join(p, 'Versions', 'A', n)); };
  for (const p of nested) if (!p.endsWith('.framework') || isFrameworkCode(p)) run('codesign', ['--force', '--sign', o.identity, '--timestamp=none', '--generate-entitlement-der', p]);
  run('codesign', ['--force', '--sign', o.identity, '--timestamp=none', '--generate-entitlement-der', '--entitlements', ep, app]);
  run('codesign', ['--verify', '--deep', '--strict', app]);

  const outInfo = JSON.parse(run('plutil', ['-convert', 'json', '-o', '-', path.join(app, 'Info.plist')], { encoding: 'utf8' }));
  if (outInfo.CFBundleIdentifier !== o.bundle) throw Error('bundle_id_not_applied');
  if (digest(fs.readFileSync(path.join(app, 'embedded.mobileprovision'))) !== digest(fs.readFileSync(o.profile))) throw Error('embedded_profile_mismatch');
  const outDylib = inspectMachO(fs.readFileSync(path.join(app, 'Frameworks', 'TurboIOPrivateAddon.dylib')));
  const addonMachO = inspectMachO(fs.readFileSync(o.addon));
  if (outDylib.uuid !== addonMachO.uuid || outDylib.installName !== addonMachO.installName) throw Error('addon_dylib_identity_changed');
  const mo = inspectMachO(fs.readFileSync(path.join(app, 'Runner')));
  if (mo.uuid !== audit.runnerUUID) throw Error('runner_uuid_changed');
  if (!mo.dependencies.includes('@executable_path/Frameworks/TurboIOPrivateAddon.dylib')) throw Error('addon_load_command_missing');

  fs.rmSync(stage, { recursive: true, force: true });
  console.log(JSON.stringify({ status: 'PACKAGED_SIGNED_VERIFIED_NOT_INSTALLED', bundle: o.bundle, version: outInfo.CFBundleShortVersionString, build: outInfo.CFBundleVersion, runnerUUID: mo.uuid, addonSHA256: digest(fs.readFileSync(o.addon)), profileUUID: profile.uuid, profileExpires: profile.expires, device: o.device, app }, null, 2));
}
main();
