// Loopback self-test for the gateway. Uses Node built-in WebSocket client.
// Run: node selftest.mjs  (expects exit 0 + 'PASS').
// Part A: skeleton (no backends) — handshake/guard/frame/stub. Part B: mock-backed end-to-end routing.
import assert from 'node:assert';
import { createGateway } from './server.mjs';
import { MAX_FRAME_BYTES, ERR, validatePairingPayload } from './protocol.mjs';
import { mockConfig, mockTransports } from './backends/mock.mjs';

function connect(url) { return new Promise((res, rej) => { const ws = new WebSocket(url); ws.onopen = () => res(ws); ws.onerror = (e) => rej(new Error('connect failed: ' + (e.message || 'error'))); }); }
function call(ws, method, params, id) {
  return new Promise((res, rej) => {
    const t = setTimeout(() => rej(new Error('timeout: ' + method)), 5000);
    const h = (ev) => { let m; try { m = JSON.parse(ev.data); } catch { return; } if (m.id === id) { clearTimeout(t); ws.removeEventListener('message', h); res(m); } };
    ws.addEventListener('message', h);
    ws.send(JSON.stringify({ jsonrpc: '2.0', id, method, params }));
  });
}
function callCollect(ws, method, params, id) {
  return new Promise((res, rej) => {
    const notes = []; const t = setTimeout(() => rej(new Error('timeout: ' + method)), 5000);
    const h = (ev) => { let m; try { m = JSON.parse(ev.data); } catch { return; } if (m.id === id) { clearTimeout(t); ws.removeEventListener('message', h); res({ reply: m, notes }); } else if (m.method) notes.push(m); };
    ws.addEventListener('message', h);
    ws.send(JSON.stringify({ jsonrpc: '2.0', id, method, params }));
  });
}

// ---- Part A: skeleton (no backends) ----
const gw = createGateway({ port: 0 });
await gw.listen();
const pairing = gw.pairing();
assert.ok(validatePairingPayload(pairing).ok, 'pairing payload valid');
const url = pairing.url;
const ws1 = await connect(url);
const auth = await call(ws1, 'auth.exchange', { pairToken: pairing.pairToken }, 1);
assert.ok(auth.result && typeof auth.result.sessionToken === 'string', 'A1 auth.exchange -> sessionToken');
const cap = await call(ws1, 'sys.capabilities', {}, 2);
assert.ok(cap.result.namespaces.includes('dsh') && cap.result.namespaces.includes('cortrix'), 'A2 capabilities namespaces');
assert.equal(cap.result.maxFrameBytes, MAX_FRAME_BYTES, 'A2 maxFrameBytes');
assert.equal(cap.result.skeleton, true, 'A2 skeleton flag (no backends)');
const stub = await call(ws1, 'dsh.dispatch', { task: 'hello world' }, 3);
assert.equal(stub.error.code, ERR.NOT_IMPLEMENTED, 'A3 unconfigured -> NOT_IMPLEMENTED');
assert.ok(stub.error.data.reuse.includes('DshClient'), 'A3 reuse hint');
const ws2 = await connect(url);
const reused = await call(ws2, 'auth.exchange', { pairToken: pairing.pairToken }, 1);
assert.equal(reused.error.code, ERR.PAIRING_INVALID, 'A4 old pairToken rejected');
const ws3 = await connect(url);
const guard = await call(ws3, 'sys.capabilities', {}, 1);
assert.equal(guard.error.code, ERR.UNAUTHORIZED, 'A5 pre-auth guard');
const ws4 = await connect(url);
const closed = new Promise((res) => { ws4.onclose = () => res(true); });
ws4.send('x'.repeat(MAX_FRAME_BYTES + 100));
assert.ok(await Promise.race([closed, new Promise((r) => setTimeout(() => r(false), 3000))]), 'A6 oversized frame closes');
for (const w of [ws1, ws2, ws3]) { try { w.close(); } catch {} }
await gw.close();

// ---- Part B: mock-backed end-to-end routing ----
const gw2 = createGateway({ port: 0, backends: mockConfig, transports: mockTransports() });
await gw2.listen();
const p2 = gw2.pairing();
const c = await connect(p2.url);
await call(c, 'auth.exchange', { pairToken: p2.pairToken }, 1);
const cap2 = await call(c, 'sys.capabilities', {}, 2);
assert.equal(cap2.result.skeleton, false, 'B0 live (backends configured)');
assert.ok(cap2.result.liveMethods.includes('dsh.dispatch') && cap2.result.liveMethods.includes('tts.synthesize'), 'B0 liveMethods');
const targets = await call(c, 'dsh.list_targets', {}, 3);
assert.equal(targets.result.targets.length, 1, 'B1 dsh.list_targets');
const disp = await call(c, 'dsh.dispatch', { task: 'hello world' }, 4);
assert.equal(disp.result.answer, 'echo: hello world', 'B2 dsh.dispatch answer');
assert.equal(disp.result.delivery, 'confirmed', 'B2 delivery confirmed');
const ns = await call(c, 'kb.namespaces', {}, 5);
assert.deepEqual(ns.result.namespaces, ['kb', 'notes'], 'B3 kb.namespaces');
const q = await call(c, 'kb.query', { query: 'test', topK: 4 }, 6);
assert.ok(q.result.evidenceChars > 0 && q.result.content[0].text.includes('evidence for: test'), 'B4 kb.query evidence');
const stream = await callCollect(c, 'llm.chat.stream', { messages: [{ role: 'user', content: 'hi' }], model: 'mock' }, 7);
assert.ok(stream.reply.result.fullText.includes('mock answer'), 'B5 llm.chat.stream fullText');
assert.ok(stream.notes.some((n) => n.method === 'llm.delta'), 'B5 llm.delta notifications');
const tts = await call(c, 'tts.synthesize', { text: '你好世界。这是一段测试。' }, 8);
assert.ok(tts.result.segments >= 1 && tts.result.pcmBytes > 0, 'B6 tts.synthesize pcm');
const wav = Buffer.from(tts.result.wavBase64, 'base64');
assert.equal(wav.slice(0, 4).toString('ascii'), 'RIFF', 'B6 wav RIFF header');
assert.equal(wav.readUInt32LE(24), 24000, 'B6 wav 24kHz');
try { c.close(); } catch {}
await gw2.close();

console.log('gateway selftest PASS (A: auth/capabilities/stub/one-time-token/pre-auth-guard/frame-limit; B: dsh.list_targets/dsh.dispatch/kb.namespaces/kb.query/llm.chat.stream+tts.synthesize end-to-end via mock backends)');
