// Device-independent static contract test: asserts the mode-3 Java bridge protocol stays in sync
// with the Node gateway protocol (gateway/protocol.mjs + protocol-contract.json).
// No JDK required: parses the pure-Java constants/routing and compares. Run: node tests/LocalWssBridgeContractTest.mjs
// Java compilation + on-device port wiring are task-13 (no JDK in PATH here; static contract only).
import assert from 'node:assert';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { PROTOCOL_VERSION, MAX_FRAME_BYTES, NAMESPACES, ERR, validatePairingPayload } from '../../gateway/protocol.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, '..', '..');
const bridgeDir = path.join(repoRoot, 'android-addon', 'src', 'com', 'turboio', 'addon', 'bridge');
const bp = fs.readFileSync(path.join(bridgeDir, 'BridgeProtocol.java'), 'utf8');
const lb = fs.readFileSync(path.join(bridgeDir, 'LocalWssBridge.java'), 'utf8');
const contract = JSON.parse(fs.readFileSync(path.join(repoRoot, 'gateway', 'protocol-contract.json'), 'utf8'));

function intConst(src, name) { const m = src.match(new RegExp('public static final int ' + name + ' = ([^;]+);')); assert.ok(m, name + ' declared'); const expr = m[1].trim(); const mul = expr.match(/^(\d+)\s*\*\s*(\d+)$/); return mul ? Number(mul[1]) * Number(mul[2]) : Number(expr); }
function strArray(src, name) { const m = src.match(new RegExp('public static final String\\[\\] ' + name + ' = \\{([^}]+)\\};')); assert.ok(m, name + ' declared'); return [...m[1].matchAll(/"([^"]+)"/g)].map((x) => x[1]); }

// 1. scalar constants match the gateway
assert.equal(intConst(bp, 'PROTOCOL_VERSION'), PROTOCOL_VERSION, 'PROTOCOL_VERSION sync');
assert.equal(intConst(bp, 'MAX_FRAME_BYTES'), MAX_FRAME_BYTES, 'MAX_FRAME_BYTES sync');
assert.equal(intConst(bp, 'MAX_FRAME_BYTES'), 131072, 'frame limit 128KiB');

// 2. namespaces match
assert.deepEqual(strArray(bp, 'NAMESPACES'), NAMESPACES, 'NAMESPACES sync');
assert.deepEqual(strArray(bp, 'NAMESPACES'), contract.namespaces, 'NAMESPACES vs contract');

// 3. every gateway error code is declared identically in the bridge
const javaErr = {}; for (const m of bp.matchAll(/public static final int ERR_(\w+) = (-?\d+);/g)) javaErr[m[1]] = Number(m[2]);
for (const [name, code] of Object.entries(ERR)) assert.equal(javaErr[name], code, 'ERR_' + name + ' sync');
assert.deepEqual(javaErr, contract.errorCodes, 'error codes vs contract');

// 4. pairing schema + scopes match
assert.deepEqual(strArray(bp, 'PAIRING_FIELDS'), contract.pairingFields, 'PAIRING_FIELDS sync');
assert.deepEqual(strArray(bp, 'SCOPES'), contract.scopes, 'SCOPES sync');
assert.ok(/public static boolean pairingValid/.test(bp) && /isHex64/.test(bp), 'pairingValid + isHex64 present');

// 5. mode-3 methods declared and routed
for (const m of contract.methods.mode3Only) {
  assert.ok(lb.includes('m.add("' + m + '")'), 'mode3Methods declares ' + m);
  assert.ok(lb.includes('case "' + m + '":'), 'route handles ' + m);
  assert.ok(/isMode3Method/.test(lb), 'isMode3Method present');
}

// 6. routing covers all gateway business methods + bridge extras
const routed = new Set([...lb.matchAll(/case "([^"]+)":/g)].map((m) => m[1]));
for (const m of [...contract.methods.gateway.filter((x) => x.startsWith('dsh.') || x.startsWith('kb.') || x.startsWith('llm.') || x.startsWith('tts.')), ...contract.methods.bridgeExtra, ...contract.methods.mode3Only]) {
  assert.ok(routed.has(m), 'route covers ' + m);
}

// 7. one-time pairing session core present
assert.ok(/class PairingSession/.test(lb) && /public String exchange/.test(lb), 'PairingSession.exchange present');

// 8. cross-check the gateway pairing validator agrees with the contract schema on a sample
const sample = { v: PROTOCOL_VERSION, url: 'wss://127.0.0.1:7443/cheater-gw', certificateSha256: 'a'.repeat(64), pairToken: 'tok', scope: 'loopback' };
assert.ok(validatePairingPayload(sample).ok, 'gateway accepts contract-shaped pairing');
assert.ok(!validatePairingPayload({ ...sample, certificateSha256: 'zz' }).ok, 'gateway rejects bad cert sha');

console.log('LocalWssBridge contract test PASS (8 groups: scalars, namespaces, error-codes, pairing-schema, mode3-methods, routing-coverage, pairing-session, gateway-cross-check)');