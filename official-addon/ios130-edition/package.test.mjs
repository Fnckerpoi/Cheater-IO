import test from 'node:test';
import assert from 'node:assert/strict';
import {spawnSync, execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {activityMetadata, packageInfo, validateAddon} from './package.mjs';
import {inspectMachO} from '../ios107-edition/macho-embed.mjs';

const script = fileURLToPath(new URL('./package.mjs', import.meta.url));
const name = 'TurboIOPrivateAddon.dylib';
const stock = {CFBundleIdentifier: 'com.rayneo.venus.pub', CFBundleExecutable: 'Runner',
  CFBundleShortVersionString: '1.0.30', CFBundleVersion: '523', MinimumOSVersion: '18.0',
  NSBluetoothAlwaysUsageDescription: 'Bluetooth for glasses.'};

test('FPS-SCADA extension must belong to 586 with matching version and BLE mode', () => {
  const app = packageInfo({...stock, CFBundleShortVersionString: '1.1.1', CFBundleVersion: '586', UIBackgroundModes: ['bluetooth-central']});
  const ext = {CFBundleExecutable: 'ScanWidget', CFBundleIdentifier: 'com.duriea.CheaterIO.SCADAActivity',
    CFBundlePackageType: 'XPC!', CFBundleShortVersionString: '1.1.1', CFBundleVersion: '586', MinimumOSVersion: '26.0',
    CFBundleSupportedPlatforms: ['iPhoneOS'], NSExtension: {NSExtensionPointIdentifier: 'com.apple.widgetkit-extension'}};
  assert.deepEqual(activityMetadata(app, ext), {...app, NSSupportsLiveActivities: true});
  assert.throws(() => activityMetadata(stock, ext), /586/);
  assert.throws(() => activityMetadata({...app, UIBackgroundModes: []}, ext), /bluetooth/);
  for (const change of [{CFBundleVersion: '3'}, {CFBundleIdentifier: 'com.duriea.CheaterIO.ScanLab.widget'},
      {CFBundleSupportedPlatforms: ['iPhoneSimulator']}, {NSExtension: {}}, {CFBundleExecutable: 'Other'}]) {
    assert.throws(() => activityMetadata(app, {...ext, ...change}), /extension/);
  }
});

test('only matching 523 and 586 version pairs are accepted with stronger stock requirements preserved', () => {
  assert.deepEqual(packageInfo(stock), stock);
  const modern = {...stock, CFBundleShortVersionString: '1.1.1', CFBundleVersion: '586', MinimumOSVersion: '16.0'};
  const expected = {...modern, CFBundleIdentifier: 'com.duriea.CheaterIO', CFBundleDisplayName: 'CheaterIO'};
  assert.deepEqual(packageInfo(modern), expected);
  assert.deepEqual(packageInfo(modern, true), expected);
  assert.deepEqual(packageInfo(modern, false), expected);
  assert.throws(() => packageInfo(expected), /Expected RayNeo/);
  assert.throws(() => packageInfo(stock, true), /requires 586/);
  assert.throws(() => packageInfo({...modern, CFBundleIdentifier: 'com.duriea.turboio.research'}, true), /Expected RayNeo/);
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
                  swiftUICore = 0, markers = 'TIOHost523\0TIOEntry523\0com.duriea.CheaterIO\0'} = {}) {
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

const standard = '_TIOOTA586StandardBuild', experimental = '_TIOOTA586ExperimentalBuild';

function variantFixture(...exports) {
  const base = fixture(), end = 32 + base.readUInt32LE(20);
  const text = Buffer.alloc(152), link = Buffer.alloc(72), table = Buffer.alloc(24);
  const data = end + text.length + link.length + table.length;
  const payload = base.subarray(end), symoff = data + payload.length;
  const symbols = Buffer.alloc(exports.length * 16);
  const names = Buffer.from('\0' + exports.map(s => s + '\0').join(''));
  const tail = Buffer.concat([symbols, names, Buffer.alloc(16)]);
  for (const [block, name, start, size] of [[text, '__TEXT', 0, symoff], [link, '__LINKEDIT', symoff, tail.length]]) {
    block.writeUInt32LE(0x19);
    block.writeUInt32LE(block.length, 4);
    block.write(name, 8);
    block.writeBigUInt64LE(BigInt(start), 40);
    block.writeBigUInt64LE(BigInt(size), 48);
  }
  text.writeUInt32LE(1, 64);
  text.write('__const', 72);
  text.write('__TEXT', 88);
  text.writeBigUInt64LE(BigInt(payload.length), 112);
  text.writeUInt32LE(data, 120);
  [2, 24, symoff, exports.length, symoff + symbols.length, names.length].forEach((v, i) => table.writeUInt32LE(v, 4 * i));
  let offset = 1;
  for (let i = 0; i < exports.length; i++) {
    tail.writeUInt32LE(offset, 16 * i);
    tail[16 * i + 4] = 0x0f;
    tail[16 * i + 5] = 1;
    offset += exports[i].length + 1;
  }
  base.writeUInt32LE(base.readUInt32LE(16) + 3, 16);
  base.writeUInt32LE(data - 32, 20);
  return Buffer.concat([base.subarray(0, end), text, link, table, payload, tail]);
}

test('609 accepts only the project identity and a current standard addon', () => {
  const host = {...stock, CFBundleShortVersionString: '1.1.5', CFBundleVersion: '609'};
  const previous = packageInfo({...stock, CFBundleShortVersionString: '1.1.1', CFBundleVersion: '586'});
  const app = packageInfo(host);
  assert.equal(app.CFBundleIdentifier, previous.CFBundleIdentifier);
  assert.equal(app.CFBundleDisplayName, previous.CFBundleDisplayName);
  assert.throws(() => packageInfo({...host, CFBundleVersion: '586'}), /Expected RayNeo/);
  assert.throws(() => packageInfo(host, true), /requires 586/);
  assert.throws(() => validateAddon(variantFixture(standard), '16.0', '609'), /609 support/);
  assert.throws(() => validateAddon(variantFixture(experimental), '16.0', '609'), /Experimental addon/);
  assert.throws(() => validateAddon(variantFixture(experimental), '16.0', '609', true), /requires 586/);
});

test('586 requires exactly one matching export, 523 keeps legacy standard addons', () => {
  const check = (bytes, ota = false) => validateAddon(bytes, '16.0', '586', ota);
  validateAddon(fixture(), '18.0', '523');
  validateAddon(variantFixture(standard), '18.0', '523');
  assert.throws(() => validateAddon(variantFixture(experimental), '18.0', '523'), /Experimental addon requires/);
  assert.throws(() => validateAddon(variantFixture(experimental), '18.0', '523', true), /requires 586/);
  check(variantFixture(standard));
  check(variantFixture(experimental), true);
  assert.throws(() => check(variantFixture(experimental)), /Experimental addon requires/);
  assert.throws(() => check(variantFixture(standard), true), /Expected CHEATER_BUILD_OTA586/);
  for (const ota of [false, true]) {
    const marker = ota ? experimental : standard;
    for (const bad of [fixture(), variantFixture(), variantFixture('unknown'), variantFixture(standard, experimental),
                       variantFixture(marker, marker), variantFixture('prefix' + marker)]) {
      assert.throws(() => check(bad, ota));
    }
    const bytes = variantFixture(marker);
    assert.throws(() => check(bytes.subarray(0, -1), ota), /Truncated addon segment/);
    const link = 32 + fixture().readUInt32LE(20) + 152;
    bytes[Number(bytes.readBigUInt64LE(link + 40)) + 4] = 1; // N_UNDF | N_EXT
    assert.throws(() => check(bytes, ota), /Invalid addon marker/);
    bytes.writeBigUInt64LE(1n << 63n, link + 40);
    assert.throws(() => check(bytes, ota), /Truncated addon segment/);
  }
});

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

test('609 verifies stock firmware and round trips the merged application', t => {
  const {IOS609_TEST_IPA, IOS609_TEST_STOCK, IOS130_TEST_ADDON} = process.env;
  if (!IOS609_TEST_IPA || !IOS609_TEST_STOCK || !IOS130_TEST_ADDON) {
    return t.skip('set IOS609_TEST_IPA, IOS609_TEST_STOCK and IOS130_TEST_ADDON');
  }
  const dir = workspace(t), out = path.join(dir, 'wrong.ipa');
  const bad = spawnSync(process.execPath, [script, '--stock609', script, IOS609_TEST_IPA, IOS130_TEST_ADDON, out], {encoding: 'utf8'});
  assert.notEqual(bad.status, 0);
  assert.match(bad.stderr, /Expected stock Strix/);
  assert.deepEqual(fs.readdirSync(dir), []);
  testPackage(t, IOS609_TEST_IPA, '1.1.5', '16.0', IOS130_TEST_ADDON, ['--stock609', IOS609_TEST_STOCK]);
});

for (const [version, variable, minimumOS] of [['1.1.1', 'IOS586_TEST_IPA', '16.0'], ['1.0.30', 'IOS130_TEST_IPA', '18.0']]) {
  test(`audited ${version} IPA round trip in temporary storage`, t => {
    if (version === '1.1.1' && process.env.OTA586_RELEASE === '1') {
      const {OTA586_ORIGINAL, OTA586_STANDARD} = process.env;
      assert.ok(OTA586_ORIGINAL && OTA586_STANDARD, 'Release requires OTA586_ORIGINAL and OTA586_STANDARD');
      return testPackage(t, OTA586_ORIGINAL, version, minimumOS, OTA586_STANDARD);
    }
    if (!process.env[variable]) return t.skip(`set ${variable} and optionally IOS130_TEST_ADDON`);
    testPackage(t, process.env[variable], version, minimumOS);
  });
}

function testPackage(t, input, version, minimumOS, libraryOverride = process.env.IOS130_TEST_ADDON, options = []) {
  const dir = workspace(t), output = path.join(dir, 'test.ipa');
  const library = libraryOverride || path.join(dir, name);
  if (!libraryOverride) fs.writeFileSync(library, version === '1.1.1' ? variantFixture(standard) : fixture());
  const text = execFileSync(process.execPath, [script, ...options, input, library, output], {encoding: 'utf8'});
  assert.equal(fs.readFileSync(output + '.report.json', 'utf8'), text);
  const report = JSON.parse(text);
  const member = file => execFileSync('/usr/bin/unzip', ['-p', output, 'Payload/Runner.app/' + file], {maxBuffer: 160 * 1024 * 1024});
  const audit = JSON.parse(fs.readFileSync(new URL(`../../official-apps/ios/${version}/audit.json`, import.meta.url)));
  const hash = bytes => createHash('sha256').update(bytes).digest('hex');
  assert.equal(report.sourceSHA256, audit.archive.sha256);
  assert.equal(report.archiveMembersVerified, audit.archiveMembersVerified + 1);
  assert.equal(report.minimumOSVersion, minimumOS);
  assert.equal(report.build, audit.build);
  assert.equal(report.version, version);
  assert.equal(report.reSigned, false);
  assert.equal(report.encryptedMachOImages, 0);
  assert.equal(report.status, version !== '1.0.30' ? 'STALE_SIGNATURE_NOT_INSTALLABLE' : 'UNSIGNED_NOT_INSTALLABLE');
  assert.equal(report.bundleID, version !== '1.0.30' ? 'com.duriea.CheaterIO' : stock.CFBundleIdentifier);
  assert.equal(report.developerSigned, false);
  const plistBytes = member('Info.plist');
  assert.equal(report.plistSHA256, hash(plistBytes));
  if (version === '1.1.5') {
    assert.equal(report.stockSHA256, hash(fs.readFileSync(process.env.IOS609_TEST_STOCK)));
    assert.equal(report.sourceMachOImages, 108);
    assert.equal(report.bundleID, audit.projectBundleID);
  }
  if (version !== '1.0.30') {
    const plist = JSON.parse(execFileSync('plutil', ['-convert', 'json', '-o', '-', '-'], {input: plistBytes}));
    assert.equal(plist.CFBundleIdentifier, 'com.duriea.CheaterIO');
    assert.equal(plist.CFBundleDisplayName, 'CheaterIO');
    assert.notEqual(report.originalPlistSHA256, report.plistSHA256);
  } else assert.equal(report.originalPlistSHA256, report.plistSHA256);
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
