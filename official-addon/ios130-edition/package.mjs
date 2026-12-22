#!/usr/bin/env node
// Prepare a local 523, 586 or stock-verified 609 IPA without signing or installing it.
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {isDeepStrictEqual} from 'node:util';
import {addEmbeddedLoad, inspectMachO} from '../ios107-edition/macho-embed.mjs';

const verifier = fileURLToPath(new URL('./verify_input.py', import.meta.url));
const app = 'Payload/Runner.app/';
const runner = app + 'Runner';
const plist = app + 'Info.plist';
const addon = app + 'Frameworks/TurboIOPrivateAddon.dylib';
const load = '@executable_path/Frameworks/TurboIOPrivateAddon.dylib';
const markers = ['TIOHost523', 'TIOEntry523'];
const bluetooth = 'NSBluetoothAlwaysUsageDescription';
const sha = bytes => createHash('sha256').update(bytes).digest('hex');

function run(command, args, cwd) {
  // Ignore local ZIPOPT / UNZIP settings, including flags which can remove files.
  return execFileSync('/usr/bin/' + command, args, {
    cwd, maxBuffer: 160 * 1024 * 1024, stdio: ['ignore', 'pipe', 'pipe'],
    env: {PATH: '/usr/bin:/bin', LANG: 'en_US.UTF-8'},
  });
}

function osVersion(version) {
  if (typeof version !== 'string' || !/^\d{1,2}(?:\.\d{1,2}){0,2}$/.test(version)) throw Error('Invalid MinimumOSVersion');
  const [major, minor = 0, patch = 0] = version.split('.').map(Number);
  return major * 65536 + minor * 256 + patch;
}

const researchID = 'com.duriea.CheaterIO';
const researchName = 'CheaterIO';

export function packageInfo(info, research = false) {
  const supported = (info.CFBundleShortVersionString === '1.0.30' && info.CFBundleVersion === '523') ||
                    (info.CFBundleShortVersionString === '1.1.1' && info.CFBundleVersion === '586') ||
                    (info.CFBundleShortVersionString === '1.1.5' && info.CFBundleVersion === '609');
  if (info.CFBundleIdentifier !== 'com.rayneo.venus.pub' || info.CFBundleExecutable !== 'Runner' ||
      !supported) {
    throw Error('Expected RayNeo 1.0.30 (523), 1.1.1 (586) or 1.1.5 (609) Runner');
  }
  const updated = {...info};
  // --research remains a 586-only compatibility flag. All 586 builds use the same app identity.
  if (research && info.CFBundleVersion !== '586') throw Error('Research packaging requires 586');
  if (info.CFBundleVersion !== '523') {
    updated.CFBundleIdentifier = researchID;
    updated.CFBundleDisplayName = researchName;
  }
  if (info.MinimumOSVersion == null || osVersion(info.MinimumOSVersion) < osVersion('16.0')) updated.MinimumOSVersion = '16.0';
  if (typeof info[bluetooth] !== 'string' || !info[bluetooth].trim()) {
    updated[bluetooth] = '用于连接智能眼镜和接收附近蓝牙传感器的广播。';
  }
  return updated;
}

const standardMarker = '_TIOOTA586StandardBuild';
const experimentalMarker = '_TIOOTA586ExperimentalBuild';

function inspectAddon(bytes, build, experimental) {
  const header = inspectMachO(bytes);
  if (experimental && build !== '586') throw Error('Experimental OTA packaging requires 586');
  if (!['523', '586', '609'].includes(build)) throw Error('Unknown addon host');
  let linkedit, symtab, sections = 0;
  for (let p = 32; p < header.end; p += bytes.readUInt32LE(p + 4)) {
    const cmd = bytes.readUInt32LE(p), size = bytes.readUInt32LE(p + 4);
    if (cmd === 0x19) { // LC_SEGMENT_64
      if (size < 72 || size !== 72 + 80 * bytes.readUInt32LE(p + 64)) throw Error('Invalid addon segment');
      const start = bytes.readBigUInt64LE(p + 40), end = start + bytes.readBigUInt64LE(p + 48);
      if (end > BigInt(bytes.length)) throw Error('Truncated addon segment');
      sections += bytes.readUInt32LE(p + 64);
      if (build !== '523' && bytes.toString('latin1', p + 8, p + 19) === '__LINKEDIT\0') {
        if (linkedit || start < BigInt(header.end)) throw Error('Invalid addon __LINKEDIT');
        linkedit = {start: Number(start), end: Number(end)};
      }
    } else if (build !== '523' && cmd === 0x2) { // LC_SYMTAB
      if (symtab || size !== 24) throw Error('Invalid addon symbol table');
      symtab = p;
    }
  }
  if (!experimental && bytes.includes(Buffer.from(experimentalMarker + '\0'))) {
    throw Error('Experimental addon requires package-ota586.mjs');
  }
  if (build === '523') return header;
  if (!symtab || !linkedit) throw Error('Missing 586 addon symbol table or __LINKEDIT');
  const symbols = bytes.readUInt32LE(symtab + 8), count = bytes.readUInt32LE(symtab + 12);
  const strings = bytes.readUInt32LE(symtab + 16), length = bytes.readUInt32LE(symtab + 20);
  if (symbols < linkedit.start || symbols + 16 * count > strings || strings + length > linkedit.end) {
    throw Error('Invalid addon symbol table bounds');
  }
  // Only a defined, external N_SECT symbol can establish the variant.
  const names = bytes.subarray(strings, strings + length);
  const found = [];
  for (let i = 0; i < count; i++) {
    const p = symbols + 16 * i, offset = bytes.readUInt32LE(p);
    if (offset >= length) throw Error('Invalid addon symbol name');
    for (const marker of [standardMarker, experimentalMarker]) {
      if (names.toString('latin1', offset, offset + marker.length + 1) !== marker + '\0') continue;
      if (bytes[p + 4] !== 0x0f || !bytes[p + 5] || bytes[p + 5] > sections) throw Error('Invalid addon marker');
      found.push(marker);
    }
  }
  if (found.length !== 1 || found[0] !== (experimental ? experimentalMarker : standardMarker)) {
    throw Error(experimental ? 'Expected CHEATER_BUILD_OTA586=1 device addon' : 'Expected standard 586 addon');
  }
  if (build === '609' && !bytes.includes(Buffer.from('[TIOHost609] connected'))) {
    throw Error('Rebuild standard addon with 609 support');
  }
  return header;
}

export function validateAddon(bytes, minimumOS, build = '523', experimental = false) {
  const header = inspectAddon(bytes, build, experimental);
  if (header.fileType !== 6 || header.installName !== '@rpath/TurboIOPrivateAddon.dylib' || header.encrypted) {
    throw Error('Expected the unencrypted TurboIOPrivateAddon.dylib build');
  }
  const system = ['/System/Library/', '/usr/lib/', '@rpath/libswift'];
  if (header.dependencies.some(name => !system.some(prefix => name.startsWith(prefix)))) {
    throw Error('Addon has a non-system dependency');
  }
  // inspectMachO already checked the bounds of the load command table.
  let target;
  for (let p = 32; p < header.end; p += bytes.readUInt32LE(p + 4)) {
    const cmd = bytes.readUInt32LE(p), size = bytes.readUInt32LE(p + 4);
    if (cmd === 0x1d) throw Error('Addon must be unsigned');
    // Incomplete SDK import tables can produce a 16.0 binary that crashes at launch.
    if (cmd === 0xc && osVersion(minimumOS) < osVersion('18.0') && size >= 24) {
      const start = p + bytes.readUInt32LE(p + 8);
      if (bytes.toString('utf8', start, p + size).split('\0')[0].endsWith('/SwiftUICore.framework/SwiftUICore')) {
        throw Error('Strong SwiftUICore dependency requires iOS 18 or later');
      }
    }
    if (cmd === 0x32) { // LC_BUILD_VERSION, PLATFORM_IOS
      if (size < 24 || bytes.readUInt32LE(p + 8) !== 2) throw Error('Expected iOS device addon');
      target = bytes.readUInt32LE(p + 12);
    } else if (cmd === 0x25 && size >= 16) { // LC_VERSION_MIN_IPHONEOS
      target = bytes.readUInt32LE(p + 8);
    }
  }
  if (!target || target > osVersion(minimumOS)) throw Error('Incompatible addon deployment target');
  for (const name of markers) if (!bytes.includes(Buffer.from(name + '\0'))) throw Error('Missing addon marker ' + name);
  return {sha256: sha(bytes), uuid: header.uuid, installName: header.installName, markers,
    minimumOSVersion: [target >>> 16, target >>> 8 & 255, target & 255].join('.')};
}

// Use the same system Python zipfile reader as verify_input.py. Read every member
// back through CRC checks and compare uncompressed bytes and Unix permissions.
const checkArchive = `
import hashlib, json, sys, zipfile
def inventory(filename):
    entries = {}
    with zipfile.ZipFile(filename) as archive:
        for item in archive.infolist():
            if item.filename in entries:
                raise ValueError('Duplicate ZIP member')
            with archive.open(item) as stream:
                digest = hashlib.sha256()
                for block in iter(lambda: stream.read(1024 * 1024), b''):
                    digest.update(block)
            entries[item.filename] = [digest.hexdigest(), (item.external_attr >> 16) & 0o7777]
    return entries
before = inventory(sys.argv[1])
expected = json.loads(sys.argv[3])
if sys.argv[4] in before:
    raise ValueError('Addon already present')
before.update(expected)
after = inventory(sys.argv[2])
if before != after:
    raise ValueError('Unexpected IPA member, content or permission change')
print(len(after))
`;

function fileHash(filename) {
  const hash = createHash('sha256'), block = Buffer.alloc(1024 * 1024);
  const fd = fs.openSync(filename, 'r');
  try {
    for (let n; (n = fs.readSync(fd, block));) hash.update(block.subarray(0, n));
    return hash.digest('hex');
  } finally { fs.closeSync(fd); }
}

export function activityMetadata(info, extension) {
  if (info.CFBundleIdentifier !== researchID || info.CFBundleVersion !== '586' ||
      info.CFBundleShortVersionString !== '1.1.1' || !Array.isArray(info.UIBackgroundModes) ||
      !info.UIBackgroundModes.includes('bluetooth-central')) throw Error('Expected 586 with existing bluetooth-central');
  if (extension.CFBundleIdentifier !== researchID + '.SCADAActivity' || extension.CFBundleExecutable !== 'ScanWidget' ||
      extension.CFBundleVersion !== info.CFBundleVersion || extension.CFBundleShortVersionString !== info.CFBundleShortVersionString ||
      extension.CFBundlePackageType !== 'XPC!' || extension.MinimumOSVersion !== '26.0' ||
      extension.NSExtension?.NSExtensionPointIdentifier !== 'com.apple.widgetkit-extension' ||
      !isDeepStrictEqual(extension.CFBundleSupportedPlatforms, ['iPhoneOS'])) throw Error('Unexpected sensor activity extension');
  return {...info, NSSupportsLiveActivities: true};
}

function prepare(source, library, work, research, activity, checkedDigest, stock609) {
  const archive = path.join(work, 'unsigned.ipa');
  fs.copyFileSync(source, archive, fs.constants.COPYFILE_FICLONE);
  fs.chmodSync(archive, 0o600);
  const options = stock609 ? ['--stock609', stock609] : [];
  const audit = JSON.parse(run('python3', ['-I', '-B', verifier, '--json', ...options, archive]));
  if (stock609) {
    if (research || activity || checkedDigest || audit.build !== '609' || !audit.stockSHA256 ||
        audit.projectBundleID !== researchID) throw Error('Expected standard 609 with matching project identity');
  } else if (audit.readOnly || audit.build === '609') {
    throw Error('Read-only host audit cannot be used for packaging without --stock609');
  }

  // Only extract fixed paths from the verified snapshot. Preserve all other ZIP entries.
  const infoPath = path.join(work, plist);
  fs.mkdirSync(path.dirname(path.join(work, addon)), {recursive: true});
  const raw = run('unzip', ['-p', archive, plist]);
  fs.writeFileSync(infoPath, raw);
  const readInfo = () => JSON.parse(run('plutil', ['-convert', 'json', '-o', '-', infoPath]));
  const original = readInfo();
  const libraryBytes = fs.readFileSync(library);
  if (checkedDigest && sha(libraryBytes) !== checkedDigest) {
    throw Error('Addon changed after build check');
  }
  const extra = {};
  let info = packageInfo(original, research);
  if (activity) {
    const prefix = app + 'PlugIns/ScanWidget.appex/';
    if (!libraryBytes.includes(Buffer.from(researchID + '.SCADAActivity'))) throw Error('Rebuild with CHEATER_BUILD_SENSOR_ACTIVITY=1');
    if (run('unzip', ['-Z1', archive]).toString().split('\n').some(p => p.toLowerCase().startsWith(prefix.toLowerCase()))) {
      throw Error('Activity extension already present');
    }
    const names = ['Info.plist', 'ScanWidget'];
    if (!isDeepStrictEqual(fs.readdirSync(activity).sort(), names)) throw Error('Use an unsigned extension directory');
    fs.mkdirSync(path.join(work, prefix), {recursive: true});
    for (const name of names) {
      const src = path.join(activity, name);
      if (!fs.lstatSync(src).isFile()) throw Error('Expected regular extension file');
      const data = fs.readFileSync(src);
      if (name === 'ScanWidget') {
        const image = inspectMachO(data);
        let ios26 = false;
        for (let p = 32; p < image.end; p += data.readUInt32LE(p + 4)) {
          const cmd = data.readUInt32LE(p);
          if (cmd === 0x1d) throw Error('Expected unsigned activity extension');
          if (cmd === 0x32 && data.readUInt32LE(p + 4) >= 24) {
            ios26 = data.readUInt32LE(p + 8) === 2 && data.readUInt32LE(p + 12) === osVersion('26.0');
          }
        }
        if (!ios26 || image.fileType !== 2 || image.encrypted) throw Error('Invalid activity image');
      }
      const mode = name === 'ScanWidget' ? 0o755 : 0o644;
      const member = prefix + name;
      fs.writeFileSync(path.join(work, member), data, {flag: 'wx'});
      fs.chmodSync(path.join(work, member), mode);
      extra[member] = [sha(data), mode];
    }
    const ext = JSON.parse(run('plutil', ['-convert', 'json', '-o', '-', path.join(work, prefix, 'Info.plist')]));
    info = activityMetadata(info, ext);
    run('plutil', [Object.hasOwn(original, 'NSSupportsLiveActivities') ? '-replace' : '-insert',
      'NSSupportsLiveActivities', '-bool', 'YES', infoPath]);
  }
  const addonInfo = validateAddon(libraryBytes, info.MinimumOSVersion, original.CFBundleVersion, Boolean(checkedDigest));
  const standard = info.CFBundleIdentifier === researchID;
  if (standard && !libraryBytes.includes(Buffer.from(researchID))) throw Error('Rebuild addon with CheaterIO identity support');
  const changed = [runner, addon, ...Object.keys(extra)];
  for (const key of ['MinimumOSVersion', bluetooth, 'CFBundleIdentifier', 'CFBundleDisplayName']) {
    if (info[key] !== original[key]) {
      run('plutil', [Object.hasOwn(original, key) ? '-replace' : '-insert', key, '-string', info[key], infoPath]);
    }
  }
  if (!isDeepStrictEqual(readInfo(), info)) throw Error('Info.plist verification failed');
  const updated = fs.readFileSync(infoPath);
  if (!raw.equals(updated)) changed.push(plist);

  const executable = run('unzip', ['-p', archive, runner]);
  const patched = addEmbeddedLoad(executable), header = inspectMachO(patched);
  if (header.uuid !== audit.runnerUUID || header.dependencies.filter(x => x === load).length !== 1) {
    throw Error('Runner UUID or addon load verification failed');
  }
  for (const [name, bytes] of [[runner, patched], [addon, libraryBytes]]) {
    fs.writeFileSync(path.join(work, name), bytes, {flag: 'wx'});
    fs.chmodSync(path.join(work, name), 0o755);
  }
  fs.chmodSync(infoPath, 0o644);
  const expected = {...extra, [runner]: [sha(patched), 0o755], [addon]: [addonInfo.sha256, 0o755], [plist]: [sha(updated), 0o644]};
  if (standard) {
    // Localized names take precedence over the display name in Info.plist.
    const members = run('unzip', ['-Z1', archive]).toString().split('\n');
    for (const member of members) {
      if (!/^Payload[/]Runner[.]app[/][A-Za-z0-9_-]+[.]lproj[/]InfoPlist[.]strings$/.test(member)) continue;
      const filename = path.join(work, member);
      fs.mkdirSync(path.dirname(filename), {recursive: true});
      fs.writeFileSync(filename, run('unzip', ['-p', archive, member]), {flag: 'wx'});
      const read = () => JSON.parse(run('plutil', ['-convert', 'json', '-o', '-', filename]));
      const values = read();
      run('plutil', [Object.hasOwn(values, 'CFBundleDisplayName') ? '-replace' : '-insert',
        'CFBundleDisplayName', '-string', researchName, filename]);
      if (!isDeepStrictEqual(read(), {...values, CFBundleDisplayName: researchName})) throw Error('Localization mismatch');
      fs.chmodSync(filename, 0o644);
      expected[member] = [sha(fs.readFileSync(filename)), 0o644];
      changed.push(member);
    }
  }
  run('zip', ['-q', '-X', archive, ...changed], work);
  const count = Number(run('python3', ['-I', '-B', '-c', checkArchive, source, archive, JSON.stringify(expected), addon]));
  if (fileHash(source) !== audit.archive.sha256) throw Error('Original IPA changed during packaging');
  return {
    status: audit.codeSignaturesRemaining ? 'STALE_SIGNATURE_NOT_INSTALLABLE' : 'UNSIGNED_NOT_INSTALLABLE',
    originalSignatureDataRetained: audit.codeSignaturesRemaining > 0, reSigned: false,
    ...(stock609 ? {stockSHA256: audit.stockSHA256, sourceMachOImages: audit.machOImages} : {}),
    bundleID: info.CFBundleIdentifier,
    version: info.CFBundleShortVersionString, build: info.CFBundleVersion,
    minimumOSVersion: info.MinimumOSVersion, [bluetooth]: info[bluetooth],
    sourceSHA256: audit.archive.sha256, sourcePreserved: true, ipaSHA256: fileHash(archive),
    runnerUUID: header.uuid, originalRunnerSHA256: audit.runnerSHA256, runnerSHA256: expected[runner][0],
    appFrameworkUUID: audit.appFrameworkUUID, encryptedMachOImages: audit.encryptedMachOImages,
    appFrameworkSHA256: audit.appFrameworkSHA256, originalPlistSHA256: sha(raw), plistSHA256: expected[plist][0],
    addon: addonInfo, load, changed, archiveMembersVerified: count, zipCRCVerified: true,
    otherContentsAndPermissionsPreserved: true, developerSigned: false, directlyInstallable: false,
  };
}

// Both entry points use a private snapshot. The CLI never opts in to OTA.
export function prepareOTA586(source, library, work) {
  const snapshot = path.join(work, 'checked-addon.dylib');
  const bytes = fs.readFileSync(library);
  fs.writeFileSync(snapshot, bytes, {flag: 'wx', mode: 0o600});
  inspectAddon(bytes, '586', true);
  const symbols = run('xcrun', ['nm', '-gjU', snapshot]).toString().split(/\r?\n/);
  if (!isDeepStrictEqual(symbols.filter(s => s === standardMarker || s === experimentalMarker), [experimentalMarker])) {
    throw Error('Expected CHEATER_BUILD_OTA586=1 device addon');
  }
  const digest = sha(bytes);
  const report = prepare(source, snapshot, work, false, null, digest);
  if (report.addon.sha256 !== digest) throw Error('Addon changed after build check');
  return report;
}

// Claim the IPA before publishing its report. Never roll back public names.
export function publishPackage(archive, output, report) {
  const stagedReport = path.join(path.dirname(archive), 'report.json');
  const reportPath = output + '.report.json';
  fs.chmodSync(archive, 0o600);
  fs.writeFileSync(stagedReport, report, {flag: 'wx', mode: 0o600});
  fs.chmodSync(stagedReport, 0o600);
  if (fs.lstatSync(reportPath, {throwIfNoEntry: false})) throw Error('Refusing to overwrite ' + reportPath);
  const expected = fs.lstatSync(archive, {bigint: true});
  function checkIPA() {
    const current = fs.lstatSync(output, {bigint: true});
    if (current.dev !== expected.dev || current.ino !== expected.ino) throw Error('IPA replaced');
  }
  fs.linkSync(archive, output);
  try {
    checkIPA();
    fs.linkSync(stagedReport, reportPath);
    checkIPA();
  } catch (error) {
    throw Error(`Incomplete publication. Check ${reportPath} against ${output} before retrying with a new name. ${error.message}`);
  }
}

function main(args) {
  const stock609 = args[0] === '--stock609' && args[1] ? path.resolve(args[1]) : null;
  if (stock609) args = args.slice(2);
  const research = args[0] === '--research';
  if (research) args = args.slice(1);
  const activity = args[0] === '--sensor-activity' ? path.resolve(args[1]) : null;
  if (activity) args = args.slice(2);
  if (args.length !== 3 || !args[2].endsWith('.ipa')) {
    throw Error('Usage: node package.mjs [--stock609 <stock.zip> | --research] [--sensor-activity <unsigned.appex>] <original.ipa> <TurboIOPrivateAddon.dylib> <new.ipa>');
  }
  const [source, library, output] = args.map(arg => path.resolve(arg));
  const reportPath = output + '.report.json';
  for (const file of [output, reportPath]) {
    if (fs.lstatSync(file, {throwIfNoEntry: false})) throw Error('Refusing to overwrite ' + file);
  }
  const work = fs.mkdtempSync(path.join(path.dirname(output), '.package-ios-'));
  try {
    const report = JSON.stringify(prepare(source, library, work, research, activity, null, stock609), null, 2) + '\n';
    publishPackage(path.join(work, 'unsigned.ipa'), output, report);
    process.stdout.write(report);
  } finally { fs.rmSync(work, {recursive: true, force: true}); }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try { main(process.argv.slice(2)); }
  catch (error) { console.error(error.message); process.exitCode = 1; }
}
