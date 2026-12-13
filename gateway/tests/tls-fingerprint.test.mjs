// R01 fixture: real local TLS handshake. Independently compares the pairing certificateSha256
// against the served leaf certificate DER fingerprint (NOT the PEM text hash), and exercises
// a full WSS auth.exchange over TLS. Dependency-free; generates a throwaway self-signed cert.
import assert from 'node:assert';
import crypto from 'node:crypto';
import tls from 'node:tls';
import { createGateway } from '../server.mjs';
import { validatePairingPayload } from '../protocol.mjs';
import { acceptKey, encodeFrame, WSDecoder } from '../ws-codec.mjs';
import { selfSignedCert } from './selfsigned-cert.mjs';

import { mockConfig, mockTransports } from '../backends/mock.mjs';
import { ERR, MAX_FRAME_BYTES } from '../protocol.mjs';
import contract from '../protocol-contract.json' with { type: 'json' };

const sha256 = (b) => crypto.createHash('sha256').update(b).digest('hex');
const { certPem, keyPem } = selfSignedCert('cheater-gw-test');
const transports = mockTransports();
const mockSend = transports.dsh.send;
let uncertain = false, submissions = 0;
transports.dsh.send = async (...args) => {
  if (uncertain && args[0] === 'POST') { submissions++; return {}; }
  return mockSend(...args);
};
const mockDuplex = transports.tts.duplex;
const normalStream = transports.llm.stream;
let overlong = [];
transports.llm.stream = async (url, headers, body, onEvent, opts) => {
  if (!overlong.length) return normalStream(url, headers, body, onEvent, opts);
  for (const delta of overlong) onEvent(JSON.stringify({ delta }));
  return { status: 200 };
};
let pcmSize = 64;
transports.tts.duplex = (url, key, hooks) => mockDuplex(url, key, {
  ...hooks, onMessage(data, ...args) {
    hooks.onMessage(Buffer.isBuffer(data) ? Buffer.alloc(pcmSize) : data, ...args);
  },
});
const gw = createGateway({ port: 0, tls: { key: keyPem, cert: certPem }, backends: mockConfig, transports });
await gw.listen();
const pairing = gw.pairing();
const port = Number(new URL(pairing.url).port);

// 1. pairing fingerprint == leaf cert DER sha256, and != PEM text sha256 (the R01 bug).
const derFp = sha256(new crypto.X509Certificate(certPem).raw);
assert.equal(pairing.certificateSha256, derFp, 'R01 pairing fingerprint == cert DER sha256');
assert.notEqual(pairing.certificateSha256, sha256(Buffer.from(certPem, 'utf8')), 'R01 not PEM-text hash');
assert.ok(validatePairingPayload(pairing).ok, 'pairing payload valid');
assert.equal(pairing.scope, 'loopback', 'TLS on 127.0.0.1 -> loopback scope');
assert.ok(pairing.url.startsWith('wss://'), 'TLS gateway advertises wss://');

// Compare the real peer with the QR payload, then drive all methods on the same TLS socket.
const sock = tls.connect({ port, host: '127.0.0.1', ca: certPem, servername: 'cheater-gw-test' });
const input = sock[Symbol.asyncIterator]();
const timer = setTimeout(() => sock.destroy(new Error('WSS test timeout')), 10000);
async function readChunk() {
  const { done, value } = await input.next();
  assert.ok(!done, 'unexpected EOF');
  return value;
}
try {
  const key = crypto.randomBytes(16).toString('base64');
  const crlf = String.fromCharCode(13, 10);
  sock.write(['GET /cheater-gw HTTP/1.1', 'Host: 127.0.0.1:' + port, 'Upgrade: websocket',
    'Connection: Upgrade', 'Sec-WebSocket-Key: ' + key, 'Sec-WebSocket-Version: 13', '', ''].join(crlf));
  let buf = Buffer.alloc(0);
  while (!buf.includes(crlf + crlf)) buf = Buffer.concat([buf, await readChunk()]);
  assert.equal(sha256(sock.getPeerCertificate().raw), pairing.certificateSha256);
  assert.equal(sock.getProtocol(), 'TLSv1.3');
  const end = buf.indexOf(crlf + crlf);
  const head = buf.subarray(0, end).toString('ascii').split(crlf);
  assert.ok(head[0].startsWith('HTTP/1.1 101 '));
  assert.ok(head.includes('Sec-WebSocket-Accept: ' + acceptKey(key)));
  const dec = new WSDecoder(MAX_FRAME_BYTES);
  const queue = dec.push(buf.subarray(end + 4));
  const notes = []; let seq = 0;
  async function call(method, params = {}, id = ++seq) {
    const msg = JSON.stringify({ jsonrpc: '2.0', id, method, params });
    assert.ok(Buffer.byteLength(msg) <= MAX_FRAME_BYTES);
    sock.write(encodeFrame(1, msg, true));
    for (;;) {
      if (!queue.length) { queue.push(...dec.push(await readChunk())); continue; }
      const frame = queue.shift();
      assert.equal(frame.opcode, 1);
      const reply = JSON.parse(frame.payload);
      if (reply.method) { notes.push(reply); continue; }
      assert.equal(reply.id, id);
      return reply;
    }
  }
  const auth = await call('auth.exchange', { pairToken: pairing.pairToken });
  assert.equal(typeof auth.result.sessionToken, 'string');
  assert.equal(auth.result.protocolVersion, 1);
  // A new target gets a separate submission slot and an automatically generated task id.
  mockConfig.dsh.targets.push({ ...mockConfig.dsh.targets[0], alias: 'other', projectId: 'other' });
  uncertain = true;
  const retryParams = { target: 'other', task: '未确认的测试' };
  const unknown = (await call('dsh.dispatch', retryParams)).error.data;
  assert.equal(unknown.code, 'UNKNOWN_DELIVERY');
  assert.match(unknown.taskId, /^msg_.+/);
  assert.equal(unknown.clientMessageId, unknown.taskId);
  const status = (await call('dsh.status', { taskId: unknown.taskId })).result;
  assert.equal(status.status, 'unknown_delivery');
  assert.equal(status.taskId, unknown.taskId);
  assert.equal((await call('dsh.dispatch', retryParams)).error.data.taskId, unknown.taskId);
  assert.equal(submissions, 1);
  uncertain = false;
  mockConfig.dsh.targets.pop();
  const caps = (await call('sys.capabilities')).result;
  assert.equal(caps.transport, 'wss');
  assert.equal(caps.maxFrameBytes, MAX_FRAME_BYTES);
  for (const method of [...contract.methods.mode3Only, 'tts.speak']) {
    const { error } = await call(method);
    assert.equal(error.code, ERR.NOT_IMPLEMENTED);
    assert.equal(error.data.reuse, contract.reuse[contract.compatAliases[method] ?? method]);
  }
  const task = (await call('dsh.dispatch', { task: '测试派发' })).result;
  assert.equal(task.delivery, 'confirmed');
  assert.equal((await call('dsh.status', { taskId: task.taskId })).result.answer, 'echo: 测试派发');
  assert.equal((await call('kb.query', { query: '测试' })).result.status, 'HIT');
  const chat = await call('llm.chat.stream', { messages: [{ role: 'user', content: '你好' }] });
  assert.equal(notes.at(-1).method, 'llm.done');
  assert.equal(notes.filter(n => n.method === 'llm.delta').map(n => n.params.delta).join(''), chat.result.fullText);
  for (const chunks of [['界'.repeat(50000)], ['界'.repeat(24000), '界'.repeat(24000)], [String.fromCharCode(10).repeat(34000), String.fromCharCode(10).repeat(34000)]]) {
    overlong = chunks;
    notes.length = 0;
    const response = await call('llm.chat.stream', { taskId: 'overflow', messages: [] });
    assert.equal(response.error.code, ERR.FRAME_TOO_LARGE);
    assert.ok(notes.every(n => n.method === 'llm.delta' && n.params.taskId === 'overflow'));
  }
  overlong = [];
  const audio = await call('tts.synthesize', { text: '早上好' });
  assert.equal(Buffer.from(audio.result.wavBase64, 'base64').readUInt32LE(24), 24000);
  pcmSize = 100 * 1024;
  const large = await call('tts.synthesize', { text: '超限测试' });
  assert.equal(large.error.code, ERR.FRAME_TOO_LARGE);
  assert.ok(large.error.data.frameBytes > MAX_FRAME_BYTES);
  // Change only the id to move a real, deterministic UTF-8 response across the boundary.
  const measure = await call('dsh.list_targets', {}, '');
  const padding = MAX_FRAME_BYTES - Buffer.byteLength(JSON.stringify(measure));
  const exact = await call('dsh.list_targets', {}, 'x'.repeat(padding));
  assert.ok(exact.result.targets.length);
  assert.equal(Buffer.byteLength(JSON.stringify(exact)), MAX_FRAME_BYTES);
  const over = await call('dsh.list_targets', {}, 'x'.repeat(padding + 1));
  assert.equal(over.error.code, ERR.FRAME_TOO_LARGE);
  assert.equal(over.error.data.frameBytes, MAX_FRAME_BYTES + 1);
  assert.equal((await call('sys.ping')).result.pong, true);
  assert.equal((await call('sys.ping', [])).error.code, ERR.INVALID_PARAMS);
  assert.equal((await call('auth.exchange', { pairToken: gw.pairing().pairToken })).error.code, ERR.PAIRING_INVALID);
  // Split a code point across two fragments and interleave a control frame.
  async function nextFrame() {
    while (!queue.length) queue.push(...dec.push(await readChunk()));
    return queue.shift();
  }
  function fragmentedPing(extra) {
    const prefix = Buffer.from(JSON.stringify({ jsonrpc: '2.0', id: 999, method: 'sys.ping', params: { text: '测' } }));
    const idx = prefix.indexOf('测') + 1;
    const start = encodeFrame(1, prefix.subarray(0, idx), true);
    start[0] &= 0x7f;
    const end = Buffer.concat([prefix.subarray(idx), Buffer.alloc(MAX_FRAME_BYTES - prefix.length + extra, 32)]);
    sock.write(Buffer.concat([start, encodeFrame(9, 'ok', true), encodeFrame(0, end, true)]));
  }
  fragmentedPing(0);
  assert.equal((await nextFrame()).opcode, 10);
  assert.deepEqual(JSON.parse((await nextFrame()).payload), { jsonrpc: '2.0', id: 999, result: { pong: true } });
  fragmentedPing(1);
  assert.equal((await nextFrame()).opcode, 10);
  assert.equal(JSON.parse((await nextFrame()).payload).error.code, ERR.FRAME_TOO_LARGE);
  const close = await nextFrame();
  assert.equal(close.opcode, 8);
  assert.equal(close.payload.readUInt16BE(), 1009);
} finally {
  clearTimeout(timer); sock.destroy(); await gw.close();
}
console.log('WSS PASS: TLS 1.3 DER pin, pairing, capabilities, DSH, KB, LLM delta/done, WAV, mode3 fallback, 100 KiB PCM rejected, 131072 accepted / 131073 rejected');
