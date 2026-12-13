#!/usr/bin/env node
// Prepare a local 523 or 586 IPA without signing or installing it.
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
    cwd, maxBuffer: 128 * 1024 * 1024, stdio: ['ignore', 'pipe', 'pipe'],
    env: {PATH: '/usr/bin:/bin', LANG: 'en_US.UTF-8'},
  });
}

function osVersion(version) {
  if (typeof version !== 'string' || !/^\d{1,2}(?:\.\d{1,2}){0,2}$/.test(version)) throw Error('Invalid MinimumOSVersion');
  const [major, minor = 0, patch = 0] = version.split('.').map(Number);
  return major * 65536 + minor * 256 + patch;
}

export function packageInfo(info) {
  const supported = (info.CFBundleShortVersionString === '1.0.30' && info.CFBundleVersion === '523') ||
                    (info.CFBundleShortVersionString === '1.1.1' && info.CFBundleVersion === '586');
  if (info.CFBundleIdentifier !== 'com.rayneo.venus.pub' || info.CFBundleExecutable !== 'Runner' ||
      !supported) {
    throw Error('Expected RayNeo 1.0.30 (523) or 1.1.1 (586) Runner');
  }
  const updated = {...info};
  if (info.MinimumOSVersion == null || osVersion(info.MinimumOSVersion) < osVersion('16.0')) updated.MinimumOSVersion = '16.0';
  if (typeof info[bluetooth] !== 'string' || !info[bluetooth].trim()) {
    updated[bluetooth] = '用于连接智能眼镜和接收附近蓝牙传感器的广播。';
  }
  return updated;
}

export function validateAddon(bytes, minimumOS) {
  const header = inspectMachO(bytes);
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

function prepare(source, library, work) {
  const archive = path.join(work, 'unsigned.ipa');
  fs.copyFileSync(source, archive, fs.constants.COPYFILE_FICLONE);
  fs.chmodSync(archive, 0o600);
  const audit = JSON.parse(run('python3', ['-I', '-B', verifier, '--json', archive]));

  // Only extract fixed paths from the verified snapshot. Preserve all other ZIP entries.
  const infoPath = path.join(work, plist);
  fs.mkdirSync(path.dirname(path.join(work, addon)), {recursive: true});
  const raw = run('unzip', ['-p', archive, plist]);
  fs.writeFileSync(infoPath, raw);
  const readInfo = () => JSON.parse(run('plutil', ['-convert', 'json', '-o', '-', infoPath]));
  const original = readInfo(), info = packageInfo(original);
  const libraryBytes = fs.readFileSync(library);
  const addonInfo = validateAddon(libraryBytes, info.MinimumOSVersion);
  const changed = [runner, addon];
  for (const key of ['MinimumOSVersion', bluetooth]) {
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
  run('zip', ['-q', '-X', archive, ...changed], work);
  const expected = {[runner]: [sha(patched), 0o755], [addon]: [addonInfo.sha256, 0o755], [plist]: [sha(updated), 0o644]};
  const count = Number(run('python3', ['-I', '-B', '-c', checkArchive, source, archive, JSON.stringify(expected), addon]));
  if (fileHash(source) !== audit.archive.sha256) throw Error('Original IPA changed during packaging');
  return {
    status: audit.codeSignaturesRemaining ? 'STALE_SIGNATURE_NOT_INSTALLABLE' : 'UNSIGNED_NOT_INSTALLABLE',
    originalSignatureDataRetained: audit.codeSignaturesRemaining > 0, reSigned: false,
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

function main(args) {
  if (args.length !== 3 || !args[2].endsWith('.ipa')) {
    throw Error('Usage: node package.mjs <original.ipa> <TurboIOPrivateAddon.dylib> <new.ipa>');
  }
  const [source, library, output] = args.map(arg => path.resolve(arg));
  const reportPath = output + '.report.json';
  for (const file of [output, reportPath]) {
    if (fs.lstatSync(file, {throwIfNoEntry: false})) throw Error('Refusing to overwrite ' + file);
  }
  const work = fs.mkdtempSync(path.join(path.dirname(output), '.package-ios-'));
  try {
    const report = JSON.stringify(prepare(source, library, work), null, 2) + '\n';
    const stagedReport = path.join(work, 'report.json');
    fs.writeFileSync(stagedReport, report, {mode: 0o600});
    // Same-filesystem links publish only complete files and never replace an existing path.
    fs.linkSync(stagedReport, reportPath);
    try { fs.linkSync(path.join(work, 'unsigned.ipa'), output); }
    catch (error) {
      if (fs.lstatSync(reportPath, {throwIfNoEntry: false})?.ino === fs.statSync(stagedReport).ino) fs.unlinkSync(reportPath);
      throw error;
    }
    process.stdout.write(report);
  } finally { fs.rmSync(work, {recursive: true, force: true}); }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try { main(process.argv.slice(2)); }
  catch (error) { console.error(error.message); process.exitCode = 1; }
}
