import test from "node:test";
import assert from "node:assert/strict";
import {spawnSync, execFileSync} from "node:child_process";
import {inspectMachO} from "../ios107-edition/macho-embed.mjs";
import {publishPackage, validateAddon} from "./package.mjs";
import {createHash} from "node:crypto";
import fs, {readFileSync, readdirSync, statSync, copyFileSync, mkdtempSync, rmSync, writeFileSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {fileURLToPath} from "node:url";

const tool = fileURLToPath(new URL("package-ota586.mjs", import.meta.url));
const sha = data => createHash("sha256").update(data).digest("hex");
function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), "ota586-package-"));
  t.after(() => rmSync(dir, {recursive:true, force:true}));
  const output = join(dir, "test.ipa");
  const run = (src, lib) => spawnSync(process.execPath, [tool, src, lib, output], {encoding:"utf8"});
  return {dir, output, run};
}

for (const present of [[""], [".report.json"], ["", ".report.json"]]) {
  test(`protect ${present.length === 2 ? "both files" : present[0] || "IPA only"}`, t => {
    const {dir, output, run} = fixture(t);
    for (const suffix of present) writeFileSync(output + suffix, "preserve");
    const result = run(tool, tool);
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /Refusing to overwrite/);
    for (const suffix of present) assert.equal(readFileSync(output + suffix, "utf8"), "preserve");
    assert.deepEqual(readdirSync(dir).sort(), present.map(s => "test.ipa" + s));
  });
}

for (const race of ["none", "IPA taken", "IPA replaced", "report taken"]) {
  test("publish race: " + race, t => {
    const {dir, output} = fixture(t);
    const staged = join(dir, "staged.ipa"), report = output + ".report.json";
    writeFileSync(staged, "ours");
    const link = fs.linkSync;
    t.mock.method(fs, "linkSync", (src, dst) => {
      if ((race === "IPA taken" && dst === output) || (race === "report taken" && dst === report)) {
        writeFileSync(dst, "other", {flag:"wx"});
      }
      link(src, dst);
      if (race === "IPA replaced" && dst === output) {
        const replacement = join(dir, "replacement");
        writeFileSync(replacement, "other");
        fs.renameSync(replacement, output);
      }
    });
    const publish = () => publishPackage(staged, output, "our report");
    if (race === "none") publish();
    else if (race === "IPA taken") assert.throws(publish, {code:"EEXIST"});
    else assert.throws(publish, /Incomplete publication/);
    if (race.startsWith("IPA")) {
      assert.equal(readFileSync(output, "utf8"), "other");
      assert.equal(fs.lstatSync(report, {throwIfNoEntry:false}), undefined);
      return;
    }
    assert.equal(readFileSync(output, "utf8"), "ours");
    assert.equal(statSync(output).mode & 0o777, 0o600);
    assert.equal(readFileSync(report, "utf8"), race === "none" ? "our report" : "other");
    if (race === "none") assert.equal(statSync(report).mode & 0o777, 0o600);
  });
}

test("text containing a marker is not a library", t => {
  const {dir, run} = fixture(t);
  const lib = join(dir, "bad.dylib");
  writeFileSync(lib, "_TIOOTA586ExperimentalBuild");
  const result = run(tool, lib);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /arm64|Mach-O/);
  assert.doesNotMatch(result.stderr, /Expected CHEATER_BUILD_OTA586/);
});

const {OTA586_ORIGINAL, OTA586_EXPERIMENT, OTA586_STANDARD} = process.env;
const release = process.env.OTA586_RELEASE ?? "0";
if (!["0", "1"].includes(release)) throw Error("OTA586_RELEASE must be 0 or 1");
if (release === "1") {
  const missing = Object.entries({OTA586_ORIGINAL, OTA586_EXPERIMENT, OTA586_STANDARD})
    .filter(([, file]) => !file || !statSync(file, {throwIfNoEntry:false})?.isFile())
    .map(([key]) => key);
  if (missing.length) throw Error("Missing release fixtures: " + missing.join(", "));
}
test("ordinary library cannot be packaged as experimental", {skip: !OTA586_STANDARD}, t => {
  const {dir, run} = fixture(t);
  const result = run(tool, OTA586_STANDARD);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Expected CHEATER_BUILD_OTA586/);
  assert.deepEqual(readdirSync(dir), []);
});

for (const [lib, ota] of [[OTA586_STANDARD, false], [OTA586_EXPERIMENT, true]]) {
  test(`real ${ota ? "experimental" : "standard"} addon validation without IPA`, {skip: !lib}, () => {
    const bytes = readFileSync(lib);
    const check = (image, mode) => validateAddon(image, "16.0", "586", mode);
    check(bytes, ota);
    assert.throws(() => check(bytes, !ota), ota ? /Experimental addon requires/ : /Expected CHEATER_BUILD_OTA586/);
    assert.throws(() => check(bytes.subarray(0, inspectMachO(bytes).end), ota));
  });
}

test("experimental entry rejects a real 523 host", {skip: !process.env.IOS130_TEST_IPA || !OTA586_EXPERIMENT}, t => {
  const {dir, run} = fixture(t);
  const result = run(process.env.IOS130_TEST_IPA, OTA586_EXPERIMENT);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Experimental OTA packaging requires 586/);
  assert.deepEqual(readdirSync(dir), []);
});

test("ordinary entry point rejects the experimental library", {skip: !OTA586_ORIGINAL || !OTA586_EXPERIMENT}, t => {
  const {dir, output} = fixture(t);
  const base = fileURLToPath(new URL("package.mjs", import.meta.url));
  const result = spawnSync(process.execPath, [base, OTA586_ORIGINAL, OTA586_EXPERIMENT, output], {encoding:"utf8"});
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /Experimental addon requires/);
  assert.deepEqual(readdirSync(dir), []);
});
test("report equals independently read final IPA", {skip: !OTA586_ORIGINAL || !OTA586_EXPERIMENT}, t => {
  const {dir, output} = fixture(t);
  const input = join(dir, "mutable.dylib");
  copyFileSync(OTA586_EXPERIMENT, input);
  // Simulate a concurrent rebuild immediately after the symbol check.
  const preload = join(dir, "replace.cjs");
  writeFileSync(preload, [
    "const cp = require('node:child_process');",
    "const run = cp.execFileSync;",
    "cp.execFileSync = function (cmd, args, options) {",
    "  const value = run(cmd, args, options);",
    "  if (args[0] === 'nm') require('node:fs').writeFileSync(process.argv[3], 'replaced');",
    "  return value;",
    "};",
    "require('node:module').syncBuiltinESMExports();"
  ].join("\n"));
  const result = spawnSync(process.execPath, ["--require", preload, tool, OTA586_ORIGINAL, input, output], {encoding:"utf8"});
  assert.equal(result.status, 0, result.stderr);
  assert.equal(readFileSync(input, "utf8"), "replaced");
  for (const path of [output, output + ".report.json"]) assert.equal(statSync(path).mode & 0o777, 0o600);
  const member = name => execFileSync("/usr/bin/unzip", ["-p", output, "Payload/Runner.app/" + name], {maxBuffer:128*1024*1024});
  const plist = JSON.parse(execFileSync("/usr/bin/plutil", ["-convert", "json", "-o", "-", "-"], {input:member("Info.plist")}));
  assert.equal(plist.TIOExperimentalOTAQueryRouting, "ios111-586-loopback-flash-gated");
  assert.equal(plist.UIFileSharingEnabled, true);
  assert.equal(plist.LSSupportsOpeningDocumentsInPlace, true);
  const dylib = "TurboIOPrivateAddon.dylib";
  assert.deepEqual(member("Frameworks/" + dylib), readFileSync(OTA586_EXPERIMENT));
  const header = inspectMachO(member("Runner"));
  assert.deepEqual(header.dependencies.filter(d => d.endsWith(dylib)), ["@executable_path/Frameworks/" + dylib]);
  assert.equal(header.uuid.toUpperCase(), "6EDAD5931B33358795040FAA4E793CC4");
  assert.equal(sha(member("Frameworks/App.framework/App")), "52a3f940f252ee2b505e7f4dc42fa16e3d242c63d7a31bea9f5e07d93ff500f9");
  const report = JSON.parse(readFileSync(output + ".report.json", "utf8"));
  assert.deepEqual(report, JSON.parse(result.stdout));
  assert.equal(report.ipaSHA256, sha(readFileSync(output)));
  const members = {plistSHA256:"Info.plist", appFrameworkSHA256:"Frameworks/App.framework/App"};
  for (const [key, name] of Object.entries(members)) {
    const path = "Payload/Runner.app/" + name;
    const entry = spawnSync("unzip", ["-p", output, path], {maxBuffer:96*1024*1024});
    assert.equal(entry.status, 0);
    assert.equal(sha(entry.stdout), report[key]);
    assert.equal(report.changed.filter(m => m === path).length, 1);
  }
});
