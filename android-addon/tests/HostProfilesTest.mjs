import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import {
  profileFor,
  classFile,
  verifyHost,
  assertBuildProfile,
  PROFILES,
  validateProfileDocument,
  loadProfiles,
  validateBaseline,
  auditDirectory,
} from "../host-profiles.mjs";
import { markdownReport, auditApk, writeReports } from "../audit-host.mjs";
const sha = "770ba0793d31609aa1e4477db2f8a7aec2c8acc4d9c6ab43d57b0dfc720d3ab3",
  profile = profileFor(sha);
assert.equal(profile.code, 201);
assert.throws(() => profileFor("unknown"));
assert.throws(() => profileFor("a".repeat(64)));
assert.equal(assertBuildProfile(profile), true);
for (const patch of [
  { status: "draft" },
  { status: "revoked" },
  { adapterId: "unknown" },
  { version: "1.0.4" },
  { sha256: "a".repeat(64) },
])
  assert.throws(() => assertBuildProfile({ ...profile, ...patch }));
assert.throws(() =>
  assertBuildProfile(
    Object.values(PROFILES).find((p) => p.version === "1.0.4"),
  ),
);
const doc = JSON.parse(
  fs.readFileSync(new URL("../profiles/registry.json", import.meta.url)),
);
assert.equal(validateProfileDocument(doc), doc);
for (const change of [
  (d) => d.profiles.push({ ...d.profiles[0], id: "other" }),
  (d) => d.profiles.push({ ...d.profiles[0], sha256: "a".repeat(64) }),
  (d) => (d.profiles[0].extra = "bad"),
  (d) => delete d.profiles[0].status,
  (d) => (d.extra = true),
  (d) => (d.profiles[0].code = "201"),
  (d) => (d.profiles[0].directory = "../escape"),
  (d) => (d.profiles[0].status = "accepted"),
]) {
  const bad = structuredClone(doc);
  change(bad);
  assert.throws(() => validateProfileDocument(bad));
}
const dir = fs.mkdtempSync(path.join(os.tmpdir(), "turbo-host-test-"));
function fixture(root = dir, hostProfile = profile) {
  for (const descriptor of new Set(hostProfile.baseline.map((x) => x[0]))) {
    const file = path.join(root, "smali", descriptor.slice(1, -1) + ".smali");
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const symbols = hostProfile.baseline
      .filter((x) => x[0] === descriptor)
      .map((x) => (x[1].startsWith('"') ? "const-string v0, " + x[1] : x[1]));
    fs.writeFileSync(
      file,
      ".class public " + descriptor + "\n" + symbols.join("\n") + "\n",
    );
  }
}
try {
  fixture();
  const sender = path.join(dir, "smali/E3/u.smali");
  fs.renameSync(sender, path.join(dir, "smali/E3/u.1.smali"));
  fs.writeFileSync(
    path.join(dir, "smali/E3/U.smali"),
    ".class public LE3/U;\n",
  );
  assert.equal(path.basename(classFile(dir, "LE3/u;")), "u.1.smali");
  assert.equal(path.basename(classFile(dir, "LE3/U;")), "U.smali");
  assert.throws(() => classFile(dir, "../../secret"));
  const good = auditDirectory(dir, profile);
  assert.equal(good.staticBaselineMatch, true);
  assert.equal(good.packagingAllowed, false);
  assert.equal(good.input.sha256, null);
  assert.equal(
    auditDirectory(dir, profile, { inputSha256: sha }).packagingAllowed,
    true,
  );
  assert.equal(verifyHost(dir, profile).version, "1.0.5");
  assert.ok(good.dynamicItems.every((x) => x.status === "not-checked"));
  assert.deepEqual(auditDirectory(dir, profile), good);
  assert.equal(
    markdownReport(good),
    markdownReport(auditDirectory(dir, profile)),
  );
  assert.equal(
    auditDirectory(dir, profile, { inputSha256: "a".repeat(64) })
      .packagingAllowed,
    false,
  );
  assert.throws(
    () => validateBaseline(profile.baseline.filter((x) => x[0] !== "LP3/h;")),
    /digest/,
  );
  assert.throws(
    () =>
      auditDirectory(dir, { ...profile, baseline: profile.baseline.slice(1) }),
    /digest/,
  );
  const constantFile = path.join(dir, "smali/P3/h.smali"),
    constantText = fs.readFileSync(constantFile, "utf8");
  fs.writeFileSync(
    constantFile,
    constantText.replaceAll("const-string", "# const-string"),
  );
  assert.ok(auditDirectory(dir, profile).summary.missing > 0);
  assert.throws(() => verifyHost(dir, profile));
  fs.writeFileSync(constantFile, constantText);
  const out = path.join(dir, "report.json"),
    md = path.join(dir, "report.md");
  assert.throws(
    () => writeReports(good, { jsonPath: out, markdownPath: out }),
    /distinct/,
  );
  assert.equal(fs.existsSync(out), false);
  fs.writeFileSync(md, "keep");
  assert.throws(
    () => writeReports(good, { jsonPath: out, markdownPath: md }),
    /overwrite/,
  );
  assert.equal(fs.readFileSync(md, "utf8"), "keep");
  assert.equal(fs.existsSync(out), false);
  assert.throws(() =>
    writeReports(good, {
      jsonPath: out,
      markdownPath: path.join(dir, "absent/report.md"),
    }),
  );
  assert.equal(fs.existsSync(out), false);
  writeReports(good, { jsonPath: out });
  assert.throws(() => writeReports(good, { jsonPath: out }), /overwrite/);
  const file = path.join(dir, "smali/E3/u.1.smali"),
    original = fs.readFileSync(file, "utf8");
  fs.writeFileSync(
    file,
    original.replace(
      ".method public static g()Ljava/util/List;",
      ".method public static g(I)Ljava/util/List;",
    ),
  );
  assert.ok(auditDirectory(dir, profile).summary.changed > 0);
  assert.throws(() => verifyHost(dir, profile));
  fs.writeFileSync(
    file,
    original.replace(".field public static volatile h:LE3/u;", ""),
  );
  assert.ok(auditDirectory(dir, profile).summary.missing > 0);
  fs.writeFileSync(
    file,
    original + "\n.method public static g()Ljava/util/List;\n",
  );
  assert.ok(auditDirectory(dir, profile).summary.ambiguous > 0);
  fs.writeFileSync(file, original + "\n# turboioOriginal_o\n");
  assert.equal(auditDirectory(dir, profile).residualOriginalNames.length, 1);
  assert.throws(() => verifyHost(dir, profile));
  fs.writeFileSync(file, original);
  fs.mkdirSync(path.join(dir, "smali_classes2"), { recursive: true });
  fs.writeFileSync(path.join(dir, "smali_classes2/Other.smali"), original);
  assert.throws(() => classFile(dir, "LE3/u;"));
  assert.ok(auditDirectory(dir, profile).summary.ambiguous > 0);
  assert.throws(() => verifyHost(dir, profile));
  const apk = path.join(dir, "unknown.apk");
  fs.writeFileSync(apk, "unknown apk fixture");
  let decoded;
  const report = auditApk(apk, {
    apktool: "C:\tools with spaces\apktool.jar",
    java: "C:\java\java.exe",
    runTool: (tool, args) => {
      assert.equal(tool, "C:\java\java.exe");
      assert.equal(args[0], "-jar");
      if (args.includes("--version")) return "2.fixture";
      decoded = args[args.indexOf("--output") + 1];
      assert.notEqual(decoded, dir);
      const snapshot = args.at(-1);
      assert.notEqual(snapshot, apk);
      fs.writeFileSync(apk, "source replaced after snapshot");
      assert.equal(fs.readFileSync(snapshot, "utf8"), "unknown apk fixture");
      fs.mkdirSync(path.join(decoded, "smali"), { recursive: true });
      return "";
    },
  });
  assert.equal(report.packagingAllowed, false);
  assert.equal(report.tools.apktool, "2.fixture");
  assert.equal(report.input.size, 19);
  assert.ok(!fs.existsSync(decoded));
  assert.throws(() => auditApk(path.join(dir, "absent.apk")));
  assert.throws(
    () =>
      auditApk(apk, {
        runTool: (_tool, args) => {
          if (args.includes("--version")) return "fixture";
          fs.writeFileSync(args.at(-1), "snapshot tampered");
          return "";
        },
      }),
    /snapshot changed/,
  );
} finally {
  fs.rmSync(dir, { recursive: true, force: true });
}

// 1.0.7 profile and baseline verification
const sha107 = "30239f65d910cf7008cfdf6cfacd5c068c5877068b4a637027786377a9ce4f91";
const profile107 = profileFor(sha107);
assert.equal(profile107.version, "1.0.7");
assert.equal(profile107.code, 230);
assert.equal(assertBuildProfile(profile107), true);

const dir107 = fs.mkdtempSync(path.join(os.tmpdir(), "turbo-host-107-test-"));
try {
  for (const descriptor of new Set(profile107.baseline.map((x) => x[0]))) {
    const file = path.join(dir107, "smali", descriptor.slice(1, -1) + ".smali");
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const symbols = profile107.baseline
      .filter((x) => x[0] === descriptor)
      .map((x) => (x[1].startsWith('"') ? "const-string v0, " + x[1] : x[1]));
    fs.writeFileSync(file, ".class public " + descriptor + "\n" + symbols.join("\n") + "\n");
  }
  const good107 = auditDirectory(dir107, profile107, { inputSha256: sha107 });
  assert.equal(good107.staticBaselineMatch, true);
  assert.equal(good107.packagingAllowed, true);
  const host107 = verifyHost(dir107, profile107);
  assert.equal(host107.version, "1.0.7");
  assert.match(host107.listener, /q8[\\/]c\$c\.smali$/);
  assert.match(host107.ota.queue, /Y3[\\/]V\.smali$/);
  assert.match(host107.ota.sender, /Y3[\\/]u\.smali$/);
} finally {
  fs.rmSync(dir107, { recursive: true, force: true });
}

const sha120 = "05089c96fff1117a0fb9fe8bdc170ba5067bae3c91f8005bbc713440eac09673";
const profile120 = profileFor(sha120);
assert.equal(profile120.version, "1.0.20");
assert.equal(profile120.code, 309);
assert.equal(assertBuildProfile(profile120), true);
const dir120 = fs.mkdtempSync(path.join(os.tmpdir(), "turbo-host-120-test-"));
try {
  for (const descriptor of new Set(profile120.baseline.map((x) => x[0]))) {
    const file = path.join(dir120, "smali", descriptor.slice(1, -1) + ".smali");
    fs.mkdirSync(path.dirname(file), { recursive: true });
    const symbols = profile120.baseline
      .filter((x) => x[0] === descriptor)
      .map((x) => (x[1].startsWith('"') ? "const-string v0, " + x[1] : x[1]));
    fs.writeFileSync(file, ".class public " + descriptor + "\n" + symbols.join("\n") + "\n");
  }
  assert.equal(auditDirectory(dir120, profile120, { inputSha256: sha120 }).packagingAllowed, true);
  const host120 = verifyHost(dir120, profile120);
  assert.equal(host120.eventMethod, "F");
  assert.match(host120.listener, /wl0[\\/]d\$c\.smali$/);
  assert.match(host120.ota.queue, /coreconnect[\\/]y0\.smali$/);
  assert.match(host120.ota.sender, /coreconnect[\\/]w\.smali$/);
} finally {
  fs.rmSync(dir120, { recursive: true, force: true });
}

const sha130 = "95b31719b7f4e0229a20cb29f3885dcc5a192b9f681b35ee0892accb2100e6d9";
const profile130 = profileFor(sha130);
assert.equal(profile130.id, "rayneo-1.0.30-523");
assert.equal(profile130.adapterId, profile130.id);
assert.equal(profile130.code, 523);
assert.equal(profile130.directory, "host-130");
assert.equal(assertBuildProfile(profile130), true);
assert.throws(() => validateBaseline(profile130.baseline.slice(1), profile130.adapterId), /digest/);
assert.throws(() => validateBaseline(profile120.baseline, profile130.adapterId), /digest/);

const dir130 = fs.mkdtempSync(path.join(os.tmpdir(), "turbo-host-130-test-"));
try {
  fixture(dir130, profile130);
  const audit = auditDirectory(dir130, profile130, { inputSha256: sha130 });
  assert.equal(profile130.baseline.length, 25);
  assert.equal(audit.baselineSummary.sha256, "bdc7ae46d80d5b7efd32e7a62859fd94955e8c920955843e5f82a99961863916");
  assert.equal(audit.summary.match, 38);
  assert.equal(audit.packagingAllowed, true);
  assert.equal(auditDirectory(dir130, profile130, { inputSha256: sha120 }).packagingAllowed, false);
  assert.throws(() => verifyHost(dir130, profile120), /ABI mismatch/);

  const host = verifyHost(dir130, profile130);
  assert.equal(host.eventMethod, "E");
  assert.match(host.ota.queue, /coreconnect[\\/]y0\.smali$/);
  assert.match(host.ota.sender, /coreconnect[\\/]w\.smali$/);
  const badRegistry = structuredClone(doc);
  badRegistry.profiles.find(p => p.id === profile130.id).baseline = "static-1.0.20";
  const registryFile = path.join(dir130, "wrong-baseline.json");
  fs.writeFileSync(registryFile, JSON.stringify(badRegistry));
  assert.throws(() => loadProfiles(registryFile), /digest/);
} finally {
  fs.rmSync(dir130, { recursive: true, force: true });
}

const sha136 = "57152458e4f8de32625c0ffaca351315238c6e09460c3729683a47425fc7793e";
const profile136 = profileFor(sha136);
assert.equal(profile136.id, "rayneo-1.0.36-554");
assert.equal(profile136.adapterId, profile136.id);
assert.equal(profile136.code, 554);
assert.equal(profile136.directory, "host-136");
assert.equal(assertBuildProfile(profile136), true);
assert.throws(() => validateBaseline(profile136.baseline.slice(1), profile136.adapterId), /digest/);
assert.throws(() => validateBaseline(profile130.baseline, profile136.adapterId), /digest/);

const dir136 = fs.mkdtempSync(path.join(os.tmpdir(), "turbo-host-136-test-"));
try {
  fixture(dir136, profile136);
  const audit = auditDirectory(dir136, profile136, { inputSha256: sha136 });
  assert.equal(profile136.baseline.length, 25);
  assert.equal(audit.baselineSummary.sha256, "646e25617ba75463161c868887274e864abc66959ea6aba1b11100e9da8ff76e");
  assert.equal(audit.summary.match, 38);
  assert.equal(audit.packagingAllowed, true);
  assert.equal(auditDirectory(dir136, profile136, { inputSha256: sha130 }).packagingAllowed, false);
  assert.throws(() => verifyHost(dir136, profile130), /ABI mismatch/);

  const host = verifyHost(dir136, profile136);
  assert.equal(host.eventMethod, "F");
  assert.match(host.listener, /am0[\\/]k\$c\.smali$/);
  assert.match(host.proactiveHintListener, /zl0[\\/]x\.smali$/);
  assert.match(host.ota.queue, /coreconnect[\\/]b1\.smali$/);
  assert.match(host.ota.sender, /coreconnect[\\/]y\.smali$/);
  const badRegistry = structuredClone(doc);
  badRegistry.profiles.find(p => p.id === profile136.id).baseline = "static-1.0.30";
  const registryFile = path.join(dir136, "wrong-baseline.json");
  fs.writeFileSync(registryFile, JSON.stringify(badRegistry));
  assert.throws(() => loadProfiles(registryFile), /digest/);
} finally {
  fs.rmSync(dir136, { recursive: true, force: true });
}

// 1.1.0 (579) profile and baseline verification
const sha110 = "2b2696bff22ff896e2f89a7b8be528ae75395943f2a101559b1a6c8bfe77fa75";
const profile110 = profileFor(sha110);
assert.equal(profile110.id, "rayneo-1.1.0-579");
assert.equal(profile110.adapterId, profile110.id);
assert.equal(profile110.version, "1.1.0");
assert.equal(profile110.code, 579);
assert.equal(profile110.directory, "host-110");
assert.equal(assertBuildProfile(profile110), true);
assert.throws(() => validateBaseline(profile110.baseline.slice(1), profile110.adapterId), /digest/);
assert.throws(() => validateBaseline(profile136.baseline, profile110.adapterId), /digest/);
assert.throws(() => validateBaseline(profile110.baseline, profile136.adapterId), /digest/);
// every historical profile stays registered and buildable next to 1.1.0
for (const [version, code] of [["1.0.5", 201], ["1.0.7", 230], ["1.0.20", 309], ["1.0.30", 523], ["1.0.36", 554], ["1.1.0", 579]]) {
  const p = Object.values(PROFILES).find((x) => x.version === version && x.code === code);
  assert.ok(p, version);
  assert.equal(assertBuildProfile(p), true);
}

const dir110 = fs.mkdtempSync(path.join(os.tmpdir(), "turbo-host-110-test-"));
try {
  fixture(dir110, profile110);
  const audit = auditDirectory(dir110, profile110, { inputSha256: sha110 });
  assert.equal(profile110.baseline.length, 25);
  assert.equal(audit.baselineSummary.sha256, "8f8b67ef9d64ce6cc62f70f36d2447b609651dca622d5d8e55691cdd4ded61ab");
  assert.equal(audit.summary.match, 38);
  assert.equal(audit.staticBaselineMatch, true);
  assert.equal(audit.packagingAllowed, true);
  assert.equal(auditDirectory(dir110, profile110, { inputSha256: sha136 }).packagingAllowed, false);
  assert.throws(() => verifyHost(dir110, profile136), /ABI mismatch/);

  const host = verifyHost(dir110, profile110);
  assert.equal(host.version, "1.1.0");
  assert.equal(host.code, 579);
  assert.equal(host.eventMethod, "F");
  assert.match(host.listener, /tm0[\\/]d\$c\.smali$/);
  assert.match(host.activity, /rayneo[\\/]venus[\\/]MainActivity\.smali$/);
  assert.match(host.event, /rayneo_venus_sdk_plugin[\\/]x4\.smali$/);
  assert.match(host.proactiveHintListener, /sm0[\\/]h0\.smali$/);
  assert.match(host.ota.queue, /coreconnect[\\/]a1\.smali$/);
  assert.match(host.ota.sender, /coreconnect[\\/]y\.smali$/);

  // 1.1.0 moved the manager singleton h -> i; the baseline pins the new field
  const manager = "Lcom/ffalconxr/mercury/coreconnect/y;";
  assert.ok(profile110.baseline.some(([d, s]) => d === manager && s === ".field public static volatile i:" + manager));
  assert.ok(!profile110.baseline.some(([d, s]) => d === manager && s.includes("volatile h:")));
  const managerFile = path.join(dir110, "smali", manager.slice(1, -1) + ".smali");
  const managerText = fs.readFileSync(managerFile, "utf8");
  fs.writeFileSync(managerFile, managerText.replace("volatile i:", "volatile h:"));
  assert.ok(auditDirectory(dir110, profile110).summary.missing > 0);
  assert.throws(() => verifyHost(dir110, profile110), /ABI mismatch/);
  fs.writeFileSync(managerFile, managerText);
  assert.equal(verifyHost(dir110, profile110).code, 579);

  const sha111 = "bd20f689c1186cca019c3a14cb810926b460bac71625c3b0cf17d9c8e69a6abf";
  const profile111 = profileFor(sha111);
  assert.equal(assertBuildProfile(profile111), true);
  assert.equal(profile111.id, "rayneo-1.1.1-586");
  assert.equal(verifyHost(dir110, profile111).code, 586);
  assert.equal(auditDirectory(dir110, profile111, { inputSha256: sha111 }).packagingAllowed, true);
  assert.equal(auditDirectory(dir110, profile111, { inputSha256: sha110 }).packagingAllowed, false);

  const badRegistry = structuredClone(doc);
  badRegistry.profiles.find(p => p.id === profile110.id).baseline = "static-1.0.36";
  const registryFile = path.join(dir110, "wrong-baseline.json");
  fs.writeFileSync(registryFile, JSON.stringify(badRegistry));
  assert.throws(() => loadProfiles(registryFile), /digest/);
  const unknownBaseline = structuredClone(doc);
  unknownBaseline.profiles.find(p => p.id === profile110.id).baseline = "static-1.1.1";
  fs.writeFileSync(registryFile, JSON.stringify(unknownBaseline));
  assert.throws(() => loadProfiles(registryFile), /Invalid profile schema/);
} finally {
  fs.rmSync(dir110, { recursive: true, force: true });
}

const sha115 = "796f76100cbcb1a49ecc74c724f8380e5be7ee09df7106de802062e9670b71e4";
const profile115 = profileFor(sha115);
assert.equal(profile115.id, "rayneo-1.1.5-609");
assert.equal(profile115.code, 609);
assert.equal(profile115.adapterId, profile115.id);
assert.throws(() => validateBaseline(profile110.baseline, profile115.adapterId), /digest/);
const dir115 = fs.mkdtempSync(path.join(os.tmpdir(), "turbo-host-115-test-"));
try {
  fixture(dir115, profile115);
  const audit = auditDirectory(dir115, profile115, { inputSha256: sha115 });
  assert.equal(audit.summary.match, 50);
  assert.equal(audit.staticBaselineMatch, true);
  assert.equal(audit.packagingAllowed, profile115.status === "approved");
  if (profile115.status === "draft") assert.throws(() => verifyHost(dir115, profile115), /not approved/);
  assert.equal(auditDirectory(dir115, profile115, { inputSha256: sha110 }).packagingAllowed, false);
  assert.equal(auditDirectory(dir115, profile110).staticBaselineMatch, false);
  const device = path.join(dir115, "smali/com/ffalconxr/mercury/coreconnect/l0.smali");
  fs.writeFileSync(device, fs.readFileSync(device, "utf8").replace("c()Z", "b()Z"));
  assert.equal(auditDirectory(dir115, profile115).staticBaselineMatch, false);
} finally {
  fs.rmSync(dir115, { recursive: true, force: true });
}

console.log("Host profile and audit fixtures passed through 1.1.5 (609).");
