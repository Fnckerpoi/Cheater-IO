#!/usr/bin/env node
// Package the iOS 586 experimental OTA build: package.mjs output plus the
// loopback route patch applied to Payload/Runner.app/Frameworks/App.framework/App
// and the Info.plist gate marker (TIOExperimentalOTAQueryRouting) that
// ExperimentalOTAFlash586.m HostMatches requires, plus UIFileSharingEnabled so
// the candidate ZIP can be delivered into Documents via the Files app.
import {spawnSync} from 'node:child_process';
import {prepareOTA586, publishPackage} from './package.mjs';
import fs from 'node:fs';
import path from 'node:path';


const APP = 'Payload/Runner.app/Frameworks/App.framework/App';
const PLIST = 'Payload/Runner.app/Info.plist';
const ROUTING_KEY = 'TIOExperimentalOTAQueryRouting';
const ROUTING_VALUE = 'ios111-586-loopback-flash-gated';
const ORIGINAL_APP_SHA = 'd75b8a0da4f7c26035395ed7d3bb91a4d19364ce3f21be7dcc693603098ba34b';
const PATCHED_APP_SHA = '52a3f940f252ee2b505e7f4dc42fa16e3d242c63d7a31bea9f5e07d93ff500f9';
const CHANGES = [
  {offset: 65889952, bytes: 38, original: '/xrlauncherapi/v1/signApi/gray/upgrade',
   replacement: 'http://127.0.0.1:18794/g/xxxxxxxA78p2M', stringHash: 352684455},
  {offset: 50597376, bytes: 40, original: '/xrlauncherhwapi/v1/signApi/gray/upgrade',
   replacement: 'http://127.0.0.1:18794/g/xxxxxxxxxxCCXhB', stringHash: 555237387},
];

const usage = () => { throw Error('Usage: node package-ota586.mjs <original.ipa> <TurboIOPrivateAddon.dylib> <new.ipa>'); };
const args = process.argv.slice(2);
if (args.length !== 3 || !args[2].endsWith('.ipa')) usage();
const [source, library, output] = args.map(arg => path.resolve(arg));
const reportPath = output + '.report.json';
for (const file of [output, reportPath]) {
  if (fs.lstatSync(file, {throwIfNoEntry: false})) throw Error('Refusing to overwrite ' + file);
}
fs.accessSync(source); fs.accessSync(library);


const work = fs.mkdtempSync(path.join(path.dirname(output), '.package-ota586-'));
try {
  const stagedReport = prepareOTA586(source, library, work);
  const staged = path.join(work, 'unsigned.ipa');

  const script = [
    "import hashlib, json, plistlib, sys, zipfile",
    "staged, final, app, plist_member, orig, patched = sys.argv[1:7]",
    "changes = json.loads(sys.argv[7])",
    "routing_key, routing_value = sys.argv[8:10]",
    "with zipfile.ZipFile(staged) as zin:",
    "    names = zin.namelist()",
    "    if len(set(names)) != len(names): raise SystemExit('duplicate member')",
    "    if app not in names: raise SystemExit('missing ' + app)",
    "    if plist_member not in names: raise SystemExit('missing ' + plist_member)",
    "    raw = zin.read(app)",
    "    if hashlib.sha256(raw).hexdigest() != orig: raise SystemExit('unexpected App digest')",
    "    info = plistlib.loads(zin.read(plist_member))",
    "    info[routing_key] = routing_value",
    "    info['UIFileSharingEnabled'] = True",
    "    new_plist = plistlib.dumps(info, fmt=plistlib.FMT_BINARY)",
    "    data = bytearray(raw)",
    "    for c in changes:",
    "        offset, size, original, replacement = (c[k] for k in ('offset', 'bytes', 'original', 'replacement'))",
    "        if len(replacement) != size: raise SystemExit('replacement length changed')",
    "        chunk = data[offset:offset+size].decode('latin-1')",
    "        if chunk != original: raise SystemExit('route string mismatch at ' + str(offset))",
    "        data[offset:offset+size] = replacement.encode('latin-1')",
    "    if hashlib.sha256(bytes(data)).hexdigest() != patched: raise SystemExit('patched digest mismatch')",
    "    with zipfile.ZipFile(final, 'w') as zout:",
    "        for entry in zin.infolist():",
    "            payload = bytes(data) if entry.filename == app else (new_plist if entry.filename == plist_member else zin.read(entry.filename))",
    "            clone = zipfile.ZipInfo(entry.filename, date_time=entry.date_time)",
    "            clone.compress_type = entry.compress_type",
    "            clone.external_attr = entry.external_attr",
    "            clone.internal_attr = entry.internal_attr",
    "            clone.create_system = entry.create_system",
    "            zout.writestr(clone, payload)",
    "    with zipfile.ZipFile(final) as zcheck:",
    "        if zcheck.namelist() != names: raise SystemExit('member order changed')",
    "        if hashlib.sha256(zcheck.read(app)).hexdigest() != patched: raise SystemExit('final App digest mismatch')",
    "        final_plist = zcheck.read(plist_member)",
    "        if plistlib.loads(final_plist) != info or final_plist != new_plist: raise SystemExit('final plist mismatch')",
    "        for old, new in zip(zin.infolist(), zcheck.infolist()):",
    "            if old.external_attr != new.external_attr: raise SystemExit('member mode changed: ' + new.filename)",
    "        for name in names:",
    "            if name in (app, plist_member): continue",
    "            if hashlib.sha256(zcheck.read(name)).hexdigest() != hashlib.sha256(zin.read(name)).hexdigest():",
    "                raise SystemExit('member changed: ' + name)",
    "digest = hashlib.sha256()",
    "with open(final, 'rb') as ipa:",
    "    for block in iter(lambda: ipa.read(1048576), b''): digest.update(block)",
    "print(json.dumps(dict(ipaSHA256=digest.hexdigest(), plistSHA256=hashlib.sha256(final_plist).hexdigest(), appFrameworkSHA256=patched)))"
  ].join('\n');

  const py = spawnSync('python3', ['-I', '-B', '-c', script, staged, path.join(work, 'final.ipa'), APP, PLIST,
    ORIGINAL_APP_SHA, PATCHED_APP_SHA, JSON.stringify(CHANGES), ROUTING_KEY, ROUTING_VALUE],
    {encoding: 'utf8'});
  if (py.error) throw py.error;
  if (py.status !== 0) throw Error('App route patch failed: ' + (py.stderr.trim() || py.stdout.trim()));

  const finalReport = {...stagedReport, ...JSON.parse(py.stdout),
    changed: [...new Set([...stagedReport.changed, PLIST, APP])],
    infoPlistPatch: {
      member: PLIST,
      changes: [{key: ROUTING_KEY, value: ROUTING_VALUE, purpose: 'OTA gate host marker (ExperimentalOTAFlash586.m HostMatches)'},
                {key: 'UIFileSharingEnabled', value: true, purpose: 'Expose Documents to Files app for candidate ZIP delivery'}],
      format: 'binary plist rewrite',
    },
    routePatch: {
      member: APP,
      originalSHA256: ORIGINAL_APP_SHA,
      patchedSHA256: PATCHED_APP_SHA,
      bytes: 71923008,
      changes: CHANGES.map(c => ({offset: c.offset, bytes: c.bytes, original: c.original,
        replacement: c.replacement, stringHash: c.stringHash})),
      method: 'dart-string-hash-preserving loopback rewrite',
      instructionsChanged: false, objectHeadersChanged: false, deviceIO: false, runtimeValidated: false,
      note: 'Requires the private loopback feed compiled into the addon and re-signing before install.'}};
  const report = JSON.stringify(finalReport, null, 2) + '\n';
  publishPackage(path.join(work, 'final.ipa'), output, report);
  process.stdout.write(report);
} finally { fs.rmSync(work, {recursive: true, force: true}); }
