// Cloud TTS client — Node port of captions/CloudTts.java (DashScope duplex WebSocket,
// qwen-audio-3.1-tts-flash, PCM16 LE mono 24kHz, <=1800 chars / <=18 segments).
export const DEFAULT_ENDPOINT = 'wss://dashscope.aliyuncs.com/api-ws/v1/inference';
export const SAMPLE_RATE = 24000;
export const MAX_CHARS = 1800;
export const MAX_SEGMENTS = 18;
export const PCM_BUDGET_BYTES = 24 * 1024 * 1024;

export function endpointValid(url) {
  if (typeof url !== 'string' || url.length > 300) return false;
  let u; try { u = new URL(url); } catch { return false; }
  const host = (u.hostname || '').toLowerCase();
  const hostOk = host === 'dashscope.aliyuncs.com' || (host.endsWith('.maas.aliyuncs.com') && host.length > '.maas.aliyuncs.com'.length);
  return u.protocol === 'wss:' && hostOk && u.pathname === '/api-ws/v1/inference' && !u.port
    && !/[?#@]/.test(url) && !host.startsWith('.') && !host.includes('..');
}

// Cut at a stop mark (index>=3), else a soft mark once >=65 chars, else min(len,180) once >=140.
export function nextChunk(pending, finalRequested) {
  const limit = Math.min(pending.length, 180);
  for (let i = 3; i < limit; i++) {
    if ('。！？!?；;'.includes(pending[i]) || pending.charCodeAt(i) === 10 ||
        (i >= 65 && '，,、：: '.includes(pending[i]))) return pending.slice(0, i + 1);
  }
  if (limit < 140 && !finalRequested) return '';
  // Keep a surrogate pair together even across a forced cut at 180 UTF-16 units.
  return pending.slice(0, pending.codePointAt(limit - 1) > 0xffff ? limit + 1 : limit);
}
export function segmentText(text) {
  let pending = String(text ?? '');
  pending = pending.slice(0, pending.codePointAt(MAX_CHARS - 1) > 0xffff ? MAX_CHARS - 1 : MAX_CHARS);
  const segs = [];
  while (segs.length < MAX_SEGMENTS && pending.length) {
    const part = nextChunk(pending, true);
    if (part.trim()) segs.push(part.trim());
    pending = pending.slice(part.length);
  }
  return segs;
}

export function runTask(taskId) {
  return { header: { action: 'run-task', task_id: taskId, streaming: 'duplex' }, payload: { task_group: 'audio', task: 'tts', function: 'SpeechSynthesizer', model: 'qwen-audio-3.1-tts-flash', parameters: { text_type: 'PlainText', voice: 'longanhuan_v3.1', format: 'pcm', sample_rate: SAMPLE_RATE, volume: 50, rate: 1, pitch: 1, enable_ssml: false }, input: {} } };
}
export function continueTask(taskId, text) { return { header: { action: 'continue-task', task_id: taskId, streaming: 'duplex' }, payload: { input: { text } } }; }
export function finishTask(taskId) { return { header: { action: 'finish-task', task_id: taskId, streaming: 'duplex' }, payload: { input: {} } }; }

export function wavHeader(pcmBytes, { sampleRate = SAMPLE_RATE, channels = 1, bits = 16 } = {}) {
  const b = Buffer.alloc(44); const byteRate = sampleRate * channels * bits / 8;
  b.write('RIFF', 0); b.writeUInt32LE(36 + pcmBytes, 4); b.write('WAVE', 8);
  b.write('fmt ', 12); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(channels, 22);
  b.writeUInt32LE(sampleRate, 24); b.writeUInt32LE(byteRate, 28); b.writeUInt16LE(channels * bits / 8, 32); b.writeUInt16LE(bits, 34);
  b.write('data', 36); b.writeUInt32LE(pcmBytes, 40);
  return b;
}

// transport.duplex(url, key, { onOpen, onMessage }) drives the WS; injectable for mock.
// R06: server events live in header.EVENT (task-started/finished/failed); header.action is the
// client->server request field. Failure must never resolve as a successful (empty) WAV.
export const TTS_TIMEOUT_MS = 60000;
export function createTtsClient({ endpoint = DEFAULT_ENDPOINT, key, transport, timeoutMs = TTS_TIMEOUT_MS }) {
  return {
    async synthesize({ text, onPcm }) {
      if (!endpointValid(endpoint)) throw Object.assign(new Error('invalid TTS endpoint'), { code: 'INVALID_ENDPOINT' });
      if (!key) throw Object.assign(new Error('TTS key not configured'), { code: 'NO_KEY' });
      const segments = segmentText(text);
      if (!segments.length) throw Object.assign(new Error('empty TTS input'), { code: 'INVALID_TEXT' });
      const taskId = 'tts-' + Date.now() + '-' + Math.random().toString(16).slice(2);
      const pcm = [];
      let pcmBytes = 0; let finished = false; let failed = false; let failMsg = '';
      const controller = new AbortController();
      const flow = transport.duplex(endpoint, key, {
        signal: controller.signal,
        onOpen(send) { send(JSON.stringify(runTask(taskId))); },
        onMessage(msg, send, close) {
          if (failed || finished || controller.signal.aborted) return;
          if (Buffer.isBuffer(msg)) { pcm.push(msg); pcmBytes += msg.length; if (pcmBytes > PCM_BUDGET_BYTES) { failed = true; failMsg = 'PCM budget exceeded'; close(); return; } if (onPcm) onPcm(msg); return; }
          let j; try { j = JSON.parse(msg.toString('utf8')); } catch { return; }
          if (!j?.header || (j.header.task_id != null && j.header.task_id !== taskId)) return;
          const event = j.header && j.header.event;
          if (event === 'task-started') { for (const s of segments) send(JSON.stringify(continueTask(taskId, s))); send(JSON.stringify(finishTask(taskId))); }
          else if (event === 'task-finished') { finished = true; close(); }
          else if (event === 'task-failed') { failed = true; failMsg = (j.header && j.header.error_message) || 'TTS task-failed'; close(); }
        },
      });
      if (!flow || typeof flow.then !== 'function') throw Object.assign(new Error('invalid TTS transport'), { code: 'INVALID_TRANSPORT' });
      let timer;
      const timeout = new Promise((_, reject) => {
        timer = setTimeout(() => reject(Object.assign(new Error('TTS timeout'), { code: 'TIMEOUT' })), timeoutMs);
      });
      try { await Promise.race([flow, timeout]); } finally { clearTimeout(timer); controller.abort(); }
      if (failed) throw Object.assign(new Error(failMsg), { code: 'TTS_FAILED' });
      if (!finished || !pcmBytes || pcmBytes % 2) throw Object.assign(new Error('incomplete TTS audio'), { code: 'TTS_INCOMPLETE' });
      const body = Buffer.concat(pcm);
      return { taskId, segments: segments.length, pcmBytes: body.length, pcm: body, wav: Buffer.concat([wavHeader(body.length), body]) };
    },
  };
}
