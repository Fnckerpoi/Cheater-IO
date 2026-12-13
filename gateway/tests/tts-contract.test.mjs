// R06 contract fixture for the cloud TTS client (independent of the gateway selftest mock).
// Proves: server events read from header.event; task-failed never resolves as success;
// close before task-finished is incomplete; wrong header.action field is ignored.
import assert from 'node:assert';
import { createTtsClient, endpointValid, nextChunk, segmentText, wavHeader, MAX_CHARS, MAX_SEGMENTS } from '../clients/tts.mjs';

const EP = 'wss://dashscope.aliyuncs.com/api-ws/v1/inference';
// A transport that replies with correct header.event lifecycle.
function goodTransport({ fail = false, silent = false, wrongField = false } = {}) {
  return { duplex(url, key, { onOpen, onMessage }) { return new Promise((resolve) => {
    const close = () => resolve();
    const send = (s) => { const j = JSON.parse(s); const a = j.header.action; const fld = wrongField ? 'action' : 'event';
      if (a === 'run-task') {
        if (silent) { close(); return; }
        onMessage('null', send, close);
        onMessage(JSON.stringify({ header: { event: 'task-failed', task_id: 'other' } }), send, close);
        onMessage(JSON.stringify({ header: { [fld]: 'task-started', task_id: j.header.task_id } }), send, close);
        if (wrongField) close();
      }
      else if (a === 'continue-task') { const n = (j.payload.input.text || '').length; onMessage(Buffer.alloc(n * 2, 7), send, close); }
      else if (a === 'finish-task') { if (fail) onMessage(JSON.stringify({ header: { event: 'task-failed', task_id: j.header.task_id, error_message: 'mock failure' } }), send, close); else onMessage(JSON.stringify({ header: { [fld]: 'task-finished', task_id: j.header.task_id } }), send, close); }
    };
    onOpen(send);
  }); } };
}

// 1. happy path: header.event lifecycle completes, WAV RIFF/24kHz.
const ok = await createTtsClient({ endpoint: EP, key: 'k', transport: goodTransport() }).synthesize({ text: '你好世界。这是一段测试。' });
assert.ok(ok.segments >= 1 && ok.pcmBytes > 0, 'TTS pcm produced');
assert.equal(ok.wav.slice(0, 4).toString('ascii'), 'RIFF', 'WAV RIFF');
assert.equal(ok.wav.readUInt32LE(24), 24000, 'WAV 24kHz');

// 2. task-failed must throw, never return a successful (empty) WAV.
await assert.rejects(() => createTtsClient({ endpoint: EP, key: 'k', transport: goodTransport({ fail: true }) }).synthesize({ text: '测试' }), (e) => e.code === 'TTS_FAILED', 'task-failed -> TTS_FAILED');

// 3. close before task-finished -> incomplete.
await assert.rejects(() => createTtsClient({ endpoint: EP, key: 'k', transport: goodTransport({ silent: true }) }).synthesize({ text: '测试' }), (e) => e.code === 'TTS_INCOMPLETE', 'silent close -> TTS_INCOMPLETE');

// 4. server using header.action (the R06 bug) is ignored -> never finishes -> incomplete.
await assert.rejects(() => createTtsClient({ endpoint: EP, key: 'k', transport: goodTransport({ wrongField: true }) }).synthesize({ text: '测试' }), (e) => e.code === 'TTS_INCOMPLETE', 'header.action ignored -> incomplete');

let aborted = false;
const hanging = { duplex(url, key, { signal }) {
  signal.addEventListener('abort', () => { aborted = true; });
  return new Promise(() => {});
} };
await assert.rejects(createTtsClient({ key: 'k', transport: hanging, timeoutMs: 15 }).synthesize({ text: '测试' }), { code: 'TIMEOUT' });
assert.equal(aborted, true, 'timeout releases the transport');

// 5. missing key / invalid endpoint.
await assert.rejects(() => createTtsClient({ endpoint: EP, transport: goodTransport() }).synthesize({ text: 'x' }), (e) => e.code === 'NO_KEY', 'NO_KEY');
await assert.rejects(() => createTtsClient({ endpoint: 'wss://evil.example.com/api-ws/v1/inference', key: 'k', transport: goodTransport() }).synthesize({ text: 'x' }), (e) => e.code === 'INVALID_ENDPOINT', 'INVALID_ENDPOINT');

// 6. segmentation bounds.
for (const url of [EP + '?k=1', EP + '#x', EP.replace('dashscope', 'u@dashscope')]) assert.equal(endpointValid(url), false);
assert.ok(endpointValid('wss://x.maas.aliyuncs.com/api-ws/v1/inference'));
assert.equal(nextChunk('字'.repeat(179) + '😀后', false).length, 181);
assert.equal(nextChunk('字'.repeat(180) + '余。', true).length, 180);
assert.equal(nextChunk('字'.repeat(65) + '：继续。', true).length, 66);
assert.equal(segmentText('字'.repeat(1799) + '😀').join('').length, 1799);
assert.deepEqual(segmentText('第一句话； 第二句话。'), ['第一句话；', '第二句话。']);
await assert.rejects(createTtsClient({ key: 'k', transport: goodTransport() }).synthesize({ text: ' ' }), { code: 'INVALID_TEXT' });
assert.ok(segmentText('字'.repeat(5000)).length <= MAX_SEGMENTS, 'segments <= 18');
assert.ok(segmentText('字'.repeat(5000)).join('').length <= MAX_CHARS, 'chars <= 1800');
assert.equal(wavHeader(0).length, 44, '44-byte WAV header');
console.log('TTS contract fixture PASS (R06 header.event; task-failed throws; incomplete detected; wrong-field ignored; key/endpoint guards; segmentation bounds)');
