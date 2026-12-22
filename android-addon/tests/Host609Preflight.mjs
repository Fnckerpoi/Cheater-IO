// Read-only preflight for an apktool decode. No assembly or APK writes.
import assert from "node:assert/strict";
import path from "node:path";
import {profileFor, auditDirectory, assertBuildProfile, resolve609Targets} from "../host-profiles.mjs";
import {planHookWrites, placeHookWrites, hookDexSlots} from "../host-build.mjs";
import {sha256File} from "../audit-host.mjs";

const [apk, root] = process.argv.slice(2);
if (!apk || !root) throw new Error("Expected original 609 APK and its clean apktool decode");
const inputSha256 = sha256File(apk);
const profile = profileFor(inputSha256);
assert.equal(profile.id, "rayneo-1.1.5-609");
const report = auditDirectory(root, profile, {inputSha256});
assert.equal(report.staticBaselineMatch, true);
if (profile.status === "draft") {
  assert.equal(report.packagingAllowed, false);
  assert.throws(() => assertBuildProfile(profile), /not approved/);
}

const abi = resolve609Targets(descriptor => {
  const row = report.symbols.find(x => x.kind === "class" && x.descriptor === descriptor);
  assert.equal(row?.files.length, 1, descriptor);
  return path.join(root, row.files[0]);
});
const core = "com/ffalconxr/mercury/coreconnect/";
const expected = new Map([
  [abi.listener, ["dispatchAsr(", "dispatchNlp(", "dispatchComplete("]],
  [abi.activity, ["TurboAddon;->install("]],
  [abi.event, ["/y4;->turboioOriginal_F(", "GlassesLog;->consume("]],
  [abi.proactiveHintListener, ["dispatchProactiveHint("]],
  [abi.ota.queue, ["/d1;->turboioOriginal_s(L" + core + "a1;)V", "OfficialOtaBridge;->allowQueue("]],
  [abi.ota.sender, ["/a0;->turboioOriginal_C(", "OfficialOtaBridge;->allowFile("]],
]);
const before = new Map([...expected.keys()].map(f => [f, sha256File(f)]));
const plan = planHookWrites(abi, profile);
assert.equal(plan.size, 6);
assert.deepEqual(hookDexSlots(plan, root), ["classes3.dex", "classes5.dex"]);
for (const [f, markers] of expected) {
  for (const marker of markers) assert.equal(plan.get(f).split(marker).length, 2, marker);
  assert.equal(sha256File(f), before.get(f));
}
placeHookWrites(root, profile, abi, plan, {dryRun:true});
assert.deepEqual(hookDexSlots(plan, root), ["classes3.dex", "classes5.dex", "classes7.dex"]);
assert.equal(sha256File(abi.event), before.get(abi.event));
assert.equal(sha256File(apk), inputSha256);
console.log(JSON.stringify({inputSha256, ...report.summary, plannedFiles: plan.size,
  dex: hookDexSlots(plan, root), packagingAllowed: report.packagingAllowed}));
