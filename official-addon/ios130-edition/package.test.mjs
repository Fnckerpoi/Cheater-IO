import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync, execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {packageInfo, validateAddon} from './package.mjs';
import {inspectMachO} from '../ios107-edition/macho-embed.mjs';

const script = fileURLToPath(new URL('./package.mjs', import.meta.url));
const name = 'TurboIOPrivateAddon.dylib';
const stock = {CFBundleIdentifier: 'com.rayneo.venus.pub', CFBundleExecutable: 'Runner',
  CFBundleShortVersionString: '1.0.30', CFBundleVersion: '523', MinimumOSVersion: '18.0',
  NSBluetoothAlwaysUsageDescription: 'Bluetooth for glasses.'};

test('only matching 523 and 586 version pairs are accepted with stronger stock requirements preserved', () => {
  assert.deepEqual(packageInfo(stock), stock);
  const modern = {...stock, CFBundleShortVersionString: '1.1.1', CFBundleVersion: '586', MinimumOSVersion: '16.0'};
  assert.deepEqual(packageInfo(modern), modern);
  assert.throws(() => packageInfo({...modern, CFBundleVersion: '523'}), /586/);
  assert.throws(() => packageInfo({...stock, CFBundleVersion: '586'}), /586/);
  for (const key of ['CFBundleIdentifier', 'CFBundleExecutable', 'CFBundleShortVersionString', 'CFBundleVersion']) {
    assert.throws(() => packageInfo({...stock, [key]: 'other'}), /523/);
  }
  assert.throws(() => packageInfo({...stock, MinimumOSVersion: '18beta'}), /MinimumOSVersion/);
  for (const version of [undefined, '15.7.1', '16.0']) {
    const info = packageInfo({...stock, MinimumOSVersion: version, NSBluetoothAlwaysUsageDescription: ' '});
    assert.equal(info.MinimumOSVersion, '16.0');
    assert.ok(info.NSBluetoothAlwaysUsageDescription.trim());
    assert.equal(info.CFBundleIdentifier, stock.CFBundleIdentifier);
  }
});

// Inert command-table fixture for offline validation tests. Never executed.
function fixture({id = '@rpath/' + name, platform = 2, target = 16, signature = false, cryptid = 0,
                  swiftUICore = 0, markers = 'TIOHost523\0TIOEntry523\0'} = {}) {
  function command(type, size) {
    const block = Buffer.alloc(size);
    block.writeUInt32LE(type);
    block.writeUInt32LE(size, 4);
    return block;
  }
  const install = command(0xd, 80), build = command(0x32, 24), crypt = command(0x2c, 24);
  install.writeUInt32LE(24, 8);
  install.write(id, 24);
  build.writeUInt32LE(platform, 8);
  build.writeUInt32LE(target << 16, 12);
  crypt.writeUInt32LE(cryptid, 16);
  const commands = [install, build, crypt];
  if (swiftUICore) {
    const dependency = command(swiftUICore, 104);
    dependency.writeUInt32LE(24, 8);
    dependency.write('/System/Library/Frameworks/SwiftUICore.framework/SwiftUICore', 24);
    commands.push(dependency);
  }
  if (signature) commands.push(command(0x1d, 16));
  const header = Buffer.alloc(32);
  header.writeUInt32LE(0xfeedfacf);
  header.writeUInt32LE(0x100000c, 4);
  header.writeUInt32LE(6, 12);
  header.writeUInt32LE(commands.length, 16);
  header.writeUInt32LE(Buffer.concat(commands).length, 20);
  return Buffer.concat([header, ...commands, Buffer.from(markers)]);
}

test('iOS 16 cannot require SwiftUICore at launch', () => {
  assert.throws(() => validateAddon(fixture({swiftUICore: 0xc}), '16.0'), /SwiftUICore/);
  validateAddon(fixture({swiftUICore: 0x80000018}), '16.0');
  validateAddon(fixture({swiftUICore: 0xc}), '18.0');
});

test('reject incompatible, encrypted, signed or stale addon images', () => {
  assert.equal(validateAddon(fixture(), '18.0').installName, '@rpath/' + name);
  for (const options of [{id: '@rpath/other'}, {cryptid: 1}, {platform: 7}, {target: 19},
                         {signature: true}, {markers: 'TIOHost523\0'}, {markers: 'TIOEntry523\0'}]) {
    assert.throws(() => validateAddon(fixture(options), '18.0'));
  }
  assert.throws(() => validateAddon(Buffer.alloc(12), '18.0'), /arm64/);
});

function workspace(t) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'package 523-'));
  t.after(() => fs.rmSync(dir, {recursive: true, force: true}));
  return dir;
}

test('CLI rejects invalid input and refuses to replace either output', t => {
  const dir = workspace(t), source = path.join(dir, 'stock.ipa'), out = path.join(dir, 'out.ipa');
  const report = out + '.report.json';
  fs.writeFileSync(source, 'invalid');
  function fails(dest, message) {
    const result = spawnSync(process.execPath, [script, source, name, dest], {cwd: dir, encoding: 'utf8'});
    assert.equal(result.status, 1);
    assert.match(result.stderr, message);
  }
  fails(out, /IPA SHA-256 mismatch/);
  assert.deepEqual(fs.readdirSync(dir), ['stock.ipa']);
  fails(source, /overwrite/);
  fs.writeFileSync(report, 'existing');
  fails(out, /overwrite/);
  assert.equal(fs.readFileSync(report, 'utf8'), 'existing');
  assert.equal(fs.existsSync(out), false);
  assert.equal(fs.readFileSync(source, 'utf8'), 'invalid');
});

for (const [version, variable, minimumOS] of [['1.1.1', 'IOS586_TEST_IPA', '16.0'], ['1.0.30', 'IOS130_TEST_IPA', '18.0']]) {
  test(`audited ${version} IPA round trip in temporary storage`, t => {
    if (!process.env[variable]) return t.skip(`set ${variable} and optionally IOS130_TEST_ADDON`);
    testPackage(t, process.env[variable], version, minimumOS);
  });
}

function testPackage(t, input, version, minimumOS) {
  const dir = workspace(t), output = path.join(dir, 'test.ipa');
  const library = process.env.IOS130_TEST_ADDON || path.join(dir, name);
  if (!process.env.IOS130_TEST_ADDON) fs.writeFileSync(library, fixture());
  const text = execFileSync(process.execPath, [script, input, library, output], {encoding: 'utf8'});
  assert.equal(fs.readFileSync(output + '.report.json', 'utf8'), text);
  const report = JSON.parse(text);
  const member = file => execFileSync('/usr/bin/unzip', ['-p', output, 'Payload/Runner.app/' + file], {maxBuffer: 128 * 1024 * 1024});
  const audit = JSON.parse(fs.readFileSync(new URL(`../../official-apps/ios/${version}/audit.json`, import.meta.url)));
  const hash = bytes => createHash('sha256').update(bytes).digest('hex');
  assert.equal(report.sourceSHA256, audit.archive.sha256);
  assert.equal(report.archiveMembersVerified, audit.archiveMembersVerified + 1);
  assert.equal(report.minimumOSVersion, minimumOS);
  assert.equal(report.build, audit.build);
  assert.equal(report.version, version);
  assert.equal(report.reSigned, false);
  assert.equal(report.encryptedMachOImages, 0);
  assert.equal(report.status, version === '1.1.1' ? 'STALE_SIGNATURE_NOT_INSTALLABLE' : 'UNSIGNED_NOT_INSTALLABLE');
  assert.equal(report.bundleID, stock.CFBundleIdentifier);
  assert.equal(report.developerSigned, false);
  assert.equal(report.originalPlistSHA256, hash(member('Info.plist')));
  const framework = member('Frameworks/App.framework/App');
  assert.equal(audit.appFrameworkSHA256, hash(framework));
  assert.equal(report.appFrameworkUUID, inspectMachO(framework).uuid);
  assert.equal(inspectMachO(framework).encrypted, false);
  assert.deepEqual(member('Frameworks/' + name), fs.readFileSync(library));
  const header = inspectMachO(member('Runner'));
  assert.equal(header.uuid, audit.runnerUUID);
  assert.equal(header.encrypted, false);
  assert.deepEqual(header.dependencies.filter(x => x.endsWith(name)), ['@executable_path/Frameworks/' + name]);
  assert.equal(fs.readdirSync(dir).some(n => n.startsWith('.package-ios-')), false);
}
